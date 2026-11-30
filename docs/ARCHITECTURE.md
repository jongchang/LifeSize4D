# LifeSize4D 아키텍처

- 작성: Gemini · 2026-11-30 (기준: `main` 커밋 `e1b4cd6`, 이슈 #1~#3 반영 상태)
- 관련 문서: [BRIEF.md](BRIEF.md) · [DESIGN.md](DESIGN.md) · [SPLATV_SPEC.md](SPLATV_SPEC.md) · [HANDOFF.md](HANDOFF.md) · [INTERACTION.md](INTERACTION.md) · [ScenePath/README.md](../Packages/ScenePath/README.md)

이 문서는 실제 소스 코드(`App/LifeSize4D/`, `Renderer/Sources/SplatCore/`, `Renderer/Sources/SplatHarness/`, `Packages/ScenePath/`)를 기준으로 데이터 흐름, 모듈별 책임, 시스템 제공 기능과 직접 구현 범위를 정리한다. 기기에서 아직 검증하지 않은 항목은 **기기 확인 예정**으로 표기한다.

---

## 1. 전체 데이터 흐름

```mermaid
flowchart LR
    subgraph Input["1. 자산 및 메타데이터"]
        SPLATV[".splatv (64 B/splat raw + JSON 헤더)"]
        META["*.meta.json (축 · realHeightM · loop · durationS)"]
    end

    subgraph CoreLoad["2. SplatCore 로드 · 정준화"]
        ASSET["SplatvAsset (0 패딩 제거 · posPoly SoA · hasUniformTrbf)"]
        GROUND["GroundingInfo (61단계 0.5~99.5 백분위 접지 · 1:1 스케일)"]
        PLAY["Playback (presentationTime 기준 위상 t)"]
    end

    subgraph UI["3. SwiftUI 창 (MainActor)"]
        CTRL["ControlView · PlacementControls · ColorAdjustment · Debug"]
        SHARED["SharedRenderState (NSLock 보호 공유 상태)"]
    end

    subgraph AR["4. ARKit 공간 인식 (WorldSensing)"]
        WT["WorldTrackingProvider (DeviceAnchor 머리 포즈)"]
        PD["PlaneDetectionProvider (최대 면적 바닥 y / 미지원 시 가짜 바닥)"]
        SR["SceneReconstructionProvider (방 메시 → OccluderMesh 복사)"]
    end

    subgraph Render["5. SplatCore 프레임 처리 (전용 렌더 스레드)"]
        PLACE["PlacementAnchor + PlacementPose → 모델 행렬 M"]
        EVAL["Metal Compute: evaluateSplats (4D 다항식 · 회전 · Vrk 공분산)"]
        SORT["CPU SplatSorter (pos(t) 거리 16비트 계수 정렬 · 뒤→앞)"]
    end

    subgraph Pass["6. 단일 Metal 렌더 패스 합성 (역방향 Z)"]
        S1["단계 1: SceneExtras.encodeOccluders (방 메시 깊이 쓰기 · bias 0.03 m)"]
        S2["단계 2: SceneExtras.encodeDecals (접촉 그림자 · 바닥 격자)"]
        S3["단계 3: splatVertex + splatColorFragment (양안 정점 증폭 · 색감 보정 · over 블렌드)"]
        S4["단계 4: splatDepthFragment (선택 스위치 · B ≥ 0.35 깊이 쓰기)"]
    end

    subgraph Comp["7. CompositorServices 출력"]
        LAYER["LayerRenderer (rgba16Float + depth32Float + 포비에이션)"]
        OUT["혼합 몰입 패스스루 + 손 합성 (upperLimbVisibility.automatic)"]
    end

    SPLATV --> ASSET
    META --> GROUND
    META --> PLAY
    ASSET --> GROUND
    ASSET --> EVAL
    ASSET --> SORT

    CTRL --> SHARED
    SHARED --> PLACE
    SHARED --> PLAY
    SHARED --> EVAL
    SHARED --> S3

    WT --> PLACE
    WT --> SORT
    WT --> S3
    PD --> PLACE
    PD --> S2
    SR --> S1

    GROUND --> PLACE
    PLAY --> EVAL
    PLAY --> SORT
    PLACE --> EVAL
    PLACE --> SORT
    EVAL --> S3
    SORT --> S3

    S1 --> S2 --> S3 --> S4 --> LAYER --> OUT
```

### 좌표계 변환 연쇄

오브젝트 정점을 CPU에서 굽지 않고(웹 Scene Composer의 `bakeTransform`과 다름) 매 프레임 모델 행렬을 `ObjectUniforms`로 GPU에 전달한다.

```text
파일 좌표 (.splatv)
  ──[A: AxisConvention.fileToCanonical]──> 정준 좌표 (+y 위, +z 정면, 오른손)
  ──[T(접지) · S(realHeightM / fileHeight)]──> 바닥 접지 미터 좌표 (최저점 y = 0, t=0 중심 원점)
  ──[Placement: FloorPlacement(x, floorY, z, yaw)]──> ARKit 월드 좌표 (미터, +y 위, 오른손)
  ──[viewMatrix = (headTransform · view.transform)⁻¹]──> 양안 뷰 좌표 (오른쪽·위·뒤, 카메라 −z 방향)
  ──[drawable.computeProjection(.rightUpBack)]──> 역방향 Z 클립 공간 (near = 1, 무한원 = 0)
```

- 공분산은 컴퓨트 패스에서 파일 좌표 `float32`로 계산한 뒤(`Vrk = 4 · MᵀM`), 정점 셰이더에서 `modelView` 상위 3×3 행렬과 투영 야코비안으로 양안 각각에 투영한다(`DESIGN.md` 2·6절).
- 배치 기준(`PlacementAnchor`)은 첫 유효 머리 포즈 또는 `Place in front of me` 요청 시 캡처되며, 창의 `Distance`·`X`·`Z`·`Yaw`와 `Original ↔ Revision` 전환은 배치 단계만 변경하고 재생 위상 `t`와 일시정지 상태는 건드리지 않는다.

---

## 2. 단일 렌더 패스 4단계 합성 구조

한 `MTLRenderCommandEncoder` 안에서 역방향 Z(`clearDepth = 0`, 큰 값이 가까움)로 네 단계를 순차 인코딩한다(`FrameRenderer.swift`, `SceneExtras.swift`, `SplatRenderer.swift`). 기기(layered 레이아웃)에서는 정점 증폭(`amplification_id`, `maxVertexAmplificationCount = 2`)으로 양안을 한 패스에 그린다(양안 layered 경로는 macOS 하네스 `--stereo`로 검증, 기기 확인 예정).

| 순서 | 단계 | 셰이더 | 색 출력 / 블렌드 | 깊이 테스트 / 쓰기 | 역할 |
|---|---|---|---|---|---|
| 1 | 방 메시 가림막 | `occluderVertex` / `occluderFragment` | 없음(와이어프레임 디버그 시 사전곱 `over`) | `greater` / **쓰기 켬** | 실제 가구 깊이를 먼저 기록(`occluderBiasM = 0.03 m`로 바닥 메시 노이즈가 발·그림자를 자르는 현상 완화) |
| 2 | 바닥 데칼 | `decalVertex` / `decalFragment` | 사전곱 `over` (`ONE`, `ONE_MINUS_SRC_ALPHA`) | `greaterEqual` / 쓰기 끔 | 가시 스플랫 중심을 추적하는 접촉 그림자 타원 및 디버그 격자(가구 뒤에서는 1단계 깊이에 가려짐) |
| 3 | 스플랫 색 | `splatVertex` / `splatColorFragment` | 사전곱 `over`, 선형 색 공간 변환 + 색감 보정 | `greaterEqual` / 쓰기 끔 | 뒤→앞 정렬 순서대로 4D 가우시안 래스터화(`r² > 4` discard) |
| 4 | 스플랫 깊이(선택) | `splatVertex` / `splatDepthFragment` | 없음(`writeMask = []`) | `greater` / **쓰기 켬** | `B = exp(−r²)·α >= 0.35`인 가장 가까운 면의 깊이를 기록(컴포지터 재투영·손 가림용, 기본 끔, **기기 확인 예정**) |

- `SplatRenderer`는 최대 `maxObjects = 8`개 오브젝트와 3중 프레임 버퍼(`maxFramesInFlight = 3`)를 지원한다. 현재 앱(`FrameRenderer.swift`)은 번들된 `penguin_walk.splatv` 1개를 로드한다.
- 색감 조절(`ColorAdjustment`)은 `ObjectUniforms`(96 B 유지)의 기존 패딩 12 B에 `exposure`·`temperature`·`saturation`을 실어 정점 셰이더에서 `rgb`에만 적용하며, 기본값 `(1, 0, 1)`일 때는 연산을 건너뛰어 알파·깊이·기본 색 출력에 영향을 주지 않는다.

---

## 3. 모듈별 책임

### `App/LifeSize4D/` — visionOS 앱(배포 대상 visionOS 27.0)
| 파일 | 책임 (한 줄) |
|---|---|
| `LifeSize4DApp.swift` | 혼합 몰입 `ImmersiveSpace(CompositorLayer)`와 제어 창을 구성하고 포비에이션 여부에 따라 `LayerConfiguration`을 설정한다. |
| `FrameRenderer.swift` | 전용 렌더 스레드에서 프레임 타이밍 예측·ARKit 조회·재생·배치 계산·4단계 Metal 인코딩·1.5초 주기 상태 로그를 총괄한다. |
| `WorldSensing.swift` | 런타임 `isSupported` 검사로 ARKit 월드 추적·수평 바닥 평면·방 메시를 시작하고, 미지원 환경에서는 가짜 바닥으로 폴백한다. |
| `RenderSettings.swift` | 품질·가림·깊이 단계·색감 설정(`LS4D_*` 환경 변수 포함)과 스레드 간 `NSLock` 공유 상태(`SharedRenderState`)를 보관한다. |
| `PlacementModel.swift` | 배치 상태(`PlacementState`)·환경 변수 시작값·원안/수정안 저장 및 전환 액션(`LS4D_COMPARE_TEST` 시뮬레이터 훅 포함)을 연결한다. |
| `ControlView.swift` | 촬영 모드 기본 창(재생·`t` 스크러버·배치 섹션·색감 슬라이더·몰입 공간 재열기 버튼)을 제공한다. |
| `PlacementControls.swift` | 기준 포즈 대비 거리·X·Z·Yaw 슬라이더와 `Place in front of me`, `Save original/revision`, `Original ↔ Revision` 버튼을 제공한다. |
| `DebugControls.swift` | 개발용 스위치(깊이 단계·가림·그림자·솔리드·격자·와이어프레임·렌더 품질·실시간 로그 줄)를 접힌 `Debug` 그룹으로 묶는다. |
| `Assets/` | 번들 자산(`penguin_walk.splatv`)과 동물 자산 8종의 축·크기·재생 메타데이터(`*.meta.json`)를 보관한다. |

### `Renderer/Sources/SplatCore/` — 공용 Metal 4DGS 코어(Swift Package)
| 파일 | 책임 (한 줄) |
|---|---|
| `SplatvAsset.swift` | `.splatv` 바이너리 헤더·64 B 스플랫 데이터를 파싱하고 0 패딩 제거·CPU용 `posPoly` 분리·균일 `trbf` 감지와 `AssetMeta` 디코딩을 맡는다. |
| `Grounding.swift` | 자산별 축 보정(`AxisConvention`), 61단계 0.5~99.5 백분위 기반 접지·1:1 스케일 계산(`GroundingInfo`), 시간 재생기(`Playback`)를 구현한다. |
| `Placement.swift` | 머리 포즈 기준 수평 프레임(`PlacementAnchor`), 창 편집값 해석(`PlacementPose`), 원안/수정안 상태 기계(`PlacementComparison`)를 순수 수학으로 제공한다. |
| `SplatSorter.swift` | 두 눈 가운데 위치에서 `pos(t)`까지의 유클리드 거리로 모든 오브젝트 스플랫을 16비트(65,536칸) 계수 정렬(뒤→앞)하고 가시 중심을 구한다. |
| `ShaderTypes.swift` | Metal과 메모리 배치를 맞춘 `FrameUniforms`(304 B)·`ObjectUniforms`(96 B)·`ColorAdjustment` CPU 기준식·투영/카메라 수학 유틸리티를 정의한다. |
| `SplatRenderer.swift` | `SplatShaders.metal` 런타임 소스 컴파일, 4D 평가 컴퓨트 디스패치, 3중 버퍼 관리, 색/깊이 렌더 파이프라인 인코딩을 담당한다. |
| `SceneExtras.swift` | 방 메시 깊이 가림막(와이어프레임 디버그·테스트 상자 생성 포함)과 바닥 데칼(접촉 그림자·격자)을 같은 렌더 패스에 인코딩한다. |
| `Shaders/SplatShaders.metal` | 앱과 macOS 하네스가 공유하는 단일 Metal 셰이더로 4D 평가 커널, 양안 EWA 래스터·색감 보정, 깊이 출력, 오클루더·데칼을 구현한다. |

### 검증·하네스·미연결 모듈
| 위치 | 책임 (한 줄) |
|---|---|
| `Renderer/Sources/SplatHarness/main.swift` | 앱과 동일한 `SplatCore`·Metal 셰이더로 서명 없이 macOS에서 PNG/원자료 렌더, 스테레오 검증, 접지·보폭(`--stride`)·성능(`--bench`)을 측정한다. |
| `Renderer/Tests/SplatCoreTests/` | 합성 `.splatv` 파싱, 정렬, 접지, 축, 유니폼 크기, 색감 GPU 렌더, 배치 계산 단위 테스트(`swift test` 25개 통과)를 실행한다. |
| `Packages/ScenePath/` | 순수 Swift 경로·상호작용·장면 JSON 모듈(광선–바닥/원기둥 피킹, 제스처 상태 기계, 구심 Catmull–Rom, `FollowWalk`, 웹 형식 입출력, `swift test` 45개 통과 — **현재 앱 미연결**). |
| `tools/` | 웹 셰이더 기준 CPU 렌더러(`ref_render.py`), PSNR 비교(`compare.py`, `g1_check.sh`), PR 전 자동 검증(`verify.sh`)을 제공한다. |

---

## 4. 시스템 제공 · 참고 코드 · 직접 구현 구분

| 영역 | 시스템 제공 (Apple / visionOS) | 참고·이식 출처 | 직접 구현 (LifeSize4D) |
|---|---|---|---|
| **혼합 몰입 & 프레임 루프** | `CompositorServices`(`LayerRenderer`, 프레임 타이밍 예측, `computeProjection`, 포비에이션 `rasterizationRateMaps`, 패스스루 합성·재투영), `.upperLimbVisibility(.automatic)` | Apple 샘플 「Interacting with virtual content blended with passthrough」(앱 뼈대·프레임 루프 순서), `MetalSplatter` MIT(`VisionSceneRenderer.swift` 동기 렌더 스레드 변형) | 포비에이션 꺼짐 시 `renderQuality` 설정을 막는 `-18` 크래시 방어, visionOS 26+ `#available` 분기, 전용 렌더 스레드와 `SharedRenderState` 동기화, 촬영 모드/Debug 창 분리 |
| **공간 인식** | `ARKitSession`, `WorldTrackingProvider`, `PlaneDetectionProvider`, `SceneReconstructionProvider` | — | 런타임 `isSupported` 분기(컴파일 분기 미사용), 최대 면적 바닥 선택 및 `fakeOrigin`/`fakeBelowHead` 가짜 바닥 폴백, 방 메시를 독립 `MTLBuffer`로 복사해 스레드 수명 분리 |
| **4DGS 평가 & 렌더링** | `Metal` 컴퓨트·렌더 파이프라인, 정점 증폭(`amplification_id`), `rgba16Float`/`depth32Float` | 팀 프로젝트 `Dynamic Scene Creator` 웹 뷰어(`hybrid.js` splaTV 포맷·4D 다항식·쿼터니언·EWA 식), `MetalSplatter` MIT(공분산 투영·고유분해 구조 및 별도 깊이 출력 아이디어) | `.splatv` 파서·패딩 제거·균일 `trbf` 솔리드 모드, `evaluateSplats` 컴퓨트 패스 분리(정점 반복 평가 제거, `float32` 공분산 유지), `pos(t)` 기준 CPU 16비트 계수 정렬, 뒤→앞 선형 `over` 블렌드, 스플랫별 `ColorAdjustment`, `SceneExtrasRenderer`(바이어스 오클루더·접촉 그림자·격자) |
| **1:1 정합 & 배치** | — | — | 8종 자산 축 검증 및 사이드카(`*.meta.json`), 61단계 0.5~99.5 백분위 floater 제거·전 시간 접지(`GroundingInfo`), 머리 포즈 기준 X/Z/Yaw 편집과 `Original ↔ Revision` 즉시 비교(`Placement.swift`), `Packages/ScenePath` 전체(앱 미연결) |
| **오프라인 검증** | `swift test`, `xcodebuild`(시뮬레이터), `simctl` | 웹 셰이더 수식(기준값 대조용) | Python CPU 기준 렌더러(`ref_render.py`) vs Metal PSNR 검증(`g1_check.sh`, 62.1~68.6 dB), `SplatHarness`(스테레오·접지·보폭·벤치마크), `LS4D_*` 시뮬레이터 자동 테스트 훅 |

---

## 5. 실행 환경별 동작 분기와 기기 확인 예정 항목

| 항목 | macOS `SplatHarness` | visionOS 시뮬레이터 (27.2 실측) | Apple Vision Pro 기기 (M2) |
|---|---|---|---|
| **렌더 경로** | `SplatCore` + 동일 Metal 셰이더, 모노/2층 스테레오(`--stereo`) | `layered` 레이아웃, 뷰 1개, 포비에이션 끔, 60 Hz | `layered` 레이아웃, 뷰 2개, 포비에이션 켬, 90 Hz 목표 (**기기 확인 예정**) |
| **ARKit 바닥·방 메시** | `--world` 가짜 바닥 + `--extras` 테스트 상자 | `world = true`, `plane/mesh/hand = false` → `fakeBelowHead` + `LS4D_TEST_BOX=1` | 실제 바닥 평면(`planeDetection`) 및 방 메시(`SceneReconstruction`) (**기기 확인 예정**) |
| **성능·품질 검증** | PSNR 62.1~68.6 dB, 정렬 0.30 ms, GPU 4.5 ms(깊이 끔 2.6 ms, M3 Pro 1920²×2) | 프레임 루프·UI·배치 전환(16~71 ms) 확인, 시뮬레이터 GPU 수치는 참고 불가 | M2 실기 프레임 간격·GPU 시간·손 가림·재투영·조명 맞춤 (**기기 확인 예정**) |

### 진행 중 / 향후 확장 이슈와의 경계 (2026-11-30 기준)
현재 `main`에는 이슈 #1(색감 조절), #2(배치 편집·원안/수정안), #3(촬영 모드 창)까지 반영되어 있다. 프레임별 CSV 계측(이슈 #4), 깊이 단계 해석적 컬링(이슈 #5), 원안 반투명 잔상(이슈 #9), 추적 제한 시 배치 보류(이슈 #10), 바닥 두 표시점 기반 로컬 좌표계 정합·저장·다시 열기(이슈 #11 — 수동 기준점 정합이며 SLAM이 아님), `FollowWalk` 앱 연결(이슈 #14) 등은 별도 이슈로 관리되며 본 문서의 현재 구현 표에는 포함하지 않았다.
