# Native scrolling and typing under Build activity

## Fixture and measurement

- The running fixture was `/private/tmp/blueprint-scratch-524C427C-DA0A-49A3-9AAB-63E2A82C6AE5-F139FFFA-9254-439A-9B2B-FFDFC965C540/Blueprint Interaction native.app`, version 0.5.6 build 11 dated 2026-12-28 16:12:12 UTC. The signed disposable bundle used the live project views in an explicit AppKit window on macOS 26.6 (25G72). It used a mock transport, a new private store per trial, 5,000 messages and 500 existing activity records. Active playback sent 920 paced synthetic commands, followed by the terminal response.
- The content window was 1,260 or 850 points wide and 820 points high. The matched control closed Build and reserved the same pane width with an inert view. Conversation and typing runs recorded the AppKit conversation viewport at input onset. Build runs recorded the activity viewport. Composer growth during typing can change the subsequent conversation height.
- Each run enqueued 144 native events from a dedicated pacing thread, with phased wheel input at 16.5 ms intervals or ordinary ASCII keystrokes at 26 ms intervals. The fixtures invoked the real AppKit scroll view or composer and verified movement or exact persisted text. Queue time runs from actual enqueue to main-thread dispatch. Handler time runs from dispatch through the native handler's return. Next-turn time ends at the first queued main-thread callback after the handler. These measurements exclude hardware delivery and display presentation.
- Each unsampled condition ran twice with playback order reversed for the second repeat. Separate two-second process samples collected stacks at one-millisecond intervals during active inputs. Timestamped phase, checkpoint, publication and root hosting-layout markers share the same monotonic clock as input. The sample call graph aggregates stacks across its capture interval. Hosting markers measure inclusive callbacks on the fixture's root hosting view, which cover only part of the window and SwiftUI update work.

## Unsampled matrix

All timings are in milliseconds. Ranges show the results from the two repeats. Queue, handler and next-turn columns are independently computed percentiles.

| Window | Input | Build | Playback | Viewport | Queue p95 | Handler p95 | Next-turn p95 | Next-turn peak | First input |
| ---: | --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1260 | Build | open | active | 618.5 × 420.5 | 0.44–0.67 | 0.02 | 2.67–5.89 | 28.54–42.76 | 28.54–42.76 |
| 1260 | Build | open | idle | 618.5 × 519.5 | 0.05–0.06 | 0.06–0.07 | 0.14–0.23 | 16.82–24.27 | 16.82–24.27 |
| 1260 | Conversation | closed | active | 1039 × 571 | 0.23–0.83 | 0.07 | 1.13–1.69 | 21.98–24.01 | 21.98–24.01 |
| 1260 | Conversation | closed | idle | 1039 × 625 | 0.05 | 0.07 | 0.16 | 23.23–28.49 | 23.23–28.49 |
| 1260 | Conversation | matched | active | 419.5 × 543 | 0.76–1.33 | 0.07–0.08 | 0.95–2.56 | 19.44–26.81 | 19.26–19.44 |
| 1260 | Conversation | matched | idle | 419.5 × 597 | 0.05–0.21 | 0.06 | 0.14–0.39 | 39.40–40.55 | 39.40–40.55 |
| 1260 | Conversation | open | active | 419.5 × 543 | 3.77–7.78 | 0.02–0.05 | 5.58–15.78 | 31.12–36.33 | 31.12–33.48 |
| 1260 | Conversation | open | idle | 419.5 × 597 | 0.05 | 0.05–0.07 | 0.13–0.16 | 29.39–35.27 | 29.39–35.27 |
| 1260 | Typing | closed | active | 1039 × 603 | 0.04–0.06 | 4.45–4.64 | 6.13–6.60 | 25.71–26.15 | 22.31–26.15 |
| 1260 | Typing | closed | idle | 1039 × 657 | 0.06 | 3.04–4.06 | 4.18–5.82 | 32.00–33.22 | 32.00–33.22 |
| 1260 | Typing | matched | active | 419.5 × 575 | 0.12–0.42 | 4.09–5.45 | 6.85–7.40 | 30.09–41.60 | 16.33–20.09 |
| 1260 | Typing | matched | idle | 419.5 × 629 | 0.06 | 3.33–4.22 | 6.07–6.53 | 27.96–31.33 | 27.96–31.33 |
| 1260 | Typing | open | active | 419.5 × 575 | 12.87–13.74 | 2.48–4.82 | 18.21–19.52 | 37.39–49.58 | 17.04–32.78 |
| 1260 | Typing | open | idle | 419.5 × 629 | 0.07 | 2.89–4.15 | 5.31–6.40 | 32.18–35.15 | 32.18–34.56 |
| 850 | Build | open | active | 280 × 395 | 2.75–5.11 | 0.06 | 5.03–6.08 | 17.97–21.95 | 17.54–21.95 |
| 850 | Build | open | idle | 280 × 507 | 0.05–0.15 | 0.06–0.08 | 0.20–0.48 | 18.25–22.15 | 16.96–22.15 |
| 850 | Conversation | closed | active | 629 × 571 | 0.80–1.12 | 0.05–0.07 | 1.06–1.38 | 15.99–22.30 | 15.99–22.30 |
| 850 | Conversation | closed | idle | 629 × 625 | 0.06 | 0.07–0.08 | 0.17–0.19 | 29.40–32.87 | 29.40–32.87 |
| 850 | Conversation | matched | active | 360 × 543 | 0.07–0.38 | 0.05–0.06 | 0.25–0.55 | 18.03–25.99 | 18.03–25.99 |
| 850 | Conversation | matched | idle | 360 × 597 | 0.06–0.14 | 0.04–0.06 | 0.37–0.70 | 31.81–34.37 | 31.81–34.37 |
| 850 | Conversation | open | active | 360 × 543 | 3.21–8.17 | 0.03–0.05 | 6.51–9.40 | 32.17–34.39 | 26.88–34.39 |
| 850 | Conversation | open | idle | 360 × 597 | 0.04–0.13 | 0.04–0.06 | 0.10–0.54 | 21.98–33.45 | 21.98–33.45 |
| 850 | Typing | closed | active | 629 × 603 | 0.05 | 3.75–4.31 | 4.89–6.03 | 18.00–19.80 | 18.00–19.80 |
| 850 | Typing | closed | idle | 629 × 657 | 0.04–0.06 | 4.31–4.59 | 5.45–5.68 | 20.22–30.33 | 20.22–28.21 |
| 850 | Typing | matched | active | 360 × 575 | 0.06–0.20 | 4.03–4.59 | 7.21–8.24 | 30.92–31.30 | 24.31–25.55 |
| 850 | Typing | matched | idle | 360 × 629 | 0.08–0.09 | 4.47–5.03 | 6.65–8.16 | 31.48–35.24 | 24.00–35.24 |
| 850 | Typing | open | active | 360 × 575 | 9.03–10.43 | 4.02–4.66 | 14.86–16.70 | 28.86–45.52 | 26.33–26.47 |
| 850 | Typing | open | idle | 360 × 629 | 0.05–0.11 | 4.75–5.02 | 6.03–8.79 | 24.47–36.75 | 24.47–36.75 |

