import CoreGraphics
import Testing
@testable import SnappyCore

@Suite("SnapStateMachine Tests")
struct SnapStateMachineTests {
    private func makeSafariBackSnapshot() -> (Hitbox, HitboxSnapshot) {
        let backButton = Hitbox(
            frame: CGRect(x: 80, y: 40, width: 28, height: 28),
            role: "AXButton",
            title: "Back",
            priorityWeight: 1.2,
            isToolbarItem: true
        )
        let snapshot = HitboxSnapshot(
            hitboxes: [backButton],
            appPID: 42,
            appBundleID: "com.apple.Safari",
            appName: "Safari"
        )
        return (backButton, snapshot)
    }

    @Test("Slow approach pulls and settles on Back button; sub-pixel move releases instantly with zero re-trap")
    func instantSubPixelReleaseAndNoRetrap() {
        let (backButton, snapshot) = makeSafariBackSnapshot()
        let config = SnapConfig() // Default escapeDistance == 0.0 (instant leave)
        var sm = SnapStateMachine()

        var pos = CGPoint(x: 62, y: 54)
        var t = 1.0
        var sawApproaching = false
        var sawLocked = false

        // Move slowly rightward toward Back button (x=80..108, center x=94).
        for _ in 0..<20 {
            t += 0.016
            let delta = CGVector(dx: 2.0, dy: 0)
            pos = CGPoint(x: pos.x + delta.dx, y: pos.y + delta.dy)
            let out = sm.process(
                sample: PointerSample(position: pos, rawDelta: delta, timestamp: t),
                snapshot: snapshot,
                config: config,
                isSuspended: false
            )
            if let warp = out.warpTarget {
                pos = warp
            }
            if out.phase == .approaching { sawApproaching = true }
            if out.phase == .locked {
                sawLocked = true
                #expect(out.activeHitbox?.id == backButton.id)
                break
            }
        }

        #expect(sawApproaching)
        #expect(sawLocked)

        // Even a sub-pixel (0.4pt) deliberate move immediately releases with ZERO backward warp!
        t += 0.016
        pos = CGPoint(x: pos.x + 0.4, y: pos.y)
        let release = sm.process(
            sample: PointerSample(position: pos, rawDelta: CGVector(dx: 0.4, dy: 0), timestamp: t),
            snapshot: snapshot,
            config: config,
            isSuspended: false
        )
        #expect(release.phase == .releasing)
        #expect(release.warpTarget == nil)
        #expect(release.activeHitbox == nil)

        // Moving slowly out of the button (even well past cooldown time) must NEVER re-trap on the same button.
        for _ in 0..<20 {
            t += 0.05 // 1 full second total, well beyond 180ms cooldown
            pos = CGPoint(x: pos.x + 1.5, y: pos.y)
            let leaving = sm.process(
                sample: PointerSample(position: pos, rawDelta: CGVector(dx: 1.5, dy: 0), timestamp: t),
                snapshot: snapshot,
                config: config,
                isSuspended: false
            )
            #expect(leaving.phase == .free)
            #expect(leaving.warpTarget == nil)
        }
    }

    @Test("Optional Sticky Hold > 0 absorbs tiny tremor and breaks cleanly by distance or flick")
    func optionalStickyHoldAndFlickEscape() {
        let (backButton, snapshot) = makeSafariBackSnapshot()
        let config = SnapConfig(escapeDistance: 10.0, flickEscapeSpeed: 300.0)
        var sm = SnapStateMachine()

        // Approach and lock onto Back button.
        var pos = CGPoint(x: 78, y: 54)
        var t = 1.0
        for _ in 0..<10 {
            t += 0.016
            pos = CGPoint(x: pos.x + 2.0, y: pos.y)
            let out = sm.process(
                sample: PointerSample(position: pos, rawDelta: CGVector(dx: 2.0, dy: 0), timestamp: t),
                snapshot: snapshot,
                config: config,
                isSuspended: false
            )
            if let warp = out.warpTarget { pos = warp }
            if out.phase == .locked { break }
        }
        #expect(sm.phase == .locked)

        // Small 2pt tremor stays locked inside button.
        t += 0.016
        let jiggle = sm.process(
            sample: PointerSample(position: CGPoint(x: pos.x + 2.0, y: pos.y), rawDelta: CGVector(dx: 2.0, dy: 0), timestamp: t),
            snapshot: snapshot,
            config: config,
            isSuspended: false
        )
        #expect(jiggle.phase == .locked)
        #expect(backButton.frame.contains(jiggle.displayedPosition))

        // Fast flick (> 300 pt/s) breaks lock immediately with zero backward warp.
        t += 0.016
        let flicked = sm.process(
            sample: PointerSample(position: CGPoint(x: pos.x + 12.0, y: pos.y), rawDelta: CGVector(dx: 10.0, dy: 0), timestamp: t),
            snapshot: snapshot,
            config: config,
            isSuspended: false
        )
        #expect(flicked.phase == .releasing)
        #expect(flicked.warpTarget == nil)
    }

    @Test("High-speed sweep across a button never snags")
    func highSpeedSweepBypassesSnap() {
        let (_, snapshot) = makeSafariBackSnapshot()
        let config = SnapConfig()
        var sm = SnapStateMachine()

        var pos = CGPoint(x: 40, y: 54)
        var t = 1.0
        for _ in 0..<6 {
            t += 0.010 // 35pt per 10ms = 3500 pt/s
            let delta = CGVector(dx: 35, dy: 0)
            pos = CGPoint(x: pos.x + delta.dx, y: pos.y)
            let out = sm.process(
                sample: PointerSample(position: pos, rawDelta: delta, timestamp: t),
                snapshot: snapshot,
                config: config,
                isSuspended: false
            )
            #expect(out.phase == .free)
            #expect(out.warpTarget == nil)
        }
    }

    @Test("Suspension rules properly pause during drag, scroll, bypass modifier, and excluded apps")
    func suspensionRulesCheck() {
        let config = SnapConfig(excludedBundleIDs: ["com.figma.Desktop"])

        let dragSample = PointerSample(position: .zero, rawDelta: .zero, timestamp: 10.0, buttonsPressed: true)
        #expect(SuspensionRules.evaluate(sample: dragSample, config: config, lastScrollTime: 0, frontmostBundleID: "com.apple.Safari", secureInputActive: false) == .dragging)

        let optSample = PointerSample(position: .zero, rawDelta: .zero, timestamp: 10.0, modifiers: [.option])
        #expect(SuspensionRules.evaluate(sample: optSample, config: config, lastScrollTime: 0, frontmostBundleID: "com.apple.Safari", secureInputActive: false) == .bypassModifier)

        let normalSample = PointerSample(position: .zero, rawDelta: .zero, timestamp: 10.0)
        #expect(SuspensionRules.evaluate(sample: normalSample, config: config, lastScrollTime: 9.95, frontmostBundleID: "com.apple.Safari", secureInputActive: false) == .scrolling)
        #expect(SuspensionRules.evaluate(sample: normalSample, config: config, lastScrollTime: 0, frontmostBundleID: "com.figma.Desktop", secureInputActive: false) == .excludedApp)
        #expect(SuspensionRules.evaluate(sample: normalSample, config: config, lastScrollTime: 0, frontmostBundleID: "com.apple.Safari", secureInputActive: true) == .secureInput)
        #expect(SuspensionRules.evaluate(sample: normalSample, config: config, lastScrollTime: 0, frontmostBundleID: "com.apple.Safari", secureInputActive: false) == nil)
    }
}
