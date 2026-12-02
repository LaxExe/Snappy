import ApplicationServices
import CoreGraphics
import Foundation

/// Decides which Accessibility elements qualify as clickable hitboxes vs. traversable containers.
public enum AXRoleFilter {
    /// Interactive roles that directly receive clicks.
    public static let interactiveRoles: Set<String> = [
        kAXButtonRole as String,
        kAXRadioButtonRole as String,
        kAXCheckBoxRole as String,
        kAXPopUpButtonRole as String,
        kAXMenuButtonRole as String,
        kAXMenuItemRole as String,
        kAXMenuBarItemRole as String,
        "AXLink",
        "AXTab",
        kAXDisclosureTriangleRole as String,
        kAXIncrementorRole as String,
        kAXSliderRole as String
    ]

    /// Container roles worth traversing into when searching for interactive descendants.
    public static let containerRoles: Set<String> = [
        kAXWindowRole as String,
        kAXToolbarRole as String,
        kAXGroupRole as String,
        kAXSplitGroupRole as String,
        kAXScrollAreaRole as String,
        kAXTabGroupRole as String,
        "AXWebArea",
        kAXListRole as String,
        kAXOutlineRole as String,
        kAXTableRole as String,
        kAXRowRole as String,
        kAXCellRole as String,
        kAXSheetRole as String,
        kAXPopoverRole as String,
        "AXSegmentedControl",
        "AXLandmarkNavigation",
        "AXLandmarkMain",
        "AXLandmarkBanner",
        kAXMenuBarRole as String,
        kAXMenuRole as String
    ]

    /// Roles that should not be snapped to directly (e.g., giant editable text areas).
    public static let ignoredRoles: Set<String> = [
        kAXStaticTextRole as String,
        kAXImageRole as String,
        kAXTextAreaRole as String,
        kAXScrollBarRole as String,
        "AXValueIndicator",
        "AXSplitter"
    ]

    /// Validates whether a candidate element's role and geometry make sense as a magnetic hitbox.
    public static func isValidHitbox(
        role: String,
        subrole: String?,
        frame: CGRect,
        enabled: Bool
    ) -> Bool {
        guard enabled else { return false }
        guard !ignoredRoles.contains(role) else { return false }

        let isInteractive = interactiveRoles.contains(role)
            || subrole == "AXTabButton"
            || subrole == "AXCloseButton"
            || subrole == "AXMinimizeButton"
            || subrole == "AXZoomButton"
            || subrole == "AXFullScreenButton"

        guard isInteractive else { return false }

        // Reject degenerate or massive container-sized frames.
        guard frame.width >= 8.0, frame.height >= 8.0 else { return false }
        if frame.width > 460.0 && frame.height > 150.0 {
            return false
        }
        if frame.width > 900.0 || frame.height > 320.0 {
            return false
        }
        return true
    }

    public static func shouldRecurseInto(role: String) -> Bool {
        containerRoles.contains(role) || role == (kAXButtonRole as String)
    }

    /// Assigns a slight priority boost to classic toolbar controls (e.g. Back/Forward/Close).
    public static func priorityWeight(role: String, subrole: String?, title: String?, isToolbar: Bool) -> Double {
        if let title = title?.lowercased(), title == "back" || title == "forward" {
            return 1.2
        }
        if isToolbar {
            return 1.1
        }
        if subrole == "AXTabButton" || role == "AXTab" {
            return 1.05
        }
        return 1.0
    }
}
