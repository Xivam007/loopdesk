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
                Text("No wallpapers match “\(search)”.").font(.callout).foregroundStyle(Theme.inkSoft)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 178, maximum: 260), spacing: 16)],
                          alignment: .leading, spacing: 18) {
                    ForEach(items, id: \.self) { tile($0) }
                }
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(dropTargeted ? Theme.wave : Color.clear, lineWidth: 2))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let videos = urls.filter(AppModel.isVideo)
            model.addToLibrary(videos)
            videos.forEach(model.ensurePlayable)
            return !videos.isEmpty
        } isTargeted: { dropTargeted = $0 }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Library").font(Theme.display(.title2))
                if !model.library.isEmpty {
                    Text("\(model.library.count)").font(Theme.readout(.callout)).foregroundStyle(Theme.inkSoft)
                }
                Text("Click one to set it on the Home Screen").font(.callout).foregroundStyle(Theme.inkSoft)
            }
            Spacer(minLength: 12)
            if model.library.count > 6 {
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)
            }
            Button { model.chooseVideosForLibrary() } label: { Label("Add Videos…", systemImage: "plus") }
                .glassButton(prominent: true)
        }
    }

    private var emptyState: some View {
        Button { model.chooseVideosForLibrary() } label: {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down").font(.title2)
                Text("Drop videos here or click to add them. Wallpapers you use show up here too.").font(.callout)
            }
            .foregroundStyle(Theme.inkSoft)
            .frame(maxWidth: .infinity, minHeight: 100)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(dropTargeted ? Theme.wave : Theme.inkFaint, style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1, dash: [6, 5])))
    }

    // MARK: Tile

    private func tile(_ url: URL) -> some View {
        let missing = !FileManager.default.fileExists(atPath: url.path)
        let info = model.videoInfo[url]
        let isHome = url == model.currentVideo
        let isLock = url == model.currentVideo(for: .lock) && model.lockMode == .separate
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.black
                if let image = model.thumbnail(for: url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: missing ? "exclamationmark.triangle" : "film")
                        .foregroundStyle(missing ? Theme.warn : Theme.inkFaint)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topLeading) { badges(info) }
            .overlay(alignment: .bottomLeading) { inUseChips(home: isHome, lock: isLock) }
            .overlay(alignment: .topTrailing) {
                if hovered == url, !missing { hoverButtons(url) }
            }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isHome ? Theme.sun : Color.white.opacity(0.3), lineWidth: isHome ? 3 : 1))
            .shadow(color: .black.opacity(isHome ? 0.25 : 0.14), radius: isHome ? 12 : 6, y: 4)
            .scaleEffect(hovered == url ? 1.025 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)

            Text(url.deletingPathExtension().lastPathComponent)
                .font(.callout.weight(.medium))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(detailLine(url, info: info, missing: missing))
                .font(Theme.readout(.caption2))
                .foregroundStyle(formatWarning(url, info) ? Theme.warn : Theme.inkSoft)
                .lineLimit(1)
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
        .padding(8)
    }

    private func badge(_ text: String, highlight: Bool) -> some View {
        Text(text)
            .font(Theme.readout(.caption2, weight: .bold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(Color.white)
            .glassCapsule(tint: highlight ? Theme.sun : nil)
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
            .padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(.white)
            .glassCapsule()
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
                .frame(width: 28, height: 26)
                .foregroundStyle(.white)
                .glassCapsule()
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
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
