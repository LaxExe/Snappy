import CoreGraphics
import Foundation

public struct PointerModifiers: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let shift = PointerModifiers(rawValue: 1 << 0)
    public static let control = PointerModifiers(rawValue: 1 << 1)
    public static let option = PointerModifiers(rawValue: 1 << 2)
    public static let command = PointerModifiers(rawValue: 1 << 3)

    public init(cgFlags: CGEventFlags) {
        var result: PointerModifiers = []
        if cgFlags.contains(.maskShift) { result.insert(.shift) }
        if cgFlags.contains(.maskControl) { result.insert(.control) }
        if cgFlags.contains(.maskAlternate) { result.insert(.option) }
        if cgFlags.contains(.maskCommand) { result.insert(.command) }
        self = result
    }

    public func matches(_ bypass: BypassModifier) -> Bool {
        switch bypass {
        case .option: return contains(.option)
        case .shift: return contains(.shift)
        case .control: return contains(.control)
        case .none: return false
        }
    }
}

/// A single mouse movement sample fed into `SnapStateMachine`.
public struct PointerSample: Sendable, Equatable {
    /// Current cursor position in Quartz global coordinates (points, top-left origin).
    public let position: CGPoint
    /// Raw hardware movement delta reported by HID/CGEvent.
    public let rawDelta: CGVector
    /// Monotonic timestamp in seconds.
    public let timestamp: TimeInterval
    /// Whether any mouse button is currently pressed (dragging).
    public let buttonsPressed: Bool
    /// Active keyboard modifier flags.
    public let modifiers: PointerModifiers

    public init(
        position: CGPoint,
        rawDelta: CGVector,
        timestamp: TimeInterval,
        buttonsPressed: Bool = false,
        modifiers: PointerModifiers = []
    ) {
        self.position = position
        self.rawDelta = rawDelta
        self.timestamp = timestamp
        self.buttonsPressed = buttonsPressed
        self.modifiers = modifiers
    }
}
