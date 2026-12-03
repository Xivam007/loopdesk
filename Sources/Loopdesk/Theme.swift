import AppKit
import AVFoundation
import SwiftUI

/// Loopdesk's look: Liquid Glass laid over your live wallpaper.
/// The window's background is the wallpaper itself (softly blurred, moving); every panel and button
/// is glass floating on it, so the app takes on the colours of whatever is playing. Sun yellow (from the
/// app icon) marks "live / now"; the logo blue tints the main action. Follows light and dark mode.
/// On macOS 26+ this uses the system Liquid Glass; on 14–25 it falls back to frosted materials.
enum Theme {
    static let sun = Color(red: 1.0, green: 0.788, blue: 0.012)            // #FFC903, logo sun
    static let wave = Color(red: 0.11, green: 0.42, blue: 1.0)             // logo blue
    static let warn = Color.orange
    static let ink = Color.primary
    static let inkSoft = Color.secondary
    static let inkFaint = Color(nsColor: .tertiaryLabelColor)
    static let hairline = Color.primary.opacity(0.08)

    /// Monospaced readout for numbers: resolution, fps, time, counts.
    static func readout(_ style: Font.TextStyle = .caption, weight: Font.Weight = .medium) -> Font {
        .system(style, design: .monospaced).weight(weight)
    }
    /// Section names: big, rounded, heavy.
    static func display(_ style: Font.TextStyle = .title) -> Font {
        .system(style, design: .rounded).weight(.heavy)
    }
    static let panelRadius: CGFloat = 28
}

// MARK: - Glass

extension View {
    /// A glass panel (Liquid Glass on macOS 26+, frosted material before).
    @ViewBuilder func glassPanel(radius: CGFloat = Theme.panelRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
        }
    }

    /// A small glass capsule (badges, chips).
    @ViewBuilder func glassCapsule(tint: Color? = nil) -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(tint.map { .regular.tint($0.opacity(0.55)) } ?? .regular, in: .capsule)
        } else {
            self.background(Capsule().fill(tint?.opacity(0.85) ?? Color.black.opacity(0.35)))
                .background(.ultraThinMaterial, in: Capsule())
        }
    }

    /// Glass button; `prominent` is the tinted, solid-looking one.
    @ViewBuilder func glassButton(prominent: Bool = false, tint: Color = Theme.wave) -> some View {
        if #available(macOS 26, *) {
            if prominent { self.buttonStyle(.glassProminent).tint(tint) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent).tint(tint) } else { self.buttonStyle(.bordered) }
        }
    }
}

/// Groups glass shapes so neighbours merge and morph like liquid (macOS 26+).
struct GlassCluster<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content
    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
    }
}

// MARK: - Live video

/// Shows an AVPlayer's picture (the wallpaper's own decoder, so it costs almost nothing extra).
/// `blur` softens it with a Core Image blur on the layer.
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    var blur: CGFloat = 0

    func makeNSView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.configure(player: player, blur: blur)
        return v
    }

    func updateNSView(_ v: PlayerLayerView, context: Context) {
        v.configure(player: player, blur: blur)
    }
}

/// Keeps its AVPlayerLayer sized to the view on every layout (and bleeding past the edges when blurred).
final class PlayerLayerView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var blur: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        layer = CALayer()
        layer?.masksToBounds = true
        playerLayer.videoGravity = .resizeAspectFill
        layer?.addSublayer(playerLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(player: AVPlayer, blur: CGFloat) {
        if playerLayer.player !== player { playerLayer.player = player }
        if blur != self.blur {
            self.blur = blur
            playerLayer.filters = blur > 0 ? [CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blur])].compactMap { $0 } : nil
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let pad = blur * 3
        playerLayer.frame = bounds.insetBy(dx: -pad, dy: -pad)
        CATransaction.commit()
    }
}

/// A looping, muted player for the lock video preview (when it isn't the Home video).
final class LockPreviewPlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var current: URL?

    init() { player.isMuted = true }

    func show(_ url: URL?) {
        guard url != current else { return }
        current = url
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        guard let url else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: VideoCompat.playableURL(url)))
        player.play()
    }

    func stop() { player.pause() }
}

