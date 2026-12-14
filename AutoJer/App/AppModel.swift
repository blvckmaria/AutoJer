import SwiftUI
import Combine
import UIKit

enum AppFlowRoute: Equatable, Sendable {
    case welcome
    case chooseCamera
    case sony
    case deviceCamera
}

@MainActor
final class AppModel: ObservableObject {
    let fileStore: FileStore
    let settings: AppSettings
    let auth: GoogleAuth
    let driveClient: DriveClient
    let uploadQueue: UploadQueue
    let sonyManager: SonyCameraManager

    @Published var route: AppFlowRoute = .welcome {
        didSet {
            handleRouteTransition(from: oldValue, to: route)
        }
    }

    @Published var sonyTab: SonyNavigationTab = .connect
    @Published var hasStartedSonySession: Bool = false

    private var isDeviceRecordingVideo: Bool = false
    private var cancellables = Set<AnyCancellable>()

    init() {
        let store = FileStore.shared
        let appSettings = AppSettings()
        let googleAuth = GoogleAuth()
        let drive = DriveClient(auth: googleAuth)
        let queue = UploadQueue(
            fileStore: store,
            settings: appSettings,
            auth: googleAuth,
            driveClient: drive
        )
        let sony = SonyCameraManager(fileStore: store, settings: appSettings)
        sony.bindUploadQueue(queue)

        self.fileStore = store
        self.settings = appSettings
        self.auth = googleAuth
        self.driveClient = drive
        self.uploadQueue = queue
        self.sonyManager = sony

        setupBindings()
    }

    private func setupBindings() {
        // Majukan perubahan objek bersarang supaya semua View yang memerhati AppModel dikemas kini serta-merta
        settings.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        auth.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        uploadQueue.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        sonyManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        auth.onSignedIn = { [weak self] in
            guard let self else { return }
            Task {
                await self.driveClient.clearFolderCache()
            }
            self.uploadQueue.handleAuthStateChanged()
        }

        auth.onSignedOut = { [weak self] in
            guard let self else { return }
            Task {
                await self.driveClient.clearFolderCache()
            }
            self.uploadQueue.handleAuthStateChanged()
        }

        // Berkuat kuasa serta-merta apabila tetapan rangkaian / muat naik / Sony berubah
        settings.$autoUpload
            .dropFirst()
            .sink { [weak self] _ in
                self?.uploadQueue.handleNetworkOrSettingsChanged()
            }
            .store(in: &cancellables)

        settings.$useCellularData
            .dropFirst()
            .sink { [weak self] _ in
                self?.uploadQueue.handleNetworkOrSettingsChanged()
            }
            .store(in: &cancellables)

        settings.$sonyFileType
            .dropFirst()
            .sink { [weak self] _ in
                self?.sonyManager.rescanStorageIfConnected()
            }
            .store(in: &cancellables)

        settings.$importSonyVideo
            .dropFirst()
            .sink { [weak self] isOn in
                if isOn {
                    self?.sonyManager.rescanStorageIfConnected()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Navigation Actions
    func completeWelcome() {
        switch settings.rememberedCamera {
        case .sony:
            enterSonyFlow()
        case .device:
            enterDeviceCameraFlow()
        case .none:
            route = .chooseCamera
        }
    }

    func chooseCamera(_ choice: RememberedCamera, remember: Bool) {
        settings.rememberedCamera = remember ? choice : .none
        uploadQueue.updateSessionStartDate(Date())

        switch choice {
        case .sony:
            enterSonyFlow()
        case .device:
            enterDeviceCameraFlow()
        case .none:
            route = .chooseCamera
        }
    }

    func enterSonyFlow() {
        sonyTab = .connect
        hasStartedSonySession = false
        route = .sony
    }

    func startSonyLiveSession() {
        hasStartedSonySession = true
        sonyTab = .session
        sonyManager.startBrowsing()
        uploadQueue.scheduleIfNeeded()
    }

    func enterDeviceCameraFlow() {
        route = .deviceCamera
        uploadQueue.scheduleIfNeeded()
    }

    /// Melupakan pilihan kamera yang diingat dan kembali ke skrin Pilih Kamera.
    func switchCamera() {
        settings.rememberedCamera = .none
        isDeviceRecordingVideo = false
        route = .chooseCamera
    }

    func setDeviceVideoRecording(_ recording: Bool) {
        isDeviceRecordingVideo = recording
        refreshIdleTimer()
    }

    private func handleRouteTransition(from oldRoute: AppFlowRoute, to newRoute: AppFlowRoute) {
        if oldRoute == .sony && newRoute != .sony {
            sonyManager.stopBrowsing()
        }
        if newRoute == .sony {
            sonyManager.startBrowsing()
        }
        refreshIdleTimer()
    }

    private func refreshIdleTimer() {
        let keepAwake = (route == .sony) || isDeviceRecordingVideo
        if UIApplication.shared.isIdleTimerDisabled != keepAwake {
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }
}
