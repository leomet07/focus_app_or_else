import Foundation
import Testing
@testable import AppBlockerCore

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

/// 2026-12-14 is a Monday.
private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

@Suite struct BlockWindowTests {
    let workday = BlockWindow.workday()

    @Test func coversWeekdayHours() {
        #expect(workday.occurrence(containing: date(14, 9), calendar: calendar) != nil) // Mon 09:00 inclusive
        #expect(workday.occurrence(containing: date(14, 16, 59), calendar: calendar) != nil)
        #expect(workday.occurrence(containing: date(14, 17), calendar: calendar) == nil) // end exclusive
        #expect(workday.occurrence(containing: date(14, 8, 59), calendar: calendar) == nil)
        #expect(workday.occurrence(containing: date(19, 12), calendar: calendar) == nil) // Saturday
    }

    @Test func occurrenceBounds() {
        let interval = workday.occurrence(containing: date(16, 12), calendar: calendar)
        #expect(interval?.start == date(16, 9))
        #expect(interval?.end == date(16, 17))
    }

    @Test func overnightWindowBelongsToStartDay() {
        // Fri 23:00 → Sat 02:00 only (weekday 6 = Friday).
        let night = BlockWindow(name: "Night", weekdays: [6], start: TimeOfDay(23), end: TimeOfDay(2))
        #expect(night.crossesMidnight)
        #expect(night.occurrence(containing: date(18, 23, 30), calendar: calendar) != nil) // Fri
        #expect(night.occurrence(containing: date(19, 1, 59), calendar: calendar)?.end == date(19, 2)) // Sat early
        #expect(night.occurrence(containing: date(19, 2), calendar: calendar) == nil)
        #expect(night.occurrence(containing: date(19, 23, 30), calendar: calendar) == nil) // Sat night: not Friday
        #expect(night.occurrence(containing: date(18, 1), calendar: calendar) == nil) // Fri early = Thu night
    }

    @Test func equalStartAndEndMeansAllDay() {
        let allDay = BlockWindow(name: "All day", weekdays: [2], start: TimeOfDay(0), end: TimeOfDay(0))
        #expect(allDay.occurrence(containing: date(14, 0), calendar: calendar) != nil)
        #expect(allDay.occurrence(containing: date(14, 23, 59), calendar: calendar) != nil)
        #expect(allDay.occurrence(containing: date(15, 0), calendar: calendar) == nil)
    }

    @Test func disabledOrNoDaysNeverMatches() {
        var w = workday
        w.enabled = false
        #expect(w.occurrence(containing: date(14, 12), calendar: calendar) == nil)
        w.enabled = true
        w.weekdays = []
        #expect(w.occurrence(containing: date(14, 12), calendar: calendar) == nil)
    }

    @Test func handlesDSTSpringForward() {
        // 2026-03-08 is a Sunday, clocks jump 02:00 → 03:00 in New York. An overnight Sat window still ends correctly.
        let night = BlockWindow(name: "Night", weekdays: [7], start: TimeOfDay(22), end: TimeOfDay(8))
        let sundayMorning = date(8, 7, 30, month: 3)
        let occurrence = night.occurrence(containing: sundayMorning, calendar: calendar)
        #expect(occurrence?.end == date(8, 8, month: 3))
        #expect(occurrence.map { $0.duration / 3600 } == 9) // 10 wall-clock hours minus the skipped hour
    }
}

@Suite struct ScheduledBlockPolicyTests {
    var config: AppConfig = .default

    @Test func blockedDuringScheduleOnly() {
        let policy = ScheduledBlockPolicy(config: config, state: RuntimeState(), calendar: calendar)
        #expect(policy.isBlocked(bundleID: "com.hnc.Discord", at: date(14, 10)))
        #expect(!policy.isBlocked(bundleID: "com.hnc.Discord", at: date(14, 18)))
        #expect(!policy.isBlocked(bundleID: "com.apple.Safari", at: date(14, 10)))
        #expect(policy.status(bundleID: "com.hnc.Discord", at: date(14, 10)) == .blocked(until: date(14, 17), reason: "Workday"))
    }

    @Test func masterSwitchAndPerAppToggle() {
        var c = config
        c.blockedApps[1].enabled = false
        let p1 = ScheduledBlockPolicy(config: c, state: RuntimeState(), calendar: calendar)
        #expect(!p1.isBlocked(bundleID: "com.hnc.Discord", at: date(14, 10)))
        #expect(p1.isBlocked(bundleID: "com.apple.MobileSMS", at: date(14, 10)))
        c.blockingEnabled = false
        let p2 = ScheduledBlockPolicy(config: c, state: RuntimeState(), calendar: calendar)
        #expect(!p2.isBlocked(bundleID: "com.apple.MobileSMS", at: date(14, 10)))
    }

