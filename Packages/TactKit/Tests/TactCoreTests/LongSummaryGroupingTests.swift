import Testing
@testable import TactCore

private func heading(_ id: String, _ title: String, notes: Int = 1) -> LongSummary.Heading {
    LongSummary.Heading(id: id, title: title, notes: (1...notes).map { "\(title) 메모 \($0)이다. [00:00:0\($0 % 10)]" })
}

@Suite struct LongSummaryGroupingTests {
    private let headings = [heading("C1-1", "장소"), heading("C1-2", "일정"), heading("C2-1", "장소 비용"), heading("C2-2", "손님")]

    private func grouped(_ outline: String) -> [String] {
        LongSummary.grouped(headings, by: outline).map { "\($0.title): " + $0.headings.map(\.id).joined(separator: " ") }
    }

    @Test func groupsByTheOutlineInTheOrderTheyCameUp() {
        #expect(grouped("목차:\n1. 행사 일정: C1-2, C2-2\n2) **장소와 비용**: C2-1, C1-1")
            == ["장소와 비용: C1-1 C2-1", "행사 일정: C1-2 C2-2"])
    }

    @Test func usesEachIdOnceAndKeepsTheForgottenOnes() {
        #expect(grouped("1. 장소 이야기: C1-1, C2-1, C9-9\n2. 일정 이야기: C1-2, C1-1")
            == ["장소 이야기: C1-1 C2-1", "일정 이야기: C1-2", "손님: C2-2"])
    }

    @Test func aPlaceholderTitleIsTheFirstHeadings() {
        #expect(grouped("1. 주제 제목: C1-1, C2-1\n2. Title: C1-2\n3. C2-2") == ["장소: C1-1 C2-1", "일정: C1-2", "손님: C2-2"])
    }

    @Test func readsIdsOnTheLinesUnderATitle() {
        #expect(grouped("1. **장소**\n   - C1-1, C2-1\n2. **나머지**\n   - C1-2\n   - C2-2") == ["장소: C1-1 C2-1", "나머지: C1-2 C2-2"])
    }

    @Test func aTitleCanContainWhatLooksLikeAnId() {
        #expect(grouped("1. SOC2-2026 감사: C1-1\n2. EPIC2-1 배포: C1-2\n3. 비용: C2-1C2-2")
            == ["SOC2-2026 감사: C1-1", "EPIC2-1 배포: C1-2", "비용: C2-1 C2-2"])
    }

    @Test func anOutlineItCantReadLeavesEveryHeadingItsSection() {
        for outline in ["", "C1-1과 C2-1은 같은 안건이다."] {
            #expect(grouped(outline) == ["장소: C1-1", "일정: C1-2", "장소 비용: C2-1", "손님: C2-2"])
        }
    }

    @Test func splitsNotesIntoGroups() {
        let notes = (1...8).map { "메모 \($0)" }
        let groups = LongSummary.split(notes, by: "1. **비용**: 5~7, 99 (4개)\n2. 장소: 1, 2, 5")
        #expect(groups == [
            .init(title: "장소", notes: ["메모 1", "메모 2", "메모 3", "메모 4", "메모 8"]),
            .init(title: "비용", notes: ["메모 5", "메모 6", "메모 7"]),
        ])
    }

    @Test func aRemarkAfterASplitsNotesCountsAsNone() {
        let notes = (1...4).map { "메모 \($0)" }
        #expect(LongSummary.split(notes, by: "1. 비용 (1차): 1, 4 (메모: 2)\n2. 장소: 2, 3 (notes: 2)") == [
            .init(title: "비용 (1차)", notes: ["메모 1", "메모 4"]),
            .init(title: "장소", notes: ["메모 2", "메모 3"]),
        ])
    }

    @Test func aSplitItCantReadIsOneGroup() {
        let notes = ["하나", "둘"]
        #expect(LongSummary.split(notes, by: "1. 전부: 1, 2") == [.init(title: nil, notes: notes)])
        #expect(LongSummary.split(notes, by: "모르겠다") == [.init(title: nil, notes: notes)])
    }

    @Test func aGroupStaysWholeWhenItFitsAlone() {
        let groups = [("a", 3), ("b", 3), ("c", 7)].map { (name: String, count: Int) in
            LongSummary.NoteGroup(title: name, notes: (1...count).map { "\(name)\($0)" })
        }
        let parts = LongSummary.parts(of: groups) { $0.reduce(0) { $0 + $1.notes.count } <= 5 }
        #expect(parts.map { $0.map(\.title) } == [["a"], ["b"], ["c"], ["c"]])
        #expect(parts.map { $0.reduce(0) { $0 + $1.notes.count } } == [3, 3, 5, 2])
        #expect(LongSummary.parts(of: groups) { _ in true } == [groups])
        // A note that fits nowhere still gets its ask.
        #expect(LongSummary.parts(of: groups) { _ in false }.count == 13)
    }
}
