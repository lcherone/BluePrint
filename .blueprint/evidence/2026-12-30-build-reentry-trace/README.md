# Build reentry trace, 30 December 2026

The capture separates return handling, feed evaluation, native row-stack sizing, placement calls, explicit scroll requests and observed geometry. Display presentation remains unverified. The active developer directory is `/Library/Developer/CommandLineTools`, and `xcrun --find xctrace` returned “unable to find utility”. The available process sampler produces aggregated call stacks and cannot identify a compositor frame or match individual samples to return IDs.

## Fixture and playback

- Disposable `Build Reentry.app/Contents/MacOS/Reentry` ran inside `/private/tmp/blueprint-scratch-524C427C-DA0A-49A3-9AAB-63E2A82C6AE5-05139700-9FCF-46B1-84D3-0A345FB9DF2E`. Bundle version 0.5.6 build 11, signed executable dated 01:45:28 UTC, macOS 26.6 (25G72), Apple silicon.
- Signed executable SHA-256 `fed8bae9757813f286148da858feb7c0faf892c6a3ff46682e04445e1c2de949`. Swift input manifest SHA-256 `a43ba6bac2b5bccddb1e049e702596b2c3c07cf4c6968bb0740ac67c75c311e1`. The optimized whole-module fixture compiled copied Blueprint sources with a fixture entry point and a fixture-only workspace seeding method. [Source manifest](source-sha256.txt)
- The real inspector hosted the same selected synthetic project throughout each launch. The fixture set development active and supplied 500 unchanged command records. It used a unique preferences domain, a disposable store and no relay startup. After a one-second warm-up on Build, it switched to Specification for 300 ms, returned to Build for 450 ms and repeated six times at each requested size. Navigation came from the fixture through the inspector's tab selection and shared timing hook.
- The host was constrained and asserted at 360 × 588 points and 470 × 760 points. These sizes were inferred from the prior 720 × 1176 and 940 × 1520 pixel captures at 2×. The earlier fixture source and exact pacing were unavailable. Two preliminary attempts were excluded because the fixture first had no selected project and subsequently allowed AppKit to expand the host past the specified dimensions. The fixtures and production candidate are separate executables.
- `BLUEPRINT_TRACE_BUILD=1` enabled signposts. The fixture also buffered those events and structured viewport observations in memory. Event times use monotonic uptime nanoseconds, and return IDs restart at 1 per launch. A six-second, one-millisecond process sample ran during each playback. Clock files store process ID, wall-clock nanoseconds and monotonic nanoseconds near launch. The process sample supplies aggregate stack attribution only.

## Per-return measurements

All timing columns are milliseconds. Input is the fixture selection handler boundary. Viewport timing is the first geometry observation. Appearance and the next main-queue callback are separate landmarks. Both presentation columns, input to presentation and feed start to presentation, are unverified for every row.

| Width | Return | Input to feed | Feed to appearance | Feed to main callback | Stack measure | Placement calls | Feed to viewport | Callback interval outside probes | Bottom gap (pt) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Compact | 1 | 6.925 | 53.250 | 56.363 | 23.229 | 0.020 | 53.232 | 33.139 | 0.00 |
| Compact | 2 | 4.340 | 43.031 | 60.592 | 18.656 | 0.021 | 43.014 | 41.934 | 0.00 |
| Compact | 3 | 8.677 | 47.349 | 65.342 | 21.084 | 0.025 | 47.336 | 44.249 | 0.00 |
| Compact | 4 | 2.605 | 30.817 | 47.295 | 14.252 | 0.017 | 30.801 | 33.041 | 0.00 |
| Compact | 5 | 8.871 | 46.604 | 64.713 | 20.818 | 0.019 | 46.585 | 43.892 | 0.00 |
| Compact | 6 | 7.331 | 50.594 | 68.814 | 21.302 | 0.027 | 50.580 | 47.503 | 0.00 |
| Compact | Median | 7.128 | 46.977 | 62.652 | 20.951 | 0.021 | 46.960 | 42.913 | 0.000 |
| Regular | 1 | 7.033 | 49.814 | 69.501 | 19.429 | 0.020 | 49.800 | 50.069 | 0.00 |
| Regular | 2 | 6.880 | 48.373 | 67.580 | 20.709 | 0.021 | 48.356 | 46.866 | 0.00 |
| Regular | 3 | 7.088 | 48.515 | 52.054 | 20.744 | 0.023 | 48.490 | 31.316 | 0.00 |
| Regular | 4 | 6.359 | 50.577 | 53.756 | 23.131 | 0.026 | 50.563 | 30.635 | 0.00 |
| Regular | 5 | 7.136 | 49.298 | 68.292 | 20.248 | 0.022 | 49.269 | 48.041 | 0.00 |
| Regular | 6 | 6.742 | 50.081 | 53.148 | 19.654 | 0.020 | 50.067 | 33.502 | 0.00 |
| Regular | Median | 6.957 | 49.556 | 60.668 | 20.479 | 0.021 | 49.534 | 40.184 | 0.000 |

