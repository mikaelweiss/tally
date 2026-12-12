import AppKit
import SwiftUI
import TallyCore
import TallyUI

final class TallyAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppStore.shared.needsOnboarding {
            SetupWindowController.shared.show()
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let invite = urls.lazy.compactMap({ InviteLink($0.absoluteString) }).first {
            SetupWindowController.shared.show(invite: invite)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            if AppStore.shared.needsOnboarding {
                SetupWindowController.shared.show()
            } else {
                MainWindowController.shared.show()
            }
        }
        return true
    }
}

@main
struct TallyApp: App {
    @NSApplicationDelegateAdaptor(TallyAppDelegate.self) private var appDelegate
    private let store = AppStore.shared

    init() {
        // Scheduled update checks run only once the updater exists.
        _ = AppUpdater.shared
    }

    private func showAbout() {
        let site = NSAttributedString(string: TallyCloud.url.host() ?? "", attributes: [
            .link: TallyCloud.url, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: site])
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(store)
        } label: {
            HStack(spacing: 4) {
                Image(nsImage: .tallyMenuBar)
                if let label = store.menuBarLabel {
                    Text(label)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Tally", action: showAbout)
                if let updater = AppUpdater.shared {
                    Button("Check for Updates…") { updater.checkForUpdates() }
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsWindowController.shared.show() }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Link("Tally Website", destination: TallyCloud.url)
                Link("Privacy Policy", destination: TallyCloud.privacy)
                Link("Terms of Service", destination: TallyCloud.terms)
                Link("Source Code", destination: URL(string: "https://github.com/mikaelweiss/tally")!)
            }
        }
    }
}
