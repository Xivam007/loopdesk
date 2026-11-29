# Loopdesk

**Free, open-source live video wallpapers for macOS.** Loopdesk plays your own videos as a looping, silent desktop wallpaper on every display, with a separate lock-screen video and a live screen saver that can act as your lock screen.

- Live video wallpaper behind your desktop icons, on all Spaces and every display
- Pick one video or a whole folder, with thumbnails, Next and timed shuffle
- Separate **home screen** and **lock screen** videos
- **Lock with Live Wallpaper** (⌃⌥⌘L): locks your Mac with your lock video playing full screen
- Pauses on battery, under full-screen apps, while displays sleep and when you switch user
- Light on resources: one hardware-decoded player shared by all displays (a 4K clip uses about 1–3% CPU on Apple Silicon)
- No network access, no accounts, no tracking

Requires **macOS 14 Sonoma or later**, on Apple Silicon or Intel.

## Install

### Download

Get `Loopdesk-<version>.zip` from the [Releases](../../releases) page, unzip it and move **Loopdesk.app** to Applications.

Release builds are not notarized by Apple yet, so the first time you open Loopdesk macOS says it can't verify the developer. To open it anyway: **right-click Loopdesk.app → Open → Open**, or go to System Settings → Privacy & Security and click **Open Anyway**. You only need to do this once.

### Build from source

Needs Xcode 15 or later (for Swift and the universal build).

```bash
git clone <this repository>
cd loopdesk
./build-app.sh --install   # builds a universal Loopdesk.app, installs it in ~/Applications
open ~/Applications/Loopdesk.app
```

`./build-app.sh` alone only builds into `build/`. `./build-app.sh --release` also makes `build/Loopdesk-<version>.zip` and its SHA-256 for a GitHub release.

## Using it

Open **Loopdesk** from Launchpad, Spotlight or the Dock. The window has:

- **Choose Video…** / **Choose Folder…** (File menu, ⌘O / ⇧⌘O): one clip, or a folder of `.mp4`, `.mov` or `.m4v` files
- A thumbnail grid of the folder's videos (click one to use it), **Next** (⌘N) and **Pause / Resume** (⌘P)
- Settings: pause on battery power, pause when the desktop is covered, open at login, shuffle every 5 to 60 minutes

Closing the window keeps the wallpaper playing. Click the Dock icon or open the app again to bring it back; quit with ⌘Q to stop the wallpaper. A menu-bar icon gives quick Pause, Next, Choose Video and Lock while the window is closed.

Videos are always muted and fill the screen (edges are cropped to keep the shape). Keep them somewhere other than Desktop, Documents or Downloads, for example `~/Movies/Loopdesk`, or macOS will ask for folder access the first time.

## Lock screen and screen saver

macOS only lets Apple's own Aerials move on the lock screen itself; third-party apps can set a picture there. Loopdesk therefore covers the lock screen in three ways, all using the **lock video** (the same as your home video, or a separate one you choose in the Lock Screen section):

1. **Lock-screen still.** "Show a still of it on the lock screen" sets a full-resolution frame of the lock video as your Mac's wallpaper picture, which the lock screen shows. Loopdesk picks the clip's most visible frame, not a black fade. Turning it off restores your previous picture.
2. **Live screen saver.** The bundled `Loopdesk.saver` plays the lock video when your Mac is idle. Loopdesk installs it in `~/Library/Screen Savers` automatically. Select it in **System Settings → Wallpaper → Screen Saver…**: scroll to the very bottom of the list, below the Aerials, and choose **Loopdesk**.
3. **Live lock screen.** With the Loopdesk screen saver selected and "Require password after screen saver begins" set to **Immediately** (Lock Screen settings), **Lock with Live Wallpaper** (the button, File menu, menu-bar icon, or **⌃⌥⌘L** from any app) starts the screen saver right away. Your Mac is locked while the video plays; any key or click shows the password prompt.

