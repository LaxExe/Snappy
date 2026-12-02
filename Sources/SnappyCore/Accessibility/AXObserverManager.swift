import ApplicationServices
import Foundation

/// Attaches a macOS `AXObserver` to the active application so Snappy invalidates
/// and refreshes hitboxes immediately on window switches, moves, resizes, and tab changes.
@MainActor
public final class AXObserverManager {
    private static let observedNotifications: [String] = [
        kAXFocusedWindowChangedNotification as String,
        kAXWindowMovedNotification as String,
        kAXWindowResizedNotification as String,
        kAXSelectedChildrenChangedNotification as String,
        kAXUIElementDestroyedNotification as String
    ]

    private var currentPID: pid_t?
    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private let onNotification: @Sendable (String) -> Void

    public init(onNotification: @escaping @Sendable (String) -> Void) {
        self.onNotification = onNotification
    }

    deinit {
        // Explicit detach should be called before deallocation; safe fallback here if main-isolated.
    }

    public func attach(to pid: pid_t) {
        if currentPID == pid, observer != nil {
            return
        }
        detach()

        var createdObserver: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let manager = Unmanaged<AXObserverManager>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            manager.onNotification(name)
        }

        let err = AXObserverCreate(pid, callback, &createdObserver)
        guard err == .success, let obs = createdObserver else {
            return
        }

        let element = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()

        for notif in Self.observedNotifications {
            _ = AXObserverAddNotification(obs, element, notif as CFString, refcon)
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(obs),
            .commonModes
        )

        self.observer = obs
        self.appElement = element
        self.currentPID = pid
    }

    public func detach() {
        if let obs = observer {
            if let element = appElement {
                for notif in Self.observedNotifications {
                    _ = AXObserverRemoveNotification(obs, element, notif as CFString)
                }
            }
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(obs),
                .commonModes
            )
        }
        observer = nil
        appElement = nil
        currentPID = nil
    }
}
