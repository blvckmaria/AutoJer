import SwiftUI

struct CameraOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height

        // Badan kamera utama
        let bodyRect = CGRect(
            x: rect.minX + w * 0.14,
            y: rect.minY + h * 0.30,
            width: w * 0.72,
            height: h * 0.48
        )
        path.addRoundedRect(in: bodyRect, cornerSize: CGSize(width: w * 0.10, height: w * 0.10))

        // Bonggol prisma atas kamera
        var prism = Path()
        prism.move(to: CGPoint(x: rect.minX + w * 0.33, y: rect.minY + h * 0.30))
        prism.addLine(to: CGPoint(x: rect.minX + w * 0.39, y: rect.minY + h * 0.21))
        prism.addLine(to: CGPoint(x: rect.minX + w * 0.61, y: rect.minY + h * 0.21))
        prism.addLine(to: CGPoint(x: rect.minX + w * 0.67, y: rect.minY + h * 0.30))
        path.addPath(prism)

        // Lengkung kanta separa terbuka di tengah (memberi ruang bersih kepada anak panah muat naik)
        let center = CGPoint(x: rect.midX, y: rect.minY + h * 0.56)
        let lensRadius = w * 0.16
        path.addArc(
            center: center,
            radius: lensRadius,
            startAngle: .degrees(338),
            endAngle: .degrees(202),
            clockwise: false
        )

        return path
    }
}

struct UploadArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        let cx = rect.midX

        // Batang anak panah menegak
        let topY = rect.minY + h * 0.36
        let bottomY = rect.minY + h * 0.61
        path.move(to: CGPoint(x: cx, y: bottomY))
        path.addLine(to: CGPoint(x: cx, y: topY))

        // Kepala anak panah
        let wingX = w * 0.082
        let wingY = h * 0.082
        path.move(to: CGPoint(x: cx - wingX, y: topY + wingY))
        path.addLine(to: CGPoint(x: cx, y: topY))
        path.addLine(to: CGPoint(x: cx + wingX, y: topY + wingY))

        return path
    }
}

struct AutoJerLogoTile: View {
    var size: CGFloat = 88
    var tileColor: Color = AutoJerTheme.ink
    var glyphColor: Color = AutoJerTheme.accent
    var arrowVerticalOffset: CGFloat = 0
    var arrowOpacity: Double = 1.0

    var body: some View {
        let strokeWidth = max(2.2, size * 0.055)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(tileColor)
                .frame(width: size, height: size)

            CameraOutlineShape()
                .stroke(
                    glyphColor,
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )
                .frame(width: size, height: size)

            UploadArrowShape()
                .stroke(
                    glyphColor,
                    style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                )
                .frame(width: size, height: size)
                .offset(y: arrowVerticalOffset)
                .opacity(arrowOpacity)
        }
        .accessibilityHidden(true)
    }
}
