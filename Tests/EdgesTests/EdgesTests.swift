import AppKit
import XCTest
@testable import BeltKit
@testable import EdgesCore
@testable import EdgesGadget

/// Two fingers side by side, their midpoint at (x, y).
private func two(_ x: Double, _ y: Double, spread: Double = 0.08) -> [Touch] {
    [Touch(id: 1, x: x - spread / 2, y: y), Touch(id: 2, x: x + spread / 2, y: y)]
}

final class EdgeZoneTests: XCTestCase {
    func testStripsAndCorners() {
        let z = EdgeZones.standard
        XCTAssertEqual(z.sideEdge(x: 0.05), .left)
        XCTAssertEqual(z.sideEdge(x: 0.9), .right)
        XCTAssertNil(z.sideEdge(x: 0.5))
        XCTAssertEqual(z.topBottomEdge(y: 0.1), .bottom)
        XCTAssertEqual(z.topBottomEdge(y: 0.95), .top)
        XCTAssertNil(z.topBottomEdge(y: 0.5))
        XCTAssertEqual(z.corner(x: 0.05, y: 0.95), .topLeft)
        XCTAssertEqual(z.corner(x: 0.95, y: 0.05), .bottomRight)
        XCTAssertNil(z.corner(x: 0.95, y: 0.5), "the middle of an edge isn't a corner")
    }

    func testWidthSettingScalesTheStrips() {
        var s = EdgesSettings()
        s.width = .wide
        XCTAssertGreaterThan(s.zones.side, EdgeZones.standard.side)
        s.width = .narrow
        XCTAssertLessThan(s.zones.topBottom, EdgeZones.standard.topBottom)
    }
}

final class EdgeRecognizerTests: XCTestCase {
    var r = EdgeRecognizer()
    var t = 100.0

    @discardableResult
    func feed(_ touches: [Touch], after dt: TimeInterval = 0.011) -> [EdgeGesture] {
        t += dt
        return r.update(touches, at: t)
    }

    /// Slides the midpoint from `from` to `to` in small frames; returns everything reported.
    func slide(from: (Double, Double), to: (Double, Double), frames: Int = 20) -> [EdgeGesture] {
        var out = feed(two(from.0, from.1))
        for i in 1...frames {
            let f = Double(i) / Double(frames)
            out += feed(two(from.0 + (to.0 - from.0) * f, from.1 + (to.1 - from.1) * f))
        }
        return out
    }

    private func total(_ gestures: [EdgeGesture]) -> Double {
        gestures.reduce(0) { sum, g in if case let .slid(_, d) = g { return sum + d } else { return sum } }
    }

    func testUpTheRightEdgeIsASlide() {
        let out = slide(from: (0.92, 0.3), to: (0.92, 0.7))
        XCTAssertEqual(out.first, .slideBegan(.right))
        XCTAssertEqual(total(out), 0.4, accuracy: 0.0001, "reports the whole distance, including the start")
        XCTAssertTrue(r.isSliding)
        XCTAssertEqual(feed([]), [.slideEnded(.right)])
    }

    func testDownTheLeftEdgeIsNegative() {
        let out = slide(from: (0.06, 0.7), to: (0.06, 0.4))
        XCTAssertEqual(out.first, .slideBegan(.left))
        XCTAssertEqual(total(out), -0.3, accuracy: 0.0001)
    }

    func testSidewaysAlongTheBottomAndTop() {
        XCTAssertEqual(slide(from: (0.4, 0.08), to: (0.7, 0.08)).first, .slideBegan(.bottom))
        feed([])
        XCTAssertEqual(slide(from: (0.6, 0.94), to: (0.3, 0.94)).first, .slideBegan(.top))
    }

    func testScrollingThatStartsInTheMiddleNeverCounts() {
        let out = slide(from: (0.5, 0.5), to: (0.92, 0.6))
        XCTAssertTrue(out.isEmpty, "sliding into the edge doesn't count")
        XCTAssertFalse(r.isClaiming(at: t))
        XCTAssertTrue(slide(from: (0.92, 0.3), to: (0.92, 0.7)).isEmpty, "still the same touch: lift first")
    }

    func testSidewaysOnASideEdgeIsLeftToMacOS() {
        // Notification Center's swipe in from the right edge.
        let out = slide(from: (0.95, 0.5), to: (0.6, 0.5))
        XCTAssertTrue(out.isEmpty)
        XCTAssertFalse(r.isClaiming(at: t), "scrolling flows again")
    }

