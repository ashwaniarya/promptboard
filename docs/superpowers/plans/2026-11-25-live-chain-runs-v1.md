# Live Chain Runs v1 Implementation Plan

📦 21 PRs across 7 phases (Kit 12, CLI 1, App 8)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An agent drives a chain itself through 5 MCP tools (`start_run`, `next_step`, `mark_step`, `edit_steps`, `end_run`). Each run is a snapshot file under `Runs/`. The quick-insert popup gets a live Runs tab, and the menu bar badge plus a banner tell the user when a run needs them or failed. This plan covers the spec's v1 release cut only.

**Spec:** `docs/superpowers/specs/2026-11-25-live-chain-runs-design.md` (approved, authority). Every requirement, designer's call and owner answer there is binding unless this plan says otherwise under "Plan calls".

**Architecture:** All run logic lives in Kit, because Kit is the only target with tests. `Run` + `RunRepository` store one JSON file per run under `<data dir>/Runs/`, guarded by an `flock` on `Runs/.lock`. `RunService` implements the agent and user operations and is called by a thin CLI adapter (`RunToolbox`) and by an `@Observable` `RunStore` that the app renders.

**Tech stack:** Swift 6 / SwiftPM, swift-testing (`@Test` / `#expect`), SwiftUI + AppKit (macOS 14), `UserNotifications` (system framework). No new dependencies.

**Non-goals (later releases):** v2 Sound (R7 sound vocabulary, R8 voices, rate limit and stereo, mute, Focus mode). v3 Upkeep (stale computation and Resume, 7-day cleanup to Trash, seat eviction, "edited after run" tags). The schema carries `stale` and `editedAfterRun` from v1, so v3 needs no migration.

---

## Global Constraints