/// The window's background: your wallpaper, live and softly blurred, under a faint wash.
struct LiveBackdrop: View {
    let player: AVPlayer?
    let still: NSImage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let player, !reduceMotion {
                PlayerSurface(player: player, blur: 14)
            } else if let still {
                Image(nsImage: still).resizable().aspectRatio(contentMode: .fill).blur(radius: 24)
            } else {
                LinearGradient(colors: [Theme.wave.opacity(0.35), Theme.sun.opacity(0.25)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            (scheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.18))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: - Pieces

/// A video pane: rounded, with a fine glass edge highlight.
struct GlassScreen<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.08)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
    }
}

/// "● Playing" / "❚❚ Paused": shape and text, not colour alone.
struct LiveBadge: View {
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 6) {
            if playing {
                Circle().fill(Theme.sun).frame(width: 7, height: 7)
                    .opacity(pulse ? 0.35 : 1)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.1).repeatForever(), value: pulse)
                    .onAppear { pulse = true }
            } else {
                Image(systemName: "pause.fill").font(.caption2)
            }
            Text(playing ? "Playing" : "Paused").font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .glassCapsule()
    }
}

/// Settings row: label left, control right, hairline below.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    var last = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Theme.inkSoft) }
                }
                Spacer(minLength: 12)
                control()
            }
            .padding(.vertical, 10)
            if !last { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
    }
}

/// Signature: a liquid two-way switch. On macOS 26+ the selection is a glass droplet that slides and
/// morphs between the options; earlier, a standard segmented control.
struct LiquidSwitch<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String, icon: String)]
    @Namespace private var ns

    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(options, id: \.value) { opt in
                        let on = opt.value == selection
                        Button {
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { selection = opt.value }
                        } label: {
                            Label(opt.title, systemImage: opt.icon)
                                .font(.callout.weight(on ? .semibold : .regular))
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(on ? Color.white : Theme.ink)
                        .background {
                            if on {
                                Capsule().fill(Color.clear)
                                    .glassEffect(.regular.tint(Theme.wave).interactive(), in: .capsule)
                                    .glassEffectID("drop", in: ns)
                            }
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(4)
                .glassEffect(.regular, in: .capsule)
            }
        } else {
            Picker("", selection: $selection) {
                ForEach(options, id: \.value) { Label($0.title, systemImage: $0.icon).tag($0.value) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

// MARK: - Link dial

/// The dial between the Home and Lock panes. Its centre is the "Use Home Screen video" switch
/// (linked: the lock screen uses the Home video); its ring fills as the Home video plays through its loop.
struct LinkDial: View {
    let player: AVPlayer
    let linked: Bool
    let toggle: () -> Void
    private let size: CGFloat = 118

    var body: some View {
        VStack(spacing: 10) {
            Button(action: toggle) {
                ZStack {
                    // Loop progress of the Home video
                    TimelineView(.animation(minimumInterval: 1.0 / 20)) { _ in
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(Theme.sun, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Circle()
                        .stroke(Theme.inkFaint.opacity(0.5), lineWidth: 1)
                        .padding(9)
                    VStack(spacing: 5) {
                        Image(systemName: linked ? "link" : "rectangle.split.2x1")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(linked ? Theme.wave : Theme.ink)
                            .contentTransition(.symbolEffect(.replace))
                        Text(linked ? "Same video" : "Separate")
                            .font(.caption.weight(.semibold))
                    }
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .modifier(DialGlass(linked: linked))
            .help(linked ? "Lock Screen uses the Home Screen video. Click to give it its own video."
                         : "Lock Screen has its own video. Click to use the Home Screen video.")
            .accessibilityLabel("Use Home Screen video on the Lock Screen")
            .accessibilityValue(linked ? "On" : "Off")

            Text("Use Home Screen video")
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
                .frame(width: size + 10)
        }
    }

    private var progress: CGFloat {
        guard let item = player.currentItem else { return 0 }
        let d = item.duration.seconds, t = player.currentTime().seconds
        guard d.isFinite, d > 0, t.isFinite else { return 0 }
        return CGFloat(max(0.004, min(1, t / d)))
    }
}

private struct DialGlass: ViewModifier {
    let linked: Bool
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(linked ? .regular.tint(Theme.wave.opacity(0.25)).interactive() : .regular.interactive(),
                                in: .circle)
        } else {
            content.background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.3)))
                .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
        }
    }
}
