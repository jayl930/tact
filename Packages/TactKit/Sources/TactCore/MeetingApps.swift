import Foundation

/// The apps people meet in. Only these make Tact ask: a dictation app or a voice memo uses the microphone too.
public enum MeetingApps {
    /// Safari's microphone runs in a WebKit process that belongs to no app, and that other apps have too.
    private static let webKit = "com.apple.webkit.gpu"
    public static let safari = "com.apple.Safari"
    public static let faceTime = "com.apple.FaceTime"

    private static let known = [
        "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams",
        "Cisco-Systems.Spark", "com.cisco.webexmeetingsapp", "com.webex.meetingmanager",
        "com.tinyspeck.slackmacgap", "com.hnc.Discord", faceTime, "com.kakao.KakaoTalkMac", "net.whatsapp.WhatsApp",
        // Browsers: Google Meet and the web versions of the others.
        "com.google.Chrome", safari, "company.thebrowser.Browser", "company.thebrowser.dia", "com.ardia.browser",
        "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser", "com.naver.Whale",
    ]
    /// By lowercased ID: some apps spell theirs differently in their helpers.
    private static let byID = Dictionary(uniqueKeysWithValues: known.map { ($0.lowercased(), $0) })

    /// The meeting app behind a bundle ID that uses the microphone, or nil for any other app.
    public static func app(for bundleID: String, safariIsOpen: Bool) -> String? {
        switch bundleID.lowercased() {
        case webKit: safariIsOpen ? safari : nil
        // The system service that carries FaceTime calls.
        case "com.apple.avconferenced": faceTime
        case let id: byID[id]
        }
    }
}
