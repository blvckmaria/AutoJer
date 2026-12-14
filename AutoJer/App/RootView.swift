import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appModel: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch appModel.route {
            case .welcome:
                WelcomeView {
                    if reduceMotion {
                        appModel.completeWelcome()
                    } else {
                        withAnimation(AutoJerTheme.snappySpring) {
                            appModel.completeWelcome()
                        }
                    }
                }
                .transition(.opacity)

            case .chooseCamera:
                ChooseCameraView()
                    .transition(.opacity)

            case .sony:
                SonyShellView()
                    .transition(.opacity)

            case .deviceCamera:
                PhoneCameraView()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : AutoJerTheme.snappySpring, value: appModel.route)
    }
}
