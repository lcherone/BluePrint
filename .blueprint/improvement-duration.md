# Sustained improvement routines

Extend the existing Build improvement routines with an optional minimum working duration. The user wants to request “Work on this prompt for not less than one hour,” and have the agent keep investigating and implementing worthwhile improvements it discovers rather than stop after its first set of changes.

## Configuration

- Add a Minimum working time setting per named routine alongside automatic-run and pass count. Offer No minimum (default for existing routines), 15 minutes, 30 minutes, 1 hour, 2 hours and a custom duration.
- Apply the duration to each invocation of the routine as a whole, across its configured passes, for manual and automatic runs. It is not multiplied by pass count. Existing pass counts define the normal improvement sequence.
- Persist this setting per routine and include it in development instructions. The duration is an execution policy enforced by Blueprint, not merely a sentence the model can disregard. The explicit setting is the authoritative timer.

## Sustained improvement behaviour

Instruct the agent to continuously discover, prioritize, implement and verify meaningful improvements within the routine's authorized scope. After resolving an issue, test the result, investigate related problems, revisit actual user experience and choose the next worthwhile task. Maintain a concise record of findings, completed work and remaining opportunities across turns. Do not merely produce recommendations when implementation is authorized.

If all configured passes finish successfully before the minimum active working duration has elapsed, start a continuation turn on the same development thread with the original routine, elapsed/remaining time and relevant findings. Repeat as necessary, serially, without competing workspace-writing sessions. Continue from actual results rather than repeating the same prompt blindly. Intermediate turns are continuations, not new automatic routine invocations.

Measure actual active development-turn time using a monotonic clock; exclude queued time, approval waits, disconnected time, idle gaps and retry delays. Do not count concurrent specialist time more than once. Use actual runtime state and acknowledge measurement limitations. A minimum is not a deadline or a guarantee of continuous productive inference. Once reached, finish and verify the current unit of work at a safe stopping point; do not abruptly interrupt an edit or test because the timer expires.

When Computer Use reaches its repeated-input interaction limit, repeatedly requests authorization for one app during one call, or stops producing activity for a prolonged interval, pause the observed working-time counter and expose the recovery status. Allow meaningful activity to resume naturally. If the interaction remains stalled, first check the same server turn for a terminal result, then request interruption. A routine can retry the same pass once after confirming the previous turn ended and recovering its history, with its original scope, approval and allowance checks. Continue independent verification where possible and avoid repeating the stalled interaction. A second failed recovery pauses the run for review. If the server cannot confirm that the old turn ended, retain the recovery status and Stop action, and keep the clock paused until confirmation. A focused development task remains available for explicit retry after a paused failure.

An evidenced incomplete general specification turn can begin its already-approved automatic routines with its outstanding work retained in the primary report. During native verification, confirm a disposable fixture compiles, launches and presents the expected window before measuring. If an evidence-based retry fails, record the specific blocker and continue independent in-scope work. Avoid artificial waiting, needless tool calls, repetitive reviews, gratuitous rewrites, invented defects or scope expansion to fill time. If the agent reports exhaustion or repeated no progress before the minimum, record the signal and prompt a different investigation or the next unresolved finding. Continue through the minimum unless a real runtime blocker, unavailable allowance or an explicit Stop prevents execution.

## Controls and safety

In the existing Build panel show current routine/pass or continuation, accumulated working time, configured minimum and remaining target time, alongside existing live activity and results. Distinguish minimum reached from routine completed. Keep Stop available; stopping cancels further continuations. Preserve genuine approvals, workspace scope, subscription-only access and allowance checks before every turn. Failure, disconnect, user stop or unavailable allowance prevents further automatic work. Never silently restart unfinished sequences after reopening. Report actual duration and whether the minimum was met, with the reason if not.

Verify early successful turns lead to serial continuation while useful work remains, multiple passes share one duration target, approval waits do not inflate the clock, and reaching the duration, stopping, failure, exhausted allowance and no-progress outcomes behave honestly. No hidden paid fallback or simulated activity.

## Historical implementation and verification status (20 December 2026)

The early-exit policy in this historical section and December 19–20 evidence was superseded by the December 22 sustained-discovery policy below. The current scheduler continues below the target unless stopped, unsuccessful, disconnected or allowance/history prevents continuation.

