import Foundation
import os
import Testing
@testable import TactAudio

/// Recordings with made-up devices: nothing here opens a microphone. They wait endlessly where a real one gives up, so
/// a test that ends has shown that nobody waited.
@Suite(.timeLimit(.minutes(1))) struct RecordingSessionTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func makeSession(_ mic: MadeUpMic, _ system: MadeUpSystemAudio?, in directory: URL) throws -> RecordingSession {
        try RecordingSession(
            options: .init(directory: directory, capturesSystemAudio: system != nil, voiceProcessing: false),
            mic: mic,
            system: system,
            waits: .init(firstSound: endless, systemAudio: endless, firstLook: endless)
        )
    }

    /// Longer than any test may take, in seconds.
    private let endless = 3_600.0

    @Test func aRealOneGivesUpAfterSeconds() {
        let waits = RecordingSession.Waits()
        #expect(waits.firstSound == 2)
        #expect(waits.systemAudio == 5)
        #expect(waits.firstLook == SourceHealth.stall)
    }

    /// What the others say meanwhile would be lost. The mic's first sound comes only once system audio runs here.
    @Test func systemAudioStartsBeforeTheMicIsHeard() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(first: 0), MadeUpSystemAudio())
        system.onStart = { try? mic.give(0.2) }
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        #expect(session.hasHeardSomething)
        _ = await session.stop()
    }

    @Test func itStartsOnceTheMicIsHeard() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mic = MadeUpMic(first: 0)
        let micRuns = AsyncStream<Void>.makeStream()
        mic.onStart = { micRuns.continuation.finish() }
        let session = try makeSession(mic, nil, in: directory)
        let order = OSAllocatedUnfairLock<[String]>(initialState: [])
        let starting = Task {
            try await session.start()
            order.withLock { $0.append("started") }
        }
        for await _ in micRuns.stream {}
        order.withLock { $0.append("sound") }
        try mic.give(0.2)
        try await starting.value
        #expect(order.withLock { $0 } == ["sound", "started"])
        _ = await session.stop()
    }

    /// Stop was pressed while the mic is still silent.
    @Test func cancelledItDoesNotWaitForTheMic() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(first: 0), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        let starting = Task { try await session.start() }
        for await call in system.calls.stream where call == .start {
            break
        }
        starting.cancel()
        try await starting.value
        #expect(!session.hasHeardSomething)
        _ = await session.stop()
    }

    /// The recording ends where Stop was pressed, whatever becomes of macOS's capture service.
    @Test func stopDoesNotWaitForSystemAudio() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        system.getStuck()
        defer { system.recover() }
        let pressed = HostClock.now
        let summary = await session.stop()
        let returned = HostClock.now
        // The mic's one chunk of 0.1 s may reach past the end.
        #expect(summary.duration > pressed - session.startedAtHostSeconds - 0.001)
        #expect(summary.duration < returned - session.startedAtHostSeconds + 0.101)
        #expect(abs(summary.micSeconds - 0.1) < 0.001)
        #expect(summary.systemSeconds == 0)
        var calls: [MadeUpSystemAudio.Call] = []
        for await call in system.calls.stream.prefix(3) {
            calls.append(call)
        }
        // Every start ends the stream before it first.
        #expect(calls == [.stop, .start, .stop])
    }

    /// A display was unplugged, say.
    @Test func systemAudioThatEndsIsStartedAgainAtOnce() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        system.onStop?(false)
        // Not left to the watchdog's next look.
        #expect(restarts(of: session) >= 1)
        var calls: [MadeUpSystemAudio.Call] = []
        for await call in system.calls.stream.prefix(4) {
            calls.append(call)
        }
        #expect(calls == [.stop, .start, .stop, .start])
        _ = await session.stop()
    }

    /// The display isn't back yet, say. The watchdog's own first look would never come here.
    @Test func systemAudioThatEndsRightAwayIsTriedAgain() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        system.onStop?(false)
        await waitForStarts(3, of: system)
        _ = await session.stop()
    }

    @Test func systemAudioThatEndsBeforeTheMicIsHeardIsTriedAgain() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(first: 0), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        let starting = Task { try await session.start() }
        await waitForStarts(1, of: system)
        system.onStop?(false)
        #expect(restarts(of: session) == 1)
        try mic.give(0.2)
        try await starting.value
        // One more may have been started by the end itself, so the third is the watchdog's.
        await waitForStarts(2, of: system)
        _ = await session.stop()
    }

    @Test func systemAudioThatTheUserStoppedStaysStopped() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        let events = OSAllocatedUnfairLock<[RecordingSession.Event]>(initialState: [])
        session.onEvent = { event in events.withLock { $0.append(event) } }
        try await session.start()
        system.onStop?(true)
        // Another end, as macOS may tell it, changes nothing.
        system.onStop?(false)
        #expect(restarts(of: session) == 0)
        #expect(events.withLock { $0 } == [.sourceLost(.systemAudio, nothingLeft: false)])
        _ = await session.stop()
    }

    @Test func systemAudioThatEndsAfterStopIsLeftAlone() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        _ = await session.stop()
        system.onStop?(false)
        #expect(restarts(of: session) == 0)
    }

    /// They are saved as they come, so that a crash doesn't lose them.
    @Test func pausesAreKnownOnceTheyAreOver() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = try makeSession(MadeUpMic(), nil, in: directory)
        try await session.start()
        session.pause()
        #expect(session.pauses.isEmpty)
        session.resume()
        #expect(session.pauses.count == 1)
        let summary = await session.stop()
        #expect(summary.pauses.map { $0.at } == session.pauses.map { $0.at })
    }

    /// Until it was started as many times more.
    private func waitForStarts(_ count: Int, of system: MadeUpSystemAudio) async {
        var left = count
        for await call in system.calls.stream where call == .start {
            left -= 1
            if left == 0 {
                return
            }
        }
    }

    /// Of system audio, after everything that the watchdog was told so far.
    private func restarts(of session: RecordingSession) -> Int {
        session.watchdogQueue.sync { session.health[.systemAudio]?.restarts ?? 0 }
    }
}
