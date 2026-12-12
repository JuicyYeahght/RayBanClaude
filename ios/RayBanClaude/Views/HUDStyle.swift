import SwiftUI
import UIKit

// CLAUDIA's look: a camera viewfinder at night. Quiet graphite chrome, one cyan accent used rarely,
// and one signature – viewfinder corner brackets plus a small red dot whenever the mic or camera is live.
// All UI colors live here – mode colors stay in VisionMode (shown only as small dots).
// Design pass based on "unslop" by Damir Sokolovsky (@heydamir), CC BY 4.0.

extension Color {
    /// Color from a 24-bit value like 0x56D4EA
    init(rgb: UInt32, opacity: Double = 1) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    // All colors come from the active theme (HUDTheme.current). The names stay as they were,
    // so every view keeps compiling; "hudCyan" simply means "the theme's accent".

    /// Page background
    static var hudBackground: Color { Color(rgb: HUDTheme.current.background) }
    /// Cards and fields
    static var hudSurface: Color { Color(rgb: HUDTheme.current.surface) }
    /// Raised: selected pill, active row, pressed secondary button
    static var hudRaised: Color { Color(rgb: HUDTheme.current.raised) }
    /// Panel over the camera image (slightly see-through, on top of a material for legibility)
    static var hudPanel: Color { Color(rgb: HUDTheme.current.surface, opacity: 0.86) }
    /// Hairlines
    static var hudLine: Color { Color(rgb: HUDTheme.current.line, opacity: HUDTheme.current.lineOpacity) }
    static var hudLineStrong: Color { Color(rgb: HUDTheme.current.line, opacity: HUDTheme.current.lineStrongOpacity) }

    // ── Text roles ──
    static var hudInk: Color { Color(rgb: HUDTheme.current.ink) }
    static var hudMuted: Color { Color(rgb: HUDTheme.current.muted) }
    static var hudFaint: Color { Color(rgb: HUDTheme.current.faint) }

    /// The theme's accent – the primary action, the selection, the one thing that matters
    static var hudCyan: Color { Color(rgb: HUDTheme.current.accent) }
    /// Text and icons on top of an accent fill
    static var hudOnAccent: Color { Color(rgb: HUDTheme.current.onAccent) }
    /// Second accent for themes that have one (cyberpunk cyan, JARVIS blue); equals the accent otherwise
    static var hudAccent2: Color { Color(rgb: HUDTheme.current.accent2) }

    // ── Semantic colors ──
    static var hudOK: Color { Color(rgb: HUDTheme.current.ok) }
    static var hudWarn: Color { Color(rgb: HUDTheme.current.warn) }
    static var hudBad: Color { Color(rgb: HUDTheme.current.bad) }
    /// Signature: the recording light, shown only while the mic or camera is live
    static var hudRec: Color { Color(rgb: HUDTheme.current.rec) }

    /// Center of the mocked-up camera image in demo mode
    static var hudViewfinder: Color { Color(rgb: HUDTheme.current.raised) }
}

// MARK: - Themes

/// Which background animation a theme draws behind the app (see ThemeBackdrop.swift)
enum HUDBackdropStyle {
    case plain
    case nightVision
    case cyberpunk
    case jarvis
    case ultron
}

/// One color theme. Colors are 24-bit RGB values.
struct HUDPalette {
    let background: UInt32
    let surface: UInt32
    let raised: UInt32
    let line: UInt32
    let lineOpacity: Double
    let lineStrongOpacity: Double
    let ink: UInt32
    let muted: UInt32
    let faint: UInt32
    let accent: UInt32
    let onAccent: UInt32
    let accent2: UInt32
    let ok: UInt32
    let warn: UInt32
    let bad: UInt32
    let rec: UInt32
    /// Multiplies every corner radius (cyberpunk is sharp)
    let radiusScale: CGFloat
    /// Soft accent glow on the mic and the primary button (0 = none)
    let glow: CGFloat
    /// Section labels in mono caps (HUD themes) instead of sentence case
    let monoLabels: Bool
    let backdrop: HUDBackdropStyle
    /// The lens ring turns slowly even while idle
    let idleSpin: Bool

    var isAnimated: Bool { backdrop != .plain }
}

enum HUDThemeID: String, CaseIterable, Identifiable {
    case graphite
    case darkroom
    case nightVision
    case cyberpunk
    case jarvis
    case ultron

    var id: String { rawValue }

    var name: String {
        switch self {
        case .graphite: return "Graphite"
        case .darkroom: return "Darkroom"
        case .nightVision: return "Night vision"
        case .cyberpunk: return "Cyberpunk"
        case .jarvis: return "J.A.R.V.I.S."
        case .ultron: return "Ultron"
        }
    }

