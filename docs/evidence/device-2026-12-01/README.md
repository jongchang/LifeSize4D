# Apple Vision Pro 기기 확인 결과 (2026-12-01 \~ 2026-12-02)

2026-12-01 저녁 \~ 2026-12-02 새벽(반납 전) Apple Vision Pro(M2, `RealityDevice14,1`, visionOS `27.0.1`)에서 확인한 **[사실]** 측정값과 그래프 원본을 모아 둔 폴더입니다. 대용량 원본(사진·영상 `out/captures/`, 전체 콘솔 로그 `out/device-2026-12-01/`)은 git에 넣지 않고 로컬 보관하며, 이 폴더에는 요약 문서·CSV 사본(`registration.csv`)·데이터 그래프만 남깁니다.

## 이 폴더의 파일

| 파일 | 출처 / 생성 명령 | 내용 |
| --- | --- | --- |
| [frames_summary.md](frames_summary.md) | `tools/analyze_frames.py` (Block 2 `frames-*.csv` 11개) | 90 Hz 프레임 간격·GPU 시간 p50/p95/p99 요약표 |
| [frame_timings.png](frame_timings.png) | `tools/analyze_frames.py` | 프레임 간격·GPU 명령 버퍼 분포 히스토그램 |
| [abc_comparison.png](abc_comparison.png) | `tools/analyze_frames.py` | 구간별(A 깊이 끔 / B 깊이 켬 / C 깊이 켬+컬링) p50/p95/p99 비교 |
| [registration.csv](registration.csv) | `out/device-2026-12-01/documents_final/registration.csv` 사본 | 바닥 두 표시점 정합 원시 기록 12행(물리 기준점 정합, SLAM 아님) |
| [registration_summary.md](registration_summary.md) | `tools/analyze_registration.py` | 같은 실행 반복 편차·재실행 기준선 차 요약표 |
| [registration_summary.png](registration_summary.png) | `tools/analyze_registration.py` | 같은 실행 반복 편차(좌) · 재실행 기준선 차(우) 그래프 |
| [tracking_summary.md](tracking_summary.md) | `tools/plot_tracking_log.py` (`R3_console.txt`) | 카메라 가림 8회 보류·회복 및 바닥 높이 요약표 |
| [tracking_timeline.png](tracking_timeline.png) | `tools/plot_tracking_log.py` | 3단 시간축 그래프(`tracking:` 상태 / 펭귄 X·Z / 바닥 높이 y) |

---

## 1. 수집 자료와 생략 항목 (로컬 원본 목록)

- **콘솔·메모(`out/device-2026-12-01/`, git 제외)**: `block1_console`, `block2_console.txt`, `R2_console.txt`, `R3_console.txt`, `R4-1_console.txt`, `R4-4_console.txt`, `block1_memo.txt`, `block3_memo.txt`, `R0_memo.txt`, `R2_memo.txt`, `R3_memo.txt`, `R4_memo.txt`, `R5_memo.txt`, `R6_memo.txt`.
- **프레임 CSV(`out/device-2026-12-01/documents/`, 2026-12-01 22:12 KST 추출)**: Block 2 `frames-20261201-215807-616-{1..11}.csv` 11개(Release, 깊이 패스 끔/켬/켬+컬링).
- **정합·레이아웃(`out/device-2026-12-01/documents_final/`, 2026-12-02 07:24 KST 추출)**: `registration.csv`(12행, 2026-12-01 19:29\~20:01 UTC / KST 2026-12-02 04:29\~05:01), `layout.lifesize4d.json`.
- **기기 캡처(`out/captures/`, git 제외)**: 사진·영상 총 107개.
- **사용자 판단으로 생략한 측정**:
  - 새벽 R5-4·R6 동안의 `frames-*.csv`: 발열 상태 프레임 최적화는 이 프로젝트의 목적이 아니므로 기록하지 않음(차가운 상태의 Block 2 90 Hz 기록으로 충분).
  - 바닥 표시점 복원 뒤 줄자 실측: 육안으로 "거의 같은 자리" 확인 후 생략(2026-12-02 05:16 KST 사용자 판단).

---

## 2. 측정값과 기기 관찰 ([사실])

### 2-1. 성능 (`frames-*.csv`, Block 2, Release)
- **조건**: Release 빌드, `penguin_walk` 60,091 splats, `Render quality = 0.50`, 90 Hz, `layered` 2뷰, `foveation = true`, `os = 27.0.1`, `device = RealityDevice14,1`.
- **프레임 간격**: 11개 파일(2,777개 유효 간격) 전체에서 p50 / p95 / p99 = **11.11 / 11.11 / 11.11 ms**. 지연 간격(≥ 16.665 ms) **0/2,777**, 12 ms 초과 **0/2,777**(최댓값 11.111 ms).
- **GPU 명령 버퍼 p95** (`tools/analyze_frames.py` 선형 보간, 상세는 [frames_summary.md](frames_summary.md)):
  - 깊이 패스 끔(A, 300프레임 × 3 — 구간 1·5·9): **7.51 / 7.58 / 7.60 ms** (`7.5~7.6 ms`).
  - 깊이 패스 켬(B, 300프레임 × 3 — 구간 2·6·10): **7.93 / 8.70 / 8.90 ms** (전환 중 단기 구간 4번 20프레임 6.66 ms, 8번 58프레임 7.81 ms).
  - 깊이 패스 켬 + 컬링(C, 300프레임 × 3 — 구간 3·7·11): **7.86 / 7.95 / 8.71 ms**.
- **발열 상태(`thermalState`)**: 모든 행 `nominal`(차가운 상태).

