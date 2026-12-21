# Hush

A small Mac menu bar app that turns a monitor off and back on, with no cable changes.

It's made for a monitor shared by two computers. When the monitor shows the other computer, your Mac still thinks it's connected, so the pointer, windows and Dock end up on a screen you can't see. Hush turns that screen off for this Mac, moves everything to the one that's left, and puts the layout back when you turn it on again.

<p align="center">
  <img src="design/snapshots/menu-main-off-light.png" width="350" alt="Hush's menu with one screen napping">
</p>

[Website](https://merterbil.com/hush/) · [Why I built it](https://merterbil.com/projects/hush/) · [Release notes](RELEASE_NOTES.md) · [Buy me a coffee](https://ko-fi.com/merterbil)

## What it does

- **Turns each monitor on or off** from the menu bar. Option-click the icon to switch the last one again.
- **Asks before keeping a screen off.** If you don't answer in 10 seconds, it comes back on.
- **Keeps a vertical monitor vertical** when macOS tries to turn it.
- **Makes the volume keys work for a monitor's speakers**, if the monitor accepts volume commands, and shows the level on screen for headphones and other speakers too. You choose how much one press changes the sound.

## Getting a screen back

Click it in the menu, or choose **Wake All Screens**. Hush also wakes your screens when you quit it, and when the last monitor that was on gets unplugged. Logging out or restarting always brings everything back.

## Install

You need an Apple Silicon Mac with macOS 14 or later, and at least two screens.

1. Download the DMG from the [latest release](https://github.com/merbil/hush/releases/latest).
2. Drag Hush onto the Applications folder and open it.
3. macOS says Hush can't be opened because it isn't from an identified developer. Open System Settings, go to Privacy & Security, and click "Open Anyway". You only do this once.
4. For the volume keys, allow Hush under Accessibility when macOS asks. Everything else works without it.

After that Hush updates itself from the menu. It asks GitHub once a day for the latest version, which you can turn off in Settings, and goes online for nothing else.

Hush uses undocumented macOS calls to switch screens, so a macOS update could break it.

## Build

```bash
scripts/build-app.sh   # build/Hush.app and build/hushctl
swift test             # recovery tests, on made-up displays
scripts/make-dmg.sh    # the installer
```

## License

MIT
