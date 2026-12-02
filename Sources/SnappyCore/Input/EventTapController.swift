import CoreGraphics
import Foundation
import os

public struct TelemetryFrame: Sendable, Equatable {
    public let phase: SnapPhase
    public let suspensionReason: SuspensionReason?
    public let activeHitbox: Hitbox?
    public let virtualPosition: CGPoint
    public let displayedPosition: CGPoint
    public let speed: Double
    public let callbackLatencyMicroseconds: Double
    public let timestamp: TimeInterval

    public init(
        phase: SnapPhase,
        suspensionReason: SuspensionReason?,
        activeHitbox: Hitbox?,
        virtualPosition: CGPoint,
        displayedPosition: CGPoint,
        speed: Double,
        callbackLatencyMicroseconds: Double,
        timestamp: TimeInterval
    ) {
        self.phase = phase
        self.suspensionReason = suspensionReason
        self.activeHitbox = activeHitbox
        self.virtualPosition = virtualPosition
        self.displayedPosition = displayedPosition
        self.speed = speed
        self.callbackLatencyMicroseconds = callbackLatencyMicroseconds
        self.timestamp = timestamp
    }
}

/// Manages a high-priority `CGEventTap` on a dedicated background run-loop thread.
/// Reads immutable `HitboxSnapshot` and `SnapConfig` via low-contention locks and
/// drives `SnapStateMachine` + `CGWarpMouseCursorPosition` with zero AX calls on the hot path.
public final class EventTapController: @unchecked Sendable {
    private let snapshotBox: AtomicSnapshot<HitboxSnapshot>
    private let configBox: AtomicSnapshot<SnapConfig>
    private let frontmostBundleIDBox: AtomicSnapshot<String?>
    private let displayBoundsBox: AtomicSnapshot<[CGRect]>

    private let onTelemetry: @Sendable (TelemetryFrame) -> Void
    private let onScrollDetected: @Sendable () -> Void
    private let onPointerDwellCandidate: @Sendable (CGPoint) -> Void

    private let lifecycleLock = NSLock()
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?
    private var eventTap: CFMachPort?
    private var isRunning = false

    // Hot-path state (accessed strictly on the event-tap thread)
    private var stateMachine = SnapStateMachine()
    private var buttonsDownMask: UInt8 = 0
    private var lastScrollTime: TimeInterval = 0
    private var expectedCursorPosition: CGPoint?
    private var expectedCursorTime: TimeInterval = 0
    private var lastWarpPosition: CGPoint?
    private var lastWarpTime: TimeInterval = 0
    private var lastTelemetryEmitTime: TimeInterval = 0
    private var lastScrollCallbackTime: TimeInterval = 0
    private var lastDwellProbeTime: TimeInterval = 0
    private var lastDwellProbePosition: CGPoint = .zero
    private var lastActiveMoveTime: TimeInterval = 0

    public init(
        snapshotBox: AtomicSnapshot<HitboxSnapshot>,
        configBox: AtomicSnapshot<SnapConfig>,
        frontmostBundleIDBox: AtomicSnapshot<String?>,
        onTelemetry: @escaping @Sendable (TelemetryFrame) -> Void,
        onScrollDetected: @escaping @Sendable () -> Void,
        onPointerDwellCandidate: @escaping @Sendable (CGPoint) -> Void
    ) {
        self.snapshotBox = snapshotBox
        self.configBox = configBox
        self.frontmostBundleIDBox = frontmostBundleIDBox
        self.displayBoundsBox = AtomicSnapshot(ScreenGeometry.allDisplayBoundsQuartz())
        self.onTelemetry = onTelemetry
        self.onScrollDetected = onScrollDetected
        self.onPointerDwellCandidate = onPointerDwellCandidate
    }

    public func refreshDisplayBounds() {
        displayBoundsBox.write(ScreenGeometry.allDisplayBoundsQuartz())
    }

    public var secondsSinceLastPointerMove: TimeInterval {
        let now = CFAbsoluteTimeGetCurrent()
        let last = lastActiveMoveTime
        return last > 0 ? max(0, now - last) : .infinity
    }

