import AppKit
import BeltKit
import SwiftUI
import SwitchesCore
import UniformTypeIdentifiers

/// One-click versions of handy Terminal tweaks, a list of busy ports with a Stop button,
/// and a few fixes. Every switch can be undone: switching the gadget off puts each setting
/// back exactly as it was.
@MainActor
public final class SwitchesGadget: Gadget {
    public static let info = GadgetInfo(
        id: "switches",
        name: "Switches",
        symbol: "switch.2",
        summary: "One-click versions of handy Terminal tweaks: hide desktop icons, show hidden files, free a busy port, and more. All undoable."
    )

    final class Model: ObservableObject {
        /// Bumped after every change so the settings page re-reads the switches.
        @Published var revision = 0
        weak var gadget: SwitchesGadget?
    }

    let model = Model()
    private let context: GadgetContext
    private var settings: SwitchesSettings
    private var running = false

    // Injected by tests (no real preferences, processes or dialogs).
    var prefs: PreferenceStore = CFPreferenceStore()
    var system: SystemControl = RealSystemControl()
    /// How long a stopped program gets to quit before we say it's stuck.
    var stopGrace: TimeInterval = 1.5
    var chooseApps: () -> [URL] = SwitchesGadget.chooseAppsPanel
    var confirm: (_ title: String, _ message: String, _ button: String) -> Bool = SwitchesGadget.confirmAlert
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The last toast, for tests.
    private(set) var lastMessage: String?

    public required init(context: GadgetContext) {
        self.context = context
        self.settings = context.settings.load(SwitchesSettings.self, default: SwitchesSettings())
        model.gadget = self
    }

    // MARK: - Lifecycle

    // Nothing runs in the background: the switches are plain settings and the
    // port list is read only when the menu opens.
    public func start() throws { running = true }
    public func stop() { running = false }

    /// Switching the gadget off puts every setting back. Quitting Mac Belt doesn't.
    public func switchedOff() { putEverythingBack() }

    // MARK: - Switches

    func isOn(_ sw: SystemSwitch) -> Bool {
        sw.isOn(prefs.read(sw.domain, sw.key))
    }

    func set(_ sw: SystemSwitch, on: Bool) {
        guard running, isOn(sw) != on else { return }
        var ledger = settings.ledger
        let change = ledger.set(sw, on: on, stored: prefs.read(sw.domain, sw.key))
        guard prefs.write(sw.domain, sw.key, change.write) else {
            show("macOS didn't allow that change", symbol: "exclamationmark.triangle")
            return
        }
        settings.ledger = ledger
        context.settings.save(settings)
        if sw.after == .restartFinder { system.restart(RestartTarget.finder.processNames) }
        show(on ? sw.onMessage : sw.offMessage, symbol: "switch.2")
        model.revision += 1
    }

    var hasChanges: Bool { !settings.ledger.isEmpty }

    /// Restores every setting Mac Belt changed to what it was before.
    func putEverythingBack() {
        let pending = settings.ledger.pending
        guard !pending.isEmpty else { return }
        var failed = false
        for (sw, original) in pending {
            if prefs.write(sw.domain, sw.key, original.value) {
                settings.ledger.forget(sw.id)
            } else {
                failed = true
            }
        }
        context.settings.save(settings)
        if pending.contains(where: { $0.0.after == .restartFinder }) {
            system.restart(RestartTarget.finder.processNames)
        }
        show(failed ? "Couldn't put every setting back. Try again in Switches settings."
                    : "Switches: settings put back the way they were",
             symbol: "arrow.uturn.backward")
        model.revision += 1
    }

    // MARK: - Ports

    struct PortRow: Equatable {
        let port: ListeningPort
        let name: String
    }

    /// What's listening right now, without macOS's own services. nil if lsof failed.
    func listeningPorts() -> [PortRow]? {
        guard let output = system.listPorts() else { return nil }
        return PortList.userFacing(PortList.parse(output), path: system.executablePath(_:))
            .filter { $0.pid != getpid() }
            .map { PortRow(port: $0, name: system.displayName($0.pid) ?? $0.command) }
    }

    func stopProgram(_ row: PortRow, force: Bool) async {
        guard running else { return }
        let name = row.name, port = row.port.port
        guard system.signal(row.port.pid, force: force) else {
            show("Couldn't stop \(name)", symbol: "exclamationmark.triangle")
            return
        }
        if stopGrace > 0 { try? await Task.sleep(for: .seconds(stopGrace)) }
        if system.isAlive(row.port.pid) {
            show(force ? "\(name) is still running" : "\(name) is still running. Use Force Stop if it's stuck.",
                 symbol: "exclamationmark.triangle")
        } else {
            show("Stopped \(name) · port \(port) is free", symbol: "checkmark.circle")
        }
    }

    // MARK: - Fixes

    func restart(_ target: RestartTarget) {
        guard running else { return }
        system.restart(target.processNames)
        show("\(target.title.replacingOccurrences(of: "Restart", with: "Restarting"))…", symbol: "arrow.clockwise")
    }

