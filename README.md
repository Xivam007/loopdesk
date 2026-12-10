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

From the [Releases](../../releases/latest) page, download **one** of the two files (same app):

- **`Loopdesk-<version>.dmg`**: open the disk image, drag **Loopdesk.app** to Applications, then eject it.
- **`Loopdesk-<version>.zip`**: unzip it and move **Loopdesk.app** to Applications.

Release builds are not notarized by Apple yet, so the first time you open Loopdesk macOS says it can't verify the developer. To open it anyway: **right-click Loopdesk.app → Open → Open**, or go to System Settings → Privacy & Security and click **Open Anyway**. You only need to do this once.

### Build from source

Needs Xcode 15 or later (for Swift and the universal build).

```bash
git clone <this repository>
cd loopdesk
./build-app.sh --install   # builds a universal Loopdesk.app, installs it in ~/Applications
open ~/Applications/Loopdesk.app
```

`./build-app.sh` alone only builds into `build/`. `./build-app.sh --release` also makes `build/Loopdesk-<version>.zip` and `.dmg` (each with its SHA-256) for a GitHub release.

## Using it

Open **Loopdesk** from Launchpad, Spotlight or the Dock. The window is Liquid Glass laid over your live wallpaper: the background is your wallpaper itself, softly blurred and moving, and both screens play live. It follows light and dark mode. It has:

- **Playback bar:** **Choose Video…** / **Choose Folder…** (File menu, ⌘O / ⇧⌘O) for one clip or a folder of `.mp4`, `.mov` or `.m4v` files, plus Show in Finder, **Next** (⌘N) and **Pause / Resume** (⌘P).
- **Wallpaper assignments**, two equal panes side by side, with a dial between them:
  - **Home Screen:** the live desktop wallpaper, with its preview, clip name, a **Choose video…** button and a Playing / Paused badge.
  - **The dial** between the two panes links them: click it to switch **Use Home Screen video** on ("Same video", chain icon) or off ("Separate"). Its ring fills as the Home video plays through its loop.
  - **Lock Screen:** what appears when your Mac is locked. Linked, it plays the Home video; unlinked, use **Choose video…** to pick a separate one. **Play live wallpaper while Mac is locked** turns the live lock screen on or off (below).
- **Wallpaper Library:** every wallpaper you've used or added, newest first (up to 60), as a strip of thumbnails. Each tile shows the video's **real** quality (4K / 1440p / 1080p badge, 60 fps, resolution, length) and its format status (e.g. "AV1 · converted"), so a "4K" file name that's really 1080p is obvious. Click a tile to set it as the Home Screen wallpaper; hover for **Set as Lock Screen**; right-click to add it to a playlist, show it in Finder or remove it. **Home** / **Lock** chips mark what's in use. Videos you choose anywhere join automatically; you can also drop videos from Finder onto it or use **Add Videos…**, and search once it grows.
- **GIFs:** a separate section for animated GIFs, apart from the video Library. Add them with **Add GIFs…** or drop them from Finder. Click a tile to set it as the Home Screen wallpaper, hover for **Set as Lock Screen**, or right-click to add it to a playlist. Each GIF is converted once (with ffmpeg) into a smooth, endlessly looping video, so it costs no more power than any other wallpaper. Small pixel-art GIFs are scaled up by a whole number with sharp pixels (a **Sharp ×N** badge shows the factor), never blurred. Tiles animate while you hover over them. Folders chosen with Choose Folder… stay videos only.
- **Videos in <folder>:** a thumbnail grid when you choose a folder with several clips (click one to use it).
- **Settings:** pause on battery power, pause when the desktop is covered, open at login, **hide app from Dock** (Loopdesk keeps running with no Dock icon; open the window from the menu-bar icon, Launchpad or Spotlight), and **Shuffle videos**: Off, every minute, 5, 15 or 30 minutes, every hour, or after each video plays.
- **Shuffle for: Home Screen | Lock Screen** (in Settings): one shuffle interface with two completely separate configurations. Switch it to choose which screen you're editing; each screen keeps its own **Shuffle videos** schedule, **Wallpaper Playlist** (up to 5 videos) and **Random order** setting, saved separately. Changing one never touches the other.
- **Wallpaper Playlist**: add videos with **+ Add Video**, by clicking an empty slot, or by dropping them from Finder; drag tiles to reorder (or right-click → Move Left / Move Right); hover for the remove button. Missing files are marked and skipped.
  - **Home Screen:** click a tile to play it now. The schedule (and Next) steps through the playlist in your order, or randomly. With an empty playlist, Shuffle and Next use the chosen folder.
  - **Lock Screen:** click a tile to make it the lock video. While your Mac is locked, the Loopdesk screen saver rotates through this playlist on the Lock Screen schedule (every N minutes or after each video), in your order or randomly. This applies when "Use Home Screen video" is off and live lock is on; otherwise the playlist is kept as is.

The green window button enters full screen (also Window → Enter Full Screen, ⌃⌘F), including when Loopdesk is hidden from the Dock. Closing the window keeps the wallpaper playing. Click the Dock icon or open the app again to bring it back; quit with ⌘Q to stop the wallpaper. A menu-bar icon gives quick Pause, Next, Choose Video and Lock while the window is closed.

Videos are always muted and fill the screen (edges are cropped to keep the shape). Keep them somewhere other than Desktop, Documents or Downloads, for example `~/Movies/Loopdesk`, or macOS will ask for folder access the first time.

## 4K, 8K and video formats

