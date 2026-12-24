import Foundation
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

/// A class, so that each test can take its settings away again when it ends. A suite of `UserDefaults`
/// is a file in the home folder's Library/Preferences, and every run left three more of them there.
@Suite final class MenuBarHiderTests {
    private let name = "MenuBarHiderTests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: name) ?? .standard
    }

    deinit {
        defaults.removePersistentDomain(forName: name)
    }

    @Test func hidesThenRestores() throws {
        let bar = FakeMenuBar(on: false)
        let hider = MenuBarHider(setting: bar, defaults: defaults)
        try hider.hide()
        #expect(bar.on)
        try hider.restore()
        #expect(!bar.on)
        try hider.restore()
        #expect(bar.writes == 2)
    }

    @Test func leavesAnAlreadyHiddenMenuBarAlone() throws {
        let bar = FakeMenuBar(on: true)
        let hider = MenuBarHider(setting: bar, defaults: defaults)
        try hider.hide()
        try hider.restore()
        #expect(bar.on)
        #expect(bar.writes == 0)
    }

    @Test func restoresAfterACrash() throws {
        let bar = FakeMenuBar(on: false)
        try MenuBarHider(setting: bar, defaults: defaults).hide()
        try MenuBarHider(setting: bar, defaults: defaults).restore()
        #expect(!bar.on)
    }

    @Test func retriesARestoreThatFailed() throws {
        let bar = FakeMenuBar(on: false)
        let hider = MenuBarHider(setting: bar, defaults: defaults)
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
        let hider = MenuBarHider(setting: bar, defaults: defaults)
        #expect(throws: FakeMenuBar.Denied.self) { try hider.hide() }
        bar.denied = false
        try hider.restore()
        #expect(bar.writes == 0)
    }
}
