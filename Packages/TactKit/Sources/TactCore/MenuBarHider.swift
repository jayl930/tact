import Foundation

/// The Mac's "Automatically hide and show the menu bar" setting. Calls block; keep them off the main thread.
public protocol MenuBarSetting: Sendable {
    func autohides() throws -> Bool
    func setAutohides(_ on: Bool) throws
}

/// Where `MenuBarHider` keeps its note that it hid the menu bar: the app's settings. A protocol, so
/// that tests can keep the note in memory. A settings suite of their own is a file in the home
/// folder's Library/Preferences, which macOS writes after the test has ended, so a test cannot take
/// it away again.
public protocol MenuBarNoteStore: AnyObject {
    func bool(forKey key: String) -> Bool
    func set(_ value: Bool, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: MenuBarNoteStore {}

/// Hides the menu bar for Presentation Mode and puts the user's own setting back.
/// It notes the change before making it, so a crash can be undone at the next launch.
/// Someone who already hides the menu bar sees no change, and `restore` leaves them alone.
public final class MenuBarHider: @unchecked Sendable {
    private static let key = "presentationModeHidMenuBar"
    private let setting: any MenuBarSetting
    private let notes: any MenuBarNoteStore

    public init(setting: any MenuBarSetting, notes: any MenuBarNoteStore = UserDefaults.standard) {
        self.setting = setting
        self.notes = notes
    }

    /// Tact hid the menu bar and hasn't put it back yet.
    public var isHiding: Bool { notes.bool(forKey: Self.key) }

    public func hide() throws {
        guard try !setting.autohides() else {
            return
        }
        notes.set(true, forKey: Self.key)
        try setting.setAutohides(true)
    }

    /// The note stays if the setting can't be changed back, so the next restore tries again.
    public func restore() throws {
        guard isHiding else {
            return
        }
        try setting.setAutohides(false)
        notes.removeObject(forKey: Self.key)
    }
}

/// Changes the setting through System Events, the scripting interface macOS offers for it.
/// macOS asks the user once whether Tact may control System Events.
public struct SystemMenuBarSetting: MenuBarSetting {
    public struct Failure: LocalizedError {
        let message: String
        public var errorDescription: String? { message }
    }

    public init() {}

    public func autohides() throws -> Bool {
        try run("get autohide menu bar of dock preferences") == "true"
    }

    public func setAutohides(_ on: Bool) throws {
        _ = try run("set autohide menu bar of dock preferences to \(on)")
    }

    private func run(_ command: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "tell application \"System Events\" to \(command)"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure(message: Self.text(errors))
        }
        return Self.text(output)
    }

    private static func text(_ pipe: Pipe) -> String {
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (String(bytes: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
