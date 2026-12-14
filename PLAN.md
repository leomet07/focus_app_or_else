# App Blocker — Build Plan

A native macOS menu-bar app that blocks **Messages**, **Discord**, and **Signal** on a schedule.
To get in early, you solve a generated problem (precalculus by default). The problem system is a
generic, pluggable API so other subjects can be added.

---

## 1. Goals and non-goals

**Goals**
- Block chosen apps during scheduled windows (e.g. weekdays 9:00–17:00).
- Unlock early by solving a problem that takes about 15–60 s to do in your head.
- Unlocks expire after a set time (e.g. 15 min), then the block comes back.
- Problem subjects are plugins behind one protocol. Precalc ships first.
- Making the block weaker should take effort. A determined user can still get around it.

**Non-goals (v1)**
- Tamper-proof enforcement against yourself as an admin. That would need Endpoint Security or Screen Time
  entitlements (see §9).
- Blocking the web versions (discord.com, Signal on a phone, iMessage on an iPhone).

---

## 2. Tech stack

| Concern | Choice | Why |
|---|---|---|
| Language/UI | Swift 6 + SwiftUI, `MenuBarExtra` | Native, small, no Dock icon (`LSUIElement = YES`) |
| Min OS | macOS 14+ | `MenuBarExtra`, `SMAppService`, Observation |
| Blocking | `NSWorkspace` notifications + `NSRunningApplication.terminate()` / `forceTerminate()` | No special entitlements; reliable for GUI apps |
| Launch at login | `SMAppService.mainApp.register()` | Modern login-item API |
| Persistence | Codable JSON in `~/Library/Application Support/AppBlocker/` | Simple, inspectable, easy to version |
| Math rendering | [SwiftMath](https://github.com/mgriebling/SwiftMath) (LaTeX → native) | Clean fractions/exponents without a WebView |
| Packaging | Swift package + `scripts/build-app.sh` (opens in Xcode too), **not sandboxed**, signed for local use / Developer ID | `forceTerminate` of other apps doesn't work from the sandbox |

Target bundle IDs:
- Messages: `com.apple.MobileSMS`
- Discord: `com.hnc.Discord` (also `com.hnc.DiscordPTB`, `com.hnc.DiscordCanary`)
- Signal: `org.whispersystems.signal-desktop`

Users can add any app with an "Add app…" picker that reads the bundle ID from the chosen `.app`.

---

## 3. Architecture

```
AppBlockerApp (MenuBarExtra + Settings scene)
│
├── PolicyEngine          — answers "is bundle X blocked right now?"
│     ├── ScheduleStore     (block windows per app / per group)
│     └── UnlockLedger      (active unlock grants with expiry)
│
├── Enforcer              — watches launches/activations, kills blocked apps, shows the gate
│     └── NSWorkspace observers + 2 s safety sweep timer
│
├── GateWindowController  — floating NSPanel: "Discord is blocked until 17:00 — [Solve to unlock]"
│
├── ChallengeService      — picks a subject, gets a problem, grades it, writes a grant
│     └── ProblemRegistry → [ProblemGenerator]   (the generic API, §5)
│
├── StatsStore            — solve times, failures, unlock history (used to tune difficulty)
│
└── Persistence           — Config.json, Ledger.json, Stats.json (atomic writes)
```

### Data model (Codable)

```swift
struct BlockedApp: Codable, Identifiable { var id: String /* bundleID */; var name: String; var enabled: Bool }

struct BlockWindow: Codable, Identifiable {
    var id: UUID
    var weekdays: Set<Int>        // 1 = Sun … 7 = Sat (Calendar convention)
    var start: TimeOfDay          // hh:mm
    var end: TimeOfDay            // may cross midnight
    var appIDs: Set<String>       // empty = all blocked apps
}

struct UnlockPolicy: Codable {
    var unlockMinutes: Int = 15
    var problemsRequired: Int = 1       // solve N in a row
    var cooldownAfterWrongSeconds: Int = 20
    var subjectID: String = "precalc"
    var difficulty: Difficulty = .standard
    var maxUnlocksPerDay: Int? = nil    // optional hard cap
}

struct UnlockGrant: Codable { var appIDs: Set<String>; var expiresAt: Date }
```

**What counts as a "timer":** two kinds of time control, both in v1.
1. **Scheduled windows.** Recurring block periods (e.g. Mon–Fri 9–5, every night 23:00–08:00).
2. **Focus sessions.** A one-off "block everything for the next 2 h" from the menu bar.

An unlock grant opens a temporary hole in either kind for `unlockMinutes`.

---

## 4. Blocking mechanics

1. Subscribe to `NSWorkspace.shared.notificationCenter`:
   - `didLaunchApplicationNotification`
   - `didActivateApplicationNotification` (catches apps that were already running when a block starts)
2. On each event, if `PolicyEngine.isBlocked(bundleID, now)`:
   - call `app.terminate()`; if it is still running after 1.5 s, call `app.forceTerminate()`
     (Messages sometimes ignores a polite quit)
   - show the gate panel naming the app and when its block ends
3. **Sweep timer** (every 2 s, plus at block start): walk `NSWorkspace.shared.runningApplications` and
   apply the same check. This covers missed notifications, window boundaries, and grant expiry.
4. **Grant expiry**: 60 s before expiry, post a notification ("Discord locks again in 1 min"). At
   expiry, the sweep quits the app.
5. Gate panel: `NSPanel` with `.nonactivatingPanel` + `.floating` level, centered. It doesn't take over the
   whole screen, because a full-screen takeover makes a bug much worse.

---

## 5. The generic problem API (core design)

```swift
/// A gradable answer the user types.
enum AnswerSpec: Codable {
    case integer(Int)
    case rational(num: Int, den: Int)          // accepts "3/4", "0.75", "-6/8"
    case decimal(Double, tolerance: Double)
    case set([AnswerSpec])                     // "2, -3" in any order
    case choice(options: [String], correct: Int)
}

struct Problem: Codable, Identifiable {
    let id: UUID
    let subjectID: String
    let generatorID: String        // e.g. "precalc.log-equation"
    let promptLaTeX: String        // rendered with SwiftMath
    let promptPlain: String        // fallback / accessibility
    let instructions: String       // "Enter an integer", "Enter a fraction a/b"
    let answer: AnswerSpec
    let seed: UInt64               // reproducible for debugging and tests
}

protocol ProblemGenerator: Sendable {
    var id: String { get }                     // "precalc.log-equation"
    var displayName: String { get }
    var estimatedSeconds: ClosedRange<Int> { get }   // used to pick generators for a time target
    func make(difficulty: Difficulty, rng: inout SeededRNG) -> Problem
}

protocol Subject: Sendable {
    var id: String { get }                     // "precalc"
    var displayName: String { get }
    var generators: [any ProblemGenerator] { get }
}

protocol AnswerGrader {                        // default impl handles AnswerSpec; subjects may override
    func grade(_ input: String, against: AnswerSpec) -> GradeResult
}

final class ProblemRegistry {
    func register(_ subject: any Subject)
    func subjects() -> [any Subject]
    func nextProblem(subjectID: String, difficulty: Difficulty) -> Problem
}
```

**How to add a subject:**
- **In code:** conform to `Subject`, then call `registry.register(MySubject())`.
- **Without code (v2):** drop a JSON "template pack" into `Application Support/AppBlocker/Subjects/`.
  Each template has a parameterized prompt, parameter ranges, and an answer formula (evaluated with
  a small expression parser). That's enough for things like unit conversions or chemistry stoichiometry.
- **Remote (optional, v3):** a `RemoteSubject` that calls a URL or an LLM to get `Problem` JSON. Grading
  stays local, because the answer comes back with the problem.

### Grading rules
- Normalize input: trim, Unicode minus → `-`, allow `a/b`, decimals, and a leading `x =`.
- A wrong answer replaces the problem with a new one (no retrying the same one) and starts the cooldown.
- Pasting is disabled in the answer field. This isn't secure; it just adds friction.

---

## 6. Precalculus generators (target: 15–60 s mentally)

Design rule: **2–3 mental steps, a clean answer (integer or simple fraction), and nothing you can
eyeball.** Parameters are built backward from the answer so every problem comes out clean.

| ID | Example | Construction |
|---|---|---|
| `log-equation` | Solve log₂(x) + log₂(x − 2) = 3 | Pick a root r, set x(x−k) = bⁿ, reject the extraneous root |
| `exp-equation` | Solve 9^(x+1) = 27^(x−1) | Common base; integer x |
| `trig-exact` | Evaluate 4·sin(7π/6) + 2·cos(π/3)·tan(π/4) | Unit-circle angles, coefficients picked so the answer is an integer |
| `composition` | f(x)=2x−3, g(x)=x²+1. Find f(g(−2)) − g(f(1)) | Small integers |
| `inverse-value` | f(x)=(3x+1)/(x−2). Find f⁻¹(4) | Solve linear-fractional; integer answer |
| `remainder-thm` | Remainder of x³ − 4x² + 2x − 7 ÷ (x − 3) | Evaluate p(a) |
| `vertex` | Max value of −2x² + 12x − 5 | Completing the square |
| `series` | Σₖ₌₁¹⁰ (3k − 2) | Arithmetic/geometric sums |
| `rational-zero` | Sum of the real zeros of x³ − 2x² − 5x + 6 | Factor from chosen roots |
| `log-eval` | log₃(81) − log₂(1/8) + ln(e⁴) | Exact powers |
| `polar/complex` (hard) | \|(3+4i)(1−i)\| ² | Modulus arithmetic |
| `matrix-det` (hard) | det [[2,−1],[3,4]] · 3 | 2×2 / simple 3×3 |

**Difficulty tiers** change number sizes and how many operations are combined (`easy` ≈ 10–20 s,
`standard` ≈ 15–40 s, `hard` ≈ 30–60 s).

**Calibration:** `StatsStore` logs solve times per generator. In Settings, show the median per generator,
and have the registry stop choosing generators whose median falls outside 15–60 s. Optional adaptive mode
nudges difficulty so your rolling median stays around 25–35 s.

---

## 7. Friction against bypassing it yourself

- **Weakening settings needs a solve.** Removing an app, shortening a window, turning off a schedule,
  or raising `unlockMinutes` while a block is active takes the same challenge. Strengthening is always free.
- **Quitting the blocker** from the menu during a block requires a solve. It's also registered as a login item, and a
  LaunchAgent with `KeepAlive` relaunches it if it gets force-quit (optional, toggle in Settings).
- **State survives restarts.** Grants are stored as absolute dates, so relaunching or changing the clock doesn't reset anything.
  Sanity check: if wall-clock time jumps backward by more than 5 min, end all grants.
- Optional **daily unlock cap** and **escalation**: each unlock after the 3rd that day requires +1 problem.

---

## 8. UI

- **Menu bar icon**: a lock that shows its state (locked / unlocked with countdown / idle).
  - Menu: status per app, "Unlock early…", "Start focus session ▸ 30m / 1h / 2h / custom", Settings, Quit.
- **Gate panel** (shown when a blocked app opens): app icon, "Blocked until 17:00", a **Solve to unlock** button.
- **Challenge sheet**: rendered problem, answer field, a small "1 of 2" progress indicator, cooldown countdown after a wrong
  answer. No timer pressure on screen.
- **Settings** (tabs): Apps · Schedules (weekly grid editor) · Unlocking (minutes, # problems, subject,
  difficulty, cap) · Stats (solve-time histogram per generator) · General (launch at login, keep-alive).

---

## 9. Enforcement options considered

| Approach | Strength | Cost | Decision |
|---|---|---|---|
| NSWorkspace observe + terminate | Medium; bypassed by killing the blocker | None | **v1** |
| LaunchAgent KeepAlive watchdog | Medium+ | Low | **v1 (optional)** |
| Screen Time / FamilyControls `ManagedSettings` shields | Strong, OS-level | Special entitlement; limited macOS support for individual use | Investigate later |
| Endpoint Security `AUTH_EXEC` (deny exec) | Very strong | Apple-granted entitlement, system extension | No |
| Rename/chmod the .app bundles | Strong-ish | Messages is SIP-protected; fragile | No |

---

## 10. Project layout

```
AppBlocker/
  AppBlocker.xcodeproj
  AppBlocker/
    App/            AppBlockerApp.swift, MenuBarView.swift
    Policy/         PolicyEngine.swift, ScheduleStore.swift, UnlockLedger.swift, TimeOfDay.swift
    Enforcement/    Enforcer.swift, GateWindowController.swift
    Challenge/      ChallengeService.swift, ChallengeView.swift, AnswerGrader.swift
    Problems/       ProblemAPI.swift, ProblemRegistry.swift, SeededRNG.swift
      Precalc/      PrecalcSubject.swift, LogEquation.swift, TrigExact.swift, ...
    Settings/       SettingsView.swift + tabs
    Persistence/    Store.swift, Config.swift
    Stats/          StatsStore.swift
  AppBlockerTests/
    ScheduleTests.swift        (midnight crossing, DST, weekday edges)
    GraderTests.swift          (fraction/decimal/set normalization)
    GeneratorTests.swift       (10k seeds per generator: answer is clean, verified independently)
```

Generator tests check every answer independently. For example, substitute the root back into the
equation, or evaluate trig values numerically. Prompts should never contain NaNs, a divide-by-zero,
or an extraneous root.

---

## 11. Milestones

1. ✅ **Skeleton** (½ day): menu bar app, Settings scene, JSON persistence, launch at login.
2. ✅ **Enforcement** (½ day): hardcoded block of the 3 apps; launch/activate observers, sweep, gate panel.
3. ✅ **Schedules + focus sessions** (1 day): PolicyEngine, schedule editor, tests for midnight/DST.
4. ✅ **Problem API + grader** (½ day): protocols, registry, seeded RNG, AnswerSpec grading + tests.
5. ✅ **Precalc pack** (1 day): about 8 generators to start, property tests, SwiftMath rendering.
6. ✅ **Unlock flow** (½ day): challenge sheet, grants, expiry warnings, cooldowns, N-in-a-row.
7. ✅ **Hardening** (½ day): settings need a solve to weaken, quit needs a solve, KeepAlive agent, clock-skew check.
   - Settings edit a draft. `ConfigChange.weakenings` compares the draft with the live config, checking block coverage minute by minute over the week. A weakening change made during a block is held until solved, discarded, or the block ends.
   - Every quit path is gated (menu, ⌘Q, AppleScript). Logout and shutdown are allowed through.
   - Keep-alive is a `~/Library/LaunchAgents` plist with `KeepAlive.SuccessfulExit = false`. The copy launchd starts wins over any other copy.
   - The clock check compares the wall clock with `CLOCK_MONOTONIC`, which counts through sleep, so it catches jumps in both directions. On a jump it cancels grants and turns the remaining block time into a focus session. It runs in-process only.
   - Not done: unlock escalation (+1 problem after the 3rd unlock of the day).
8. **Stats + calibration** (½ day): solve-time logging, per-generator medians, auto-exclude outliers.
9. **Extensibility** (later): JSON template packs, then a remote/LLM subject.

### Added beyond the original plan
- **Emergency skip** on the unlock window: faint and disabled-looking for 60 s; 20 clicks within 8 s skip
  immediately (e.g. urgent message during a call); one click after 60 s. Each use is recorded in `State.json`.
- Math is rendered as Unicode text (no SwiftMath dependency); matrices use a monospaced font.

## 12. Open questions
- What should the default schedule be? (Placeholder: Mon–Fri 09:00–17:00.)
- Does one unlock open all three apps, or only the app that triggered the gate? (Default: only that app.)
- Should notifications from blocked apps also be hidden? Quitting Signal and Discord stops their banners.
  Messages can still show banners while quit, because a background daemon delivers them. Hiding those would
  mean turning on a Focus mode during blocks, for example through a Shortcuts automation.

## Build & run

```sh
swift test                       # core unit tests
scripts/build-app.sh             # -> build/AppBlocker.app
scripts/build-app.sh --install   # copy to ~/Applications and launch
scripts/run.sh                   # run in the terminal without installing (Ctrl-C quits)
open Package.swift               # work in Xcode
```
Data lives in `~/Library/Application Support/AppBlocker/`: `Config.json` (settings), `State.json` (focus session, unlocks, emergency skips), `Stats.json` (solve times).