Loopdesk plays any resolution your Mac can decode: H.264 and HEVC up to 4K and beyond, hardware-decoded (a 4K 60 fps wallpaper uses about 2–3% CPU on an M2 Pro).

Many 4K and 8K downloads, including everything above 1080p from YouTube, are **AV1** or **VP9**. Macs with M1 or M2 chips can't decode AV1, and no Mac decodes VP9 or opens WebM/MKV files. When you choose such a video, Loopdesk converts it once in the background to HEVC with the Mac's hardware encoder, keeping its resolution and frame rate; a progress bar shows in the window (about 30 seconds for a 25-second 4K 60 fps clip). The converted copy goes in `~/Movies/Loopdesk/Converted`; your original is never changed, and the app keeps showing the original's name. On M3 and newer Macs, AV1 plays directly and nothing is converted.

Conversion uses **ffmpeg**, if it's installed (`~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin` or `/usr/bin`; for example `brew install ffmpeg`). Without it, Loopdesk explains which format the video is instead of showing a black wallpaper.

## Live lock screen

macOS only lets Apple's own Aerials move on the lock screen itself, so Loopdesk's live lock screen is its screen saver acting as the lock screen:

1. Loopdesk installs `Loopdesk.saver` in `~/Library/Screen Savers` automatically. Select it once in **System Settings → Wallpaper → Screen Saver…**: scroll to the very bottom of the list, below the Aerials, and choose **Loopdesk**.
2. Keep "Require password after screen saver begins" at **Immediately** (Lock Screen settings).
3. Lock by starting the screen saver: **Lock with Live Wallpaper** (File menu, menu-bar icon, or **⌃⌥⌘L** from any app), a hot corner set to Start Screen Saver, or simply leaving the Mac idle. Your Mac is locked while the lock video plays full screen; any key or click shows the password prompt.

If step 1 or 2 is missing, the Lock Screen card shows an orange hint with a button that opens the right settings. Loopdesk only reads those settings and never changes them. Locking with the lock key or ⌃⌘Q shows macOS's normal lock screen with a still picture; macOS doesn't let apps play video there.

With **Play live wallpaper while Mac is locked** turned off, the Loopdesk screen saver stays black.

Optional: `--lock-image on` sets a full-resolution still of the lock video (its most visible frame) as your Mac's wallpaper picture, which the system lock screen shows; `--lock-image off` restores your previous picture.

## Privacy

Loopdesk makes no network connections and collects nothing. It reads the videos you choose and stores:

- its settings in `~/Library/Preferences/local.loopdesk.plist`
- a copy of the lock video, the lock-screen still and `screensaver.json` in `~/Library/Application Support/Loopdesk/` (the screen saver runs in Apple's sandbox and can only read from there)
- a small log in `~/Library/Logs/Loopdesk.log`

## Testing

Loopdesk has a built-in self-test (107 checks). It drives every feature through the same code as the buttons, uses throwaway settings and a fake wallpaper setter, and leaves your real setup alone:

```bash
scripts/make-test-clips.sh                     # needs ffmpeg; writes test-media/selftest
build/Loopdesk.app/Contents/MacOS/Loopdesk --selftest test-media/selftest
```

It covers the library, playback and looping, wallpaper windows, pick/next, pause, the battery, covered, sleep and user-switch rules, shuffle, thumbnails, saved settings, bad sources, the window UI, the login item, and the lock screen: same-as-home vs separate video, the screen saver's config and video copy, the still being applied and restored, saver install, which screen saver is selected, the lock delay, the live-lock switch, and Lock with Live Wallpaper.

Launch options for scripting: `--video <file>` sets the home video; `--scroll-to-playlist` opens the window scrolled to the playlist; `--lock-image on|off` switches the lock-screen still.

## How it works

| File | Role |
|---|---|
| `Sources/Loopdesk/WallpaperController.swift` | One borderless window per screen at desktop window level (behind Finder icons, on all Spaces, ignores clicks), each with an `AVPlayerLayer` on a shared `AVQueuePlayer` + `AVPlayerLooper`. Rebuilds windows when displays change; tracks pause reasons. |
| `Sources/Loopdesk/AppModel.swift` | Shared state and actions for the window and menus: video source, pickers, thumbnails, pausing, shuffle, login item, lock screen. |
| `Sources/Loopdesk/MainView.swift` | SwiftUI main window. |
| `Sources/Loopdesk/Theme.swift` | The look: Liquid Glass panels, capsules and buttons (system glass on macOS 26+, frosted fallback before), the live blurred wallpaper backdrop, video surfaces, the liquid Home/Lock switch. |
| `Sources/Loopdesk/LibraryView.swift` | Wallpaper Library strip: quality badges, Home/Lock chips, set/assign actions, Finder drop, search. |
| `Sources/Loopdesk/PlaylistView.swift` | Wallpaper Playlist card: numbered tiles, drag to reorder, Finder drop, add/remove. |
| `Sources/Loopdesk/AppDelegate.swift` | App lifecycle, main menu, window on launch/reopen, menu-bar extra. |
| `Sources/Loopdesk/LockScreen.swift` | Lock video copy, `screensaver.json`, lock-screen still and restore, saver install, reading the selected screen saver and lock delay, starting the screen saver. |
| `Saver/LoopdeskSaverView.swift` | The `Loopdesk.saver` screen saver (ScreenSaverView with a looping AVPlayerLayer). |
| `Sources/Loopdesk/VideoCompat.swift` | Detects videos the Mac can't decode (AV1 on M1/M2, VP9, WebM/MKV) and converts them once to hardware HEVC with ffmpeg; maps originals to playable copies. |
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
