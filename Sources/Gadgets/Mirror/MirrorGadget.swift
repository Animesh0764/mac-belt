import AppKit
import AVFoundation
import BeltKit
import Combine
import MirrorCore
import SwiftUI

/// A small camera mirror on a shortcut: check your hair and lighting before a call.
/// The camera is on only while the mirror is showing.
@MainActor
public final class MirrorGadget: Gadget {
    public static let info = GadgetInfo(
        id: "mirror",
        name: "Mirror",
        symbol: "web.camera",
        summary: "One shortcut shows your camera in a small mirror, so you can check how you look before a call. The camera turns off when it closes.",
        permissions: [.camera]
    )

    final class Model: ObservableObject {
        @Published var settings: MirrorSettings
        @Published var hotkeyProblem: String?
        init(settings: MirrorSettings) { self.settings = settings }
    }

    let model: Model
    private let context: GadgetContext
    /// Edges' corners can ask for this gadget's main action.
    private var quickAction: EventBus.Subscription?
    private var hotkey: HotkeyCenter.Registration?
    private var settingsSink: AnyCancellable?
    private var running = false

    // Injected by tests (no real camera, no windows).
    var feed: CameraFeed = AVCameraFeed()
    var window: MirrorWindowing = MirrorWindow()
    var access: () -> CameraAccess = { AVCameraFeed.access }
    var requestAccess: (@escaping @Sendable (Bool) -> Void) -> Void = { done in
        AVCaptureDevice.requestAccess(for: .video, completionHandler: done)
    }
    lazy var openCameraSettings: () -> Void = { [weak self] in self?.context.permissions.openSettings(.camera) }
    var screenFrame: () -> CGRect = {
        (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
    }

    /// The last toast, for tests.
    private(set) var lastMessage: String?

    var isShowing: Bool { window.isShown }

    public required init(context: GadgetContext) {
        self.context = context
        self.model = Model(settings: context.settings.load(MirrorSettings.self, default: MirrorSettings()))
    }

    // MARK: - Lifecycle

    public func start() throws {
        running = true
        window.onDismiss = { [weak self] in self?.close() }
        settingsSink = model.$settings.dropFirst().sink { [weak self] new in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.settingsChanged(new) } }
        }
        registerHotkey()
        quickAction = context.events.on(.quickAction(Self.info.id)) { [weak self] _ in self?.toggle() }
    }

    public func stop() {
        quickAction?.cancel()
        quickAction = nil
        running = false
        close()
        window.onDismiss = nil
        hotkey?.unregister()
        hotkey = nil
        settingsSink = nil
    }

    // MARK: - Showing

    func toggle() {
        isShowing ? close() : open()
    }

    func open() {
        guard running, !isShowing else { return }
        switch access() {
        case .granted:
            present()
        case .notAsked:
            requestAccess { [weak self] granted in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if granted { self.present() } else { self.explainDenied() }
                    }
                }
            }
        case .denied:
            explainDenied()
        }
    }

    func close() {
        if window.isShown { window.hide() }
        feed.stop()
    }

    private func present() {
        guard running else { return }
        let s = model.settings
        let layer: CALayer
        do {
            layer = try feed.start(cameraID: s.cameraID, mirrored: s.mirrored)
        } catch {
            show("Couldn't find a camera to show", symbol: "web.camera")
            return
        }
        let size = MirrorLayout.size(s.size, s.shape)
        window.show(layer, frame: MirrorLayout.frame(in: screenFrame(), size: size),
                    cornerRadius: MirrorLayout.cornerRadius(s.shape, size: size),
                    closeOnClickAway: s.closeOnClickAway)
    }

    private func explainDenied() {
        openCameraSettings()
        show("Turn on Mac Belt under Camera in System Settings, then try again", symbol: "lock")
    }

    private func show(_ message: String, symbol: String) {
        lastMessage = message
        context.toast(message, symbol: symbol, duration: 2.5)
    }

    // MARK: - Settings

    private func settingsChanged(_ new: MirrorSettings) {
        context.settings.save(new)
        registerHotkey()
        // Show the change straight away.
        if isShowing {
            close()
            present()
        }
    }

    private func registerHotkey() {
        hotkey?.unregister()
        hotkey = nil
        model.hotkeyProblem = nil
        guard model.settings.hotkeyEnabled else { return }
        guard let spec = HotkeySpec(model.settings.hotkey) else {
            model.hotkeyProblem = "“\(model.settings.hotkey)” isn't a valid shortcut."
            return
        }
        switch context.hotkeys.register(spec, owner: Self.info.name, handler: { [weak self] in self?.toggle() }) {
        case .success(let r): hotkey = r
        case .failure(.usedByGadget(let owner)): model.hotkeyProblem = "\(spec) is already used by \(owner)."
        case .failure(.rejectedBySystem): model.hotkeyProblem = "\(spec) is taken by another app."
        }
    }

    // MARK: - Menu

    public func menuItems() -> [NSMenuItem] {
        let s = model.settings
        let key = s.hotkeyEnabled ? HotkeySpec(s.hotkey).map { "   \($0)" } ?? "" : ""
        var items: [NSMenuItem] = []
        if access() == .denied {
            items.append(BeltMenuItem("Needs Camera: Allow…", symbol: "lock") { [weak self] in self?.openCameraSettings() })
        }
        items.append(BeltMenuItem(isShowing ? "Hide Mirror\(key)" : "Show Mirror\(key)", symbol: "web.camera") { [weak self] in
            // After the menu closes, so the click that closed it doesn't close the mirror too.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.toggle() }
        })

        let cameras = feed.cameras()
        if cameras.count > 1 {
            let current = s.cameraID ?? cameras.first?.id
            items.append(BeltMenuItem("Camera", symbol: "camera", submenu: cameras.map { cam in
                BeltMenuItem(cam.name, checked: cam.id == current) { [weak self] in self?.model.settings.cameraID = cam.id }
            }))
        }

        var options: [NSMenuItem] = MirrorSettings.Size.allCases.map { size in
            BeltMenuItem(size.title, checked: s.size == size) { [weak self] in self?.model.settings.size = size }
        }
        options.append(.separator())
        options += MirrorSettings.Shape.allCases.map { shape in
            BeltMenuItem(shape.title, checked: s.shape == shape) { [weak self] in self?.model.settings.shape = shape }
        }
        options.append(.separator())
        options.append(BeltMenuItem("Mirror the Image", checked: s.mirrored) { [weak self] in
            self?.model.settings.mirrored.toggle()
        })
        options.append(BeltMenuItem("Close When I Click Elsewhere", checked: s.closeOnClickAway) { [weak self] in
            self?.model.settings.closeOnClickAway.toggle()
        })
        items.append(BeltMenuItem("Options", symbol: "slider.horizontal.3", submenu: options))
        return items
    }

    public func settingsView() -> AnyView? {
        AnyView(MirrorSettingsView(model: model))
    }
}

struct MirrorSettingsView: View {
    @ObservedObject var model: MirrorGadget.Model

    var body: some View {
        Form {
            Section("Shortcut") {
                Toggle("Keyboard shortcut", isOn: $model.settings.hotkeyEnabled)
                if model.settings.hotkeyEnabled {
                    TextField("Shortcut", text: $model.settings.hotkey, prompt: Text("ctrl+opt+c"))
                    if let problem = model.hotkeyProblem {
                        Text(problem).font(.caption).foregroundStyle(.red)
                    } else if let spec = HotkeySpec(model.settings.hotkey) {
                        Text("Press \(spec.description) to show or hide the mirror. Esc also closes it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Look") {
                Picker("Size", selection: $model.settings.size) {
                    ForEach(MirrorSettings.Size.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Shape", selection: $model.settings.shape) {
                    ForEach(MirrorSettings.Shape.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Mirror the image", isOn: $model.settings.mirrored)
                Toggle("Close when I click elsewhere", isOn: $model.settings.closeOnClickAway)
                Text("Drag the mirror to move it.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("The camera is on only while the mirror is showing, and the video never leaves the window: nothing is recorded or saved.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
