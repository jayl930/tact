import DesignSystem
import SwiftUI

/// The press of buttons, icons and rows, and the hover of a row. The first two stages play by
/// themselves, so both can be watched slowly without holding the pointer down.
struct PressDemo: View {
    @State private var down = false
    @State private var lit = false
    @State private var tinted = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Stage(title: tr("A press, played for you", "누름, 대신 눌러 보기"), part: "pressed(_:scale:) · Motion.press") {
                HStack(spacing: Space.medium) {
                    PlayButton { play($down) }
                    Face(title: tr("Record", "녹음"))
                        .pressed(down)
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .frame(width: Metrics.control, height: Metrics.control)
                        .background(Palette.control, in: Circle())
                        .pressed(down, scale: 0.95)
                }
            }
            Stage(title: tr("A hover, played for you", "호버, 대신 올려 보기"), part: "Motion.hovering") {
                HStack(spacing: Space.medium) {
                    PlayButton { play($lit) }
                    Text(tr("Design review", "디자인 리뷰"))
                        .textRole(.body)
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 10)
                        .frame(width: Metrics.list, height: Metrics.row, alignment: .leading)
                        .background(lit ? Palette.rowHover : .clear, in: RoundedRectangle(cornerRadius: Radius.row))
                        .animation(Motion.hovering(lit), value: lit)
                }
            }
            Stage(title: tr("A word under the pointer, played for you", "포인터 아래의 단어, 대신 올려 보기"),
                  part: "hoverTint(_:rest:over:) · SlidingText") {
                HStack(spacing: Space.medium) {
                    PlayButton { play($tinted) }
                    // Only its colour changes: the word stays where it is. The popover's own word.
                    SlidingText("Manual", alignment: .center)
                        .frame(width: 110)
                        .textRole(.secondary)
                        .hoverTint(tinted, rest: Palette.secondary, over: Palette.text)
                }
            }
            Stage(title: tr("Button", "버튼"), part: ".pressable") {
                Button {} label: { Face(title: tr("Record", "녹음")) }
                    .buttonStyle(.pressable)
            }
            Stage(title: tr("Icon", "아이콘"), part: ".pressableIcon") {
                PlayButton(label: tr("Settings", "설정"), symbol: "gearshape") {}
            }
            Stage(title: tr("Whole row", "행 전체"), part: ".pressableRow") {
                Button {} label: {
                    Text(tr("Weekly sync", "주간 회의"))
                        .textRole(.body)
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, Space.medium)
                        .frame(width: Metrics.list, height: Metrics.twoLineRow, alignment: .leading)
                        .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.card))
                }
                .buttonStyle(.pressableRow)
            }
            Stage(title: tr("List row", "목록 행"), part: "RowPressStyle · tracksHover(_:)") {
                GalleryRow(title: tr("Design review", "디자인 리뷰"), selected: false, color: Palette.tile) {}
                    .frame(width: Metrics.list)
            }
        }
    }

    /// Holds a state on for a quarter of a second of motion, as a short click or a passing pointer does.
    private func play(_ state: Binding<Bool>) {
        state.wrappedValue = true
        Task {
            try? await Task.sleep(for: .milliseconds(Int(250 / Motion.Playback.speed)))
            state.wrappedValue = false
        }
    }
}

/// A list whose highlight slides to the row picked.
struct HighlightDemo: View {
    @State private var picked = 0
    @Namespace private var space
    private let names = [
        tr("Weekly sync", "주간 회의"), tr("Design review", "디자인 리뷰"), tr("Budget check", "예산 점검"),
        tr("Hiring", "채용"), tr("Roadmap", "로드맵"), tr("Launch plan", "출시 계획"),
        tr("Support handoff", "지원 인수인계"), tr("Retro", "회고"),
    ]

    var body: some View {
        Stage(title: tr("Pick a row, near or far", "가까운 행과 먼 행을 골라 보세요"),
              part: "Highlight · SelectionBackground · Motion.selection") {
            VStack(alignment: .leading, spacing: 2) {
                Highlight(picked) { lit in
                    ForEach(names.indices, id: \.self) { index in
                        GalleryRow(title: names[index], selected: index == lit, color: Palette.tile) { picked = index }
                    }
                }
            }
            .selectionHost(space)
            .padding(8)
            .frame(width: Metrics.list)
            // On the window's own background, as the app's lists are: the picked row's shade is made for it.
            .background(Palette.background, in: RoundedRectangle(cornerRadius: Radius.card))
        }
    }
}

/// The segmented control's thumb.
struct SegmentedDemo: View {
    @State private var choice = 0
    private let titles = [tr("Transcript", "대화"), tr("Summary", "요약"), tr("People", "사람"), tr("Groups", "그룹")]

    var body: some View {
        Stage(title: tr("Pick a choice", "항목을 골라 보세요"), part: "Segmented · Motion.segment") {
            Segmented(selection: $choice, options: Array(titles.indices)) { titles[$0] }
        }
    }
}

/// A menu opening and closing under its button.
struct MenuDemo: View {
    @State private var open = false

