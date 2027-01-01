import AVFoundation
import CoreAudio
import IOKit

/// A microphone connected to this Mac.
public struct Microphone: Identifiable, Hashable, Sendable {
    /// Core Audio's UID, the same each time the device is plugged in.
    public let id: String
    public let name: String

    private init(_ device: AVCaptureDevice) {
        id = device.uniqueID
        name = device.localizedName
    }

    public static var connected: [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            // Core Audio's own combination of the default devices, which macOS lists while one is in use.
            .devices.filter { !$0.uniqueID.hasPrefix("CADefaultDeviceAggregate") }.map(Microphone.init)
    }

    /// The one chosen in System Settings › Sound.
    public static var systemDefault: Microphone? {
        AVCaptureDevice.default(for: .audio).map(Microphone.init)
    }

    /// Nil when the device isn't connected.
    static func deviceID(for uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &uid) { uid in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), uid, &size, &device
            )
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }
}

// MARK: Voice typing

extension Microphone {
    /// The built-in microphone, when the Mac's own choice is a Bluetooth one: opening that turns the
    /// earphones' music to call quality and takes a second, too much for a sentence. Nil leaves it at the
    /// Mac's choice, also when there is no built-in one or the lid is closed over it.
    static func insteadOfBluetooth() -> String? {
        let bluetooth = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE]
        guard let chosen = MicCapture.defaultInputDevice(), let kind = transport(of: chosen), bluetooth.contains(kind),
              !isLidClosed else {
            return nil
        }
        return devices.first { transport(of: $0) == kAudioDeviceTransportTypeBuiltIn && hasInput($0) }.flatMap(uid)
    }

    private static var devices: [AudioDeviceID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let stride = MemoryLayout<AudioDeviceID>.stride
        var list = [AudioDeviceID](repeating: 0, count: Int(size) / stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else {
            return []
        }
        return Array(list.prefix(Int(size) / stride))
    }

    private static func transport(of device: AudioDeviceID) -> UInt32? {
        var address = property(kAudioDevicePropertyTransportType)
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &type) == noErr ? type : nil
    }

    private static func hasInput(_ device: AudioDeviceID) -> Bool {
        var address = property(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func uid(of device: AudioDeviceID) -> String? {
        var address = property(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0)
        }
        return status == noErr ? value?.takeRetainedValue() as String? : nil
    }

    private static func property(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// A MacBook turns its microphone off with the lid. False on a Mac without one.
    private static var isLidClosed: Bool {
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard power != 0 else {
            return false
        }
        defer { IOObjectRelease(power) }
        let state = IORegistryEntryCreateCFProperty(power, "AppleClamshellState" as CFString, nil, 0)
        return state?.takeRetainedValue() as? Bool ?? false
    }
}
