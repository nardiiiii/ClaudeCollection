import SwiftUI
import UIKit

extension Animation {
    /// None for whoever asked the system for less motion: what opens, turns or scrolls is simply there.
    @MainActor static func calm(_ animation: Animation) -> Animation? { UIAccessibility.isReduceMotionEnabled ? nil : animation }
}
