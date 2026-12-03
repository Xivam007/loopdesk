import SwiftUI

/// "Wallpaper Library": every video you've used or added, newest first, with its real quality.
/// Click a tile to set it as the Home Screen wallpaper; hover for Lock Screen; right-click for more.
struct LibraryView: View {
    @ObservedObject var model: AppModel
    @State private var search = ""
    @State private var hovered: URL?
    @State private var dropTargeted = false

    private var items: [URL] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.library }
        return model.library.filter { $0.deletingPathExtension().lastPathComponent.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.library.isEmpty {
                emptyState
            } else if items.isEmpty {
                Text("No wallpapers match “\(search)”.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items, id: \.self) { tile($0) }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 14)
            .stroke(dropTargeted ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: dropTargeted ? 2 : 1))
        .dropDestination(for: URL.self) { urls, _ in
            let videos = urls.filter(AppModel.isVideo)
            model.addToLibrary(videos)
            videos.forEach(model.ensurePlayable)
            return !videos.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 26))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("WALLPAPER LIBRARY").font(.headline.weight(.bold))
                    if !model.library.isEmpty {
                        Text("\(model.library.count)")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.85)))
                            .foregroundStyle(.white)
                    }
                }
                Text("Every wallpaper you've used, with its real quality. Click to set it on the Home Screen.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if model.library.count > 6 {
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
            }
            Button { model.chooseVideosForLibrary() } label: { Label("Add Videos…", systemImage: "plus") }
        }
    }

    private var emptyState: some View {
        Button { model.chooseVideosForLibrary() } label: {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down").font(.title2)
                Text("Drop videos here or click to add them. Wallpapers you use show up here too.").font(.callout)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 100)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    // MARK: Tile

    private func tile(_ url: URL) -> some View {
        let missing = !FileManager.default.fileExists(atPath: url.path)
        let info = model.videoInfo[url]
        let isHome = url == model.currentVideo
        let isLock = url == model.currentVideo(for: .lock) && model.lockMode == .separate
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.85))
                if let image = model.thumbnail(for: url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: missing ? "exclamationmark.triangle" : "film")
                        .foregroundStyle(missing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }
            .frame(width: 192, height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .topLeading) { badges(info) }
            .overlay(alignment: .bottomLeading) { inUseChips(home: isHome, lock: isLock) }
            .overlay(alignment: .topTrailing) {
                if hovered == url, !missing { hoverButtons(url) }
            }
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(isHome ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: isHome ? 2 : 1))

            Text(url.deletingPathExtension().lastPathComponent)
                .font(.callout.weight(.medium))
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 192, alignment: .leading)
            Text(detailLine(url, info: info, missing: missing))
                .font(.caption)
                .foregroundStyle(formatWarning(url, info) ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .frame(width: 192, alignment: .leading)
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
            Button("Remove from Library") { model.removeFromLibrary(url) }
        }
    }

    private func badges(_ info: AppModel.VideoInfo?) -> some View {
        HStack(spacing: 4) {
            if let info, !info.quality.isEmpty {
                badge(info.quality, highlight: info.quality == "4K" || info.quality == "8K")
            }
            if let info, info.fps >= 50 { badge("\(Int(info.fps.rounded())) fps", highlight: false) }
        }
        .padding(6)
    }

    private func badge(_ text: String, highlight: Bool) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(highlight ? Color.accentColor : Color.black.opacity(0.65)))
            .foregroundStyle(.white)
    }

    @ViewBuilder private func inUseChips(home: Bool, lock: Bool) -> some View {
        if home || lock {
            HStack(spacing: 4) {
                if home { chip("Home", icon: "display") }
                if lock { chip("Lock", icon: "lock.fill") }
            }
            .padding(6)
        }
    }

    private func chip(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.7)))
            .foregroundStyle(.white)
    }

    private func hoverButtons(_ url: URL) -> some View {
        HStack(spacing: 4) {
            iconButton("display", help: "Set as Home Screen") { model.setHomeVideo(url) }
            iconButton("lock.fill", help: "Set as Lock Screen") { model.setLockVideo(url) }
        }
        .padding(6)
    }

    private func iconButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.7)))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Text

    private func detailLine(_ url: URL, info: AppModel.VideoInfo?, missing: Bool) -> String {
        if missing { return "File missing" }
        guard let info else { return "Reading…" }
        var parts: [String] = []
        if info.width > 0 { parts.append("\(info.width)×\(info.height)") }
        if info.duration > 0 {
            let s = Int(info.duration.rounded())
            parts.append(String(format: "%d:%02d", s / 60, s % 60))
        }
        if let fmt = info.unsupportedFormat {
            if VideoCompat.hasPlayableCopy(url) { parts.append("\(fmt) · converted") }
            else if model.conversion?.name == url.deletingPathExtension().lastPathComponent { parts.append("\(fmt) · converting…") }
            else if VideoCompat.ffmpegPath == nil { parts.append("\(fmt) · can't play") }
            else { parts.append("\(fmt) · converts when used") }
        }
        return parts.joined(separator: " · ")
    }

    private func formatWarning(_ url: URL, _ info: AppModel.VideoInfo?) -> Bool {
        info?.unsupportedFormat != nil && !VideoCompat.hasPlayableCopy(url) && VideoCompat.ffmpegPath == nil
    }
}
