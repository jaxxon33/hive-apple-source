#if HIVE2
import XCTest
final class RoutineTests: XCTestCase {
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func schedule(_ kind: RoutineRepeat, _ hour: Int, _ minute: Int = 0, days: Set<Int> = [], zone: String = "Australia/Melbourne") -> RoutineSchedule {
        var value = RoutineSchedule()
        value.repeatKind = kind; value.hour = hour; value.minute = minute; value.days = days; value.timeZoneId = zone
        return value
    }

    func testMelbourneMorningBecomesPreviousUTCDayAndFollowsDaylightSaving() {
        // Summer time (UTC+11): 7:00 am Melbourne is 20:00 UTC the day before.
        let summer = schedule(.days, 7, days: [1, 3, 5])
        XCTAssertEqual(summer.trigger(now: at("2026-11-21T00:00:00Z")).cron, "0 20 * * SUN,TUE,THU")
        // Winter (UTC+10) moves the UTC hour, which is what drift detection catches.
        XCTAssertEqual(summer.trigger(now: at("2026-06-21T00:00:00Z")).cron, "0 21 * * SUN,TUE,THU")
        XCTAssertEqual(schedule(.daily, 18, 30).trigger(now: at("2026-11-21T00:00:00Z")).cron, "30 7 * * *")
        var hours = RoutineSchedule(); hours.repeatKind = .hours; hours.everyHours = 6
        XCTAssertEqual(hours.trigger().interval, "6h")
        XCTAssertNil(hours.trigger().cron)
    }

    func testChosenDayAfterAClockChangeUsesThatDaysOffset() {
        // Saved on Friday 12 March 2027 (EST, UTC-5); clocks go forward on Sunday 14 March.
        // Monday 7:00 am is then EDT (UTC-4) = 11:00 UTC, not 12:00 (which would fire at 8 am).
        let monday = schedule(.days, 7, days: [1], zone: "America/New_York")
        XCTAssertEqual(monday.trigger(now: at("2027-03-12T15:00:00Z")).cron, "0 11 * * MON")
        // Every day still uses tomorrow's offset (Saturday, still EST).
        XCTAssertEqual(schedule(.daily, 7, zone: "America/New_York").trigger(now: at("2027-03-12T15:00:00Z")).cron, "0 12 * * *")
    }

    func testWesternZoneCanMoveToTheNextUTCDay() {
        let evening = schedule(.days, 20, days: [6], zone: "America/Los_Angeles")
        // 20:00 PST (UTC-8) on Saturday is 04:00 UTC Sunday.
        XCTAssertEqual(evening.trigger(now: at("2026-12-01T00:00:00Z")).cron, "0 4 * * SUN")
    }

    func testDescriptionRoundTripsAndRejectsForeignText() {
        let original = schedule(.days, 7, 15, days: [1, 2, 3, 4, 5])
        XCTAssertEqual(RoutineSchedule(description: original.description), original)
        XCTAssertEqual(original.summary.hasPrefix("Weekdays at "), true)
        var hours = RoutineSchedule(); hours.repeatKind = .hours; hours.everyHours = 3
        XCTAssertEqual(RoutineSchedule(description: hours.description)?.everyHours, 3)
        for foreign in [nil, "", "Alert on P1", "hive-routine v1 repeat=days tz=Nowhere/Zone at=07:00 days=MON",
                        "hive-routine v1 repeat=days tz=UTC at=07:00 days=", "hive-routine v1 repeat=hours every=0"] {
            XCTAssertNil(RoutineSchedule(description: foreign), String(describing: foreign))
        }
    }

