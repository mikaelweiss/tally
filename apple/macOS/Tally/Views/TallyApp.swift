import AppKit
import Sparkle
import SwiftUI
import TallyCore

final class TallyAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppStore.shared.needsOnboarding {
            OnboardingWindowController.shared.show()
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@main
struct TallyApp: App {
    @NSApplicationDelegateAdaptor(TallyAppDelegate.self) private var appDelegate
    private let updaterController: SPUStandardUpdaterController
    private let store = AppStore.shared

    init() {
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.updaterController = controller
        MainWindowController.shared.configure(updater: controller.updater)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView()
                .environment(store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.activeTimer != nil ? "clock.fill" : "clock")
                if let label = store.menuBarLabel {
                    Text(label)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
