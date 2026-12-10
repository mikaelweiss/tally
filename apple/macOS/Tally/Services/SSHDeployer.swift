import Foundation
import TallyCore

struct SSHDeployConfig: Sendable {
    let host: String
    /// What people call this computer.
    let name: String
    let username: String
    let keyPath: String?
    let port: Int
    let serverPort: Int
}

enum SSHDeployStep: Int, CaseIterable, Sendable {
    case connect, copy, start, check
}

/// The server turned down the user name or SSH key.
struct SSHSignInError: LocalizedError {
    let host: String
    var errorDescription: String? { "Tally can’t sign in to \(host)." }
}

enum SSHDeployer {
    /// Deploys the bundled static tally-server binary matching the remote machine's OS/arch,
    /// sets up systemd --user (Linux) or launchd (macOS), and waits for /api/v1/health.
    static func deploy(config: SSHDeployConfig, progress: @Sendable (SSHDeployStep) -> Void) async throws -> URL {
        progress(.connect)
        let unameOut: String
        do {
            unameOut = try await runSSH(config: config, command: "uname -s && uname -m")
        } catch {
            throw SSHSignInError(host: config.name)
        }
        let lines = unameOut.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard lines.count >= 2 else {
            throw TallyUserError("Tally can’t be installed on \(config.name). Choose a Mac or a Linux computer.")
        }
        let goos = lines[0].contains("darwin") ? "darwin" : "linux"
        let goarch = (lines[1].contains("arm64") || lines[1].contains("aarch64")) ? "arm64" : "amd64"

        guard let binaryURL = Bundle.main.url(
            forResource: "tally-server-\(goos)-\(goarch)",
            withExtension: nil,
            subdirectory: "Binaries"
        ) else {
            throw TallyUserError("This copy of Tally can’t be installed on \(config.name). Update Tally and try again.")
        }

        progress(.copy)
        _ = try await runSSH(config: config, command: "mkdir -p ~/.local/bin ~/.local/share/tally")
        // Linux won't write over a program that's running, so the new one is moved into place.
        try await runSCP(config: config, localPath: binaryURL.path, remotePath: "~/.local/bin/tally-server.new")
        _ = try await runSSH(config: config, command: "chmod +x ~/.local/bin/tally-server.new && mv -f ~/.local/bin/tally-server.new ~/.local/bin/tally-server")

        progress(.start)
        if goos == "linux" {
            let unit = """
            [Unit]
            Description=Tally Time Tracker Server
            After=network.target

            [Service]
            ExecStart=%h/.local/bin/tally-server --mode=self-hosted --addr=:\(config.serverPort) --db=%h/.local/share/tally/tally.sqlite
            Restart=always
            RestartSec=3

            [Install]
            WantedBy=default.target
            """
            let cmd = """
            mkdir -p ~/.config/systemd/user && \
            cat <<'EOF' > ~/.config/systemd/user/tally.service
            \(unit)
            EOF
            systemctl --user daemon-reload && \
            systemctl --user enable --now tally.service && \
            systemctl --user restart tally.service && \
            (loginctl enable-linger 2>/dev/null || true)
            """
            _ = try await runSSH(config: config, command: cmd)
        } else {
            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
              <key>Label</key><string>org.weisssolutions.tally.server</string>
              <key>ProgramArguments</key>
              <array>
                <string>$HOME/.local/bin/tally-server</string>
                <string>--mode=self-hosted</string>
                <string>--addr=:\(config.serverPort)</string>
                <string>--db=$HOME/.local/share/tally/tally.sqlite</string>
              </array>
              <key>RunAtLoad</key><true/>
              <key>KeepAlive</key><true/>
            </dict>
            </plist>
            """
            let cmd = """
            mkdir -p ~/Library/LaunchAgents && \
            cat <<EOF > ~/Library/LaunchAgents/org.weisssolutions.tally.server.plist
            \(plist)
            EOF
            launchctl unload ~/Library/LaunchAgents/org.weisssolutions.tally.server.plist 2>/dev/null || true && \
            launchctl load -w ~/Library/LaunchAgents/org.weisssolutions.tally.server.plist
            """
            _ = try await runSSH(config: config, command: cmd)
        }

        guard let url = URL(string: "http://\(config.host):\(config.serverPort)") else {
            throw TallyUserError("That server address isn’t valid. Check it and try again.")
        }

        progress(.check)
        let api = TallyAPIClient(baseURL: url)
        for _ in 0..<10 {
            if let health = try? await api.health(), health.ok {
                return url
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw TallyUserError("Tally was installed, but this Mac can’t reach it. Check that \(config.name) allows connections on port \(config.serverPort).")
    }

    private static func sshBaseArgs(config: SSHDeployConfig) -> [String] {
        var args = [
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=10",
            "-p", "\(config.port)",
        ]
        if let key = config.keyPath, !key.isEmpty {
            args.append(contentsOf: ["-i", key])
        }
        return args
    }

    private static func target(config: SSHDeployConfig) -> String {
        config.username.isEmpty ? config.host : "\(config.username)@\(config.host)"
    }

    private static func runSSH(config: SSHDeployConfig, command: String) async throws -> String {
        try await Task.detached {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            proc.arguments = sshBaseArgs(config: config) + [target(config: config), command]
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            try proc.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            _ = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                throw TallyUserError("Tally couldn’t finish setting up \(config.name). Please try again.")
            }
            return String(decoding: outData, as: UTF8.self)
        }.value
    }

    private static func runSCP(config: SSHDeployConfig, localPath: String, remotePath: String) async throws {
        try await Task.detached {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/scp")
            var args = [
                "-o", "BatchMode=yes",
                "-o", "StrictHostKeyChecking=accept-new",
                "-P", "\(config.port)",
            ]
            if let key = config.keyPath, !key.isEmpty {
                args.append(contentsOf: ["-i", key])
            }
            args.append(contentsOf: [localPath, "\(target(config: config)):\(remotePath)"])
            proc.arguments = args
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                throw TallyUserError("Tally couldn’t copy itself to \(config.name). Check that it has free space and try again.")
            }
        }.value
    }
}