### 2-2. 바닥 두 표시점 정합·복원 (`registration.csv`, `R4-1`/`R4-4` 콘솔, `R4_memo.txt`)
물리 기준점(바닥 테이프 표시점 A·B) 기반 로컬 좌표계 정합(이슈 #11, SLAM이 아님) 결과입니다. 상세는 [registration_summary.md](registration_summary.md)와 [registration_summary.png](registration_summary.png)에 있습니다.
- **같은 실행 안 재지정(5회, `attempt >= 2`)**: 펭귄 위치 차(`dObjectCm`) **2.32\~2.92 cm**, 원점(`dOriginCm`) **2.30\~2.71 cm**, 먼 방향점(`dDirectionCm`) **3.64\~8.21 cm**, 축 각(`dYawDeg`) **−1.58°\~+0.91°**.
- **앱 재실행 첫 지정 기준선 차(6회, `attempt == 1`)**: 저장 기준선 대비 **−3.53\~+2.78 cm**(절댓값 중앙값 1.58 cm, 최댓값 3.53 cm).
- **광선 원점 ↔ 머리(`rayOriginToHeadCm`, Pinch 11회)**: **2.58\~5.79 cm**(중앙값 5.43 cm).
- **복원**: 육안으로 "거의 같은 자리" 확인(`R4-4` 콘솔 `window check 0.0 mm`). 줄자 실측은 수행하지 않음.
- **입력 관찰(`R4_memo.txt`)**: Pinch는 먼 점에서 조준 피드백이 없어 눈대중으로 약 3 cm 어긋나기도 하며 막연함. Head ray는 흰 조준점 덕에 정확하지만, 머리를 테이프에 고정한 채 눈으로 창의 `Mark here` 버튼을 보고 동시에 핀치하기가 매우 불편함.

### 2-3. 추적 보류 (`R3_console.txt`, `R3_memo.txt`)
상세는 [tracking_summary.md](tracking_summary.md)와 [tracking_timeline.png](tracking_timeline.png)에 있습니다.
- **카메라 가림 8회**: 8회 모두 상태가 `noAnchor`(world tracking provider 정지)로 전환되었으며, `limited`는 **0회**(세션 종료 시 `frame 16830` 이후 미회복 `noAnchor` 1건 별도).
- **배치 유지**: 8회 회복 모두 펭귄 수평 좌표 `(1.68, −0.77)` m와 방향 `yaw −90.5°`가 바뀌지 않음.
- **바닥 높이 회복**: 첫 회복(`frame 8621`) 직후 `PlaneDetection` 바닥 높이가 **0.669 m**로 튀어 `frame 8640`까지 유지된 뒤 `frame 8730`에서 `0.001 m`로 복귀(109프레임, 90 Hz 기준 약 1.2 s). 나머지 7회 회복은 **−0.030 \~ +0.030 m**(±3 cm).

### 2-4. 합성기 깊이 관찰 (`R2_memo.txt`, `R5_memo.txt`, `R6_memo.txt`)
- 깊이 패스 끔 + 펭귄 뒤에 방 메시가 없는 곳(유리문, 먼 바깥, 메시 구멍): 펭귄 상반신·머리가 사각 블록 모양으로 사라짐. `R2-1`에서 `Room mesh occlusion`과 깊이 패스를 함께 끄면 펭귄이 사라지고, 깊이 패스를 켜면 다시 보임.
- 깊이 패스 켬: 몸통과 머리는 정상 표시되고, 흐린 테두리만 계단 모양으로 깎임.
- 뒤에 방 메시가 있는 의자 앞: 깊이 패스 끔·켬 모두 계단 깨짐 없음.
- `Render quality` 최저\~최고 슬라이더 변경: 계단 블록 크기 변화 없음.
- 관련 로컬 캡처 파일명(`out/captures/`, git 제외): `r2_1_Room mesh occlusion_off*`, `r5_depth_*_glass*`, `r5_depth_*_chair`, `R5-3_1~8`, `r6_depth_off*`, `r6_depth_on`, `r6_wireframe`.

### 2-5. 그 밖의 기기 관찰 (`block1_memo.txt`, `block3_memo.txt`, `R2_memo.txt`, `R2_console.txt`, `R6_memo.txt`)
- **실제 크기(`block1_memo.txt`)**: `realHeightM = 1.0 m` 설정으로 세운 펭귄을 줄자로 잰 높이 약 **1.1 m**.
- **색감(`block3_memo.txt`, `R2_memo.txt`)**: 주광색 형광등 방 기준 수동 보정값 `Exposure −0.5 EV`, `Temperature +0.20`, `Saturation ×1.00`. `Auto (room light)`는 밝기 변화 감지 후 지연이 있으며 연속 대신 2\~3단계 이산적으로 적용됨.
- **자동 노출 하한 포화(`R2_console.txt`)**: 조명을 어둡게 한 두 구간에서 자동 노출 보정이 하한 **−2.00 EV**에 걸려 멈춤. `room light` 로그 50줄 가운데 Auto를 적용한(`applied`) 35줄 중 11줄이 `auto -2.00 EV`이고(앞 15줄은 Auto를 켜기 전 `off`), 그때 `log2 L`은 **−6.29\~+3.15**로 기준 `+9.22`보다 6 EV 넘게 낮음. 하한은 코드 범위 `AmbientLightEstimator.exposureEVRange`(−2\~+1 EV)라, 기준보다 2 EV 넘게 어두워진 만큼은 보정하지 않음.
- **원안 잔상(`R6_memo.txt`)**: `Ghost at original`을 켜면 실제 방 위에서 반투명하게 표시되며 너머 가구가 비쳐 보임(`r6_ghost*`).
- **남은 한계**: 가구 관통(`r5_penetration*`), 왕복 재생(`pingpong`)에 따른 뒤로 걷기(`r5_pingpong`).
