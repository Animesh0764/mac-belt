import AppKit
import XCTest
@testable import BeltKit
@testable import MirrorCore
@testable import MirrorGadget

final class MirrorCoreTests: XCTestCase {
    func testSizes() {
        XCTAssertEqual(MirrorLayout.size(.medium, .rounded), CGSize(width: 280, height: 210), "4:3 like a webcam")
        XCTAssertEqual(MirrorLayout.size(.small, .circle), CGSize(width: 200, height: 200))
        XCTAssertEqual(MirrorLayout.size(.large, .rounded).width, 380)
    }

    func testSitsTopRightUnderTheMenuBar() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let f = MirrorLayout.frame(in: visible, size: CGSize(width: 280, height: 210))
        XCTAssertEqual(f, CGRect(x: 1150, y: 655, width: 280, height: 210))
        // A second screen to the right.
        let right = MirrorLayout.frame(in: CGRect(x: 1440, y: 100, width: 1920, height: 1050), size: CGSize(width: 200, height: 200))
        XCTAssertEqual(right.maxX, 3350)
        XCTAssertEqual(right.maxY, 1140)
    }

    func testCornerRadius() {
        XCTAssertEqual(MirrorLayout.cornerRadius(.circle, size: CGSize(width: 200, height: 200)), 100)
        XCTAssertEqual(MirrorLayout.cornerRadius(.rounded, size: CGSize(width: 280, height: 210)), 16)
    }

    func testSettingsDecodeOldAndBadFiles() throws {
        let s = try JSONDecoder().decode(MirrorSettings.self, from: Data(#"{"size":"large","shape":"triangle"}"#.utf8))
        XCTAssertEqual(s.size, .large)
        XCTAssertEqual(s.shape, .rounded, "unknown values fall back to the default")
        XCTAssertTrue(s.mirrored)
        XCTAssertEqual(s.hotkey, "ctrl+opt+c")
        XCTAssertNil(s.cameraID)
    }
}

// MARK: - Fakes

@MainActor
private final class FakeFeed: CameraFeed {
    var isRunning = false
    var list = [CameraInfo(id: "built-in", name: "FaceTime HD Camera")]
    var starts: [(String?, Bool)] = []
    var fail = false
    func cameras() -> [CameraInfo] { list }
    func start(cameraID: String?, mirrored: Bool) throws -> CALayer {
        if fail { throw MirrorError.noCamera }
        starts.append((cameraID, mirrored))
        isRunning = true
        return CALayer()
    }
    func stop() { isRunning = false }
}

@MainActor
private final class FakeWindow: MirrorWindowing {
    var isShown = false
    var onDismiss: (() -> Void)?
    var frames: [CGRect] = []
    var radii: [CGFloat] = []
    var clickAway: [Bool] = []
    func show(_ layer: CALayer, frame: CGRect, cornerRadius: CGFloat, closeOnClickAway: Bool) {
        isShown = true
        frames.append(frame)
        radii.append(cornerRadius)
        clickAway.append(closeOnClickAway)
    }
    func hide() { isShown = false }
}

// MARK: - Gadget

@MainActor
final class MirrorGadgetTests: XCTestCase {
    private var dir: URL!
    private var hotkeys: HotkeyCenter!
    private var feed: FakeFeed!
    private var window: FakeWindow!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("macbelt-mirror-\(UUID().uuidString)")
        hotkeys = HotkeyCenter()
        feed = FakeFeed()
        window = FakeWindow()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func makeGadget(access: CameraAccess = .granted, hotkey: String? = nil) throws -> MirrorGadget {
        var s = MirrorSettings()
        if let hotkey { s.hotkey = hotkey } else { s.hotkeyEnabled = false }
        let store = SettingsStore(directory: dir)
        try store.save(s, key: "gadget.mirror")
        let ui = BeltUI()
        ui.toastsEnabled = false
        let ctx = GadgetContext(id: "mirror", store: store, hotkeys: hotkeys, permissions: PermissionBroker(),
                                events: EventBus(), ui: ui)
        let g = MirrorGadget(context: ctx)
        g.feed = feed
        g.window = window
        g.access = { access }
        g.requestAccess = { _ in XCTFail("unexpected permission prompt") }
        g.openCameraSettings = {}
        g.screenFrame = { CGRect(x: 0, y: 0, width: 1440, height: 875) }
        return g
    }

    /// Lets the settings sink (which hops to the main queue) run.
    private func settle() async {
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
    }

    func testToggleShowsThenHidesAndTheCameraIsOnOnlyWhileShowing() throws {
        let g = try makeGadget()
        try g.start()
        XCTAssertFalse(feed.isRunning)
        g.toggle()
        XCTAssertTrue(window.isShown)
        XCTAssertTrue(feed.isRunning)
        XCTAssertEqual(window.frames.last, CGRect(x: 1150, y: 655, width: 280, height: 210))
        XCTAssertEqual(feed.starts.first?.1, true, "mirrored by default")
        g.toggle()
        XCTAssertFalse(window.isShown)
        XCTAssertFalse(feed.isRunning, "camera off the moment it closes")
        g.stop()
    }

    func testClickAwayOrEscClosesAndStopsTheCamera() throws {
        let g = try makeGadget()
        try g.start()
        g.open()
        XCTAssertEqual(window.clickAway, [true])
        window.onDismiss?()
        XCTAssertFalse(window.isShown)
        XCTAssertFalse(feed.isRunning)
        g.stop()
    }

    func testTurningTheGadgetOffTurnsTheCameraOff() throws {
        let g = try makeGadget()
        try g.start()
        g.open()
        g.stop()
        XCTAssertFalse(window.isShown)
        XCTAssertFalse(feed.isRunning)
        XCTAssertNil(window.onDismiss)
        g.open()
        XCTAssertFalse(feed.isRunning, "off means off")
    }

    func testFirstTimeAsksForPermissionThenShows() async throws {
        let g = try makeGadget(access: .notAsked)
        var asked = 0
        g.requestAccess = { done in asked += 1; done(true) }
        try g.start()
        g.open()
        await settle()
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(window.isShown)
        g.stop()
    }

    func testSayingNoToThePromptExplainsAndShowsNothing() async throws {
        let g = try makeGadget(access: .notAsked)
        g.requestAccess = { done in done(false) }
        var opened = 0
        g.openCameraSettings = { opened += 1 }
        try g.start()
        g.open()
        await settle()
        XCTAssertFalse(window.isShown)
        XCTAssertFalse(feed.isRunning)
        XCTAssertEqual(opened, 1)
        XCTAssertTrue(g.lastMessage?.contains("under Camera") ?? false)
        g.stop()
    }

    func testDeniedPointsToSettings() throws {
        let g = try makeGadget(access: .denied)
        var opened = 0
        g.openCameraSettings = { opened += 1 }
        try g.start()
        XCTAssertEqual(g.menuItems().first?.title, "Needs Camera: Allow…")
        g.open()
        XCTAssertEqual(opened, 1)
        XCTAssertFalse(feed.isRunning)
        g.stop()
    }

    func testNoCamera() throws {
        feed.fail = true
        let g = try makeGadget()
        try g.start()
        g.open()
        XCTAssertFalse(window.isShown)
        XCTAssertEqual(g.lastMessage, "Couldn't find a camera to show")
        g.stop()
    }

    func testChangingOptionsWhileShowingAppliesThemStraightAway() async throws {
        feed.list.append(CameraInfo(id: "iphone", name: "iPhone Camera"))
        let g = try makeGadget()
        try g.start()
        g.open()
        g.model.settings.shape = .circle
        g.model.settings.cameraID = "iphone"
        g.model.settings.mirrored = false
        await settle()
        XCTAssertTrue(window.isShown)
        XCTAssertEqual(window.radii.last, 140, "circle")
        XCTAssertEqual(feed.starts.last?.0, "iphone")
        XCTAssertEqual(feed.starts.last?.1, false)
        g.stop()
    }

    func testOptionsDontOpenTheMirror() async throws {
        let g = try makeGadget()
        try g.start()
        g.model.settings.size = .large
        await settle()
        XCTAssertFalse(window.isShown)
        XCTAssertFalse(feed.isRunning)
        g.stop()
    }

    func testMenu() throws {
        let g = try makeGadget(hotkey: "ctrl+opt+cmd+shift+f8")
        try g.start()
        let titles = g.menuItems().map(\.title)
        XCTAssertTrue(titles.first?.hasPrefix("Show Mirror") ?? false)
        XCTAssertFalse(titles.contains("Camera"), "one camera: no camera menu")
        feed.list.append(CameraInfo(id: "iphone", name: "iPhone Camera"))
        let camera = try XCTUnwrap(g.menuItems().first { $0.title == "Camera" }?.submenu)
        XCTAssertEqual(camera.items.map(\.title), ["FaceTime HD Camera", "iPhone Camera"])
        XCTAssertEqual(camera.items.first?.state, .on, "the default camera is ticked")
        g.open()
        XCTAssertTrue(g.menuItems().first?.title.hasPrefix("Hide Mirror") ?? false)
        g.stop()
    }

    func testStartStopHundredTimesLeavesNothingBehind() throws {
        _ = try makeGadget(hotkey: "ctrl+opt+cmd+shift+f8")
        for _ in 0..<100 {
            let ui = BeltUI(); ui.toastsEnabled = false
            let ctx = GadgetContext(id: "mirror", store: SettingsStore(directory: dir), hotkeys: hotkeys,
                                    permissions: PermissionBroker(), events: EventBus(), ui: ui)
            let g = MirrorGadget(context: ctx)
            g.feed = feed
            g.window = window
            g.access = { .granted }
            g.screenFrame = { CGRect(x: 0, y: 0, width: 1440, height: 875) }
            try g.start()
            g.open()
            XCTAssertEqual(hotkeys.registeredCount, 1)
            g.stop()
            XCTAssertFalse(feed.isRunning)
        }
        XCTAssertEqual(hotkeys.registeredCount, 0)
        XCTAssertFalse(window.isShown)
    }
}
