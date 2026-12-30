# Native composer redraws at line wraps

Investigation for approved task `E26A36C0-4B3A-4811-A2B6-1CEE3674308A`, 28 December 2026.

## Fixture and measurements

- The measured executable ran from `/private/tmp/blueprint-scratch-524C427C-DA0A-49A3-9AAB-63E2A82C6AE5-C73A34C7-A474-49A3-956D-2CAD4174708A/Blueprint Composer Fixture.app`. The disposable bundle was version 0.5.6 build 11, dated 2026-12-28 17:04:57 UTC, on macOS 26.6 (25G72). It used optimized current source copies, the real workspace, composer and Build inspector, an isolated project and store, and a mock transport. Each launch started with 5,000 synthetic messages and 500 activity records. Active playback streamed 920 mock commands spaced 12 ms apart, followed by a terminal response.
- The requested window content geometry was 1,260 × 820 points. The hosting view measured 1,260 × 852 points. The closed inspector was replaced by an inert split pane with the same size constraints. The editor and text container both measured 550.5 points wide, with the same 13-point system font. The wrap threshold was calibrated with a TextKit reference container, then verified in the real composer by its height and scroll viewport changing on insertion and deletion. All drafts were ASCII and no newline was injected.
- A pacing thread enqueued one native key event approximately every 52 ms. The main queue dispatched the event to the composer’s native key handler. Each launch warmed all three edit paths before starting measurements. Within each phase, one `x` insertion and one backward deletion alternated for 36 events. The ordinary phase used 78 characters as its seed, the wrap phase used 80, and the empty-state phase used zero. The two repeats reversed phase order and playback/inspector order.
- The request count covers the composer delegate’s explicit `needsDisplay` assignment. Draw counts track `ComposerNativeTextView.draw(_:)` and its placeholder branch. Measurement counts track the deferred height calculation, its explicit `ensureLayout` calls and height publications. TextKit counts are layout-manager completion callbacks, including partial completion callbacks. Native view layout counts cover `layout()` on the editor. Draw and TextKit callbacks are counted from dispatch to the next edit’s dispatch, with a final interval for the last edit. A callback in that interval may also serve other invalidations. AppKit can coalesce multiple invalidations. A draw callback does not establish presentation of a distinct frame.
- Queue time ends when the dispatch block starts, handler time covers the native `keyDown(with:)` call, and next-turn time runs from enqueue to the first main-queue callback after the handler. It can include other scheduled work. Counters, timestamp reads, and previous-event assertions add overhead that was not independently calibrated. The timings exclude hardware delivery and display presentation. The stack sample was collected in a separate launch.

## Timing runs

Eight unsampled trials delivered 864 verified edits. Each row pools 36 events from two launches. Timings show median / 95th percentile / maximum in milliseconds. The first count column is explicit redraw requests / draw callbacks / placeholder paints. The second is height measurements / explicit layout ensures / height publications. The third is native view layout / TextKit layout completion callbacks.

| Build pane | Playback | Edit | Redraw | Height | Layout | Queue | Handler | Next turn |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Closed | Idle | Ordinary insert | 36/36/0 | 36/36/0 | 0/36 | 0.05/0.06/0.07 | 1.50/2.69/3.42 | 2.19/3.66/4.09 |
| Closed | Idle | Ordinary delete | 36/36/0 | 36/36/0 | 0/36 | 0.05/0.06/0.06 | 1.56/2.62/2.71 | 2.13/3.42/3.47 |
| Closed | Idle | Wrap insert | 36/36/0 | 36/36/36 | 36/36 | 0.02/0.05/0.05 | 0.62/2.85/3.17 | 2.68/9.85/10.45 |
| Closed | Idle | Wrap delete | 36/72/0 | 36/36/36 | 36/36 | 0.02/0.03/0.04 | 0.50/2.18/6.17 | 0.82/2.47/6.40 |
| Closed | Idle | Empty insert | 36/36/0 | 36/36/0 | 0/36 | 0.05/0.06/0.15 | 1.56/2.83/3.08 | 3.12/3.87/4.59 |
| Closed | Idle | Empty delete | 36/36/36 | 36/0/0 | 0/36 | 0.05/0.05/0.06 | 1.29/2.47/2.53 | 2.45/4.04/4.16 |
| Closed | Active | Ordinary insert | 36/36/0 | 36/36/0 | 0/36 | 0.02/1.05/16.88 | 1.15/2.49/3.12 | 2.05/3.95/17.77 |
| Closed | Active | Ordinary delete | 36/36/0 | 36/36/0 | 0/36 | 0.03/0.06/0.06 | 1.19/2.84/3.10 | 1.84/3.20/3.94 |
| Closed | Active | Wrap insert | 36/36/0 | 36/36/36 | 36/36 | 0.02/0.03/0.39 | 0.59/2.58/3.17 | 3.39/7.14/11.28 |
| Closed | Active | Wrap delete | 36/58/0 | 36/36/36 | 36/36 | 0.02/0.07/0.08 | 0.45/1.89/3.36 | 0.71/2.40/3.64 |
| Closed | Active | Empty insert | 36/36/0 | 36/36/0 | 0/36 | 0.03/0.04/0.05 | 1.25/2.73/3.19 | 2.60/4.22/4.32 |
| Closed | Active | Empty delete | 36/36/36 | 36/0/0 | 0/36 | 0.02/0.04/0.06 | 1.03/2.55/2.67 | 1.81/4.05/4.18 |
| Open | Idle | Ordinary insert | 36/36/0 | 36/36/0 | 0/36 | 0.04/0.07/0.10 | 1.54/3.03/3.14 | 1.98/3.88/4.07 |
| Open | Idle | Ordinary delete | 36/36/0 | 36/36/0 | 0/36 | 0.04/0.06/0.07 | 1.40/2.74/3.54 | 1.90/3.63/4.25 |
| Open | Idle | Wrap insert | 36/36/0 | 36/36/36 | 36/36 | 0.02/0.05/0.07 | 0.64/2.67/2.76 | 2.64/9.51/9.56 |
| Open | Idle | Wrap delete | 36/70/0 | 36/36/36 | 36/36 | 0.02/0.03/0.06 | 0.48/1.44/1.72 | 0.79/1.74/2.02 |
| Open | Idle | Empty insert | 36/36/0 | 36/36/0 | 0/36 | 0.05/0.06/0.07 | 1.52/2.99/3.60 | 2.73/4.75/5.29 |
| Open | Idle | Empty delete | 36/36/36 | 36/0/0 | 0/36 | 0.05/0.06/0.07 | 1.03/2.05/2.22 | 2.28/3.44/3.66 |
| Open | Active | Ordinary insert | 36/36/0 | 36/36/0 | 0/36 | 0.02/18.57/26.19 | 0.50/1.99/2.35 | 0.85/20.43/27.39 |
| Open | Active | Ordinary delete | 36/36/0 | 36/36/0 | 0/36 | 0.02/0.07/4.21 | 0.57/3.05/6.65 | 0.93/4.86/6.81 |
| Open | Active | Wrap insert | 36/36/0 | 36/36/36 | 36/36 | 0.02/0.09/2.06 | 0.59/2.61/2.99 | 3.09/5.70/6.32 |
| Open | Active | Wrap delete | 36/61/0 | 36/36/36 | 36/36 | 0.02/1.82/8.53 | 0.45/3.00/3.00 | 0.70/3.25/9.04 |
| Open | Active | Empty insert | 36/36/0 | 36/36/0 | 0/36 | 0.02/11.15/22.56 | 0.43/2.40/3.21 | 1.20/20.27/44.90 |
| Open | Active | Empty delete | 36/36/36 | 36/0/0 | 0/36 | 0.02/3.83/8.66 | 0.43/2.81/2.89 | 1.13/9.48/19.77 |

