import Testing
@testable import TactCore

@Suite struct ShortcutTests {
    @Test(arguments: ["r", "R", "7", "/", "`", "é"])
    func takesAKeyWithASign(_ key: String) {
        #expect(Shortcut(keyCode: 3, modifiers: [.control, .option], key: key)?.key == key.uppercased())
    }

    /// The last ones are Return, Esc, delete, an arrow, F1 as AppKit names it, and a letter whose capital is two.
    @Test(arguments: ["", "ab", " ", "\r", "\u{1B}", "\u{7F}", "\u{1C}", "\u{F704}", "ß"])
    func refusesAKeyWithoutOne(_ key: String) {
        #expect(Shortcut(keyCode: 3, modifiers: [.control, .option], key: key) == nil)
    }

    @Test(arguments: [[], .control, .option, .shift, .command] as [Shortcut.Modifiers])
    func refusesFewerThanTwoModifiers(_ modifiers: Shortcut.Modifiers) {
        #expect(Shortcut(keyCode: 3, modifiers: modifiers, key: "F") == nil)
    }

    @Test func namesTheModifiersInTheOrderOfMacOS() {
        #expect(Shortcut(keyCode: 3, modifiers: [.command, .shift, .option, .control], key: "f")?.title == "⌃⌥⇧⌘F")
        #expect(Shortcut(keyCode: 3, modifiers: [.command, .control], key: "f")?.title == "⌃⌘F")
        #expect(Shortcut.record.title == "⌥⇧R")
    }

    @Test func isKeptAsItWas() {
        #expect(Shortcut(stored: Shortcut.record.stored) == Shortcut.record)
        let other = Shortcut(keyCode: 44, modifiers: [.control, .shift, .command], key: "/")
        #expect(other != nil)
        #expect(Shortcut(stored: other?.stored) == other)
    }

    /// The last ones have one modifier, none that there is, and a key code no keyboard has.
    @Test(arguments: [nil, "", "R", "⌥⇧R", "15 6", "x 6 R", "15 x R", "15 6 R R", "15 2 R", "15 48 R", "70000 6 R"] as [String?])
    func anythingElseIsNone(stored: String?) {
        #expect(Shortcut(stored: stored) == nil)
    }
}
