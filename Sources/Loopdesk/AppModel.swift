import AppKit
import AVFoundation
import ServiceManagement
import UniformTypeIdentifiers

/// Single source of truth shared by the main window and the menu-bar menu.
final class AppModel: ObservableObject {
    let wallpaper = WallpaperController()
    private var power: PowerMonitor?
    private(set) var shuffleTimer: Timer?

    @Published private(set) var currentVideo: URL?
    @Published private(set) var videos: [URL] = []
    @Published private(set) var isPlaying = false
    @Published private(set) var statusText = "No video chosen"
    @Published private(set) var thumbnails: [URL: NSImage] = [:]
    @Published private(set) var loginEnabled = SMAppService.mainApp.status == .enabled

    // Lock screen + screen saver
    let lock = LockScreenManager()
    @Published private(set) var lockMode: LockScreenManager.Mode = .sameAsHome
    @Published private(set) var lockVideoName: String?
    @Published private(set) var lockImageEnabled = false
    @Published private(set) var lockPreview: NSImage?
    @Published private(set) var saverInstalled = false
    @Published private(set) var saverSelected = false
    @Published private(set) var currentSaverName: String?
    @Published private(set) var lockDelay: LockScreenManager.LockDelay = .unknown
    @Published private(set) var idleMinutes: Int?
    private var lockSyncedHome: URL?

    @Published var pauseOnBattery = Settings.pauseOnBattery {
        didSet {
            Settings.pauseOnBattery = pauseOnBattery
            wallpaper.setPaused(pauseOnBattery && PowerMonitor.isOnBattery(), reason: .battery)
        }
    }
    @Published var pauseWhenCovered = Settings.pauseWhenCovered {
        didSet { Settings.pauseWhenCovered = pauseWhenCovered; wallpaper.reevaluateCovered() }
    }
    @Published var shuffleMinutes = Settings.shuffleMinutes {
        didSet { Settings.shuffleMinutes = shuffleMinutes; restartShuffleTimer() }
    }
    // MARK: Wallpaper Playlist state
    static let playlistLimit = 5
    @Published private(set) var playlist: [URL] = Settings.playlistPaths.map { URL(fileURLWithPath: $0) }
    @Published private(set) var durations: [URL: Double] = [:]
    @Published var playlistRandom = Settings.playlistRandom {
        didSet { Settings.playlistRandom = playlistRandom }
    }

    /// Which screen's shuffle settings the (single, shared) shuffle interface is showing.
    enum ScreenTarget: String { case home, lock }
    @Published var shuffleTarget = ScreenTarget(rawValue: Settings.shuffleTarget) ?? .home {
        didSet { Settings.shuffleTarget = shuffleTarget.rawValue }
    }

    // Lock Screen shuffle: its own schedule, playlist and order, fully separate from the Home Screen.
    // The screen saver does the rotating while the Mac is locked (it gets these through its config).
    @Published private(set) var lockPlaylist: [URL] = Settings.lockPlaylistPaths.map { URL(fileURLWithPath: $0) }
    @Published var lockPlaylistRandom = Settings.lockPlaylistRandom {
        didSet { Settings.lockPlaylistRandom = lockPlaylistRandom; syncLock() }
    }
    @Published var lockShuffleMinutes = Settings.lockShuffleMinutes {
        didSet { Settings.lockShuffleMinutes = lockShuffleMinutes; syncLock() }
    }

    /// "Hide app from Dock". The app delegate switches the activation policy when this changes.
    @Published var hideFromDock = Settings.hideFromDock {
        didSet {
            Settings.hideFromDock = hideFromDock
            onHideFromDockChange?(hideFromDock)
        }
    }
    var onHideFromDockChange: ((Bool) -> Void)?

