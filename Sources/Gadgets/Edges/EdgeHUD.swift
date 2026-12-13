import AppKit
import EdgesCore
import SwiftUI

/// The small slider that appears next to the matching edge of the screen while you slide.
@MainActor
protocol EdgeHUDShowing: AnyObject {
    /// A level from 0 to 1, drawn as a bar.
    func showLevel(_ value: Double, symbol: String, edge: TrackpadEdge)
    /// A step action: a symbol and a short label like "Undo".
    func showStep(_ text: String, symbol: String, edge: TrackpadEdge)
    func hide()
}

/// Gives a light tick through the trackpad. Only felt while a finger is on it.
@MainActor
protocol EdgeHaptics: AnyObject {
    func tick()
    func bump()
}

@MainActor
final class TrackpadHaptics: EdgeHaptics {
    func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    func bump() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
}

@MainActor
final class EdgeHUD: EdgeHUDShowing {
    final class Model: ObservableObject {
        @Published var value: Double?
        @Published var text = ""
        @Published var symbol = "speaker.wave.2.fill"
        @Published var vertical = true
    }

    private let model = Model()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func showLevel(_ value: Double, symbol: String, edge: TrackpadEdge) {
        model.value = value
        model.text = "\(Int((value * 100).rounded()))%"
        show(symbol: symbol, edge: edge)
    }

    func showStep(_ text: String, symbol: String, edge: TrackpadEdge) {
        model.value = nil
        model.text = text
        show(symbol: symbol, edge: edge)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        panel?.orderOut(nil)
    }

    private func show(symbol: String, edge: TrackpadEdge) {
        model.symbol = symbol
        model.vertical = edge.slidesVertically
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let size = edge.slidesVertically ? CGSize(width: 64, height: 230) : CGSize(width: 260, height: 64)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let v = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
        let margin: CGFloat = 16
        let origin: CGPoint = switch edge {
        case .left: CGPoint(x: v.minX + margin, y: v.midY - size.height / 2)
        case .right: CGPoint(x: v.maxX - size.width - margin, y: v.midY - size.height / 2)
        case .top: CGPoint(x: v.midX - size.width / 2, y: v.maxY - size.height - margin)
        case .bottom: CGPoint(x: v.midX - size.width / 2, y: v.minY + margin)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model))
        return panel
    }
}

private struct HUDView: View {
    @ObservedObject var model: EdgeHUD.Model

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial)
            if model.vertical {
                VStack(spacing: 10) {
                    Image(systemName: model.symbol).font(.system(size: 18, weight: .semibold))
                    if let value = model.value { bar(value) }
                    Text(model.text).font(.system(size: 11, weight: .medium)).monospacedDigit()
                }
                .padding(.vertical, 14)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: model.symbol).font(.system(size: 18, weight: .semibold))
                    if let value = model.value { bar(value) }
                    Text(model.text).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .frame(minWidth: 38)
                }
                .padding(.horizontal, 16)
            }
        }
        .foregroundStyle(.primary)
    }

    private func bar(_ value: Double) -> some View {
        GeometryReader { g in
            let vertical = model.vertical
            ZStack(alignment: vertical ? .bottom : .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.primary)
                    .frame(width: vertical ? nil : max(6, g.size.width * value),
                           height: vertical ? max(6, g.size.height * value) : nil)
            }
        }
        .frame(width: model.vertical ? 8 : nil, height: model.vertical ? nil : 8)
        .animation(.easeOut(duration: 0.08), value: value)
    }
}
