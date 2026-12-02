import CoreGraphics
import Foundation

/// An interactive UI element hitbox in Quartz global display coordinates
/// (origin at top-left of primary display, +Y downward, in points).
public struct Hitbox: Sendable, Hashable, Identifiable {
    public let id: UInt64
    public let frame: CGRect
    public let role: String
    public let subrole: String?
    public let title: String?
    public let priorityWeight: Double
    public let isToolbarItem: Bool

    public init(
        id: UInt64? = nil,
        frame: CGRect,
        role: String,
        subrole: String? = nil,
        title: String? = nil,
        priorityWeight: Double = 1.0,
        isToolbarItem: Bool = false
    ) {
        self.frame = frame
        self.role = role
        self.subrole = subrole
        self.title = title
        self.priorityWeight = priorityWeight
        self.isToolbarItem = isToolbarItem
        self.id = id ?? Self.makeStableID(
            frame: frame,
            role: role,
            subrole: subrole,
            title: title
        )
    }

    public var center: CGPoint {
        CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Quantized hash so minor 1-2pt layout jitter across scans preserves target identity.
    public static func makeStableID(
        frame: CGRect,
        role: String,
        subrole: String?,
        title: String?
    ) -> UInt64 {
        var hash: UInt64 = 14695981039346656037 // FNV-1a 64-bit offset basis
        @inline(__always)
        func mix(_ value: UInt64) {
            hash ^= value
            hash &*= 1099511628211
        }
        @inline(__always)
        func mixString(_ string: String) {
            for byte in string.utf8 {
                mix(UInt64(byte))
            }
            mix(0xFF)
        }

        mixString(role)
        if let subrole { mixString(subrole) }
        if let title, !title.isEmpty { mixString(title) }

        // Bucket to 4pt grid so tiny coordinate wobble does not flicker target IDs.
        let qx = Int64(floor(frame.origin.x / 4.0))
        let qy = Int64(floor(frame.origin.y / 4.0))
        let qw = Int64(floor(frame.size.width / 4.0))
        let qh = Int64(floor(frame.size.height / 4.0))
        mix(UInt64(bitPattern: qx))
        mix(UInt64(bitPattern: qy))
        mix(UInt64(bitPattern: qw))
        mix(UInt64(bitPattern: qh))
        return hash
    }
}
