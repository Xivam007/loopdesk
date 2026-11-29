import SwiftUI

/// The main Loopdesk window: current wallpaper, library, and settings.
struct MainView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                preview
                controls
                if model.videos.count > 1 { library }
                lockSection
                settings
                Text("Closing this window keeps your wallpaper playing. Quit Loopdesk (⌘Q) to stop it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 24)
        }
        .frame(minWidth: 600, minHeight: 560)
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Loopdesk").font(.largeTitle.bold())
            Spacer()
            Label(model.isPlaying ? "Playing" : "Paused",
                  systemImage: model.isPlaying ? "play.fill" : "pause.fill")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(model.isPlaying ? Color.green.opacity(0.18) : Color.orange.opacity(0.18)))
                .foregroundStyle(model.isPlaying ? Color.green : Color.orange)
        }
    }

    private var lockSection: some View {
        GroupBox {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.85))
                    if let image = model.lockPreview {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "lock.display").font(.system(size: 28)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 200, height: 112.5)          // fixed 16:9, independent of the column height
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1)))

                VStack(alignment: .leading, spacing: 10) {
                    Picker("Video", selection: Binding(get: { model.lockMode },
                                                        set: { model.setLockMode($0) })) {
                        Text("Same as home screen").tag(LockScreenManager.Mode.sameAsHome)
                        Text("Separate video").tag(LockScreenManager.Mode.separate)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    HStack {
                        Text(model.lockVideoName ?? "No video")
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if model.lockMode == .separate {
                            Button("Choose Lock Video…") { model.chooseLockVideo() }
                        }
                    }

                    Toggle("Show a still of it on the lock screen", isOn: Binding(
                        get: { model.lockImageEnabled }, set: { model.setLockImageEnabled($0) }))
                    Text("Sets your Mac's wallpaper picture, which the lock screen shows. Your live home video still covers the desktop. Turning this off restores your previous picture.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Divider()

                    Text("Live lock screen").font(.subheadline.weight(.semibold))

                    // 1. Loopdesk must be the selected screen saver
                    checkRow(ok: model.saverSelected,
                             text: model.saverSelected ? "Loopdesk is your screen saver"
                                 : !model.saverInstalled ? "Loopdesk screen saver isn't installed"
                                 : "Your screen saver is \(model.currentSaverName ?? "not Loopdesk"). Click “Screen Saver…”, scroll to the very bottom (below the Aerials) and choose Loopdesk.") {
                        if !model.saverInstalled { Button("Install") { model.installSaver() } }
                        if !model.saverSelected { Button("Open Wallpaper Settings…") { model.openScreenSaverSettings() } }
                    }

                    // 2. It must lock as soon as the screen saver starts
                    checkRow(ok: model.lockDelay == .immediate,
                             text: lockDelayText) {
                        if model.lockDelay != .immediate { Button("Lock Screen Settings…") { model.openLockScreenSettings() } }
                    }

                    HStack(spacing: 12) {
                        Button { model.lockOrExplain() } label: {
                            Label("Lock with Live Wallpaper", systemImage: "lock.fill")
                        }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.lockVideoName == nil)
                        Text("⌃⌥⌘L from any app").font(.caption).foregroundStyle(.secondary)
                    }

                    Text(idleText)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(6)
        } label: {
            Text("Lock Screen & Screen Saver").font(.headline)
        }
        .onAppear { model.refreshLock() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLock()        // picks up the choice made in System Settings
        }
    }

    private var lockDelayText: String {
        switch model.lockDelay {
        case .immediate: return "Asks for your password as soon as the screen saver starts"
        case .seconds(let n): return "Asks for your password only \(n) seconds after the screen saver starts. Set “Require password after screen saver begins” to Immediately."
        case .off: return "Doesn't ask for a password after the screen saver. Turn on “Require password after screen saver begins” (Immediately)."
        case .unknown: return "Checking your lock settings…"
        }
    }

    private var idleText: String {
        let idle: String
        switch model.idleMinutes {
        case .some(0): idle = "It won't start by itself (screen saver start time is Never)."
        case .some(let m): idle = "It also starts by itself after \(m) minute\(m == 1 ? "" : "s") idle."
        case .none: idle = ""
        }
        return "Plays your lock video full screen while the Mac is locked; any key or click brings up the password prompt (the lock screen behind it shows the still). \(idle)"
    }

    private func checkRow<Buttons: View>(ok: Bool, text: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            buttons()
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Home Screen").font(.headline)
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.85))
                if let url = model.currentVideo, let image = model.thumbnails[url] {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "film.stack").font(.system(size: 40))
                        Text("Choose a video to use as your wallpaper")
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1)))

            Text(model.statusText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { model.chooseVideo() } label: { Label("Choose Video…", systemImage: "film") }
            Button { model.chooseFolder() } label: { Label("Choose Folder…", systemImage: "folder") }
            Spacer()
            if model.currentVideo != nil {
                Button { model.revealCurrent() } label: { Image(systemName: "magnifyingglass") }
                    .help("Show video in Finder")
            }
            Button { model.nextVideo() } label: { Label("Next", systemImage: "forward.fill") }
                .disabled(model.videos.count < 2)
            Button { model.togglePause() } label: {
                Label(model.userPaused ? "Resume" : "Pause",
                      systemImage: model.userPaused ? "play.fill" : "pause.fill")
            }
            .keyboardShortcut(.defaultAction)
            .disabled(model.currentVideo == nil)
        }
        .controlSize(.large)
    }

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

    private var settings: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Pause on battery power", isOn: $model.pauseOnBattery)
                Toggle("Pause when the desktop is covered (full-screen apps)", isOn: $model.pauseWhenCovered)
                Toggle("Open at login", isOn: Binding(get: { model.loginEnabled },
                                                     set: { model.setLoginEnabled($0) }))
                Picker("Shuffle videos", selection: $model.shuffleMinutes) {
                    Text("Off").tag(0)
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                }
                .frame(maxWidth: 320)
                .disabled(model.videos.count < 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } label: {
            Text("Settings").font(.headline)
        }
    }
}
