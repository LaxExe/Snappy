import CoreGraphics
import Foundation

/// Pure coordinate conversions between Quartz Global Display Space
/// (origin top-left of primary screen, +Y down, used by CGEvent & AXUIElement)
/// and Cocoa Global Space (origin bottom-left of primary screen, +Y up, used by AppKit).
public enum ScreenGeometry {
    /// Returns the height in points of the primary display (display ID 0 / main).
    public static func primaryDisplayHeight() -> CGFloat {
        CGDisplayBounds(CGMainDisplayID()).height
    }

    /// Returns the union bounds of all active displays in Quartz global coordinates.
    public static func allDisplayBoundsQuartz() -> [CGRect] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return [CGDisplayBounds(CGMainDisplayID())]
        }
        return displays.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
    }

    /// Converts a point from Quartz global coordinates to Cocoa global coordinates.
    public static func quartzPointToCocoa(
        _ point: CGPoint,
        primaryScreenHeight: CGFloat
    ) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Converts a point from Cocoa global coordinates to Quartz global coordinates.
    public static func cocoaPointToQuartz(
        _ point: CGPoint,
        primaryScreenHeight: CGFloat
    ) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }

    /// Converts a rectangle from Quartz global coordinates to Cocoa global coordinates.
    public static func quartzRectToCocoa(
        _ rect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts a rectangle from Cocoa global coordinates to Quartz global coordinates.
    public static func cocoaRectToQuartz(
        _ rect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Clamps a Quartz point to stay inside the nearest active display rect.
    public static func clampToDisplays(_ point: CGPoint, displays: [CGRect]) -> CGPoint {
        guard !displays.isEmpty else { return point }
        for display in displays where display.contains(point) {
            return point
        }
        var bestPoint = point
        var bestDistSq = Double.greatestFiniteMagnitude
        for display in displays {
            let maxX = max(display.minX, display.maxX - 1.0)
            let maxY = max(display.minY, display.maxY - 1.0)
            let cx = min(max(point.x, display.minX), maxX)
            let cy = min(max(point.y, display.minY), maxY)
            let dx = Double(point.x - cx)
            let dy = Double(point.y - cy)
            let distSq = dx * dx + dy * dy
            if distSq < bestDistSq {
                bestDistSq = distSq
                bestPoint = CGPoint(x: cx, y: cy)
            }
        }
        return bestPoint
    }
}
