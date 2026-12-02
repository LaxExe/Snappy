import ApplicationServices
import Foundation
import os

/// Activates Chromium & Electron accessibility trees once per running process ID.
/// Prefers lightweight `AXManualAccessibility`, with `AXEnhancedUserInterface` fallback.
public final class AppBridgeEnabler: Sendable {
    public static let chromiumAndElectronBundleIDs: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.google.Chrome.beta",
        "company.thebrowser.Browser", // Arc
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "com.tinyspeck.slackmacgap",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.hnc.Discord",
        "com.linear",
        "notion.id",
        "md.obsidian"
    ]

    private let activatedPIDs = OSAllocatedUnfairLock<Set<pid_t>>(initialState: [])

    public init() {}

    /// Ensures enhanced accessibility is enabled for Chromium/Electron apps (once per PID).
    /// Returns `true` if attributes were set on this call.
    @discardableResult
    public func ensureEnabledIfNeeded(pid: pid_t, bundleID: String?) -> Bool {
        guard let bundleID, Self.chromiumAndElectronBundleIDs.contains(bundleID) else {
            return false
        }
        let alreadyDone = activatedPIDs.withLock { set -> Bool in
            if set.contains(pid) { return true }
            set.insert(pid)
            return false
        }
        if alreadyDone { return false }

        let appElement = AXUIElementCreateApplication(pid)
        // Prefer AXManualAccessibility first (lower overhead in Chromium/Electron).
        let manualResult = AXUIElementSetAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
        if manualResult != .success {
            _ = AXUIElementSetAttributeValue(
                appElement,
                "AXEnhancedUserInterface" as CFString,
                kCFBooleanTrue
            )
        }
        return true
    }

    /// Fallback called if a scan discovers an empty `AXWebArea` in an app we haven't upgraded yet.
    public func enableEnhancedFallback(pid: pid_t) {
        let appElement = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetAttributeValue(
            appElement,
            "AXManualAccessibility" as CFString,
            kCFBooleanTrue
        )
        _ = AXUIElementSetAttributeValue(
            appElement,
            "AXEnhancedUserInterface" as CFString,
            kCFBooleanTrue
        )
    }

    public func forget(pid: pid_t) {
        activatedPIDs.withLock { _ = $0.remove(pid) }
    }
}
