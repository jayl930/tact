import Foundation
import os
import Testing
@testable import TactAudio

/// Recordings with made-up devices: nothing here opens a microphone.
@Suite struct RecordingSessionTests {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func makeSession(_ mic: MadeUpMic, _ system: MadeUpSystemAudio?, in directory: URL) throws -> RecordingSession {
        try RecordingSession(
            options: .init(directory: directory, capturesSystemAudio: system != nil, voiceProcessing: false),
            mic: mic,
            system: system
        )
    }

    /// What the others say meanwhile would be lost. The mic's first sound comes only once system audio runs here.
    @Test func systemAudioStartsBeforeTheMicIsHeard() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(first: 0), MadeUpSystemAudio())
        system.onStart = { try? mic.give(0.2) }
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        #expect(HostClock.now - session.startedAtHostSeconds < 2)
        #expect(session.hasHeardSomething)
        _ = await session.stop()
    }

    @Test func itStartsOnceTheMicIsHeard() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let mic = MadeUpMic(first: 0)
        mic.onStart = { [weak mic] in
            Task {
                try? await Task.sleep(for: .milliseconds(100))
                try? mic?.give(0.2)
            }
        }
        let session = try makeSession(mic, nil, in: directory)
        try await session.start()
        #expect(session.hasHeardSomething)
        #expect(HostClock.now - session.startedAtHostSeconds < 2)
        _ = await session.stop()
    }

    /// Stop was pressed while the mic is still silent.
    @Test(.timeLimit(.minutes(1))) func cancelledItDoesNotWaitForTheMic() async throws {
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
        #expect(HostClock.now - session.startedAtHostSeconds < 2)
        #expect(!session.hasHeardSomething)
        _ = await session.stop()
    }

    /// The recording ends where Stop was pressed, whatever becomes of macOS's capture service.
    @Test(.timeLimit(.minutes(1))) func stopDoesNotWaitForSystemAudio() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        system.getStuck()
        defer { system.recover() }
        let pressed = HostClock.now
        let summary = await session.stop()
        #expect(HostClock.now - pressed < 2)
        #expect(abs(summary.duration - (pressed - session.startedAtHostSeconds)) < 2)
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
    @Test(.timeLimit(.minutes(1))) func systemAudioThatEndsIsStartedAgainAtOnce() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (mic, system) = (MadeUpMic(), MadeUpSystemAudio())
        let session = try makeSession(mic, system, in: directory)
        try await session.start()
        let ended = HostClock.now
        system.onStop?(false)
        var calls: [MadeUpSystemAudio.Call] = []
        for await call in system.calls.stream.prefix(4) {
            calls.append(call)
        }
        #expect(calls == [.stop, .start, .stop, .start])
        #expect(HostClock.now - ended < 3)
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

    /// Of system audio, after everything that the watchdog was told so far.
    private func restarts(of session: RecordingSession) -> Int {
        session.watchdogQueue.sync { session.health[.systemAudio]?.restarts ?? 0 }
    }
}
