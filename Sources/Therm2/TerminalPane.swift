import AppKit
import SwiftTerm

/// The terminal view owns its PTY. No second session model or output buffering.
final class TerminalPane: LocalProcessTerminalView {
    static var defaultFontSize: CGFloat { Preferences.shared.defaultFontSize }
    static let minimumFontSize: CGFloat = 4
    static let maximumFontSize: CGFloat = 1024
    static let background = NSColor.black
    weak var tab: TerminalTab?
    private(set) var title = ""
    private(set) var directory: String
    private(set) var started = false
    private let command: LaunchCommand?
    private var splitSSH: StartCommand?
    private var loginShellPath: String?
    /// The session started as a program, not a shell, so closing it always interrupts work.
    private var runsProgram: Bool { command != nil || session?.isShell == false }
    /// The configured shell or command this pane started with, for its whole lifetime.
    private var session: StartCommand?
    private var pinchFontSize: CGFloat?
    private var stopped = false
    var layoutView: NSView { superview as? TerminalPaneFrame ?? self }

    var newSessionDirectory: String {
        guard Preferences.shared.directoryMode == .inherit else { return NSHomeDirectory() }
        return currentWorkingDirectory
    }

    var currentWorkingDirectory: String {
        if process.running, let path = WorkingDirectory.path(of: process.shellPid) { return path }
        return WorkingDirectory.valid(directory) ? directory : NSHomeDirectory()
    }

    private var sessionProcess: TerminalProcess? {
        guard let child = TerminalProcess(pid: process.shellPid), child.parentPID == getpid() else { return nil }
        return child
    }

    var hasRunningPrograms: Bool {
        guard let child = sessionProcess else { return false }
        if runsProgram || !child.children.isEmpty { return true }
        // A shell can exec a program that takes over the original PTY PID.
        guard child.hasExecuted, let path = child.executablePath, let loginShellPath else { return false }
        return URL(fileURLWithPath: path).resolvingSymlinksInPath().path != loginShellPath
    }

