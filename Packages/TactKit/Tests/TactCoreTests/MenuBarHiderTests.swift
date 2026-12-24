import Testing
@testable import TactCore

private final class FakeMenuBar: MenuBarSetting, @unchecked Sendable {
    struct Denied: Error {}
    var on: Bool
    var denied = false
    var writes = 0

    init(on: Bool) {
        self.on = on
    }

    func autohides() throws -> Bool {
        if denied { throw Denied() }
        return on
    }

    func setAutohides(_ on: Bool) throws {
        if denied { throw Denied() }
        writes += 1
        self.on = on
    }
}

/// The hider's note, kept in memory. With a settings suite of their own, the tests left three files
/// in the home folder's Library/Preferences on every run.
private final class MemoryNotes: MenuBarNoteStore, @unchecked Sendable {
    private var values: [String: Bool] = [:]

    func bool(forKey key: String) -> Bool { values[key] ?? false }
    func set(_ value: Bool, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }
}

@Suite struct MenuBarHiderTests {
    private let notes = MemoryNotes()

    @Test func hidesThenRestores() throws {
        let bar = FakeMenuBar(on: false)
        let hider = MenuBarHider(setting: bar, notes: notes)
        try hider.hide()
        #expect(bar.on)
        try hider.restore()
        #expect(!bar.on)
        try hider.restore()
        #expect(bar.writes == 2)
    }

    @Test func leavesAnAlreadyHiddenMenuBarAlone() throws {
        let bar = FakeMenuBar(on: true)
        let hider = MenuBarHider(setting: bar, notes: notes)
        try hider.hide()
        try hider.restore()
        #expect(bar.on)
        #expect(bar.writes == 0)
    }

    @Test func restoresAfterACrash() throws {
        let bar = FakeMenuBar(on: false)
        try MenuBarHider(setting: bar, notes: notes).hide()
        try MenuBarHider(setting: bar, notes: notes).restore()
        #expect(!bar.on)
    }

    @Test func retriesARestoreThatFailed() throws {
        let bar = FakeMenuBar(on: false)
        let hider = MenuBarHider(setting: bar, notes: notes)
        try hider.hide()
        bar.denied = true
        #expect(throws: FakeMenuBar.Denied.self) { try hider.restore() }
        bar.denied = false
        try hider.restore()
        #expect(!bar.on)
    }

    @Test func changesNothingWithoutPermission() throws {
        let bar = FakeMenuBar(on: false)
        bar.denied = true
        let hider = MenuBarHider(setting: bar, notes: notes)
        #expect(throws: FakeMenuBar.Denied.self) { try hider.hide() }
        bar.denied = false
        try hider.restore()
        #expect(bar.writes == 0)
    }
}