    func testYamlQuotesUserTextAndUsesDayNames() {
        let text = RoutineEvents.message(agentName: "Sol", task: "  Check \"prices\": 5% / day\nthen report  ")
        XCTAssertEqual(text, "@Sol Check \"prices\": 5% / day\nthen report")
        let agent = String(repeating: "c", count: 64)
        let yaml = RoutineEvents.yaml(name: "Prices: daily", text: text, schedule: schedule(.days, 7, days: [1]), agentPubkey: agent,
                                      enabled: false, now: at("2026-11-21T00:00:00Z"))
        // The agent is recorded so only its reply counts as Answered; the schedule still parses.
        let stored = RoutineEvents.description(schedule: schedule(.days, 7, days: [1]), agentPubkey: agent)
        XCTAssertTrue(yaml.contains("description: \"\(stored)\"\n"))
        XCTAssertTrue(stored.hasSuffix(" agent=\(agent)"))
        XCTAssertEqual(RoutineSchedule(description: stored), schedule(.days, 7, days: [1]))
        XCTAssertEqual(RoutineEvents.description(schedule: schedule(.daily, 7), agentPubkey: "not-a-key"), schedule(.daily, 7).description)
        XCTAssertTrue(yaml.contains("name: \"Prices: daily\"\n"))
        XCTAssertTrue(yaml.contains("enabled: false\n"))
        XCTAssertTrue(yaml.contains("  cron: \"0 20 * * SUN\"\n"))
        XCTAssertTrue(yaml.contains("    text: \"@Sol Check \\\"prices\\\": 5% / day\\nthen report\"\n"))
        XCTAssertFalse(yaml.contains("interval"))
        // The executed step id tells hive-api which agent each run was sent to.
        XCTAssertTrue(yaml.contains("  - id: ask_\(String(repeating: "c", count: 60))\n"))
        XCTAssertEqual(RoutineEvents.stepId(agentPubkey: agent).count, 64)
        XCTAssertEqual(RoutineEvents.stepId(agentPubkey: nil), "ask")
    }

    func testEventTagsAndDecodedRoutineState() throws {
        XCTAssertEqual(RoutineEvents.definitionTags(id: "w", channelId: "c", revision: nil), [["d", "w"], ["h", "c"]])
        XCTAssertEqual(RoutineEvents.definitionTags(id: "w", channelId: "c", revision: "r"), [["d", "w"], ["h", "c"], ["expected-revision", "r"]])
        XCTAssertEqual(RoutineEvents.deletionTags(owner: "o", id: "w"), [["a", "30620:o:w"]])
        let drifting = schedule(.daily, 7)
        let json = """
        {"routines":[{"id":"w1","name":"Morning","ownerPubkey":"ab","channelId":"c1","channelName":"ops","text":"@Sol go",
          "cron":"0 21 * * *","interval":null,"description":\(RoutineEvents.quoted(drifting.description)),"enabled":true,
          "editable":true,"revision":"r1","nextRunAt":null,"updatedAt":null,
          "lastRun":{"status":"completed","result":"noReply","startedAt":null,"error":null,"messageId":null,"replies":0}},
         {"id":"w2","name":"Raw","ownerPubkey":"ab","channelId":null,"channelName":null,"text":null,"cron":"0 9 * * 1-5",
          "interval":null,"description":null,"enabled":false,"editable":false,"revision":null,"nextRunAt":null,"updatedAt":null,"lastRun":null}]}
        """
        let routines = try JSONDecoder().decode(RoutinesResponse.self, from: Data(json.utf8)).routines
        // Set in winter (21:00 UTC); in summer the same 7:00 am is 20:00 UTC.
        XCTAssertTrue(routines[0].drifted(now: at("2026-11-21T00:00:00Z")))
        XCTAssertFalse(routines[0].drifted(now: at("2026-06-21T00:00:00Z")))
        XCTAssertEqual(routines[0].resultLabel, "No reply")
        XCTAssertEqual(routines[1].scheduleLabel, "Cron 0 9 * * 1-5 (UTC)")
        XCTAssertEqual(routines[1].resultLabel, "Not run yet")
        XCTAssertFalse(routines[1].drifted())
    }
}
#endif
