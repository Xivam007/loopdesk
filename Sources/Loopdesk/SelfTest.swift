import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// `Loopdesk --selftest <folder-with-test-clips>`
/// Exercises every feature through the same AppModel the window and menus use,
/// with a throwaway settings domain, then prints PASS/FAIL lines and exits (status 1 on any failure).
/// The folder must hold at least 3 short clips (.mp4/.mov/.m4v) plus any non-video file.
final class SelfTestDelegate: NSObject, NSApplicationDelegate {
    static var saverLaunches = 0
    private var passed = 0
    private var failed: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest"), i + 1 < args.count else {
            print("usage: Loopdesk --selftest <folder>"); exit(2)
        }
        let folder = args[i + 1]
        Log.enabled = false
        Task { @MainActor in
            await self.run(folder: folder)
            print("\nRESULT: \(self.passed) passed, \(self.failed.count) failed")
            self.failed.forEach { print("  FAILED: \($0)") }
            exit(self.failed.isEmpty ? 0 : 1)
        }
    }

    private func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok { passed += 1; print("PASS  \(name)\(detail.isEmpty ? "" : "  (\(detail))")") }
        else { failed.append(name); print("FAIL  \(name)\(detail.isEmpty ? "" : "  (\(detail))")") }
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    @MainActor
    private func run(folder: String) async {
        // Throwaway settings, so the real app's choices are untouched.
        let suite = "local.loopdesk.selftest"
        UserDefaults().removePersistentDomain(forName: suite)
        Settings.d = UserDefaults(suiteName: suite)!
        Settings.sourcePath = folder
        Settings.pauseOnBattery = false
        Settings.pauseWhenCovered = false

        // Lock-screen side: temp folders and a fake wallpaper setter, so nothing real changes.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("loopdesk-selftest-\(getpid())")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        LockScreenManager.baseDir = tmp.appendingPathComponent("support")
        LockScreenManager.saverInstallDir = tmp.appendingPathComponent("Screen Savers")
        var applied: [String] = []
        LockScreenManager.applyDesktopImage = { url, _ in applied.append(url.path) }
        // Never start the real screen saver (it would lock this Mac): count launches instead.
        LockScreenManager.launchScreenSaver = { SelfTestDelegate.saverLaunches += 1 }

        VideoCompat.convertedDir = tmp.appendingPathComponent("converted")
        let model = AppModel()
        model.alertsEnabled = false
        let wp = model.wallpaper
        let player = wp.player

        // 1. Library loading
        let expected = try! FileManager.default.contentsOfDirectory(atPath: folder)
            .filter { Settings.videoExtensions.contains(($0 as NSString).pathExtension.lowercased()) }.count
        check("folder: only video files listed", model.videos.count == expected && expected >= 3,
              "\(model.videos.count) of \(expected) videos")
        let names = model.videos.map(\.lastPathComponent)
        check("folder: sorted by name", names == names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        check("folder: first video shown on load", model.currentVideo == model.videos.first)

        // 2. Playback
        await wait(1.5)
        let t1 = player.currentTime().seconds
        check("playback: playing with no pause reasons", wp.isPlaying && player.rate > 0, "rate \(player.rate)")
        check("playback: muted", player.isMuted)
        check("playback: time advances", t1 > 0.5, String(format: "t=%.2fs", t1))
        if let asset = player.currentItem?.asset, let dur = try? await asset.load(.duration).seconds, dur.isFinite {
            await wait(dur + 0.8)
            let t2 = player.currentTime().seconds
            check("playback: loops after the clip ends", wp.isPlaying && t2 < dur,
                  String(format: "clip %.1fs, now at %.2fs", dur, t2))
        }

        // 3. Wallpaper windows
        let screens = NSScreen.screens
        check("windows: one per display", wp.windows.count == screens.count, "\(wp.windows.count) window(s), \(screens.count) display(s)")
        let desktopLevel = Int(CGWindowLevelForKey(.desktopWindow))
        check("windows: at desktop level, click-through, on all Spaces",
              wp.windows.allSatisfy { $0.level.rawValue == desktopLevel && $0.ignoresMouseEvents && $0.collectionBehavior.contains(.canJoinAllSpaces) })
        check("windows: cover each display", zip(wp.windows, screens).allSatisfy { $0.frame == $1.frame })
        check("windows: share one player (one decoder)", wp.windows.allSatisfy { $0.playerLayer.player === player })
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await wait(0.3)
        check("windows: rebuilt after display change", wp.windows.count == NSScreen.screens.count && wp.windows.allSatisfy { $0.isVisible })

        // 4. Picking, next
        let target = model.videos[2]
        model.pick(target)
        await wait(0.5)
        check("pick: clicking a tile switches video", model.currentVideo == target && wp.isPlaying)
        var distinct = true
        for _ in 0..<5 {
            let before = model.currentVideo
            model.nextVideo()
            if model.currentVideo == before { distinct = false }
        }
        check("next: always moves to a different video", distinct)
        check("status text names the clip", model.statusText.hasPrefix("Playing: ") &&
              model.statusText.contains(model.currentVideo!.deletingPathExtension().lastPathComponent), model.statusText)

        // 5. Pause / resume
        model.togglePause()
        await wait(0.3)
        check("pause: stops playback", !wp.isPlaying && player.rate == 0 && model.statusText.contains("by you"), model.statusText)
        model.togglePause()
        await wait(0.3)
        check("resume: playback restarts", wp.isPlaying && player.rate > 0)

        // 6. Battery rule
        wp.setPaused(true, reason: .battery)                 // what PowerMonitor does when unplugged
        check("battery: pauses when unplugged (setting on)", !wp.isPlaying && model.statusText.contains("on battery"))
        model.pauseOnBattery = false                         // turning the setting off clears it
        check("battery: setting off resumes", wp.isPlaying || PowerMonitor.isOnBattery())
        model.pauseOnBattery = true
        check("battery: setting on while plugged in keeps playing", wp.isPlaying == !PowerMonitor.isOnBattery(),
              "on battery now: \(PowerMonitor.isOnBattery())")
        model.pauseOnBattery = false

        // 7. Covered rule
        model.pauseWhenCovered = true
        await wait(0.2)
        let visible = wp.windows.contains { $0.occlusionState.contains(.visible) }
        check("covered: pauses only when no wallpaper is visible", wp.isPlaying == visible, "visible: \(visible)")
        model.pauseWhenCovered = false
        check("covered: setting off never pauses", !wp.pauseReasons.contains(.covered))

        // 8. Sleep / user switch
        let ws = NSWorkspace.shared.notificationCenter
        ws.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        check("sleep: pauses while displays sleep", !wp.isPlaying && wp.pauseReasons.contains(.asleep))
        ws.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        check("sleep: resumes on wake", wp.isPlaying)
        ws.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        check("user switch: pauses when switched away", !wp.isPlaying)
        ws.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        check("user switch: resumes on return", wp.isPlaying)

        // 9. Shuffle timer
        model.shuffleMinutes = 5
        check("shuffle: 5-minute timer running", model.shuffleTimer?.isValid == true && model.shuffleTimer?.timeInterval == 300)
        model.shuffleMinutes = 0
        check("shuffle: off stops the timer", model.shuffleTimer == nil)

        // 9b. Hide app from Dock (records the request instead of changing this test's Dock state)
        var dockRequests: [Bool] = []
        model.onHideFromDockChange = { dockRequests.append($0) }
        model.hideFromDock = true
        model.hideFromDock = false
        check("hide from Dock: switching asks the app to hide then show its Dock icon", dockRequests == [true, false])
        check("hide from Dock: setting saved", Settings.d.object(forKey: "hideFromDock") as? Bool == false)
        model.onHideFromDockChange = nil

        // 9c. Wallpaper Playlist
        model.playlist.forEach { model.removeFromPlaylist($0) }
        let clips = Array(model.videos.prefix(3))
        let extraDir = FileManager.default.temporaryDirectory.appendingPathComponent("loopdesk-playlist-\(getpid())")
        try? FileManager.default.createDirectory(at: extraDir, withIntermediateDirectories: true)
        let extras = (1...3).map { extraDir.appendingPathComponent("extra-\($0).mp4") }
        for e in extras { try? FileManager.default.copyItem(at: clips[0], to: e) }
        let notVideo = URL(fileURLWithPath: folder).appendingPathComponent("notes.txt")
        check("playlist: adds videos, skips non-videos and duplicates",
              model.addToPlaylist(clips + [notVideo, clips[0]]) == 3 && model.playlist == clips)
        check("playlist: stops at 5 videos", model.addToPlaylist(extras) == 2 && model.playlist.count == 5 && model.playlistIsFull)
        check("playlist: saved in order", Settings.playlistPaths == model.playlist.map(\.path))
        let first = model.playlist[0]
        model.movePlaylistItem(first, to: 2)
        check("playlist: drag reorder moves an item", model.playlist[2] == first && model.playlist.count == 5)
        model.movePlaylistItem(first, to: 0)

        model.playlistRandom = false
        let list = model.playlist
        model.pick(list[0]); model.nextVideo()
        check("playlist: Next plays the next video in order", model.currentVideo == list[1])
        model.pick(list[4]); model.nextVideo()
        check("playlist: wraps from the last video to the first", model.currentVideo == list[0])

        try? FileManager.default.removeItem(at: list[3])                  // a temp copy goes missing
        model.pick(list[2]); model.nextVideo()
        check("playlist: skips a missing file", model.currentVideo == list[4] && !model.playablePlaylist.contains(list[3]))

        model.playlistRandom = true
        var randomOK = true
        for _ in 0..<6 {
            let before = model.currentVideo
            model.nextVideo()
            if model.currentVideo == before || !model.playablePlaylist.contains(model.currentVideo!) { randomOK = false }
        }
        check("playlist: random order always picks another playlist video", randomOK)
        model.playlistRandom = false

        model.removeFromPlaylist(list[3])
        check("playlist: remove", model.playlist.count == 4 && !model.playlist.contains(list[3]))

        // Schedules
        model.shuffleMinutes = 1
        check("shuffle: every-minute timer", model.shuffleTimer?.timeInterval == 60)
        model.shuffleMinutes = Settings.afterEachVideo
        check("shuffle: after each video uses no timer", model.shuffleTimer == nil)
        let order = model.playablePlaylist
        model.pick(order[0])
        var advanced = false
        for _ in 0..<40 where !advanced { await wait(0.1); advanced = model.currentVideo == order[1] }
        check("shuffle: after each video moves on when the clip finishes", advanced,
              "now \(model.currentVideo?.lastPathComponent ?? "nil")")
        model.shuffleMinutes = 0

        // Restart resumes a playlist video that isn't in the chosen folder
        let outside = extras[1]
        if FileManager.default.fileExists(atPath: outside.path) {
            model.addToPlaylist([outside])
            model.pick(outside)
            let resumed = AppModel()                       // what a relaunch reads from settings
            resumed.alertsEnabled = false
            check("restart: resumes the playlist video that was playing", resumed.currentVideo == outside)
            resumed.wallpaper.clearVideo()
        }
        model.playlist.forEach { model.removeFromPlaylist($0) }
        model.addToPlaylist([clips[0]])
        model.pick(clips[0])
        check("playlist: one video that's already playing leaves Next with nothing to do", !model.canGoNext)
        model.playlist.forEach { model.removeFromPlaylist($0) }
        check("playlist: empty playlist falls back to the folder for Next", model.canGoNext == (model.videos.count > 1))
        try? FileManager.default.removeItem(at: extraDir)

        // 9d. Wallpaper Library
        let q = AppModel.qualityLabel
        check("library: quality labels (8K / 4K / 1440p / 1080p / 720p, portrait too)",
              q(7680, 4320) == "8K" && q(3840, 2160) == "4K" && q(3840, 1608) == "4K" && q(2560, 1440) == "1440p" &&
              q(1920, 1080) == "1080p" && q(1080, 1920) == "1080p" && q(1280, 720) == "720p" && q(640, 360) == "SD")
        let lib = model.videos
        model.pick(lib[1])
        check("library: videos you use are added automatically", model.library.contains(lib[1]))
        model.library.forEach { model.removeFromLibrary($0) }
        model.addToLibrary([lib[0]])
        model.addToLibrary([lib[1], lib[2], lib[0], notVideo])
        check("library: newest first, no duplicates, videos only", model.library == [lib[1], lib[2], lib[0]])
        check("library: saved", Settings.libraryPaths == model.library.map(\.path))
        model.removeFromLibrary(lib[2])
        check("library: remove", model.library == [lib[1], lib[0]])
        let fakes = (0..<70).map { URL(fileURLWithPath: "/tmp/loopdesk-fake-\($0).mp4") }
        model.addToLibrary(fakes)
        check("library: keeps the newest 60", model.library.count == AppModel.libraryLimit && model.library.first == fakes[0])
        fakes.forEach { model.removeFromLibrary($0) }
        model.addToLibrary([lib[0], lib[1], lib[2]])
        for _ in 0..<40 where model.videoInfo[lib[0]] == nil { await wait(0.1) }
        let info = model.videoInfo[lib[0]]
        check("library: reads real resolution, fps and length",
              info?.width == 1280 && info?.height == 720 && info?.quality == "720p" && Int(info?.fps ?? 0) == 30 &&
              abs((info?.duration ?? 0) - 2) < 0.2 && info?.unsupportedFormat == nil,
              info.map { "\($0.width)×\($0.height) \($0.quality) \(Int($0.fps)) fps \(String(format: "%.1f", $0.duration)) s" } ?? "nil")
        model.setHomeVideo(lib[2])
        check("library: Set as Home Screen makes it the wallpaper",
              model.currentVideo == lib[2] && Settings.sourcePath == lib[2].path)
        model.useSource(folder)                              // back to the test folder for later checks
        check("library: test folder restored", model.videos.count == lib.count)

        // 10. Thumbnails
        func missingThumbs() -> Int { model.videos.filter { model.thumbnails[$0] == nil }.count }
        for _ in 0..<20 where missingThumbs() > 0 { await wait(0.25) }
        check("thumbnails: made for every video", missingThumbs() == 0,
              "\(model.videos.count - missingThumbs())/\(model.videos.count)")

        // 11. Saved settings
        check("settings: saved and read back", Settings.d.string(forKey: "currentVideoPath") == model.currentVideo?.path &&
              Settings.d.object(forKey: "pauseOnBattery") as? Bool == false)

        // 12. Single file and bad sources
        let single = model.videos[0]
        Settings.sourcePath = single.path
        check("single file: listed as the only video", Settings.videosInSource() == [single])
        let other = (try! FileManager.default.contentsOfDirectory(atPath: folder))
            .first { !Settings.videoExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        if let other {
            Settings.sourcePath = (folder as NSString).appendingPathComponent(other)
            check("non-video file: ignored", Settings.videosInSource().isEmpty)
        }
        Settings.sourcePath = "/nonexistent/loopdesk"
        check("missing folder: handled without crashing", Settings.videosInSource().isEmpty)
        wp.clearVideo()
        check("no video: paused with 'No video chosen'", !wp.isPlaying && model.statusText == "No video chosen")

        // 13. Window UI renders
        Settings.sourcePath = folder
        model.pick(model.videos[0])
        let host = NSHostingController(rootView: MainView(model: model))
        host.view.frame = NSRect(x: 0, y: 0, width: 720, height: 680)
        host.view.layoutSubtreeIfNeeded()
        check("main window: view lays out", host.view.fittingSize.width > 0)

        // 14. Login item (read only; your real setting is not changed)
        let status = SMAppService.mainApp.status
        check("login item: status readable", [.enabled, .notRegistered, .requiresApproval, .notFound].contains(status),
              "status raw \(status.rawValue)")

        // 15. Lock screen + screen saver
        await lockTests(model: model, applied: { applied }, resetApplied: { applied = [] })

        // 16. Videos the Mac can't play (AV1 / VP9 / WebM) → converted copies
        await compatTests(model: model, tmp: tmp)

        // 17. GIFs section
        await gifTests(model: model, tmp: tmp)

        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    @MainActor
    private func lockTests(model: AppModel, applied: () -> [String], resetApplied: () -> Void) async {
        let lock = model.lock
        let config = LockScreenManager.baseDir.appendingPathComponent("screensaver.json")
        func configVideo() -> String? {
            guard let data = try? Data(contentsOf: config),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return json["video"] as? String
        }
        func size(_ p: String) -> Int { (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? Int) ?? -1 }

        // Screen saver install (only when running from the .app, which carries Loopdesk.saver)
        if LockScreenManager.bundledSaver != nil {
            check("saver: installed from the app bundle", lock.saverInstalled &&
                  Bundle(url: LockScreenManager.installedSaver)?.principalClass != nil)
        } else {
            print("SKIP  saver install (run the self-test from Loopdesk.app to include it)")
        }

        // Same as home: lock follows the home video
        model.setLockMode(.sameAsHome)
        let homeA = model.videos[0], homeB = model.videos[1], lockC = model.videos[2]
        model.pick(homeA)
        await wait(0.3)
        check("same as home: saver plays the home video",
              configVideo().map { size($0) == size(homeA.path) } == true && model.lockVideoName == homeA.deletingPathExtension().lastPathComponent,
              model.lockVideoName ?? "nil")
        model.pick(homeB)
        await wait(0.3)
        check("same as home: follows when the home video changes",
              configVideo().map { size($0) == size(homeB.path) } == true && model.lockVideoName == homeB.deletingPathExtension().lastPathComponent)

        // Separate: lock keeps its own video
        model.setLockVideo(lockC)
        await wait(0.3)
        check("separate: saver plays the lock video, home unchanged",
              configVideo().map { size($0) == size(lockC.path) } == true && model.currentVideo == homeB && model.lockMode == .separate)
        model.pick(homeA)
        await wait(0.3)
        check("separate: changing home leaves lock alone",
              configVideo().map { size($0) == size(lockC.path) } == true && model.lockVideoName == lockC.deletingPathExtension().lastPathComponent)
        check("saver config: points at a readable copy outside protected folders",
              configVideo().map { $0.hasPrefix(LockScreenManager.baseDir.path) && FileManager.default.isReadableFile(atPath: $0) } == true)

        // Lock-screen still
        resetApplied()
        model.setLockImageEnabled(true)
        for _ in 0..<40 where applied().isEmpty { await wait(0.1) }
        let still = applied().last
        check("lock still: applied to the wallpaper picture", still?.contains("lock-still-") == true, still ?? "nothing applied")
        if let still, let img = NSImage(contentsOfFile: still), let rep = img.representations.first {
            check("lock still: full-resolution frame of the lock video", rep.pixelsWide >= 1280, "\(rep.pixelsWide)×\(rep.pixelsHigh)")
        }
        resetApplied()
        model.setLockImageEnabled(false)
        check("lock still off: previous picture restored", applied().count == NSScreen.screens.count && applied().allSatisfy { !$0.contains("lock-still-") },
              applied().first ?? "nothing restored")

        // Race: on then immediately off must not leave the still behind
        model.setLockImageEnabled(true)
        model.setLockImageEnabled(false)
        resetApplied()
        await wait(1.5)
        check("lock still: quick on/off leaves no late still", !applied().contains { $0.contains("lock-still-") })

        // Which screen saver is selected (parsed from sample wallpaper-store files)
        func store(idle: [String: Any], desktop: [String: Any]? = nil) -> URL {
            var all: [String: Any] = ["Idle": ["Content": ["Choices": [idle]]]]
            if let desktop { all["Desktop"] = ["Content": ["Choices": [desktop]]] }
            let url = LockScreenManager.baseDir.appendingPathComponent("store-\(UUID().uuidString).plist")
            let data = try! PropertyListSerialization.data(fromPropertyList: ["AllSpacesAndDisplays": all], format: .binary, options: 0)
            try! data.write(to: url)
            return url
        }
        let otherApp: [String: Any] = ["Provider": "example.wallpapers.wallpaper-extension",
                                        "Files": [["relative": "file:///Users/x/Library/Containers/example.wallpapers/v.mov"]],
                                        "Configuration": Data("C7E4".utf8)]
        let loopSaver: [String: Any] = ["Provider": "com.apple.wallpaper.choice.screen-saver",
                                        "Files": [["relative": "file:///Users/x/Library/Screen%20Savers/Loopdesk.saver/"]]]
        let lockStillDesktop: [String: Any] = ["Provider": "com.apple.wallpaper.choice.image",
                                               "Files": [["relative": "file:///Users/x/Library/Application%20Support/Loopdesk/lock-still-1.png"]]]
        let c1 = LockScreenManager.readSaverChoice(store: store(idle: otherApp))
        check("saver choice: another app detected, not Loopdesk", !c1.loopdeskSelected && c1.currentName == "Example", c1.currentName ?? "nil")
        let c2 = LockScreenManager.readSaverChoice(store: store(idle: loopSaver))
        check("saver choice: Loopdesk detected", c2.loopdeskSelected && c2.currentName == "Loopdesk")
        let c3 = LockScreenManager.readSaverChoice(store: store(idle: otherApp, desktop: lockStillDesktop))
        check("saver choice: lock still on the desktop doesn't count as the saver", !c3.loopdeskSelected)
        // Per-display store (all-displays entry empty): the newest entry wins over stale Space entries
        let perDisplay: [String: Any] = [
            "AllSpacesAndDisplays": "$null",
            "Spaces": ["OLD-SPACE": ["Default": ["Idle": ["LastSet": Date(timeIntervalSince1970: 1_000),
                                                           "Content": ["Choices": [otherApp]]]]]],
            "Displays": ["DISPLAY-1": ["Idle": ["LastSet": Date(timeIntervalSince1970: 2_000),
                                                "Content": ["Choices": [loopSaver]]]]],
        ]
        let perDisplayURL = LockScreenManager.baseDir.appendingPathComponent("store-per-display.plist")
        try! PropertyListSerialization.data(fromPropertyList: perDisplay, format: .binary, options: 0).write(to: perDisplayURL)
        check("saver choice: newest per-display entry wins over stale ones",
              LockScreenManager.readSaverChoice(store: perDisplayURL).loopdeskSelected)
        let real = LockScreenManager.readSaverChoice()
        check("saver choice: your real setting is readable", real.currentName != nil, "current: \(real.currentName ?? "nil")")

        // Lock delay parsing (sysadminctl output) and the live read
        check("lock delay: parses immediate / seconds / off",
              LockScreenManager.parseLockDelay("screenLock delay is immediate") == .immediate &&
              LockScreenManager.parseLockDelay("screenLock delay is 300 seconds") == .seconds(300) &&
              LockScreenManager.parseLockDelay("screenLock is off") == .off)
        let delay = LockScreenManager.readLockDelay()
        check("lock delay: your real setting is readable", delay != .unknown, "\(delay)")
        check("screen saver engine present", FileManager.default.fileExists(atPath: LockScreenManager.screenSaverEngine.path))

        // "Play live wallpaper while Mac is locked" (saver config) and Lock with Live Wallpaper
        func configJSON() -> [String: Any]? {
            guard let data = try? Data(contentsOf: config) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        model.liveLockEnabled = false
        check("live lock off: screen saver gets no video (stays black)",
              configJSON()?["enabled"] as? Bool == false && configJSON()?["video"] == nil)
        model.liveLockEnabled = true
        check("live lock on: screen saver gets the lock video",
              configJSON()?["enabled"] as? Bool == true && configVideo() != nil)
        check("live lock: setting saved", Settings.d.object(forKey: "liveLockEnabled") as? Bool == true)
        let realStore = LockScreenManager.wallpaperStore
        LockScreenManager.wallpaperStore = store(idle: loopSaver)
        SelfTestDelegate.saverLaunches = 0
        check("lock now: starts the screen saver when Loopdesk is selected", model.lockNow() && SelfTestDelegate.saverLaunches == 1)
        LockScreenManager.wallpaperStore = store(idle: otherApp)
        check("lock now: refuses when another app's saver is selected", !model.lockNow() && SelfTestDelegate.saverLaunches == 1)
        LockScreenManager.wallpaperStore = realStore
        model.refreshLock()

        // Home vs Lock shuffle: two independent configurations behind one interface
        let v = model.videos                                         // 3 test clips
        model.playlist(for: .home).forEach { model.removeFromPlaylist($0, for: .home) }
        model.playlist(for: .lock).forEach { model.removeFromPlaylist($0, for: .lock) }
        model.shuffleMinutes = 0; model.lockShuffleMinutes = 0
        model.playlistRandom = false; model.lockPlaylistRandom = false
        model.addToPlaylist([v[0], v[1]], for: .home)
        model.addToPlaylist([v[2], v[1], v[0]], for: .lock)
        check("isolation: each screen keeps its own playlist",
              model.playlist(for: .home) == [v[0], v[1]] && model.playlist(for: .lock) == [v[2], v[1], v[0]])
        model.movePlaylistItem(v[2], to: 2, for: .lock)
        model.removeFromPlaylist(v[1], for: .home)
        check("isolation: reordering / removing on one screen leaves the other alone",
              model.playlist(for: .lock) == [v[1], v[0], v[2]] && model.playlist(for: .home) == [v[0]])
        model.setShuffleMinutes(5, for: .lock)
        model.setRandom(true, for: .home)
        check("isolation: schedules and random order are separate",
              model.shuffleMinutes(for: .lock) == 5 && model.shuffleMinutes(for: .home) == 0 && model.shuffleTimer == nil &&
              model.isRandom(for: .home) && !model.isRandom(for: .lock))
        check("isolation: saved under separate keys",
              Settings.playlistPaths == [v[0].path] && Settings.lockPlaylistPaths == [v[1], v[0], v[2]].map(\.path) &&
              Settings.lockShuffleMinutes == 5 && Settings.shuffleMinutes == 0)
        model.setRandom(false, for: .home)
        model.shuffleTarget = .lock
        check("interface: switching screens is remembered without changing either config",
              Settings.shuffleTarget == "lock" && model.playlist(for: .home) == [v[0]] && model.playlist(for: .lock).count == 3)
        model.shuffleTarget = .home

        // Lock playlist → screen saver
        let homeBefore = model.currentVideo
        model.playFromPlaylist(v[0], for: .lock)                      // click a lock tile
        check("lock tile: becomes the lock video, desktop unchanged",
              model.currentVideo(for: .lock) == v[0] && model.lockMode == .separate && model.currentVideo == homeBefore)
        let pl = configJSON()?["playlist"] as? [String] ?? []
        check("saver config: lock playlist and schedule (every 5 min, in order)",
              pl.count == 3 && configJSON()?["intervalMinutes"] as? Int == 5 && configJSON()?["afterEach"] as? Bool == false &&
              configJSON()?["random"] as? Bool == false && pl.allSatisfy { FileManager.default.fileExists(atPath: $0) })
        check("saver config: lock order preserved and starts on the lock video",
              pl.map { URL(fileURLWithPath: $0).lastPathComponent.hasSuffix(v[1].lastPathComponent) }.first == true &&
              (configJSON()?["video"] as? String).map { pl.contains($0) && $0.hasSuffix(v[0].lastPathComponent) } == true)
        model.lockShuffleMinutes = Settings.afterEachVideo
        model.lockPlaylistRandom = true
        check("saver config: after each video + random order",
              configJSON()?["afterEach"] as? Bool == true && configJSON()?["intervalMinutes"] as? Int == 0 &&
              configJSON()?["random"] as? Bool == true)
        model.lockShuffleMinutes = 0
        let copiesDir = LockScreenManager.baseDir.appendingPathComponent("lock-playlist")
        check("saver config: schedule Off sends no playlist and removes the copies",
              configJSON()?["playlist"] == nil &&
              ((try? FileManager.default.contentsOfDirectory(atPath: copiesDir.path)) ?? []).isEmpty)
        model.lockShuffleMinutes = 5
        model.setLockMode(.sameAsHome)
        check("saver config: no lock rotation while the lock screen uses the home video", configJSON()?["playlist"] == nil)
        lock.separateSourcePath = nil
        model.setLockMode(.separate)
        check("lock source: falls back to the first lock-playlist video", model.currentVideo(for: .lock) == v[1])
        model.lockShuffleMinutes = 0; model.lockPlaylistRandom = false
        model.playlist(for: .home).forEach { model.removeFromPlaylist($0, for: .home) }
        model.playlist(for: .lock).forEach { model.removeFromPlaylist($0, for: .lock) }

        model.setLockMode(.sameAsHome)
        check("back to same as home", model.lockMode == .sameAsHome && model.lockVideoName == model.currentVideo?.deletingPathExtension().lastPathComponent)
    }

    @MainActor
    private func gifTests(model: AppModel, tmp: URL) async {
        guard let ffmpeg = VideoCompat.ffmpegPath else { print("SKIP  GIF tests (ffmpeg not installed)"); return }
        let dir = tmp.appendingPathComponent("gifs"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let gif = dir.appendingPathComponent("pixel cat.gif")
        let p = Process(); p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=64x40:rate=10", "-t", "1.2", "-loop", "0", gif.path]
        try? p.run(); p.waitUntilExit()
        let fmt = await VideoCompat.unsupportedFormat(gif)
        check("gif: detected as GIF", Settings.isGIF(gif) && fmt == "GIF", fmt ?? "nil")
        let info = VideoCompat.gifInfo(gif)
        check("gif: real size, frames and length", info?.width == 64 && info?.height == 40 && (info?.frames ?? 0) >= 10 && abs((info?.duration ?? 0) - 1.2) < 0.15,
              "\(info?.width ?? 0)x\(info?.height ?? 0), \(info?.frames ?? 0) frames, \(String(format: "%.2f", info?.duration ?? 0)) s")
        check("gif: small pixel-art GIFs scale up by a whole number, normal ones don't", VideoCompat.gifScale(width: 64, height: 40) == 27
              && VideoCompat.gifScale(width: 1920, height: 1080) == 1 && VideoCompat.gifScale(width: 800, height: 450) == 1
              && VideoCompat.gifScale(width: 200, height: 120) == 9)
        let libraryBefore = model.library
        model.addToLibrary([gif])
        check("gif: kept out of the video Library", model.library == libraryBefore)
        check("gif: listed in the GIFs section", model.gifs.first == gif && Settings.gifPaths.first == gif.path)
        for _ in 0..<120 where !VideoCompat.hasPlayableCopy(gif) { await wait(0.25) }
        let copy = VideoCompat.playableURL(gif)
        var size = CGSize.zero
        if let t = try? await AVURLAsset(url: copy).loadTracks(withMediaType: .video).first { size = (try? await t.load(.naturalSize)) ?? .zero }
        let copyFormat = await VideoCompat.unsupportedFormat(copy)
        check("gif: converted once to a playable looping video", copy != gif && copyFormat == nil)
        check("gif: pixel art scaled up sharp (×27 → 1728×1080)", size == CGSize(width: 1728, height: 1080), "\(Int(size.width))x\(Int(size.height))")
        model.setHomeVideo(gif)
        await wait(1.0)
        check("gif: plays as the Home Screen wallpaper", model.currentVideo == gif)
        let mixed = dir.appendingPathComponent("folder"); try? FileManager.default.createDirectory(at: mixed, withIntermediateDirectories: true)
        try? FileManager.default.copyItem(at: gif, to: mixed.appendingPathComponent("a.gif"))
        try? FileManager.default.copyItem(at: model.library.first ?? gif, to: mixed.appendingPathComponent("b.mp4"))
        let saved = Settings.sourcePath; Settings.sourcePath = mixed.path
        check("gif: folders of videos skip GIFs", Settings.videosInSource().map(\.lastPathComponent) == ["b.mp4"])
        Settings.sourcePath = saved
        model.removeGIF(gif)
        check("gif: removed from the GIFs section", !model.gifs.contains(gif))
    }

    @MainActor
    private func compatTests(model: AppModel, tmp: URL) async {
        guard let ffmpeg = VideoCompat.ffmpegPath else {
            print("SKIP  conversion tests (ffmpeg not installed)")
            return
        }
        let dir = tmp.appendingPathComponent("compat")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func make(_ name: String, _ codecArgs: [String]) -> URL {
            let out = dir.appendingPathComponent(name)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=1280x720:rate=30", "-t", "1.5"] + codecArgs + [out.path]
            try? p.run(); p.waitUntilExit()
            return out
        }
        let av1a = make("av1-a.mp4", ["-c:v", "libsvtav1", "-preset", "12", "-pix_fmt", "yuv420p"])
        let av1b = make("av1-b.mp4", ["-c:v", "libsvtav1", "-preset", "12", "-pix_fmt", "yuv420p"])
        let av1c = make("av1-c.mp4", ["-c:v", "libsvtav1", "-preset", "12", "-pix_fmt", "yuv420p"])
        let vp9 = make("vp9.webm", ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8"])
        let h264 = model.videos[0]

        let fAV1 = await VideoCompat.unsupportedFormat(av1a)
        let fWebM = await VideoCompat.unsupportedFormat(vp9)
        let fH264 = await VideoCompat.unsupportedFormat(h264)
        let av1Native = fAV1 == nil                        // M3 and newer decode AV1 themselves
        check("compat: detects AV1 (or plays it natively on M3+)", fAV1 == "AV1" || av1Native, fAV1 ?? "native")
        check("compat: detects WebM", fWebM == "WebM", fWebM ?? "nil")
        check("compat: H.264 needs nothing", fH264 == nil)

        // Direct conversion keeps resolution and is playable
        if let copy = try? await VideoCompat.convert(vp9, progress: { _ in }) {
            let size = try? await AVURLAsset(url: copy).loadTracks(withMediaType: .video).first?.load(.naturalSize)
            let playable = await VideoCompat.unsupportedFormat(copy) == nil
            check("convert: WebM/VP9 → playable HEVC, resolution kept",
                  playable && size == CGSize(width: 1280, height: 720) && VideoCompat.playableURL(vp9) == copy,
                  "\(size.map { "\(Int($0.width))×\(Int($0.height))" } ?? "?")")
        } else {
            check("convert: WebM/VP9 → playable HEVC, resolution kept", false, "conversion failed")
        }

        if !av1Native {
            // Picking an AV1 video converts it automatically and plays the copy under the original name
            model.pick(av1b)
            for _ in 0..<200 where !(VideoCompat.hasPlayableCopy(av1b) && model.conversion == nil) { await wait(0.1) }
            await wait(0.3)
            let playing = (model.wallpaper.player.currentItem?.asset as? AVURLAsset)?.url
            check("auto-convert: AV1 wallpaper converts and plays the copy",
                  VideoCompat.hasPlayableCopy(av1b) && playing == VideoCompat.playableURL(av1b))
            check("auto-convert: the app keeps the original name", model.currentVideo == av1b)
            check("auto-convert: thumbnail made from the copy", model.thumbnail(for: av1b) != nil || {
                return false }())

            // Lock video: the screen saver gets a playable copy
            model.setLockVideo(av1c)
            for _ in 0..<200 where !(VideoCompat.hasPlayableCopy(av1c) && model.conversion == nil) { await wait(0.1) }
            await wait(0.3)
            let cfg = LockScreenManager.baseDir.appendingPathComponent("screensaver.json")
            let video = (try? JSONSerialization.jsonObject(with: Data(contentsOf: cfg)) as? [String: Any])?["video"] as? String
            let lockPlayable = video.map { URL(fileURLWithPath: $0) }
            let lockOK: Bool
            if let lockPlayable { lockOK = await VideoCompat.unsupportedFormat(lockPlayable) == nil } else { lockOK = false }
            check("auto-convert: lock screen saver gets a playable copy", lockOK)
            model.setLockMode(.sameAsHome)
            model.pick(h264)
        }

        // No ffmpeg: clear message instead of a black wallpaper
        let saved = VideoCompat.ffmpegCandidates
        VideoCompat.ffmpegCandidates = []
        let fresh = make("vp9-fresh.webm", ["-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8"])
        model.ensurePlayable(fresh)
        for _ in 0..<50 where model.lastNotice == nil { await wait(0.1) }
        check("no ffmpeg: explains instead of showing black", model.lastNotice?.contains("can't play on this Mac") == true,
              model.lastNotice ?? "nil")
        VideoCompat.ffmpegCandidates = saved
        _ = av1a
    }
}
