# LifeSize4D

LifeSize4D renders 4D Gaussian Splatting (`.splatv`) assets at 1:1 physical scale in a real room on Apple Vision Pro using Compositor Services, Metal, and ARKit.

**4D Gaussian Splatting(`.splatv`) 자산을 Apple Vision Pro의 실제 방 바닥 위에 1:1 크기로 세워 재생하고, 실물 가구 가림과 방 조명에 맞춰 배치를 비교·수정하는 visionOS 앱입니다.**

> 현재 상태(2026-11-30 기준): Mac 하네스·visionOS 27.2 시뮬레이터 검증과 이슈 #1~#3(색감 조절·배치 편집/원안↔수정안·촬영 모드 창)까지 반영되었습니다. 실기 90 Hz 계측·실제 방 메시 가림·손 가림·방 조명 비교 등 기기 전용 항목은 **기기 확인 예정**입니다.

---

## 왜 HMD인가

팀 프로젝트의 웹 4DGS 뷰어(2D 화면)에서는 확인할 수 없는 네 가지 판단을 실제 공간에서 수행하기 위해 HMD로 옮겼습니다.

1. **1:1 실제 크기와 양안 입체 시차**: 줄자나 실제 의자 옆에 세워 파일 단위가 아닌 물리 높이(`realHeightM`)와 부피감을 양안으로 확인합니다.
2. **걸어 다니며 실물 가림 검수**: 정면(위치 1)에서는 자연스러워 보이던 배치가 옆 통로(위치 2)에서 실제 의자·소파(ARKit 방 메시)에 가려지는 문제를 직접 걸어가 발견합니다.
3. **4D 시간축(`t`) 고정 + 6DoF 시점 비교**: 움직이는 순간(`t`)을 멈춘 채 주변을 돌며 실루엣과 접지를 확인하고, 원안(`Original`)과 수정안(`Revision`)을 같은 시점·같은 `t`에서 전환 비교합니다.
4. **실제 방 조명(패스스루) 기준 색감 맞춤**: 촬영 시 구워진 스플랫 색이 방 조명과 따로 놀아 형광처럼 보이는 문제를 패스스루 옆에서 노출·색온도·채도로 맞춥니다.

범위는 **1:1 실공간 4D 배치·가림·색감 검수**에 집중합니다. 자체 SLAM/VIO 내비게이션이나 범용 3D 편집기를 표방하지 않으며, 후속 이슈의 수동 기준점 정합도 SLAM으로 부르지 않습니다.

---

## 무엇을 직접 만들었나

### 1. Metal 4DGS 커스텀 렌더러 (`Renderer/Sources/SplatCore`)
- **RealityKit 정적 한계 우회**: Xcode 27.2 SDK 확인 기준 RealityKit `GaussianSplatResource`는 `position · scale · rotation · opacity · sphericalHarmonics` 5개 정적 버퍼만 제공하며 시간·속도 입력이 없어, `CompositorServices` + Metal 파이프라인을 직접 구성했습니다([docs/DESIGN.md](docs/DESIGN.md) 1절).
- **`.splatv` 파싱 및 솔리드 모드 (`SplatvAsset.swift`)**: 64 B/splat 원자료 파싱, 텍스처 정렬용 0 패딩 제거(`penguin_walk` 60,416 → 유효 60,091개), 균일 `trbf`(`center = scale = 0.5`) 자산이 클립 양 끝에서 불투명도 0.37배로 흐려지는 현상을 막는 솔리드 모드 지원.
- **프레임당 1회 GPU 4D 평가 (`SplatShaders.metal`)**: 정점 셰이더 반복 평가를 컴퓨트 커널(`evaluateSplats`)로 분리하고, `float32` 공분산(`Vrk = 4·MᵀM`)을 유지한 채 양안 단일 패스 정점 증폭(`amplification_id`)으로 EWA 투영 래스터화합니다.
- **동적 위치 기반 CPU 정렬 (`SplatSorter.swift`)**: 웹 뷰어의 정적 위치 정렬 대신 `pos(t)` 유클리드 거리 기반 16비트(65,536칸) 동기 계수 정렬(뒤→앞)과 선형 공간 사전곱 `over` 블렌드를 구현했습니다.
- **스플랫별 색감 보정 (`ShaderTypes.swift`, `SplatShaders.metal`)**: `ObjectUniforms`(96 B 유지)의 패딩 12 B를 노출·색온도·채도에 사용해 알파·깊이·기본값 출력을 유지한 채 방 조명에 맞출 수 있습니다.

