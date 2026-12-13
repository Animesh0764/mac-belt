import AppKit
import BeltKit
import Combine
import EdgesCore
import SwiftUI

/// The trackpad's edges as sliders and its corners as buttons. Two fingers up and down the right
/// edge for volume, the left for brightness, along the bottom to seek, along the top for the
/// keyboard backlight. Two fingers held in a corner start another gadget.
@MainActor
public final class EdgesGadget: Gadget {
    public static let info = GadgetInfo(
        id: "edges",
        name: "Edges",
        symbol: "rectangle.dashed",
        summary: "Slide two fingers along the trackpad's edges for volume, brightness, keyboard light and seeking. Hold two fingers in a corner to start Text Grab, Mirror and more.",
        permissions: [.accessibility]
    )

    final class Model: ObservableObject {
        @Published var settings: EdgesSettings
        @Published var needsAccessibility = false
        @Published var paused = false
        var hasKeyboardBacklight = true
        init(settings: EdgesSettings) { self.settings = settings }
    }

    let model: Model
    private let context: GadgetContext
    let engine = EdgeEngine()
    private var running = false
    private var settingsSink: AnyCancellable?
    private var wakeObserver: NSObjectProtocol?
    private var permissionTimer: Timer?

    /// The slide under way.
    private struct Slide {
        let edge: TrackpadEdge
        let action: EdgeAction
        var level: Double?
        var steps: StepCounter
    }
    private var slide: Slide?

    // Injected by tests (no real trackpad, no events blocked, nothing on the Mac changed).
    lazy var touches: TouchSource = MultitouchSource()
    lazy var inputGuard: InputGuarding = EventTapGuard()
    lazy var system: EdgeSystem = RealEdgeSystem()
    lazy var hud: EdgeHUDShowing = EdgeHUD()
    lazy var haptics: EdgeHaptics = TrackpadHaptics()
    lazy var openAccessibilitySettings: () -> Void = { [weak self] in self?.context.permissions.openSettings(.accessibility) }

    /// The last toast, for tests.
    private(set) var lastMessage: String?

    public required init(context: GadgetContext) {
        self.context = context
        self.model = Model(settings: context.settings.load(EdgesSettings.self, default: EdgesSettings()))
    }

    // MARK: - Lifecycle

