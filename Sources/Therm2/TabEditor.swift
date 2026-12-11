import AppKit

enum TabColor: String, CaseIterable {
    case red, orange, yellow, green, teal, blue, purple, pink

    var value: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        }
    }
}

final class TabEditor: NSViewController, NSTextFieldDelegate {
    private static let palette: [TabColor?] = [nil] + TabColor.allCases
    private let nameField = NSTextField()
    private var colorButtons: [NSButton] = []
    private var color: TabColor?
    private let onChange: (String?, TabColor?) -> Void

    init(name: String?, color: TabColor?, onChange: @escaping (String?, TabColor?) -> Void) {
        self.color = color
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
        nameField.stringValue = name ?? ""
        nameField.placeholderString = "Automatic"
        nameField.setAccessibilityLabel("Tab Name")
        nameField.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("Use init(name:color:onChange:)") }

    override func loadView() {
        colorButtons = Self.palette.enumerated().map { index, choice in
            let button = ClickableButton(title: "", target: self, action: #selector(colorSelected(_:)))
            let label = choice?.rawValue.capitalized ?? "Default Tab Color"
            button.tag = index
            button.isBordered = false
            button.setButtonType(.pushOnPushOff)
            button.imagePosition = .imageOnly
            button.image = Self.swatch(for: choice, selected: false)
            button.alternateImage = Self.swatch(for: choice, selected: true)
            button.state = choice == color ? .on : .off
            button.toolTip = label
            button.setAccessibilityLabel(label)
            return button
        }
        let palette = NSStackView(views: colorButtons)
        palette.spacing = 4
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Tab Name"), nameField],
            [NSTextField(labelWithString: "Color"), palette]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        grid.yPlacement = .center

        let stack = NSStackView(views: [grid])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        view = stack
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        nameField.selectText(nil)
    }

    func controlTextDidChange(_ notification: Notification) {
        applyChanges()
    }

    @objc private func colorSelected(_ sender: NSButton) {
        color = Self.palette[sender.tag]
        for button in colorButtons { button.state = button === sender ? .on : .off }
        applyChanges()
    }

    private func applyChanges() {
        let name = (nameField.currentEditor()?.string ?? nameField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        onChange(name.isEmpty ? nil : name, color)
    }

    private static func swatch(for color: TabColor?, selected: Bool) -> NSImage {
        NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            let square = rect.insetBy(dx: 3, dy: 3)
            if let color {
                color.value.setFill()
                square.fill()
            } else {
                NSColor.secondaryLabelColor.setStroke()
                let path = NSBezierPath(rect: square.insetBy(dx: 0.5, dy: 0.5))
                path.move(to: NSPoint(x: square.minX + 1, y: square.minY + 1))
                path.line(to: NSPoint(x: square.maxX - 1, y: square.maxY - 1))
                path.stroke()
            }
            if selected {
                NSColor.labelColor.setStroke()
                NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
            }
            return true
        }
    }
}
