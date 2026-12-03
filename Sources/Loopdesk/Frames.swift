import AVFoundation
import CoreGraphics

/// Picks a frame that actually shows the video, for thumbnails and the lock-screen still.
/// Many wallpaper clips fade in or sit on black for long stretches, so instead of a fixed time
/// it samples the clip and takes the frame with the most visible detail (brightness + contrast).
enum Frames {
    /// Best frame time, chosen from `samples` evenly spaced points (5%…95% of the clip).
    static func representativeTime(of asset: AVAsset, samples: Int = 12) async -> CMTime {
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration.isFinite, duration > 0.2 else { return .zero }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 96, height: 96)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.3, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.3, preferredTimescale: 600)

        var best = CMTime(seconds: duration * 0.25, preferredTimescale: 600)
        var bestScore = -1.0
        for i in 0..<samples {
            let fraction = 0.05 + 0.9 * Double(i) / Double(max(samples - 1, 1))
            let t = CMTime(seconds: duration * fraction, preferredTimescale: 600)
            guard let (image, actual) = try? await generator.image(at: t) else { continue }
            let score = visibility(image)
            if score > bestScore { bestScore = score; best = actual }
        }
        return best
    }

    /// Mean luminance plus spread, both 0…1. Black or flat frames score near 0.
    static func visibility(_ image: CGImage) -> Double {
        let w = 32, h = 32
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var lum = [Double]()
        lum.reserveCapacity(w * h)
        for p in stride(from: 0, to: pixels.count, by: 4) {
            lum.append((0.2126 * Double(pixels[p]) + 0.7152 * Double(pixels[p + 1]) + 0.0722 * Double(pixels[p + 2])) / 255)
        }
        let mean = lum.reduce(0, +) / Double(lum.count)
        let sd = (lum.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(lum.count)).squareRoot()
        return mean + 2 * sd
    }

    /// Image at the representative time, at most `maxSize` (nil = full resolution).
    static func representativeImage(of url: URL, maxSize: CGSize?) async -> CGImage? {
        let asset = AVURLAsset(url: VideoCompat.playableURL(url))
        let t = await representativeTime(of: asset)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let maxSize { generator.maximumSize = maxSize }
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try? await generator.image(at: t).image
    }
}
