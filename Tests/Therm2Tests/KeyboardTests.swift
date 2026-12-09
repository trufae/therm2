import AppKit
import Carbon
import Testing
@testable import SwiftTerm
@testable import Therm2

@Suite(.serialized) @MainActor
struct KeyboardTests {
    init() { _ = NSApplication.shared }

    private func key(_ code: Int, _ characters: String = "", modifiers: NSEvent.ModifierFlags = [],
                     type: NSEvent.EventType = .keyDown, repeatPress: Bool = false,
                     window: NSWindow? = nil) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: repeatPress, keyCode: UInt16(code)))
    }

    private func terminal() -> (TerminalPane, Locked<[String]>) {
        let pane = TerminalPane(directory: NSTemporaryDirectory())
        let sent = Locked([String]())
        pane.inputSender.replaceDelivery { bytes in
            sent.withLock { $0.append(String(decoding: bytes, as: UTF8.self)) }
        }
        return (pane, sent)
    }

    @Test func legacyControlKeysReachTheFocusedPaneWithoutAppKitCharacters() throws {
        let (pane, sent) = terminal()
        let window = TerminalWindow(contentRect: pane.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = pane
        try #require(window.makeFirstResponder(pane))

        for code in [kVK_Escape, kVK_Return, kVK_Tab, kVK_Delete, kVK_Space] {
            window.sendEvent(try key(code, modifiers: .control, window: window))
        }
        window.sendEvent(try key(kVK_Tab, "\u{19}", modifiers: [.control, .shift], window: window))
        #expect(sent.withLock { $0 } == ["\u{1b}", "\r", "\t", "\u{8}", "\0", "\u{1b}[Z"])
    }

    @Test func kittyReportsThePhysicalKeyThroughRepeatsAndModifierChanges() throws {
        let (pane, sent) = terminal()
        pane.feed(text: "\u{1b}[>11u")

        let keys: [(Int, NSEvent.ModifierFlags)] = [
            (kVK_Escape, .control), (kVK_Return, .control), (kVK_Tab, [.control, .shift]),
            (kVK_Delete, .control)
        ]
        for (code, modifiers) in keys {
            pane.keyDown(with: try key(code, modifiers: modifiers))
            pane.keyDown(with: try key(code, modifiers: modifiers, repeatPress: true))
            pane.keyUp(with: try key(code, type: .keyUp))
        }
        // Releasing Fn first changes the key-up character from Forward Delete to Backspace.
        pane.keyDown(with: try key(kVK_Delete, String(UnicodeScalar(NSDeleteFunctionKey)!), modifiers: .function))
        pane.keyUp(with: try key(kVK_Delete, "\u{7f}", type: .keyUp))
        pane.keyDown(with: try key(kVK_ANSI_J, "j"))
        pane.keyUp(with: try key(kVK_ANSI_J, type: .keyUp))
        #expect(sent.withLock { $0 } == [
            "\u{1b}[27;5u", "\u{1b}[27;5:2u", "\u{1b}[27;1:3u",
            "\u{1b}[13;5u", "\u{1b}[13;5:2u", "\u{1b}[13;1:3u",
            "\u{1b}[9;6u", "\u{1b}[9;6:2u", "\u{1b}[9;1:3u",
            "\u{1b}[127;5u", "\u{1b}[127;5:2u", "\u{1b}[127;1:3u",
            "\u{1b}[3~", "\u{1b}[3;1:3~", "\u{1b}[106u", "\u{1b}[106;1:3u"
        ])
    }

    @Test func kittyReportsEscapeEventsWhenOnlyEventTypesAreRequested() throws {
        let (pane, sent) = terminal()
        pane.feed(text: "\u{1b}[>2u")
        pane.keyDown(with: try key(kVK_Escape, modifiers: .control))
        pane.keyDown(with: try key(kVK_Escape, modifiers: .control, repeatPress: true))
        pane.keyUp(with: try key(kVK_Escape, modifiers: .control, type: .keyUp))

        #expect(sent.withLock { $0 } == ["\u{1b}", "\u{1b}[27;5:2u", "\u{1b}[27;5:3u"])
    }

    @Test(arguments: [0, 1]) func optionKeepsLayoutTextAndModifiesNonTextKeys(kittyFlags: Int) throws {
        let (pane, sent) = terminal()
        pane.feed(text: "\u{1b}[>\(kittyFlags)u")
        pane.keyDown(with: try key(kVK_ANSI_3, "#", modifiers: .option))
        pane.keyDown(with: try key(kVK_F5, String(UnicodeScalar(NSF5FunctionKey)!), modifiers: [.option, .function]))
        pane.keyDown(with: try key(kVK_RightArrow, String(UnicodeScalar(NSRightArrowFunctionKey)!),
                                   modifiers: [.option, .control, .numericPad]))
        // Fn can change the logical key while retaining the arrow or Backspace key code.
        pane.keyDown(with: try key(kVK_LeftArrow, String(UnicodeScalar(NSHomeFunctionKey)!),
                                   modifiers: [.option, .function, .numericPad]))
        pane.keyDown(with: try key(kVK_Delete, String(UnicodeScalar(NSDeleteFunctionKey)!),
                                   modifiers: [.option, .function]))

        #expect(sent.withLock { $0 } == ["#", "\u{1b}[15;3~", "\u{1b}[1;7C", "\u{1b}[1;3H", "\u{1b}[3;3~"])
    }

    @Test func legacyMetaAddsAnEscapePrefixToControlBytes() throws {
        let (pane, sent) = terminal()
        pane.optionAsMetaKey = true
        pane.keyDown(with: try key(kVK_ANSI_C, "\u{3}", modifiers: [.option, .control]))
        pane.keyDown(with: try key(kVK_Space, modifiers: [.option, .control]))
        pane.keyDown(with: try key(kVK_LeftArrow, String(UnicodeScalar(NSLeftArrowFunctionKey)!),
                                   modifiers: [.option, .numericPad]))
        #expect(sent.withLock { $0 } == ["\u{1b}\u{3}", "\u{1b}\0", "\u{1b}b"])
    }
}
