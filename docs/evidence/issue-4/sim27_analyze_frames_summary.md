# Frame timing by run

Late interval threshold: ≥ 25.005 ms (1.5 × 16.67 ms).
The denominator is the count of unique frames with a positive interval. GPU samples are per completed command buffer when IDs or timestamps are present. Percentiles use linear interpolation.

| Run | Condition | Intervals / frames | Interval p50 / p95 / p99 (ms) | Late intervals | GPU samples / commands | GPU p50 / p95 / p99 (ms) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1. frames-20261201-012440-1.csv | A | 299/300 | 16.67 / 16.67 / 16.67 | 2/299 (0.7%) | 300/300 | 0.15 / 0.27 / 0.41 |

## Recorded run conditions

| Run | Header metadata |
| --- | --- |
| 1 | build=2026-11-30T14:12:11Z, depthPass=false, quality=none, foveation=false, layout=layered, views=1, segment=1, started=2026-11-30T16:24:40Z, asset=penguin_walk, splatsTotal=60091, os=27.2.0, device=RealityDevice14;1 simulator |
