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

        let model = AppModel()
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

        // 10. Thumbnails
        for _ in 0..<20 where model.thumbnails.count < model.videos.count { await wait(0.25) }
        check("thumbnails: made for every video", model.thumbnails.count == model.videos.count,
              "\(model.thumbnails.count)/\(model.videos.count)")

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

        model.setLockMode(.sameAsHome)
        check("back to same as home", model.lockMode == .sameAsHome && model.lockVideoName == model.currentVideo?.deletingPathExtension().lastPathComponent)
    }
}