    /// Starts the background event tap thread. Returns `true` if the tap was created and enabled.
    @discardableResult
    public func start() -> Bool {
        lifecycleLock.lock()
        if isRunning {
            lifecycleLock.unlock()
            return true
        }
        lifecycleLock.unlock()

        let readySemaphore = DispatchSemaphore(value: 0)
        let startedBox = OSAllocatedUnfairLock(initialState: false)

        let thread = Thread { [weak self] in
            guard let self else {
                readySemaphore.signal()
                return
            }
            let ok = self.runEventTapLoop(readySemaphore: readySemaphore, startedBox: startedBox)
            if !ok {
                startedBox.withLock { $0 = false }
            }
        }
        thread.name = "com.snappy.eventtap"
        thread.qualityOfService = .userInteractive

        lifecycleLock.lock()
        self.tapThread = thread
        lifecycleLock.unlock()

        thread.start()
        readySemaphore.wait()
        return startedBox.withLock { $0 }
    }

    public func stop() {
        lifecycleLock.lock()
        let tap = eventTap
        let rl = tapRunLoop
        isRunning = false
        eventTap = nil
        tapRunLoop = nil
        tapThread = nil
        lifecycleLock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let rl {
            CFRunLoopStop(rl)
        }
    }

    // MARK: - Dedicated RunLoop

