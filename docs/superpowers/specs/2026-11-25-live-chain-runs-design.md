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

## 5. Requirements

Each requirement lists the code it touches. Paths are relative to the repo root.

**R1. Agent drives the run.** The agent calls the MCP tools to walk steps. The user (popup) and the agent (MCP) can both add and edit steps.
Touches: new `Sources/PromptBoardCLI/RunToolbox.swift`; `Sources/PromptBoardCLI/PromptToolbox.swift:11-67` (tool list); `Sources/PromptBoardCLI/MCPCommand.swift:74-96` (dispatch).

**R2. A run is a snapshot.** Starting a run copies the chain's resolved steps (linked steps become text at start). Editing a run never changes the chain. Stored at `~/Library/Application Support/PromptBoard/Runs/<id>.json` (designer's call). A run with no agent call for 30 minutes becomes stale and offers Resume / End (designer's call). Ended runs are kept 7 days, then moved to Trash (designer's call).
Touches: new `Sources/PromptBoardKit/Run.swift` and `RunRepository.swift`; path base sits beside `LibraryRepository.swift:25` (`chainStateURL`).

**R3. Loops.** A step can be marked "repeat, max N". The agent reports `again` or `done`. At max the run pauses in Needs you.
Touches: `Sources/PromptBoardKit/Chain.swift:4-7` (`Chain.Step` has no repeat field) and `:37-` (`ChainBody` syntax); `ChainDraft.swift`.

**R4. Starting.** `start_run("ship")` resolves a chain by name. An ambiguous name returns the candidate list and asks. It never guesses. In the popup, Enter on a chain also starts a run.
Touches: `Sources/PromptBoardApp/Overlay/QuickInsertModel.swift:126-152` and `:158-168` (Enter currently pastes the next step); `Sources/PromptBoardKit/LibraryRepository+Chains.swift` (no lookup by title; `findChainFile` at `:58` is by id and not public).

**R5. Live edits.** Pending steps can be edited and added one at a time by the user or the agent. Each step has a version number. If two edits hit one step, the second save is rejected: "step changed, reload". "Edit anyway" is allowed on locked steps. An edited done step is tagged "edited after run". Editing a running step makes the agent's next call return "step changed, re-read".
Touches: `Run.swift` (step `version`); `RunRepository.swift` (compare-and-write); `QuickInsertView.swift:357` area (step controls).

**R6. Runs tab.** A third popup tab, live. Shapes: hexagon = done, pulsing circle = running, repeat glyph + pips = looping (pips are passes), blinking amber diamond = needs you, red square = failed, dashed hatched ring = stale, hollow ring = pending, lit path = progress. Rows sort by urgency: needs you, failed, running, stale, ended. Live by watching `Runs/`. Chain rows show an "N running" badge.
Touches: `QuickInsertModel.swift:14` (`Tab` has two cases) and `:73-74` (`switchTab` toggles two); `QuickInsertView.swift:50-67` (tab strip); `Sources/PromptBoardKit/LibraryStore.swift:304-313` (watchers cover only `prompts` and `skills`); `ChainProgressView.swift` (reuse for the lit path).

**R7. Alerts.** Menu bar badge and macOS banner. Sounds: start = rising 2 notes; step done = coin blip; loop pass = blip rising in pitch each pass; needs you = 2-tone alert twice (loud + banner); failed = low falling buzz (loud + banner); complete = 3-note fanfare (medium); stale = muffled thud. Sound files are bundled and played by the system sound player. Mute toggle. Focus mode silences everything except Needs you (all designer's calls).
Touches: `Sources/PromptBoardApp/StatusItemController.swift:18-22` (icon is a fixed SF Symbol; needs a badge variant); `Makefile` (bundle resources); no notification code exists today.

**R8. Multi-agent sound.** All sounds always play. Each run has its own voice (timbre, pitch) and stereo position. Soft ticks (step done, loop pass) are rate-limited to 1 per 250 ms.

**R9. Built for 5-10 agents.** The cast is 5 seats (L, l, C, r, R, mapped to violet, teal, amber, coral, pink) times 2 registers (high voice = filled triangle, low voice = outline circle) = 10 identities.

**R10. Identity = project folder.** The agent passes its working folder in `start_run`. The folder gets a sticky seat. The seat sets color, shape and stereo position, so where you see it is where you hear it. A new folder takes the next free seat. If all 5 are taken, the least-recently-used folder gives up its seat.

**R11. MCP tools (5).** See section 7.

**R12. Step report.** `note` is required, at most 140 characters, shown on the row. `output` is optional; the last 4 KB is kept and shown when the row is expanded. `links` is optional; a file path opens in the editor, a URL opens in the browser.

**R13. Same folder, two runs.** The folder owns the seat (position and color). The 1st run is the high voice (filled triangle). The 2nd is the low voice (outline circle). The 3rd and later share the low voice with a number badge. Worktrees resolve to their main repo root through the git common dir, so they share the repo's seat (designer's call).

