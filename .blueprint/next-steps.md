# Agent-suggested next steps

## Product intent

Blueprint's development session can report relevant opportunities as it works in a project, including real usability findings, technical defects, tests or product ideas. Recommendations should help the user continue the project naturally from the main conversation. The existing development session, checklist, workbook and task review remain the underlying workflow.

## Current workflow

- A completed agent message can report a recommendation with a short stable title, priority, scope category, concrete reason or observed evidence, and proposed action. Both ordinary development and improvement passes can report findings. No separate inference request is required.
- Blueprint retains the recommendation in the selected project's private improvement records. The conversation highlights the highest-priority new recommendation and the count. Dated development reports reference suggestions from the actual turn.
- Review suggestions in the main chat. **Discuss** prepares a planning continuation without replacing an unfinished draft. **Add to checklist** saves the item in the persistent improvement checklist. **Prepare task** creates a scoped development proposal for explicit review. Approve it with **Run task** when idle without waiting work, or **Queue task** when another development task is active or approved tasks are already waiting. **Dismiss** retains the previous evidence for later inspection. **Reopen** restores a dismissed proposal to suggestions or a completed item to the checklist. Priority changes and editable follow-up notes are retained independently of the agent's reason and original action. **View source report** opens the saved development update in the full message reader. The recommendation and completion views render readable reports without exposing structured transport records.
- A recommendation is not permission to create files, start a turn, modify source, or expand routine scope. A routine candidate may be queued for an authorized improvement run only if relevant to the original scope. New features, product direction and review-only proposals require the explicit task review even when saved in the checklist. Existing scoped development and approval boundaries still apply.
- Actual outcomes and verification remain in chat and the workbook. A confirmed explicit suggestion task links its result to the corresponding finding. An incomplete, failed or unverified turn does not mark the recommendation completed. Replay, reconnect and a repeated recommendation do not override a user's dismissal, priority or reopened state.

## Acceptance

Capture recommendations from both primary and routine turns, including terminal-only and recovered history; keep them isolated per project and preserve older records. Verify that duplicate recommendations keep a stable identity, malformed reports cannot create actions, scope restrictions remain visible, and queued review-only work is excluded from the routine queue. Exercise the native next-step overview, review sheet, Discuss, Add to checklist, Prepare task and explicit task review, dismiss and reopen, plus restart and draft preservation. Agent-reported evidence is identified as such. Confirmed project requirements remain in the portable workbook; private recommendation state stays in the project store.

See [current state](state.md) for actual verification and remaining gaps.

## Context and recovery

The overview projects only the recommendation count and highest-priority item. The planner receives separate bounded recommendation and checklist excerpts, preserving titles and review classification ahead of the larger reason/action text; the history tool can retrieve relevant recorded reports and matching findings. Scoped automatic follow-up passes omit unrelated queued recommendations and review-only items. Recommendation decisions remain durable project metadata. For compatibility with earlier installed bundles, protected recommendations serialize as blocked entries with explicit review guidance and retain their real lifecycle in optional recommendation metadata.

## Recommendation review polish

The overview uses singular and plural count labels and retains a review entry point when there are no new recommendations. Completed and dismissed findings use readable static priority text. Open findings use that same text while decisions are unavailable and restore their priority menu when editing becomes available. Discuss prepares an editable Plan draft containing the selected finding's agent-reported reason, proposed action, recorded status, scope, latest result when distinct, and user follow-up when present. This keeps the selected context available even if it falls outside the bounded recent recommendation excerpt. The existing draft protection and explicit task review still apply. Reopening a completed recommendation selects Checklist. Reopening a dismissed one selects Suggested. The sheet explains when private-state persistence prevents changes.

Opening the featured suggestion from chat puts that recommendation first in the Suggested filter for this review. The count button opens the regular ranked list. When only saved history is available, the review opens on All. Live updates preserve the selected filter until the user changes it or takes an action that reveals a finding in another filter.

Recommendation actions stack vertically when they need more space than the row provides. Static priority identifies its finding when read by assistive technology.

The editable priority menu marks the current priority. Workspace rejects priority changes to completed or dismissed recommendations, including actions from a menu opened before the recommendation closed. Reopening restores priority editing. The model checks cover count labels and priority availability, and the focused Workspace scenario covers a rejected write after completion and an accepted write after reopening. Build 51 verified keyboard traversal to the priority controls. Rendering the opened priority menu was outside that keyboard exercise.

