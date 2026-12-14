import SwiftUI
import AVFoundation
import UIKit

enum DeviceCaptureMode: String, CaseIterable, Identifiable, Sendable {
    case photo
    case video

    var id: String { rawValue }

    @MainActor
    func label(in settings: AppSettings) -> String {
        switch self {
        case .photo: return settings.tr("FOTO", "PHOTO")
        case .video: return "VIDEO"
        }
    }
}

/// Kotak pratonton UIKit yang memegang AVCaptureVideoPreviewLayer dengan isi penuh (.resizeAspectFill).
final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var videoPreviewLayer: AVCaptureVideoPreviewLayer {
        // Selamat kerana layerClass ditetapkan kepada AVCaptureVideoPreviewLayer
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct CameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession
    let onPreviewLayerReady: @MainActor (AVCaptureVideoPreviewLayer) -> Void

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        let layer = view.videoPreviewLayer
        Task { @MainActor in
            onPreviewLayerReady(layer)
        }
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }
}

// MARK: - Non-isolated AVFoundation Delegate Boxes (Xcode 16 Concurrency Safe)
private final class PhotoCaptureDelegateBox: NSObject, AVCapturePhotoCaptureDelegate {
    let format: DevicePhotoFormat
    let completion: @Sendable (Data?, DevicePhotoFormat, Error?) -> Void

    init(
        format: DevicePhotoFormat,
        completion: @escaping @Sendable (Data?, DevicePhotoFormat, Error?) -> Void
    ) {
        self.format = format
        self.completion = completion
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: (any Error)?
    ) {
        if let error {
            completion(nil, format, error)
            return
        }
        let data = photo.fileDataRepresentation()
        completion(data, format, nil)
    }
}

private final class MovieRecordingDelegateBox: NSObject, AVCaptureFileOutputRecordingDelegate {
    let completion: @Sendable (URL, Bool, Error?) -> Void

    init(completion: @escaping @Sendable (URL, Bool, Error?) -> Void) {
        self.completion = completion
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: (any Error)?
    ) {
        if let nsErr = error as NSError? {
            let finishedOK = (nsErr.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            completion(outputFileURL, finishedOK, nsErr)
        } else {
            completion(outputFileURL, true, nil)
        }
    }
}

// MARK: - MainActor PhoneCameraController
@MainActor
final class PhoneCameraController: ObservableObject {
    @Published private(set) var permissionDenied: Bool = false
    @Published private(set) var isSessionConfigured: Bool = false
    @Published private(set) var isSimulatorNoHardware: Bool = false
    @Published private(set) var captureMode: DeviceCaptureMode = .photo
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var isRecordingVideo: Bool = false
    @Published private(set) var recordingElapsedSeconds: Int = 0
    @Published private(set) var shutterFlashTrigger: Bool = false
    @Published var cameraErrorBanner: String?

    nonisolated let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.autojer.avcapture.session", qos: .userInitiated)
    private nonisolated(unsafe) var videoDeviceInput: AVCaptureDeviceInput?
    private nonisolated(unsafe) var audioDeviceInput: AVCaptureDeviceInput?
    private nonisolated let photoOutput = AVCapturePhotoOutput()
    private nonisolated(unsafe) var movieFileOutput: AVCaptureMovieFileOutput?

    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var previewAngleObservation: NSKeyValueObservation?
    private var activePhotoDelegates: [UUID: PhotoCaptureDelegateBox] = [:]
    private var activeMovieDelegate: MovieRecordingDelegateBox?
    private var recordingTimerTask: Task<Void, Never>?

    var onFileCaptured: (@MainActor (URL) -> Void)?
    var onRecordingStateChanged: (@MainActor (Bool) -> Void)?

    // MARK: - Setup & Permissions
    func start() async {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            permissionDenied = false
            await configureAndStartSessionIfNeeded()
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            permissionDenied = !granted
            if granted {
                await configureAndStartSessionIfNeeded()
            }
        case .denied, .restricted:
            permissionDenied = true
        @unknown default:
            permissionDenied = true
        }
    }

