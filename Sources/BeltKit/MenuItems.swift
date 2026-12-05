import AppKit

/// An NSMenuItem that runs a closure, so gadgets don't need @objc targets.
public final class BeltMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    public init(_ title: String, symbol: String? = nil, checked: Bool = false, enabled: Bool = true,
                key: String = "", handler: (() -> Void)? = nil) {
        super.init(title: title, action: handler == nil ? nil : #selector(fire), keyEquivalent: key)
        self.handler = handler
        self.target = self
        self.state = checked ? .on : .off
        self.isEnabled = enabled && handler != nil
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    /// A submenu item.
    public convenience init(_ title: String, symbol: String? = nil, submenu items: [NSMenuItem]) {
        self.init(title, symbol: symbol)
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        self.submenu = menu
        self.isEnabled = true
    }

    /// A grey, non-clickable line (status text).
    public static func label(_ title: String, symbol: String? = nil) -> BeltMenuItem {
        BeltMenuItem(title, symbol: symbol, enabled: false)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler?() }
}

/// Whether the Mac Belt menu shows each gadget's items inline under a heading (roomy), or
/// collapses each gadget into one row with a submenu (compact). A native menu can't be given
/// a maximum height: it only scrolls once it hits the bottom of the screen, which is easy to
/// miss. So when the full menu wouldn't fit comfortably, we go compact.
public enum MenuLayout {
    /// Approximate heights of menu rows, in points.
    static let rowHeight: CGFloat = 22
    static let headerHeight: CGFloat = 20
    static let separatorHeight: CGFloat = 11
    /// The full menu may use up to this share of the screen's height.
    static let maxShare: CGFloat = 0.75

    /// `itemsPerGadget`: how many rows each running gadget would add (separators count too).
    /// `fixedRows`: the rows that are always there (Gadgets…, Settings…, Quit…).
    public static func shouldCompact(itemsPerGadget: [Int], fixedRows: Int, screenHeight: CGFloat) -> Bool {
        let gadgets = itemsPerGadget.reduce(CGFloat(0)) { sum, n in
            sum + headerHeight + CGFloat(n) * rowHeight + separatorHeight
        }
        let total = gadgets + CGFloat(fixedRows) * rowHeight + separatorHeight
        return total > screenHeight * maxShare
    }
}
