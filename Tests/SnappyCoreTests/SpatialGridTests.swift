import CoreGraphics
import Testing
@testable import SnappyCore

@Suite("SpatialGrid Tests")
struct SpatialGridTests {
    @Test("Queries negative multi-monitor coordinates and deduplicates multi-cell hitboxes")
    func negativeAndDeduplicatedQuery() {
        let wideLeftBox = Hitbox(
            frame: CGRect(x: -300, y: -120, width: 220, height: 32),
            role: "AXTab",
            title: "Tab 1"
        )
        let originBox = Hitbox(
            frame: CGRect(x: -10, y: -10, width: 40, height: 40),
            role: "AXButton",
            title: "Origin"
        )
        let grid = SpatialGrid(hitboxes: [wideLeftBox, originBox], cellSize: 64)

        let leftHits = grid.query(near: CGPoint(x: -200, y: -100), radius: 50)
        #expect(leftHits.count == 1)
        #expect(leftHits.first?.id == wideLeftBox.id)

        let originHits = grid.query(near: CGPoint(x: 0, y: 0), radius: 20)
        #expect(originHits.count == 1)
        #expect(originHits.first?.id == originBox.id)
    }

    @Test("Finds target across minor layout jitter via fallback center")
    func fallbackLookup() {
        let box = Hitbox(frame: CGRect(x: 100, y: 50, width: 30, height: 28), role: "AXButton", title: "Back")
        let grid = SpatialGrid(hitboxes: [box])
        let found = grid.findTarget(id: 99999, fallbackCenter: CGPoint(x: 115, y: 64))
        #expect(found?.id == box.id)
    }
}