## Findings

- All 864 timed edits set the explicit redraw flag, ran one queued height measurement, and emitted one TextKit layout-manager completion callback. All 720 ordinary edits, wrap insertions, and empty-state edits drew once. Deletion across the wrap drew twice on 117 of 144 edits and once on the other 27. The extra draws occurred alongside the height decrease, with one explicit redraw request per edit.
- Wrap insertion moved the measured composer height from 44 to 50 points and the live scroll viewport from 30 to 36 points. Backspace reversed both. Every wrap edit published one height change and triggered one editor view layout callback. Ordinary and empty-state edits published no height changes and kept both heights at 44 and 30 points. The placeholder drawing branch ran once on every deletion to empty and zero times on every insertion from empty. Explicit height-related TextKit layout ensures were skipped for empty text.
- Wrap insertion had a 95th-percentile next-turn time of 5.70–9.85 ms across the four modes. Wrap deletion was 1.74–3.25 ms despite the extra draws. With Build active and the inspector open, ordinary insertion and insertion from empty reached 95th-percentile next-turn times of 20.43 ms and 20.27 ms respectively. The largest unsampled delay was 44.90 ms on insertion from empty, including 22.56 ms waiting for main-queue dispatch and 0.49 ms in the key handler. That edit drew once. Across all timing edits, the highest accumulated time inside the draw callback in a single edit interval was 0.38 ms. The explicit `ensureLayout` call was at most 0.0022 ms, consistent with layout having already run earlier in these short-text edits.
- These results identify the unconditional redraw request and show that shrinking the composer often adds a draw. They do not establish the marginal cost of that request because AppKit also manages text and sizing invalidation. They provide no measured basis to narrow the production redraw policy as a hitch fix. A paired fixture experiment would be needed to tell whether restricting the explicit request to empty-state transitions changes callback counts or latency.

## Separate process sample

A ninth launch repeated the inspector-open, active-playback, empty-first trial. Process sampling at a nominal 1 ms interval started at the empty-state phase marker and captured about two seconds with 1,605 main-thread samples. The same class of delay recurred. The slowest insertion from empty took 51.41 ms to the next turn, including 29.20 ms waiting for main-queue dispatch and 1.35 ms in the key handler. Its single draw took 0.04 ms. Sample attachment and collection can affect the sampled trial's timings.

The aggregate stacks captured the native key handler, TextKit text-storage layout invalidation, the composer delegate's AppKit dirty-region path, a single sample in the composer draw callback, and SwiftUI hosting constraints and Build inspector body evaluation. These are phase-level correlations. The aggregate sample lacks per-keystroke ordering, so it cannot assign a stack to the 51.41 ms event or attribute its queue delay to a specific callback.

## Verification and limits

The fixture checked exact native editor and workspace draft text, fixed editor width and both height directions at every edit, plus the exact final draft after saving. Callback counts checked the placeholder branch in both directions. All active launches saved the contiguous 499 retained commands (421–919) and terminal summary. The four idle launches preserved the seeded activity history. A failed preliminary calibration stopped before timing and is excluded.

The measurements cover one width, short synthetic text, and paced native key-handler delivery. They leave hardware input, composition input methods, rapid overlapping edits, taller drafts, and a live managed Build session unmeasured. No production source used the measurement probes.

`./scripts/test.sh view inspector workspace-activity` passed. `./scripts/build.sh` created the separate signed local candidate at `dist/Blueprint.app`, version 0.5.6 build 11 dated 2026-12-28 17:05:00 UTC. Strict recursive signature verification passed. The candidate was not installed.
