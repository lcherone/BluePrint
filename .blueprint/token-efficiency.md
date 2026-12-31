# Token efficiency

## Baseline and acceptance

The 28 December 2026 Blueprint development session recorded 31,143,702 input tokens, of which 30,899,668 were cached, 59,002 output tokens and 29,994 reasoning output tokens. The largest request used 253,607 input tokens. These are model counters, not subscription allowance units. The current build defaults to medium effort and high on recovery. Planning already supports model and effort selection and avoids resending offered document excerpts.

Implement focused changes in this order:

- Surface server-reported input, cached input, output, reasoning and current context for the latest planning and development sessions. Keep numeric summaries only and distinguish unavailable measurements.
- Allow independent development model and effort selection from the managed catalog, retaining the existing automatic defaults.
- Apply a reversible context budget using supported Codex thread configuration. Cap oversized retained tool results and compact earlier, preserving exact source and workbook access. Keep the runtime default selectable.
- Reduce redundant planning state and improve command guidance. Keep full state on changes, exact user input, dynamic tools, all approval and isolation boundaries, and full custom routine instructions.
- Compare equivalent fixture prompts using a tokenizer and exercise the managed runtime with a bounded paired task. Record cached and uncached usage, completion and context size. Run model and Workspace regressions, then the full suite and build.
- Evaluate Compact Task Language (CTL2) for structured handovers only. Adopt it only if a representative token comparison demonstrates savings including decoding instructions and semantic fidelity. Do not compress arbitrary source or user requests.

## Decisions

Use official Codex App Server usage notifications and thread configuration. Earlier compaction is a tradeoff with summary overhead and retained detail; measure it and provide a runtime-default option. Avoid modifying global Codex configuration or creating extra agent sessions solely for bookkeeping.

## Implemented controls

- Settings → Account → Development inference offers managed model selection, supported reasoning levels, and Efficient or Codex default context budgets. Automatic reasoning retains medium/high recovery behavior. The efficient profile requests a 96,000-token automatic compaction threshold and a 4,000-token retained-tool-output budget on new development threads.
- Settings and Build show latest server-reported thread counters. Project storage retains only a numeric snapshot for the latest planning/development session; notifications from other threads or stale turns are ignored.
- Unchanged planning development state is replaced by a short status reference with exact queue/history lookup tools. Changed state and new sessions receive full bounded context. Compaction invalidates previously offered state and artifact markers. Planning retains the runtime's exact read limits, because imposing the development output cap would risk truncating imported specification pages that Blueprint marks as read.
- New development prompts explicitly encourage filtered, bounded shell output and exact rereads when truncated. The bundled improvement mission is reused across later passes while its context remains available; full instructions are restored after observed compaction or high context. Custom routine prompts remain exact.

## Measured evidence (28 December 2026)

Managed subscription-backed App Server, GPT-6.3 Astra, low effort. The synthetic fixture reads are disposable and all expected responses were verified; no project data was sent for the benchmarks.

| Controlled comparison | Baseline input | Optimized input | Reduction |
| --- | ---: | ---: | ---: |
| Repeated planning state, runtime tool limits unchanged | 36,522 | 35,227 | 3.5% |
| Development oversized shell output versus bounded head/tail output | 58,712 | 45,854 | 21.9% |
| Isolated experimental dynamic-tool output cap plus repeated-state omission | 36,522 | 16,739 | 54.2% |

Planning's last request fell from 18,195 to 16,900 tokens. Development's last request fell from 35,812 to 22,976 tokens, and uncached total input fell from 35,815 to 16,835. Both development runs returned the exact same marker values and preserved the fixture. The initial dynamic-tool experiment showed the runtime cap was effective for that tool type, but applying it to planning would risk exact-read integrity. The production planner therefore uses the repeated-state optimization only. A shell investigation where the model filtered the result inside the tool call already had comparable usage in both modes; the configuration alone did not reduce those shell results. The bounded-inspection instructions target the expensive unfiltered-output path observed in the original development session. These savings are fixture-specific and do not establish an equivalent reduction in subscription allowance.

Reproduce the matched planning and development measurements with `python3 scripts/token_benchmark.py`. It validates managed account allowance before every turn and checks actual response text, model identity, workspace boundary and measured input reduction. It includes a deliberately oversized baseline to isolate the cost of retaining unnecessary output.

### CTL2 decision

The published CTL2 example was compared with compact JSON and a concise equivalent handover using the OpenAI o200k_base tokenizer. JSON used 309 bytes / 71 tokens, CTL2 used 123 bytes / 65 tokens, and CTL2 with a short decoding guide used 420 bytes / 123 tokens. The plain-language handover used 139 bytes / 32 tokens with the same substantive populated fields. This tokenizer is a comparison proxy, since the exact GPT-6.3 tokenizer was not exposed. CTL2 reduces byte size substantially versus JSON, but the modest token savings disappear with decoder instructions and plain language is cheaper on this sample. No CTL2 runtime dependency or custom model codec is justified by these measurements. Deterministic serialization remains potentially useful for persistence/transport if that becomes a requirement.

