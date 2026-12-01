# LifeSize4D

LifeSize4D renders 4D Gaussian Splatting (`.splatv`) assets at 1:1 physical scale in a real room on Apple Vision Pro using Compositor Services, Metal, and ARKit.

**4D Gaussian Splatting(`.splatv`) 자산을 Apple Vision Pro의 실제 방 바닥 위에 1:1 크기로 세워 재생하고, 실물 가구 가림·방 조명·바닥 기준점에 맞춰 배치를 비교·수정·복원하는 visionOS 앱입니다.**

> 현재 상태(2026-12-01 기준): Mac 하네스·단위 테스트(91+45+27개)·visionOS 27.2 시뮬레이터 검증과 이슈 #1~#5·#9~#13·#15·#22(색감 조절·배치 편집/원안↔수정안·최소 앞 거리·촬영 모드 창·프레임 CSV·깊이 단계 컬링·원안 잔상·추적 제한 배치 보류·바닥 표시점 정합/복원·손 관절 기록·방 조명 자동 색)까지 반영되었습니다. M2 기기 실측 프레임 시간·포비에이션 90 Hz·실제 방 메시/손 가림·줄자 복원 오차·방 조명 추정·손 기록은 **기기 확인 예정**입니다.

---

## 왜 HMD인가

팀 프로젝트의 웹 4DGS 뷰어(2D 화면)에서는 확인할 수 없는 네 가지 판단을 실제 공간에서 수행하기 위해 HMD로 옮겼습니다.

1. **1:1 실제 크기와 양안 입체 시차**: 줄자나 실제 의자 옆에 세워 파일 단위가 아닌 물리 높이(`realHeightM`)와 부피감을 양안으로 확인합니다.
2. **걸어 다니며 실물 가림 검수**: 정면(위치 1)에서는 자연스러워 보이던 배치가 옆 통로(위치 2)에서 실제 의자·소파(ARKit 방 메시)에 가려지는 문제를 직접 걸어가 발견합니다.
3. **4D 시간축(`t`) 고정 + 6DoF 시점 비교**: 움직이는 순간(`t`)을 멈춘 채 주변을 돌며 실루엣과 접지를 확인하고, 원안(`Original`)과 수정안(`Revision`)을 같은 시점·같은 `t`에서 전환하거나 원안 반투명 잔상으로 한 화면에 겹쳐 비교합니다.
4. **실제 방 조명(패스스루) 기준 색감 맞춤**: 촬영 시 구워진 스플랫 색이 방 조명과 따로 놀아 형광처럼 보이는 문제를 패스스루 옆에서 노출·색온도·채도와 환경 프로브 기반 자동 보정으로 맞춥니다.

범위는 **1:1 실공간 4D 배치·가림·색감 검수와 물리 표시점 기반 세션 복원**에 집중합니다. 자체 SLAM/VIO 내비게이션이나 범용 3D 편집기를 표방하지 않으며, 바닥 두 표시점 정합을 SLAM으로 부르지 않습니다.

---

## 무엇을 직접 만들었나

