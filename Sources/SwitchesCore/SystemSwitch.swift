import Foundation

/// A preference value exactly as macOS stored it, so it can be put back the same way.
/// (`defaults write … CreateDesktop false` without `-bool` stores the *string* "false",
/// and Finder still understands it.)
public enum PrefValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    /// Anything else (dates, arrays, …), kept as a binary plist.
    case other(Data)

    /// How macOS reads it as a yes/no, or nil if it can't.
    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .double(let d): return d != 0
        case .string(let s):
            switch s.trimmingCharacters(in: .whitespaces).lowercased() {
            case "1", "true", "yes", "y": return true
            case "0", "false", "no", "n": return false
            default: return nil
            }
        case .other: return nil
        }
    }
}

/// One Terminal tweak, as a switch.
public struct SystemSwitch: Identifiable, Equatable, Sendable {
    public enum After: Equatable, Sendable {
        /// Restart Finder so it picks up the change (it reopens by itself).
        case restartFinder
        /// Apps read it when they open, so it applies to apps opened afterwards.
        case reopenApps
    }

    public let id: String
    public let title: String
    /// What the toast says when it's switched on / off.
    public let onMessage: String
    public let offMessage: String
    public let domain: String
    public let key: String
    /// The value written when the switch is on.
    public let valueWhenOn: Bool
    /// The value macOS uses when the key isn't set at all.
    public let systemDefault: Bool
    public let after: After

    public static let globalDomain = "NSGlobalDomain"

    /// Whether the switch shows as on, given what's stored now (nil: not set).
    public func isOn(_ stored: PrefValue?) -> Bool {
        (stored?.boolValue ?? systemDefault) == valueWhenOn
    }

    public static let hideDesktopIcons = SystemSwitch(
        id: "hide-desktop-icons", title: "Hide Desktop Icons",
        onMessage: "Desktop icons hidden", offMessage: "Desktop icons are back",
        domain: "com.apple.finder", key: "CreateDesktop", valueWhenOn: false, systemDefault: true,
        after: .restartFinder)

    public static let showHiddenFiles = SystemSwitch(
        id: "show-hidden-files", title: "Show Hidden Files",
        onMessage: "Hidden files are showing", offMessage: "Hidden files are hidden again",
        domain: "com.apple.finder", key: "AppleShowAllFiles", valueWhenOn: true, systemDefault: false,
        after: .restartFinder)

    public static let showExtensions = SystemSwitch(
        id: "show-extensions", title: "Show All File Extensions",
        onMessage: "Every file shows its extension", offMessage: "File extensions back to normal",
        domain: globalDomain, key: "AppleShowAllExtensions", valueWhenOn: true, systemDefault: false,
        after: .restartFinder)

    public static let fullPathInTitle = SystemSwitch(
        id: "full-path-title", title: "Show Full Path in Finder",
        onMessage: "Finder windows show the full path", offMessage: "Finder titles back to normal",
        domain: "com.apple.finder", key: "_FXShowPosixPathInTitle", valueWhenOn: true, systemDefault: false,
        after: .restartFinder)

    public static let holdToRepeat = SystemSwitch(
        id: "hold-to-repeat", title: "Hold a Key to Repeat It",
        onMessage: "Holding a key repeats it · reopen apps to apply",
        offMessage: "Holding a key shows accents again · reopen apps to apply",
        domain: globalDomain, key: "ApplePressAndHoldEnabled", valueWhenOn: false, systemDefault: true,
        after: .reopenApps)

    public static let all: [SystemSwitch] = [
        .hideDesktopIcons, .showHiddenFiles, .showExtensions, .fullPathInTitle, .holdToRepeat,
    ]

    public static func with(id: String) -> SystemSwitch? { all.first { $0.id == id } }
}

/// What each setting was before Mac Belt first changed it, so it can be put back exactly.
public struct SwitchLedger: Codable, Equatable, Sendable {
    public struct Original: Codable, Equatable, Sendable {
        /// nil: the key wasn't set.
        public var value: PrefValue?
        public init(_ value: PrefValue?) { self.value = value }
    }

    public private(set) var originals: [String: Original] = [:]

    public init() {}

    public var isEmpty: Bool { originals.isEmpty }

    /// The plan for flipping a switch: what to write (nil value = delete the key),
    /// and the ledger afterwards.
    public struct Change: Equatable, Sendable {
        public let write: PrefValue?
    }

    /// Flip `sw` to `on`, given what's stored now. Remembers the original the first time.
    /// Turning it back to how it started restores the original exactly and forgets it.
    public mutating func set(_ sw: SystemSwitch, on: Bool, stored: PrefValue?) -> Change {
        let original = originals[sw.id] ?? Original(stored)
        if sw.isOn(original.value) == on {
            originals[sw.id] = nil
            return Change(write: original.value)
        }
        originals[sw.id] = original
        return Change(write: .bool(on ? sw.valueWhenOn : !sw.valueWhenOn))
    }

    /// Everything Mac Belt has changed and can put back, in menu order.
    public var pending: [(SystemSwitch, Original)] {
        SystemSwitch.all.compactMap { sw in originals[sw.id].map { (sw, $0) } }
    }

    /// Call once a setting has been put back.
    public mutating func forget(_ id: String) {
        originals[id] = nil
    }
}

public struct SwitchesSettings: Codable, Equatable, Sendable {
    public var ledger = SwitchLedger()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ledger = (try? c.decodeIfPresent(SwitchLedger.self, forKey: .ledger)) ?? SwitchLedger()
    }
}

/// The parts of macOS the "Restart" fixes restart. Each one reopens by itself.
public enum RestartTarget: String, CaseIterable, Sendable {
    case finder, dock, menuBar

    public var title: String {
        switch self {
        case .finder: return "Restart Finder"
        case .dock: return "Restart Dock"
        case .menuBar: return "Restart Menu Bar"
        }
    }

    public var processNames: [String] {
        switch self {
        case .finder: return ["Finder"]
        case .dock: return ["Dock"]
        case .menuBar: return ["SystemUIServer", "ControlCenter"]
        }
    }
}
