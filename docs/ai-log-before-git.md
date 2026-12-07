# AI 활용 기록 — 버전 관리 이전 (2026-11-17\~18)

- 작성·갱신: Gemini · 2026-12-01 (기준: `main` 커밋 `22878ec`)
- 원문 출처: [HANDOFF.md](HANDOFF.md) · [DESIGN.md](DESIGN.md) · [INTERACTION.md](INTERACTION.md) · [SPLATV_SPEC.md](SPLATV_SPEC.md) · [Packages/ScenePath/README.md](../Packages/ScenePath/README.md) · [ai-log.md](ai-log.md)

이 문서는 GitHub 버전 관리(`v0.1.0`, 2026-11-30) 도입 이전인 **2026-11-17\~18** 개발 기간에, AI가 만든 코드·설계 가정·예측이 실제 실행, SDK 헤더 확인, 기준 렌더 대조, 측정, 사용자 기기 테스트로 틀림이 드러나 수정하거나 방향을 바꾼 사례를 모은 기록이다.

- 형식은 버전 관리 이후 기록인 [docs/ai-log.md](ai-log.md)와 동일하게 **날짜 · 무엇을 · 왜 · 어떻게 확인했나**를 따른다.
- `out/` 경로는 `.gitignore`로 제외된 로컬 산출물 경로이며, 재현 명령은 각 원문 문서에 적혀 있다.
- 기기에서 아직 검증하지 않은 경로는 **기기 확인 예정**으로 적는다.

---

## 사례 표 (2026-11-17\~18)

