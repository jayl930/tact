import AppKit
import TactCore

/// Keeps the menu bar in the app's language. macOS names its own menus and items (Edit, Window, Undo,
/// Minimize…) once, at launch, in the language Tact started in; Tact's own items follow `tr` at once.
/// So after a switch in Settings, this renames the system's ones from a table, and again whenever
/// SwiftUI rebuilds a menu or one opens.
@MainActor
final class MenuLanguage {
    static let shared = MenuLanguage()

    private var language = AppLanguage.english
    private var watching = false
    private var pending = false
    private var renaming = false
    private var others: [NSMenu] = []

    func apply(_ language: AppLanguage) {
        self.language = language
        watch()
        rename(NSApp?.mainMenu)
    }

    private func watch() {
        guard !watching else {
            return
        }
        watching = true
        let center = NotificationCenter.default
        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                nonisolated(unsafe) let menu = note.object as? NSMenu
                MainActor.assumeIsolated { self?.renameSoon(menu) }
            }
        }
        // A menu about to show, also a text field's own (Cut, Copy, Paste), is renamed before it draws.
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated { self?.rename(menu) }
        }
    }

    /// Once for a burst of changes, after SwiftUI is done with the menu. A menu outside the menu bar,
    /// like a text field's, gets items added while it opens (AutoFill, Services): it is renamed too.
    private func renameSoon(_ menu: NSMenu?) {
        guard !renaming else {
            return
        }
        if let menu, !others.contains(where: { $0 === menu }) {
            others.append(menu)
        }
        guard !pending else {
            return
        }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            pending = false
            let menus = others
            others = []
            rename(NSApp.mainMenu)
            for menu in menus where !menu.isInMainMenu {
                rename(menu)
            }
        }
    }

    private func rename(_ menu: NSMenu?) {
        guard let menu else {
            return
        }
        renaming = true
        defer { renaming = false }
        walk(menu)
        if menu === NSApp.mainMenu {
            placeFullScreen(in: menu)
        }
    }

    /// Enter Full Screen, last in the View menu, once. The window names it Enter or Exit as it goes, in
    /// the launch language, and the rename follows.
    private func placeFullScreen(in main: NSMenu) {
        let action = #selector(NSWindow.toggleFullScreen(_:))
        let viewTitle = language == .korean ? "보기" : "View"
        guard let view = main.items.first(where: { $0.submenu?.title == viewTitle })?.submenu else {
            return
        }
        var items: [NSMenuItem] = []
        collect(action, in: main, into: &items)
        let item = items.first { $0.menu === view } ?? items.first ?? {
            let title = language == .korean ? "전체 화면 시작" : "Enter Full Screen"
            let made = NSMenuItem(title: title, action: action, keyEquivalent: "f")
            made.keyEquivalentModifierMask = [.control, .command]
            return made
        }()
        for other in items where other !== item {
            other.menu?.removeItem(other)
        }
        guard item.menu !== view else {
            return
        }
        item.menu?.removeItem(item)
        if let last = view.items.last, !last.isSeparatorItem {
            view.addItem(.separator())
        }
        view.addItem(item)
    }

    private func collect(_ action: Selector, in menu: NSMenu, into items: inout [NSMenuItem]) {
        for item in menu.items {
            if item.action == action {
                items.append(item)
            }
            if let submenu = item.submenu {
                collect(action, in: submenu, into: &items)
            }
        }
    }

    private func walk(_ menu: NSMenu) {
        if let title = translated(menu.title) {
            menu.title = title
        }
        for item in menu.items {
            if let title = translated(item.title) {
                item.title = title
            }
            if let submenu = item.submenu {
                walk(submenu)
            }
        }
    }

    private func translated(_ title: String) -> String? {
        if let title = undoTitle(title) {
            return title
        }
        let other = language == .korean
            ? Self.korean[title] ?? Self.patterns.lazy.compactMap { $0.korean(title) }.first
            : Self.english[title] ?? Self.patterns.lazy.compactMap { $0.english(title) }.first
        return other == title ? nil : other
    }

    /// "Undo Delete Transcript": macOS adds the first word in the language Tact started in, and the rest
    /// is in the one it had when it was done.
    private func undoTitle(_ title: String) -> String? {
        for pattern in Self.undoPatterns {
            guard let name = pattern.name(in: title) else {
                continue
            }
            return language == .korean
                ? pattern.korean(naming: Self.korean[name] ?? name)
                : pattern.english(naming: Self.english[name] ?? name)
        }
        return nil
    }

    /// Items named after something: a device, or the words picked in a text field.
    private struct Pattern {
        let englishBefore: String
        let englishAfter: String
        let koreanBefore: String
        let koreanAfter: String

        func korean(_ title: String) -> String? {
            Self.middle(of: title, englishBefore, englishAfter).map(korean(naming:))
        }

        func english(_ title: String) -> String? {
            Self.middle(of: title, koreanBefore, koreanAfter).map(english(naming:))
        }

        /// What the item is named after, in either language.
        func name(in title: String) -> String? {
            Self.middle(of: title, englishBefore, englishAfter) ?? Self.middle(of: title, koreanBefore, koreanAfter)
        }

        func korean(naming name: String) -> String { koreanBefore + name + koreanAfter }
        func english(naming name: String) -> String { englishBefore + name + englishAfter }

        private static func middle(of title: String, _ before: String, _ after: String) -> String? {
            guard title.count > before.count + after.count, title.hasPrefix(before), title.hasSuffix(after) else {
                return nil
            }
            return String(title.dropFirst(before.count).dropLast(after.count))
        }
    }

    private static let undoPatterns = [
        Pattern(englishBefore: "Undo ", englishAfter: "", koreanBefore: "", koreanAfter: " 실행 취소"),
        Pattern(englishBefore: "Redo ", englishAfter: "", koreanBefore: "", koreanAfter: " 실행 복귀"),
    ]

    private static let patterns = [
        Pattern(englishBefore: "Move to ", englishAfter: "", koreanBefore: "", koreanAfter: "(으)로 이동"),
        Pattern(englishBefore: "Look Up “", englishAfter: "”", koreanBefore: "찾아보기: ‘", koreanAfter: "’"),
        Pattern(englishBefore: "Translate “", englishAfter: "”", koreanBefore: "‘", koreanAfter: "’ 번역"),
        Pattern(englishBefore: "Search With ", englishAfter: "", koreanBefore: "", koreanAfter: "(으)로 검색"),
    ]

    /// English to Korean, as macOS names them. Where macOS has two Korean names for one item, the
    /// first is shown and both read back as English.
    private static let pairs: [(String, String)] = [
        ("About Tact", "Tact에 관하여"), ("Services", "서비스"), ("Services Settings…", "서비스 설정…"),
        ("Hide Tact", "Tact 가리기"), ("Hide Others", "기타 가리기"), ("Show All", "모두 보기"),
        ("Quit Tact", "Tact 종료"), ("Quit and Keep Windows", "종료 및 윈도우 유지"),
        ("File", "파일"), ("Close", "닫기"), ("Close All", "모두 닫기"),
        ("Edit", "편집"), ("Undo", "실행 취소"), ("Redo", "실행 복귀"), ("Typing", "입력"), ("Cut", "오려두기"),
        ("Copy", "복사하기"), ("Copy", "복사"), ("Paste", "붙여넣기"),
        ("Paste and Match Style", "붙여넣고 스타일 일치"), ("Delete", "삭제"), ("Select All", "전체 선택"),
        ("Find", "찾기"), ("Find…", "찾기…"), ("Find and Replace…", "찾기 및 대치…"), ("Find Next", "다음 찾기"),
        ("Find Previous", "이전 찾기"), ("Use Selection for Find", "선택 부분으로 찾기"),
        ("Jump to Selection", "선택 부분으로 이동"), ("Spelling and Grammar", "맞춤법 및 문법"),
        ("Show Spelling and Grammar", "맞춤법 및 문법 보기"), ("Check Document Now", "지금 문서 검사"),
        ("Check Spelling While Typing", "입력하는 동안 맞춤법 검사"),
        ("Check Grammar With Spelling", "맞춤법 및 문법 검사"),
        ("Correct Spelling Automatically", "맞춤법 자동 수정"), ("Substitutions", "대체"),
        ("Show Substitutions", "대체 보기"), ("Smart Copy/Paste", "스마트 복사하기/붙여넣기"),
        ("Smart Quotes", "스마트 인용 부호"), ("Smart Dashes", "스마트 대시"), ("Smart Links", "스마트 링크"),
        ("Data Detectors", "데이터 탐색기"), ("Text Replacement", "텍스트 대치"), ("Transformations", "변형"),
        ("Make Upper Case", "대문자로 만들기"), ("Make Lower Case", "소문자로 만들기"),
        ("Capitalize", "대문자로 시작"), ("Speech", "말하기"), ("Start Speaking", "말하기 시작"),
        ("Stop Speaking", "말하기 중단"), ("Writing Tools", "글쓰기 도구"),
        ("Show Writing Tools", "글쓰기 도구 표시"), ("AutoFill", "자동 완성"), ("Contact…", "연락처…"),
        ("Passwords…", "암호…"), ("Credit Card…", "신용카드…"), ("Start Dictation…", "받아쓰기 시작…"),
        ("Emoji & Symbols", "이모지 및 기호"), ("Share…", "공유…"),
        ("View", "보기"), ("Enter Full Screen", "전체 화면 시작"), ("Exit Full Screen", "전체 화면 종료"),
        ("Window", "윈도우"), ("Minimize", "최소화"), ("Minimize All", "모두 최소화"), ("Zoom", "확대/축소"),
        ("Zoom All", "모두 확대/축소"), ("Fill", "채우기"), ("Center", "중앙 정렬"),
        ("Bring All to Front", "모두 앞으로 가져오기"), ("Arrange in Front", "차례대로 정렬"),
        ("Remove Window from Set", "세트에서 윈도우 제거"), ("Move & Resize", "이동 및 크기 조절"),
        ("Halves", "이분면"), ("Left", "왼쪽"), ("Right", "오른쪽"), ("Top", "상단"), ("Bottom", "하단"),
        ("Quarters", "사분면"), ("Top Left", "왼쪽 상단"), ("Top Right", "오른쪽 상단"),
        ("Bottom Left", "왼쪽 하단"), ("Bottom Right", "오른쪽 하단"), ("Arrange", "정렬"),
        ("Left & Right", "왼쪽과 오른쪽"), ("Left & Quarters", "왼쪽 및 사분면"),
        ("Right & Left", "오른쪽 및 왼쪽"), ("Right & Quarters", "오른쪽 및 사분면"),
        ("Top & Bottom", "상단 및 하단"), ("Top & Quarters", "상단 및 사분면"), ("Bottom & Top", "아래와 위"),
        ("Bottom & Quarters", "하단 및 사분면"), ("Return to Previous Size", "이전 크기로 돌아가기"),
        ("Full Screen Tile", "전체 화면 타일"), ("Left of Screen", "화면 왼쪽"), ("Right of Screen", "화면 오른쪽"),
        ("Help", "도움말"), ("Tact Help", "Tact 도움말"),
    ] + Deletions.Kind.allCases.map(\.names)

    private static let korean: [String: String] = pairs.reduce(into: [:]) { table, pair in
        if table[pair.0] == nil {
            table[pair.0] = pair.1
        }
    }

    private static let english: [String: String] = pairs.reduce(into: [:]) { table, pair in
        table[pair.1] = pair.0
    }
}

private extension NSMenu {
    var isInMainMenu: Bool {
        var menu: NSMenu? = self
        while let current = menu {
            if current === NSApp.mainMenu {
                return true
            }
            menu = current.supermenu
        }
        return false
    }
}