    func testCornerHoldFiresOnceAfterAMoment() {
        feed(two(0.92, 0.92))
        XCTAssertTrue(feed(two(0.92, 0.92), after: 0.2).isEmpty, "too soon")
        XCTAssertEqual(feed(two(0.921, 0.92), after: 0.3), [.cornerHeld(.topRight)])
        XCTAssertTrue(feed(two(0.92, 0.92), after: 1).isEmpty, "only once per touch")
        feed([])
        feed(two(0.06, 0.06))
        XCTAssertEqual(feed(two(0.06, 0.06), after: 0.5), [.cornerHeld(.bottomLeft)])
    }

    func testMovingInACornerSlidesAlongTheMatchingEdge() {
        XCTAssertEqual(slide(from: (0.92, 0.08), to: (0.92, 0.4)).first, .slideBegan(.right), "up from the bottom-right corner")
        feed([])
        XCTAssertEqual(slide(from: (0.92, 0.08), to: (0.6, 0.08)).first, .slideBegan(.bottom), "left from the same corner")
    }

    func testAQuickTwoFingerTapIsARightClickNotAGesture() {
        feed(two(0.92, 0.5))
        XCTAssertTrue(feed([]).isEmpty)
        XCTAssertFalse(r.isClaiming(at: t))
    }

    func testOneOrThreeFingersNeverCount() {
        XCTAssertTrue(feed([Touch(id: 1, x: 0.92, y: 0.3)]).isEmpty)
        XCTAssertTrue(feed([Touch(id: 1, x: 0.92, y: 0.5)]).isEmpty)
        feed([])
        feed(two(0.92, 0.3))
        XCTAssertTrue(feed(two(0.92, 0.3) + [Touch(id: 3, x: 0.8, y: 0.3)]).isEmpty)
        XCTAssertTrue(slide(from: (0.92, 0.3), to: (0.92, 0.7)).isEmpty, "a third finger cancels until all lift")
    }

    func testAThirdFingerEndsASlide() {
        _ = slide(from: (0.92, 0.3), to: (0.92, 0.5))
        XCTAssertEqual(feed(two(0.92, 0.5) + [Touch(id: 3, x: 0.5, y: 0.5)]), [.slideEnded(.right)])
    }

    func testPinchingAtTheEdgeIsLeftToMacOS() {
        feed(two(0.9, 0.5, spread: 0.05))
        for s in stride(from: 0.06, through: 0.2, by: 0.02) { feed(two(0.9, 0.5, spread: s)) }
        XCTAssertFalse(r.isClaiming(at: t))
        XCTAssertTrue(feed(two(0.9, 0.9, spread: 0.2)).isEmpty)
    }

    func testIgnoredJustAfterTyping() {
        r.keyPressed(at: t)
        XCTAssertTrue(slide(from: (0.92, 0.3), to: (0.92, 0.7)).isEmpty)
        feed([])
        t += 1
        XCTAssertEqual(slide(from: (0.92, 0.3), to: (0.92, 0.7)).first, .slideBegan(.right))
        feed([])
        r.ignoreWhileTyping = false
        r.keyPressed(at: t)
        XCTAssertEqual(slide(from: (0.92, 0.3), to: (0.92, 0.7)).first, .slideBegan(.right))
    }

    func testEdgesSetToNothingStillScroll() {
        r.activeEdges = [.left]
        XCTAssertTrue(slide(from: (0.92, 0.3), to: (0.92, 0.7)).isEmpty)
        XCTAssertFalse(r.isClaiming(at: t))
        feed([])
        r.activeCorners = []
        feed(two(0.92, 0.92))
        XCTAssertTrue(feed(two(0.92, 0.92), after: 1).isEmpty)
    }

    func testScrollIsHeldBackDuringAndJustAfterASlide() {
        feed(two(0.92, 0.3))
        XCTAssertTrue(r.isClaiming(at: t), "held back while deciding")
        _ = slide(from: (0.92, 0.3), to: (0.92, 0.6))
        XCTAssertTrue(r.isClaiming(at: t))
        feed([])
        XCTAssertTrue(r.isClaiming(at: t + 0.2), "momentum after lifting")
        XCTAssertFalse(r.isClaiming(at: t + 1))
    }
}

