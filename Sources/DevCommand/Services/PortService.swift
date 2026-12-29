import Foundation

enum PortService {
    /// Lists listening TCP ports via `lsof` field output (`-F`), which is robust against
    /// spaces in command names that would break column splitting.
    static func listening() async -> [ListeningPort] {
        let result = await Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-FpcnL"])
        return result.ok ? parse(result.stdout) : []
    }

    private static func validPID(_ pid: Int) -> Bool { (2...Int(Int32.max)).contains(pid) }

    /// Parse lsof `-F pcnL` output. Each process emits `p<pid>`, `c<command>`, `L<user>`,
    /// then one `n<addr:port>` line per listening socket.
    static func parse(_ output: String) -> [ListeningPort] {
        var pid: Int?
        var command = ""
        var user = ""
        var byKey: [String: ListeningPort] = [:]

        for rawLine in output.split(separator: "\n") {
            guard let tag = rawLine.first else { continue }
            let value = String(rawLine.dropFirst())
            switch tag {
            case "p":
                // Even a malformed process record ends the previous identity.
                pid = value.utf8.allSatisfy { (48...57).contains($0) } ? Int(value) : nil
                command = ""
                user = ""
            case "c": command = value.allSatisfy(\.isWhitespace) ? "" : value
            case "L": user = value.allSatisfy(\.isWhitespace) ? "" : value
            case "n":
                guard let pid, validPID(pid), !command.isEmpty, !user.isEmpty,
                      let parsed = parseAddress(value) else { continue }
                let key = "\(pid):\(parsed.port)"
                if let existing = byKey[key] {
                    // Merge IPv4/IPv6 duplicates for the same pid+port; prefer the broadest address.
                    if parsed.address == "*" && existing.address != "*" {
                        byKey[key] = ListeningPort(port: parsed.port, pid: pid,
                                                   command: command, user: user, address: "*")
                    }
                } else {
                    byKey[key] = ListeningPort(port: parsed.port, pid: pid,
                                               command: command, user: user, address: parsed.address)
                }
            default:
                break
            }
        }

        return byKey.values.sorted { lhs, rhs in
            if lhs.isDev != rhs.isDev { return lhs.isDev }   // dev ports first
            if lhs.port != rhs.port { return lhs.port < rhs.port }
            return lhs.pid < rhs.pid   // stable order when two processes share a port
        }
    }

    /// "*:8081" -> ("*", 8081); "127.0.0.1:5432" -> ("127.0.0.1", 5432); "[::1]:5432" -> ("::1", 5432)
    private static func parseAddress(_ name: String) -> (address: String, port: Int)? {
        guard let colon = name.lastIndex(of: ":") else { return nil }
        let digits = name[name.index(after: colon)...]
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let port = Int(digits), (1...65535).contains(port) else { return nil }
        var address = String(name[..<colon])
        if address.hasPrefix("[") && address.hasSuffix("]") {
            address = String(address.dropFirst().dropLast())
        }
        guard !address.isEmpty, !address.contains(where: \.isWhitespace) else { return nil }
        return (address, port)
    }

    /// A menu may stay open across refreshes and PID reuse. Compare the entire
    /// confirmed record, including its owner, command and bound address.
    static func matches(_ listener: ListeningPort, snapshot: ShellResult) -> Bool {
        snapshot.ok && snapshot.stderr.isEmpty && parse(snapshot.stdout).contains(listener)
    }

    static func stop(_ listener: ListeningPort, force: Bool) async -> ShellResult {
        guard validPID(listener.pid), (1...65535).contains(listener.port) else {
            return ShellResult(stdout: "", stderr: "Invalid listener.", exitCode: -1)
        }
        let current = await Shell.run("/usr/sbin/lsof", ["-nP", "-a", "-p", String(listener.pid),
                                                        "-iTCP:\(listener.port)", "-sTCP:LISTEN", "-FpcnL"])
        guard matches(listener, snapshot: current) else {
            return ShellResult(stdout: "", stderr: "The listener changed or could not be verified.", exitCode: -1)
        }
        return await kill(pid: listener.pid, force: force)
    }

    @discardableResult
    static func kill(pid: Int, force: Bool) async -> ShellResult {
        guard validPID(pid), !Task.isCancelled else {
            return ShellResult(stdout: "", stderr: "No valid target.", exitCode: -1)
        }
        let signal = force ? "-9" : "-15"
        return await Shell.run("/bin/kill", [signal, "\(pid)"])
    }
}
