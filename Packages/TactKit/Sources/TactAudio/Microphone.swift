import AVFoundation
import CoreAudio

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
            .devices.map(Microphone.init)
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
