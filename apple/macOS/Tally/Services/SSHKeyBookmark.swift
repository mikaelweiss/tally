#if MAC_APP_STORE
    import AppKit

    /// The sandbox lets Tally read only the SSH key someone picks, so Tally keeps a bookmark to open it again later.
    @MainActor
    enum SSHKeyBookmark {
        private static let defaultsKey = "sshKeyBookmark"

        static var savedKey: URL? {
            guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
                return nil
            }
            if isStale {
                save(url)
            }
            return url
        }

        static func choose() -> URL? {
            let panel = NSOpenPanel()
            panel.directoryURL = realHome.appending(path: ".ssh", directoryHint: .isDirectory)
            panel.showsHiddenFiles = true
            panel.canChooseDirectories = false
            panel.message = String(localized: "Choose the private key you use to sign in to your server.")
            panel.prompt = String(localized: "Choose")
            guard panel.runModal() == .OK, let url = panel.url else { return nil }
            save(url)
            return url
        }

        private static func save(_ url: URL) {
            let started = url.startAccessingSecurityScopedResource()
            defer {
                if started {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            if let data = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(data, forKey: defaultsKey)
            }
        }

        /// Inside the sandbox, the home folder APIs return the app's container.
        private static var realHome: URL {
            guard let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir else {
                return FileManager.default.homeDirectoryForCurrentUser
            }
            return URL(filePath: String(cString: dir), directoryHint: .isDirectory)
        }
    }
#endif
