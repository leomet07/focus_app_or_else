# App Blocker

A macOS menu bar app that blocks Messages, Discord and Signal on a schedule.
To get in early, solve a math problem.

## Quick start

```sh
scripts/build-app.sh --install   # build, copy to ~/Applications, launch
scripts/run.sh                   # or: run from the terminal without installing (Ctrl-C quits)
swift test                       # run the tests
```

Requires macOS 14+ and Xcode (or the Swift toolchain). Open `Package.swift` in Xcode to work on it.

## How it works

- **Schedules.** Weekly block windows, e.g. weekdays 9:00–17:00. The default is Mon–Fri 9–5.
  A window can run past midnight and can cover all blocked apps or only some.
- **Focus sessions.** In the menu bar, *Start Focus Session* blocks for 30 min to 4 h.
  Ending one early requires solving a problem.
- **Blocking.** A blocked app gets quit as soon as it opens (force-quit if it doesn't quit in 1.5 s).
  Apps are matched by bundle ID *or* by the name of the `.app` the process runs from, so copies outside
  /Applications count too (e.g. Discord's real client in `~/Library/Application Support/discord/*/Discord.app`).
  Name matching uses the app's name in Settings and ignores app extensions and XPC services.
  A small panel says why and until when.
- **Unlocking early.** Click *Solve to Unlock…* in the panel, or *Unlock Early…* in the menu.
  A correct answer unlocks the app for 15 minutes and reopens it.
  A wrong answer shows the answer, then a new problem after a 20 s wait.
  *Relock All Apps* in the menu ends any unlocks early.
- **Emergency skip.** A faint link in the unlock window. Twenty quick clicks (within 8 s) skip the problem right away.
  After 60 s, one click is enough. Each use is recorded.
- **No easy way out during a block.**
  - Changes that weaken blocking wait for a solve, or apply when the block ends. Examples: turning blocking off, removing an app, shortening a schedule, longer unlocks, easier problems.
    Stricter changes apply right away.
  - Quitting needs a solve too.
  - *Relaunch if force-quit* (Settings → General) adds a launchd agent that restarts the app if it's killed.
  - Changing the clock by more than 5 min cancels unlocks. Blocking continues for as long as the block had left.

You can change all of this in **Settings**: apps, schedules, unlock length, problems required,
cooldown, daily unlock limit, difficulty, and which problem types are used.
*Practice Problem…* in the menu lets you check how long problems take you.
Settings also shows your median time per problem type.

## Problems

The precalculus set has 12 problem types:
- log and exponential equations
- evaluating logs
- exact trig values
- function composition
- inverse functions
- the remainder theorem
- max/min of a quadratic
- series
- zeros of a cubic
- complex numbers
- determinants

Answers are integers, and each type comes in easy, standard and hard. Problems aim for 15–60 seconds in your head.
The answer box accepts `4`, `x = 4`, `−3`, `3/4` or `0.75`.

### Adding a subject

Problems come from a generic API in `Sources/AppBlockerCore/Problems/ProblemAPI.swift`:

```swift
struct MyGenerator: InstanceProblemGenerator {
    let id = "physics.kinematics"
    let displayName = "Kinematics"
    func estimatedSeconds(for d: Difficulty) -> ClosedRange<Int> { 20...40 }

    func instance(difficulty: Difficulty, rng: inout SeededRNG) -> MyParams { /* pick numbers */ }
    func render(_ p: MyParams) -> ProblemBody { /* prompt, math lines, AnswerSpec */ }
    func verify(_ p: MyParams) -> Bool { /* check the answer the slow, obvious way */ }
}

struct Physics: Subject {
    let id = "physics", displayName = "Physics"
    let generators: [any ProblemGenerator] = [MyGenerator()]
}
// Register it in ProblemRegistry.standard.
```

Answers can be integers, fractions, decimals with a tolerance, sets of values, or multiple choice.
Grading is shared, so a generator only says what the answer is.
Add a test that runs `verify` over many seeds (see `Tests/AppBlockerCoreTests/ProblemTests.swift`).

## Layout

| Path | What's there |
|---|---|
| `Sources/AppBlockerCore/` | Logic with no UI: config, schedules, block policy, problem API, grading, precalc problems |
| `Sources/AppBlocker/` | The app: menu bar, settings, enforcer, blocked-app panel, challenge window |
| `Tests/AppBlockerCoreTests/` | Unit tests |
| `scripts/` | `build-app.sh` (builds the `.app`), `run.sh` (runs it without installing) |
| `PLAN.md` | Design and roadmap |

Settings and state are stored in `~/Library/Application Support/AppBlocker/`:
- `Config.json`: your settings
- `State.json`: the current focus session, unlocks and emergency skips
- `Stats.json`: solve times

## Limits

This adds friction. It isn't tamper-proof.
- **An admin can still get around it.** For example, by editing `Config.json` while the app isn't running, or removing the launchd agent.
- **Clock changes are only caught while the app is running.**
- **Web versions and your phone aren't blocked.**
- **Messages can still show notifications while it's quit.**
