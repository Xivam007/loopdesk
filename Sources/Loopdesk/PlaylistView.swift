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

    private let accent = Color.purple
    private static let tilePrefix = "loopdesk-playlist:"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(alignment: .top, spacing: 12) {
                ForEach(0..<AppModel.playlistLimit, id: \.self) { slot in
                    if slot < list.count {
                        tile(list[slot], index: slot)
                    } else {
                        emptySlot(slot)
                    }
                }
            }
            Text(statusLine)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(accent.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.45), lineWidth: 1))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 22))
                .foregroundStyle(accent)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 9).fill(accent.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("Wallpaper Playlist").font(.title3.bold())
                    Text("\(list.count) Video\(list.count == 1 ? "" : "s")")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.85)))
                        .foregroundStyle(.white)
                }
                Text("Add up to \(AppModel.playlistLimit) live wallpapers for the \(isLock ? "Lock Screen" : "Home Screen") and drag to arrange the playback order.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Toggle("Random order", isOn: Binding(get: { model.isRandom(for: target) },
                                                 set: { model.setRandom($0, for: target) }))
                .toggleStyle(.switch)
                .help("Off: play in the order shown. On: pick a random video each time.")
            Button { model.chooseVideosForPlaylist(for: target) } label: { Label("Add Video", systemImage: "plus") }
                .disabled(model.isFull(for: target))
                .help(model.isFull(for: target) ? "The playlist is full (5 videos). Remove one to add another." : "Add videos")
        }
    }

    // MARK: Tiles

    private func tile(_ url: URL, index: Int) -> some View {
        let isCurrent = url == model.currentVideo(for: target)
        let missing = !FileManager.default.fileExists(atPath: url.path)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .help("Drag to reorder")
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 7).fill(Color.black.opacity(0.85))
                    if let image = model.thumbnail(for: url) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else if missing {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Text("\(index + 1)")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(isCurrent ? accent : Color.black.opacity(0.65)))
                        .padding(5)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .topTrailing) {
                    if hovered == url {
                        Button { model.removeFromPlaylist(url, for: target) } label: {
                            Image(systemName: "xmark.circle.fill").font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.black.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .padding(4)
                        .help("Remove from playlist")
                    }
                }
            }
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.callout.weight(.medium))
                .lineLimit(1).truncationMode(.middle)
            HStack(spacing: 4) {
                if missing {
                    Label("File missing", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else {
                    Image(systemName: "film")
                    Text(durationText(model.durations[url]))
                    if isCurrent {
                        Spacer(minLength: 4)
                        Text(isLock ? "Lock video" : "Now playing").foregroundStyle(accent)
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(isCurrent ? 0.08 : 0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9)
            .stroke(dropTarget == index ? accent : (isCurrent ? accent : Color.primary.opacity(0.10)),
                    lineWidth: dropTarget == index || isCurrent ? 2 : 1))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
        .onTapGesture { if !missing { model.playFromPlaylist(url, for: target) } }
        .help(missing ? url.path : (isLock ? "Click to make this the lock video. Drag to reorder." : "Click to play now. Drag to reorder."))
        .draggable(Self.tilePrefix + url.path) {
            Text(url.deletingPathExtension().lastPathComponent)
                .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(accent.opacity(0.8)))
        }
        .dropDestination(for: String.self) { items, _ in handleDrop(items, at: index) } isTargeted: { on in
            dropTarget = on ? index : (dropTarget == index ? nil : dropTarget)
        }
        .contextMenu {
            Button(isLock ? "Use as Lock Video" : "Play Now") { model.playFromPlaylist(url, for: target) }.disabled(missing)
            Button("Move Left") { model.movePlaylistItem(url, to: index - 1, for: target) }.disabled(index == 0)
            Button("Move Right") { model.movePlaylistItem(url, to: index + 1, for: target) }.disabled(index == list.count - 1)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.disabled(missing)
            Divider()
            Button("Remove from Playlist") { model.removeFromPlaylist(url, for: target) }
        }
    }

    private func emptySlot(_ slot: Int) -> some View {
        let first = slot == list.count
        return Button { model.chooseVideosForPlaylist(for: target) } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.title3)
                Text(first ? "Add or drop a video" : "Empty slot").font(.caption)
            }
            .foregroundStyle(first ? AnyShapeStyle(accent) : AnyShapeStyle(.tertiary))
            .frame(maxWidth: .infinity, minHeight: 120)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 9)
            .strokeBorder(dropTarget == slot ? accent : Color.primary.opacity(0.18),
                          style: StrokeStyle(lineWidth: dropTarget == slot ? 2 : 1, dash: [5, 4])))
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
