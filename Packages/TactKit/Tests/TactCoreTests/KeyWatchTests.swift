import Testing
@testable import TactCore

extension KeyWatch {
    fileprivate mutating func press(_ code: Int64, isRepeat: Bool = false, isOwn: Bool = false) -> Answer {
        other(code: code, goesDown: true, isRepeat: isRepeat, isOwn: isOwn)
    }

    fileprivate mutating func letGo(_ code: Int64) -> Answer {
        other(code: code, goesDown: false, isRepeat: false, isOwn: false)
    }
}

@Suite struct KeyWatchTests {
    private static let shift: UInt64 = 0x2_0000
    private static let command: UInt64 = 0x10_0000
    /// The right ⌥ key: only listened to.
    private static let option = KeyWatch.Key(code: 61, flag: 0x40, otherFlags: shift | command, isKept: false)
    /// The fn key: nobody else gets it.
    private static let function = KeyWatch.Key(code: 63, flag: 0x80_0000, otherFlags: shift | command, isKept: true)
    private static let escape: Int64 = 53

    /// Pressed once, and still down.
    private func pressed(_ key: KeyWatch.Key = Self.option) -> KeyWatch {
        var watch = KeyWatch(key)
        _ = watch.modifier(code: key.code, flags: key.flag)
        return watch
    }

    // MARK: The key

    @Test(arguments: [option, function] as [KeyWatch.Key]) func tellsWhenTheKeyGoesDownAndUp(key: KeyWatch.Key) {
        var watch = KeyWatch(key)
        #expect(!watch.needsKeys)
        #expect(watch.modifier(code: key.code, flags: key.flag) == KeyWatch.Answer(isKept: key.isKept, signal: .pressed(1)))
        #expect(watch.needsKeys)
        #expect(watch.modifier(code: key.code, flags: 0) == KeyWatch.Answer(isKept: key.isKept, signal: .letGo))
        // The text is still to come, and Esc can stop it.
        #expect(watch.needsKeys)
        watch.isOver(press: 1)
        #expect(!watch.needsKeys)
        #expect(watch.modifier(code: key.code, flags: key.flag).signal == .pressed(2))
    }

    @Test func otherModifiersMeanNothing() {
        var watch = KeyWatch(Self.option)
        #expect(watch.modifier(code: 56, flags: Self.shift) == KeyWatch.Answer())
        #expect(watch.modifier(code: 56, flags: 0) == KeyWatch.Answer())
        #expect(!watch.needsKeys)
    }

    /// ⌘ first, then the key: that is a part of a shortcut, and so is letting it go.
    @Test(arguments: [option, function] as [KeyWatch.Key]) func behindAnotherModifierItIsNoPress(key: KeyWatch.Key) {
        var watch = KeyWatch(key)
        _ = watch.modifier(code: 55, flags: Self.command)
        #expect(watch.modifier(code: key.code, flags: Self.command | key.flag) == KeyWatch.Answer())
        #expect(!watch.needsKeys)
        #expect(watch.modifier(code: key.code, flags: Self.command) == KeyWatch.Answer())
    }

    @Test func anotherModifierMakesAShortcutOfIt() {
        var watch = pressed()
        #expect(watch.modifier(code: 55, flags: Self.option.flag | Self.command) == KeyWatch.Answer(signal: .otherKey))
        #expect(watch.modifier(code: 55, flags: Self.option.flag) == KeyWatch.Answer())
        #expect(watch.modifier(code: 61, flags: 0) == KeyWatch.Answer(signal: .letGo))
    }

    /// The event of letting it go never came. The next modifier key tells that it is up.
    @Test func aMissingReleaseIsToldByTheNextKey() {
        var watch = pressed()
        #expect(watch.modifier(code: 56, flags: Self.shift) == KeyWatch.Answer(signal: .letGo))
        #expect(watch.modifier(code: 56, flags: 0) == KeyWatch.Answer())
        #expect(watch.modifier(code: 61, flags: Self.option.flag).signal == .pressed(2))
    }

