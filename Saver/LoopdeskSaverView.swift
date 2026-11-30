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

    // Lock Screen shuffle (from Loopdesk's config): rotate through `rotation` while running.
    private var rotation: [URL] = []
    private var rotationIndex = -1                 // -1: the start video isn't in the playlist
    private var intervalMinutes = 0
    private var afterEach = false
    private var randomOrder = false
    private var rotationTimer: Timer?
    private var loopObservation: NSKeyValueObservation?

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
        rotation = (json?["playlist"] as? [String] ?? [])
            .filter { FileManager.default.isReadableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        intervalMinutes = json?["intervalMinutes"] as? Int ?? 0
        afterEach = json?["afterEach"] as? Bool ?? false
        randomOrder = json?["random"] as? Bool ?? false
        rotationIndex = rotation.firstIndex(of: url) ?? -1
        play(url)
    }

    private func play(_ url: URL) {
        // Detach the previous looper first: two loopers can't share the player's queue.
        loopObservation = nil
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        if afterEach, !rotation.isEmpty {
            loopObservation = looper?.observe(\.loopCount, options: [.new]) { [weak self] l, _ in
                guard l.loopCount > 0 else { return }
                DispatchQueue.main.async { self?.advance() }
            }
        }
    }

    /// Next lock video: the arranged order (wrapping), or a random different one.
    private func advance() {
        guard !rotation.isEmpty else { return }
        let next: Int
        if randomOrder, rotation.count > 1 {
            next = rotation.indices.filter { $0 != rotationIndex }.randomElement()!
        } else {
            next = (rotationIndex + 1) % rotation.count
        }
        guard next != rotationIndex else { return }      // single video already playing
        rotationIndex = next
        play(rotation[next])
        player.play()
    }

    private func startRotationTimer() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard intervalMinutes > 0, !rotation.isEmpty else { return }
        rotationTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(intervalMinutes * 60), repeats: true) {
            [weak self] _ in self?.advance()
        }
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
        startRotationTimer()
    }

    override func stopAnimation() {
        super.stopAnimation()
        stopPlayback()
    }

    private func stopPlayback() {
        player.pause()
        rotationTimer?.invalidate()
        rotationTimer = nil
    }

    override func animateOneFrame() {}

    override var hasConfigureSheet: Bool { false }
}
