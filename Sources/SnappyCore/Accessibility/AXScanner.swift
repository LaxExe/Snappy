import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Background Accessibility scanner implementing:
/// - Tier 1: Budgeted, viewport-pruned BFS with batched `AXUIElementCopyMultipleAttributeValues`
/// - Tier 2: Cursor-local `AXUIElementCopyElementAtPosition` probe + sibling expansion
public final class AXScanner: @unchecked Sendable {
    public struct Budget: Sendable {
        public let maxNodes: Int
        public let maxDurationSeconds: TimeInterval
        public let maxDepth: Int

        public init(
            maxNodes: Int = 450,
            maxDurationSeconds: TimeInterval = 0.022,
            maxDepth: Int = 14
        ) {
            self.maxNodes = maxNodes
            self.maxDurationSeconds = maxDurationSeconds
            self.maxDepth = maxDepth
        }
    }

    private let batchedAttributes: CFArray = [
        kAXRoleAttribute as CFString,
        kAXSubroleAttribute as CFString,
        kAXTitleAttribute as CFString,
        kAXDescriptionAttribute as CFString,
        kAXPositionAttribute as CFString,
        kAXSizeAttribute as CFString,
        kAXEnabledAttribute as CFString,
        kAXChildrenAttribute as CFString
    ] as CFArray

    private let budget: Budget
    private let bridgeEnabler: AppBridgeEnabler

    public init(budget: Budget = Budget(), bridgeEnabler: AppBridgeEnabler = AppBridgeEnabler()) {
        self.budget = budget
        self.bridgeEnabler = bridgeEnabler
    }

    /// Scans the focused window of the specified application on the caller's background queue.
    public func scanFocusedWindow(
        pid: pid_t,
        bundleID: String?,
        appName: String?,
        scope: ScanScope
    ) -> HitboxSnapshot {
        let start = CFAbsoluteTimeGetCurrent()

        if scope == .safariToolbarPrototype && bundleID != "com.apple.Safari" {
            return HitboxSnapshot(
                hitboxes: [],
                appPID: pid,
                appBundleID: bundleID,
                appName: appName,
                windowFrame: nil,
                scanDurationMs: (CFAbsoluteTimeGetCurrent() - start) * 1000.0,
                timestamp: start
            )
        }

        bridgeEnabler.ensureEnabledIfNeeded(pid: pid, bundleID: bundleID)

        let appElement = AXUIElementCreateApplication(pid)
        guard let focusedWindow = copyElementAttribute(appElement, kAXFocusedWindowAttribute as CFString) else {
            return HitboxSnapshot(
                hitboxes: [],
                appPID: pid,
                appBundleID: bundleID,
                appName: appName,
                windowFrame: nil,
                scanDurationMs: (CFAbsoluteTimeGetCurrent() - start) * 1000.0,
                timestamp: start
            )
        }

        let windowFrame = copyFrame(of: focusedWindow) ?? .zero
        guard !windowFrame.isEmpty else {
            return HitboxSnapshot(
                hitboxes: [],
                appPID: pid,
                appBundleID: bundleID,
                appName: appName,
                windowFrame: nil,
                scanDurationMs: (CFAbsoluteTimeGetCurrent() - start) * 1000.0,
                timestamp: start
            )
        }

        var hitboxes: [Hitbox] = []
        hitboxes.reserveCapacity(128)

        if scope == .safariToolbarPrototype {
            scanToolbarOnly(
                window: focusedWindow,
                windowFrame: windowFrame,
                into: &hitboxes
            )
        } else {
            scanWindowBFS(
                window: focusedWindow,
                windowFrame: windowFrame,
                pid: pid,
                startTime: start,
                into: &hitboxes
            )
        }

        let deduplicated = deduplicateHitboxes(hitboxes)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        return HitboxSnapshot(
            hitboxes: deduplicated,
            appPID: pid,
            appBundleID: bundleID,
            appName: appName,
            windowFrame: windowFrame,
            scanDurationMs: elapsedMs,
            timestamp: CFAbsoluteTimeGetCurrent()
        )
    }