    public func start() throws {
        model.hasKeyboardBacklight = system.hasKeyboardBacklight
        configureEngine()
        let engine = self.engine
        touches.onFrame = { [weak self] device, touches, time in
            let gestures = engine.feed(device: device, touches: touches, at: time)
            guard !gestures.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(gestures) } }
        }
        guard touches.start() else {
            touches.onFrame = nil
            throw GadgetError("Mac Belt couldn't find a trackpad to read.")
        }
        running = true
        startGuard()
        settingsSink = model.$settings.dropFirst().sink { [weak self] new in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.settingsChanged(new) } }
        }
        // Trackpads often stop sending after sleep; start them again.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restartTouches() }
        }
    }

    public func stop() {
        running = false
        touches.stop()
        touches.onFrame = nil
        inputGuard.stop()
        engine.reset()
        slide = nil
        hud.hide()
        settingsSink = nil
        permissionTimer?.invalidate()
        permissionTimer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    private func restartTouches() {
        guard running else { return }
        touches.stop()
        engine.reset()
        slide = nil
        _ = touches.start()
    }

    /// Scroll blocking needs Accessibility. Until it's allowed, edges still work, but the page may
    /// scroll a little too; keep checking so it starts the moment the user allows it.
    private func startGuard() {
        if inputGuard.start(engine: engine) {
            model.needsAccessibility = false
            permissionTimer?.invalidate()
            permissionTimer = nil
            return
        }
        model.needsAccessibility = true
        guard permissionTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.startGuard() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func settingsChanged(_ new: EdgesSettings) {
        context.settings.save(new)
        configureEngine()
    }

    private func configureEngine() {
        let s = model.settings
        let paused = model.paused
        let backlight = model.hasKeyboardBacklight
        let edges = Set(TrackpadEdge.allCases.filter { edge in
            let action = s[edge]
            return !paused && action != .nothing && (action != .keyboardBacklight || backlight)
        })
        let corners = Set(Corner.allCases.filter { !paused && s[$0] != .nothing })
        engine.configure { r in
            r.zones = s.zones
            r.activeEdges = edges
            r.activeCorners = corners
            r.ignoreWhileTyping = s.ignoreWhileTyping
        }
    }

    func setPaused(_ paused: Bool) {
        model.paused = paused
        configureEngine()
    }

    // MARK: - Gestures

    /// Tests call this with touches directly; the app goes through the trackpad's thread.
    func received(_ touches: [Touch], device: Int = 0, at time: TimeInterval) {
        handle(engine.feed(device: device, touches: touches, at: time))
    }

    func handle(_ gestures: [EdgeGesture]) {
        guard running else { return }
        for gesture in gestures {
            switch gesture {
            case .slideBegan(let edge): beginSlide(edge)
            case .slid(let edge, let delta): moveSlide(edge, by: delta)
            case .slideEnded: slide = nil
            case .cornerHeld(let corner): holdCorner(corner)
            }
        }
    }

    private func beginSlide(_ edge: TrackpadEdge) {
        let action = model.settings[edge]
        var level: Double?
        if action.isLevel {
            level = system.level(action)
            if level == nil {
                show(unavailableMessage(action), symbol: action.symbol)
            }
        }
        slide = Slide(edge: edge, action: action, level: level, steps: StepCounter(stepDistance: action.stepDistance))
    }

    private func unavailableMessage(_ action: EdgeAction) -> String {
        switch action {
        case .volume: return "This speaker's volume can't be changed from here"
        case .micLevel: return "This mic's level can't be changed from here"
        case .brightness: return "Brightness works on the Mac's own screen only"
        case .keyboardBacklight: return "This keyboard has no backlight"
        default: return "That can't be changed from here"
        }
    }

    private func moveSlide(_ edge: TrackpadEdge, by delta: Double) {
        guard var slide, slide.edge == edge else { return }
        let s = model.settings
        if slide.action.isLevel {
            guard let old = slide.level else { return }
            let new = LevelSlider.apply(delta, to: old, speed: s.speed.factor, reversed: s.reversed)
            guard new != old else { return }
            slide.level = new
            self.slide = slide
            system.setLevel(slide.action, to: new)
            let ticks = LevelSlider.ticks(from: old, to: new)
            if s.haptics {
                if ticks.hitEnd { haptics.bump() } else if ticks.count > 0 { haptics.tick() }
            }
            if s.showSlider { hud.showLevel(new, symbol: levelSymbol(slide.action, new), edge: edge) }
        } else {
            let steps = slide.steps.add(delta, speed: s.speed.factor, reversed: s.reversed)
            self.slide = slide
            guard steps != 0 else { return }
            let (text, symbol) = perform(slide.action, steps: steps)
            if s.haptics { haptics.tick() }
            if s.showSlider { hud.showStep(text, symbol: symbol, edge: edge) }
        }
    }

    private func levelSymbol(_ action: EdgeAction, _ value: Double) -> String {
        switch action {
        case .volume:
            if value <= 0 { return "speaker.slash.fill" }
            return value < 0.34 ? "speaker.wave.1.fill" : value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .brightness: return value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .keyboardBacklight: return value <= 0 ? "light.min" : "light.max"
        case .micLevel: return value <= 0 ? "mic.slash.fill" : "mic.fill"
        default: return action.symbol
        }
    }

    /// Does a step action `steps` times (negative: the other way). Returns what to show.
    private func perform(_ action: EdgeAction, steps: Int) -> (String, String) {
        let forward = steps > 0
        let count = abs(steps)
        func press(_ key: EdgeKey) { for _ in 0..<count { system.press(key) } }
        switch action {
        case .seek:
            // Music, Spotify and QuickTime: 5 seconds a step. Elsewhere the arrow keys, which most
            // web players (YouTube included) treat as 5 seconds too.
            if !system.seekInFrontPlayer(bySeconds: Double(steps) * 5) {
                press(forward ? .seekForward : .seekBack)
            }
            return (forward ? "Forward" : "Back", forward ? "forward.fill" : "backward.fill")
        case .switchTabs:
            press(forward ? .nextTab : .previousTab)
            return (forward ? "Next Tab" : "Previous Tab", "square.on.square")
        case .undoRedo:
            press(forward ? .redo : .undo)
            return (forward ? "Redo" : "Undo", forward ? "arrow.uturn.forward" : "arrow.uturn.backward")
        case .zoom:
            press(forward ? .zoomIn : .zoomOut)
            return (forward ? "Zoom In" : "Zoom Out", forward ? "plus.magnifyingglass" : "minus.magnifyingglass")
        default:
            return ("", action.symbol)
        }
    }

    private func holdCorner(_ corner: Corner) {
        let action = model.settings[corner]
        if model.settings.haptics { haptics.bump() }
        if let id = action.gadgetID {
            let event = BeltEvent.quickAction(id)
            if context.events.subscriberCount(event) == 0 {
                show("Turn on \(action.gadgetName ?? id) in Gadgets to use this corner", symbol: "rectangle.dashed")
            } else {
                context.events.post(event)
            }
            return
        }
        switch action {
        case .playPause: system.playPause()
        case .mute: system.toggleMute()
        case .lockScreen: system.press(.lockScreen)
        case .missionControl: system.missionControl()
        default: break
        }
    }

    private func show(_ message: String, symbol: String) {
        lastMessage = message
        context.toast(message, symbol: symbol, duration: 2.5)
    }

    // MARK: - Menu

    public func menuItems() -> [NSMenuItem] {
        if running, model.needsAccessibility { startGuard() }
        var items: [NSMenuItem] = []
        if model.needsAccessibility {
            items.append(BeltMenuItem("Needs Accessibility: Allow…", symbol: "lock") { [weak self] in
                self?.openAccessibilitySettings()
            })
        }
        let s = model.settings
        let edgeItems: [NSMenuItem] = [TrackpadEdge.right, .left, .top, .bottom].map { edge in
            BeltMenuItem("\(edge.title): \(s[edge].title)", submenu: EdgeAction.allCases.map { action in
                BeltMenuItem(action.title, checked: s[edge] == action) { [weak self] in self?.model.settings[edge] = action }
            })
        }
        let cornerItems: [NSMenuItem] = [Corner.topLeft, .topRight, .bottomLeft, .bottomRight].map { corner in
            BeltMenuItem("\(corner.title): \(s[corner].title)", submenu: CornerAction.allCases.map { action in
                BeltMenuItem(action.title, checked: s[corner] == action) { [weak self] in self?.model.settings[corner] = action }
            })
        }
        items.append(BeltMenuItem("Edges", symbol: "rectangle.dashed", submenu: edgeItems))
        items.append(BeltMenuItem("Corners", symbol: "square.grid.2x2", submenu: cornerItems))
        items.append(BeltMenuItem("Pause Edges", checked: model.paused) { [weak self] in
            guard let self else { return }
            self.setPaused(!self.model.paused)
        })
        return items
    }

    public func settingsView() -> AnyView? {
        AnyView(EdgesSettingsView(model: model))
    }
}

struct EdgesSettingsView: View {
    @ObservedObject var model: EdgesGadget.Model

    var body: some View {
        Form {
            Section {
                Text("Put two fingers at the very edge of the trackpad, then slide along it. In a corner, hold two fingers still for a moment.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Edges: two fingers, slide") {
                ForEach([TrackpadEdge.right, .left, .top, .bottom], id: \.self) { edge in
                    Picker("\(edge.title) (\(edge.slidesVertically ? "up and down" : "left and right"))",
                           selection: $model.settings[edge]) {
                        ForEach(EdgeAction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                if !model.hasKeyboardBacklight {
                    Text("This Mac's keyboard has no backlight, so Keyboard Backlight does nothing here.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Corners: two fingers, hold") {
                ForEach([Corner.topLeft, .topRight, .bottomLeft, .bottomRight], id: \.self) { corner in
                    Picker(corner.title, selection: $model.settings[corner]) {
                        ForEach(CornerAction.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
                Text("Text Grab, Mirror, Clipboard, Convert, Drop Shelf, Awake and Mic Mute need that gadget switched on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Feel") {
                Picker("Edge width", selection: $model.settings.width) {
                    ForEach(EdgesSettings.Width.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Speed", selection: $model.settings.speed) {
                    ForEach(EdgesSettings.Speed.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Slide down or left to turn things up", isOn: $model.settings.reversed)
                Toggle("Ignore the edges while I'm typing", isOn: $model.settings.ignoreWhileTyping)
                Toggle("Show the slider on screen", isOn: $model.settings.showSlider)
                Toggle("Tick through the trackpad", isOn: $model.settings.haptics)
            }
            Section {
                Text("Edges reads where your fingers are on the trackpad, and notes that a key was pressed (never which one). Nothing is recorded or saved. Accessibility lets it stop the page scrolling while you slide.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
