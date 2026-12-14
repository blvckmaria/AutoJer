import SwiftUI
import UIKit

enum DeviceLayout {
    @MainActor
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    @MainActor
    static var deviceDisplayName: String {
        isPad ? "iPad" : "iPhone"
    }

    @MainActor
    static var welcomeScale: CGFloat {
        isPad ? 1.35 : 1.0
    }
}