    /// Tier 2: Cursor-local probe using `AXUIElementCopyElementAtPosition` + sibling expansion.
    /// Useful when a deep web page exceeded Tier 1's node budget.
    public func probeNearCursor(
        pid: pid_t,
        point: CGPoint,
        clipRect: CGRect?
    ) -> [Hitbox] {
        let appElement = AXUIElementCreateApplication(pid)
        let offsets: [CGPoint] = [
            point,
            CGPoint(x: point.x - 24, y: point.y),
            CGPoint(x: point.x + 24, y: point.y),
            CGPoint(x: point.x, y: point.y - 24),
            CGPoint(x: point.x, y: point.y + 24)
        ]

        var found: [Hitbox] = []
        var visitedParents = Set<UInt>()

        for probePt in offsets {
            var hitElement: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(
                appElement,
                Float(probePt.x),
                Float(probePt.y),
                &hitElement
            )
            guard err == .success, let element = hitElement else { continue }

            // Walk up at most 2 parents to find an interactive ancestor (e.g., AXStaticText inside AXLink).
            var current: AXUIElement? = element
            for _ in 0..<3 {
                guard let candidate = current else { break }
                if let attrs = readBatchedAttributes(candidate) {
                    if let frame = attrs.frame,
                       AXRoleFilter.isValidHitbox(
                           role: attrs.role,
                           subrole: attrs.subrole,
                           frame: frame,
                           enabled: attrs.enabled
                       ) {
                        if clipRect == nil || clipRect!.intersects(frame) {
                            found.append(makeHitbox(attrs: attrs, frame: frame, isToolbar: false))
                        }
                        // Also grab immediate siblings (e.g. nearby toolbar buttons or nav links).
                        if let parent = copyElementAttribute(candidate, kAXParentAttribute as CFString) {
                            let parentKey = CFHash(parent)
                            if visitedParents.insert(parentKey).inserted,
                               let siblings = copyChildren(of: parent),
                               siblings.count <= 24 {
                                for sibling in siblings {
                                    if let sibAttrs = readBatchedAttributes(sibling),
                                       let sibFrame = sibAttrs.frame,
                                       AXRoleFilter.isValidHitbox(
                                           role: sibAttrs.role,
                                           subrole: sibAttrs.subrole,
                                           frame: sibFrame,
                                           enabled: sibAttrs.enabled
                                       ),
                                       clipRect == nil || clipRect!.intersects(sibFrame) {
                                        found.append(makeHitbox(attrs: sibAttrs, frame: sibFrame, isToolbar: false))
                                    }
                                }
                            }
                        }
                        break
                    }
                }
                current = copyElementAttribute(candidate, kAXParentAttribute as CFString)
            }
        }

        return deduplicateHitboxes(found)
    }

    // MARK: - Tier 1 Scanners

    /// Milestone 1 focused scanner: captures Safari's toolbar buttons (Back, Forward, Reload, Tabs)
    /// and window traffic-light controls with sub-3ms latency.
    private func scanToolbarOnly(
        window: AXUIElement,
        windowFrame: CGRect,
        into hitboxes: inout [Hitbox]
    ) {
        let topChildren = copyChildren(of: window) ?? []
        var queue: [(AXUIElement, Bool, Int)] = []

        for child in topChildren {
            guard let attrs = readBatchedAttributes(child) else { continue }
            if attrs.role == (kAXToolbarRole as String) || attrs.role == (kAXTabGroupRole as String) {
                queue.append((child, true, 0))
            } else if let frame = attrs.frame,
                      AXRoleFilter.isValidHitbox(
                          role: attrs.role,
                          subrole: attrs.subrole,
                          frame: frame,
                          enabled: attrs.enabled
                      ),
                      windowFrame.intersects(frame) {
                hitboxes.append(makeHitbox(attrs: attrs, frame: frame, isToolbar: true))
            }
        }

        var idx = 0
        while idx < queue.count && idx < 180 {
            let (node, isToolbar, depth) = queue[idx]
            idx += 1
            guard depth <= 6, let attrs = readBatchedAttributes(node) else { continue }

            if let frame = attrs.frame,
               AXRoleFilter.isValidHitbox(
                   role: attrs.role,
                   subrole: attrs.subrole,
                   frame: frame,
                   enabled: attrs.enabled
               ),
               windowFrame.intersects(frame) {
                hitboxes.append(makeHitbox(attrs: attrs, frame: frame, isToolbar: isToolbar))
                continue
            }

            if let children = attrs.children {
                for child in children {
                    queue.append((child, isToolbar, depth + 1))
                }
            }
        }
    }

