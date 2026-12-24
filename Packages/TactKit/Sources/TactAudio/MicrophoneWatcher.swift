import CoreAudio
import Darwin
import Foundation
import os

/// Tells which other apps are using a microphone, from Core Audio's own list of processes. It opens no
/// device, hears nothing and needs no permission.
///
/// Measured on macOS 27.2: a listener on `IsRunningInput` itself is accepted but never called. The one on
/// the process's input devices is, within about 50 ms, and `IsRunningInput` is already right by then.
public final class MicrophoneWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Kryptic.Tact.micwatch", qos: .utility)
    private let logger = Logger(subsystem: "Kryptic.Tact", category: "MicWatch")
    private var onChange: (@Sendable (Set<String>) -> Void)?
    private var listListener: AudioObjectPropertyListenerBlock?
    private var listeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    /// The processes using a microphone now, with the bundle ID of the app each belongs to.
    private var users: [AudioObjectID: String] = [:]
    /// What was last called back with; nil before the first time.
    private var reported: Set<String>?

    public init() {}

    /// Calls back, on a queue of its own, with the bundle IDs of the apps using a microphone: once right
    /// away, then whenever they change.
    public func start(onChange: @escaping @Sendable (Set<String>) -> Void) {
        queue.async { [self] in
            guard listListener == nil else {
                return
            }
            self.onChange = onChange
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readProcesses() }
            var address = Self.processList
            let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
            guard status == noErr else {
                logger.error("Can't watch the microphone's users: \(status)")
                self.onChange = nil
                return
            }
            listListener = listener
            readProcesses()
        }
    }

    /// Nothing is watched, and nothing is called back, once this returns.
    public func stop() {
        queue.sync {
            if let listListener {
                var address = Self.processList
                AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listListener)
            }
            for process in Array(listeners.keys) {
                forget(process)
            }
            listListener = nil
            onChange = nil
            reported = nil
        }
    }

    private func readProcesses() {
        // One that was already on its way when `stop` was called.
        guard onChange != nil, let processes = Self.processes() else {
            return
        }
        for process in Set(listeners.keys).subtracting(processes) {
            forget(process)
        }
        for process in processes where listeners[process] == nil {
            // Tact's own recording is not a meeting app.
            guard Self.number(kAudioProcessPropertyPID, of: process) != getpid() else {
                continue
            }
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                self?.read(process)
                self?.report()
            }
            var address = Self.inputDevices
            guard AudioObjectAddPropertyListenerBlock(process, &address, queue, listener) == noErr else {
                continue
            }
            listeners[process] = listener
            read(process)
        }
        report()
    }

    private func read(_ process: AudioObjectID) {
        guard listeners[process] != nil, let running = Self.number(kAudioProcessPropertyIsRunningInput, of: process), running != 0 else {
            users[process] = nil
            return
        }
        if users[process] == nil {
            users[process] = Self.owner(of: process)
        }
    }

    private func forget(_ process: AudioObjectID) {
        if let listener = listeners.removeValue(forKey: process) {
            var address = Self.inputDevices
            // Fails for a process that is gone, which took its listener with it.
            AudioObjectRemovePropertyListenerBlock(process, &address, queue, listener)
        }
        users[process] = nil
    }

    private func report() {
        let apps = Set(users.values)
        guard apps != reported else {
            return
        }
        reported = apps
        onChange?(apps)
    }

    // MARK: Core Audio

    private static let processList = property(kAudioHardwarePropertyProcessObjectList)
    private static let inputDevices = property(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeInput)

    private static func property(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func processes() -> [AudioObjectID]? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = processList
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else {
            return nil
        }
        let stride = MemoryLayout<AudioObjectID>.stride
        var list = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        guard !list.isEmpty else {
            return []
        }
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else {
            return nil
        }
        return Array(list.prefix(Int(size) / stride))
    }

    /// A process ID, or a yes or no: both are 32 bits.
    private static func number(_ selector: AudioObjectPropertySelector, of process: AudioObjectID) -> Int32? {
        var address = property(selector)
        var value: Int32 = 0
        var size = UInt32(MemoryLayout<Int32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    /// The app a process belongs to. Browsers and Slack use the microphone in a helper inside their app, so
    /// the outermost app it sits in counts; one that sits in none, like a system service, goes by its own ID.
    private static func owner(of process: AudioObjectID) -> String? {
        if let pid = number(kAudioProcessPropertyPID, of: process), let path = path(of: pid),
           let app = outermostApp(in: path), let id = Bundle(path: app)?.bundleIdentifier {
            return id
        }
        return bundleID(of: process)
    }

    static func outermostApp(in path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    private static func path(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(bytes: buffer.prefix(Int(length)), encoding: .utf8) : nil
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        var address = property(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(process, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let id = value?.takeRetainedValue() as String?, !id.isEmpty else {
            return nil
        }
        return id
    }
}