### 2. 실공간 1:1 접지 · 가림 합성 · 배치 비교 (`App/LifeSize4D`, `SplatCore`)
- **축·접지·1:1 스케일 (`Grounding.swift`, `Assets/*.meta.json`)**: 동물 자산 8종의 파일 축을 개별 검증해 사이드카 메타데이터로 분리하고, 61단계 0.5~99.5 백분위 필터로 floater를 제외한 전 시간 최저점 접지를 계산합니다.
- **ARKit 런타임 분기 및 4단계 역방향 Z 합성 (`WorldSensing.swift`, `SceneExtras.swift`, `FrameRenderer.swift`)**: 컴파일 분기 대신 런타임 `isSupported`로 월드 추적·바닥 평면·방 메시를 활성화하고(미지원 시 가짜 바닥 폴백), 한 렌더 패스 안에서 `방 메시 깊이(occluderBiasM = 0.03 m) → 접촉 그림자·격자 → 스플랫 색 → 스플랫 깊이(선택, B ≥ 0.35)` 순으로 합성합니다.
- **배치 편집 및 촬영 모드 창 (`Placement.swift`, `ControlView.swift`, `DebugControls.swift`)**: 머리 포즈 기준 Distance·X·Z·Yaw 슬라이더와 `Original ↔ Revision` 전환(재생 `t`·일시정지 유지), 개발 스위치를 접어 둔 촬영 모드 UI를 구현했습니다.

