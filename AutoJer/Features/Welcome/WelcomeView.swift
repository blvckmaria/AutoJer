import SwiftUI

struct WelcomeView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onFinished: () -> Void

    @State private var logoVisible = false
    @State private var ring1Expanded = false
    @State private var ring2Expanded = false
    @State private var arrowRaised = false
    @State private var titleVisible = false
    @State private var sloganVisible = false
    @State private var progressFill: CGFloat = 0.0
    @State private var screenOpacity: Double = 1.0

    var body: some View {
        let scale = DeviceLayout.welcomeScale
        let tileSize: CGFloat = 96 * scale
        let ringBaseSize: CGFloat = 102 * scale

        ZStack {
            AutoJerTheme.accent
                .ignoresSafeArea()

            VStack(spacing: 24 * scale) {
                Spacer()

                ZStack {
                    // Gelang berdenyut 1 (0.35 s)
                    RoundedRectangle(cornerRadius: 34 * scale, style: .continuous)
                        .stroke(AutoJerTheme.ink.opacity(ring1Expanded ? 0.0 : 0.28), lineWidth: 2.2 * scale)
                        .frame(width: ringBaseSize, height: ringBaseSize)
                        .scaleEffect(ring1Expanded ? 1.85 : 0.92)

                    // Gelang berdenyut 2 (0.90 s)
                    RoundedRectangle(cornerRadius: 34 * scale, style: .continuous)
                        .stroke(AutoJerTheme.ink.opacity(ring2Expanded ? 0.0 : 0.24), lineWidth: 2.0 * scale)
                        .frame(width: ringBaseSize, height: ringBaseSize)
                        .scaleEffect(ring2Expanded ? 1.85 : 0.92)

                    // Logo jubin hitam + kamera & anak panah muat naik
                    AutoJerLogoTile(
                        size: tileSize,
                        tileColor: AutoJerTheme.ink,
                        glyphColor: AutoJerTheme.accent,
                        arrowVerticalOffset: arrowRaised ? 0 : (10 * scale),
                        arrowOpacity: arrowRaised ? 1.0 : 0.35
                    )
                    .scaleEffect(logoVisible ? 1.0 : 0.55)
                    .opacity(logoVisible ? 1.0 : 0.0)
                    .shadow(color: Color.black.opacity(0.18), radius: 18 * scale, x: 0, y: 10 * scale)
                }
                .frame(height: 150 * scale)

                VStack(spacing: 8 * scale) {
                    Text("AutoJer")
                        .autoJerTitle(size: 40 * scale, tracking: -1.8 * scale, color: AutoJerTheme.ink)
                        .opacity(titleVisible ? 1.0 : 0.0)
                        .offset(y: titleVisible ? 0 : (16 * scale))

                    Text(appModel.settings.tr(
                        "Tangkap. Pindah. Terus ke Drive.",
                        "Shoot. Transfer. Straight to Drive."
                    ))
                    .font(.system(size: 16 * scale, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.ink.opacity(0.78))
                    .multilineTextAlignment(.center)
                    .opacity(sloganVisible ? 1.0 : 0.0)
                    .offset(y: sloganVisible ? 0 : (14 * scale))
                }

                Spacer()

                // Bar kemajuan (1.5 s hingga 3.0 s)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(AutoJerTheme.ink.opacity(0.16))

                        Capsule(style: .continuous)
                            .fill(AutoJerTheme.ink)
                            .frame(width: geo.size.width * progressFill)
                    }
                }
                .frame(width: 168 * scale, height: 5 * scale)
                .padding(.bottom, 46 * scale)
            }
            .padding(.horizontal, 28 * scale)
        }
        .opacity(screenOpacity)
        .preferredColorScheme(.light)
        .task {
            if reduceMotion {
                onFinished()
                return
            }
            await runExactThreeSecondTimeline()
        }
    }

    @MainActor
    private func runExactThreeSecondTimeline() async {
        // 0.0 s: Logo muncul dengan spring
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
            logoVisible = true
        }

        // 0.35 s: Gelang pertama berdenyut keluar
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.95)) {
                ring1Expanded = true
            }
        }

        // 0.60 s: Anak panah muat naik naik
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.36, dampingFraction: 0.75)) {
                arrowRaised = true
            }
        }

        // 0.90 s: Gelang kedua berdenyut keluar & tajuk "AutoJer" naik
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.95)) {
                ring2Expanded = true
            }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
                titleVisible = true
            }
        }

        // 1.25 s: Slogan naik
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                sloganVisible = true
            }
        }

        // 1.50 s -> 3.00 s: Bar kemajuan penuh (tempoh 1.5 s)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: 1.50)) {
                progressFill = 1.0
            }
        }

        // 2.55 s -> 3.00 s: Skrin pudar (tempoh 0.45 s)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_550_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                screenOpacity = 0.0
            }
        }

        // Tepat 3.00 s: Tamatkan skrin alu-aluan
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        guard !Task.isCancelled else { return }
        onFinished()
    }
}