## Interpretation

- All 12 returns evaluated the feed before the first measured row-stack sizing call. The main-thread samples contained SwiftUI layout stacks with the traced sizing call on both widths. The recorded measurement and placement intervals did not overlap in any return. The placement column covers the synchronous placement calls into the native stack, so deferred descendant placement remains unmeasured. The time outside the probes is an elapsed interval with unresolved work and scheduling contributions.
- There were zero automatic requests, zero explicit scroll executions and zero row publications across the 12 returns. Each return had one initial geometry observation already at the content bottom, with equal previous and current offsets. This is consistent with implicit bottom anchoring. There is no observed scroll movement or independently measured implicit positioning duration. There was no explicit scrolling interval to time.
- The compact viewport was 313 points high at the observed offset of 942 points. The regular viewport was 416.5 points high at 838.5 points. Both reached the bottom of the 1,255-point content on every return. The fixture's final command row sits immediately above the trailing padding, so geometry places it within the viewport. Visibility in an actual presented frame was unverified.
- The earlier compact sample saw 48.27–56.36 ms from feed evaluation to its next main callback under mixed input. The compact fixture now measured 47.30–68.81 ms, with one return near the top of the earlier range and four longer. The regular fixture measured 52.05–69.50 ms. The fixture reproduces a comparable delay before the callback at both widths. It does not establish a compact-only interval, a main-thread CPU duration or the first-frame delay. Row-stack sizing accounted for about 14–23 ms per return. The three compact timings in the earlier sample came from different playback and activity conditions. [Earlier sample](../2026-12-29-build-header-observation/README.md)
- Frame attribution requires an approved capture tool that records compositor presentation and ties the frame to this window and the returning Build content. A commit, appearance, main callback or display tick alone cannot establish this. Managed builds were outside this playback.

## Retained evidence

A follow-up audit checked the retained logs directly. Each width has six ordered return IDs, paired and nonoverlapping sizing and placement events, one bottom-aligned viewport observation per return, zero explicit scroll markers and zero publication markers. Both compressed process samples passed integrity checks. The signed candidate's source fingerprint matched the current build inputs and deep strict signature verification passed. Calling `xctrace list templates` confirmed that the active Command Line Tools directory cannot run Instruments. The audit reused the retained playback and did not generate a new native capture.

- [Compact events](compact-events.tsv), [clock](compact-clock.tsv), [host size and scale](compact-viewport-settings.tsv), [process sample](compact-sample.txt.gz).
- [Regular events](regular-events.tsv), [clock](regular-clock.tsv), [host size and scale](regular-viewport-settings.tsv), [process sample](regular-sample.txt.gz).

## Follow-up fixture setup

A disposable Build Window Probe (0.5.10 build 16) compiled from copied Swift sources after passing `-module-cache-path` with a writable directory inside the run scratch directory. The copied `BlueprintApp.swift` stayed in the compilation with its entry-point attribute removed so its shared views remained available to the probe. The optimized arm64 build targeted macOS 15 and passed strict signature verification.

Direct launch in the managed runner aborted during AppKit application registration, before the fixture initialized its project or presented a window. The native app lookup also timed out. Use a graphical session capable of starting a standalone AppKit application to exercise this fixture. No timings or screenshots were captured, and the installed application and production activity-window capacity were left alone.

## Retention during an active build

When history rolls over, the Build inspector now resolves each open inspection group through its last retained event and binary-searches the ordered groups for that event. The publication path on the main thread previously scanned the prior groups and the current inspection entries even when only one group was open. The inspector suite passed, including rollover with identical event text, preservation of expanded rows after trimming, and project isolation. Native typing, scrolling, and inspector-switching timings were unavailable, so the reduced lookup work has no measured effect on frame latency yet.