- No emoji anywhere in the UI. States are shapes. Actions use SF Symbols. Identity is color plus triangle or circle.
- A run must never change the chain file. Only an explicit user "Save back" does. The agent can never save back.
- The app must never guess when a chain name is ambiguous. Name match: exact title, case-insensitive; else substring; more than one hit returns the candidate list.
- Run is a snapshot: linked steps become text at `start_run`. A later prompt edit does not change a live run.
- `note` is required, at most 140 characters. `output` is optional; the last 4 KB is kept. `links` is optional.
- Runs dir: `Runs/<id>.json` under the library data directory, honouring `--data-dir` and `PROMPTBOARD_DATA_DIR`; default `~/Library/Application Support/PromptBoard/Runs/`. It sits beside `chain-state.json`, outside the watched `prompts` and `skills` folders.
- Write by temp file plus atomic rename. Read-modify-write holds an `flock` on `Runs/.lock`, reusing the `withExclusiveLock` pattern. It is not re-entrant: a run write never calls another locked write.
- Seats: 5 seats (L, l, C, r, R → violet, teal, amber, coral, pink) times 2 registers (high = filled triangle, low = outline circle). A seat with a live run is never taken away. A 6th live project shares the least-busy seat with a number badge.
- Register is assigned at `start_run`, stored in the run, never recomputed. 1st run on a folder = high, 2nd = low, 3rd and later = low with a number badge.
- Worktrees resolve to the main repo root through the git common dir. A folder outside a git repo uses itself as `repoRoot`.
- `repeatMax` N means N passes in total. `again` past max pauses the run in `needs_you`; it is not an error.
- `mark_step` on a non-current step is rejected. A locked step is one that is done or running.
- Errors: `invalidParams` for missing or malformed arguments, `domainError` (an `isError` result) for state problems.
- Every agent call updates `lastAgentCallAt`.
- Banners need the signed bundle built by `scripts/make-app.sh`; they do not work under `swift run`.
- Code comments only where the why is not obvious. No docstrings. Match the file's density.
- Branch: stack every PR on `feature/live-runs`. **Merge commits only, never squash a stack.**
- Baseline: `swift test` = **289 tests passing** (measured 2026-11-25 in this worktree). Every PR ends green. Check counts against the real total, never a typed number.
- Test command (filtered): `swift test 2>&1 | grep -E 'FAIL|ERROR|passed|failed' | tail -n 80`. Build check for App and CLI PRs: `swift build 2>&1 | tail -n 120` (expect `Build complete!`).
- **Feature flag:** `LiveRunsFlag.isEnabled` reads `(UserDefaults(suiteName: "com.arya.PromptBoard") ?? .standard).bool(forKey: "liveRunsEnabled")` (`UserDefaults(suiteName:)` returns nil when the name is the app's own bundle id, so the fallback reads the same domain), so the app and the MCP process read the same key. While false: no Runs tab, no run tools in `tools/list`, no badge or banner, Enter on a chain behaves as today. Turn on with `defaults write com.arya.PromptBoard liveRunsEnabled -bool true`. PR 19 deletes the flag.
- Tiers: **Unit** = pure Kit logic. **Behavioural** = Kit flows against a temp data dir (files, locks, MCP call sequences through `RunService`), or an App flow checked with a debug notification. **Smoke** = a real app run before ship.
- App verification (no App test target): Kit tests for the same logic, `swift build`, then a debug notification with `PROMPTBOARD_DEBUG=1`, read back with `log stream --predicate 'eventMessage CONTAINS "PromptBoardDebug"' --style compact`. Post with:
  `xcrun swift -e 'import Foundation; DistributedNotificationCenter.default().postNotificationName(.init("com.arya.PromptBoard.debug.<name>"), object: "<arg>", userInfo: nil, deliverImmediately: true)'`

## Review Focus

Failure modes the spec implies but does not test, most likely first. Each has a test in the task that owns the code.

1. **Two agents call `mark_step` on one run at once.** Two MCP processes read the same run, both advance, one write is lost. Test `concurrentMarkStepAdvancesOnce` (Task 7) and `concurrentUpdatesNeverLoseWrites` (Task 5).
2. **A corrupt or half-written run JSON.** A crash mid-write, a hand edit, or Foundation's atomic temp file sitting in `Runs/`. `list()` must skip it and `update` must not overwrite it. Test `corruptAndTempFilesAreSkipped` and `updateOnCorruptRunThrowsAndKeepsBytes` (Task 5).
3. **A chain deleted or renamed mid-run.** The run must keep going from its snapshot, and Save back must not recreate a deleted chain. Test `deletedChainDoesNotStopRun` (Task 6) and `saveBackUnavailableWhenChainDeleted` (Task 9).
4. **A step edited while the agent holds it.** The agent's next call must return `{reread: true}` once and change nothing, then work. Test `editRunningStepGivesRereadOnce` (Task 8).
5. **A folder path with a symlink or a worktree.** Both must land on the main repo's seat, not a new one. Test `symlinkAndWorktreeResolveToMainRoot` (Task 4) and `worktreeRunSharesRepoSeat` (Task 6).

## Plan calls (owner may overrule)

1. **Schema additions to spec §6.1** (the spec marks it a draft): `Run.ordinal` (nth live run of the repo root at start), `Run.seatShare` (1 = seat owner, 2+ = sharing project, O4), `Run.saveOfferDismissed`, `Step.agentReadVersion` (for the one-time reread), `Step.textEdited` (for O5 link-keeping). All written once or by one owner.
2. **Seat order:** "lowest free seat" = `Seat.allCases` order L, l, C, r, R.
3. **No eviction in v1:** with 5 seats taken, a new repo root always shares the least-busy seat (fewest live runs, ties by seat order). Eviction is v3.
4. **Missing linked prompt at `start_run`:** the step is left out of the snapshot (`ChainStepList.rows` keeps a `.missing` row, but selection skips it via `readyIndices`). A chain with no resolvable steps fails with `chain has no steps`.
5. **Banner fallback:** when `Bundle.main.bundleIdentifier` is nil (`swift run`), the notifier logs `PromptBoardDebug banner …` instead of an AppKit alert panel. A modal alert per failed run would block the debug flow. The banner itself is checked in the signed-app smoke (Task 19).
6. **Chain repeat syntax:** a line `repeat: N` right after a step in the chain body. Older app versions ignore any line that is not `- @<uuid>` or a fence (`Chain.swift:55-78`), so old files and old readers both work.
7. **"Save as new chain…"** uses a title field inside the save-back sheet and calls `store.addChain`. `ChainEditorView` is not changed.
8. **Edit anyway** is a UI confirm only. `RunService` allows an update on any step whose version matches; removal of a done or running step is always rejected.

## PR table

| # | Title | Scope (modules/files) | ~Lines | Depends on | Tests (tier) | Verify by |
|---|---|---|---|---|---|---|
| 1 | Refactor: extract `withExclusiveFileLock(at:)` | `FileLock.swift` (new), `LibraryRepository.swift:340-360` | 70 | — (independent) | 2 Unit | `swift test --filter FileLockTests`; full suite 291 |
| 2 | Kit: chain step repeat max | `Chain.swift`, `LibraryRepository.swift:299-330`, `+Chains.swift:7-32`, `ChainDraft.swift`, `LibraryStore.swift:89-133,379`, `Commands.swift:85`, `AppState.swift:152`, `ItemDetailView.swift:186` | 250 | — (independent) | 8 Unit | `swift test --filter ChainRepeatTests` |
| 3 | Kit: `Run` model, report limits, errors, flag | `Run.swift`, `RunError.swift`, `LiveRunsFlag.swift` (new) | 190 | — (independent) | 5 Unit | `swift test --filter RunModelTests` |
| 4 | Kit: `RepoRoot` + `SeatRegistry` | `RepoRoot.swift`, `SeatRegistry.swift` (new) | 180 | 3 | 6 Unit | `swift test --filter SeatRegistryTests` |
| 5 | Kit: `RunRepository` | `RunRepository.swift` (new), `LibraryRepository.swift:25` | 220 | 1, 3, 4 | 4 Unit, 3 Behavioural | `swift test --filter RunRepositoryTests` |
| 6 | Kit: `RunService` start + end, chain lookup | `RunService.swift` (new), `+Chains.swift` | 250 | 2, 5 | 2 Unit, 9 Behavioural | `swift test --filter RunStartTests` |
| 7 | Kit: `RunService` next + mark | `RunService+Steps.swift` (new) | 280 | 6 | 11 Behavioural | `swift test --filter RunStepTests` |
| 8 | Kit: `RunService` edits + user actions | `RunService+Edits.swift` (new) | 260 | 7 | 12 Behavioural | `swift test --filter RunEditTests` |
| 9 | Kit: `RunSaveBack` | `RunSaveBack.swift` (new) | 180 | 2, 3 (parallel with 4-8) | 6 Unit, 1 Behavioural | `swift test --filter RunSaveBackTests` |
| 9a | Kit: `RunService` input limits (catch-up) | `RunService.swift`, `RunService+Steps.swift`, `RunService+Edits.swift` | 60 | 9 | 1 Behavioural, 2 Unit | `swift test --filter RunStartTests`, `RunStepTests`, `RunEditTests` |
| 10 | CLI: 5 run tools over MCP (flagged) | `RunToolbox.swift` (new), `PromptToolbox.swift:153-176`, `MCPCommand.swift:13-29,53-54,74-96` | 290 | 9a | 3 Behavioural (MCP pipe) | pipe script (Task 10 Step 5) |
| 11 | Kit: `RunPresentation` + `RunAlerts` | `RunPresentation.swift`, `RunAlerts.swift` (new), `ChainProgressView.swift` | 190 | 3 (parallel with 4-10) | 8 Unit | `swift test --filter RunPresentationTests` |
| 12 | Kit: `RunStore` (watch + user actions) | `RunStore.swift` (new) | 200 | 8, 11 | 5 Behavioural | `swift test --filter RunStoreTests` |
| 12a | Refactor: extract `progressBar` from `QuickInsertView` | `ChainProgressBar.swift` (new), `QuickInsertView.swift:161,403-425` | 40 | — (independent) | none (pure move) | `swift build`; `swift test` green |
| 13 | App: Runs tab, read-only (flagged) | `QuickInsertModel.swift:14,36-44,73-75`, `QuickInsertView.swift:19-57`, `RunsTabView.swift` (new), `RunShapes.swift` (new), `QuickInsertController.swift:19`, `AppDelegate.swift:20-24`, `DebugHooks.swift` | 320 | 12, 12a | Behavioural (debug) | `swift build`; debug `runsDump` |
| 14 | App: Runs tab actions + keyboard | `RunsTabView.swift`, `QuickInsertModel.swift`, `QuickInsertController.swift:315-368`, `DebugHooks.swift` | 210 | 13 | Behavioural (debug) | debug `runAction` |
| 15 | App: live step edits in Runs tab | `RunsTabView.swift`, `RunStepEditor.swift` (new), `DebugHooks.swift` | 220 | 14 | Behavioural (debug) | debug `runEditStep` |
| 16 | App: save back sheet | `RunSaveBackSheet.swift` (new), `RunsTabView.swift`, `QuickInsertModel.swift`, `DebugHooks.swift` | 240 | 9, 14 | Behavioural (debug) | debug `runSaveBack` + `promptboard get` |
| 17 | App: menu bar badge, banner, "N running" badge | `StatusItemController.swift:18-22`, `RunAlertNotifier.swift` (new), `AppDelegate.swift`, `QuickInsertView.swift:140-160` | 200 | 12 | Behavioural (debug) | debug `runsDump` + log `banner` |
| 18 | App: repeat max control in the chain editor | `QuickInsertView.swift:329-378`, `QuickInsertModel.swift:277-280` | 90 | 2 (parallel with 3-17) | Behavioural (debug) | debug `chainEditor` + `promptboard get` |
| 19 | Wire up: drop flag, Enter copies run instruction, README, smoke | `LiveRunsFlag.swift` (delete), `QuickInsertModel.swift:126-169`, `MCPCommand.swift`, `DebugHooks.swift:322-343`, `README.md` | 155 | 10, 15, 16, 17, 18 | 1 Smoke + Behavioural re-run | Task 19 smoke |

Phases and prerequisites:

- **P0 Foundation** = PRs 1-4. Prerequisite: none.
- **P1 Storage** = PR 5. Prerequisite: P0 lock helper, `Run`, `SeatRegistry`.
- **P2 Run engine** = PRs 6-9. Prerequisite: P1 `RunRepository`; PR 2 for chain repeat.
- **P3 MCP tools** = PR 10. Prerequisite: P2 `RunService` complete.
- **P4 App state** = PRs 11-12. Prerequisite: P2 `RunService` (PR 11 needs only `Run`).
- **P5 UI (flagged)** = PRs 12a, 13-18. Prerequisite: P4 `RunStore`; PR 12a needs nothing (merge it before PR 13); PR 16 needs PR 9; PR 18 needs only PR 2.
- **P6 Wire up** = PR 19. Prerequisite: P3 and P5.

```
P0                 P1        P2                         P3      P4            P5                      P6
PR1 --------------\
PR3 -> PR4 -------> PR5 ---> PR6 -> PR7 -> PR8 -------> PR10 ----------------------------------------\
PR2 ---------------------/                     \------> PR12 -> PR13 -> PR14 -> PR15 ---------------> PR19
PR3 ----------------------------------> PR11 ----------/                    \-> PR16 <- PR9         /
PR2 + PR3 -> PR9                                               PR12 -> PR17 --------------------------/
PR12a -> PR13 (independent refactor, merges before PR13)
PR2 -> PR18 -------------------------------------------------------------------------------------/
```

---

## Task 1 (PR 1) — Refactor: extract `withExclusiveFileLock(at:)`

**Prerequisite:** none. Pure move, no behaviour change.

**Files:**
- Create: `Sources/PromptBoardKit/FileLock.swift`
- Modify: `Sources/PromptBoardKit/LibraryRepository.swift:340-360` (body moves out; `withExclusiveLock` delegates)
- Test: `Tests/PromptBoardKitTests/FileLockTests.swift` (new)

**Interfaces:**
```swift
// Produces (internal to Kit)
func withExclusiveFileLock<T>(at lockFileURL: URL, timeout: Duration = .seconds(5), _ body: () throws -> T) throws -> T
// creates the parent directory, opens O_CREAT|O_WRONLY|O_CLOEXEC, flock LOCK_EX|LOCK_NB poll every 20 ms,
// throws LibraryRepositoryError.lockTimeout(path:) after `timeout`
// LibraryRepository.withExclusiveLock(_:) keeps its signature: try ensureDirectory(libraryURL); return try withExclusiveFileLock(at: lockFileURL, body)
```

- [ ] **Step 1: failing tests (Unit)**
  - `secondLockerWaitsForFirst`: thread A holds the lock and sleeps 200 ms; thread B starts 50 ms later → `bStart >= aEnd`.
  - `lockTimesOut`: hold the lock on thread A, call with `timeout: .milliseconds(100)` on B → throws `.lockTimeout(path: lockURL.path)`.
- [ ] **Step 2:** `swift test --filter FileLockTests` → FAIL (`cannot find 'withExclusiveFileLock' in scope`).
- [ ] **Step 3:** move the loop from `LibraryRepository.swift:341-360` into `FileLock.swift`; keep the existing comment about the sidecar inode.
- [ ] **Step 4:** `swift test --filter FileLockTests` → 2 passed. Full suite → 291 passed.
- [ ] **Step 5:** commit `refactor(kit): extract withExclusiveFileLock from the library repository`.

## Task 2 (PR 2) — Kit: chain step repeat max (R3)

**Prerequisite:** none.

**Files:**
- Modify: `Sources/PromptBoardKit/Chain.swift:3-35` (field, init, decoder), `:39-78` (render/parse)
- Modify: `Sources/PromptBoardKit/LibraryRepository.swift:299-314` (`readChain` sets `repeatMax`), `:316-330` (`writeChain` renders it)
- Modify: `Sources/PromptBoardKit/LibraryRepository+Chains.swift:7-17` (`addChain`), `:20-32` (`updateChain`)
- Modify: `Sources/PromptBoardKit/ChainDraft.swift` (field, setter, remap in move/remove, `init(chain:)` copies it)
- Modify: `Sources/PromptBoardKit/LibraryStore.swift:89-105` (`addChain`, `updateChain` pass through), `:121-131` (`saveChain` passes `draft.repeatMax`)
- Modify the other `ChainBody.render` callers so the `repeat:` line is not dropped: `Sources/PromptBoardKit/LibraryStore.swift:379` (reload fingerprint, so a repeat-only change reloads), `Sources/PromptBoardCLI/Commands.swift:85` (`get` output), `Sources/PromptBoardApp/AppState.swift:152` (copy), `Sources/PromptBoardApp/Overlay/ItemDetailView.swift:186` (detail text). Each passes `chain.repeatMax`.
- Test: `Tests/PromptBoardKitTests/ChainRepeatTests.swift` (new)

**Interfaces:**
```swift
// Produces
public var repeatMax: [Int: Int]          // Chain: step index -> N passes in total; absent key = no repeat
public init(id: UUID = UUID(), title: String, steps: [Step], repeatMax: [Int: Int] = [:], group: String? = nil,
            createdAt: Date = Date(), updatedAt: Date = Date())
public init(from decoder: any Decoder) throws        // repeatMax = decodeIfPresent ?? [:]
public static func render(_ steps: [Chain.Step], repeatMax: [Int: Int] = [:]) -> String   // ChainBody: "repeat: N" line after the step
public static func parseRepeatMax(_ body: String) -> [Int: Int]                           // ChainBody: applies to the step just before; skips bad lines (non-numeric N, no step before) exactly as parse(_:) skips lines it cannot read, so indices match parse's steps
@discardableResult public func addChain(title: String, steps: [Chain.Step], repeatMax: [Int: Int] = [:], group: String? = nil) throws -> Chain
@discardableResult public func updateChain(id: UUID, title: String, steps: [Chain.Step], repeatMax: [Int: Int]? = nil) throws -> Chain  // nil keeps the stored map
public private(set) var repeatMax: [Int: Int]                     // ChainDraft
public mutating func setRepeatMax(_ passes: Int?, at index: Int)  // ChainDraft: nil or < 2 clears; clamps to 2...99
// LibraryStore.addChain / updateChain gain the same trailing repeatMax parameter
```

- [ ] **Step 1: failing tests (Unit)**
  - `repeatLineRoundTrips`: steps `[.custom("lint"), .linked(id)]`, `repeatMax [0: 3]` → `render` contains `"```\nlint\n```\nrepeat: 3"`; `parseRepeatMax(render(...)) == [0: 3]`.
  - `oldReaderIgnoresRepeatLine`: `ChainBody.parse(render(steps, repeatMax: [0: 3])) == steps`.
  - `repeatInsideFenceIsText`: `.custom("repeat: 9")` → `parseRepeatMax == [:]`, text unchanged.
  - `oldBodyHasNoRepeat`: a body without `repeat:` → `[:]`.
  - `chainJSONWithoutRepeatDecodes`: JSON of a chain minus the `repeatMax` key decodes with `repeatMax == [:]`.
  - `updateChainNilKeepsRepeat`: `addChain(..., repeatMax: [1: 4])`, `updateChain(id:, title:, steps:)` → reload has `[1: 4]`.
  - `draftMoveRemapsRepeat`: 3 steps, `[0: 3]`, select 0, `moveSelectedStep(by: 1)` → `[1: 3]`; `removeSelectedStep()` on that step → `[:]`.
  - `draftRepeatBelowTwoClears`: `setRepeatMax(1, at: 0)` → `[:]`; `setRepeatMax(150, at: 0)` → `[0: 99]`.
- [ ] **Step 2:** `swift test --filter ChainRepeatTests` → FAIL (`extra argument 'repeatMax' in call`).
- [ ] **Step 3:** implement. `swift build` must compile all three targets (no caller changes needed thanks to defaults).
- [ ] **Step 4:** `swift test --filter ChainRepeatTests` → 8 passed. Full suite green; existing `ChainModelTests` unchanged.
- [ ] **Step 5:** commit `feat(kit): repeat max on chain steps`.

## Task 3 (PR 3) — Kit: `Run` model, report limits, errors, flag

**Prerequisite:** none.

**Files:**
- Create: `Sources/PromptBoardKit/Run.swift`, `Sources/PromptBoardKit/RunError.swift`, `Sources/PromptBoardKit/LiveRunsFlag.swift`
- Test: `Tests/PromptBoardKitTests/RunModelTests.swift` (new)

**Interfaces:**
```swift
public struct Run: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case running, needsYou = "needs_you", failed, stale, ended }
    public enum Outcome: String, Codable, Sendable { case complete, aborted }
    public enum Seat: String, Codable, CaseIterable, Sendable { case farLeft = "L", left = "l", center = "C", right = "r", farRight = "R" }
    public enum Register: String, Codable, Sendable { case high, low }
    public struct Step: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Sendable { case pending, running, done, skipped, looping, needsYou = "needs_you", failed }
        public enum Origin: String, Codable, Sendable { case chain, user, agent }
        public var index: Int; public var text: String; public var origin: Origin; public var promptID: UUID?
        public var repeatMax: Int?; public var passes: Int; public var status: Status; public var version: Int
        public var editedAfterRun: Bool; public var textEdited: Bool; public var agentReadVersion: Int?
        public var note: String?; public var userNote: String?; public var output: String?; public var links: [String]
        public var updatedAt: Date
        public init(index: Int, text: String, origin: Origin, promptID: UUID? = nil, repeatMax: Int? = nil, now: Date)
        // passes 0, status .pending, version 1, editedAfterRun false, textEdited false, links []
    }
    public let id: UUID; public let chainId: UUID; public let chainTitle: String
    public let folder: String; public let repoRoot: String
    public let seat: Seat; public let seatShare: Int; public let register: Register; public let ordinal: Int
    public var status: Status; public let startedAt: Date; public var lastAgentCallAt: Date
    public var endedAt: Date?; public var outcome: Outcome?; public var endNote: String?
    public var currentStep: Int; public var steps: [Step]; public var saveOfferDismissed: Bool
    public var isLive: Bool { get }                       // status != .ended
    public var badge: Int? { get }                        // seatShare > 1 ? seatShare : (ordinal >= 3 ? ordinal : nil)
    public static func register(forOrdinal ordinal: Int) -> Register   // 1 → .high, else .low
}

public enum RunReport {
    public static let noteLimit = 140
    public static let outputByteLimit = 4096
    public static func validatedNote(_ note: String?) throws -> String   // RunError.invalidParams
    public static func keptOutput(_ output: String?) -> String?          // last 4096 UTF-8 bytes
}

public struct ChainCandidate: Codable, Equatable, Sendable { public let title: String; public let id: UUID }

public enum RunError: Error, Equatable, Sendable {
    case invalidParams(String)
    case chainNotFound, ambiguousChain(name: String, candidates: [ChainCandidate]), emptyChain, folderDoesNotExist
    case runNotFound, runEnded, notCurrentStep(step: Int, current: Int), againWithoutRepeat
    case stepChanged, lockedStepRemoval, addBeforeCurrent, notWaiting
    public var message: String { get }
    public var isInvalidParams: Bool { get }
}

public enum LiveRunsFlag { public static var isEnabled: Bool { get } }   // see Global Constraints
```
`keptOutput` must not split a UTF-8 scalar: take the last 4096 bytes, then drop leading continuation bytes (`byte & 0xC0 == 0x80`) before decoding.

Messages (verbatim, used by every later task): `chain not found` · `ambiguous chain "<name>": candidates [<title> (<uuid>), …]` · `chain has no steps` · `folder does not exist` · `run not found` · `run has ended` · `step <n> is not the current step (<current>)` · `step has no repeat max` · `step changed, reload` · `cannot remove a done or running step` · `steps can only be added after the current step` · `run is not waiting for you`. Invalid params: `mark_step requires note` · `note too long (max 140)` · `end_run aborted requires note`.

- [ ] **Step 1: failing tests (Unit)**
  - `runJSONUsesSpecValues`: a run with `seat .center`, `register .high`, `status .needsYou`, a step with `origin .chain` encoded with `CanonicalJSON.makeEncoder()` → JSON contains `"seat":"C"`, `"register":"high"`, `"status":"needs_you"`, `"origin":"chain"`, `"endedAt":null` is absent or null; decodes back equal.
  - `noteRules`: `validatedNote(nil)` and `validatedNote("  ")` throw `.invalidParams("mark_step requires note")`; 141 × `"a"` throws `.invalidParams("note too long (max 140)")`; 140 × `"a"` returns it.
  - `outputKeepsLast4KB`: 5000 × `"a"` → `utf8.count == 4096`, ends with `"a"`; `nil` → `nil`.
  - `outputNeverSplitsScalar`: `"x" + String(repeating: "é", count: 3000)` → no `"\u{FFFD}"`, `utf8.count <= 4096`, `hasSuffix("é")`.
  - `badgeRules`: `ordinal 2` → nil; `ordinal 3` → 3; `seatShare 2, ordinal 1` → 2.
- [ ] **Step 2:** `swift test --filter RunModelTests` → FAIL (`cannot find 'Run' in scope`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** `swift test --filter RunModelTests` → 5 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): run model, report limits and run errors`.

## Task 4 (PR 4) — Kit: `RepoRoot` + `SeatRegistry` (R10, R13, O4)

**Prerequisite:** PR 3 (`Run.Seat`).

**Files:**
- Create: `Sources/PromptBoardKit/RepoRoot.swift`, `Sources/PromptBoardKit/SeatRegistry.swift`
- Test: `Tests/PromptBoardKitTests/SeatRegistryTests.swift` (new)

**Interfaces:**
```swift
public enum RepoRoot {
    public static func resolve(folder: URL) -> URL
    // resolvingSymlinksInPath + standardized; walk up for ".git":
    // directory → its parent; file "gitdir: <path>" → read <path>/commondir (relative to <path>) → parent of that dir;
    // no ".git" up to "/" → the folder itself
}
public struct SeatRegistry: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable { public var seat: Run.Seat; public var repoRoot: String; public var lastUsedAt: Date }
    public var seats: [Entry]
    public init(seats: [Entry] = [])
    public mutating func claim(repoRoot: String, liveRunCount: [Run.Seat: Int], now: Date) -> (seat: Run.Seat, share: Int)
    // known root → its seat, lastUsedAt = now, share = 1-based position among entries on that seat
    // new root, free seat → first free in Seat.allCases, share 1
    // all 5 taken → seat with fewest live runs (ties: allCases order), append entry, share = entries on that seat
}
```

- [ ] **Step 1: failing tests (Unit)**
  - `symlinkAndWorktreeResolveToMainRoot` (Review Focus 5): temp `main/.git/worktrees/feat/commondir` = `"../..\n"`, `wt/.git` file = `"gitdir: <tmp>/main/.git/worktrees/feat\n"`, symlink `link -> main`. `resolve(wt/sub)`, `resolve(link)`, `resolve(main/Sources)` all equal `main` (compare `resolvingSymlinksInPath().path`).
  - `folderOutsideGitIsItsOwnRoot`: plain temp dir → itself; a trailing slash gives the same path.
  - `firstRootsFillSeatsInOrder`: 5 new roots → `[.farLeft, .left, .center, .right, .farRight]`, each `share == 1`.
  - `knownRootKeepsSeat`: claim A, claim B, claim A → A's seat both times, `lastUsedAt` updated.
  - `sixthRootSharesLeastBusySeat` (O4): 5 seats, `liveRunCount = [.farLeft: 2, .left: 1, .center: 1, .right: 0, .farRight: 1]` → `(.right, 2)`.
  - `liveSeatNeverReassigned`: after the 6th claim, the original `.right` owner still claims `(.right, 1)`.
- [ ] **Step 2:** `swift test --filter SeatRegistryTests` → FAIL (`cannot find 'RepoRoot'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 6 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): repo root resolution and seat registry`.

## Task 5 (PR 5) — Kit: `RunRepository` (R2 storage)

**Prerequisite:** PRs 1, 3, 4.

**Files:**
- Create: `Sources/PromptBoardKit/RunRepository.swift`
- Modify: `Sources/PromptBoardKit/LibraryRepository.swift:25` (add `runsDirectoryURL` beside `chainStateURL`)
- Test: `Tests/PromptBoardKitTests/RunRepositoryTests.swift` (new)

**Interfaces:**
```swift
// Consumes: withExclusiveFileLock(at:timeout:_:), Run, SeatRegistry, CanonicalJSON.makeEncoder()
// Produces
public var runsDirectoryURL: URL { get }                 // LibraryRepository: directoryURL/Runs
public struct RunRepository: Sendable {
    public let runsDirectoryURL: URL
    public init(directoryURL: URL)                        // runsDirectoryURL = directoryURL/Runs
    public func list() -> [Run]                           // every decodable Runs/*.json except seats.json
    public func run(id: UUID) throws -> Run               // RunError.runNotFound if missing or undecodable
    public func create(_ makeRun: (inout SeatRegistry, _ liveRuns: [Run]) throws -> Run) throws -> Run
    // one lock: read seats.json + live runs, call makeRun, write seats.json then <id>.json
    @discardableResult
    public func update(id: UUID, _ change: (inout Run) throws -> Void) throws -> Run
    // lock, read, change, atomic write; a throw from `change` writes nothing
    public func seats() -> SeatRegistry
}
```
Lock file: `Runs/.lock`. Writes: `Data.write(to:options: .atomic)`.

- [ ] **Step 1: failing tests**
  - Unit `runsDirHonoursDataDir`: `RunRepository(directoryURL: tmp).runsDirectoryURL == tmp/Runs`; `LibraryRepository(directoryURL: tmp, …).runsDirectoryURL` equal; path does not start with `libraryURL.path`.
  - Unit `createWritesRunAndSeats`: `create` → `Runs/<id>.json` and `Runs/seats.json` exist; `run(id:)` equals the returned run.
  - Unit `corruptAndTempFilesAreSkipped` (Review Focus 2): write `"{oops"` to `Runs/<uuid>.json`, `"x"` to `Runs/.dat.nosync1.tmp`, plus one good run → `list().count == 1`.
  - Unit `updateOnCorruptRunThrowsAndKeepsBytes` (Review Focus 2): `update(id: corruptID)` throws `.runNotFound`; file bytes unchanged.
  - Behavioural `concurrentUpdatesNeverLoseWrites` (Review Focus 1): `DispatchQueue.concurrentPerform(iterations: 50)` each `update { $0.steps[0].passes += 1 }` → `passes == 50`.
  - Behavioural `throwingChangeWritesNothing`: `update { $0.currentStep = 5; throw RunError.notWaiting }` → reread `currentStep == 0`.
  - Behavioural `runWritesNeverTouchLibrary`: snapshot every file under `libraryURL` (`Data`), create + 3 updates → equal.
- [ ] **Step 2:** `swift test --filter RunRepositoryTests` → FAIL (`cannot find 'RunRepository'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 7 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): run repository with per-run files under Runs/`.

## Task 6 (PR 6) — Kit: `RunService` start + end, chain lookup (R2, R4, R10, R13, R14 ending)

**Prerequisite:** PRs 2, 5.

**Files:**
- Create: `Sources/PromptBoardKit/RunService.swift`
- Modify: `Sources/PromptBoardKit/LibraryRepository+Chains.swift` (add `chains(matching:)` after `:57`)
- Test: `Tests/PromptBoardKitTests/RunStartTests.swift` (new)

**Interfaces:**
```swift
// Consumes: RunRepository.create/update, SeatRegistry.claim, RepoRoot.resolve, LibraryRepository.load(), Chain.steps, Chain.repeatMax
// Produces
public func chains(matching name: String) throws -> [Chain]   // LibraryRepository: exact title case-insensitive, else case-insensitive substring
public struct RunService: Sendable {
    public struct Started: Equatable, Sendable {
        public let runID: UUID; public let steps: [String]; public let seat: Run.Seat; public let register: Run.Register
    }
    public init(library: LibraryRepository, runs: RunRepository, now: @escaping @Sendable () -> Date = { Date() })
    public func startRun(chain name: String, folder: String) throws -> Started
    public func endRun(runID: UUID, outcome: Run.Outcome, note: String?) throws
    public static func instruction(forChainTitle title: String) -> String   // Run the PromptBoard chain "<title>" with start_run.
}
```
`startRun`: check the folder (absolute path, exists, is a directory) → match chains → resolve steps from one `load()` by enumerating `chain.steps` with their own index (`ChainStepList.rows` hides the prompt id, so it is not used): a linked step whose prompt exists becomes a snapshot step (prompt content, `promptID` kept), a linked step whose prompt is missing is dropped (Plan call 4), a custom step keeps its text, and each kept step takes `chain.repeatMax[index]` at that moment, so a dropped step can never shift a later step's repeat → **then** take the runs lock in `create` (library read happens before the runs lock, never inside it). `ordinal` = live runs with the same `repoRoot` + 1. Step 0 is `.running`, run `.running`, `currentStep` 0. `endRun`: `.complete` or `.aborted` (note required) → `status .ended`, `outcome`, `endedAt`, `endNote`.

- [ ] **Step 1: failing tests**
  - Unit `instructionText`: `instruction(forChainTitle: "ship") == "Run the PromptBoard chain \"ship\" with start_run."`
  - Unit `nameMatchRules`: chains "ship", "ship v2", "Review" → `chains(matching: "SHIP")` = ["ship"]; `"shi"` = 2 hits; `"nope"` = [].
  - Behavioural `startRunSnapshotsResolvedSteps`: prompt P content "Write the spec", chain "ship" = `[.linked(P), .custom("review it")]` with `repeatMax [1: 3]` → `steps == ["Write the spec", "review it"]`; file step 0 `promptID == P.id`, `origin == .chain`, `status == .running`; step 1 `repeatMax == 3`.
  - Behavioural `missingLinkedStepKeepsLaterRepeat`: chain `[.linked(P), .linked(deletedID), .custom("review it")]` with `repeatMax [2: 3]` → `steps == ["Write the spec", "review it"]`; file step 1 (`"review it"`) has `repeatMax == 3`, step 0 has `nil`.
  - Behavioural `ambiguousAndMissingNames`: `"shi"` throws `.ambiguousChain(name: "shi", candidates:)` with 2 candidates (titles + ids); `"nope"` throws `.chainNotFound`; a chain whose only step links a deleted prompt throws `.emptyChain`.
  - Behavioural `missingFolderRejected`: `folder: tmp/none` throws `.folderDoesNotExist`. (The relative `folder: "relative/dir"` → `.invalidParams` check lands in PR 9a.)
  - Behavioural `registerAssignedOnceAtStart`: 3 runs on one folder → registers `[.high, .low, .low]`, `badge` of the 3rd == 3; `endRun` the 1st, reread the 2nd → still `.low`.
  - Behavioural `worktreeRunSharesRepoSeat` (Review Focus 5): run on `main`, run on its worktree → same `seat`, `repoRoot == main`.
  - Behavioural `deletedChainDoesNotStopRun` (Review Focus 3): start, `deleteChain(id:)`, then `endRun(.complete)` succeeds and the run file still holds both steps.
  - Behavioural `endRunRules`: `.aborted` with nil note throws `.invalidParams("end_run aborted requires note")`; second `endRun` throws `.runEnded`.
  - Behavioural `startRunNeverWritesLibrary`: bytes of every file under `libraryURL` equal before and after start + end; editing P's content after start leaves the run's step 0 text "Write the spec".
- [ ] **Step 2:** `swift test --filter RunStartTests` → FAIL (`cannot find 'RunService'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 11 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): start and end chain runs`.

## Task 7 (PR 7) — Kit: `RunService` next + mark (R1, R3, R12, O2, O3)

**Prerequisite:** PR 6.

**Files:**
- Create: `Sources/PromptBoardKit/RunService+Steps.swift`
- Test: `Tests/PromptBoardKitTests/RunStepTests.swift` (new)

**Interfaces:**
```swift
// Consumes: RunRepository.update, RunReport.validatedNote/keptOutput
// Produces
public enum StepReply: Equatable, Sendable {
    case step(index: Int, text: String, version: Int, repeatMax: Int?, userNote: String?)
    case reread
    case waiting(reason: String?)
    case finished
}
public enum MarkStatus: String, Sendable { case done, again, failed, needsYou = "needs_you" }
extension RunService {
    public func nextStep(runID: UUID) throws -> StepReply
    public func markStep(runID: UUID, step: Int, status: MarkStatus, note: String?, output: String?, links: [String]) throws -> StepReply
}
```
At entry, before the `update`, `markStep` checks `links` and `step` range (limits land in PR 9a). Inside one `update`, in this order: ended → `.runEnded`; set `lastAgentCallAt`; run `.needsYou`/`.failed` → `.waiting(nil)`; (mark only) note check, then `step != currentStep` → `.notCurrentStep`; if `agentReadVersion != nil && != version` → store version, return `.reread`. Returning `.step` stores `agentReadVersion = version`. `done` → step `.done`, next pending becomes `.running`, or none left → run `.ended`/`.complete` and `.finished`. `again` → `passes += 1`; `passes >= repeatMax` → step and run `.needsYou`, `.waiting("repeat max reached")`; else step `.looping`, same step. `failed` / `needs_you` → step and run take that status, `.waiting(nil)`.

- [ ] **Step 1: failing tests (Behavioural, temp data dir, 3-step chain "ship")**
  - `walkStepsToFinish`: `nextStep` → `.step(index: 0, text: "Write the spec", version: 1, repeatMax: nil, userNote: nil)`; mark 0 done note "spec written" → `.step(index: 1, …)`; mark 1, mark 2 done → `.finished`; run `status .ended`, `outcome .complete`; step 0 `note == "spec written"`.
  - `noteValidation`: mark without note throws `.invalidParams("mark_step requires note")`; 141 chars throws `.invalidParams("note too long (max 140)")`.
  - `outputAndLinksStored`: output 5000 × "a" → stored `utf8.count == 4096`; links `["/path/spec.md", "https://github.com/x"]` stored in order.
  - `nonCurrentStepRejected`: mark step 1 while current is 0 → `.notCurrentStep(step: 1, current: 0)`.
  - `againWithoutRepeatRejected`: → `.againWithoutRepeat`.
  - `againLoopsUntilMax`: step with `repeatMax 3`: again → `.step` same index, `passes 1`, `.looping`; again → `passes 2`; again → `.waiting(reason: "repeat max reached")`, run `.needsYou`.
  - `needsYouWaits` (O2): mark `needs_you` → `.waiting(nil)`; `nextStep` → `.waiting(nil)`.
  - `failedPausesNotEnds` (O3): mark `failed` → run `.failed`, not `.ended`; `nextStep` → `.waiting(nil)`.
  - `endedRunRejectsCalls`: after `.finished`, `nextStep` throws `.runEnded`; unknown id throws `.runNotFound`.
  - `everyCallStampsLastAgentCall`: injected clock t0, t1, t2 → `lastAgentCallAt == t2` after start, next, mark.
  - Unit `inputLimitsRejected` (lands in PR 9a): `markStep` with 21 links, with one 2,049-character link, and with `step: 9` (out of range) each throws `.invalidParams`.
  - `concurrentMarkStepAdvancesOnce` (Review Focus 1): two threads `markStep(step: 0, .done, note: "a")` → exactly one returns `.step(index: 1, …)`, the other throws `.notCurrentStep(step: 0, current: 1)`; step 1 `status == .running`, `note == nil`.
- [ ] **Step 2:** `swift test --filter RunStepTests` → FAIL (`value of type 'RunService' has no member 'nextStep'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 11 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): next_step and mark_step semantics`.

## Task 8 (PR 8) — Kit: `RunService` edits + user actions (R5, O2, O3, R14 End)

**Prerequisite:** PR 7.

**Files:**
- Create: `Sources/PromptBoardKit/RunService+Edits.swift`
- Test: `Tests/PromptBoardKitTests/RunEditTests.swift` (new)

**Interfaces:**
```swift
public enum StepEdit: Equatable, Sendable {
    case add(at: Int?, text: String, repeatMax: Int?)          // nil = append; at <= currentStep → .addBeforeCurrent
    case update(step: Int, version: Int, text: String?, repeatMax: Int?)
    case remove(step: Int, version: Int)
}
extension RunService {
    public func editSteps(runID: UUID, edits: [StepEdit], origin: Run.Step.Origin) throws -> [Run.Step]
    // all edits in one update; any throw writes nothing; reindexes `index`; update: version += 1, text change sets textEdited
    public func continueRun(runID: UUID, note: String?) throws   // needs_you → running; step.userNote = note; step back to .running or .looping
    public func retryStep(runID: UUID) throws                    // failed → running, same step
    public func skipStep(runID: UUID) throws                     // failed → step .skipped, advance; none left → ended .complete
    public func endRunByUser(runID: UUID) throws                 // ended .aborted, endNote "ended in PromptBoard"
    public func dismissSaveOffer(runID: UUID) throws             // saveOfferDismissed = true
}
```
Wrong-state user actions throw `.notWaiting`. `editSteps` checks `step` range and clamps `repeatMax` at entry (limits land in PR 9a). User actions do not touch `lastAgentCallAt`.

- [ ] **Step 1: failing tests (11 Behavioural, 1 Unit)**
  - `addAfterCurrentAppends`: `.add(at: nil, text: "deploy", repeatMax: nil)` by `.agent` → 4 steps, last `origin .agent`, `status .pending`, `version 1`.
  - `addAtOrBeforeCurrentRejected`: current 1, `.add(at: 1, …)` → `.addBeforeCurrent`.
  - `staleVersionRejected` (R5): two `.update(step: 2, version: 1, text: …)` in a row → second throws `.stepChanged` (message `step changed, reload`).
  - `removeLockedStepRejected`: remove step 0 (done) and current (running) → `.lockedStepRemoval`.
  - `editsAreAllOrNothing`: `[.update(step: 2, version: 1, text: "x"), .remove(step: 0, version: 1)]` → throws, step 2 text unchanged, version 1.
  - `editRunningStepGivesRereadOnce` (Review Focus 4): agent `nextStep` (v1); user `.update(step: 0, version: 1, text: "Write the short spec")`; agent `markStep(0, .done, note: "a")` → `.reread`, step 0 still `.running`; agent `markStep` again → `.step(index: 1, …)`.
  - `editingLinkedStepMarksTextEdited`: update step 0 text → `textEdited == true`; update only `repeatMax` → `textEdited` stays false.
  - `continueCarriesUserNote` (O2): mark `needs_you`; `continueRun(note: "use main")` → `nextStep` returns `.step(index: 0, …, userNote: "use main")`.
  - `retrySkipEnd` (O3): failed → `retryStep` → `nextStep` returns step 0; failed again → `skipStep` → step 0 `.skipped`, `nextStep` returns step 1; `endRunByUser` → `outcome .aborted`, `endNote "ended in PromptBoard"`.
  - `userActionInWrongStateRejected`: `continueRun` on a running run → `.notWaiting`.
  - `editsNeverTouchChainFile`: chain file bytes equal after 3 edits + skip + end.
  - `editLimitsEnforced` (Unit; lands in PR 9a): `.update(step: 99, version: 1, text: "x", repeatMax: nil)` and `.remove(step: -1, version: 1)` each throw `.invalidParams`; `.add(at: nil, text: "a", repeatMax: 1)` stores no `repeatMax`; `.add(at: nil, text: "b", repeatMax: 500)` stores 99.
- [ ] **Step 2:** `swift test --filter RunEditTests` → FAIL (`cannot find 'StepEdit'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 12 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): live step edits and user run actions`.

## Task 9 (PR 9) — Kit: `RunSaveBack` (R14, O5)

**Prerequisite:** PRs 2, 3. Can run in parallel with PRs 4-8 (its behavioural test builds `Run` values by hand).

**Files:**
- Create: `Sources/PromptBoardKit/RunSaveBack.swift`
- Test: `Tests/PromptBoardKitTests/RunSaveBackTests.swift` (new)

**Interfaces:**
```swift
public enum RunSaveBack {
    public enum DiffLine: Equatable, Sendable { case same(String), added(String), removed(String) }
    public static func chainSteps(from run: Run) -> (steps: [Chain.Step], repeatMax: [Int: Int])
    // promptID != nil && !textEdited → .linked(promptID); else .custom(text). Only text and repeatMax; never notes, passes, outputs.
    public static func differs(_ run: Run, from chain: Chain) -> Bool
    public static func diffLines(_ run: Run, against chain: Chain, prompts: [Prompt]) -> [DiffLine]
    // labels: linked → prompt title or "missing", custom → first line; LCS over labels (steps are few, O(n*m) table)
    public static func canSaveBack(_ run: Run, chains: [Chain]) -> Bool   // run ended && chain id still present
}
```

- [ ] **Step 1: failing tests**
  - Unit `unchangedLinkedStepSavesAsLink` (O5): step with `promptID P`, `textEdited false` → `.linked(promptID: P)`.
  - Unit `editedLinkedStepSavesAsCustom` (O5): `textEdited true`, text "Write the short spec" → `.custom(text: "Write the short spec")`.
  - Unit `onlyTextAndRepeatAreSaved`: steps with notes, outputs, passes 2, `repeatMax 3` at index 1 → result steps + `[1: 3]`, nothing else.
  - Unit `untouchedRunDoesNotDiffer`: run snapshot of chain `[.linked(P), .custom("review it")]` → `differs == false`.
  - Unit `diffMarksAddedAndRemoved`: chain [A, B, C], run [A, C, D] → `[.same("A"), .removed("B"), .same("C"), .added("D")]`.
  - Unit `runningRunCannotSaveBack`: `status .running` → `canSaveBack == false`.
  - Behavioural `saveBackUnavailableWhenChainDeleted` (Review Focus 3): ended run, chain deleted with `deleteChain` → `canSaveBack(run, chains: store.chains) == false`; `repository.updateChain(id:)` throws `.chainNotFound` and no new `.md` appears.
- [ ] **Step 2:** `swift test --filter RunSaveBackTests` → FAIL (`cannot find 'RunSaveBack'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 7 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): save a run back to its chain`.

## Task 9a (PR 9a) — Kit: `RunService` input limits (catch-up for PRs 6-8)

**Prerequisite:** PR 9. PRs 6-8 were built before these limits joined Tasks 6-8; this PR lands only what the built code lacks (the `editSteps` step-range check already exists in `RunService+Edits.swift:95`).

**Files:**
- Modify: `Sources/PromptBoardKit/RunService.swift` (`startRun`, before the `fileExists` check at `:26`)
- Modify: `Sources/PromptBoardKit/RunService+Steps.swift` (`markStep`, at entry before `runs.update` at `:28`)
- Modify: `Sources/PromptBoardKit/RunService+Edits.swift` (`editSteps`, clamp `repeatMax` in `.add` and `.update`)
- Test: `Tests/PromptBoardKitTests/RunStartTests.swift`, `RunStepTests.swift`, `RunEditTests.swift` (add one test each)

**Interfaces:** none new. Limits as in Task 10: `startRun` `folder` must start with `/` else `.invalidParams`; `markStep` `links` at most 20 entries, each at most 2,048 characters, and `step` within `0..<steps.count`, each else `.invalidParams`; `editSteps` `repeatMax` clamped (not rejected) to 2...99, below 2 means none.

- [ ] **Step 1: failing tests**
  - Behavioural `relativeFolderRejected` (`RunStartTests`): `folder: "relative/dir"` throws `.invalidParams`.
  - Unit `inputLimitsRejected` (`RunStepTests`): `markStep` with 21 links, with one 2,049-character link, and with `step: 9` (out of range) each throws `.invalidParams`.
  - Unit `editLimitsEnforced` (`RunEditTests`): `.update(step: 99, version: 1, text: "x", repeatMax: nil)` and `.remove(step: -1, version: 1)` each throw `.invalidParams` (already green); `.add(at: nil, text: "a", repeatMax: 1)` stores no `repeatMax`; `.add(at: nil, text: "b", repeatMax: 500)` stores 99.
- [ ] **Step 2:** `swift test --filter RunStartTests`, `RunStepTests`, `RunEditTests` → the three new tests FAIL (red first); every older test stays green.
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → `RunStartTests` 12 passed, `RunStepTests` 12 passed, `RunEditTests` 13 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): enforce run input limits`.