The window shows a checklist for the screen saver and password settings. Loopdesk only reads those settings and never changes them.

## Privacy

Loopdesk makes no network connections and collects nothing. It reads the videos you choose and stores:

- its settings in `~/Library/Preferences/local.loopdesk.plist`
- a copy of the lock video, the lock-screen still and `screensaver.json` in `~/Library/Application Support/Loopdesk/` (the screen saver runs in Apple's sandbox and can only read from there)
- a small log in `~/Library/Logs/Loopdesk.log`

## Testing

Loopdesk has a built-in self-test (54 checks). It drives every feature through the same code as the buttons, uses throwaway settings and a fake wallpaper setter, and leaves your real setup alone:

```bash
scripts/make-test-clips.sh                     # needs ffmpeg; writes test-media/selftest
build/Loopdesk.app/Contents/MacOS/Loopdesk --selftest test-media/selftest
```

It covers the library, playback and looping, wallpaper windows, pick/next, pause, the battery, covered, sleep and user-switch rules, shuffle, thumbnails, saved settings, bad sources, the window UI, the login item, and the lock screen: same-as-home vs separate video, the screen saver's config and video copy, the still being applied and restored, saver install, which screen saver is selected, and the lock delay.

Launch options for scripting: `--video <file>` sets the home video; `--lock-image on|off` switches the lock-screen still.

## How it works

| File | Role |
|---|---|
| `Sources/Loopdesk/WallpaperController.swift` | One borderless window per screen at desktop window level (behind Finder icons, on all Spaces, ignores clicks), each with an `AVPlayerLayer` on a shared `AVQueuePlayer` + `AVPlayerLooper`. Rebuilds windows when displays change; tracks pause reasons. |
| `Sources/Loopdesk/AppModel.swift` | Shared state and actions for the window and menus: video source, pickers, thumbnails, pausing, shuffle, login item, lock screen. |
| `Sources/Loopdesk/MainView.swift` | SwiftUI main window. |
| `Sources/Loopdesk/AppDelegate.swift` | App lifecycle, main menu, window on launch/reopen, menu-bar extra. |
| `Sources/Loopdesk/LockScreen.swift` | Lock video copy, `screensaver.json`, lock-screen still and restore, saver install, reading the selected screen saver and lock delay, starting the screen saver. |
| `Saver/LoopdeskSaverView.swift` | The `Loopdesk.saver` screen saver (ScreenSaverView with a looping AVPlayerLayer). |
| `Sources/Loopdesk/Frames.swift` | Picks the most visible frame of a clip for thumbnails and the lock still. |
| `Sources/Loopdesk/PowerMonitor.swift` | Battery vs AC power notifications (IOKit). |
| `Sources/Loopdesk/HotKey.swift` | System-wide ⌃⌥⌘L shortcut (Carbon `RegisterEventHotKey`, no Accessibility permission needed). |
| `Sources/Loopdesk/Settings.swift`, `Log.swift` | Saved choices and the log file. |
| `Sources/Loopdesk/SelfTest.swift` | The `--selftest` checks. |
| `Resources/Logo.png` → `scripts/make-icns.sh` | The logo, turned into the app icon: `scripts/make-icon-from-image.swift` removes the background, keeps the logo's corner rounding and places it on Apple's 1024 icon grid (`Resources/AppIcon.png`), then `iconutil` builds `Resources/AppIcon.icns` (16–1024 px). The screen saver thumbnails are made from it at build time. |

Loopdesk is original code built on Apple's public frameworks (AppKit, SwiftUI, AVFoundation, ScreenSaver, IOKit, ServiceManagement).

## Not built yet

A truly moving lock screen (needs Apple's private wallpaper-extension frameworks), audio-reactive effects, and a different video per display. Ideas and pull requests are welcome.

## Contributing

Issues and pull requests are welcome. Please run the self-test before sending a change, and keep the app free of network access and tracking.

## License

[MIT](LICENSE)