    func stop() {
        stopRecordingTimer()
        let captureSession = self.session
        sessionQueue.async {
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
    }

    func attachPreviewLayer(_ layer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = layer
        refreshRotationCoordinator()
    }

    private func configureAndStartSessionIfNeeded() async {
        if isSessionConfigured {
            let captureSession = self.session
            sessionQueue.async {
                if !captureSession.isRunning {
                    captureSession.startRunning()
                }
            }
            return
        }

        let result: (configured: Bool, activeDevice: AVCaptureDevice?) = await withCheckedContinuation { continuation in
            let captureSession = self.session
            let pOutput = self.photoOutput
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: (false, nil))
                    return
                }

                guard let backCamera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                        ?? AVCaptureDevice.default(for: .video) else {
                    continuation.resume(returning: (false, nil))
                    return
                }

                captureSession.beginConfiguration()
                if captureSession.canSetSessionPreset(.photo) {
                    captureSession.sessionPreset = .photo
                }

                do {
                    let input = try AVCaptureDeviceInput(device: backCamera)
                    if captureSession.canAddInput(input) {
                        captureSession.addInput(input)
                        self.videoDeviceInput = input
                    }
                } catch {
                    captureSession.commitConfiguration()
                    continuation.resume(returning: (false, nil))
                    return
                }

                if captureSession.canAddOutput(pOutput) {
                    captureSession.addOutput(pOutput)
                    pOutput.maxPhotoQualityPrioritization = .balanced
                }

                captureSession.commitConfiguration()
                captureSession.startRunning()
                continuation.resume(returning: (true, backCamera))
            }
        }

        if result.configured {
            isSessionConfigured = true
            isSimulatorNoHardware = false
            refreshRotationCoordinator(with: result.activeDevice)
        } else {
            #if targetEnvironment(simulator)
            isSimulatorNoHardware = true
            isSessionConfigured = true
            #else
            cameraErrorBanner = L.t(
                "Kamera peranti tidak dapat dimulakan.",
                "Could not initialize device camera."
            )
            #endif
        }
    }

    // MARK: - RotationCoordinator (iOS 17+)
    private func refreshRotationCoordinator(with explicitDevice: AVCaptureDevice? = nil) {
        guard let layer = previewLayer else { return }
        let device = explicitDevice ?? videoDeviceInput?.device
        guard let device else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        self.rotationCoordinator = coordinator

        applyPreviewRotation(coordinator.videoRotationAngleForHorizonLevelPreview)

        previewAngleObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.new]
        ) { [weak self] coord, _ in
            let newAngle = coord.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor [weak self] in
                self?.applyPreviewRotation(newAngle)
            }
        }
    }

    private func applyPreviewRotation(_ angle: CGFloat) {
        guard let connection = previewLayer?.connection,
              connection.isVideoRotationAngleSupported(angle) else {
            return
        }
        connection.videoRotationAngle = angle
    }

    // MARK: - Mode Switch (FOTO vs VIDEO)
    func setCaptureMode(_ newMode: DeviceCaptureMode) async {
        guard !isRecordingVideo, captureMode != newMode else { return }
        captureMode = newMode

        guard !isSimulatorNoHardware else { return }

        var micAuthorized = false
        if newMode == .video {
            let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
            if micStatus == .authorized {
                micAuthorized = true
            } else if micStatus == .notDetermined {
                micAuthorized = await AVCaptureDevice.requestAccess(for: .audio)
            }
        }

        let captureSession = self.session
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }

                captureSession.beginConfiguration()

                if newMode == .video {
                    if captureSession.canSetSessionPreset(.high) {
                        captureSession.sessionPreset = .high
                    }

                    if self.movieFileOutput == nil {
                        let movieOut = AVCaptureMovieFileOutput()
                        if captureSession.canAddOutput(movieOut) {
                            captureSession.addOutput(movieOut)
                            if let conn = movieOut.connection(with: .video),
                               movieOut.availableVideoCodecTypes.contains(.hevc) {
                                movieOut.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: conn)
                            }
                            self.movieFileOutput = movieOut
                        }
                    }

                    if micAuthorized && self.audioDeviceInput == nil,
                       let audioDevice = AVCaptureDevice.default(for: .audio),
                       let audioIn = try? AVCaptureDeviceInput(device: audioDevice),
                       captureSession.canAddInput(audioIn) {
                        captureSession.addInput(audioIn)
                        self.audioDeviceInput = audioIn
                    }
                } else {
                    if let movieOut = self.movieFileOutput {
                        captureSession.removeOutput(movieOut)
                        self.movieFileOutput = nil
                    }
                    if let audioIn = self.audioDeviceInput {
                        captureSession.removeInput(audioIn)
                        self.audioDeviceInput = nil
                    }
                    if captureSession.canSetSessionPreset(.photo) {
                        captureSession.sessionPreset = .photo
                    }
                }

                captureSession.commitConfiguration()
                continuation.resume()
            }
        }
    }

    // MARK: - Flip Front / Back Camera
    func flipCamera() async {
        guard !isRecordingVideo else { return }
        let targetPosition: AVCaptureDevice.Position = (cameraPosition == .back) ? .front : .back

        if isSimulatorNoHardware {
            cameraPosition = targetPosition
            return
        }

        let captureSession = self.session
        let switchedDevice: AVCaptureDevice? = await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                guard let newDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: targetPosition) else {
                    continuation.resume(returning: nil)
                    return
                }
                guard let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
                    continuation.resume(returning: nil)
                    return
                }

                captureSession.beginConfiguration()
                if let existingInput = self.videoDeviceInput {
                    captureSession.removeInput(existingInput)
                }

                if captureSession.canAddInput(newInput) {
                    captureSession.addInput(newInput)
                    self.videoDeviceInput = newInput
                } else if let existingInput = self.videoDeviceInput, captureSession.canAddInput(existingInput) {
                    captureSession.addInput(existingInput)
                    captureSession.commitConfiguration()
                    continuation.resume(returning: nil)
                    return
                }

                if let movieOut = self.movieFileOutput,
                   let conn = movieOut.connection(with: .video),
                   movieOut.availableVideoCodecTypes.contains(.hevc) {
                    movieOut.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: conn)
                }

                captureSession.commitConfiguration()
                continuation.resume(returning: newDevice)
            }
        }

        if let switchedDevice {
            cameraPosition = targetPosition
            refreshRotationCoordinator(with: switchedDevice)
        }
    }

    // MARK: - Trigger Shutter (Photo or Start/Stop Video)
    func triggerShutter(photoFormat: DevicePhotoFormat, fileStore: FileStore) {
        switch captureMode {
        case .photo:
            capturePhoto(format: photoFormat, fileStore: fileStore)
        case .video:
            toggleVideoRecording(fileStore: fileStore)
        }
    }

    private func capturePhoto(format: DevicePhotoFormat, fileStore: FileStore) {
        Haptics.impact(.medium)
        triggerShutterFlash()

        if isSimulatorNoHardware {
            captureSimulatedPhoto(format: format, fileStore: fileStore)
            return
        }

        let captureAngle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
        let requestID = UUID()

        let delegateBox = PhotoCaptureDelegateBox(format: format) { [weak self] data, actualFormat, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activePhotoDelegates[requestID] = nil

                if let error {
                    self.cameraErrorBanner = error.localizedDescription
                    return
                }
                guard let data, !data.isEmpty else {
                    self.cameraErrorBanner = L.t("Gagal membaca data foto.", "Failed to read captured photo data.")
                    return
                }

                do {
                    let destination = try fileStore.nextDevicePhotoDestination(format: actualFormat)
                    try data.write(to: destination, options: [.atomic])
                    self.onFileCaptured?(destination)
                } catch {
                    self.cameraErrorBanner = error.localizedDescription
                }
            }
        }

        activePhotoDelegates[requestID] = delegateBox
        let pOutput = self.photoOutput

        sessionQueue.async {
            if let connection = pOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(captureAngle) {
                connection.videoRotationAngle = captureAngle
            }

            let useHEIF = (format == .heif) && pOutput.availablePhotoCodecTypes.contains(.hevc)
            let actualFormat: DevicePhotoFormat = useHEIF ? .heif : .jpeg
            let photoSettings: AVCapturePhotoSettings
            if useHEIF {
                photoSettings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
            } else {
                photoSettings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            }

            if pOutput.maxPhotoQualityPrioritization == .speed {
                photoSettings.photoQualityPrioritization = .speed
            } else {
                photoSettings.photoQualityPrioritization = .balanced
            }

            // Kemas kini format sebenar jika HEVC tidak disokong oleh perkakasan
            if actualFormat != format {
                let fallbackDelegate = PhotoCaptureDelegateBox(format: actualFormat, completion: delegateBox.completion)
                Task { @MainActor [weak self] in
                    self?.activePhotoDelegates[requestID] = fallbackDelegate
                }
                pOutput.capturePhoto(with: photoSettings, delegate: fallbackDelegate)
            } else {
                pOutput.capturePhoto(with: photoSettings, delegate: delegateBox)
            }
        }
    }

    private func toggleVideoRecording(fileStore: FileStore) {
        if isSimulatorNoHardware {
            if isRecordingVideo {
                isRecordingVideo = false
                stopRecordingTimer()
                onRecordingStateChanged?(false)
            } else {
                Haptics.impact(.medium)
                isRecordingVideo = true
                startRecordingTimer()
                onRecordingStateChanged?(true)
            }
            return
        }

        if isRecordingVideo {
            Haptics.impact(.light)
            sessionQueue.async { [weak self] in
                self?.movieFileOutput?.stopRecording()
            }
            return
        }

        guard let destinationURL = try? fileStore.nextDeviceVideoDestination() else {
            cameraErrorBanner = L.t("Gagal menyediakan fail video.", "Failed to prepare video file.")
            return
        }

        let captureAngle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90

        let delegateBox = MovieRecordingDelegateBox { [weak self] url, finishedSuccessfully, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activeMovieDelegate = nil
                self.isRecordingVideo = false
                self.stopRecordingTimer()
                self.onRecordingStateChanged?(false)

                // Rakaman yang dihentikan oleh sistem tetap disimpan jika AVErrorRecordingSuccessfullyFinishedKey benar
                if finishedSuccessfully && FileManager.default.fileExists(atPath: url.path) {
                    self.onFileCaptured?(url)
                } else if let error {
                    self.cameraErrorBanner = error.localizedDescription
                }
            }
        }

        activeMovieDelegate = delegateBox
        Haptics.impact(.medium)
        isRecordingVideo = true
        startRecordingTimer()
        onRecordingStateChanged?(true)

        sessionQueue.async { [weak self] in
            guard let self, let movieOut = self.movieFileOutput else { return }
            if let connection = movieOut.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(captureAngle) {
                    connection.videoRotationAngle = captureAngle
                }
                if movieOut.availableVideoCodecTypes.contains(.hevc) {
                    movieOut.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.hevc], for: connection)
                }
            }
            movieOut.startRecording(to: destinationURL, recordingDelegate: delegateBox)
        }
    }

    private func triggerShutterFlash() {
        shutterFlashTrigger = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 110_000_000)
            shutterFlashTrigger = false
        }
    }

    private func startRecordingTimer() {
        recordingElapsedSeconds = 0
        recordingTimerTask?.cancel()
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self, self.isRecordingVideo else { break }
                self.recordingElapsedSeconds += 1
            }
        }
    }

    private func stopRecordingTimer() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        recordingElapsedSeconds = 0
    }

    var formattedRecordingTime: String {
        let mins = recordingElapsedSeconds / 60
        let secs = recordingElapsedSeconds % 60
        return String(format: "● %02d:%02d", mins, secs)
    }

    // MARK: - Simulator Synthetic Photo Helper (Simulator Only)
    private func captureSimulatedPhoto(format: DevicePhotoFormat, fileStore: FileStore) {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 1440))
        let img = renderer.image { ctx in
            UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 1440))

            UIColor(red: 1.0, green: 0.70, blue: 0.14, alpha: 1.0).setFill()
            ctx.fill(CGRect(x: 90, y: 580, width: 900, height: 12))

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 64),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            let label = "AutoJer Simulator\n\(Date().formatted(date: .abbreviated, time: .standard))"
            label.draw(in: CGRect(x: 80, y: 630, width: 920, height: 260), withAttributes: attrs)
        }

        guard let jpegData = img.jpegData(compressionQuality: 0.9),
              let dest = try? fileStore.nextDevicePhotoDestination(format: .jpeg) else {
            return
        }
        try? jpegData.write(to: dest, options: [.atomic])
        onFileCaptured?(dest)
    }
}