The overview exposes the same singular or plural count to assistive technology. Closing the review returns focus to its opener. If the featured recommendation changed while the sheet was open, focus returns to the count button.

Closing a recommendation note or report returns focus to the status filter when a live update makes its opener unavailable.

Successful Approve, Retry and Approve all actions return keyboard focus to the status filter when approval takes the initiating control out of use.

Adding a recommendation to Checklist or reopening it brings the selected finding into view in the destination filter, even with a long list of existing findings.

Keyboard focus starts on the recommendation status filter. Left and Right Arrow move focus between filter segments, Space selects the focused segment, and Escape closes the review. Recommendation headings and action names identify each finding for assistive navigation, including when several rows offer the same action. Opening a follow-up note sets initial focus on the editor, whose accessible name includes the recommendation title. Closing a note or source report restores focus to the button that opened it. Discuss hands keyboard focus to the Plan draft after the review closes.

The status filter uses the segmented picker's native keyboard handling and retains the focus target used when an initiating action disappears. See the [build 51 operator retest](state.md#build-51-operator-acceptance-reconciliation). With macOS keyboard navigation off, the operator observed that Tab and Shift+Tab stayed put and confirmed exact return focus for the exercised note and report controls. The source-report dismissal now checks current report availability before restoring focus and clears any pending row focus when falling back to the filter. Build 52 native verification passed source-report removal, note-row removal and report-row removal while their respective sheets were open; focus returned to the status filter, and single-step onward traversal passed. See the [fallback evidence](state.md#build-52-native-fallback-acceptance).

### Named recommendation tasks from Plan

An explicit request to implement a saved recommendation can use its exact title or UUID in the existing `prepare_development_task` tool. The client resolves the reference against a unique recommendation in the selected project and checks that the latest user's message names the same reference. Missing, ambiguous, partial, closed or working records are rejected for clarification. The prepared task shows the linked recommendation and retains its stable ID for the existing completion and verification flow. Ordinary task preparation can still omit a recommendation reference. The user approves execution with Run task or Queue task. The latter waits for the preceding development outcome.

Both task preparation routes include the saved recommendation's reason, scope, proposed action, latest result and complete user follow-up in the review brief. Checklist context puts priority metadata in a separate field so the exact title remains stable. Previously copied priority-annotation duplicates are reconciled when they can be safely associated with an existing user-prioritized finding. Live progress renders inline Markdown through the existing bounded cache.

The review sheet exposes individual controls for each recommendation. Linked tasks display **Task prepared**, **In development queue** or **Task running**, while ordinary pending checklist entries display **In checklist**. A linked task reserves its recommendation while waiting or running, avoiding accidental duplicate implementation proposals. The installed 23 December candidate was exercised through native accessibility to verify individually operable recommendation actions and the full source report reader. The [native recommendation capture](../docs/screenshots/recommendation-review-20261223.jpg) shows a real disposable-project finding with independently confirmed 4.09:1 contrast and an explicit 4.5:1 target.

**Prepare task** saves the recommendation’s draft and opens it for review immediately. **Review prepared task** reopens the selected recommendation's exact saved draft at the top of the existing development queue with its full brief expanded. The user can collapse the brief while other drafts keep their compact previews. The draft remains unapproved until the user chooses **Run task** or **Queue task**. Opening it preserves the saved draft order, waiting task order and unsent Plan input.

**View source report** opens the development report behind the displayed evidence. If that report is unavailable, **View related report** opens the original report or the newest retained report from a recorded source turn. The accessible action name also distinguishes source and related reports. A repeat that leaves the evidence unchanged keeps the existing source.

The review resolves report links for the selected filter in one pass over saved history. Model checks cover shared source turns, duplicate development messages and related-report fallbacks. In a synthetic fixture with 10,000 messages and 50 recommendations, median time for 100 sets of lookups dropped from 108.5 ms to 7.6 ms, with matching report selections. This fixture measures lookup time. Native focus and rendering remain unverified for this change.

The bounded provenance list retains both the original report and the report behind the displayed evidence. Replaying either source preserves the existing evidence, including for older records whose provenance list already dropped the evidence report.

When dismissing a recommendation that owns a task draft, Blueprint asks for confirmation before discarding that exact draft. The recommendation and its evidence remain available in Dismissed.

