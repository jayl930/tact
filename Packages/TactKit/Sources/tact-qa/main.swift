// QA harness: puts audio files into a Tact library as queued recordings, waits for the queue,
// and dumps the results as JSON for scripts/qa/score.py. It never touches a library it isn't
// pointed at: every command takes the home folder the QA copy of Tact runs with.
//
//   tact-qa seed <home> <manifest.json>   queue the files in the manifest
//   tact-qa wait <home> [timeout seconds] block until nothing is queued or transcribing
//   tact-qa dump <home> <out.json>        write every recording, its transcript and its speakers
//
// Manifest: {"folder": "/abs/out", "items": [{"file": "/abs/a.wav", "title": "a",
//            "language": "ko", "attendees": ["김민수"], "mode": "inPerson", "status": "queued"}]}
import AVFoundation
import Foundation
import GRDB
import TactCore
import TactEngineKit

struct Manifest: Decodable {
    struct Item: Decodable {
        var file: String
        var title: String
        var language: String?
        var attendees: [String]?
        var mode: MeetingMode?
        /// "recording" leaves it as if Tact crashed mid-recording; default "queued".
        var status: Recording.Status?
        /// Dates the recording this many days back, for the Keep recordings checks.
        var daysAgo: Double?
    }

    var folder: String
    var items: [Item]
}

struct Dump: Encodable {
    struct Line: Encodable {
        var start: Double
        var end: Double
        var speaker: String
        var text: String
    }

    struct Item: Encodable {
        var id: UUID
        var title: String
        var status: String
        var duration: Double
        var attempts: Int
        var lastError: String?
        var modelUsed: String?
        var exportPath: String?
        var audioDeleted: Bool
        var speakers: [String]
        var lines: [Line]
    }

    var people: [String]
    var recordings: [Item]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func support(_ home: String) -> URL {
    URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Tact", isDirectory: true)
}

func openDatabase(_ home: String) throws -> any DatabaseWriter {
    let folder = support(home)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try AppDatabase.open(at: folder.appendingPathComponent("Library.sqlite"))
}

@MainActor
func seed(home: String, manifestPath: String) throws {
    let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: manifestPath)))
    let library = Library(db: try openDatabase(home))
    try library.seedIfEmpty()
    try FileManager.default.createDirectory(atPath: manifest.folder, withIntermediateDirectories: true)
    let folder: Folder
    if let existing = library.folders.first(where: { $0.path == manifest.folder }) {
        folder = existing
    } else {
        let name = URL(fileURLWithPath: manifest.folder).lastPathComponent
        folder = Folder(name: name, path: manifest.folder, position: library.folders.count)
        try library.save(folder)
    }
    for (offset, item) in manifest.items.enumerated() {
        var attendees: [UUID] = []
        for name in item.attendees ?? [] {
            if let person = library.people.first(where: { $0.name == name }) {
                attendees.append(person.id)
            } else {
                let person = Person(name: name, colorIndex: library.people.count % 8)
                try library.save(person)
                attendees.append(person.id)
            }
        }
        let source = URL(fileURLWithPath: item.file)
        let id = UUID()
        let directory = support(home).appendingPathComponent("Meeting Audio/\(id.uuidString)", isDirectory: true)
        let target = directory.appendingPathComponent("mic.\(source.pathExtension.isEmpty ? "m4a" : source.pathExtension)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: target)
        var recording = Recording(
            id: id,
            title: item.title,
            meetingID: nil,
            // One second apart, so the queue (oldest first) follows the manifest order.
            startedAt: Date().addingTimeInterval(Double(offset - manifest.items.count) - (item.daysAgo ?? 0) * 86_400),
            mode: (item.mode ?? .auto).settled(systemSeconds: nil),
            language: item.language ?? "ko",
            folderID: folder.id,
            attendeeIDs: attendees,
            audioDirectory: directory.path,
            micFileName: target.lastPathComponent,
            hasSystemTrack: false
        )
        recording.status = item.status ?? .queued
        if recording.status != .recording {
            recording.duration = AVAudioFile.duration(of: target)
        }
        try library.save(recording)
    }
    print("queued \(manifest.items.count)")
}

func wait(home: String, timeout: Double) throws {
    let db = try openDatabase(home)
    let start = Date()
    var last = ""
    while true {
        let recordings = try db.read { try Recording.fetchAll($0) }
        let pending = recordings.filter { $0.status == .queued || $0.status == .processing }
        let line = "\(recordings.count - pending.count)/\(recordings.count) settled"
        if line != last {
            print(line, Int(Date().timeIntervalSince(start)), "s")
            last = line
        }
        if pending.isEmpty {
            return
        }
        if Date().timeIntervalSince(start) > timeout {
            fail("timed out with \(pending.count) pending")
        }
        Thread.sleep(forTimeInterval: 2)
    }
}

func dump(home: String, out: String) throws {
    let db = try openDatabase(home)
    let (people, recordings) = try db.read { db in
        try (Person.fetchAll(db), Recording.fetchAll(db).compactMap { try Recording.whole($0.id, in: db) })
    }
    let names = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0.name) })
    let items = recordings.sorted { $0.startedAt < $1.startedAt }.map { recording in
        let result = recording.result
        let labels = Dictionary(uniqueKeysWithValues: (result?.speakers ?? []).map { speaker in
            (speaker.index, result.map { TranscriptRenderer.label(for: speaker, in: $0, names: names) } ?? "")
        })
        return Dump.Item(
            id: recording.id,
            title: recording.title,
            status: recording.status.rawValue,
            duration: recording.duration,
            attempts: recording.attempts,
            lastError: recording.lastError,
            modelUsed: recording.modelUsed,
            exportPath: recording.exportPath,
            audioDeleted: recording.audioDeleted,
            speakers: (result?.speakers ?? []).map { labels[$0.index] ?? "" },
            lines: (result?.segments ?? []).map {
                Dump.Line(start: $0.start, end: $0.end, speaker: labels[$0.speaker] ?? "Speaker", text: $0.text)
            }
        )
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(Dump(people: people.map(\.name), recordings: items)).write(to: URL(fileURLWithPath: out))
    print("wrote \(items.count) recordings to \(out)")
}

let args = CommandLine.arguments
guard args.count >= 3 else {
    fail("usage: tact-qa seed|wait|dump <home> …")
}
do {
    switch args[1] {
    case "seed" where args.count == 4:
        try MainActor.assumeIsolated { try seed(home: args[2], manifestPath: args[3]) }
    case "wait":
        try wait(home: args[2], timeout: args.count > 3 ? Double(args[3]) ?? 3_600 : 3_600)
    case "dump" where args.count == 4:
        try dump(home: args[2], out: args[3])
    default:
        fail("usage: tact-qa seed|wait|dump <home> …")
    }
} catch {
    fail("\(error)")
}
