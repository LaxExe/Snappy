import AppKit
import Combine
import SnappyCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var coordinator: SnappyCoordinator
    let onOpenOnboarding: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header + Master Toggle
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Snappy")
                        .font(.headline)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(statusLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $coordinator.config.enabled)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }

            if !coordinator.isAccessibilityTrusted {
                Button {
                    onOpenOnboarding()
                } label: {
                    Label("Grant Accessibility Permission…", systemImage: "exclamationmark.triangle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }

            Divider()

            // Scan Scope
            VStack(alignment: .leading, spacing: 5) {
                Text("Scan Mode")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("Scan Mode", selection: $coordinator.config.scanScope) {
                    ForEach(ScanScope.allCases) { scope in
                        Text(scope.displayName).tag(scope)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Feel Presets
            VStack(alignment: .leading, spacing: 5) {
                Text("Feel Preset")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(SnapPreset.allCases) { preset in
                        Button(preset.displayName) {
                            coordinator.config.apply(preset: preset)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            // Sliders
            VStack(alignment: .leading, spacing: 8) {
                sliderRow(
                    title: "Pull Strength",
                    valueText: "\(Int(coordinator.config.pullStrength * 100))%",
                    value: $coordinator.config.pullStrength,
                    range: 0.1...0.9
                )
                sliderRow(
                    title: "Max Pull Range",
                    valueText: "\(Int(coordinator.config.maxPullRadius)) pt",
                    value: $coordinator.config.maxPullRadius,
                    range: 18...80
                )
                sliderRow(
                    title: "Sticky Hold",
                    valueText: coordinator.config.escapeDistance < 0.5
                        ? "Instant"
                        : "\(Int(coordinator.config.escapeDistance)) pt",
                    value: $coordinator.config.escapeDistance,
                    range: 0...16
                )
            }

            Divider()

            // Visuals & Bypass
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Highlight Snapped Target", isOn: $coordinator.config.showTargetHighlight)
                    .toggleStyle(.checkbox)
                Toggle("Show Debug Overlay HUD", isOn: $coordinator.config.showDebugOverlay)
                    .toggleStyle(.checkbox)

                HStack(alignment: .center) {
                    Text("Hold to Bypass")
                        .font(.callout)
                    Spacer()
                    Picker("", selection: $coordinator.config.bypassModifier) {
                        ForEach(BypassModifier.allCases) { mod in
                            Text(mod.displayName).tag(mod)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 125)
                }
            }
            .controlSize(.small)

            Divider()

            // Active App & Exclusion
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Active: \(coordinator.frontmostAppName)")
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("\(coordinator.lastHitboxCount) targets • \(String(format: "%.1f", coordinator.lastScanDurationMs)) ms")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if coordinator.frontmostBundleID != nil {
                    Button(coordinator.isCurrentAppExcluded ? "Re-enable" : "Exclude") {
                        coordinator.toggleExcludeCurrentApp()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Divider()

            // Footer
            HStack(alignment: .center) {
                Text("Toggle: ⌘⌥S")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Quit Snappy", action: onQuit)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 324)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var statusLine: String {
        if !coordinator.isAccessibilityTrusted {
            return "Needs Accessibility permission"
        }
        if !coordinator.config.enabled {
            return "Paused"
        }
        if coordinator.isCurrentAppExcluded {
            return "Excluded for \(coordinator.frontmostAppName)"
        }
        return coordinator.isEventTapRunning ? "Active (\(coordinator.currentPhase.rawValue))" : "Starting…"
    }

    private var statusColor: Color {
        if !coordinator.isAccessibilityTrusted { return .orange }
        if !coordinator.config.enabled || coordinator.isCurrentAppExcluded { return .secondary }
        return .green
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .controlSize(.small)
        }
    }
}

@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let hostingController: NSHostingController<MenuBarPopoverView>
    private let coordinator: SnappyCoordinator
    private var cancellables = Set<AnyCancellable>()

    init(
        coordinator: SnappyCoordinator,
        onOpenOnboarding: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem.isVisible = true

        let hosting = NSHostingController(
            rootView: MenuBarPopoverView(
                coordinator: coordinator,
                onOpenOnboarding: onOpenOnboarding,
                onQuit: onQuit
            )
        )
        hosting.sizingOptions = [.preferredContentSize]
        self.hostingController = hosting

        self.popover = NSPopover()
        self.popover.behavior = .transient
        self.popover.animates = true
        self.popover.contentViewController = hosting

        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.target = self
            button.action = #selector(togglePopover(_:))
            updateIcon()
        }

        coordinator.$config
            .combineLatest(coordinator.$isAccessibilityTrusted)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateIcon()
            }
            .store(in: &cancellables)
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        let symbolName: String
        if !coordinator.isAccessibilityTrusted {
            symbolName = "exclamationmark.triangle"
        } else if coordinator.config.enabled {
            symbolName = "scope"
        } else {
            symbolName = "cursorarrow"
        }
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Snappy")?
            .withSymbolConfiguration(symbolConfig)
        img?.isTemplate = true
        button.image = img
        button.alphaValue = coordinator.config.enabled ? 1.0 : 0.5
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            // Recompute exact fitting size right before showing so SwiftUI content never clips.
            let fitting = hostingController.view.fittingSize
            if fitting.width > 0 && fitting.height > 0 {
                popover.contentSize = fitting
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