final class EdgeEngineTests: XCTestCase {
    func testEachTrackpadHasItsOwnFingers() {
        let e = EdgeEngine()
        _ = e.feed(device: 1, touches: two(0.92, 0.3), at: 1)
        // The other trackpad reporting no fingers mustn't end the slide on the first.
        _ = e.feed(device: 2, touches: [], at: 1.01)
        let out = e.feed(device: 1, touches: two(0.92, 0.5), at: 1.02)
        XCTAssertEqual(out.first, .slideBegan(.right))
        XCTAssertTrue(e.isClaiming(at: 1.03))
        e.reset()
        XCTAssertFalse(e.isClaiming(at: 1.03))
    }

    func testConfigureAndTypingReachEveryTrackpad() {
        let e = EdgeEngine()
        _ = e.feed(device: 1, touches: [], at: 0)
        e.configure { $0.activeEdges = [] }
        XCTAssertTrue(e.feed(device: 1, touches: two(0.92, 0.3), at: 1).isEmpty)
        XCTAssertFalse(e.isClaiming(at: 1))
        _ = e.feed(device: 1, touches: [], at: 1.1)
        e.configure { $0.activeEdges = Set(TrackpadEdge.allCases) }
        e.keyPressed(at: 2)
        _ = e.feed(device: 9, touches: two(0.92, 0.3), at: 2.1)
        XCTAssertFalse(e.isClaiming(at: 2.1), "a new trackpad knows about the key press too")
    }
}

final class LevelAndStepTests: XCTestCase {
    func testLevelsMoveAndStayInRange() {
        XCTAssertEqual(LevelSlider.apply(0.07, to: 0.5, speed: 1, reversed: false), 0.6, accuracy: 0.0001)
        XCTAssertEqual(LevelSlider.apply(0.07, to: 0.5, speed: 1, reversed: true), 0.4, accuracy: 0.0001)
        XCTAssertEqual(LevelSlider.apply(0.5, to: 0.9, speed: 1, reversed: false), 1)
        XCTAssertEqual(LevelSlider.apply(-0.5, to: 0.1, speed: 2, reversed: false), 0)
    }

    func testTicks() {
        XCTAssertEqual(LevelSlider.ticks(from: 0.5, to: 0.52).count, 0)
        XCTAssertEqual(LevelSlider.ticks(from: 0.49, to: 0.51).count, 1)
        XCTAssertEqual(LevelSlider.ticks(from: 0.5, to: 0.61).count, 2)
        XCTAssertTrue(LevelSlider.ticks(from: 0.98, to: 1).hitEnd)
        XCTAssertFalse(LevelSlider.ticks(from: 1, to: 1).hitEnd, "already at the end: no second bump")
    }

    func testStepsKeepTheRemainder() {
        var c = StepCounter(stepDistance: 0.1)
        XCTAssertEqual(c.add(0.06, speed: 1, reversed: false), 0)
        XCTAssertEqual(c.add(0.06, speed: 1, reversed: false), 1)
        XCTAssertEqual(c.add(0.25, speed: 1, reversed: false), 2)
        XCTAssertEqual(c.add(-0.35, speed: 1, reversed: false), -2)
        XCTAssertEqual(c.add(0.1, speed: 1, reversed: true), -1)
        XCTAssertEqual(StepCounter(stepDistance: 0).carried, 0)
    }
}

final class EdgesSettingsTests: XCTestCase {
    func testDefaultsMatchThePlan() {
        let s = EdgesSettings()
        XCTAssertEqual(s[.right], .volume)
        XCTAssertEqual(s[.left], .brightness)
        XCTAssertEqual(s[.top], .keyboardBacklight)
        XCTAssertEqual(s[.bottom], .seek)
        XCTAssertEqual(s[.topLeft], .textGrab)
        XCTAssertEqual(s[.topRight], .mirror)
        XCTAssertEqual(s[.bottomLeft], .clipboard)
        XCTAssertEqual(s[.bottomRight], .playPause)
    }