    var body: some View {
        Stage(title: tr("Open and close", "열고 닫기"), part: "Motion.menu · Motion.menuIn · Motion.menuOut") {
            VStack(alignment: .leading, spacing: 6) {
                Button { open.toggle() } label: { Face(title: tr("Sort", "정렬")) }
                    .buttonStyle(.pressable)
                ZStack(alignment: .topLeading) {
                    if open {
                        menu.transition(Motion.menu(anchor: .top))
                    }
                }
                .frame(width: 180, height: 112, alignment: .topLeading)
                .animation(Motion.menuIn, value: open)
            }
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach([tr("Newest first", "최신순"), tr("Oldest first", "오래된순"), tr("By name", "이름순")], id: \.self) { title in
                Text(title)
                    .textRole(.body)
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
        }
        .padding(4)
        .background(Palette.menu, in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline) }
        // The shadow of the app's menus.
        .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
    }
}

/// Things that come in place of something else or beside it: a button, a page, a filter chip, a list
/// under a field.
struct AppearingDemo: View {
    @State private var round = 0
    @State private var page = 0
    @State private var chips = 1
    @State private var panel = false
    @State private var dropped = false
    private let pages = [tr("Transcripts", "회의록"), tr("Meetings", "회의"), tr("People", "사람")]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Stage(title: tr("Fades in when it appears", "나타날 때 서서히"), part: "fadesIn() · Motion.swap") {
                HStack(spacing: Space.medium) {
                    PlayButton { round += 1 }
                    Face(title: tr("Save", "저장"))
                        .fadesIn()
                        .id(round)
                }
            }
            Stage(title: tr("Another page: the old one is gone at once", "다른 페이지: 이전 것은 바로 사라져요"),
                  part: "Motion.arrival · Motion.page") {
                HStack(spacing: Space.medium) {
                    PlayButton { page += 1 }
                    ZStack {
                        Text(pages[page % pages.count])
                            .textRole(.title)
                            .foregroundStyle(Palette.text)
                            .id(page)
                            .transition(Motion.arrival)
                    }
                    .animation(Motion.page, value: page)
                }
            }
            panelStage
            chipsStage
            dropdownStage
        }
    }

    private var panelStage: some View {
        Stage(title: tr("A panel over the page: in and out", "페이지 위의 패널: 나타나고 사라져요"),
              part: "Motion.dissolve · Motion.menuIn") {
            HStack(spacing: Space.medium) {
                PlayButton(label: panel ? tr("Close", "닫기") : tr("Open", "열기"), symbol: panel ? "xmark" : "plus") { panel.toggle() }
                ZStack {
                    if panel {
                        Face(title: tr("New favorite", "새 즐겨찾기"))
                            .transition(Motion.dissolve)
                    }
                }
                .frame(height: Metrics.control)
                .animation(Motion.menuIn, value: panel)
            }
        }
    }

    /// As on Transcripts: the first chip comes with its line, which opens above the count; the next
    /// ones join the line; the last one takes the line with it at once.
    private var chipsStage: some View {
        Stage(title: tr("Filter chips: the first opens the line, the rest join it", "필터 칩: 첫 칩은 줄을 열고, 다음 칩은 그 줄에 들어와요"),
              part: "Motion.revealIn · Motion.chipArrival") {
            VStack(alignment: .leading, spacing: Space.small) {
                HStack(spacing: Space.small) {
                    PlayButton(label: tr("Add a chip", "칩 추가"), symbol: "plus") { chips = min(chips + 1, 5) }
                    PlayButton(label: tr("Remove a chip", "칩 빼기"), symbol: "minus") { chips = max(chips - 1, 0) }
                }
                if chips > 0 {
                    HStack(spacing: 5) {
                        ForEach(0..<chips, id: \.self) { index in
                            Text(tr("Person \(index + 1)", "사람 \(index + 1)"))
                                .textRole(.small)
                                .foregroundStyle(Palette.text)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Palette.control, in: Capsule())
                                .transition(Motion.chipArrival)
                        }
                    }
                    .transition(Motion.revealIn)
                }
                Text(tr("12 transcripts", "회의록 12개"))
                    .textRole(.small)
                    .foregroundStyle(Palette.secondary)
            }
            .animation(Motion.expand, value: chips == 0)
        }
    }

    /// As the search suggestions: over the rows of the list, with the app's shadow, which is why it
    /// opens at full strength and goes at once.
    private var dropdownStage: some View {
        Stage(title: tr("A list under a field: the rows never show through", "입력란 아래 목록: 뒤의 행이 비쳐 보이지 않아요"),
              part: "Motion.dropdown · Motion.menuIn") {
            VStack(alignment: .leading, spacing: 6) {
                PlayButton(label: dropped ? tr("Close", "닫기") : tr("Open", "열기"), symbol: dropped ? "chevron.up" : "chevron.down") {
                    dropped.toggle()
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(pages + [tr("Folders", "폴더")], id: \.self) { title in
                        Text(title)
                            .textRole(.body)
                            .foregroundStyle(Palette.text)
                            .frame(height: Metrics.row)
                    }
                }
                .frame(width: 260, alignment: .leading)
                .overlay(alignment: .topLeading) {
                    if dropped {
                        Text(tr("Search suggestions", "검색 추천"))
                            .textRole(.body)
                            .foregroundStyle(Palette.text)
                            .padding(Space.medium)
                            .frame(width: 220, height: 72, alignment: .topLeading)
                            .background(Palette.menu, in: RoundedRectangle(cornerRadius: Radius.card))
                            .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.hairline) }
                            .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
                            .transition(Motion.dropdown)
                    }
                }
                .animation(Motion.menuIn, value: dropped)
            }
        }
    }
}

