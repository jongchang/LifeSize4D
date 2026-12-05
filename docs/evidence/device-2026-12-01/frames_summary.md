# Frame timing by run

Late interval threshold: ≥ 16.665 ms (1.5 × 11.11 ms).
The denominator is the count of unique frames with a positive interval. GPU samples are per completed command buffer when IDs or timestamps are present. Percentiles use linear interpolation.

| Run | Condition | Intervals / frames | Interval p50 / p95 / p99 (ms) | Late intervals | GPU samples / commands | GPU p50 / p95 / p99 (ms) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1. frames-20261201-215807-616-1.csv | A | 299/300 | 11.11 / 11.11 / 11.11 | 0/299 (0.0%) | 300/300 | 5.91 / 7.58 / 10.17 |
| 2. frames-20261201-215807-616-2.csv | B | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 5.93 / 7.93 / 10.07 |
| 3. frames-20261201-215807-616-3.csv | C | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 6.40 / 7.86 / 9.73 |
| 4. frames-20261201-215807-616-4.csv | B | 20/20 | 11.11 / 11.11 / 11.11 | 0/20 (0.0%) | 20/20 | 5.11 / 6.66 / 9.23 |
| 5. frames-20261201-215807-616-5.csv | A | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 5.40 / 7.51 / 10.67 |
| 6. frames-20261201-215807-616-6.csv | B | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 6.50 / 8.90 / 9.82 |
| 7. frames-20261201-215807-616-7.csv | C | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 6.34 / 8.71 / 9.66 |
| 8. frames-20261201-215807-616-8.csv | B | 58/58 | 11.11 / 11.11 / 11.11 | 0/58 (0.0%) | 58/58 | 5.45 / 7.81 / 9.83 |
| 9. frames-20261201-215807-616-9.csv | A | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 5.79 / 7.60 / 8.05 |
| 10. frames-20261201-215807-616-10.csv | B | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 6.31 / 8.70 / 9.83 |
| 11. frames-20261201-215807-616-11.csv | C | 300/300 | 11.11 / 11.11 / 11.11 | 0/300 (0.0%) | 300/300 | 6.09 / 7.95 / 10.11 |

## Recorded run conditions

| Run | Header metadata |
| --- | --- |
| 1 | build=2026-12-01T12:17:36Z, depthPass=false, quality=0.50, foveation=true, layout=layered, views=2, segment=1, started=2026-12-01T12:58:07Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 2 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=2, started=2026-12-01T12:58:36Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 3 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=3, started=2026-12-01T12:58:57Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=true |
| 4 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=4, started=2026-12-01T12:59:16Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 5 | build=2026-12-01T12:17:36Z, depthPass=false, quality=0.50, foveation=true, layout=layered, views=2, segment=5, started=2026-12-01T12:59:16Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 6 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=6, started=2026-12-01T12:59:32Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 7 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=7, started=2026-12-01T12:59:46Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=true |
| 8 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=8, started=2026-12-01T13:00:17Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 9 | build=2026-12-01T12:17:36Z, depthPass=false, quality=0.50, foveation=true, layout=layered, views=2, segment=9, started=2026-12-01T13:00:18Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 10 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=10, started=2026-12-01T13:00:33Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=false |
| 11 | build=2026-12-01T12:17:36Z, depthPass=true, quality=0.50, foveation=true, layout=layered, views=2, segment=11, started=2026-12-01T13:00:46Z, asset=penguin_walk, splatsTotal=60091, os=27.0.1, device=RealityDevice14;1, depthCull=true |
