import AppKit
import SwiftTerm

/// The AppKit view tree is also the split tree. Every branch has two children.
@MainActor
final class TerminalTab: LocalProcessTerminalViewDelegate {
    weak var controller: TerminalWindowController?
    private(set) var root: NSView
    private(set) var activePane: TerminalPane {
        didSet {
            guard activePane !== oldValue else { return }
            oldValue.setFocused(false)
            activePane.setFocused(true)
            if isPaneMaximized {
                oldValue.layoutView.isHidden = true
                activePane.layoutView.isHidden = false
            }
        }
    }
    var panes: [TerminalPane] { Self.panes(in: root) }
    var customName: String?
    var color: TabColor?
    var title: String { customName ?? panes.map(\.title).filter { !$0.isEmpty }.joined(separator: " · ") }
    private var maximizedView: NSView?
    private var placeholders: [ObjectIdentifier: PanePlaceholder] = [:]
    var isPaneMaximized: Bool { maximizedView != nil }
    var displayedView: NSView { maximizedView ?? root }

    convenience init(directory: String, command: LaunchCommand? = nil) {
        self.init(pane: TerminalPane(directory: directory, command: command))
    }

    private init(pane: TerminalPane) {
        root = pane.layoutView === pane ? TerminalPaneFrame(pane: pane) : pane.layoutView
        activePane = pane
        pane.tab = self
        pane.processDelegate = self
        pane.setFocused(true)
    }

    func focus(_ pane: TerminalPane) {
        guard activePane !== pane else { return }
        activePane = pane
        controller?.updateWindowTitle()
    }

    func layout(in frame: NSRect) {
        root.frame = frame
        maximizedView?.frame = frame
    }

    @discardableResult
    func split(vertical: Bool) -> TerminalPane? {
        guard canSplitActivePane(vertical: vertical) else { return nil }
        let pane = TerminalPane(directory: activePane.newSessionDirectory)
        insert(pane, vertical: vertical)
        controller?.layoutChanged(in: self)
        return pane
    }

    private func canSplitActivePane(vertical: Bool) -> Bool {
        let view = splitLeaf(for: activePane)
        let minimum = SplitView.minimumSize(of: view)
        let available = vertical ? view.bounds.width : view.bounds.height
        let paneMinimum = vertical ? minimum.width : minimum.height
        return available >= paneMinimum * 2 + SplitView.dividerWidth
    }

    private func insert(_ pane: TerminalPane, vertical: Bool) {
        setPaneMaximized(false)
        let oldView = activePane.layoutView
        let available = vertical ? oldView.bounds.width : oldView.bounds.height
        pane.tab = self
        pane.processDelegate = self
        let paneView = pane.layoutView === pane ? TerminalPaneFrame(pane: pane) : pane.layoutView
        let split = SplitView(frame: oldView.frame)
        split.isVertical = vertical
        replace(oldView, with: split)
        split.addSubview(oldView)
        split.addSubview(paneView)
        split.adjustSubviews()
        split.setPosition((available - split.dividerThickness) / 2, ofDividerAt: 0)
        activePane = pane
    }

    /// Reparent the existing terminal and its PTY without stopping or restarting it.
    func moveActivePane(to destination: TerminalTab?) -> TerminalTab? {
        guard destination !== self else { return self }
        guard destination?.canSplitActivePane(vertical: true) ?? true else { return nil }
        displayedView.removeFromSuperview()
        let pane = activePane
        removePane(pane)
        if let destination {
            destination.insert(pane, vertical: true)
            return destination
        }
        return TerminalTab(pane: pane)
    }

    func close(_ pane: TerminalPane) {
        guard panes.contains(where: { $0 === pane }) else { return }
        let savedFocus = pane === activePane ? nil : TerminalWindowController.SavedFocus(controller?.window?.firstResponder)
        guard root is SplitView else {
            controller?.closeTab(self)
            return
        }
        pane.stop()
        removePane(pane)
        controller?.layoutChanged(in: self, restoringFocus: savedFocus)
    }

    private func removePane(_ pane: TerminalPane) {
        let leaf = splitLeaf(for: pane)
        guard let parent = leaf.superview as? SplitView else {
            leaf.removeFromSuperview()
            return
        }
        let sibling = parent.subviews.first { $0 !== leaf }!
        if activePane === pane { activePane = Self.panes(in: sibling)[0] }
        if let placeholder = placeholders.removeValue(forKey: ObjectIdentifier(pane)) {
            placeholder.paneView.removeFromSuperview()
            placeholder.paneView.isHidden = false
        }
        leaf.removeFromSuperview()
        sibling.removeFromSuperview()
        replace(parent, with: sibling)
        if root is PanePlaceholder { setPaneMaximized(false) }
    }

    func stop() { Self.stopAll([self]) }

    static func stopAll(_ tabs: [TerminalTab]) {
        TerminalPane.stopAll(tabs.flatMap(\.panes))
    }

    func cyclePane(by delta: Int) {
        let all = panes
        guard let index = all.firstIndex(where: { $0 === activePane }) else { return }
        let pane = all[(index + delta + all.count) % all.count]
        focus(pane)
        if controller?.selectedTab === self { controller?.window?.makeFirstResponder(pane) }
    }

