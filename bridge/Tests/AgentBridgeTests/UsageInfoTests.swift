import XCTest
import AgentBridgeModels
@testable import AgentBridgeCore

final class UsageInfoTests: XCTestCase {

    private func usage(resetsAt: TimeInterval?) -> UsageInfo {
        UsageInfo(
            remainingPercent: 20,
            usedPercent: 80,
            windowMinutes: 10080,
            resetsAt: resetsAt,
            planType: "pro",
            unlimited: false,
            stale: false,
            source: "session",
            fetchedAt: 100
        )
    }

    func testRollsOverAfterReset() {
        let rolled = usage(resetsAt: 200).rolledOver(now: 300)
        XCTAssertEqual(rolled.remainingPercent, 100)
        XCTAssertEqual(rolled.usedPercent, 0)
        XCTAssertNil(rolled.resetsAt)
        XCTAssertEqual(rolled.fetchedAt, 100)
    }

    func testKeepsReadingBeforeReset() {
        let current = usage(resetsAt: 300)
        XCTAssertEqual(current.rolledOver(now: 200).remainingPercent, 20)
    }

    func testKeepsReadingWithoutReset() {
        let current = usage(resetsAt: nil)
        XCTAssertEqual(current.rolledOver(now: 300).remainingPercent, 20)
    }

    func testSelectsWeeklyWindowAndMatchingReset() {
        let monitor = UsageMonitor()
        let short = ["windowDurationMins": 300, "usedPercent": 20, "resetsAt": 4_000_000_000]
        let week = ["windowDurationMins": 10_080, "usedPercent": 88, "resetsAt": 4_000_001_000]
        for pair in [["primary": short, "secondary": week], ["primary": week, "secondary": short]] {
            let info = monitor.usage(fromLive: ["rateLimitsByLimitId": ["codex": pair]])
            XCTAssertEqual(info?.remainingPercent, 12)
            XCTAssertEqual(info?.resetsAt, 4_000_001_000)
        }
        XCTAssertNil(monitor.usage(fromLive: ["rateLimits": ["primary": short]]))
    }

    func testUsesNewestObservationAcrossSessions() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let day = root.appendingPathComponent("2026/01/02")
        try manager.createDirectory(at: day, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let calendar = Calendar(identifier: .gregorian)
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 12)))
        for (name, hour, used) in [("09", "11", 70), ("10", "10", 35)] {
            let record = """
            {"timestamp":"2026-01-02T\(hour):00:00Z","payload":{"rate_limits":{"primary":{"used_percent":20,"window_minutes":300},"secondary":{"used_percent":\(used),"window_minutes":10080}}}}
            """
            try record.write(to: day.appendingPathComponent("rollout-\(name).jsonl"), atomically: true, encoding: .utf8)
        }
        let info = UsageMonitor().readSessionSnapshot(in: root, now: now)
        XCTAssertEqual(info?.remainingPercent, 30)
    }

    func testUsagePreferenceIsReadDynamically() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = UsageMonitor(preferences: defaults)
        XCTAssertTrue(monitor.enabled)
        XCTAssertTrue(monitor.beginLiveAttempt(at: 0))
        defaults.set(false, forKey: "usageEnabled")
        XCTAssertFalse(monitor.enabled)
        XCTAssertFalse(monitor.beginLiveAttempt(at: 120))
        defaults.set(true, forKey: "usageEnabled")
        XCTAssertTrue(monitor.enabled)
        XCTAssertFalse(monitor.beginLiveAttempt(at: 599))
        XCTAssertTrue(monitor.beginLiveAttempt(at: 600))
    }
}
