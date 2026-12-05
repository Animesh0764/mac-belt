import AppKit
import XCTest
@testable import BeltKit
@testable import SwitchesCore
@testable import SwitchesGadget

// MARK: - Core

final class SystemSwitchTests: XCTestCase {
    func testReadsYesNoTheWayMacOSDoes() {
        XCTAssertEqual(PrefValue.string("true").boolValue, true)
        XCTAssertEqual(PrefValue.string("FALSE").boolValue, false)
        XCTAssertEqual(PrefValue.string("YES").boolValue, true)
        XCTAssertEqual(PrefValue.string("0").boolValue, false)
        XCTAssertNil(PrefValue.string("maybe").boolValue)
        XCTAssertEqual(PrefValue.int(1).boolValue, true)
        XCTAssertEqual(PrefValue.bool(false).boolValue, false)
        XCTAssertNil(PrefValue.other(Data()).boolValue)
    }

    func testIsOnUsesTheSystemDefaultWhenUnset() {
        let hide = SystemSwitch.hideDesktopIcons
        XCTAssertFalse(hide.isOn(nil), "icons show by default")
        XCTAssertTrue(hide.isOn(.bool(false)))
        XCTAssertTrue(hide.isOn(.string("false")), "set with `defaults write` without -bool")
        XCTAssertFalse(hide.isOn(.string("true")))
        XCTAssertFalse(SystemSwitch.showHiddenFiles.isOn(nil))
        XCTAssertTrue(SystemSwitch.showHiddenFiles.isOn(.bool(true)))
        XCTAssertFalse(SystemSwitch.holdToRepeat.isOn(nil), "accent popup is the default")
        XCTAssertTrue(SystemSwitch.holdToRepeat.isOn(.bool(false)))
    }

    func testSwitchIDsAreUnique() {
        XCTAssertEqual(Set(SystemSwitch.all.map(\.id)).count, SystemSwitch.all.count)
        XCTAssertEqual(SystemSwitch.with(id: "show-extensions"), .showExtensions)
    }

    func testTurningBackRestoresAMissingKeyByDeletingIt() {
        var ledger = SwitchLedger()
        XCTAssertEqual(ledger.set(.hideDesktopIcons, on: true, stored: nil).write, .bool(false))
        XCTAssertFalse(ledger.isEmpty)
        XCTAssertEqual(ledger.set(.hideDesktopIcons, on: false, stored: .bool(false)).write, nil, "nil = delete the key")
        XCTAssertTrue(ledger.isEmpty)
    }

    func testTurningBackRestoresTheExactOriginalType() {
        var ledger = SwitchLedger()
        // Like this Mac: CreateDesktop stored as the string "true".
        XCTAssertEqual(ledger.set(.hideDesktopIcons, on: true, stored: .string("true")).write, .bool(false))
        XCTAssertEqual(ledger.set(.hideDesktopIcons, on: false, stored: .bool(false)).write, .string("true"))
        XCTAssertTrue(ledger.isEmpty)
    }

    func testOriginalIsRememberedOnlyOnce() {
        var ledger = SwitchLedger()
        // Started hidden (by an old Terminal command), switched on and off and on again.
        XCTAssertEqual(ledger.set(.hideDesktopIcons, on: false, stored: .string("false")).write, .bool(true))
        XCTAssertEqual(ledger.pending.first?.1.value, .string("false"))
        XCTAssertEqual(ledger.set(.hideDesktopIcons, on: true, stored: .bool(true)).write, .string("false"))
        XCTAssertTrue(ledger.isEmpty)
    }

    func testPendingIsInMenuOrderAndForgetRemoves() {
        var ledger = SwitchLedger()
        _ = ledger.set(.holdToRepeat, on: true, stored: nil)
        _ = ledger.set(.showHiddenFiles, on: true, stored: .int(0))
        XCTAssertEqual(ledger.pending.map(\.0.id), ["show-hidden-files", "hold-to-repeat"])
        ledger.forget("show-hidden-files")
        XCTAssertEqual(ledger.pending.map(\.0.id), ["hold-to-repeat"])
    }

