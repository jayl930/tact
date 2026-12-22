import AppKit
import TactCore

/// How to use everything in Tact, on the website, in the app's language.
@MainActor
enum Guide {
    static func open() {
        let page = AppLanguage.current.pick("guide", "guide/ko")
        if let url = URL(string: "https://get-tact.vercel.app/" + page) {
            NSWorkspace.shared.open(url)
        }
    }
}