## Saved summary lookup during refresh

An unchanged history and summary can now skip summary lookup. When the saved history grows by appending records and the summary is unchanged, the background projection searches the appended records and reuses the previous omission offset when there is no new match. Replaced or trimmed histories still search the full retained history. The inspector fixture passed for unchanged history, ordinary appends, rollover and repeated summary text. Only the latest matching occurrence stays hidden. This verifies the lookup behavior. Native interaction latency remains unmeasured.

## Hidden activity during refresh

An append containing only hidden records now advances the saved history while reusing the prepared compact and full row arrays. Visible records, run boundaries, and replaced histories still update the row projection. The inspector fixture passed for unchanged rows in both modes, preserved failure evidence, repeated refresh of the same snapshot, and the next visible record's saved offset. Native latency remains unmeasured.

## Visible activity during refresh

When saved activity grows without replacing its prefix or changing the omitted summary offset, the background projection preserves prepared rows and adds only the new groups. If the trailing inspection group grows, only that group and the groups that follow it are projected again. Replaced and trimmed histories still rebuild the projection. The inspector fixture passed for a visible append that extends an inspection group, with matching rows and earlier-run counts in both modes and with inspections expanded. The change reduces projection work. Native interaction latency remains unmeasured.

When a trailing inspection grows, the projection now updates its compact header count and appends just the new expanded rows. The existing inspector fixture passed with matching rows, expansion and earlier-run counts across run boundaries. Native frame latency remains unmeasured.

## Command evidence during feed preparation

Build evidence now decodes each saved command once and classifies it once for both check recognition and confirmed success. Previously the evidence pass decoded the record separately for command completion, check recognition and confirmed success. The inspector fixture verified that retained, reloaded records still agree with routine evidence, including ambiguous commands and missing exit codes. This verifies counter behavior. Native latency remains unmeasured.

Compact inspection grouping now reads the saved command and its completion status from the same decoded record. The inspector fixture passed with existing grouping and retention checks. Native latency remains unmeasured.

The feed now shares one decoded command across compact inspection grouping, row preparation, and run evidence when preparing each uncached activity record. The focused inspector suite passed for command disclosures, grouping, evidence, and saved reload. Native frame latency remains unmeasured.

When retained history rolls over or is replaced, Build now reuses cached visible records during projection and repopulates the cache in that walk. This removes the separate history set and cache-filter pass. The inspector fixture passed, including retained history and reload. Native frame latency remains unmeasured.

A repeated event already present in the current Build record cache now reads its prepared record without writing it back. An append containing only cache hits can keep sharing the prior dictionary storage during projection. The focused inspector suite passed. Native frame latency remains unmeasured.

Build now reuses the visibility decision for prepared records during incremental projection and history rollover. The omitted summary is still excluded before any cache lookup. The focused inspector suite passed for hidden activity, summary changes, and retained history. Native frame latency remains unmeasured.

Compact Build rows now return their prepared slice immediately when no inspections are expanded. When expansions are visible, Build sorts their ranges in place before inserting the rows in display order. The focused inspector suite passed for current and earlier runs, including hidden and stale expansion identifiers. Native frame latency remains unmeasured.

The Build feed uses the last run boundary found by its reverse scan and skips reclassifying older events during row projection. The inspector suite passed for scoped evidence, history replacement and prepared rows in both modes across run boundaries. Native frame latency remains unmeasured.

The Specialists activity filter now skips header parsing for records without the `Agent ` prefix shared by both saved specialist formats. The inspector fixture passed for named specialist activity, coordination events and current versus earlier run filtering. Native search latency remains unmeasured.

Build activity search now skips the latest exact summary within the selected history while filtering in a single backward scan. It reverses the matching rows in place to preserve chronological order and original offsets. The focused inspector suite passed for repeated summary text, current and earlier run scope, category filters, and readable command titles. Native search latency remains unmeasured.

Build activity search now skips preparing the shell-stripped command preview when a recognized verification command already supplies the title. The inspector fixture verified readable titles for legacy and framed verification commands and the fallback title for a shell-wrapped inspection. Native search latency remains unmeasured.