**R14. Ending.** Complete: `end_run(complete)` or the last step marked done. Aborted: `end_run(aborted, note)` or End in the popup with a confirm. If the run's steps differ from the chain, the ended run offers "Save back to chain..." (diff shown first), "Save as new chain...", "Dismiss". Only step text and repeat max are saved, never notes or pass counts. The agent can never save back.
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
      "repeatMax": null,
      "passes": 0,
      "status": "done",
      "version": 1,
      "editedAfterRun": false,
      "note": "spec written",
      "output": "last 4 KB",
      "links": ["/path/spec.md", "https://github.com/..."],
      "updatedAt": "2026-11-25T10:02:00Z"
    }
  ]
}
```

- Run `status`: `running`, `needs_you`, `failed`, `stale`, `ended`.
- Step `status`: `pending`, `running`, `done`, `looping`, `needs_you`, `failed`.
- `origin`: `chain`, `user`, `agent`. Lets Save back show what was added.
- Write by temp file plus atomic rename. Read-modify-write holds an `flock` on `Runs/.lock`, the same pattern as the library lock (`LibraryRepository.swift:343-352`). `ChainProgress.swift:5` already says to add a lock "if the CLI ever steps chains". This is that case.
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
- Register is not stored per folder. It is derived from how many live runs the folder has (R13).

## 7. MCP tool contracts

New tools join the list that `PromptToolbox.toolDefinitions` returns. Errors follow the existing split: `invalidParams` for missing or malformed arguments, `domainError` (an `isError` result) for state problems.

| Tool | Arguments | Returns |
|---|---|---|
| `start_run` | `chain` (name, required), `folder` (path, required) | `run_id`, `steps` (text list), `seat`, `register` |
| `next_step` | `run_id` | current step `{index, text, version, repeat_max?}`, or `{reread: true}` |
| `mark_step` | `run_id`, `step` (index), `status` (`done`/`again`/`failed`/`needs_you`), `note` (required, max 140), `output?`, `links?` | the next step, same shape as `next_step`, or `{finished: true}` |
| `edit_steps` | `run_id`, `ops`: list of `{op: add/update/remove, step?, text?, repeat_max?, version?}` | updated steps with new versions |
| `end_run` | `run_id`, `outcome` (`complete`/`aborted`), `note?` | `{ended: true}` |

Errors (domain unless noted):
- `start_run`: `chain not found`; `ambiguous chain "ship": candidates [...]` with titles and ids (the agent must ask the user); `folder does not exist`.
- Any run tool: `run not found`; `run has ended`; `run is stale, ask the user to Resume`. A stale run rejects `mark_step` and `next_step` until the user resumes.
- `mark_step`: missing `note` and `note too long (max 140)` are invalid params. `again` on a step with no `repeat_max` is a domain error. `again` past max is not an error: the run goes to `needs_you` and the reply says so.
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
| Failed | square, red | none |
| Stale | dashed hatched ring | none |
| Pending | hollow ring | none |
| Progress | lit path between steps | grows as steps finish |

Identity mark on each row: seat color, filled triangle (high voice) or outline circle (low voice), plus a number badge for the 3rd and later runs on a folder.

Screens:
- Runs tab. Rows by urgency. Each row: identity mark, chain title, folder name, last note. Expanding shows steps, output (last 4 KB) and links.
- Row actions (SF Symbols): resume, end (with confirm), open link, edit step.
- Chain rows in the Prompts tab: "N running" badge.
- Ended row: Save back to chain..., Save as new chain..., Dismiss. Save back opens a diff first.
- Menu bar: badge with the count of needs-you plus failed runs.

Keyboard: Tab cycles three tabs (two today). Enter on a chain starts a run.

## 9. Release cut

| Release | Contents |
|---|---|
| v1 Command center | R1-R6; R10 and R13 color and shape only; R11; R12; R14; menu bar badge and banner for needs-you and failed; no sounds |
| v2 Sound | R7 vocabulary, R8, stereo position, registers by sound |
| v3 Upkeep | stale and Resume, 7-day cleanup to Trash, seat eviction, "edited after run" tags |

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

## 11. Left to the builder

- Exact timbres, pitch ladder and stereo pan values per seat.
- Pip and pulse animation timing.
- Banner delivery. `UNUserNotificationCenter` needs a signed, bundled app. Check how the app is built (`Makefile`) before choosing. If it cannot work, fall back to an AppKit alert panel and say so.
- Chain `repeat max` body syntax. Extend `ChainBody` without breaking old files; older app versions must ignore it.
- Whether Resume / End on a stale run is a row action or a banner.
- Debounce for the `Runs/` watcher, since several agents write at once.
- Test split per phase: unit (schema, version check, seat assignment, rate limit), behavioural (MCP call sequences against a temp data dir; ambiguity; stale edit), smoke (start run, one step, end, row appears).
