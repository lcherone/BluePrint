# Native Build header observation, 29 December 2026

Separating the live token and specialist views from the Build inspector reduced activity feed evaluations during mock development. Input timing varied with width and inspector state.

## Matched measurements

Each row compares one original and one changed native trial. Typing and scrolling columns show the 95th-percentile time spent waiting to start on the main queue. The Build column shows the slowest of three returns from Specification to Build, measured from enqueue to the next main callback. Times are in milliseconds.

| Window width | Inspector | Development | Typing | Scrolling | Return to Build | Feed evaluations |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| 830 pt | Open | Active | 24.16 → 11.86 | 2.08 → 1.00 | 51.46 → 62.61 | 42 → 9 |
| 830 pt | Closed | Active | 1.18 → 1.33 | 0.69 → 1.77 | | 0 → 0 |
| 830 pt | Open | Idle | 1.29 → 0.86 | 0.33 → 0.25 | 74.80 → 78.32 | 6 → 8 |
| 830 pt | Closed | Idle | 0.91 → 0.89 | 0.41 → 0.10 | | 0 → 0 |
| 1,230 pt | Open | Active | 13.57 → 12.76 | 7.00 → 0.63 | 98.61 → 56.27 | 35 → 9 |
| 1,230 pt | Closed | Active | 1.33 → 1.76 | 0.46 → 0.21 | | 0 → 0 |
| 1,230 pt | Open | Idle | 0.82 → 1.27 | 2.86 → 0.10 | 76.85 → 57.38 | 7 → 8 |
| 1,230 pt | Closed | Idle | 0.77 → 1.08 | 0.26 → 0.25 | | 0 → 0 |

In each original active-open trial, 13 token-only updates were followed by a feed evaluation within eight milliseconds. The changed trials recorded zero. The screen captures at 830 × 560 and 1,230 × 760 points showed pixel-identical Build regions after settling. The conversation had different scroll offsets within each screenshot pair.

## Reproducing the comparison

- Use isolated stores with a conversation of 5,000 messages and a retained Build history of 500 rows. Compare the same source with and without the two extracted Build header views. Play the same mock development stream containing command output and independent token and specialist updates, then repeat with the mock stream idle.
- Start at a stable conversation scroll position. At 17-millisecond intervals enqueue 48 alternating text insertions and deletions through the conversation text view, 48 continuous pixel wheel events through the enclosing scroll view, and six switches between Build and Specification with the inspector open. Record enqueue, handler entry, and next main callback time. Verify after playback that the draft is intact, the conversation moved, the terminal command result was saved, and final usage reached 12,300 tokens.
- Repeat the compact active-open condition separately with a three-second process sample at a one-millisecond interval. The sampled trial contained AppKit and SwiftUI layout on the main thread. Nearby markers recorded a 28.06-millisecond typing queue delay following activity publication and a 9.56-millisecond delay on the first wheel event. Each return to Build reached the next main callback in 57.44 to 70.50 milliseconds.

All three sampled returns applied the selection in at most 0.03 milliseconds and reached the feed evaluation marker within 9.16 to 14.12 milliseconds of handler entry. Another 48.27 to 56.36 milliseconds elapsed between that marker and the next main callback. Only the first return coincided with an activity checkpoint before the callback. The feed schedules an immediate refresh on appearance and can request a scroll to the latest item even when the projection is already current. A subsequent trace can time that scroll request and the first presented frame separately from initial row layout. [Build inspector source](../../../Sources/Blueprint/BuildInspector.swift)

The native matrix and sample ran with the separately compiled, instrumented `native-observation/Blueprint Observation Fixture.app/Contents/MacOS/BlueprintObservation` within the managed run scratch directory. It reported version 0.5.6 build 11 dated 22:42:57 UTC. The production candidate in `dist/Blueprint.app` was dated 22:48:08 UTC. Its isolated startup reached the disposable application store, but a visible window and mock relay handshake were unconfirmed at the eight-second deadline. The installed application under `/Applications/Blueprint.app` was dated 28 December 22:01:20 UTC and was outside the measurement.

These trials leave the exact layout cost during the compact inspector switch, first displayed frame, physical trackpad behavior, and timing during managed inference open.

## Follow-up trace points

Enable `BLUEPRINT_TRACE_BUILD=1` on an isolated app launch and capture the `BuildTiming` category for the compact active fixture. Compare `evaluation.BuildInspector.activityFeed` and `lifecycle.BuildInspector.activityFeed.appear` with `navigation.BuildInspector.activityScroll.request` and the subsequent `navigation.BuildInspector.activityScroll.latest` or `navigation.BuildInspector.activityScroll.summary`. A request can be skipped when following pauses before the callback. Compare the executed scroll marker with the first frame that displays Build. Timing with the new markers remains pending.
