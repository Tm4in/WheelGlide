import Foundation

/// Turns wheel notches into a smooth glide (a critically damped spring:
/// it eases in, eases out and never overshoots).
struct Glide {
    var stiffness = 20.0            // higher = snappier
    private(set) var remaining = 0.0
    private(set) var velocity = 0.0
    private var carry = 0.0
    var isActive: Bool { remaining != 0 || velocity != 0 || carry != 0 }

    mutating func add(_ distance: Double) {
        // Turning the wheel the other way takes effect at once.
        if distance * remaining < 0 || distance * velocity < 0 { stop() }
        remaining += distance
    }

    mutating func stop() { remaining = 0; velocity = 0; carry = 0 }

    /// Whole pixels to scroll for a frame lasting `dt` seconds.
    mutating func step(_ dt: Double) -> Int {
        guard isActive else { return 0 }
        let w = stiffness, y0 = remaining, c = w * y0 - velocity, decay = exp(-w * dt)
        let y = (y0 + c * dt) * decay
        velocity = (w * (y0 + c * dt) - c) * decay
        remaining = y
        carry += y0 - y
        if abs(remaining) < 0.5 && abs(velocity) < 10 {
            let last = Int((carry + remaining).rounded())
            stop()
            return last
        }
        let whole = carry.rounded(.towardZero)
        carry -= whole
        return Int(whole)
    }
}

/// Each notch scrolls the same distance, with a gentle, capped boost for fast
/// spinning. This replaces the uneven macOS wheel acceleration.
struct NotchPacer {
    static let maxBoost = 3.0
    private var lastTime = -Double.infinity
    private var lastDirection = 0.0
    private var rate = 0.0          // smoothed notches per second

    mutating func boost(direction: Double, at time: Double) -> Double {
        let gap = time - lastTime
        if gap > 0.25 || direction != lastDirection {
            rate = 0
        } else {
            rate += 0.3 * (1 / max(gap, 0.004) - rate)
        }
        lastTime = time
        lastDirection = direction
        return min(1 + max(rate - 12, 0) / 25, Self.maxBoost)
    }
}

/// Settings are stored in a file other programs can edit, so never trust them blindly.
enum Limits {
    private static let known: [String: (range: ClosedRange<Double>, normal: Double)] = [
        "step": (20...300, 90), "stiffness": (8...60, 20), "autoSpeed": (0.2...6, 1.5),
    ]
    static func clean(_ value: Double, for key: String) -> Double {
        guard let limit = known[key] else { return 0 }
        guard value.isFinite, value != 0 else { return limit.normal }
        return min(max(value, limit.range.lowerBound), limit.range.upperBound)
    }
}

enum AutoScroll {
    static let deadZone = 12.0
    /// Pixels per second for a pointer `offset` pixels below (+) or above (-) the start.
    /// Positive offset gives a negative result, which scrolls down the page.
    static func speed(offset: Double, factor: Double) -> Double {
        let d = abs(offset) - deadZone
        guard d > 0 else { return 0 }
        let v = min(factor * pow(d, 1.4), 12_000)
        return offset > 0 ? -v : v
    }
}

/// Spreads autoscroll evenly over frames. Apps only receive whole pixels, so an in-between
/// speed would move 1, 1, 2, 1... pixels per frame, which looks like a low refresh rate.
/// Instead the speed snaps to the nearest even rhythm: the same number of pixels every
/// frame, or when slower than that, one pixel every 2nd, 3rd, 4th... frame.
struct AutoCadence {
    private var rung: Double?       // 2 = 2px a frame, 1 = 1px a frame, 0 = every 2nd frame, -1 = every 3rd...
    private var waited = 0
    private var lastDirection = 0.0

    /// Whole pixels to scroll now. `frame` is the screen's normal frame time, `elapsed` the time since the last step.
    mutating func step(speed: Double, elapsed: Double, frame: Double) -> Int {
        guard speed != 0, frame > 0 else { self = AutoCadence(); return 0 }
        let direction = speed > 0 ? 1.0 : -1.0
        if direction != lastDirection { self = AutoCadence(); lastDirection = direction }

        let perFrame = max(abs(speed) * frame, 0.001)
        let ideal = perFrame >= 1 ? perFrame : 2 - 1 / perFrame
        // Stay on the current rhythm until clearly past it, so small hand movements don't make it flicker.
        let current = rung.flatMap { abs(ideal - $0) < 0.65 ? $0 : nil } ?? ideal.rounded()
        rung = current

        let frames = max(1, Int((elapsed / frame).rounded()))   // catch up if the screen skipped a frame
        if current >= 1 { waited = 0; return Int(direction * current) * frames }
        waited += frames
        guard waited >= Int(2 - current) else { return 0 }
        waited = 0
        return Int(direction)
    }
}