    var summary: String {
        switch self {
        case .graphite: return "Quiet near-black with one cyan accent"
        case .darkroom: return "Warm blacks with a safelight amber"
        case .nightVision: return "Phosphor green with a slow scan line"
        case .cyberpunk: return "Neon red frames, cyan labels, yellow highlights"
        case .jarvis: return "Holographic cyan HUD with turning rings"
        case .ultron: return "Gunmetal and a red glow that scans"
        }
    }

    var palette: HUDPalette {
        switch self {
        case .graphite:
            return HUDPalette(background: 0x0F0F10, surface: 0x19191B, raised: 0x232325,
                              line: 0xEDEDED, lineOpacity: 0.08, lineStrongOpacity: 0.14,
                              ink: 0xEDEDED, muted: 0xA1A1A6, faint: 0x85858B,
                              accent: 0x56D4EA, onAccent: 0x0F0F10, accent2: 0x56D4EA,
                              ok: 0x4CC38A, warn: 0xD9A441, bad: 0xE5484D, rec: 0xFF4B4B,
                              radiusScale: 1, glow: 0, monoLabels: false, backdrop: .plain, idleSpin: false)
        case .darkroom:
            return HUDPalette(background: 0x100E0C, surface: 0x1A1714, raised: 0x25211C,
                              line: 0xF0E8DD, lineOpacity: 0.08, lineStrongOpacity: 0.14,
                              ink: 0xF0E8DD, muted: 0xADA395, faint: 0x8A8175,
                              accent: 0xF2A33A, onAccent: 0x100E0C, accent2: 0xF2A33A,
                              ok: 0x7FBF6A, warn: 0xF2C14E, bad: 0xE5534B, rec: 0xFF4B3E,
                              radiusScale: 1, glow: 0, monoLabels: false, backdrop: .plain, idleSpin: false)
        case .nightVision:
            return HUDPalette(background: 0x040905, surface: 0x0B140C, raised: 0x122014,
                              line: 0x9CF5A4, lineOpacity: 0.10, lineStrongOpacity: 0.20,
                              ink: 0xC8F5C8, muted: 0x7FB685, faint: 0x5C8A62,
                              accent: 0x7CFF8A, onAccent: 0x040905, accent2: 0x7CFF8A,
                              ok: 0x5BD68A, warn: 0xE8D15A, bad: 0xFF5A5A, rec: 0xFF4B4B,
                              radiusScale: 1, glow: 6, monoLabels: true, backdrop: .nightVision, idleSpin: false)
        case .cyberpunk:
            // Colors taken from a cyberpunk UI concept sheet: near-black, neon red frames,
            // cyan labels, hard yellow highlights
            return HUDPalette(background: 0x0A090D, surface: 0x13111A, raised: 0x1D1A24,
                              line: 0xFF4655, lineOpacity: 0.28, lineStrongOpacity: 0.55,
                              ink: 0xEAF7F8, muted: 0x6FD3DA, faint: 0x4A8C91,
                              accent: 0xFCEE0A, onAccent: 0x0A090D, accent2: 0x5EF6FF,
                              ok: 0x1EF2A0, warn: 0xFF9F1C, bad: 0xFF2E63, rec: 0xFF2E63,
                              radiusScale: 0.2, glow: 8, monoLabels: true, backdrop: .cyberpunk, idleSpin: false)
        case .jarvis:
            // From the J.A.R.V.I.S. HUD terminal theme: cyan 00D9FF, blue 4D9FFF, panel 0A1628
            return HUDPalette(background: 0x040A14, surface: 0x0A1628, raised: 0x102238,
                              line: 0x00D9FF, lineOpacity: 0.18, lineStrongOpacity: 0.40,
                              ink: 0xDDF6FF, muted: 0x8FB8CC, faint: 0x5F8497,
                              accent: 0x00D9FF, onAccent: 0x040A14, accent2: 0x4D9FFF,
                              ok: 0x00FF9F, warn: 0xF59E0B, bad: 0xFF4757, rec: 0xFF4757,
                              radiusScale: 0.6, glow: 12, monoLabels: true, backdrop: .jarvis, idleSpin: true)
        case .ultron:
            // From the user's Ultron palette: base 111112, surface 262626, border 3A3B3C,
            // red C72523 / deep 941212, glow E85D04, metal A8A9AD, text F2F2F2
            return HUDPalette(background: 0x111112, surface: 0x1C1C1D, raised: 0x262626,
                              line: 0xA8A9AD, lineOpacity: 0.16, lineStrongOpacity: 0.28,
                              ink: 0xF2F2F2, muted: 0xA8A9AD, faint: 0x76777B,
                              accent: 0xC72523, onAccent: 0xF2F2F2, accent2: 0xE85D04,
                              ok: 0x4CC38A, warn: 0xE8A33D, bad: 0xFF4D4D, rec: 0xFF2A1F,
                              radiusScale: 0.5, glow: 10, monoLabels: true, backdrop: .ultron, idleSpin: false)
        }
    }
}