    /// Nothing was told for a moment: the key may have been let go in it.
    @Test func looksWhetherTheKeyIsStillDown() {
        var watch = KeyWatch(Self.option)
        #expect(watch.missedSomething(isStillDown: false) == nil)
        watch = pressed()
        #expect(watch.missedSomething(isStillDown: true) == nil)
        #expect(watch.missedSomething(isStillDown: false) == .letGo)
        #expect(watch.missedSomething(isStillDown: false) == nil)
        // The real one, should it come after all.
        #expect(watch.modifier(code: 61, flags: 0) == KeyWatch.Answer())
    }

    // MARK: Other keys

    @Test func otherKeysCountOnlyInADictation() {
        var watch = KeyWatch(Self.option)
        #expect(watch.press(0) == KeyWatch.Answer())
        watch = pressed()
        // The app in front gets it all the same.
        #expect(watch.press(0) == KeyWatch.Answer(signal: .otherKey))
        #expect(watch.letGo(0) == KeyWatch.Answer())
        watch.isOver(press: 1)
        #expect(watch.press(0) == KeyWatch.Answer())
    }

    /// The app in front gets nothing of it, its repeats and its release least of all: they would come alone.
    @Test func escIsKeptUntilItIsLetGo() {
        var watch = pressed()
        #expect(watch.press(Self.escape) == KeyWatch.Answer(isKept: true, signal: .escape))
        watch.isOver(press: 1)
        #expect(watch.needsKeys)
        #expect(watch.press(Self.escape, isRepeat: true) == KeyWatch.Answer(isKept: true))
        #expect(watch.letGo(Self.escape) == KeyWatch.Answer(isKept: true))
        #expect(!watch.needsKeys)
        // The next one is the app's.
        #expect(watch.press(Self.escape) == KeyWatch.Answer())
        #expect(watch.letGo(Self.escape) == KeyWatch.Answer())
    }

    @Test func anEscThatNeverComesUpHoldsNothingBack() {
        for next in [0, Self.escape] {
            var watch = pressed()
            _ = watch.press(Self.escape)
            watch.isOver(press: 1)
            #expect(watch.press(next) == KeyWatch.Answer())
            #expect(!watch.needsKeys)
        }
    }

    /// What macOS makes of fn by itself is kept like fn. Another keyboard's 🌐 is a key like any other.
    @Test func theGlobeGoesWithFn() {
        var watch = pressed(Self.function)
        #expect(watch.press(179) == KeyWatch.Answer(isKept: true))
        watch = pressed(Self.option)
        #expect(watch.press(179) == KeyWatch.Answer(signal: .otherKey))
    }

    /// The text of the last dictation goes in while the key is held for the next one.
    @Test func aPasteOfTactItselfIsNoShortcut() {
        var watch = pressed()
        #expect(watch.press(9, isOwn: true) == KeyWatch.Answer())
        #expect(watch.press(9) == KeyWatch.Answer(signal: .otherKey))
    }

    // MARK: Waiting for the modifiers

    @Test func tellsOnceThatTheModifiersAreUp() {
        let both = Self.shift | Self.command
        var watch = KeyWatch(Self.option)
        #expect(watch.awaitRelease(of: both, now: both) == false)
        #expect(watch.modifier(code: 56, flags: Self.command) == KeyWatch.Answer())
        #expect(watch.modifier(code: 55, flags: 0) == KeyWatch.Answer(isReleased: true))
        _ = watch.modifier(code: 55, flags: Self.command)
        #expect(watch.modifier(code: 55, flags: 0) == KeyWatch.Answer())
    }

    @Test func modifiersThatAreUpAreNotWaitedFor() {
        var watch = KeyWatch(Self.option)
        #expect(watch.awaitRelease(of: Self.shift, now: Self.command) == true)
        #expect(watch.modifier(code: 55, flags: 0) == KeyWatch.Answer())
    }

