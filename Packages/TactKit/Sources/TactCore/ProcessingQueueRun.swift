import Foundation
import GRDB
import os
import TactEngineKit

/// One transcription, from the queue to the library.
extension ProcessingQueue {
    /// False when the library couldn't be written (a full disk, say): the same recording is still next
    /// then, or `recoverLeftovers` has to see to it, so the queue has to wait a little.
    func process(_ id: Recording.ID, context: Context) async -> Bool {
        unsavedStops.remove(id)
        guard let recording = library.recording(id) else {
            return true
        }
        do {
            try library.update(id) {
                $0.status = .processing
                $0.attempts += 1
                $0.lastError = nil
            }
        } catch {
            logger.error("Could not mark processing: \(error.localizedDescription, privacy: .public)")
            return false
        }
        current = Current(recordingID: id, progress: EngineProgress(stage: .loading, fraction: 0))
        defer { current = nil }

        let named = namedVoices(in: recording)
        let expected = library.expectedPeople(in: recording)
        do {
            var meeting = try await transcribe(job(for: recording, expected: expected, named: named, context: context))
            for index in meeting.speakers.indices where named.contains(where: { $0.personID == meeting.speakers[index].personID }) {
                meeting.speakers[index].named = true
            }
            // Its file may have been moved while it wasn't open.
            await library.findFiles(of: id)
            if let old = library.recording(id)?.result,
               let reason = QueuePolicy.reasonToKeep(old, over: meeting, people: Set(library.names.keys)) {
                return failed(id, with: reason, final: true)
            }
            try await save(meeting, of: recording, expected: expected, named: named, context: context)
            return true
        } catch is CancellationError, EngineError.cancelled {
            return stopped(id)
        } catch where Task.isCancelled {
            // Stopped while the engine was failing anyway: still a stop, so it doesn't start again.
            return stopped(id)
        } catch {
            return failed(id, with: error)
        }
    }

