import AppKit
import Darwin
import SwitchesCore

/// Reads and writes other apps' preferences, like `defaults read/write` does.
protocol PreferenceStore {
    /// Exactly what's stored for this user (nil: not set).
    func read(_ domain: String, _ key: String) -> PrefValue?
    /// Writes the value, or removes the key for nil. False if macOS refused.
    func write(_ domain: String, _ key: String, _ value: PrefValue?) -> Bool
}

enum QuarantineError: Error {
    case cancelled
    case failed(String)
}

/// Everything the gadget does to the rest of the Mac, so tests can swap it out.
protocol SystemControl {
    func restart(_ processNames: [String])
    /// `lsof` output, or nil if it couldn't run.
    func listPorts() -> String?
    func executablePath(_ pid: Int32) -> String?
    func displayName(_ pid: Int32) -> String?
    /// Sends SIGTERM (or SIGKILL when forced). False if it couldn't be sent.
    func signal(_ pid: Int32, force: Bool) -> Bool
    func isAlive(_ pid: Int32) -> Bool
    func isQuarantined(_ url: URL) -> Bool
    func clearQuarantine(_ url: URL, asAdmin: Bool) throws
}

// MARK: - Real implementations

struct CFPreferenceStore: PreferenceStore {
    private func appID(_ domain: String) -> CFString {
        domain == SystemSwitch.globalDomain ? kCFPreferencesAnyApplication : domain as CFString
    }

    func read(_ domain: String, _ key: String) -> PrefValue? {
        let app = appID(domain)
        CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        // This domain only: CFPreferencesCopyAppValue would also look in the global domain.
        guard let value = CFPreferencesCopyValue(key as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        else { return nil }
        return PrefValue(plist: value)
    }

    func write(_ domain: String, _ key: String, _ value: PrefValue?) -> Bool {
        let app = appID(domain)
        CFPreferencesSetValue(key as CFString, value?.plist, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

extension PrefValue {
    init?(plist value: CFPropertyList) {
        if CFGetTypeID(value) == CFBooleanGetTypeID() {
            self = .bool(CFBooleanGetValue((value as! CFBoolean)))
        } else if let n = value as? NSNumber {
            self = CFNumberIsFloatType(n) ? .double(n.doubleValue) : .int(n.intValue)
        } else if let s = value as? String {
            self = .string(s)
        } else if let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) {
            self = .other(data)
        } else {
            return nil
        }
    }

    var plist: CFPropertyList? {
        switch self {
        case .bool(let b): return b ? kCFBooleanTrue : kCFBooleanFalse
        case .int(let i): return NSNumber(value: i)
        case .double(let d): return NSNumber(value: d)
        case .string(let s): return s as NSString
        case .other(let data):
            return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as CFPropertyList?
        }
    }
}

struct RealSystemControl: SystemControl {
    func restart(_ processNames: [String]) {
        // They're relaunched by macOS straight away.
        _ = Self.run("/usr/bin/killall", processNames)
    }

    func listPorts() -> String? {
        let result = Self.run("/usr/sbin/lsof", PortList.lsofArguments, timeout: 3)
        // lsof exits 1 when nothing matches, which is a fine answer.
        guard let result, result.status == 0 || result.status == 1 else { return nil }
        return result.output
    }

    func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(cString: buffer) : nil
    }

    func displayName(_ pid: Int32) -> String? {
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName { return name }
        return executablePath(pid).map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    func signal(_ pid: Int32, force: Bool) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        return kill(pid, force ? SIGKILL : SIGTERM) == 0
    }

    func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    func isQuarantined(_ url: URL) -> Bool {
        getxattr(url.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    func clearQuarantine(_ url: URL, asAdmin: Bool) throws {
        if asAdmin {
            // macOS shows its own password prompt. The path goes in as an AppleScript string.
            let path = url.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let source = "do shell script \"/usr/bin/xattr -dr com.apple.quarantine \" & quoted form of \"\(path)\" with administrator privileges"
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error {
                if (error[NSAppleScript.errorNumber] as? Int) == -128 { throw QuarantineError.cancelled }
                throw QuarantineError.failed(error[NSAppleScript.errorMessage] as? String ?? "unknown error")
            }
        } else {
            _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", url.path], timeout: 30)
        }
        if isQuarantined(url) { throw QuarantineError.failed("macOS didn't allow the change") }
    }

    struct RunResult {
        let status: Int32
        let output: String
    }

    /// Runs a tool and returns its exit status and output, or nil if it didn't finish in time.
    static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 5) -> RunResult? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        // Read while it runs so a full pipe can't stall it.
        var data = Data()
        let reader = DispatchQueue(label: "macbelt.switches.run")
        let done = DispatchSemaphore(value: 0)
        reader.async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return nil
        }
        p.waitUntilExit()
        return RunResult(status: p.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}
