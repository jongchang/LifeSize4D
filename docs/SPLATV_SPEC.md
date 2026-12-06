# 데이터 형식과 참조 구현 (원본 웹 뷰어에서 확인한 것)

확인: Claude(Opus 5.5), 2026-11-17, 원본 코드와 자산을 직접 읽고 파싱함. 원본 위치는 모두 `../final/pro-cv-finalproject-cv-09/` 기준.

## 1. `.splatv` (4DGS, splaTV 계열)
- 파일 구조: `uint32 magic = 0x674b` · `uint32 jsonLen` · `json[jsonLen]` · `texdata`
- json 예(penguin_walk): `[{"type":"splat","size":3866624,"texwidth":4096,"texheight":59,"cameras":[{"id":0,"width":800,"height":800,"position":[0,0,-3],"rotation":[[1,0,0],[0,1,0],[0,0,1]],"fx":800,"fy":800}]}]`
- `texdata`: splat 하나당 **uint32 × 16 = 64바이트**. 인덱스 j의 워드 w = `texdata[16*j + w]`

| 워드 | 내용 |
| --- | --- |
| 0,1,2 | 위치 x,y,z (float32 비트) |
| 3 | 회전 q0,q1 (half2x16) |
| 4 | 회전 q2,q3 (half2x16) — 쿼터니언 (w,x,y,z 순서로 쓰임: 아래 R 행렬 참고) |
| 5 | 스케일 sx,sy (half2x16, 이미 exp 적용된 선형값) |
| 6 | 스케일 sz, 0 (half2x16) |
| 7 | RGBA uint8×4 (r = 하위 바이트) — SH DC에서 변환, 알파 = sigmoid(opacity)·255 |
| 8 | m0,m1 (half) | 
| 9 | m2,m3 |
| 10 | m4,m5 |
| 11 | m6,m7 |
| 12 | m8, 0 |
| 13 | ω0,ω1 (회전 속도) |
| 14 | ω2,ω3 |
| 15 | trbf_center, trbf_scale (half; scale은 exp 적용값) |

- 시간 t ∈ [0,1]에서의 평가 (웹 셰이더 `viewer/web_viewer_final/hybrid.js` 350\~440행과 동일):
  - `dt = t - trbf_center`
  - `topacity = exp(-(dt / trbf_scale)^2)`; `topacity < 0.02`면 그리지 않음
  - `pos(t) = p + (m0,m1,m2)·dt + (m3,m4,m5)·dt² + (m6,m7,m8)·dt³`
  - `q(t) = normalize(q + (ω0,ω1,ω2,ω3)·dt)`
  - 최종 알파 = RGBA.a/255 × topacity
- 공분산·투영: 표준 3DGS EWA. 웹 셰이더의 R 행렬은 `rot = (q0,q1,q2,q3)`를 (w,x,y,z)로 놓고 계산(셰이더 그대로 옮길 것). `Vrk = 4 · Mᵀ M`, `M = S·R` (웹 코드의 계수 4 포함).
- 블렌딩(웹): **앞에서 뒤로** 정렬 + `blendFuncSeparate(ONE_MINUS_DST_ALPHA, ONE, ONE_MINUS_DST_ALPHA, ONE)`, 프래그먼트는 `B = exp(-r²)·a`, 출력 `(B·rgb, B)`, `r² > 4`면 discard. Metal에서는 같은 결과가 나는 순서·블렌드를 골라 DESIGN.md에 적을 것.
- 웹의 시간 진행: `t = sin(now/1000)/2 + 0.5` (왕복). visionOS에서는 재생·일시정지·문지르기·반복/왕복을 따로 설계.
- 좌표계: 위 json 카메라(위치 (0,0,-3), 단위 회전, fx=fy=800)는 OpenCV식(y 아래, z 앞)으로 보임 — **가정**. G1에서 기준 렌더로 위·앞 방향을 확정하고 DESIGN.md에 기록.

### 자산 측정값 (이번에 파싱)
| 파일 (`viewer/asset/`) | splat 수 | 바운딩 박스 크기(x,y,z, 파일 단위) | 비고 |
| --- | --- | --- | --- |
| penguin_walk.splatv | 60,416 | 1.12 × 1.59 × 0.58 | 걷기, 이동량 큼(속도 계수 중앙값 0.42) |
| flamingo.splatv | 37,888 | 0.69 × 1.68 × 0.93 | |
| bear.splatv | 58,368 | 0.94 × 1.15 × 0.58 | |
| cat_rotate.splatv | 57,344 | 1.53 × 1.12 × 0.33 | |
| seal.splatv | 52,224 | 1.84 × 1.14 × 0.74 | |
| (그 밖) bear2, penguin_slide, fluffy_fur, `asset/real/penguin_jump (1).splatv` | 3.8만\~7.5만 추정 | | |
| **쓰지 말 것**: pikachu_v2, nemo, grok | | | 저작권 캐릭터 |
- 모든 오브젝트: trbf_center 0\~0.5, trbf_scale 0.5 고정, 스케일 중앙값 3\~9 mm(파일 단위).
- 파일 단위는 미터가 아님(생성형 파이프라인 SV4D·SC4D·4DGaussians 출력을 정규화한 값). **실제 크기는 자산별 메타데이터로 준다(BRIEF 4.2).**

## 2. `.splat` (정적 3DGS, 배경)
- splat 하나당 32바이트: `float32 pos[3]` · `float32 scale[3]`(선형) · `uint8 rgba[4]` · `uint8 rot[4]` (`(v-128)/128` → 쿼터니언)
- 배경 자산: `viewer/asset/map_normalized2.splat` 3,699,589개 · `icemap.splat` 2,000,000개 · `scene_0.splat` 2,109,568개 → **Vision Pro에서는 줄여야 함**(BRIEF 5.3).
- 원본은 World Labs(Marble) SPZ → `.splat` 변환(`viewer/convert_spz_to_splat.py`). 웹은 시점마다 CPU 워커에서 정렬(`hybrid.js` 61\~98행, 16비트 카운팅 정렬).

## 3. 경로 JSON (`*_path.json`)
- `{"type":"bezier_object_path","settings":{"duration":5,…},"controlPoints":[{"id":3,"position":[x,y,z]},…]}`
- 곡선: Natural Cubic Spline(`viewer/scene-composer/js/path-editor/bezier-math.js`), 진행 방향 회전: `object-animator.js` 377행 `yaw = atan2(dx, dz) - π/2`.
- 좌표는 배경 맵 좌표계 기준. visionOS에서는 '방 바닥 좌표계'로 새로 정의(BRIEF 4.3).

## 4. 웹 Scene Composer에서 옮겨 올 개념 (`viewer/scene-composer/`)
- 레이어: 첫 파일 = 맵(배경), 이후 = 오브젝트. 레이어별 위치·회전(ZYX 오일러)·스케일 (`js/scene-manager.js`).
- 변환을 CPU에서 구워 하나로 합쳐 업로드 (`js/utils/splat-transform.js` 74행 `bakeTransform`). → visionOS에서는 굽지 말고 오브젝트별 모델 행렬을 GPU에 넘길 것.
- 직접 조작(바닥 위 드래그, 높이, Y 회전, 스케일), 기즈모, 경로 편집, World Labs 맵 생성, TRELLIS 이미지→3D. → visionOS에서 무엇을 손 조작으로 바꿀지는 BRIEF 3절.
