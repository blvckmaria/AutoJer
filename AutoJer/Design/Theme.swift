import SwiftUI
import UIKit

enum AutoJerTheme {
    // MARK: - Color Tokens
    static let ground = Color(hex: 0xF3F4F6)
    static let surface = Color(hex: 0xFFFFFF)
    static let ink = Color(hex: 0x0D0E11)
    static let accent = Color(hex: 0xFFB224)

    static let text2 = Color(hex: 0x5B6270)
    static let text3 = Color(hex: 0x646A75)

    static let track = Color(hex: 0xE7E9EE)
    static let chip = Color(hex: 0xF0F1F4)
    static let line = Color(hex: 0xEEF0F3)

    static let green = Color(hex: 0x1F9D55)
    static let greenOnDark = Color(hex: 0x46C46E)

    static let red = Color(hex: 0xD93A2B)
    static let redOnDark = Color(hex: 0xFF6B5E)

    static let amberSoftBg = Color(hex: 0xFFF4DE)
    static let amberSoftText = Color(hex: 0x7A4E00)

    static let redSoftBg = Color(hex: 0xFDECEC)
    static let greenSoftBg = Color(hex: 0xE8F7EE)

    static let cameraTrack = Color(hex: 0x1C1F25)
    static let toggleOff = Color(hex: 0xD5D8DE)

    // MARK: - Motion
    static let snappySpring = Animation.spring(response: 0.27, dampingFraction: 0.82)

    // MARK: - Typography
    private static let hasSpaceGroteskBold: Bool = {
        UIFont(name: "SpaceGrotesk-Bold", size: 24) != nil
    }()

    static func displayFont(size: CGFloat) -> Font {
        if hasSpaceGroteskBold {
            return .custom("SpaceGrotesk-Bold", size: size)
        }
        return .system(size: size, weight: .bold, design: .default)
    }

    static func heroTitleSize(isPad: Bool) -> CGFloat {
        isPad ? 44 : 34
    }

    static func screenTitleSize(isPad: Bool) -> CGFloat {
        isPad ? 38 : 32
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

extension View {
    func autoJerTitle(size: CGFloat, tracking: CGFloat = -1.4, color: Color = AutoJerTheme.ink) -> some View {
        self
            .font(AutoJerTheme.displayFont(size: size))
            .tracking(tracking)
            .foregroundStyle(color)
    }
}

enum Haptics {
    @MainActor
    static func selection() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    @MainActor
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }

    @MainActor
    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(type)
    }
}

/// Gaya tekanan butang yang mengecil ke 0.97 dengan spring snappy (menghormati Reduce Motion).
struct ScalePressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : AutoJerTheme.snappySpring, value: configuration.isPressed)
    }
}
