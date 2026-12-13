import AppKit
import BeltKit
import ConvertCore
import SwiftUI
import UniformTypeIdentifiers

/// A floating Convert button: drop files on it and pick what to turn them into. Images to
/// other formats or a PDF, smaller images, a PDF's text, videos to MP4 or smaller, a video's
/// sound. Everything happens on your Mac; results are saved next to the originals.
@MainActor
public final class ConvertGadget: Gadget {
    public static let info = GadgetInfo(
        id: "convert",
        name: "Convert",
        symbol: "arrow.triangle.2.circlepath",
        summary: "Drop a file on the floating Convert button: images to JPG, PNG, HEIC or PDF, smaller images and videos, a PDF's text, a video's sound."
    )

    private let context: GadgetContext
    /// Edges' corners can ask for this gadget's main action.
    private var quickAction: EventBus.Subscription?
    private var settings: ConvertSettings
    private var running = false
    private var pending: [URL] = []
    private(set) var phase: ConvertPhase = .idle
    /// What the last conversion wrote, for "Show in Finder".
    private(set) var lastOutputs: [URL] = []
    /// The last toast, for tests.
    private(set) var lastMessage: String?

    // Injected by tests (no windows, no real files changed outside a temp folder).
    lazy var button: ConvertButtonPresenting = ConvertButtonPanel()
    var engine: ConvertEngine = SystemConvertEngine()
    var chooseFiles: () -> [URL] = ConvertGadget.chooseFilesPanel
    var reveal: ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }
    var fileSize: (URL) -> Int64? = { url in
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0.map(Int64.init) }
    }

    public required init(context: GadgetContext) {
        self.context = context
        self.settings = context.settings.load(ConvertSettings.self, default: ConvertSettings())
    }

    // MARK: - Lifecycle

    public func start() throws {
        running = true
        button.onDrop = { [weak self] urls in self?.dropped(urls) }
        button.onClick = { [weak self] in self?.pickFiles() }
        button.onMoved = { [weak self] c in self?.remember(c) }
        button.onChoose = { [weak self] action in self?.choose(action) }
        button.onCancel = { [weak self] in self?.cancel() }
        if settings.showButton { showButton() }
        quickAction = context.events.on(.quickAction(Self.info.id)) { [weak self] _ in guard let self else { return }; self.setButtonVisible(!self.settings.showButton) }
    }

    public func stop() {
        quickAction?.cancel()
        quickAction = nil
        running = false
        pending = []
        setPhase(.idle)
        button.hide()
        button.onDrop = nil
        button.onClick = nil
        button.onMoved = nil
        button.onChoose = nil
        button.onCancel = nil
    }

    private func showButton() {
        let saved = settings.buttonX.flatMap { x in settings.buttonY.map { CGPoint(x: x, y: $0) } }
        button.show(at: saved)
    }

    func setButtonVisible(_ visible: Bool) {
        settings.showButton = visible
        context.settings.save(settings)
        guard running else { return }
        visible ? showButton() : button.hide()
    }

    private func remember(_ center: CGPoint) {
        settings.buttonX = center.x
        settings.buttonY = center.y
        context.settings.save(settings)
    }

    // MARK: - Converting

    func dropped(_ urls: [URL]) {
        guard running else { return }
        if case .working = phase {
            show("Still converting. Drop again when it's done.", symbol: "hourglass")
            return
        }
        let actions = ConvertPlan.actions(for: urls)
        guard !actions.isEmpty else {
            show("Convert works with images, PDFs and videos, one kind at a time", symbol: "questionmark.circle")
            setPhase(.idle)
            return
        }
        pending = urls
        // The options appear around the button, so make sure it's there.
        if !button.isShown { showButton() }
        setPhase(.choosing(actions))
    }

    func cancel() {
        pending = []
        setPhase(.idle)
    }

    func choose(_ action: ConvertAction) {
        let files = pending
        pending = []
        guard running, !files.isEmpty else { return }
        setPhase(.working("Converting \(files.count == 1 ? files[0].lastPathComponent : "\(files.count) files")…"))
        Task { await convert(action, files) }
    }

    func convert(_ action: ConvertAction, _ files: [URL]) async {
        defer { if running { setPhase(.idle) } }
        do {
            let outputs = try await engine.run(action, on: files)
            lastOutputs = outputs
            let shrinking = action == .compressImage || action == .compressVideo
            let before = shrinking ? files.compactMap(fileSize).reduce(0, +) : nil
            let after = shrinking ? outputs.compactMap(fileSize).reduce(0, +) : nil
            show(ConvertPlan.summary(outputs: outputs, before: before, after: after), symbol: "checkmark.circle")
        } catch {
            show(error.localizedDescription, symbol: "exclamationmark.triangle")
        }
    }

    func pickFiles() {
        guard running else { return }
        let urls = chooseFiles()
        if !urls.isEmpty { dropped(urls) }
    }

    private func setPhase(_ p: ConvertPhase) {
        phase = p
        button.update(p)
    }

    private func show(_ message: String, symbol: String) {
        lastMessage = message
        context.toast(message, symbol: symbol, duration: 3)
    }

    // MARK: - Menu

    public func menuItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = [
            BeltMenuItem("Convert Files…", symbol: "arrow.triangle.2.circlepath") { [weak self] in
                DispatchQueue.main.async { self?.pickFiles() }
            },
            BeltMenuItem("Show Convert Button", checked: settings.showButton) { [weak self] in
                guard let self else { return }
                self.setButtonVisible(!self.settings.showButton)
            },
        ]
        if !lastOutputs.isEmpty {
            items.append(BeltMenuItem("Show Last Result in Finder", symbol: "folder") { [weak self] in
                guard let self else { return }
                self.reveal(self.lastOutputs)
            })
        }
        return items
    }

    public func settingsView() -> AnyView? {
        AnyView(Form {
            Section {
                Text("Drop images, PDFs or videos on the floating Convert button, or click it to choose files. Results are saved next to the originals, which are never changed. Everything happens on your Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("What it can do") {
                Text("Images (JPG, PNG, HEIC, TIFF, GIF, AVIF, WebP, BMP): convert to JPG, PNG, HEIC, TIFF, GIF or AVIF; combine into one PDF; compress (at most 2560 px, 60% quality).")
                Text("PDFs: save the text, including scanned pages, read on your Mac.")
                Text("Videos (MOV, MP4, M4V): convert to MP4; compress (HEVC, at most 1080p); save the sound as M4A.")
            }
            .font(.callout)
        }.formStyle(.grouped))
    }

    private static func chooseFilesPanel() -> [URL] {
        let panel = NSOpenPanel()
        panel.message = "Choose images, PDFs or videos to convert"
        panel.prompt = "Choose"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .pdf, .movie]
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.urls : []
    }
}