    var sourceName: String? {
        Settings.sourcePath.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
    var userPaused: Bool { Settings.userPaused }

    init() {
        wallpaper.onStateChange = { [weak self] in self?.refresh() }
        wallpaper.onShow = { [weak self] url in
            self?.ensurePlayable(url)
            self?.addToLibrary([url])
        }
        power = PowerMonitor { [weak self] onBattery in
            guard let self else { return }
            self.wallpaper.setPaused(self.pauseOnBattery && onBattery, reason: .battery)
        }
        wallpaper.setPaused(pauseOnBattery && PowerMonitor.isOnBattery(), reason: .battery)
        wallpaper.setPaused(Settings.userPaused, reason: .user)

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        // Command-line override for testing: Loopdesk --video /path/to/file.mp4
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--video"), i + 1 < args.count {
            Settings.sourcePath = args[i + 1]
        }
        loadSource(preferring: Settings.currentVideoPath)
        restartShuffleTimer()
        wallpaper.onLoop = { [weak self] in
            guard let self, self.shuffleMinutes == Settings.afterEachVideo, self.wallpaper.isPlaying else { return }
            self.nextVideo()
        }
        (playlist + lockPlaylist).forEach { makeThumbnail($0); loadDuration($0) }
        (playlist + lockPlaylist).forEach(ensurePlayable)
        seedLibrary()
        if let p = lock.separateSourcePath { ensurePlayable(URL(fileURLWithPath: p)) }

        lock.onChange = { [weak self] in DispatchQueue.main.async { self?.refreshLock() } }
        lock.installSaverIfNeeded()
        syncLock()
        // Command-line control for scripting/testing: --lock-image on|off
        if let i = args.firstIndex(of: "--lock-image"), i + 1 < args.count {
            setLockImageEnabled(args[i + 1] == "on")
        }
        refresh()
    }

    /// "Play live wallpaper while Mac is locked" (lock card). Off makes the screen saver black.
    @Published var liveLockEnabled = Settings.liveLockEnabled {
        didSet {
            Settings.liveLockEnabled = liveLockEnabled
            lock.sync(homeVideo: wallpaper.currentVideo)     // rewrites the screen saver's config
        }
    }

    @objc private func screensSlept() { wallpaper.setPaused(true, reason: .asleep) }
    @objc private func screensWoke() { wallpaper.setPaused(false, reason: .asleep) }

    // MARK: State

    func refresh() {
        currentVideo = wallpaper.currentVideo
        isPlaying = wallpaper.isPlaying
        loginEnabled = SMAppService.mainApp.status == .enabled
        if let video = currentVideo {
            let reasons = wallpaper.pauseReasons.subtracting([.noVideo])
            let state = reasons.isEmpty ? "Playing" : "Paused (\(reasons.map(Self.label).sorted().joined(separator: ", ")))"
            statusText = "\(state): \(video.deletingPathExtension().lastPathComponent)"
        } else {
            statusText = "No video chosen"
        }
        // Lock screen follows the home video when set to "Same as home".
        if lockMode == .sameAsHome, currentVideo != lockSyncedHome { syncLock() }
    }

    // MARK: Lock screen + screen saver

    private func syncLock() {
        lockSyncedHome = currentVideo ?? wallpaper.currentVideo
        lock.sync(homeVideo: lockSyncedHome)
        refreshLock()
    }

