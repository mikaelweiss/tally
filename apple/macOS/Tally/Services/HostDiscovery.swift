import Foundation
import Observation

struct DiscoveredHost: Identifiable, Hashable, Sendable {
    enum Source: String, Sendable {
        case local = "This Mac"
        case tailscale = "Tailscale"
        case sshConfig = "SSH settings"
    }

    var id: String { "\(source.rawValue):\(address)" }
    let name: String
    let address: String
    let source: Source
    let osHint: String
}

struct SSHKeyFile: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let path: String
}

@MainActor
@Observable
final class HostDiscovery {
    var hosts: [DiscoveredHost] = []
    var sshKeys: [SSHKeyFile] = []
    var isScanning = false

    func startDiscovery() {
        isScanning = true
        sshKeys = Self.scanSSHKeys()
        let sshConfigHosts = Self.parseSSHConfigHosts()
        hosts = sshConfigHosts

        Task {
            let peers = await Self.discoverTailscalePeers()
            var combined = peers
            for h in sshConfigHosts where !combined.contains(where: { $0.address == h.address }) {
                combined.append(h)
            }
            self.hosts = combined
            self.isScanning = false
        }
    }

    static func scanSSHKeys() -> [SSHKeyFile] {
        let sshDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        guard let urls = try? FileManager.default.contentsOfDirectory(at: sshDir, includingPropertiesForKeys: nil) else {
            return []
        }
        let ignored: Set<String> = ["known_hosts", "known_hosts.old", "authorized_keys", "config"]
        return urls.compactMap { url -> SSHKeyFile? in
            let name = url.lastPathComponent
            guard !name.hasSuffix(".pub"), !name.hasPrefix("."), !ignored.contains(name) else { return nil }
            guard let handle = try? FileHandle(forReadingFrom: url),
                  let head = try? handle.read(upToCount: 40),
                  let text = String(data: head, encoding: .utf8),
                  text.contains("PRIVATE KEY") else { return nil }
            return SSHKeyFile(name: name, path: url.path)
        }.sorted { $0.name < $1.name }
    }

    static func parseSSHConfigHosts() -> [DiscoveredHost] {
        let cfgURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let content = try? String(contentsOf: cfgURL, encoding: .utf8) else { return [] }
        var found: [DiscoveredHost] = []
        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.lowercased().hasPrefix("host ") {
                let alias = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if !alias.isEmpty && !alias.contains("*") && !alias.contains("?") {
                    found.append(DiscoveredHost(name: alias, address: alias, source: .sshConfig, osHint: "SSH"))
                }
            }
        }
        return found
    }

    private static func discoverTailscalePeers() async -> [DiscoveredHost] {
        await Task.detached {
            let candidates = [
                "/usr/local/bin/tailscale",
                "/opt/homebrew/bin/tailscale",
                "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
            ]
            guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return []
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = ["status", "--json"]
            let outPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = Pipe()
            do {
                try proc.run()
                let data = outPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { return [] }
                return parseTailscaleJSON(data)
            } catch {
                return []
            }
        }.value
    }

    nonisolated private static func parseTailscaleJSON(_ data: Data) -> [DiscoveredHost] {
        struct Status: Decodable {
            struct Peer: Decodable {
                let HostName: String?
                let DNSName: String?
                let TailscaleIPs: [String]?
                let OS: String?
                let Online: Bool?
            }
            let Peer: [String: Peer]?
        }
        guard let status = try? JSONDecoder().decode(Status.self, from: data),
              let peers = status.Peer else { return [] }
        return peers.values.compactMap { peer -> DiscoveredHost? in
            guard peer.Online == true else { return nil }
            let os = (peer.OS ?? "").lowercased()
            guard os == "linux" || os == "macos" else { return nil }
            let ip = peer.TailscaleIPs?.first ?? peer.DNSName?.trimmingCharacters(in: CharacterSet(charactersIn: ".")) ?? ""
            guard !ip.isEmpty else { return nil }
            return DiscoveredHost(
                name: peer.HostName ?? ip,
                address: ip,
                source: .tailscale,
                osHint: os == "macos" ? "macOS" : "Linux"
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
