import SwiftUI

/// "GIFs": animated GIFs as wallpapers, kept apart from the video Library. Each GIF is converted once
/// to a looping video (small pixel-art GIFs are scaled up sharp), then works like any wallpaper.
/// Click a tile to set it on the Home Screen; hover for Lock Screen; right-click for more.
struct GIFView: View {
    @ObservedObject var model: AppModel
    @State private var hovered: URL?
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("GIFs").font(Theme.display(.title2))
                    if !model.gifs.isEmpty {
                        Text("\(model.gifs.count)").font(Theme.readout(.callout)).foregroundStyle(Theme.inkSoft)
                    }
                    Text("Animated GIFs as wallpapers. Click one to set it on the Home Screen").font(.callout).foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Button { model.chooseGIFs() } label: { Label("Add GIFs…", systemImage: "plus") }
                    .glassButton(prominent: true)
            }
            if model.gifs.isEmpty {
                Button { model.chooseGIFs() } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.stack").font(.title2)
                        Text("Drop GIFs here or click to add them. Each one plays as a smooth, endless wallpaper.").font(.callout)
                    }
                    .foregroundStyle(Theme.inkSoft)
                    .frame(maxWidth: .infinity, minHeight: 100)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(dropTargeted ? Theme.wave : Theme.inkFaint, style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: [6, 5])))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 178, maximum: 260), spacing: 16)], alignment: .leading, spacing: 18) {
                    ForEach(model.gifs, id: \.self) { tile($0) }
                }
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(dropTargeted ? Theme.wave : .clear, lineWidth: 2))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let g = urls.filter(Settings.isGIF)
            model.addGIFs(g)
            return !g.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    private func tile(_ url: URL) -> some View {
        let missing = !FileManager.default.fileExists(atPath: url.path)
        let info = model.videoInfo[url]
        let isHome = url == model.currentVideo
        let isLock = url == model.currentVideo(for: .lock) && model.lockMode == .separate
        let converting = model.conversion?.name == url.deletingPathExtension().lastPathComponent
        let ready = VideoCompat.hasPlayableCopy(url)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.black
                if hovered == url, !missing {
                    AnimatedGIF(url: url)                       // plays only while hovered (saves power)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let image = model.thumbnail(for: url) {
                    Image(nsImage: image).resizable().interpolation(.none).aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: missing ? "exclamationmark.triangle" : "photo").foregroundStyle(missing ? Theme.warn : Theme.inkFaint)
                }
                if converting {
                    ProgressView(value: model.conversion?.progress ?? 0).progressViewStyle(.circular).controlSize(.small)
                        .padding(8).glassCapsule()
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    badge("GIF", highlight: true)
                    if let info, VideoCompat.gifScale(width: info.width, height: info.height) > 1 {
                        badge("Sharp ×\(VideoCompat.gifScale(width: info.width, height: info.height))", highlight: false)
                    }
                }
                .padding(8)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    if isHome { chip("Home", icon: "display") }
                    if isLock { chip("Lock", icon: "lock.fill") }
                }
                .padding(6)
            }
            .overlay(alignment: .topTrailing) {
                if hovered == url, !missing {
                    HStack(spacing: 4) {
                        iconButton("display", help: "Set as Home Screen") { model.setHomeVideo(url) }
                        iconButton("lock.fill", help: "Set as Lock Screen") { model.setLockVideo(url) }
                    }
                    .padding(6)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isHome ? Theme.sun : Color.white.opacity(0.3), lineWidth: isHome ? 3 : 1))
            .shadow(color: .black.opacity(isHome ? 0.25 : 0.14), radius: isHome ? 12 : 6, y: 4)
            .scaleEffect(hovered == url ? 1.025 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)

            Text(url.deletingPathExtension().lastPathComponent)
                .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(detail(info, missing: missing, converting: converting, ready: ready))
                .font(Theme.readout(.caption2)).foregroundStyle(Theme.inkSoft).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
        .onTapGesture { if !missing { model.setHomeVideo(url) } }
        .help(missing ? "File missing: \(url.path)" : "Click to set as the Home Screen wallpaper")
        .contextMenu {
            Button("Set as Home Screen") { model.setHomeVideo(url) }.disabled(missing)
            Button("Set as Lock Screen") { model.setLockVideo(url) }.disabled(missing)
            Divider()
            Button("Add to Home Screen Playlist") { model.addToPlaylist([url], for: .home) }
                .disabled(missing || model.isFull(for: .home) || model.playlist(for: .home).contains(url))
            Button("Add to Lock Screen Playlist") { model.addToPlaylist([url], for: .lock) }
                .disabled(missing || model.isFull(for: .lock) || model.playlist(for: .lock).contains(url))
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.disabled(missing)
            Button("Remove from GIFs") { model.removeGIF(url) }
        }
    }

    private func detail(_ info: AppModel.VideoInfo?, missing: Bool, converting: Bool, ready: Bool) -> String {
        if missing { return "File missing" }
        var parts: [String] = []
        if let info, info.width > 0 { parts.append("\(info.width)×\(info.height)") }
        if let info, info.duration > 0 { parts.append(String(format: "%.1f s", info.duration)) }
        parts.append(converting ? "preparing…" : ready ? "ready" : VideoCompat.ffmpegPath == nil ? "needs ffmpeg" : "prepares when used")
        return parts.joined(separator: " · ")
    }

    private func badge(_ text: String, highlight: Bool) -> some View {
        Text(text).font(Theme.readout(.caption2, weight: .bold))
            .padding(.horizontal, 7).padding(.vertical, 3).foregroundStyle(Color.white)
            .glassCapsule(tint: highlight ? Theme.wave : nil)
    }
    private func chip(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 3).foregroundStyle(.white).glassCapsule()
    }
    private func iconButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.caption.weight(.semibold)).frame(width: 28, height: 26).foregroundStyle(.white).glassCapsule()
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// Plays a GIF in place (AppKit animates it natively), inside the tile's size: the image view must not
/// push its own (often much larger) pixel size into the layout.
struct AnimatedGIF: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> NSView {
        let v = NSView(); v.wantsLayer = true; v.layer?.masksToBounds = true
        let iv = NSImageView(); iv.image = NSImage(contentsOf: url); iv.animates = true
        iv.imageScaling = .scaleProportionallyUpOrDown; iv.translatesAutoresizingMaskIntoConstraints = false
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            iv.setContentHuggingPriority(.init(1), for: axis); iv.setContentCompressionResistancePriority(.init(1), for: axis)
            v.setContentHuggingPriority(.init(1), for: axis); v.setContentCompressionResistancePriority(.init(1), for: axis)
        }
        iv.layer?.magnificationFilter = .nearest
        v.addSubview(iv)
        NSLayoutConstraint.activate([iv.leadingAnchor.constraint(equalTo: v.leadingAnchor), iv.trailingAnchor.constraint(equalTo: v.trailingAnchor),
                                     iv.topAnchor.constraint(equalTo: v.topAnchor), iv.bottomAnchor.constraint(equalTo: v.bottomAnchor)])
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 10, height: proposal.height ?? 10)     // always the size SwiftUI offers
    }
}