    /// General viewport-pruned BFS scan for any macOS / Chromium / Electron window.
    private func scanWindowBFS(
        window: AXUIElement,
        windowFrame: CGRect,
        pid: pid_t,
        startTime: CFAbsoluteTime,
        into hitboxes: inout [Hitbox]
    ) {
        struct QueueItem {
            let element: AXUIElement
            let clipRect: CGRect
            let depth: Int
            let inToolbar: Bool
        }

        var queue: [QueueItem] = [
            QueueItem(element: window, clipRect: windowFrame, depth: 0, inToolbar: false)
        ]
        queue.reserveCapacity(budget.maxNodes)

        var head = 0
        var visitedCount = 0
        var sawEmptyWebArea = false

        while head < queue.count && visitedCount < budget.maxNodes {
            if visitedCount % 25 == 0 {
                if (CFAbsoluteTimeGetCurrent() - startTime) >= budget.maxDurationSeconds {
                    break
                }
            }

            let item = queue[head]
            head += 1
            visitedCount += 1

            guard item.depth <= budget.maxDepth else { continue }
            guard let attrs = readBatchedAttributes(item.element) else { continue }

            let role = attrs.role
            let isToolbar = item.inToolbar || role == (kAXToolbarRole as String)

            // Viewport pruning: skip containers completely outside visible clip rect.
            var childClip = item.clipRect
            if let frame = attrs.frame, !frame.isEmpty {
                if !item.clipRect.intersects(frame) {
                    continue
                }
                if role == (kAXScrollAreaRole as String) || role == "AXWebArea" {
                    childClip = item.clipRect.intersection(frame)
                }

                if AXRoleFilter.isValidHitbox(
                    role: role,
                    subrole: attrs.subrole,
                    frame: frame,
                    enabled: attrs.enabled
                ) {
                    hitboxes.append(makeHitbox(attrs: attrs, frame: frame, isToolbar: isToolbar))
                    // Interactive leaves (buttons, links, tabs) don't need child traversal.
                    continue
                }
            }

            if role == "AXWebArea" && (attrs.children?.isEmpty ?? true) {
                sawEmptyWebArea = true
            }

            if AXRoleFilter.shouldRecurseInto(role: role), let children = attrs.children {
                // Prioritize toolbar children first in BFS by visiting them cleanly at shallow depth.
                for child in children {
                    if queue.count >= budget.maxNodes * 2 { break }
                    queue.append(
                        QueueItem(
                            element: child,
                            clipRect: childClip,
                            depth: item.depth + 1,
                            inToolbar: isToolbar
                        )
                    )
                }
            }
        }

        if sawEmptyWebArea {
            bridgeEnabler.enableEnhancedFallback(pid: pid)
        }
    }

    // MARK: - Batched AX Helpers

    private struct BatchedAttrs {
        let role: String
        let subrole: String?
        let title: String?
        let frame: CGRect?
        let enabled: Bool
        let children: [AXUIElement]?
    }

    private func readBatchedAttributes(_ element: AXUIElement) -> BatchedAttrs? {
        var valuesRef: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(
            element,
            batchedAttributes,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &valuesRef
        )
        guard err == .success, let rawArray = valuesRef as? [Any], rawArray.count == 8 else {
            return nil
        }

        guard let role = rawArray[0] as? String else { return nil }
        let subrole = rawArray[1] as? String
        let titleRaw = (rawArray[2] as? String)
        let descRaw = (rawArray[3] as? String)
        let title = (titleRaw?.isEmpty == false) ? titleRaw : descRaw

        var frame: CGRect?
        if let posVal = asAXValue(rawArray[4]), let sizeVal = asAXValue(rawArray[5]) {
            var pos = CGPoint.zero
            var size = CGSize.zero
            if AXValueGetValue(posVal, .cgPoint, &pos),
               AXValueGetValue(sizeVal, .cgSize, &size) {
                frame = CGRect(origin: pos, size: size)
            }
        }

        let enabled: Bool
        if let num = rawArray[6] as? NSNumber {
            enabled = num.boolValue
        } else {
            enabled = true
        }

        let children = rawArray[7] as? [AXUIElement]

        return BatchedAttrs(
            role: role,
            subrole: subrole,
            title: title,
            frame: frame,
            enabled: enabled,
            children: children
        )
    }

    private func asAXValue(_ value: Any) -> AXValue? {
        let cfObj = value as CFTypeRef
        guard CFGetTypeID(cfObj) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(cfObj as AnyObject, to: AXValue.self)
    }

    private func copyElementAttribute(_ element: AXUIElement, _ attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard err == .success, let cfVal = value, CFGetTypeID(cfVal) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(cfVal as AnyObject, to: AXUIElement.self)
    }

    private func copyChildren(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        guard err == .success else { return nil }
        return value as? [AXUIElement]
    }

    private func copyFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posAny = posRef, let sizeAny = sizeRef,
              let posVal = asAXValue(posAny), let sizeVal = asAXValue(sizeAny) else {
            return nil
        }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &pos),
              AXValueGetValue(sizeVal, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: pos, size: size)
    }

    private func makeHitbox(attrs: BatchedAttrs, frame: CGRect, isToolbar: Bool) -> Hitbox {
        Hitbox(
            frame: frame,
            role: attrs.role,
            subrole: attrs.subrole,
            title: attrs.title,
            priorityWeight: AXRoleFilter.priorityWeight(
                role: attrs.role,
                subrole: attrs.subrole,
                title: attrs.title,
                isToolbar: isToolbar
            ),
            isToolbarItem: isToolbar
        )
    }

    private func deduplicateHitboxes(_ input: [Hitbox]) -> [Hitbox] {
        var seen = Set<UInt64>()
        seen.reserveCapacity(input.count)
        var result: [Hitbox] = []
        result.reserveCapacity(input.count)
        for box in input {
            if seen.insert(box.id).inserted {
                result.append(box)
            }
        }
        return result
    }
}