### 3. 오프라인 검증 및 미연결 모듈 (`SplatHarness`, `tools/`, `Packages/ScenePath`)
- **기준 렌더러 대조(`tools/ref_render.py`, `SplatHarness`)**: 앱과 동일한 Swift·Metal 셰이더를 macOS에서 서명 없이 실행해 웹 수식 기준 CPU 렌더러와 검증했습니다.
  - 정확도(M3 Pro, `penguin_walk` 60,091개, 800×800): PSNR **62.1 / 67.6 / 68.6 dB** (`t = 0 / 0.25 / 0.5`), 색감 기본값 PSNR `inf`.
  - macOS 하네스 성능(M3 Pro, 300프레임): CPU 정렬 평균 **0.30 ms**(최대 0.40 ms), 1920×1920 × 2뷰 GPU **4.5 ms**(깊이 단계 끔 **2.6 ms**).
  - 시뮬레이터 27.2(이슈 #2): 원안↔수정안 전환 로그 → 새 배치 첫 프레임 **16~71 ms**(`t` 연속 유지).
  - **Apple Vision Pro(M2) 실기 프레임 시간·포비에이션 90 Hz·실제 가림·손 가림**: **기기 확인 예정**.
- **경로·상호작용 모듈(`Packages/ScenePath`)**: 광선–바닥/원기둥 피킹, 제스처 상태 기계, 구심 Catmull–Rom 스플라인, 파일 속 이동(`penguin_walk` 앞 +259.3 mm·옆 −53.1 mm) 보정 `FollowWalk`, 장면 JSON 입출력을 순수 Swift로 구현해 `swift test` 45개를 통과했습니다(**현재 앱에는 미연결**).

---

## 데모 (기기 촬영 예정)

> 아래 실기 미디어는 2026-12-01 Vision Pro 기기 확인·촬영 뒤 교체합니다. 대용량 영상은 저장소 대신 GitHub Release에 첨부합니다.

### 대표 정지 컷
<!-- TODO(2026-12-01): 기기 촬영 후 docs/evidence/device/hero_penguin_1to1.png 경로로 교체 -->
`[기기 촬영 예정] 실제 방 바닥 위 1:1 크기 penguin_walk + 줄자/의자 비교 정지 컷 (방 조명 색감 보정 적용)`

### 3컷 비교 스트립 (가림 발견 → 수정 → 원안/수정안 대조)
| 1. 원안 (위치 2에서 실물 가림 발견) | 2. 수정안 (X/Z·Yaw 조정 후 가림 해소) | 3. 방 메시 가림 · 손 가림 확인 |
|---|---|---|
| `[기기 촬영 예정]` | `[기기 촬영 예정]` | `[기기 촬영 예정]` |

### 60초 데모 영상
- `[기기 촬영 예정 — GitHub Release 링크 추가 예정]`: 1:1 시차 → 시간 정지(`t`) 6DoF 확인 → 위치 2 가림 발견 → 수정 및 `Original ↔ Revision` 비교 → 방 메시 와이어프레임·접촉 그림자·손 가림.

### 현재 저장소 내 오프라인·시뮬레이터 검증 이미지
- 색감 조절(Mac 하네스): [docs/evidence/color-adjust/penguin_t025_color_adjust.png](docs/evidence/color-adjust/penguin_t025_color_adjust.png)
- 배치 편집 및 원안↔수정안(visionOS 27.2 시뮬레이터): [docs/evidence/issue-2/](docs/evidence/issue-2/)
- 촬영 모드 창 전/후(visionOS 27.2 시뮬레이터): [docs/evidence/issue-3/](docs/evidence/issue-3/)

---

## 구조

전체 데이터 흐름(Mermaid), 단일 렌더 패스 4단계 표, 모듈별 책임, 시스템 제공 vs 직접 구현 경계는 **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**에 정리되어 있습니다.

```text
LifeSize4D/
├── App/LifeSize4D/            # visionOS 앱 (CompositorServices, ARKit WorldSensing, 촬영 모드 UI)
├── Renderer/
│   ├── Sources/SplatCore/     # 공용 Metal 4DGS 렌더러, 셰이더, 접지, 정렬, 배치 계산
│   ├── Sources/SplatHarness/  # macOS CLI 검증·벤치마크·보폭 측정 하네스 (서명 불필요)
│   └── Tests/SplatCoreTests/  # SplatCore 단위 테스트 (25개)
├── Packages/ScenePath/        # 경로·상호작용·장면 JSON 순수 Swift 패키지 (45개 테스트, 앱 미연결)
├── tools/                     # CPU 기준 렌더러(ref_render.py), PSNR 비교, verify.sh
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
# Renderer(25개) + Packages/ScenePath(45개) 단위 테스트
./tools/verify.sh
```

### 2. macOS 하네스 및 기준 렌더 대조 (서명 불필요)
```bash
# Python CPU 기준 렌더러 vs Metal 하네스 PSNR 검증
zsh tools/g1_check.sh App/LifeSize4D/Assets/penguin_walk.splatv

# 단일 프레임 렌더 / 성능 벤치마크 (예시)
cd Renderer
swift run -c release SplatHarness \
  --asset ../App/LifeSize4D/Assets/penguin_walk.splatv \
  --meta ../App/LifeSize4D/Assets/penguin_walk.meta.json \
  --world --extras --solid --color linear --t 0.25 --out ../out/preview
```

### 3. visionOS 시뮬레이터 빌드 (서명 불필요)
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

### 4. Apple Vision Pro 기기 빌드 (서명은 각자 설정)
저장소에는 개인 인증서·개발자 팀 설정을 포함하지 않으며 기본 Bundle Identifier는 임시값(`com.example.LifeSize4D`)입니다.
1. Xcode에서 `App/LifeSize4D.xcodeproj`를 엽니다.
2. `LifeSize4D` 타깃의 **Signing & Capabilities**에서 본인의 **Development Team**을 선택하고 **Bundle Identifier**를 고유 값으로 변경합니다.
3. 실행 대상을 페어링된 Apple Vision Pro로 선택해 빌드·실행합니다(자세한 기기 확인 절차는 [docs/HANDOFF.md](docs/HANDOFF.md) 참고).

---

## 팀 프로젝트 출처 및 본인 담당 범위

- **원본 팀 프로젝트**: **부스트캠프 AI Tech 8기 CV-09 최종 프로젝트 「Dynamic Scene Creator」** (5인 팀, 2025-12~2026-02)
- **팀 프로젝트에서의 본인 담당 범위**: 주제 제안, 파이프라인 모듈 구조·단일 CLI 설계 일부, 웹 4DGS 뷰어 및 Scene Composer 개발, AI 협업 개발 흐름 정리.
- **본 저장소(`LifeSize4D`)의 범위**: 팀 프로젝트에서 생성한 `.splatv` 동물 자산(`penguin_walk.splatv` 등)과 웹 뷰어의 4D 평가 수식을 입력으로 삼아, visionOS용 Metal 4DGS 렌더러(`SplatCore`), 1:1 접지·축 정합, ARKit 방 메시 가림 합성, 배치 비교 UI, macOS 검증 하네스 및 `ScenePath`를 **개인 프로젝트로 새로 설계·구현**했습니다.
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

- **역할과 통제**: 사람이 문제 정의·범위·설계 승인·기기 검수·PR 머지를 책임지고, 구현과 문서화는 에이전트별 소유 영역을 나누어 독립 `git worktree`에서 병렬로 진행합니다.
- **운영 규칙**: 저장소 워크플로와 코딩·검증 기준은 **[CLAUDE.md](CLAUDE.md)**에 고정되어 있습니다(이슈 1개 = 작업 1개, Conventional Commits, PR 템플릿, `tools/verify.sh`, 사람 검수 후 Squash merge).
- **투명한 변경·검증 추적**:
  - 모든 기능·문서 변경은 [GitHub Pull Requests](https://github.com/jongchang/LifeSize4D/pulls)에서 `AI 활용 기록`(사람이 정한 것 / AI에게 맡긴 것 / 고치거나 거절한 것)과 `🔴 / 🟡 / 🟢` 리뷰 결과와 함께 기록합니다.
  - AI가 낸 코드·주장을 실행 로그·SDK 헤더·실측으로 반증해 수정한 사례는 **[docs/ai-log.md](docs/ai-log.md)**에 모으고 있으며, 버전 관리 도입 이전(2026-11-17~18)의 주요 수정 사례는 별도 문서(`docs/ai-log-before-git.md`)로 정리합니다.
