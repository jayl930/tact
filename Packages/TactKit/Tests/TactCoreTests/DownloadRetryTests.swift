import Foundation
import TactEngineKit
import Testing
@testable import TactCore

@Suite struct DownloadRetryTests {
    private func waits(after code: URLError.Code, times: Int, received: Int64 = 0) -> [Double?] {
        var retry = DownloadRetry()
        return (0..<times).map { _ in retry.wait(after: URLError(code), received: received) }
    }

    @Test func itWaitsLongerEachTimeAndGivesUpInTheEnd() {
        #expect(waits(after: .networkConnectionLost, times: 7) == [2, 5, 15, 30, 60, nil, nil])
    }

    @Test func whatAnEarlierLaunchLeftIsNoProgress() {
        #expect(waits(after: .notConnectedToInternet, times: 6, received: 800_000_000) == [2, 5, 15, 30, 60, nil])
    }

    @Test func bytesSinceTheLastLossStartOver() {
        var retry = DownloadRetry()
        #expect(retry.wait(after: URLError(.networkConnectionLost), received: 100) == 2)
        #expect(retry.wait(after: URLError(.notConnectedToInternet), received: 100) == 5)
        #expect(retry.wait(after: URLError(.networkConnectionLost), received: 101) == 2)
        #expect(retry.wait(after: URLError(.timedOut), received: 101) == 5)
    }

    @Test func bytesAlsoStartOverOnceItWasAboutToGiveUp() {
        var retry = DownloadRetry()
        for _ in 0..<5 {
            #expect(retry.wait(after: URLError(.timedOut), received: 100) != nil)
        }
        #expect(retry.wait(after: URLError(.timedOut), received: 200) == 2)
    }

    @Test func everyWayToLoseTheConnectionIsTriedAgain() {
        let codes: [URLError.Code] = [
            .networkConnectionLost, .notConnectedToInternet, .timedOut, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost,
            .secureConnectionFailed,
        ]
        for code in codes {
            #expect(waits(after: code, times: 1) == [2])
        }
    }

    @Test func theSystemsOwnErrorCountsToo() {
        var retry = DownloadRetry()
        let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)
        #expect(retry.wait(after: error, received: 0) == 2)
    }

    @Test func aRefusalADamagedFileAndAFullDiskAreNot() {
        let errors: [any Error] = [
            EngineError.failed("The server refused the download."),
            EngineError.failed("The downloaded file was damaged."),
            CocoaError(.fileWriteOutOfSpace),
            POSIXError(.ENOSPC),
            CancellationError(),
            URLError(.cancelled),
            URLError(.badServerResponse),
            URLError(.serverCertificateUntrusted),
        ]
        for error in errors {
            var retry = DownloadRetry()
            #expect(retry.wait(after: error, received: 100) == nil)
        }
    }
}
