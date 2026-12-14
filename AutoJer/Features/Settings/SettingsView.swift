import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.dismiss) private var dismiss

    var isPresentedInSheet: Bool = false
    var extraBottomInset: CGFloat = 24

    @State private var showRenameFolderAlert = false
    @State private var folderNameDraft = ""

    var body: some View {
        let settings = appModel.settings
        let auth = appModel.auth
        let isPad = DeviceLayout.isPad

        GeometryReader { geo in
            let useTwoColumns = geo.size.width >= 760

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    // Bar tajuk (+ butang tutup apabila dibuka sebagai lembaran dari kamera peranti)
                    HStack {
                        Text(settings.tr("Tetapan", "Settings"))
                            .autoJerTitle(
                                size: AutoJerTheme.screenTitleSize(isPad: isPad && !isPresentedInSheet),
                                tracking: -1.4
                            )

                        Spacer()

                        if isPresentedInSheet {
                            Button {
                                dismiss()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 13, weight: .bold))
                                    Text(settings.tr("Tutup", "Close"))
                                        .font(.system(size: 14.5, weight: .semibold))
                                }
                                .foregroundStyle(AutoJerTheme.ink)
                                .padding(.horizontal, 14)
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
                    }

                    if useTwoColumns {
                        // iPad >= 760 pt: Susun atur dua lajur
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 18) {
                                googleAccountSection(settings: settings, auth: auth)
                                driveFolderSection(settings: settings)
                                uploadAndNetworkSection(settings: settings)
                            }
                            .frame(maxWidth: .infinity)

                            VStack(spacing: 18) {
                                languageAndCameraSection(settings: settings)
                                sonyCameraSection(settings: settings)
                                knownLimitationsSection(settings: settings)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(spacing: 18) {
                            googleAccountSection(settings: settings, auth: auth)
                            languageAndCameraSection(settings: settings)
                            driveFolderSection(settings: settings)
                            uploadAndNetworkSection(settings: settings)
                            sonyCameraSection(settings: settings)
                            knownLimitationsSection(settings: settings)
                        }
                    }

                    footerSection(settings: settings)
                }
                .padding(.horizontal, (isPad && !isPresentedInSheet) ? 28 : 18)
                .padding(.top, 18)
                .padding(.bottom, extraBottomInset)
            }
            .background(AutoJerTheme.ground.ignoresSafeArea())
        }
        .preferredColorScheme(.light)
        .alert(
            settings.tr("Nama Folder Google Drive", "Google Drive Folder Name"),
            isPresented: $showRenameFolderAlert
        ) {
            TextField("AutoJer", text: $folderNameDraft)
            Button(settings.tr("Batal", "Cancel"), role: .cancel) {}
            Button(settings.tr("Simpan", "Save")) {
                let cleaned = folderNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                settings.driveRootFolder = cleaned.isEmpty ? "AutoJer" : cleaned
                Task {
                    await appModel.driveClient.clearFolderCache()
                }
            }
        } message: {
            Text(settings.tr(
                "Masukkan nama folder akar di dalam Google Drive anda.",
                "Enter the root folder name inside your Google Drive."
            ))
        }
    }

    // MARK: - 1. Akaun Google
    private func googleAccountSection(settings: AppSettings, auth: GoogleAuth) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader(settings.tr("AKAUN GOOGLE", "GOOGLE ACCOUNT"))

                if let email = auth.userEmail, auth.isSignedIn {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(AutoJerTheme.greenSoftBg)
                                .frame(width: 44, height: 44)
                            Image(systemName: "checkmark.icloud.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(AutoJerTheme.green)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(email)
                                .font(.system(size: 15.5, weight: .bold))
                                .foregroundStyle(AutoJerTheme.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Text(settings.tr("Akses drive.file aktif", "drive.file scope active"))
                                .font(.system(size: 13))
                                .foregroundStyle(AutoJerTheme.green)
                        }

                        Spacer()

                        Menu {
                            Button {
                                Task { await auth.switchAccount() }
                            } label: {
                                Label(
                                    settings.tr("Tukar akaun", "Switch account"),
                                    systemImage: "person.2"
                                )
                            }

                            Button(role: .destructive) {
                                Task { await auth.signOut() }
                            } label: {
                                Label(
                                    settings.tr("Log keluar", "Sign out"),
                                    systemImage: "rectangle.portrait.and.arrow.right"
                                )
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(settings.tr("Urus", "Manage"))
                                    .font(.system(size: 14, weight: .semibold))
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 11, weight: .bold))
                            }
                            .foregroundStyle(AutoJerTheme.ink)
                            .padding(.horizontal, 13)
                            .frame(minHeight: 44)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(AutoJerTheme.chip)
                            )
                        }
                    }
                } else {
                    Text(settings.tr(
                        "Belum log masuk. AutoJer hanya menggunakan skop minimum drive.file untuk fail yang dimuat naik oleh app ini.",
                        "Not signed in. AutoJer uses the minimum drive.file scope only for files uploaded by this app."
                    ))
                    .font(.system(size: 13.5))
                    .foregroundStyle(AutoJerTheme.text2)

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
                            Text(settings.tr("Log masuk Google", "Sign in to Google"))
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

                if let err = auth.authErrorMessage, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.red)
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AutoJerTheme.redSoftBg)
                        )
                }
            }
        }
    }

    // MARK: - 2. Bahasa & Kamera Peranti
    private func languageAndCameraSection(settings: AppSettings) -> some View {
        let deviceName = DeviceLayout.deviceDisplayName

        return AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(settings.tr("BAHASA & KAMERA", "LANGUAGE & CAMERA"))

                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.tr("Bahasa aplikasi", "App language"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AutoJerTheme.ink)

                    AutoJerSegmentedControl(
                        options: AppLanguage.allCases,
                        selection: Binding(
                            get: { settings.language },
                            set: { settings.language = $0 }
                        )
                    ) { $0.label }
                }

                Divider().overlay(AutoJerTheme.line)

                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.tr("Format foto peranti", "Device photo format"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AutoJerTheme.ink)

                    AutoJerSegmentedControl(
                        options: DevicePhotoFormat.allCases,
                        selection: Binding(
                            get: { settings.devicePhotoFormat },
                            set: { settings.devicePhotoFormat = $0 }
                        )
                    ) { $0.label }
                }

                Divider().overlay(AutoJerTheme.line)

                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.tr("Kamera diingat", "Remembered camera"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AutoJerTheme.ink)

                    AutoJerSegmentedControl(
                        options: [RememberedCamera.sony, RememberedCamera.device, RememberedCamera.none],
                        selection: Binding(
                            get: { settings.rememberedCamera },
                            set: { settings.rememberedCamera = $0 }
                        )
                    ) { choice in
                        choice.title(in: settings.language, deviceName: deviceName)
                    }
                }
            }
        }
    }

    // MARK: - 3. Folder Google Drive
    private func driveFolderSection(settings: AppSettings) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(settings.tr("FOLDER GOOGLE DRIVE", "GOOGLE DRIVE FOLDER"))

                Button {
                    folderNameDraft = settings.driveRootFolder
                    showRenameFolderAlert = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(settings.tr("Folder akar Drive", "Drive root folder"))
                                .font(.system(size: 15.5, weight: .medium))
                                .foregroundStyle(AutoJerTheme.ink)

                            Text(settings.driveRootFolder)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(AutoJerTheme.amberSoftText)
                        }

                        Spacer()

                        HStack(spacing: 4) {
                            Text(settings.tr("Tukar", "Rename"))
                                .font(.system(size: 13.5, weight: .semibold))
                            Image(systemName: "pencil")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundStyle(AutoJerTheme.ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(AutoJerTheme.chip)
                        )
                    }
                }
                .buttonStyle(.plain)

                Divider().overlay(AutoJerTheme.line)

                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.tr("Susunan subfolder", "Subfolder structure"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AutoJerTheme.ink)

                    AutoJerSegmentedControl(
                        options: DriveSubfolderMode.allCases,
                        selection: Binding(
                            get: { settings.subfolderMode },
                            set: { settings.subfolderMode = $0 }
                        )
                    ) { mode in
                        mode.title(in: settings.language)
                    }

                    Text("\(settings.tr("Contoh laluan", "Example path")): \(settings.subfolderMode.examplePath(root: settings.driveRootFolder))")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(AutoJerTheme.text2)
                }
            }
        }
    }

    // MARK: - 4. Muat Naik, Rangkaian & Storan Setempat
    private func uploadAndNetworkSection(settings: AppSettings) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(settings.tr("MUAT NAIK & STORAN", "UPLOAD & STORAGE"))

                AutoJerToggle(
                    title: settings.tr("Muat naik automatik", "Auto upload"),
                    subtitle: settings.tr(
                        "Muat naik fail baharu serta-merta sebaik disimpan setempat.",
                        "Upload new files immediately once saved locally."
                    ),
                    isOn: Binding(
                        get: { settings.autoUpload },
                        set: { settings.autoUpload = $0 }
                    )
                )

                Divider().overlay(AutoJerTheme.line)

                AutoJerToggle(
                    title: settings.tr("Guna data selular", "Use cellular data"),
                    subtitle: settings.tr(
                        "Benarkan muat naik melalui rangkaian 4G/5G apabila tiada Wi-Fi.",
                        "Allow uploading over 4G/5G cellular networks when Wi-Fi is unavailable."
                    ),
                    isOn: Binding(
                        get: { settings.useCellularData },
                        set: { settings.useCellularData = $0 }
                    )
                )

                Divider().overlay(AutoJerTheme.line)

                AutoJerToggle(
                    title: settings.tr("Simpan salinan pada peranti", "Keep copy on device"),
                    subtitle: settings.tr(
                        "Salinan dalam app Files (AutoJer/<tarikh>) dikekalkan walaupun selepas berjaya dimuat naik.",
                        "Local copies in the Files app (AutoJer/<date>) are kept after successful upload."
                    ),
                    isOn: Binding(
                        get: { settings.keepLocalCopy },
                        set: { settings.keepLocalCopy = $0 }
                    )
                )
            }
        }
    }

    // MARK: - 5. Tetapan Kamera Sony α6400
    private func sonyCameraSection(settings: AppSettings) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                sectionHeader(settings.tr("KAMERA SONY α6400", "SONY α6400 CAMERA"))

                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.tr("Jenis fail Sony", "Sony file types"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AutoJerTheme.ink)

                    AutoJerSegmentedControl(
                        options: SonyFileTypePreference.allCases,
                        selection: Binding(
                            get: { settings.sonyFileType },
                            set: { settings.sonyFileType = $0 }
                        )
                    ) { $0.label }
                }

                Divider().overlay(AutoJerTheme.line)

                AutoJerToggle(
                    title: settings.tr("Import video (MP4)", "Import video (MP4)"),
                    subtitle: settings.tr(
                        "Diimport dalam mod Mass Storage sahaja kerana PC Remote Sony tidak menghantar fail video.",
                        "Imported in Mass Storage mode only, as Sony PC Remote does not transmit video files."
                    ),
                    isOn: Binding(
                        get: { settings.importSonyVideo },
                        set: { settings.importSonyVideo = $0 }
                    )
                )
            }
        }
    }

    // MARK: - 6. Had Yang Diketahui (Jujur & Jelas)
    private func knownLimitationsSection(settings: AppSettings) -> some View {
        AutoJerCard(cornerRadius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(settings.tr("NOTA & HAD SEMASA", "NOTES & KNOWN LIMITATIONS"))

                limitationBullet(settings.tr(
                    "PC Remote melalui ImageCaptureCore iOS bergantung pada peranti; Mass Storage sentiasa tersedia sebagai sandaran.",
                    "PC Remote over iOS ImageCaptureCore is hardware-dependent; Mass Storage is always available as a fallback."
                ))
                limitationBullet(settings.tr(
                    "Pemindahan Wi-Fi Sony \"Send to Computer\" belum dibina.",
                    "Sony Wi-Fi \"Send to Computer\" is not yet implemented."
                ))
                limitationBullet(settings.tr(
                    "iOS hanya memberi masa latar singkat selepas app ditutup; buka semula AutoJer untuk menyambung baki ketul muat naik.",
                    "iOS grants limited background upload time when closed; reopen AutoJer to resume remaining upload chunks."
                ))
            }
        }
    }

    private func limitationBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(AutoJerTheme.accent)
                .frame(width: 6, height: 6)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(AutoJerTheme.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Kaki Halaman Tetapan
    private func footerSection(settings: AppSettings) -> some View {
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"

        return VStack(spacing: 14) {
            Button {
                Haptics.impact(.medium)
                if isPresentedInSheet {
                    dismiss()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 150_000_000)
                        appModel.switchCamera()
                    }
                } else {
                    appModel.switchCamera()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 15, weight: .semibold))
                    Text(settings.tr("Tukar kamera", "Switch camera"))
                        .font(.system(size: 15.5, weight: .semibold))
                }
                .foregroundStyle(AutoJerTheme.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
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

            Text("AutoJer v\(shortVersion) (\(buildNumber))")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(AutoJerTheme.text3)
                .padding(.top, 2)
        }
        .padding(.top, 4)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(AutoJerTheme.text3)
    }
}
