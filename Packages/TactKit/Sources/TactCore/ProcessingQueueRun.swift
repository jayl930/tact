import Foundation
import os
import TactEngineKit

/// One transcription, from the queue to the library.
extension ProcessingQueue {
    /// How the work on a recording ended.
    enum Ending {
        /// Its new transcript is in the library, and not in its file yet.
        case transcribed
        /// It was stopped or deleted, or it failed.
        case over
        /// It hasn't begun, since the library can't be written for now: it is still next.
        case waits
    }

    /// Transcribes one recording and saves what came of it.
    func process(_ id: Recording.ID, context: Context) async -> Ending {
        guard let recording = library.recording(id) else {
            return .over
        }
        let marked = attempt {
            try library.update(id) {
                $0.status = .processing
                $0.attempts += 1
                $0.lastError = nil
            }
        }
        switch marked {
        case .done:
            break
        case .waits:
            return .waits
        case .refused(let reason):
            refused.insert(id)
            onFailure?(id, reason)
            return .over
        }
        current = Current(recordingID: id, progress: EngineProgress(stage: .loading, fraction: 0))
        defer { current = nil }

        let named = namedVoices(in: recording)
        let expected = library.expectedPeople(in: recording)
        do {
            var meeting = try await transcribe(job(for: recording, expected: expected, named: named, context: context))
            // Stopped just as the engine was done: still a stop.
            try Task.checkCancellation()
            for index in meeting.speakers.indices where named.contains(where: { $0.personID == meeting.speakers[index].personID }) {
                meeting.speakers[index].named = true
            }
            if let old = library.recording(id)?.result,
               let reason = QueuePolicy.reasonToKeep(old, over: meeting, people: Set(library.names.keys)) {
                failed(id, with: reason, final: true)
                return .over
            }
            if let reason = try await save(meeting, of: recording, expected: expected, named: named, context: context) {
                failed(id, with: EngineError.failed(reason), final: true)
                return .over
            }
            return .transcribed
        } catch is CancellationError, EngineError.cancelled {
            stopped(id)
        } catch where Task.isCancelled {
            // Stopped while the engine was failing anyway: still a stop, so it doesn't start again.
            stopped(id)
        } catch {
            failed(id, with: error)
        }
        return .over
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
            hotwords: context.usesHotwords ? hotwords(attendees: recording.attendeeIDs, words: context.words) : []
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

    /// Saves a new transcript. Making it took long, so while the library can't be written it is kept and tried again.
    /// Returns why the library doesn't take it, when another try would end the same way.
    private func save(_ meeting: MeetingResult, of recording: Recording, expected: [UUID], named: [Voiceprint],
                      context: Context) async throws -> String? {
        let id = recording.id
        // Once: the words are the same at every try, and only the voices are settled anew.
        let spelled = context.terms.apply(to: meeting)
        var told = false
        while true {
            // Each time anew: its meeting or the people can be others by then.
            let moved = matchMoved(spelled, in: id, expected: expected, named: named)
            let settled = settleVoices(moved, of: id, replacing: recording.result)
            switch attempt({ try finish(id, with: settled) }) {
            case .done:
                return nil
            case .refused(let reason):
                return reason
            case .waits:
                break
            }
            if !told {
                told = true
                onUnsaved?(id)
            }
            try await Task.sleep(for: .seconds(saveWait))
            // Stopped just as the wait was over.
            try Task.checkCancellation()
        }
    }

    /// Saves the transcript, with the language and the mode it turned out to be in.
    private func finish(_ id: Recording.ID, with result: MeetingResult) throws {
        guard let before = library.recording(id) else {
            return
        }
        let language = SpokenLanguage.settled(before.languageToHear, in: result, fallback: appLanguage)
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
        onChange?(id, before.result == nil)
    }

    /// Writes the file of a transcript that was just saved. What goes wrong with it is noted on the recording. The file
    /// it had may have been moved while it wasn't open, and looking for that takes long in large folders, so neither
    /// the transcript nor the queue waits for it.
    func writeFile(of id: Recording.ID, languageName name: (String) -> String) async {
        await library.findFiles(of: id)
        guard let recording = library.row(id) else {
            return
        }
        let languageName = name(recording.language)
        if !export(id, languageName: languageName) {
            // Transcribed again over a file that was edited outside Tact: keep theirs, give the new one its own file.
            do {
                try saveAgain(id, languageName: languageName)
            } catch {
                note(error, on: id)
            }
        }
    }

    private func stopped(_ id: Recording.ID) {
        write(id) {
            // Deleted and restored meanwhile, it is in the queue again.
            if $0.status == .processing {
                $0.markStopped(uncount: true)
            }
        }
    }

    /// `final`: another try would end the same way.
    private func failed(_ id: Recording.ID, with error: any Error, final: Bool = false) {
        logger.error("Job failed: \(error.localizedDescription, privacy: .public)")
        let now = now()
        let isLiveTextsDoing = (error as? EngineError) == .crashed && liveExplainsCrash()
        let final = final || (error as? EngineError) == .unreadableAudio
        var gaveUp = false
        write(id) {
            if isLiveTextsDoing {
                // Not this transcription's fault, so it costs no attempt. It lets live text begin again first.
                $0.status = .queued
                $0.attempts = max(0, $0.attempts - 1)
                $0.nextAttemptAt = now.addingTimeInterval(10)
            } else {
                $0 = QueuePolicy.afterFailure($0, error: error.localizedDescription, final: final, now: now)
                gaveUp = $0.status != .queued
            }
        } saved: { [weak self] in
            if gaveUp {
                self?.onFailure?(id, error.localizedDescription)
            }
        } refused: { [weak self] reason in
            self?.onFailure?(id, reason)
        }
    }
}
