import AppKit
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var coordinator: SnappyCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "scope")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Snappy")
                        .font(.title2.bold())
                    Text("iPadOS-style magnetic cursor for macOS")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: coordinator.isAccessibilityTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(coordinator.isAccessibilityTrusted ? .green : .orange)
                    Text("Accessibility Permission")
                        .font(.headline)
                    Spacer()
                    Text(coordinator.isAccessibilityTrusted ? "Granted" : "Required")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(coordinator.isAccessibilityTrusted ? .green : .orange)
                }

                Text("Snappy needs Accessibility access to read button positions in the frontmost window and gently guide your pointer onto clickable targets. Nothing leaves your Mac.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("Request Access") {
                        coordinator.requestAccessibilityPermission()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(coordinator.isAccessibilityTrusted)

                    Button("Open System Settings") {
                        coordinator.openAccessibilitySettings()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            if coordinator.isAccessibilityTrusted {
                HStack {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.green)
                    Text("Snappy is active! Try moving toward Safari's Back button.")
                        .font(.callout.weight(.medium))
                }
            } else {
                Text("Waiting for permission… Snappy activates automatically as soon as you toggle it on in System Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?
    private let coordinator: SnappyCoordinator

    init(coordinator: SnappyCoordinator) {
        self.coordinator = coordinator
    }

    func show() {
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: OnboardingView(coordinator: coordinator))
        let win = NSWindow(contentViewController: hosting)
        win.title = "Snappy Setup"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func close() {
        window?.close()
    }
}