## Task 10 (PR 10) — CLI: 5 run tools over MCP, flagged (R1, R11)

**Prerequisite:** PR 9a.

**Files:**
- Create: `Sources/PromptBoardCLI/RunToolbox.swift` (JSON mapping and argument parsing only; no Kit payload type, no input validation)
- Modify: `Sources/PromptBoardCLI/PromptToolbox.swift:157` (`makeTool` from `private` to internal; no other change)
- Modify: `Sources/PromptBoardCLI/MCPCommand.swift:13-17` (build `RunService` from `location`), `:23-29` (init takes it), `:53-54` (`tools/list` appends run tools when `LiveRunsFlag.isEnabled`), `:74-96` (`tools/call` tries `RunToolbox.call` first, but only when `LiveRunsFlag.isEnabled`; with the flag off a run tool name falls through to the existing unknown-tool error)
- Test: no Kit test file; `PromptBoardCLI` has no test target, so the 3 checks below run as MCP pipe scripts (Behavioural).

**Interfaces:**
```swift
// CLI
enum RunToolbox {
    static var toolDefinitions: [[String: Any]] { get }   // start_run, next_step, mark_step, edit_steps, end_run (spec §7 arguments)
    static func call(name: String, arguments: [String: Any], service: RunService) -> PromptToolbox.CallOutcome?  // nil = not a run tool
    // private mapping, snake_case keys:
    //   StepReply .step → {"index","text","version","repeat_max"?,"user_note"?}; .reread → {"reread":true}
    //   .waiting(r) → {"status":"waiting","reason"?}; .finished → {"finished":true}
    //   Started → {"run_id","steps","seat","register"}; steps → {"steps":[{"index","text","version","status","repeat_max"?}]}
    //   edits(from:) throws RunError.invalidParams on bad shape; runID(from:) → invalidParams("run_id must be a UUID")
}
final class MCPStdioServer { init(repository: LibraryRepository, runService: RunService) }
```
`RunError` maps: `isInvalidParams` → `.invalidParams(message)`, else `.domainError(message)`. `end_run` success → `{"ended":true}`. `start_run` description tells the agent: an ambiguous name returns candidates, ask the user.