/// The active theme. Read by every Color.hud… accessor; changed only through ThemeStore.
enum HUDTheme {
    static var currentID: HUDThemeID = ThemeStore.storedID
    static var current: HUDPalette { currentID.palette }
}

/// Holds the chosen theme and the "animate background" switch, persisted in UserDefaults.
/// Views that must redraw on a change observe this object and use `.id(theme.id)` on their content.
@MainActor
final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    // nonisolated: read by the nonisolated `storedID` below
    private nonisolated static let themeKey = "hudTheme"
    private nonisolated static let animateKey = "hudAnimateBackground"

    /// Theme from the launch argument `-demoTheme <id>` (screenshots) or from UserDefaults
    nonisolated static var storedID: HUDThemeID {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-demoTheme"), index + 1 < args.count,
           let id = HUDThemeID(rawValue: args[index + 1]) {
            return id
        }
        let raw = UserDefaults.standard.string(forKey: themeKey) ?? ""
        return HUDThemeID(rawValue: raw) ?? .graphite
    }

    @Published var id: HUDThemeID {
        didSet {
            UserDefaults.standard.set(id.rawValue, forKey: Self.themeKey)
            HUDTheme.currentID = id
            HUDAppearance.apply()
        }
    }

    /// Background animation for animated themes. Also off with Reduce Motion or Low Power Mode.
    @Published var animateBackground: Bool {
        didSet { UserDefaults.standard.set(animateBackground, forKey: Self.animateKey) }
    }

    private init() {
        id = Self.storedID
        animateBackground = UserDefaults.standard.object(forKey: Self.animateKey) as? Bool ?? true
    }
}

extension Font {
    /// Mono for figures and meta only (timers, battery, codes, counts)
    static func hudMono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    /// Wide display face for the few titles (SF Pro Expanded)
    static func hudDisplay(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight).width(.expanded)
    }
}

enum HUDMetrics {
    /// Keycaps, tags, step numbers
    static var radiusSmall: CGFloat { max(2, 6 * HUDTheme.current.radiusScale) }
    /// Buttons, pills, inputs
    static var radiusControl: CGFloat { max(2, 10 * HUDTheme.current.radiusScale) }
    /// Cards and panels
    static var radius: CGFloat { max(2, 14 * HUDTheme.current.radiusScale) }
    static let hairline: CGFloat = 1
    /// Icon size used in rows and chips
    static let icon: CGFloat = 16
}

enum HUDMotion {
    /// The one easing curve
    static func ease(_ duration: Double = 0.18) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: duration) }
    /// Press, toggles
    static let quick = ease(0.15)
    /// Banners, sheets, layout changes
    static let enter = ease(0.35)
}

// MARK: - Panels

/// Quiet panel: material + graphite surface + hairline. Nothing glows.
struct HUDPanelModifier: ViewModifier {
    var border: Color = .hudLine
    var radius: CGFloat = HUDMetrics.radius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(Color.hudPanel)
                }
            }
            .overlay(shape.strokeBorder(border, lineWidth: HUDMetrics.hairline))
    }
}

extension View {
    func hudPanel(border: Color = .hudLine, radius: CGFloat = HUDMetrics.radius) -> some View {
        modifier(HUDPanelModifier(border: border, radius: radius))
    }

    /// Background and rows for lists in settings, memory and guides
    func hudList() -> some View {
        scrollContentBackground(.hidden)
            .background(HUDBackdrop().ignoresSafeArea())
            .tint(.hudCyan)
    }

    /// Row surface of a list section
    func hudSection() -> some View {
        listRowBackground(Color.hudSurface)
            .listRowSeparatorTint(.hudLine)
    }
}

/// Signature: viewfinder corner brackets (from the app icon)
struct HUDCorners: Shape {
    var length: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1),
            (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
        ]
        for (point, dx, dy) in corners {
            path.move(to: CGPoint(x: point.x + dx * length, y: point.y))
            path.addLine(to: point)
            path.addLine(to: CGPoint(x: point.x, y: point.y + dy * length))
        }
        return path
    }
}

/// Signature: the small red recording light, shown only while the mic or camera is live
struct RecDot: View {
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(Color.hudRec)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Page background: the theme's background color, plus its animation for animated themes
struct HUDBackdrop: View {
    var body: some View {
        ThemeBackdrop().allowsHitTesting(false)
    }
}

extension View {
    /// Soft accent glow for the few themes that have one (mic, primary button). No-op for quiet themes.
    @ViewBuilder
    func hudThemeGlow(_ color: Color = .hudCyan) -> some View {
        let radius = HUDTheme.current.glow
        if radius > 0 {
            shadow(color: color.opacity(0.55), radius: radius)
        } else {
            self
        }
    }
}

/// Section header: sentence case, secondary text, no tracking
struct HUDLabel: View {
    let text: String
    var color: Color = .hudMuted

