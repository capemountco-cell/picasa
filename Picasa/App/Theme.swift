import SwiftUI

/// Picasa's visual language: warm cream paper, deep ink panels and a dusty rose accent.
enum Theme {
    static let ink = Color(hex: 0x0E0E11)
    static let panel = Color(hex: 0x1B1B20)
    static let panelHigh = Color(hex: 0x29292F)
    static let rose = Color(hex: 0xB8475F)
    static let roseBright = Color(hex: 0xD45C76)
    static let roseSoft = Color(hex: 0xF3DCE1)
    static let cream = Color(hex: 0xFAF6E7)
    static let paper = Color(hex: 0xF3EDD9)
    static let paperLine = Color(hex: 0xE4DCC3)
    static let inkText = Color(hex: 0x17161B)
    static let mutedText = Color(hex: 0x6E6872)
    static let success = Color(hex: 0x3E9B6A)

    static let radiusXL: CGFloat = 32
    static let radiusL: CGFloat = 24
    static let radiusM: CGFloat = 16
    static let radiusS: CGFloat = 12
    static let minTouch: CGFloat = 44

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy) }
    static func title(_ size: CGFloat = 22) -> Font { .system(size: size, weight: .bold) }
    static func body(_ size: CGFloat = 16) -> Font { .system(size: size, weight: .regular) }
    /// Handwritten face used for the stories written on the back of a photo.
    static func handwriting(_ size: CGFloat) -> Font { .custom("BradleyHandITCTT-Bold", size: size) }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

/// Rose capsule button used for primary actions ("Save", "Edit Image").
struct PillButtonStyle: ButtonStyle {
    var background: Color = Theme.rose
    var foreground: Color = .white
    var bordered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .frame(maxWidth: .infinity)
            .background(
                Capsule().fill(bordered ? Color.clear : background)
            )
            .overlay(
                Capsule().strokeBorder(bordered ? foreground.opacity(0.6) : .clear, lineWidth: 1.5)
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// Round 44pt icon button (close, share, heart...).
struct CircleIconButton: View {
    let systemName: String
    var tint: Color = Theme.inkText
    var background: Color = .white
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(Circle().fill(background))
                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }
}

/// The brush-stroke highlighted headline used on feature cards.
struct BrushHeadline: View {
    let text: String
    var size: CGFloat = 30

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                BrushStroke()
                    .fill(Theme.rose)
                    .padding(.horizontal, -6)
            )
    }
}

struct BrushStroke: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: rect.minX + w * 0.02, y: rect.minY + h * 0.12))
        p.addCurve(to: CGPoint(x: rect.maxX - w * 0.01, y: rect.minY + h * 0.02),
                   control1: CGPoint(x: rect.minX + w * 0.35, y: rect.minY - h * 0.04),
                   control2: CGPoint(x: rect.minX + w * 0.7, y: rect.minY + h * 0.1))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - h * 0.14))
        p.addCurve(to: CGPoint(x: rect.minX + w * 0.04, y: rect.maxY - h * 0.02),
                   control1: CGPoint(x: rect.minX + w * 0.66, y: rect.maxY + h * 0.06),
                   control2: CGPoint(x: rect.minX + w * 0.3, y: rect.maxY - h * 0.1))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + h * 0.3))
        p.closeSubpath()
        return p
    }
}

extension View {
    /// Soft card shadow used across light surfaces.
    func cardShadow() -> some View {
        shadow(color: Color.black.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}
