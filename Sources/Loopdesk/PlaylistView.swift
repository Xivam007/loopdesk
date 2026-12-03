import SwiftUI
import UniformTypeIdentifiers

/// "Wallpaper Playlist" for one screen: up to 5 videos in playback order. Drag tiles to reorder, drop
/// videos from Finder to add, click a tile to use it now. The same view shows the Home Screen or the
/// Lock Screen playlist (`target`); each has its own saved list, order and schedule.
struct PlaylistView: View {
    @ObservedObject var model: AppModel
    let target: AppModel.ScreenTarget
    private var list: [URL] { model.playlist(for: target) }
    private var isLock: Bool { target == .lock }
    @State private var hovered: URL?
    @State private var dropTarget: Int?          // slot index highlighted while dragging over it

    private static let tilePrefix = "loopdesk-playlist:"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            VStack(spacing: 6) {
                ForEach(0..<AppModel.playlistLimit, id: \.self) { slot in
                    if slot < list.count {
                        row(list[slot], index: slot)
                    } else {
                        emptyRow(slot)
                    }
                }
            }
            Text(statusLine)
                .font(.callout)
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Playlist").font(Theme.display(.title2)).lineLimit(1).fixedSize()
                Text("\(list.count) of \(AppModel.playlistLimit)").font(Theme.readout(.callout)).foregroundStyle(Theme.inkSoft)
                    .fixedSize()
                Label(isLock ? "Lock Screen" : "Home Screen", systemImage: isLock ? "lock" : "display")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .glassCapsule()
            }
            Spacer(minLength: 12)
            Toggle("Random order", isOn: Binding(get: { model.isRandom(for: target) },
                                                 set: { model.setRandom($0, for: target) }))
                .toggleStyle(.switch)
                .lineLimit(1)
                .fixedSize()
                .help("Off: play in the order shown. On: pick a random video each time.")
            Button { model.chooseVideosForPlaylist(for: target) } label: { Label("Add Video", systemImage: "plus") }
                .glassButton()
                .disabled(model.isFull(for: target))
                .help(model.isFull(for: target) ? "The playlist is full (5 videos). Remove one to add another." : "Add videos")
        }
    }

    // MARK: Rows

    private func row(_ url: URL, index: Int) -> some View {
        let isCurrent = url == model.currentVideo(for: target)
        let missing = !FileManager.default.fileExists(atPath: url.path)
        return HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(Theme.inkFaint)
                .help("Drag to reorder")
            Text("\(index + 1)")
                .font(.system(.title3, design: .rounded).weight(.heavy))
                .monospacedDigit()
                .foregroundStyle(isCurrent ? Theme.sun : Theme.ink)
                .frame(width: 22)
            ZStack {
                Color.black
                if let image = model.thumbnail(for: url) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else if missing {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warn)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isCurrent ? Theme.sun : Color.white.opacity(0.3), lineWidth: isCurrent ? 2.5 : 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle)
                if missing {
                    Label("File missing", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.warn)
                } else {
                    HStack(spacing: 8) {
                        Text(durationText(model.durations[url])).font(Theme.readout(.caption))
                        if isCurrent {
                            Label(isLock ? "Lock video" : "Now playing", systemImage: isLock ? "lock.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.sun)
                        }
                    }
                    .foregroundStyle(Theme.inkSoft)
                }
            }
            Spacer(minLength: 8)
            Button { model.removeFromPlaylist(url, for: target) } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold))
            }
            .glassButton()
            .opacity(hovered == url ? 1 : 0.55)
            .help("Remove from playlist")
            .accessibilityLabel("Remove from playlist")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.primary.opacity(isCurrent ? 0.08 : (hovered == url ? 0.05 : 0.0))))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(dropTarget == index ? Theme.wave : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
        .onTapGesture { if !missing { model.playFromPlaylist(url, for: target) } }
        .help(missing ? url.path : (isLock ? "Click to make this the lock video. Drag to reorder." : "Click to play now. Drag to reorder."))
        .draggable(Self.tilePrefix + url.path) {
            Text(url.deletingPathExtension().lastPathComponent)
                .padding(8).glassCapsule()
        }
        .dropDestination(for: String.self) { items, _ in handleDrop(items, at: index) } isTargeted: { on in
            dropTarget = on ? index : (dropTarget == index ? nil : dropTarget)
        }
        .contextMenu {
            Button(isLock ? "Use as Lock Video" : "Play Now") { model.playFromPlaylist(url, for: target) }.disabled(missing)
            Button("Move Up") { model.movePlaylistItem(url, to: index - 1, for: target) }.disabled(index == 0)
            Button("Move Down") { model.movePlaylistItem(url, to: index + 1, for: target) }.disabled(index == list.count - 1)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.disabled(missing)
            Divider()
            Button("Remove from Playlist") { model.removeFromPlaylist(url, for: target) }
        }
    }

    private func emptyRow(_ slot: Int) -> some View {
        let first = slot == list.count
        return Button { model.chooseVideosForPlaylist(for: target) } label: {
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal").opacity(0)
                Text("\(slot + 1)")
                    .font(.system(.title3, design: .rounded).weight(.heavy))
                    .monospacedDigit()
                    .frame(width: 22)
                Image(systemName: "plus.circle")
                Text(first ? "Add or drop a video" : "Empty").font(.callout)
                Spacer()
            }
            .foregroundStyle(first ? Theme.wave : Theme.inkFaint)
            .padding(.horizontal, 12).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(dropTarget == slot ? Theme.wave : Theme.hairline,
                          style: StrokeStyle(lineWidth: dropTarget == slot ? 2 : 1, dash: [6, 5])))
        .dropDestination(for: String.self) { items, _ in handleDrop(items, at: slot) } isTargeted: { on in
            dropTarget = on ? slot : (dropTarget == slot ? nil : dropTarget)
        }
        .help("Add videos (or drop them here from Finder)")
    }

    // MARK: Drop handling

    /// Tile drags carry "loopdesk-playlist:<path>" (reorder). Finder drags carry file URLs or paths (add).
    private func handleDrop(_ items: [String], at index: Int) -> Bool {
        dropTarget = nil
        var handled = false
        var newFiles: [URL] = []
        for item in items {
            if item.hasPrefix(Self.tilePrefix) {
                let url = URL(fileURLWithPath: String(item.dropFirst(Self.tilePrefix.count)))
                model.movePlaylistItem(url, to: min(index, list.count - 1), for: target)
                handled = true
            } else if let url = URL(string: item), url.isFileURL {
                newFiles.append(url)
            } else if item.hasPrefix("/") {
                newFiles.append(URL(fileURLWithPath: item))
            }
        }
        if !newFiles.isEmpty, model.addToPlaylist(newFiles, at: index, for: target) > 0 { handled = true }
        return handled
    }

    // MARK: Text

    private func durationText(_ seconds: Double?) -> String {
        guard let seconds else { return "--:--" }
        let s = Int(seconds.rounded())
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private var statusLine: String {
        let order = model.isRandom(for: target) ? "in random order" : "in this order"
        let count = model.playable(for: target).count
        let minutes = model.shuffleMinutes(for: target)
        let every = minutes == 1 ? "every minute" : minutes == 60 ? "every hour" : "every \(minutes) minutes"
        if isLock {
            if model.lockMode == .sameAsHome {
                return "The Lock Screen uses your Home Screen video right now. Turn off “Use Home Screen video” in the Lock Screen card to use this playlist; it's kept as is until then."
            }
            if list.isEmpty { return "Add videos to rotate the lock video while your Mac is locked." }
            if !model.liveLockEnabled { return "Turn on “Play live wallpaper while Mac is locked” in the Lock Screen card to play this playlist." }
            switch minutes {
            case 0: return "Shuffle videos is Off for the Lock Screen: it plays the lock video only. Click a video to make it the lock video."
            case Settings.afterEachVideo:
                return count > 1 ? "While your Mac is locked, moves to the next video each time one finishes, \(order)." : "Add another video to rotate."
            default:
                return count > 1 ? "While your Mac is locked, changes the lock video \(every), \(order)." : "Add another video to rotate."
            }
        }
        if list.isEmpty {
            return "Add videos to rotate your Home Screen wallpaper. Until then, Shuffle videos uses the chosen folder."
        }
        switch minutes {
        case 0:
            return "Shuffle videos is Off: click a video to play it, or use Next. Pick a schedule above to change automatically."
        case Settings.afterEachVideo:
            return count > 1 ? "Moves to the next video each time one finishes playing, \(order)." : "Add another video to rotate."
        default:
            return count > 1 ? "Changes the Home Screen wallpaper \(every), \(order)." : "Add another video to rotate."
        }
    }
}