Input limits are enforced in `RunService` (Kit, Tasks 6, 7 and 8; built in PR 9a), at the entry of each method that takes the argument, throwing `RunError.invalidParams`: `startRun` `folder` an absolute path (starts with `/`); `markStep` `links` at most 20 entries, each at most 2,048 characters, and `step` within `0..<steps.count`; `editSteps` `step` within `0..<steps.count`, and `repeatMax` clamped (not rejected) to 2...99 as `ChainDraft.setRepeatMax` does (below 2 means none). `RunToolbox` only maps `RunError.invalidParams` to `-32602`.

- [ ] **Step 1: failing checks (Behavioural, MCP pipe)** (the rejected-scheme rule for links is the Unit test `openableLinks` in Task 11)
  - `replyShapes`: `next_step` and `start_run` replies carry snake_case keys (`repeat_max`, `user_note`, `run_id`, `seat == "C"`, `register == "high"`), nil optionals are absent keys; `.reread` → `{"reread":true}`; `.finished` → `{"finished":true}`.
  - `editsAndRunIDParse`: `edit_steps` with `[{"op":"add","text":"x"},{"op":"update","step":2,"version":1,"text":"y"},{"op":"remove","step":3,"version":2}]` is accepted; `[{"op":"move"}]` and `[{"op":"update","step":2}]` (no version) → `-32602`; `run_id: "nope"` → `-32602` `run_id must be a UUID`.
  - `runToolsHiddenWhenFlagOff`: with `liveRunsEnabled` deleted, `tools/call` `start_run` returns the same unknown-tool error as an unknown name, and `tools/list` has 7 tools.
