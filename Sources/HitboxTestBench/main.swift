import AppKit
import SwiftUI

struct HitboxTestBenchView: View {
    @State private var lastClicked = "None"
    @State private var selectedTab = 0
    @State private var notes = "Type or select text here to verify snapping suspends smoothly during dragging and text editing."

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Mock Browser Toolbar
            HStack(spacing: 8) {
                Button { lastClicked = "Back" } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Back")
                .accessibilityLabel("Back")

                Button { lastClicked = "Forward" } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Forward")
                .accessibilityLabel("Forward")

                Button { lastClicked = "Reload" } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload")
                .accessibilityLabel("Reload")

                Spacer()
                Text("Last clicked: \(lastClicked)")
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            // Wide Tabs Row
            VStack(alignment: .leading, spacing: 6) {
                Text("Wide Tabs (220×30)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { idx in
                        Button("Tab \(idx + 1) — Wide Target") {
                            selectedTab = idx
                            lastClicked = "Tab \(idx + 1)"
                        }
                        .frame(width: 200, height: 30)
                        .buttonStyle(.bordered)
                        .tint(selectedTab == idx ? .accentColor : .secondary)
                    }
                }
            }

            // Tiny Closely-Packed Buttons (2pt gap)
            VStack(alignment: .leading, spacing: 6) {
                Text("Tightly Packed Small Icons (24×24, 4pt gap)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(["star", "heart", "bookmark", "flag", "bell", "gear", "trash", "square.and.arrow.up"], id: \.self) { sym in
                        Button {
                            lastClicked = sym
                        } label: {
                            Image(systemName: sym)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            // Scrollable List + Text Area
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scrollable List (Scroll Suspension Test)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(1...25, id: \.self) { row in
                                Button("Action Row #\(row)") {
                                    lastClicked = "Row #\(row)"
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(4)
                    }
                    .frame(height: 180)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Text Editor (Drag & Caret Test)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $notes)
                        .font(.body)
                        .frame(height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color.secondary.opacity(0.25))
                        )
                }
            }
        }
        .padding(20)
        .frame(width: 680, height: 480)
    }
}

@MainActor
final class TestBenchDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let hosting = NSHostingController(rootView: HitboxTestBenchView())
        let win = NSWindow(contentViewController: hosting)
        win.title = "Snappy Hitbox Test Bench"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = TestBenchDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) {
        app.run()
    }
}
