import Foundation

/// A program listening for connections on a TCP port.
public struct ListeningPort: Equatable, Sendable {
    public let port: Int
    public let pid: Int32
    /// lsof's command name (at most 15 characters, so the app may give a better one).
    public let command: String
    /// Only reachable from this Mac (127.0.0.1 / ::1), not from the network.
    public let localOnly: Bool

    public init(port: Int, pid: Int32, command: String, localOnly: Bool) {
        self.port = port
        self.pid = pid
        self.command = command
        self.localOnly = localOnly
    }
}

public enum PortList {
    /// The command that lists them: only your own programs, numeric, no DNS.
    public static let lsofArguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]

    /// Reads `lsof -F pcn` output: a `p<pid>` line, a `c<command>` line, then one
    /// `n<address>:<port>` line per socket (with `f<fd>` lines in between).
    /// One entry per program and port, sorted by port.
    public static func parse(_ output: String) -> [ListeningPort] {
        var pid: Int32?
        var command = ""
        var found: [String: ListeningPort] = [:]
        var order: [String] = []
        for line in output.split(whereSeparator: \.isNewline) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = Int32(value); command = ""
            case "c": command = value
            case "n":
                guard let pid, let (host, port) = split(value) else { continue }
                let local = isLoopback(host)
                let key = "\(pid):\(port)"
                if let seen = found[key] {
                    // Listening on both 127.0.0.1 and *: it's reachable from the network.
                    found[key] = ListeningPort(port: port, pid: pid, command: seen.command,
                                               localOnly: seen.localOnly && local)
                } else {
                    found[key] = ListeningPort(port: port, pid: pid, command: command, localOnly: local)
                    order.append(key)
                }
            default: continue
            }
        }
        return order.compactMap { found[$0] }.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    /// Hides macOS's own background services (they live in /System, /usr/libexec, /usr/sbin),
    /// which you can't and shouldn't stop. `path` gives a pid's executable path, if known.
    public static func userFacing(_ ports: [ListeningPort], path: (Int32) -> String?) -> [ListeningPort] {
        ports.filter { p in
            guard let exe = path(p.pid) else { return true }
            return !(exe.hasPrefix("/System/") || exe.hasPrefix("/usr/libexec/") || exe.hasPrefix("/usr/sbin/"))
        }
    }

    /// "127.0.0.1:5432" → ("127.0.0.1", 5432); "[::1]:5432" → ("::1", 5432); "*:3000" → ("*", 3000).
    static func split(_ address: String) -> (String, Int)? {
        // Ignore the far end of a connection, if lsof ever prints one ("a->b").
        let local = address.components(separatedBy: "->")[0]
        guard let colon = local.lastIndex(of: ":"), let port = Int(local[local.index(after: colon)...]) else {
            return nil
        }
        var host = String(local[..<colon])
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return (host, port)
    }

    static func isLoopback(_ host: String) -> Bool {
        host == "::1" || host == "localhost" || host.hasPrefix("127.")
    }
}
