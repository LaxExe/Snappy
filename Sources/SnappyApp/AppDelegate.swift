import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: SnappyCoordinator?
    private var menuBarController: MenuBarController?
    private var onboardingController: OnboardingWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run purely as a menu bar utility (no Dock icon).
        NSApp.setActivationPolicy(.accessory)

        let coordinator = SnappyCoordinator()
        let onboarding = OnboardingWindowController(coordinator: coordinator)
        let menuBar = MenuBarController(
            coordinator: coordinator,
            onOpenOnboarding: { [weak onboarding] in
                onboarding?.show()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )

        self.coordinator = coordinator
        self.onboardingController = onboarding
        self.menuBarController = menuBar

        coordinator.start()

        if !coordinator.isAccessibilityTrusted {
            onboarding.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }
}
