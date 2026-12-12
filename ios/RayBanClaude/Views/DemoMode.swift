import SwiftUI

/// Demo mode for screenshots (simulator without camera, PC and glasses).
/// Start with the arguments `-demo`, optionally `-demoConfirm` or `-demoSettings`.
enum DemoMode {
    private static let arguments = ProcessInfo.processInfo.arguments

    static var isActive: Bool { arguments.contains("-demo") }
    static var showSettings: Bool { isActive && arguments.contains("-demoSettings") }
    static var showConfirmation: Bool { isActive && arguments.contains("-demoConfirm") }
}

/// Mocked-up camera background in demo mode: the theme's backdrop (animated in animated themes)
/// with a quiet falloff from the viewfinder center for the plain ones.
/// The rating plate itself is drawn by ContentView in the free space between the header and the cards
/// (see DemoPlateArea), so no chip, transcript or card ever covers it.
struct DemoSceneView: View {
    var body: some View {
        ZStack {
            HUDBackdrop()
            if !HUDTheme.current.isAnimated {
                // Dark glass: a plain falloff from the viewfinder center, no radial wash
                LinearGradient(colors: [Color.hudViewfinder, Color.hudBackground], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

/// Fills the free space it is given and draws the demo rating plate scaled to fit inside it
struct DemoPlateArea: View {
    var body: some View {
        GeometryReader { geo in
            DemoPlate()
                .scaleEffect(DemoPlate.scale(toFit: geo.size))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Rating plate of a gas boiler with an error code (the "camera image" in demo mode)
struct DemoPlate: View {
    /// Plate width
    static let width: CGFloat = 290
    /// Bounding box of the tilted plate including a little shadow room, used to scale it into the free area
    private static let footprint = CGSize(width: 310, height: 240)
    /// Space kept free around the plate
    private static let margin: CGFloat = 12
    /// Never shrink it to an unreadable stamp
    private static let minScale: CGFloat = 0.35

    static func scale(toFit size: CGSize) -> CGFloat {
        let availableWidth = max(0, size.width - margin * 2)
        let availableHeight = max(0, size.height - margin * 2)
        let fit = min(availableWidth / footprint.width, availableHeight / footprint.height, 1)
        return max(minScale, fit)
    }

    var body: some View {
        // The rating plate is a physical prop: its stamped type and LCD code stay as they are
        VStack(alignment: .leading, spacing: 4) {
            Text("THERMAVIA").font(.system(size: 26, weight: .heavy, design: .rounded)).tracking(2)
            Text("CondensPro 24 · Gas condensing").font(.system(size: 13, weight: .medium, design: .monospaced))
            Divider().overlay(.black.opacity(0.3))
            row("Year built", "2014")
            row("Rated output", "4.8–24 kW")
            row("Gas type", "G20 · 20 mbar")
            row("Serial no.", "2114-0587-6632")
            Text("F28")
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.36))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 4))
                .padding(.top, 4)
        }
        .foregroundStyle(Color(white: 0.12))
        .padding(16)
        .frame(width: Self.width)
        .background(LinearGradient(colors: [Color(white: 0.82), Color(white: 0.62)], startPoint: .topLeading,
                                   endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
        .rotationEffect(.degrees(-3))
        .fixedSize()
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
        }
        .font(.system(size: 13, weight: .medium, design: .monospaced))
    }
}