    func refreshLock() {
        lockMode = lock.mode
        lockImageEnabled = lock.lockImageEnabled
        lockVideoName = lock.lockSource(homeVideo: wallpaper.currentVideo)?.deletingPathExtension().lastPathComponent
        saverInstalled = lock.saverInstalled
        let choice = LockScreenManager.readSaverChoice()
        saverSelected = choice.loopdeskSelected
        currentSaverName = choice.currentName
        idleMinutes = LockScreenManager.idleMinutes()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let delay = LockScreenManager.readLockDelay()
            DispatchQueue.main.async { self?.lockDelay = delay }
        }
        if let still = lock.lockStill {
            lockPreview = NSImage(contentsOf: still)
        } else if let src = lock.lockSource(homeVideo: wallpaper.currentVideo) {
            makeThumbnail(src)
            lockPreview = thumbnails[src]
        } else {
            lockPreview = nil
        }
    }

    func setLockMode(_ mode: LockScreenManager.Mode) {
        lock.mode = mode
        // Ask for a lock video only when there's nothing to use yet (no single video, empty lock playlist).
        if mode == .separate, lock.separateSourcePath == nil, playable(for: .lock).isEmpty { chooseLockVideo(); return }
        syncLock()
    }

    func chooseLockVideo() {
        let panel = NSOpenPanel()
        panel.title = "Choose a lock screen video"
        panel.allowedContentTypes = Self.videoTypes
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else {
            if lock.separateSourcePath == nil { lock.mode = .sameAsHome }
            syncLock()
            return
        }
        setLockVideo(url)
    }

    func setLockVideo(_ url: URL) {
        ensurePlayable(url)
        addToLibrary([url])
        lock.separateSourcePath = url.path
        lock.mode = .separate
        syncLock()
    }

    func setLockImageEnabled(_ enabled: Bool) {
        lock.setLockImage(enabled: enabled, homeVideo: wallpaper.currentVideo)
        refreshLock()
    }

    func installSaver() {
        lock.installSaverIfNeeded()
        refreshLock()
    }

    func openScreenSaverSettings() {
        LockScreenManager.openScreenSaverSettings()
    }

    func openLockScreenSettings() {
        LockScreenManager.openLockScreenSettings()
    }

    /// Lock the Mac with the live Loopdesk screen saver. Returns false (and does nothing) when
    /// Loopdesk isn't the selected screen saver, so the caller can explain how to select it.
    @discardableResult
    func lockNow() -> Bool {
        refreshLock()
        guard saverSelected else { return false }
        lock.sync(homeVideo: wallpaper.currentVideo)     // make sure the saver has the current lock video
        LockScreenManager.launchScreenSaver()
        return true
    }

    /// Button / menu / shortcut entry point: lock, or explain what's missing.
    func lockOrExplain() {
        if !liveLockEnabled {
            let alert = NSAlert()
            alert.messageText = "Live wallpaper on the lock screen is off"
            alert.informativeText = "Turn on “Play live wallpaper while Mac is locked” to lock with your lock video playing."
            alert.addButton(withTitle: "Turn On and Lock")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            liveLockEnabled = true
        }
        if lockNow() { return }
        let alert = NSAlert()
        alert.messageText = "Choose Loopdesk as your screen saver first"
        alert.informativeText = """
        Your screen saver is \(currentSaverName ?? "not Loopdesk"). Lock with Live Wallpaper starts your \
        screen saver, so it has to be Loopdesk.

        In Wallpaper settings click “Screen Saver…”, scroll to the very bottom of the list (below the \
        Aerials) and choose Loopdesk, then click Done.
        """
        alert.addButton(withTitle: "Open Wallpaper Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { openScreenSaverSettings() }
    }

    static func label(_ r: WallpaperController.PauseReason) -> String {
        switch r {
        case .user: return "by you"
        case .battery: return "on battery"
        case .covered: return "desktop covered"
        case .asleep: return "display asleep"
        case .noVideo: return "no video"
        }
    }

    // MARK: Videos

    private func loadSource(preferring path: String? = nil) {
        videos = Settings.videosInSource()
        videos.forEach(makeThumbnail)
        guard !videos.isEmpty else { wallpaper.clearVideo(); return }
        if let path, let match = videos.first(where: { $0.path == path }) {
            wallpaper.show(video: match)
        } else if let path, Settings.playlistPaths.contains(path), FileManager.default.fileExists(atPath: path) {
            wallpaper.show(video: URL(fileURLWithPath: path))   // resume a Home playlist video after a restart
        } else {
            wallpaper.show(video: videos[0])
        }
    }

    func pick(_ url: URL) { wallpaper.show(video: url) }

    /// Next wallpaper: through the playlist (arranged order, or random) when it has videos,
    /// otherwise a random other clip from the chosen folder.
    func nextVideo() {
        let list = playablePlaylist
        let current = wallpaper.currentVideo
        if !list.isEmpty {
            if list.count == 1 {
                if current != list[0] { wallpaper.show(video: list[0]) }
                return
            }
            if playlistRandom {
                if let pick = list.filter({ $0 != current }).randomElement() { wallpaper.show(video: pick) }
            } else {
                let i = current.flatMap { list.firstIndex(of: $0) }
                wallpaper.show(video: list[(i.map { $0 + 1 } ?? 0) % list.count])
            }
            return
        }
        let others = videos.filter { $0 != current }
        if let pick = others.randomElement() { wallpaper.show(video: pick) }
    }

    /// Whether Next (and the schedule) has something different to switch to.
    var canGoNext: Bool {
        let list = playablePlaylist
        if !list.isEmpty { return list.count > 1 || wallpaper.currentVideo != list[0] }
        return videos.count > 1
    }

    // MARK: Wallpaper Library

    static let libraryLimit = 60
    @Published private(set) var library: [URL] = Settings.libraryPaths.map { URL(fileURLWithPath: $0) }

    /// What the library shows about a video: its real size, frame rate, length and format status.
    struct VideoInfo: Equatable {
        var width = 0, height = 0
        var fps: Double = 0
        var duration: Double = 0
        var unsupportedFormat: String?          // e.g. "AV1" when the Mac can't decode it

        /// "4K", "1440p", "1080p", "720p" or "SD", by the shorter side (portrait videos count too).
        var quality: String { AppModel.qualityLabel(width: width, height: height) }
    }
    @Published private(set) var videoInfo: [URL: VideoInfo] = [:]

    static func qualityLabel(width: Int, height: Int) -> String {
        let short = min(width, height), long = max(width, height)
        switch true {
        case short >= 4320 || long >= 7680: return "8K"
        case short >= 2160 || long >= 3840: return "4K"
        case short >= 1440: return "1440p"
        case short >= 1080: return "1080p"
        case short >= 720: return "720p"
        case short > 0: return "SD"
        default: return ""
        }
    }

    /// Adds videos to the front of the library (newest first), skipping non-videos and duplicates.
    /// GIFs go to their own GIFs section instead.
    func addToLibrary(_ urls: [URL]) {
        let gifURLs = urls.filter(Settings.isGIF)
        if !gifURLs.isEmpty { addGIFs(gifURLs) }
        var list = library
        var changed = false
        for url in urls.reversed() where Self.isVideo(url) && !Settings.isGIF(url) && !list.contains(url) {
            list.insert(url, at: 0)
            changed = true
            makeThumbnail(url)
            loadInfo(url)
        }
        guard changed else { return }
        if list.count > Self.libraryLimit { list = Array(list.prefix(Self.libraryLimit)) }
        library = list
        Settings.libraryPaths = list.map(\.path)
    }

    // MARK: GIFs section (separate from the video Library)

    static let gifLimit = 60
    @Published private(set) var gifs: [URL] = Settings.gifPaths.map { URL(fileURLWithPath: $0) }

    /// Adds GIFs to the front of the GIFs section and converts each once to a looping video.
    func addGIFs(_ urls: [URL]) {
        var list = gifs, changed = false
        for url in urls.reversed() where Settings.isGIF(url) && !list.contains(url) && FileManager.default.fileExists(atPath: url.path) {
            list.insert(url, at: 0); changed = true
            makeThumbnail(url); loadInfo(url); ensurePlayable(url)
        }
        guard changed else { return }
        if list.count > Self.gifLimit { list = Array(list.prefix(Self.gifLimit)) }
        gifs = list
        Settings.gifPaths = list.map(\.path)
    }

    func removeGIF(_ url: URL) {
        gifs.removeAll { $0 == url }
        Settings.gifPaths = gifs.map(\.path)
    }

    func chooseGIFs() {
        let panel = NSOpenPanel()
        panel.title = "Add GIFs"
        panel.allowedContentTypes = [.gif]
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        addGIFs(panel.urls)
    }

    func removeFromLibrary(_ url: URL) {
        library.removeAll { $0 == url }
        Settings.libraryPaths = library.map(\.path)
    }

    func chooseVideosForLibrary() {
        let panel = NSOpenPanel()
        panel.title = "Add videos to the Wallpaper Library"
        panel.allowedContentTypes = Self.videoTypes
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        addToLibrary(panel.urls)
        panel.urls.forEach(ensurePlayable)
    }

    /// Switch the Home Screen source to a video or folder path, keeping the current clip if it's in it.
    func useSource(_ path: String) {
        Settings.sourcePath = path
        loadSource(preferring: Settings.currentVideoPath)
    }

    /// Makes `url` the Home Screen wallpaper (as if chosen with Choose Video…).
    func setHomeVideo(_ url: URL) {
        Settings.sourcePath = url.path
        loadSource(preferring: url.path)
    }

    /// Videos already in use become the first library entries (first launch after updating).
    private func seedLibrary() {
        var seed: [URL] = []
        if let cur = wallpaper.currentVideo { seed.append(cur) }
        if let p = lock.separateSourcePath { seed.append(URL(fileURLWithPath: p)) }
        seed += playlist + lockPlaylist + videos
        addToLibrary(seed.filter { FileManager.default.fileExists(atPath: $0.path) })
        library.forEach { makeThumbnail($0); loadInfo($0) }
        gifs.forEach { makeThumbnail($0); loadInfo($0); ensurePlayable($0) }
    }

    func loadInfo(_ url: URL) {
        guard videoInfo[url] == nil, FileManager.default.fileExists(atPath: url.path) else { return }
        if Settings.isGIF(url) {                            // ImageIO: real pixel size, frames, length
            var info = VideoInfo(); info.unsupportedFormat = "GIF"
            if let g = VideoCompat.gifInfo(url) {
                info.width = g.width; info.height = g.height; info.duration = g.duration
                info.fps = g.duration > 0 ? Double(g.frames) / g.duration : 0
            }
            videoInfo[url] = info
            return
        }
        Task { @MainActor [weak self] in
            var info = VideoInfo()
            let asset = AVURLAsset(url: url)            // the original: its real resolution
            if let track = try? await asset.loadTracks(withMediaType: .video).first {
                if let size = try? await track.load(.naturalSize),
                   let t = try? await track.load(.preferredTransform) {
                    let r = CGRect(origin: .zero, size: size).applying(t)
                    info.width = Int(abs(r.width).rounded()); info.height = Int(abs(r.height).rounded())
                }
                info.fps = Double((try? await track.load(.nominalFrameRate)) ?? 0)
            }
            let d = (try? await asset.load(.duration).seconds) ?? 0
            info.duration = d.isFinite ? d : 0
            info.unsupportedFormat = await VideoCompat.unsupportedFormat(url)
            self?.videoInfo[url] = info
        }
    }

    /// After a conversion finishes, the library's format note needs a refresh.
    func refreshInfo(_ url: URL) {
        videoInfo[url] = nil
        loadInfo(url)
    }

    // MARK: Videos the Mac can't play (AV1 / VP9 / WebM …) → converted copies

    static let videoTypes: [UTType] = [.mpeg4Movie, .quickTimeMovie, UTType("com.apple.m4v-video") ?? .movie]
        + ["webm", "mkv"].compactMap { UTType(filenameExtension: $0) }

    struct ConversionJob: Equatable {
        let name: String
        let format: String
        var progress: Double
        var queued: Int
    }
    /// The conversion running now (shown as a progress bar in the window).
    @Published private(set) var conversion: ConversionJob?
    /// The self-test turns alerts off and reads `lastNotice` instead.
    var alertsEnabled = true
    private(set) var lastNotice: String?
    private var pendingConversions: [(URL, String)] = []
    private var conversionKeys: Set<String> = []       // queued or running
    private var failedConversions: Set<String> = []    // don't retry these this session
    private var notifiedUnsupported: Set<String> = []
    private var converterRunning = false

    /// If macOS can't play `url` (e.g. AV1 on M1/M2), convert it in the background and switch to the
    /// converted copy wherever it's in use. Safe to call often: it does nothing for playable videos.
    func ensurePlayable(_ url: URL) {
        let key = url.path
        guard !VideoCompat.hasPlayableCopy(url), !conversionKeys.contains(key), !failedConversions.contains(key),
              FileManager.default.fileExists(atPath: key) else { return }
        Task { @MainActor [weak self] in
            guard let format = await VideoCompat.unsupportedFormat(url), let self else { return }
            guard !self.conversionKeys.contains(key), !VideoCompat.hasPlayableCopy(url),
                  FileManager.default.fileExists(atPath: key) else { return }
            guard VideoCompat.ffmpegPath != nil else { self.notifyUnsupported(url, format: format); return }
            self.conversionKeys.insert(key)
            self.pendingConversions.append((url, format))
            Log.write("needs conversion (\(format)): \(url.lastPathComponent)")
            self.runNextConversion()
        }
    }

    private func runNextConversion() {
        guard !converterRunning, !pendingConversions.isEmpty else { return }
        converterRunning = true
        let (url, format) = pendingConversions.removeFirst()
        let name = url.deletingPathExtension().lastPathComponent
        conversion = ConversionJob(name: name, format: format, progress: 0, queued: pendingConversions.count)
        Task { @MainActor [weak self] in
            do {
                _ = try await VideoCompat.convert(url) { f in self?.conversion?.progress = f }
                self?.conversionFinished(url)
            } catch {
                self?.failedConversions.insert(url.path)
                self?.notice("Couldn't convert “\(name)”",
                             "Loopdesk tried to convert this \(format) video so your Mac can play it, but it failed: \(error.localizedDescription)")
            }
            guard let self else { return }
            self.conversionKeys.remove(url.path)
            self.converterRunning = false
            self.conversion = nil
            self.runNextConversion()
        }
    }

    /// Swap in the converted copy everywhere the original is in use.
    private func conversionFinished(_ url: URL) {
        thumbnails[url] = nil
        durations[url] = nil
        makeThumbnail(url)
        loadDuration(url)
        if wallpaper.currentVideo == url { wallpaper.show(video: url) }   // restarts on the converted copy
        refreshInfo(url)
        syncLock()                                                       // lock video / lock playlist copies
    }

    private func notifyUnsupported(_ url: URL, format: String) {
        guard notifiedUnsupported.insert(url.path).inserted else { return }
        let why = format == "AV1"
            ? "AV1 video, which Macs with M1 or M2 chips can't play (M3 and newer can)"
            : "\(format) video, which macOS can't play"
        notice("“\(url.deletingPathExtension().lastPathComponent)” can't play on this Mac",
               "It's \(why). Install ffmpeg (for example with Homebrew: brew install ffmpeg) and Loopdesk converts it automatically, keeping its resolution. Or download the H.264 / HEVC version of this wallpaper.")
    }

    private func notice(_ title: String, _ text: String) {
        lastNotice = title
        Log.write("notice: \(title)")
        guard alertsEnabled else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: Wallpaper Playlist (one per screen)

    func playlist(for t: ScreenTarget) -> [URL] { t == .home ? playlist : lockPlaylist }
    func playable(for t: ScreenTarget) -> [URL] {
        playlist(for: t).filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    func isFull(for t: ScreenTarget) -> Bool { playlist(for: t).count >= Self.playlistLimit }
    func shuffleMinutes(for t: ScreenTarget) -> Int { t == .home ? shuffleMinutes : lockShuffleMinutes }
    func setShuffleMinutes(_ m: Int, for t: ScreenTarget) {
        if t == .home { shuffleMinutes = m } else { lockShuffleMinutes = m }
    }
    func isRandom(for t: ScreenTarget) -> Bool { t == .home ? playlistRandom : lockPlaylistRandom }
    func setRandom(_ on: Bool, for t: ScreenTarget) {
        if t == .home { playlistRandom = on } else { lockPlaylistRandom = on }
    }
    /// The video each screen is showing now (Lock: where the screen saver starts).
    func currentVideo(for t: ScreenTarget) -> URL? {
        t == .home ? wallpaper.currentVideo : lock.lockSource(homeVideo: wallpaper.currentVideo)
    }
    /// Clicking a tile: Home plays it on the desktop; Lock makes it the lock video.
    func playFromPlaylist(_ url: URL, for t: ScreenTarget) {
        if t == .home { pick(url) } else { setLockVideo(url) }
    }

    // Home-screen shorthands (used by Next, the schedule and the menu bar)
    var playablePlaylist: [URL] { playable(for: .home) }
    var playlistIsFull: Bool { isFull(for: .home) }

    static func isVideo(_ url: URL) -> Bool { Settings.videoExtensions.contains(url.pathExtension.lowercased()) }

    private func setPlaylist(_ list: [URL], for t: ScreenTarget) {
        if t == .home {
            playlist = list
            Settings.playlistPaths = list.map(\.path)
        } else {
            lockPlaylist = list
            Settings.lockPlaylistPaths = list.map(\.path)
            syncLock()                                   // the screen saver gets the new lock playlist
        }
        Log.write("\(t.rawValue) playlist: \(list.map(\.lastPathComponent).joined(separator: ", "))")
    }

    /// Adds videos (skipping non-videos, duplicates and anything past 5) at `index` (default: end)
    /// to one screen's playlist. Returns how many were added.
    @discardableResult
    func addToPlaylist(_ urls: [URL], at index: Int? = nil, for t: ScreenTarget = .home) -> Int {
        var list = playlist(for: t)
        var insertAt = min(max(index ?? list.count, 0), list.count)
        var added = 0
        for url in urls where Self.isVideo(url) && !list.contains(url) && list.count < Self.playlistLimit {
            list.insert(url, at: insertAt)
            insertAt += 1
            added += 1
            makeThumbnail(url)
            loadDuration(url)
            ensurePlayable(url)
        }
        if added > 0 { setPlaylist(list, for: t); addToLibrary(urls) }
        return added
    }

    func removeFromPlaylist(_ url: URL, for t: ScreenTarget = .home) {
        var list = playlist(for: t)
        list.removeAll { $0 == url }
        setPlaylist(list, for: t)
    }

    /// Moves an entry to a new position (index in that screen's list).
    func movePlaylistItem(_ url: URL, to index: Int, for t: ScreenTarget = .home) {
        var list = playlist(for: t)
        guard let from = list.firstIndex(of: url) else { return }
        let target = min(max(index, 0), list.count - 1)
        guard from != target else { return }
        list.remove(at: from)
        list.insert(url, at: target)
        setPlaylist(list, for: t)
    }

    func chooseVideosForPlaylist(for t: ScreenTarget = .home) {
        let room = Self.playlistLimit - playlist(for: t).count
        let panel = NSOpenPanel()
        panel.title = "Add videos to the \(t == .home ? "Home Screen" : "Lock Screen") playlist"
        panel.message = "Choose up to \(room) more video\(room == 1 ? "" : "s")."
        panel.allowedContentTypes = Self.videoTypes
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let added = addToPlaylist(panel.urls, for: t)
        if added < panel.urls.count {
            let alert = NSAlert()
            alert.messageText = "Added \(added) of \(panel.urls.count) videos"
            alert.informativeText = "Each playlist holds up to \(Self.playlistLimit) videos, and each video can be in it once."
            alert.runModal()
        }
    }

    private func loadDuration(_ url: URL) {
        guard durations[url] == nil else { return }
        Task { @MainActor [weak self] in
            let seconds = (try? await AVURLAsset(url: VideoCompat.playableURL(url)).load(.duration).seconds) ?? 0
            if seconds.isFinite, seconds > 0 { self?.durations[url] = seconds }
        }
    }

    /// Thumbnail for any video (playlist tiles use this too).
    func thumbnail(for url: URL) -> NSImage? {
        if thumbnails[url] == nil { makeThumbnail(url) }
        return thumbnails[url]
    }

    func chooseVideo() {
        let panel = NSOpenPanel()
        panel.title = "Choose a wallpaper video"
        panel.allowedContentTypes = Self.videoTypes
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Settings.sourcePath = url.path
        loadSource(preferring: url.path)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a folder of wallpaper videos"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Settings.sourcePath = url.path
        if Settings.videosInSource().isEmpty {
            let alert = NSAlert()
            alert.messageText = "No videos found"
            alert.informativeText = "That folder has no .mp4, .mov or .m4v files."
            alert.runModal()
        }
        loadSource()
    }

    func revealCurrent() {
        if let url = currentVideo { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private var thumbnailsInFlight: Set<URL> = []

    /// Thumbnail from the clip's most visible frame (not a fixed time: many clips start on black).
    private func makeThumbnail(_ url: URL) {
        guard thumbnails[url] == nil, !thumbnailsInFlight.contains(url) else { return }
        thumbnailsInFlight.insert(url)
        Task { @MainActor [weak self] in
            // Frames' async work runs off the main thread; we resume here on the main actor.
            var cg = await Frames.representativeImage(of: url, maxSize: CGSize(width: 640, height: 360))
            if cg == nil, Settings.isGIF(url) { cg = VideoCompat.gifFirstFrame(url) }   // not converted yet
            guard let self else { return }
            self.thumbnailsInFlight.remove(url)
            guard let cg else { return }
            self.thumbnails[url] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            if self.lockPreview == nil { self.refreshLock() }
        }
    }

    // MARK: Toggles

    func togglePause() {
        Settings.userPaused.toggle()
        wallpaper.setPaused(Settings.userPaused, reason: .user)
        refresh()
    }

    func setLoginEnabled(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        refresh()
    }

    private func restartShuffleTimer() {
        shuffleTimer?.invalidate()
        shuffleTimer = nil
        guard shuffleMinutes > 0 else { return }          // 0 = off; -1 = after each video (onLoop)
        shuffleTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(shuffleMinutes * 60),
                                            repeats: true) { [weak self] _ in
            guard let self, self.wallpaper.isPlaying else { return }
            self.nextVideo()
        }
    }
}