    private func runEventTapLoop(
        readySemaphore: DispatchSemaphore,
        startedBox: OSAllocatedUnfairLock<Bool>
    ) -> Bool {
        let eventsMask: CGEventMask =
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.rightMouseUp.rawValue) |
            (1 << CGEventType.rightMouseDragged.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.otherMouseUp.rawValue) |
            (1 << CGEventType.otherMouseDragged.rawValue) |
            (1 << CGEventType.scrollWheel.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<EventTapController>.fromOpaque(userInfo).takeUnretainedValue()
            return controller.handleEvent(type: type, event: event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventsMask,
            callback: callback,
            userInfo: refcon
        ) else {
            startedBox.withLock { $0 = false }
            readySemaphore.signal()
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let rl = CFRunLoopGetCurrent()
        CFRunLoopAddSource(rl, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        lifecycleLock.lock()
        self.eventTap = tap
        self.tapRunLoop = rl
        self.isRunning = true
        lifecycleLock.unlock()

        startedBox.withLock { $0 = true }
        readySemaphore.signal()

        CFRunLoopRun()

        if let source {
            CFRunLoopRemoveSource(rl, source, .commonModes)
        }
        return true
    }

    // MARK: - Hot-Path Event Handler

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Recover immediately if macOS ever disables the tap due to transient system stalls.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lifecycleLock.lock()
            let tap = eventTap
            lifecycleLock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        let now = CFAbsoluteTimeGetCurrent()

        switch type {
        case .leftMouseDown:
            buttonsDownMask |= 1 << 0
            return Unmanaged.passUnretained(event)
        case .leftMouseUp:
            buttonsDownMask &= ~(1 << 0)
            expectedCursorPosition = event.location
            expectedCursorTime = now
            return Unmanaged.passUnretained(event)
        case .rightMouseDown:
            buttonsDownMask |= 1 << 1
            return Unmanaged.passUnretained(event)
        case .rightMouseUp:
            buttonsDownMask &= ~(1 << 1)
            expectedCursorPosition = event.location
            expectedCursorTime = now
            return Unmanaged.passUnretained(event)
        case .otherMouseDown:
            buttonsDownMask |= 1 << 2
            return Unmanaged.passUnretained(event)
        case .otherMouseUp:
            buttonsDownMask &= ~(1 << 2)
            expectedCursorPosition = event.location
            expectedCursorTime = now
            return Unmanaged.passUnretained(event)
        case .scrollWheel:
            lastScrollTime = now
            expectedCursorPosition = event.location
            expectedCursorTime = now
            stateMachine.reset(to: event.location)
            if (now - lastScrollCallbackTime) >= 0.08 {
                lastScrollCallbackTime = now
                onScrollDetected()
            }
            return Unmanaged.passUnretained(event)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            expectedCursorPosition = event.location
            expectedCursorTime = now
            stateMachine.reset(to: event.location)
            return Unmanaged.passUnretained(event)
        case .flagsChanged:
            let config = configBox.read()
            let mods = PointerModifiers(cgFlags: event.flags)
            if mods.matches(config.bypassModifier) {
                expectedCursorPosition = event.location
                expectedCursorTime = now
                stateMachine.reset(to: event.location)
            }
            return Unmanaged.passUnretained(event)
        case .mouseMoved:
            break
        default:
            return Unmanaged.passUnretained(event)
        }

        // Handle `.mouseMoved`
        let startTime = now
        lastActiveMoveTime = now

        let pos = event.location
        let hidDx = event.getDoubleValueField(.mouseEventDeltaX)
        let hidDy = event.getDoubleValueField(.mouseEventDeltaY)

        // Filter out synthetic zero-delta echoes right after our own warp.
        if let lastWarp = lastWarpPosition, (now - lastWarpTime) < 0.010 {
            if abs(hidDx) < 0.001 && abs(hidDy) < 0.001 && hypot(pos.x - lastWarp.x, pos.y - lastWarp.y) < 0.4 {
                return Unmanaged.passUnretained(event)
            }
        }

        // Compute true floating-point sub-pixel movement relative to our last known cursor position.
        // On MacBook trackpads, CGEvent's mouseEventDeltaX/Y can truncate sub-pixel moves to 0,
        // whereas `event.location` preserves full sub-pixel precision.
        let dx: Double
        let dy: Double
        if let expected = expectedCursorPosition,
           (now - expectedCursorTime) < 0.25,
           hypot(pos.x - expected.x, pos.y - expected.y) < 140.0 {
            dx = Double(pos.x - expected.x)
            dy = Double(pos.y - expected.y)
        } else {
            dx = hidDx
            dy = hidDy
        }

        let config = configBox.read()
        let snapshot = snapshotBox.read()
        let bundleID = frontmostBundleIDBox.read()

        let sample = PointerSample(
            position: pos,
            rawDelta: CGVector(dx: dx, dy: dy),
            timestamp: now,
            buttonsPressed: buttonsDownMask != 0,
            modifiers: PointerModifiers(cgFlags: event.flags)
        )

        let suspensionReason = SuspensionRules.evaluate(
            sample: sample,
            config: config,
            lastScrollTime: lastScrollTime,
            frontmostBundleID: bundleID
        )

        let output = stateMachine.process(
            sample: sample,
            snapshot: snapshot,
            config: config,
            isSuspended: suspensionReason != nil
        )

        if let warpTarget = output.warpTarget {
            let displays = displayBoundsBox.read()
            let clamped = ScreenGeometry.clampToDisplays(warpTarget, displays: displays)
            let dist = hypot(clamped.x - pos.x, clamped.y - pos.y)
            if dist >= 0.5 {
                event.location = clamped
                CGWarpMouseCursorPosition(clamped)
                CGAssociateMouseAndMouseCursorPosition(1)
                lastWarpPosition = clamped
                lastWarpTime = CFAbsoluteTimeGetCurrent()
                expectedCursorPosition = clamped
                expectedCursorTime = lastWarpTime
            } else {
                expectedCursorPosition = pos
                expectedCursorTime = now
            }
        } else {
            expectedCursorPosition = pos
            expectedCursorTime = now
        }

        // Trigger Tier 2 local probe when cursor slows down in a new region.
        if output.phase == .free && output.speed < 180.0 && (now - lastDwellProbeTime) >= 0.28 {
            let movedFromLastProbe = hypot(
                pos.x - lastDwellProbePosition.x,
                pos.y - lastDwellProbePosition.y
            )
            if movedFromLastProbe >= 90.0 {
                lastDwellProbeTime = now
                lastDwellProbePosition = pos
                onPointerDwellCandidate(pos)
            }
        }

        // Throttled telemetry (~60Hz) for overlay highlight & Debug HUD.
        if (now - lastTelemetryEmitTime) >= (1.0 / 60.0) {
            lastTelemetryEmitTime = now
            let latencyUs = (CFAbsoluteTimeGetCurrent() - startTime) * 1_000_000.0
            let frame = TelemetryFrame(
                phase: output.phase,
                suspensionReason: suspensionReason,
                activeHitbox: output.activeHitbox,
                virtualPosition: output.virtualPosition,
                displayedPosition: output.displayedPosition,
                speed: output.speed,
                callbackLatencyMicroseconds: latencyUs,
                timestamp: now
            )
            onTelemetry(frame)
        }

        return Unmanaged.passUnretained(event)
    }
}
