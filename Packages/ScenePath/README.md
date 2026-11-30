# ScenePath — 경로·장면 모듈 (G5·G6 기반, 기기 불필요)

작성: Opus 5.5, 2026-11-18. 설계 근거: `docs/INTERACTION.md`(G5·G6), `docs/SPLATV_SPEC.md` 3·4절.

순수 Swift(`simd`, `Foundation`만) 패키지다. ARKit·Metal·SwiftUI를 쓰지 않으므로 맥에서 `swift test`로 전부 검증한다. 앱에는 아직 연결하지 않았다(아래 '앱 연결').

```
cd Packages/ScenePath && swift test        # 45개 통과 (로그: out/scenepath/swift_test.log)
```

## 1. 들어 있는 것

| 파일 | 내용 | INTERACTION.md |
| --- | --- | --- |
| `MathUtil.swift` | 좌표 규약, `yawFacing`, `rotateFloor`, `wrapAngle` | — |
| `Geometry.swift` | 광선–바닥 교점(8° 미만 버림), 세운 원기둥 프록시, `pick` | 0, 1, 6.1 |
| `Manipulation.swift` | 탭/끌기 판정, 바닥 이동(거리 비례 이득), 두 손 요·크기, 시간 문지르기 | 0, 2, 3, 4, 5 |
| `Curves.swift` | 구심 Catmull–Rom, 웹 이동 곡선·재생(정확 이식), 웹 편집기 곡선(정확 이식), 1 cm 호 길이 표 | 6.2 |
| `FloorPath.swift` | 점 모으기 → RDP → 닫힘 판정 → 스플라인 → 급커브 평활, 점 데칼 위치 | 6.2 |
| `FollowWalk.swift` | 파일 속 이동 보정(`InFileMotion`), 경로 따라 걷기 | 6.3 |
| `WebFormat.swift` | 웹 경로 JSON, 웹 장면 `.splatv` 머리말, 웹 회전, 웹 ↔ 방 변환 | — |
| `SceneDocument.swift` | visionOS 장면 JSON v1, 웹 가져오기·내보내기 | — |

## 2. 좌표 규약 (앱과 같음)
- 방 = ARKit 월드, 미터, +y 위, 오른손 좌표계.
- 바닥 점 `FloorPoint = SIMD2<Float>(x, z)` — `.y`는 높이가 아니라 **월드 z**다. JSON에서도 `[x, z]`.
- 요(yaw)는 +y축 회전. 요 θ이면 정준 정면(+z)이 바닥의 `(sin θ, cos θ)`를 본다 → `θ = atan2(f.x, f.z)`. SplatCore의 `SplatMath.rotationY`와 같은 회전이다(열 `(c,0,−s)`, `(0,1,0)`, `(s,0,c)`).
- 오브젝트 배치는 앱과 같은 `(x, z, yaw)`: `model = T(x, floorY, z) · Ry(yaw) · grounded`. `grounded`의 원점은 t = 0의 몸 중심(바닥 높이).

## 3. 측정 — 자산이 파일 안에서 움직이는가 (INTERACTION 6.3 '확인 안 된 것 ①')

예측은 '제자리걸음(< 5 cm)'이었고 **틀렸다**. `SplatHarness --stride`(이번에 추가, `Renderer/Sources/SplatHarness/main.swift`)로 t = 0 → 1 동안 몸 중심(불투명도 ≥ 0.1인 splat의 중심)의 수평 이동을 쟀다. 모두 높이 1.0 m 기준(대부분 `realHeightM`이 아직 null이라 1.0 m 대체) — 높이에 비례한다. 원본: `out/stride/stride_all.txt`.