Image generation activity now reads the saved path line without splitting the trailing output into strings. The inspector fixture covers a path with a non-ASCII character, trailing output and the existing empty-path failure cases. Native frame latency remains unmeasured.

Failed image generation activity now reads through the first nonblank diagnostic line after the path. It skips splitting and allocating strings for the remaining output. The focused inspector suite passed for a blank line before a Unicode diagnostic, trailing output and the missing-diagnostic fallback. Native frame latency remains unmeasured.

Build file change records now scan saved diff lines as slices and copy only recognized paths or the legacy single-path summary. The focused inspector suite passed for moves, deletions, duplicate paths, and diff content that resembles an operation header. Native responsiveness remains unmeasured.

Build’s failure preview now recognizes a standalone zero-failure count. The inspector fixture verified that a successful summary with zero failures is skipped and a later summary with ten failures is shown. Existing diagnostic precedence checks passed. Native timing and presentation remain unverified.

Build’s failure preview now strips the carriage return from command output with Windows line endings before interpreting diagnostics. The inspector fixture passed for a legacy nonzero exit line and a framed Unicode diagnostic. Native timing and presentation remain unverified.

Build now displays a saved nonzero exit code when a failed command has no explicit diagnostic, including commands with empty output. The inspector fixture passed for empty output, an unknown exit code with a failure summary, legacy exit lines, and explicit diagnostic precedence. Native presentation remains unverified.

Build now requires the entire value after an exit status label to be an integer. The focused inspector suite passed for a malformed line followed by a valid exit status, alongside existing checks for saved exit codes and diagnostic precedence. The selected Command Line Tools still cannot locate `xctrace` for native first-frame verification.

Build now truncates command and failure previews by walking to the 1,200-character boundary instead of counting the entire saved string. The inspector fixture passed with a multi-code-point emoji at the boundary, with and without trailing text, and continued to verify raw-record retention. This is a parser check. Native timing remains open.

Build limits the initial command-title split to the executable, first argument, and unsplit remainder. The inspector fixture passed for long Git and sed commands with repeated whitespace and for a cat write with redirection after a long argument list. Native timing remains open.

Build now applies the 1,200-character limit before scanning for a saved activity detail line ending. The inspector fixture verified that a failed tool's preview skips leading whitespace, preserves a multi-code-point emoji at the limit, and stops at the first Windows line ending. Native timing remains open.

Compact Build grouping checks only the first 1,201 characters to reject an oversized command. The inspector fixture verified that a command containing multi-code-point emoji still groups at 1,200 characters and stays ungrouped at 1,201. Native timing remains open.

Compact Build grouping preserves empty quoted arguments when classifying saved commands. The inspector fixture verified that an empty argument before Git status or in the sed script position keeps the record visible as an individual row. It also verified that adjacent empty quote fragments still form a single word. Native presentation remains open.

Compact Build grouping leaves saved commands with an unquoted shell comment at the start of a word visible as individual rows. The inspector fixture verified that a comment cannot supply the apparent file operand for a sed inspection. Quoted hashes and hashes inside filenames still group. Native presentation remains open.

Compact Build grouping now splits shell words at unquoted spaces and tabs, preserving nonbreaking spaces within arguments. Bash and Zsh both treated a nonbreaking space inside an unquoted word as part of one argument. The inspector suite verified that tab-separated Git status still groups, commands with a nonbreaking space in place of a separator stay visible, and sed can still group with a nonbreaking space inside a filename. Native presentation remains open.

Compact Build grouping keeps commands with unquoted glob patterns visible as individual rows. Zsh expanded `/dev/nu[l]l` to `/dev/null` and preserved the quoted form as literal text. The inspector suite verified unquoted asterisks, question marks and bracket patterns, plus quoted filenames and search expressions. Native presentation remains open.

Compact Build now groups a recognized shell wrapper only when the command string occupies one quoted argument. A Zsh argument probe confirmed that words after the closing quote are separate arguments. The inspector fixture verified that these words cannot supply an apparent sed file operand, and that single-quoted Git and double-quoted sed scripts still group. Native presentation remains open.

Compact Build groups ripgrep searches for literal option text when the first argument is the end-of-options marker. A local ripgrep probe matched the literal `--pre` pattern. The inspector fixture verified that a leading marker allows grouping and that preprocessor options remain visible, including when a preceding pattern option consumes a literal marker. Native presentation remains open.
