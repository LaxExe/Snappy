import CoreGraphics
import Testing
@testable import SnappyCore

@Suite("ScreenGeometry Tests")
struct ScreenGeometryTests {
    @Test("Quartz to Cocoa rect round-trips cleanly on primary display")
    func primaryDisplayRoundTrip() {
        let primaryHeight: CGFloat = 900
        let quartzRect = CGRect(x: 100, y: 40, width: 32, height: 28)

        let cocoaRect = ScreenGeometry.quartzRectToCocoa(quartzRect, primaryScreenHeight: primaryHeight)
        #expect(cocoaRect == CGRect(x: 100, y: 832, width: 32, height: 28))

        let backToQuartz = ScreenGeometry.cocoaRectToQuartz(cocoaRect, primaryScreenHeight: primaryHeight)
        #expect(backToQuartz == quartzRect)
    }

    @Test("Negative coordinates on secondary displays above/left of primary convert accurately")
    func negativeMultiDisplayCoordinates() {
        let primaryHeight: CGFloat = 1080
        // Secondary monitor positioned left (-1920..0) and above (-1080..0)
        let quartzRect = CGRect(x: -500, y: -200, width: 100, height: 50)
        let cocoaRect = ScreenGeometry.quartzRectToCocoa(quartzRect, primaryScreenHeight: primaryHeight)
        #expect(cocoaRect == CGRect(x: -500, y: 1230, width: 100, height: 50))
        #expect(ScreenGeometry.cocoaRectToQuartz(cocoaRect, primaryScreenHeight: primaryHeight) == quartzRect)
    }

    @Test("Clamping keeps warp target inside active displays")
    func clampsOutsidePoints() {
        let displays = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        ]
        let clampedRight = ScreenGeometry.clampToDisplays(CGPoint(x: 1500, y: 500), displays: displays)
        #expect(clampedRight == CGPoint(x: 1439, y: 500))

        let clampedInsideLeft = ScreenGeometry.clampToDisplays(CGPoint(x: -400, y: 200), displays: displays)
        #expect(clampedInsideLeft == CGPoint(x: -400, y: 200))
    }
}