- [ ] **Step 2:** run the checks before implementing: `replyShapes` and `editsAndRunIDParse` → FAIL (`unknown tool: start_run`). `runToolsHiddenWhenFlagOff` passes already (no run tools exist yet), so it proves nothing until Step 3.
- [ ] **Step 3:** implement `RunToolbox` and the `MCPCommand` changes. `swift build` → `Build complete!`. Then confirm `runToolsHiddenWhenFlagOff` red once: temporarily remove the `LiveRunsFlag.isEnabled` guard, rerun it → FAIL, restore the guard.
- [ ] **Step 4:** re-run the 3 checks → all pass. `swift test` full suite green.
- [ ] **Step 5 (Behavioural, MCP pipe):** with `defaults write com.arya.PromptBoard liveRunsEnabled -bool true`, a temp dir `$D` holding the 3-step chain file "ship" (hand-made, format from `Chain.swift:37-38`) and `PB="swift run promptboard mcp --data-dir $D"`:
  - `echo '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | $PB` → lists 12 tools; with the flag off → 7.
  - `start_run {"chain":"shi","folder":"'$PWD'"}` against chains "ship" and "ship v2" → `isError: true`, text starts `ambiguous chain "shi": candidates [`.
  - `start_run {"chain":"ship","folder":"'$PWD'"}` → `structuredContent.run_id`; capture with `grep -o '"run_id":"[^"]*"' | cut -d'"' -f4`.
  - `mark_step {"run_id":…,"step":0,"status":"done"}` (no note) → JSON-RPC `error.code == -32602`.
  - each call is a separate process, so this also proves cross-process state.