A separate managed development fixture used a deliberately lower 30,000-token compaction threshold to exercise the same runtime mechanism without filling a 96,000-token context. The durable Codex session recorded a compaction event after a 29,074-token request; observed subsequent inputs were 22,957 and 22,992 tokens. Both marker queries returned correct results, including the follow-up after compaction. This validates the supported mechanism and continuity on a small fixture; it does not quantify savings or accuracy over a full hour-long routine.

The actual CTL2 v0.3.0 release was also evaluated on a realistic synthetic Blueprint handover covering context changes, artifact access, isolation, acceptance checks and test commands. Both compact and abstract forms decoded back to the exact original structured task. With the same tokenizer proxy, compact JSON measured 1,381 bytes / 244 tokens, compact CTL2 1,111 bytes / 414 tokens, abstract CTL2 1,146 bytes / 495 tokens, compact CTL2 with decoding instructions 1,425 bytes / 477 tokens, and a readable field list 1,328 bytes / 250 tokens. Compact CTL2 reduced bytes by 19.6% against JSON but increased tokens by 69.7%. The observed dictionary references and escaped word separators are inefficient for this tokenizer. The evaluation used a transient release checkout and dependencies, which were removed afterward.

## Verification and candidate

- Focused `./scripts/test.sh model workspace-delivery` passed, including exact development model/effort transmission and the thread context configuration, persisted usage snapshots, and full custom routine preservation.
- Final `./scripts/test.sh` passed all suites, including all 15 Rust tests, transport, model, native views, inspector, build/install, temporary storage, full Workspace lifecycle and native WebKit isolation. The actual Workspace prompt fixture decreased from 6,241 bytes on its initial offer to 2,204 bytes on reuse, with external edits/removals, exact imported specifications, and session/account isolation verified.
- `./scripts/build.sh` produced the signed Blueprint 0.5.3 build 8 candidate at `dist/Blueprint.app`, build date 2026-12-28 13:48:32 UTC. Recursive strict code signature verification passed. The running installed application was not replaced.
- Remaining measurement scope: production-size long routine allowance savings and subagent totals have not been measured. Thread counters represent the reported thread, and the live benchmark demonstrates controlled task savings rather than whole-account allowance savings.

## Related finding batches (30 December 2026)

The queue and batch grouping use the same scope formatter. The limit includes the heading and separators in the stored scope, measured in UTF-8 bytes. The model regression covers a pair at the exact 10,000-byte boundary with multibyte text and rejects adding one more byte to the same batch. The candidate's Workspace run verified the five-finding batch, separate dispatch of unrelated scope and individual completion evidence.

Bulk approval groups findings of the same priority that share a source path and compatible review classification or Test discipline and method, or share a Test area, discipline and method. The limit is five findings and 10,000 bytes of approved scope per batch, with a 4,000-byte plan. Oversized or unrelated entries retain individual execution. Batch planning receives a compact catalogue and exact approved evidence, with read-only context tools available for relevant missing details. Each batch uses one fresh writing thread and combines shared inspections, checks and candidate publication. Individual completion records and the overall task outcome control delivery and retry.

The Workspace mock fixture approved six related findings and one independent finding. It produced three queue entries (five, one, one), exactly three isolated planning turns and three writer turns, and preserved separate completion evidence for all seven findings. Model checks covered scope size, priority, individual incomplete and blocked outcomes, duplicate or missing result records, and persistence. The complete regression suite passed, including the native WebKit isolation checks. These are controlled lifecycle results; live token and elapsed-time savings after installation remain unmeasured.

The signed Blueprint 0.5.10 build 16 candidate was published at 17:29:56 UTC with source SHA-256 `d811a6d6c80737e4f641282ecefd3ca75d4d39177cdea7ebf023a154470a9957`. Strict recursive signature verification passed. Review through Check for local Blueprint update.

## Managed comparison of individual and batched recommendations · 31 December 2026

Two disposable projects started with byte-identical synthetic arithmetic source and the same three failing public-command tests. The three same-priority findings identified different operators in the same file, and each had its own acceptance check. One project approved the recommendations individually; the other approved all three together. Both used Blueprint's normal isolated planning and serial writing flows with the same account and reasoning configuration. All six individual finding outcomes (three per variant) were confirmed complete, both queues emptied, and the independent final Python subprocess suite passed all three tests in each project.

Observed cumulative App Server usage per thread, retaining the greatest reported counter for each thread:

| Variant | Planning threads | Development threads | Total input | Cached input | Uncached input | Output | Total tokens |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Individual | 3 | 3 | 539,704 | 511,596 | 28,108 | 2,578 | 542,282 |
| Batched | 1 | 1 | 142,803 | 126,060 | 16,743 | 1,062 | 143,865 |

In this one controlled live comparison, batching reduced total observed token counters by 73.47%, uncached input by 40.43%, output by 58.81%, and distinct planning/development threads from six to two. Cached input is included in total input; these observed counters are not account allowance units or a prediction of savings for arbitrary projects. Actual implementation and verified outcomes were equivalent. No paid fallback or external service was used.
