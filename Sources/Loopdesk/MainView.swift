import SwiftUI

/// The main Loopdesk window: Liquid Glass floating over your live wallpaper.
///
/// - A glass toolbar in the title-bar strip: app name, now playing, Choose Video… / Choose Folder…,
///   Show in Finder, Next, Pause
/// - Bento panels: Home Screen (live preview, clip, Choose video…) | Lock Screen (live preview with the
///   lock clock, Use Home Screen video, Choose a different video…, Play live wallpaper while locked)
/// - Library (grid), the chosen folder's videos, then Settings | Playlist
/// The window's background is the wallpaper itself, so the glass takes on its colours.
struct MainView: View {
    @ObservedObject var model: AppModel
    @StateObject private var lockPreview = LockPreviewPlayer()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            LiveBackdrop(player: model.currentVideo == nil ? nil : model.wallpaper.player,
                         still: model.currentVideo.flatMap { model.thumbnails[$0] })
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let job = model.conversion { conversionBar(job) }
                        // Home | link dial | Lock: twin panes of equal size, the dial between them.
                        HStack(alignment: .center, spacing: 16) {
                            homePane.frame(maxWidth: .infinity, maxHeight: .infinity)
                            LinkDial(player: model.wallpaper.player,
                                     linked: model.lockMode == .sameAsHome) {
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                                    model.setLockMode(model.lockMode == .sameAsHome ? .separate : .sameAsHome)
                                }
                            }
                            lockPane.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .fixedSize(horizontal: false, vertical: true)      // both panes as tall as the taller one
                        LibraryView(model: model)
                            .padding(22)
                            .glassPanel()
                        GIFView(model: model)
                            .padding(22)
                            .glassPanel()
                        if model.videos.count > 1 { folderPane }
                        HStack(alignment: .top, spacing: 18) {
                            settingsPane.frame(width: 360)
                            PlaylistView(model: model, target: model.shuffleTarget)
                                .id(model.shuffleTarget)          // fresh hover/drag state when switching screens
                                .padding(22)
                                .glassPanel()
                                .frame(maxWidth: .infinity)
                        }
                        footer.id("bottom")
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 74)                 // clears the floating toolbar
                    .padding(.bottom, 22)
                }
                .scrollContentBackground(.hidden)
                // Scroll edge: content dissolves as it slides under the floating glass toolbar.
                .mask(VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 72)
                    Color.black
                })
                .onAppear {
                    // Launch option for screenshots/tests: open scrolled down to the playlist.
                    if CommandLine.arguments.contains("--scroll-to-playlist") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { scroller.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            }
            toolbar
        }
        .frame(minWidth: 980, minHeight: 680)
        .onAppear {
            model.refreshLock()
            lockPreview.show(model.lockMode == .separate ? model.currentVideo(for: .lock) : nil)
        }
        .onDisappear { lockPreview.stop() }
        .onChange(of: model.lockVideoName) {
            lockPreview.show(model.lockMode == .separate ? model.currentVideo(for: .lock) : nil)
        }
        .onChange(of: model.lockMode) {
            lockPreview.show(model.lockMode == .separate ? model.currentVideo(for: .lock) : nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLock()        // picks up a screen saver chosen in System Settings
        }
    }

    // MARK: Toolbar (floats in the title-bar strip)

    private var homeInfo: AppModel.VideoInfo? { model.currentVideo.flatMap { model.videoInfo[$0] } }

    private func specs(_ info: AppModel.VideoInfo?) -> String {
        guard let info, info.width > 0 else { return "" }
        var s = "\(info.width)×\(info.height)"
        if info.fps > 0 { s += " · \(Int(info.fps.rounded())) fps" }
        return s
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text("Loopdesk").font(.system(.title3, design: .rounded).weight(.heavy))
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 18)
                Image(systemName: model.isPlaying ? "play.fill" : "pause.fill")
                    .foregroundStyle(model.isPlaying ? Theme.sun : Theme.inkSoft)
                    .font(.caption)
                    .accessibilityLabel(model.statusText)
                Text(model.currentVideo?.deletingPathExtension().lastPathComponent ?? "No video chosen")
                    .font(.callout.weight(.medium))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(minWidth: 60, maxWidth: 240, alignment: .leading)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassCapsule()
            .layoutPriority(-1)                // shrinks before the buttons do

            Spacer(minLength: 8)

            GlassCluster(spacing: 8) {
                HStack(spacing: 8) {
                    Button { model.chooseVideo() } label: { Label("Choose Video…", systemImage: "film") }
                        .glassButton()
                    Button { model.chooseFolder() } label: { Label("Choose Folder…", systemImage: "folder") }
                        .glassButton()
                    Button { model.revealCurrent() } label: { Image(systemName: "magnifyingglass") }
                        .glassButton()
                        .help("Show video in Finder")
                        .accessibilityLabel("Show video in Finder")
                        .disabled(model.currentVideo == nil)
                    Button { model.nextVideo() } label: { Label("Next", systemImage: "forward.fill") }
                        .glassButton()
                        .disabled(!model.canGoNext)
                    Button { model.togglePause() } label: {
                        Label(model.userPaused ? "Resume" : "Pause",
                              systemImage: model.userPaused ? "play.fill" : "pause.fill")
                            .frame(minWidth: 78)
                    }
                    .glassButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.currentVideo == nil)
                }
                .fixedSize()
            }
            .controlSize(.large)
        }
        .padding(.leading, 84)                 // clear of the window's close / minimise / zoom buttons
        .padding(.trailing, 16)
        .padding(.top, 10)
    }

    private func shuffleLabel(_ m: Int) -> String {
        switch m {
        case 0: return "Off"
        case 1: return "Every minute"
        case 60: return "Every hour"
        case Settings.afterEachVideo: return "After each video"
        default: return "Every \(m) min"
        }
    }

    private func conversionBar(_ job: AppModel.ConversionJob) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: job.progress).frame(width: 180).tint(Theme.sun)
            Text(job.format == "GIF" ? "Preparing GIF “\(job.name)” as a smooth looping wallpaper… \(Int(job.progress * 100))%" : "Converting “\(job.name)” (\(job.format) → HEVC, same resolution) so your Mac can play it… \(Int(job.progress * 100))%"
                 + (job.queued > 0 ? " · \(job.queued) more waiting" : ""))
                .font(.callout)
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassCapsule()
        .accessibilityElement(children: .combine)
    }

    // MARK: Panes

    private func paneTitle(_ title: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(alignment: .center) {
            Text(title).font(Theme.display(.title2))
            Spacer()
            trailing()
        }
    }

    private var homePane: some View {
        VStack(alignment: .leading, spacing: 16) {
            paneTitle("Home Screen") { LiveBadge(playing: model.isPlaying) }
            GlassScreen {
                ZStack {
                    Color.black
                    if model.currentVideo != nil {
                        if reduceMotion, let img = model.currentVideo.flatMap({ model.thumbnails[$0] }) {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            PlayerSurface(player: model.wallpaper.player)
                        }
                    } else {
                        emptyScreen("Choose a video to bring your desktop to life", icon: "film.stack")
                    }
                }
            }
            VStack(spacing: 0) {
                SettingRow(title: model.currentVideo?.deletingPathExtension().lastPathComponent ?? "No video chosen",
                           detail: { let s = specs(homeInfo); return s.isEmpty ? nil : s + (homeInfo.map { "  ·  " + $0.quality } ?? "") }()) {
                    Button("Choose video…") { model.chooseVideo() }
                        .glassButton(prominent: true)
                }
                SettingRow(title: "Shuffle",
                           detail: model.playlist(for: .home).isEmpty ? "Uses the chosen folder" : "\(model.playlist(for: .home).count) videos in the Home playlist",
                           last: true) {
                    Text(shuffleLabel(model.shuffleMinutes(for: .home)))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(model.shuffleMinutes(for: .home) == 0 ? Theme.inkSoft : Theme.ink)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassPanel()
    }

    private var lockPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            paneTitle("Lock Screen") {
                Label(model.liveLockEnabled ? "Live" : "Still", systemImage: model.liveLockEnabled ? "lock.fill" : "lock")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .glassCapsule()
            }
            GlassScreen {
                ZStack {
                    Color.black
                    lockSurface.opacity(model.liveLockEnabled ? 1 : 0.4)
                    lockClock
                }
            }
            VStack(spacing: 0) {
                SettingRow(title: model.lockMode == .separate ? (model.lockVideoName ?? "No video chosen") : "Same as Home Screen",
                           detail: model.lockMode == .separate ? nil : "Unlink with the dial to choose a different video.") {
                    Button("Choose video…") { model.chooseLockVideo() }
                        .glassButton()
                        .disabled(model.lockMode != .separate)
                }
                .foregroundStyle(model.lockMode == .separate ? Theme.ink : Theme.inkSoft)
                SettingRow(title: "Play live wallpaper while Mac is locked",
                           detail: "The lock screen plays this video full screen while your Mac is locked. Any key or click reveals the password prompt.",
                           last: true) {
                    Toggle("Play live wallpaper while Mac is locked", isOn: $model.liveLockEnabled)
                        .toggleStyle(.switch).labelsHidden()
                }
            }
            if model.liveLockEnabled { setupHint }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxHeight: .infinity, alignment: .top)
        .glassPanel()
    }

    @ViewBuilder private var lockSurface: some View {
        if reduceMotion, let img = model.lockPreview {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
        } else if model.lockMode == .sameAsHome, model.currentVideo != nil {
            PlayerSurface(player: model.wallpaper.player)
        } else if model.lockMode == .separate, model.lockVideoName != nil {
            PlayerSurface(player: lockPreview.player)
        } else if let img = model.lockPreview {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
        } else {
            emptyScreen("Choose a lock screen video", icon: "lock.display")
        }
    }

    /// The macOS lock-screen date and time over the preview.
    private var lockClock: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.caption2.weight(.semibold))
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(Color.white.opacity(0.95))
            .shadow(color: .black.opacity(0.45), radius: 5)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 10)
        }
        .accessibilityHidden(true)
    }

    private func emptyScreen(_ text: String, icon: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title)
            Text(text).font(.callout)
        }
        .foregroundStyle(Color.white.opacity(0.7))
        .multilineTextAlignment(.center)
        .padding()
    }

    /// Shown only when something stops the live lock from working.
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
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .symbolRenderingMode(.multicolor)
                .fixedSize(horizontal: false, vertical: true)
            Button(button, action: action).glassButton(prominent: true, tint: Theme.warn)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 16)
    }

    // MARK: Folder

    private var folderPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(model.sourceName.map { "Videos in \($0)" } ?? "Videos").font(Theme.display(.title3))
                Text("\(model.videos.count)").font(Theme.readout(.callout)).foregroundStyle(Theme.inkSoft)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(model.videos, id: \.self) { url in
                        Button { model.pick(url) } label: { folderTile(url) }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(22)
        .glassPanel()
    }

    private func folderTile(_ url: URL) -> some View {
        let selected = url == model.currentVideo
        return VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.black
                if let image = model.thumbnails[url] {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 160, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Theme.sun : Color.white.opacity(0.25), lineWidth: selected ? 2.5 : 1))
            Text(url.deletingPathExtension().lastPathComponent)
                .font(.caption)
                .lineLimit(1).truncationMode(.middle)
                .frame(width: 160, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    // MARK: Settings

    private var settingsPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settings").font(Theme.display(.title2))
            VStack(spacing: 0) {
                SettingRow(title: "Pause on battery power") {
                    Toggle("Pause on battery power", isOn: $model.pauseOnBattery).toggleStyle(.switch).labelsHidden()
                }
                SettingRow(title: "Pause when desktop is covered", detail: "Full-screen apps") {
                    Toggle("Pause when desktop is covered", isOn: $model.pauseWhenCovered).toggleStyle(.switch).labelsHidden()
                }
                SettingRow(title: "Open at login") {
                    Toggle("Open at login", isOn: Binding(get: { model.loginEnabled }, set: { model.setLoginEnabled($0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
                SettingRow(title: "Hide app from Dock",
                           detail: "Loopdesk keeps running. Open it from the menu-bar icon, Launchpad or Spotlight.", last: true) {
                    Toggle("Hide app from Dock", isOn: $model.hideFromDock).toggleStyle(.switch).labelsHidden()
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Shuffle for").font(.callout.weight(.semibold)).foregroundStyle(Theme.inkSoft)
                LiquidSwitch(selection: $model.shuffleTarget, options: [
                    (AppModel.ScreenTarget.home, "Home Screen", "display"),
                    (AppModel.ScreenTarget.lock, "Lock Screen", "lock"),
                ])
                HStack {
                    Text("Shuffle videos")
                    Spacer()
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
                    .labelsHidden()
                    .frame(width: 190)
                }
            }
            .padding(.top, 6)
        }
        .padding(22)
        .glassPanel()
    }

    private var footer: some View {
        Label("Closing this window keeps your wallpaper playing. Quit Loopdesk (⌘Q) to stop it.", systemImage: "info.circle")
            .font(.callout)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .glassCapsule()
    }
}