    /// Sees to recordings that are marked as being transcribed while nobody works on them: how their transcription
    /// ended couldn't be saved. One the person stopped stays stopped, any other goes back to the queue, as after a
    /// launch. False while the library still can't be written. Only for when there is no worker.
    func recoverLeftovers() -> Bool {
        for recording in library.recordings where recording.status == .processing {
            do {
                try library.update(recording.id) {
                    if unsavedStops.contains(recording.id) {
                        Self.markStopped(&$0, uncount: true)
                    } else if let recovered = QueuePolicy.recoverAfterLaunch($0) {
                        $0 = recovered
                    }
                }
                unsavedStops.remove(recording.id)
            } catch {
                logger.error("Could not recover a recording: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        return true
    }

    private func job(for recording: Recording, expected: [UUID], named: [Voiceprint], context: Context) -> EngineJob {
        .transcribeMeeting(MeetingJob(
            tracks: library.boundedTracks(of: recording),
            language: recording.languageToHear,
            fallbackLanguage: recording.languageToHear == SpokenLanguage.auto ? appLanguage.rawValue : nil,
            modelID: context.modelID,
            modelDirectory: context.modelDirectory,
            encoderDirectory: context.encoderDirectory,
            voiceprints: library.voiceprints + named,
            expectedPeople: expected.isEmpty ? [] : expected + named.map(\.personID),
            hotwords: context.usesHotwords ? hotwords(attendees: recording.attendeeIDs, words: context.words) : [],
            sharesEngine: context.isLiveOn
        ))
    }

    /// Keeps the Mac awake for as long as the engine works.
    private func transcribe(_ job: EngineJob) async throws -> MeetingResult {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Transcribing a meeting")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let result = try await engine.run(job) { [weak self] progress in
            Task { @MainActor in
                self?.current?.progress = progress
            }
        }
        guard case .meeting(let meeting) = result else {
            throw EngineError.failed("Unexpected engine result.")
        }
        return meeting
    }

    /// The voices the user named in the transcript being replaced, so transcribing again keeps the names.
    private func namedVoices(in recording: Recording) -> [Voiceprint] {
        guard let result = recording.result else {
            return []
        }
        return result.speakers.compactMap { speaker in
            guard speaker.named == true, let person = speaker.personID, library.person(person) != nil else {
                return nil
            }
            return Voiceprint(personID: person, embedding: speaker.embedding, embeddingModelID: result.embeddingModelID)
        }
    }

    /// Saves a new transcript. Making it took long, so while the library can't be written it is kept and
    /// tried again. Any other error would come again, and ends it.
    private func save(_ meeting: MeetingResult, of recording: Recording, expected: [UUID], named: [Voiceprint],
                      context: Context) async throws {
        let id = recording.id
        var told = false
        while true {
            // Each time anew: its meeting or the people can be others by then.
            let moved = matchMoved(meeting, in: id, expected: expected, named: named)
            let settled = settleVoices(moved, of: id, replacing: recording.result)
            do {
                return try finish(id, with: context.terms.apply(to: settled), languageName: context.languageName)
            } catch let error as DatabaseError {
                logger.error("Could not save a transcript: \(error.localizedDescription, privacy: .public)")
            }
            if !told {
                told = true
                onUnsaved?(id)
            }
            try await Task.sleep(for: .seconds(saveWait))
        }
    }

    /// Saves the transcript, with the language and the mode it turned out to be in, then its file. Throws only
    /// while nothing is saved yet: what goes wrong with the file is noted on the recording.
    private func finish(_ id: Recording.ID, with result: MeetingResult, languageName name: (String) -> String) throws {
        guard let before = library.recording(id) else {
            return
        }
        let language = SpokenLanguage.settled(before.languageToHear, in: result, fallback: appLanguage)
        let languageName = name(language)
        try library.update(id) {
            $0.result = result
            $0.language = language
            $0.detectsLanguage = before.languageToHear == SpokenLanguage.auto
            $0.mode = before.settledMode(in: result)
            $0.modelUsed = result.modelID
            $0.status = .done
            $0.attempts = 0
            $0.nextAttemptAt = nil
            $0.lastError = nil
        }
        defer { onChange?(id, before.result == nil) }
        if !export(id, languageName: languageName) {
            // Transcribed again over a file that was edited outside Tact: keep theirs, give the new one its own file.
            do {
                try saveAgain(id, languageName: languageName)
            } catch {
                note(error, on: id)
            }
        }
    }

    /// False while the library can't be written: `recoverLeftovers` does it once it can.
    private func stopped(_ id: Recording.ID) -> Bool {
        do {
            try library.update(id) {
                // Deleted and restored meanwhile, it is in the queue again.
                if $0.status == .processing {
                    Self.markStopped(&$0, uncount: true)
                }
            }
            return true
        } catch {
            logger.error("Could not save a stop: \(error.localizedDescription, privacy: .public)")
            unsavedStops.insert(id)
            return false
        }
    }

    /// `final`: another try would end the same way. False while the library can't be written: then it is
    /// transcribed once more when it can.
    private func failed(_ id: Recording.ID, with error: any Error, final: Bool = false) -> Bool {
        logger.error("Job failed: \(error.localizedDescription, privacy: .public)")
        let now = now()
        let isLiveTextsDoing = (error as? EngineError) == .crashed && liveExplainsCrash()
        let final = final || (error as? EngineError) == .unreadableAudio
        var gaveUp = false
        do {
            try library.update(id) {
                if isLiveTextsDoing {
                    // Not this transcription's fault, so it costs no attempt. It lets live text begin again first.
                    $0.status = .queued
                    $0.attempts = max(0, $0.attempts - 1)
                    $0.nextAttemptAt = now.addingTimeInterval(10)
                } else {
                    $0 = QueuePolicy.afterFailure($0, error: error.localizedDescription, final: final, now: now)
                    gaveUp = $0.status != .queued
                }
            }
        } catch {
            logger.error("Could not save a failure: \(error.localizedDescription, privacy: .public)")
            return false
        }
        if gaveUp {
            onFailure?(id, error.localizedDescription)
        }
        return true
    }
}
