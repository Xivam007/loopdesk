import AVFoundation
import Foundation
import ImageIO

/// Makes videos the Mac can't decode playable.
///
/// macOS plays H.264 and HEVC everywhere, but AV1 only on M3 or newer chips and VP9/VP8 not at all,
/// and it can't open WebM/MKV files. Many "4K" wallpaper downloads are AV1 or VP9 (their 1080p
/// versions are usually H.264). Loopdesk converts such a video once, with ffmpeg, to HEVC using the
/// Mac's hardware encoder, keeping resolution and frame rate, and from then on plays the converted
/// copy. Originals are never changed; copies live in `convertedDir`.
enum VideoCompat {
    /// Swappable for the self-test.
    static var convertedDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Movies/Loopdesk/Converted")
    /// Where ffmpeg may be installed (first executable one wins). Swappable for the self-test.
    static var ffmpegCandidates: [String] = [
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/ffmpeg").path,
        "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg",
    ]
    static var ffmpegPath: String? { ffmpegCandidates.first { FileManager.default.isExecutableFile(atPath: $0) } }

    /// Containers macOS can't open at all (as a video).
    static let foreignContainers: Set<String> = ["webm", "mkv", "gif"]

    // MARK: GIFs

    struct GIFInfo { var width = 0, height = 0, frames = 0; var duration = 0.0 }
    /// Size, frame count and length of an animated GIF (ImageIO, no decoding of the pixels).
    static func gifInfo(_ url: URL) -> GIFInfo? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var info = GIFInfo(); info.frames = CGImageSourceGetCount(src)
        guard info.frames > 0 else { return nil }
        if let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            info.width = p[kCGImagePropertyPixelWidth] as? Int ?? 0; info.height = p[kCGImagePropertyPixelHeight] as? Int ?? 0
        }
        for i in 0..<info.frames {
            let g = (CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            var delay = (g?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (g?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            if delay < 0.02 { delay = 0.1 }                  // browsers treat 0 / 10 ms delays as 100 ms
            info.duration += delay
        }
        return info
    }
    /// First frame of a GIF (thumbnail before it's converted).
    static func gifFirstFrame(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
    /// Whole-number upscale for small pixel-art GIFs (480 px or smaller): reach about 1080 px tall with
    /// sharp pixels, never past 4K. Bigger GIFs keep their size and scale smoothly on screen.
    static func gifScale(width: Int, height: Int) -> Int {
        guard width > 0, height > 0, max(width, height) <= 480 else { return 1 }
        let want = Int((1080.0 / Double(height)).rounded(.up))
        return max(1, min(want, 2160 / height, 3840 / width))
    }

    // MARK: Mapping original → playable copy

    /// The file to actually play for `url`: its converted copy if there is one, else `url` itself.
    static func playableURL(_ url: URL) -> URL {
        if let p = Settings.convertedVideos[url.path], FileManager.default.fileExists(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        return url
    }

    static func hasPlayableCopy(_ url: URL) -> Bool { playableURL(url) != url }

    // MARK: Detection

    /// nil when macOS can play `url` as is; otherwise a short name of what it is ("AV1", "VP9", "WebM"…).
    static func unsupportedFormat(_ url: URL) async -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }   // missing: nothing to convert
        let ext = url.pathExtension.lowercased()
        if foreignContainers.contains(ext) { return ext == "webm" ? "WebM" : ext == "gif" ? "GIF" : "MKV" }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else {
            return (try? await asset.load(.isPlayable)) == true ? nil : "an unsupported format"
        }
        if (try? await track.load(.isDecodable)) == true { return nil }
        let desc = try? await track.load(.formatDescriptions).first
        let fourCC = desc.map { CMFormatDescriptionGetMediaSubType($0) } ?? 0
        switch fourCC {
        case kCMVideoCodecType_AV1: return "AV1"
        case kCMVideoCodecType_VP9: return "VP9"
        case 0x7670_3038: return "VP8"                      // 'vp08'
        default:
            let chars = [24, 16, 8, 0].compactMap { UnicodeScalar((fourCC >> $0) & 0xFF) }.map(Character.init)
            let code = String(chars).trimmingCharacters(in: .whitespaces)
            return code.isEmpty ? "an unsupported format" : code.uppercased()
        }
    }

    // MARK: Conversion

    enum ConversionError: LocalizedError {
        case noFFmpeg, failed(String), stillUnplayable
        var errorDescription: String? {
            switch self {
            case .noFFmpeg: return "ffmpeg isn't installed."
            case .failed(let why): return why
            case .stillUnplayable: return "The converted video still can't be played."
            }
        }
    }

    /// Converts `url` to HEVC (hardware encoder; libx264 if that isn't available), keeping resolution
    /// and frame rate, no audio. Calls `progress` (0…1) on the main thread. Returns the playable copy.
    static func convert(_ url: URL, progress: @escaping (Double) -> Void) async throws -> URL {
        guard let ffmpeg = ffmpegPath else { throw ConversionError.noFFmpeg }
        let fm = FileManager.default
        try fm.createDirectory(at: convertedDir, withIntermediateDirectories: true)
        let dest = convertedDir.appendingPathComponent(
            "\(url.deletingPathExtension().lastPathComponent)-\(shortHash(url.path))-\(url.pathExtension.lowercased() == "gif" ? "gif" : "hevc").mp4")
        let temp = convertedDir.appendingPathComponent(".converting-\(UUID().uuidString).mp4")
        defer { try? fm.removeItem(at: temp) }

        var duration = (try? await AVURLAsset(url: url).load(.duration).seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let common = ["-hide_banner", "-nostdin", "-y", "-i", url.path, "-map", "0:v:0", "-an",
                      "-movflags", "+faststart", "-progress", "pipe:1", "-nostats"]
        var hevc = ["-c:v", "hevc_videotoolbox", "-q:v", "70", "-tag:v", "hvc1", "-pix_fmt", "yuv420p"]
        var x264 = ["-c:v", "libx264", "-preset", "veryfast", "-crf", "18", "-pix_fmt", "yuv420p"]
        var encoders = [hevc, x264]
        if url.pathExtension.lowercased() == "gif" {
            // GIF → H.264 loop: whole-number nearest-neighbour upscale for small GIFs (sharp pixels),
            // even dimensions, transparency flattened onto black, tuned for flat animation.
            let g = gifInfo(url); duration = g?.duration
            let f = gifScale(width: g?.width ?? 0, height: g?.height ?? 0)
            let vf = (f > 1 ? "scale=iw*\(f):ih*\(f):flags=neighbor," : "")
                + "pad=ceil(iw/2)*2:ceil(ih/2)*2:color=black,format=yuv420p"
            x264 = ["-vf", vf, "-c:v", "libx264", "-preset", "medium", "-crf", "14", "-tune", "animation", "-pix_fmt", "yuv420p"]
            hevc = ["-vf", vf, "-c:v", "hevc_videotoolbox", "-q:v", "80", "-tag:v", "hvc1", "-pix_fmt", "yuv420p"]
            encoders = [x264, hevc]
        }

        var lastError = ""
        for encoder in encoders {
            let args = common + encoder + [temp.path]
            let (status, stderr) = await run(ffmpeg, args, duration: duration, progress: progress)
            if status == 0 {
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: temp, to: dest)
                guard await unsupportedFormat(dest) == nil else { throw ConversionError.stillUnplayable }
                var map = Settings.convertedVideos
                map[url.path] = dest.path
                Settings.convertedVideos = map
                Log.write("converted \(url.lastPathComponent) → \(dest.lastPathComponent)")
                return dest
            }
            lastError = stderr.split(separator: "\n").suffix(2).joined(separator: " ")
            Log.write("conversion attempt failed (\(encoder.first { $0.hasPrefix("lib") || $0.hasSuffix("toolbox") } ?? "?")): \(lastError)")
        }
        throw ConversionError.failed(lastError.isEmpty ? "ffmpeg couldn't convert this video." : lastError)
    }

    /// Runs ffmpeg off the main thread, reporting progress from its `-progress` output.
    private static func run(_ path: String, _ args: [String], duration: Double?,
                            progress: @escaping (Double) -> Void) async -> (Int32, String) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                var errData = Data()
                err.fileHandleForReading.readabilityHandler = { h in errData.append(h.availableData) }
                out.fileHandleForReading.readabilityHandler = { h in
                    guard let text = String(data: h.availableData, encoding: .utf8), let duration else { return }
                    for line in text.split(separator: "\n") where line.hasPrefix("out_time_us=") {
                        if let us = Double(line.dropFirst("out_time_us=".count)) {
                            let f = min(max(us / 1_000_000 / duration, 0), 1)
                            DispatchQueue.main.async { progress(f) }
                        }
                    }
                }
                do { try p.run() } catch { cont.resume(returning: (-1, error.localizedDescription)); return }
                p.waitUntilExit()
                out.fileHandleForReading.readabilityHandler = nil
                err.fileHandleForReading.readabilityHandler = nil
                cont.resume(returning: (p.terminationStatus, String(decoding: errData, as: UTF8.self)))
            }
        }
    }

    /// Stable short hash so two different videos with the same name don't share a copy.
    private static func shortHash(_ s: String) -> String {
        var h: UInt64 = 5381
        for b in s.utf8 { h = (h &* 33) ^ UInt64(b) }
        return String(h % 0xFFFFFF, radix: 16)
    }
}
