import AppKit
import AVFoundation

/// A borderless window that sits at desktop level (behind Finder's icons) on one screen.
final class WallpaperWindow: NSWindow {
    let playerLayer = AVPlayerLayer()

    init(screen: NSScreen, player: AVPlayer) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        title = "Loopdesk wallpaper"

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = CALayer()
        view.layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill   // fill the screen, crop edges
        playerLayer.frame = view.bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(playerLayer)
        contentView = view
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns one looping, silent player shared by a wallpaper window on every screen.
/// Playback runs only while there are no pause reasons.
final class WallpaperController {
    enum PauseReason: String, CaseIterable {
        case user, battery, covered, asleep, noVideo
    }

    let player = AVQueuePlayer()   // internal: read by the self-test
    private var looper: AVPlayerLooper?
    private(set) var windows: [WallpaperWindow] = []
    private(set) var pauseReasons: Set<PauseReason> = [.noVideo]
    private(set) var currentVideo: URL?
    var onStateChange: (() -> Void)?
    /// Called each time the current video finishes one play-through (for "After each video plays").
    var onLoop: (() -> Void)?
    /// Called with every video shown, so the app can convert it if the Mac can't play it.
    var onShow: ((URL) -> Void)?
    private var loopObservation: NSKeyValueObservation?

    init() {
        player.isMuted = true                       // wallpapers are always silent
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .advance
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        rebuildWindows()
    }

    // MARK: Video

    func show(video url: URL) {
        // Videos the Mac can't decode (e.g. AV1 on M1/M2) play from their converted copy.
        let item = AVPlayerItem(asset: AVURLAsset(url: VideoCompat.playableURL(url)))
        loopObservation = nil
        looper?.disableLooping()          // detach the previous looper before reusing the player
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: item)
        loopObservation = looper?.observe(\.loopCount, options: [.new]) { [weak self] l, _ in
            guard l.loopCount > 0 else { return }
            DispatchQueue.main.async { self?.onLoop?() }
        }
        currentVideo = url
        Settings.currentVideoPath = url.path
        setPaused(false, reason: .noVideo)
        Log.write("showing \(url.path)")
        onShow?(url)
        onStateChange?()
    }

    func clearVideo() {
        looper = nil
        player.removeAllItems()
        currentVideo = nil
        setPaused(true, reason: .noVideo)
    }

    // MARK: Pausing

    func setPaused(_ paused: Bool, reason: PauseReason) {
        let before = pauseReasons
        if paused { pauseReasons.insert(reason) } else { pauseReasons.remove(reason) }
        guard before != pauseReasons else { return }
        if pauseReasons.isEmpty { player.play() } else { player.pause() }
        Log.write("pause reasons = [\(pauseReasons.map(\.rawValue).sorted().joined(separator: ","))]")
        onStateChange?()
    }

    var isPlaying: Bool { pauseReasons.isEmpty }

    // MARK: Windows

    @objc private func screensChanged() { rebuildWindows() }

    private func rebuildWindows() {
        windows.forEach { win in
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: win)
            win.orderOut(nil)
        }
        windows = NSScreen.screens.map { WallpaperWindow(screen: $0, player: player) }
        for win in windows {
            NotificationCenter.default.addObserver(
                self, selector: #selector(occlusionChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: win)
            win.orderBack(nil)
        }
        Log.write("\(windows.count) wallpaper window(s)")
    }

    /// Paused when no wallpaper window is visible at all (e.g. full-screen apps on every display).
    @objc private func occlusionChanged() {
        guard Settings.pauseWhenCovered else { setPaused(false, reason: .covered); return }
        let anyVisible = windows.contains { $0.occlusionState.contains(.visible) }
        setPaused(!anyVisible, reason: .covered)
    }

    func reevaluateCovered() { occlusionChanged() }
}
