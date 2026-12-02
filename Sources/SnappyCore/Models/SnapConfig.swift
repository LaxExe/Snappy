import Foundation

public enum BypassModifier: String, Codable, Sendable, CaseIterable, Identifiable {
    case option
    case shift
    case control
    case none

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .option: return "Option (⌥)"
        case .shift: return "Shift (⇧)"
        case .control: return "Control (⌃)"
        case .none: return "None"
        }
    }
}

public enum SnapPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case subtle
    case balanced
    case strong

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .subtle: return "Subtle"
        case .balanced: return "Balanced"
        case .strong: return "Strong"
        }
    }
}

public enum ScanScope: String, Codable, Sendable, CaseIterable, Identifiable {
    case safariToolbarPrototype
    case focusedWindow

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .safariToolbarPrototype: return "Safari Toolbar (M1)"
        case .focusedWindow: return "Focused Window (All Apps)"
        }
    }
}

/// Tunable parameters governing magnetic pull, snap settle, instant release, and UX toggles.
public struct SnapConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var scanScope: ScanScope

    // Pull field physics
    public var pullStrength: Double
    public var basePullRadius: Double
    public var sizeScaleFactor: Double
    public var minPullRadius: Double
    public var maxPullRadius: Double
    public var minApproachCosine: Double

    // Speed gating (points per second)
    public var slowSpeed: Double
    public var maxTravelSpeed: Double

    // Snap & instant escape
    public var lockThreshold: Double
    public var lockMaxSpeed: Double
    public var microParallaxFactor: Double
    /// How much hand travel (in points) is tolerated before releasing a snapped target.
    /// Default is `0.0` (instant release on the slightest movement, zero resistance).
    public var escapeDistance: Double
    public var flickEscapeSpeed: Double
    public var releaseCooldown: TimeInterval
    public var scrollSuspendDuration: TimeInterval

    // Visuals & UX
    public var showTargetHighlight: Bool
    public var showDebugOverlay: Bool
    public var bypassModifier: BypassModifier
    public var excludedBundleIDs: Set<String>

    public static let defaultExcludedBundleIDs: Set<String> = [
        "com.figma.Desktop",
        "com.adobe.Photoshop",
        "com.adobe.illustrator",
        "org.blenderfoundation.blender",
        "com.bohemiancoding.sketch3"
    ]

    public init(
        enabled: Bool = true,
        scanScope: ScanScope = .focusedWindow,
        pullStrength: Double = 0.50,
        basePullRadius: Double = 14.0,
        sizeScaleFactor: Double = 0.35,
        minPullRadius: Double = 18.0,
        maxPullRadius: Double = 50.0,
        minApproachCosine: Double = 0.45,
        slowSpeed: Double = 420.0,
        maxTravelSpeed: Double = 1250.0,
        lockThreshold: Double = 5.0,
        lockMaxSpeed: Double = 480.0,
        microParallaxFactor: Double = 0.25,
        escapeDistance: Double = 0.0,
        flickEscapeSpeed: Double = 220.0,
        releaseCooldown: TimeInterval = 0.18,
        scrollSuspendDuration: TimeInterval = 0.18,
        showTargetHighlight: Bool = true,
        showDebugOverlay: Bool = false,
        bypassModifier: BypassModifier = .option,
        excludedBundleIDs: Set<String> = SnapConfig.defaultExcludedBundleIDs
    ) {
        self.enabled = enabled
        self.scanScope = scanScope
        self.pullStrength = pullStrength
        self.basePullRadius = basePullRadius
        self.sizeScaleFactor = sizeScaleFactor
        self.minPullRadius = minPullRadius
        self.maxPullRadius = maxPullRadius
        self.minApproachCosine = minApproachCosine
        self.slowSpeed = slowSpeed
        self.maxTravelSpeed = maxTravelSpeed
        self.lockThreshold = lockThreshold
        self.lockMaxSpeed = lockMaxSpeed
        self.microParallaxFactor = microParallaxFactor
        self.escapeDistance = escapeDistance
        self.flickEscapeSpeed = flickEscapeSpeed
        self.releaseCooldown = releaseCooldown
        self.scrollSuspendDuration = scrollSuspendDuration
        self.showTargetHighlight = showTargetHighlight
        self.showDebugOverlay = showDebugOverlay
        self.bypassModifier = bypassModifier
        self.excludedBundleIDs = excludedBundleIDs
    }

    public static func preset(_ preset: SnapPreset) -> SnapConfig {
        switch preset {
        case .subtle:
            return SnapConfig(
                pullStrength: 0.32,
                basePullRadius: 10.0,
                sizeScaleFactor: 0.28,
                minPullRadius: 14.0,
                maxPullRadius: 36.0,
                escapeDistance: 0.0
            )
        case .balanced:
            return SnapConfig()
        case .strong:
            return SnapConfig(
                pullStrength: 0.72,
                basePullRadius: 18.0,
                sizeScaleFactor: 0.42,
                minPullRadius: 22.0,
                maxPullRadius: 64.0,
                escapeDistance: 3.0
            )
        }
    }

    public mutating func apply(preset: SnapPreset) {
        let p = Self.preset(preset)
        pullStrength = p.pullStrength
        basePullRadius = p.basePullRadius
        sizeScaleFactor = p.sizeScaleFactor
        minPullRadius = p.minPullRadius
        maxPullRadius = p.maxPullRadius
        escapeDistance = p.escapeDistance
    }
}