### 1. Metal 4DGS 커스텀 렌더러 (`Renderer/Sources/SplatCore`)
- **RealityKit 정적 한계 우회**: Xcode 27.2 SDK 확인 기준 RealityKit `GaussianSplatResource`는 `position · scale · rotation · opacity · sphericalHarmonics` 5개 정적 버퍼만 제공하며 시간·속도 입력이 없어, `CompositorServices` + Metal 파이프라인을 직접 구성했습니다([docs/DESIGN.md](docs/DESIGN.md) 1절).
- **`.splatv` 파싱 및 솔리드 모드 (`SplatvAsset.swift`)**: 64 B/splat 원자료 파싱, 텍스처 정렬용 0 패딩 제거(`penguin_walk` 60,416 → 유효 60,091개), 균일 `trbf`(`center = scale = 0.5`) 자산이 클립 양 끝에서 불투명도 0.37배로 흐려지는 현상을 막는 솔리드 모드 지원.
- **프레임당 1회 GPU 4D 평가 · 동적 정렬 (`SplatShaders.metal`, `SplatSorter.swift`)**: 정점 셰이더 반복 평가를 컴퓨트 커널(`evaluateSplats`)로 분리하고 `float32` 공분산(`Vrk = 4·MᵀM`)을 유지한 채, `pos(t)` 유클리드 거리 기반 16비트(65,536칸) 동기 계수 정렬(뒤→앞)과 양안 단일 패스 정점 증폭(`amplification_id`) EWA 래스터·선형 사전곱 `over` 블렌드를 구현했습니다.
- **깊이 단계 해석적 컬링 (`SplatShaders.metal`, 이슈 #5)**: 깊이 출력 단계에서만 function constant(`kIsDepthCullEnabled`)로 `α < τ` 정점을 버리고 남는 쿼드 반경을 `min(2, √ln(α/τ) + 0.05)`로 줄여 색 경로를 건드리지 않고 깊이 단계 비용을 낮춥니다(기본 끔, Debug `Depth pass culling`).
- **원안 반투명 잔상 레이어 (`SplatRenderer.swift`, 이슈 #9)**: 정렬 결과를 CPU에서 `[보통 | 반투명 레이어]`로 분할해 잔상 스플랫을 먼저 그린 뒤 풀스크린 곱하기 패스(`×0.3`)로 합성하고, 레이어 활성화 시 바닥 데칼은 `under` 블렌드를 적용합니다(잔상은 깊이 미기록, 끄면 바이트 동일).
- **스플랫별 수동 색감 + 방 조명 자동 보정 (`ShaderTypes.swift`, `AmbientLight.swift`, `RoomLight.swift`, 이슈 #1·#15)**: `ObjectUniforms`(96 B 유지) 패딩 12 B에 노출·색온도·채도를 싣고, `Auto (room light)`를 켜면 ARKit 환경 프로브 큐브맵을 GPU 입체각 가중 평균(`averageEnvironmentCube`)해 켠 시점의 방 대비 EV·색온도 변화를 1 s 지수 평활로 수동 값에 합산합니다(기기 확인 예정).

### 2. 실공간 1:1 접지 · 가림 합성 · 배치 방어 · 바닥 표시점 정합 (`App/LifeSize4D`, `Packages/SpaceModel`)
- **축·접지·1:1 스케일 (`Grounding.swift`, `Assets/*.meta.json`)**: 동물 자산 8종의 파일 축을 개별 검증해 사이드카 메타데이터로 분리하고, 61단계 0.5~99.5 백분위 필터로 floater를 제외한 전 시간 최저점 접지를 계산합니다.
- **ARKit 런타임 분기 및 단일 역방향 Z 패스 (`WorldSensing.swift`, `SceneExtras.swift`, `FrameRenderer.swift`)**: 컴파일 분기 대신 런타임 `isSupported`로 월드 추적·바닥 평면·방 메시·환경광을 관리하고(미지원 시 가짜 바닥 폴백), 한 렌더 패스 안에서 `방 메시 깊이(occluderBiasM = 0.03 m) → [선택] 원안 잔상 레이어 → 접촉 그림자·격자·바닥 표시점 → 스플랫 색 → [선택] 스플랫 깊이` 순으로 합성합니다.
- **배치 편집 · 추적 보류 · 최소 앞 거리 (`Placement.swift`, `PlacementHold.swift`, `TrackingHold.swift`, `ControlView.swift`, 이슈 #2·#3·#10·#22)**: 머리 포즈 기준 Distance·X·Z·Yaw 슬라이더(최종 앞 거리 `Distance − Z ≥ 0.5 m` 유지), `Original ↔ Revision` 즉시 전환(`t`·일시정지 유지), `Ghost at original`, 추적 제한(`limited`/`noAnchor`) 시 배치 보류 및 회복 처리, 개발 스위치를 접어 둔 촬영 모드 UI를 구현했습니다.
- **바닥 두 표시점 로컬 좌표계 정합 · 저장 · 복원 (`Packages/SpaceModel`, `FloorRegistration*.swift`, 이슈 #11)**: 바닥 테이프 표시점 A(원점)·B(방향점)를 핀치(`selectionRay`) 또는 머리 광선으로 지정해 로컬 좌표계를 만들고, 배치(원안·수정안 포함)·`t`·색감을 `Documents/layout.lifesize4d.json`에 저장한 뒤 재실행 후 같은 두 점으로 복원합니다. 지정마다 반복 편차와 기준선 차이를 `Documents/registration.csv`에 기록합니다(**물리 기준점 정합이며 SLAM이 아님**, 기기 실측 예정).

### 3. 계측 · 오프라인 검증 · 경로 모듈 (`FrameRecorder`, `HandRecorder`, `SplatHarness`, `tools/`, `Packages/ScenePath`)
- **프레임별 CSV 계측 및 분석 (`FrameTelemetry.swift`, `FrameRecorder.swift`, `tools/analyze_frames.py`, 이슈 #4·#12)**: `LS4D_CSV=1`일 때 drawable별 13열 + `#` 실행 조건 헤더를 `Documents/frames-*.csv`에 비동기 기록하고(조건 변경 시 자동 파일 분리), `tools/analyze_frames.py`로 실행별 p50/p95/p99 요약 표와 히스토그램·A/B/C 비교 PNG를 생성합니다.
- **손 관절 기록 (`HandJointTelemetry.swift`, `HandRecorder.swift`, 이슈 #13, 선택)**: Debug `Hand joint log`에서 조명·반지·소매 조건 태그와 함께 기록 시에만 별도 `ARKitSession`을 열어 양손 관절 27개(119열)를 `Documents/hands-*.csv`에 저장합니다(기기 확인 예정).
- **오프라인·시뮬레이터 검증 수치 (`docs/HANDOFF.md` · `docs/DESIGN.md` 실측)**:
  - 기준 렌더 대조(M3 Pro, `penguin_walk` 60,091개, 800×800): PSNR **62.1 / 67.6 / 68.6 dB** (`t = 0 / 0.25 / 0.5`), 색감 기본값 PSNR `inf`.
  - Mac 하네스(M3 Pro, 1920×1920 × 2뷰, 300프레임): CPU 정렬 평균 **0.30 ms**(최대 0.40 ms), GPU **4.70 ms**(깊이 끔 **2.66 ms**, 깊이 컬링 **3.30 ms** → 깊이 단계 2.04 → 0.64 ms, 색 바이트 동일·깊이 차이 13~42 px / 쓴 픽셀 1.8만~10만 개), 원안 잔상 켬 GPU **6.65~6.70 ms**(잔상 알파 중앙값 **0.300**, 끄면 바이트 동일).
  - 시뮬레이터 27.2: 프레임 CSV 300행(간격 p50/p95 **16.67 ms**, `tools/analyze_frames.py` 확인), 원안↔수정안 전환 **16~71 ms**(`t` 연속 유지), 추적 보류→회복 3주기, 바닥 표시점 재실행 복원 기대값 대비 **0.38 mm 이내**, 손 관절 27개 이름·순서 일치.
  - 단위 테스트(`tools/verify.sh`): `Renderer` **91개** · `Packages/ScenePath` **45개** · `Packages/SpaceModel` **27개** 통과.
  - **Apple Vision Pro(M2) 실기 프레임 시간·포비에이션 90 Hz·실제 가림·줄자 복원 오차·조명·손 기록**: **기기 확인 예정**.
- **경로·상호작용 모듈(`Packages/ScenePath`)**: 현재 앱은 `SpaceModel`을 통해 `intersectFloor`만 사용하며, `FollowWalk`와 손 경로 그리기는 아직 미연결입니다(0단계 루프 경계 비교는 [docs/evidence/issue-14/](docs/evidence/issue-14/) 참고).

---

## 데모 (기기 촬영 예정)

> 아래 실기 미디어는 2026-12-01 Vision Pro 기기 확인·촬영 뒤 교체합니다. 대용량 영상은 저장소 대신 GitHub Release에 첨부합니다.

### 대표 정지 컷
<!-- TODO(2026-12-01): 기기 촬영 후 docs/evidence/device/hero_penguin_1to1.png 경로로 교체 -->
`[기기 촬영 예정] 실제 방 바닥 위 1:1 크기 penguin_walk + 줄자/의자 비교 정지 컷 (방 조명 색감 보정 적용)`

### 3컷 비교 스트립 (가림 발견 → 수정·잔상 비교 → 실공간 합성)
| 1. 원안 (위치 2에서 실물 가림 발견) | 2. 수정안 + 원안 반투명 잔상 비교 | 3. 방 메시 가림 · 손 가림 확인 |
|---|---|---|
| `[기기 촬영 예정]` | `[기기 촬영 예정]` | `[기기 촬영 예정]` |

### 60초 데모 영상
- `[기기 촬영 예정 — GitHub Release 링크 추가 예정]`: 1:1 시차 → 시간 정지(`t`) 6DoF 확인 → 위치 2 가림 발견 → 수정 및 `Original ↔ Revision`·잔상 비교 → 방 메시 와이어프레임·접촉 그림자·손 가림·바닥 표시점 복원.

### 현재 저장소 내 오프라인·시뮬레이터 검증 증거
- 색감 조절(Mac 하네스): [docs/evidence/color-adjust/penguin_t025_color_adjust.png](docs/evidence/color-adjust/penguin_t025_color_adjust.png)
- 배치 편집·원안↔수정안(시뮬레이터): [docs/evidence/issue-2/](docs/evidence/issue-2/) · 촬영 모드 창: [docs/evidence/issue-3/](docs/evidence/issue-3/)
- 프레임 CSV + `analyze_frames.py`: [docs/evidence/issue-4/](docs/evidence/issue-4/) · 깊이 단계 컬링(Mac 하네스): [docs/evidence/issue-5/](docs/evidence/issue-5/)
- 원안 반투명 잔상(하네스·시뮬레이터): [docs/evidence/issue-9/](docs/evidence/issue-9/) · 추적 보류: [docs/evidence/issue-10/](docs/evidence/issue-10/)
- 바닥 표시점 저장·복원: [docs/evidence/issue-11/](docs/evidence/issue-11/) · 손 관절 기록: [docs/evidence/issue-13/](docs/evidence/issue-13/)
- `FollowWalk` 0단계 루프 경계(Mac 하네스): [docs/evidence/issue-14/](docs/evidence/issue-14/) · 방 조명 자동 색: [docs/evidence/issue-15/](docs/evidence/issue-15/)

---

## 구조

전체 데이터 흐름(Mermaid), 단일 렌더 패스 합성 순서, 모듈별 책임, 시스템 제공 vs 직접 구현 경계는 **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**에 정리되어 있습니다.

```text
LifeSize4D/
├── App/LifeSize4D/            # visionOS 앱 (CompositorServices, ARKit, 추적 보류, 표시점 정합, CSV/손 기록, 방 조명, UI)
├── Renderer/
│   ├── Sources/SplatCore/     # 공용 Metal 4DGS 렌더러, 셰이더, 접지, 정렬, 배치, 잔상, 깊이 컬링, 조명, 텔레메트리
│   ├── Sources/SplatHarness/  # macOS CLI 검증·벤치마크·보폭·잔상·깊이 컬링 하네스 (서명 불필요)
│   └── Tests/SplatCoreTests/  # SplatCore 단위 테스트 (91개)
├── Packages/
│   ├── SpaceModel/            # 바닥 두 표시점 로컬 좌표계·지정 상태 기계·편차 CSV·레이아웃 저장 v1 (27개 테스트)
│   └── ScenePath/             # 경로·상호작용·장면 JSON 순수 Swift 패키지 (45개 테스트, intersectFloor만 앱 연결)
├── tools/                     # CPU 기준 렌더러(ref_render.py), PSNR 비교, verify.sh, analyze_frames.py, fixtures/
└── docs/                      # ARCHITECTURE, BRIEF, DESIGN, SPLATV_SPEC, HANDOFF, ai-log, evidence/
```

주요 문서: [ARCHITECTURE.md](docs/ARCHITECTURE.md) · [DESIGN.md](docs/DESIGN.md) · [BRIEF.md](docs/BRIEF.md) · [SPLATV_SPEC.md](docs/SPLATV_SPEC.md) · [HANDOFF.md](docs/HANDOFF.md) · [INTERACTION.md](docs/INTERACTION.md) · [CHANGELOG.md](CHANGELOG.md)

---

## 빌드 및 검증 방법

### 요구 환경
- macOS (Apple Silicon), Xcode 27.2, visionOS 27.2 시뮬레이터 런타임
- 배포 대상: **visionOS 27.0** (기기 실행 시 Apple Vision Pro visionOS 27 필요)

### 1. 단위 테스트 (서명 불필요)
```bash
# Renderer(91개) + Packages/ScenePath(45개) + Packages/SpaceModel(27개)
./tools/verify.sh
```

### 2. macOS 하네스 및 기준 렌더 대조 (서명 불필요)
```bash
# Python CPU 기준 렌더러 vs Metal 하네스 PSNR 검증
zsh tools/g1_check.sh App/LifeSize4D/Assets/penguin_walk.splatv

# 단일 프레임 렌더 / 잔상 / 깊이 컬링 검증 (예시)
cd Renderer
swift run -c release SplatHarness \
  --asset ../App/LifeSize4D/Assets/penguin_walk.splatv \
  --meta ../App/LifeSize4D/Assets/penguin_walk.meta.json \
  --world --extras --solid --color linear --t 0.25 --depth-cull --out ../out/preview
```

### 3. 프레임 CSV 분석 (Python)
```bash
# matplotlib 설치 후 실행 (시뮬레이터 60 Hz는 --nominal-ms 16.67, 기기 90 Hz는 기본 11.11)
python3 tools/analyze_frames.py tools/fixtures/frames-synthetic-*.csv
```

### 4. visionOS 시뮬레이터 빌드 (서명 불필요)
```bash
# 테스트 + 시뮬레이터 빌드 한 번에
./tools/verify.sh --sim

# 또는 xcodebuild 직접 실행
cd App
xcodebuild -project LifeSize4D.xcodeproj -scheme LifeSize4D -configuration Debug \
  -destination 'generic/platform=visionOS Simulator' \
  -derivedDataPath ../build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

### 5. Apple Vision Pro 기기 빌드 (서명은 각자 설정)
저장소에는 개인 인증서·개발자 팀 설정을 포함하지 않으며 기본 Bundle Identifier는 임시값(`com.example.LifeSize4D`)입니다.
1. Xcode에서 `App/LifeSize4D.xcodeproj`를 엽니다.
2. `LifeSize4D` 타깃의 **Signing & Capabilities**에서 본인의 **Development Team**을 선택하고 **Bundle Identifier**를 고유 값으로 변경합니다.
3. 실행 대상을 페어링된 Apple Vision Pro로 선택해 빌드·실행합니다(자세한 기기 확인 절차 0~15번은 [docs/HANDOFF.md](docs/HANDOFF.md) 참고).

---

## 팀 프로젝트 출처 및 본인 담당 범위

- **원본 팀 프로젝트**: **부스트캠프 AI Tech 8기 CV-09 최종 프로젝트 「Dynamic Scene Creator」** (5인 팀, 2025-12~2026-02)
- **팀 프로젝트에서의 본인 담당 범위**: 주제 제안, 파이프라인 모듈 구조·단일 CLI 설계 일부, 웹 4DGS 뷰어 및 Scene Composer 개발, AI 협업 개발 흐름 정리.
- **본 저장소(`LifeSize4D`)의 범위**: 팀 프로젝트에서 생성한 `.splatv` 동물 자산(`penguin_walk.splatv` 등)과 웹 뷰어의 4D 평가 수식을 입력으로 삼아, visionOS용 Metal 4DGS 렌더러(`SplatCore`), 1:1 접지·축 정합, ARKit 방 메시 가림 합성, 바닥 표시점 정합(`SpaceModel`), 배치 비교·잔상·깊이 컬링·방 조명 자동 색·계측·오프라인 검증 하네스를 **개인 프로젝트로 새로 설계·구현**했습니다.
- **사용 권한**: 팀원 전원으로부터 팀 4DGS 자산 및 웹 뷰어 코드의 공개·재사용·추가 개발에 대한 동의를 받았습니다(2026-11-30). 저작권 캐릭터 자산은 사용하지 않고 동물 자산만 사용합니다.

---

## 참고 코드 및 라이선스 출처

- **[MetalSplatter](https://github.com/scier/MetalSplatter)** (MIT License, Copyright (c) 2026 Sean Cier): 3D→2D 공분산 투영·고유분해 구조, 별도 깊이 출력 아이디어, 동기 렌더 스레드 루프 변형(`VisionSceneRenderer.swift`)을 참고했습니다. 4D 평가·정렬을 위해 코드는 직접 작성했으며 관련 파일 상단에 출처 주석을 남겼습니다.
- **Apple 샘플 코드**:
  - *Interacting with virtual content blended with passthrough*: `CompositorServices` 혼합 몰입 앱 구조와 프레임 루프 순서를 참고했습니다.
  - *Gaussian splats on visionOS*: RealityKit `GaussianSplatResource`의 정적 버퍼 범위 확인에 참고했습니다.
  - 타사 참고 코드(`reference/`)는 저장소에 포함하지 않습니다(`.gitignore`).

---

## AI와 함께 만든 방식

- **역할과 통제**: 사람이 문제 정의·범위·설계 승인·기기 검수·PR 머지를 책임지고, 구현과 보조 도구·문서화는 에이전트별 소유 영역을 나누어 독립 `git worktree`에서 병렬로 진행합니다.
- **운영 규칙**: 저장소 워크플로와 코딩·검증 기준은 **[CLAUDE.md](CLAUDE.md)**에 고정되어 있습니다(이슈 1개 = 작업 1개, Conventional Commits, PR 템플릿, `tools/verify.sh`, 사람 검수 후 Squash merge).
- **투명한 변경·검증 추적**:
  - 모든 기능·도구·문서 변경은 [GitHub Pull Requests](https://github.com/jongchang/LifeSize4D/pulls)에서 `AI 활용 기록`(사람이 정한 것 / AI에게 맡긴 것 / 고치거나 거절한 것)과 `🔴 / 🟡 / 🟢` 리뷰 결과와 함께 기록합니다.
  - AI가 낸 코드·주장을 실행 로그·SDK 헤더·실측으로 반증해 수정한 사례는 **[docs/ai-log.md](docs/ai-log.md)**에 모으고 있으며, 버전 관리 도입 이전(2026-11-17~18)의 주요 수정 사례는 별도 문서(`docs/ai-log-before-git.md`)로 정리합니다.
