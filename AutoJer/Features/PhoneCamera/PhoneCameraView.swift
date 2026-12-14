import SwiftUI
import UIKit

/// Bentuk segi empat tepat dengan bucu bawah membulat (atau semua bucu dalam mod landskap iPad).
private struct BottomRoundedCornersShape: Shape {
    var bottomRadius: CGFloat = 28
    var topRadius: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: topRadius > 0
                ? [.allCorners]
                : [.bottomLeft, .bottomRight],
            cornerRadii: CGSize(
                width: topRadius > 0 ? topRadius : bottomRadius,
                height: topRadius > 0 ? topRadius : bottomRadius
            )
        )
        return Path(path.cgPath)
    }
}

struct PhoneCameraView: View {
    @EnvironmentObject private var appModel: AppModel
    @StateObject private var camera = PhoneCameraController()

    @State private var showSettingsSheet = false
    @State private var showSessionQueueSheet = false

    var body: some View {
        let settings = appModel.settings
        let queue = appModel.uploadQueue
        let isPad = DeviceLayout.isPad

        GeometryReader { geo in
            let useRightControlRail = isPad && (geo.size.width > geo.size.height) && (geo.size.width >= 700)

            ZStack {
                AutoJerTheme.ink
                    .ignoresSafeArea()

                if camera.permissionDenied {
                    permissionDeniedView(settings: settings)
                } else if useRightControlRail {
                    // iPad Landskap: Jidar penuh di kiri + rel kawalan kanan
                    HStack(spacing: 14) {
                        viewfinderContainer(settings: settings, queue: queue, roundAllCorners: true)
                            .padding(.leading, 14)
                            .padding(.vertical, 12)

                        iPadRightControlRail(settings: settings, queue: queue)
                            .frame(width: 156)
                            .padding(.trailing, 14)
                            .padding(.vertical, 16)
                    }
                } else {
                    // iPhone Potret & iPad Potret: Jidar penuh atas + kawalan bawah
                    VStack(spacing: 0) {
                        viewfinderContainer(settings: settings, queue: queue, roundAllCorners: false)

                        bottomControlsDeck(settings: settings, queue: queue)
                            .padding(.horizontal, 20)
                            .padding(.top, 14)
                            .padding(.bottom, 12)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            camera.onFileCaptured = { capturedURL in
                _ = appModel.uploadQueue.enqueueFile(at: capturedURL, source: .device)
            }
            camera.onRecordingStateChanged = { recording in
                appModel.setDeviceVideoRecording(recording)
            }
            await camera.start()
        }
        .onDisappear {
            appModel.setDeviceVideoRecording(false)
            camera.stop()
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView(isPresentedInSheet: true)
                .environmentObject(appModel)
        }
        .sheet(isPresented: $showSessionQueueSheet) {
            SessionView(isPresentedInSheet: true)
                .environmentObject(appModel)
        }
    }

    // MARK: - Viewfinder + 3x3 Grid + Top Bar + Last File Toast
    private func viewfinderContainer(
        settings: AppSettings,
        queue: UploadQueue,
        roundAllCorners: Bool
    ) -> some View {
        ZStack {
            if camera.isSimulatorNoHardware {
                ZStack {
                    LinearGradient(
                        colors: [Color(hex: 0x161920), Color(hex: 0x0D0E11)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    VStack(spacing: 8) {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 42, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.45))
                        Text(settings.tr(
                            "Pratonton Simulator · Tekan rana untuk uji muat naik",
                            "Simulator Preview · Press shutter to test upload"
                        ))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                    }
                }
            } else {
                CameraPreviewRepresentable(session: camera.session) { layer in
                    camera.attachPreviewLayer(layer)
                }
            }

            // Grid komposisi 3x3
            CompositionGrid3x3()
                .allowsHitTesting(false)

            // Kilat rana halus semasa menangkap foto
            if camera.shutterFlashTrigger {
                Color.black.opacity(0.42)
                    .allowsHitTesting(false)
            }

            // Lapisan UI atas dan bawah dalam jidar pratonton
            VStack {
                topOverlayBar(settings: settings, queue: queue)
                    .padding(.horizontal, 14)
                    .padding(.top, 14)

                Spacer()

                if let banner = camera.cameraErrorBanner {
                    Text(banner)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(AutoJerTheme.red.opacity(0.9)))
                        .padding(.bottom, 8)
                }

                if let latest = queue.latestItem {
                    lastCapturedFileToast(item: latest, settings: settings)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(
            BottomRoundedCornersShape(
                bottomRadius: 28,
                topRadius: roundAllCorners ? 28 : 24
            )
        )
        .padding(.top, roundAllCorners ? 0 : 6)
    }

    // MARK: - Top Overlay Bar ("Tukar kamera", Red Timer, Drive Chip -> Settings Sheet)
    private func topOverlayBar(settings: AppSettings, queue: UploadQueue) -> some View {
        HStack(spacing: 8) {
            // Butang "Tukar kamera" (dinyahaktifkan semasa merakam)
            Button {
                Haptics.impact(.light)
                appModel.switchCamera()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .bold))
                    Text(settings.tr("Tukar kamera", "Switch camera"))
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.66))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.20), lineWidth: 1)
                )
            }
            .buttonStyle(ScalePressButtonStyle())
            .disabled(camera.isRecordingVideo)
            .opacity(camera.isRecordingVideo ? 0.35 : 1.0)

