import Foundation
import Security

enum KeychainStore {
    private static let service = "org.weisssolutions.tally"

    #if DEBUG
        /// Copies run with their own data folder keep sign-ins there, because macOS asks for a password each time a rebuilt app reads the Keychain.
        private static var testTokens: UserDefaults? {
            guard let folder = ProcessInfo.processInfo.environment["TALLY_DATA_DIR"] else { return nil }
            return UserDefaults(suiteName: "\(folder)/sign-ins")
        }
    #endif

    static func saveToken(_ token: String, forWorkspace workspaceID: String) {
        #if DEBUG
            if let testTokens {
                return testTokens.set(token, forKey: workspaceID)
            }
        #endif
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: workspaceID,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }

    static func loadToken(forWorkspace workspaceID: String) -> String? {
        #if DEBUG
            if let testTokens {
                return testTokens.string(forKey: workspaceID)
            }
        #endif
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: workspaceID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func deleteToken(forWorkspace workspaceID: String) {
        #if DEBUG
            if let testTokens {
                return testTokens.removeObject(forKey: workspaceID)
            }
        #endif
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: workspaceID,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
