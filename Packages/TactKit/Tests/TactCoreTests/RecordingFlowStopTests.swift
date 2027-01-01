import Testing
@testable import TactCore

/// Putting a recording away can take a few seconds, and things go on happening meanwhile.
@Suite struct RecordingFlowStopTests {
    /// Stop was pressed while it recorded, was paused or was still starting.
    private func stopping(after events: [RecordingFlow.Event]) -> RecordingFlow {
        var flow = RecordingFlow()
        for event in events + [.stopRequested] {
            _ = flow.send(event)
        }
        return flow
    }

    @Test func nothingButTheEndCountsWhileItStops() {
        let before: [[RecordingFlow.Event]] = [
            [.startRequested], [.startRequested, .started], [.startRequested, .started, .pauseRequested],
        ]
        for events in before {
            var flow = stopping(after: events)
            #expect(flow.state == .stopping)
            let late: [RecordingFlow.Event] = [
                .started, .startFailed("No microphone"), .pauseRequested, .resumeRequested, .stopRequested, .captureLost("Disk full"),
                .startRequested,
            ]
            for event in late {
                #expect(flow.send(event) == [])
            }
            #expect(flow.state == .stopping)
            #expect(flow.isActive)
            #expect(flow.send(.stopped) == [.finishRecording])
            #expect(!flow.isActive)
        }
    }

    @Test func theNextOneStartsOnceItIsPutAway() {
        var flow = stopping(after: [.startRequested, .started])
        _ = flow.send(.stopped)
        #expect(flow.send(.startRequested) == [.startCapture])
    }
}
