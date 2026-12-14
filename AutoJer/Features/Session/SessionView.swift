import SwiftUI

struct SessionView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    var isPresentedInSheet: Bool = false
    var extraBottomInset: CGFloat = 24

    @State private var selectedFilter: SessionMediaFilter = .all
    @State private var inspectedItem: UploadItem?

    var body: some View {
        let settings = appModel.settings
        let queue = appModel.uploadQueue
        let auth = appModel.auth
        let isRegular = (horizontalSizeClass == .regular) && !isPresentedInSheet

        GeometryReader { geo in
            let availableWidth = geo.size.width
            let sideBySideQueuePanel = isRegular && (availableWidth >= 860)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Bar tajuk, tarikh & butang jeda/sambung muat naik
                    headerSection(settings: settings, queue: queue)

                    // Kad log masuk Google jika belum log masuk
                    if !auth.isSignedIn {
                        googleSignInPromptCard(settings: settings, auth: auth)
                    }

                    if isRegular {
                        // iPad Regular: 4 jubin statistik + grid adaptif (min 168 pt) + panel giliran 300 pt
                        iPadStatTiles(settings: settings, queue: queue)

                        if queue.failedCount > 0 {
                            redFailureBanner(settings: settings, queue: queue)
                        }

                        if sideBySideQueuePanel {
                            HStack(alignment: .top, spacing: 20) {
                                VStack(alignment: .leading, spacing: 16) {
                                    filterBar(settings: settings)
                                    adaptivePhotoGrid(settings: settings, queue: queue, isRegularGrid: true)
                                }
                                .frame(maxWidth: .infinity)

                                iPadQueueSidePanel(settings: settings, queue: queue)
                                    .frame(width: 300)
                            }
                        } else {
                            // Lebar < 860 pt (Split View / potret sempit): susun menegak
                            VStack(alignment: .leading, spacing: 18) {
                                iPadQueueSidePanel(settings: settings, queue: queue)
                                filterBar(settings: settings)
                                adaptivePhotoGrid(settings: settings, queue: queue, isRegularGrid: true)
                            }
                        }
                    } else {
                        // iPhone / Kompak
                        darkSummaryCard(settings: settings, queue: queue)

                        if queue.failedCount > 0 {
                            redFailureBanner(settings: settings, queue: queue)
                        }

                        if !queue.activeUploadingItems.isEmpty {
                            activeUploadsSection(settings: settings, activeItems: queue.activeUploadingItems)
                        }

                        filterBar(settings: settings)

                        adaptivePhotoGrid(settings: settings, queue: queue, isRegularGrid: false)
                    }
                }
                .padding(.horizontal, isRegular ? 28 : 18)
                .padding(.top, 16)
                .padding(.bottom, extraBottomInset)
            }
            .background(AutoJerTheme.ground.ignoresSafeArea())
        }
        .task {
            _ = await appModel.uploadQueue.syncDeletedFilesWithDrive()
        }
        .sheet(item: $inspectedItem) { item in
            UploadItemDetailSheet(
                item: liveItem(matching: item.id) ?? item,
                settings: settings,
                onRetry: {
                    appModel.uploadQueue.retryItem(item.id)
                    inspectedItem = nil
                },
                onRemoveFromListOnly: {
                    appModel.uploadQueue.removeItem(item.id, deleteLocalFile: false)
                    inspectedItem = nil
                },
                onDeleteWithLocalFile: {
                    appModel.uploadQueue.removeItem(item.id, deleteLocalFile: true)
                    inspectedItem = nil
                }
            )
            .presentationDetents([.medium, .large])
        }
    }

    private func liveItem(matching id: UUID) -> UploadItem? {
        appModel.uploadQueue.items.first(where: { $0.id == id })
    }

    // MARK: - Header
    private func headerSection(settings: AppSettings, queue: UploadQueue) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(settings.formattedDate().uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AutoJerTheme.text3)

                Text(settings.tr("Sesi langsung", "Live session"))
                    .autoJerTitle(
                        size: AutoJerTheme.screenTitleSize(isPad: DeviceLayout.isPad && !isPresentedInSheet),
                        tracking: -1.4
                    )
            }

            Spacer()

            // Butang jeda / sambung muat naik
            Button {
                Haptics.impact(.light)
                queue.togglePause()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: queue.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12.5, weight: .bold))
                    Text(queue.isPaused
                         ? settings.tr("Sambung", "Resume")
                         : settings.tr("Jeda", "Pause"))
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(AutoJerTheme.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(
                    Capsule(style: .continuous)
                        .fill(queue.isPaused ? AutoJerTheme.accent : AutoJerTheme.surface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(queue.isPaused ? AutoJerTheme.accent : AutoJerTheme.line, lineWidth: 1)
                )
            }
            .buttonStyle(ScalePressButtonStyle())

            // Menu urus senarai & selaras dengan Google Drive
            Menu {
                Button {
                    Haptics.selection()
                    Task {
                        let removed = await queue.syncDeletedFilesWithDrive()
                        if removed > 0 {
                            Haptics.notification(.success)
                        }
                    }
                } label: {
                    Label(
                        settings.tr("Selaras fail dipadam di Drive", "Sync files deleted on Drive"),
                        systemImage: "arrow.triangle.2.circlepath.icloud"
                    )
                }
                .disabled(!appModel.auth.isSignedIn || queue.isSyncingWithDrive)

                if queue.completedCount > 0 {
                    Button {
                        Haptics.impact(.light)
                        queue.clearCompletedItems(deleteLocalFiles: false)
                    } label: {
                        Label(
                            settings.tr("Buang yang dah siap dari senarai", "Clear uploaded from list"),
                            systemImage: "checkmark.circle.badge.xmark"
                        )
                    }
                }

                if !queue.items.isEmpty {
                    Divider()
                    Button(role: .destructive) {
                        Haptics.impact(.medium)
                        queue.clearAllItems(deleteLocalFiles: false)
                    } label: {
                        Label(
                            settings.tr("Kosongkan semua senarai", "Clear entire list"),
                            systemImage: "trash"
                        )
                    }
                }
            } label: {
                ZStack {
                    if queue.isSyncingWithDrive {
                        ProgressView()
                            .tint(AutoJerTheme.ink)
                    } else {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AutoJerTheme.ink)
                    }
                }
                .frame(width: 44, height: 44)
                .background(Circle().fill(AutoJerTheme.surface))
                .overlay(Circle().stroke(AutoJerTheme.line, lineWidth: 1))
            }
            .accessibilityLabel(settings.tr("Pilihan senarai sesi", "Session list options"))

            if isPresentedInSheet {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AutoJerTheme.ink)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(AutoJerTheme.surface))
                        .overlay(Circle().stroke(AutoJerTheme.line, lineWidth: 1))
                }
                .buttonStyle(ScalePressButtonStyle())
                .accessibilityLabel(settings.tr("Tutup", "Close"))
            }
        }
    }

    // MARK: - Google Sign-In Card
    private func googleSignInPromptCard(settings: AppSettings, auth: GoogleAuth) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AutoJerTheme.amberSoftBg)
                            .frame(width: 46, height: 46)
                        Image(systemName: "icloud.and.arrow.up.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(AutoJerTheme.amberSoftText)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(settings.tr("Sambung ke Google Drive", "Connect to Google Drive"))
                            .font(.system(size: 16.5, weight: .bold))
                            .foregroundStyle(AutoJerTheme.ink)

                        Text(settings.tr(
                            "Fail anda selamat disimpan setempat. Log masuk untuk mula memuat naik secara automatik.",
                            "Your files are safely saved locally. Sign in to start uploading automatically."
                        ))
                        .font(.system(size: 13.5))
                        .foregroundStyle(AutoJerTheme.text2)
                    }
                }

                if let err = auth.authErrorMessage, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AutoJerTheme.redSoftBg)
                        )
                }

                Button {
                    Haptics.impact(.medium)
                    Task { await auth.signIn() }
                } label: {
                    HStack {
                        if auth.isAuthenticating {
                            ProgressView()
                                .tint(.white)
                                .padding(.trailing, 4)
                        }
                        Text(settings.tr("Log masuk dengan Google", "Sign in with Google"))
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(AutoJerTheme.accent)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(
                        Capsule(style: .continuous)
                            .fill(AutoJerTheme.ink)
                    )
                }
                .buttonStyle(ScalePressButtonStyle())
                .disabled(auth.isAuthenticating)
            }
        }
    }

    // MARK: - Dark Summary Card (iPhone)
    private func darkSummaryCard(settings: AppSettings, queue: UploadQueue) -> some View {
        let cameraStatusText: String = {
            if appModel.route == .deviceCamera || isPresentedInSheet {
                return settings.tr("Kamera \(DeviceLayout.deviceDisplayName)", "\(DeviceLayout.deviceDisplayName) Camera")
            }
            return appModel.sonyManager.state.chipText(in: settings)
        }()

        return VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(appModel.sonyManager.state.isConnected || isPresentedInSheet ? AutoJerTheme.greenOnDark : AutoJerTheme.accent)
                        .frame(width: 8, height: 8)
                    Text(cameraStatusText)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.84))
                        .lineLimit(1)
                }

                Spacer()

                Text(speedLabel(queue: queue, settings: settings))
                    .font(.system(size: 12.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(AutoJerTheme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.10))
                    )
            }

            // Kiraan besar "121 / 126 di Google Drive"
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(queue.completedCount) / \(queue.totalCount)")
                    .font(AutoJerTheme.displayFont(size: 34))
                    .tracking(-1.3)
                    .monospacedDigit()
                    .foregroundStyle(Color.white)

                Text(settings.tr("di Google Drive", "on Google Drive"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.72))
            }

            // Bar berwarna (hijau siap, amber giliran, merah gagal)
            multiSegmentProgressBar(queue: queue, onDarkBackground: true)

            // Petunjuk
            HStack(spacing: 16) {
                legendDot(
                    color: AutoJerTheme.greenOnDark,
                    label: "\(settings.tr("Siap", "Done")) \(queue.completedCount)",
                    textColor: Color.white.opacity(0.82)
                )
                legendDot(
                    color: AutoJerTheme.accent,
                    label: "\(settings.tr("Giliran", "Queued")) \(queue.queuedCount)",
                    textColor: Color.white.opacity(0.82)
                )
                legendDot(
                    color: AutoJerTheme.redOnDark,
                    label: "\(settings.tr("Gagal", "Failed")) \(queue.failedCount)",
                    textColor: Color.white.opacity(0.82)
                )
                Spacer()
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(AutoJerTheme.ink)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 6)
    }

    // MARK: - iPad 4 Stat Tiles
    private func iPadStatTiles(settings: AppSettings, queue: UploadQueue) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]

        return LazyVGrid(columns: columns, spacing: 14) {
            statTile(
                title: settings.tr("Diterima", "Received"),
                value: "\(queue.totalCount)",
                accent: AutoJerTheme.ink,
                subtitle: settings.tr("Disimpan setempat", "Saved locally")
            )
            statTile(
                title: settings.tr("Dimuat naik", "Uploaded"),
                value: "\(queue.completedCount)",
                accent: AutoJerTheme.green,
                subtitle: settings.tr("Di Google Drive", "On Google Drive")
            )
            statTile(
                title: settings.tr("Giliran", "Queued"),
                value: "\(queue.queuedCount)",
                accent: AutoJerTheme.amberSoftText,
                subtitle: speedLabel(queue: queue, settings: settings)
            )
            statTile(
                title: settings.tr("Gagal", "Failed"),
                value: "\(queue.failedCount)",
                accent: queue.failedCount > 0 ? AutoJerTheme.red : AutoJerTheme.text3,
                subtitle: queue.failedCount > 0
                    ? settings.tr("Ketik untuk cuba semula", "Tap to retry")
                    : settings.tr("Tiada isu", "No issues")
            )
        }
    }

    private func statTile(title: String, value: String, accent: Color, subtitle: String) -> some View {
        AutoJerCard(cornerRadius: 22, padding: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title.uppercased())
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(AutoJerTheme.text3)
                    .lineLimit(1)

                Text(value)
                    .font(AutoJerTheme.displayFont(size: 32))
                    .tracking(-1.2)
                    .monospacedDigit()
                    .foregroundStyle(accent)

                Text(subtitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(AutoJerTheme.text2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - iPad 300 pt Queue Panel
    private func iPadQueueSidePanel(settings: AppSettings, queue: UploadQueue) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(settings.tr("GILIRAN GOOGLE DRIVE", "GOOGLE DRIVE QUEUE"))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AutoJerTheme.text3)

                    Spacer()

                    Text(speedLabel(queue: queue, settings: settings))
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(AutoJerTheme.amberSoftText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AutoJerTheme.amberSoftBg)
                        )
                }

                multiSegmentProgressBar(queue: queue, onDarkBackground: false)

                if queue.activeUploadingItems.isEmpty && queue.waitingItems.isEmpty && queue.failedItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: queue.totalCount > 0 ? "checkmark.seal.fill" : "tray")
                            .font(.system(size: 26))
                            .foregroundStyle(queue.totalCount > 0 ? AutoJerTheme.green : AutoJerTheme.text3)

                        Text(queue.totalCount > 0
                             ? settings.tr("Semua fail telah selamat di Google Drive.", "All files are safely on Google Drive.")
                             : settings.tr("Tiada fail dalam giliran lagi.", "No files in the queue yet."))
                            .font(.system(size: 13.5))
                            .foregroundStyle(AutoJerTheme.text2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                } else {
                    VStack(spacing: 10) {
                        ForEach(queue.activeUploadingItems) { active in
                            uploadingRow(item: active, settings: settings)
                        }

                        ForEach(queue.failedItems.prefix(4)) { failed in
                            Button {
                                inspectedItem = failed
                            } label: {
                                HStack(spacing: 10) {
                                    UploadThumbnailView(item: failed, cornerRadius: 10)
                                        .frame(width: 42, height: 42)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(failed.fileName)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(AutoJerTheme.ink)
                                            .lineLimit(1)
                                        Text(failed.errorMessage ?? settings.tr("Gagal", "Failed"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(AutoJerTheme.red)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Image(systemName: "arrow.clockwise.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(AutoJerTheme.red)
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(AutoJerTheme.redSoftBg)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(queue.waitingItems.prefix(5)) { waiting in
                            HStack(spacing: 10) {
                                UploadThumbnailView(item: waiting, cornerRadius: 10)
                                    .frame(width: 40, height: 40)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(waiting.fileName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AutoJerTheme.ink)
                                        .lineLimit(1)
                                    Text("\(waiting.formattedSize) · \(settings.tr("Menunggu", "Waiting"))")
                                        .font(.system(size: 12))
                                        .foregroundStyle(AutoJerTheme.text2)
                                }

                                Spacer()
                            }
                            .padding(.vertical, 2)
                        }

                        if queue.waitingItems.count > 5 {
                            Text(settings.tr(
                                "+\(queue.waitingItems.count - 5) lagi sedang menunggu",
                                "+\(queue.waitingItems.count - 5) more waiting"
                            ))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(AutoJerTheme.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Red Failure Card
    private func redFailureBanner(settings: AppSettings, queue: UploadQueue) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(AutoJerTheme.red)

            VStack(alignment: .leading, spacing: 3) {
                Text(settings.tr(
                    "\(queue.failedCount) fail gagal dimuat naik",
                    "\(queue.failedCount) file(s) failed to upload"
                ))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(AutoJerTheme.red)

                if let reason = queue.primaryFailureReason {
                    Text(reason)
                        .font(.system(size: 13.5))
                        .foregroundStyle(AutoJerTheme.ink.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Button {
                Haptics.impact(.medium)
                queue.retryAllFailed()
            } label: {
                Text(settings.tr("Cuba semula semua", "Retry all"))
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(
                        Capsule(style: .continuous)
                            .fill(AutoJerTheme.red)
                    )
            }
            .buttonStyle(ScalePressButtonStyle())
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AutoJerTheme.redSoftBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(AutoJerTheme.red.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - Current Active Uploading File(s) with Percentage Ring
    private func activeUploadsSection(settings: AppSettings, activeItems: [UploadItem]) -> some View {
        AutoJerCard(cornerRadius: 22, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text(settings.tr("SEDANG DIMUAT NAIK", "CURRENTLY UPLOADING"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(AutoJerTheme.text3)

                ForEach(activeItems) { item in
                    uploadingRow(item: item, settings: settings)
                }
            }
        }
    }

    private func uploadingRow(item: UploadItem, settings: AppSettings) -> some View {
        HStack(spacing: 12) {
            UploadThumbnailView(item: item, cornerRadius: 12)
                .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.ink)
                    .lineLimit(1)

                let sentStr = ByteCountFormatter.string(fromByteCount: item.uploadedBytes, countStyle: .file)
                Text("\(sentStr) / \(item.formattedSize)")
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(AutoJerTheme.text2)
            }

            Spacer()

            CircularProgressRing(progress: item.progress, size: 46)
        }
    }

    // MARK: - Filter Bar (Semua / JPEG / RAW / Video)
    private func filterBar(settings: AppSettings) -> some View {
        AutoJerSegmentedControl(
            options: SessionMediaFilter.allCases,
            selection: $selectedFilter
        ) { filter in
            filter.label(in: settings)
        }
    }

    // MARK: - Photo Grid (3 Columns on iPhone, Adaptive min 168 pt on iPad)
    private func adaptivePhotoGrid(settings: AppSettings, queue: UploadQueue, isRegularGrid: Bool) -> some View {
        let filtered = queue.items.filter { selectedFilter.matches($0) }
        let columns: [GridItem] = isRegularGrid
            ? [GridItem(.adaptive(minimum: 168), spacing: 12)]
            : [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ]

        return Group {
            if filtered.isEmpty {
                emptyGridState(settings: settings, hasAnyItems: !queue.items.isEmpty)
            } else {
                LazyVGrid(columns: columns, spacing: isRegularGrid ? 12 : 10) {
                    ForEach(filtered) { item in
                        let localURL = FileStore.shared.resolveFileURL(relativePath: item.relativePath)
                        let hasLocalFile = !item.localCopyDeleted && FileManager.default.fileExists(atPath: localURL.path)

                        PhotoGridCell(item: item, isRegularCard: isRegularGrid) {
                            Haptics.selection()
                            inspectedItem = item
                        }
                        .contextMenu {
                            if item.status == .failed {
                                Button {
                                    queue.retryItem(item.id)
                                } label: {
                                    Label(
                                        settings.tr("Cuba semula muat naik", "Retry upload"),
                                        systemImage: "arrow.clockwise"
                                    )
                                }
                            }

                            if hasLocalFile {
                                ShareLink(item: localURL) {
                                    Label(
                                        settings.tr("Simpan / Kongsi Fail", "Save / Share File"),
                                        systemImage: "square.and.arrow.up"
                                    )
                                }
                            }

                            Divider()

                            Button {
                                queue.removeItem(item.id, deleteLocalFile: false)
                            } label: {
                                Label(
                                    settings.tr("Buang dari senarai AutoJer", "Remove from AutoJer list"),
                                    systemImage: "minus.circle"
                                )
                            }

                            if hasLocalFile {
                                Button(role: .destructive) {
                                    queue.removeItem(item.id, deleteLocalFile: true)
                                } label: {
                                    Label(
                                        settings.tr("Padam dari senarai & peranti", "Delete from list & device"),
                                        systemImage: "trash"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func emptyGridState(settings: AppSettings, hasAnyItems: Bool) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 32) {
            VStack(spacing: 12) {
                Image(systemName: hasAnyItems ? "line.3.horizontal.decrease.circle" : "photo.on.rectangle.angled")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(AutoJerTheme.text3)

                Text(hasAnyItems
                     ? settings.tr("Tiada fail bagi penapis ini", "No files match this filter")
                     : settings.tr("Menunggu tangkapan pertama", "Waiting for first capture"))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(AutoJerTheme.ink)

                Text(hasAnyItems
                     ? settings.tr("Tukar penapis kepada Semua untuk melihat semua fail sesi.", "Switch the filter to All to view all session files.")
                     : settings.tr("Setiap foto dan video yang ditangkap akan muncul di sini serta-merta.", "Every photo and video captured will appear here immediately."))
                    .font(.system(size: 14))
                    .foregroundStyle(AutoJerTheme.text2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - Helpers
    private func multiSegmentProgressBar(queue: UploadQueue, onDarkBackground: Bool) -> some View {
        let total = max(queue.totalCount, 1)
        let doneRatio = CGFloat(queue.completedCount) / CGFloat(total)
        let queuedRatio = CGFloat(queue.queuedCount) / CGFloat(total)
        let failedRatio = CGFloat(queue.failedCount) / CGFloat(total)

        return GeometryReader { barGeo in
            let fullWidth = barGeo.size.width
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(onDarkBackground ? Color.white.opacity(0.14) : AutoJerTheme.track)

                if queue.totalCount > 0 {
                    HStack(spacing: 2) {
                        if queue.completedCount > 0 {
                            Rectangle()
                                .fill(onDarkBackground ? AutoJerTheme.greenOnDark : AutoJerTheme.green)
                                .frame(width: max(6, fullWidth * doneRatio))
                        }
                        if queue.queuedCount > 0 {
                            Rectangle()
                                .fill(AutoJerTheme.accent)
                                .frame(width: max(6, fullWidth * queuedRatio))
                        }
                        if queue.failedCount > 0 {
                            Rectangle()
                                .fill(onDarkBackground ? AutoJerTheme.redOnDark : AutoJerTheme.red)
                                .frame(width: max(6, fullWidth * failedRatio))
                        }
                    }
                    .clipShape(Capsule(style: .continuous))
                }
            }
        }
        .frame(height: 10)
    }

    private func legendDot(color: Color, label: String, textColor: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(textColor)
        }
    }

    private func speedLabel(queue: UploadQueue, settings: AppSettings) -> String {
        if queue.isPaused {
            return settings.tr("Dijeda", "Paused")
        }
        return String(format: "%.1f MB/s", queue.currentSpeedMBps)
    }
}

// MARK: - Grid Photo Cell with Type Badge & Status Badge
private struct PhotoGridCell: View {
    let item: UploadItem
    let isRegularCard: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: isRegularCard ? 8 : 0) {
                ZStack {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(
                            UploadThumbnailView(item: item, cornerRadius: isRegularCard ? 16 : 14)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: isRegularCard ? 16 : 14, style: .continuous))

                    // Lencana jenis (atas kiri) & lencana status (bawah kanan)
                    VStack {
                        HStack {
                            Text(item.badgeLabel)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.black.opacity(0.62))
                                )
                            Spacer()
                        }

                        Spacer()

                        HStack {
                            Spacer()
                            statusBadge
                        }
                    }
                    .padding(7)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: isRegularCard ? 16 : 14, style: .continuous)
                        .stroke(item.status == .failed ? AutoJerTheme.red : Color.clear, lineWidth: 2)
                )

                if isRegularCard {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.fileName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AutoJerTheme.ink)
                            .lineLimit(1)
                        Text(item.formattedSize)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AutoJerTheme.text2)
                    }
                    .padding(.horizontal, 2)
                }
            }
            .padding(isRegularCard ? 10 : 0)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(isRegularCard ? AutoJerTheme.surface : Color.clear)
            )
        }
        .buttonStyle(ScalePressButtonStyle())
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .completed:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(AutoJerTheme.green))

        case .uploading:
            Text("\(Int((item.progress * 100).rounded()))%")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AutoJerTheme.ink)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .background(Capsule(style: .continuous).fill(AutoJerTheme.accent))

        case .waiting:
            Image(systemName: "clock.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(AutoJerTheme.ink)
                .frame(width: 24, height: 24)
                .background(Circle().fill(AutoJerTheme.accent))

        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(AutoJerTheme.red))
        }
    }
}

// MARK: - Detail & Retry Sheet for Tapped Grid Item
private struct UploadItemDetailSheet: View {
    let item: UploadItem
    @ObservedObject var settings: AppSettings
    let onRetry: () -> Void
    let onRemoveFromListOnly: () -> Void
    let onDeleteWithLocalFile: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let localURL = FileStore.shared.resolveFileURL(relativePath: item.relativePath)
        let hasLocalFile = !item.localCopyDeleted && FileManager.default.fileExists(atPath: localURL.path)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 16) {
                        UploadThumbnailView(item: item, cornerRadius: 16)
                            .frame(width: 84, height: 84)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.fileName)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(AutoJerTheme.ink)

                            Text("\(item.badgeLabel) · \(item.formattedSize)")
                                .font(.system(size: 14))
                                .foregroundStyle(AutoJerTheme.text2)

                            StatusChip(
                                text: item.status.label(in: settings),
                                systemImage: statusIcon,
                                tone: statusTone
                            )
                        }
                    }

                    if item.status == .failed {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(settings.tr("SEBAB GAGAL", "FAILURE REASON"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(AutoJerTheme.red)

                            Text(item.errorMessage ?? settings.tr("Ralat tidak diketahui.", "Unknown error."))
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(AutoJerTheme.ink)

                            PrimaryPillButton(
                                title: settings.tr("Cuba semula muat naik", "Retry upload"),
                                systemArrow: "arrow.clockwise"
                            ) {
                                onRetry()
                            }
                            .padding(.top, 4)
                        }
                        .padding(18)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(AutoJerTheme.redSoftBg)
                        )
                    }

                    AutoJerCard(cornerRadius: 20, padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            detailRow(
                                label: settings.tr("Salinan setempat", "Local copy"),
                                value: hasLocalFile
                                    ? "Files → Di iPhone Saya → AutoJer"
                                    : settings.tr("Tiada pada peranti", "Not on device")
                            )
                            Divider().overlay(AutoJerTheme.line)
                            detailRow(
                                label: settings.tr("Laluan fail", "File path"),
                                value: item.relativePath
                            )
                            Divider().overlay(AutoJerTheme.line)
                            detailRow(
                                label: settings.tr("Kemajuan", "Progress"),
                                value: "\(Int((item.progress * 100).rounded()))%"
                            )
                        }
                    }

                    // Tindakan Simpan/Kongsi & Buang Item
                    VStack(spacing: 10) {
                        if hasLocalFile {
                            ShareLink(item: localURL) {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 15, weight: .semibold))
                                    Text(settings.tr("Simpan ke Photos / Files atau Kongsi", "Save to Photos / Files or Share"))
                                        .font(.system(size: 15, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(AutoJerTheme.ink)
                                )
                            }
                            .buttonStyle(ScalePressButtonStyle())
                        }

                        Button {
                            Haptics.impact(.light)
                            onRemoveFromListOnly()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "minus.circle")
                                    .font(.system(size: 15, weight: .semibold))
                                Text(settings.tr("Buang dari senarai AutoJer sahaja", "Remove from AutoJer list only"))
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(AutoJerTheme.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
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

                        if hasLocalFile {
                            Button {
                                Haptics.impact(.medium)
                                onDeleteWithLocalFile()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 15, weight: .semibold))
                                    Text(settings.tr("Padam dari senarai & peranti", "Delete from list & device"))
                                        .font(.system(size: 15, weight: .semibold))
                                }
                                .foregroundStyle(AutoJerTheme.red)
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(AutoJerTheme.redSoftBg)
                                )
                            }
                            .buttonStyle(ScalePressButtonStyle())
                        }
                    }
                }
                .padding(20)
            }
            .background(AutoJerTheme.ground.ignoresSafeArea())
            .navigationTitle(settings.tr("Butiran Fail", "File Details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(settings.tr("Tutup", "Close")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func detailRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(AutoJerTheme.text2)
            Spacer()
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AutoJerTheme.ink)
                .multilineTextAlignment(.trailing)
        }
    }

    private var statusIcon: String {
        switch item.status {
        case .completed: return "checkmark.circle.fill"
        case .uploading: return "arrow.up.circle.fill"
        case .waiting: return "clock.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var statusTone: StatusChip.Tone {
        switch item.status {
        case .completed: return .success
        case .uploading, .waiting: return .searching
        case .failed: return .error
        }
    }
}