    init(directory: String, command: LaunchCommand? = nil) {
        self.directory = directory
        self.command = command
        var options = TerminalOptions.default
        options.scrollback = Preferences.shared.scrollbackSize
        options.cursorStyle = .steadyBlock
        options.maximumOscBytes = 1_048_576
        options.kittyGraphics.storageLimitBytesPerScreen = 0
        options.enableSixelReported = false
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500),
                   font: Preferences.shared.font(size: Self.defaultFontSize), options: options)
        if let command { updateTitle(URL(fileURLWithPath: command.name).lastPathComponent) }
        // Terminal.app's indigo blues are hard to read on a dark background.
        var palette = SwiftTerm.Color.terminalAppColors
        palette[4] = SwiftTerm.Color(red8: 90, green8: 143, blue8: 230)
        palette[12] = SwiftTerm.Color(red8: 122, green8: 169, blue8: 247)
        installColors(palette)
        nativeBackgroundColor = Preferences.shared.terminalBackgroundColor
        nativeForegroundColor = NSColor(white: 0.86, alpha: 1)
        caretColor = NSColor(white: 0.86, alpha: 1)
        selectedTextBackgroundColor = NSColor(srgbRed: 0.22, green: 0.29, blue: 0.38, alpha: 1)
        selectedTextForegroundColor = .white
        // Let the keyboard layout compose Option characters (e.g. Spanish ⌥º → \).
        optionAsMetaKey = false
        optionAsMetaKeyForFunctionalKeys = true
        suspendsRenderingWhenNotVisible = true
        setAccessibilityLabel("Terminal")
        registerForDraggedTypes(TerminalDrop.pasteboardTypes)
    }

    required init?(coder: NSCoder) { fatalError("Use init(directory:)") }

    override func pointerShowsHand(overLink link: String, isExplicit: Bool) -> Bool {
        // Preserve the application's OSC 22 pointer even over a clickable link.
        currentMousePointerShape == nil && super.pointerShowsHand(overLink: link, isExplicit: isExplicit)
    }

    override func resolveLocalLink(_ link: String, shellDirectory: URL?) -> TerminalLocalLinkResolution {
        // The PTY's directory also works for shells that do not report OSC 7.
        guard let url = TerminalLink.fileURL(link, directory: currentWorkingDirectory) else { return .blocked }
        return .file(url)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !stopped, TerminalDrop.canRead(sender.draggingPasteboard) else { return [] }
        // Never move or delete the source: a terminal drop only inserts text.
        let allowed = sender.draggingSourceOperationMask
        return allowed.contains(.copy) ? .copy : allowed.intersection(.generic)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !draggingEntered(sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard prepareForDragOperation(sender) else { return false }
        window?.makeFirstResponder(self)
        return TerminalDrop.receive(sender.draggingPasteboard) { [weak self] result in
            guard let self, !self.stopped else { return }
            switch result {
            case .success(let text): self.pasteText(text)
            case .failure(let error):
                NSLog("Could not receive terminal drop: %@", error.localizedDescription)
                NSSound.beep()
            }
        }
    }

    override var frame: NSRect {
        didSet {
            if frame.size != oldValue.size {
                // NSSplitView sets the whole frame; AppKit need not call setFrameSize.
                // SwiftTerm's geometry and PTY notification live in that size setter.
                super.setFrameSize(frame.size)
            }
        }
    }

    func setFocused(_ focused: Bool) {
        let preferences = Preferences.shared
        let dimming = focused ? 0 : CGFloat(preferences.inactiveTextDimming)
        let glassy = preferences.glassyWindow
        foregroundBrightness = glassy ? 1 - dimming : 1
        nativeBackgroundColor = preferences.backgroundColor(brightness: glassy && preferences.dimBackground ? 1 - dimming / 2 : 1)
            .withAlphaComponent(preferences.terminalBackgroundColor.alphaComponent)
        if let frame = layoutView as? TerminalPaneFrame {
            frame.setDimming(glassy ? 0 : dimming)
            frame.updateMarginColor()
        }
    }

    func setFontSize(_ size: CGFloat) {
        guard size.isFinite else { return }
        let size = min(Self.maximumFontSize, max(Self.minimumFontSize, size.rounded()))
        guard size != font.pointSize else { return }
        font = Preferences.shared.font(size: size)
    }

    override func magnify(with event: NSEvent) {
        if event.phase.contains(.began) { window?.makeFirstResponder(self) }
        applyMagnification(event.magnification, phase: event.phase)
    }

    func applyMagnification(_ delta: CGFloat, phase: NSEvent.Phase) {
        if phase.contains(.began) || pinchFontSize == nil { pinchFontSize = font.pointSize }
        defer {
            if !phase.intersection([.ended, .cancelled]).isEmpty { pinchFontSize = nil }
        }
        guard delta.isFinite, !phase.contains(.cancelled), let base = pinchFontSize else { return }
        // Keep fractional travel, but rebuild glyph caches only at whole-point steps.
        let size = min(Self.maximumFontSize, max(Self.minimumFontSize, base * (1 + delta)))
        pinchFontSize = size
        setFontSize(size)
    }

    func makeSplit() -> TerminalPane {
        let pane = TerminalPane(directory: newSessionDirectory)
        pane.splitSSH = sessionProcess?.foregroundSSH
        return pane
    }

    func start() {
        guard !started else { return }
        started = true
        applyPreferredRenderer()
        var session = Preferences.shared.session
        if splitSSH != nil && !session.isShell {
            session = StartCommand(executable: StartCommand.loginShell, arguments: [])
        }
        let executable = command?.executable ?? session.executable
        if command == nil {
            self.session = session
            if session.isShell { loginShellPath = URL(fileURLWithPath: executable).resolvingSymlinksInPath().path }
        }
        if let ssh = splitSSH {
            splitSSH = nil
            // Pass both commands as literal argv. Catch SIGINT in the waiting
            // shell so Ctrl-C interrupts ssh and leaves a local prompt.
            let count = ssh.arguments.count + 1
            let login = session.isLoginShell ? "-l " : ""
            let script = """
                trap : INT
                "${@:1:\(count)}"
                exec \(login)"$SHELL" "${@:\(count + 1)}"
                """
            startProcess(executable: "/bin/bash",
                         args: ["-c", script, "bash", ssh.executable] + ssh.arguments + session.arguments,
                         environment: Self.environment(for: session), currentDirectory: directory)
            return
        }
        let name = URL(fileURLWithPath: executable).lastPathComponent
        startProcess(executable: executable,
                     args: command?.arguments ?? session.arguments, environment: Self.environment(for: session),
                     execName: command?.name ?? (session.isLoginShell ? "-" + name : name),
                     currentDirectory: directory)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { applyPreferredRenderer() }
    }

    func applyPreferredRenderer(retryIfBusy: Bool = true) {
        guard started, !stopped else { return }
        let useMetal = Preferences.shared.useMetalRendering
        // Detached tabs can release Metal immediately and defer allocating it until shown.
        guard useMetal != isUsingMetalRenderer, !useMetal || window != nil else { return }
        do {
            try setUseMetal(useMetal)
            requestRedraw()
        } catch MetalError.rendererBusy where retryIfBusy {
            DispatchQueue.main.async { [weak self] in self?.applyPreferredRenderer(retryIfBusy: false) }
        } catch {
            NSLog("Could not switch to %@: %@", useMetal ? "Metal" : "Core Graphics", String(describing: error))
        }
    }

    func stop() { Self.stopAll([self]) }

    static func stopAll(_ panes: [TerminalPane]) {
        var processes: [TerminalProcess] = []
        for pane in panes where !pane.stopped {
            pane.stopped = true
            pane.processDelegate = nil
            pane.tab = nil
            guard pane.started else { continue }
            if let session = pane.sessionProcess {
                processes.append(contentsOf: session.processTree)
            } else {
                pane.terminate()
            }
        }
        TerminalProcess.terminateAll(processes)
    }

    private static func environment(for session: StartCommand) -> [String] {
        var values = ProcessInfo.processInfo.environment
        values["TERM"] = "xterm-256color"
        values["COLORTERM"] = "truecolor"
        values["TERM_PROGRAM"] = "Therm2"
        values["TERM_PROGRAM_VERSION"] = Therm2.version
        values["SHELL"] = session.shellEnvironment
        values["HOME"] = NSHomeDirectory()
        // The same PATH that resolved the configured command, so its interpreter resolves too.
        values["PATH"] = StartCommand.searchPath
        if values["LANG"] == nil { values["LANG"] = "en_US.UTF-8" }
        // Parent terminal identity must not leak into the new PTY.
        for key in ["TERM_SESSION_ID", "ITERM_SESSION_ID", "WINDOWID", "TMUX", "STY"] {
            values.removeValue(forKey: key)
        }
        return values.map { "\($0.key)=\($0.value)" }
    }

    func updateTitle(_ title: String) {
        let scalars = title.unicodeScalars.lazy.filter { !CharacterSet.controlCharacters.contains($0) }
        var clean = ""
        clean.unicodeScalars.append(contentsOf: scalars.prefix(256))
        guard clean != self.title else { return }
        self.title = clean
        tab?.controller?.paneTitleChanged(self)
    }

    func updateDirectory(_ directory: String?) {
        guard let directory, let url = URL(string: directory), url.isFileURL else { return }
        // Ignore OSC 7 from SSH hosts; a remote path is not a local launch directory.
        let host = url.host ?? ""
        guard host.isEmpty || host == "localhost" || host == ProcessInfo.processInfo.hostName else { return }
        let path = url.path
        guard path != self.directory, WorkingDirectory.valid(path) else { return }
        self.directory = path
        invalidateLocalLinkResolution()
    }

    func showLaunchError(_ error: LocalProcessError) {
        updateTitle("Launch failed")
        feed(text: "\r\nCould not start \(command?.name ?? session?.executable ?? "the shell"): \(error)\r\nPress ⌘W to close this pane.\r\n")
    }
}