    func testDecodeOldAndBadFiles() throws {
        let s = try JSONDecoder().decode(EdgesSettings.self, from: Data(#"{"right":"seek","left":"lasers","speed":"fast"}"#.utf8))
        XCTAssertEqual(s.right, .seek)
        XCTAssertEqual(s.left, .brightness, "unknown values fall back to the default")
        XCTAssertEqual(s.speed, .fast)
        XCTAssertTrue(s.haptics)
    }

    func testEveryCornerGadgetHasAName() {
        for a in CornerAction.allCases where a.gadgetID != nil { XCTAssertNotNil(a.gadgetName) }
        for a in EdgeAction.allCases where !a.isLevel && a != .nothing { XCTAssertGreaterThan(a.stepDistance, 0) }
    }
}

// MARK: - Fakes

private final class FakeTouches: TouchSource {
    var onFrame: (@Sendable (Int, [Touch], TimeInterval) -> Void)?
    var available = true
    var running = false
    var starts = 0
    func start() -> Bool {
        guard available else { return false }
        starts += 1
        running = true
        return true
    }
    func stop() { running = false }
}

@MainActor
private final class FakeGuard: InputGuarding {
    var allowed = true
    var isRunning = false
    func start(engine: EdgeEngine) -> Bool {
        if allowed { isRunning = true }
        return allowed
    }
    func stop() { isRunning = false }
}

@MainActor
private final class FakeSystem: EdgeSystem {
    var levels: [EdgeAction: Double] = [.volume: 0.5, .brightness: 0.5, .keyboardBacklight: 0.5, .micLevel: 0.5]
    var keys: [EdgeKey] = []
    var playerSeeks: [Double] = []
    var frontPlayer = false
    var played = 0
    var muted = 0
    var missionControls = 0
    var hasKeyboardBacklight = true
    func level(_ action: EdgeAction) -> Double? { levels[action] }
    func setLevel(_ action: EdgeAction, to value: Double) -> Bool {
        guard levels[action] != nil else { return false }
        levels[action] = value
        return true
    }
    func press(_ key: EdgeKey) { keys.append(key) }
    func seekInFrontPlayer(bySeconds seconds: Double) -> Bool {
        guard frontPlayer else { return false }
        playerSeeks.append(seconds)
        return true
    }
    func playPause() { played += 1 }
    func toggleMute() { muted += 1 }
    func missionControl() { missionControls += 1 }
}

@MainActor
private final class FakeHUD: EdgeHUDShowing {
    var levels: [Double] = []
    var steps: [String] = []
    var edges: [TrackpadEdge] = []
    func showLevel(_ value: Double, symbol: String, edge: TrackpadEdge) { levels.append(value); edges.append(edge) }
    func showStep(_ text: String, symbol: String, edge: TrackpadEdge) { steps.append(text); edges.append(edge) }
    func hide() {}
}

@MainActor
private final class FakeHaptics: EdgeHaptics {
    var ticks = 0
    var bumps = 0
    func tick() { ticks += 1 }
    func bump() { bumps += 1 }
}

@MainActor
final class EdgesGadgetTests: XCTestCase {
    private var dir: URL!
    private var events: EventBus!
    private var touches: FakeTouches!
    private var guardFake: FakeGuard!
    private var system: FakeSystem!
    private var hud: FakeHUD!
    private var haptics: FakeHaptics!
    private var t = 100.0

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("edges-\(UUID().uuidString)")
        events = EventBus()
        touches = FakeTouches()
        guardFake = FakeGuard()
        system = FakeSystem()
        hud = FakeHUD()
        haptics = FakeHaptics()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeGadget(_ change: (inout EdgesSettings) -> Void = { _ in }) throws -> EdgesGadget {
        var s = EdgesSettings()
        change(&s)
        let store = SettingsStore(directory: dir)
        try store.save(s, key: "gadget.edges")
        let ui = BeltUI()
        ui.toastsEnabled = false
        let ctx = GadgetContext(id: "edges", store: store, hotkeys: HotkeyCenter(), permissions: PermissionBroker(),
                                events: events, ui: ui)
        let g = EdgesGadget(context: ctx)
        g.touches = touches
        g.inputGuard = guardFake
        g.system = system
        g.hud = hud
        g.haptics = haptics
        g.openAccessibilitySettings = {}
        return g
    }

    private func slide(_ g: EdgesGadget, from: (Double, Double), to: (Double, Double), frames: Int = 20) {
        g.received(two(from.0, from.1), at: t)
        for i in 1...frames {
            let f = Double(i) / Double(frames)
            t += 0.011
            g.received(two(from.0 + (to.0 - from.0) * f, from.1 + (to.1 - from.1) * f), at: t)
        }
        t += 0.011
        g.received([], at: t)
        t += 1
    }

    private func hold(_ g: EdgesGadget, at p: (Double, Double)) {
        g.received(two(p.0, p.1), at: t)
        t += 0.6
        g.received(two(p.0, p.1), at: t)
        g.received([], at: t)
        t += 1
    }

    func testRightEdgeUpRaisesTheVolumeWithSliderAndTicks() throws {
        let g = try makeGadget()
        try g.start()
        XCTAssertTrue(touches.running)
        XCTAssertTrue(guardFake.isRunning)
        slide(g, from: (0.92, 0.3), to: (0.92, 0.51))
        XCTAssertEqual(system.levels[.volume]!, 0.8, accuracy: 0.001)
        XCTAssertEqual(hud.levels.last!, 0.8, accuracy: 0.001)
        XCTAssertEqual(hud.edges.last, .right)
        XCTAssertGreaterThan(haptics.ticks, 0)
        g.stop()
    }

    func testEachDefaultEdgeChangesItsOwnThing() throws {
        let g = try makeGadget()
        try g.start()
        slide(g, from: (0.06, 0.6), to: (0.06, 0.39))
        XCTAssertEqual(system.levels[.brightness]!, 0.2, accuracy: 0.001)
        slide(g, from: (0.3, 0.92), to: (0.51, 0.92))
        XCTAssertEqual(system.levels[.keyboardBacklight]!, 0.8, accuracy: 0.001)
        XCTAssertEqual(system.levels[.volume], 0.5, "untouched")
        g.stop()
    }

    func testSlidingToTheEndBumps() throws {
        let g = try makeGadget()
        try g.start()
        slide(g, from: (0.92, 0.2), to: (0.92, 0.9))
        XCTAssertEqual(system.levels[.volume], 1)
        XCTAssertEqual(haptics.bumps, 1)
        g.stop()
    }

    func testSettingsChangeDirectionSpeedAndFeedback() throws {
        let g = try makeGadget {
            $0.reversed = true
            $0.speed = .fast
            $0.haptics = false
            $0.showSlider = false
        }
        try g.start()
        slide(g, from: (0.92, 0.3), to: (0.92, 0.37))
        XCTAssertEqual(system.levels[.volume]!, 0.5 - 0.16, accuracy: 0.001)
        XCTAssertEqual(haptics.ticks + haptics.bumps, 0)
        XCTAssertTrue(hud.levels.isEmpty)
        g.stop()
    }

    func testSeekUsesArrowKeysOrTheFrontPlayer() throws {
        let g = try makeGadget()
        try g.start()
        slide(g, from: (0.3, 0.08), to: (0.48, 0.08))
        XCTAssertEqual(system.keys, [.seekForward, .seekForward, .seekForward])
        XCTAssertEqual(hud.steps.last, "Forward")
        system.keys = []
        system.frontPlayer = true
        slide(g, from: (0.6, 0.08), to: (0.48, 0.08))
        XCTAssertTrue(system.keys.isEmpty)
        XCTAssertEqual(system.playerSeeks.reduce(0, +), -10, "two steps back, 5 seconds each")
        g.stop()
    }

    func testUndoTabsAndZoom() throws {
        let g = try makeGadget {
            $0.right = .undoRedo
            $0.left = .switchTabs
            $0.top = .zoom
        }
        try g.start()
        slide(g, from: (0.92, 0.6), to: (0.92, 0.42))
        XCTAssertEqual(system.keys, [.undo, .undo])
        system.keys = []
        slide(g, from: (0.06, 0.3), to: (0.06, 0.6))
        XCTAssertEqual(system.keys, [.nextTab, .nextTab])
        system.keys = []
        slide(g, from: (0.6, 0.92), to: (0.35, 0.92))
        XCTAssertEqual(system.keys, [.zoomOut, .zoomOut])
        g.stop()
    }

    func testSomethingThisMacCantDoSaysSo() throws {
        system.levels[.brightness] = nil
        let g = try makeGadget()
        try g.start()
        slide(g, from: (0.06, 0.3), to: (0.06, 0.6))
        XCTAssertEqual(g.lastMessage, "Brightness works on the Mac's own screen only")
        XCTAssertTrue(hud.levels.isEmpty)
        g.stop()
    }

    func testNoBacklightMeansTheTopEdgeScrollsNormally() throws {
        system.hasKeyboardBacklight = false
        let g = try makeGadget()
        try g.start()
        g.received(two(0.3, 0.92), at: t)
        XCTAssertFalse(g.engine.isClaiming(at: t))
        g.stop()
    }

    func testCornersAskTheOtherGadgets() throws {
        var mirrored = 0
        let sub = events.on(.quickAction("mirror")) { _ in mirrored += 1 }
        let g = try makeGadget()
        try g.start()
        hold(g, at: (0.92, 0.92))
        XCTAssertEqual(mirrored, 1)
        XCTAssertEqual(haptics.bumps, 1)
        hold(g, at: (0.06, 0.92))
        XCTAssertEqual(g.lastMessage, "Turn on Text Grab in Gadgets to use this corner")
        hold(g, at: (0.92, 0.06))
        XCTAssertEqual(system.played, 1)
        sub.cancel()
        g.stop()
    }

    func testOtherCornerActions() throws {
        let g = try makeGadget {
            $0.topLeft = .mute
            $0.topRight = .lockScreen
            $0.bottomLeft = .missionControl
        }
        try g.start()
        hold(g, at: (0.06, 0.92))
        hold(g, at: (0.92, 0.92))
        hold(g, at: (0.06, 0.06))
        XCTAssertEqual(system.muted, 1)
        XCTAssertEqual(system.keys, [.lockScreen])
        XCTAssertEqual(system.missionControls, 1)
        g.stop()
    }

    func testPausedDoesNothing() throws {
        let g = try makeGadget()
        try g.start()
        g.setPaused(true)
        slide(g, from: (0.92, 0.3), to: (0.92, 0.6))
        hold(g, at: (0.92, 0.06))
        XCTAssertEqual(system.levels[.volume], 0.5)
        XCTAssertEqual(system.played, 0)
        g.setPaused(false)
        slide(g, from: (0.92, 0.3), to: (0.92, 0.37))
        XCTAssertNotEqual(system.levels[.volume], 0.5)
        g.stop()
    }

    func testWithoutAccessibilityItStillWorksAndAsks() throws {
        guardFake.allowed = false
        let g = try makeGadget()
        try g.start()
        XCTAssertTrue(g.model.needsAccessibility)
        XCTAssertEqual(g.menuItems().first?.title, "Needs Accessibility: Allow…")
        slide(g, from: (0.92, 0.3), to: (0.92, 0.37))
        XCTAssertNotEqual(system.levels[.volume], 0.5)
        guardFake.allowed = true
        XCTAssertNotEqual(g.menuItems().first?.title, "Needs Accessibility: Allow…", "notices once it's allowed")
        XCTAssertTrue(guardFake.isRunning)
        g.stop()
    }

    func testNoTrackpadFailsWithAMessage() throws {
        touches.available = false
        let g = try makeGadget()
        XCTAssertThrowsError(try g.start()) { error in
            XCTAssertEqual(error.localizedDescription, "Mac Belt couldn't find a trackpad to read.")
        }
        XCTAssertNil(touches.onFrame)
    }

    func testMenuChangesAreSaved() async throws {
        let g = try makeGadget()
        try g.start()
        let edges = g.menuItems().first { $0.title == "Edges" }!
        XCTAssertEqual(edges.submenu?.items.map(\.title).first, "Right Edge: Volume")
        g.model.settings[.right] = .zoom
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        let saved = SettingsStore(directory: dir).load(EdgesSettings.self, key: "gadget.edges", default: EdgesSettings())
        XCTAssertEqual(saved.right, .zoom)
        g.stop()
    }

    func testStartStopLeavesNothingBehind() throws {
        let g = try makeGadget()
        for _ in 0..<100 {
            try g.start()
            g.stop()
        }
        XCTAssertFalse(touches.running)
        XCTAssertNil(touches.onFrame)
        XCTAssertFalse(guardFake.isRunning)
        XCTAssertEqual(touches.starts, 100)
        // Stopped: fingers do nothing.
        slide(g, from: (0.92, 0.3), to: (0.92, 0.6))
        XCTAssertEqual(system.levels[.volume], 0.5)
    }
}