- [ ] **Step 6:** commit `feat(cli): run tools over MCP behind liveRunsEnabled`.

## Task 11 (PR 11) — Kit: `RunPresentation` + `RunAlerts` (R6, R9, R13 shapes, alerts)

**Prerequisite:** PR 3. Can run in parallel with PRs 4-10.

**Files:**
- Create: `Sources/PromptBoardKit/RunPresentation.swift`, `Sources/PromptBoardKit/RunAlerts.swift`
- Modify: `Sources/PromptBoardKit/ChainProgressView.swift:21-25` (add `init(runSteps:)` for the lit path)
- Test: `Tests/PromptBoardKitTests/RunPresentationTests.swift` (new)

**Interfaces:**
```swift
public enum RunShape: Equatable, Sendable {
    case hexagon, pulsingCircle, repeatPips(filled: Int, total: Int), amberDiamond, redSquare, hatchedRing, hollowRing
}
public enum RunPresentation {
    public static func shape(for step: Run.Step) -> RunShape
    // done/skipped → hexagon; running → pulsingCircle; looping → repeatPips(passes, repeatMax ?? passes);
    // needsYou → amberDiamond; failed → redSquare; pending → hollowRing
    public static func shape(for run: Run) -> RunShape          // needsYou → amberDiamond, failed → redSquare, stale → hatchedRing, ended → hexagon, running → current step's shape
    public static func urgencySorted(_ runs: [Run]) -> [Run]    // needs_you, failed, running, stale, ended; then newest lastAgentCallAt
    public static func runningCount(chainID: UUID, in runs: [Run]) -> Int    // live runs of that chain
    public static func alertCount(in runs: [Run]) -> Int                     // needs_you + failed
    public static func lastNote(_ run: Run) -> String?                       // endNote, else newest step note by updatedAt
    public static func isOpenableLink(_ link: String) -> Bool                // http, https, or absolute path ("/…"); any other scheme false
}
public struct RunAlert: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case needsYou, failed }
    public let runID: UUID; public let kind: Kind; public let title: String; public let body: String
}
public enum RunAlerts {
    public static func newAlerts(previous: [Run], current: [Run]) -> [RunAlert]
    // a run now needs_you/failed whose previous status differed or that was absent; title "<chainTitle> needs you" / "<chainTitle> failed";
    // body "<folder last component> · <lastNote ?? "">"
}
extension ChainProgressView { public init(runSteps: [Run.Step]) }   // done/skipped → .done, first live step → .current, pending → .upcoming
```

- [ ] **Step 1: failing tests (Unit)**
  - `stepShapes`: one step per status → expected `RunShape` per the map above; looping with `passes 2, repeatMax 3` → `.repeatPips(filled: 2, total: 3)`.
  - `runShapeFixedColorsForAlerts`: run `.needsYou` → `.amberDiamond`, `.failed` → `.redSquare`.
  - `urgencyOrder`: runs ended, running, failed, needs_you, running (newer) → `[needs_you, failed, running(newer), running, ended]`.
  - `runningCountCountsLiveOnly`: 2 running + 1 ended of chain X → 2.
  - `alertCountSumsNeedsYouAndFailed`: 1 needs_you, 1 failed, 1 running → 2.
  - `newAlertsOnlyOnTransition`: previous running → current needs_you gives 1 alert `"ship needs you"`; same `previous == current` gives []; a new failed run gives `"ship failed"`.
  - `openableLinks`: `javascript:alert(1)` and `ftp://x` → false; `https://example.com` and `/tmp` → true.
  - `litPathFromRunSteps`: [done, skipped, running, pending] → segments `[.done, .done, .current, .upcoming]`.