- **Implemented:** the optional per-routine minute value and presets are persisted; custom durations require a positive whole number. `ImprovementTiming` uses a monotonic `SuspendingClock` across configured passes, starts on a confirmed turn, pauses for approvals, between-turn gaps and Stop, and closes on terminal notification. The scheduler checks allowance before each serial turn; after the last normal pass it prepends one continuation while below target. An explicit exhaustion marker or two successive no-progress results can end that routine early. It records minimum met/unmet and the reason, with periodic elapsed-time checkpoints. A stopped, disconnected, failed or allowance-paused sequence discards unstarted work and never automatically replays on reopening. [Timing and scheduling](../Sources/Blueprint/Models.swift), [Workspace](../Sources/Blueprint/Workspace.swift), [routine sheet](../Sources/Blueprint/Inspector.swift), [Build panel](../Sources/Blueprint/BuildInspector.swift).
- **Verified in fixtures:** deterministic clock checks prove the shared target across passes, exclusion of paused intervals, continuation and target reached, exhaustion and no-progress termination. Workspace mock tests exercise early terminal notifications, duplicate starts, allowance-paused runs, continued passes, stopping with an unmet target and a long turn with a queued approval that freezes the clock. Recorded native fixtures cover duration entry and saved settings. [Clock tests](../Tests/BlueprintTests/main.swift), [Workspace tests](../Tests/BlueprintWorkspaceTests/main.swift), [integration findings](../docs/integration.md).
- **Live evidence and remaining acceptance:** Ordinary automatic/manual passes and specialist execution were exercised in real disposable projects. Later managed runs verified the [one-hour minimum and queued delivery](#31-december-managed-one-hour-acceptance) and [prolonged transport interruption and reconnect](#31-december-live-managed-transport-interruption). Actual token expiry and allowance exhaustion remain event-gated. Active server-turn time is an approximation. Internal idle intervals within an active turn are indistinguishable, and agent progress or observed activity alone cannot establish useful work. The requirement to avoid padding remains settled.

## December 19 efficiency refinement

The scheduler uses observed, newly completed file changes, artwork and recognized successful implementation or verification actions as evidence for continuation. Failed tools, delegation alone, repeated inspection and a progress marker without supporting events cannot indefinitely extend the sequence. Two consecutive unsupported or no-progress outcomes stop the routine with an explicit reason. Continuations reuse the development thread and send concise next-step instructions. Scoped Build task requests skip automatic routines by default, with an explicit per-request opt-in. Existing routine durations, pass counts and edited prompts remain preserved. [Scheduler and evidence](../Sources/Blueprint/Workspace.swift), [timing model](../Sources/Blueprint/Models.swift). A native disposable routine configured two passes and a one-minute target. The mock produced failed tool actions and unsupported progress claims, and the sequence stopped after exactly two passes with a recorded unmet minimum and the reason. Evidence counts cannot establish quality or account billing.

## December 20 continuation evidence

Unmodified bundled implementation missions and exact generated team prompts without additional instructions now recognize repeated verification-only progress reports. After successful verification and an initial finding, two consecutive repeats of the same report count toward the existing no-progress limit when there are no newly recorded file or artwork changes. Report comparison ignores whitespace and letter case. A distinct supported finding or a concrete change resets the repetition sequence. Custom review or research prompts retain the existing progress-marker and successful-action requirements.

Model and disposable Workspace fixtures verified an initial report followed by two identical normalized repeats ending the timed implementation routine, distinct findings resetting the sequence, and custom review behavior. The outcome records the unmet target and reason, preserving the user-authorized duration setting. See [timing model](../Sources/Blueprint/Models.swift), [timing fixtures](../Tests/BlueprintTests/main.swift) and [Workspace fixtures](../Tests/BlueprintWorkspaceTests/main.swift). The installed managed account still needs a directly verified sustained minimum-duration run.


## December 22 sustained discovery and shared checklist

The selected active-time minimum is a commitment to continue authorized discovery, implementation and verification. Exhaustion and repeated no-progress reports are discovery signals before the target, and may end remaining passes once the target has been reached. Each pass receives the current project checklist and user-prioritized work. Agent messages can add a finding or update its pending, working, blocked or completed status with a concrete explanation and evidence for reported completion. The checklist persists across runs and relaunches, and user additions are picked up at the next improvement turn within the original authorized scope. Completed pass reports appear in Planning and are available to the planner alongside the current checklist. Stop, actual failures, disconnection, unrecovered history and unavailable allowance still prevent automatic continuation. The timer cannot distinguish every internal idle interval, and reported completion remains agent evidence.

The main conversation now exposes a compact improvement summary with the current pass, active time remaining, current activity and latest completed agent milestone. The shared checklist supports status filters, high/normal/low priorities and discussion from an individual finding. Explicit planning requests can queue a finding or add user follow-up notes through a scoped private-metadata tool; the current checklist and those notes enter the next authorized pass. A real native planning turn successfully saved a responsiveness follow-up into the existing checklist item without starting development. The installed bundle displayed the updated item and its notes through the main-chat checklist. A complete live one-hour run remains outstanding.

## December 23 native timed-routine handoff

The signed 01:17:00 UTC build was tested through the installed application in the disposable Focus Board project. A saved manual routine, **Focus Board accessibility**, used one pass and a custom one-minute minimum. The active counter advanced through 20 seconds, 44 seconds and 1 minute 6 seconds, displaying the minimum reached while the current verification continued. The routine made actual accessibility, keyboard, storage and responsive layout changes. The final report recorded a Chrome verification of task entry/removal, focus, persistence, unavailable and malformed storage, and narrow layout.

While the routine was active, the user-equivalent native interaction approved one separate named Build task. The queue displayed it waiting while active work continued. The routine completed at 01:19 UTC, and the single queued follow-up started automatically and completed at 01:20 with its requested help note. The final HTML independently passed structure and JavaScript syntax checks. Both reports appeared in chronological order and the queue was empty. The managed runtime's initial headless browser attempt failed and was recovered through real Computer Use. A one-hour managed in-app routine remains an unverified scenario; the separate hour-long Blueprint product round is recorded in [current state](state.md).


## Implementation-first development and verification

Ordinary build handoffs, the bundled mission, generated team prompts and routine continuations use a flexible effort target of 70% implementation, 10% discovery, 15% verification and 5% reporting. Batch related changes before builds, reuse passing evidence for unchanged code, assign shared checks to one owner and reserve broader regressions for integration or release milestones. Explicit review, test, security and project-specific requirements take precedence. A timed implementation pass with no recorded file or artwork changes directs the next pass toward actionable implementation. The active-time commitment and existing terminal, allowance and no-progress handling still apply. Saved exact bundled defaults adopt the new instructions while preserving their configured pass count, duration and custom routines.

## December 30 serial continuation acceptance

`./scripts/test.sh workspace-routine-duration` exercises a one-minute minimum through the production Workspace and Rust relay with a disposable project and synthetic protocol peer. The configured pass ends before the minimum and schedules exactly one continuation. The fixture holds that turn open until the real monotonic clock reaches the target, then releases its terminal report. The persisted project reloads as Completed with the minimum met, both reports in order, and the final continuation's report and turn identity selected. The focused check passed in 71 seconds including compilation.

Managed one-hour completion and report delivery remain open. The focused check uses a synthetic peer and runs independently of the default regression gate.

### Withdrawn approval requests

Build clears server-resolved requests from the active thread's approval queue. A withdrawn queued request leaves the current prompt and paused clock in place. When the current request is withdrawn and the queue is empty, the prompt clears and the routine clock resumes without submitting a decision.

The timed fixture now withdraws a queued question and then the displayed command request before waiting for the one-minute target. Before the fix it timed out waiting for the withdrawn question to leave the queue. After the fix it verified both queue changes, the pause and resume, and the saved reports. The focused check passed in 70 seconds including compilation.

While a server request is displayed or queued, Build and Product Test ignore another delivery with the same request identifier. A repeated delivery cannot leave an extra prompt behind or keep a timed routine paused for a duplicate approval. The timed fixture repeated the command request before sending the separate question and verified that withdrawing the question left exactly one command approval. The timed and Product Test checks passed in 72 and 2 seconds, respectively.

### Stop after a turn has already ended

If Build receives a Stop error after the turn has ended, it checks saved history for that same turn. When history confirms the terminal result, Blueprint recovers the report, marks the routine interrupted, and skips later passes. If the turn still cannot be confirmed, Build keeps Stop available for retry.

`./scripts/test.sh workspace-recovery` passed in 38 seconds. The disposable protocol peer saved the terminal report without sending the completion notification, then rejected Stop. The fixture verified that Build left its active state, kept the same turn and report, and marked the routine interrupted with its minimum unmet. One-hour managed completion and report delivery remain open.

### Evidence in continuation prompts

When Blueprint receives no file-change or artwork event, the next pass gets an explicit statement about the missing events alongside the saved report. Edits performed through a shell command may appear in the report without an individual file-change event. The continuation uses the report and current workspace to avoid repeating completed work. The evidence used to determine routine progress is unchanged.

`./scripts/test.sh workspace-routine-duration` passed with the bundled mission in an isolated Workspace fixture. The mock peer checked that the continuation received both the missing-event wording and the preceding report. The test reached a real one-minute minimum and reloaded both reports. One-hour managed report delivery remains open.

## December 30 verification written to scratch logs

Routine evidence recognizes checks with literal output redirection, including separate error logs and stderr merged into stdout. A check still needs an explicit zero exit code and a command structure that preserves its outcome. The model suite passed for redirected test and build commands, a nonzero exit, a masked failure, sequential log reading, an incomplete redirect and process substitution.

### Distinguishing test discovery from execution

Routine evidence excludes pytest collection-only commands, Swift test listing, and Cargo test harness listing. Cargo test compilation with `--no-run` is recorded as compilation. The focused model suite verified these cases, including redirected Python module collection and ordinary test invocations.

### Routine result markers before citation footers

A whitespace-only separator before a runtime citation footer now preserves the terminal routine result. The focused model suite passed for whitespace separators, citation-only content, malformed footers, and prose after the footer.

The parser also verifies that the rollout list is empty or contains valid rollout identifiers. The focused model suite confirmed that a duplicate closing tag cannot conceal trailing prose and that a valid empty rollout list still preserves the result marker.

### December 31 same-thread context recovery

Actual managed duration exercises produced useful implementation followed by repeated bare no-progress markers or explanatory no-work narratives. Supplying the most recent productive report and concrete pending issue helped preserve context, but did not alone break the repeated response pattern. A direct same-thread context compaction followed by the blocked interrupted-export task restored substantive implementation and passing subprocess acceptance checks.

For timed routines, Blueprint now retains the most recent report backed by observed work. After three consecutive unsupported turns, it checks included usage and refreshes context using the existing development thread. The auxiliary refresh is checkpointed separately from development delivery, excluded from the active-time counter, and must end with confirmed compaction evidence before another writer is submitted. Stop interrupts the known refresh turn; an uncertain refresh blocks further development until saved history is reconciled. The subsequent continuation receives the original routine scope, persistent findings and the last known productive report.

The focused production Workspace regression exercised three unsupported narrative turns, one confirmed refresh on the same thread and recovery of useful work. It also confirmed that the 60-minute target remained unmet when the fixture subsequently denied allowance. The actual third managed 60-minute exercise is recorded in [the completion audit](completion-audit-2026-12-31.md).

## 31 December managed one-hour acceptance

A real subscription-backed disposable routine began with thirteen confirmed criteria. Blueprint continued implementation and verification, refreshed the same thread's context when successive unsupported turns occurred, and recorded **1h 0m 58s active** before its configured sequence completed. The final continuation reported 63 passing tests, independently rerun successfully in 19.514 seconds. The subsequent approved queued task ran on its own writing thread and wrote the exact requested 36-byte handoff. The private conversation retained the 65 routine reports and separate queued report; the activity log retained the configured 500 recent records. The observed allowance checks permitted the sequence. This controlled run establishes managed minimum completion and serial progression for the exercised fixture.

After the subsequent waiting task started, the project-level duration was cleared as intended for the new task. The recorded duration remained only in retained activity, so Blueprint now embeds the locally measured timing and terminal reason in its own routine report, independently of the agent narrative. The focused duration fixture crossed the minimum at 61 seconds and then completed a separate scoped task, confirming that the prior report retains its exact timing while the later task does not inherit it. Saved report recovery preserves this locally recorded field. A current-source, isolated native fixture using the real completed routine's report and timing showed the exact duration in both the conversation preview and full response reader, including the minimum-met result and terminal reason.

The completed model regression also verifies that fenced-code examples of checklist updates cannot change persisted work, and that standard carriage-return/line-feed report line endings retain actual checklist and terminal result records. The report formatter preserves fenced examples for review.

## 31 December live managed transport interruption

The operator opened a disposable app fixture with its own `CODEX_HOME`, observed the signed-out state, selected Sign in and completed the official ChatGPT flow. The fixture displayed **ChatGPT · pro Included usage**. Its actual managed one-minute routine started and wrote a local start marker. The operator terminated only the fixture's owned relay helper, inducing a live managed transport failure.

The disconnected interface showed **0m10s active of 1m**, **0m50s remaining** and the minimum unmet. After 60 seconds disconnected, the active timer was unchanged. Reconnect showed ChatGPT Pro. Build history recovered **Interrupted** with its reason, the queue was empty, the start marker remained and the finish marker was absent. No work replayed. This verifies live relay failure, active-time accounting across prolonged disconnection and recovery without replay. Physical network loss was outside the exercise. Actual token expiry and allowance exhaustion remain event-gated. The isolated profile and credentials were discarded and the installed app was preserved.
