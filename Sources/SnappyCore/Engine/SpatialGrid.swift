import CoreGraphics
import Foundation
import os

/// Uniform 2D spatial hash grid in Quartz coordinates for O(1) nearby hitbox lookup.
/// Properly handles negative coordinates from multi-display layouts.
public struct SpatialGrid: Sendable {
    private struct CellKey: Hashable, Sendable {
        let x: Int
        let y: Int
    }

    public let cellSize: CGFloat
    public let hitboxes: [Hitbox]
    private let cells: [CellKey: [Int]]

    public init(hitboxes: [Hitbox], cellSize: CGFloat = 64.0) {
        self.cellSize = max(cellSize, 8.0)
        self.hitboxes = hitboxes
        var map: [CellKey: [Int]] = [:]
        map.reserveCapacity(hitboxes.count * 2)

        for (index, box) in hitboxes.enumerated() {
            let minCX = Int(floor(box.frame.minX / self.cellSize))
            let maxCX = Int(floor(box.frame.maxX / self.cellSize))
            let minCY = Int(floor(box.frame.minY / self.cellSize))
            let maxCY = Int(floor(box.frame.maxY / self.cellSize))

            for cy in minCY...maxCY {
                for cx in minCX...maxCX {
                    map[CellKey(x: cx, y: cy), default: []].append(index)
                }
            }
        }
        self.cells = map
    }

    public static let empty = SpatialGrid(hitboxes: [])

    /// Returns all hitboxes whose bounding boxes intersect the query square `[point ± radius]`.
    public func query(near point: CGPoint, radius: CGFloat) -> [Hitbox] {
        guard !hitboxes.isEmpty else { return [] }
        let r = max(radius, 0)
        let minCX = Int(floor((point.x - r) / cellSize))
        let maxCX = Int(floor((point.x + r) / cellSize))
        let minCY = Int(floor((point.y - r) / cellSize))
        let maxCY = Int(floor((point.y + r) / cellSize))

        var seenIndices = Set<Int>()
        var results: [Hitbox] = []
        results.reserveCapacity(16)

        for cy in minCY...maxCY {
            for cx in minCX...maxCX {
                guard let bucket = cells[CellKey(x: cx, y: cy)] else { continue }
                for idx in bucket where seenIndices.insert(idx).inserted {
                    results.append(hitboxes[idx])
                }
            }
        }
        return results
    }

    /// Finds a hitbox matching `id`, or falling back to one whose frame contains `fallbackCenter`.
    public func findTarget(id: UInt64, fallbackCenter: CGPoint) -> Hitbox? {
        let nearby = query(near: fallbackCenter, radius: 12.0)
        if let exact = nearby.first(where: { $0.id == id }) {
            return exact
        }
        return nearby.first(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(fallbackCenter) })
    }
}

/// Immutable snapshot swapped atomically between the background AX scanner and the real-time event tap.
public struct HitboxSnapshot: Sendable {
    public let grid: SpatialGrid
    public let appPID: pid_t
    public let appBundleID: String?
    public let appName: String?
    public let windowFrame: CGRect?
    public let scanDurationMs: Double
    public let timestamp: TimeInterval

    public init(
        hitboxes: [Hitbox],
        appPID: pid_t = 0,
        appBundleID: String? = nil,
        appName: String? = nil,
        windowFrame: CGRect? = nil,
        scanDurationMs: Double = 0,
        timestamp: TimeInterval = 0
    ) {
        self.grid = SpatialGrid(hitboxes: hitboxes)
        self.appPID = appPID
        self.appBundleID = appBundleID
        self.appName = appName
        self.windowFrame = windowFrame
        self.scanDurationMs = scanDurationMs
        self.timestamp = timestamp
    }

    public static let empty = HitboxSnapshot(hitboxes: [])

    public var count: Int { grid.hitboxes.count }
}

/// Thread-safe, low-contention atomic holder backed by `OSAllocatedUnfairLock`.
public final class AtomicSnapshot<Value: Sendable>: Sendable {
    private let lock: OSAllocatedUnfairLock<Value>

    public init(_ initialValue: Value) {
        self.lock = OSAllocatedUnfairLock(initialState: initialValue)
    }

    public func read() -> Value {
        lock.withLock { $0 }
    }

    public func write(_ newValue: Value) {
        lock.withLock { $0 = newValue }
    }

    public func modify(_ body: @Sendable (inout Value) -> Void) {
        lock.withLock(body)
    }
}