- [ ] **Step 2:** `swift test --filter RunPresentationTests` → FAIL (`cannot find 'RunPresentation'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 8 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): run shapes, urgency order and alert diff`.

## Task 12 (PR 12) — Kit: `RunStore` (live watch + user actions)

**Prerequisite:** PRs 8, 11.

**Files:**
- Create: `Sources/PromptBoardKit/RunStore.swift`
- Test: `Tests/PromptBoardKitTests/RunStoreTests.swift` (new; reuse the wait pattern of `LibraryStoreTests.watcherAppliesExternalChangeAutomatically`)

**Interfaces:**
```swift
@MainActor @Observable
public final class RunStore {
    public private(set) var runs: [Run]                  // RunPresentation.urgencySorted
    public var onReload: (([Run], [RunAlert]) -> Void)?  // after every reload that changed runs
    public init(library: LibraryRepository)              // RunRepository(directoryURL: library.directoryURL), RunService(library:runs:)
    public func reload()
    public func startWatching()                          // creates Runs/, DirectoryChangeWatcher, 150 ms debounce like LibraryStore.scheduleReload
    public func runningCount(chainID: UUID) -> Int
    // user actions: nil on success, else RunError.message; each reloads
    public func continueRun(_ runID: UUID, note: String?) -> String?
    public func retry(_ runID: UUID) -> String?
    public func skip(_ runID: UUID) -> String?
    public func end(_ runID: UUID) -> String?
    public func editSteps(_ runID: UUID, edits: [StepEdit]) -> String?   // origin .user
    public func dismissSaveOffer(_ runID: UUID) -> String?
}
```
The 150 ms debounce is the spec's "debounce for the `Runs/` watcher" (§11).

- [ ] **Step 1: failing tests (Behavioural)**
  - `reloadSortsByUrgency`: 2 runs via `RunService`, mark one `needs_you`, `reload()` → `runs.first?.status == .needsYou`, `RunPresentation.alertCount(in: runs) == 1`.
  - `watcherPicksUpAgentWrite`: `startWatching()`, then `RunService.markStep` from the test (as the MCP process would) → within 2 s `runs` shows the new step status.
  - `onReloadFiresAlertOnce`: mark `failed`, `reload()` twice → `onReload` alerts counts `[1, 0]` (second reload unchanged, no callback or empty).
  - `userActionErrorsAreMessages`: `continueRun` on a running run → `"run is not waiting for you"`; on a needs_you run → nil and status `.running`.
  - `editStepsAsUser`: `editSteps(id, [.add(at: nil, text: "deploy", repeatMax: nil)])` → last step `origin == .user`.
- [ ] **Step 2:** `swift test --filter RunStoreTests` → FAIL (`cannot find 'RunStore'`).
- [ ] **Step 3:** implement.
- [ ] **Step 4:** → 5 passed. Full suite green.
- [ ] **Step 5:** commit `feat(kit): observable run store with live reload`.

## Task 12a (PR 12a) — Refactor: extract `progressBar` from `QuickInsertView`

**Prerequisite:** none. Pure move, no behaviour change. Merge before PR 13.

**Files:**
- Create: `Sources/PromptBoardApp/Overlay/ChainProgressBar.swift` (`struct ChainProgressBar: View { let progress: ChainProgressView }`, body = the current `progressBar(_:)` body; `accent` and the two colors move or are passed in)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertView.swift:161` (call site becomes `ChainProgressBar(progress: progress)`), `:403-425` (delete the private method)

- [ ] **Step 1:** move. `swift build` → `Build complete!`. `swift test` green.
- [ ] **Step 2:** pure move, so `swift build` and `swift test` green are the check (the `snapshot` debug hook writes a PNG only, nothing to diff as text).
- [ ] **Step 3:** commit `refactor(app): extract ChainProgressBar from QuickInsertView`.

## Task 13 (PR 13) — App: Runs tab, read-only (flagged) (R6, R9, R13, R15)

**Prerequisite:** PRs 12 and 12a.

**Files:**
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift:14` (`Tab` adds `runs`), `:36-40` (`runStore`, `init(store:runStore:)`, `selectedRunID`, `expandedRunID`), `:73-75` (`switchTab` cycles prompts → clipboard → runs, runs only when the flag is on), `:86-95` (`reset`)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertView.swift:19-35` (body shows `RunsTabView` for `.runs`), `:50-57` (third tab button "Runs" when the flag is on)
- Create: `Sources/PromptBoardApp/Overlay/RunsTabView.swift` (rows, expanded detail)
- Create: `Sources/PromptBoardApp/Overlay/RunShapes.swift` (`Hexagon`, `Diamond` shapes; `RunShapeView(shape:color:)` with pulse, blink, pips, hatched ring)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertController.swift:19` (`init(store:runStore:)`)
- Modify: `Sources/PromptBoardApp/AppDelegate.swift:20-24` (build `RunStore(library:)`, `startWatching()` when the flag is on, pass it on)
- Modify: `Sources/PromptBoardApp/DebugHooks.swift` (`runsDump` hook)

**Interfaces:**
```swift
// QuickInsertModel
enum Tab: String { case prompts, clipboard, runs }
let runStore: RunStore
var selectedRunID: UUID?
var expandedRunID: UUID?
init(store: LibraryStore, runStore: RunStore)
// RunsTabView(model: QuickInsertModel)
// Row: identity mark (RunShapes.swift maps `Run.Seat` to violet/teal/amber/coral/pink for L, l, C, r, R and `Run.Register` to `triangle.fill` (high) / `circle` (low); badge number when run.badge != nil),
//      chainTitle, folder last component, RunShapeView(RunPresentation.shape(for: run)), lastNote.
// Expanded: lit path via ChainProgressBar(progress: ChainProgressView(runSteps:)) (the view extracted in PR 12a),
//      each step's shape + text + note, output in a monospaced scroll box, links list.
// Empty state: "No runs yet".
```
Debug hook `com.arya.PromptBoard.debug.runsDump`: logs `PromptBoardDebug runs count=<n>` and one line per run `run=<chainTitle> status=<status> shape=<RunShape> seat=<seat> register=<register> badge=<n|nil> step=<currentStep>`.

- [ ] **Step 1:** implement. `swift build` → `Build complete!`. `swift test` green (no new Kit tests; logic is covered by Tasks 11-12).
- [ ] **Step 2 (Behavioural, debug):** flag on, `PROMPTBOARD_DEBUG=1 PROMPTBOARD_DATA_DIR=$D make run`. Start 3 runs on one folder and 1 on another with the Task 10 pipe; mark one `needs_you`. Post `runsDump` → 4 run lines, first `status=needs_you shape=amberDiamond`, 3rd run on the folder `badge=3 register=low`. Post `quickInsert`, `switchTab` twice → log `tab=runs`; post `snapshot` with `/tmp/pb-runs-tab.png` and check by eye at 0.5 scale: no emoji, triangle/circle marks in seat colors, amber diamond on top.
- [ ] **Step 3 (Behavioural, debug):** flag off → `switchTab` twice logs `tab=prompts` (two-tab cycle unchanged).
- [ ] **Step 4:** commit `feat(app): live Runs tab in quick insert behind liveRunsEnabled`.

## Task 14 (PR 14) — App: Runs tab actions + keyboard (O2, O3, R14 End)

**Prerequisite:** PR 13.

**Files:**
- Modify: `Sources/PromptBoardApp/Overlay/RunsTabView.swift` (action buttons, continue note field, end confirm)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift` (run selection + actions)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertController.swift:315-368` (runs-tab key branch before the prompt-list switch)
- Modify: `Sources/PromptBoardApp/DebugHooks.swift` (`runAction` hook)

**Interfaces:**
```swift
// QuickInsertModel
var continueNote: String
var confirmingEndRunID: UUID?
var runActionError: String?
func moveRunSelection(by offset: Int)
func toggleExpandedRun()
func primaryRunAction()          // needs_you → continue with continueNote; failed → retry; else toggle expand
func skipSelectedRun()
func requestEndSelectedRun()     // first call sets confirmingEndRunID, second call ends
func openLink(_ link: String)    // calls RunPresentation.isOpenableLink; opens http/https as URL, "/…" as fileURL; otherwise nothing opens
```
SF Symbols: continue `play.fill`, retry `arrow.clockwise`, skip `forward.end.fill`, end `stop.fill`, open link `arrow.up.right.square`, edit `pencil` (Task 15). Each button has `.help` and `.accessibilityLabel`. Keys in the runs tab: ↑/↓ select, ⏎ primary action, ⌘K skip, ⌘. end (a second ⌘. or ⏎ confirms, esc cancels), ⇥ next tab. Open link and expand are buttons only. A needs-you row shows the note field "note (optional)"; ⏎ sends it.

Debug hook `com.arya.PromptBoard.debug.runAction`, object `"<continue|retry|skip|end>|<row index>|<note>"`; logs `PromptBoardDebug runAction <action> run=<chainTitle> -> status=<status> error=<msg|nil>`.

- [ ] **Step 1:** implement. `swift build` OK.
- [ ] **Step 2 (Behavioural, debug):** mark a run `needs_you`, post `runAction` `"continue|0|use main"` → `status=running`; agent `next_step` via pipe → `"user_note":"use main"`. Mark `failed`, post `"retry|0|"` → `status=running`; mark `failed`, post `"skip|0|"` → next step running; post `"end|0|"` twice → `status=ended`, first post logs `confirm`.
- [ ] **Step 3 (Behavioural):** `"continue|0|"` on a running run → `error=run is not waiting for you`.
- [ ] **Step 4:** commit `feat(app): continue, retry, skip and end runs from the Runs tab`.

## Task 15 (PR 15) — App: live step edits in the Runs tab (R5)

**Prerequisite:** PR 14.

**Files:**
- Create: `Sources/PromptBoardApp/Overlay/RunStepEditor.swift` (inline editor for one step: text, repeat max menu 2-9 / off)
- Modify: `Sources/PromptBoardApp/Overlay/RunsTabView.swift` (pencil on pending steps, "Edit anyway" confirm on done/running steps, "Add step" field after the current step, inline error with a reload button)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift`, `DebugHooks.swift` (`runEditStep` hook)

**Interfaces:**
```swift
// QuickInsertModel
var editingStep: (runID: UUID, index: Int, version: Int)?
func beginEditStep(runID: UUID, index: Int)          // captures the version shown
func saveEditedStep(text: String, repeatMax: Int?)   // runStore.editSteps([.update(step:, version:, text:, repeatMax:)])
func addRunStep(text: String)                        // runStore.editSteps([.add(at: nil, text:, repeatMax: nil)])
func isLocked(_ step: Run.Step) -> Bool              // .done or .running
```
Debug hook `com.arya.PromptBoard.debug.runEditStep`, object `"<row>|<step>|<text>"` (step `+` adds); logs `PromptBoardDebug runEditStep step=<n> version=<v> error=<msg|nil>`.

- [ ] **Step 1:** implement. `swift build` OK.
- [ ] **Step 2 (Behavioural, debug):** pending step 2: `runEditStep "0|2|tighten the plan"` → `version=2`; agent `edit_steps` update step 2 with `version 1` via pipe → `step changed, reload`. Running step 1 (after agent `next_step`): edit → agent `mark_step` returns `{"reread":true}`, then the next `mark_step` works. `runEditStep "0|+|deploy"` → 4 steps, last `origin: user` in the run file.
- [ ] **Step 3 (Behavioural):** the chain `.md` `shasum` is unchanged after all edits.
- [ ] **Step 4:** commit `feat(app): edit and add run steps live`.

## Task 16 (PR 16) — App: save back sheet (R14, O5)

**Prerequisite:** PRs 9, 14.

**Files:**
- Create: `Sources/PromptBoardApp/Overlay/RunSaveBackSheet.swift` (diff list: `same` plain, `added` green with `plus`, `removed` red with `minus`; Confirm / Cancel; "Save as new chain" title field)
- Modify: `Sources/PromptBoardApp/Overlay/RunsTabView.swift` (ended row offers when `RunSaveBack.differs && !saveOfferDismissed`: "Save back to chain..." only when `canSaveBack`, "Save as new chain...", "Dismiss")
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift` (`saveBackRunID`, actions), `DebugHooks.swift` (`runSaveBack` hook)

**Interfaces:**
```swift
// QuickInsertModel
var saveBackRunID: UUID?
func saveBack(runID: UUID) -> Bool            // store.updateChain(id: run.chainId, title: chain.title, steps:, repeatMax:) from RunSaveBack.chainSteps
func saveAsNewChain(runID: UUID, title: String) -> Chain?   // store.addChain(title:, steps:, repeatMax:)
func dismissSaveOffer(runID: UUID)            // runStore.dismissSaveOffer
```
Debug hook `com.arya.PromptBoard.debug.runSaveBack`, object `"<row>|<back|new|dismiss>"`; logs `PromptBoardDebug runSaveBack <mode> chain=<id> steps=<n> linked=<n>`.

- [ ] **Step 1:** implement. `swift build` OK.
- [ ] **Step 2 (Behavioural, debug):** run "ship" with step 2 edited and one added step, `end_run complete`; post `runSaveBack "0|back"` → `promptboard get <chainID>` shows step 1 still `- @<uuid>` (unchanged link, O5), step 2 as a fence, the added step last, and any `repeat:` line kept.
- [ ] **Step 3 (Behavioural):** `runSaveBack "0|new"` → `promptboard list --type chain` has one more chain; `"0|dismiss"` → `runsDump` shows no offer; with the chain deleted first, `"0|back"` logs `unavailable` and no file is written.
- [ ] **Step 4:** commit `feat(app): save a finished run back to its chain`.

## Task 17 (PR 17) — App: menu bar badge, banner, "N running" badge (R6, R7 v1 part)

**Prerequisite:** PR 12.

**Files:**
- Modify: `Sources/PromptBoardApp/StatusItemController.swift:18-22` (badge variant)
- Create: `Sources/PromptBoardApp/RunAlertNotifier.swift`
- Modify: `Sources/PromptBoardApp/AppDelegate.swift:26-34` (wire `runStore.onReload` → badge via `RunPresentation.alertCount(in:)` + notifier, flag on only)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertView.swift:150-157` (chain row: `"N running"` capsule from `runStore.runningCount(chainID:)` when > 0)

**Interfaces:**
```swift
// StatusItemController
func setAlertCount(_ count: Int)
// 0 → squareLength, title "", accessibility "PromptBoard"
// n → variableLength, title " \(n)", imagePosition .imageLeading, accessibility "PromptBoard, \(n) runs need you"
@MainActor final class RunAlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    init()                                  // sets itself as UNUserNotificationCenter delegate and requests authorization once, only when Bundle.main.bundleIdentifier != nil; denied authorization is a silent no-op
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions   // returns [.banner]: the app is a menu bar app, so macOS would otherwise suppress the banner while it is frontmost
    func post(_ alerts: [RunAlert])         // bundled: UNNotificationRequest(identifier: runID + kind); unbundled: NSLog "PromptBoardDebug banner <kind> <title> · <body>"
}
```

- [ ] **Step 1:** implement. `swift build` OK.
- [ ] **Step 2 (Behavioural, debug):** flag on, `make run`: agent marks a step `needs_you` → log `PromptBoardDebug banner needsYou ship needs you · promptboard · <note>`; menu bar shows `1` (check with `runsDump`, which also logs `alertCount=1`). Mark a second run `failed` → `alertCount=2`, one more banner line. Continue the first → `alertCount=1`, no new banner.
- [ ] **Step 3 (Behavioural, debug):** `quickInsert "ship"` + `dumpState` → the chain row logs `running=2`.
- [ ] **Step 4:** commit `feat(app): menu bar badge and banners for runs that need you`.

## Task 18 (PR 18) — App: repeat max control in the chain editor (R3)

**Prerequisite:** PR 2. Can run in parallel with PRs 3-17.

**Files:**
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertView.swift:329-378` (`draftStepRow`: a `stepControl("repeat", …)` menu "Off, 2…9 passes"; shows `x N` when set)
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift:277-280` (uses `updateChainDraft { $0.setRepeatMax(n, at: index) }`; no new API)

- [ ] **Step 1:** implement behind `LiveRunsFlag.isEnabled`. `swift build` OK.
- [ ] **Step 2 (Behavioural, debug):** post `chainEditor` (existing hook) to open "ship", set step 2 to 3 passes via the UI, save → `promptboard get <id>` shows `repeat: 3` under step 2. Set Off → the line is gone.
- [ ] **Step 3:** commit `feat(app): repeat max on chain steps in the editor`.

## Task 19 (PR 19) — Wire up: drop flag, Enter copies the run instruction, README, smoke

**Prerequisite:** PRs 10, 15, 16, 17, 18.

**Files:**
- Delete: `Sources/PromptBoardKit/LiveRunsFlag.swift`; remove every `LiveRunsFlag.isEnabled` check
- Modify: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift:126-156` (`.chain` arm: copy `RunService.instruction(forChainTitle:)` to `NSPasteboard.general`, return nil), delete `pasteNext(for:)` `:158-169` (spec R4: paste-next is removed for chains)
- Modify: `Sources/PromptBoardApp/DebugHooks.swift:322-343` (`chainRowEnter` logs `copied=<instruction>` instead of progress)
- Modify: `Sources/PromptBoardCLI/MCPCommand.swift` (run tools always listed)
- Modify: `README.md` (Live runs section: the 5 tools, `Runs/` path, the instruction text, the Runs tab keys)

