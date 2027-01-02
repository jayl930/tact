import AppKit

/// Keeps the live text's window still while the person switches desktops.
///
/// A window that is on every desktop still slides with them. macOS's own Picture in Picture stays, as its
/// window is in a space of its own that is shown over the desktops. Those functions aren't in the public
/// headers, so they are looked up by name: on a macOS without them nothing happens, and the window slides.
///
/// A build for the Mac App Store must leave this out, as `BackgroundCursor`.
@MainActor
final class StillSpace {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int, CFDictionary?) -> UInt64
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias AddWindows = @convention(c) (Int32, CFArray, CFArray) -> Void

    private struct Functions {
        let connection: MainConnection
        let create: Create
        let show: Show
        let add: AddWindows
    }

    private static let functions = findFunctions()

    /// 0 until the first `hold`, then kept: a window shown again after its space was taken away stays on the
    /// desktops. macOS removes it when the app quits.
    private var space: UInt64 = 0

    /// Puts a window that is on the screen into the space, which is made the first time.
    func hold(_ window: NSWindow) {
        guard let functions = Self.functions, window.windowNumber > 0 else {
            return
        }
        let connection = functions.connection()
        if space == 0 {
            space = functions.create(connection, 1, nil)
            guard space != 0 else {
                return
            }
            functions.show(connection, [NSNumber(value: space)] as CFArray)
        }
        functions.add(connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }

    private static func findFunctions() -> Functions? {
        guard let connection = BackgroundCursor.symbol(["CGSMainConnectionID", "SLSMainConnectionID"]),
              let create = BackgroundCursor.symbol(["CGSSpaceCreate", "SLSSpaceCreate"]),
              let show = BackgroundCursor.symbol(["CGSShowSpaces", "SLSShowSpaces"]),
              let add = BackgroundCursor.symbol(["CGSAddWindowsToSpaces", "SLSAddWindowsToSpaces"]) else {
            return nil
        }
        return Functions(
            connection: unsafeBitCast(connection, to: MainConnection.self),
            create: unsafeBitCast(create, to: Create.self),
            show: unsafeBitCast(show, to: Show.self),
            add: unsafeBitCast(add, to: AddWindows.self)
        )
    }
}
