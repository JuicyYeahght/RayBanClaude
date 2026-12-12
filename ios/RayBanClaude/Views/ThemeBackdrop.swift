import Combine
import SwiftUI

/// Page background for the active theme: the theme's background color and, for animated themes,
/// a very subtle pattern drawn on top (scan lines, a drifting grid, turning HUD rings).
/// The animation runs only while the app is active, the "animate background" switch is on,
/// and neither Reduce Motion nor Low Power Mode is enabled. Otherwise the pattern is drawn frozen.
/// Callers add `.ignoresSafeArea()` where they need it.
struct ThemeBackdrop: View {
    @ObservedObject private var store = ThemeStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    /// Frame rate cap for the background animation
    private static let frameInterval = 1.0 / 20
    /// NSProcessInfoPowerStateDidChangeNotification, spelled out so it compiles whatever the SDK's Swift name is
    private static let powerStateDidChange = Notification.Name("NSProcessInfoPowerStateDidChangeNotification")

    private var palette: HUDPalette { store.id.palette }

    private var animating: Bool {
        palette.isAnimated
            && store.animateBackground
            && !reduceMotion
            && !lowPower
            && scenePhase == .active
    }

    var body: some View {
        let palette = self.palette
        ZStack {
            Color(rgb: palette.background)
            if palette.isAnimated {
                let running = animating
                TimelineView(.animation(minimumInterval: Self.frameInterval, paused: !running)) { timeline in
                    let time = running ? timeline.date.timeIntervalSinceReferenceDate : 0
                    Canvas { context, size in
                        BackdropPainter.draw(palette: palette, time: time, animated: running,
                                             context: &context, size: size)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default
            .publisher(for: Self.powerStateDidChange)
            .receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

// MARK: - Drawing

/// Draws the animated patterns with Canvas paths. `time` is in seconds; 0 gives the static frame.
private enum BackdropPainter {
    static func draw(palette: HUDPalette, time: Double, animated: Bool,
                     context: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        switch palette.backdrop {
        case .plain:
            return
        case .nightVision:
            drawNightVision(palette: palette, time: time, context: &context, size: size)
        case .cyberpunk:
            drawCyberpunk(palette: palette, time: time, animated: animated, context: &context, size: size)
        case .jarvis:
            drawJarvis(palette: palette, time: time, context: &context, size: size)
        case .ultron:
            drawUltron(palette: palette, time: time, context: &context, size: size)
        }
    }

    /// Fraction 0..<1 of the way through a repeating period
    private static func phase(_ time: Double, period: Double) -> Double {
        let value = (time / period).truncatingRemainder(dividingBy: 1)
        return value < 0 ? value + 1 : value
    }

    /// Deterministic pseudo-random value 0..<1 for an integer-like seed
    private static func hash(_ seed: Double) -> Double {
        let value = sin(seed * 12.9898 + 78.233) * 43758.5453
        return value - floor(value)
    }

    // MARK: Night vision

    private enum NightVision {
        static let lineSpacing: CGFloat = 3
        static let lineHeight: CGFloat = 1
        static let lineOpacity = 0.04
        static let sweepPeriod = 6.0
        static let bandHeight: CGFloat = 140
        static let bandOpacity = 0.06
        static let vignetteOpacity = 0.55
    }

    private static func drawNightVision(palette: HUDPalette, time: Double,
                                        context: inout GraphicsContext, size: CGSize) {
        let ink = Color(rgb: palette.ink)
        let accent = Color(rgb: palette.accent)

        // Fine horizontal scan lines
        var lines = Path()
        var y: CGFloat = 0
        while y < size.height {
            lines.addRect(CGRect(x: 0, y: y, width: size.width, height: NightVision.lineHeight))
            y += NightVision.lineSpacing
        }
        context.fill(lines, with: .color(ink.opacity(NightVision.lineOpacity)))

        // One soft, brighter band sweeping from top to bottom
        let band = NightVision.bandHeight
        let bandTop = CGFloat(phase(time, period: NightVision.sweepPeriod)) * (size.height + band) - band
        let bandRect = CGRect(x: 0, y: bandTop, width: size.width, height: band)
        context.fill(
            Path(bandRect),
            with: .linearGradient(
                Gradient(colors: [accent.opacity(0), accent.opacity(NightVision.bandOpacity), accent.opacity(0)]),
                startPoint: CGPoint(x: 0, y: bandRect.minY),
                endPoint: CGPoint(x: 0, y: bandRect.maxY)
            )
        )

        drawVignette(opacity: NightVision.vignetteOpacity, context: &context, size: size)
    }

    /// Darker edges, clear centre
    private static func drawVignette(opacity: Double, context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer = hypot(size.width, size.height) / 2
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [Color.black.opacity(0), Color.black.opacity(opacity)]),
                center: center,
                startRadius: min(size.width, size.height) * 0.35,
                endRadius: outer
            )
        )
    }

    // MARK: Cyberpunk

    private enum Cyberpunk {
        static let cell: CGFloat = 32
        static let driftPeriod = 8.0
        static let gridOpacity = 0.06
        static let gridLineWidth: CGFloat = 0.5
        static let markEvery = 4
        static let markSize: CGFloat = 3
        static let markOpacity = 0.14
        static let bracketInset: CGFloat = 14
        static let bracketLength: CGFloat = 10
        static let bracketOpacity = 0.30
        static let glitchPeriod = 7.0
        static let glitchDuration = 0.15
        static let glitchHeight: CGFloat = 2
        static let glitchOffset: CGFloat = 4
        static let glitchOpacity = 0.45
    }

    private static func drawCyberpunk(palette: HUDPalette, time: Double, animated: Bool,
                                      context: inout GraphicsContext, size: CGSize) {
        let red = Color(rgb: palette.line)
        let cyan = Color(rgb: palette.accent2)
        let cell = Cyberpunk.cell

        // Grid drifting downward, one cell per period
        let offset = CGFloat(phase(time, period: Cyberpunk.driftPeriod)) * cell
        var grid = Path()
        var x: CGFloat = 0
        while x <= size.width {
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
            x += cell
        }
        var y = offset - cell
        while y <= size.height {
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
            y += cell
        }
        context.stroke(grid, with: .color(red.opacity(Cyberpunk.gridOpacity)), lineWidth: Cyberpunk.gridLineWidth)

        // Small "+" marks on every fourth intersection, moving with the grid
        let step = cell * CGFloat(Cyberpunk.markEvery)
        let mark = Cyberpunk.markSize
        var marks = Path()
        var markY = offset - step + cell * 2
        while markY <= size.height + mark {
            var markX = cell * 2
            while markX <= size.width {
                marks.move(to: CGPoint(x: markX - mark, y: markY))
                marks.addLine(to: CGPoint(x: markX + mark, y: markY))
                marks.move(to: CGPoint(x: markX, y: markY - mark))
                marks.addLine(to: CGPoint(x: markX, y: markY + mark))
                markX += step
            }
            markY += step
        }
        context.stroke(marks, with: .color(red.opacity(Cyberpunk.markOpacity)), lineWidth: 1)

        // Tiny corner tick marks framing the screen
        let inset = Cyberpunk.bracketInset
        let frame = CGRect(x: inset, y: inset, width: size.width - inset * 2, height: size.height - inset * 2)
        if frame.width > 0, frame.height > 0 {
            let length = Cyberpunk.bracketLength
            let corners: [(CGPoint, CGFloat, CGFloat)] = [
                (CGPoint(x: frame.minX, y: frame.minY), 1, 1),
                (CGPoint(x: frame.maxX, y: frame.minY), -1, 1),
                (CGPoint(x: frame.minX, y: frame.maxY), 1, -1),
                (CGPoint(x: frame.maxX, y: frame.maxY), -1, -1),
            ]
            var brackets = Path()
            for (point, dx, dy) in corners {
                brackets.move(to: CGPoint(x: point.x + dx * length, y: point.y))
                brackets.addLine(to: point)
                brackets.addLine(to: CGPoint(x: point.x, y: point.y + dy * length))
            }
            context.stroke(brackets, with: .color(red.opacity(Cyberpunk.bracketOpacity)), lineWidth: 1)
        }

        // Rare glitch: a thin split bar of cyan and red at a pseudo-random height
        guard animated else { return }
        let cycle = floor(time / Cyberpunk.glitchPeriod)
        let intoCycle = time - cycle * Cyberpunk.glitchPeriod
        guard intoCycle < Cyberpunk.glitchDuration else { return }
        let barY = CGFloat(0.1 + hash(cycle) * 0.8) * size.height
        let barWidth = size.width * CGFloat(0.35 + hash(cycle + 1) * 0.5)
        let barX = (size.width - barWidth) * CGFloat(hash(cycle + 2))
        let height = Cyberpunk.glitchHeight
        let shift = Cyberpunk.glitchOffset
        context.fill(Path(CGRect(x: barX + shift, y: barY, width: barWidth, height: height)),
                     with: .color(cyan.opacity(Cyberpunk.glitchOpacity)))
        context.fill(Path(CGRect(x: barX - shift, y: barY + height + 1, width: barWidth, height: height)),
                     with: .color(red.opacity(Cyberpunk.glitchOpacity)))
    }

    // MARK: J.A.R.V.I.S.

    private enum Jarvis {
        static let centerY: CGFloat = 0.42
        static let radiusFactor: CGFloat = 0.46
        static let slowPeriod = 45.0
        static let fastPeriod = 30.0
        static let outerPeriod = 60.0
        static let sweepPeriod = 10.0
        static let arcOpacity = 0.13
        static let outerArcOpacity = 0.10
        static let dotsOpacity = 0.10
        static let sweepOpacity = 0.08
        static let wedgeOpacity = 0.025
        static let wedgeAngle = 0.45
    }

    private static func drawJarvis(palette: HUDPalette, time: Double,
                                   context: inout GraphicsContext, size: CGSize) {
        let accent = Color(rgb: palette.accent)
        let blue = Color(rgb: palette.accent2)
        let center = CGPoint(x: size.width / 2, y: size.height * Jarvis.centerY)
        let radius = min(size.width, size.height) * Jarvis.radiusFactor
        let fullTurn = Double.pi * 2

        // Inner arcs turn clockwise, the middle ones counter-clockwise
        let fast = phase(time, period: Jarvis.fastPeriod) * fullTurn
        let slow = -phase(time, period: Jarvis.slowPeriod) * fullTurn
        let outer = phase(time, period: Jarvis.outerPeriod) * fullTurn

        var inner = Path()
        addArcs(to: &inner, center: center, radius: radius * 0.62, rotation: fast,
                segments: [(0.0, 1.1), (2.1, 2.6), (3.6, 5.2)])
        context.stroke(inner, with: .color(accent.opacity(Jarvis.arcOpacity)), lineWidth: 1)

        var middle = Path()
        addArcs(to: &middle, center: center, radius: radius * 0.80, rotation: slow,
                segments: [(0.4, 2.2), (3.0, 3.4), (4.2, 5.8)])
        context.stroke(middle, with: .color(blue.opacity(Jarvis.arcOpacity)), lineWidth: 1)

        var outerArcs = Path()
        addArcs(to: &outerArcs, center: center, radius: radius * 1.02, rotation: outer,
                segments: [(0.0, 0.7), (1.6, 3.0), (3.5, 3.7), (4.6, 5.6)])
        context.stroke(outerArcs, with: .color(accent.opacity(Jarvis.outerArcOpacity)), lineWidth: 1)

        // Faint dotted ring
        let dotRadius = radius * 0.71
        let dotRing = Path(ellipseIn: CGRect(x: center.x - dotRadius, y: center.y - dotRadius,
                                             width: dotRadius * 2, height: dotRadius * 2))
        context.stroke(dotRing, with: .color(accent.opacity(Jarvis.dotsOpacity)),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [0.5, 7]))

        // Slow radar sweep: a line plus a faint trailing wedge
        let sweep = phase(time, period: Jarvis.sweepPeriod) * fullTurn - Double.pi / 2
        let sweepRadius = radius * 1.02
        let tip = CGPoint(x: center.x + sweepRadius * CGFloat(cos(sweep)),
                          y: center.y + sweepRadius * CGFloat(sin(sweep)))
        var wedge = Path()
        wedge.move(to: center)
        wedge.addArc(center: center, radius: sweepRadius,
                     startAngle: .radians(sweep - Jarvis.wedgeAngle), endAngle: .radians(sweep),
                     clockwise: false)
        wedge.closeSubpath()
        context.fill(wedge, with: .color(accent.opacity(Jarvis.wedgeOpacity)))

        var line = Path()
        line.move(to: center)
        line.addLine(to: tip)
        context.stroke(line, with: .color(accent.opacity(Jarvis.sweepOpacity)), lineWidth: 1)
    }

    // MARK: Ultron

    private enum Ultron {
        static let panelSpacing: CGFloat = 48
        static let panelOpacity = 0.06
        static let scanPeriod = 9.0
        static let bandHeight: CGFloat = 240
        static let bandOpacity = 0.22
        static let coreOpacity = 0.55
        /// Start offset so the frozen frame (time 0) shows the visor mid-screen, not hidden under the header
        static let startOffset = 0.3
        static let vignetteOpacity = 0.45
    }

    /// Gunmetal panel seams and a soft red glow that scans down and back up
    private static func drawUltron(palette: HUDPalette, time: Double,
                                   context: inout GraphicsContext, size: CGSize) {
        let metal = Color(rgb: palette.line)
        let red = Color(rgb: palette.accent)
        let glow = Color(rgb: palette.accent2)

        var seams = Path()
        var y = Ultron.panelSpacing
        while y < size.height {
            seams.move(to: CGPoint(x: 0, y: y))
            seams.addLine(to: CGPoint(x: size.width, y: y))
            y += Ultron.panelSpacing
        }
        context.stroke(seams, with: .color(metal.opacity(Ultron.panelOpacity)), lineWidth: 0.5)

        // Ping-pong position 0...1...0
        let p = phase(time + Ultron.scanPeriod * Ultron.startOffset, period: Ultron.scanPeriod)
        let position = CGFloat(p < 0.5 ? p * 2 : 2 - p * 2)
        let band = Ultron.bandHeight
        let centerY = position * size.height
        let bandRect = CGRect(x: 0, y: centerY - band / 2, width: size.width, height: band)
        context.fill(
            Path(bandRect),
            with: .linearGradient(
                Gradient(colors: [red.opacity(0), red.opacity(Ultron.bandOpacity), red.opacity(0)]),
                startPoint: CGPoint(x: 0, y: bandRect.minY),
                endPoint: CGPoint(x: 0, y: bandRect.maxY)
            )
        )
        var core = Path()
        core.move(to: CGPoint(x: 0, y: centerY))
        core.addLine(to: CGPoint(x: size.width, y: centerY))
        context.stroke(core, with: .color(glow.opacity(Ultron.coreOpacity)), lineWidth: 1.5)

        drawVignette(opacity: Ultron.vignetteOpacity, context: &context, size: size)
    }

    /// Adds arc segments (start, end in radians) rotated by `rotation` around `center`
    private static func addArcs(to path: inout Path, center: CGPoint, radius: CGFloat,
                                rotation: Double, segments: [(Double, Double)]) {
        for (start, end) in segments {
            let startPoint = CGPoint(x: center.x + radius * CGFloat(cos(start + rotation)),
                                     y: center.y + radius * CGFloat(sin(start + rotation)))
            path.move(to: startPoint)
            path.addArc(center: center, radius: radius,
                        startAngle: .radians(start + rotation), endAngle: .radians(end + rotation),
                        clockwise: false)
        }
    }
}
