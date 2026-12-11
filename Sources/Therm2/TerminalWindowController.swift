import AppKit

final class TerminalWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // The fullscreen backing must cover the menu bar/notch strip as well.
        if (windowController as? TerminalWindowController)?.isFastFullscreen == true { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    override func sendEvent(_ event: NSEvent) {
        if isKeyWindow, event.type == .mouseMoved { focusPane(at: event.locationInWindow) }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Some keyboard layouts require Shift to type a semicolon.
        if modifiers.subtracting(.shift) == .command, event.charactersIgnoringModifiers == ";",
           let controller = windowController as? TerminalWindowController, controller.selectedTab != nil {
            controller.editTab(at: controller.selectedIndex)
            return true
        }
        // Control can turn a digit into a control character. Match the digit with Control removed.
        if modifiers == [.command, .control],
           let key = event.characters(byApplyingModifiers: .command),
           let number = Int(key), (1...9).contains(number),
           let controller = windowController as? TerminalWindowController {
            controller.moveActivePane(toTabAt: number - 1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func focusPane(at windowPoint: NSPoint) {
        guard let content = contentView else { return }
        let point = content.superview?.convert(windowPoint, from: nil) ?? windowPoint
        var view = content.hitTest(point)
        while let current = view {
            if let pane = current as? TerminalPane {
                if pane.tab?.activePane !== pane { makeFirstResponder(pane) }
                return
            }
            view = current.superview
        }
    }

    @discardableResult override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted, let pane = responder as? TerminalPane { pane.tab?.focus(pane) }
        return accepted
    }

    override func zoom(_ sender: Any?) { toggleFullScreen(sender) }

    override func toggleFullScreen(_ sender: Any?) {
        (windowController as? TerminalWindowController)?.toggleFullscreen()
    }

    func toggleNativeFullscreen() { super.toggleFullScreen(nil) }
}

final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    private(set) var tabs: [TerminalTab] = []
    private(set) var selectedIndex = 0
    private(set) var isFastFullscreen = false
    private(set) var isTransitioningNativeFullscreen = false
    var isFullscreen: Bool { isFastFullscreen || window?.styleMask.contains(.fullScreen) == true }
    private var savedFrame = NSRect.zero
    private var savedStyle: NSWindow.StyleMask = []
    private var savedLevel: NSWindow.Level = .normal
    private let tabBar = TabBar()
    private let content = NSView()
    private let titlebarBackground = NSView()
    private var glassView: NSView?
    private var contentLayoutObservation: NSKeyValueObservation?
    var onClose: (() -> Void)?
    var selectedTab: TerminalTab? { tabs.indices.contains(selectedIndex) ? tabs[selectedIndex] : nil }
    var isAlwaysOnTop: Bool { window?.level == .floating }
    var ignoresNotchInFullscreen: Bool { Preferences.shared.ignoreNotch }

    init() {
        let window = TerminalWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.backgroundColor = Preferences.shared.backgroundColor
        window.isOpaque = true
        window.hasShadow = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.animationBehavior = .none
        window.acceptsMouseMovedEvents = true
        updateFullscreenBehavior()
        window.contentView = content
        titlebarBackground.wantsLayer = true
        content.addSubview(titlebarBackground)
        updateWindowBackground()
        window.center()
        content.addSubview(tabBar)
        tabBar.onSelect = { [weak self] index in self?.selectTab(at: index) }
        tabBar.onEdit = { [weak self] index in self?.editTab(at: index) }
        // AppKit settles the titlebar layout after ordering the first window.
        // That can change contentLayoutRect without resizing the window itself.
        // Wait until its view geometry has settled before converting coordinates.
        contentLayoutObservation = window.observe(\.contentLayoutRect) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.layoutContent() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    func newTab(command: LaunchCommand? = nil, directory: String? = nil) {
        let directory = command?.directory ?? directory
            ?? selectedTab?.activePane.newSessionDirectory ?? NSHomeDirectory()
        let tab = TerminalTab(directory: directory, command: command)
        tab.controller = self
        tabs.append(tab)
        selectTab(at: tabs.count - 1)
        tab.activePane.start()
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedTab?.displayedView.removeFromSuperview()
        selectedIndex = index
        layoutChanged(in: tabs[index])
    }

    func cycleTab(by delta: Int) {
        guard !tabs.isEmpty else { return }
        selectTab(at: (selectedIndex + delta + tabs.count) % tabs.count)
    }

    fileprivate func editTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        let tab = tabs[index]
        tabBar.editTab(at: index, name: tab.customName, color: tab.color) { [weak self, weak tab] name, color in
            guard let self, let tab, tabs.contains(where: { $0 === tab }) else { return }
            tab.customName = name
            tab.color = color
            refreshChrome()
        }
    }

    func moveActivePane(toTabAt index: Int) {
        guard index >= 0, let source = selectedTab else { return }
        let existing = tabs.indices.contains(index) ? tabs[index] : nil
        guard existing !== source else { return }
        if let existing, existing.root.frame.width != content.bounds.width {
            // A hidden tab can still have its width from before a window resize.
            existing.root.frame.size.width = content.bounds.width
        }
        let removesSource = source.panes.count == 1
        guard let destination = source.moveActivePane(to: existing) else { NSSound.beep(); return }
        if existing == nil {
            destination.controller = self
            tabs.append(destination)
        }
        if removesSource { tabs.remove(at: selectedIndex) }
        // Resolve by identity because removing the source may shift the destination's index.
        selectedIndex = tabs.firstIndex { $0 === destination }!
        layoutChanged(in: destination)
    }

    func closeTab(_ tab: TerminalTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.stop()
        tab.displayedView.removeFromSuperview()
        tabs.remove(at: index)
        if tabs.isEmpty { window?.close(); return }
        if index == selectedIndex {
            selectedIndex = min(index, tabs.count - 1)
            layoutChanged(in: tabs[selectedIndex])
        } else {
            if index < selectedIndex { selectedIndex -= 1 }
            refreshChrome()
            layoutContent()
        }
    }

    func split(vertical: Bool) {
        guard let pane = selectedTab?.split(vertical: vertical) else { NSSound.beep(); return }
        pane.start()
    }

    @MainActor struct SavedFocus {
        private let view: NSView
        private let selection: NSRange?

        init?(_ responder: NSResponder?) {
            guard let view = responder as? NSView else { return nil }
            if let editor = view as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSControl {
                // AppKit can end field editing when the surviving pane is reparented.
                self.view = field
                selection = editor.selectedRange()
            } else {
                self.view = view
                selection = nil
            }
        }

        func restore(in window: NSWindow) -> Bool {
            guard view.window === window else { return false }
            let field = view as? NSControl
            let currentEditor = field?.currentEditor()
            let alreadyFocused = window.firstResponder === view
                || (currentEditor != nil && window.firstResponder === currentEditor)
            guard alreadyFocused || window.makeFirstResponder(view) else { return false }
            if let selection, let editor = field?.currentEditor() as? NSTextView,
               editor.selectedRange() != selection, NSMaxRange(selection) <= editor.string.utf16.count {
                editor.setSelectedRange(selection)
            }
            return true
        }
    }

    func layoutChanged(in tab: TerminalTab, restoringFocus focus: SavedFocus? = nil) {
        guard tab === selectedTab else { refreshChrome(); return }
        if tab.displayedView.superview !== content { content.addSubview(tab.displayedView) }
        layoutContent()
        if let window, focus?.restore(in: window) != true {
            window.makeFirstResponder(tab.activePane)
        }
        refreshChrome()
    }

    func paneTitleChanged(_ pane: TerminalPane) {
        guard let tab = pane.tab, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        if selectedTab?.activePane === pane { updateWindowTitle() }
        tabBar.updateTitle(tab.title, at: index)
    }

    func updateWindowTitle() {
        guard let window else { return }
        let paneTitle = selectedTab?.activePane.title ?? ""
        let title = Preferences.shared.emptyWindowTitle ? "" : (paneTitle.isEmpty ? "Therm2" : paneTitle)
        if window.title != title { window.title = title }
    }

    private func refreshChrome() {
        updateWindowTitle()
        tabBar.update(items: tabs.map { ($0.title, $0.color) }, selected: selectedIndex)
    }

    private func layoutContent() {
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            glass.cornerRadius = isFullscreen ? 0 : 12
        }
        // Extend the background under the titlebar, but keep terminal rows below it.
        let titlebarHeight: CGFloat
        if !isFullscreen, let window {
            titlebarHeight = max(0, content.bounds.maxY - content.convert(window.contentLayoutRect, from: nil).maxY)
        } else {
            titlebarHeight = 0
        }
        titlebarBackground.frame = NSRect(x: 0, y: content.bounds.maxY - titlebarHeight,
                                         width: content.bounds.width, height: titlebarHeight)
        guard let tab = selectedTab else { return }
        let barHeight = tabs.count > 1 ? Preferences.shared.visibleTabBarHeight : 0
        tabBar.isHidden = barHeight == 0
        let safeTop = titlebarHeight + (isFastFullscreen && !ignoresNotchInFullscreen
            ? (window?.screen?.safeAreaInsets.top ?? 0) : 0)
        let height = max(0, content.bounds.height - safeTop - barHeight)
        tab.layout(in: NSRect(x: 0, y: barHeight, width: content.bounds.width, height: height))
        tabBar.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: barHeight)
        let minimum = SplitView.minimumSize(of: tab.displayedView)
        window?.contentMinSize = NSSize(width: max(320, minimum.width), height: max(180, minimum.height + barHeight + safeTop))
    }

    func toggleFullscreen() {
        guard !isTransitioningNativeFullscreen, let window = window as? TerminalWindow else { return }
        // Always leave the active mode, even if the preference changed while fullscreen.
        if !isFastFullscreen && (isFullscreen || Preferences.shared.useNativeFullscreen) {
            isTransitioningNativeFullscreen = true
            window.toggleNativeFullscreen()
            return
        }
        guard let screen = window.screen ?? NSScreen.main else { return }
        if isFastFullscreen {
            isFastFullscreen = false
            window.styleMask = savedStyle
            window.level = savedLevel
            // If a monitor disappeared, return to a visible part of the current display.
            let frame = NSScreen.screens.contains(where: { $0.visibleFrame.intersects(savedFrame) })
                ? savedFrame : screen.visibleFrame.insetBy(dx: 60, dy: 60)
            window.setFrame(frame, display: true, animate: false)
            updateFullscreenBehavior()
        } else {
            savedFrame = window.frame
            savedStyle = window.styleMask
            savedLevel = window.level
            isFastFullscreen = true
            window.styleMask = .borderless
            // A floating fullscreen window would cover the app selected with ⌘Tab.
            window.level = .normal
            window.setFrame(screen.frame, display: true, animate: false)
        }
        updateWindowBackground()
        window.makeKeyAndOrderFront(nil)
        layoutContent()
        if let pane = selectedTab?.activePane { window.makeFirstResponder(pane) }
        (NSApp.delegate as? AppDelegate)?.updatePresentation()
    }

    func toggleNotchGuard() {
        Preferences.shared.ignoreNotch.toggle()
    }

    private func updateFullscreenBehavior() {
        guard !isFullscreen, !isTransitioningNativeFullscreen else { return }
        window?.collectionBehavior = Preferences.shared.useNativeFullscreen
            ? [.fullScreenPrimary, .managed] : [.fullScreenNone, .managed]
    }

    private func updateWindowBackground() {
        guard let window else { return }
        let preferences = Preferences.shared
        let glassy = preferences.glassyWindow
        let responder = window.firstResponder
        window.isOpaque = !glassy
        window.backgroundColor = glassy ? .clear : (isFastFullscreen ? .black : preferences.backgroundColor)
        window.hasShadow = glassy && !isFullscreen
        titlebarBackground.layer?.backgroundColor = preferences.terminalBackgroundColor.cgColor

        if glassy, glassView == nil {
            let effect: NSView
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView(frame: content.frame)
                glass.cornerRadius = isFullscreen ? 0 : 12
                effect = glass
                window.contentView = glass
                glass.contentView = content
            } else {
                let blur = NSVisualEffectView(frame: content.frame)
                blur.material = .hudWindow
                blur.blendingMode = .behindWindow
                blur.state = .active
                effect = blur
                window.contentView = blur
                blur.addSubview(content)
            }
            glassView = effect
            content.frame = effect.bounds
            content.autoresizingMask = [.width, .height]
        } else if !glassy, let effect = glassView {
            if #available(macOS 26.0, *), let glass = effect as? NSGlassEffectView {
                glass.contentView = nil
            } else {
                content.removeFromSuperview()
            }
            window.contentView = content
            glassView = nil
        }
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            // Clear glass only blurs while the window is inactive; regular always does.
            glass.style = preferences.glassBlur ? .regular : .clear
        }
        if window.firstResponder !== responder { window.makeFirstResponder(responder) }
        tabBar.needsDisplay = true
    }

    func applyPreferences(_ change: Preferences.Change) {
        let preferences = Preferences.shared
        switch change {
        case .background, .glass:
            updateWindowBackground()
            for tab in tabs {
                for pane in tab.panes { pane.setFocused(pane === tab.activePane) }
            }
            layoutContent()
        case .glassOpacity:
            // The slider reports every step: repaint the tinted backgrounds without a layout pass.
            titlebarBackground.layer?.backgroundColor = preferences.terminalBackgroundColor.cgColor
            for tab in tabs {
                for pane in tab.panes { pane.setFocused(pane === tab.activePane) }
            }
            tabBar.needsDisplay = true
        case .font:
            for pane in tabs.flatMap(\.panes) { pane.font = preferences.font(size: pane.font.pointSize) }
        case .fontSize:
            for pane in tabs.flatMap(\.panes) { pane.setFontSize(preferences.defaultFontSize) }
        case .margin:
            for pane in tabs.flatMap(\.panes) { (pane.layoutView as? TerminalPaneFrame)?.updateMargin() }
            layoutContent()
        case .tabHeight, .tabBarVisibility: layoutContent()
        case .scrollback:
            for pane in tabs.flatMap(\.panes) { pane.changeScrollback(preferences.scrollbackSize) }
        case .metalRendering:
            for pane in tabs.flatMap(\.panes) { pane.applyPreferredRenderer() }
        case .dimming:
            for tab in tabs {
                for pane in tab.panes { pane.setFocused(pane === tab.activePane) }
            }
        case .accent:
            tabBar.needsDisplay = true
            func redraw(_ view: NSView) {
                guard let split = view as? SplitView else { return }
                split.needsDisplay = true
                split.subviews.forEach { redraw($0) }
            }
            tabs.forEach { redraw($0.root) }
        case .notch: layoutContent()
        case .fullscreen: updateFullscreenBehavior()
        case .title: updateWindowTitle()
        case .directory, .shell, .updates: break
        }
    }

    func toggleAlwaysOnTop() {
        guard !isFastFullscreen else { return }
        window?.level = isAlwaysOnTop ? .normal : .floating
        window?.orderFront(nil)
    }

    @objc private func screensChanged() {
        if isFastFullscreen, let window, let screen = window.screen ?? NSScreen.main {
            window.setFrame(screen.frame, display: true, animate: false)
        }
        layoutContent()
    }

    func windowDidResize(_ notification: Notification) { layoutContent() }
    func windowWillEnterFullScreen(_ notification: Notification) { isTransitioningNativeFullscreen = true }
    func windowWillExitFullScreen(_ notification: Notification) { isTransitioningNativeFullscreen = true }
    func windowDidEnterFullScreen(_ notification: Notification) { nativeFullscreenTransitionFinished() }
    func windowDidExitFullScreen(_ notification: Notification) { nativeFullscreenTransitionFinished() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { nativeFullscreenTransitionFinished() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { nativeFullscreenTransitionFinished() }

    private func nativeFullscreenTransitionFinished() {
        isTransitioningNativeFullscreen = false
        updateFullscreenBehavior()
        updateWindowBackground()
        layoutContent()
        if let pane = selectedTab?.activePane { window?.makeFirstResponder(pane) }
        (NSApp.delegate as? AppDelegate)?.updatePresentation()
    }
    func windowDidBecomeKey(_ notification: Notification) {
        (NSApp.delegate as? AppDelegate)?.updatePresentation()
    }
    func windowDidResignKey(_ notification: Notification) {
        (NSApp.delegate as? AppDelegate)?.updatePresentation()
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        ProcessTerminationConfirmation.confirm("Close Window", panes: tabs.flatMap(\.panes))
    }

    func windowWillClose(_ notification: Notification) {
        contentLayoutObservation = nil
        NotificationCenter.default.removeObserver(self)
        TerminalTab.stopAll(tabs)
        tabs.removeAll()
        (NSApp.delegate as? AppDelegate)?.updatePresentation()
        onClose?()
    }
}
