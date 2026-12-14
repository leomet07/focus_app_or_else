import Foundation
import Testing
@testable import AppBlockerCore

@Suite struct WeakeningTests {
    let base = AppConfig.default

    private func weakens(_ change: (inout AppConfig) -> Void) -> Bool {
        var new = base
        change(&new)
        return !ConfigChange.weakenings(from: base, to: new).isEmpty
    }

    @Test func noChangeIsFree() {
        #expect(ConfigChange.weakenings(from: base, to: base).isEmpty)
    }

    @Test func turningThingsOffWeakens() {
        #expect(weakens { $0.blockingEnabled = false })
        #expect(weakens { $0.blockedApps[0].enabled = false })
        #expect(weakens { $0.removeApp(bundleID: BlockedApp.discord.bundleID) })
        #expect(weakens { $0.schedules[0].enabled = false })
        #expect(weakens { $0.schedules.removeAll() })
    }

    @Test func turningThingsOnIsFree() {
        var off = base
        off.blockingEnabled = false
        off.blockedApps[0].enabled = false
        off.schedules[0].enabled = false
        #expect(ConfigChange.weakenings(from: off, to: base).isEmpty)
        #expect(!weakens { $0.addApp(bundleID: "com.example.game", name: "Game") })
        #expect(!weakens { $0.keepAlive = true })
    }

    @Test func scheduleTimes() {
        #expect(weakens { $0.schedules[0].end = TimeOfDay(16, 30) })
        #expect(weakens { $0.schedules[0].start = TimeOfDay(10) })
        #expect(weakens { $0.schedules[0].weekdays.remove(2) })
        #expect(weakens { $0.schedules[0].appIDs = [BlockedApp.signal.bundleID] }) // no longer covers Messages
        #expect(!weakens { $0.schedules[0].end = TimeOfDay(18) })
        #expect(!weakens { $0.schedules[0].weekdays.insert(7) })
        // Replacing one window with two that cover the same time is fine.
        #expect(!weakens {
            $0.schedules[0].end = TimeOfDay(12)
            $0.schedules.append(BlockWindow(name: "PM", weekdays: BlockWindow.weekdaysMonFri, start: TimeOfDay(12), end: TimeOfDay(17)))
        })
    }

    @Test func overnightWindowWrapsAroundTheWeek() {
        var old = base
        old.schedules = [BlockWindow(name: "Late", weekdays: [7], start: TimeOfDay(23), end: TimeOfDay(2))] // Sat 23:00–Sun 02:00
        var shorter = old
        shorter.schedules[0].end = TimeOfDay(1)
        #expect(!ConfigChange.weakenings(from: old, to: shorter).isEmpty)
        let coverage = ConfigChange.coverage(of: "x", in: old.schedules)
        #expect(coverage.count == 180)
        #expect(coverage.contains(0) && coverage.contains(119) && !coverage.contains(120))
    }

    @Test func unlockPolicy() {
        #expect(weakens { $0.unlock.unlockMinutes = 30 })
        #expect(weakens { $0.unlock.problemsRequired = 0 })
        #expect(weakens { $0.unlock.cooldownAfterWrongSeconds = 5 })
        #expect(weakens { $0.unlock.difficulty = .easy })
        #expect(weakens { $0.unlock.scope = .allApps })
        #expect(weakens { $0.unlock.disabledGeneratorIDs = ["precalc.trig-exact"] })
        #expect(!weakens { $0.unlock.unlockMinutes = 5 })
        #expect(!weakens { $0.unlock.problemsRequired = 3 })
        #expect(!weakens { $0.unlock.difficulty = .hard })
        #expect(!weakens { $0.unlock.maxUnlocksPerDay = 3 })

        var capped = base
        capped.unlock.maxUnlocksPerDay = 3
        var uncapped = capped
        uncapped.unlock.maxUnlocksPerDay = nil
        #expect(!ConfigChange.weakenings(from: capped, to: uncapped).isEmpty)
    }

    @Test func keepAliveOffWeakens() {
        var on = base
        on.keepAlive = true
        #expect(!ConfigChange.weakenings(from: on, to: base).isEmpty)
    }

    @Test func oldConfigWithoutKeepAliveDecodes() throws {
        let json = #"{"schemaVersion": 2, "blockingEnabled": true}"#
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        #expect(config.keepAlive == false)
    }
}

@Suite struct ClockGuardTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func normalTimeIsFine() {
        var guard_ = ClockGuard()
        #expect(guard_.observe(wall: t0, monotonic: 100) == nil)
        #expect(guard_.observe(wall: t0 + 2, monotonic: 102) == nil)
        // Sleep: both clocks move together.
        #expect(guard_.observe(wall: t0 + 3602, monotonic: 3702) == nil)
        // Small network-time correction.
        #expect(guard_.observe(wall: t0 + 3600, monotonic: 3704) == nil)
    }

    @Test func detectsJumps() {
        var guard_ = ClockGuard()
        _ = guard_.observe(wall: t0, monotonic: 100)
        let back = guard_.observe(wall: t0 - 3600, monotonic: 102)
        #expect(back.map { $0 < -3000 } == true)
        let forward = guard_.observe(wall: t0 + 3600, monotonic: 104)
        #expect(forward.map { $0 > 7000 } == true)
    }

    @Test func jumpKeepsRemainingBlockAndCancelsUnlocks() {
        var state = RuntimeState()
        _ = state.addGrant(appIDs: ["a"], minutes: 15, now: t0)
        let later = t0 + 7200
        state.handleClockJump(now: later, remainingBlock: 1800)
        #expect(state.grants.isEmpty)
        #expect(state.focusSession?.start == later)
        #expect(state.focusSession?.end == later + 1800)
    }

    @Test func blockEnd() {
        #expect(BlockStatus.notBlocked.blockEnd == nil)
        #expect(BlockStatus.blocked(until: t0, reason: "x").blockEnd == t0)
        #expect(BlockStatus.unlocked(until: t0, blockedUntil: t0 + 60).blockEnd == t0 + 60)
    }
}
