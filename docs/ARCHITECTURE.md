# LifeSize4D 아키텍처

- 작성·갱신: Gemini · 2026-12-01 (기준: `main` 커밋 `22878ec`, 이슈 #1~#5·#9~#13·#15·#22 및 PR #18·#19 반영)
- 관련 문서: [BRIEF.md](BRIEF.md) · [DESIGN.md](DESIGN.md) · [SPLATV_SPEC.md](SPLATV_SPEC.md) · [HANDOFF.md](HANDOFF.md) · [INTERACTION.md](INTERACTION.md) · [ScenePath/README.md](../Packages/ScenePath/README.md)

이 문서는 실제 소스 코드(`App/LifeSize4D/`, `Renderer/Sources/SplatCore/`, `Packages/SpaceModel/`, `Packages/ScenePath/`, `tools/`)를 기준으로 데이터 흐름, 단일 렌더 패스 합성 순서, 모듈별 책임, 시스템 제공 기능과 직접 구현 범위를 정리한다. 기기에서 아직 검증하지 않은 항목은 **기기 확인 예정**으로 표기한다.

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
        CTRL["ControlView · Placement · Color · FloorMarks · Debug · HandLog"]
        SHARED["SharedRenderState + FloorRegistrationLink (NSLock 공유 상태)"]
    end

    subgraph AR["4. ARKit 공간 인식 (WorldSensing + 별도 Hand 세션)"]
        WT["WorldTrackingProvider (DeviceAnchor → TrackingHold 상태 판정)"]
        PD["PlaneDetectionProvider (최대 면적 바닥 y / 미지원 시 가짜 바닥)"]
        SR["SceneReconstructionProvider (방 메시 → OccluderMesh 복사)"]
        EL["EnvironmentLightEstimationProvider (cube 프로브 → RoomLightTracker GPU 평균)"]
        HT["HandTrackingProvider (기록 시 별도 세션 → HandRecorder)"]
    end

    subgraph Space["5. 바닥 표시점 로컬 좌표계 (Packages/SpaceModel)"]
        MARK["MarkCapture (Pinch selectionRay / Head ray → ScenePath.intersectFloor)"]
        FRAME["FloorFrame (A 원점 · B 방향점 → layout.lifesize4d.json · registration.csv)"]
    end

    subgraph Render["6. SplatCore 프레임 처리 (전용 렌더 스레드)"]
        PLACE["PlacementHold + PlacementAnchor + PlacementPose (앞 거리 ≥ 0.5 m) → M"]
        LIGHT["AmbientLightEstimator (기준 대비 EV·색온도 1 s 평활 + 수동 합산)"]
        EVAL["Metal Compute: evaluateSplats (4D 다항식 · 회전 · Vrk 공분산)"]
        SORT["CPU SplatSorter (pos(t) 거리 16비트 계수 정렬 · 보통/잔상 분할)"]
    end

    subgraph Pass["7. 단일 Metal 렌더 패스 합성 (역방향 Z)"]
        S1["1: SceneExtras.encodeOccluders (방 메시 깊이 쓰기 · bias 0.03 m)"]
        S2["2: 원안 잔상 레이어 (선택: 잔상 스플랫 → 풀스크린 ×0.3 곱하기)"]
        S3["3: SceneExtras.encodeDecals (접촉 그림자 · 격자 · 바닥 표시점)"]
        S4["4: splatColorFragment (양안 정점 증폭 · 색감 보정 · over 블렌드)"]
        S5["5: splatDepthFragment (선택 · B ≥ 0.35 깊이 · 해석적 컬링 옵션)"]
    end

    subgraph Comp["8. CompositorServices 출력 · 계측"]
        LAYER["LayerRenderer (rgba16Float + depth32Float + 포비에이션)"]
        OUT["혼합 몰입 패스스루 + 손 합성 (upperLimbVisibility.automatic)"]
        CSV["FrameRecorder (LS4D_CSV=1 → frames-*.csv) → tools/analyze_frames.py"]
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
    SHARED --> LIGHT
    SHARED --> MARK

    WT --> PLACE
    WT --> SORT
    WT --> MARK
    WT --> S4
    PD --> PLACE
    PD --> MARK
    PD --> S3
    SR --> S1
    EL --> LIGHT
    HT --> HCSV["Documents/hands-*.csv (119열)"]

    MARK --> FRAME --> PLACE
    FRAME --> S3

    GROUND --> PLACE
    PLAY --> EVAL
    PLAY --> SORT
    PLACE --> EVAL
    PLACE --> SORT
    LIGHT --> S4
    EVAL --> S2
    EVAL --> S4
    SORT --> S2
    SORT --> S4

    S1 --> S2 --> S3 --> S4 --> S5 --> LAYER --> OUT
    LAYER --> CSV
```

### 좌표계 변환 연쇄

오브젝트 정점을 CPU에서 굽지 않고 매 프레임 모델 행렬을 `ObjectUniforms`로 GPU에 전달한다.

```text
파일 좌표 (.splatv)
  ──[A: AxisConvention.fileToCanonical]──> 정준 좌표 (+y 위, +z 정면, 오른손)
  ──[T(접지) · S(realHeightM / fileHeight)]──> 바닥 접지 미터 좌표 (최저점 y = 0, t=0 중심 원점)
  ──[Placement: FloorPlacement(x, floorY, z, yaw)]──> ARKit 월드 좌표 (미터, +y 위, 오른손)
  ──[viewMatrix = (headTransform · view.transform)⁻¹]──> 양안 뷰 좌표 (오른쪽·위·뒤, 카메라 −z 방향)
  ──[drawable.computeProjection(.rightUpBack)]──> 역방향 Z 클립 공간 (near = 1, 무한원 = 0)
```

- **추적 보류 및 최소 앞 거리(`PlacementHold`, `Placement.swift`)**: 머리 추적이 `tracked`(위치·방향 모두 추적) 또는 `notSupported`(시뮬레이터·대체 경로)일 때만 `PlacementAnchor`를 갱신하며, `limited`/`noAnchor` 중 배치 요청은 보류해 마지막 유효 배치를 유지한다(이슈 #10). 최종 앞 거리(`Distance − Z`)는 항상 `0.5 m` 이상으로 고정해 발밑·뒤쪽 배치를 막는다(이슈 #22).
- **바닥 표시점 로컬 좌표계(`Packages/SpaceModel`, 이슈 #11)**: 바닥 두 표시점 A(원점)·B(방향점)로 로컬 프레임(`+x` = 수평 `B − A`, `+y` 위, `+z = x × y`)을 구성해 `Documents/layout.lifesize4d.json`에 배치 기준·창 값·원안/수정안·`t`·색감을 저장하고, 재실행 후 같은 두 점을 지정해 복원한다. 이는 **물리 기준점 기반 로컬 좌표계 정합**이며 SLAM이 아니다.
- **방 조명 자동 색 보정(`AmbientLight.swift`, `RoomLight.swift`, 이슈 #15)**: `EnvironmentProbeAnchor.environmentTexture`(선형 HDR Display P3 큐브맵)를 GPU 커널(`averageEnvironmentCube`)로 입체각 가중 평균한 뒤 선형 sRGB로 변환해, `Auto (room light)`를 켠 시점의 방 대비 EV([−2, +1])·색온도([−1, 1]) 변화를 1 s 로그 공간 지수 평활로 수동 슬라이더 값에 합산한다.

---

## 2. 단일 렌더 패스 합성 순서 (역방향 Z)

한 `MTLRenderCommandEncoder` 안에서 역방향 Z(`clearDepth = 0`, 큰 값이 가까움)로 인코딩한다(`FrameRenderer.swift`, `SceneExtras.swift`, `SplatRenderer.swift`). 원안 잔상(`Ghost at original`, 이슈 #9)이 꺼져 있으면(기본값) 단계 2를 건너뛰고 4단계로 동작하며, 잔상이 켜지면 CPU에서 정렬 결과를 `[보통 오브젝트 | 반투명 레이어]`로 안정 분할해 잔상 레이어를 먼저 그린 뒤 풀스크린 곱하기 패스로 불투명도 `0.3`을 적용한다.

| 순서 | 단계 | 셰이더 | 색 출력 / 블렌드 | 깊이 테스트 / 쓰기 | 역할 |
|---|---|---|---|---|---|
| 1 | 방 메시 가림막 | `occluderVertex` / `occluderFragment` | 없음 | `greater` / **쓰기 켬** | 실제 가구 깊이를 먼저 기록(`occluderBiasM = 0.03 m`로 바닥 메시 노이즈 완화) |
| 2 | 원안 잔상 레이어(선택, 이슈 #9) | `splatVertex`+`splatColorFragment` → `fullscreenMultiply` | 레이어 `over` → 화면 전체 `×0.3`(blend color/alpha) | `greaterEqual` / 쓰기 끔 | 원안 위치 반투명 잔상(수정안 표시 중일 때만, 깊이 미기록, 와이어프레임은 이 뒤로 이동) |
| 3 | 바닥 데칼 | `decalVertex` / `decalFragment` | 기본 `over` / 잔상 켬 시 `under` | `greaterEqual` / 쓰기 끔 | 접촉 그림자, 바닥 격자, 바닥 표시점(A 빨강·B 초록·배치점 청록·머리 조준점 흰색) |
| 4 | 보통 스플랫 색 | `splatVertex` / `splatColorFragment` | 사전곱 `over`, 선형 색 공간 + 색감 보정(수동+자동) | `greaterEqual` / 쓰기 끔 | 뒤→앞 정렬 순서대로 4D 가우시안 래스터화(`r² > 4` discard) |
| 5 | 보통 스플랫 깊이(선택, 이슈 #5) | `splatVertex`(`kIsDepthCullEnabled`) / `splatDepthFragment` | 없음(`writeMask = []`) | `greater` / **쓰기 켬** | `B = exp(−r²)·α ≥ 0.35` 깊이 기록(잔상 제외). 컬링 켬 시 `α < τ` 정점 버림 + 쿼드 반경 `min(2, √ln(α/τ) + 0.05)` 축소(**기기 확인 예정**) |

- 앱은 `SplatRenderer`에 오브젝트 2개(`[0]` 배치 오브젝트, `[1]` 원안 잔상)를 시작 시 할당하고 잔상 꺼짐 시 `opacity = 0`으로 연산·정렬·그리기를 생략해 전환 끊김을 없앴다.

---

## 3. 모듈별 책임

### `App/LifeSize4D/` — visionOS 앱(배포 대상 visionOS 27.0)
| 파일 | 책임 (한 줄) |
|---|---|
| `LifeSize4DApp.swift` | 혼합 몰입 `ImmersiveSpace(CompositorLayer)`·제어 창·포비에이션 조건부 `LayerConfiguration`과 `onSpatialEvent` 핀치 전달을 구성한다. |
| `FrameRenderer.swift` | 전용 렌더 스레드에서 타이밍 예측·ARKit 조회·추적 보류·재생·배치/잔상 계산·단일 패스 Metal 인코딩·1.5초 로그·CSV 기록을 총괄한다. |
| `WorldSensing.swift` | 런타임 `isSupported` 분기로 월드 추적·수평 바닥 평면·방 메시·환경광 프로브를 관리하고 미지원 시 가짜 바닥으로 폴백한다. |
| `RenderSettings.swift` | 품질·가림·깊이 단계·깊이 컬링·잔상·색감·자동 조명(`LS4D_*` 포함) 설정과 `NSLock` 기반 `SharedRenderState`를 보관한다. |
| `TrackingHold.swift` | `DeviceAnchor`를 `PlacementTracking` 4상태로 매핑해 배치 보류·회복 로그, 창 상태 줄, 시뮬레이터 시험 훅(`LS4D_TRACKING_TEST`)을 처리한다. |
| `PlacementModel.swift` | 배치 상태(`PlacementState`)·환경 변수 시작값·원안/수정안 저장·전환 액션(`LS4D_COMPARE_TEST` 훅 포함)을 연결한다. |
| `FloorRegistrationModel.swift` | `Packages/SpaceModel`과 렌더 스레드·창·Documents(`layout.lifesize4d.json`, `registration.csv`)·바닥 표시점 오버레이를 연결한다. |
| `FloorRegistrationControls.swift` | 접힌 `Floor marks` 그룹에서 입력 방식(Pinch / Head ray), 표시점 지정·저장·복원 버튼과 상태 줄을 제공한다. |
| `RoomLight.swift` | `EnvironmentProbeAnchor` 큐브 텍스처를 별도 커맨드 큐에서 GPU 평균해 `SharedRenderState`의 `AmbientLightEstimator`로 전달한다. |
| `FrameRecorder.swift` | `LS4D_CSV=1`일 때 조건 변경 게이트와 직렬 유틸리티 큐 파일 I/O로 `Documents/frames-*.csv`(13열 + `#` 헤더)를 기록한다. |
| `HandRecorder.swift` | 기록 중에만 별도 `ARKitSession` + `HandTrackingProvider`를 열어 양손 관절 27개 업데이트를 `Documents/hands-*.csv`(119열)에 기록한다. |
| `HandRecordingControls.swift` | Debug 안 `Hand joint log`에서 조명·반지·소매 조건 태그 선택, Start/Stop 버튼, 실시간 행 수를 표시한다. |
| `ControlView.swift` | 촬영 모드 기본 창(재열기 버튼·재생/`t`·배치·색감 및 Auto 토글·접힌 `Floor marks`·접힌 `Debug`)을 구성한다. |
| `PlacementControls.swift` | 거리·X·Z·Yaw 슬라이더, 최소 앞 거리 경고, `Place in front of me`, 추적 상태, `Save original/revision`, `Original ↔ Revision`, `Ghost at original`을 제공한다. |
| `DebugControls.swift` | 개발 스위치(몰입 공간·깊이 단계·깊이 컬링·가림·그림자·솔리드·격자·와이어프레임·렌더 품질·조명 기준 재설정·손 관절 기록·상태 줄)를 접힌 `Debug`로 묶는다. |
| `Assets/` | 번들 자산(`penguin_walk.splatv`)과 동물 자산 8종의 축·크기·재생 메타데이터(`*.meta.json`)를 보관한다. |

### `Renderer/Sources/SplatCore/` — 공용 Metal 4DGS 코어(Swift Package, `swift test` 91개)
| 파일 | 책임 (한 줄) |
|---|---|
| `SplatvAsset.swift` | `.splatv` 바이너리 파싱, 0 패딩 제거, CPU용 `posPoly` 분리, 균일 `trbf` 감지, `AssetMeta` 디코딩을 담당한다. |
| `Grounding.swift` | 자산별 축 보정(`AxisConvention`), 61단계 0.5~99.5 백분위 접지·1:1 스케일(`GroundingInfo`), 시간 재생기(`Playback`)를 구현한다. |
| `Placement.swift` | `PlacementAnchor`, 최종 앞 거리 `≥ 0.5 m` 보정 `PlacementPose`, 원안/수정안 및 잔상 포즈(`PlacementComparison`)를 제공한다. |
| `PlacementHold.swift` | 4상태 추적 분류(`PlacementTracking`)와 제한 중 배치 보류·회복 상태 기계(`PlacementHold`)를 순수 로직으로 제공한다. |
| `PlacementRestore.swift` | 저장된 레이아웃의 원안/수정안·현재 편집값을 `PlacementComparison` 불변식을 유지하며 복원한다. |
| `SplatSorter.swift` | 두 눈 가운데 위치에서 `pos(t)`까지의 유클리드 거리로 16비트(65,536칸) 계수 정렬(뒤→앞)과 가시 중심 계산을 수행한다. |
| `ShaderTypes.swift` | Metal과 배치를 맞춘 `FrameUniforms`(304 B)·`ObjectUniforms`(96 B)·`ColorAdjustment` CPU 기준식·깊이 컬링 반경 식·투영 유틸리티를 정의한다. |
| `SplatRenderer.swift` | `SplatShaders.metal` 런타임 컴파일, 4D 평가 컴퓨트 디스패치, 보통/잔상 CPU 분할, 풀스크린 곱하기, 색·깊이(컬링 포함) 인코딩을 담당한다. |
| `SceneExtras.swift` | 방 메시 깊이 가림막(와이어프레임·테스트 상자 포함)과 바닥 데칼(접촉 그림자·격자·표시점, `over`/`under` 블렌드)을 인코딩한다. |
| `AmbientLight.swift` | 환경 프로브 큐브맵의 입체각 가중 GPU 평균(`EnvironmentCubeAverager`)과 기준 대비 1 s 지수 평활 보정기(`AmbientLightEstimator`)를 구현한다. |
| `FrameTelemetry.swift` | 프레임 CSV 13열 서식, 실행 조건 헤더, 조건 변경 게이트(`FrameCSVGate`), 정확한 분모의 간격 평균(`FrameIntervalStats`)을 제공한다. |
| `HandJointTelemetry.swift` | 손 관절 27개 이름 순서 검증과 119열 CSV 행·헤더 서식(`HandJointCSV`), 조건 태그(`HandRecordingConditions`)를 정의한다. |
| `Shaders/SplatShaders.metal` | 4D 평가 커널, 환경 큐브맵 평균 커널, 양안 EWA 래스터·색감 보정, function constant 깊이 컬링, 풀스크린 곱하기, 오클루더·데칼을 구현한다. |

### 로컬 패키지 · 하네스 · 분석 도구
| 위치 | 책임 (한 줄) |
|---|---|
| `Packages/SpaceModel/` | 바닥 두 점 로컬 좌표계(`FloorFrame`), 2단계 표시점 입력(`MarkCapture`), 반복 편차·`registration.csv` 서식(`Registration`), 저장 파일 v1(`LayoutDocument`)을 구현한다(`swift test` 27개). |
| `Packages/ScenePath/` | 순수 Swift 경로·상호작용·장면 JSON 패키지(`swift test` 45개). 앱은 현재 `SpaceModel`을 통해 `intersectFloor`만 사용하며, `FollowWalk`·손 경로 그리기는 미연결이다. |
| `Renderer/Sources/SplatHarness/main.swift` | 앱과 동일 `SplatCore`·셰이더로 macOS에서 서명 없이 PNG/원자료·`_depth.f32`·스테레오·접지·보폭(`--stride`)·잔상(`--ghost-*`)·깊이 컬링(`--depth-cull`)·벤치마크를 실행한다. |
| `tools/` | CPU 기준 렌더러(`ref_render.py`), PSNR 비교(`compare.py`, `g1_check.sh`), 3패키지+시뮬레이터 검증(`verify.sh`), 프레임 CSV 요약·그래프(`analyze_frames.py` + `fixtures/`)를 제공한다. |

---

## 4. 시스템 제공 · 참고 코드 · 직접 구현 구분

| 영역 | 시스템 제공 (Apple / visionOS) | 참고·이식 출처 | 직접 구현 (LifeSize4D) |
|---|---|---|---|
| **혼합 몰입 & 프레임 루프** | `CompositorServices`(`LayerRenderer`, 타이밍 예측, 양안 투영, 포비에이션 rate map, `onSpatialEvent` `selectionRay`, 패스스루 합성·재투영), `.upperLimbVisibility(.automatic)`, `ProcessInfo.thermalState` | Apple 샘플 「Interacting with virtual content blended with passthrough」(앱 뼈대·프레임 루프), `MetalSplatter` MIT(`VisionSceneRenderer.swift` 동기 렌더 스레드 변형) | 포비에이션 꺼짐 시 `-18` 크래시 방어, visionOS 26+ `#available` 분기, 전용 렌더 스레드와 `SharedRenderState`/`FloorRegistrationLink` 동기화, 촬영 모드/Debug 창 분리 |
| **공간·조명·손 인식** | `ARKitSession`, `WorldTrackingProvider`, `PlaneDetectionProvider`, `SceneReconstructionProvider`, `EnvironmentLightEstimationProvider`, `HandTrackingProvider` | — | 런타임 `isSupported` 분기, 가짜 바닥 폴백, 방 메시 독립 `MTLBuffer` 복사, `PlacementHold` 추적 제한 배치 보류, 환경 큐브맵 GPU 입체각 평균·기준 대비 1 s 평활, 기록 전용 별도 손 추적 세션 |
| **4DGS 평가 & 렌더링** | `Metal` 컴퓨트·렌더 파이프라인, 정점 증폭(`amplification_id`), function constant, `rgba16Float`/`depth32Float` | 팀 프로젝트 `Dynamic Scene Creator` 웹 뷰어(`hybrid.js` splaTV 포맷·4D 다항식·쿼터니언·EWA 식), `MetalSplatter` MIT(공분산 투영·고유분해 구조 및 별도 깊이 출력 아이디어) | `.splatv` 파서·0 패딩 제거·균일 `trbf` 솔리드 모드, `evaluateSplats` 컴퓨트 패스(`float32` 공분산), `pos(t)` 16비트 계수 정렬, 뒤→앞 선형 `over` 블렌드, 스플랫별 `ColorAdjustment`, CPU 분할 반투명 잔상 레이어+풀스크린 곱하기, 깊이 단계 해석적 컬링(`kIsDepthCullEnabled`), `SceneExtrasRenderer` |
| **1:1 정합 · 배치 · 저장** | — | — | 8종 자산 축 사이드카(`*.meta.json`), 61단계 0.5~99.5 백분위 접지, 머리 기준 X/Z/Yaw 편집(앞 거리 `≥ 0.5 m`)·원안↔수정안 비교, `Packages/SpaceModel`(바닥 두 표시점 로컬 좌표계 정합·저장·복원·편차 기록), `Packages/ScenePath`(광선 교차 연결 외 경로 기능은 미연결) |
| **오프라인 검증 & 계측** | `swift test`, `xcodebuild`(시뮬레이터), `simctl` | 웹 셰이더 수식(기준값 대조용) | `ref_render.py` vs Metal PSNR(`g1_check.sh`), `SplatHarness`(스테레오·보폭·잔상·깊이 컬링·`_depth.f32`), `FrameRecorder`/`FrameTelemetry` + `tools/analyze_frames.py`, `HandRecorder` 119열 CSV, `LS4D_*` 시뮬레이터 자동 훅 |

---

## 5. 실행 환경별 동작 분기와 기기 확인 예정 항목

| 항목 | macOS `SplatHarness` / `swift test` | visionOS 시뮬레이터 (27.2 실측) | Apple Vision Pro 기기 (M2) |
|---|---|---|---|
| **렌더 · 최적화** | PSNR 62.1~68.6 dB, 정렬 0.30 ms, GPU 4.5~4.7 ms(깊이 끔 2.66 ms, 컬링 3.30 ms, 잔상 켬 6.65~6.70 ms, M3 Pro 1920²×2); 깊이 컬링 차이 13~42 px / 1.8만~10만 px; 단위 테스트 91+45+27개 통과 | `layered` 레이아웃, 뷰 1개, 포비에이션 끔, 60 Hz(간격 p50/p95 16.67 ms, `LS4D_CSV=1` 300행 확인); 잔상·배치 전환(16~71 ms) 확인 | `layered` 양안 2뷰, 포비에이션 켬, 90 Hz 목표, A/B/C CSV 실측, 잔상 풀스크린 곱하기·깊이 컬링 손 가림(**기기 확인 예정**) |
| **ARKit · 공간 · 조명 · 손** | `--world` 가짜 바닥 + `--extras` 테스트 상자; `AmbientLightTests` 16개 통과 | `world = true`, `plane/mesh/hand/light = false` → 가짜 바닥 + `LS4D_TEST_BOX=1`; 추적 보류(`LS4D_TRACKING_TEST`), 표시점 복원(`LS4D_MARKS`, 기대값과 0.38 mm 이내), 관절 27개 순서 일치 확인 | 실제 바닥 평면·방 메시 가림·손 가림, 카메라 가림 `limited` 재현, 핀치 `selectionRay` 교점·줄자 5회 복원 오차, 방 조명 프로브 추정, 실제 손 관절 CSV(**기기 확인 예정**) |

### 남은 미결·미연결 항목 (2026-12-01 기준)
- `Packages/ScenePath`의 `FollowWalk`(이슈 #14): 0단계 Mac 하네스 루프 경계 비교(`docs/evidence/issue-14/penguin-walk-loop.png`, PR #18)에서 무보정 `loop` 보류 판단을 남겼으며, 앱 연결은 아직 미구현이다.
- 시스템이 몰입 공간을 닫은 뒤 창 재열기 동기화(이슈 #23): 기기 재현 절차(`docs/HANDOFF.md` 10번)를 먼저 확인한 뒤 수정 예정이다.
