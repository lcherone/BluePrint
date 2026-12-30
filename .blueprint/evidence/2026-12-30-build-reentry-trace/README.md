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
