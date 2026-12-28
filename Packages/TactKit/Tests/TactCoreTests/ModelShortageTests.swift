import Testing
@testable import TactCore

@Suite struct ModelShortageTests {
    @Test func theNeedRoundsUpAndTheFreeSpaceDown() {
        let shortage = ModelShortage(needed: 3_962_745_677, free: 1_690_000_000)
        #expect(shortage.neededText == "4.0 GB")
        #expect(shortage.freeText == "1.6 GB")
    }

    @Test func wholeTenthsStayAsTheyAre() {
        let shortage = ModelShortage(needed: 2_300_000_000, free: 500_000_000)
        #expect(shortage.neededText == "2.3 GB")
        #expect(shortage.freeText == "0.5 GB")
    }

    @Test func theyNeverReadTheSame() {
        for needed: Int64 in [50_000_000, 494_045_792, 2_000_000_000, 2_000_000_001, 3_962_745_677] {
            let shortage = ModelShortage(needed: needed, free: needed - 1)
            #expect(shortage.neededText != shortage.freeText)
        }
    }

    @Test func aFullDiskHasNothingFree() {
        let shortage = ModelShortage(needed: 50_000_000, free: 0)
        #expect(shortage.neededText == "0.1 GB")
        #expect(shortage.freeText == "0.0 GB")
    }
}
