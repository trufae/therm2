import AppKit

final class PreferencesWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private let preferences: Preferences
    private let background = NSColorWell()
    private let accent = NSColorWell()
    private let showTabBar = ClickableButton(checkboxWithTitle: "Show tab bar", target: nil, action: nil)
    private let tabHeight = NSSlider(
        value: Double(Preferences.defaultTabHeight), minValue: Double(Preferences.tabHeightRange.lowerBound),
        maxValue: Double(Preferences.tabHeightRange.upperBound), target: nil, action: nil
    )
    private let tabHeightValue = NSTextField(labelWithString: "")
    private let fontFamily = NSPopUpButton()
    private let fontSize = NSTextField(string: "13")
    private let fontSizeStepper = NSStepper()
    private let borderMargin = NSTextField(string: "0")
    private let borderMarginStepper = NSStepper()
    private let scrollbackMode = NSPopUpButton()
    private let scrollbackLimit = NSTextField(string: "1000")
    private let directory = NSPopUpButton()
    private let shell = NSTextField(string: "")
    private let dimming = NSSlider(value: 45, minValue: 0, maxValue: 75, target: nil, action: nil)
    private let dimmingValue = NSTextField(labelWithString: "30%")
    private let dimBackground = ClickableButton(checkboxWithTitle: "Dim background", target: nil, action: nil)
    private let notch = ClickableButton(checkboxWithTitle: "Ignore notch in fullscreen", target: nil, action: nil)
    private let nativeFullscreen = ClickableButton(checkboxWithTitle: "Use native fullscreen", target: nil, action: nil)
    private let emptyTitle = ClickableButton(checkboxWithTitle: "Use an empty window title", target: nil, action: nil)
    private let glassyWindow = ClickableButton(checkboxWithTitle: "Glassy window", target: nil, action: nil)
    private let glassBlur = ClickableButton(checkboxWithTitle: "Always blur glass", target: nil, action: nil)
    private let glassOpacity = NSSlider(value: 18, minValue: 0, maxValue: 100, target: nil, action: nil)
    private let glassOpacityLabel = NSTextField(labelWithString: "Glass opacity")
    private let glassOpacityValue = NSTextField(labelWithString: "18%")
    private let metalRendering = ClickableButton(checkboxWithTitle: "Use Metal rendering", target: nil, action: nil)
    private let checkForUpdates = ClickableButton(checkboxWithTitle: "Check for updates on startup", target: nil, action: nil)
    private let preview: PreferencesPreview

    init(preferences: Preferences = .shared) {
        self.preferences = preferences
        preview = PreferencesPreview(preferences: preferences)
        let panelWidth: CGFloat = 840
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 540),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: panel)
        panel.delegate = self
        panel.title = "Preferences"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.appearance = NSAppearance(named: .darkAqua)

        background.target = self
        background.action = #selector(backgroundChanged)
        background.setAccessibilityLabel("Terminal background color")
        accent.target = self
        accent.action = #selector(accentChanged)
        accent.setAccessibilityLabel("Accent color")
        accent.toolTip = "Color of split separators and the active tab."
        for well in [background, accent] {
            well.widthAnchor.constraint(equalToConstant: 54).isActive = true
            well.heightAnchor.constraint(equalToConstant: 24).isActive = true
        }
        showTabBar.target = self
        showTabBar.action = #selector(showTabBarChanged)
        tabHeight.target = self
        tabHeight.action = #selector(tabHeightChanged)
        tabHeight.isContinuous = true
        tabHeight.numberOfTickMarks = Preferences.tabHeightRange.count
        tabHeight.allowsTickMarkValuesOnly = true
        tabHeight.setAccessibilityLabel("Tab height in points")
        tabHeightValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        tabHeightValue.widthAnchor.constraint(equalToConstant: 36).isActive = true
        let tabHeightControls = NSStackView(views: [tabHeight, tabHeightValue])
        tabHeightControls.spacing = 8
        tabHeightControls.widthAnchor.constraint(equalToConstant: 220).isActive = true
        fontFamily.target = self
        fontFamily.action = #selector(fontChanged)
        fontFamily.setAccessibilityLabel("Font family")
        fontFamily.addItem(withTitle: "System Monospace")
        let bundled = BundledFonts.families
        for family in bundled { addFont(family) }
        fontFamily.menu?.addItem(.separator())
        for family in NSFontManager.shared.availableFontFamilies.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending })
            where !bundled.contains(family) { addFont(family) }
        fontFamily.widthAnchor.constraint(equalToConstant: 220).isActive = true

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.allowsFloats = false
        formatter.minimum = NSNumber(value: Double(TerminalPane.minimumFontSize))
        formatter.maximum = NSNumber(value: Double(TerminalPane.maximumFontSize))
        fontSize.formatter = formatter
        fontSize.alignment = .right
        fontSize.delegate = self
        fontSize.target = self
        fontSize.action = #selector(fontSizeChanged)
        fontSize.setAccessibilityLabel("Default font size in points")
        fontSize.widthAnchor.constraint(equalToConstant: 58).isActive = true
        fontSizeStepper.minValue = Double(TerminalPane.minimumFontSize)
        fontSizeStepper.maxValue = Double(TerminalPane.maximumFontSize)
        fontSizeStepper.increment = 1
        fontSizeStepper.target = self
        fontSizeStepper.action = #selector(fontSizeStepped)
        fontSizeStepper.setAccessibilityLabel("Adjust default font size")
        let sizeControls = NSStackView(views: [fontSize, fontSizeStepper, NSTextField(labelWithString: "pt · ⌘0")])
        sizeControls.spacing = 6

        let marginFormatter = NumberFormatter()
        marginFormatter.numberStyle = .decimal
        marginFormatter.allowsFloats = false
        marginFormatter.minimum = 0
        marginFormatter.maximum = NSNumber(value: Double(Preferences.maximumBorderMargin))
        borderMargin.formatter = marginFormatter
        borderMargin.alignment = .right
        borderMargin.delegate = self
        borderMargin.target = self
        borderMargin.action = #selector(borderMarginChanged)
        borderMargin.setAccessibilityLabel("Border margin in points")
        borderMargin.toolTip = "Space between each terminal pane's edges and its text."
        borderMargin.widthAnchor.constraint(equalToConstant: 58).isActive = true
        borderMarginStepper.minValue = 0
        borderMarginStepper.maxValue = Double(Preferences.maximumBorderMargin)
        borderMarginStepper.increment = 1
        borderMarginStepper.target = self
        borderMarginStepper.action = #selector(borderMarginStepped)
        borderMarginStepper.setAccessibilityLabel("Adjust border margin")
        let marginControls = NSStackView(views: [borderMargin, borderMarginStepper, NSTextField(labelWithString: "pt")])
        marginControls.spacing = 6

        scrollbackMode.addItems(withTitles: ["Limited to", "Unlimited"])
        scrollbackMode.target = self
        scrollbackMode.action = #selector(scrollbackModeChanged)
        scrollbackMode.setAccessibilityLabel("Scrollback history mode")
        let historyFormatter = NumberFormatter()
        historyFormatter.numberStyle = .decimal
        historyFormatter.allowsFloats = false
        historyFormatter.minimum = 0
        historyFormatter.maximum = NSNumber(value: Preferences.maximumScrollbackLimit)
        scrollbackLimit.formatter = historyFormatter
        scrollbackLimit.alignment = .right
        scrollbackLimit.delegate = self
        scrollbackLimit.target = self
        scrollbackLimit.action = #selector(scrollbackLimitChanged)
        scrollbackLimit.setAccessibilityLabel("Scrollback line limit")
        scrollbackLimit.toolTip = "Lines kept above the visible screen. Zero disables history. Lowering the limit discards the oldest excess lines."
        scrollbackLimit.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let historyControls = NSStackView(views: [scrollbackMode, scrollbackLimit, NSTextField(labelWithString: "lines")])
        historyControls.spacing = 6

        directory.addItems(withTitles: ["Active terminal's directory", "Home directory"])
        directory.target = self
        directory.action = #selector(directoryChanged)
        directory.setAccessibilityLabel("New tabs and splits start in")
        shell.placeholderString = "\(StartCommand.loginShell) (login shell)"
        shell.delegate = self
        shell.target = self
        shell.action = #selector(shellChanged)
        shell.setAccessibilityLabel("Shell or command")
        shell.toolTip = "Shell or command line started in new tabs, splits, and windows, such as /opt/homebrew/bin/fish or tmux new -A -s main. A shell without arguments starts as a login shell. Leave empty to use your account's login shell."
        shell.widthAnchor.constraint(equalToConstant: 220).isActive = true
        dimming.target = self
        dimming.action = #selector(dimmingChanged)
        dimming.isContinuous = true
        dimming.setAccessibilityLabel("Inactive pane dimming percentage")
        dimmingValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        dimmingValue.widthAnchor.constraint(equalToConstant: 34).isActive = true
        let dimmingControls = NSStackView(views: [dimming, dimmingValue])
        dimmingControls.spacing = 8
        dimmingControls.widthAnchor.constraint(equalToConstant: 220).isActive = true
        dimBackground.target = self
        dimBackground.action = #selector(dimBackgroundChanged)
        dimBackground.toolTip = "For glassy windows, dim inactive pane backgrounds by half the text dimming amount. Opaque panes are dimmed as a whole."

        notch.target = self
        notch.action = #selector(notchChanged)
        nativeFullscreen.target = self
        nativeFullscreen.action = #selector(nativeFullscreenChanged)
        nativeFullscreen.toolTip = "Use a macOS fullscreen Space. Uncheck for instant fullscreen. Applies the next time you enter fullscreen."
        emptyTitle.target = self
        emptyTitle.action = #selector(emptyTitleChanged)
        glassyWindow.target = self
        glassyWindow.action = #selector(glassyWindowChanged)
        glassyWindow.toolTip = "Translucent glass behind terminal text. Uses Liquid Glass on macOS 26 or later."
        glassBlur.target = self
        glassBlur.action = #selector(glassBlurChanged)
        glassBlur.toolTip = "Blur what is behind the window even while it is focused. Otherwise the glass is clear until the window loses focus."
        // Before macOS 26 the fallback effect view always blurs, so there is nothing to choose.
        if #unavailable(macOS 26.0) { glassBlur.isHidden = true }
        glassOpacity.target = self
        glassOpacity.action = #selector(glassOpacityChanged)
        glassOpacity.isContinuous = true
        glassOpacity.setAccessibilityLabel("Glass opacity percentage")
        glassOpacity.toolTip = "How much of the background color covers the glass. Lower is more transparent."
        glassOpacityValue.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        glassOpacityValue.widthAnchor.constraint(equalToConstant: 34).isActive = true
        let glassOpacityControls = NSStackView(views: [glassOpacity, glassOpacityValue])
        glassOpacityControls.spacing = 8
        glassOpacityControls.widthAnchor.constraint(equalToConstant: 220).isActive = true
        metalRendering.target = self
        metalRendering.action = #selector(metalRenderingChanged)
        metalRendering.toolTip = "Switch renderers without restarting terminal sessions. Uses Core Graphics if Metal cannot start."
        checkForUpdates.target = self
        checkForUpdates.action = #selector(checkForUpdatesChanged)

        let appearanceGrid = Self.settingsGrid([
            [NSTextField(labelWithString: "Background"), background],
            [NSTextField(labelWithString: "Accent"), accent],
            [NSTextField(labelWithString: "Font family"), fontFamily],
            [NSTextField(labelWithString: "Default font size"), sizeControls],
            [NSTextField(labelWithString: "Border margin"), marginControls],
            [NSTextField(labelWithString: "Inactive pane dimming"), dimmingControls],
            [NSGridCell.emptyContentView, dimBackground],
            [NSGridCell.emptyContentView, glassyWindow],
            [NSGridCell.emptyContentView, glassBlur],
            [glassOpacityLabel, glassOpacityControls]
        ])
        let sessionGrid = Self.settingsGrid([
            [NSGridCell.emptyContentView, showTabBar],
            [NSTextField(labelWithString: "Tab height"), tabHeightControls],
            [NSTextField(labelWithString: "New tabs and splits"), directory],
            [NSTextField(labelWithString: "Shell or command"), shell],
            [NSTextField(labelWithString: "Scrollback history"), historyControls]
        ])
        let appearanceColumn = NSStackView(views: [Self.sectionHeading("Appearance"), appearanceGrid])
        appearanceColumn.orientation = .vertical
        appearanceColumn.alignment = .leading
        appearanceColumn.spacing = 8
        let sessionColumn = NSStackView(views: [
            Self.sectionHeading("Tabs and Sessions"), sessionGrid, Self.sectionHeading("Window and App"),
            nativeFullscreen, notch, emptyTitle, metalRendering, checkForUpdates
        ])
        sessionColumn.orientation = .vertical
        sessionColumn.alignment = .leading
        sessionColumn.spacing = 8
        sessionColumn.setCustomSpacing(16, after: sessionGrid)
        let columns = NSStackView(views: [appearanceColumn, sessionColumn])
        columns.alignment = .top
        columns.distribution = .fillEqually
        columns.spacing = 24

        let previewLabel = NSTextField(labelWithString: "Preview · Default size (⌘0)")
        previewLabel.font = .systemFont(ofSize: 11)
        previewLabel.textColor = .secondaryLabelColor
        let previewStack = NSStackView(views: [previewLabel, preview])
        previewStack.orientation = .vertical
        previewStack.alignment = .leading
        previewStack.spacing = 6
        preview.widthAnchor.constraint(equalTo: previewStack.widthAnchor).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 124).isActive = true

        let reset = ClickableButton(title: "Restore Defaults", target: self, action: #selector(resetPreferences))
        reset.bezelStyle = .rounded
        let saved = NSTextField(labelWithString: "Changes are saved automatically.")
        saved.font = .systemFont(ofSize: 11)
        saved.textColor = .secondaryLabelColor
        let footer = NSStackView(views: [saved, reset])
        footer.spacing = 24
        let stack = NSStackView(views: [columns, previewStack, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = panel.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            columns.widthAnchor.constraint(equalTo: stack.widthAnchor),
            previewStack.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        refresh()
        panel.setContentSize(NSSize(width: panelWidth, height: stack.fittingSize.height + 40))
        panel.center()
    }

    required init?(coder: NSCoder) { fatalError("Use init(preferences:)") }

    private static func sectionHeading(_ title: String) -> NSTextField {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        return heading
    }

    private static func settingsGrid(_ rows: [[NSView]]) -> NSGridView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 14
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).xPlacement = .leading
        grid.yPlacement = .center
        return grid
    }

    func windowWillClose(_ notification: Notification) {
        // Text typed but not confirmed with Return would otherwise be lost with the window.
        window?.makeFirstResponder(nil)
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.close() }
    }

    func refresh() {
        background.color = preferences.backgroundColor
        accent.color = preferences.accentColor
        updateTabControls()
        let index = fontFamily.itemArray.firstIndex { ($0.representedObject as? String) == preferences.fontFamily } ?? 0
        fontFamily.selectItem(at: index)
        fontSize.integerValue = Int(preferences.defaultFontSize)
        fontSizeStepper.doubleValue = Double(preferences.defaultFontSize)
        borderMargin.integerValue = Int(preferences.borderMargin)
        borderMarginStepper.doubleValue = Double(preferences.borderMargin)
        scrollbackMode.selectItem(at: preferences.unlimitedScrollback ? 1 : 0)
        scrollbackLimit.integerValue = preferences.scrollbackLimit
        scrollbackLimit.isEnabled = !preferences.unlimitedScrollback
        directory.selectItem(at: preferences.directoryMode == .inherit ? 0 : 1)
        shell.stringValue = preferences.startCommand ?? ""
        shell.textColor = .labelColor
        dimming.doubleValue = dimming.maxValue - preferences.inactiveTextDimming * 100
        dimmingValue.stringValue = "\(Int((preferences.inactiveTextDimming * 100).rounded()))%"
        dimBackground.state = preferences.dimBackground ? .on : .off
        notch.state = preferences.ignoreNotch ? .on : .off
        nativeFullscreen.state = preferences.useNativeFullscreen ? .on : .off
        emptyTitle.state = preferences.emptyWindowTitle ? .on : .off
        glassyWindow.state = preferences.glassyWindow ? .on : .off
        glassBlur.state = preferences.glassBlur ? .on : .off
        glassOpacity.doubleValue = preferences.glassOpacity * 100
        glassOpacityValue.stringValue = "\(Int((preferences.glassOpacity * 100).rounded()))%"
        updateGlassControls()
        metalRendering.state = preferences.useMetalRendering ? .on : .off
        checkForUpdates.state = preferences.checkForUpdatesOnStartup ? .on : .off
        preview.refresh()
    }

    private func updateTabControls() {
        showTabBar.state = preferences.showTabBar ? .on : .off
        tabHeight.isEnabled = preferences.showTabBar
        tabHeight.integerValue = preferences.tabHeight
        tabHeightValue.stringValue = "\(preferences.tabHeight) pt"
        tabHeightValue.textColor = preferences.showTabBar ? .labelColor : .disabledControlTextColor
    }

    /// Blur and opacity only modify the glass, so they follow its checkbox.
    private func updateGlassControls() {
        glassBlur.isEnabled = preferences.glassyWindow
        glassOpacity.isEnabled = preferences.glassyWindow
        let glassText: NSColor = preferences.glassyWindow ? .labelColor : .disabledControlTextColor
        glassOpacityLabel.textColor = glassText
        glassOpacityValue.textColor = glassText
    }

    private func addFont(_ family: String) {
        fontFamily.addItem(withTitle: family)
        fontFamily.lastItem?.representedObject = family
    }

    @objc private func backgroundChanged() { preferences.backgroundColor = background.color; preview.refresh() }
    @objc private func accentChanged() { preferences.accentColor = accent.color; preview.refresh() }
    @objc private func showTabBarChanged() {
        preferences.showTabBar = showTabBar.state == .on
        updateTabControls()
        preview.refresh()
    }
    @objc private func tabHeightChanged() {
        preferences.tabHeight = Int(tabHeight.doubleValue.rounded())
        updateTabControls()
        preview.refresh()
    }
    @objc private func fontChanged() {
        preferences.fontFamily = fontFamily.selectedItem?.representedObject as? String
        preview.refresh()
    }
    @objc private func fontSizeChanged() {
        preferences.defaultFontSize = CGFloat(fontSize.doubleValue)
        refresh()
    }
    @objc private func fontSizeStepped() {
        preferences.defaultFontSize = CGFloat(fontSizeStepper.doubleValue)
        refresh()
    }
    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as? NSTextField === fontSize { fontSizeChanged() }
        if notification.object as? NSTextField === borderMargin { borderMarginChanged() }
        if notification.object as? NSTextField === scrollbackLimit { scrollbackLimitChanged() }
        if notification.object as? NSTextField === shell { shellChanged() }
    }
    @objc private func scrollbackModeChanged() {
        preferences.unlimitedScrollback = scrollbackMode.indexOfSelectedItem == 1
        refresh()
    }
    @objc private func scrollbackLimitChanged() {
        preferences.scrollbackLimit = scrollbackLimit.integerValue
        refresh()
    }
    @objc private func borderMarginChanged() {
        preferences.borderMargin = CGFloat(borderMargin.doubleValue)
        refresh()
    }
    @objc private func borderMarginStepped() {
        preferences.borderMargin = CGFloat(borderMarginStepper.doubleValue)
        refresh()
    }
    @objc private func directoryChanged() { preferences.directoryMode = directory.indexOfSelectedItem == 0 ? .inherit : .home }
    @objc private func shellChanged() {
        let typed = shell.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        preferences.startCommand = typed
        // A command that cannot run is not saved; leave it in the field, in red, to be corrected.
        guard typed.isEmpty || preferences.startCommand == typed else {
            shell.textColor = .systemRed
            if window?.isVisible == true { NSSound.beep() }
            return
        }
        refresh()
    }
    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === shell { shell.textColor = .labelColor }
    }
    @objc private func dimmingChanged() {
        preferences.inactiveTextDimming = (dimming.maxValue - dimming.doubleValue).rounded() / 100
        dimmingValue.stringValue = "\(Int((preferences.inactiveTextDimming * 100).rounded()))%"
        preview.refresh()
    }
    @objc private func dimBackgroundChanged() {
        preferences.dimBackground = dimBackground.state == .on
        preview.refresh()
    }
    @objc private func notchChanged() { preferences.ignoreNotch = notch.state == .on }
    @objc private func nativeFullscreenChanged() { preferences.useNativeFullscreen = nativeFullscreen.state == .on }
    @objc private func emptyTitleChanged() {
        preferences.emptyWindowTitle = emptyTitle.state == .on
        preview.refresh()
    }
    @objc private func glassyWindowChanged() {
        preferences.glassyWindow = glassyWindow.state == .on
        updateGlassControls()
        preview.refresh()
    }
    @objc private func glassBlurChanged() { preferences.glassBlur = glassBlur.state == .on }
    @objc private func glassOpacityChanged() {
        preferences.glassOpacity = glassOpacity.doubleValue.rounded() / 100
        glassOpacityValue.stringValue = "\(Int((preferences.glassOpacity * 100).rounded()))%"
        preview.refresh()
    }
    @objc private func metalRenderingChanged() { preferences.useMetalRendering = metalRendering.state == .on }
    @objc private func checkForUpdatesChanged() { preferences.checkForUpdatesOnStartup = checkForUpdates.state == .on }
    @objc private func resetPreferences() { preferences.reset(); refresh() }
}
