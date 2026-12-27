import AppKit
import ServiceManagement

// WheelGlide: smooth mouse-wheel scrolling and middle-click autoscroll.
// It listens only to wheel and mouse-button events: no keyboard, network or files
// (apart from its own few settings in macOS preferences).

let marker: Int64 = 0x57474C44          // tags our own scroll events
let middleButton: Int64 = 2

enum Setting {
    static let store = UserDefaults.standard
    static func register() {
        store.register(defaults: ["smooth": true, "auto": true,
                                  "step": 90.0, "stiffness": 20.0, "autoSpeed": 1.5])
    }
    static func on(_ key: String) -> Bool { store.bool(forKey: key) }
    static func number(_ key: String) -> Double { Limits.clean(store.double(forKey: key), for: key) }
}

// MARK: - Is the pointer on something that has its own middle-click action?

enum ClickTarget {
    private static let clickable: Set<String> = [
        "AXLink", "AXButton", "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton",
        "AXMenuItem", "AXMenuBarItem", "AXDockItem", "AXComboBox", "AXDisclosureTriangle",
    ]
    private static let boundary: Set<String> = ["AXWebArea", "AXScrollArea", "AXWindow", "AXApplication"]

    static func wantsMiddleClick(at point: CGPoint) -> Bool {
        pointerIsHand() || elementIsClickable(at: point)
    }

    /// Browsers show the hand over links, even when they expose no accessibility info.
    private static func pointerIsHand() -> Bool {
        guard let now = NSCursor.currentSystem else { return false }
        let hand = NSCursor.pointingHand
        func shape(_ c: NSCursor) -> (Double, Double, Double) {
            let s = c.image.size
            return (c.hotSpot.x / max(s.width, 1), c.hotSpot.y / max(s.height, 1), s.width / max(s.height, 1))
        }
        let a = shape(now), b = shape(hand)
        return abs(a.0 - b.0) < 0.02 && abs(a.1 - b.1) < 0.02 && abs(a.2 - b.2) < 0.02
    }

    private static func elementIsClickable(at point: CGPoint) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.15
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success else { return false }
        var element = hit
        for _ in 0..<8 {
            guard let e = element, ProcessInfo.processInfo.systemUptime < deadline else { return false }
            guard let role = attribute(e, kAXRoleAttribute) as? String else { return false }
            if clickable.contains(role) { return true }
            if boundary.contains(role) { return false }
            guard let parent = attribute(e, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            element = (parent as! AXUIElement)
        }
        return false
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

// MARK: - The mark shown where autoscroll started

final class Badge {
    private let size = 30.0
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let config = NSImage.SymbolConfiguration(pointSize: 24, weight: .regular)
            .applying(.init(paletteColors: [.white, NSColor.black.withAlphaComponent(0.65)]))
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.image = NSImage(systemSymbolName: "arrow.up.and.down.circle.fill",
                             accessibilityDescription: "Autoscroll")?.withSymbolConfiguration(config)
        p.contentView = view
        return p
    }()

    func show(at point: CGPoint) {
        let top = NSScreen.screens.first?.frame.height ?? 0
        panel.setFrameOrigin(NSPoint(x: point.x - size / 2, y: top - point.y - size / 2))
        panel.orderFrontRegardless()
    }
    func hide() { panel.orderOut(nil) }
}

// MARK: - Scrolling engine

final class Engine: NSObject {
    private enum Auto { case off, held(CGPoint), latched(CGPoint) }

    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var link: CADisplayLink?
    private var linkScreen: NSScreen?
    private var lastFrame = 0.0
    private var glide = Glide()
    private var pacer = NotchPacer()
    private var auto = Auto.off
    private var cadence = AutoCadence()
    private var swallowed: Set<Int64> = []   // buttons whose release must be hidden too
    private let badge = Badge()

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.scrollWheel,
                                    .leftMouseDown, .leftMouseUp, .leftMouseDragged,
                                    .rightMouseDown, .rightMouseUp, .rightMouseDragged,
                                    .otherMouseDown, .otherMouseUp, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            let engine = Unmanaged<Engine>.fromOpaque(info!).takeUnretainedValue()
            return engine.handle(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        tapSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        halt()
        if let port = tap {
            CGEvent.tapEnable(tap: port, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes)
            CFMachPortInvalidate(port)
        }
        tap = nil
        tapSource = nil
    }

    /// Stop all movement, for example when a setting changes.
    func halt() {
        endAuto()
        glide.stop()
        swallowed.removeAll()
        dropLink()
    }

