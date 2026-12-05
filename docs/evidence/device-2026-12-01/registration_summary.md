# Floor-mark registration repeatability and restore error summary

물리 기준점(바닥 두 표시점 A·B) 기반 로컬 좌표계 정합(이슈 #11, `Packages/SpaceModel`) 요약입니다. SLAM/VIO 계측이 아닙니다.

- 입력 CSV: registration.csv (총 12행, 8개 세션·입력 그룹)
- 줄자 실측 복원 오차: 미입력 (`--tape-cm` 또는 `--tape-file`로 전달)
- 중앙값은 선형 보간을 사용하며, 부호가 있는 열(`dYawDeg`, `dBaselineCm`, `savedBaselineDiffCm`)은 절댓값(`|·|`) 중앙값/최댓값으로 요약합니다.

## 1. 세션 · 입력별 반복 편차 (`registration.csv`)

| Group | Session | Input | Attempts (pairs) | Floor source | Baseline med [min..max] (m) | dOrigin med/max (cm) | dDirection med/max (cm) | abs(dYaw) med/max (°) | abs(dBaseline) med/max (cm) | dObject med/max (cm) | abs(savedBaselineDiff) med/max (cm) | rayOriginToHead med/max (cm) |
| --- | --- | --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| S1 · pinch | 2026-12-01T19:29:24Z | pinch | 3 (2) | planeDetection | 1.611 [1.609..1.680] | 2.44 / 2.48 | 6.73 / 6.96 | 0.15 / 0.26 | 7.05 / 7.11 | 2.60 / 2.89 | 7.05 / 7.11 | 4.35 / 5.43 |
| S2 · pinch | 2026-12-01T19:35:07Z | pinch | 3 (2) | planeDetection | 1.603 [1.593..1.618] | 2.51 / 2.71 | 5.93 / 8.21 | 0.98 / 1.58 | 2.52 / 4.02 | 2.89 / 2.92 | 1.02 / 4.02 | 4.36 / 4.66 |
| S3 · headRay | 2026-12-01T19:35:07Z | headRay | 1 (1) | planeDetection | 1.633 [1.633..1.633] | 2.30 / 2.30 | 5.29 / 5.29 | 0.91 / 0.91 | 1.51 / 1.51 | 2.51 / 2.51 | 1.51 / 1.51 | — |
| S4 · pinch | 2026-12-01T19:49:59Z | pinch | 1 (0) | planeDetection | 1.621 [1.621..1.621] | — | — | — | — | — | 2.78 / 2.78 | 5.79 / 5.79 |
| S5 · pinch | 2026-12-01T19:54:45Z | pinch | 1 (0) | planeDetection | 1.636 [1.636..1.636] | — | — | — | — | — | 1.53 / 1.53 | 5.74 / 5.74 |
| S6 · pinch | 2026-12-01T19:56:10Z | pinch | 1 (0) | planeDetection | 1.637 [1.637..1.637] | — | — | — | — | — | 0.08 / 0.08 | 5.69 / 5.69 |
| S7 · pinch | 2026-12-01T19:59:27Z | pinch | 1 (0) | planeDetection | 1.620 [1.620..1.620] | — | — | — | — | — | 1.62 / 1.62 | 5.69 / 5.69 |
| S8 · pinch | 2026-12-01T20:00:48Z | pinch | 1 (0) | planeDetection | 1.585 [1.585..1.585] | — | — | — | — | — | 3.53 / 3.53 | 5.71 / 5.71 |

## 2. 입력 방식별 합산 비교

| Input | Total rows (repeat pairs) | dOrigin med/max (cm) | dDirection med/max (cm) | abs(dYaw) med/max (°) | dObject med/max (cm) | abs(savedBaselineDiff) med/max (cm) | savedBaselineDiff range (cm) | rayOriginToHead med/max (cm) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| pinch | 11 (4) | 2.44 / 2.71 | 6.73 / 8.21 | 0.32 / 1.58 | 2.88 / 2.92 | 2.20 / 7.11 | -6.99 .. +7.11 | 5.43 / 5.79 |
| headRay | 1 (1) | 2.30 / 2.30 | 5.29 / 5.29 | 0.91 / 0.91 | 2.51 / 2.51 | 1.51 / 1.51 | +1.51 .. +1.51 | — |

## 2-1. 같은 실행 반복 편차 vs 재실행 기준선 차

- 같은 실행 안 재지정 (5회): 오브젝트(dObject) 2.32..2.92 cm (중앙값 2.86), 원점(dOrigin) 2.30..2.71 cm, 방향점(dDirection) 3.64..8.21 cm, 축(dYaw) -1.58 .. +0.91°
- 재실행 첫 지정 기준선 차 (`attempt == 1`, 6회): 부호 범위 -3.53 .. +2.78 cm, 절댓값 중앙값/최댓값 1.58 / 3.53 cm

## 3. 줄자 실측 물리 복원 오차 (HANDOFF 11번 5단계)

줄자 실측 복원 오차가 전달되지 않았습니다(`--tape-cm` 또는 `--tape-file` 옵션 사용).

## 4. 진단 확인

- 모든 행이 `planeDetection` 바닥, 기준선 1.0 m 이상, `rayOriginToHeadCm` 정상 범위(< 20 cm 또는 미해당)입니다.

## 5. 원시 지정 기록

| Session | # | Input | Floor | Baseline (m) | Yaw (°) | dOrigin (cm) | dDir (cm) | dYaw (°) | dBase (cm) | dObj (cm) | savedBaseDiff (cm) | rayToHead (cm) |
| --- | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2026-12-01T19:29:24Z | 1 | pinch | planeDetection | 1.609 | 51.20 | — | — | — | — | — | — | 4.35 |
| 2026-12-01T19:29:24Z | 2 | pinch | planeDetection | 1.680 | 51.15 | 2.39 | 6.51 | -0.04 | +7.11 | 2.32 | +7.11 | 5.43 |
| 2026-12-01T19:29:24Z | 3 | pinch | planeDetection | 1.611 | 50.89 | 2.48 | 6.96 | -0.26 | -6.99 | 2.89 | -6.99 | 2.58 |
| 2026-12-01T19:35:07Z | 1 | pinch | planeDetection | 1.618 | 4.14 | — | — | — | — | — | +0.77 | 4.66 |
| 2026-12-01T19:35:07Z | 2 | headRay | planeDetection | 1.633 | 5.05 | 2.30 | 5.29 | +0.91 | +1.51 | 2.51 | +1.51 | — |
| 2026-12-01T19:35:07Z | 3 | pinch | planeDetection | 1.593 | 3.47 | 2.32 | 8.21 | -1.58 | -4.02 | 2.86 | -4.02 | 4.36 |
| 2026-12-01T19:35:07Z | 4 | pinch | planeDetection | 1.603 | 3.86 | 2.71 | 3.64 | +0.38 | +1.02 | 2.92 | +1.02 | 4.35 |
| 2026-12-01T19:49:59Z | 1 | pinch | planeDetection | 1.621 | 66.97 | — | — | — | — | — | +2.78 | 5.79 |
| 2026-12-01T19:54:45Z | 1 | pinch | planeDetection | 1.636 | 69.18 | — | — | — | — | — | +1.53 | 5.74 |
| 2026-12-01T19:56:10Z | 1 | pinch | planeDetection | 1.637 | 3.91 | — | — | — | — | — | +0.08 | 5.69 |
| 2026-12-01T19:59:27Z | 1 | pinch | planeDetection | 1.620 | 62.40 | — | — | — | — | — | -1.62 | 5.69 |
| 2026-12-01T20:00:48Z | 1 | pinch | planeDetection | 1.585 | 69.05 | — | — | — | — | — | -3.53 | 5.71 |
