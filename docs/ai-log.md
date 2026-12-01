# AI 활용 기록 — 고치거나 거절한 것

AI가 낸 코드·주장을 사람이 고치거나 거절했을 때, 또는 실행해 보고 틀린 것이 드러나 고쳤을 때 한 줄을 남긴다. PR 본문의 'AI 활용 기록'과 같은 내용을 여기에 모은다.

형식: 날짜 · 무엇을 · 왜 고치거나 거절했나 · 어떻게 확인했나. 근거는 로그 문구, SDK 헤더 행, 측정값처럼 다시 찾을 수 있는 것으로 적는다. `out/` 경로는 git 밖의 로컬 파일이다.

| 날짜 | 무엇을 | 왜 고치거나 거절했나 | 어떻게 확인했나 |
|---|---|---|---|
| 2026-11-18 | 몰입 공간 설정의 visionOS 26+ 분기: 포비에이션 여부와 상관없이 `maxRenderQuality`(`LifeSize4DApp.swift`)와 프레임별 `renderQuality`(`FrameRenderer.swift`)를 설정하던 AI 코드를, 포비에이션이 켜졌을 때만 설정하도록 고침 | 27.2 시뮬레이터에서 몰입 공간을 열자마자 프로세스가 중단됨: `Layer configuration not supported … Code=-18 {foveation_enabled=false}`. SDK `cp_error.h` 116~119행: `-18 = unsupported_render_quality`, render quality는 포비에이션이 켜져 있어야 한다. 시뮬레이터는 포비에이션을 지원하지 않는다 | 수정 뒤 27.2 시뮬레이터에서 정상 재생 — 자세가 다른 캡처 2장(`out/g2s27/shot1.png`·`shot2.png`), 로그 `out/g2s27/console_sim27.log`. 포비에이션 켬(기기) 경로는 실행해 보지 않음 |
| 2026-11-30 | 이슈 #2 설계 메모의 '원안 ↔ 수정안 전환은 다음 프레임에 반영(≤ 1프레임)'이라는 AI 주장을 실측값으로 고침 | 27.2 시뮬레이터에서 창의 `compare: switch` 로그 → 렌더 스레드의 첫 `placement: variant …` 로그가 16·27·71·16·63 ms(60 Hz에서 1~4프레임)였다. 렌더 스레드는 프레임 시작 대기(`optimalInputTime`) 뒤에 상태를 읽으므로 1프레임을 넘을 수 있다 | `docs/evidence/issue-2/sim27_compare.log`의 통합 로그 타임스탬프 5쌍. 기기(90 Hz)는 미측정 |
| 2026-11-30 | 테스트 상자 주석 'covering the object's left half as seen by the viewer'(11-18 AI 코드, `FrameRenderer.swift`)를 '보는 사람의 오른쪽 아래 절반'으로 고침 | 상자는 기준 자리에서 x 0.05~0.6 m(보는 사람의 오른쪽)에 있다. 시뮬레이터 캡처에서 오프셋 0인 펭귄의 아래 오른쪽 절반이 잘려 보였다 | `docs/evidence/issue-2/sim27_original_crop.png`·`sim27_revision_crop.png`(가림 경계 위치가 같음) |
| 2026-12-01 | 27.2 시뮬레이터 프레임 간격 '16.85 ms'(11-18 AI 측정 기록, `HANDOFF.md` 측정값 표·`DESIGN.md` 10절)를 16.67 ms로 고침 | AI가 쓴 1.5초 로그가 첫 구간 뒤에도 `합 / (프레임 − 1)`로 나눠, 60 Hz의 16.667 ms가 16.854 ms로 나왔다. 측정값이 아니라 로그 식의 오류 | 같은 실행의 프레임별 CSV(`docs/evidence/issue-4/sim27_frames.csv`)에서 frameID 90~179의 간격 90개: 평균 16.667 ms, 예전 식(÷89) 16.854 ms. 고친 로그는 CSV 평균과 구간별로 같음 |
| 2026-12-01 | 바닥 표시점 기록(이슈 #11)의 좌표계 yaw 표기: 축이 +x 방향일 때 로그·CSV에 `-0.0`/`-0.00`이 찍히던 AI 코드를 고침 | `atan2(−0, x)`가 −0을 돌려줘 서식이 음수 0을 찍었다(값은 맞고 표기만 틀림) | 27.2 시뮬레이터 CSV(`docs/evidence/issue-11/sim27_registration.csv` 1·4·5행, 고치기 전 실행). `frameYawDegrees`에 `+ 0`, `RegistrationTests.testLogLine`에 `yaw 0.0°` 확인 추가 |
| 2026-12-01 | 이슈 #9 원안 잔상: AI 계획 'splat마다 알파 ×0.3'(승인됨)을 사람이 '잔상 레이어를 먼저 그리고 화면 전체 ×0.3'으로 바꿈. 이어서 AI가 사람이 제안한 '정점 셰이더에서 대상 오브젝트만 남기기'를 'CPU에서 정렬 결과 나누기'로 바꿈 | (1) 하네스 실측에서 splat 알파 ×0.3은 잔상의 쌓인 알파 중앙값이 0.996(픽셀 70%가 0.9 초과)이라 반투명하게 보이지 않았다. (2) 셰이더 분기를 넣자 잔상이 없을 때도 world 조건 영상이 바이트 단위로 달라졌다(PSNR 105 dB, FMA 묶음 변화로 추정) — 사람이 요구한 '끄면 바이트 동일'을 지키지 못함 | 하네스 `--ghost-*`로 잔상만 놓고 잼 → 레이어 방식 중앙값 0.300, '0.3 × 불투명 잔상'과 최대 차 2e-4. 분할 방식으로 바꾼 뒤 5조건 18개 파일이 바꾸기 전과 바이트 동일(`cmp`). `docs/evidence/issue-9/` |
