# Design - Live Chain Runs

Status: proposed 2026-11-25 · Scope: agent-driven runs of a chain, a Runs tab in the quick-insert popup, MCP run tools, alerts and sound · Plan: none yet · Builds on: `2026-11-24-prompt-chains-design.md`

## 1. Intent and why

Today the user pastes each chain step by hand into an AI chat. The user now runs 5-10 agents at once. Pasting does not scale. The agent should drive the chain itself and report back. The user should see every run at a glance, step in only when needed, and be told (by shape, banner and sound) when an agent needs them.

A **run** is one live execution of a chain by one agent. The agent walks the steps. The popup is the command center.

## 2. Goals, non-goals, anti-goals

Goals
- An agent starts a run by chain name, gets steps one at a time, and reports each result.
- The user watches all runs live and can edit pending steps while the run goes.
- Many agents at once stay readable: each has a color, shape and stereo position.
- Alerts reach the user when a run needs them or fails.

Non-goals
- Agents never create, edit or delete chains themselves.
- No remote or multi-machine runs.
- No run history analytics. Ended runs are kept 7 days, then trashed.
- No emoji anywhere in the UI.

Anti-goals
- A run must never change the chain file. Only an explicit user "Save back" does.
- The agent can never save back to a chain.
- The app must never guess when a chain name is ambiguous.
- Sound must never be the only signal. Every sound has a visual twin.

## 3. Constraints

- The MCP server is a separate process (`Sources/PromptBoardCLI/MCPCommand.swift`, stdio, newline JSON-RPC). The app is another process. All coordination goes through files.
- Several MCP processes (one per agent) write at the same time. Run state must survive that.
- No new dependencies. Sound uses AppKit `NSSound` (system player). Banners use `UNUserNotificationCenter` (system framework, but it needs a signed app bundle; see Left to the builder).
- The popup is a floating panel. All new controls need keyboard paths.
- Code comments only where the why is not obvious. No emoji in code or UI.

## 4. Approaches considered

### 4.1 How the agent and app share run state

| Option | Verdict | Why |
|---|---|---|
| One JSON file per run in `Runs/`, atomic writes | Chosen | App already watches directories (`DirectoryChangeWatcher.swift`). No server. Crash-safe. |
| One `runs.json` for all runs | Rejected | Every agent write rewrites everyone's state. Lost-update risk across processes. |
| App hosts a local socket, MCP process talks to it | Rejected | The app must be running for agents to work. Adds a failure mode and a protocol. |
| Extend the chain `.md` with run fields | Rejected | Breaks the anti-goal: runs would touch chain files and fire the library watcher. |

### 4.2 Run vs chain editing

| Option | Verdict | Why |
|---|---|---|
| Run is a snapshot copy of the chain | Chosen (R2) | Editing a run cannot damage the chain. |
| Run links live to the chain | Rejected | A chain edit mid-run would shift steps under the agent. |

### 4.3 Concurrent edits on one step

| Option | Verdict | Why |
|---|---|---|
| Per-step version number, reject stale save | Chosen (R5) | Simple, visible, no merge logic. |
| Last write wins | Rejected | User or agent silently loses an edit. |
| Lock a step while someone edits | Rejected | A crashed agent leaves a lock behind. |

### 4.4 Agent identity

| Option | Verdict | Why |
|---|---|---|
| Project folder passed in `start_run` (R10) | Chosen | Stable across sessions. No setup. |
| Agent-chosen name | Rejected | Agents invent different names for the same project. |
| Process id | Rejected | Changes every session; the seat would never stick. |

### 4.5 Alert delivery

| Option | Verdict | Why |
|---|---|---|
| Menu bar badge + system banner + sound | Chosen (R7) | Works when the popup is closed. |
| Popup only | Rejected | The popup is usually hidden. |

### 4.6 Sound playback

