import Foundation
import os
import TactEngineKit

/// Who the voices of a transcript are, after it moved to a meeting with other people.
public enum SpeakerRematch {
    /// Speakers the user named keep their person. The others are matched again against the voices of
    /// `expected` (everyone, when empty), track by track as transcribing does: the same person can be
    /// heard in the room and through the speakers. One that matches nobody is an unknown speaker again.
    public static func rematch(_ result: MeetingResult, voiceprints: [Voiceprint], expected: [UUID],
                               threshold: Float = VoiceMatching.defaultThreshold) -> MeetingResult {
        var result = result
        for position in result.speakers.indices where result.speakers[position].named != true && result.speakers[position].joined != nil {
            result.speakers[position].joined = nil
            result.speakers[position].personID = nil
        }
        let kept = Set(result.speakers.filter { $0.named == true }.compactMap(\.personID))
        let eligible = voiceprints.filter { print in
            print.embeddingModelID == result.embeddingModelID && !kept.contains(print.personID)
                && (expected.isEmpty || expected.contains(print.personID))
        }
        var track: [Int: TrackKind] = [:]
        for segment in result.segments where track[segment.speaker] == nil {
            track[segment.speaker] = segment.track
        }
        // One of several voices of a person the user named: naming the others said nothing against it.
        func stays(_ speaker: Speaker) -> Bool {
            speaker.personID.map { kept.contains($0) && (expected.isEmpty || expected.contains($0)) } ?? false
        }
        let open = result.speakers.filter { $0.named != true && !stays($0) }
        var found: [Int: UUID] = [:]
        for speakers in Dictionary(grouping: open, by: { track[$0.index] }).values {
            let voices = Dictionary(uniqueKeysWithValues: speakers.map { ($0.index, $0.embedding) })
            found.merge(VoiceMatching.match(speakers: voices, voiceprints: eligible, threshold: threshold)) { first, _ in first }
        }
        for position in result.speakers.indices where result.speakers[position].named != true && !stays(result.speakers[position]) {
            result.speakers[position].personID = found[result.speakers[position].index]
        }
        return result
    }
}

extension ProcessingQueue {
    /// Moves a recording to another meeting, or to none. The title follows only when it was the old
    /// meeting's name. The attendees become the new meeting's, with everyone the user named in the
    /// transcript; voices nobody named are matched to them again, without transcribing again. The
    /// recording goes to the meeting's folder, if it has one, and its file with it, named the meeting's way,
    /// unless the file was edited, renamed or moved outside Tact or the folder is away. Date, audio and text stay.
    /// Picking the old meeting again puts all of it back. Not while it is being recorded.
    public func changeMeeting(_ id: Recording.ID, to meetingID: Meeting.ID?, languageName: String) throws {
        guard let recording = library.recording(id), recording.meetingID != meetingID, recording.status != .recording else {
            return
        }
        let meeting = meetingID.flatMap { id in library.meetings.first { $0.id == id } }
        guard meetingID == nil || meeting != nil else {
            return
        }
        let old = recording.meetingID.flatMap { id in library.meetings.first { $0.id == id } }
        var moved = recording
        moved.meetingID = meeting?.id
        if old.map({ recording.title == $0.name }) ?? AppLanguage.isUntitledMeeting(recording.title) {
            moved.title = meeting?.name ?? appLanguage.untitledMeeting(recording.startedAt)
        }
        let named = recording.result?.speakers.filter { $0.named == true }.compactMap(\.personID) ?? []
        moved.attendeeIDs = (meeting?.attendeeIDs ?? []).filter { library.person($0) != nil }
        for person in named where !moved.attendeeIDs.contains(person) {
            moved.attendeeIDs.append(person)
        }
        moved.others = meeting?.others
        // A file stays when the new meeting keeps its transcripts in Tact: nobody asked for it to go.
        if let meeting, library.folder(meeting.folderID) != nil || recording.exportPath == nil {
            moved.folderID = library.folder(meeting.folderID)?.id
        }
        if let result = recording.result {
            let rematched = SpeakerRematch.rematch(result, voiceprints: library.voiceprints, expected: library.expectedPeople(in: moved))
            moved.result = join(rematched, in: moved)
        }
        try library.update(id) {
            $0.meetingID = moved.meetingID
            $0.title = moved.title
            $0.attendeeIDs = moved.attendeeIDs
            $0.others = moved.others
            $0.folderID = moved.folderID
            $0.result = moved.result
        }
        defer {
            onChange?(id, false)
            onMeetingChange?(id, languageName)
        }
        moveFile(of: id, languageName: languageName)
        export(id, languageName: languageName)
    }

    /// Transcribed while it moved to another meeting: the voices are matched to the people there.
    func matchMoved(_ result: MeetingResult, in id: Recording.ID, expected: [UUID], named: [Voiceprint]) -> MeetingResult {
        guard let recording = library.recording(id) else {
            return result
        }
        let now = library.expectedPeople(in: recording)
        guard now != expected else {
            return result
        }
        return SpeakerRematch.rematch(result, voiceprints: library.voiceprints + named,
                                      expected: now.isEmpty ? [] : now + named.map(\.personID))
    }

    /// A new transcript's voices: what the user said about them before, then which are one person's.
    func settleVoices(_ result: MeetingResult, of id: Recording.ID, replacing old: MeetingResult?) -> MeetingResult {
        guard let recording = library.recording(id) else {
            return result
        }
        let carried = VoiceMemory.carry(old, into: result, people: Set(library.names.keys))
        return VoiceJoining.number(join(carried, in: recording))
    }

    /// Puts voices together that are one person's, as far as who was there tells it.
    func join(_ result: MeetingResult, in recording: Recording) -> MeetingResult {
        let expected = library.expectedPeople(in: recording)
        let others = library.others(in: recording)
        var result = result
        if library.isSurelyOnline(recording), let me = library.me, expected.count == 2, expected.contains(me),
           let other = expected.first(where: { $0 != me }) {
            result = others == 0 ? VoiceJoining.joinCall(result, me: me, other: other)
                : VoiceJoining.joinOpenCall(result, me: me, other: others == nil ? other : nil)
        }
        return VoiceJoining.join(result, expected: expected, others: others ?? 0, voiceprints: library.voiceprints)
    }

    /// The file Tact wrote goes to its new meeting's folder, or stays where it is when that has none, under
    /// the name the meeting gives it.
    private func moveFile(of id: Recording.ID, languageName: String) {
        guard let recording = library.recording(id), let path = recording.exportPath,
              TranscriptExporter.owns(path, hash: recording.exportHash) else {
            return
        }
        let old = URL(fileURLWithPath: path)
        let meeting = library.meetings.first { $0.id == recording.meetingID }
        let folder = library.folder(meeting?.folderID)?.url ?? old.deletingLastPathComponent()
        // A drive that is away: the file stays where it is, and is still Tact's.
        guard FileManager.default.fileExists(atPath: folder.path) else {
            return
        }
        do {
            try FileNaming.move(old, named: fileName(for: recording, languageName: languageName), to: folder,
                                taken: files(besides: id)) { file in
                try library.update(id) {
                    $0.exportPath = file.path
                    $0.exportBookmark = FileFinder.bookmark(for: file.path)
                }
            }
        } catch {
            Logger(subsystem: "Kryptic.Tact", category: "Queue")
                .error("Could not move a transcript file: \(error.localizedDescription, privacy: .private)")
        }
    }
}
