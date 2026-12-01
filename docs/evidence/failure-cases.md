# 4DGS · 실공간 합성 실패 유형 및 자산 반려 기준 (틀)

- 작성·갱신: Gemini · 2026-12-01 (기준: `main` 커밋 `22878ec`, 이슈 #1~#5·#9~#13·#15·#22 및 PR #18·#19 반영)
- 관련 문서: [DESIGN.md](../DESIGN.md) · [HANDOFF.md](../HANDOFF.md) · [INTERACTION.md](../INTERACTION.md) · [Packages/ScenePath/README.md](../../Packages/ScenePath/README.md)

이 문서는 LifeSize4D를 실제 방에서 1:1 크기로 실행할 때 나타나는 **7가지 실패 유형**에 대해 **원인 가설 · 코드로 막을 수 있는 범위 · 자산을 반려할 기준 · 증거(사진·영상 자리)**를 정리한 검수 틀이다. 기기에서 아직 검증하지 않은 증거 칸은 실기 촬영 뒤 채운다.

- 표기 원칙: 확인되지 않은 동작은 **기기 확인 예정**으로 적으며, 바닥 두 표시점 정합을 SLAM으로 부르지 않는다.
- 대용량 영상(`*.mov`, `*.mp4`)은 저장소에 넣지 않고 GitHub Release 또는 로컬 백업 파일명과 타임코드만 적는다(`CLAUDE.md`).

---

## 1. 실패 유형 요약표 (7종)

| 실패 유형 | 원인 가설 | 코드로 막을 수 있는 범위 | 자산을 반려할 기준 | 증거 (사진·영상 자리) |
|---|---|---|---|---|
| **1. 관통**<br>(책상·의자·벽·몸 앞 침투) | 배치가 머리 앞 수평 투영(`PlacementAnchor` + `distanceM`)과 바닥 높이(`floorY`)만 쓰고 `SceneReconstruction` 방 메시의 3D 점유를 검사하지 않음(`FrameRenderer.swift`). 바닥 메시 노이즈(1~2 cm)도 바이어스 없이는 발·그림자를 자름(`SceneExtras.swift`). | **현재 `main`**: ① 방 메시 깊이 가림막(`occluderBiasM = 0.03 m`)으로 앞뒤 가림을 표현하고, `Distance`·`X`·`Z`·`Yaw`·`Original ↔ Revision`(이슈 #2)으로 사람이 가림·관통을 발견해 수정. ② 최종 앞 거리 `Distance − Z ≥ 0.5 m` 하한(이슈 #22, PR #35)으로 창 편집만으로 발밑·뒤쪽에 놓이는 오류 차단. ③ `Ghost at original`(이슈 #9, PR #33)로 원안 반투명 레이어(불투명도 0.3, 방 메시 가림 반영)와 수정안을 한 화면에 대조. ④ `Packages/SpaceModel`(이슈 #11, PR #36)로 수정 배치를 바닥 두 표시점 기준 저장·복원(물리 기준점 정합, SLAM 아님).<br>**한계**: 자동 빈 공간 충돌 회피·물리 충돌 응답 부재, 방 메시 구멍·지연, 잔상은 항상 수정안 뒤에 깔리며 깊이를 쓰지 않음(기기 확인 예정). | 기본은 배치 문제라 자산 반려 대상 아님. 단, 심한 외곽 floater 때문에 0.5~99.5 백분위 필터(`GroundingInfo`)로도 발·외곽 경계가 과도하게 부풀어 실제 치수와 맞지 않으면 자산 반려. | **기기 확인 예정**:<br>- 원안(관통/가림) vs 수정안·잔상 사진/클립: `[TBD]`<br>- (시뮬레이터·하네스 참고: [issue-2/](issue-2/), [issue-9/](issue-9/), [issue-11/](issue-11/)) |
| **2. 발 미끄러짐**<br>(Foot Sliding) | `SplatHarness --stride` 실측상 8종 중 6종이 파일 안에서 몸 중심 자체가 비선형 이동함(`penguin_walk` 1.0 m 기준 앞 +259.3 mm·옆 −53.1 mm·걷는 방향 정면 대비 −11.6°, `fluffy_fur` 비선형 164.9 mm, `bear2` −105.2 mm 뒤로 이동). `penguin_walk`는 최저점도 `t`에 따라 최대 29.1 mm 올라감(`HANDOFF.md`). | **현재 `main`**: 61단계 최저점 접지(`GroundingInfo`)와 가시 스플랫 중심 추적 접촉 그림자만 적용.<br>**미연결 모듈 / 남은 이슈**: `Packages/ScenePath`의 `InFileMotion` + `FollowWalk`(이슈 #14)가 파일 속 진행(`along(t)`)을 빼고 경로 거리 `d`로 치환하도록 구현되어 있으나 앱에는 미연결.<br>**한계**: 몸 중심 이동과 발바닥 접촉이 어긋나거나 학습 단계에서 발 자체가 미끄러진 자산은 중심 보정만으로 해소 불가. | ① `--stride`에서 정면 축과 반대로 이동하거나(`bear2` −105.2 mm는 축 재확인 필요), ② `FollowWalk` 보정 뒤에도 발과 바닥(접촉 그림자) 미끄러짐·들뜸이 육안으로 두드러지거나, ③ `lowestUpPerStep` 변동이 커 공중에 떠 보이는 자산은 걷기 데모에서 반려. | **기기 확인 예정**:<br>- 발·접촉 그림자 근접 클립: `[TBD]`<br>- (Mac 실측 근거: `SplatHarness --stride`, `ScenePath/README.md` 3절) |
| **3. 뒤로 걷기**<br>(Ping-Pong 되감기) | 생성형 4DGS 자산이 순환(cyclic) 동작이 아니어서 기본 재생을 `loop: pingpong`(`Playback`, `Grounding.swift`)으로 둠. `t`가 1→0으로 되감기는 반 주기 동안 동작과 이동이 거꾸로 재생됨(`INTERACTION.md` 6.3 ②). | **현재 `main`**: `Pause` + `t` 스크러버로 전진 구간(`t` 0→1)의 특정 자세를 멈춰 검수 가능.<br>**남은 이슈**: 이슈 #14(`FollowWalk`)에서 `loop`/`pingpong` 스위치 계획(미구현).<br>**한계**: 비순환 자산에서 `loop`로 바꾸면 뒤로 걷기 대신 '자세 튐(유형 7)'으로 문제가 이동하며, `.splatv` 다항식만으로는 시작·끝 자세를 잇는 모션 블렌딩 불가. | 연속 전진 걷기가 필수인 대표 컷에서 `t = 0`과 `t = 1` 자세가 달라 `pingpong` 외 선택지가 없는 자산은 반려. 단, 천·흔들림처럼 왕복이 자연스러운 모션(예: E-2 조형물 후보)은 `pingpong` 허용. | **기기 확인 예정**:<br>- `pingpong` 되감기 구간(`t: 1→0`) 클립: `[TBD]` |
| **4. 클립 끝 흐림**<br>(Clip-End Fade) | 보유 동물 자산 8종 모두 모든 스플랫이 `trbf_center = 0.5, trbf_scale = 0.5`로 균일함(`hasUniformTrbf`). 웹 식 `exp(-((t-0.5)/0.5)²)`을 그대로 쓰면 `t = 0`·`1`에서 오브젝트 전체 불투명도가 0.37배로 떨어져 속이 비침(`DESIGN.md` 8절). | **현재 `main`**: `hasUniformTrbf` 자산은 `solidTemporalOpacity`(기본 켬, `ObjectUniforms.flags` 비트 0)로 시간 불투명도를 무시해 흐림 차단(Mac 하네스 `t = 0` 불투명 영역 평균 알파 0.916 → 0.976, 기준 대조 68.7 dB). 깊이 단계 컬링(이슈 #5)은 색 경로를 건드리지 않아 색 바이트 동일.<br>**한계**: 비균일 `trbf` 자산의 경계 프레임 밀도 부족이나, 기본 알파 자체가 낮고 실루엣이 번진 학습 불량은 솔리드 스위치로 복구 불가. | `Solid`를 켠 상태에서도 `t = 0`·`0.5`·`1` 중 어느 구간에서 몸통에 구멍이 나거나 외곽 실루엣이 심하게 번져 형체가 무너지는 자산은 반려. | **기기 확인 예정**:<br>- `Debug > Solid` 끔 vs 켬 비교(`t = 0`/`1`): `[TBD]`<br>- (Mac 근거: `DESIGN.md` 8절, 로컬 `out/g1b/web_vs_solid_t000.png`) |
| **5. 형광 조명**<br>(패스스루 색감 괴리) | `.splatv`에는 0차 SH(DC) 정적 sRGB 색만 구워져 있고 법선·재질·동적 재조명 정보가 없음(`SPLATV_SPEC.md` 1절). 밝은 스튜디오 톤이 구워진 스플랫을 실내 패스스루 위에 놓으면 방 조명과 따로 놀아 형광·홀로그램처럼 보임(사용자 기기 관찰 2026-11-19). | **현재 `main`**: ① 수동 색감 보정 `ColorAdjustment`(이슈 #1: 노출 −2~+1 EV·색온도 −1~+1·채도 ×0~2, 알파·깊이 불변, 기본값 PSNR `inf`). ② 방 조명 자동 색 `Auto (room light)`(이슈 #15, PR #38): ARKit `EnvironmentLightEstimationProvider` 큐브맵 GPU 입체각 가중 평균 + 켠 시점의 방 대비 EV([−2, +1])·색온도([−1, 1]) 1 s 평활을 수동 값에 합산(Debug `Use this room as reference`, 시뮬레이터 미지원, **기기 확인 예정**).<br>**한계**: 방향성 조명, 스펙큘러, 자체 그림자, 광원 방향에 맞는 그림자 등 물리 기반 재조명 불가. | 생성 단계에서 극단적 하이라이트·색 캐스트·채도 포화가 구워져 전역 노출·색온도·채도 보정으로도 실내 패스스루와 어울리지 않거나 계조가 뭉개지는 자산은 반려. | **기기 확인 예정**:<br>- 기본값 vs 수동 보정 / 밝은·어두운 방 Auto 켬 사진(조명·슬라이더·`room light:` 로그 병기): `[TBD]`<br>- (Mac·시뮬레이터 참고: [color-adjust/penguin_t025_color_adjust.png](color-adjust/penguin_t025_color_adjust.png), [issue-15/](issue-15/)) |
| **6. 추적 끊김**<br>(Tracking Loss) | 저조도, 무늬 없는 벽, 빠른 회전, 카메라 가림 등으로 `DeviceAnchor`가 `nil`이 되거나 `trackingState != .tracked`가 되어 머리 포즈를 신뢰할 수 없게 됨. | **현재 `main` (이슈 #10 PR #34 · 이슈 #11 PR #36 · 이슈 #4 PR #25)**: ① 머리 추적을 `tracked / limited / noAnchor / notSupported`로 분류(`PlacementHold`), `isTracked && trackingState == .tracked`일 때만 배치를 확정하고 제한 중 요청은 보류해 마지막 유효 배치 유지·회복 시 자동 처리(`Tracking:` 상태 줄·보류/회복 로그). ② 가짜 바닥 높이와 바닥 표시점 지정도 `tracked` 상태에서만 허용. ③ 프레임 CSV(`trackingState` 열)에 추적 상태를 기록.<br>**한계**: ARKit 자체의 재위치(relocalization) 알고리즘이나 센서 드리프트 자체는 앱이 대체하지 않음. 회복 직후 첫 포즈 안정성과 실제 카메라 가림 재현은 **기기 확인 예정**. | 환경·센서 문제라 자산 반려 사유 아님. 단, `limited`·`noAnchor` 또는 `fakeOrigin` 상태에서 촬영된 컷은 실공간 정합 증거에서 제외하고 재촬영. | **기기 확인 예정**:<br>- 저조도·카메라 가림 재현 클립 및 콘솔 `tracking:`·보류/회복 로그: `[TBD]`<br>- (시뮬레이터 `LS4D_TRACKING_TEST=4` 3주기 확인: [issue-10/](issue-10/)) |
| **7. 자세 튐**<br>(Loop 경계 불연속) | 생성형 4DGS 자산이 `t = 0`과 `t = 1`의 자세·위치가 이어지도록 학습되지 않음. `loop` 재생에서 `t = 1 → 0` 경계를 넘길 때 몸 위치·크기·사지 자세가 한 프레임 만에 불연속으로 튐(`DESIGN.md` 8절). | **현재 `main`**: 기본 모드를 `pingpong`으로 두어 경계 튐 회피.<br>**Mac 확인 완료(PR #18 머지)**: [issue-14/README.md](issue-14/README.md) · [issue-14/penguin-walk-loop.png](issue-14/penguin-walk-loop.png)에서 `SplatHarness`(같은 카메라·1.0 m·solid)로 `penguin_walk`의 `t = 0.98`과 `t = 0.00`을 나란히 비교한 결과 몸 위치·크기·발 실루엣이 달라 무보정 `loop` 보류.<br>**한계**: `InFileMotion`은 수평 이동 불연속만 상쇄하며, `t = 0.98`과 `t = 0.00`의 사지 자세 차이 자체는 코드로 메울 수 없음. | `loop` 연속 재생이 필요한 자산은 `SplatHarness`로(이동 상쇄 기준에서) `t = 0.98`과 `t = 0.00`을 나란히 렌더했을 때 사지·실루엣이 눈에 띄게 튀면 `loop` 대상에서 반려. 순환(seamless loop) 애니메이션으로 재제작하거나 왕복 모션으로 용도 제한. | **Mac 확인 + 기기 확인 예정**:<br>- Mac 비교(이동 상쇄 전): [issue-14/penguin-walk-loop.png](issue-14/penguin-walk-loop.png)<br>- 이동 상쇄 후 비교 및 기기 클립: `[TBD]` |

---

## 2. 기기 증거 채우기 양식 (실기 촬영 후 기입)

각 실패 유형을 기기에서 재현·촬영할 때 아래 메타데이터를 함께 남긴다.

```markdown
### [유형 번호·이름]
- 촬영 일시(KST): 2026-12-01 HH:MM
- 빌드 커밋: <git short sha>
- 자산 / realHeightM: penguin_walk / 1.0 m (또는 확정값)
- 방 조건(조명·가구): 예) 거실 주광색 천장등, 의자 1.5 m 앞
- 앱 설정: depthPass=(on/off), depthCull=(on/off), ghost=(on/off), roomMeshOcclusion=(on/off), contactShadow=(on/off), solid=(on/off), color=(EV/Temp/Sat), autoLight=(on/off), quality=<값>
- 파일(사진·영상·로그): `docs/evidence/device/...` / Release 클립명 + 타임코드
- 관찰 사실: (눈으로 본 현상과 콘솔 `placement:`·`tracking:`·`room light:`·`registration:` 로그 발췌)
- 판정: 코드 방어 확인 / 한계 기록 / 자산 반려
```