| Option | Verdict | Why |
|---|---|---|
| Bundled sound files through the system sound player | Chosen (designer's call) | No audio engine, no dependency. |
| Synthesized tones with AVAudioEngine | Rejected | Only needed for pitch-shifting loop passes; v2 can pre-render pitch steps as files instead. |
| Reuse macOS system sounds | Rejected | Cannot control the vocabulary or the per-run voices. |

### 4.7 Starting a run from the popup (O1)

| Option | Verdict | Why |
|---|---|---|
| Enter copies an instruction; the agent calls `start_run` | Chosen | The app cannot reach an agent. The agent stays the driver (R1). |
| App creates the run itself on Enter | Rejected | The run would have no agent, no folder and no seat. |
| Keep Enter as paste-next | Rejected | Conflicts with agent-driven runs. |

### 4.8 Needs you and failed (O2, O3)

| Option | Verdict | Why |
|---|---|---|
| Run waits for the user: Continue (optional note) for needs-you; Retry, Skip or End for failed | Chosen | The user decides. The agent sees `waiting`, then the step plus the note. |
| A failed step ends the run | Rejected | One flaky step would lose the whole run. |
| Agent retries on its own | Rejected | Hides the failure from the user. |

### 4.9 Seat pressure (O4)

| Option | Verdict | Why |
|---|---|---|
| Never evict a seat with a live run; a 6th live project shares the least-busy seat with a number badge | Chosen | A live run keeps its color and position. |
| Evict least recently used even if live | Rejected | A running agent would change color and pan under the user. |

### 4.10 Save back of linked steps (O5)

| Option | Verdict | Why |
|---|---|---|
| Unchanged link text saves back as the same link; edited text saves as custom | Chosen | Keeps prompt links alive in the chain. |
| Always save as custom text | Rejected | Breaks the link, so later prompt edits stop flowing. |

## 5. Requirements

Each requirement lists the code it touches. Paths are relative to the repo root.

**R1. Agent drives the run.** The agent calls the MCP tools to walk steps. The user (popup) and the agent (MCP) can both add and edit steps.
Touches: new `Sources/PromptBoardCLI/RunToolbox.swift`; `Sources/PromptBoardCLI/PromptToolbox.swift:11-67` (tool list); `Sources/PromptBoardCLI/MCPCommand.swift:74-96` (dispatch).

**R2. A run is a snapshot.** Starting a run copies the chain's resolved steps (linked steps become text at start). Editing a run never changes the chain. Stored at `Runs/<id>.json` under the library data directory, so it honours `--data-dir` and `PROMPTBOARD_DATA_DIR` (`Sources/PromptBoardCLI/DataDirectoryOptions.swift:7-14`); the default is `~/Library/Application Support/PromptBoard/Runs/` (designer's call). Stale is computed at read time from `lastAgentCallAt`; no background timer (designer's call). A run with no agent call for 30 minutes becomes stale and offers Resume / End (designer's call). Ended runs are kept 7 days, then moved to Trash (designer's call).
Touches: new `Sources/PromptBoardKit/Run.swift` and `RunRepository.swift`; path base sits beside `LibraryRepository.swift:25` (`chainStateURL`).

**R3. Loops.** A step can be marked "repeat, max N". The agent reports `again` or `done`. `repeatMax` N means N passes in total (designer's call). At max the run pauses in Needs you.
Touches: `Sources/PromptBoardKit/Chain.swift:4-7` (`Chain.Step` has no repeat field) and `:37-` (`ChainBody` syntax); `ChainDraft.swift`.

**R4. Starting.** `start_run("ship")` resolves a chain by name. An ambiguous name returns the candidate list and asks. It never guesses. In the popup, Enter on a chain copies an instruction to the clipboard, for example: `Run the PromptBoard chain "ship" with start_run.` The run starts only when the agent calls `start_run` (owner answer O1). Name match: exact title, case-insensitive; else substring; more than one hit returns the candidate list (designer's call).
Touches: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift:126-152` and `:158-168` (Enter currently pastes the next step; this changes to the clipboard instruction, and the paste-next path is removed for chains); `Sources/PromptBoardKit/LibraryRepository+Chains.swift` (no lookup by title; `findChainFile` at `:58` is by id and not public).

**R5. Live edits.** Pending steps can be edited and added one at a time by the user or the agent. Each step has a version number. If two edits hit one step, the second save is rejected: "step changed, reload". "Edit anyway" is allowed on locked steps. "Locked step" means a step that is done or running (designer's call). An edited done step is tagged "edited after run". Editing a running step makes the agent's next call return "step changed, re-read".
Touches: `Run.swift` (step `version`); `RunRepository.swift` (compare-and-write); `QuickInsertView.swift:357` area (step controls).

**R6. Runs tab.** A third popup tab, live. Shapes: hexagon = done, pulsing circle = running, repeat glyph + pips = looping (pips are passes), blinking amber diamond = needs you, red square = failed, dashed hatched ring = stale, hollow ring = pending, lit path = progress. Rows sort by urgency: needs you, failed, running, stale, ended. Live by watching `Runs/`. Chain rows show an "N running" badge. A needs-you row shows a Continue button with an optional note (O2). A failed row shows Retry, Skip and End (O3).
Touches: `QuickInsertModel.swift:14` (`Tab` has two cases) and `:73-74` (`switchTab` toggles two); `QuickInsertView.swift:50-67` (tab strip); `Sources/PromptBoardKit/LibraryStore.swift:304-313` (watchers cover only `prompts` and `skills`); `ChainProgressView.swift` (reuse for the lit path).

**R7. Alerts.** Menu bar badge and macOS banner. Sounds: start = rising 2 notes; step done = coin blip; loop pass = blip rising in pitch each pass; needs you = 2-tone alert twice (loud + banner); failed = low falling buzz (loud + banner); complete = 3-note fanfare (medium); stale = muffled thud. Sound files are bundled and played by the system sound player. Mute toggle. Focus mode silences everything except Needs you (all designer's calls).
Touches: `Sources/PromptBoardApp/StatusItemController.swift:18-22` (icon is a fixed SF Symbol; needs a badge variant); `Makefile` (bundle resources); no notification code exists today.

**R8. Multi-agent sound.** All sounds always play. Each run has its own voice (timbre, pitch) and stereo position. Soft ticks (step done, loop pass) are rate-limited to 1 per 250 ms.

**R9. Built for 5-10 agents.** The cast is 5 seats (L, l, C, r, R, mapped to violet, teal, amber, coral, pink) times 2 registers (high voice = filled triangle, low voice = outline circle) = 10 identities.

**R10. Identity = project folder.** The agent passes its working folder in `start_run`. The folder gets a sticky seat. The seat sets color, shape and stereo position, so where you see it is where you hear it. A new folder takes the next free seat. A seat that has a live run is never taken away. If a 6th live project starts, it shares the least-busy seat and shows a number badge (O4). Eviction (v3) only takes seats with no live runs, least recently used first. A folder not in a git repo uses itself as `repoRoot` (designer's call).

**R11. MCP tools (5).** See section 7.

**R12. Step report.** `note` is required, at most 140 characters, shown on the row. `output` is optional; the last 4 KB is kept and shown when the row is expanded. `links` is optional; a file path opens in the editor, a URL opens in the browser.

**R13. Same folder, two runs.** The folder owns the seat (position and color). The 1st run is the high voice (filled triangle). The 2nd is the low voice (outline circle). The 3rd and later share the low voice with a number badge. The register is assigned at `start_run`, stored in the run, and never changes when sibling runs end (designer's call). Worktrees resolve to their main repo root through the git common dir, so they share the repo's seat (designer's call).

**R14. Ending.** Complete: `end_run(complete)` or the last step marked done. Aborted: `end_run(aborted, note)` or End in the popup with a confirm. If the run's steps differ from the chain, the ended run offers "Save back to chain..." (diff shown first), "Save as new chain...", "Dismiss". Only step text and repeat max are saved, never notes or pass counts. A step that was a link to a saved prompt saves back as the same link if its text is unchanged; edited text saves as custom text (O5). Run steps keep the source `promptID`. The agent can never save back.
Touches: `LibraryRepository+Chains.swift:7` (`addChain`) and `:20` (`updateChain`); `Sources/PromptBoardApp/Overlay/ChainEditorView.swift`.

**R15. No emoji in the UI.** States are shapes. Actions use SF Symbols. Identity is color plus triangle or circle.

## 6. Data model

### 6.1 `Runs/<id>.json` (draft)

```json
{
  "id": "uuid",
  "chainId": "uuid",
  "chainTitle": "ship",
  "folder": "/Users/arya/p/promptboard",
  "repoRoot": "/Users/arya/p/promptboard",
  "seat": "C",
  "register": "high",
  "status": "running",
  "startedAt": "2026-11-25T10:00:00Z",
  "lastAgentCallAt": "2026-11-25T10:04:10Z",
  "endedAt": null,
  "outcome": null,
  "endNote": null,
  "currentStep": 1,
  "steps": [
    {
      "index": 0,
      "text": "Write the spec",
      "origin": "chain",
      "promptID": null,
      "repeatMax": null,
      "passes": 0,
      "status": "done",
      "version": 1,
      "editedAfterRun": false,
      "note": "spec written",
      "userNote": null,
      "output": "last 4 KB",
      "links": ["/path/spec.md", "https://github.com/..."],
      "updatedAt": "2026-11-25T10:02:00Z"
    }
  ]
}
```

- Run `status`: `running`, `needs_you`, `failed`, `stale`, `ended`.
- Step `status`: `pending`, `running`, `done`, `skipped`, `looping`, `needs_you`, `failed`.
- `promptID` is set for steps copied from a linked prompt and kept for life of the run (O5). `userNote` holds the note from Continue (O2).
- `register` is written once at `start_run` and never recomputed.
- `repoRoot` is the git common-dir root; for a folder outside a git repo it is the folder itself.
- `origin`: `chain`, `user`, `agent`. Lets Save back show what was added.
- Write by temp file plus atomic rename. Read-modify-write holds an `flock` on `Runs/.lock`, reusing the `withExclusiveLock` pattern (`LibraryRepository.swift:343-360`). It is not re-entrant, so a run write must not call another locked write. `ChainProgress.swift:5` already says to add a lock "if the CLI ever steps chains". This is that case.
- `Runs/` sits beside `chain-state.json`, outside the watched `prompts` and `skills` folders, so runs never trigger a library reload.

### 6.2 Seat registry: `Runs/seats.json` (draft)

```json
{
  "seats": [
    { "seat": "C", "repoRoot": "/Users/arya/p/promptboard", "lastUsedAt": "2026-11-25T10:04:10Z" }
  ]
}
```

- Keyed by resolved repo root. Same lock as runs.
- A new root takes the lowest free seat. With 5 taken, the oldest `lastUsedAt` is replaced (R10).
- Register is not stored per folder. It is stored in each run at `start_run` (R13).
- Eviction only takes a seat with no live run (O4).

## 7. MCP tool contracts

New tools join the list that `PromptToolbox.toolDefinitions` returns. Errors follow the existing split: `invalidParams` for missing or malformed arguments, `domainError` (an `isError` result) for state problems.

| Tool | Arguments | Returns |
|---|---|---|
| `start_run` | `chain` (name, required), `folder` (path, required) | `run_id`, `steps` (text list), `seat`, `register` |
| `next_step` | `run_id` | current step `{id, index, text, version, repeat_max?, user_note?}`, `{reread: true}`, or `{status: "waiting"}` while the run is in needs-you or failed |
| `mark_step` | `run_id`, `step` (index), `status` (`done`/`again`/`failed`/`needs_you`), `note` (required, max 140), `output?`, `links?` | the next step, same shape as `next_step`, or `{finished: true}` |
| `edit_steps` | `run_id`, `ops`: list of `{op: add/update/remove, id?, step?, text?, repeat_max?, version?}`; update and remove target a step by `id` + `version`, `step` is only the insert position for add | updated steps with `id` and new versions |
| `end_run` | `run_id`, `outcome` (`complete`/`aborted`), `note?` | `{ended: true}` |

Errors (domain unless noted):
- `start_run`: `chain not found`; `ambiguous chain "ship": candidates [...]` with titles and ids (the agent must ask the user); `folder does not exist`.
- Any run tool: `run not found`; `run has ended`; `run is stale, ask the user to Resume`. A stale run rejects `mark_step` and `next_step` until the user resumes.
- `mark_step`: missing `note` and `note too long (max 140)` are invalid params. `again` on a step with no `repeat_max` is a domain error. `again` past max is not an error: the run goes to `needs_you` and the reply says so.
- `mark_step` on a step that is not the current one is rejected with a domain error (designer's call).
- Waiting: after `needs_you` or `failed`, `next_step` returns `{status: "waiting"}` until the user acts. Continue (optional note) resumes the run; the next `next_step` returns the step plus `user_note` (O2). A failed step pauses the run, it does not end it. The user picks Retry (same step again), Skip (step marked `skipped`, run goes on) or End (aborted) (O3).
- `next_step` and `mark_step`: if the current step's version changed since the agent last read it, return `{reread: true}` once (R5).
- `edit_steps`: a stale version returns `step changed, reload`. Removing a done or running step is rejected. Adding is allowed only after the current step.
- `end_run`: `aborted` requires `note`.

Every call updates `lastAgentCallAt`. This resets the stale clock.

## 8. UI states

Shape vocabulary (R6, R15). Color comes from the seat, never from state, except the amber diamond and red square, which are fixed.

| State | Shape | Motion |
|---|---|---|
| Done | hexagon | none |
| Running | circle | pulses |
| Looping | repeat glyph + pips | a pip fills each pass |
| Needs you | diamond, amber | blinks |
| Failed (paused) | square, red | none; row shows Retry, Skip, End |
| Stale | dashed hatched ring | none |
| Pending | hollow ring | none |
| Progress | lit path between steps | grows as steps finish |

Identity mark on each row: seat color, filled triangle (high voice) or outline circle (low voice), plus a number badge for the 3rd and later runs on a folder.

Screens:
- Runs tab. Rows by urgency. Each row: identity mark, chain title, folder name, last note. Expanding shows steps, output (last 4 KB) and links.
- Row actions (SF Symbols): continue (needs-you, with optional note), retry, skip, resume (stale), end (with confirm), open link, edit step.
- Chain rows in the Prompts tab: "N running" badge.
- Ended row: Save back to chain..., Save as new chain..., Dismiss. Save back opens a diff first.
- Menu bar: badge with the count of needs-you plus failed runs.

Keyboard: Tab cycles three tabs (two today). Enter on a chain copies the run instruction to the clipboard (O1).

## 9. Release cut

| Release | Contents |
|---|---|
| v1 Command center | R1-R6; R10 and R13 color and shape only; R11; R12; R14; menu bar badge and banner for needs-you and failed; no sounds |
| v2 Sound | R7 vocabulary, R8, stereo position, registers by sound |
| v3 Upkeep | stale and Resume, 7-day cleanup to Trash, seat eviction (only seats with no live runs), "edited after run" tags |

The schema carries `stale` and `editedAfterRun` from v1, so v3 needs no migration.

## 10. Calls made by the designer

- Runs path `Runs/<id>.json` in the app data directory.
- Stale after 30 minutes with no agent call.
- Ended runs kept 7 days, then moved to Trash.
- Sounds: bundled files, system sound player, mute toggle, Focus mode keeps only Needs you.
- Worktrees resolve to the main repo root through the git common dir.
- One file per run plus `seats.json`, guarded by `flock`.
- Linked chain steps are resolved to text when the run starts. A later prompt edit does not change a live run.
- `again` past max pauses the run in needs-you instead of returning an error.
- Run and step status values, and the `origin` field.
- A stale run rejects agent calls until the user resumes.
- Runs dir under the library data directory, honouring `--data-dir` and `PROMPTBOARD_DATA_DIR`.
- Register is assigned at `start_run`, stored, and never changes.
- Stale is computed at read time from `lastAgentCallAt`.
- `start_run` name match: exact title case-insensitive, else substring; several hits return the candidate list.
- `mark_step` on a non-current step is rejected.
- A locked step is one that is done or running.
- `repeatMax` N means N passes in total.
- A folder outside a git repo uses itself as `repoRoot`.
- Locking reuses `withExclusiveLock` (`LibraryRepository.swift:343-360`); it is not re-entrant.
- Banners need the signed bundle built by `make-app.sh:46-54`; they do not work under `swift run`.

## 10a. Owner answers (decisions)

- O1 Enter on a chain copies a run instruction to the clipboard; the run starts when the agent calls `start_run`.
- O2 Needs you waits for Continue in the Runs tab, with an optional note.
- O3 A failed step pauses the run; Retry, Skip or End.
- O4 No eviction of a seat with a live run; a 6th live project shares the least-busy seat.
- O5 Save back keeps links for unchanged linked steps; edited text becomes custom.

## 11. Left to the builder

- Exact timbres, pitch ladder and stereo pan values per seat.
- Pip and pulse animation timing.
- Banner delivery. `UNUserNotificationCenter` needs the signed bundle from `make-app.sh:46-54`. It does not work under `swift run`. If that blocks a test path, fall back to an AppKit alert panel and say so.
- Chain `repeat max` body syntax. Extend `ChainBody` without breaking old files; older app versions must ignore it.
- Whether Resume / End on a stale run is a row action or a banner.
- Debounce for the `Runs/` watcher, since several agents write at once.
- Test split per phase: unit (schema, version check, seat assignment, rate limit), behavioural (MCP call sequences against a temp data dir; ambiguity; stale edit), smoke (start run, one step, end, row appears).