| 자산 | 앞(mm) | 옆(mm) | 선형에서 벗어남(mm) | 판정 |
| --- | --- | --- | --- | --- |
| penguin_walk | +259.3 | −53.1 | 11.8 | 앞으로 걷는다. 걷는 방향이 정면에서 −11.6° |
| bear | +4.7 | +7.4 | 36.1 | 제자리 |
| bear2 | **−105.2** | −17.7 | 14.1 | **뒤로** 움직인다 → 정면 축(+z) 재확인 필요 |
| cat_rotate | +214.1 | −8.0 | 119.1 | 움직임(회전 동작이라 곡선) |
| flamingo | +187.3 | +30.4 | 44.9 | 앞으로 |
| fluffy_fur | +134.0 | +27.5 | 164.9 | 앞으로, 비선형 |
| penguin_slide | −14.8 | −1.6 | 18.5 | 제자리 |
| seal | +140.3 | +18.1 | 51.4 | 앞으로 |

- 중앙값 기준(splat별 이동의 중앙값)도 같은 결과다(penguin_walk +258.2 mm). 팔다리 흔들림 때문에 중심이 틀린 것이 아니다.
- **결론**: 오브젝트를 경로 위로 그냥 미끄러뜨리면 몸이 배치 위치보다 앞서 나간다. 파일 속 진행을 빼고 그만큼 경로를 나아가게 해야 한다. 진행이 t에 선형이 아니므로(최대 165 mm) 숫자 하나가 아니라 **t별 표(61단계)**로 다룬다.

## 4. 결정 · 이유 · 대안 · 가정

### 4.1 따라 걷기 = 파일 속 진행을 경로 진행으로 바꾼다 (`FollowWalk`)
- **결정**: `InFileMotion`(t별 몸 중심 오프셋, 정준 축, 미터)의 '걷는 방향 성분' `along(t)`만큼 경로 거리 d를 늘린다(`d += along(t₁) − along(t₀)`). 배치 원점은 `path(d) − Ry(yaw)·(along(t)·dir)`로 두어 **몸이 경로 위에** 있게 한다. 옆으로 흔들리는 성분은 그대로 둔다. 요는 '정면'이 아니라 **걷는 방향**이 접선을 향하도록 `yaw = atan2(접선) − atan2(dir)`(penguin_walk는 정면이 경로에서 11.6° 비껴 있게 된다 — 대신 발이 미끄러지지 않는다). 요는 시간 상수 0.15 s 저역 통과.
- 제자리 자산(이동 < 높이의 5%: bear, penguin_slide)은 `.stride(metersPerPass:)` — 보폭은 사람이 정한다(메타 `strideM`, 아직 없음).
- 왕복(pingpong)이면 돌아오는 반 주기에 경로를 **뒤로** 걷는다(발과는 맞음). 루프(loop)면 `didWrap`으로 t 1→0을 감지해 계속 앞으로 간다 — 몸 위치는 이어지고 자세만 주기마다 한 번 튄다(DESIGN 8절). 어느 쪽을 기본으로 할지는 기기에서 보고 정한다.
- 열린 경로 끝에서는 멈추고 `reachedEnd = true` → 앱이 재생을 멈춘다. 닫힌 경로는 계속 돈다.
- **대안**: 고정 속도(m/s) — 발 미끄러짐. 선형 모델 `c0 + t·net` — penguin_walk는 오차 12 mm로 충분하지만 fluffy_fur 165 mm, cat_rotate 119 mm. 전체 오프셋(옆 성분 포함)을 빼기 — 몸이 경로에 딱 붙지만 옆 흔들림이 사라져 뻣뻣함.
- **가정**: 몸 중심(splat 평균)이 '발이 땅을 미는 기준'과 같이 움직인다. 기기에서 접촉 그림자로 발 미끄러짐을 확인(INTERACTION 6.3).

