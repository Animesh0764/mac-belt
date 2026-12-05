import AppKit
@preconcurrency import AVFoundation
import QuartzCore

struct CameraInfo: Equatable {
    let id: String
    let name: String
}

enum CameraAccess: Equatable {
    case granted
    case notAsked
    case denied
}

enum MirrorError: Error {
    case noCamera
}

/// The live camera picture. Tests use a fake: no camera is ever opened in tests.
@MainActor
protocol CameraFeed: AnyObject {
    var isRunning: Bool { get }
    func cameras() -> [CameraInfo]
    /// Turns the camera on and returns a layer showing it. nil `cameraID`: the default camera.
    func start(cameraID: String?, mirrored: Bool) throws -> CALayer
    /// Turns the camera off (the green light goes out).
    func stop()
}

/// The floating mirror window. Tests use a fake.
@MainActor
protocol MirrorWindowing: AnyObject {
    var isShown: Bool { get }
    /// Called when you click elsewhere (if enabled) or press Esc.
    var onDismiss: (() -> Void)? { get set }
    func show(_ layer: CALayer, frame: CGRect, cornerRadius: CGFloat, closeOnClickAway: Bool)
    func hide()
}

// MARK: - Real camera

@MainActor
final class AVCameraFeed: CameraFeed {
    private var session: AVCaptureSession?
    /// AVCaptureSession's start/stop block, so they run off the main thread, in order.
    private let queue = DispatchQueue(label: "macbelt.mirror.camera")

    var isRunning: Bool { session != nil }

    static var access: CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    private static func discovery() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    func cameras() -> [CameraInfo] {
        Self.discovery().map { CameraInfo(id: $0.uniqueID, name: $0.localizedName) }
    }

    func start(cameraID: String?, mirrored: Bool) throws -> CALayer {
        stop()
        let device = cameraID.flatMap { id in Self.discovery().first { $0.uniqueID == id } }
            ?? AVCaptureDevice.default(for: .video)
        guard let device else { throw MirrorError.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        let session = AVCaptureSession()
        session.beginConfiguration()
        session.sessionPreset = .high
        guard session.canAddInput(input) else { throw MirrorError.noCamera }
        session.addInput(input)
        session.commitConfiguration()

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
        self.session = session
        queue.async { session.startRunning() }
        return layer
    }

    func stop() {
        guard let session else { return }
        self.session = nil
        queue.async { session.stopRunning() }
    }
}

// MARK: - Real window

@MainActor
final class MirrorWindow: MirrorWindowing {
    private var panel: MirrorPanel?
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    var onDismiss: (() -> Void)?

    var isShown: Bool { panel?.isVisible ?? false }

    func show(_ layer: CALayer, frame: CGRect, cornerRadius: CGFloat, closeOnClickAway: Bool) {
        let panel = self.panel ?? MirrorPanel()
        self.panel = panel
        panel.setFrame(frame, display: false)

        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        panel.contentView = view
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()

        removeMonitors()
        if closeOnClickAway {
            // Clicks in other apps. Clicks on the mirror itself (to move it) don't count.
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.onDismiss?() }
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, event.window === self?.panel else { return event }  // Esc
            self?.onDismiss?()
            return nil
        }
    }

    func hide() {
        removeMonitors()
        panel?.orderOut(nil)
        panel?.contentView = nil  // drops the camera layer
    }

    private func removeMonitors() {
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
        keyMonitor = nil
    }
}

/// Borderless, floats over other windows and full-screen apps, can be dragged anywhere,
/// and takes Esc without bringing Mac Belt to the front.
private final class MirrorPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
}
