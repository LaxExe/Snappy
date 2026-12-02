import AppKit
import ApplicationServices
import Combine
import Foundation
import os
import SnappyCore

/// Non-isolated background worker owning the serial AX scanning queue so closures
/// dispatched to `com.snappy.axscanner` never inherit `@MainActor` isolation in Swift 6.
private final class BackgroundScanWorker: Sendable {
    private let queue = DispatchQueue(label: "com.snappy.axscanner", qos: .utility)
    private let scanner: AXScanner
    private let snapshotBox: AtomicSnapshot<HitboxSnapshot>
    private let generation = OSAllocatedUnfairLock<UInt64>(initialState: 0)

    init(scanner: AXScanner, snapshotBox: AtomicSnapshot<HitboxSnapshot>) {
        self.scanner = scanner
        self.snapshotBox = snapshotBox
    }

    func cancelPending() {
        generation.withLock { $0 &+= 1 }
    }

    func scheduleWindowScan(
        pid: pid_t,
        bundleID: String?,
        appName: String?,
        scope: ScanScope,
        delay: TimeInterval,
        onComplete: @escaping @Sendable (HitboxSnapshot) -> Void
    ) {
        let myGen = generation.withLock { g -> UInt64 in
            g &+= 1
            return g
        }
        let scanner = self.scanner
        let snapshotBox = self.snapshotBox
        let generation = self.generation

        let work: @Sendable () -> Void = {
            guard generation.withLock({ $0 }) == myGen else { return }
            let snapshot = scanner.scanFocusedWindow(
                pid: pid,
                bundleID: bundleID,
                appName: appName,
                scope: scope
            )
            guard generation.withLock({ $0 }) == myGen else { return }
            snapshotBox.write(snapshot)
            onComplete(snapshot)
        }

        if delay <= 0 {
            queue.async(execute: work)
        } else {
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    func scheduleDwellProbe(
        pid: pid_t,
        point: CGPoint,
        clipRect: CGRect?,
        onUpdated: @escaping @Sendable (HitboxSnapshot) -> Void
    ) {
        let scanner = self.scanner
        let snapshotBox = self.snapshotBox

        queue.async {
            let probed = scanner.probeNearCursor(pid: pid, point: point, clipRect: clipRect)
            guard !probed.isEmpty else { return }

            let current = snapshotBox.read()
            guard current.appPID == pid else { return }

            var merged = current.grid.hitboxes
            var existingIDs = Set(merged.map(\.id))
            var added = 0
            for box in probed where existingIDs.insert(box.id).inserted {
                merged.append(box)
                added += 1
            }
            guard added > 0 else { return }

            let updated = HitboxSnapshot(
                hitboxes: merged,
                appPID: current.appPID,
                appBundleID: current.appBundleID,
                appName: current.appName,
                windowFrame: current.windowFrame,
                scanDurationMs: current.scanDurationMs,
                timestamp: CFAbsoluteTimeGetCurrent()
            )
            snapshotBox.write(updated)
            onUpdated(updated)
        }
    }
}

/// Central app coordinator bridging NSWorkspace, AXObserver, background AXScanner,
/// real-time EventTapController, UserDefaults persistence, and SwiftUI menu bar UI.
@MainActor
final class SnappyCoordinator: ObservableObject {
    private static let configDefaultsKey = "com.snappy.config.v2"

    @Published var config: SnapConfig {
        didSet {
            configBox.write(config)
            persistConfig()
            overlayController.update(config: config)
            if oldValue.scanScope != config.scanScope || oldValue.enabled != config.enabled {
                scheduleScan(delay: 0.0)
            }
        }
    }

    @Published private(set) var isAccessibilityTrusted: Bool = false
    @Published private(set) var isEventTapRunning: Bool = false
    @Published private(set) var frontmostAppName: String = "None"
    @Published private(set) var frontmostBundleID: String?
    @Published private(set) var lastHitboxCount: Int = 0
    @Published private(set) var lastScanDurationMs: Double = 0
    @Published private(set) var currentPhase: SnapPhase = .free

    let overlayController: OverlayWindowController

    private let snapshotBox = AtomicSnapshot<HitboxSnapshot>(.empty)
    private let configBox: AtomicSnapshot<SnapConfig>
    private let frontmostBundleIDBox = AtomicSnapshot<String?>(nil)

    private let bridgeEnabler = AppBridgeEnabler()
    private let scanWorker: BackgroundScanWorker

    private var eventTapController: EventTapController?
    private var axObserverManager: AXObserverManager?
    private var hotkeyManager: HotkeyManager?

    private var frontmostPID: pid_t = 0
    private var permissionPollTimer: Timer?
    private var safetyRefreshTimer: Timer?
    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        let loaded = Self.loadPersistedConfig()
        self.config = loaded
        self.configBox = AtomicSnapshot(loaded)
        let scanner = AXScanner(bridgeEnabler: bridgeEnabler)
        self.scanWorker = BackgroundScanWorker(scanner: scanner, snapshotBox: snapshotBox)
        self.overlayController = OverlayWindowController()
        self.overlayController.update(config: loaded)
        self.isAccessibilityTrusted = AXIsProcessTrusted()
    }

    func start() {
        setupHotkey()
        setupWorkspaceObservers()
        setupAXObserver()
        refreshFrontmostApp()

        if checkPermissionsAndActivateIfReady() {
            scheduleScan(delay: 0.05)
        } else {
            startPermissionPolling()
        }

        // Low-frequency safety refresh timer that completely skips work when idle > 3s.
        safetyRefreshTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSafetyRefreshTick()
            }
        }
    }

    func stop() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
        safetyRefreshTimer?.invalidate()
        safetyRefreshTimer = nil
        scanWorker.cancelPending()
        hotkeyManager?.unregister()
        axObserverManager?.detach()
        eventTapController?.stop()
        isEventTapRunning = false

        for obs in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            NotificationCenter.default.removeObserver(obs)
        }
        workspaceObservers.removeAll()
    }

    // MARK: - Permissions

    @discardableResult
    func checkPermissionsAndActivateIfReady() -> Bool {
        let trusted = AXIsProcessTrusted()
        isAccessibilityTrusted = trusted
        guard trusted else { return false }

        permissionPollTimer?.invalidate()
        permissionPollTimer = nil

        if !isEventTapRunning {
            startEventTap()
        }
        return isEventTapRunning
    }

    func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        startPermissionPolling()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPermissionPolling()
    }

    private func startPermissionPolling() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.checkPermissionsAndActivateIfReady() {
                    self.scheduleScan(delay: 0.05)
                }
            }
        }
    }

    // MARK: - Controls

    func toggleEnabled() {
        config.enabled.toggle()
    }

    func toggleExcludeCurrentApp() {
        guard let bundleID = frontmostBundleID else { return }
        if config.excludedBundleIDs.contains(bundleID) {
            config.excludedBundleIDs.remove(bundleID)
        } else {
            config.excludedBundleIDs.insert(bundleID)
        }
    }

    var isCurrentAppExcluded: Bool {
        guard let bundleID = frontmostBundleID else { return false }
        return config.excludedBundleIDs.contains(bundleID)
    }

    // MARK: - Setup Internals

    private func setupHotkey() {
        let mgr = HotkeyManager { [weak self] in
            self?.toggleEnabled()
        }
        mgr.registerDefaultToggleShortcut()
        self.hotkeyManager = mgr
    }

    private func setupAXObserver() {
        axObserverManager = AXObserverManager { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let delay: TimeInterval = (notification == (kAXWindowMovedNotification as String)
                    || notification == (kAXWindowResizedNotification as String)) ? 0.15 : 0.05
                self.scheduleScan(delay: delay)
            }
        }
    }

    private func setupWorkspaceObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter

        let activateObs = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshFrontmostApp()
            }
        }

        let terminateObs = wsCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                let pid = app.processIdentifier
                Task { @MainActor [weak self] in
                    self?.bridgeEnabler.forget(pid: pid)
                }
            }
        }

        let screenObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.eventTapController?.refreshDisplayBounds()
                self?.overlayController.rebuildPanels()
                self?.scheduleScan(delay: 0.1)
            }
        }

        workspaceObservers = [activateObs, terminateObs, screenObs]
    }

    private func startEventTap() {
        let controller = EventTapController(
            snapshotBox: snapshotBox,
            configBox: configBox,
            frontmostBundleIDBox: frontmostBundleIDBox,
            onTelemetry: { [weak self] frame in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.currentPhase = frame.phase
                    self.overlayController.update(telemetry: frame)
                }
            },
            onScrollDetected: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.scheduleScan(delay: 0.20)
                }
            },
            onPointerDwellCandidate: { [weak self] point in
                Task { @MainActor [weak self] in
                    self?.runLocalDwellProbe(at: point)
                }
            }
        )

        if controller.start() {
            self.eventTapController = controller
            self.isEventTapRunning = true
        }
    }

    private func refreshFrontmostApp() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        // Ignore Snappy itself when clicking its menu bar popover so cached app state stays useful.
        if app.bundleIdentifier == Bundle.main.bundleIdentifier {
            return
        }

        frontmostPID = app.processIdentifier
        frontmostBundleID = app.bundleIdentifier
        frontmostAppName = app.localizedName ?? app.bundleIdentifier ?? "Unknown"
        frontmostBundleIDBox.write(frontmostBundleID)

        if isAccessibilityTrusted {
            axObserverManager?.attach(to: frontmostPID)
            scheduleScan(delay: 0.02)
        }
    }

    private func scheduleScan(delay: TimeInterval) {
        scanWorker.cancelPending()

        guard isAccessibilityTrusted, config.enabled, frontmostPID > 0 else {
            let empty = HitboxSnapshot.empty
            snapshotBox.write(empty)
            lastHitboxCount = 0
            overlayController.update(snapshot: empty)
            return
        }

        if let bid = frontmostBundleID, config.excludedBundleIDs.contains(bid) {
            let empty = HitboxSnapshot(hitboxes: [], appPID: frontmostPID, appBundleID: bid, appName: frontmostAppName)
            snapshotBox.write(empty)
            lastHitboxCount = 0
            overlayController.update(snapshot: empty)
            return
        }

        scanWorker.scheduleWindowScan(
            pid: frontmostPID,
            bundleID: frontmostBundleID,
            appName: frontmostAppName,
            scope: config.scanScope,
            delay: delay
        ) { [weak self] snapshot in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastHitboxCount = snapshot.count
                self.lastScanDurationMs = snapshot.scanDurationMs
                self.overlayController.update(snapshot: snapshot)
            }
        }
    }

    private func runLocalDwellProbe(at point: CGPoint) {
        guard isAccessibilityTrusted, config.enabled, config.scanScope == .focusedWindow else { return }
        let pid = frontmostPID
        guard pid > 0 else { return }
        if let bid = frontmostBundleID, config.excludedBundleIDs.contains(bid) { return }

        let clip = snapshotBox.read().windowFrame
        scanWorker.scheduleDwellProbe(pid: pid, point: point, clipRect: clip) { [weak self] updated in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastHitboxCount = updated.count
                self.overlayController.update(snapshot: updated)
            }
        }
    }

    private func handleSafetyRefreshTick() {
        guard isAccessibilityTrusted, config.enabled else { return }
        // Zero background work when idle > 3s.
        guard let tap = eventTapController, tap.secondsSinceLastPointerMove < 3.0 else {
            return
        }
        scheduleScan(delay: 0.0)
    }

    // MARK: - Persistence

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
        }
    }

    private static func loadPersistedConfig() -> SnapConfig {
        guard let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
              let decoded = try? JSONDecoder().decode(SnapConfig.self, from: data) else {
            return SnapConfig()
        }
        return decoded
    }
}