### 4.2 고르기 = '가장 가운데를 겨눈 것' (`pick`)
- **결정**: 광선이 맞은 원기둥 중 `centeredness`(광선과 축 사이 수평 거리 / 반지름)가 가장 작은 것. 0.1 이내로 비슷하면 광선에서 가까운(앞) 것.
- **이유**: INTERACTION 7절의 '가려진 뒤쪽 오브젝트 고르기'를 겨냥만으로 풀 수 있다(앞 오브젝트의 가장자리를 지나 뒤 오브젝트 가운데를 겨누면 뒤 것이 잡힘). 일렬로 선 두 오브젝트는 앞 것.
- **대안**: 가장 가까운 교차(t 최소) — 뒤 오브젝트를 못 고름. 광선과 축 사이 거리만 — 일렬일 때 순서가 우연.

### 4.3 바닥 이동 이득은 시작할 때 고정 (`FloorDrag`)
- 이득 = max(1, 머리→오브젝트 거리 / 머리→손 거리)를 핀치 시작 때 한 번 정한다. 끄는 도중 다시 계산하면 멀어질수록 빨라져(가속) 조절이 어렵다. 0.5~6 m 제한.

### 4.4 손 경로 파이프라인 (`StrokeCollector`, `FloorPathBuilder`)
- INTERACTION 6.2의 값 그대로: 5 cm 간격, 지수 평활(새 표본 가중 0.5 — INTERACTION에 값이 없어 정함), RDP 3 cm, 0.3 m 안이면 닫힘(그린 길이가 0.9 m 넘을 때만), 구심 Catmull–Rom, 1 cm 표, 급커브면 라플라스 평활(최대 3회). 20 cm보다 짧은 획은 버린다.
- 측정: 30 cm 간격 지그재그(높이 25 cm)의 가장 급한 회전 반지름 0.075 m → 평활 1회 뒤 0.437 m(한계 0.3 m).
- 16점 Catmull–Rom 원(반지름 1 m)은 매듭 근처 곡률이 높아 최소 반지름이 약 0.92 m로 나온다(64점이면 1 m ± 3%). 반지름 검사는 이 정도 오차를 가진다.

### 4.5 웹 곡선은 두 개다 — 가져온 웹 경로는 '이동 곡선'을 쓴다
- **확인한 사실**(웹 원본 코드를 node 22로 실행해 기준값을 만들고 Swift 이식과 비교, 오차 2e-6 이하):
  - 웹 경로 편집기가 **그리는** 곡선: `bezier-math.js` `buildNaturalSplinePath`(자연 3차 스플라인, 구간마다 매개변수 1).
  - 오브젝트가 실제로 **움직이는** 곡선: `object-animator.js` `_interpolateCatmullRom` — 균등 Catmull–Rom, 끝점은 복제. 100개 표본을 선형 보간, 요 = `atan2(dx, dz) − π/2`, 되돌아갈 때 +π, 속도는 거리가 아니라 매개변수에 균일.
  - 두 곡선의 차이: 테스트 경로(5점, 길이 약 4.5 단위)에서 최대 **57.6 mm**(단위가 미터라면). PROMPTS.md E2는 '자연 3차'를 옮기라고 했지만 그것은 화면 표시용이다.
- **결정**: 웹에서 가져온 경로는 `FloorPath.Interpolation.webCatmullRom`(이동 곡선)으로 둔다 → 웹에서 오브젝트가 지나던 자리를 그대로 지난다. 손으로 그린 경로는 구심형. 경로마다 `interpolation` 필드로 구분한다. 자연 3차는 `WebEditorCurve`로 옮겨 두기만 했다(웹 편집기와 같은 선을 그려야 할 때).
- 웹 재생의 요 보간은 각도를 감싸지 않고(±π 경계에서 한 바퀴 돎) 선형 보간한다 — `WebAnimatorPlayback`은 비교를 위해 그대로 옮겼고, 앱의 따라 걷기는 쓰지 않는다.

## 5. 웹 ↔ visionOS 변환 규칙

