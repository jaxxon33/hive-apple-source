import XCTest

final class DatesTests: XCTestCase {
    private func formatter(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// The quick reader must give the same instant as Apple's formatter, and never accept what that refuses.
    func testFastReaderAgreesWithTheFormatter() {
        var samples = [
            "1970-01-01T00:00:00Z", "2000-02-29T23:59:59Z", "2024-02-29T12:00:00+00:00", "2100-02-28T00:00:00Z",
            "2100-03-01T00:00:00Z", "2026-12-31T23:59:59.999Z", "2026-12-30T10:11:18+00:00", "2026-12-30T20:11:18+10:00",
            "2026-12-30T00:11:18-09:30", "2026-12-30T10:11:18.123456+00:00", "2026-12-30T10:11:18.999999Z",
        ]
        let writer = ISO8601DateFormatter()
        for step in 0..<400 {
            writer.timeZone = TimeZone(secondsFromGMT: (step % 27 - 13) * 1800)
            writer.formatOptions = step % 2 == 0 ? [.withInternetDateTime] : [.withInternetDateTime, .withFractionalSeconds]
            samples.append(writer.string(from: Date(timeIntervalSince1970: 86_400 + Double(step) * 10_234_567.891)))
        }
        for text in samples {
            guard let fast = Dates.fast(text), let expected = formatter(text) else { XCTFail(text); continue }
            XCTAssertEqual(fast.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.0001, text)
        }
    }

    func testUnusualTextIsLeftToTheFormatter() {
        for text in ["", "now", "2026-12-30", "2026-12-30 10:11:18Z", "2026-12-30T10:11:18", "2026-13-01T00:00:00Z",
                     "2026-02-29T00:00:00Z", "2026-12-30T24:00:00Z", "2026-12-30T10:11:18Zx", "2026-12-30T10:11:18.Z",
                     "2026-12-30T10:11:18+1", "２026-12-30T10:11:18Z"] {
            XCTAssertNil(Dates.fast(text), text)
            XCTAssertEqual(Dates.parse(text), formatter(text), text)
        }
    }

    /// Typing and scrolling redraw views that sort by date. Apple's formatter took about 50 ms for
    /// this sort, several dropped frames; the limit is generous so a busy test machine still passes.
    func testSortingABusyInboxFitsInAFrame() {
        let count = StatusCounts(needs_you: 1, in_flight: 0, snoozed: 0, settled: 0)
        let channels = (0..<50).map { index in
            TriageChannel(channelId: "\(index)", channelName: "p\(index)", channelType: "channel", status: .needsYou, counts: count,
                          lastAt: String(format: "2026-12-%02dT%02d:11:18+00:00", index * 7 % 28 + 1, index * 5 % 24))
        }
        let best = (0..<5).map { _ in ContinuousClock().measure { _ = ActivityOrder.channels(channels) } }.min()!
        XCTAssertLessThan(best, .milliseconds(16))
    }
}