/// A view that slides in over the page, and the page coming back.
struct PageSlideDemo: View {
    @State private var pushed = false
    /// False for the first drawing, which does not slide.
    @State private var shown = false

    var body: some View {
        Stage(title: tr("Go in and come back", "들어갔다 돌아오기"), part: "PageArrival · Motion.push") {
            VStack(alignment: .leading, spacing: Space.medium) {
                PlayButton(label: pushed ? tr("Back", "돌아가기") : tr("Go in", "들어가기"), symbol: pushed ? "chevron.left" : "chevron.right") {
                    pushed.toggle()
                }
                // As on the People page: the page left goes at once, only the arriving one slides.
                ZStack {
                    if pushed {
                        pane(tr("Teach voices", "목소리 학습"))
                            .modifier(PageArrival(from: .trailing, slides: shown))
                    } else {
                        pane(tr("People", "사람"))
                            .modifier(PageArrival(from: .leading, slides: shown))
                    }
                }
                .clipped()
                .transaction(value: pushed) { $0.animation = nil }
                .onAppear { shown = true }
            }
        }
    }

    private func pane(_ title: String) -> some View {
        Text(title)
            .textRole(.title)
            .foregroundStyle(Palette.text)
            .padding(Space.standard)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

/// The popover's tile: its value slides and its dots step, and the meeting's name slides the other way too.
struct TilesDemo: View {
    @State private var position = 0
    @State private var direction = 1
    private let values = [tr("In person", "대면"), tr("Online", "온라인"), tr("Hybrid", "하이브리드")]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Stage(title: tr("Next value", "다음 값"), part: "SlidingText · PositionDots · Motion.cycle") {
                HStack(spacing: Space.medium) {
                    PlayButton(label: tr("Previous", "이전"), symbol: "chevron.left") { step(-1) }
                    PlayButton(label: tr("Next", "다음"), symbol: "chevron.right") { step(1) }
                    VStack(spacing: 4) {
                        SlidingText(values[position], alignment: .center, direction: direction)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.text)
                        PositionDots(position: position, count: values.count, direction: direction)
                            .padding(.top, 2)
                    }
                    .padding(8)
                    .frame(width: 92)
                    .background(Palette.tile, in: RoundedRectangle(cornerRadius: Radius.card))
                }
            }
            Stage(title: tr("Another meeting", "다른 회의"), part: "MeetingSlideMotion · Motion.cycle") {
                ZStack(alignment: .leading) {
                    Text(values[position])
                        .textRole(.section)
                        .foregroundStyle(Palette.text)
                        .frame(width: 200, alignment: .leading)
                        .id(position)
                        .modifier(MeetingSlideMotion(direction: direction))
                }
            }
        }
    }

    /// The way is set first and drawn once, so a value that leaves goes the new way, as in the popover.
    private func step(_ way: Int) {
        direction = way
        Task {
            withAnimation(Motion.cycle) {
                position = (position + way + values.count) % values.count
            }
        }
    }
}

/// A symbol turning into another, and a number rolling to the next.
struct SymbolsDemo: View {
    @State private var playing = false
    @State private var percent = 12

    var body: some View {
        VStack(alignment: .leading, spacing: Space.large) {
            Stage(title: tr("Play and pause", "재생과 일시정지"), part: "symbolSwap") {
                Button { playing.toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Palette.text)
                        .symbolSwap(playing)
                        .frame(width: 44, height: 44)
                        .background(Palette.control, in: Circle())
                }
                .buttonStyle(.pressableIcon)
                .accessibilityLabel(playing ? tr("Pause", "일시정지") : tr("Play", "재생"))
            }
            Stage(title: tr("A number moving on", "올라가는 숫자"), part: "numberRoll") {
                HStack(spacing: Space.medium) {
                    PlayButton { percent = percent >= 96 ? 3 : percent + 17 }
                    Text("\(percent)%")
                        .textRole(.title)
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                        .numberRoll(percent)
                }
            }
        }
    }
}

/// The spinner that only shows once work has taken a while.
struct SpinnerDemo: View {
    @State private var round = 0

    var body: some View {
        Stage(title: tr("Shows after 0.3 s of work", "0.3초 넘게 걸리면 보여요"), part: "Spinner · Motion.spinnerDelay") {
            HStack(spacing: Space.medium) {
                PlayButton { round += 1 }
                Spinner().id(round)
            }
        }
    }
}
