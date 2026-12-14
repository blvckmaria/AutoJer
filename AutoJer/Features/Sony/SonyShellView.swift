import SwiftUI

struct SonyShellView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let settings = appModel.settings
        let useSidebar = (horizontalSizeClass == .regular)

        Group {
            if useSidebar {
                HStack(spacing: 0) {
                    iPadSidebar(settings: settings)
                        .frame(width: 264)

                    Rectangle()
                        .fill(AutoJerTheme.line)
                        .frame(width: 1)
                        .ignoresSafeArea()

                    activeTabContent(hasBottomFloatingBar: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(AutoJerTheme.ground.ignoresSafeArea())
            } else {
                ZStack(alignment: .bottom) {
                    activeTabContent(hasBottomFloatingBar: appModel.sonyTab != .connect)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Bar tab kaca terapung disembunyikan pada skrin Sambung
                    if appModel.sonyTab != .connect {
                        GlassTabBar(
                            selectedTab: $appModel.sonyTab,
                            settings: settings
                        )
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .background(AutoJerTheme.ground.ignoresSafeArea())
            }
        }
        .preferredColorScheme(.light)
    }

    @ViewBuilder
    private func activeTabContent(hasBottomFloatingBar: Bool) -> some View {
        switch appModel.sonyTab {
        case .connect:
            SonyConnectView(hasSidebar: horizontalSizeClass == .regular)
        case .session:
            SessionView(extraBottomInset: hasBottomFloatingBar ? 92 : 24)
        case .settings:
            SettingsView(
                isPresentedInSheet: false,
                extraBottomInset: hasBottomFloatingBar ? 92 : 24
            )
        }
    }

    // MARK: - iPad 264 pt White Sidebar
    private func iPadSidebar(settings: AppSettings) -> some View {
        let queue = appModel.uploadQueue
        let sony = appModel.sonyManager
        let auth = appModel.auth

        return VStack(alignment: .leading, spacing: 18) {
            // Logo & jenama
            HStack(spacing: 12) {
                AutoJerLogoTile(size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AutoJer")
                        .font(AutoJerTheme.displayFont(size: 22))
                        .tracking(-0.9)
                        .foregroundStyle(AutoJerTheme.ink)
                    Text("Sony α6400")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.text3)
                }
            }
            .padding(.top, 12)
            .padding(.horizontal, 4)

            // Tiga item navigasi
            VStack(spacing: 6) {
                ForEach(SonyNavigationTab.allCases) { tab in
                    let isSelected = (appModel.sonyTab == tab)
                    Button {
                        guard appModel.sonyTab != tab else { return }
                        Haptics.selection()
                        withAnimation(AutoJerTheme.snappySpring) {
                            appModel.sonyTab = tab
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: tab.systemIcon)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isSelected ? AutoJerTheme.accent : AutoJerTheme.text2)
                                .frame(width: 22)

                            Text(tab.title(in: settings))
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.white : AutoJerTheme.ink)

                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(isSelected ? AutoJerTheme.ink : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            Spacer()

            // Kad status kamera
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(sony.state.isConnected ? AutoJerTheme.green : AutoJerTheme.accent)
                        .frame(width: 8, height: 8)
                    Text(settings.tr("KAMERA SONY", "SONY CAMERA"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AutoJerTheme.text3)
                }

                Text(sony.state.chipText(in: settings))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(AutoJerTheme.ink)
                    .lineLimit(2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AutoJerTheme.ground)
            )

            // Kad status Google Drive
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: auth.isSignedIn ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(auth.isSignedIn ? AutoJerTheme.green : AutoJerTheme.amberSoftText)
                    Text("GOOGLE DRIVE")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(AutoJerTheme.text3)
                }

                if let email = auth.userEmail {
                    Text(email)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text(settings.tr("Belum log masuk", "Not signed in"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AutoJerTheme.amberSoftText)
                }

                Text(settings.tr(
                    "\(queue.completedCount) / \(queue.totalCount) selesai",
                    "\(queue.completedCount) / \(queue.totalCount) uploaded"
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(AutoJerTheme.text2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AutoJerTheme.ground)
            )

            // Butang "Tukar kamera"
            Button {
                Haptics.impact(.light)
                appModel.switchCamera()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 14, weight: .semibold))
                    Text(settings.tr("Tukar kamera", "Switch camera"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(AutoJerTheme.ink)
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AutoJerTheme.chip)
                )
            }
            .buttonStyle(ScalePressButtonStyle())
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(AutoJerTheme.surface.ignoresSafeArea())
    }
}
