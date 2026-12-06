# LifeSize4D

Custom Metal + `CompositorServices` renderer for Apple Vision Pro that composites dynamic 4D Gaussian Splatting (`.splatv`) assets into passthrough space at 1:1 physical scale (90 Hz stereo).

팀 프로젝트 「Dynamic Scene Creator」의 2D 웹 뷰어에 머물던 동적 4DGS(`.splatv`) 자산을 Apple Vision Pro 패스스루 실공간에 1:1 물리 치수로 세우고, 양안 렌더링·실물 가림·공간 정합 과제를 구현·계측한 visionOS 프로젝트입니다. 범용 3D 저작·편집기나 배치 검수 도구를 표방하지 않으며, 정적 버퍼만 지원하는 RealityKit 기본 스플랫 렌더러의 한계를 넘어 동적 스플랫이 실제 방 안에 놓이기 위한 조건을 검증합니다.

[![실제 거실에 1:1 크기로 선 4DGS 펭귄(발은 앞 탁자에 가려짐) — Apple Vision Pro 실기 캡처](docs/media/hero_penguin_room.jpg)](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)

<sub>Apple Vision Pro(M2, visionOS 27.0.1) 실제 기기 캡처(2026-12-01\~02): `penguin_walk` (60,091 splats, 설정 높이 `realHeightM = 1.0 m` · 외곽 포함 줄자 약 1.1 m), 앞 탁자 방 메시 가림 적용. ▶ [데모 영상](#데모-영상)</sub>

## 핵심 검증 결과

기기 수치는 **2026-12-01\~02 반납 전 Release 빌드**(Apple Vision Pro M2, visionOS 27.0.1, 전 구간 발열 `nominal`) 측정값입니다.

| 항목 | 측정 수치 | 측정 환경 · 조건 |
| --- | --- | --- |
| **기기 프레임 간격** | **90 Hz**, 간격 p95 **11.11 ms** (`12 ms` 초과 **0 / 2,777**) | 반납 전 Release, `60,091` splats, Render quality `0.50`, 포비에이션 켬, 양안 단일 텍스처 배열(`layered`), CSV 11개 |
| **기기 GPU 시간** | p95 **7.51\~8.90 ms** (깊이 패스 끔 **7.51\~7.60** / 켬 **7.93\~8.90** / 켬+컬링 **7.86\~8.71 ms**) | 반납 전 Release(깊이 켬은 Debug 토글), 조건별 `300`프레임 × 3구간 ([frames_summary.md](docs/evidence/device-2026-12-01/frames_summary.md)) |
| **추적 상실 보류** | 회복 **8/8**(`noAnchor`, 월드 앵커 소실)에서 수평 위치(X/Z)·방향(yaw) 유지 | `limited` 0회, 8회 모두 `(1.68, −0.77)` m · `yaw −90.5°` 유지; 첫 회복 직후 바닥 `+0.669 m` 튐(`109`프레임, 약 `1.2 s`) 포착 |
| **물리 기준점 정합** | 재지정 편차 **2.32\~2.92 cm** / 재실행 기준선 차 **−3.53\~+2.78 cm** | **물리 기준점 기반 로컬 좌표계 정합**(SLAM·VIO 아님), 기기 `registration.csv`(12행: 재지정 5회·재실행 6회) |
| **기준 렌더 일치도** | PSNR **62.1 / 67.6 / 68.6 dB** (솔리드 `t = 0`: **68.7 dB**) | Mac(M3 Pro) Metal 하네스 vs Python CPU 기준 이미지(`tools/ref_render.py`) 비교 (`t = 0 / 0.25 / 0.5`, `800×800`) |
| **자동화 테스트** | Swift **187개** (`110` + `45` + `32`) + Python **21개** | `SplatCore` 110 · `ScenePath` 45 · `SpaceModel` 32 · `tools/test_*.py` 21 (서명 불필요) |

> **검증 경계 ([v1.0.0 Release](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0))**: 기기(`RealityDevice14,1`)는 2026-12-02에 반납했습니다. 반납 뒤 반영한 수정(깊이 패스 기본 활성화, `Edge depth`, 회복 직후 바닥 높이 튐 보류, `Head ray` 핀치 확정 등)은 각 항목의 비기기 환경에서만 검증했으며 **실기 미확인**입니다 → [검증 범위 및 한계](#검증-범위-및-한계) · [docs/HANDOFF.md](docs/HANDOFF.md) · [CHANGELOG.md](CHANGELOG.md)

## 데모 영상

https://github.com/user-attachments/assets/ee3c10fe-e79f-4174-b3af-d2bae666aec0

<sub>**메인 (24초)** — 거실 바닥 1:1 배치(`penguin_walk`), 가구 가림·접지, 색감 보정 및 바닥 표시점(`Floor marks`) 제어 창 동작.</sub>

https://github.com/user-attachments/assets/a0a366f2-211b-46d3-aaf1-e1c4a4933b8d

<sub>**서브 (44초)** — 배치·색감 실시간 조절, 손 앞뒤 깊이 가림, 근접 시점 스플랫 렌더링.</sub>

<sub>두 영상 모두 2026-12-01\~02 기기 녹화본(반납 전 빌드로 촬영되어 반납 후 수정 사항은 미포함)입니다. 인라인 재생용 H.264 압축본(1080p·720p, 무음)이며, 4K 원본(`3840×2160`, `represent_1.mp4`·`represent_2.mp4`)은 [v1.0.0 Release](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)에 첨부되어 있습니다.</sub>

---

## 기술 과제와 구현

### 1. 커스텀 Metal 4DGS 렌더러 (`Renderer/Sources/SplatCore`)

Xcode 27.2 SDK 기준 RealityKit `GaussianSplatResource`는 `position · scale · rotation · opacity · sphericalHarmonics` 5개 정적 버퍼만 제공하며 시간·속도 입력을 지원하지 않습니다([docs/DESIGN.md](docs/DESIGN.md) 1절). 동적 4DGS 평가와 패스스루 깊이 합성을 직접 제어하기 위해 `CompositorServices` 기반 단일 역방향 Z 렌더 패스를 구현했습니다.

- **자산 정준화**: `64 B/splat` `.splatv` 원자료 파싱 및 0 패딩 제거(`penguin_walk`: `60,416` → 유효 `60,091`개)
- **GPU 4D 평가**: 프레임당 1회 Metal 컴퓨트 커널(`evaluateSplats`)에서 시간 다항식 위치·회전 및 3D 공분산(`float32`, `Vrk = 4·MᵀM`) 계산
- **정렬 및 양안 래스터화**: 두 눈 중점 대비 `pos(t)` 유클리드 거리 기준 16비트(`65,536`칸) CPU 계수 정렬(뒤→앞) + 단일 패스 양안 정점 증폭(`amplification_id`) EWA 래스터화 · 선형 사전곱 `over` 블렌드
- **기준 렌더 대조**: Python CPU 기준 렌더러(`tools/ref_render.py`) 대조 PSNR **62.1 / 67.6 / 68.6 dB** (`t = 0 / 0.25 / 0.5`, `800×800`)

### 2. 실공간 정합 · 렌더링 과제 7가지

2D 뷰어에서는 드러나지 않으나 패스스루 공간에 1:1 양안으로 합성할 때 발생하는 물리·그래픽스 문제와 구현 결과입니다.

| 과제 | 문제 원인 및 구현 방식 | 확인 결과 및 한계 | 증거 |
| --- | --- | --- | --- |
| **1. 실물 가림** | 가구 뒤로 배치해도 스플랫이 앞에 덮어 그려짐 → 단일 역방향 Z 패스 선두에서 `SceneReconstructionProvider` 방 메시를 깊이 전용 가림막(바닥 노이즈 완화 오프셋 `occluderBiasM = 0.03 m`)으로 선행 기록 | 기기에서 의자 등받이 뒤 가림 확인. 방 메시 구멍·경계 오차 및 가구 관통(충돌 회피 미구현)은 한계로 기록 | [failure-cases.md](docs/evidence/failure-cases.md) · [기기 실측](docs/evidence/device-2026-12-01/) · [DESIGN.md](docs/DESIGN.md) 5절 |
| **2. 1:1 접지 · 그림자** | 자산별 파일 축·단위가 다르고 부유 노이즈(floater) 존재 → 동물 자산 8종 축을 `.meta.json`으로 분리, 61단계 0.5\~99.5 백분위 필터(`GroundingInfo`)로 전 구간 최저점 접지 + 바닥 접촉 그림자 | `penguin_walk` `realHeightM = 1.0 m` 확정(기기 줄자 약 `1.1 m`, 상위 `0.5%` 외곽 스플랫 포함 추론). 접촉 그림자는 기기 토글 시 미세한 차이만 확인 | [기기 실측](docs/evidence/device-2026-12-01/) · [DESIGN.md](docs/DESIGN.md) 6·7절 |
| **3. 방 조명 색감** | 촬영 시 구워진 색이 실제 방 조명과 이질적 → `ObjectUniforms`(96 B) 패딩에 노출·색온도·채도 선형 보정 + `EnvironmentLightEstimationProvider` 큐브맵 GPU 입체각 가중 평균 기반 `Auto (room light)`(`1 s` 지수 평활) | 하네스 기본값 PSNR `inf`(알파·깊이 바이트 동일). 기기 주광색 형광등 수동 보정(`−0.5 EV`, `+0.20`, `×1.00`), `Auto`는 지연 후 2\~3단계 이산 적용 확인(어두운 구간 `−2.00 EV` 하한 포화) | [색감 보정 비교](docs/evidence/color-adjust/penguin_t025_color_adjust.png) · [방 조명 자동 색](docs/evidence/issue-15/) · [기기 실측](docs/evidence/device-2026-12-01/) |
| **4. 손 가림 · 깊이 패스** | 표면이 없는 스플랫과 실제 손·시스템 합성기 사이의 깊이 부재 → 픽셀 불투명도 기여도(`B = exp(−r²)·α ≥ 0.35`) 스플랫 깊이 패스 분리 + 깊이 전용 해석적 쿼드 축소 컬링(`kIsDepthCullEnabled`, 색 경로 무변경) | Mac 컬링 GPU `4.70 → 3.30 ms`. 기기 `90 Hz`(간격 p95 **11.11 ms**, GPU p95 **7.51\~8.90 ms**) 및 손 앞뒤 가림 확인. **배경 방 메시 없는 곳에서 `depth = 0` 픽셀이 사각 블록으로 빠지고 흐린 테두리가 계단처럼 깎이는 합성기 한계 발견** | [프레임 계측](docs/evidence/issue-4/) · [깊이 컬링](docs/evidence/issue-5/) · [기기 실측](docs/evidence/device-2026-12-01/) |
| **5. 클립 경계 흐림** | 동물 자산 8종 모두 `trbf_center = trbf_scale = 0.5`로 균일해 클립 양 끝 불투명도가 `0.37`배로 감쇠 → 시간 감쇠를 끄는 솔리드 모드 기본 적용 | CPU 기준 렌더러 대조(`t = 0`) **68.7 dB**, 기기 on/off 비교로 클립 끝 흐림 억제 확인. 왕복 재생(`pingpong`)에 따른 역방향 보행은 한계로 기록 | [failure-cases.md](docs/evidence/failure-cases.md) · [루프 경계 비교](docs/evidence/issue-14/) · [기기 실측](docs/evidence/device-2026-12-01/) |
| **6. 추적 상실 보류** | 카메라 가림 시 배치 좌표가 급변 → 머리 추적이 `tracked`가 아닐 때 새 배치를 보류하고 직전 유효 배치(X/Z·yaw·바닥 높이) 유지(`PlacementHold.swift`, `TrackingHold.swift`) | 기기 카메라 가림 8회 모두 `noAnchor`(`limited` 0회), 회복 8/8 모두 `(1.68, −0.77)` m · `yaw −90.5°` 유지. **첫 회복 직후 바닥 높이가 `0.669 m`로 튀어 약 `1.2 s`(`109`프레임) 부유 후 `0.001 m`로 복귀**한 현상 포착(나머지 7회 `±3 cm`) | [추적 보류](docs/evidence/issue-10/) · [보류 중 복원](docs/evidence/issue-39/) · [기기 실측](docs/evidence/device-2026-12-01/) |
| **7. 물리 기준점 정합** | 앱 재실행마다 ARKit 월드 원점이 변경됨 → 바닥 테이프 표시점 A(원점)·B(방향점) 기반 **물리 기준점 기반 로컬 좌표계 정합**(SLAM·VIO 아님)으로 `layout.lifesize4d.json` 저장·복원(`Packages/SpaceModel`) | 시뮬레이터 복원 기대값 대비 **0.38 mm** 이내. 기기 `registration.csv`(12행): 동일 실행 재지정 5회 오브젝트 차 **2.32\~2.92 cm**(원점 2.30\~2.71 cm, 방향점 3.64\~8.21 cm, 축 −1.58°\~+0.91°), 재실행 첫 지정 기준선 차 6회 **−3.53\~+2.78 cm**, 복원 육안 확인(창 표시값 대조 `window check 0.0 mm`, 줄자 실측 생략) | [두 점 정합](docs/evidence/issue-11/) · [기기 실측](docs/evidence/device-2026-12-01/) |

#### 기기 비교 캡처 — 가림(과제 1)과 접지(과제 2)

| 가림 끔 (`Room mesh occlusion` Off) | 가림 켬 (`Room mesh occlusion` On) |
| :---: | :---: |
| ![가림 끔: 의자 뒤에 있는 펭귄이 등받이 앞에 그려진 Vision Pro 실기 캡처](docs/media/occlusion_off_chair.jpg) | ![가림 켬: 펭귄 몸이 의자 등받이 뒤로 가려진 Vision Pro 실기 캡처](docs/media/occlusion_on_chair.jpg) |

<sub>**과제 1 (실물 가림)** — 동일 위치에서 `Room mesh occlusion`만 전환한 기기 캡처(2026-12-01\~02, 의자 영역 크롭). 끄면 의자 뒤에 배치된 스플랫이 등받이 앞에 덮어 그려지고, 켜면 방 메시 깊이에 의해 등받이 뒤로 가려집니다.<br>
**남은 한계**: ① 두 사진 모두 몸 외곽 일부가 사각 블록 단위로 깎여 있습니다. 깊이가 기록되지 않은(`depth = 0`) 반투명 픽셀을 시스템 합성기가 블록 단위로 폐기한 현상으로 판단합니다(추론, [DESIGN.md](docs/DESIGN.md) 5절; 반납 뒤 추가한 `Edge depth`의 해소 여부는 아래 검증 범위 절 참고). ② '켬'에서 좌석·등받이 경계에 발 일부가 노출되며, 방 메시 경계 오차인지 `depth = 0` 픽셀 소실인지는 단일 사진만으로 분리되지 않습니다.</sub>

![러그 위에 발을 딛고 선 펭귄을 45도 옆에서 본 Vision Pro 실기 캡처](docs/media/grounding_side45.jpg)

<sub>**과제 2 (1:1 접지)** — 러그 위에 접지된 펭귄을 45° 측면에서 촬영한 기기 캡처(2026-12-01\~02, 상단 제어 창 크롭). 인접 의자·탁자와 `1.0 m` 스케일을 비교할 수 있으며, 접촉 그림자는 기기에서도 켬·끔 대비가 작아 사진상 거의 드러나지 않습니다.</sub>

### 3. 보조 기능 (배치 비교 · 계측 · 미연결 모듈)

- **배치 미세 조정 및 원안 ↔ 수정안(`Original ↔ Revision`) 전환** (`Placement.swift`): 머리 포즈 기준 `Distance · X · Z · Yaw` 조절(최종 전방 거리 `Distance − Z ≥ 0.5 m` 유지). 전환해도 재생 위상 `t`와 일시정지 상태를 그대로 유지합니다(시뮬레이터 전환 **16\~71 ms** — [배치 비교 전환](docs/evidence/issue-2/), 반복 전환은 기기 미확인).
- **원안 반투명 잔상 (`Ghost at original`)**: 이전 자리와 이동한 자리를 한 화면에서 비교하기 위해 정렬 결과를 CPU에서 분할하고 풀스크린 `×0.3` 감쇠 레이어로 합성합니다. 잔상 레이어 자체는 깊이를 쓰지 않으며, 끄면 기존 렌더와 바이트 동일합니다(하네스 잔상 알파 중앙값 **0.300** · GPU **6.65\~6.70 ms**, 기기 반투명 표시 확인 — [원안 잔상 검증](docs/evidence/issue-9/); 반납 뒤 `Edge depth` 확장 동작은 아래 검증 범위 절 참고).
- **접힌 Debug UI 및 계측 스크립트**: 개발 스위치를 접힌 `Debug` 영역으로 분리([촬영 모드 창](docs/evidence/issue-3/)). 프레임 타이밍 기록(`LS4D_CSV=1` → `tools/analyze_frames.py`), 정합 편차 분석(`registration.csv` → `tools/analyze_registration.py`), 추적 시간축 플롯(`tools/plot_tracking_log.py`), 선택 실행형 손 관절 27개 CSV 기록([손 관절 로거](docs/evidence/issue-13/), 기기에서는 사용자 판단으로 건너뜀 — 기록 도구만 있고 인식은 미구현 · 0행)을 포함합니다.
- **경로 · 상호작용 패키지 (`Packages/ScenePath`)**: 현재 앱은 `SpaceModel`을 통해 `intersectFloor`만 사용하며, 경로 추종(`FollowWalk`)과 손 경로 그리기는 앱 미연결 상태입니다([걷기 루프 경계 비교](docs/evidence/issue-14/)).

---

## 검증 범위 및 한계

### 1. 기기 확인 완료 vs 기기 미확인

- **Vision Pro 기기 확인 완료 (2026-12-01\~02, M2, visionOS 27.0.1, 반납 전 빌드)**: `layered` 양안 90 Hz 유지(프레임 CSV 11개, 발열 `nominal`), `planeDetection` 바닥 접지(`realHeightM = 1.0 m`), 방 메시 가림·접촉 그림자·손 앞뒤 가림, 수동/자동 방 조명 색감 보정, 카메라 가림 추적 보류(`8/8` `noAnchor`), 바닥 두 점 정합·복원(육안 확인), 원안 반투명 잔상 표시. *(사용자 판단으로 건너뛴 항목: 복원 후 줄자 오차 5회 실측, 손 관절 27개 CSV 기록)*
- **반납 전 구현 기능 중 기기 미확인 항목** ([docs/HANDOFF.md](docs/HANDOFF.md) '기기 미확인 목록' 6·7번): 시스템이 몰입 공간을 닫은 뒤 재열기 동기화, `Original ↔ Revision` 반복 전환·콘솔 로그, `Reset color` 버튼, `Open immersive space` 단독 복구, 최소 앞 거리(`0.5 m`) 클램프, 깊이 패스 켬/끔 머리 이동 떨림 비교.
- **반납 후 수정 항목 (`실기 미확인` — 항목별 통과 환경 표기)**:
  - **스플랫 깊이 패스 기본 활성화** ([기본 깊이 패스 확인](docs/evidence/issue-49/)): 기기 프레임 CSV 11개를 근거로 `splatDepthPass` 기본값을 `true`로 변경 — **시뮬레이터(27.2) 부팅 확인 완료**, `v1.0.0` 기본 상태의 기기 부팅은 **미확인**(기기 측정 당시에는 Debug 토글로 활성화).
  - **`Edge depth` 패스 추가** ([Edge depth 하네스 검증](docs/evidence/issue-50/)): `alpha > 1/255`이면서 `depth = 0`인 외곽·잔상 픽셀에 무게중심 시점 깊이를 채움(`memoryless .stencil8`) — **Mac 하네스 7조건(`depth = 0` 유색 픽셀 `0 px`, 끔 시 바이트 동일) 및 Swift 단위 테스트 8개 통과**, **시뮬레이터는 Metal 깊이·스텐실 결합 제약으로 미지원(자동 비활성)**. 기기에서의 ① 블록 깨짐 해소 여부, ② 별도 `stencil8 + memoryless + rate map + layered` 조합 수용 여부, ③ 흐린 테두리의 손 가림 범위 변화는 **미확인**.
  - **추적 회복 직후 바닥 높이 튐 보류 (`FloorRecovery`)**: 회복 직후 `> 10 cm` 바닥 높이 변화를 `±3 cm` 이내 `1.5 s` 안정 시까지 보류 — **기기 로그(`0.669 m × 109프레임`) 재현 Swift 단위 테스트 통과**, 기기 동작 **미확인**.
  - **`Head ray` 공간 핀치 확정 · 복원 대기 안내 · 등록 CSV 파일 회전**: `Head ray` 모드 몰입 공간 핀치 확정(`pinchAim`, **Swift 단위 테스트·`LS4D_MARKS` 회귀 통과**), 추적 제한 중 복원 대기 안내 문구(**시뮬레이터 `restore@5` 확인**), `registration.csv` 헤더 변경 시 새 파일 회전(**Swift 단위 테스트·시뮬레이터 Documents 확인**) — 모두 기기 동작 **미확인**.
  - *(참고: 반납 후 함께 보강한 `tools/analyze_registration.py` 두 열 줄자 CSV 파서 검사는 Mac 오프라인 분석 스크립트 수정으로 **Python 단위 테스트 통과** — 기기 실행과 무관)*

### 2. 검증 증거 및 데이터 그래프 색인

대용량 기기 원본(`out/captures/` 107개)과 전체 콘솔 로그는 저장소 밖에 보관하며, 저장소에는 요약 문서·원시 CSV 사본·데이터 그래프·시뮬레이터 증거를 포함합니다(전체 목록 및 재대여 검증 순서: [docs/HANDOFF.md](docs/HANDOFF.md)).

- **Vision Pro 기기 실측 요약 및 그래프**: [docs/evidence/device-2026-12-01/](docs/evidence/device-2026-12-01/)
  - 90 Hz 프레임·GPU 시간표 및 그래프: `frames_summary.md`, `frame_timings.png`, `abc_comparison.png`
  - 두 점 정합 원시 CSV 및 그래프: `registration.csv`, `registration_summary.md`, `registration_summary.png`
  - 추적 보류·바닥 높이 3단 시간축 그래프: `tracking_summary.md`, `tracking_timeline.png`
- **실패 유형 · 한계 정리**: [docs/evidence/failure-cases.md](docs/evidence/failure-cases.md)
- **오프라인 하네스 · 시뮬레이터 27.2 증거**:
  - 조명·색감: [색감 보정 비교 PNG](docs/evidence/color-adjust/penguin_t025_color_adjust.png) · [방 조명 자동 색(issue-15)](docs/evidence/issue-15/)
  - 프레임·깊이: [프레임 계측 CSV(issue-4)](docs/evidence/issue-4/) · [깊이 단계 컬링(issue-5)](docs/evidence/issue-5/) · [기본 깊이 켬(issue-49)](docs/evidence/issue-49/) · [Edge depth 커버리지(issue-50)](docs/evidence/issue-50/)
  - 추적·정합: [추적 제한 보류(issue-10)](docs/evidence/issue-10/) · [보류 중 복원(issue-39)](docs/evidence/issue-39/) · [바닥 두 점 정합(issue-11)](docs/evidence/issue-11/)
  - 배치·UI·경로: [배치 비교 전환(issue-2)](docs/evidence/issue-2/) · [촬영 모드 창(issue-3)](docs/evidence/issue-3/) · [원안 반투명 잔상(issue-9)](docs/evidence/issue-9/) · [손 관절 로거(issue-13)](docs/evidence/issue-13/) · [걷기 루프 경계(issue-14)](docs/evidence/issue-14/)

---

## 저장소 구조

전체 데이터 흐름(Mermaid), 단일 렌더 패스 합성 순서, 모듈별 책임, 시스템 제공 vs 자체 구현 경계는 [**docs/ARCHITECTURE.md**](docs/ARCHITECTURE.md)에 정리되어 있습니다.

```text
LifeSize4D/
├── App/LifeSize4D/            # visionOS 앱 (CompositorServices, ARKit, 추적 보류/바닥 회복, 표시점 정합, CSV/손 기록, 방 조명, UI)
├── Renderer/
│   ├── Sources/SplatCore/     # 공용 Metal 4DGS 렌더러, 셰이더, 접지, 정렬, 배치, 잔상, 깊이 컬링, Edge depth, 조명, 텔레메트리
│   ├── Sources/SplatHarness/  # macOS CLI 검증·벤치마크·보폭·잔상·깊이 컬링·Edge depth 하네스 (서명 불필요)
│   └── Tests/SplatCoreTests/  # SplatCore 단위 테스트 (110개)
├── Packages/
│   ├── SpaceModel/            # 바닥 두 표시점 로컬 좌표계·지정 상태 기계·편차 CSV·레이아웃 저장 v1 (32개 테스트)
│   └── ScenePath/             # 경로·상호작용·장면 JSON 순수 Swift 패키지 (45개 테스트, intersectFloor만 앱 연결)
├── tools/                     # ref_render.py, compare.py, verify.sh, 프레임/정합/추적 분석 스크립트, fixtures/, Python 테스트 (21개)
└── docs/                      # ARCHITECTURE, BRIEF, DESIGN, SPLATV_SPEC, HANDOFF, INTERACTION, ai-log, evidence/
```

주요 문서: [ARCHITECTURE.md](docs/ARCHITECTURE.md) · [DESIGN.md](docs/DESIGN.md) · [BRIEF.md](docs/BRIEF.md) · [SPLATV_SPEC.md](docs/SPLATV_SPEC.md) · [HANDOFF.md](docs/HANDOFF.md) · [INTERACTION.md](docs/INTERACTION.md) · [CHANGELOG.md](CHANGELOG.md)

---

## 빌드 및 검증

### 요구 환경
- macOS (Apple Silicon), Xcode 27.2, visionOS 27.2 시뮬레이터 런타임
- 배포 대상: **visionOS 27.0** (기기 실행 시 Apple Vision Pro visionOS 27 필요)

### 1. 단위 테스트 (서명 불필요)
```bash
# Swift 단위 테스트: Renderer(110개) + Packages/ScenePath(45개) + Packages/SpaceModel(32개)
./tools/verify.sh

# Python 분석 스크립트 단위 테스트 (21개)
python3 -m unittest discover -s tools -p "test_*.py" -v
```

### 2. macOS 하네스 및 기준 렌더 대조 (서명 불필요)
```bash
# Python CPU 기준 렌더러 vs Metal 하네스 PSNR 검증
zsh tools/g1_check.sh App/LifeSize4D/Assets/penguin_walk.splatv

# 단일 프레임 렌더 / 깊이 컬링 검증 (예시)
cd Renderer
swift run -c release SplatHarness \
  --asset ../App/LifeSize4D/Assets/penguin_walk.splatv \
  --meta ../App/LifeSize4D/Assets/penguin_walk.meta.json \
  --world --extras --solid --color linear --t 0.25 --depth-cull --out ../out/preview
```

### 3. 데이터 분석 및 그래프 스크립트 (Python)
```bash
# matplotlib 환경에서 합성 fixture 검증 (상세 사용법: tools/fixtures/README.md)
python3 tools/analyze_frames.py tools/fixtures/frames-synthetic-*.csv
python3 tools/analyze_registration.py tools/fixtures/registration-synthetic.csv --tape-cm 1.5 2.0 1.0 2.5 1.5
python3 tools/plot_tracking_log.py tools/fixtures/tracking-console-synthetic.txt
```

### 4. visionOS 시뮬레이터 빌드 (서명 불필요)
```bash
./tools/verify.sh --sim
```

### 5. Apple Vision Pro 기기 빌드 (개인 서명 설정)
저장소에는 인증서·개발자 팀 설정을 포함하지 않으며 기본 Bundle Identifier는 임시값(`com.example.LifeSize4D`)입니다. Xcode에서 `App/LifeSize4D.xcodeproj`를 열고 `LifeSize4D` 타깃의 **Signing & Capabilities**에서 본인 **Development Team**과 고유 **Bundle Identifier**를 지정한 뒤 페어링된 기기로 빌드합니다(기기 점검 순서: [docs/HANDOFF.md](docs/HANDOFF.md)).

---

## 출처 · 기여 경계 · AI 협업 방식

### 1. 팀 프로젝트 출처와 본 저장소 범위
- **원본 팀 프로젝트**: 부스트캠프 AI Tech 8기 CV-09 최종 프로젝트 「Dynamic Scene Creator」 (5인 팀, 2025-12\~2026-02)
  - 팀 내 본인 담당: 주제 제안, 파이프라인 모듈 구조·단일 CLI 설계 일부, 웹 4DGS 뷰어 및 Scene Composer 개발, AI 협업 개발 흐름 정리
- **본 저장소(`LifeSize4D`)의 경계**: 팀 프로젝트에서 생성한 동물 `.splatv` 자산(`penguin_walk.splatv` 등)과 웹 뷰어의 4D 평가 수식을 입력으로 재사용하되, 팀 종료 후 **1인 프로젝트**로 분리해 진행했습니다. visionOS용 Metal 4DGS 렌더러(`SplatCore`), 1:1 접지·축 정합, ARKit 방 메시 가림, 깊이 패스·컬링·`Edge depth`, 방 조명 색감 보정, 추적 보류·바닥 회복, 바닥 두 점 정합(`SpaceModel`), 계측·오프라인 검증 하네스를 새로 구성했으며, **문제 정의·범위 및 스케일 확정·설계 승인·Vision Pro 기기 측정·PR 검수 머지는 본인이 맡고 코드·분석 도구·문서 구현은 멀티 에이전트(`Claude Code` · `Codex` · `Gemini`)에 분담**했습니다(아래 3절).
- **자산·코드 사용 권한**: 팀원 전원으로부터 팀 4DGS 자산 및 웹 뷰어 코드의 공개·재사용·추가 개발 동의를 받았습니다(2026-11-30). 저작권 캐릭터 자산은 제외하고 동물 자산만 사용합니다.

### 2. 참고 코드 및 라이선스
- **[MetalSplatter](https://github.com/scier/MetalSplatter)** (MIT License, Copyright (c) 2026 Sean Cier): 3D→2D 공분산 투영·고유분해 구조, 별도 깊이 출력 아이디어, 동기 렌더 스레드 루프 변형(`VisionSceneRenderer.swift`)을 참고했습니다. 원본 소스를 복제하지 않고 4D 평가·정렬 파이프라인에 맞춰 별도 구현했으며, 관련 파일 상단에 출처 주석을 명시했습니다.
- **Apple 샘플 코드**: *Interacting with virtual content blended with passthrough*(`CompositorServices` 혼합 몰입 구조·프레임 루프 순서) 및 *Gaussian splats on visionOS*(RealityKit `GaussianSplatResource` 정적 버퍼 범위 확인)를 참고했습니다. 타사 참고 코드(`reference/`)는 저장소에 포함하지 않습니다(`.gitignore`).

### 3. 멀티 에이전트 협업 및 검증 통제
- **역할 분담과 통제**: 본인이 문제 정의·비목표 범위 결정, `penguin_walk` `1.0 m` 실제 크기 확정, 렌더링·정합 설계 승인(예: 스플랫 알파 곱셈의 불투명 누적 한계를 확인하고 풀스크린 `×0.3` 레이어 감쇠로 전환 지정), Vision Pro 기기 실측 직접 수행(캡처 107개·프레임 CSV 11개·줄자 측정·가림/추적/정합 시험), 최종 PR 검수·머지를 담당했습니다. 코드 구현·분석 도구·문서 작성은 에이전트별 담당 라벨(`agent:claude`, `agent:codex`, `agent:gemini`)로 분리된 독립 `git worktree`에서 진행합니다.
- **운영 규칙**: 저장소 워크플로와 코딩·검증 기준은 [**CLAUDE.md**](CLAUDE.md)와 [**AGENTS.md**](AGENTS.md)에 고정되어 있습니다(이슈 1개 = 작업 1개, Conventional Commits, PR 템플릿, `tools/verify.sh`, 교차 리뷰 후 사람 검수 Squash merge).
- **변경 · 반증 추적**: 모든 변경은 [GitHub Pull Requests](https://github.com/jongchang/LifeSize4D/pulls)에 `AI 활용 기록`(사람이 정한 것 / AI에게 맡긴 것 / 고치거나 거절한 것) 및 `🔴 / 🟡 / 🟢` 리뷰 결과와 함께 남깁니다. AI가 낸 코드·주장을 실행 로그·SDK 헤더·실측으로 반증해 수정한 사례는 [**docs/ai-log.md**](docs/ai-log.md)와 [**docs/ai-log-before-git.md**](docs/ai-log-before-git.md)(Git 도입 이전 2026-11-17\~18 기록)에 정리되어 있습니다.
