# Active scrolling profile

## Fixture and measurement

- The running bundle was `/private/tmp/blueprint-scratch-524C427C-DA0A-49A3-9AAB-63E2A82C6AE5-48D053D0-F1AB-4C68-910C-1592CB3725C5/Blueprint Calibrated Scroll Fixture.app`, version 0.5.6 build 11, timestamp 2026-12-28 15:57:11 UTC. This separately signed copy used temporary native probes, an isolated store and a mock Codex transport. The signed candidate built from project sources is `/Users/lawrence/BluePrint/dist/Blueprint.app`, version 0.5.6 build 11, timestamp 2026-12-28 15:52:56 UTC.
- The matrix crossed 1,260- and 850-point window widths with Build scrolling, conversation scrolling with Build open, and conversation scrolling with Build closed. Each condition ran idle and during the same paced feed of 920 mock command events. Each run started with a fresh copy of 5,000 messages and 500 activity records. The active gesture started after roughly one second of playback. The viewport started 55 points from its current lower edge. Inspector state was established before the gesture. No typing, inspector switching or momentum was injected.
- A dedicated thread enqueued 144 phased native wheel events at 16.5-millisecond intervals. Each event went to the selected AppKit scroll view. Latency runs from the actual enqueue timestamp through the first queued main-thread callback after wheel handling. The trace separately records intended deadlines, dispatch, and return from wheel handling. These figures exclude device delivery and display presentation.
- The first repeat in each condition collected a two-second, one-millisecond process sample during the gesture. The second repeat collected the same timestamped markers without the stack sampler. The samples retain a main-thread call graph for the capture interval. The call graph aggregates sample hits and cannot place a stack at a specific wheel event. Native layout probes measure the inclusive duration of calls on registered scroll, clip, document and near-hosting views. Geometry markers report changed dimensions or position. Shared SwiftUI hosting layout can run outside those probes.

## Measurements

All 24 captures delivered 144 wheel events and moved the target viewport 572 points. The observed interacting phases lasted 2.346–2.380 seconds. The table reports the 95th percentile and peak in milliseconds. The last column reports main-thread sample hits under AppKit's `_layoutViewTree` out of all main-thread sample hits in the sampled repeat.

| Width (points) | Scroll surface | Playback | Sampled p95 / peak | Unsampled p95 / peak | Window layout hits |
| ---: | --- | --- | ---: | ---: | ---: |
| 1,260 | Build | Idle | 0.25 / 11.85 | 0.27 / 10.89 | 46 / 1,677 |
| 1,260 | Build | Active | 7.49 / 51.97 | 1.58 / 13.54 | 133 / 1,643 |
| 1,260 | Conversation, Build open | Idle | 0.18 / 12.31 | 0.09 / 36.13 | 87 / 1,656 |
| 1,260 | Conversation, Build open | Active | 11.10 / 27.26 | 9.37 / 21.18 | 112 / 1,677 |
| 1,260 | Conversation, Build closed | Idle | 0.38 / 12.21 | 0.18 / 24.92 | 50 / 1,675 |
| 1,260 | Conversation, Build closed | Active | 0.72 / 13.66 | 0.26 / 24.44 | 112 / 1,626 |
| 850 | Build | Idle | 0.53 / 8.25 | 0.15 / 12.24 | 87 / 1,633 |
| 850 | Build | Active | 2.55 / 11.48 | 1.08 / 56.30 | 110 / 1,643 |
| 850 | Conversation, Build open | Idle | 0.31 / 8.44 | 0.16 / 39.93 | 31 / 1,680 |
| 850 | Conversation, Build open | Active | 10.39 / 25.98 | 12.55 / 29.14 | 111 / 1,634 |
| 850 | Conversation, Build closed | Idle | 0.19 / 11.90 | 0.12 / 34.71 | 99 / 1,657 |
| 850 | Conversation, Build closed | Active | 1.02 / 14.69 | 0.74 / 27.56 | 140 / 1,624 |

## Findings

- **Build rows stayed stable during Build scrolling.** Every active Build run applied zero row snapshots from the start of `interacting` to `idle`, despite eight or nine activity checkpoints. The first refresh applied 14.25–24.05 ms after `idle`. Snapshot application continued through the terminal update. All 12 active runs persisted exactly 500 activity records, with a contiguous command tail from 421 through 919 and the terminal summary.
- **The two largest Build delays occurred on the first wheel event.** In the normal sampled run and the compact unsampled run, a Build snapshot applied 8.61 ms and 6.95 ms after enqueue, respectively. Each publication was just before wheel dispatch and before the observed interacting phase. The next-turn delays were 51.97 and 56.30 ms. The Build probes accumulated only 0.011 and 0.015 ms of layout within those delays, respectively. Neither trace recorded a content or viewport resize during the interacting phase. The timing establishes proximity to publication at gesture onset. Its contribution to the delay remains unresolved.
- **The conversation slowdown with Build open repeated at both widths.** Active conversation p95 was 9.37–12.55 ms with Build open and 0.26–1.02 ms with it closed. All four open runs applied five to eight Build snapshots during the conversation gesture. The individual peaks varied, including idle peaks above 36 ms with Build open. The 27.26 ms normal sampled peak overlapped one Build publication. The 29.14 ms compact unsampled peak overlapped none. The compact conversation viewport was narrower with Build open, so this comparison does not isolate Build view work from conversation layout at equal viewport width.
- **Layout attribution is unresolved.** Main-thread samples show `NSWindow._layoutViewTree` and `NSHostingView.layout()` in all three scroll configurations. The normal active Build trace includes a sampled `BuildInspector.activityFeed` path under window layout. The compact active closed-inspector trace includes `ConversationPane.body` under window layout. These stacks establish work in both panes across the matrix. They do not time that work at individual hitches. The pane probes recorded no conversation layout calls during the gestures and only the two brief Build calls above. Shared hosting layout remains outside the pane timings. The largest counts also occurred with Build closed, so aggregate AppKit hits alone do not explain the recurring open-inspector slowdown.

The raw per-run measurements and compressed profiler traces were discarded after recording the results above.