### 웹이 쓰는 형식 (원본 웹 프로젝트, 읽기만 함)
- 경로 파일(`path-editor.js` `savePath`): `{"version":"1.0","type":"bezier_object_path","settings":{"duration","camDistance","camAzimuth","camElevation"},"controlPoints":[{"id","position":[x,y,z]}]}`.
- 장면(`utils/splat-exporter.js` `exportSceneToSplatv`): `.splatv` 머리말 JSON의 `layers[]` — `name, type, count, start_index, end_index, position, rotation`(ZYX 오일러, **도**, `R = Rz·Ry·Rx`)`, scale, path{controlPoints, settings{duration, pathSpeed, walkSpeed}}`. **레이어 변환이 texdata에 구워져 있다**(`p' = R·p·scale + position`). 그래서 우리는 머리말만 읽고(`WebSplatv.readHeader` — 앞 8 + jsonLen 바이트만 읽음) 오브젝트는 우리 자산 파일(`layer.name`)과 사이드카로 다시 세운다.
- 웹 경로의 점은 **오브젝트 중심**이 갈 자리다(`object-animator.js`: offset = 경로점 − 오브젝트 중심 + heightOffset).

### 웹 → 방 (`WebImport`)
1. 기준 오브젝트 레이어 하나(첫 동물 레이어)를 고른다.
2. **위 방향** = 웹 사용자가 세워 둔 그 오브젝트의 위: `R_layer · upFile`(사이드카 `upAxis`). → 오브젝트가 방에서 바로 선다. 웹 지도의 기본 위 `(0, −1, 0)`(`path-editor.js` `mapUp`)과 다를 수 있다.
3. **축척** = `realHeightM / (layer.scale × fileHeight)` 미터/웹 단위. 기준 오브젝트가 실제 크기가 되도록 지도 전체의 축척이 정해진다(다른 오브젝트도 같은 축척 — 각자의 realHeightM과 맞지 않으면 그 차이가 '웹에서의 크기 비율'이다. 크기 잠금이 기본이므로 각 오브젝트는 자기 realHeightM으로 그려지고, 위치만 이 축척을 따른다).
4. **회전** `R = R_tilt · Rx(π)`: Rx(π)가 웹 기본 위(−y)를 +y로, R_tilt가 기울어진 위를 바로잡는다. 둘 다 고유 회전이라 좌우가 뒤집히지 않는다.
5. **원점**: 기준 오브젝트의 웹 위치가 방의 `roomOrigin`(예: 사용자 앞 1.5 m)에 온다. `roomYaw`로 전체를 돌릴 수 있다.
6. 오브젝트 요 = `yawFacing(R · R_layer · forwardFile)`(사이드카 `forward`/`forwardVector`).
7. 경로 점은 바닥에 투영(높이 성분을 버림) → 오브젝트 중심이 지나던 자리 아래 바닥 = 몸이 지나갈 자리. 보간은 `webCatmullRom`.
8. 웹 설정(`duration, pathSpeed, walkSpeed`)과 레이어 변환은 `SceneObject.web`에 그대로 보관(왕복 시 손실 없음). 웹의 '매개변수 균일 속도'는 쓰지 않는다 — 방에서는 4.1의 보폭 규칙으로 걷는다.

### 방 → 웹 (`WebExport.pathFile`)
- 장면 전체(구운 `.splatv`)는 **범위 밖**이다(변환 굽기를 다시 구현해야 함). 오브젝트별 **경로 JSON**만 쓴다 → 웹 Path Editor에서 Load → 레이어에 할당.
- 경로를 **같은 호 길이 간격**(0.25 m, 최대 50점 — 웹은 경로 전체를 100표본으로만 보므로 그 이상은 무의미)으로 다시 뽑는다. 그러면 웹의 '매개변수 균일' 재생이 거리에도 거의 균일해진다.
  - 측정: 4.35 m S자 경로 → 19점, 웹 방식으로 재생한 곡선과 우리 곡선의 최대 차이 **6.1 mm**, 웹 재생 속도의 최대/최소 비 1.15(양 끝 구간 제외 — 웹은 끝점을 복제해 첫·끝 구간이 느림, 전체 1.75).
