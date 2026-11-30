import Foundation

/// Persisted user choices (UserDefaults, domain = bundle id).
enum Settings {
    /// Swappable so the self-test can use its own throwaway domain.
    static var d = UserDefaults.standard

    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// Either a single video file or a folder of videos.
    static var sourcePath: String? {
        get { d.string(forKey: "sourcePath") }
        set { d.set(newValue, forKey: "sourcePath") }
    }

    /// Path of the video currently shown (used to resume the same clip after relaunch).
    static var currentVideoPath: String? {
        get { d.string(forKey: "currentVideoPath") }
        set { d.set(newValue, forKey: "currentVideoPath") }
    }

    /// Minutes between automatic video changes in folder mode. 0 = never.
    static var shuffleMinutes: Int {
        get { d.object(forKey: "shuffleMinutes") as? Int ?? 0 }
        set { d.set(newValue, forKey: "shuffleMinutes") }
    }

    static var pauseOnBattery: Bool {
        get { d.object(forKey: "pauseOnBattery") as? Bool ?? true }
        set { d.set(newValue, forKey: "pauseOnBattery") }
    }

    static var pauseWhenCovered: Bool {
        get { d.object(forKey: "pauseWhenCovered") as? Bool ?? true }
        set { d.set(newValue, forKey: "pauseWhenCovered") }
    }

    /// "Play live wallpaper while Mac is locked": the Loopdesk screen saver plays the lock video.
    /// Off: the screen saver stays black.
    static var liveLockEnabled: Bool {
        get { d.object(forKey: "liveLockEnabled") as? Bool ?? true }
        set { d.set(newValue, forKey: "liveLockEnabled") }
    }

    /// Run without a Dock icon (menu-bar icon, Launchpad and Spotlight still open the window).
    static var hideFromDock: Bool {
        get { d.bool(forKey: "hideFromDock") }
        set { d.set(newValue, forKey: "hideFromDock") }
    }

    static var userPaused: Bool {
        get { d.bool(forKey: "userPaused") }
        set { d.set(newValue, forKey: "userPaused") }
    }

    /// Videos available from the current source, sorted by name.
    static func videosInSource() -> [URL] {
        guard let path = sourcePath else { return [] }
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue {
            return videoExtensions.contains(url.pathExtension.lowercased()) ? [url] : []
        }
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { videoExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
