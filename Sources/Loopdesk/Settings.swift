import Foundation

/// Persisted user choices (UserDefaults, domain = bundle id).
enum Settings {
    /// Swappable so the self-test can use its own throwaway domain.
    static var d = UserDefaults.standard

    /// mp4/mov/m4v play directly; webm/mkv (and AV1/VP9 inside mp4) are converted first (VideoCompat).
    /// GIFs are converted once to a looping video too, but live in their own GIFs section (`gifPaths`).
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "gif"]
    static func isGIF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "gif" }

    /// GIFs section: every GIF added, newest first (kept apart from the video Library).
    static var gifPaths: [String] {
        get { d.stringArray(forKey: "gifPaths") ?? [] }
        set { d.set(newValue, forKey: "gifPaths") }
    }

    /// Wallpaper Library: every video used or added, newest first.
    static var libraryPaths: [String] {
        get { d.stringArray(forKey: "libraryPaths") ?? [] }
        set { d.set(newValue, forKey: "libraryPaths") }
    }

    /// Original video path → its converted, playable copy (see VideoCompat).
    static var convertedVideos: [String: String] {
        get { d.dictionary(forKey: "convertedVideos") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "convertedVideos") }
    }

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
    /// Minutes between automatic wallpaper changes. 0 = off, -1 = after each video plays through.
    static var shuffleMinutes: Int {
        get { d.object(forKey: "shuffleMinutes") as? Int ?? 0 }
        set { d.set(newValue, forKey: "shuffleMinutes") }
    }
    static let afterEachVideo = -1

    /// Wallpaper Playlist: up to 5 video paths, in playback order.
    static var playlistPaths: [String] {
        get { d.stringArray(forKey: "playlistPaths") ?? [] }
        set { d.set(newValue, forKey: "playlistPaths") }
    }
    /// Playlist plays in random order instead of the arranged order.
    static var playlistRandom: Bool {
        get { d.bool(forKey: "playlistRandom") }
        set { d.set(newValue, forKey: "playlistRandom") }
    }

    // Lock Screen shuffle: a completely separate schedule, playlist and order (same meanings as above).
    static var lockShuffleMinutes: Int {
        get { d.object(forKey: "lockShuffleMinutes") as? Int ?? 0 }
        set { d.set(newValue, forKey: "lockShuffleMinutes") }
    }
    static var lockPlaylistPaths: [String] {
        get { d.stringArray(forKey: "lockPlaylistPaths") ?? [] }
        set { d.set(newValue, forKey: "lockPlaylistPaths") }
    }
    static var lockPlaylistRandom: Bool {
        get { d.bool(forKey: "lockPlaylistRandom") }
        set { d.set(newValue, forKey: "lockPlaylistRandom") }
    }
    /// Which screen the shuffle interface was last showing ("home" or "lock").
    static var shuffleTarget: String {
        get { d.string(forKey: "shuffleTarget") ?? "home" }
        set { d.set(newValue, forKey: "shuffleTarget") }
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
            .filter { videoExtensions.contains($0.pathExtension.lowercased()) && !isGIF($0) }   // folders: videos only
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
