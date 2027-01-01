import Foundation
import UserNotifications

/// Posts the app's notifications, also while Tact is in front, and opens the note one is about when it is clicked.
enum Notifier {
    private static let noteKey = "note"

    /// macOS hides an app's notifications while it is in front, which Tact is whenever the popover is open.
    private final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions {
            [.banner, .list]
        }

        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            let note = response.notification.request.content.userInfo[Notifier.noteKey] as? String
            if let id = note.flatMap(UUID.init(uuidString:)) {
                await Notifier.open(id)
            }
        }
    }

    @MainActor private static let delegate = Delegate()
    /// Opens a note whose notification was clicked. Set before the launch is over: the click can be what opened Tact.
    @MainActor static var onOpen: ((UUID) -> Void)?

    @MainActor private static func open(_ note: UUID) {
        onOpen?(note)
    }

    @MainActor static func requestPermission() {
        UNUserNotificationCenter.current().delegate = delegate
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// `note` is the recording to open when it is clicked.
    static func post(title: String, body: String, note: UUID? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let note {
            content.userInfo = [noteKey: note.uuidString]
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
