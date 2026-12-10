import Foundation
import TallyCore

struct SSHDeployConfig: Sendable {
    let host: String
    let username: String
    let keyPath: String?
    let port: Int
    let serverPort: Int
}

enum SSHDeployer {
    /// Deploys the bundled static tally-server binary matching the remote machine's OS/arch,
    /// sets up systemd --user (Linux) or launchd (macOS), and waits for /api/v1/health.
    static func deploy(config: SSHDeployConfig, progress: @Sendable (String) -> Void) async throws -> URL {
        progress("Connecting to \(config.host)…")
        let unameOut = try await runSSH(config: config, command: "uname -s && uname -m")
        let lines = unameOut.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        guard lines.count >= 2 else {
            throw TallyUserError("Could not detect the operating system on \(config.host). Check your SSH access.")
        }
        let goos = lines[0].contains("darwin") ? "darwin" : "linux"
        let goarch = (lines[1].contains("arm64") || lines[1].contains("aarch64")) ? "arm64" : "amd64"

        guard let binaryURL = Bundle.main.url(
            forResource: "tally-server-\(goos)-\(goarch)",
            withExtension: nil,
            subdirectory: "Binaries"
        ) else {
            throw TallyUserError("This build does not include a server binary for \(goos)/\(goarch).")
        }

        progress("Copying tally-server (\(goos)/\(goarch))…")
        _ = try await runSSH(config: config, command: "mkdir -p ~/.local/bin ~/.local/share/tally")
        try await runSCP(config: config, localPath: binaryURL.path, remotePath: "~/.local/bin/tally-server")
        _ = try await runSSH(config: config, command: "chmod +x ~/.local/bin/tally-server")

        progress("Starting Tally server service…")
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
            systemctl --user restart tally.service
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
            throw TallyUserError("Could not build server URL for \(config.host).")
        }

        progress("Verifying server health…")
        let api = TallyAPIClient(baseURL: url)
        for _ in 0..<10 {
            if let health = try? await api.health(), health.ok {
                return url
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw TallyUserError("The server was installed, but did not answer on port \(config.serverPort). Check firewall settings on \(config.host).")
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
                throw TallyUserError("SSH command failed on \(config.host). Verify your username and SSH key.")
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
                throw TallyUserError("Could not upload the server binary to \(config.host).")
            }
        }.value
    }
}
