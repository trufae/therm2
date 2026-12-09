import AppKit
import Carbon
import Testing
@testable import SwiftTerm
@testable import Therm2

@Suite(.serialized) @MainActor
struct PageKeyTests {
    init() { _ = NSApplication.shared }

    private func key(_ character: Int, code: Int, modifiers: NSEvent.ModifierFlags = [],
                     type: NSEvent.EventType = .keyDown, isRepeat: Bool = false) throws -> NSEvent {
        let text = String(try #require(UnicodeScalar(character)))
        return try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: modifiers.union(.function), timestamp: 0,
            windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: isRepeat, keyCode: UInt16(code)))
    }

    private func terminal() -> (TerminalPane, Locked<[String]>) {
        let pane = TerminalPane(directory: NSTemporaryDirectory())
        let sent = Locked([String]())
        pane.inputSender.replaceDelivery { bytes in
            sent.withLock { $0.append(String(decoding: bytes, as: UTF8.self)) }
        }
        return (pane, sent)
    }

    @Test(arguments: [false, true])
    func legacyPageKeysReachTheProgramAndShiftScrollsLocally(applicationCursor: Bool) throws {
        let (pane, sent) = terminal()
        pane.changeScrollback(250)
        pane.feed(text: String(repeating: "line\r\n", count: 200))
        if applicationCursor { pane.feed(text: "\u{1b}[?1h") }
        func position() -> Int { pane.withTerminal { $0.buffer.yDisp } }
        let bottom = position()
        try #require(bottom > 0)

        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_PageUp))
        pane.keyDown(with: try key(NSPageDownFunctionKey, code: kVK_PageDown))
        #expect(position() == bottom)
        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_PageUp, modifiers: .shift))
        #expect(position() < bottom)
        pane.keyDown(with: try key(NSPageDownFunctionKey, code: kVK_PageDown, modifiers: .shift))
        #expect(position() == bottom)

        #expect(!pane.optionAsMetaKey)
        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_PageUp, modifiers: .option))
        // Fn+arrow can retain the arrow key code with a logical page character.
        pane.keyDown(with: try key(NSPageDownFunctionKey, code: kVK_DownArrow, modifiers: [.option, .numericPad]))
        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_UpArrow, modifiers: [.shift, .option, .numericPad]))
        #expect(position() == bottom)

        pane.feed(text: "\u{1b}[?1049h")
        #expect(pane.withTerminal { $0.isCurrentBufferAlternate })
        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_PageUp, modifiers: .shift))
        pane.keyDown(with: try key(NSPageDownFunctionKey, code: kVK_PageDown, modifiers: .shift))
        #expect(sent.withLock { $0 } == ["\u{1b}[5~", "\u{1b}[6~", "\u{1b}[5;3~", "\u{1b}[6;3~", "\u{1b}[5;4~"])

        sent.withLock { $0.removeAll() }
        pane.doCommand(by: #selector(NSResponder.scrollPageUp(_:)))
        pane.doCommand(by: #selector(NSResponder.scrollPageDown(_:)))
        #expect(sent.withLock { $0 } == ["\u{1b}[5~", "\u{1b}[6~"])
    }

    @Test func kittyReceivesPlainAndShiftedPageKeyEvents() throws {
        let (pane, sent) = terminal()
        pane.feed(text: "\u{1b}[?1049h\u{1b}[>3u")

        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_PageUp))
        pane.keyDown(with: try key(NSPageUpFunctionKey, code: kVK_PageUp, isRepeat: true))
        pane.keyUp(with: try key(NSPageUpFunctionKey, code: kVK_PageUp, type: .keyUp))
        pane.keyDown(with: try key(NSPageDownFunctionKey, code: kVK_PageDown, modifiers: .shift))
        pane.keyDown(with: try key(NSPageDownFunctionKey, code: kVK_PageDown, modifiers: .shift, isRepeat: true))
        pane.keyUp(with: try key(NSPageDownFunctionKey, code: kVK_PageDown, modifiers: .shift, type: .keyUp))

        #expect(sent.withLock { $0 } == ["\u{1b}[5~", "\u{1b}[5;1:2~", "\u{1b}[5;1:3~",
                                         "\u{1b}[6;2~", "\u{1b}[6;2:2~", "\u{1b}[6;2:3~"])
    }
}
