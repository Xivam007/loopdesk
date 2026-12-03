import SwiftUI

/// The main Loopdesk window.
///
/// Layout (top to bottom):
/// - Title, a "Playing: <clip>" status line, and the playback bar
///   (Choose Video… / Choose Folder… on the left; Show in Finder, Next, Pause on the right)
/// - "Wallpaper assignments": two side-by-side cards
///     · HOME SCREEN: preview, clip name, Choose video…, Playing/Paused badge
///     · LOCK SCREEN: preview, "Use Home Screen video" switch, "Choose a different video…" row,
///       "Play live wallpaper while Mac is locked"
/// - The folder's videos (only when a folder with several clips is chosen)
/// - Settings, then the footer note
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollViewReader { scroller in
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topBar
                Text("Wallpaper assignments").font(.title2.bold())
                HStack(alignment: .top, spacing: 20) {
                    homeCard.frame(maxHeight: .infinity, alignment: .top)
                    lockCard.frame(maxHeight: .infinity, alignment: .top)
                }
                .fixedSize(horizontal: false, vertical: true)      // both cards as tall as the taller one
                LibraryView(model: model)
                if model.videos.count > 1 { library }
                settings
                Text("Closing this window keeps your wallpaper playing. Quit Loopdesk (⌘Q) to stop it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .id("bottom")
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .onAppear {
            // Launch option for screenshots/tests: open scrolled down to the playlist.
            if CommandLine.arguments.contains("--scroll-to-playlist") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { scroller.scrollTo("bottom", anchor: .bottom) }
            }
        }
        }
        .frame(minWidth: 940, minHeight: 640)
        .onAppear { model.refreshLock() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLock()        // picks up a screen saver chosen in System Settings
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Loopdesk").font(.largeTitle.bold())
            Text(model.statusText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let job = model.conversion {
                HStack(spacing: 10) {
                    ProgressView(value: job.progress).frame(width: 160)
                    Text("Converting “\(job.name)” (\(job.format) → HEVC, same resolution) so your Mac can play it… \(Int(job.progress * 100))%"
                         + (job.queued > 0 ? " · \(job.queued) more waiting" : ""))
                        .font(.callout)
                        .lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
            }
            HStack(spacing: 10) {
                Button { model.chooseVideo() } label: { Label("Choose Video…", systemImage: "film") }
                Button { model.chooseFolder() } label: { Label("Choose Folder…", systemImage: "folder") }
                Spacer()
                Button { model.revealCurrent() } label: { Image(systemName: "magnifyingglass") }
                    .help("Show video in Finder")
                    .disabled(model.currentVideo == nil)
                Button { model.nextVideo() } label: { Label("Next", systemImage: "forward.fill") }
                    .disabled(!model.canGoNext)
                Button { model.togglePause() } label: {
                    Label(model.userPaused ? "Resume" : "Pause",
                          systemImage: model.userPaused ? "play.fill" : "pause.fill")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.currentVideo == nil)
            }
            .controlSize(.large)
        }
    }

    // MARK: Cards

    private func card<Content: View>(icon: String, title: String, subtitle: String,
                                     @ViewBuilder badge: () -> some View = { EmptyView() },
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline.weight(.bold))
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                badge()
            }
            Divider()
            content()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.10)))
    }

    private func previewImage(_ image: NSImage?, placeholder: String, maxWidth: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.85))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: placeholder).font(.system(size: 34)).foregroundStyle(.secondary)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: maxWidth)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.12)))
        .frame(maxWidth: .infinity)                       // centred in the card
    }

    private var homeCard: some View {
        card(icon: "display", title: "HOME SCREEN", subtitle: "Live desktop wallpaper", badge: {
            Label(model.isPlaying ? "Playing" : "Paused", systemImage: model.isPlaying ? "play.fill" : "pause.fill")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8)
                    .fill(model.isPlaying ? Color.green.opacity(0.18) : Color.orange.opacity(0.18)))
                .foregroundStyle(model.isPlaying ? Color.green : Color.orange)
        }) {
            previewImage(model.currentVideo.flatMap { model.thumbnails[$0] }, placeholder: "film.stack", maxWidth: 340)
            HStack {
                Text(model.currentVideo?.deletingPathExtension().lastPathComponent ?? "No video chosen")
                    .font(.title3)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(model.currentVideo == nil ? .secondary : .primary)
                Spacer(minLength: 12)
                Button("Choose video…") { model.chooseVideo() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }

    private var lockCard: some View {
        card(icon: "lock", title: "LOCK SCREEN", subtitle: "Choose what appears when your Mac is locked") {
            previewImage(model.lockPreview, placeholder: "lock.display", maxWidth: 300)

            // Which video the lock screen uses
            VStack(spacing: 0) {
                HStack {
                    Text("Use Home Screen video")
                    Spacer()
                    Toggle("", isOn: Binding(get: { model.lockMode == .sameAsHome },
                                             set: { model.setLockMode($0 ? .sameAsHome : .separate) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider().padding(.leading, 14)
                HStack {
                    let separate = model.lockMode == .separate
                    Text(separate ? (model.lockVideoName ?? "No video chosen") : "Choose a different video…")
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(separate ? .primary : .secondary)
                    Spacer(minLength: 12)
                    Button("Choose video…") { model.chooseLockVideo() }
                        .disabled(!separate)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))

            // Live playback while locked
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Play live wallpaper while Mac is locked", isOn: $model.liveLockEnabled)
                Text("The lock screen plays this video full screen while your Mac is locked. Any key or click reveals the password prompt.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
            if model.liveLockEnabled { setupHint }
        }
    }

    /// Shown only when something stops the live lock from working (otherwise hidden, as in the design).
    @ViewBuilder private var setupHint: some View {
        if !model.saverInstalled {
            hint("The Loopdesk screen saver isn't installed.", button: "Install") { model.installSaver() }
        } else if !model.saverSelected {
            hint("To play it, choose Loopdesk as your screen saver: Wallpaper settings → Screen Saver… → bottom of the list.",
                 button: "Set Up…") { model.openScreenSaverSettings() }
        } else if case .seconds = model.lockDelay {
            hint("Set “Require password after screen saver begins” to Immediately so your Mac locks while it plays.",
                 button: "Lock Screen Settings…") { model.openLockScreenSettings() }
        } else if model.lockDelay == .off {
            hint("Turn on “Require password after screen saver begins” so your Mac locks while it plays.",
                 button: "Lock Screen Settings…") { model.openLockScreenSettings() }
        }
    }

    private func hint(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(button, action: action)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
    }

    // MARK: Folder library

    private var library: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.sourceName.map { "Videos in \($0)" } ?? "Videos").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                ForEach(model.videos, id: \.self) { url in
                    Button { model.pick(url) } label: { tile(url) }
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private func tile(_ url: URL) -> some View {
        let selected = url == model.currentVideo
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.8))
                if let image = model.thumbnails[url] {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 3 : 1))
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings").font(.title3.bold()).padding(.leading, 14)
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Pause on battery power", isOn: $model.pauseOnBattery)
                Toggle("Pause when desktop is covered (full-screen apps)", isOn: $model.pauseWhenCovered)
                Toggle("Open at login", isOn: Binding(get: { model.loginEnabled },
                                                     set: { model.setLoginEnabled($0) }))
                VStack(alignment: .leading, spacing: 3) {
                    Toggle("Hide app from Dock", isOn: $model.hideFromDock)
                    Text("Loopdesk keeps running. Open this window from the menu-bar icon, Launchpad or Spotlight.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(.leading, 20)
                }
                Divider().padding(.vertical, 2)
                HStack(spacing: 12) {
                    Text("Shuffle for")
                    Picker("Shuffle for", selection: $model.shuffleTarget) {
                        Label("Home Screen", systemImage: "display").tag(AppModel.ScreenTarget.home)
                        Label("Lock Screen", systemImage: "lock").tag(AppModel.ScreenTarget.lock)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 320)
                }
                Picker("Shuffle videos", selection: Binding(get: { model.shuffleMinutes(for: model.shuffleTarget) },
                                                            set: { model.setShuffleMinutes($0, for: model.shuffleTarget) })) {
                    Text("Off").tag(0)
                    Divider()
                    Text("Every minute").tag(1)
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                    Divider()
                    Text("After each video plays").tag(Settings.afterEachVideo)
                }
                .frame(maxWidth: 320)
                PlaylistView(model: model, target: model.shuffleTarget)
                    .id(model.shuffleTarget)          // fresh hover/drag state when switching screens
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.10)))
        }
    }
}
