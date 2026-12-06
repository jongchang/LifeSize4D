# LifeSize4D 아키텍처

- 작성·갱신: Gemini · 2026-12-06 (기준: `main` 커밋 `61b3f26`, 태그 `v1.0.0` = `fbb7b82`; Vision Pro 실기 2026-12-01\~02 및 반납 뒤 R3 #39·#48\~#55·#66 반영)
- 관련 문서: [BRIEF.md](BRIEF.md) · [DESIGN.md](DESIGN.md) · [SPLATV_SPEC.md](SPLATV_SPEC.md) · [HANDOFF.md](HANDOFF.md) · [INTERACTION.md](INTERACTION.md) · [device-2026-12-01/](evidence/device-2026-12-01/README.md) · [ScenePath/README.md](../Packages/ScenePath/README.md)

이 문서는 실제 소스 코드(`App/LifeSize4D/`, `Renderer/Sources/SplatCore/`, `Packages/SpaceModel/`, `Packages/ScenePath/`, `tools/`)를 기준으로 데이터 흐름, 단일 렌더 패스 합성 순서, 모듈별 책임, 시스템 제공 기능과 직접 구현 범위를 정리한다. 2026-12-02 기기 반납 뒤 반영한 R3 변경과 기기에서 직접 보지 못한 동작은 **기기 미확인**으로 표기한다.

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
        CTRL["ControlView · Placement · Color · FloorMarks(복원 대기 안내 #48) · Debug(EdgeDepth) · HandLog"]
        SHARED["SharedRenderState + FloorRegistrationLink (NSLock 공유 상태)"]
    end

    subgraph AR["4. ARKit 공간 인식 (WorldSensing + 별도 Hand 세션)"]
        WT["WorldTrackingProvider (DeviceAnchor → TrackingHold 상태 판정)"]
        PD["PlaneDetectionProvider (최대 면적 바닥 y / 미지원 시 가짜 바닥)"]
        SR["SceneReconstructionProvider (방 메시 → OccluderMesh 복사)"]
        EL["EnvironmentLightEstimationProvider (cube 프로브 → RoomLightTracker GPU 평균)"]
        HT["HandTrackingProvider (기록 시 별도 세션 → HandRecorder, 기기 기록 0행·R6-2 건너뜀)"]
    end

    subgraph Space["5. 바닥 표시점 로컬 좌표계 (Packages/SpaceModel)"]
        MARK["MarkCapture (Pinch selectionRay / Head ray 핀치·버튼 #52 → ScenePath.intersectFloor)"]
        FRAME["FloorFrame (A 원점 · B 방향점 → layout.lifesize4d.json · registration.csv 회전 #39)"]
    end

    subgraph Render["6. SplatCore 프레임 처리 (전용 렌더 스레드)"]
        FLOOR["FloorRecovery (#51: 회복 직후 >10 cm 바닥 튐 1.5 s 보류, ±3 cm 안정 확인 · 기기 미확인)"]
        PLACE["PlacementHold + RenderedPlacement + PlacementAnchor/Pose (앞 거리 ≥ 0.5 m) → M"]
        LIGHT["AmbientLightEstimator (기준 대비 EV·색온도 1 s 평활 + 수동 합산)"]
        EVAL["Metal Compute: evaluateSplats (4D 다항식 · 회전 · Vrk 공분산)"]
        SORT["CPU SplatSorter (pos(t) 거리 16비트 계수 정렬 · 보통/잔상 분할 · 무게중심 산출)"]
    end

    subgraph Pass["7. 단일 Metal 렌더 패스 합성 (역방향 Z + Edge depth 시 패스 내 memoryless stencil8)"]
        S1["1: SceneExtras.encodeOccluders (방 메시 깊이 · bias 0.03 m · stencil bit 0)"]
        S2["2: 원안 잔상 레이어 (선택 #9: 잔상 → ×0.3 → stencil bit 1 표시)"]
        S3["3: SceneExtras.encodeDecals (접촉 그림자 · 격자 · 바닥 표시점)"]
        S4["4: splatColorFragment (양안 정점 증폭 · 색감 보정 · over 블렌드)"]
        S5["5: splatDepthFragment (기본 켬 #49 · B ≥ 0.35 · 컬링 옵션 #5 · stencil bit 0)"]
        S6["6: encodeEdgeDepth — EdgeDepthShaders.metal (기본 켬 #50 · 무깊이 픽셀 무게중심 깊이 · 기기 미확인)"]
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

    WT --> FLOOR
    WT --> PLACE
    WT --> SORT
    WT --> MARK
    WT --> S4
    PD --> FLOOR
    FLOOR --> PLACE
    PLACE --> MARK
    PLACE --> S3
    SR --> S1
    EL --> LIGHT
    HT --> HCSV["Documents/hands-*.csv (119열, 기기 기록 0행·R6-2 건너뜀)"]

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
    SORT --> S6

    S1 --> S2 --> S3 --> S4 --> S5 --> S6 --> LAYER --> OUT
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

- **추적 보류 · 바닥 회복 · 최소 앞 거리(`PlacementHold`, `RenderedPlacement`, `FloorRecovery`, `Placement.swift`)**: 머리 추적이 `tracked`(위치·방향 모두 추적) 또는 `notSupported`(시뮬레이터·대체 경로)일 때만 `PlacementAnchor`를 갱신하며, `limited`/`noAnchor` 중 배치 요청은 보류하고 마지막 유효 배치·잔상·바닥 높이를 유지한다(이슈 #10 · #41). 추적 회복 직후 마지막 바닥 출처가 `planeDetection`이었다면 `FloorRecovery`(이슈 #51, **기기 미확인**)가 1.5 s 안에 `0.10 m`를 넘는 바닥 높이 변화를 보류(`floor: deferring recovery height …` 로그)하고, 후보 높이가 `±0.03 m` 안에서 `1.5 s` 안정될 때만 적용한다. 최종 앞 거리(`Distance − Z`)는 항상 `0.5 m` 이상으로 고정해 발밑·뒤쪽 배치를 막는다(이슈 #22).
- **바닥 표시점 로컬 좌표계(`Packages/SpaceModel`, 이슈 #11 · #39 · #48 · #52)**: 바닥 두 표시점 A(원점)·B(방향점)로 로컬 프레임(`+x` = 수평 `B − A`, `+y` 위, `+z = x × y`)을 구성해 `Documents/layout.lifesize4d.json`에 배치 기준·창 값·원안/수정안·`t`·색감을 저장하고, 재실행 후 같은 두 점을 지정해 복원한다. 이는 **물리 기준점 기반 로컬 좌표계 정합**이며 SLAM이나 VIO가 아니다. Head ray 모드에서도 몰입 공간 핀치로 흰 조준점을 확정할 수 있고(`MarkCapture.pinchAim`, #52, **기기 미확인**), 추적 제한 중 복원하면 보류된 배치 요청을 버리며 창에 대기 안내(`Position will update when tracking recovers.`, #39 · #48, **기기 미확인**)를 표시한다. 등록 CSV 스키마 헤더가 기존 파일과 다르면 기존 파일을 보존하고 `registration-<UTC시각>.csv`로 회전한다(`RegistrationCSVFile`, #39, **기기 미확인**).
- **방 조명 자동 색 보정(`AmbientLight.swift`, `RoomLight.swift`, 이슈 #15)**: `EnvironmentProbeAnchor.environmentTexture`(선형 HDR Display P3 큐브맵)를 GPU 커널(`averageEnvironmentCube`)로 입체각 가중 평균한 뒤 선형 sRGB로 변환해, `Auto (room light)`를 켠 시점의 방 대비 EV([−2, +1])·색온도([−1, 1]) 변화를 1 s 로그 공간 지수 평활로 수동 슬라이더 값에 합산한다.
- **Edge depth(`EdgeDepthShaders.metal`, `SplatRenderer.swift`, 이슈 #50, 기기 미확인)**: 뒤에 방 메시가 없는 곳에서 `depth = 0` 픽셀을 시스템 합성기가 사각 블록으로 버리는 실기 현상에 대응해, 같은 렌더 패스 끝에서 이미 깊이가 기록된 픽셀(`stencil bit 0`)은 보존하고 `color.a > 1/255`인데 깊이가 없는 픽셀만 오브젝트 무게중심의 시점 깊이로 채운다.

---

## 2. 단일 렌더 패스 합성 순서 (역방향 Z)

한 `MTLRenderCommandEncoder` 안에서 역방향 Z(`clearDepth = 0`, 큰 값이 가까움)로 인코딩한다(`FrameRenderer.swift`, `SceneExtras.swift`, `SplatRenderer.swift`). 원안 잔상(`Ghost at original`, 이슈 #9)이 꺼져 있으면(기본값) 단계 2를 건너뛰며, 잔상이 켜지면 CPU에서 정렬 결과를 `[보통 오브젝트 | 반투명 레이어]`로 안정 분할해 잔상 레이어를 먼저 그린 뒤 풀스크린 곱하기 패스로 불투명도 `0.3`을 적용한다.

`Edge depth`(이슈 #50, 기본 켬, **기기 미확인**)가 활성화된 패스(`configureEdgeDepth`)에서는 합성기 깊이 텍스처(`depth32Float`) 형식을 바꾸지 않고 `memoryless .stencil8`(할당 실패 시 `.private` 폴백, `clearStencil = 0`, `storeAction = .dontCare`) 스텐실 첨부를 붙인다. visionOS 시뮬레이터(Metal API 검증이 `depth32Float` + 별도 `stencil8` 조합을 단언으로 중단) 및 비-Apple GPU(`!device.supportsFamily(.apple1)`)에서는 자동 비활성화되어 스텐실 없는 평면 패스로 그린다.

| 순서 | 단계 | 셰이더 | 색 출력 / 블렌드 | 깊이 · 스텐실 (`Edge depth` 활성 시) | 역할 |
|---|---|---|---|---|---|
| 1 | 방 메시 가림막 | `occluderVertex` / `occluderFragment` (`SplatShaders.metal`) | 없음 (`writeMask = []`) | 깊이 `greater` / **쓰기 켬** · 스텐실 `bit 0` (`0b01`) 기록 (`compare: always`, `pass: replace`, `writeMask = 0b01`) | 실제 가구 깊이를 먼저 기록(`occluderBiasM = 0.03 m`로 바닥 메시 노이즈 완화). 6단계 채움 대상에서 제외하도록 표시 |
| 2 | 원안 잔상 레이어(선택, #9) | `splatVertex`+`splatColorFragment` → `fullscreenVertex`/`scaleTargetFragment` → (`Edge depth` 활성 시) `edgeDepthVertex`/`edgeDepthFragment` | 레이어 `over` (`one`, `oneMinusSourceAlpha`) → 화면 전체 `×0.3` (`src = zero`, `dst = blendColor/blendAlpha`) → 표시 패스 색 없음(`writeMask = []`, `[[color(0)]]` 읽기) | 레이어 깊이 `greaterEqual`/끔 · 곱하기 `always`/끔 · 표시 패스 깊이 `always`/끔, `color.a > 1/255` 픽셀에 스텐실 `bit 1` (`0b10`) 기록 (`writeMask = 0b10`) | 원안 위치 반투명 잔상(수정안 표시 중일 때만, 레이어 자체는 깊이 미기록). 디버그 와이어프레임(`encodeOccluderWireframe`, `over`, 깊이 `greaterEqual`/끔)은 이 직후에 그려 ×0.3 스케일을 피함 |
| 3 | 바닥 데칼 | `decalVertex` / `decalFragment` (`SplatShaders.metal`) | 기본 `over` (`one`, `oneMinusSourceAlpha`) / 잔상 켬 시 `under` (`oneMinusDestinationAlpha`, `one`, 역순 그리기) | 깊이 `greaterEqual` / 쓰기 끔 · 스텐실 미기록(스텐실 첨부 일치 파이프라인 사용) | 접촉 그림자, 바닥 격자, 바닥 표시점(A 빨강 · B 초록 · 배치점 청록 · 머리 조준점 흰색) |
| 4 | 보통 스플랫 색 | `splatVertex` / `splatColorFragment` (`SplatShaders.metal`) | 사전곱 `over` (`one`, `oneMinusSourceAlpha`), 선형 색 공간 + 색감 보정(수동+자동) | 깊이 `greaterEqual` / 쓰기 끔 · 스텐실 미기록 | 뒤→앞 정렬 순서대로 4D 가우시안 래스터화(`r² > 4` discard) |
| 5 | 보통 스플랫 깊이(**기본 켬, #49** · 컬링 옵션 #5) | `splatVertex`(`kIsDepthCullEnabled`) / `splatDepthFragment` (`SplatShaders.metal`) | 없음 (`writeMask = []`) | 깊이 `greater` / **쓰기 켬** · 스텐실 `bit 0` (`0b01`) 기록 (`compare: always`, `pass: replace`, `writeMask = 0b01`) | `B = exp(−r²)·α ≥ 0.35` 깊이 기록(잔상 제외; `LS4D_DEPTH_PASS=0`으로 끌 수 있음, 1.0.0 기본값 부팅 확인은 **기기 미확인**). 컬링 켬 시 `α < τ` 정점 버림 + 쿼드 반경 `min(2, √ln(α/τ) + 0.05)` 축소 |
| 6 | **Edge depth 채움 (기본 켬, #50, 기기 미확인)** | `edgeDepthVertex` / `edgeDepthFragment` (`EdgeDepthShaders.metal`) | 없음 (`writeMask = []`) + **프로그래머블 블렌딩**으로 `[[color(0)]]`의 누적 알파 읽기(`color.a ≤ 1/255`면 `discard_fragment()`) | 깊이 `always` / **쓰기 켬** · 스텐실 `equal` (`readMask = 0b11`, `writeMask = 0`), 참조값 `0b00`·`0b10` 최대 2개 풀스크린 삼각형(양안 정점 증폭) | `bit 0`이 꺼진 무깊이·유색 픽셀에만 역방향 Z 무게중심 시점 깊이(`clamp(clip.z/clip.w, FLT_MIN, 1.0)`, `clip.w ≤ 0`이면 `1.0`)를 기록: `0b00`은 최근접 불투명 오브젝트 무게중심, `0b10`은 최근접 잔상 무게중심. 방 메시·5단계 깊이(`bit 0 = 1`)는 그대로 보존 |

- 앱은 `SplatRenderer`에 오브젝트 2개(`[0]` 배치 오브젝트, `[1]` 원안 잔상)를 시작 시 할당하고 잔상 꺼짐 시 `opacity = 0`으로 연산·정렬·그리기를 생략해 전환 끊김을 없앴다.
- `Edge depth`가 켜져 있고 지원되는 장치라도 스텐실 할당 등에 실패한 패스는 채움 없이 평면 패스로 그리며, `edgeDepthUsage`가 건너뛴 패스 수와 사유를 세어 1.5초 로그(`edgeDepth on, skipped N/M passes`)와 Debug 상태 문구로 드러낸다(`FrameRenderer.swift`, `DebugControls.swift`).

---

## 3. 모듈별 책임

### `App/LifeSize4D/` — visionOS 앱(배포 대상 visionOS 27.0)
| 파일 | 책임 (한 줄) |
|---|---|
| `LifeSize4DApp.swift` | 혼합 몰입 `ImmersiveSpace(CompositorLayer)`·제어 창·포비에이션 조건부 `LayerConfiguration`과 `onSpatialEvent` 핀치 전달을 구성한다. |
| `FrameRenderer.swift` | 전용 렌더 스레드에서 타이밍 예측·ARKit 조회·추적 보류·`FloorRecovery`(#51)·복원 적용 알림(#48)·재생·배치/잔상 계산·단일 패스 Metal 인코딩(`configureEdgeDepth`/`encodeEdgeDepth` #50 포함)·1.5초 로그·CSV 기록을 총괄한다. |
| `WorldSensing.swift` | 런타임 `isSupported` 분기로 월드 추적·수평 바닥 평면·방 메시·환경광 프로브를 관리하고 미지원 시 가짜 바닥으로 폴백한다. |
| `RenderSettings.swift` | 품질·가림·깊이 단계(기본 켬 #49)·깊이 컬링·Edge depth(기본 켬 #50)·잔상·색감·자동 조명(`LS4D_*` 포함) 설정과 `NSLock` 기반 `SharedRenderState`를 보관한다. |
| `TrackingHold.swift` | `DeviceAnchor`를 `PlacementTracking` 4상태로 매핑해 배치 보류·회복 로그, 보류 요청 폐기(#39), 창 상태 줄, 시뮬레이터 시험 훅(`LS4D_TRACKING_TEST`)을 처리한다. |
| `PlacementModel.swift` | 배치 상태(`PlacementState`)·환경 변수 시작값·원안/수정안 저장·전환 액션(`LS4D_COMPARE_TEST` 훅 포함)을 연결한다. |
| `FloorRegistrationModel.swift` | `Packages/SpaceModel`과 렌더 스레드·창·Documents(`layout.lifesize4d.json`, `registration.csv` 회전 #39)·Head ray 공간 핀치(#52)·복원 대기 상태(#48)·바닥 표시점 오버레이를 연결한다. |
| `FloorRegistrationControls.swift` | 접힌 `Floor marks` 그룹에서 입력 방식(Pinch / Head ray), 표시점 지정·저장·복원 버튼, 상태 줄, 추적 제한 중 복원 대기 문구(#48)를 제공한다. |
| `RoomLight.swift` | `EnvironmentProbeAnchor` 큐브 텍스처를 별도 커맨드 큐에서 GPU 평균해 `SharedRenderState`의 `AmbientLightEstimator`로 전달한다. |
| `FrameRecorder.swift` | `LS4D_CSV=1`일 때 조건 변경 게이트와 직렬 유틸리티 큐 파일 I/O로 `Documents/frames-*.csv`(13열 + `#` 헤더)를 기록한다. |
| `HandRecorder.swift` | 기록 중에만 별도 `ARKitSession` + `HandTrackingProvider`를 열어 양손 관절 27개 업데이트를 `Documents/hands-*.csv`(119열)에 기록한다(기기 기록 0행, R6-2 건너뜀). |
| `HandRecordingControls.swift` | Debug 안 `Hand joint log`에서 조명·반지·소매 조건 태그 선택, Start/Stop 버튼, 실시간 행 수를 표시한다. |
| `ControlView.swift` | 촬영 모드 기본 창(재열기 버튼·재생/`t`·배치·색감 및 Auto 토글·접힌 `Floor marks`·접힌 `Debug`)을 구성한다. |
| `PlacementControls.swift` | 거리·X·Z·Yaw 슬라이더, 최소 앞 거리 경고, `Place in front of me`, 추적 상태, `Save original/revision`, `Original ↔ Revision`, `Ghost at original`을 제공한다. |
| `DebugControls.swift` | 개발 스위치(몰입 공간·깊이 단계·깊이 컬링·Edge depth 지원/건너뜀 상태·가림·그림자·솔리드·격자·와이어프레임·렌더 품질·조명 기준 재설정·손 관절 기록·상태 줄)를 접힌 `Debug`로 묶는다. |
| `Assets/` | 번들 자산(`penguin_walk.splatv`)과 동물 자산 8종의 축·크기·재생 메타데이터(`*.meta.json`, `penguin_walk` `realHeightM = 1.0 m` 확정)를 보관한다. |

### `Renderer/Sources/SplatCore/` — 공용 Metal 4DGS 코어(Swift Package, `swift test` 110개)
| 파일 | 책임 (한 줄) |
|---|---|
| `SplatvAsset.swift` | `.splatv` 바이너리 파싱, 0 패딩 제거, CPU용 `posPoly` 분리, 균일 `trbf` 감지, `AssetMeta` 디코딩을 담당한다. |
| `Grounding.swift` | 자산별 축 보정(`AxisConvention`), 61단계 0.5\~99.5 백분위 접지·1:1 스케일(`GroundingInfo`), 시간 재생기(`Playback`)를 구현한다. |
| `Placement.swift` | `PlacementAnchor`, 최종 앞 거리 `≥ 0.5 m` 보정 `PlacementPose`, 원안/수정안 및 잔상 포즈(`PlacementComparison`)를 제공한다. |
| `PlacementHold.swift` | 4상태 추적 분류(`PlacementTracking`)와 제한 중 배치 보류·회복·복원 시 보류 요청 폐기 상태 기계(`PlacementHold`)를 순수 로직으로 제공한다. |
| `RenderedPlacement.swift` | 추적 제한 중 마지막으로 그린 오브젝트·잔상 포즈와 공통 바닥 높이를 유지하고 회복 첫 프레임에 갱신한다(#41). |
| `FloorRecovery.swift` | 추적 회복 직후 `0.10 m` 초과 바닥 높이 튐을 `±0.03 m` 안에서 `1.5 s` 안정될 때까지 보류하는 순수 판정기를 제공한다(#51). |
| `PlacementRestore.swift` | 저장된 레이아웃의 원안/수정안·현재 편집값을 `PlacementComparison` 불변식을 유지하며 복원한다. |
| `SplatSorter.swift` | 두 눈 가운데 위치에서 `pos(t)`까지의 유클리드 거리로 16비트(65,536칸) 계수 정렬(뒤→앞)과 오브젝트별 가시 무게중심 계산을 수행한다. |
| `ShaderTypes.swift` | Metal과 배치를 맞춘 `FrameUniforms`(304 B)·`ObjectUniforms`(96 B)·`EdgeDepthUniforms`·`ColorAdjustment` CPU 기준식·깊이 컬링 반경 식·투영 유틸리티를 정의한다. |
| `SplatRenderer.swift` | `SplatShaders.metal`·`EdgeDepthShaders.metal` 런타임 컴파일, 4D 평가 컴퓨트 디스패치, 보통/잔상 CPU 분할, 풀스크린 곱하기, 색·깊이(컬링 포함)·`configureEdgeDepth`/`encodeEdgeDepth`·`edgeDepthUsage` 집계를 담당한다. |
| `SceneExtras.swift` | 방 메시 깊이 가림막(와이어프레임·테스트 상자·`Edge depth` 활성 시 스텐실 `bit 0` 기록 포함)과 바닥 데칼(접촉 그림자·격자·표시점, `over`/`under` 블렌드)을 인코딩한다. |
| `AmbientLight.swift` | 환경 프로브 큐브맵의 입체각 가중 GPU 평균(`EnvironmentCubeAverager`)과 기준 대비 1 s 지수 평활 보정기(`AmbientLightEstimator`)를 구현한다. |
| `FrameTelemetry.swift` | 프레임 CSV 13열 서식, 실행 조건 헤더, 조건 변경 게이트(`FrameCSVGate`), 정확한 분모의 간격 평균(`FrameIntervalStats`)을 제공한다. |
| `HandJointTelemetry.swift` | 손 관절 27개 이름 순서 검증과 119열 CSV 행·헤더 서식(`HandJointCSV`), 조건 태그(`HandRecordingConditions`)를 정의한다. |
| `Shaders/SplatShaders.metal` | 4D 평가 커널, 환경 큐브맵 평균 커널, 양안 EWA 래스터·색감 보정, function constant 깊이 컬링, 풀스크린 곱하기(`scaleTargetFragment`), 오클루더·데칼을 구현한다. |
| `Shaders/EdgeDepthShaders.metal` | 별도 컴파일되는 `Edge depth` 셰이더(#50): 프로그래머블 블렌딩으로 `[[color(0)]]`의 `alpha > 1/255`만 통과시켜 잔상 스텐실 `bit 1` 표시와 무깊이 픽셀 무게중심 시점 깊이 채움을 수행한다. |

### 로컬 패키지 · 하네스 · 분석 도구
| 위치 | 책임 (한 줄) |
|---|---|
| `Packages/SpaceModel/` | 바닥 두 점 로컬 좌표계(`FloorFrame`), 2단계 표시점 입력(`MarkCapture`, Head ray 핀치 판정 `pinchAim` #52), 반복 편차·`registration.csv` 서식(`Registration`)과 헤더 변경 시 새 파일 회전(`RegistrationCSVFile` #39), 저장 파일 v1(`LayoutDocument`)을 구현한다(`swift test` **32개**). |
| `Packages/ScenePath/` | 순수 Swift 경로·상호작용·장면 JSON 패키지(`swift test` **45개**). 앱은 현재 `SpaceModel`을 통해 `intersectFloor`만 사용하며, `FollowWalk`·손 경로 그리기는 앱 미연결이다. |
| `Renderer/Sources/SplatHarness/main.swift` | 앱과 동일 `SplatCore`·셰이더로 macOS에서 서명 없이 PNG/원자료·`_depth.f32`·스테레오·접지·보폭(`--stride`)·잔상(`--ghost-*`)·깊이 컬링(`--depth-cull`)·Edge depth(`--edge-depth`)·벤치마크를 실행한다. |
| `tools/` | CPU 기준 렌더러(`ref_render.py`), PSNR 비교(`compare.py`, `g1_check.sh`), 3패키지+시뮬레이터 검증(`verify.sh`), 프레임 CSV 요약·그래프(`analyze_frames.py`), 두 점 정합 CSV·줄자 오차 검사(#66)·그래프(`analyze_registration.py`), 추적 보류·바닥 높이 3단 시간축 요약·그래프(`plot_tracking_log.py`), Edge depth `alpha > 1/255 → depth > 0` 불변식 검사(`check_depth_coverage.py`), 합성 데이터(`fixtures/`)와 Python 단위 테스트 **21개**(`test_*.py`)를 제공한다. |

---

## 4. 시스템 제공 · 참고 코드 · 직접 구현 구분

| 영역 | 시스템 제공 (Apple / visionOS) | 참고·이식 출처 | 직접 구현 (LifeSize4D) |
|---|---|---|---|
| **혼합 몰입 & 프레임 루프** | `CompositorServices`(`LayerRenderer`, 타이밍 예측, 양안 투영, 포비에이션 rate map, `onSpatialEvent` `selectionRay`, 패스스루 합성·재투영), `.upperLimbVisibility(.automatic)`, `ProcessInfo.thermalState` | Apple 샘플 「Interacting with virtual content blended with passthrough」(앱 뼈대·프레임 루프), `MetalSplatter` MIT(`VisionSceneRenderer.swift` 동기 렌더 스레드 변형) | 포비에이션 꺼짐 시 `-18` 크래시 방어, visionOS 26+ `#available` 분기, 전용 렌더 스레드와 `SharedRenderState`/`FloorRegistrationLink` 동기화, 촬영 모드/Debug 창 분리 |
| **공간·조명·손 인식** | `ARKitSession`, `WorldTrackingProvider`, `PlaneDetectionProvider`, `SceneReconstructionProvider`, `EnvironmentLightEstimationProvider`, `HandTrackingProvider` | — | 런타임 `isSupported` 분기, 가짜 바닥 폴백, 방 메시 독립 `MTLBuffer` 복사, `PlacementHold`·`RenderedPlacement` 추적 제한 배치 보류, `FloorRecovery` 회복 직후 바닥 튐 보류(#51), 환경 큐브맵 GPU 입체각 평균·기준 대비 1 s 평활, 기록 전용 별도 손 추적 세션 |
| **4DGS 평가 & 렌더링** | `Metal` 컴퓨트·렌더 파이프라인, 정점 증폭(`amplification_id`), function constant, 프로그래머블 블렌딩(`[[color(0)]]`), `rgba16Float`/`depth32Float`/`memoryless .stencil8` | 팀 프로젝트 `Dynamic Scene Creator` 웹 뷰어(`hybrid.js` splaTV 포맷·4D 다항식·쿼터니언·EWA 식), `MetalSplatter` MIT(공분산 투영·고유분해 구조 및 별도 깊이 출력 아이디어) | `.splatv` 파서·0 패딩 제거·균일 `trbf` 솔리드 모드, `evaluateSplats` 컴퓨트 패스(`float32` 공분산), `pos(t)` 16비트 계수 정렬·무게중심 산출, 뒤→앞 선형 `over` 블렌드, 스플랫별 `ColorAdjustment`, CPU 분할 반투명 잔상 레이어+풀스크린 곱하기, 깊이 단계 기본 켬(#49)·해석적 컬링(`kIsDepthCullEnabled`), `EdgeDepthShaders.metal` 무깊이 픽셀 채움(#50), `SceneExtrasRenderer` |
| **1:1 정합 · 배치 · 저장** | — | — | 8종 자산 축 사이드카(`*.meta.json`), 61단계 0.5\~99.5 백분위 접지, 머리 기준 X/Z/Yaw 편집(앞 거리 `≥ 0.5 m`)·원안↔수정안 비교, `Packages/SpaceModel`(바닥 두 표시점 로컬 좌표계 정합·Head ray 공간 핀치 #52·저장·복원·복원 대기 안내 #48·편차 CSV 및 헤더 회전 #39), `Packages/ScenePath`(광선 교차 연결 외 경로 기능은 미연결) |
| **오프라인 검증 & 계측** | `swift test`, `xcodebuild`(시뮬레이터), `simctl` | 웹 셰이더 수식(기준값 대조용) | `ref_render.py` vs Metal PSNR(`g1_check.sh`), `SplatHarness`(스테레오·보폭·잔상·깊이 컬링·Edge depth·`_depth.f32`), `FrameRecorder`/`FrameTelemetry` + `analyze_frames.py`, `analyze_registration.py`, `plot_tracking_log.py`, `check_depth_coverage.py`, `HandRecorder` 119열 CSV, `LS4D_*` 시뮬레이터 자동 훅 |

---

## 5. 실행 환경별 동작 분기와 기기 확인 결과 · 미확인 항목

| 항목 | macOS `SplatHarness` / `swift test` | visionOS 시뮬레이터 (27.2 실측) | Apple Vision Pro 기기 (M2, visionOS 27.0.1 실기 2026-12-01\~02) |
|---|---|---|---|
| **렌더 · 최적화** | PSNR 62.1\~68.6 dB, 정렬 0.30 ms, GPU 4.5\~4.7 ms(깊이 끔 2.66 ms, 컬링 3.30 ms, 잔상 켬 6.65\~6.70 ms, M3 Pro 1920²×2); 깊이 컬링 차이 13\~42 px / 1.8만\~10만 px; Edge depth(#50): 끔 39파일 바이트 동일, 켬 10개 출력 모두 `alpha > 1/255` 중 `depth = 0` **0 px** · 기존 깊이 변경 0 px · GPU +0.02\~0.07 ms(잔상 시 +0.17\~0.20 ms); 단위 테스트 **SplatCore 110 + ScenePath 45 + SpaceModel 32 + Python 21개** 통과 | `layered` 레이아웃, 뷰 1개, 포비에이션 끔, 60 Hz(간격 p50/p95 16.67 ms, `LS4D_CSV=1` 300행 확인); 잔상·배치 전환(16\~71 ms), `#49` 기본 깊이 켬(`depthPass on`) 확인; **Edge depth(#50)는 미지원**(시뮬레이터 Metal의 결합 깊이·스텐실 검증 단언으로 자동 비활성, Debug `Not supported here`) | `layered` 양안 2뷰, 포비에이션 켬, **90 Hz 유지**(Release, `penguin_walk` 60,091개, Render quality 0.50, Block 2 CSV 11개: 유효 간격 2,777개 전 구간 p95 **11.11 ms**, 12 ms 초과 0건, 전 행 `nominal`; 300프레임 × 3 GPU p95 깊이 끔 **7.51\~7.60 ms**, 켬 **7.93\~8.90 ms**, 켬+컬링 **7.86\~8.71 ms**). 방 메시 가림·접촉 그림자(약함)·손 앞뒤 가림·`Solid` 클립 끝 억제·원안 잔상 반투명 표시 확인. 배경 방 메시 없는 곳에서 깊이 0 픽셀이 사각 블록으로 빠지는 합성기 한계 발견. 반납 뒤 변경(`#49` 1.0.0 기본 부팅, `#50` Edge depth 실기 효과·스텐실 조합)은 **기기 미확인** |
| **ARKit · 공간 · 조명 · 손** | `--world` 가짜 바닥 + `--extras` 테스트 상자; `AmbientLightTests` 16개 · `FloorRecoveryTests`(`0.669 m × 109프레임` 재현) · `EdgeDepthTests` 8개 통과 | `world = true`, `plane/mesh/hand/light = false` → 가짜 바닥 + `LS4D_TEST_BOX=1`; 추적 보류(`LS4D_TRACKING_TEST=4`), 보류 중 복원·안내(`restore@5`, #39 · #48), 표시점 복원(`LS4D_MARKS`, 기대값과 0.38 mm 이내), CSV 헤더 회전(#39), 관절 27개 순서 일치 확인 | `ARKit support` 전 항목 `true`. `planeDetection` 바닥 접지(`penguin_walk` `realHeightM = 1.0 m` 1:1 확정, 줄자 약 1.1 m). 방 조명 수동 보정(주광색 형광등 `−0.5 EV` · `+0.20` · `×1.00`) 및 `Auto (room light)` 지연 후 2\~3단계 이산 적용(어두운 방 `−2.00 EV` 하한 포화, 저장소 밖 `out/device-2026-12-01/R2_console.txt`) 확인. **카메라 가림 8회 모두 `noAnchor`**(`limited` 0회, 세션 끝 미회복 1건 별도), 8회 모두 X/Z `(1.68, −0.77)` m·yaw `−90.5°` 유지, 첫 회복 바닥 높이 `+0.669 m` × 109프레임(약 1.21 s) 튐 뒤 `+0.001 m` 복귀(나머지 7회 ±3 cm). 두 점 정합(물리 기준점 정합, SLAM 아님, `registration.csv` 12행): 같은 실행 재지정 5회 오브젝트 차 **2.32\~2.92 cm**, 재실행 첫 지정 기준선 차 6회 **−3.53\~+2.78 cm**, 복원 육안 확인(`window check 0.0 mm`, 줄자 실측 건너뜀). `HandRecorder` 기기 기록 **0행**(R6-2 건너뜀). 반납 뒤 변경(`#51` 회복 바닥 보류, `#52` Head ray 핀치, `#41`·`#39`·`#48` 제한 중 조작·복원 안내·CSV 회전)은 **기기 미확인** |

- **반납 뒤 변경(R3)과 기기 미확인 항목**: Vision Pro 반납(2026-12-02) 이후 반영한 `#49`·`#50`·`#51`·`#52`·`#48`·`#39`·`#66`은 모두 단위 테스트·Mac 하네스·시뮬레이터까지만 확인했으며 **기기 미확인**이다. 항목별 변경·확인 방법과 재대여 시 검증 순서는 [HANDOFF.md](HANDOFF.md)의 **'반납 뒤 바꾼 것(R3)'** 및 '**기기 미확인 목록**'에 정리되어 있다.

### 남은 미결·미연결 항목 (2026-12-06, 기기 반납 뒤 기준)
- `Packages/ScenePath`: **앱 미연결**(`SpaceModel`을 통한 `intersectFloor`만 연결). `FollowWalk`(이슈 #14, 0단계 Mac 하네스 루프 경계 비교 [evidence/issue-14/penguin-walk-loop.png](evidence/issue-14/penguin-walk-loop.png))와 손 경로 그리기는 보류(`on-hold`, D82) 상태다.
- `HandRecorder`(이슈 #13): 코드는 앱에 연결되어 있으나 2026-12-02 R6-2 사용자 판단으로 건너뛰어 **기기 기록 0행**이다(손 관절 기록 도구만 있고 제스처 인식은 미구현).
- 시스템이 몰입 공간을 닫은 뒤 창 재열기 동기화(이슈 #23): 기기 재현 절차([HANDOFF.md](HANDOFF.md) 10번)를 실행하지 못해 `needs-device`로 보류 중이다.
- E-2 움직이는 천 자산(이슈 #20 · Draft PR #21)과 R3 교차 리뷰 🟡 후속 후보 6건(이슈 #68): 모두 `on-hold` 상태다.
- 반납 뒤 R3 수정의 실기 검증: 기기 반납으로 미확인이며, 재대여 시 [HANDOFF.md](HANDOFF.md) **'기기 미확인 목록'** 순서로 진행한다.
