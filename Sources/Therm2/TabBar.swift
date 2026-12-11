import AppKit

/// A single line of terminal titles, sharing the entire window width.
final class TabBar: NSView {
    private static let backgroundColor = NSColor(white: 0.09, alpha: 1)
    private static let borderColor = NSColor(white: 0.22, alpha: 1)
    private let preferences: Preferences
    private let isInteractive: Bool
    private var buttons: [TabButton] = []
    private let editor = NSPopover()
    private var colors: [TabColor?] = []
    private var selectedIndex = 0
    var onSelect: ((Int) -> Void)?
    var onEdit: ((Int) -> Void)?

    init(preferences: Preferences = .shared, isInteractive: Bool = true) {
        self.preferences = preferences
        self.isInteractive = isInteractive
        super.init(frame: .zero)
        setAccessibilityHidden(!isInteractive)
    }

    required init?(coder: NSCoder) { fatalError("Use init(preferences:isInteractive:)") }

    override var isOpaque: Bool { !preferences.glassyWindow }

    override var isHidden: Bool {
        didSet {
            if isHidden, !oldValue, editor.isShown { editor.close() }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isInteractive ? super.hitTest(point) : nil
    }

    func update(items: [(title: String, color: TabColor?)], selected: Int) {
        if buttons.count != items.count {
            editor.close()
            buttons.forEach { $0.removeFromSuperview() }
            buttons = items.indices.map { index in
                let button = TabButton(title: "", target: self, action: #selector(selectTab(_:)))
                button.tag = index
                button.onEdit = { [weak self] in self?.onEdit?(index) }
                button.isBordered = false
                button.controlSize = .mini
                button.font = .systemFont(ofSize: 10)
                button.lineBreakMode = .byTruncatingTail
                button.focusRingType = .none
                button.refusesFirstResponder = !isInteractive
                button.setAccessibilityRole(.radioButton)
                button.setAccessibilityLabel("Tab \(index + 1)")
                addSubview(button)
                return button
            }
        }
        colors = items.map(\.color)
        selectedIndex = selected
        for (index, button) in buttons.enumerated() {
            updateTitle(items[index].title, at: index)
            button.contentTintColor = index == selected ? .white : .secondaryLabelColor
            button.setAccessibilityValue(index == selected ? 1 : 0)
        }
        needsLayout = true
        needsDisplay = true
    }

    func editTab(at index: Int, name: String?, color: TabColor?,
                 onChange: @escaping (String?, TabColor?) -> Void) {
        guard buttons.indices.contains(index), let container = superview else { return }
        editor.close()
        editor.behavior = .transient
        let controller = TabEditor(name: name, color: color, onChange: onChange)
        editor.contentViewController = controller
        editor.contentSize = controller.view.fittingSize
        if isHidden {
            let anchor = NSRect(x: container.bounds.midX, y: container.bounds.minY, width: 1, height: 1)
            editor.show(relativeTo: anchor, of: container, preferredEdge: .maxY)
        } else {
            layoutSubtreeIfNeeded()
            let button = buttons[index]
            editor.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        }
    }

    func updateTitle(_ title: String, at index: Int) {
        guard buttons.indices.contains(index), buttons[index].title != title else { return }
        let button = buttons[index]
        button.title = title
        button.setAccessibilityLabel(title.isEmpty ? "Tab \(index + 1)" : title)
    }

    override func layout() {
        super.layout()
        let count = CGFloat(max(1, buttons.count))
        for (index, button) in buttons.enumerated() {
            let left = (bounds.width * CGFloat(index) / count).rounded(.down)
            let right = (bounds.width * CGFloat(index + 1) / count).rounded(.down)
            button.frame = NSRect(x: left, y: 0, width: right - left, height: bounds.height)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.backgroundColor.withAlphaComponent(preferences.backgroundAlpha).setFill()
        bounds.fill()
        for (index, button) in buttons.enumerated() {
            let selected = index == selectedIndex
            if let color = colors[index] {
                color.value.withAlphaComponent(selected ? 0.42 : 0.22).setFill()
                button.frame.fill()
            } else if selected {
                preferences.accentColor.withAlphaComponent(preferences.glassyWindow ? 0.45 : 1).setFill()
                button.frame.fill()
            }
        }
        Self.borderColor.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
        for button in buttons.dropFirst() {
            NSRect(x: button.frame.minX, y: 0, width: 1, height: bounds.height).fill()
        }
    }

    @objc private func selectTab(_ sender: NSButton) { onSelect?(sender.tag) }
}

private final class TabButton: ClickableButton {
    var onEdit: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            onEdit?()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) { onEdit?() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let event, event.type == .rightMouseDown || event.modifierFlags.contains(.command) { return true }
        return super.acceptsFirstMouse(for: event)
    }
}
