# WheelGlide

A tiny macOS menu bar app that gives an ordinary mouse two things it lacks on a Mac:

- **Smooth wheel scrolling.** Each notch glides the same distance instead of jumping, with a gentle boost when you spin fast.
- **Windows-style autoscroll.** Click the wheel, then move the pointer up or down. The farther you move, the faster it scrolls.

Trackpads and the Magic Mouse are left alone.

## Install

You need macOS 14 or later and Apple's command line tools. If you don't have the tools, run `xcode-select --install` first.

There is no ready-made download, so you build the app on your own Mac:

```bash
git clone https://github.com/Tm4in/WheelGlide.git
cd WheelGlide
./build.sh
mv WheelGlide.app /Applications/
open /Applications/WheelGlide.app
```

Then switch on **WheelGlide** in **System Settings → Privacy & Security → Accessibility**. It starts working within a couple of seconds.

WheelGlide has no window. Look for the mouse icon in the menu bar.

## Use

| To do this | Do this |
|---|---|
| Start autoscroll | Click the wheel, then move the pointer up or down |
| Stop autoscroll | Click any button, or turn the wheel |
| Autoscroll only while holding | Hold the wheel, drag, and let go to stop |
| Open a link in a new tab, close a tab | Middle-click it as usual |
| Zoom or scroll sideways | Hold Cmd, Ctrl, Option or Shift while scrolling, as usual |

The menu bar icon lets you turn either feature off, change the wheel distance, smoothness and autoscroll speed, and open the app at login.

## Good to know

- Autoscroll moves whatever is under the pointer, so it follows you into another window.
- Games and 3D apps that use the middle button may clash with autoscroll. Turn it off while you use them.
- Don't run it alongside another app that changes scrolling, such as Mos, LinearMouse or UnnaturalScrollWheels.

## Privacy and security

macOS requires the Accessibility permission for any app that changes scrolling. WheelGlide:

- listens only to wheel and mouse button events, never key presses
- has no network code, analytics or automatic updates
- saves only its own settings
- is built with Apple's hardened runtime, which stops other programs from loading code into it

The app is signed locally on your Mac. It is not notarized by Apple and has not had an independent security audit.

## Update

macOS ties the permission to one exact build, so clear the old permission when you update:

```bash
git pull
./build.sh
pkill -x WheelGlide
rm -rf /Applications/WheelGlide.app
mv WheelGlide.app /Applications/
tccutil reset Accessibility local.wheelglide
open /Applications/WheelGlide.app
```

Then switch WheelGlide on in Accessibility again.

## Uninstall

Turn off **Open at login** in the menu if you use it, quit WheelGlide, then run:

```bash
rm -rf /Applications/WheelGlide.app
tccutil reset Accessibility local.wheelglide
defaults delete local.wheelglide
```

## Code

- `main.swift`: mouse events, autoscroll and the menu
- `Motion.swift`: the scrolling maths
- `tests/main.swift`: tests, which `build.sh` runs before every build

## License

[MIT](LICENSE)