    @Test func windowScopedToSomeApps() {
        var c = config
        c.schedules = [BlockWindow(name: "Discord only", weekdays: BlockWindow.everyDay,
                                   start: TimeOfDay(0), end: TimeOfDay(0), appIDs: ["com.hnc.Discord"])]
        let p = ScheduledBlockPolicy(config: c, state: RuntimeState(), calendar: calendar)
        #expect(p.isBlocked(bundleID: "com.hnc.Discord", at: date(19, 12)))
        #expect(!p.isBlocked(bundleID: "com.apple.MobileSMS", at: date(19, 12)))
    }

    @Test func focusSessionBlocksOutsideSchedule() {
        let state = RuntimeState(focusSession: FocusSession(start: date(19, 12), end: date(19, 14)))
        let p = ScheduledBlockPolicy(config: config, state: state, calendar: calendar)
        #expect(p.status(bundleID: "org.whispersystems.signal-desktop", at: date(19, 13)) == .blocked(until: date(19, 14), reason: "Focus session"))
        #expect(!p.isBlocked(bundleID: "org.whispersystems.signal-desktop", at: date(19, 14)))
    }

    @Test func blockLastsUntilLatestOverlappingEnd() {
        let state = RuntimeState(focusSession: FocusSession(start: date(14, 16), end: date(14, 19)))
        let p = ScheduledBlockPolicy(config: config, state: state, calendar: calendar)
        guard case let .blocked(until, reason) = p.status(bundleID: "com.hnc.Discord", at: date(14, 16, 30)) else {
            Issue.record("expected blocked")
            return
        }
        #expect(until == date(14, 19))
        #expect(reason == "Focus session, Workday")
    }

    @Test func grantUnlocksOnlyItsAppsUntilExpiry() {
        var state = RuntimeState()
        _ = state.addGrant(appIDs: ["com.hnc.Discord"], minutes: 15, now: date(14, 10))
        let p = ScheduledBlockPolicy(config: config, state: state, calendar: calendar)
        #expect(p.status(bundleID: "com.hnc.Discord", at: date(14, 10, 5)) == .unlocked(until: date(14, 10, 15), blockedUntil: date(14, 17)))
        #expect(p.isBlocked(bundleID: "com.hnc.Discord", at: date(14, 10, 15)))
        #expect(p.isBlocked(bundleID: "com.apple.MobileSMS", at: date(14, 10, 5)))
    }

    @Test func relockEndsAllGrants() {
        var state = RuntimeState()
        _ = state.addGrant(appIDs: ["com.hnc.Discord"], minutes: 15, now: date(14, 10))
        _ = state.addGrant(appIDs: ["com.apple.MobileSMS"], minutes: 15, now: date(14, 10))
        let revoked = state.revokeAllGrants()
        #expect(revoked)
        let p = ScheduledBlockPolicy(config: config, state: state, calendar: calendar)
        #expect(p.isBlocked(bundleID: "com.hnc.Discord", at: date(14, 10, 1)))
        #expect(p.isBlocked(bundleID: "com.apple.MobileSMS", at: date(14, 10, 1)))
        #expect(state.unlockHistory.count == 2) // relocking doesn't refund the daily limit
        let revokedAgain = state.revokeAllGrants()
        #expect(!revokedAgain)
    }

    @Test func pruneDropsExpiredThings() {
        var state = RuntimeState(focusSession: FocusSession(start: date(14, 10), end: date(14, 11)))
        _ = state.addGrant(appIDs: ["x"], minutes: 15, now: date(14, 10))
        #expect(state.unlocksToday(now: date(14, 23), calendar: calendar) == 1)
        #expect(state.prune(now: date(14, 10, 30)) == true)
        #expect(state.grants.isEmpty)
        #expect(state.focusSession != nil)
        #expect(state.prune(now: date(14, 11)) == true)
        #expect(state.focusSession == nil)
        #expect(state.prune(now: date(14, 12)) == false)
        #expect(state.unlocksToday(now: date(15, 9), calendar: calendar) == 0)
    }

    @Test func descriptionMentionsEndTime() {
        let p = ScheduledBlockPolicy(config: config, state: RuntimeState(), calendar: calendar)
        let text = p.blockDescription(bundleID: "com.hnc.Discord", at: date(14, 10))
        #expect(text?.hasPrefix("Blocked until ") == true)
        #expect(text?.hasSuffix("· Workday") == true)
    }

    @Test func configV1FileGetsDefaultScheduleAndUnlockPolicy() throws {
        let json = #"{"schemaVersion": 1, "blockingEnabled": true, "blockedApps": [], "hasCompletedFirstLaunch": true}"#
        let c = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(c.schedules == [BlockWindow.workday()])
        #expect(c.unlock == UnlockPolicy())
        #expect(c.hasCompletedFirstLaunch)
    }
}
