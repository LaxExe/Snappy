import Carbon
import Foundation

public enum SuspensionReason: String, Sendable, Equatable {
    case disabled
    case dragging
    case scrolling
    case bypassModifier
    case excludedApp
    case secureInput
}

/// Evaluates whether magnetic snapping should temporarily suspend so precision tasks
/// (dragging, scrolling, typing passwords, creative apps, bypass key) are never disrupted.
public enum SuspensionRules {
    public static func evaluate(
        sample: PointerSample,
        config: SnapConfig,
        lastScrollTime: TimeInterval,
        frontmostBundleID: String?,
        secureInputActive: Bool? = nil
    ) -> SuspensionReason? {
        if !config.enabled {
            return .disabled
        }
        if sample.buttonsPressed {
            return .dragging
        }
        if sample.modifiers.matches(config.bypassModifier) {
            return .bypassModifier
        }
        if lastScrollTime > 0 && (sample.timestamp - lastScrollTime) < config.scrollSuspendDuration {
            return .scrolling
        }
        if let bundleID = frontmostBundleID, config.excludedBundleIDs.contains(bundleID) {
            return .excludedApp
        }
        let isSecure = secureInputActive ?? IsSecureEventInputEnabled()
        if isSecure {
            return .secureInput
        }
        return nil
    }
}
