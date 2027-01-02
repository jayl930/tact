import Foundation
import Synchronization
import TactEngineKit
import Testing
@testable import TactCore

/// A Keychain that may not give out what it has, as while it is locked.
private final class LockedSecrets: PluginSecrets {
    private let kept = MemoryPluginSecrets()
    private let isLocked = Mutex(false)

    func lock(_ locks: Bool) {
        isLocked.withLock { $0 = locks }
    }

    func values(of plugin: UUID) throws(PluginFailure) -> [String: String] {
        guard !isLocked.withLock({ $0 }) else {
            throw .keysUnreadable
        }
        return kept.values(of: plugin)
    }

    @discardableResult
    func set(_ values: [String: String], of plugin: UUID) -> Bool {
        kept.set(values, of: plugin)
    }
}

@Suite struct PluginKeysTests {
    private let secrets = LockedSecrets()

    @Test func oneKeyIsChangedWithoutTheOthers() throws {
        let id = UUID()
        #expect(secrets.change(id) { $0 = ["claude": "one", "openai": "two"] } == .saved)
        #expect(secrets.change(id) { $0["claude"] = "three" } == .saved)
        #expect(try secrets.values(of: id) == ["claude": "three", "openai": "two"])
        #expect(secrets.change(id) { $0["claude"] = "" } == .saved)
        #expect(try secrets.values(of: id) == ["openai": "two"])
        #expect(secrets.change(id) { $0["claude"] = "" } == .unchanged)
    }

    /// The others would be lost: what couldn't be read isn't the same as nothing.
    @Test func nothingIsWrittenOverKeysThatCantBeRead() throws {
        let id = UUID()
        secrets.set(["claude": "one", "openai": "two"], of: id)
        secrets.lock(true)
        #expect(secrets.change(id) { $0["claude"] = "three" } == .refused)
        secrets.lock(false)
        #expect(try secrets.values(of: id) == ["claude": "one", "openai": "two"])
    }

    @Test func aPluginWithoutKeysIsNotHeldUpByThem() throws {
        secrets.lock(true)
        for kind in [Plugin.Kind.ollama, .codex, .claude] {
            #expect(try secrets.keys(of: Plugin(name: "P", kind: kind, position: 0)).isEmpty)
        }
        for kind in [Plugin.Kind.model, .alli, .api] {
            #expect(throws: PluginFailure.keysUnreadable) { try secrets.keys(of: Plugin(name: "P", kind: kind, position: 0)) }
        }
        secrets.lock(false)
        let plugin = Plugin(name: "P", kind: .api, position: 0)
        secrets.set(["API-KEY": "one"], of: plugin.id)
        #expect(try secrets.keys(of: plugin) == ["API-KEY": "one"])
    }
}

/// Keys while they are typed in the settings.
@Suite struct TypedKeysTests {
    private let secrets = LockedSecrets()
    private let id = UUID()

    @Test func nothingIsSavedBeforeTheTypingEnds() throws {
        secrets.set(["claude": "one", "openai": "two"], of: id)
        var typed = TypedKeys()
        var change = typed.save(of: id, in: secrets)
        #expect(change == nil)
        for key in ["t", "th", "three"] {
            typed.type(["claude": key], of: id)
        }
        #expect(try secrets.values(of: id) == ["claude": "one", "openai": "two"])
        #expect(typed.over(["claude": "one", "openai": "two"], of: id) == ["claude": "three", "openai": "two"])
        change = typed.save(of: id, in: secrets)
        #expect(change == .saved)
        #expect(try secrets.values(of: id) == ["claude": "three", "openai": "two"])
        change = typed.save(of: id, in: secrets)
        #expect(change == nil)
    }

    /// Typed and taken back is as it was.
    @Test func aKeyTypedBackIsNoChange() {
        secrets.set(["claude": "one"], of: id)
        var typed = TypedKeys()
        typed.type(["claude": "on"], of: id)
        typed.type(["claude": "one"], of: id)
        let change = typed.save(of: id, in: secrets)
        #expect(change == .unchanged)
    }