    /// The key that is let go may be the one that is held to talk: both are told.
    @Test func theKeyItselfCanBeWaitedFor() {
        var watch = pressed()
        #expect(watch.awaitRelease(of: Self.option.flag, now: Self.option.flag) == false)
        #expect(watch.modifier(code: 61, flags: 0) == KeyWatch.Answer(signal: .letGo, isReleased: true))
    }

    /// Pressed for the next dictation meanwhile, the key isn't waited for any more.
    @Test func theLastQuestionCounts() {
        var watch = pressed()
        let down = Self.option.flag | Self.shift
        #expect(watch.awaitRelease(of: down, now: down) == false)
        #expect(watch.awaitRelease(of: Self.shift, now: down) == false)
        #expect(watch.modifier(code: 56, flags: Self.option.flag).isReleased)
    }

    // MARK: The permission

    @Test func whatWasSaidIsTypedWhenThePermissionGoes() {
        #expect(KeyWatch.ending(wasWatching: true, isOn: true, mayListen: false) == .finished)
    }

    @Test func switchingOffOrTakingAnotherKeyDropsIt() {
        #expect(KeyWatch.ending(wasWatching: true, isOn: false, mayListen: true) == .dropped)
        #expect(KeyWatch.ending(wasWatching: true, isOn: false, mayListen: false) == .dropped)
        #expect(KeyWatch.ending(wasWatching: true, isOn: true, mayListen: true) == .dropped)
    }

    /// The permission went, what was said is still being typed, and now the key is watched again.
    @Test func watchingAgainEndsNothing() {
        #expect(KeyWatch.ending(wasWatching: false, isOn: true, mayListen: true) == .untouched)
    }

    @Test func systemSettingsIsLeftForAnotherApp() {
        var settings = SettingsWatch(isInFront: false)
        #expect(settings.cameToFront(isSettings: false, isApp: true) == false)
        #expect(settings.cameToFront(isSettings: true, isApp: true) == true)
        #expect(settings.isInFront)
        #expect(settings.cameToFront(isSettings: false, isApp: true) == true)
        #expect(!settings.isInFront)
    }

    /// It asks for the password first, and the permission goes only then.
    @Test func aPasswordPromptDoesntLeaveSystemSettings() {
        var settings = SettingsWatch(isInFront: true)
        #expect(settings.cameToFront(isSettings: false, isApp: false) == false)
        #expect(settings.isInFront)
        // Back from it.
        #expect(settings.cameToFront(isSettings: true, isApp: true) == false)
        #expect(settings.isInFront)
    }

    @Test func systemSettingsCanBeQuit() {
        var settings = SettingsWatch(isInFront: true)
        #expect(settings.left() == true)
        #expect(!settings.isInFront)
        #expect(settings.left() == false)
    }

    // MARK: The end

    /// The word that one is over comes from another thread, and the key may have been pressed again by then.
    @Test func theEndOfADictationIsntTheEndOfTheNext() {
        var watch = pressed()
        _ = watch.modifier(code: 61, flags: 0)
        _ = watch.modifier(code: 61, flags: Self.option.flag)
        watch.isOver(press: 1)
        #expect(watch.needsKeys)
        watch.isOver(press: 2)
        #expect(!watch.needsKeys)
    }

    /// Once more with what was heard, without a press.
    @Test func escStopsAnotherTryToo() {
        var watch = pressed()
        _ = watch.modifier(code: 61, flags: 0)
        watch.isOver(press: 1)
        watch.goesOn()
        #expect(watch.needsKeys)
        #expect(watch.press(Self.escape).signal == .escape)
        #expect(watch.letGo(Self.escape).isKept)
        watch.isOver(press: 1)
        #expect(!watch.needsKeys)
    }

    /// The screen was locked with the key down.
    @Test func forgettingStartsAnew() {
        var watch = pressed()
        _ = watch.press(Self.escape)
        watch.forget()
        #expect(watch == KeyWatch(Self.option))
        #expect(watch.modifier(code: 61, flags: 0) == KeyWatch.Answer())
        #expect(watch.modifier(code: 61, flags: Self.option.flag).signal == .pressed(1))
    }
}
