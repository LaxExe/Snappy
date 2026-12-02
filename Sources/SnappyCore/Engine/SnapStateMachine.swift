import CoreGraphics
import Foundation

public enum SnapPhase: String, Sendable, Equatable {
    case suspended
    case free
    case approaching
    case locked
    case releasing
}

public struct SnapOutput: Sendable, Equatable {
    /// If non-nil, the event tap should warp the hardware cursor to this Quartz position.
    public let warpTarget: CGPoint?
    public let phase: SnapPhase
    public let activeHitbox: Hitbox?
    public let virtualPosition: CGPoint
    public let displayedPosition: CGPoint
    public let velocity: CGVector
    public let speed: Double

    public init(
        warpTarget: CGPoint?,
        phase: SnapPhase,
        activeHitbox: Hitbox?,
        virtualPosition: CGPoint,
        displayedPosition: CGPoint,
        velocity: CGVector,
        speed: Double
    ) {
        self.warpTarget = warpTarget
        self.phase = phase
        self.activeHitbox = activeHitbox
        self.virtualPosition = virtualPosition
        self.displayedPosition = displayedPosition
        self.velocity = velocity
        self.speed = speed
    }
}

/// Pure, deterministic magnetic cursor state machine.
///
/// Key UX guarantees:
/// - **Forward-only magnetic assist:** Only nudges the cursor *toward* a target when moving toward it.
///   Never yanks the cursor backward against user intent, eliminating jitter.
/// - **Instant, zero-fight release:** Once snapped onto a target, if `escapeDistance == 0` (default),
///   even a sub-pixel movement immediately releases with zero backward warp.
/// - **Spatial exit suppression:** After releasing a target, that target will NOT re-snap until
///   the pointer actually exits its pull zone (or exits the hitbox and deliberately reverses back).
public struct SnapStateMachine: Sendable {
    public private(set) var phase: SnapPhase = .free
    public private(set) var activeHitbox: Hitbox?
    public private(set) var lockAnchor: CGPoint = .zero
    public private(set) var escapeOffset: CGVector = .zero
    public private(set) var virtualPosition: CGPoint = .zero
    public private(set) var displayedPosition: CGPoint = .zero

    private var smoothedVelocity: CGVector = .zero
    private var lastTimestamp: TimeInterval?

    /// Target that was just released; suppressed until pointer exits its pull zone (no re-trapping!).
    private var suppressedTargetID: UInt64?
    private var suppressedTargetFrame: CGRect?
    private var suppressedUntil: TimeInterval = 0

    public init() {}

    public mutating func reset(to position: CGPoint = .zero) {
        phase = .free
        activeHitbox = nil
        lockAnchor = .zero
        escapeOffset = .zero
        virtualPosition = position
        displayedPosition = position
        smoothedVelocity = .zero
        lastTimestamp = nil
        suppressedTargetID = nil
        suppressedTargetFrame = nil
        suppressedUntil = 0
    }