“Matched” means Build was closed with the conversation viewport held at the Build-open dimensions. At 1,260 points the idle Build list reached its top after moving 464.5 points. Active Build and both compact Build configurations moved 572 points. The first 100 Build events still showed the active versus idle gap at both widths.

## Findings

- During active playback, matched conversation scrolling was slower with Build open at both widths. At 1,260 points the next-turn 95th percentile was 5.58–15.78 ms with Build open and 0.95–2.56 ms with it closed. At 850 points the corresponding ranges were 6.51–9.40 ms and 0.25–0.55 ms. The native wheel handler stayed below 0.06 ms at the 95th percentile in the active Build-open conversation runs.
- Matched active typing with Build open took 18.21–19.52 ms through the next turn versus 6.85–7.40 ms closed at 1,260 points. At 850 points it took 14.86–16.70 ms versus 7.21–8.24 ms. Most of the difference was in the queue before dispatch. With idle playback, the matched typing ranges overlapped at both widths.
- The largest active Build wheel delay was 42.76 ms at onset. Dispatch waited 0.04 ms, the handler took 1.46 ms and 41.26 ms elapsed before the next main-queue turn. The measured root hosting callbacks around that event totaled about 0.72 ms. None of the four unsampled active Build runs published rows between 10 ms before the first wheel and its next turn, or during the rest of the measured gesture. Each processed 8–9 activity checkpoints. The first publication after scrolling resumed 43.67–57.07 ms after the phase returned to idle.
- The conversation process samples included AppKit window-layout stacks at both widths with Build open and with Build closed at the same viewport. The aggregate window-layout stack counts at 1,260 points were 104 of 1,598 main-thread samples open and 164 of 1,619 closed. At 850 points they were 147 of 1,657 and 166 of 1,618. The Build activity feed appeared in both open conversation samples. These are aggregate call-graph counts that can include nested frames. They do not establish which invalidation drove an individual delay. The separate sampled Build runs captured gesture onset but did not reproduce the worst unsampled first-wheel delay.
- The four sampled typing runs had first-keystroke delays of 197.13–224.59 ms with both inspector configurations represented. Their main-thread stacks showed AppKit loading Writing Tools and the dynamic loader waiting for debugger notification. The largest first-keystroke delay in the unsampled matrix was 35.24 ms. The sampled outlier is associated with the profiler attachment and was excluded from the unsampled comparison.

## Verification and remaining gap

All 56 unsampled runs and 10 sampled runs delivered 144 inputs each. Conversation scrolling moved the expected distance. Typing produced and saved the exact 144 characters. Active stores retained the expected 499 commands in order and the terminal summary, for 500 records. Idle stores preserved their original records. The focused `view`, `inspector` and `workspace-activity` suites passed, including accessibility scrolling, auto-follow, resizing, native text input and Build checkpoint delivery. The project build and strict recursive signature verification passed. The native runs used a separate signed fixture, and no application was installed.

The captures establish the active Build-open penalty at matched viewports. They leave the work responsible for the delay unresolved, with no basis for a targeted runtime change or a before-and-after improvement claim. Display presentation was outside the measurement.

The raw per-run measurements and compressed profiler traces were discarded after recording the results above.