    func fixDamagedApps() {
        guard running else { return }
        for url in chooseApps() { fixDamagedApp(url) }
    }

    func fixDamagedApp(_ url: URL) {
        let name = url.deletingPathExtension().lastPathComponent
        guard system.isQuarantined(url) else {
            show("macOS isn't blocking \(name), so this won't help. Try downloading it again.",
                 symbol: "info.circle", duration: 3.5)
            return
        }
        let ok = confirm(
            "Let “\(name)” open?",
            "macOS blocked this app because it was downloaded and Apple hasn't checked it. This removes the block. Only do it for apps you trust, from the developer's own site.",
            "Allow It")
        guard ok else { return }
        do {
            do {
                try system.clearQuarantine(url, asAdmin: false)
            } catch QuarantineError.cancelled {
                return
            } catch {
                // Usually an app installed by another user or by an installer: needs your password.
                try system.clearQuarantine(url, asAdmin: true)
            }
            show("\(name) can open now", symbol: "checkmark.circle")
        } catch QuarantineError.cancelled {
            return
        } catch {
            show("Couldn't fix \(name)", symbol: "exclamationmark.triangle")
        }
    }

    private func show(_ message: String, symbol: String, duration: TimeInterval = 2.2) {
        lastMessage = message
        context.toast(message, symbol: symbol, duration: duration)
    }

    // MARK: - Menu

    public func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        for sw in SystemSwitch.all {
            let on = isOn(sw)
            items.append(BeltMenuItem(sw.title, checked: on) { [weak self] in self?.set(sw, on: !on) })
            if sw.after == .reopenApps {
                items.append(BeltMenuItem.label("Works in apps you open after switching it"))
            }
        }
        items.append(BeltMenuItem("Ports in Use", symbol: "network", submenu: portMenu()))
        var fixes: [NSMenuItem] = RestartTarget.allCases.map { t in
            BeltMenuItem(t.title, symbol: "arrow.clockwise") { [weak self] in self?.restart(t) }
        }
        fixes.append(.separator())
        fixes.append(BeltMenuItem("Fix “App Is Damaged”…", symbol: "bandage") { [weak self] in
            // After the menu has closed.
            DispatchQueue.main.async { self?.fixDamagedApps() }
        })
        items.append(BeltMenuItem("Fixes", symbol: "wrench.and.screwdriver", submenu: fixes))
        return items
    }

    private func portMenu() -> [NSMenuItem] {
        guard let rows = listeningPorts() else { return [BeltMenuItem.label("Couldn't read the port list")] }
        guard !rows.isEmpty else { return [BeltMenuItem.label("Nothing is using a port")] }
        return rows.map { row in
            let p = row.port
            let address = "localhost:\(p.port)"
            let sub: [NSMenuItem] = [
                BeltMenuItem("Open \(address) in Browser", symbol: "safari") { [weak self] in
                    if let url = URL(string: "http://\(address)") { self?.openURL(url) }
                },
                BeltMenuItem("Copy \(address)", symbol: "doc.on.doc") { [weak self] in
                    self?.copy(address)
                    self?.show("Copied \(address)", symbol: "doc.on.clipboard")
                },
                .separator(),
                BeltMenuItem.label(p.localOnly ? "Only reachable from this Mac" : "Reachable from your network"),
                BeltMenuItem.label("Process ID \(p.pid)"),
                .separator(),
                BeltMenuItem("Stop \(row.name)", symbol: "stop.circle") { [weak self] in
                    Task { await self?.stopProgram(row, force: false) }
                },
                BeltMenuItem("Force Stop \(row.name)", symbol: "xmark.octagon") { [weak self] in
                    Task { await self?.stopProgram(row, force: true) }
                },
            ]
            return BeltMenuItem("\(p.port)  ·  \(row.name)", submenu: sub)
        }
    }

    public func settingsView() -> AnyView? {
        AnyView(SwitchesSettingsView(model: model))
    }

    // MARK: - Dialogs

    private static func chooseAppsPanel() -> [URL] {
        let panel = NSOpenPanel()
        panel.message = "Choose the app macOS says is damaged or can't be opened"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.urls : []
    }

    private static func confirmAlert(title: String, message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}

struct SwitchesSettingsView: View {
    @ObservedObject var model: SwitchesGadget.Model

    var body: some View {
        Form {
            if let gadget = model.gadget {
                Section("Switches") {
                    ForEach(SystemSwitch.all) { sw in
                        Toggle(sw.title, isOn: Binding(get: { _ = model.revision; return gadget.isOn(sw) },
                                                       set: { gadget.set(sw, on: $0) }))
                    }
                    Text("Finder restarts for a moment when a Finder setting changes. “Hold a Key to Repeat It” applies to apps you open afterwards.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Undo") {
                    Button("Put Everything Back") { gadget.putEverythingBack() }
                        .disabled(!gadget.hasChanges)
                    Text("Mac Belt remembers each setting as it was before you first changed it. Switching this gadget off also puts everything back. Quitting Mac Belt doesn't.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .id(model.revision)
    }
}
