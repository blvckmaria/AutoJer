import SwiftUI

enum SonyNavigationTab: String, CaseIterable, Identifiable, Sendable {
    case session
    case connect
    case settings

    var id: String { rawValue }

    var systemIcon: String {
        switch self {
        case .session: return "bolt.horizontal.icloud.fill"
        case .connect: return "cable.connector"
        case .settings: return "slider.horizontal.3"
        }
    }

    @MainActor
    func title(in settings: AppSettings) -> String {
        switch self {
        case .session: return settings.tr("Sesi", "Session")
        case .connect: return settings.tr("Sambung", "Connect")
        case .settings: return settings.tr("Tetapan", "Settings")
        }
    }
}

struct GlassTabBar: View {
    @Binding var selectedTab: SonyNavigationTab
    @ObservedObject var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(SonyNavigationTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    guard selectedTab != tab else { return }
                    Haptics.selection()
                    if reduceMotion {
                        selectedTab = tab
                    } else {
                        withAnimation(AutoJerTheme.snappySpring) {
                            selectedTab = tab
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: tab.systemIcon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isSelected ? AutoJerTheme.accent : AutoJerTheme.text2)

                        Text(tab.title(in: settings))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : AutoJerTheme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .padding(.horizontal, isSelected ? 16 : 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? AutoJerTheme.ink : Color.clear)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title(in: settings))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 68)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.white.opacity(0.85), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.11), radius: 18, x: 0, y: 8)
    }
}
