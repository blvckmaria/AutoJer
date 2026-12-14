import SwiftUI

struct SonyConnectView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let hasSidebar: Bool

    @State private var dashPhase: CGFloat = 0

    var body: some View {
        let settings = appModel.settings
        let sony = appModel.sonyManager
        let isPad = DeviceLayout.isPad

        GeometryReader { geo in
            let useTwoColumn = hasSidebar && (geo.size.width >= 720)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    // Bar atas kompak untuk iPhone (kerana bar tab kaca disembunyikan pada skrin Sambung)
                    if !hasSidebar {
                        compactTopHeader(settings: settings)
                    }

                    // Tajuk skrin
                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.tr("Sambung Sony α6400", "Connect Sony α6400"))
                            .autoJerTitle(
                                size: AutoJerTheme.screenTitleSize(isPad: isPad),
                                tracking: isPad ? -1.6 : -1.3
                            )

                        Text(settings.tr(
                            "Sambung melalui kabel Micro-USB ke USB-C untuk pemindahan terus tanpa mengeluarkan kad SD.",
                            "Connect via Micro-USB to USB-C cable for direct transfer without removing the SD card."
                        ))
                        .font(.system(size: 15))
                        .foregroundStyle(AutoJerTheme.text2)
                    }

                    if useTwoColumn {
                        // iPad: kad pilihan kaedah di kiri (380 pt), status dan langkah di kanan
                        HStack(alignment: .top, spacing: 22) {
                            VStack(spacing: 18) {
                                methodSelectorCard(settings: settings, sony: sony)
                                connectionVisualCard(settings: settings, sony: sony)
                            }
                            .frame(width: 380)

                            VStack(alignment: .leading, spacing: 18) {
                                if sony.connectionMethod == .usbC {
                                    cameraStepsCard(settings: settings)
                                    videoMassStorageNoteCard(settings: settings)
                                    PrimaryPillButton(
                                        title: settings.tr("Mula sesi", "Start session")
                                    ) {
                                        appModel.startSonyLiveSession()
                                    }
                                } else {
                                    wifiComingSoonCard(settings: settings, sony: sony)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        // iPhone & Split View sempit
                        AutoJerSegmentedControl(
                            options: SonyConnectionMethod.allCases,
                            selection: Binding(
                                get: { sony.connectionMethod },
                                set: { sony.connectionMethod = $0 }
                            )
                        ) { $0.label }

                        if sony.connectionMethod == .usbC {
                            connectionVisualCard(settings: settings, sony: sony)
                            cameraStepsCard(settings: settings)
                            videoMassStorageNoteCard(settings: settings)

                            PrimaryPillButton(
                                title: settings.tr("Mula sesi", "Start session")
                            ) {
                                appModel.startSonyLiveSession()
                            }
                            .padding(.top, 4)
                        } else {
                            wifiComingSoonCard(settings: settings, sony: sony)
                        }
                    }
                }
                .padding(.horizontal, isPad ? 32 : 20)
                .padding(.vertical, isPad ? 28 : 16)
            }
        }
        .onAppear {
            startDashAnimationIfNeeded()
            sony.startBrowsing()
        }
    }

    // MARK: - Compact iPhone Header
    private func compactTopHeader(settings: AppSettings) -> some View {
        HStack {
            Button {
                Haptics.impact(.light)
                appModel.switchCamera()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                    Text(settings.tr("Tukar kamera", "Switch camera"))
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(AutoJerTheme.ink)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background(
                    Capsule(style: .continuous)
                        .fill(AutoJerTheme.surface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(AutoJerTheme.line, lineWidth: 1)
                )
            }
            .buttonStyle(ScalePressButtonStyle())

            Spacer()

            if appModel.hasStartedSonySession {
                Button {
                    Haptics.selection()
                    withAnimation(AutoJerTheme.snappySpring) {
                        appModel.sonyTab = .session
                    }
                } label: {
                    Text(settings.tr("Kembali ke Sesi", "Back to Session"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.ink)
                        .padding(.horizontal, 13)
                        .frame(minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AutoJerTheme.surface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(AutoJerTheme.line, lineWidth: 1)
                        )
                }
                .buttonStyle(ScalePressButtonStyle())
            }

            Button {
                Haptics.selection()
                withAnimation(AutoJerTheme.snappySpring) {
                    appModel.sonyTab = .settings
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.ink)
                    .frame(width: 44, height: 44)
                    .background(
                        Circle()
                            .fill(AutoJerTheme.surface)
                    )
                    .overlay(
                        Circle()
                            .stroke(AutoJerTheme.line, lineWidth: 1)
                    )
            }
            .buttonStyle(ScalePressButtonStyle())
            .accessibilityLabel(settings.tr("Tetapan", "Settings"))
        }
    }

    // MARK: - Method Selector Card (iPad Left Column)
    private func methodSelectorCard(settings: AppSettings, sony: SonyCameraManager) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Text(settings.tr("KAEDAH SAMBUNGAN", "CONNECTION METHOD"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AutoJerTheme.text3)

                AutoJerSegmentedControl(
                    options: SonyConnectionMethod.allCases,
                    selection: Binding(
                        get: { sony.connectionMethod },
                        set: { sony.connectionMethod = $0 }
                    )
                ) { $0.label }

                Text(settings.tr(
                    "Gunakan kabel Micro-USB pada kamera Sony α6400 terus ke port USB-C \(DeviceLayout.deviceDisplayName).",
                    "Use a Micro-USB cable from the Sony α6400 directly into the \(DeviceLayout.deviceDisplayName) USB-C port."
                ))
                .font(.system(size: 13.5))
                .foregroundStyle(AutoJerTheme.text2)
            }
        }
    }

    // MARK: - Connection Card with Animated Dashed Line & Status Chip
    private func connectionVisualCard(settings: AppSettings, sony: SonyCameraManager) -> some View {
        let state = sony.state
        let chipTone: StatusChip.Tone = {
            switch state {
            case .searching, .connecting:
                return .searching
            case .connected:
                return .success
            case .permissionRequired, .failed:
                return .error
            }
        }()

        let chipIcon: String = {
            switch state {
            case .searching:
                return "dot.radiowaves.left.and.right"
            case .connecting:
                return "arrow.triangle.2.circlepath"
            case .connected:
                return "checkmark.circle.fill"
            case .permissionRequired:
                return "lock.shield.fill"
            case .failed:
                return "exclamationmark.triangle.fill"
            }
        }()

        return AutoJerCard(cornerRadius: 26, padding: 24) {
            VStack(spacing: 20) {
                HStack(spacing: 14) {
                    // Ikon kamera Sony
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(AutoJerTheme.ink)
                            .frame(width: 64, height: 64)

                        Image(systemName: "camera.fill")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(AutoJerTheme.accent)
                    }

                    // Garis putus-putus beranimasi
                    GeometryReader { lineGeo in
                        let midY = lineGeo.size.height / 2
                        Path { path in
                            path.move(to: CGPoint(x: 4, y: midY))
                            path.addLine(to: CGPoint(x: lineGeo.size.width - 4, y: midY))
                        }
                        .stroke(
                            state.isConnected ? AutoJerTheme.green : AutoJerTheme.accent,
                            style: StrokeStyle(
                                lineWidth: 3,
                                lineCap: .round,
                                dash: state.isConnected ? [] : [7, 7],
                                dashPhase: reduceMotion ? 0 : dashPhase
                            )
                        )
                    }
                    .frame(height: 64)

                    // Ikon peranti iPhone / iPad
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(AutoJerTheme.chip)
                            .frame(width: 64, height: 64)

                        Image(systemName: DeviceLayout.isPad ? "ipad" : "iphone")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(AutoJerTheme.ink)
                    }
                }

                // Cip status
                StatusChip(
                    text: state.chipText(in: settings),
                    systemImage: chipIcon,
                    tone: chipTone
                )

                if sony.isImportingStorageFiles {
                    Text(settings.tr(
                        "Sedang menyalin fail hari ini dari kad SD…",
                        "Copying today's files from SD card…"
                    ))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AutoJerTheme.text2)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Steps on Sony α6400 Card
    private func cameraStepsCard(settings: AppSettings) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                Text(settings.tr("LANGKAH PADA KAMERA SONY α6400", "STEPS ON SONY α6400 CAMERA"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AutoJerTheme.text3)

                stepRow(
                    number: "1",
                    title: settings.tr("Tetapkan mod PC Remote (Tangkapan Langsung)", "Set PC Remote Mode (Live Tethered)"),
                    detail: settings.tr(
                        "Buka MENU → Persediaan (ikon beg) → [USB Connection] → [PC Remote].",
                        "Open MENU → Setup (toolbox icon) → [USB Connection] → [PC Remote]."
                    )
                )

                Divider().overlay(AutoJerTheme.line)

                stepRow(
                    number: "2",
                    title: settings.tr("Simpan pada Kamera + Peranti", "Save to Camera + Device"),
                    detail: settings.tr(
                        "Tetapkan [Still Img. Save Dest.] → [PC+Camera] supaya salinan kekal selamat pada kad SD kamera.",
                        "Set [Still Img. Save Dest.] → [PC+Camera] so a backup always remains on the camera SD card."
                    )
                )

                Divider().overlay(AutoJerTheme.line)

                stepRow(
                    number: "3",
                    title: settings.tr("Sambung Kabel USB-C & Hidupkan Kamera", "Plug In USB-C Cable & Power On"),
                    detail: settings.tr(
                        "Sambung port Multi/Micro-USB kamera ke USB-C \(DeviceLayout.deviceDisplayName). Jika PC Remote tidak disokong oleh iOS pada peranti tertentu, tukar [USB Connection] → [Mass Storage].",
                        "Connect the camera Multi/Micro-USB port to \(DeviceLayout.deviceDisplayName) USB-C. If PC Remote is unsupported on a given iOS version, switch [USB Connection] → [Mass Storage]."
                    )
                )
            }
        }
    }

    private func videoMassStorageNoteCard(settings: AppSettings) -> some View {
        AutoJerCard(cornerRadius: 22, padding: 18) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "video.badge.checkmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.amberSoftText)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(AutoJerTheme.amberSoftBg)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(settings.tr("Import Video MP4 & Mod Sandaran", "MP4 Video Import & Backup Mode"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.ink)

                    Text(settings.tr(
                        "PC Remote Sony hanya menghantar foto. Untuk mengimport video MP4/MTS atau semua foto hari ini dari kad SD, tukar kamera ke MENU → Persediaan → [USB Connection] → [Mass Storage].",
                        "Sony PC Remote transfers photos only. To import MP4/MTS videos or all of today's photos from the SD card, switch the camera to MENU → Setup → [USB Connection] → [Mass Storage]."
                    ))
                    .font(.system(size: 13.5))
                    .foregroundStyle(AutoJerTheme.text2)
                }
            }
        }
    }

    // MARK: - Wi-Fi Coming Soon Card
    private func wifiComingSoonCard(settings: AppSettings, sony: SonyCameraManager) -> some View {
        AutoJerCard(cornerRadius: 26, padding: 26) {
            VStack(alignment: .leading, spacing: 14) {
                StatusChip(
                    text: settings.tr("Akan datang", "Coming soon"),
                    systemImage: "wifi.exclamationmark",
                    tone: .searching
                )

                Text(settings.tr(
                    "Wi-Fi \"Send to Computer\" belum dibina",
                    "Wi-Fi \"Send to Computer\" is not yet built"
                ))
                .font(AutoJerTheme.displayFont(size: 22))
                .tracking(-0.6)
                .foregroundStyle(AutoJerTheme.ink)

                Text(settings.tr(
                    "Pemindahan Wi-Fi kamera Sony masih dalam perancangan. Untuk kelajuan dan kestabilan acara sebenar (termasuk fail RAW .ARW yang besar), gunakan sambungan kabel USB-C.",
                    "Sony Wi-Fi camera transfer is planned for a future release. For reliable event speed (especially with large .ARW RAW files), please use a USB-C cable connection."
                ))
                .font(.system(size: 14.5))
                .foregroundStyle(AutoJerTheme.text2)

                Button {
                    Haptics.selection()
                    withAnimation(AutoJerTheme.snappySpring) {
                        sony.connectionMethod = .usbC
                    }
                } label: {
                    Text(settings.tr("Guna USB-C sekarang", "Use USB-C instead"))
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AutoJerTheme.ink)
                        )
                }
                .buttonStyle(ScalePressButtonStyle())
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func stepRow(number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(number)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(AutoJerTheme.ink)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(AutoJerTheme.accent)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.ink)

                Text(detail)
                    .font(.system(size: 13.5))
                    .foregroundStyle(AutoJerTheme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func startDashAnimationIfNeeded() {
        guard !reduceMotion else { return }
        dashPhase = 0
        withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
            dashPhase = -14
        }
    }
}
