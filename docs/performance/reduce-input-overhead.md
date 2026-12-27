# Combined input overhead experiment

This working-tree comparison starts at 6991c8c **with** the pending debug-only
HID callback, immediate bracket keys and updated damping curve. It measures
the additional changes together. It cannot attribute gains to individual
changes or establish acceptance against the fixed release baseline.

## Synthetic mapper workload

Run `bash scripts/performance/run-input-probe.sh input` from the project root.
The optimized probe constructs events before timing and never posts them.
It times calls to GestureMapper with logging off, including the mapper's
suppression decision. It checks suppression and prints a checksum of both
axes' integer, fixed-point and point deltas after timing. There is no live
event tap, keyboard dispatch, real device or window server delivery in this
measurement. The disconnected workload deliberately calls the mapper even
though the worker would normally have disabled the scroll tap.

Median CPU nanoseconds per event on arm64 Mac16,8, Swift 6.4.2. Three paired
runs used 100,000 events per workload per run. Both source copies used
`swiftc -O -whole-module-optimization` and the same probe. The starting copy
had a test-only device setter added for simulated connections.

| Workload | Starting tree | Combined |
| --- | ---: | ---: |
| Disconnected | 46.07 | 30.44 |
| Continuous trackpad pass-through | 48.09 | 33.06 |
| Vertical EMA | 90.39 | 74.57 |
| Mixed EMA with reversals and gaps | 112.46 | 97.75 |
| Mixed inertia | 112.61 | 99.61 |
| Mixed damping | 114.60 | 93.55 |
| Global pixel scrolling with acceleration | 140.26 | 125.49 |
| Movement after gesture consumption | 27.56 | 16.52 |
| Scrolling after gesture consumption | 40.97 | 16.62 |

Suppression checks passed and output checksums matched across all pairs.
The release helper grew from 435,448 to 440,120 bytes (+4,672). Physical
responsiveness, clean idle and distribution acceptance remain open.

## Worker measurement

One 150.064-second run detected an MX Master 3S and used the saved System
Events, MX-only EMA configuration. CPU grew by 0.329 ms with zero package-idle
wakeups, one interrupt wakeup and 167 context switches. All counter growth
occurred within a single 30-second interval. Two threads were sampled throughout.
RSS ranged from 8.20 to 8.95 MiB, above the 8 MiB target. Physical footprint
ranged from 2.33 to 2.91 MiB. No leaks, sockets or normal log files were
reported. The worker stopped successfully. This run included activity and
requires repeated quiet baseline and candidate measurements before acceptance.

## Physical validation

Run `.build/release/mx3-lite --run-foreground` with the regular worker stopped.
Use normal mode because debug logging intentionally changes tap subscriptions.
Check both wheels, rapid reversals, free spin, trackpad scrolling, side buttons,
all four gestures, and holding the gesture button after an action. Release must
restore cursor movement. Disconnect the mouse, try the trackpad, reconnect and
check the first wheel event. Repeat after sleep. Stop with Control+C.
Use a separate damping-mode run to assess the curve when the saved mode is EMA.

For dispatch experiments, stop the normal worker and run one command at a time.
The development binary uses the saved mappings and overrides only the gesture
backend in memory. It requires Accessibility and Input Monitoring. It listens
for the expected Ctrl+Arrow pair and reports elapsed time from dispatch start
to each main-loop callback. Test one gesture at a time without pressing arrow
keys manually. No shortcuts are generated automatically.

```bash
bash scripts/performance/run-input-probe.sh shortcut systemEvents
bash scripts/performance/run-input-probe.sh shortcut 0
bash scripts/performance/run-input-probe.sh shortcut 2
bash scripts/performance/run-input-probe.sh shortcut 5
bash scripts/performance/run-input-probe.sh shortcut 10
```

Numeric choices select direct CGEvent posting with the given hold in ms.
A nonzero hold blocks the same loop that observes delivery, so callback times
include that delay. They cannot measure when the desktop animation begins.
Check actual actions for misses, duplicates, ordering and modifier interactions.
`cgEvent` became the default after the maintainer found it faster in daily use.
The probe above has not been used to measure that difference.