    // Returns false to hide the event from other apps.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            endAuto()
            swallowed.removeAll()
            if AXIsProcessTrusted(), let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return true
        case .scrollWheel:
            return handleWheel(event)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return handleDown(event)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return handleUp(event)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            // The app never saw this button go down, so show it plain movement.
            if swallowed.contains(event.getIntegerValueField(.mouseEventButtonNumber)) { event.type = .mouseMoved }
            return true
        default:
            return true
        }
    }

    private func handleWheel(_ event: CGEvent) -> Bool {
        if event.getIntegerValueField(.eventSourceUserData) == marker { return true }
        // Trackpads and Magic Mouse send continuous events: leave them alone.
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return true }
        endAuto()
        // Modifier + wheel is usually zoom or sideways scrolling: leave it to macOS.
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
        guard Setting.on("smooth"), event.flags.isDisjoint(with: modifiers) else {
            glide.stop()
            return true
        }
        var delta = Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1))
        if delta == 0 { delta = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) }
        guard delta != 0 else { return true }

        let direction = delta > 0 ? 1.0 : -1.0
        let boost = pacer.boost(direction: direction, at: ProcessInfo.processInfo.systemUptime)
        glide.stiffness = Setting.number("stiffness")
        glide.add(direction * Setting.number("step") * boost)
        run()
        return false
    }

    private func handleDown(_ event: CGEvent) -> Bool {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        swallowed.remove(button)
        if case .off = auto {} else {       // any click ends autoscroll
            endAuto()
            swallowed.insert(button)
            return false
        }
        guard button == middleButton, Setting.on("auto"),
              !ClickTarget.wantsMiddleClick(at: event.location) else { return true }
        glide.stop()
        cadence = AutoCadence()
        auto = .held(event.location)
        swallowed.insert(button)
        badge.show(at: event.location)
        run()
        return false
    }

    private func handleUp(_ event: CGEvent) -> Bool {
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard swallowed.remove(button) != nil else { return true }
        if button == middleButton, case .held(let start) = auto {
            // A plain click keeps scrolling until the next click; hold-and-drag ends on release.
            if abs(event.location.y - start.y) > AutoScroll.deadZone { endAuto() } else { auto = .latched(start) }
        }
        return false
    }

    private func endAuto() {
        if case .off = auto { return }
        auto = .off
        badge.hide()
    }

    // MARK: frames

    private func run() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if link == nil || linkScreen != screen {
            dropLink()
            linkScreen = screen
            link = screen?.displayLink(target: self, selector: #selector(frame(_:)))
            // Ask for the screen's full rate, or a ProMotion display may run us slower.
            if let fps = screen?.maximumFramesPerSecond, fps > 0 {
                link?.preferredFrameRateRange = CAFrameRateRange(minimum: Float(fps), maximum: Float(fps), preferred: Float(fps))
            }
            link?.add(to: .main, forMode: .common)
            lastFrame = 0
        } else if link?.isPaused == true {
            link?.isPaused = false
            lastFrame = 0
        }
    }

    private func dropLink() {
        link?.invalidate()
        link = nil
        linkScreen = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt = lastFrame == 0 ? link.duration : min(max(now - lastFrame, 0), 0.05)
        lastFrame = now

        switch auto {
        case .held(let start), .latched(let start):
            guard let y = CGEvent(source: nil)?.location.y else { return }
            let speed = AutoScroll.speed(offset: y - start.y, factor: Setting.number("autoSpeed"))
            post(cadence.step(speed: speed, elapsed: dt, frame: link.duration))
        case .off:
            post(glide.step(dt))
            if !glide.isActive { link.isPaused = true }
        }
    }

    private func post(_ pixels: Int) {
        let pixels = min(max(pixels, -5_000), 5_000)
        guard pixels != 0, let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                               wheel1: Int32(pixels), wheel2: 0, wheel3: 0) else { return }
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.post(tap: .cgSessionEventTap)
    }
}

// MARK: - Menu bar app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let engine = Engine()
    private var item: NSStatusItem!
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Setting.register()
        // Keep macOS from slowing the app down in the background, which would cause stutter.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Smooth scrolling")
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "WheelGlide")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [engine] _ in engine.halt() }
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
        syncPermission()
        // Starts once permission is given, and lets go of the mouse at once if it is removed.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.syncPermission() }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func syncPermission() {
        if AXIsProcessTrusted() {
            _ = engine.start()
        } else if engine.isRunning {
            engine.stop()
        }
        item.button?.appearsDisabled = !engine.isRunning
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !engine.isRunning {
            add(menu, "Allow in Accessibility settings…", #selector(openPermission))
            menu.addItem(.separator())
        }
        add(menu, "Smooth scrolling", #selector(toggle), value: "smooth", on: Setting.on("smooth"))
        add(menu, "Middle-click autoscroll", #selector(toggle), value: "auto", on: Setting.on("auto"))
        menu.addItem(.separator())
        choices(menu, "Wheel distance", "step", [("Short", 60), ("Medium", 90), ("Long", 130)])
        choices(menu, "Smoothness", "stiffness", [("Quick", 30), ("Balanced", 20), ("Extra smooth", 13)])
        choices(menu, "Autoscroll speed", "autoSpeed", [("Slow", 0.75), ("Medium", 1.5), ("Fast", 3)])
        menu.addItem(.separator())
        add(menu, "Open at login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(withTitle: "Quit WheelGlide", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, value: Any? = nil, on: Bool = false) {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.representedObject = value
        entry.state = on ? .on : .off
    }

    private func choices(_ menu: NSMenu, _ title: String, _ key: String, _ options: [(String, Double)]) {
        let sub = NSMenu()
        for (name, value) in options {
            add(sub, name, #selector(choose), value: [key: value], on: Setting.number(key) == value)
        }
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Setting.store.set(!Setting.on(key), forKey: key)
        engine.halt()
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let pair = (sender.representedObject as? [String: Double])?.first else { return }
        Setting.store.set(pair.value, forKey: pair.key)
    }

    @objc private func openPermission() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            NSAlert(error: error).runModal()
        }
    }

    func applicationWillTerminate(_ notification: Notification) { engine.stop() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
