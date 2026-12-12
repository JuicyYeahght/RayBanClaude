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

    // ── Graphite ramp (neutral, so the camera image and the content carry the color) ──
    /// Page background
    static let hudBackground = Color(rgb: 0x0F0F10)
    /// Cards and fields
    static let hudSurface = Color(rgb: 0x19191B)
    /// Raised: selected pill, active row, pressed secondary button
    static let hudRaised = Color(rgb: 0x232325)
    /// Panel over the camera image (slightly see-through, on top of a material for legibility)
    static let hudPanel = Color(rgb: 0x19191B, opacity: 0.86)
    /// Hairlines: primary text at 8% / 14%
    static let hudLine = Color(rgb: 0xEDEDED, opacity: 0.08)
    static let hudLineStrong = Color(rgb: 0xEDEDED, opacity: 0.14)

    // ── Text roles ──
    static let hudInk = Color(rgb: 0xEDEDED)
    static let hudMuted = Color(rgb: 0xA1A1A6)
    static let hudFaint = Color(rgb: 0x85858B)

    // ── Accent: CLAUDIA cyan – the primary action, the selection, the one thing that matters ──
    static let hudCyan = Color(rgb: 0x56D4EA)

    // ── Semantic colors, toned to sit inside the ramp ──
    static let hudOK = Color(rgb: 0x4CC38A)
    static let hudWarn = Color(rgb: 0xD9A441)
    static let hudBad = Color(rgb: 0xE5484D)
    /// Signature: the recording light, shown only while the mic or camera is live
    static let hudRec = Color(rgb: 0xFF4B4B)

    /// Center of the mocked-up camera image in demo mode
    static let hudViewfinder = Color(rgb: 0x1F1F21)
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
    static let radiusSmall: CGFloat = 6
    /// Buttons, pills, inputs
    static let radiusControl: CGFloat = 10
    /// Cards and panels
    static let radius: CGFloat = 14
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

/// Plain graphite page background
struct HUDBackdrop: View {
    var body: some View {
        Color.hudBackground.allowsHitTesting(false)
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
        Text(text)
            .font(.system(size: 13, weight: .regular))
            .textCase(nil)
            .foregroundStyle(color)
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
            .foregroundStyle(filled ? Color.hudBackground : color)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(filled ? Color.hudCyan : Color.hudRaised, in: shape)
            .overlay(shape.strokeBorder(filled ? Color.clear : Color.hudLineStrong, lineWidth: HUDMetrics.hairline))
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

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || reduceMotion)) { context in
            let time = (active && !reduceMotion) ? context.date.timeIntervalSinceReferenceDate : 0
            ring(time: time)
        }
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
                .stroke(active ? Color.hudCyan : Color.hudFaint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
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