    func swapPane(by delta: Int) {
        let all = panes
        guard all.count > 1, let index = all.firstIndex(where: { $0 === activePane }) else { return }
        let other = all[(index + delta + all.count) % all.count]
        guard other !== activePane else { return }
        let paneView = splitLeaf(for: activePane)
        let otherView = splitLeaf(for: other)
        let placeholder = NSView(frame: paneView.frame)
        replace(paneView, with: placeholder)
        replace(otherView, with: paneView)
        replace(placeholder, with: otherView)
        controller?.layoutChanged(in: self)
    }

    func togglePaneMaximized() {
        setPaneMaximized(!isPaneMaximized)
        controller?.layoutChanged(in: self)
    }

    private func setPaneMaximized(_ maximized: Bool) {
        if !maximized, let maximizedView {
            maximizedView.removeFromSuperview()
            for placeholder in placeholders.values {
                let paneView = placeholder.paneView
                paneView.removeFromSuperview()
                replace(placeholder, with: paneView)
                paneView.isHidden = false
            }
            placeholders.removeAll()
            self.maximizedView = nil
        } else if maximized, maximizedView == nil, root is SplitView {
            let view = NSView(frame: root.frame)
            root.removeFromSuperview()
            // Keep the split geometry in placeholders so every terminal can stay full-size.
            for pane in panes {
                let paneView = pane.layoutView
                let placeholder = PanePlaceholder(pane: pane)
                replace(paneView, with: placeholder)
                placeholders[ObjectIdentifier(pane)] = placeholder
                paneView.isHidden = pane !== activePane
                paneView.frame = view.bounds
                view.addSubview(paneView)
            }
            maximizedView = view
        }
    }

    private func splitLeaf(for pane: TerminalPane) -> NSView {
        placeholders[ObjectIdentifier(pane)] ?? pane.layoutView
    }

    /// Move the nearest divider on the requested axis, preserving all other ratios.
    func resizeSplit(vertical: Bool, by delta: CGFloat) {
        guard !isPaneMaximized else { return }
        var child: NSView = activePane.layoutView
        while let parent = child.superview as? SplitView {
            if parent.isVertical == vertical {
                let first = parent.subviews[0]
                let position = vertical ? first.frame.width : first.frame.height
                let firstMinimum = SplitView.minimumSize(of: first)
                let secondMinimum = SplitView.minimumSize(of: parent.subviews[1])
                let low = vertical ? firstMinimum.width : firstMinimum.height
                let total = vertical ? parent.bounds.width : parent.bounds.height
                let high = total - parent.dividerThickness - (vertical ? secondMinimum.width : secondMinimum.height)
                parent.setPosition(min(max(position + delta, low), high), ofDividerAt: 0)
                return
            }
            child = parent
        }
    }

    private func replace(_ old: NSView, with new: NSView) {
        new.frame = old.frame
        new.autoresizingMask = [.width, .height]
        if root === old {
            old.removeFromSuperview()
            root = new
        } else {
            old.superview?.replaceSubview(old, with: new)
        }
    }

    private static func panes(in view: NSView) -> [TerminalPane] {
        if let pane = view as? TerminalPane { return [pane] }
        if let frame = view as? TerminalPaneFrame { return [frame.pane] }
        if let placeholder = view as? PanePlaceholder { return [placeholder.pane] }
        return view.subviews.flatMap { panes(in: $0) }
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        (source as? TerminalPane)?.updateTitle(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        (source as? TerminalPane)?.updateDirectory(directory)
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        if let pane = source as? TerminalPane { close(pane) }
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        (source as? TerminalPane)?.showLaunchError(error)
    }
}

/// Retains the original leaf position and frame while its terminal fills the tab.
private final class PanePlaceholder: NSView {
    let pane: TerminalPane
    let paneView: NSView

    init(pane: TerminalPane) {
        self.pane = pane
        paneView = pane.layoutView
        super.init(frame: paneView.frame)
        autoresizingMask = [.width, .height]
    }

    required init?(coder: NSCoder) { fatalError("Use init(pane:)") }
}

final class SplitView: NSSplitView, NSSplitViewDelegate {
    static let dividerWidth: CGFloat = 1
    override var dividerThickness: CGFloat { Self.dividerWidth }
    override var dividerColor: NSColor { Preferences.shared.accentColor }

    override func drawDivider(in rect: NSRect) {
        // AppKit's default divider layer caches its color across needsDisplay updates.
        dividerColor.setFill()
        rect.fill()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        dividerStyle = .thin
        autoresizingMask = [.width, .height]
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    static func minimumSize(of view: NSView) -> NSSize {
        guard let split = view as? SplitView else {
            // Border margins shrink with the pane, leaving one point for the terminal.
            return NSSize(width: 1, height: 1)
        }
        let sizes = split.subviews.map { minimumSize(of: $0) }
        if split.isVertical {
            return NSSize(width: sizes.reduce(dividerWidth) { $0 + $1.width }, height: sizes.map(\.height).max() ?? 1)
        }
        return NSSize(width: sizes.map(\.width).max() ?? 1, height: sizes.reduce(dividerWidth) { $0 + $1.height })
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        let size = Self.minimumSize(of: subviews[0])
        return max(proposedMinimumPosition, isVertical ? size.width : size.height)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat {
        let size = Self.minimumSize(of: subviews[1])
        return min(proposedMaximumPosition,
                   (isVertical ? bounds.width - size.width : bounds.height - size.height) - dividerThickness)
    }

    func splitView(_ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect,
                   forDrawnRect drawnRect: NSRect, ofDividerAt dividerIndex: Int) -> NSRect {
        drawnRect.insetBy(dx: isVertical ? -3 : 0, dy: isVertical ? 0 : -3)
    }
}