    @Test func whatTheKeychainRefusesGoesAlongTheNextTime() throws {
        secrets.set(["openai": "two"], of: id)
        var typed = TypedKeys()
        typed.type(["claude": "one"], of: id)
        secrets.lock(true)
        var change = typed.save(of: id, in: secrets)
        #expect(change == .refused)
        secrets.lock(false)
        change = typed.save(of: id, in: secrets)
        #expect(change == .saved)
        #expect(try secrets.values(of: id) == ["claude": "one", "openai": "two"])
    }

    @Test func aHeadersKeyGoesWithItsName() {
        #expect(TypedKeys.changes(from: ["A": "one"], to: ["AB": "one"]) == ["A": "", "AB": "one"])
        #expect(TypedKeys.changes(from: ["A": "one", "B": "two"], to: ["A": "one"]) == ["B": ""])
        // A field that couldn't be filled from the Keychain says nothing of the key that is there.
        #expect(TypedKeys.changes(from: ["A": "", "B": ""], to: ["B": ""]).isEmpty)
    }
}

/// A summary whose plugin's keys can't be read.
@MainActor
@Suite struct SummaryKeysTests {
    /// What the plugins were sent.
    private final class Sent: Sendable {
        private let keys = Mutex<[[String: String]]>([])

        var all: [[String: String]] { keys.withLock { $0 } }
        var send: Summarizer.Send {
            { _, keys, _, _ in
                self.keys.withLock { $0.append(keys) }
                return .success("- Ship.")
            }
        }
    }

    private func recording(in library: Library) throws -> Recording.ID {
        var recording = Recording(title: "Standup", meetingID: nil, startedAt: Date(timeIntervalSince1970: 0), mode: .inPerson,
                                  language: "en", folderID: nil, attendeeIDs: [], audioDirectory: "/nowhere", hasSystemTrack: false)
        recording.status = .done
        recording.result = MeetingResult(
            segments: [Segment(start: 0, end: 1, text: "Hello.", speaker: 0, track: .mic)],
            speakers: [Speaker(index: 0, personID: nil, unknownNumber: 1, embedding: [], talkTime: 1)],
            modelID: "fake",
            embeddingModelID: "fake"
        )
        try library.save(recording)
        return recording.id
    }

    private func ready(_ kind: Plugin.Kind, in library: Library) throws -> Plugin {
        var plugin = Plugin(name: "P", kind: kind, position: 0)
        plugin.isOn = true
        plugin.testedAt = Date(timeIntervalSince1970: 50)
        try library.save(plugin)
        return plugin
    }

    private func wait(until isTrue: () -> Bool) async {
        for _ in 0..<400 where !isTrue() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Without its key the service would say that the key is wrong, after it got the meeting.
    @Test func nothingIsSentWithoutTheKeys() async throws {
        let library = Library(db: try AppDatabase.inMemory())
        let (secrets, sent) = (LockedSecrets(), Sent())
        let summarizer = Summarizer(library: library, secrets: secrets, send: sent.send)
        let id = try recording(in: library)
        let plugin = try ready(.api, in: library)
        secrets.set(["API-KEY": "one"], of: plugin.id)
        secrets.lock(true)
        summarizer.summarize(id, with: plugin, languageName: "English")
        await wait { summarizer.running[id] == nil }
        #expect(summarizer.states[id] == .failed(.keysUnreadable, plugin: plugin.id))
        #expect(sent.all.isEmpty)
        secrets.lock(false)
        summarizer.summarize(id, with: plugin, languageName: "English")
        await wait { library.recording(id)?.summary != nil }
        #expect(sent.all == [["API-KEY": "one"]])
    }

    @Test func aPluginWithoutKeysIsAskedAllTheSame() async throws {
        let library = Library(db: try AppDatabase.inMemory())
        let (secrets, sent) = (LockedSecrets(), Sent())
        let summarizer = Summarizer(library: library, secrets: secrets, send: sent.send)
        let id = try recording(in: library)
        secrets.lock(true)
        summarizer.summarize(id, with: try ready(.ollama, in: library), languageName: "English")
        await wait { library.recording(id)?.summary != nil }
        #expect(library.recording(id)?.summary?.text == "- Ship.")
        #expect(sent.all == [[:]])
    }
}
