import AppKit
import Testing
@testable import Therm2

@Suite(.serialized) @MainActor
struct PreferencesTests {
    init() { _ = NSApplication.shared }

    private func descendants(in view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(in: $0) }
    }

    @Test func metalDefaultsOnAndLaunchOverrideRespectsSavedChoiceOnNextLaunch() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.useMetalRendering)
        preferences.useMetalRendering = false
        let overridden = Preferences(defaults: defaults, enableMetalAtLaunch: true)
        #expect(overridden.useMetalRendering)
        #expect(!Preferences(defaults: defaults).useMetalRendering)
        overridden.reset()
        #expect(Preferences(defaults: defaults).useMetalRendering)
    }

    @Test func settingsPersistColorsFontDimmingNotchAndDirectoryMode() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = Preferences(defaults: defaults)
        #expect(!preferences.useNativeFullscreen)
        #expect(!preferences.glassyWindow)
        #expect(!preferences.glassBlur)
        #expect(preferences.glassOpacity == 0.18)
        #expect(preferences.backgroundAlpha == 1)
        #expect(!preferences.unlimitedScrollback)
        #expect(preferences.scrollbackLimit == 1_000)
        #expect(preferences.borderMargin == 0)
        #expect(preferences.dimBackground)
        #expect(preferences.checkForUpdatesOnStartup)
        preferences.backgroundColor = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 0.2)
        preferences.accentColor = .red
        preferences.fontFamily = "Menlo"
        preferences.defaultFontSize = 18
        preferences.borderMargin = 12
        preferences.glassyWindow = true
        preferences.glassBlur = true
        preferences.glassOpacity = 7
        #expect(preferences.glassOpacity == 1)
        preferences.glassOpacity = 0.4
        #expect(preferences.backgroundAlpha == 0.4)
        preferences.scrollbackLimit = 25_000
        preferences.unlimitedScrollback = true
        preferences.inactiveTextDimming = 0.5
        preferences.dimBackground = false
        preferences.ignoreNotch = true
        preferences.useNativeFullscreen = true
        preferences.directoryMode = .home
        #expect(preferences.startCommand == nil)
        #expect(preferences.session == StartCommand(executable: StartCommand.loginShell, arguments: []))
        preferences.startCommand = "  /bin/bash --norc \n"
        #expect(preferences.startCommand == "/bin/bash --norc")
        // Commands that cannot run keep the previous choice.
        preferences.startCommand = "/nonexistent/shell"
        preferences.startCommand = "/bin"
        preferences.startCommand = "bash 'unbalanced"
        #expect(preferences.startCommand == "/bin/bash --norc")
        #expect(preferences.session == StartCommand(executable: "/bin/bash", arguments: ["--norc"]))
        preferences.emptyWindowTitle = true
        preferences.checkForUpdatesOnStartup = false
        let loaded = Preferences(defaults: defaults)
        #expect(loaded.backgroundColor.alphaComponent == 1)
        #expect(abs(loaded.backgroundColor.redComponent - 0.1) < 0.0001)
        #expect(loaded.accentColor.redComponent > 0.99)
        #expect(loaded.fontFamily == "Menlo")
        #expect(loaded.defaultFontSize == 18)
        #expect(loaded.borderMargin == 12)
        #expect(loaded.glassyWindow)
        #expect(loaded.glassBlur)
        #expect(loaded.glassOpacity == 0.4)
        #expect(loaded.unlimitedScrollback)
        #expect(loaded.scrollbackLimit == 25_000)
        #expect(loaded.scrollbackSize == -1)
        #expect(loaded.font(size: 24).pointSize == 24)
        #expect(loaded.inactiveTextDimming == 0.5)
        #expect(!loaded.dimBackground)
        #expect(loaded.ignoreNotch)
        #expect(loaded.useNativeFullscreen)
        #expect(loaded.directoryMode == .home)
        #expect(loaded.startCommand == "/bin/bash --norc")
        loaded.startCommand = ""
        #expect(loaded.startCommand == nil)
        #expect(Preferences(defaults: defaults).startCommand == nil)
        loaded.startCommand = "/bin/bash"
        #expect(loaded.emptyWindowTitle)
        #expect(!loaded.checkForUpdatesOnStartup)
        loaded.reset()
        let reset = Preferences(defaults: defaults)
        #expect(reset.fontFamily == nil)
        #expect(reset.defaultFontSize == 13)
        #expect(reset.borderMargin == 0)
        #expect(!reset.glassyWindow)
        #expect(!reset.glassBlur)
        #expect(reset.glassOpacity == 0.18)
        #expect(!reset.unlimitedScrollback)
        #expect(reset.scrollbackSize == 1_000)
        #expect(reset.inactiveTextDimming == 0.3)
        #expect(reset.dimBackground)
        #expect(!reset.ignoreNotch)
        #expect(!reset.useNativeFullscreen)
        #expect(reset.directoryMode == .inherit)
        #expect(reset.startCommand == nil)
        // A stored command that has since been removed falls back without losing the setting.
        defaults.set("/nonexistent/shell -l", forKey: "startCommand")
        let stale = Preferences(defaults: defaults)
        #expect(stale.startCommand == "/nonexistent/shell -l")
        #expect(stale.session.executable == StartCommand.loginShell)
        defaults.removeObject(forKey: "startCommand")
        #expect(!reset.emptyWindowTitle)
        #expect(reset.checkForUpdatesOnStartup)
        #expect(reset.backgroundColor.redComponent == 0)
    }

    @Test(arguments: [false, true])
    func defaultBackgroundCanBeDimmed(invalidStoredColor: Bool) throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        if invalidStoredColor { defaults.set([1, 2], forKey: "backgroundColor") }
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.backgroundColor(brightness: 1) == preferences.backgroundColor)
        let dimmed = try #require(preferences.backgroundColor(brightness: 0.7).usingColorSpace(.sRGB))
        #expect(dimmed.redComponent == 0)
        #expect(dimmed.greenComponent == 0)
        #expect(dimmed.blueComponent == 0)
        #expect(dimmed.alphaComponent == 1)
    }

    @Test func defaultFontSizeRejectsInvalidValuesAndUsesZoomBounds() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for invalid in [0.0, -10, 1025, Double.infinity, Double.nan] {
            defaults.set(invalid, forKey: "defaultFontSize")
            #expect(Preferences(defaults: defaults).defaultFontSize == 13)
        }
        let preferences = Preferences(defaults: defaults)
        var fontSizeChanges = 0
        preferences.onChange = { if case .fontSize = $0 { fontSizeChanges += 1 } }
        preferences.defaultFontSize = 18.6
        #expect(preferences.defaultFontSize == 19)
        preferences.defaultFontSize = .nan
        #expect(preferences.defaultFontSize == 19)
        #expect(fontSizeChanges == 1)
        preferences.defaultFontSize = 10_000
        #expect(preferences.defaultFontSize == TerminalPane.maximumFontSize)
        preferences.defaultFontSize = -1
        #expect(preferences.defaultFontSize == TerminalPane.minimumFontSize)
        #expect(Preferences(defaults: defaults).defaultFontSize == TerminalPane.minimumFontSize)
    }

    @Test func borderMarginRejectsInvalidValuesAndNotifiesChanges() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for invalid in [-1.0, 101, Double.infinity, Double.nan] {
            defaults.set(invalid, forKey: "borderMargin")
            #expect(Preferences(defaults: defaults).borderMargin == 0)
        }
        let preferences = Preferences(defaults: defaults)
        var changes = 0
        preferences.onChange = { if case .margin = $0 { changes += 1 } }
        preferences.borderMargin = 12.6
        #expect(preferences.borderMargin == 13)
        preferences.borderMargin = .nan
        #expect(preferences.borderMargin == 13)
        #expect(changes == 1)
        preferences.borderMargin = 1_000
        #expect(preferences.borderMargin == Preferences.maximumBorderMargin)
        preferences.borderMargin = -1
        #expect(preferences.borderMargin == 0)
    }

    @Test func scrollbackLimitValidatesStoredValuesAndPreservesLimitInUnlimitedMode() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        for invalid in [-1, Preferences.maximumScrollbackLimit + 1] {
            defaults.set(invalid, forKey: "scrollbackLimit")
            #expect(Preferences(defaults: defaults).scrollbackLimit == 1_000)
        }
        let preferences = Preferences(defaults: defaults)
        var changes = 0
        preferences.onChange = { if case .scrollback = $0 { changes += 1 } }
        preferences.scrollbackLimit = 500
        preferences.unlimitedScrollback = true
        #expect(preferences.scrollbackSize == -1)
        #expect(preferences.scrollbackLimit == 500)
        preferences.unlimitedScrollback = false
        #expect(preferences.scrollbackSize == 500)
        #expect(changes == 3)
        preferences.scrollbackLimit = -1
        #expect(preferences.scrollbackSize == 0)
        preferences.scrollbackLimit = Int.max
        #expect(preferences.scrollbackLimit == Preferences.maximumScrollbackLimit)
    }

    @Test func newPanesAndFontResetUseTheSavedDefaultSize() {
        let preferences = Preferences.shared
        let original = preferences.defaultFontSize
        defer { preferences.defaultFontSize = original }
        preferences.defaultFontSize = 21
        let pane = TerminalPane(directory: NSTemporaryDirectory())
        #expect(pane.font.pointSize == 21)
        pane.setFontSize(30)
        pane.setFontSize(TerminalPane.defaultFontSize)
        #expect(pane.font.pointSize == 21)
    }

    @Test func preferencesPanelFitsControlsAndCompactPreview() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = Preferences(defaults: defaults)
        let controller = PreferencesWindowController(preferences: preferences)
        let content = try #require(controller.window?.contentView)
        content.layoutSubtreeIfNeeded()
        let stack = try #require(content.subviews.first as? NSStackView)
        #expect(content.bounds.contains(stack.frame))
        for view in stack.arrangedSubviews {
            #expect(stack.bounds.contains(view.frame))
        }
        let columns = try #require(stack.arrangedSubviews.first as? NSStackView)
        try #require(columns.arrangedSubviews.count == 2)
        let appearanceColumn = try #require(columns.arrangedSubviews[0] as? NSStackView)
        let sessionColumn = try #require(columns.arrangedSubviews[1] as? NSStackView)
        #expect(appearanceColumn.frame.maxX < sessionColumn.frame.minX)
        #expect(appearanceColumn.frame.maxY == sessionColumn.frame.maxY)
        for column in [appearanceColumn, sessionColumn] {
            #expect(columns.bounds.contains(column.frame))
            for view in column.arrangedSubviews {
                #expect(column.bounds.contains(view.alignmentRect(forFrame: view.frame)))
            }
        }
        let checkboxes = descendants(in: columns).compactMap { $0 as? NSButton }
        let nativeFullscreen = try #require(checkboxes.first { $0.title == "Use native fullscreen" })
        #expect(nativeFullscreen.state == .off)
        nativeFullscreen.performClick(nil)
        #expect(preferences.useNativeFullscreen)
        #expect(Preferences(defaults: defaults).useNativeFullscreen)
        let sessions = try #require(sessionColumn.arrangedSubviews.compactMap { $0 as? NSGridView }.first)
        let shell = try #require((0..<sessions.numberOfRows).compactMap {
            sessions.cell(atColumnIndex: 1, rowIndex: $0).contentView as? NSTextField
        }.first { $0.accessibilityLabel() == "Shell or command" })
        #expect(shell.stringValue.isEmpty)
        #expect(shell.placeholderString?.hasPrefix(StartCommand.loginShell) == true)
        shell.stringValue = "/bin/bash -l"
        _ = shell.sendAction(shell.action, to: shell.target)
        #expect(preferences.startCommand == "/bin/bash -l")
        #expect(Preferences(defaults: defaults).startCommand == "/bin/bash -l")
        // A command that cannot run is not saved, and stays in the field marked in red.
        shell.stringValue = "/nonexistent/shell"
        _ = shell.sendAction(shell.action, to: shell.target)
        #expect(preferences.startCommand == "/bin/bash -l")
        #expect(shell.stringValue == "/nonexistent/shell")
        #expect(shell.textColor == .systemRed)
        controller.refresh()
        #expect(shell.stringValue == "/bin/bash -l")
        #expect(shell.textColor == .labelColor)
        shell.stringValue = ""
        _ = shell.sendAction(shell.action, to: shell.target)
        #expect(preferences.startCommand == nil)
        // Closing the window keeps text that was typed without pressing Return.
        let panel = try #require(controller.window)
        #expect(panel.makeFirstResponder(shell))
        let editor = try #require(shell.currentEditor())
        editor.string = "/bin/bash --norc"
        shell.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: panel))
        #expect(preferences.startCommand == "/bin/bash --norc")
        #expect(Preferences(defaults: defaults).startCommand == "/bin/bash --norc")
        preferences.startCommand = nil
        let glass = try #require(checkboxes.first { $0.title == "Glassy window" })
        let blur = try #require(checkboxes.first { $0.title == "Always blur glass" })
        #expect(glass.state == .off)
        #expect(!blur.isEnabled)
        glass.performClick(nil)
        #expect(preferences.glassyWindow)
        #expect(Preferences(defaults: defaults).glassyWindow)
        #expect(blur.isEnabled)
        if #available(macOS 26.0, *) {
            #expect(!blur.isHidden)
            blur.performClick(nil)
            #expect(preferences.glassBlur)
            #expect(Preferences(defaults: defaults).glassBlur)
        } else {
            // The fallback effect view always blurs, so the choice is not offered.
            #expect(blur.isHidden)
        }
        let metalRendering = try #require(checkboxes.first { $0.title == "Use Metal rendering" })
        #expect(metalRendering.state == .on)
        metalRendering.performClick(nil)
        #expect(!preferences.useMetalRendering)
        #expect(!Preferences(defaults: defaults).useMetalRendering)
        let updates = try #require(checkboxes.first { $0.title == "Check for updates on startup" })
        #expect(updates.state == .on)
        updates.performClick(nil)
        #expect(!preferences.checkForUpdatesOnStartup)
        #expect(!Preferences(defaults: defaults).checkForUpdatesOnStartup)
        preferences.reset()
        controller.refresh()
        #expect(nativeFullscreen.state == .off)
        #expect(glass.state == .off)
        #expect(blur.state == .off)
        #expect(!blur.isEnabled)
        #expect(metalRendering.state == .on)
        #expect(Preferences(defaults: defaults).useMetalRendering)
        #expect(updates.state == .on)
        let dimBackground = try #require(checkboxes.first { $0.title == "Dim background" })
        #expect(dimBackground.state == .on)
        var dimmingChanges = 0
        preferences.onChange = { if case .dimming = $0 { dimmingChanges += 1 } }
        dimBackground.performClick(nil)
        #expect(!preferences.dimBackground)
        #expect(!Preferences(defaults: defaults).dimBackground)
        #expect(preferences.inactiveTextDimming == 0.3)
        #expect(dimmingChanges == 1)
        let historyRow = try #require((0..<sessions.numberOfRows).first {
            (sessions.cell(atColumnIndex: 0, rowIndex: $0).contentView as? NSTextField)?.stringValue == "Scrollback history"
        })
        let history = try #require(sessions.cell(atColumnIndex: 1, rowIndex: historyRow).contentView as? NSStackView)
        let mode = try #require(history.arrangedSubviews.first as? NSPopUpButton)
        let limit = try #require(history.arrangedSubviews[1] as? NSTextField)
        #expect(limit.isEnabled)
        limit.integerValue = 5_000
        limit.sendAction(limit.action, to: limit.target)
        #expect(preferences.scrollbackLimit == 5_000)
        mode.selectItem(at: 1)
        mode.sendAction(mode.action, to: mode.target)
        #expect(preferences.unlimitedScrollback)
        #expect(!limit.isEnabled)
        mode.selectItem(at: 0)
        mode.sendAction(mode.action, to: mode.target)
        #expect(limit.isEnabled)
        #expect(preferences.scrollbackSize == 5_000)
        preferences.reset()
        controller.refresh()
        #expect(mode.indexOfSelectedItem == 0)
        #expect(limit.integerValue == 1_000)
        #expect(dimBackground.state == .on)
        let previewStack = try #require(stack.arrangedSubviews.compactMap { $0 as? NSStackView }
            .first { $0.arrangedSubviews.contains { $0 is PreferencesPreview } })
        let preview = try #require(previewStack.arrangedSubviews.first { $0 is PreferencesPreview })
        #expect(preview.frame.width == columns.frame.width)
        #expect(preview.frame.height == 124)
        #expect(preview.layer?.borderWidth == 1)
        let previewTabs = try #require(preview.subviews.first as? TabBar)
        let heightRow = try #require((0..<sessions.numberOfRows).first {
            (sessions.cell(atColumnIndex: 0, rowIndex: $0).contentView as? NSTextField)?.stringValue == "Tab height"
        })
        let heightControls = try #require(sessions.cell(atColumnIndex: 1, rowIndex: heightRow).contentView as? NSStackView)
        let height = try #require(heightControls.arrangedSubviews.first as? NSSlider)
        #expect(height.integerValue == 14)
        preview.layoutSubtreeIfNeeded()
        #expect(previewTabs.frame.height == 14)
        #expect(previewTabs.subviews.count == 2)

        height.integerValue = 30
        height.sendAction(height.action, to: height.target)
        preview.layoutSubtreeIfNeeded()
        #expect(previewTabs.frame.height == 30)
        #expect(previewTabs.frame.maxY == preview.bounds.maxY - 1)
        #expect(Preferences(defaults: defaults).tabHeight == 30)

        let showTabs = try #require(checkboxes.first { $0.title == "Show tab bar" })
        #expect(showTabs.state == .on)
        showTabs.performClick(nil)
        preview.layoutSubtreeIfNeeded()
        #expect(previewTabs.isHidden)
        #expect(previewTabs.frame.height == 0)
        #expect(!height.isEnabled)
        #expect(!Preferences(defaults: defaults).showTabBar)
        #expect(Preferences(defaults: defaults).tabHeight == 30)
        preferences.reset()
        controller.refresh()
        preview.layoutSubtreeIfNeeded()
        #expect(!previewTabs.isHidden)
        #expect(height.isEnabled)
        #expect(height.integerValue == 14)
        #expect(Preferences(defaults: defaults).tabHeight == 14)
        #expect(Preferences(defaults: defaults).showTabBar)
    }

    @Test func closingPreferencesDismissesTheColorPicker() throws {
        let controller = PreferencesWindowController()
        let window = try #require(controller.window)
        let content = try #require(window.contentView)
        let wells = descendants(in: content).compactMap { $0 as? NSColorWell }
        try #require(wells.count == 2)

        let picker = NSColorPanel.shared
        defer {
            window.close()
            picker.close()
        }
        for well in wells {
            window.orderFront(nil)
            well.activate(true)
            picker.orderFront(nil)
            #expect(picker.isVisible)
            #expect(well.isActive)

            window.performClose(nil)
            #expect(!window.isVisible)
            #expect(!picker.isVisible)
            #expect(!well.isActive)
        }
    }

    @Test func invalidStoredColorsAndDimmingFallBackSafely() throws {
        let domain = "Therm2Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set([1, 2], forKey: "backgroundColor")
        defaults.set(-10, forKey: "inactiveTextDimming")
        defaults.set("unknown", forKey: "directoryMode")
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.backgroundColor == .black)
        #expect(preferences.inactiveTextDimming == 0.3)
        #expect(preferences.directoryMode == .inherit)
        preferences.inactiveTextDimming = .nan
        #expect(preferences.inactiveTextDimming == 0.3)
        preferences.inactiveTextDimming = 10
        #expect(preferences.inactiveTextDimming == 0.75)
    }

    @Test func originalThermFontsRegisterInsideTheProcess() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        BundledFonts.register(directory: root.appendingPathComponent("Resources/Fonts"))
        #expect(BundledFonts.families.count == 6)
        #expect(BundledFonts.families.contains { $0.lowercased().contains("agave") })
        #expect(BundledFonts.families.contains { $0.lowercased().contains("plex mono") })
        for family in BundledFonts.families {
            #expect(NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 13) != nil)
        }
    }
}
