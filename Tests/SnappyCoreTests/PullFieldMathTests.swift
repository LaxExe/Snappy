import CoreGraphics
import Testing
@testable import SnappyCore

@Suite("PullFieldMath Tests")
struct PullFieldMathTests {
    @Test("Edge distance is zero inside rect and uniform along a wide tab")
    func edgeDistanceUniformOnWideTab() {
        let wideTab = CGRect(x: 100, y: 40, width: 220, height: 30)
        #expect(PullFieldMath.edgeDistance(from: CGPoint(x: 150, y: 55), to: wideTab) == 0)

        let leftApproach = PullFieldMath.edgeDistance(from: CGPoint(x: 110, y: 80), to: wideTab)
        let rightApproach = PullFieldMath.edgeDistance(from: CGPoint(x: 310, y: 80), to: wideTab)
        #expect(abs(leftApproach - 10.0) < 1e-6)
        #expect(abs(rightApproach - 10.0) < 1e-6)
    }

    @Test("Small buttons anchor to dead center; wide tabs anchor near edge")
    func anchorSelection() {
        let backButton = CGRect(x: 80, y: 40, width: 28, height: 28)
        let anchor = PullFieldMath.pullAnchor(for: backButton, from: CGPoint(x: 50, y: 54))
        #expect(anchor == CGPoint(x: 94, y: 54))

        let wideTab = CGRect(x: 100, y: 40, width: 240, height: 32)
        let leftAnchor = PullFieldMath.pullAnchor(for: wideTab, from: CGPoint(x: 110, y: 80))
        #expect(leftAnchor.x < wideTab.midX)
        #expect(wideTab.contains(leftAnchor))
    }

    @Test("Moving away from target yields zero pull; moving toward yields positive pull")
    func directionalGating() {
        let config = SnapConfig()
        let backButton = Hitbox(
            frame: CGRect(x: 100, y: 50, width: 28, height: 28),
            role: "AXButton",
            title: "Back"
        )
        let pos = CGPoint(x: 90, y: 64) // 10pt from left edge inside ~21.8pt pull halo

        let away = PullFieldMath.computeSteeringDelta(
            position: pos,
            rawDelta: CGVector(dx: -4, dy: 0),
            velocity: CGVector(dx: -240, dy: 0),
            hitbox: backButton,
            config: config
        )
        #expect(away.score == 0)
        #expect(away.delta == .zero)

        let toward = PullFieldMath.computeSteeringDelta(
            position: pos,
            rawDelta: CGVector(dx: 4, dy: 0),
            velocity: CGVector(dx: 240, dy: 0),
            hitbox: backButton,
            config: config
        )
        #expect(toward.score > 0.2)
        #expect(toward.delta.dx > 0)
    }

    @Test("Fast travel speed above maxTravelSpeed bypasses magnetic pull")
    func speedGating() {
        let config = SnapConfig(slowSpeed: 450, maxTravelSpeed: 1400)
        #expect(PullFieldMath.speedGate(speed: 200, slowSpeed: 450, maxSpeed: 1400) == 1.0)
        #expect(PullFieldMath.speedGate(speed: 1500, slowSpeed: 450, maxSpeed: 1400) == 0.0)

        let button = Hitbox(frame: CGRect(x: 100, y: 50, width: 30, height: 30), role: "AXButton")
        let fast = PullFieldMath.computeSteeringDelta(
            position: CGPoint(x: 85, y: 65),
            rawDelta: CGVector(dx: 25, dy: 0),
            velocity: CGVector(dx: 1800, dy: 0),
            hitbox: button,
            config: config
        )
        #expect(fast.delta == .zero)
        #expect(fast.score == 0)
    }

    @Test("Stationary pointer produces zero phantom pull")
    func zeroPhantomDrift() {
        let config = SnapConfig()
        let button = Hitbox(frame: CGRect(x: 100, y: 50, width: 30, height: 30), role: "AXButton")
        let still = PullFieldMath.computeSteeringDelta(
            position: CGPoint(x: 85, y: 65),
            rawDelta: .zero,
            velocity: CGVector(dx: 100, dy: 0),
            hitbox: button,
            config: config
        )
        #expect(still.delta == .zero)
    }
}