| 날짜 | 무엇을 | 왜 (틀린 가정·문제) | 어떻게 확인했나 (근거) |
|---|---|---|---|
| 2026-11-17 | RealityKit `GaussianSplatComponent` 대신 `CompositorServices` + Metal 직접 렌더 경로 채택 | 초기 검토안은 RealityKit으로 그림자·가림을 얻는 경로였으나, 공개 API가 정적 버퍼 5개(`position · scale · rotation · opacity · sphericalHarmonics`)뿐이라 시간·속도·`trbf` 4D 입력이 없고 시뮬레이터도 미지원<br>**〔2026-12-08 정정〕** 이 행의 근거 '정적 버퍼'는 틀렸다. SDK 설명 주석은 `LowLevelBuffer` 내용을 갱신해 스플랫을 움직일 수 있다고 적는다. RealityKit 경로는 써 보지 않았다(이슈 #85) | `XROS27.2.sdk/.../RealityFoundation.swiftinterface` 7259\~7337행 및 `XRSimulator27.2.sdk` 검색(`GaussianSplat` 0건), Apple 샘플 `SplatEntityBuilder.swift` 44\~49행(`DESIGN.md` 1절)<br>**〔2026-12-08 정정〕** 위 `.swiftinterface`에는 설명 주석이 없다. 같은 폴더의 `arm64e-apple-xros.swiftdoc`을 `strings`로 읽고 Apple 문서와 대조했다(`DESIGN.md` 1절 정정) |
| 2026-11-17 | `.splatv` json 카메라 기준에서 오브젝트가 거꾸로 나오는 좌표 가정 교정 (`AxisConvention.splatvDefault`) | `SPLATV_SPEC.md`의 OpenCV식 json 카메라(위치 `(0,0,-3)`, 단위 회전) 그대로 렌더하면 정립될 것이라 가정했으나, 실제 렌더에서 `penguin_walk` 머리가 아래(`+y`)·발이 위로 뒤집히고 부리가 `+x`를 향함 | `tools/ref_render.py` 기준 렌더 `out/g1/ref_t025.png`, `cmp_t000.png`, `ref_t025_yaw90.png` 육안 확인 → 위 `+y`·정면 `+x` 보정 후 `out/g3/world_t025.png` 정립 확인(`DESIGN.md` 7절) |
| 2026-11-17 | '모든 동물 자산이 같은 축(`+y` 위, `+x` 정면)을 쓴다'는 가정 철회 → 자산별 사이드카(`*.meta.json`) 필수화 | `penguin_walk`에서 찾은 기본 축이 모든 자산에 공통이라고 가정했으나, 8종을 다방향 렌더하니 `seal`·`penguin_slide`(정면 `−x`), `bear2`(정면 `+z`), `flamingo`(정면 `(−0.55, 0, −0.83)`, `−z`에서 34° 틀어짐), `cat_rotate`(위 **`−y`** 상하 반전)로 제각각이었음 | 8종 다방향 시트 렌더(`out/assets/axes_sheet_0.png`, `axes_sheet_1.png`)와 수평 주축 계산, 메타 적용 뒤 `out/assets/world_sheet.png`에서 8종 정립 확인(`DESIGN.md` 7절) |
| 2026-11-17 | `trbf_center` 범위(`0~0.5`) 가정 교정 및 균일 `trbf` 자산의 '솔리드' 모드 기본값 도입 | `SPLATV_SPEC.md`에 `trbf_center 0~0.5`로 적어 스플랫별 시간 활성 구간이 다를 것으로 보았으나, 실제 동물 자산 8종 모두 모든 스플랫이 `trbf_center = 0.5, trbf_scale = 0.5`로 균일해 웹 식 그대로 그리면 `t = 0`·`1`에서 오브젝트 전체가 불투명도 0.37배로 비쳐 보임 | `SplatvAsset.hasUniformTrbf` 전수 파싱, `out/g1b/web_vs_solid_t000.png` 비교(불투명 영역 평균 알파 0.916 → 솔리드 0.976), 기준 렌더러 `--solid` 대조 68.7 dB(`DESIGN.md` 8절, `HANDOFF.md` 함정) |
| 2026-11-17 | `.splatv` 0 패딩 스플랫 제거 및 `MetalSplatter`식 `half` 공분산 대신 `float32` 유지 | (1) 파일 60,416개 중 325개가 텍스처 폭 맞춤용 0 패딩(`trbf_scale = 0`)이었으며 웹은 NaN으로 우연히 스킵함. (2) 동물 자산 스케일 중앙값이 파일 단위 3\~9 mm라 분산 `σ² ≈ 9e-6 ~ 8e-5`가 `half` 최소 정규값(`6.1e-5`) 아래 비정규 구간에 들어가 실제 크기 축소 시 오차가 커짐 | `SplatvAsset` 파싱(`sourceCount` 60,416 → 유효 `count` 60,091) 및 `EvalSplat` `float32` 공분산으로 기준 렌더 대비 PSNR 62.1\~68.6 dB 확인(`DESIGN.md` 2·7절) |
| 2026-11-17 | 시뮬레이터 ARKit 월드 원점(`y = 0` = 바닥) 가정 교정 → `fakeBelowHead` 폴백 경로 추가 | 혼합 몰입에서 월드 원점 `y = 0`이 바닥 근처일 것으로 가정했으나, 2.5 시뮬레이터에서는 `isTracked = true`인 머리 위치 자체가 `(0, 0, 0)`으로 나와 `y = 0`을 바닥으로 쓰면 오브젝트가 머리 높이에 뜸 | `out/g2s/console_sim25_final.log` 머리 위치 로그 → 머리 `y ≤ 0.3 m`이면 `머리 y − 1.6 m`을 쓰는 `fakeBelowHead` 분기 구현, 27.2 시뮬레이터(`out/g2s27/console_sim27.log`)에서도 동일 확인(`DESIGN.md` 6·10절, 기기 원점은 기기 확인 예정) |
| 2026-11-17 | M3 Pro 하네스 수치 기준의 낙관적 예산 철회 → M2 Vision Pro 보수적 예산 및 `splatDepthPass = false` 기본값 | M3 Pro 하네스(1920²×2뷰 깊이 켬 4.5 ms / 끔 2.6 ms)만 보면 90 Hz(11.1 ms) 여유가 커 보였으나, 실제 기기가 M2(10코어 GPU, MQL83LL/A)임을 사용자가 확인해 주면서 맥 대비 3\~4배 보수 가정을 적용하면 깊이 단계 켬이 예산을 넘을 수 있음 | 사용자 기기 사양 확인(2026-11-17) 및 M3 Pro `--bench 300` 측정 → 기본값 `splatDepthPass = false`와 런타임 토글 스위치 유지(`DESIGN.md` 9절, 실제 M2 수치는 기기 확인 예정) |
| 2026-11-18 | visionOS 26+ 분기에서 포비에이션 꺼짐 시 `maxRenderQuality`·`renderQuality` 설정을 막도록 수정 (`cp_error -18`) | 포비에이션 여부와 무관하게 render quality를 설정하던 코드가 27.2 시뮬레이터(포비에이션 미지원)에서 몰입 공간을 열자마자 `Code=-18`로 프로세스를 중단시킴. SDK 헤더상 render quality는 포비에이션이 켜져 있어야 유효함 | 시스템 로그(`simctl spawn … log show`)에서 `Layer configuration not supported … Code=-18 {foveation_enabled=false}` 확인, SDK `cp_error.h` 116\~119행(`-18 = unsupported_render_quality`) 대조, 수정 후 27.2 시뮬레이터 재생 캡처 `out/g2s27/shot1.png`·`shot2.png` 및 `console_sim27.log`(`HANDOFF.md` G2s-27, `docs/ai-log.md` 1행과 교차 참조, 기기 포비에이션 켬 경로는 기기 확인 예정) |
| 2026-11-18 | '4DGS 자산은 제자리걸음(이동 5 cm 미만)' 예측 철회 → `InFileMotion` 61단계 표 기반 `FollowWalk`로 설계 전환 | `INTERACTION.md` 초안은 제자리걸음을 가정해 `d += 보폭 × s × Δ위상` 선형 식을 잡았으나, 실제 측정 결과 8종 중 6종이 파일 안에서 크게 비선형 이동함(`penguin_walk` 앞 +259.3 mm·옆 −53.1 mm·걷는 방향 정면 대비 −11.6°, `cat_rotate` 비선형 119.1 mm, `fluffy_fur` 비선형 164.9 mm, `bear2` **−105.2 mm 뒤로 이동**) | `SplatHarness --stride` 61단계 실측(`out/stride/stride_all.txt`) 및 중앙값 교차 검증(`penguin_walk` +258.2 mm) → 파일 속 진행을 빼고 경로 진행으로 치환하는 `InFileMotion`/`FollowWalk` 구현 및 `ScenePathTests` 통과(`INTERACTION.md` 6.3 ①, `Packages/ScenePath/README.md` 3·4.1절; `bear2` 정면 축은 재확인 필요) |
| 2026-11-18 | `pingpong` 왕복 재생에서 경로 따라 걷기 시 '뒤로 걷기' 한계 확인 및 `loop` 자세 튐과의 트레이드오프 정리 | 웹과 같은 `pingpong`을 기본으로 두고 경로 진행을 재생 위상 `t`에 묶으면 되감기 구간에서 발은 안 미끄러지지만 경로를 **뒤로 걷게** 되고, `loop`로 바꾸면 비순환 생성 자산이라 `t = 1 → 0` 경계에서 자세가 튐 | `FollowWalk` 위상 연동 구현·검증 중 확인(`DESIGN.md` 8절, `INTERACTION.md` 6.3 ②, `Packages/ScenePath/README.md` 4.1절). 11-30 이슈 #14 0단계(PR #18, [docs/evidence/issue-14/README.md](evidence/issue-14/README.md))에서 Mac 하네스 `t = 0.98 → 0.00` 비교로 무보정 `loop` 보류 판단을 추가 기록 |
| 2026-11-18 | 웹 경로 이식 지시('자연 3차 스플라인')가 실제 웹 이동 곡선과 다름을 발견 → 가져온 경로에 `webCatmullRom` 적용 | `PROMPTS.md` E2와 `SPLATV_SPEC.md` 3절은 `bezier-math.js` 자연 3차 스플라인을 옮기도록 지시했으나, 웹 원본을 확인하니 편집기가 그리는 선(`buildNaturalSplinePath`)과 오브젝트 실제 이동 곡선(`object-animator.js` 균등 Catmull–Rom)이 달랐고 5점(4.5단위) 경로에서 최대 57.6 mm 차이가 남 | 웹 원본 JS를 `node 22`로 실행해 기준값을 생성하고 Swift 이식과 대조(오차 `2e-6` 이하, `ScenePathTests` 통과) → 가져온 웹 경로는 `FloorPath.Interpolation.webCatmullRom` 사용, 자연 3차는 `WebEditorCurve`로 분리(`Packages/ScenePath/README.md` 4.5절, `HANDOFF.md` E2) |
| 2026-11-18 | 고정 1.5 m 스폰이 책상 앞 첫 기기 실행에서 벽 뒤로 가려지는 문제 → `Distance` 슬라이더·`Place in front of me` 추가 | 시작 시 머리 앞 고정 1.5 m 배치는 앞이 트인 공간을 가정했으나, 사용자가 책상 앞(바로 앞이 벽)에서 첫 기기 실행을 하자 1.5 m 자리가 벽 너머에 놓여 방 메시 가림에 펭귄이 숨어 보이지 않음 | 2026-11-18 저녁 첫 기기 실행 사용자 보고 → 거리 슬라이더(0.5\~3.0 m)와 `Place in front of me` 추가, 27.2 시뮬레이터 `LS4D_DISTANCE=3`/`0.7` 로그·화면 확인(`out/placement/`, 기기 버튼 탭 동작은 기기 확인 예정, `HANDOFF.md` G2·배치 거리 조절) |

---

## 교차 참조 및 범위 경계

- **중복 관리**: 2026-11-18 `cp_error -18` 항목은 [docs/ai-log.md](ai-log.md) 1행에도 기록되어 있으므로 본 표에서는 11-17\~18 시계열 완결성을 위해 함께 수록하고 원표와 교차 참조를 남겼다.
- **버전 관리 이후(2026-11-30\~) 교정 이력**: 11-18 시뮬레이터 간격 기록(`16.85 ms` → `16.67 ms`, 1.5초 로그 90/89 분모 오류 — 2026-12-01 이슈 #4에서 밝혀짐)을 비롯해, 이슈 #2 전환 지연 실측(16\~71 ms)·테스트 상자 방향 주석, 이슈 #11 `-0.0` yaw 표기, 이슈 #9 원안 잔상 레이어 전환·CPU 분할 등 PR 기반 수정 이력은 모두 [docs/ai-log.md](ai-log.md)에서 관리한다.