    init(_ text: String, color: Color = .hudMuted) {
        self.text = text
        self.color = color
    }

    var body: some View {
        if HUDTheme.current.monoLabels {
            // HUD themes: small mono caps, like the labels on a heads-up display
            Text(text)
                .font(.hudMono(12, weight: .medium))
                .textCase(.uppercase)
                .foregroundStyle(color == .hudMuted ? Color.hudAccent2 : color)
        } else {
            Text(text)
                .font(.system(size: 13, weight: .regular))
                .textCase(nil)
                .foregroundStyle(color)
        }
    }
}

extension Section where Parent == HUDLabel, Content: View, Footer == EmptyView {
    /// List section with a HUD label as header
    init(hud title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { HUDLabel(title) })
    }
}

/// Number of a guide step as a small keycap
struct HUDStepBadge: View {
    let number: Int

    var body: some View {
        Text("\(number)")
            .font(.hudMono(12))
            .monospacedDigit()
            .foregroundStyle(Color.hudInk)
            .frame(width: 24, height: 24)
            .background(Color.hudRaised, in: RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radiusSmall, style: .continuous)
                .strokeBorder(Color.hudLineStrong, lineWidth: HUDMetrics.hairline))
    }
}

// MARK: - Buttons

/// Filled = the one primary action (accent fill, dark text). Outlined = secondary (raised surface, hairline).
/// `color` tints the label of a secondary button, e.g. hudBad for a destructive choice.
struct HUDButtonStyle: ButtonStyle {
    var color: Color = .hudInk
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: HUDMetrics.radiusControl, style: .continuous)
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(filled ? Color.hudOnAccent : color)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(filled ? Color.hudCyan : Color.hudRaised, in: shape)
            .overlay(shape.strokeBorder(filled ? Color.clear : Color.hudLineStrong, lineWidth: HUDMetrics.hairline))
            .hudThemeGlow(filled ? .hudCyan : .clear)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(HUDMotion.quick, value: configuration.isPressed)
    }
}

// MARK: - Lens ring (moment: the mic core)

/// Finely drawn lens ring around the microphone button. Still while CLAUDIA waits;
/// it turns slowly only while she is actually listening or thinking. Still with "Reduce Motion".
struct LensRing: View {
    let diameter: CGFloat
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Seconds per turn while active
    private enum Period {
        static let outer = 9.0
        static let ticks = 24.0
    }

    /// Turning: while live, or always in themes that spin while idle (JARVIS). Never with Reduce Motion.
    private var turning: Bool { (active || HUDTheme.current.idleSpin) && !reduceMotion }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !turning)) { context in
            let time = turning ? context.date.timeIntervalSinceReferenceDate : 0
            ring(time: time)
        }
        .hudThemeGlow(active ? .hudCyan : .clear)
        .frame(width: diameter, height: diameter)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func angle(_ time: Double, period: Double, reverse: Bool = false) -> Angle {
        let turns = (time / period).truncatingRemainder(dividingBy: 1)
        return .degrees((reverse ? -360 : 360) * turns)
    }

    private func ring(time: Double) -> some View {
        // 72 fine tick marks, like the focus ring of a lens
        let tickDiameter = diameter * 0.9
        let tickStep: CGFloat = .pi * tickDiameter / 72
        return ZStack {
            Circle()
                .stroke(Color.hudLineStrong, lineWidth: HUDMetrics.hairline)
            Circle()
                .trim(from: 0, to: 0.18)
                .stroke(active || HUDTheme.current.idleSpin ? Color.hudCyan : Color.hudFaint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .rotationEffect(angle(time, period: Period.outer))
            Circle()
                .stroke(Color.hudLine, style: StrokeStyle(lineWidth: 4, dash: [1, tickStep - 1]))
                .frame(width: tickDiameter, height: tickDiameter)
                .rotationEffect(angle(time, period: Period.ticks, reverse: true))
        }
    }
}

// MARK: - Navigation bar

@MainActor
enum HUDAppearance {
    /// Navigation bar titles (Settings, Memory …): wide display face for large titles, system for inline. No glow.
    static func apply() {
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [
            .font: UIFont.systemFont(ofSize: 30, weight: .medium, width: .expanded),
            .foregroundColor: UIColor(Color.hudInk),
        ]
        bar.titleTextAttributes = [
            .font: UIFont.systemFont(ofSize: 17, weight: .medium),
            .foregroundColor: UIColor(Color.hudInk),
        ]
    }
}