    public mutating func process(
        sample: PointerSample,
        snapshot: HitboxSnapshot,
        config: SnapConfig,
        isSuspended: Bool
    ) -> SnapOutput {
        // 1. Update velocity estimator from sub-pixel deltas.
        let dt: Double
        let isFreshGesture: Bool
        if let prev = lastTimestamp {
            let rawDt = sample.timestamp - prev
            isFreshGesture = rawDt > 0.08
            dt = PullFieldMath.clamp(rawDt, min: 0.002, max: 0.10)
        } else {
            isFreshGesture = true
            dt = 1.0 / 60.0
        }
        lastTimestamp = sample.timestamp

        let instVx = Double(sample.rawDelta.dx) / dt
        let instVy = Double(sample.rawDelta.dy) / dt
        let instSpeed = hypot(instVx, instVy)
        if isFreshGesture {
            smoothedVelocity = CGVector(dx: instVx, dy: instVy)
        } else {
            let alpha = 0.5
            smoothedVelocity = CGVector(
                dx: alpha * instVx + (1.0 - alpha) * Double(smoothedVelocity.dx),
                dy: alpha * instVy + (1.0 - alpha) * Double(smoothedVelocity.dy)
            )
        }
        let smoothedSpeed = hypot(Double(smoothedVelocity.dx), Double(smoothedVelocity.dy))
        // Max of smoothed & instantaneous speed ensures sudden fast flicks never snag on frame 1.
        let speed = max(smoothedSpeed, instSpeed)
        let moveMag = hypot(Double(sample.rawDelta.dx), Double(sample.rawDelta.dy))

        // 2. Handle suspension cleanly without warping.
        if isSuspended || !config.enabled || snapshot.count == 0 {
            phase = .suspended
            activeHitbox = nil
            escapeOffset = .zero
            virtualPosition = sample.position
            displayedPosition = sample.position
            return SnapOutput(
                warpTarget: nil,
                phase: phase,
                activeHitbox: nil,
                virtualPosition: virtualPosition,
                displayedPosition: displayedPosition,
                velocity: smoothedVelocity,
                speed: speed
            )
        }

        if phase == .suspended {
            phase = .free
            virtualPosition = sample.position
            displayedPosition = sample.position
        }

        // Clear spatial suppression only once the pointer has genuinely left the old target's pull zone
        // (and after the brief cooldown), so leaving a button NEVER re-traps you on it!
        if let supFrame = suppressedTargetFrame {
            let distFromOld = PullFieldMath.edgeDistance(from: sample.position, to: supFrame)
            let oldRadius = PullFieldMath.pullRadius(for: supFrame, config: config)
            if distFromOld > oldRadius + 4.0 && sample.timestamp >= suppressedUntil {
                suppressedTargetID = nil
                suppressedTargetFrame = nil
            }
        }

        // 3. Handle Snapped/Locked state: zero-jitter, instant release!
        if phase == .locked, let locked = activeHitbox {
            guard let refreshed = snapshot.grid.findTarget(id: locked.id, fallbackCenter: locked.center) else {
                return releaseImmediately(
                    sample: sample,
                    released: locked,
                    config: config,
                    speed: speed
                )
            }
            activeHitbox = refreshed

            // Zero movement -> stay peacefully resting on target with ZERO warps.
            if moveMag < 1e-4 {
                virtualPosition = sample.position
                displayedPosition = sample.position
                return SnapOutput(
                    warpTarget: nil,
                    phase: .locked,
                    activeHitbox: refreshed,
                    virtualPosition: virtualPosition,
                    displayedPosition: displayedPosition,
                    velocity: smoothedVelocity,
                    speed: speed
                )
            }

            // Accumulate user's movement since snapping.
            escapeOffset.dx += sample.rawDelta.dx
            escapeOffset.dy += sample.rawDelta.dy
            let escapeDist = hypot(Double(escapeOffset.dx), Double(escapeOffset.dy))

            // Instant release when escapeDistance <= 0 (default) OR threshold/flick exceeded!
            // Crucially: we DO NOT warp backward when releasing, so the cursor responds on frame 1!
            let shouldRelease = config.escapeDistance <= 0.1
                || escapeDist >= config.escapeDistance
                || instSpeed >= config.flickEscapeSpeed

            if shouldRelease {
                return releaseImmediately(
                    sample: sample,
                    released: refreshed,
                    config: config,
                    speed: speed
                )
            }

            // Optional light sticky resistance (only when user raises escapeDistance > 0 in settings).
            // Dampen movement gently rather than yanking backward past where the cursor already was.
            let desired = PullFieldMath.clampedParallaxPoint(
                anchor: lockAnchor,
                escapeOffset: escapeOffset,
                hitboxFrame: refreshed.frame,
                parallaxFactor: config.microParallaxFactor
            )
            virtualPosition = CGPoint(x: lockAnchor.x + escapeOffset.dx, y: lockAnchor.y + escapeOffset.dy)
            displayedPosition = desired
            return SnapOutput(
                warpTarget: desired,
                phase: .locked,
                activeHitbox: refreshed,
                virtualPosition: virtualPosition,
                displayedPosition: displayedPosition,
                velocity: smoothedVelocity,
                speed: speed
            )
        }

        // 4. Transition out of `.releasing` immediately on next move so adjacent buttons can still snap.
        if phase == .releasing {
            phase = .free
        }

        virtualPosition = sample.position
        displayedPosition = sample.position

        // No movement -> never drift or warp on our own.
        guard moveMag > 0.05 else {
            return SnapOutput(
                warpTarget: nil,
                phase: phase,
                activeHitbox: activeHitbox,
                virtualPosition: virtualPosition,
                displayedPosition: displayedPosition,
                velocity: smoothedVelocity,
                speed: speed
            )
        }

        // Fast sweep across screen -> bypass magnetic fields completely.
        if speed >= config.maxTravelSpeed {
            activeHitbox = nil
            phase = .free
            return SnapOutput(
                warpTarget: nil,
                phase: .free,
                activeHitbox: nil,
                virtualPosition: virtualPosition,
                displayedPosition: displayedPosition,
                velocity: smoothedVelocity,
                speed: speed
            )
        }

        // 5. Evaluate nearby candidates (skipping spatially suppressed target).
        let candidates = snapshot.grid.query(
            near: sample.position,
            radius: CGFloat(config.maxPullRadius + 8.0)
        )

        let evalVelocity = instSpeed > smoothedSpeed
            ? CGVector(dx: instVx, dy: instVy)
            : smoothedVelocity

        var bestHitbox: Hitbox?
        var bestScore = 0.0
        var bestDelta = CGVector.zero
        var bestAnchor = sample.position

        let previousApproachingID = (phase == .approaching) ? activeHitbox?.id : nil

        for candidate in candidates {
            if let supID = suppressedTargetID, candidate.id == supID {
                continue
            }

            let eval = PullFieldMath.computeSteeringDelta(
                position: sample.position,
                rawDelta: sample.rawDelta,
                velocity: evalVelocity,
                hitbox: candidate,
                config: config
            )
            guard eval.score > 0.01 else { continue }

            // Apply 25% hysteresis bonus to the current approaching target to prevent
            // oscillation between tightly packed neighboring buttons.
            let adjustedScore = (candidate.id == previousApproachingID) ? eval.score * 1.25 : eval.score
            if adjustedScore > bestScore {
                bestScore = adjustedScore
                bestHitbox = candidate
                bestDelta = eval.delta
                bestAnchor = eval.anchor
            }
        }

        guard let target = bestHitbox else {
            activeHitbox = nil
            phase = .free
            return SnapOutput(
                warpTarget: nil,
                phase: .free,
                activeHitbox: nil,
                virtualPosition: virtualPosition,
                displayedPosition: displayedPosition,
                velocity: smoothedVelocity,
                speed: speed
            )
        }

        // Cap steering step smoothly so pointer glides rather than jolts.
        let steerMag = hypot(Double(bestDelta.dx), Double(bestDelta.dy))
        let maxStep = max(moveMag * 1.35, 3.0)
        let clampedDelta: CGVector
        if steerMag > maxStep && steerMag > 1e-4 {
            let scale = maxStep / steerMag
            clampedDelta = CGVector(dx: bestDelta.dx * scale, dy: bestDelta.dy * scale)
        } else {
            clampedDelta = bestDelta
        }

        let nudged = CGPoint(
            x: sample.position.x + clampedDelta.dx,
            y: sample.position.y + clampedDelta.dy
        )

        let distToAnchorAfterNudge = hypot(
            Double(bestAnchor.x - nudged.x),
            Double(bestAnchor.y - nudged.y)
        )
        let edgeDistAfterNudge = PullFieldMath.edgeDistance(from: nudged, to: target.frame)

        // Settle cleanly onto target when we enter its inner zone while moving smoothly toward it.
        if (edgeDistAfterNudge <= config.lockThreshold || distToAnchorAfterNudge <= 4.0)
            && speed <= config.lockMaxSpeed {
            // Smoothly step toward anchor (max 6pt per frame) or settle right on anchor if close.
            let finalSnapPos: CGPoint
            if distToAnchorAfterNudge <= 6.0 {
                finalSnapPos = bestAnchor
                phase = .locked
                activeHitbox = target
                lockAnchor = bestAnchor
                escapeOffset = .zero
            } else {
                let ratio = 6.0 / distToAnchorAfterNudge
                finalSnapPos = CGPoint(
                    x: nudged.x + (bestAnchor.x - nudged.x) * ratio,
                    y: nudged.y + (bestAnchor.y - nudged.y) * ratio
                )
                phase = .approaching
                activeHitbox = target
            }

            displayedPosition = finalSnapPos
            virtualPosition = finalSnapPos
            return SnapOutput(
                warpTarget: finalSnapPos,
                phase: phase,
                activeHitbox: target,
                virtualPosition: virtualPosition,
                displayedPosition: displayedPosition,
                velocity: smoothedVelocity,
                speed: speed
            )
        }

        phase = .approaching
        activeHitbox = target
        displayedPosition = nudged
        return SnapOutput(
            warpTarget: nudged,
            phase: .approaching,
            activeHitbox: target,
            virtualPosition: virtualPosition,
            displayedPosition: displayedPosition,
            velocity: smoothedVelocity,
            speed: speed
        )
    }

    private mutating func releaseImmediately(
        sample: PointerSample,
        released: Hitbox,
        config: SnapConfig,
        speed: Double
    ) -> SnapOutput {
        phase = .releasing
        activeHitbox = nil
        escapeOffset = .zero
        suppressedTargetID = released.id
        suppressedTargetFrame = released.frame
        suppressedUntil = sample.timestamp + config.releaseCooldown
        virtualPosition = sample.position
        displayedPosition = sample.position

        // Never warp on release — the user's real cursor movement takes effect immediately!
        return SnapOutput(
            warpTarget: nil,
            phase: .releasing,
            activeHitbox: nil,
            virtualPosition: sample.position,
            displayedPosition: sample.position,
            velocity: smoothedVelocity,
            speed: speed
        )
    }
}