            // Pemasa merah "● 00:12" semasa merakam video
            if camera.isRecordingVideo {
                Spacer(minLength: 4)

                Text(camera.formattedRecordingTime)
                    .font(.system(size: 14.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        Capsule(style: .continuous)
                            .fill(AutoJerTheme.red)
                    )
                    .transition(.scale.combined(with: .opacity))

                Spacer(minLength: 4)
            } else {
                Spacer(minLength: 8)
            }

            // Cip Drive yang membuka Tetapan dalam lembaran (dinyahaktifkan semasa merakam)
            Button {
                Haptics.selection()
                showSettingsSheet = true
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(driveChipDotColor(queue: queue))
                        .frame(width: 8, height: 8)

                    Text(driveChipTitle(settings: settings, queue: queue))
                        .font(.system(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(.white)

                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(AutoJerTheme.accent)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.66))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.white.opacity(0.20), lineWidth: 1)
                )
            }
            .buttonStyle(ScalePressButtonStyle())
            .disabled(camera.isRecordingVideo)
            .opacity(camera.isRecordingVideo ? 0.35 : 1.0)
            .accessibilityLabel(settings.tr("Tetapan & Status Google Drive", "Settings & Google Drive Status"))
        }
    }

    private func driveChipDotColor(queue: UploadQueue) -> Color {
        if !appModel.auth.isSignedIn { return AutoJerTheme.accent }
        if queue.failedCount > 0 { return AutoJerTheme.redOnDark }
        if queue.queuedCount > 0 { return AutoJerTheme.accent }
        return AutoJerTheme.greenOnDark
    }

    private func driveChipTitle(settings: AppSettings, queue: UploadQueue) -> String {
        if !appModel.auth.isSignedIn {
            return settings.tr("Drive · Log masuk", "Drive · Sign in")
        }
        return "Drive · \(queue.completedCount)/\(queue.totalCount)"
    }

    // MARK: - Last File Toast + Live Status
    private func lastCapturedFileToast(item: UploadItem, settings: AppSettings) -> some View {
        Button {
            guard !camera.isRecordingVideo else { return }
            Haptics.selection()
            showSessionQueueSheet = true
        } label: {
            HStack(spacing: 10) {
                UploadThumbnailView(item: item, cornerRadius: 8)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.fileName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(toastStatusText(for: item, settings: settings))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(toastStatusColor(for: item))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 340)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.62))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(camera.isRecordingVideo)
    }

    private func toastStatusText(for item: UploadItem, settings: AppSettings) -> String {
        switch item.status {
        case .waiting:
            return appModel.auth.isSignedIn
                ? settings.tr("Disimpan · Menunggu giliran", "Saved · Queued")
                : settings.tr("Disimpan setempat · Belum log masuk Drive", "Saved locally · Sign in to Drive")
        case .uploading:
            return "\(settings.tr("Memuat naik", "Uploading")) \(Int((item.progress * 100).rounded()))%"
        case .completed:
            return settings.tr("Siap di Google Drive", "Uploaded to Google Drive")
        case .failed:
            return item.errorMessage ?? settings.tr("Gagal · Ketik untuk cuba semula", "Failed · Tap to retry")
        }
    }

    private func toastStatusColor(for item: UploadItem) -> Color {
        switch item.status {
        case .completed: return AutoJerTheme.greenOnDark
        case .uploading, .waiting: return AutoJerTheme.accent
        case .failed: return AutoJerTheme.redOnDark
        }
    }

    // MARK: - Bottom Controls (Portrait)
    private func bottomControlsDeck(settings: AppSettings, queue: UploadQueue) -> some View {
        VStack(spacing: 16) {
            // Bar atas kawalan: Pilihan JPEG/HEIF (semasa mod FOTO) + Pilihan FOTO/VIDEO
            HStack(spacing: 12) {
                if camera.captureMode == .photo {
                    AutoJerSegmentedControl(
                        options: DevicePhotoFormat.allCases,
                        selection: Binding(
                            get: { settings.devicePhotoFormat },
                            set: { settings.devicePhotoFormat = $0 }
                        ),
                        style: .cameraDark
                    ) { $0.label }
                    .frame(width: 146)
                }

                Spacer()

                AutoJerSegmentedControl(
                    options: DeviceCaptureMode.allCases,
                    selection: Binding(
                        get: { camera.captureMode },
                        set: { newMode in
                            Task { await camera.setCaptureMode(newMode) }
                        }
                    ),
                    style: .cameraDark,
                    isDisabled: camera.isRecordingVideo
                ) { mode in
                    mode.label(in: settings)
                }
                .frame(width: 164)
            }

            // Baris rana utama: Gambar terakhir dengan kiraan | Butang rana | Tukar depan/belakang
            HStack {
                lastThumbnailWithCountButton(queue: queue, settings: settings)

                Spacer()

                shutterButton(settings: settings)

                Spacer()

                flipCameraButton(settings: settings)
            }
            .padding(.horizontal, 8)
        }
    }

    // MARK: - iPad Landscape Right Control Rail
    private func iPadRightControlRail(settings: AppSettings, queue: UploadQueue) -> some View {
        VStack(spacing: 20) {
            if camera.captureMode == .photo {
                AutoJerSegmentedControl(
                    options: DevicePhotoFormat.allCases,
                    selection: Binding(
                        get: { settings.devicePhotoFormat },
                        set: { settings.devicePhotoFormat = $0 }
                    ),
                    style: .cameraDark
                ) { $0.label }
            }

            flipCameraButton(settings: settings)

            Spacer()

            shutterButton(settings: settings)

            Spacer()

            AutoJerSegmentedControl(
                options: DeviceCaptureMode.allCases,
                selection: Binding(
                    get: { camera.captureMode },
                    set: { newMode in
                        Task { await camera.setCaptureMode(newMode) }
                    }
                ),
                style: .cameraDark,
                isDisabled: camera.isRecordingVideo
            ) { mode in
                mode.label(in: settings)
            }

            lastThumbnailWithCountButton(queue: queue, settings: settings)
        }
        .padding(.vertical, 12)
    }

    // MARK: - Shutter, Flip & Last Photo Controls
    private func shutterButton(settings: AppSettings) -> some View {
        Button {
            camera.triggerShutter(
                photoFormat: settings.devicePhotoFormat,
                fileStore: appModel.fileStore
            )
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 78, height: 78)

                if camera.captureMode == .photo {
                    // Bulatan putih (foto)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 64, height: 64)
                } else if camera.isRecordingVideo {
                    // Segi empat merah (sedang rakam)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(AutoJerTheme.red)
                        .frame(width: 32, height: 32)
                } else {
                    // Bulatan merah (sedia rakam)
                    Circle()
                        .fill(AutoJerTheme.red)
                        .frame(width: 62, height: 62)
                }
            }
            .animation(AutoJerTheme.snappySpring, value: camera.isRecordingVideo)
            .animation(AutoJerTheme.snappySpring, value: camera.captureMode)
        }
        .buttonStyle(ScalePressButtonStyle())
        .keyboardShortcut(.space, modifiers: [])
        .accessibilityLabel(
            camera.captureMode == .photo
                ? settings.tr("Tangkap foto", "Take photo")
                : (camera.isRecordingVideo
                    ? settings.tr("Henti rakaman video", "Stop video recording")
                    : settings.tr("Mula rakaman video", "Start video recording"))
        )
    }

    private func flipCameraButton(settings: AppSettings) -> some View {
        Button {
            Haptics.selection()
            Task { await camera.flipCamera() }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(
                    Circle()
                        .fill(AutoJerTheme.cameraTrack)
                )
        }
        .buttonStyle(ScalePressButtonStyle())
        .disabled(camera.isRecordingVideo)
        .opacity(camera.isRecordingVideo ? 0.35 : 1.0)
        .accessibilityLabel(settings.tr("Tukar kamera depan atau belakang", "Switch front or back camera"))
    }

    private func lastThumbnailWithCountButton(queue: UploadQueue, settings: AppSettings) -> some View {
        Button {
            Haptics.selection()
            showSessionQueueSheet = true
        } label: {
            ZStack(alignment: .topTrailing) {
                if let latest = queue.latestItem {
                    UploadThumbnailView(item: latest, cornerRadius: 14)
                        .frame(width: 54, height: 54)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(0.28), lineWidth: 1.5)
                        )
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AutoJerTheme.cameraTrack)
                        .frame(width: 54, height: 54)
                        .overlay(
                            Image(systemName: "photo.stack")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.65))
                        )
                }

                if queue.totalCount > 0 {
                    Text("\(queue.totalCount)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AutoJerTheme.ink)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AutoJerTheme.accent)
                        )
                        .offset(x: 6, y: -6)
                }
            }
            .frame(width: 56, height: 56)
        }
        .buttonStyle(ScalePressButtonStyle())
        .disabled(camera.isRecordingVideo)
        .opacity(camera.isRecordingVideo ? 0.35 : 1.0)
        .accessibilityLabel(settings.tr("Buka galeri sesi dan giliran muat naik", "Open session gallery and upload queue"))
    }

    // MARK: - Camera Permission Denied View
    private func permissionDeniedView(settings: AppSettings) -> some View {
        VStack(spacing: 18) {
            Spacer()

            ZStack {
                Circle()
                    .fill(AutoJerTheme.cameraTrack)
                    .frame(width: 76, height: 76)
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.accent)
            }

            Text(settings.tr("Akses Kamera Diperlukan", "Camera Access Required"))
                .font(AutoJerTheme.displayFont(size: 26))
                .tracking(-0.8)
                .foregroundStyle(.white)

            Text(settings.tr(
                "Benarkan akses kamera dalam Tetapan iOS supaya AutoJer boleh menangkap foto dan video terus ke Google Drive.",
                "Allow camera access in iOS Settings so AutoJer can capture photos and videos straight to Google Drive."
            ))
            .font(.system(size: 15))
            .foregroundStyle(Color.white.opacity(0.74))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text(settings.tr("Buka Tetapan", "Open Settings"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(AutoJerTheme.ink)
                    .padding(.horizontal, 26)
                    .frame(height: 52)
                    .background(
                        Capsule(style: .continuous)
                            .fill(AutoJerTheme.accent)
                    )
            }
            .buttonStyle(ScalePressButtonStyle())

            Button {
                appModel.switchCamera()
            } label: {
                Text(settings.tr("Tukar ke Kamera Sony", "Switch to Sony Camera"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .frame(minHeight: 44)
            }

            Spacer()
        }
    }
}

// MARK: - 3x3 Rule-of-Thirds Grid Overlay
private struct CompositionGrid3x3: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height

            Path { path in
                // Dua garis menegak
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))

                path.move(to: CGPoint(x: (w * 2) / 3, y: 0))
                path.addLine(to: CGPoint(x: (w * 2) / 3, y: h))

                // Dua garis melintang
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))

                path.move(to: CGPoint(x: 0, y: (h * 2) / 3))
                path.addLine(to: CGPoint(x: w, y: (h * 2) / 3))
            }
            .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
        }
    }
}