- 닫힌 경로는 시작점을 끝에 한 번 더 써서 연다(웹에는 닫힌 경로가 없다).
- 높이: `centerHeightM`(오브젝트 중심 높이)만큼 웹 위 방향으로 올려 쓴다 — 웹은 중심을 경로에 놓으므로. 호출하는 쪽이 접지 정보에서 계산해 넘긴다.
- 시간: `metersPerSecond`를 주면 `duration = 길이 / 속도`, `pathSpeed = 1`.
- 변환은 가져올 때의 `SceneDocument.webTransform`을 재사용한다. 웹에서 오지 않은 장면은 기본값(위 −y, 1 단위 = 1 m, 원점 = 방 원점).

## 6. 장면 JSON v1 (`SceneDocument`)
```json
{
  "type": "lifesize4d_scene", "version": 1,
  "space": { "frame": "arkitWorld", "floorY": -0.02 },
  "objects": [{
    "id": "…", "asset": "penguin_walk.splatv", "realHeightM": 1.0,
    "scaleLocked": true, "scaleFactor": 1,
    "placement": { "position": [0.2, -1.5], "yaw": 0.3 },
    "playback": { "mode": "loop", "durationS": 3, "t": 0.25, "paused": true },
    "path": { "interpolation": "centripetalCatmullRom", "closed": false, "follow": true,
              "points": [[0, 0], [1, -1], [0, -2]] },
    "web": null
  }],
  "webTransform": null
}
```
- 모르는 `type`은 거부, 더 높은 `version`은 `unsupportedVersion` 오류.
- **가정**: ARKit 월드 원점은 세션마다 새로 생긴다(기기를 켠 자리 근처). 그래서 `arkitWorld`로 저장한 배치는 다음 세션에서 '그 세션 원점 기준'으로 놓인다 — 같은 방의 같은 자리에 다시 놓으려면 월드 앵커(`frame: "worldAnchor"`, `worldAnchorID`)가 필요하다. 필드만 두었고 구현·API 확인은 안 했다(G6).

## 7. 확인 안 된 것 (가정)
1. 공간 이벤트의 광선·손 위치가 장치 앵커와 같은 월드 좌표다(INTERACTION 0절 ① — 기기에서 바닥 교점에 점을 찍어 확인).
2. 머리→검지 끝 광선이 손가락 마디 광선보다 덜 떨린다(INTERACTION 6.1).
3. 따라 걷기에서 몸 중심 진행 = 발 진행(4.1). bear2의 '뒤로 이동'은 자산 정면 축(+z)이 반대일 가능성 — `out/assets/axes_sheet_*.png`로 다시 볼 것.
4. 지수 평활 가중 0.5, 고르기 동률 허용 0.1, 이득 고정 — 기기에서 손맛을 보고 조정.

## 8. 앱 연결 (다음 할 일, G5·G6)
- `App/LifeSize4D.xcodeproj`에 로컬 패키지 `Packages/ScenePath` 추가(지금은 `Renderer`만 연결됨) — `TODO(opus)`.
- `InFileMotion`을 자산 읽을 때 계산: `SplatHarness --stride`의 계산(61단계 몸 중심)을 SplatCore로 옮겨 `GroundingInfo`와 같이 만든다(약 30 ms 예상, 접지 계산과 같은 반복).
- `FrameRenderer`의 `placement`를 오브젝트별 `SceneObject.placement`로, 따라 걷기 중이면 매 프레임 `FollowWalk.advance/pose` 결과로.
- 입력: `LayerRenderer.onSpatialEvent` → 잠금 보호 큐 → 프레임 시작에 `PinchClassifier`/`FloorDrag`/`TwoHandTransform`/`TimeScrub`(API 이름은 INTERACTION 머리말대로 아직 '가정').
