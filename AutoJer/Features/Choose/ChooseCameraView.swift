import SwiftUI

struct ChooseCameraView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedCamera: RememberedCamera = .sony
    @State private var rememberChoice: Bool = false

    var body: some View {
        let settings = appModel.settings
        let isPad = DeviceLayout.isPad
        let deviceName = DeviceLayout.deviceDisplayName

        GeometryReader { geo in
            let useSideBySide = (horizontalSizeClass == .regular) && (geo.size.width >= 640)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: isPad ? 28 : 22) {
                    // Bar atas: Logo kecil & pilihan bahasa BM/EN
                    HStack {
                        HStack(spacing: 10) {
                            AutoJerLogoTile(size: 38)
                            Text("AutoJer")
                                .font(AutoJerTheme.displayFont(size: 20))
                                .tracking(-0.8)
                                .foregroundStyle(AutoJerTheme.ink)
                        }

                        Spacer()

                        AutoJerSegmentedControl(
                            options: AppLanguage.allCases,
                            selection: Binding(
                                get: { settings.language },
                                set: { settings.language = $0 }
                            )
                        ) { $0.label }
                        .frame(width: 112)
                    }

                    // Tajuk utama
                    VStack(alignment: .leading, spacing: 8) {
                        Text(settings.tr("Pilih kamera anda", "Choose your camera"))
                            .autoJerTitle(
                                size: AutoJerTheme.heroTitleSize(isPad: isPad),
                                tracking: isPad ? -1.8 : -1.4
                            )

                        Text(settings.tr(
                            "Setiap gambar dan video disimpan setempat dahulu, kemudian terus dimuat naik ke Google Drive.",
                            "Every photo and video is saved locally first, then automatically uploaded to Google Drive."
                        ))
                        .font(.system(size: isPad ? 17 : 15))
                        .foregroundStyle(AutoJerTheme.text2)
                    }
                    .padding(.top, 4)

                    // Dua kad pilihan kamera
                    if useSideBySide {
                        HStack(alignment: .top, spacing: 20) {
                            sonyCard(settings: settings, isLargeTile: true)
                            deviceCard(settings: settings, deviceName: deviceName, isLargeTile: true)
                        }
                    } else {
                        VStack(spacing: 16) {
                            sonyCard(settings: settings, isLargeTile: false)
                            deviceCard(settings: settings, deviceName: deviceName, isLargeTile: false)
                        }
                    }

                    // Suis "Ingat pilihan saya"
                    AutoJerCard(cornerRadius: 22, padding: 18) {
                        AutoJerToggle(
                            title: settings.tr("Ingat pilihan saya", "Remember my choice"),
                            subtitle: settings.tr(
                                "Langkau skrin ini apabila membuka AutoJer pada masa hadapan.",
                                "Skip this screen the next time you open AutoJer."
                            ),
                            isOn: $rememberChoice
                        )
                    }

                    // Butang utama "Teruskan dengan Sony / iPhone / iPad"
                    PrimaryPillButton(
                        title: continueButtonTitle(settings: settings, deviceName: deviceName)
                    ) {
                        appModel.chooseCamera(selectedCamera, remember: rememberChoice)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, isPad ? 36 : 20)
                .padding(.vertical, isPad ? 36 : 20)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .center)
            }
            .background(AutoJerTheme.ground.ignoresSafeArea())
        }
        .preferredColorScheme(.light)
    }

    private func continueButtonTitle(settings: AppSettings, deviceName: String) -> String {
        let target = (selectedCamera == .sony) ? "Sony" : deviceName
        return settings.tr("Teruskan dengan \(target)", "Continue with \(target)")
    }

    private func sonyCard(settings: AppSettings, isLargeTile: Bool) -> some View {
        CameraOptionCard(
            title: settings.tr("Kamera Sony", "Sony Camera"),
            subtitle: settings.tr(
                "Sambung Sony α6400 melalui kabel USB-C untuk tangkapan terus (PC Remote) atau import kad SD hari ini.",
                "Connect Sony α6400 via USB-C cable for tethered shooting (PC Remote) or today's SD card import."
            ),
            tagText: "α6400 · USB-C · RAW + JPEG",
            systemIcon: "camera.fill",
            isSelected: selectedCamera == .sony,
            isLargeTile: isLargeTile
        ) {
            selectOption(.sony)
        }
    }

    private func deviceCard(settings: AppSettings, deviceName: String, isLargeTile: Bool) -> some View {
        CameraOptionCard(
            title: settings.tr("Kamera \(deviceName)", "\(deviceName) Camera"),
            subtitle: settings.tr(
                "Tangkap foto JPEG/HEIF atau rakam video MOV terus dalam AutoJer dan hantar serta-merta ke Google Drive.",
                "Shoot JPEG/HEIF photos or record MOV videos right inside AutoJer and upload straight to Google Drive."
            ),
            tagText: "JPEG · HEIF · MOV",
            systemIcon: DeviceLayout.isPad ? "ipad.rear.camera" : "iphone.rear.camera",
            isSelected: selectedCamera == .device,
            isLargeTile: isLargeTile
        ) {
            selectOption(.device)
        }
    }

    private func selectOption(_ choice: RememberedCamera) {
        guard selectedCamera != choice else { return }
        Haptics.selection()
        if reduceMotion {
            selectedCamera = choice
        } else {
            withAnimation(AutoJerTheme.snappySpring) {
                selectedCamera = choice
            }
        }
    }
}

private struct CameraOptionCard: View {
    let title: String
    let subtitle: String
    let tagText: String
    let systemIcon: String
    let isSelected: Bool
    let isLargeTile: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: isLargeTile ? 20 : 14) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(isSelected ? Color.white.opacity(0.12) : AutoJerTheme.chip)
                            .frame(width: 54, height: 54)

                        Image(systemName: systemIcon)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(isSelected ? AutoJerTheme.accent : AutoJerTheme.ink)
                    }

                    Spacer()

                    // Lencana amber bertanda betul apabila dipilih
                    ZStack {
                        Circle()
                            .fill(isSelected ? AutoJerTheme.accent : Color.clear)
                            .frame(width: 30, height: 30)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? AutoJerTheme.accent : AutoJerTheme.track, lineWidth: 2)
                            )

                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(AutoJerTheme.ink)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(AutoJerTheme.displayFont(size: isLargeTile ? 26 : 22))
                        .tracking(-0.7)
                        .foregroundStyle(isSelected ? Color.white : AutoJerTheme.ink)

                    Text(subtitle)
                        .font(.system(size: 14.5))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.76) : AutoJerTheme.text2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isLargeTile {
                    Spacer(minLength: 8)
                }

                Text(tagText)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isSelected ? AutoJerTheme.accent : AutoJerTheme.text3)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? Color.white.opacity(0.10) : AutoJerTheme.chip)
                    )
            }
            .padding(isLargeTile ? 26 : 22)
            .frame(maxWidth: .infinity, minHeight: isLargeTile ? 268 : nil, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(isSelected ? AutoJerTheme.ink : AutoJerTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(isSelected ? AutoJerTheme.ink : AutoJerTheme.line, lineWidth: 1)
            )
            .shadow(
                color: isSelected ? Color.black.opacity(0.16) : Color.black.opacity(0.03),
                radius: isSelected ? 18 : 6,
                x: 0,
                y: isSelected ? 10 : 2
            )
        }
        .buttonStyle(ScalePressButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
