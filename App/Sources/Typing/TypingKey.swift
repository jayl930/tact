import CoreGraphics
import TactCore

/// The key that is held to type by voice: one that does nothing on its own, and that is easy to hold while
/// talking.
enum TypingKey: String, CaseIterable, Sendable {
    case rightOption, rightCommand, function

    /// The virtual key code of its events.
    var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .rightCommand: 54
        case .function: 63
        }
    }

    @MainActor var title: String {
        switch self {
        case .rightOption: tr("Right ⌥", "오른쪽 ⌥")
        case .rightCommand: tr("Right ⌘", "오른쪽 ⌘")
        case .function: "fn"
        }
    }

    /// The bit of an event's flags that is set while it is down. For ⌥ and ⌘ the one of the right key alone
    /// (`NX_DEVICERALTKEYMASK`, `NX_DEVICERCMDKEYMASK`): the common one is set by the left key too.
    var flag: UInt64 {
        switch self {
        case .rightOption: 0x40
        case .rightCommand: 0x10
        case .function: CGEventFlags.maskSecondaryFn.rawValue
        }
    }

    /// The bits of every other modifier, among them the left one of its kind. Caps Lock is none: it can be
    /// on all day.
    var otherFlags: UInt64 {
        let common: CGEventFlags = [.maskShift, .maskControl]
        return switch self {
        case .rightOption: common.union([.maskCommand, .maskSecondaryFn]).rawValue | 0x20
        case .rightCommand: common.union([.maskAlternate, .maskSecondaryFn]).rawValue | 0x08
        case .function: common.union([.maskAlternate, .maskCommand]).rawValue
        }
    }

    /// What its watch has to know. fn is kept from macOS, which would open the emoji panel or change the input
    /// source for it. The others are only listened to.
    var watched: KeyWatch.Key {
        KeyWatch.Key(code: keyCode, flag: flag, otherFlags: otherFlags, isKept: self == .function)
    }
}
