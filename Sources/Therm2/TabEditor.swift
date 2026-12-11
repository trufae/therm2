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

final class TabEditor: NSViewController {
    private let nameField = NSTextField()
    private let colorMenu = NSPopUpButton()
    private let onSave: (String?, TabColor?) -> Void
    private let close: () -> Void

    init(name: String?, color: TabColor?, onSave: @escaping (String?, TabColor?) -> Void,
         close: @escaping () -> Void) {
        self.onSave = onSave
        self.close = close
        super.init(nibName: nil, bundle: nil)
        nameField.stringValue = name ?? ""
        nameField.placeholderString = "Automatic"
        nameField.setAccessibilityLabel("Tab Name")
        nameField.target = self
        nameField.action = #selector(save)

        colorMenu.setAccessibilityLabel("Tab Color")
        colorMenu.addItem(withTitle: "Default")
        for choice in TabColor.allCases {
            colorMenu.addItem(withTitle: choice.rawValue.capitalized)
            colorMenu.lastItem?.image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
                choice.value.setFill()
                NSBezierPath(ovalIn: rect).fill()
                return true
            }
        }
        colorMenu.selectItem(withTitle: color?.rawValue.capitalized ?? "Default")
    }

    required init?(coder: NSCoder) { fatalError("Use init(name:color:onSave:close:)") }

    override func loadView() {
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Tab Name"), nameField],
            [NSTextField(labelWithString: "Color"), colorMenu]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .fill
        grid.yPlacement = .center
        nameField.widthAnchor.constraint(equalToConstant: 170).isActive = true

        let cancel = ClickableButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1B}"
        let done = ClickableButton(title: "Done", target: self, action: #selector(save))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        let actions = NSStackView(views: [cancel, done])
        let stack = NSStackView(views: [grid, actions])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        view = stack
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        nameField.selectText(nil)
    }

    @objc private func save() {
        let name = (nameField.currentEditor()?.string ?? nameField.stringValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let color = TabColor.allCases.first { $0.rawValue.capitalized == colorMenu.titleOfSelectedItem }
        onSave(name.isEmpty ? nil : name, color)
        close()
    }

    @objc private func cancel() { close() }
}
