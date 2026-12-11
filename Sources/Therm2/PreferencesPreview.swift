import AppKit

/// A miniature terminal window with sample panes drawn at the default font size.
final class PreferencesPreview: NSView {
    private static let titlebarHeight: CGFloat = 26
    private let preferences: Preferences
    private let tabBar: TabBar

    init(preferences: Preferences) {
        self.preferences = preferences
        tabBar = TabBar(preferences: preferences, isInteractive: false)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.24).cgColor
        tabBar.update(items: [("Shell", nil), ("Logs", nil)], selected: 0)
        addSubview(tabBar)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Terminal window preview")
    }

    required init?(coder: NSCoder) { fatalError("Use init(preferences:)") }
    override var isFlipped: Bool { true }

    func refresh() {
        needsLayout = true
        needsDisplay = true
        tabBar.needsDisplay = true
    }

    override func layout() {
        super.layout()
        let interior = bounds.insetBy(dx: 1, dy: 1)
        let height = preferences.visibleTabBarHeight
        tabBar.isHidden = height == 0
        tabBar.frame = NSRect(x: interior.minX, y: interior.maxY - height, width: interior.width, height: height)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Give the translucent preview a neutral backdrop inside its window outline.
        NSColor(white: 0.19, alpha: 1).setFill()
        bounds.fill()
        let interior = bounds.insetBy(dx: 1, dy: 1)
        let titlebar = NSRect(x: interior.minX, y: interior.minY, width: interior.width, height: Self.titlebarHeight)
        drawTitlebar(titlebar)

        let paneHeight = max(0, interior.height - Self.titlebarHeight - preferences.visibleTabBarHeight)
        let leftWidth = floor(interior.width * 0.6)
        let left = NSRect(x: interior.minX, y: titlebar.maxY, width: leftWidth, height: paneHeight)
        let divider = NSRect(x: left.maxX, y: left.minY, width: SplitView.dividerWidth, height: paneHeight)
        let right = NSRect(x: divider.maxX, y: left.minY, width: max(0, interior.maxX - divider.maxX), height: paneHeight)
        preferences.accentColor.setFill()
        divider.fill()
        drawPane(left, lines: ["$ echo 'Hello, world!'", "Hello, world!", "$ _"], dimming: 0)
        drawPane(right, lines: ["$ pwd", "~/projects", "$ _"], dimming: preferences.inactiveTextDimming)
    }

    private func drawTitlebar(_ rect: NSRect) {
        preferences.terminalBackgroundColor.setFill()
        rect.fill()
        NSColor(white: 1, alpha: 0.08).setFill()
        rect.fill()
        NSRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1).fill()

        let lights: [NSColor] = [.systemRed, .systemYellow, .systemGreen]
        for (index, color) in lights.enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.minX + 12 + CGFloat(index) * 14, y: rect.midY - 4,
                                       width: 8, height: 8)).fill()
        }
        if !preferences.emptyWindowTitle {
            let title = NSAttributedString(string: "Therm2", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ])
            let size = title.size()
            title.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
    }

    private func drawPane(_ rect: NSRect, lines: [String], dimming: Double) {
        let brightness = preferences.glassyWindow && preferences.dimBackground ? CGFloat(1 - dimming / 2) : 1
        preferences.backgroundColor(brightness: brightness).withAlphaComponent(preferences.backgroundAlpha).setFill()
        rect.fill()
        NSGraphicsContext.saveGraphicsState()
        let margin = preferences.borderMargin
        let textRect = rect.insetBy(dx: margin, dy: margin)
        guard textRect.width > 0, textRect.height > 0 else {
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        NSBezierPath(rect: textRect).addClip()
        let font = preferences.font(size: preferences.defaultFontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(white: 0.86 * (preferences.glassyWindow ? 1 - dimming : 1), alpha: 1)
        ]
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: NSPoint(x: textRect.minX, y: textRect.minY + CGFloat(index) * lineHeight),
                                   withAttributes: attributes)
        }
        NSGraphicsContext.restoreGraphicsState()
        if !preferences.glassyWindow {
            NSColor.black.withAlphaComponent(dimming).setFill()
            rect.fill()
        }
    }
}
