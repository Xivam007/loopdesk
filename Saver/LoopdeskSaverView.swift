import AVFoundation
import ScreenSaver

/// Loopdesk screen saver: plays the lock-screen video chosen in the Loopdesk app, looping and muted.
///
/// The saver runs inside Apple's sandboxed screen-saver host, which cannot see the app's settings.
/// The app therefore writes `~/Library/Application Support/Loopdesk/screensaver.json`
/// (`{"video": "<absolute path>"}`) and keeps a copy of the video in that same unprotected folder.
@objc(LoopdeskSaverView)
final class LoopdeskSaverView: ScreenSaverView {
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private let playerLayer = AVPlayerLayer()
    private let message = CATextLayer()
    private var stopObserver: NSObjectProtocol?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        animationTimeInterval = 1.0          // video drives itself; animateOneFrame does nothing
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor

        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(playerLayer)

        message.alignmentMode = .center
        message.foregroundColor = NSColor(white: 1, alpha: 0.75).cgColor
        message.fontSize = isPreview ? 11 : 28
        message.isWrapped = true
        message.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        message.isHidden = true
        layer?.addSublayer(message)

        // macOS 14+ often keeps the saver host alive without calling stopAnimation, so also
        // stop on the system's "screen saver will stop" broadcast to avoid decoding in the background.
        stopObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screensaver.willstop"), object: nil, queue: .main
        ) { [weak self] _ in self?.stopPlayback() }

        loadVideo()
    }

    deinit {
        if let stopObserver { DistributedNotificationCenter.default().removeObserver(stopObserver) }
    }

    // MARK: Config

    /// The real home folder (inside the sandbox, NSHomeDirectory points at the host's container).
    private static var realHome: String {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir { return String(cString: dir) }
        return NSHomeDirectory()
    }

    static var configURL: URL {
        URL(fileURLWithPath: realHome)
            .appendingPathComponent("Library/Application Support/Loopdesk/screensaver.json")
    }

    private func readConfig() -> [String: Any]? {
        guard let data = try? Data(contentsOf: Self.configURL) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func configuredVideo(_ json: [String: Any]?) -> URL? {
        guard let path = json?["video"] as? String, FileManager.default.isReadableFile(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private func loadVideo() {
        let json = readConfig()
        // "Play live wallpaper while Mac is locked" switched off in Loopdesk: stay plain black.
        if json?["enabled"] as? Bool == false { message.isHidden = true; return }
        guard let url = configuredVideo(json) else {
            showMessage("Open Loopdesk and choose a lock screen video.")
            return
        }
        message.isHidden = true
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    }

    private func showMessage(_ text: String) {
        message.string = text
        let width = bounds.width * 0.8
        message.frame = CGRect(x: (bounds.width - width) / 2, y: bounds.midY - 40, width: width, height: 80)
        message.isHidden = false
    }

    // MARK: ScreenSaverView

    override func startAnimation() {
        super.startAnimation()
        if looper == nil { loadVideo() }
        player.play()
    }

    override func stopAnimation() {
        super.stopAnimation()
        stopPlayback()
    }

    private func stopPlayback() {
        player.pause()
    }

    override func animateOneFrame() {}

    override var hasConfigureSheet: Bool { false }
}
