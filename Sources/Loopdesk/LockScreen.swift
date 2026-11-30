import AppKit
import AVFoundation

/// Lock screen + screen saver side of Loopdesk.
///
/// macOS does not let third-party apps animate the lock screen itself, so:
/// - Lock screen: a full-resolution still frame of the lock video is set as the system wallpaper
///   picture on every display (the lock screen shows that picture; on the desktop Loopdesk's
///   live window covers it). The previous pictures are saved and restored when turned off.
/// - Screen saver: Loopdesk.saver plays the lock video live when the Mac is idle, including over
///   the lock screen. It reads `screensaver.json` and a copy of the video from `baseDir`, because
///   the sandboxed screen-saver host can't read the app's settings or protected folders.
final class LockScreenManager {
    enum Mode: String { case sameAsHome = "same", separate = "separate" }

    /// Swappable for the self-test.
    static var baseDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Loopdesk")
    static var saverInstallDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Screen Savers")
    /// Swappable for the self-test so it never touches the real wallpaper.
    static var applyDesktopImage: (URL, NSScreen) throws -> Void = { url, screen in
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [
            .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
            .allowClipping: true,
        ])
    }

    private(set) var lockVideoCopy: URL?
    private(set) var lockStill: URL?
    /// Bumped on every sync/restore so a still that finishes late can't override a newer choice.
    private var stillGeneration = 0
    var onChange: (() -> Void)?

    // MARK: Settings

    private let d = { Settings.d }
    var mode: Mode {
        get { Mode(rawValue: d().string(forKey: "lockMode") ?? "") ?? .sameAsHome }
        set { d().set(newValue.rawValue, forKey: "lockMode") }
    }
    var separateSourcePath: String? {
        get { d().string(forKey: "lockSourcePath") }
        set { d().set(newValue, forKey: "lockSourcePath") }
    }
    var lockImageEnabled: Bool {
        get { d().bool(forKey: "lockImageEnabled") }
        set { d().set(newValue, forKey: "lockImageEnabled") }
    }
    /// display ID -> wallpaper picture path in use before Loopdesk took over.
    private var savedWallpapers: [String: String] {
        get { d().dictionary(forKey: "savedWallpapers") as? [String: String] ?? [:] }
        set { d().set(newValue, forKey: "savedWallpapers") }
    }

    // MARK: Sync

    /// The video the lock screen / screen saver should use right now.
    func lockSource(homeVideo: URL?) -> URL? {
        switch mode {
        case .sameAsHome: return homeVideo
        case .separate:
            guard let p = separateSourcePath, FileManager.default.fileExists(atPath: p) else { return nil }
            return URL(fileURLWithPath: p)
        }
    }

    /// Copies the lock video, writes the saver config and (if enabled) updates the lock-screen still.
    func sync(homeVideo: URL?) {
        try? FileManager.default.createDirectory(at: Self.baseDir, withIntermediateDirectories: true)
        guard let source = lockSource(homeVideo: homeVideo) else {
            writeSaverConfig(video: nil)
            lockVideoCopy = nil
            onChange?()
            return
        }
        let copy = copyIfNeeded(source)
        lockVideoCopy = copy
        writeSaverConfig(video: copy)
        stillGeneration += 1
        let generation = stillGeneration
        if lockImageEnabled, let copy {
            makeStill(from: copy) { [weak self] still in
                guard let self, let still else { return }
                guard generation == self.stillGeneration, self.lockImageEnabled else {
                    try? FileManager.default.removeItem(at: still)   // stale: a newer choice won
                    return
                }
                self.lockStill = still
                self.applyStill(still)
                self.onChange?()
            }
        } else {
            onChange?()
        }
    }

    private func copyIfNeeded(_ source: URL) -> URL? {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: source.path)
        let size = attrs?[.size] as? Int ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let signature = "\(source.path)|\(size)|\(Int(mtime))"
        let dest = Self.baseDir.appendingPathComponent("lock-video.\(source.pathExtension.lowercased())")
        if d().string(forKey: "lockCopySignature") == signature, fm.fileExists(atPath: dest.path) {
            return dest
        }
        // Remove previous copies (any extension), then copy.
        for old in (try? fm.contentsOfDirectory(at: Self.baseDir, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix("lock-video.") { try? fm.removeItem(at: old) }
        do {
            try fm.copyItem(at: source, to: dest)
            d().set(signature, forKey: "lockCopySignature")
            Log.write("lock video copied from \(source.path)")
            return dest
        } catch {
            Log.write("lock video copy failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func writeSaverConfig(video: URL?) {
        var json: [String: Any] = ["updated": ISO8601DateFormatter().string(from: Date()),
                                   "enabled": Settings.liveLockEnabled]
        if let video, Settings.liveLockEnabled { json["video"] = video.path }
        if let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: Self.baseDir.appendingPathComponent("screensaver.json"), options: .atomic)
        }
    }

    // MARK: Lock-screen still

    /// Full-resolution frame at the most visible moment of the clip, saved as PNG with a unique
    /// name (macOS caches wallpaper pictures by path).
    private func makeStill(from video: URL, completion: @escaping (URL?) -> Void) {
        Task {
            // Full-resolution frame at the clip's most visible moment (not a fixed time).
            guard let cg = await Frames.representativeImage(of: video, maxSize: nil) else {
                await MainActor.run { completion(nil) }
                return
            }
            let fm = FileManager.default
            for old in (try? fm.contentsOfDirectory(at: Self.baseDir, includingPropertiesForKeys: nil)) ?? []
            where old.lastPathComponent.hasPrefix("lock-still-") { try? fm.removeItem(at: old) }
            let url = Self.baseDir.appendingPathComponent("lock-still-\(Int(Date().timeIntervalSince1970)).png")
            let rep = NSBitmapImageRep(cgImage: cg)
            let ok = (try? rep.representation(using: .png, properties: [:])?.write(to: url)) != nil
            await MainActor.run { completion(ok ? url : nil) }
        }
    }

    private static func displayID(_ screen: NSScreen) -> String {
        let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return n.map { "\($0.uint32Value)" } ?? screen.localizedName
    }

    private func applyStill(_ still: URL) {
        var saved = savedWallpapers
        for screen in NSScreen.screens {
            let id = Self.displayID(screen)
            if saved[id] == nil, let current = NSWorkspace.shared.desktopImageURL(for: screen),
               !current.path.hasPrefix(Self.baseDir.path) {
                saved[id] = current.path        // remember the user's own picture once
            }
            do { try Self.applyDesktopImage(still, screen) }
            catch { Log.write("lock still not applied on \(screen.localizedName): \(error.localizedDescription)") }
        }
        savedWallpapers = saved
        Log.write("lock-screen still set: \(still.lastPathComponent)")
    }

    func setLockImage(enabled: Bool, homeVideo: URL?) {
        lockImageEnabled = enabled
        if enabled { sync(homeVideo: homeVideo) } else { restoreWallpapers() }
    }

    func restoreWallpapers() {
        stillGeneration += 1                 // cancel any still still being made
        let saved = savedWallpapers
        for screen in NSScreen.screens {
            guard let path = saved[Self.displayID(screen)], FileManager.default.fileExists(atPath: path) else { continue }
            try? Self.applyDesktopImage(URL(fileURLWithPath: path), screen)
        }
        savedWallpapers = [:]
        lockStill = nil
        Log.write("original wallpaper restored")
        onChange?()
    }

    // MARK: Screen saver install / status

    static var bundledSaver: URL? {
        Bundle.main.url(forResource: "Loopdesk", withExtension: "saver")
    }
    static var installedSaver: URL { saverInstallDir.appendingPathComponent("Loopdesk.saver") }

    private static func version(_ bundle: URL) -> String? {
        Bundle(url: bundle)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    var saverInstalled: Bool { FileManager.default.fileExists(atPath: Self.installedSaver.path) }

    /// Installs or updates ~/Library/Screen Savers/Loopdesk.saver from the app bundle.
    @discardableResult
    func installSaverIfNeeded() -> Bool {
        guard let bundled = Self.bundledSaver else { return false }
        let fm = FileManager.default
        if saverInstalled, Self.version(Self.installedSaver) == Self.version(bundled) { return true }
        do {
            try fm.createDirectory(at: Self.saverInstallDir, withIntermediateDirectories: true)
            if saverInstalled { try fm.removeItem(at: Self.installedSaver) }
            try fm.copyItem(at: bundled, to: Self.installedSaver)
            Log.write("screen saver installed (\(Self.version(bundled) ?? "?"))")
            return true
        } catch {
            Log.write("screen saver install failed: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: Which screen saver is selected (read-only look at the system wallpaper store)

    /// Swappable for the self-test.
    static var wallpaperStore = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")

    struct SaverChoice: Equatable {
        var loopdeskSelected = false
        /// Human-readable name of the screen saver in use, e.g. "Loopdesk" or another app's name.
        var currentName: String?
    }

    /// Reads only the screen-saver ("Idle") choices; the desktop ("Desktop") choices are ignored.
    static func readSaverChoice(store: URL = wallpaperStore) -> SaverChoice {
        guard let data = try? Data(contentsOf: store),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil)
        else { return SaverChoice() }

        var idles: [(path: String, idle: [String: Any])] = []
        func collect(_ v: Any, _ path: String) {
            if let d = v as? [String: Any] {
                for (k, x) in d {
                    if k == "Idle", let idle = x as? [String: Any] { idles.append((path, idle)) }
                    else { collect(x, path + "/" + k) }
                }
            }
        }
        collect(root, "")
        guard !idles.isEmpty else { return SaverChoice() }

        func choice(_ idle: [String: Any]) -> [String: Any]? {
            ((idle["Content"] as? [String: Any])?["Choices"] as? [[String: Any]])?.first
        }
        func mentionsLoopdesk(_ c: [String: Any]) -> Bool {
            var text = (c["Provider"] as? String ?? "")
            for f in c["Files"] as? [[String: Any]] ?? [] { text += " " + ((f["relative"] as? String) ?? "") }
            if let conf = c["Configuration"] as? Data { text += " " + String(decoding: conf, as: UTF8.self) }
            return text.lowercased().contains("loopdesk")
        }
        func name(_ c: [String: Any]) -> String? {
            if mentionsLoopdesk(c) { return "Loopdesk" }
            for f in c["Files"] as? [[String: Any]] ?? [] {
                if let rel = f["relative"] as? String, rel.hasSuffix(".saver") || rel.hasSuffix(".saver/") {
                    return URL(string: rel)?.deletingPathExtension().lastPathComponent
                }
            }
            guard let provider = c["Provider"] as? String else { return nil }
            if provider.hasPrefix("com.apple.") { return "an Apple screen saver" }
            let first = provider.split(separator: ".").first.map(String.init) ?? provider
            return first.prefix(1).uppercased() + first.dropFirst()
        }

        // macOS keeps one Idle entry for all displays, or per display / per Space (older ones linger
        // after a change). The current choice is the most recently saved entry.
        func lastSet(_ idle: [String: Any]) -> Date { idle["LastSet"] as? Date ?? .distantPast }
        let primary = idles.max { a, b in
            let (da, db) = (lastSet(a.idle), lastSet(b.idle))
            if da != db { return da < db }
            return a.path != "/AllSpacesAndDisplays" && b.path == "/AllSpacesAndDisplays"   // tie: prefer all-displays
        }!
        guard let c = choice(primary.idle) else { return SaverChoice() }
        return SaverChoice(loopdeskSelected: mentionsLoopdesk(c), currentName: name(c))
    }

    var saverSelected: Bool { Self.readSaverChoice().loopdeskSelected }

    // MARK: Lock with live wallpaper

    static let screenSaverEngine = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")

    /// Starts the selected screen saver now. With "require password immediately" this locks the Mac
    /// while the Loopdesk screen saver plays the lock video.
    /// Swappable for the self-test so it never really starts the screen saver.
    static var launchScreenSaver: () -> Void = { startScreenSaver() }
    static var isScreenSaverRunning: () -> Bool = {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.ScreenSaver.Engine").isEmpty
    }

    /// macOS's own "start the screen saver now" (login.framework, the path the idle timer uses).
    /// Unlike launching ScreenSaverEngine.app, it also works while the Mac is already locked: the
    /// login window shows the screen saver above the lock screen. Private, so looked up at run time.
    private static let sacStartNow: (@convention(c) () -> Int32)? = {
        guard let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LAZY),
              let sym = dlsym(h, "SACScreenSaverStartNow") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) () -> Int32).self)
    }()

    static func startScreenSaver() {
        if let start = sacStartNow {
            let result = start()
            Log.write("screen saver started via login window (result \(result))")
            return
        }
        // Fallback if a future macOS drops that function: launch the screen saver app.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: screenSaverEngine, configuration: config) { _, error in
            if let error { Log.write("screen saver start failed: \(error.localizedDescription)") }
            else { Log.write("screen saver started via ScreenSaverEngine.app") }
        }
    }

    /// How long after the screen saver starts a password is required, from `sysadminctl -screenLock status`.
    enum LockDelay: Equatable { case immediate, seconds(Int), off, unknown }

    static func readLockDelay() -> LockDelay {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/sysadminctl")
        p.arguments = ["-screenLock", "status"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return .unknown }
        p.waitUntilExit()
        return parseLockDelay(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    static func parseLockDelay(_ text: String) -> LockDelay {
        let t = text.lowercased()
        if t.contains("is immediate") { return .immediate }
        if t.contains("screenlock is off") || t.contains("is off") { return .off }
        if let r = t.range(of: #"delay is (\d+) seconds"#, options: .regularExpression) {
            let digits = t[r].filter(\.isNumber)
            return .seconds(Int(digits) ?? 0)
        }
        return .unknown
    }

    /// Idle minutes before the screen saver starts on its own (0 = never), per-host preference.
    static func idleMinutes() -> Int? {
        guard let v = CFPreferencesCopyValue("idleTime" as CFString, "com.apple.screensaver" as CFString,
                                             kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int
        else { return nil }
        return v / 60
    }

    static func openLockScreenSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") {
            NSWorkspace.shared.open(u)
        }
    }

    static func openScreenSaverSettings() {
        // macOS 14+: screen savers are chosen from Wallpaper settings → "Screen Saver…".
        let urls = ["x-apple.systempreferences:com.apple.Wallpaper-Settings.extension",
                    "x-apple.systempreferences:com.apple.preference.desktopscreeneffect"]
        for s in urls { if let u = URL(string: s), NSWorkspace.shared.open(u) { return } }
    }
}
