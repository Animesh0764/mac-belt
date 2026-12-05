import AppKit
import ConvertCore
import SwiftUI

enum ConvertPhase: Equatable {
    case idle
    /// Files hovering over the button.
    case targeted
    case choosing([ConvertAction])
    case working(String)
}

/// The floating button. Tests use a fake.
@MainActor
protocol ConvertButtonPresenting: AnyObject {
    var isShown: Bool { get }
    /// Its centre on screen, so it can be remembered.
    var center: CGPoint? { get }
    var onDrop: (([URL]) -> Void)? { get set }
    var onClick: (() -> Void)? { get set }
    var onMoved: ((CGPoint) -> Void)? { get set }
    var onChoose: ((ConvertAction) -> Void)? { get set }
    var onCancel: (() -> Void)? { get set }
    func show(at center: CGPoint?)
    func hide()
    func update(_ phase: ConvertPhase)
}

@MainActor
final class ConvertButtonPanel: ConvertButtonPresenting {
    static let buttonSize: CGFloat = 64
    static let bubbleSize: CGFloat = 52

    final class Model: ObservableObject {
        @Published var phase: ConvertPhase = .idle
        var choose: ((ConvertAction) -> Void)?
        var cancel: (() -> Void)?
    }

    private let model = Model()
    private var panel: NSPanel?
    private var clickMonitor: Any?
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    var onMoved: ((CGPoint) -> Void)?
    var onChoose: ((ConvertAction) -> Void)? {
        didSet { model.choose = { [weak self] in self?.onChoose?($0) } }
    }
    var onCancel: (() -> Void)? {
        didSet { model.cancel = { [weak self] in self?.onCancel?() } }
    }

    var isShown: Bool { panel?.isVisible ?? false }
    var center: CGPoint? { panel.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) } }

    func show(at center: CGPoint?) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let c = center.flatMap(Self.onScreen) ?? Self.defaultCenter()
        setSide(Self.buttonSize, center: c)
        panel.orderFrontRegardless()
    }

    func hide() {
        removeMonitor()
        panel?.orderOut(nil)
    }

    func update(_ phase: ConvertPhase) {
        model.phase = phase
        guard let panel, let c = center else { return }
        removeMonitor()
        if case .choosing(let actions) = phase {
            let r = RadialLayout.radius(count: actions.count, itemSize: Self.bubbleSize)
            setSide(2 * (r + Self.bubbleSize / 2 + 6), center: c)
            // Clicking anywhere else cancels.
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.onCancel?() }
            }
        } else if panel.frame.width != Self.buttonSize {
            setSide(Self.buttonSize, center: c)
        }
        (panel.contentView as? ButtonContainer)?.acceptsMouseItself = !isChoosing(phase)
    }

    private func isChoosing(_ phase: ConvertPhase) -> Bool {
        if case .choosing = phase { return true } else { return false }
    }

    private func setSide(_ side: CGFloat, center c: CGPoint) {
        panel?.setFrame(NSRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side), display: true)
    }

    private func removeMonitor() {
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
    }

    /// Right edge, a bit below the middle of the main screen.
    private static func defaultCenter() -> CGPoint {
        let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .init(x: 0, y: 0, width: 1440, height: 875)
        return CGPoint(x: f.maxX - buttonSize / 2 - 24, y: f.midY - 120)
    }

    /// A remembered spot, if it's still on a connected screen.
    private static func onScreen(_ p: CGPoint) -> CGPoint? {
        NSScreen.screens.contains { $0.visibleFrame.insetBy(dx: -8, dy: -8).contains(p) } ? p : nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let container = ButtonContainer()
        container.onDrop = { [weak self] urls in self?.onDrop?(urls) }
        container.onClick = { [weak self] in self?.onClick?() }
        container.onTargeted = { [weak self] on in
            guard let self else { return }
            if self.model.phase == .idle || self.model.phase == .targeted { self.model.phase = on ? .targeted : .idle }
        }
        container.onMoved = { [weak self] in
            if let c = self?.center { self?.onMoved?(c) }
        }
        let host = NSHostingView(rootView: ConvertBubbles(model: model))
        host.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        panel.contentView = container
        return panel
    }
}

/// Takes file drops, a click (pick files) and a drag (move the button) while idle; while the
/// options are showing, the SwiftUI bubbles underneath get the clicks instead.
private final class ButtonContainer: NSView {
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    var onTargeted: ((Bool) -> Void)?
    var onMoved: (() -> Void)?
    var acceptsMouseItself = true
    private var dragStart: NSPoint?
    private var moved = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard acceptsMouseItself else { return super.hitTest(point) }
        return frame.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let window else { return }
        let now = NSEvent.mouseLocation
        if !moved, hypot(now.x - start.x, now.y - start.y) < 3 { return }
        moved = true
        window.setFrameOrigin(NSPoint(x: window.frame.origin.x + now.x - start.x, y: window.frame.origin.y + now.y - start.y))
        dragStart = now
    }

    override func mouseUp(with event: NSEvent) {
        if moved { onMoved?() } else { onClick?() }
        dragStart = nil
    }

    private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard acceptsMouseItself, !fileURLs(sender).isEmpty else { return [] }
        onTargeted?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onTargeted?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        let urls = fileURLs(sender)
        guard !urls.isEmpty else { return false }
        DispatchQueue.main.async { self.onDrop?(urls) }
        return true
    }
}

private struct ConvertBubbles: View {
    @ObservedObject var model: ConvertButtonPanel.Model

    var body: some View {
        GeometryReader { geo in
            let mid = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                switch model.phase {
                case .choosing(let actions):
                    let r = RadialLayout.radius(count: actions.count, itemSize: ConvertButtonPanel.bubbleSize)
                    let offsets = RadialLayout.offsets(count: actions.count, radius: r)
                    ForEach(Array(actions.enumerated()), id: \.offset) { i, action in
                        Bubble(action: action) { model.choose?(action) }
                            .position(x: mid.x + offsets[i].x, y: mid.y - offsets[i].y)
                    }
                    Button { model.cancel?() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Cancel")
                    .position(mid)
                default:
                    Main(phase: model.phase).position(mid)
                }
            }
        }
    }
}

private struct Main: View {
    let phase: ConvertPhase

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.3), Color(red: 0.93, green: 0.36, blue: 0.27)],
                                     startPoint: .top, endPoint: .bottom))
            Circle().strokeBorder(.white.opacity(phase == .targeted ? 0.95 : 0), lineWidth: 3)
            if case .working = phase {
                ProgressView().controlSize(.small).tint(.white)
            } else {
                VStack(spacing: 1) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 18, weight: .bold))
                    Text("Convert").font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
        }
        .frame(width: ConvertButtonPanel.buttonSize - 8, height: ConvertButtonPanel.buttonSize - 8)
        .scaleEffect(phase == .targeted ? 1.1 : 1)
        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
        .animation(.easeOut(duration: 0.15), value: phase)
        .help(helpText)
    }

    private var helpText: String {
        if case .working(let what) = phase { return what }
        return "Drop files here to convert them, or click to choose. Drag to move."
    }
}

private struct Bubble: View {
    let action: ConvertAction
    let tap: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: tap) {
            VStack(spacing: 2) {
                Image(systemName: action.symbol).font(.system(size: 14, weight: .semibold))
                Text(action.title).font(.system(size: 10, weight: .semibold))
            }
            .frame(width: ConvertButtonPanel.bubbleSize, height: ConvertButtonPanel.bubbleSize)
            .background(hover ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.regularMaterial), in: Circle())
            .foregroundStyle(hover ? .white : .primary)
            .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