    func testSettingsSurviveARoundTripAndOldFiles() throws {
        var s = SwitchesSettings()
        _ = s.ledger.set(.showExtensions, on: true, stored: .other(Data([1, 2, 3])))
        _ = s.ledger.set(.fullPathInTitle, on: true, stored: .double(0))
        let back = try JSONDecoder().decode(SwitchesSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertTrue(try JSONDecoder().decode(SwitchesSettings.self, from: Data("{}".utf8)).ledger.isEmpty)
        XCTAssertTrue(try JSONDecoder().decode(SwitchesSettings.self, from: Data(#"{"ledger":7}"#.utf8)).ledger.isEmpty)
    }

    func testRestartTargets() {
        XCTAssertEqual(RestartTarget.finder.processNames, ["Finder"])
        XCTAssertEqual(RestartTarget.menuBar.processNames, ["SystemUIServer", "ControlCenter"])
    }
}

final class PortListTests: XCTestCase {
    static let sample = """
    p714
    crapportd
    f11
    n*:52336
    f12
    n*:52336
    p800
    cpostgres
    f7
    n[::1]:5432
    f8
    n127.0.0.1:5432
    p1201
    cnode
    f20
    n127.0.0.1:3000
    f21
    n*:3000
    garbage
    p1300
    cPython
    f3
    n[::]:8000
    """

    func testParsesOnePerProgramAndPortSortedByPort() {
        let ports = PortList.parse(Self.sample)
        XCTAssertEqual(ports.map(\.port), [3000, 5432, 8000, 52336])
        XCTAssertEqual(ports[0], ListeningPort(port: 3000, pid: 1201, command: "node", localOnly: false))
        XCTAssertEqual(ports[1], ListeningPort(port: 5432, pid: 800, command: "postgres", localOnly: true))
        XCTAssertFalse(ports[2].localOnly, ":: is every interface")
        XCTAssertEqual(ports[3].command, "rapportd")
    }

    func testEmptyOutput() {
        XCTAssertEqual(PortList.parse(""), [])
    }

    func testSplitsAddresses() {
        XCTAssertEqual(PortList.split("*:3000")?.1, 3000)
        XCTAssertEqual(PortList.split("[fe80::1%lo0]:631")?.0, "fe80::1%lo0")
        XCTAssertEqual(PortList.split("127.0.0.1:80->1.2.3.4:5000")?.1, 80)
        XCTAssertNil(PortList.split("nonsense"))
        XCTAssertTrue(PortList.isLoopback("127.0.0.1"))
        XCTAssertTrue(PortList.isLoopback("::1"))
        XCTAssertFalse(PortList.isLoopback("*"))
    }

    func testHidesMacOSServices() {
        let ports = PortList.parse(Self.sample)
        let paths: [Int32: String] = [714: "/usr/libexec/rapportd", 800: "/opt/homebrew/bin/postgres",
                                      1300: "/System/Library/Frameworks/Python"]
        let shown = PortList.userFacing(ports, path: { paths[$0] })
        XCTAssertEqual(shown.map(\.pid), [1201, 800], "unknown path is kept, system ones hidden")
    }
}

// MARK: - Fakes

private final class FakePrefs: PreferenceStore {
    var values: [String: PrefValue] = [:]
    var writes = 0
    var refuse = false
    func read(_ domain: String, _ key: String) -> PrefValue? { values["\(domain) \(key)"] }
    func write(_ domain: String, _ key: String, _ value: PrefValue?) -> Bool {
        guard !refuse else { return false }
        writes += 1
        values["\(domain) \(key)"] = value
        return true
    }
}

private final class FakeSystem: SystemControl {
    var restarted: [[String]] = []
    var portsOutput: String? = PortListTests.sample
    var paths: [Int32: String] = [714: "/usr/libexec/rapportd"]
    var names: [Int32: String] = [1201: "node", 800: "Postgres"]
    var alive: Set<Int32> = [1201, 800, 1300]
    var stubborn: Set<Int32> = []
    var signals: [(Int32, Bool)] = []
    var quarantined: Set<URL> = []
    var needsAdmin = false
    var adminCancels = false
    var cleared: [(URL, Bool)] = []

    func restart(_ processNames: [String]) { restarted.append(processNames) }
    func listPorts() -> String? { portsOutput }
    func executablePath(_ pid: Int32) -> String? { paths[pid] }
    func displayName(_ pid: Int32) -> String? { names[pid] }
    func signal(_ pid: Int32, force: Bool) -> Bool {
        guard alive.contains(pid) else { return false }
        signals.append((pid, force))
        if force || !stubborn.contains(pid) { alive.remove(pid) }
        return true
    }
    func isAlive(_ pid: Int32) -> Bool { alive.contains(pid) }
    func isQuarantined(_ url: URL) -> Bool { quarantined.contains(url) }
    func clearQuarantine(_ url: URL, asAdmin: Bool) throws {
        cleared.append((url, asAdmin))
        if asAdmin && adminCancels { throw QuarantineError.cancelled }
        if needsAdmin && !asAdmin { throw QuarantineError.failed("permission denied") }
        quarantined.remove(url)
    }
}

// MARK: - Gadget

@MainActor
final class SwitchesGadgetTests: XCTestCase {
    private var dir: URL!
    private var prefs: FakePrefs!
    private var system: FakeSystem!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macbelt-switches-\(UUID().uuidString)")
        prefs = FakePrefs()
        system = FakeSystem()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeGadget(start: Bool = true) throws -> SwitchesGadget {
        let ui = BeltUI()
        ui.toastsEnabled = false
        let ctx = GadgetContext(id: "switches", store: SettingsStore(directory: dir), hotkeys: HotkeyCenter(),
                                permissions: PermissionBroker(), events: EventBus(), ui: ui)
        let g = SwitchesGadget(context: ctx)
        g.prefs = prefs
        g.system = system
        g.stopGrace = 0
        g.chooseApps = { [] }
        g.confirm = { _, _, _ in XCTFail("unexpected dialog"); return false }
        g.openURL = { _ in }
        g.copy = { _ in }
        if start { try g.start() }
        return g
    }

    private func value(_ sw: SystemSwitch) -> PrefValue? { prefs.values["\(sw.domain) \(sw.key)"] }

    func testSwitchOnWritesRestartsFinderAndShowsATick() throws {
        let g = try makeGadget()
        XCTAssertEqual(g.menuItems().first?.state, .off)
        g.set(.hideDesktopIcons, on: true)
        XCTAssertEqual(value(.hideDesktopIcons), .bool(false))
        XCTAssertEqual(system.restarted, [["Finder"]])
        XCTAssertEqual(g.lastMessage, "Desktop icons hidden")
        XCTAssertEqual(g.menuItems().first?.state, .on)
        XCTAssertEqual(g.menuItems().first?.title, "Hide Desktop Icons")
    }

    func testHoldToRepeatDoesNotRestartFinder() throws {
        let g = try makeGadget()
        g.set(.holdToRepeat, on: true)
        XCTAssertEqual(value(.holdToRepeat), .bool(false))
        XCTAssertEqual(system.restarted, [])
        XCTAssertTrue(g.lastMessage?.contains("reopen apps") ?? false)
    }

    func testHoldToRepeatExplainsWhenItApplies() throws {
        let g = try makeGadget()
        let titles = g.menuItems().map(\.title)
        let i = try XCTUnwrap(titles.firstIndex(of: "Hold a Key to Repeat It"))
        XCTAssertEqual(titles[i + 1], "Works in apps you open after switching it")
    }

    func testSettingTheSameStateDoesNothing() throws {
        let g = try makeGadget()
        g.set(.showHiddenFiles, on: false)
        XCTAssertEqual(prefs.writes, 0)
        XCTAssertNil(g.lastMessage)
    }

    func testSwitchingTheGadgetOffPutsEverythingBackExactly() throws {
        prefs.values["com.apple.finder CreateDesktop"] = .string("true")
        let g = try makeGadget()
        g.set(.hideDesktopIcons, on: true)
        g.set(.showExtensions, on: true)
        g.set(.holdToRepeat, on: true)
        system.restarted = []
        g.stop()
        g.switchedOff()
        XCTAssertEqual(value(.hideDesktopIcons), .string("true"), "same type as before")
        XCTAssertNil(value(.showExtensions), "wasn't set before, so it's removed")
        XCTAssertNil(value(.holdToRepeat))
        XCTAssertEqual(system.restarted, [["Finder"]], "Finder restarts once")
        XCTAssertFalse(g.hasChanges)
    }

    func testQuittingLeavesSettingsAlone() throws {
        let g = try makeGadget()
        g.set(.showHiddenFiles, on: true)
        g.stop()
        XCTAssertEqual(value(.showHiddenFiles), .bool(true))
    }

    func testUndoSurvivesARelaunch() throws {
        let first = try makeGadget()
        first.set(.fullPathInTitle, on: true)
        first.stop()
        // Next launch: a fresh gadget reads the remembered originals from disk.
        let second = try makeGadget()
        XCTAssertTrue(second.hasChanges)
        second.stop()
        second.switchedOff()
        XCTAssertNil(value(.fullPathInTitle))
        XCTAssertFalse(try makeGadget().hasChanges)
    }

    func testWhenMacOSRefusesNothingIsRemembered() throws {
        let g = try makeGadget()
        prefs.refuse = true
        g.set(.showHiddenFiles, on: true)
        XCTAssertFalse(g.hasChanges)
        XCTAssertEqual(system.restarted, [])
        XCTAssertEqual(g.lastMessage, "macOS didn't allow that change")
    }

    func testFailedRestoreKeepsTheOriginalForNextTime() throws {
        let g = try makeGadget()
        g.set(.showHiddenFiles, on: true)
        prefs.refuse = true
        g.putEverythingBack()
        XCTAssertTrue(g.hasChanges)
        XCTAssertTrue(g.lastMessage?.hasPrefix("Couldn't put every setting back") ?? false)
        prefs.refuse = false
        g.putEverythingBack()
        XCTAssertFalse(g.hasChanges)
        XCTAssertNil(value(.showHiddenFiles))
    }

    func testOffMeansOff() throws {
        let g = try makeGadget()
        g.stop()
        g.set(.hideDesktopIcons, on: true)
        g.restart(.dock)
        g.fixDamagedApps()
        XCTAssertEqual(prefs.writes, 0)
        XCTAssertEqual(system.restarted, [])
    }

    func testListsPortsWithNamesWithoutMacOSServices() throws {
        let g = try makeGadget()
        let rows = try XCTUnwrap(g.listeningPorts())
        XCTAssertEqual(rows.map(\.port.port), [3000, 5432, 8000])
        XCTAssertEqual(rows.map(\.name), ["node", "Postgres", "Python"], "falls back to lsof's name")
    }

    func testPortMenu() throws {
        let g = try makeGadget()
        let ports = try XCTUnwrap(g.menuItems().first { $0.title == "Ports in Use" }?.submenu)
        XCTAssertEqual(ports.items.first?.title, "3000  ·  node")
        let actions = try XCTUnwrap(ports.items.first?.submenu).items.map(\.title)
        XCTAssertTrue(actions.contains("Stop node"))
        XCTAssertTrue(actions.contains("Reachable from your network"))

        system.portsOutput = ""
        XCTAssertEqual(g.menuItems().first { $0.title == "Ports in Use" }?.submenu?.items.first?.title,
                       "Nothing is using a port")
        system.portsOutput = nil
        XCTAssertEqual(g.menuItems().first { $0.title == "Ports in Use" }?.submenu?.items.first?.title,
                       "Couldn't read the port list")
    }

    func testStoppingAProgramFreesThePort() async throws {
        let g = try makeGadget()
        let node = try XCTUnwrap(g.listeningPorts()?.first)
        await g.stopProgram(node, force: false)
        XCTAssertEqual(system.signals.map(\.1), [false], "asks politely first")
        XCTAssertEqual(g.lastMessage, "Stopped node · port 3000 is free")
    }

    func testStuckProgramSuggestsForceStop() async throws {
        system.stubborn = [800]
        let g = try makeGadget()
        let pg = try XCTUnwrap(g.listeningPorts()?.first { $0.port.pid == 800 })
        await g.stopProgram(pg, force: false)
        XCTAssertEqual(g.lastMessage, "Postgres is still running. Use Force Stop if it's stuck.")
        await g.stopProgram(pg, force: true)
        XCTAssertEqual(g.lastMessage, "Stopped Postgres · port 5432 is free")
    }

    func testProgramThatAlreadyQuit() async throws {
        let g = try makeGadget()
        let node = try XCTUnwrap(g.listeningPorts()?.first)
        system.alive.remove(node.port.pid)
        await g.stopProgram(node, force: false)
        XCTAssertEqual(g.lastMessage, "Couldn't stop node")
    }

    func testRestartFixes() throws {
        let g = try makeGadget()
        g.restart(.menuBar)
        XCTAssertEqual(system.restarted, [["SystemUIServer", "ControlCenter"]])
        XCTAssertEqual(g.lastMessage, "Restarting Menu Bar…")
    }

    func testDamagedAppThatIsNotQuarantinedIsLeftAlone() throws {
        let g = try makeGadget()
        g.fixDamagedApp(URL(fileURLWithPath: "/Applications/Fine.app"))
        XCTAssertTrue(system.cleared.isEmpty)
        XCTAssertTrue(g.lastMessage?.hasPrefix("macOS isn't blocking Fine") ?? false)
    }

    func testDamagedAppNeedsYourYes() throws {
        let app = URL(fileURLWithPath: "/Applications/Thing.app")
        system.quarantined = [app]
        let g = try makeGadget()
        var asked: [String] = []
        g.confirm = { title, _, _ in asked.append(title); return false }
        g.fixDamagedApp(app)
        XCTAssertEqual(asked, ["Let “Thing” open?"])
        XCTAssertTrue(system.cleared.isEmpty)
        XCTAssertTrue(system.quarantined.contains(app))
    }

    func testDamagedAppFixed() throws {
        let app = URL(fileURLWithPath: "/Applications/Thing.app")
        system.quarantined = [app]
        let g = try makeGadget()
        g.confirm = { _, _, _ in true }
        g.chooseApps = { [app] }
        g.fixDamagedApps()
        XCTAssertEqual(system.cleared.map(\.1), [false], "no password needed")
        XCTAssertEqual(g.lastMessage, "Thing can open now")
    }

    func testDamagedAppFallsBackToAdminAndCanBeCancelled() throws {
        let app = URL(fileURLWithPath: "/Applications/Locked.app")
        system.quarantined = [app]
        system.needsAdmin = true
        let g = try makeGadget()
        g.confirm = { _, _, _ in true }
        system.adminCancels = true
        g.fixDamagedApp(app)
        XCTAssertEqual(system.cleared.map(\.1), [false, true])
        XCTAssertNil(g.lastMessage, "cancelling the password prompt says nothing")
        system.adminCancels = false
        g.fixDamagedApp(app)
        XCTAssertEqual(g.lastMessage, "Locked can open now")
    }

    func testStartStopHundredTimesLeavesNothingBehind() throws {
        for _ in 0..<100 {
            let g = try makeGadget()
            _ = g.menuItems()
            g.stop()
        }
        XCTAssertEqual(prefs.writes, 0)
        XCTAssertEqual(system.restarted, [])
        XCTAssertTrue(system.signals.isEmpty)
    }
}

// MARK: - The real macOS pieces, on throwaway things only

final class RealSystemTests: XCTestCase {
    func testPreferenceRoundTripKeepsTypes() throws {
        // A domain that's a path writes <path>.plist there, so nothing lands in ~/Library/Preferences.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("macbelt-prefs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let domain = folder.appendingPathComponent("test").path
        let store = CFPreferenceStore()
        XCTAssertNil(store.read(domain, "a"))
        XCTAssertTrue(store.write(domain, "a", .bool(false)))
        XCTAssertTrue(store.write(domain, "b", .string("true")))
        XCTAssertTrue(store.write(domain, "c", .int(3)))
        XCTAssertEqual(store.read(domain, "a"), .bool(false))
        XCTAssertEqual(store.read(domain, "b"), .string("true"))
        XCTAssertEqual(store.read(domain, "c"), .int(3))
        XCTAssertTrue(store.write(domain, "a", nil))
        XCTAssertNil(store.read(domain, "a"))
    }

    func testQuarantineCheckAndClearOnATempFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macbelt-q-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let system = RealSystemControl()
        XCTAssertFalse(system.isQuarantined(file))
        let flag = "0081;00000000;MacBeltTests;"
        XCTAssertEqual(setxattr(file.path, "com.apple.quarantine", flag, flag.utf8.count, 0, 0), 0)
        XCTAssertTrue(system.isQuarantined(file))
        try system.clearQuarantine(file, asAdmin: false)
        XCTAssertFalse(system.isQuarantined(file))
    }

    func testPortListRunsAndParses() throws {
        // Read-only: lists this user's listening programs.
        let output = try XCTUnwrap(RealSystemControl().listPorts())
        XCTAssertNoThrow(PortList.parse(output))
    }

    func testCannotSignalItselfOrLaunchd() {
        let system = RealSystemControl()
        XCTAssertFalse(system.signal(getpid(), force: false))
        XCTAssertFalse(system.signal(1, force: false))
        XCTAssertTrue(system.isAlive(getpid()))
    }
}