- [ ] **Step 1:** implement. `grep -rn LiveRunsFlag Sources Tests` → no hits. `grep -rn pasteNext Sources` → no hits. `swift build` OK, `swift test` green. `defaults delete com.arya.PromptBoard liveRunsEnabled`.
- [ ] **Step 2 (Behavioural re-run):** repeat Task 13 Step 2, Task 14 Step 2 and Task 17 Step 2 without the defaults key. Post `chainRowEnter "ship"` → log `copied=Run the PromptBoard chain "ship" with start_run.`; `pbpaste` prints the same line.
- [ ] **Step 3 (Smoke):** `D=$(mktemp -d)`, hand-make chain "ship" with 3 custom steps ("Write the spec", "Write the plan", "review it") in `$D/Library/prompts/ship.md`; record `S0=$(find $D/Library -name '*.md' -exec shasum {} + | shasum)`. `PROMPTBOARD_DEBUG=1 PROMPTBOARD_DATA_DIR=$D make run`. Then, one process per call, `M() { echo "$1" | swift run promptboard mcp --data-dir $D; }`:
  1. `M '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"start_run","arguments":{"chain":"ship","folder":"'$PWD'"}}}'` → `run_id`, `"steps":["Write the spec","Write the plan","review it"]`, `"register":"high"`. Save `RID`.
  2. `M '…"name":"mark_step","arguments":{"run_id":"'$RID'","step":0,"status":"done","note":"spec written","links":["'$PWD'/README.md"]}…'` → `{"index":1,"text":"Write the plan",…}`.
  3. `M '…"name":"mark_step","arguments":{"run_id":"'$RID'","step":1,"status":"done","note":"plan written","output":"ok"}…'` → `{"index":2,"text":"review it",…}`.
  4. Post `quickInsert`, `switchTab` twice, `snapshot` with `/tmp/pb-smoke-live.png` → row "ship" with the identity triangle, pulsing circle on step 3, last note "plan written" (eye check at 0.5 scale). `runsDump` → `status=running step=2`.
  5. `M '…"name":"end_run","arguments":{"run_id":"'$RID'","outcome":"complete"}…'` → `{"ended":true}`.
  6. `runsDump` → `status=ended shape=hexagon`; `snapshot` `/tmp/pb-smoke-ended.png` shows no save-back offer (steps equal the chain).
  7. `find $D/Library -name '*.md' -exec shasum {} + | shasum` equals `S0`.
- [ ] **Step 4 (Smoke, signed app):** `make app`, open `dist/PromptBoard.app` with `PROMPTBOARD_DATA_DIR=$D`, start a run and `mark_step … "status":"needs_you"` → a macOS banner "ship needs you" appears and the menu bar shows `1`; Continue from the Runs tab clears it.
- [ ] **Step 5:** commit `feat(app): wire up live chain runs`.

---

## Self-review

- **Spec coverage (v1 cut, §9):**
  - R1 agent drives → PRs 7, 8, 10. R2 snapshot, path, `--data-dir` → PRs 5, 6 (stale and 7-day cleanup are v3).
  - R3 loops → PRs 2, 7, 18. R4 starting, name match, Enter copies instruction → PRs 6, 19.
  - R5 versions, stale-save rejection, edit anyway, reread → PRs 8, 15 ("edited after run" tag is v3; the field ships unset).
  - R6 Runs tab, shapes, urgency, live watch, N running badge, Continue / Retry / Skip / End → PRs 11-14, 17.
  - R10 and R13 color and shape, seat sharing (O4), worktrees → PRs 4, 6, 11, 13. R11 the 5 tools and their errors → PRs 3, 6-8, 10.
  - R12 note / output / links → PRs 3, 7, 14. R14 ending, save back, save as new, dismiss, agent cannot save back → PRs 6, 8, 9, 16.
  - R15 no emoji, SF Symbols → PRs 13, 14. Menu bar badge + banner for needs-you and failed → PR 17. "No sounds" → nothing plays in v1.
- **Gaps found in the spec (resolved by Plan calls 1-8):**
  - §6.1 has no field for the one-time reread, for O5 link-keeping, for the badge number, or for Dismiss → Plan call 1.
  - §6.2 "lowest free seat" order is not defined → Plan call 2.
  - "oldest `lastUsedAt` is replaced" in §6.2 conflicts with "eviction is v3" → Plan call 3.
  - A missing linked prompt at `start_run` is not covered → Plan call 4.
  - The NSAlert fallback in §11 would block debug runs → Plan call 5.
- **Type consistency:** `StepReply`, `MarkStatus`, `StepEdit`, `RunService.Started`, `RunError`, `RunShape` and `RunAlert` are each defined once (Tasks 3, 6, 7, 8, 11) and used with the same names in Tasks 10, 12-17. `Chain.repeatMax: [Int: Int]` is the same type in Tasks 2, 6, 9 and 16. `updateChain(... repeatMax: [Int: Int]? = nil)` is the only optional form.
- **Review Focus tests placed:** 1 → Tasks 5, 7 · 2 → Task 5 · 3 → Tasks 6, 9 · 4 → Task 8 · 5 → Tasks 4, 6.
- **Merge safety:** every PR compiles alone. PRs 1-12 add Kit code with no caller change, except PR 2's defaulted parameters. PRs 10, 13-18 are behind `liveRunsEnabled`. Only PR 19 changes Enter on a chain.
- **Open:** after PR 19, `ChainProgress` and the step-list paste path stay in the code (still used by → step list). Removing them is a separate cleanup PR, not in this plan.
