import AppKit
import Carbon
import Darwin
import Testing
@testable import SwiftTerm
@testable import Therm2

@Suite(.serialized) @MainActor
struct ProcessTests {
    init() { _ = NSApplication.shared }

    private func waitFor(_ text: String, in pane: TerminalPane) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !String(decoding: pane.getBufferAsData(), as: UTF8.self).contains(text) {
            // Check the buffer first: the main actor can resume after the deadline
            // even though the background PTY reader delivered the output in time.
            guard ContinuousClock.now < deadline else {
                Issue.record("PTY did not produce \(text)")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func focusedTerminalSendsControlEscapeToThePTY() async throws {
        let command = try #require(try LaunchCommand.parse(["-e", "/bin/sh", "-c", #"""
            stty raw -echo
            printf 'LEGACY_READY\r\n'
            printf 'LEGACY_'
            od -An -tx1 -N 1 | tr -d '[:space:]'
            printf '\r\n\033[>1uKITTY_READY\r\n'
            printf 'KITTY_'
            od -An -tx1 -N 7 | tr -d '[:space:]'
            printf '\r\n'
            read -r line
            """#]))
        let controller = TerminalWindowController()
        let window = try #require(controller.window)
        defer { window.close() }
        controller.newTab(command: command)
        let pane = try #require(controller.selectedTab?.activePane)
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: UInt16(kVK_Escape)))

        try await waitFor("LEGACY_READY", in: pane)
        window.sendEvent(escape)
        try await waitFor("LEGACY_1b", in: pane)
        try await waitFor("KITTY_READY", in: pane)
        window.sendEvent(escape)
        try await waitFor("KITTY_1b5b32373b3575", in: pane)
    }

    @Test(.enabled(if: MetalTerminalRenderer.shaderLibraryIsAvailable))
    func switchingRenderersKeepsTheSamePTYsAndUpdatesHiddenTabs() async throws {
        let preferences = Preferences.shared
        let originalRenderer = preferences.useMetalRendering
        let originalOnChange = preferences.onChange
        preferences.onChange = nil
        preferences.useMetalRendering = false
        let controller = TerminalWindowController()
        defer {
            controller.window?.close()
            preferences.onChange = nil
            preferences.useMetalRendering = originalRenderer
            preferences.onChange = originalOnChange
        }
        let window = try #require(controller.window)
        preferences.onChange = { [weak controller] change in controller?.applyPreferences(change) }
        let command = try #require(try LaunchCommand.parse(["-e", "/bin/sh", "-c", """
            printf 'PTY_READY\n'
            while IFS= read -r line; do printf 'PTY_%s\n' "$line"; done
            """]))
        controller.newTab(command: command)
        let first = try #require(controller.selectedTab?.activePane)
        controller.newTab(command: command)
        let second = try #require(controller.selectedTab?.activePane)
        window.orderFront(nil)
        try await waitFor("PTY_READY", in: second)
        let secondPID = second.process.shellPid

        preferences.useMetalRendering = true
        #expect(second.isUsingMetalRenderer)
        if window.occlusionState.contains(.visible) {
            let deadline = ContinuousClock.now + .seconds(5)
            while second.renderOwner.completedMetalRenders == 0, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(second.renderOwner.completedMetalRenders > 0)
        }
        #expect(first.window == nil)
        #expect(!first.isUsingMetalRenderer)
        controller.selectTab(at: 0)
        #expect(first.isUsingMetalRenderer)
        second.send(txt: "METAL\n")
        try await waitFor("PTY_METAL", in: second)

        controller.newTab(command: command)
        let newPane = try #require(controller.selectedTab?.activePane)
        #expect(newPane.isUsingMetalRenderer)

        preferences.useMetalRendering = false
        #expect(!first.isUsingMetalRenderer)
        #expect(!second.isUsingMetalRenderer)
        #expect(!newPane.isUsingMetalRenderer)
        #expect(second.process.shellPid == secondPID)
        second.send(txt: "CORE_GRAPHICS\n")
        try await waitFor("PTY_CORE_GRAPHICS", in: second)
        #expect(String(decoding: second.getBufferAsData(), as: UTF8.self).contains("PTY_METAL"))
    }

    @Test func launchCommandRunsInPTYWithLiteralArgumentsAndClosesItsPane() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Therm2-Command-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("cwd-marker"))
        let command = try #require(try LaunchCommand.parse(["-e", "sh", "-c", """
            test -t 0 && test -t 1 && printf 'PTY_OK\n'
            printf 'ARG:<%s>\n' "$@"
            test -f cwd-marker && printf 'CWD_OK\n'
            printf 'TERM:<%s>\n' "$TERM"
            printf 'READY\n'
            read -r line
            """, "sh", "two words", "", "$HOME; * | >", "-e"], directory: root.path, path: "/bin"))
        let controller = TerminalWindowController()
        let window = try #require(controller.window)
        defer { window.close() }
        controller.newTab(command: command)
        let pane = try #require(controller.selectedTab?.activePane)
        try await waitFor("READY", in: pane)
        #expect(pane.hasRunningPrograms)
        let output = String(decoding: pane.getBufferAsData(), as: UTF8.self)
        #expect(output.contains("PTY_OK"))
        for argument in ["two words", "", "$HOME; * | >", "-e"] {
            #expect(output.contains("ARG:<\(argument)>"))
        }
        #expect(output.contains("CWD_OK"))
        #expect(output.contains("TERM:<xterm-256color>"))

        // A new split and tab must run the login shell, not repeat the command.
        let firstTab = try #require(controller.selectedTab)
        controller.split(vertical: true)
        let sibling = firstTab.activePane
        #expect(sibling !== pane)
        #expect(sibling.process.running)
        sibling.send(txt: "printf 'SHELL_%s\\n' 'SPLIT'\n")
        try await waitFor("SHELL_SPLIT", in: sibling)
        firstTab.close(sibling)
        controller.newTab()
        let newPane = try #require(controller.selectedTab?.activePane)
        #expect(newPane !== pane)
        #expect(newPane.process.running)
        newPane.send(txt: "printf 'SHELL_%s\\n' 'TAB'\n")
        try await waitFor("SHELL_TAB", in: newPane)

        let searchField = NSSearchField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        newPane.addSubview(searchField)
        try #require(window.makeFirstResponder(searchField))
        let searchEditor = try #require(searchField.currentEditor())

        pane.send(txt: "done\n")
        let deadline = ContinuousClock.now + .seconds(5)
        while controller.tabs.contains(where: { $0 === firstTab }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(controller.tabs.count == 1)
        #expect(controller.selectedTab?.activePane === newPane)
        #expect(window.firstResponder === searchEditor)
        #expect(!pane.process.running)
    }

    @Test func idleShellIsIgnoredAndClosingStopsItsBackgroundJob() async throws {
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.start()
        defer { pane.stop() }
        pane.send(txt: "printf 'SHELL_%s\\n' IDLE\n")
        try await waitFor("SHELL_IDLE", in: pane)
        #expect(!pane.hasRunningPrograms)

        pane.send(txt: "/bin/sleep 30 &\nprintf 'THERM2_%s=%s\\n' JOB $!\n")
        try await waitFor("THERM2_JOB=", in: pane)
        let output = String(decoding: pane.getBufferAsData(), as: UTF8.self)
        let job = try #require(output.firstMatch(of: /THERM2_JOB=([0-9]+)/))
        let pid = try #require(pid_t(job.1))
        #expect(pane.hasRunningPrograms)

        pane.stop()
        let deadline = ContinuousClock.now + .seconds(5)
        while TerminalProcess(pid: pid) != nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(TerminalProcess(pid: pid) == nil)
    }

    @Test(arguments: [false, true])
    func inactiveSplitExitPreservesSearchFocusAndCaret(maximized: Bool) async throws {
        let command = try #require(try LaunchCommand.parse(["-e", "/bin/sh", "-c", "read -r line"]))
        let controller = TerminalWindowController()
        let window = try #require(controller.window)
        defer { window.close() }
        controller.newTab(command: command)
        let tab = try #require(controller.selectedTab)
        let inactive = tab.activePane
        let active = try #require(tab.split(vertical: true))
        if maximized { tab.togglePaneMaximized() }

        let searchField = NSSearchField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        searchField.stringValue = "needle"
        active.addSubview(searchField)
        try #require(window.makeFirstResponder(searchField))
        let editor = try #require(searchField.currentEditor() as? NSTextView)
        let caret = NSRange(location: 2, length: 0)
        editor.setSelectedRange(caret)

        inactive.send(txt: "done\n")
        let deadline = ContinuousClock.now + .seconds(5)
        while tab.panes.count == 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(tab.panes.count == 1)
        #expect(tab.activePane === active)
        let survivingEditor = try #require(searchField.currentEditor() as? NSTextView)
        #expect(window.firstResponder === survivingEditor)
        #expect(survivingEditor.selectedRange() == caret)
    }

    @Test func acceptingCloseStopsCommandsAndBackgroundJobsThatIgnoreTermination() async throws {
        let command = try #require(try LaunchCommand.parse(["-e", "/bin/sh", "-c", """
            trap '' HUP TERM
            /bin/sleep 8 &
            printf 'JOB:%s\\n' "$!"
            wait
            """]))
        let controller = TerminalWindowController()
        let window = try #require(controller.window)
        defer { window.close() }
        controller.newTab(command: command)
        let tab = try #require(controller.selectedTab)
        let pane = tab.activePane
        try await waitFor("JOB:", in: pane)
        let output = String(decoding: pane.getBufferAsData(), as: UTF8.self)
        let job = try #require(output.firstMatch(of: /JOB:([0-9]+)/))
        let jobPID = try #require(pid_t(job.1))
        let commandPID = pane.process.shellPid
        try #require(TerminalProcess(pid: jobPID)?.parentPID == commandPID)
        #expect(pane.hasRunningPrograms)

        let cancelled = ProcessTerminationConfirmation.confirm("Close Tab", panes: tab.panes) { alert in
            #expect(alert.buttons.map(\.title) == ["Cancel", "Close Tab"])
            return .alertFirstButtonReturn
        }
        #expect(!cancelled)
        #expect(TerminalProcess(pid: commandPID) != nil)
        #expect(TerminalProcess(pid: jobPID) != nil)

        let accepted = ProcessTerminationConfirmation.confirm("Close Tab", panes: tab.panes) { _ in
            .alertSecondButtonReturn
        }
        try #require(accepted)
        controller.closeTab(tab)

        let deadline = ContinuousClock.now + .seconds(2)
        while (TerminalProcess(pid: commandPID) != nil || TerminalProcess(pid: jobPID) != nil),
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(TerminalProcess(pid: commandPID) == nil)
        #expect(TerminalProcess(pid: jobPID) == nil)
    }

    @Test func newSessionsRunTheConfiguredCommandWithItsArguments() async throws {
        let preferences = Preferences.shared
        let original = preferences.startCommand
        defer { preferences.startCommand = original ?? "" }
        // Not a login shell once it has arguments, and a non-shell does not become $SHELL.
        preferences.startCommand = "/bin/sh -c 'printf \"ARGS:<%s|%s> ZERO:<%s>\\n\" \"$1\" \"$2\" \"$0\"; read -r line' zero 'two words' three"
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.start()
        defer { pane.stop() }
        try await waitFor("ARGS:<two words|three> ZERO:<zero>", in: pane)
    }

    @Test func newSessionsRunTheConfiguredShellAsALoginShell() async throws {
        let preferences = Preferences.shared
        let original = preferences.startCommand
        defer { preferences.startCommand = original ?? "" }
        preferences.startCommand = "/bin/bash"
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.start()
        defer { pane.stop() }
        pane.send(txt: "printf 'SHELL:<%s> ZERO:<%s>\\n' \"$SHELL\" \"$0\"\n")
        try await waitFor("SHELL:</bin/bash> ZERO:<-bash>", in: pane)
        // An idle configured shell is still the session's shell, not a running program.
        #expect(!pane.hasRunningPrograms)
    }

    @Test func aConfiguredProgramRequiresConfirmationLikeALaunchCommand() async throws {
        let preferences = Preferences.shared
        let original = preferences.startCommand
        defer { preferences.startCommand = original ?? "" }
        preferences.startCommand = "/bin/sleep 30"
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.start()
        defer { pane.stop() }
        let deadline = ContinuousClock.now + .seconds(5)
        while TerminalProcess(pid: pane.process.shellPid)?.hasExecuted != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        // It has no children and never changes executable, yet closing it interrupts work.
        #expect(pane.hasRunningPrograms)
        // The distinction belongs to the pane: changing the preference later does not hide it.
        preferences.startCommand = "/bin/bash"
        #expect(pane.hasRunningPrograms)
    }

    @Test func aConfiguredScriptFindsItsInterpreterInTheExtraSearchDirectory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Therm2Tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = UUID().uuidString.prefix(8)
        let interpreter = "therm2-interp-\(id)", script = "therm2-script-\(id)"
        // The interpreter lives only in the extra directory, like node under /opt/homebrew/bin.
        let files = [interpreter: "#!/bin/sh\nprintf 'INTERPRETER_OK\\n'\nread -r line\n",
                     script: "#!/usr/bin/env \(interpreter)\n"]
        for (name, contents) in files {
            let url = directory.appendingPathComponent(name)
            try Data(contents.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let extra = StartCommand.extraPath
        defer { StartCommand.extraPath = extra }
        StartCommand.extraPath = directory.path
        let preferences = Preferences.shared
        let original = preferences.startCommand
        defer { preferences.startCommand = original ?? "" }
        preferences.startCommand = String(script)
        #expect(preferences.session.executable == directory.appendingPathComponent(script).path)
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.start()
        defer { pane.stop() }
        try await waitFor("INTERPRETER_OK", in: pane)
    }

    @Test func aProgramThatReplacesTheLoginShellRequiresConfirmation() async throws {
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.start()
        defer { pane.stop() }
        let shellPID = pane.process.shellPid
        pane.send(txt: "exec /bin/sleep 30\n")
        let deadline = ContinuousClock.now + .seconds(5)
        while !pane.hasRunningPrograms, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pane.hasRunningPrograms)
        #expect(pane.process.shellPid == shellPID)
    }

    @Test func splitsRepeatForegroundSSHAndAllowCancellation() async throws {
        let preferences = Preferences.shared
        let original = preferences.startCommand
        defer { preferences.startCommand = original ?? "" }
        preferences.startCommand = "/bin/bash --norc"
        let tab = TerminalTab(directory: NSHomeDirectory())
        tab.root.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        defer { TerminalPane.stopAll(tab.panes) }
        let source = tab.activePane
        source.start()
        // The proxy holds the handshake open locally without a network connection.
        source.send(txt: #"/usr/bin/ssh -F /dev/null -o 'ProxyCommand=sh -c "echo SSH_""READY >&2; exec sleep 30"' example.invalid"# + "\n")
        try await waitFor("SSH_READY", in: source)
        let ssh = try #require(TerminalProcess(pid: source.process.shellPid)?.foregroundSSH)
        for vertical in [true, false] {
            let pane = try #require(tab.split(vertical: vertical))
            pane.start()
            try await waitFor("SSH_READY", in: pane)
            #expect(TerminalProcess(pid: pane.process.shellPid)?.foregroundSSH == ssh)
            pane.send(txt: "\u{03}")
            pane.send(txt: "echo LOCAL_''READY\n")
            try await waitFor("LOCAL_READY", in: pane)
            #expect(TerminalProcess(pid: pane.process.shellPid)?.foregroundSSH == nil)
            #expect(TerminalProcess(pid: source.process.shellPid)?.foregroundSSH == ssh)
            tab.focus(source)
        }
    }

    @Test func splitInheritsActualShellDirectoryAndNotifiesItsProcessOfResize() async throws {
        let tab = TerminalTab(directory: NSHomeDirectory())
        tab.root.frame = NSRect(x: 0, y: 0, width: 960, height: 600)
        let pane = tab.activePane
        pane.startProcess(executable: "/bin/sh", args: ["-c", """
            trap 'printf "WINCH:"; stty size' WINCH
            printf 'READY\n'
            while :; do sleep 1; done
            """], currentDirectory: NSTemporaryDirectory())
        defer { pane.terminate() }
        try await waitFor("READY", in: pane)
        let original = pane.terminalDimensions
        let sibling = try #require(tab.split(vertical: true))
        #expect(URL(fileURLWithPath: sibling.directory).resolvingSymlinksInPath().path ==
                URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path)
        let resized = pane.terminalDimensions
        #expect(resized.cols < original.cols)
        var kernelSize = winsize()
        #expect(ioctl(pane.process.childfd, TIOCGWINSZ, &kernelSize) == 0)
        #expect(Int(kernelSize.ws_col) == resized.cols)
        #expect(Int(kernelSize.ws_row) == resized.rows)
        try await waitFor("WINCH:", in: pane)
    }

    @Test func cyclingMaximizedPanesKeepsAllPTYsAtContentSize() throws {
        let controller = TerminalWindowController()
        let window = try #require(controller.window)
        defer { window.close() }
        controller.newTab()
        let tab = try #require(controller.selectedTab)
        controller.split(vertical: true)
        controller.split(vertical: false)
        let panes = tab.panes
        try #require(panes.count == 3)
        let splitFrames = panes.map { $0.layoutView.frame }
        tab.togglePaneMaximized()

        func expectMaximized(_ active: TerminalPane) {
            #expect(window.firstResponder === active)
            for pane in panes {
                #expect(pane.layoutView.superview === tab.displayedView)
                #expect(pane.layoutView.isHidden == (pane !== active))
                #expect(pane.layoutView.frame == tab.displayedView.bounds)
                var size = winsize()
                #expect(ioctl(pane.process.childfd, TIOCGWINSZ, &size) == 0)
                #expect(Int(size.ws_row) == active.terminalDimensions.rows)
                #expect(Int(size.ws_col) == active.terminalDimensions.cols)
            }
        }

        expectMaximized(panes[2])
        let observers = panes.map { pane in
            pane.postsFrameChangedNotifications = true
            return NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: pane, queue: nil
            ) { _ in
                Issue.record("Cycling maximized panes changed a terminal frame")
            }
        }
        tab.cyclePane(by: 1)
        expectMaximized(panes[0])
        tab.cyclePane(by: 1)
        expectMaximized(panes[1])
        tab.cyclePane(by: -1)
        expectMaximized(panes[0])
        observers.forEach { NotificationCenter.default.removeObserver($0) }

        tab.togglePaneMaximized()
        #expect(panes.map { $0.layoutView.frame } == splitFrames)
        #expect(panes.allSatisfy { !$0.layoutView.isHidden })

        tab.togglePaneMaximized()
        let originalSize = tab.displayedView.bounds.size
        window.setContentSize(NSSize(width: originalSize.width - 100, height: originalSize.height - 100))
        #expect(tab.displayedView.bounds.size != originalSize)
        expectMaximized(panes[0])
        tab.cyclePane(by: -1)
        expectMaximized(panes[2])
    }

    @Test func missingProcessesAndDirectoriesFailCleanly() {
        #expect(WorkingDirectory.path(of: -1) == nil)
        #expect(!WorkingDirectory.valid("/this/directory/does/not/exist"))
        #expect(WorkingDirectory.path(of: getpid()) != nil)
    }

    @Test func linkResolutionFollowsShellCwdEvenWhenNewSessionsStartAtHome() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Therm2-Cwd-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("patch.txt")
        try Data().write(to: file)
        let original = Preferences.shared.directoryMode
        Preferences.shared.directoryMode = .home
        defer { Preferences.shared.directoryMode = original }
        let pane = TerminalPane(directory: NSHomeDirectory())
        pane.startProcess(executable: "/bin/sh", args: ["-c", """
            cd "$1" || exit 1
            printf 'READY\n'
            while :; do sleep 1; done
            """, "sh", root.path], currentDirectory: NSHomeDirectory())
        defer { pane.terminate() }
        try await waitFor("READY", in: pane)
        #expect(pane.newSessionDirectory == NSHomeDirectory())
        guard case .file(let resolved) = pane.resolveLocalLink("/patch.txt", shellDirectory: nil) else {
            Issue.record("Expected the link to resolve from the shell's working directory")
            return
        }
        #expect(resolved.resolvingSymlinksInPath() == file.resolvingSymlinksInPath())
    }
}