/// Insets the terminal itself so drawing, hit testing, and PTY sizing share the same geometry.
final class TerminalPaneFrame: NSView {
    let pane: TerminalPane
    private let marginLayers = [CALayer(), CALayer(), CALayer(), CALayer()]
    private let dimmingOverlay = PaneDimmingOverlay()
    private(set) var dimming: CGFloat = 0

    init(pane: TerminalPane) {
        self.pane = pane
        super.init(frame: pane.frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        for marginLayer in marginLayers { layer?.addSublayer(marginLayer) }
        addSubview(pane)
        dimmingOverlay.frame = bounds
        dimmingOverlay.autoresizingMask = [.width, .height]
        addSubview(dimmingOverlay)
        updateMargin()
    }

    required init?(coder: NSCoder) { fatalError("Use init(pane:)") }
    override var isOpaque: Bool { !Preferences.shared.glassyWindow }

    override var frame: NSRect {
        didSet { updateMargin() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateMargin()
    }

    func setDimming(_ value: CGFloat) {
        dimming = value
        dimmingOverlay.alphaValue = value
        dimmingOverlay.isHidden = value == 0
    }

    func updateMargin() {
        let margin = Preferences.shared.borderMargin
        let horizontal = min(margin, max(0, (bounds.width - 1) / 2))
        let vertical = min(margin, max(0, (bounds.height - 1) / 2))
        let rect = bounds.insetBy(dx: horizontal, dy: vertical)
        if pane.frame != rect { pane.frame = rect }
        // Solid strips avoid a pane-sized drawing surface for the margin.
        // They stop at the pane edge so glass tint is applied once.
        let strips = [
            NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: vertical),
            NSRect(x: bounds.minX, y: rect.maxY, width: bounds.width, height: vertical),
            NSRect(x: bounds.minX, y: rect.minY, width: horizontal, height: rect.height),
            NSRect(x: rect.maxX, y: rect.minY, width: horizontal, height: rect.height)
        ]
        let color = pane.nativeBackgroundColor.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, strip) in zip(marginLayers, strips) {
            layer.frame = strip
            layer.backgroundColor = color
        }
        CATransaction.commit()
    }

    func updateMarginColor() {
        let color = pane.nativeBackgroundColor.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in marginLayers { layer.backgroundColor = color }
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? pane : hit
    }
}


/// A composited shade keeps all terminal colors and the cursor in sync.
private final class PaneDimmingOverlay: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
