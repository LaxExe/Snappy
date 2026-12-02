import CoreGraphics
import Foundation

/// Pure mathematical functions for magnetic pull fields, edge distances,
/// directional gating, speed gating, and micro-parallax.
public enum PullFieldMath {
    @inline(__always)
    public static func clamp(_ value: Double, min minVal: Double, max maxVal: Double) -> Double {
        Swift.min(Swift.max(value, minVal), maxVal)
    }

    @inline(__always)
    public static func smoothstep(edge0: Double, edge1: Double, x: Double) -> Double {
        guard edge0 != edge1 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = clamp((x - edge0) / (edge1 - edge0), min: 0.0, max: 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    /// Closest point inside or on the boundary of `rect` to `point`.
    public static func closestPoint(in rect: CGRect, to point: CGPoint) -> CGPoint {
        let cx = min(max(point.x, rect.minX), rect.maxX)
        let cy = min(max(point.y, rect.minY), rect.maxY)
        return CGPoint(x: cx, y: cy)
    }

    /// Euclidean distance from `point` to the nearest edge of `rect` (0 if inside).
    public static func edgeDistance(from point: CGPoint, to rect: CGRect) -> Double {
        let closest = closestPoint(in: rect, to: point)
        let dx = Double(point.x - closest.x)
        let dy = Double(point.y - closest.y)
        return hypot(dx, dy)
    }

    /// Anchor point inside `rect` that magnetic pull targets.
    /// Small controls pull to exact center; wide tabs/rows pull cleanly inside the nearest edge.
    public static func pullAnchor(for rect: CGRect, from point: CGPoint) -> CGPoint {
        let maxDim = max(rect.width, rect.height)
        if maxDim <= 48.0 {
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        let inset = min(10.0, 0.25 * min(rect.width, rect.height))
        let inner = rect.insetBy(dx: inset, dy: inset)
        if inner.isNull || inner.isEmpty {
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        let nearest = closestPoint(in: inner, to: point)
        // Blend slightly toward center (25%) so pointer settles comfortably inside.
        return CGPoint(
            x: nearest.x + 0.25 * (rect.midX - nearest.x),
            y: nearest.y + 0.25 * (rect.midY - nearest.y)
        )
    }

    /// Clamped geometric mean size of a hitbox so wide bars don't create excessive vertical reach.
    public static func effectiveSize(of rect: CGRect) -> Double {
        let area = max(0.0, Double(rect.width * rect.height))
        return clamp(sqrt(area), min: 16.0, max: 120.0)
    }

    /// Effective pull radius (in points) extending outward from the hitbox's boundary.
    public static func pullRadius(for rect: CGRect, config: SnapConfig) -> Double {
        let s = effectiveSize(of: rect)
        return clamp(
            config.basePullRadius + config.sizeScaleFactor * s,
            min: config.minPullRadius,
            max: config.maxPullRadius
        )
    }

    /// Quadratic smooth falloff: 1 at boundary (u = 0), 0 with zero slope at pull edge (u = 1).
    public static func falloff(normalizedDistance u: Double) -> Double {
        if u <= 0.0 { return 1.0 }
        if u >= 1.0 { return 0.0 }
        let inv = 1.0 - u
        return inv * inv
    }

    /// Directional alignment weight in [0, 1]. Zero if moving perpendicular or away from target.
    public static func directionalWeight(
        velocity: CGVector,
        toTarget: CGVector,
        minCosine: Double
    ) -> Double {
        let vLen = hypot(Double(velocity.dx), Double(velocity.dy))
        let tLen = hypot(Double(toTarget.dx), Double(toTarget.dy))
        guard vLen > 1e-4, tLen > 1e-4 else { return 0.0 }

        let dot = (Double(velocity.dx) * Double(toTarget.dx) + Double(velocity.dy) * Double(toTarget.dy)) / (vLen * tLen)
        if dot <= minCosine { return 0.0 }
        if minCosine >= 1.0 { return 1.0 }
        return clamp((dot - minCosine) / (1.0 - minCosine), min: 0.0, max: 1.0)
    }

    /// Speed gate in [0, 1]: full pull below `slowSpeed`, smoothly drops to 0 above `maxSpeed`.
    public static func speedGate(
        speed: Double,
        slowSpeed: Double,
        maxSpeed: Double
    ) -> Double {
        guard maxSpeed > slowSpeed else { return speed <= slowSpeed ? 1.0 : 0.0 }
        return 1.0 - smoothstep(edge0: slowSpeed, edge1: maxSpeed, x: speed)
    }

    /// Computes steering adjustment delta to nudge cursor toward `anchor` without overshooting.
    public static func computeSteeringDelta(
        position: CGPoint,
        rawDelta: CGVector,
        velocity: CGVector,
        hitbox: Hitbox,
        config: SnapConfig
    ) -> (delta: CGVector, score: Double, anchor: CGPoint) {
        let anchor = pullAnchor(for: hitbox.frame, from: position)
        let edgeDist = edgeDistance(from: position, to: hitbox.frame)
        let radius = pullRadius(for: hitbox.frame, config: config)
        guard edgeDist <= radius else {
            return (.zero, 0.0, anchor)
        }

        let toAnchor = CGVector(dx: anchor.x - position.x, dy: anchor.y - position.y)
        let distToAnchor = hypot(Double(toAnchor.dx), Double(toAnchor.dy))
        guard distToAnchor > 0.25 else {
            return (.zero, 1.0 * hitbox.priorityWeight, anchor)
        }

        let speed = hypot(Double(velocity.dx), Double(velocity.dy))
        let wSpeed = speedGate(speed: speed, slowSpeed: config.slowSpeed, maxSpeed: config.maxTravelSpeed)
        guard wSpeed > 1e-4 else { return (.zero, 0.0, anchor) }

        let wDir = directionalWeight(
            velocity: velocity,
            toTarget: toAnchor,
            minCosine: config.minApproachCosine
        )
        guard wDir > 1e-4 else { return (.zero, 0.0, anchor) }

        let u = edgeDist / max(radius, 1.0)
        let wDist = falloff(normalizedDistance: u)
        let moveMag = hypot(Double(rawDelta.dx), Double(rawDelta.dy))
        guard moveMag > 1e-4 else { return (.zero, 0.0, anchor) }

        let score = wDist * wDir * wSpeed * hitbox.priorityWeight
        // Never overshoot the anchor in a single step.
        let pullMag = min(config.pullStrength * score * moveMag, distToAnchor)
        let ux = Double(toAnchor.dx) / distToAnchor
        let uy = Double(toAnchor.dy) / distToAnchor

        return (
            delta: CGVector(dx: ux * pullMag, dy: uy * pullMag),
            score: score,
            anchor: anchor
        )
    }

    /// Computes micro-parallax display point inside a locked hitbox while accumulating escape offset.
    public static func clampedParallaxPoint(
        anchor: CGPoint,
        escapeOffset: CGVector,
        hitboxFrame: CGRect,
        parallaxFactor: Double
    ) -> CGPoint {
        let insetX = min(4.0, hitboxFrame.width * 0.2)
        let insetY = min(4.0, hitboxFrame.height * 0.2)
        let safeRect = hitboxFrame.insetBy(dx: insetX, dy: insetY)
        let rawTarget = CGPoint(
            x: anchor.x + escapeOffset.dx * parallaxFactor,
            y: anchor.y + escapeOffset.dy * parallaxFactor
        )
        if safeRect.isNull || safeRect.isEmpty {
            return anchor
        }
        return closestPoint(in: safeRect, to: rawTarget)
    }
}
