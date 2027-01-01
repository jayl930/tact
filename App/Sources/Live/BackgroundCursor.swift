import AppKit

/// Lets the live text's window show its resize cursor while another app is in front.
///
/// macOS shows only the cursor of the app in front, and that window never brings Tact there. The window
/// server has a switch for this that isn't in the public headers, so its functions are looked up by name: on
/// a macOS without them nothing happens, and the arrow stays.
///
/// A build for the Mac App Store must leave this out: the store takes no calls outside the public headers.
@MainActor
enum BackgroundCursor {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32

    private static let functions = findFunctions()
    /// What was asked for last.
    private static var isOn = false

    /// Lets Tact set the cursor while another app is in front, or stops that.
    static func allow(_ isAllowed: Bool) {
        guard isAllowed != isOn, let functions else {
            return
        }
        isOn = isAllowed
        let connection = functions.connection()
        // A refusal changes nothing: the arrow stays, as without the switch.
        _ = functions.set(connection, connection, "SetsCursorInBackground" as CFString, NSNumber(value: isAllowed))
    }

    private static func findFunctions() -> (connection: MainConnection, set: SetProperty)? {
        guard let connection = symbol(["CGSMainConnectionID", "SLSMainConnectionID"]),
              let set = symbol(["CGSSetConnectionProperty", "SLSSetConnectionProperty"]) else {
            return nil
        }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(set, to: SetProperty.self))
    }

    /// The first of these names that is there, in anything the app has loaded.
    private static func symbol(_ names: [String]) -> UnsafeMutableRawPointer? {
        // RTLD_DEFAULT, which Swift doesn't import.
        let everywhere = UnsafeMutableRawPointer(bitPattern: -2)
        for name in names {
            if let found = dlsym(everywhere, name) {
                return found
            }
        }
        return nil
    }
}
