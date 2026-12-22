#if !MAC_APP_STORE
    import Sparkle
#endif

/// Updates the copy of Tally downloaded from the website. The App Store updates its own copy, so there `shared` is nil.
@MainActor
final class AppUpdater {
    #if MAC_APP_STORE
        static let shared: AppUpdater? = nil

        func checkForUpdates() {}
        var updatesAutomatically = false
    #else
        static let shared: AppUpdater? = AppUpdater()

        private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        private var updater: SPUUpdater {
            controller.updater
        }

        func checkForUpdates() {
            updater.checkForUpdates()
        }

        var updatesAutomatically: Bool {
            get { updater.automaticallyDownloadsUpdates }
            set {
                updater.automaticallyChecksForUpdates = newValue || updater.automaticallyChecksForUpdates
                updater.automaticallyDownloadsUpdates = newValue
            }
        }
    #endif
}