After Blueprint accepts a dismissal, the review sheet confirms the move to Dismissed, posts an accessibility announcement, and keeps the selected filter. This applies to both direct and confirmed dismissals. Private state saves asynchronously. If saving fails, the persistence warning takes precedence over the dismissal notice and its shortcut. The focused Workspace recommendation checks passed. Native rendering and announcement delivery were not exercised.

**Find in Dismissed** opens the Dismissed filter and requests a scroll to the exact saved recommendation using its identifier. The action disappears when the reader changes filters or the recommendation is no longer dismissed. The focused view checks passed. Native scrolling and focus for this action remain unverified.

The follow-up editor counts up to 4,000 characters after trimming surrounding whitespace. The draft retains its original spacing while editing. The editor disables Save for oversized notes and storage checks the same limit. Saving a blank note clears it. An oversized edit leaves the previously saved note intact.

If a private-state save fails while the follow-up editor is open, the editor explains why Save is disabled and offers **Retry save** without closing the sheet or clearing the draft.

To bring a saved note into a fresh draft, open **Review prepared task**, use the draft card’s **Dismiss prepared task** control in the queue, and return to **Prepare task**. The recommendation and its saved note stay available.

## Automatic approval

**View in queue** stays available for a working recommendation while its approved queue entry exists.
If the selected entry leaves the waiting queue during the handoff, the queue explains that the selected task is no longer waiting.

**Approve** authorizes one saved recommendation for planning and implementation. **Approve all** shows the number of currently open, unreserved suggestions it will authorize in priority order across filters. A recommendation with a saved task draft stays on its explicit review path, and a recommendation with approved work retains its existing queue entry. Each new entry retains the approved recommendation, evidence and follow-up notes in the persistent development queue. A single approval action can group related findings of the same priority when they cite the same source path with compatible review classification or Test discipline and method, or share a Test area, discipline and method. Each batch contains at most five findings and a 10,000-byte approved scope budget. Individual findings with larger scopes, unrelated findings and separately approved tasks use their own entries. The first occurrence of each group determines its queue position. The isolated planner prepares one concise plan for the entry against the current project when it reaches the front of the queue. For a batch, it receives the exact approved scopes and compact artifact catalogue, with read-only discovery available on demand, and its plan is capped at 4,000 bytes. The plan is appended to the approved scope. The serial writer uses a fresh development session for each entry, combining shared inspections, implementation and verification and publishing one candidate after the batch settles. Subsequent entries are planned after earlier implementation finishes. Ordinary discussion, checklist and manual Prepare task actions remain available.

The recommendation review distinguishes waiting for planning, planning, ready to implement, implementing, a paused queue and a task that needs renewed review. **View in queue** reveals the exact approved entry in its existing position without changing the queue or its approval. Failed planning retains the request and pauses the queue for retry. Completed work uses the existing verified recommendation lifecycle. Existing paused queues stay paused, and relaunch still requires deliberate resume. Approval does not authorize unrelated tasks, automatic routines, artifact edits by the planner or tool approvals. Each plan retains the workbook revision supplied when planning began. If the specification changes before implementation, the writer receives the refreshed workbook. The original approved recommendation remains the scope and the implementation plan is guidance within it.

The review explains the scope of **Approve all** beside the button. When nothing is eligible, it distinguishes an empty Suggested list from a list whose suggestions all have saved drafts or approved work.

Automatic planning uses a distinct isolated planner session and a preparation callback described as filling the already approved entry. Its tool list contains only read-only context tools and the plan submission callback. The normal chat planner still prevents duplicate task proposals and requires manual approval. Automatic planning must submit one valid plan before the existing entry can advance.

A complete batch report requires exactly one complete result with evidence for each approved finding. Extra declarations leave the overall delivery unconfirmed, including declarations for findings outside the batch. An explicit partial report can still retain valid individual results for the approved findings.

Each batch retains its member identifiers. All members are reserved while the batch waits or runs, and each View in queue action opens the shared entry. The queue shows the count and complete member scopes. Review can rename the batch; to change its approved scope, remove the batch and approve the desired findings individually. A completed turn requires an explicit result and verification evidence for each member, with a separate overall delivery result. An incomplete batch can retain confirmed individual completions and pauses the queue for review. Retry uses the original approved batch and can reuse still-applicable evidence for completed members. Missing or conflicting completion records cannot establish delivery.
