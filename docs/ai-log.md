# AI 활용 기록 — 고치거나 거절한 것

AI가 낸 코드·주장을 사람이 고치거나 거절했을 때, 또는 실행해 보고 틀린 것이 드러나 고쳤을 때 한 줄을 남긴다. PR 본문의 'AI 활용 기록'과 같은 내용을 여기에 모은다.

형식: 날짜 · 무엇을 · 왜 고치거나 거절했나 · 어떻게 확인했나. 근거는 로그 문구, SDK 헤더 행, 측정값처럼 다시 찾을 수 있는 것으로 적는다. `out/` 경로는 git 밖의 로컬 파일이다.

| 날짜 | 무엇을 | 왜 고치거나 거절했나 | 어떻게 확인했나 |
|---|---|---|---|
| 2026-11-18 | 몰입 공간 설정의 visionOS 26+ 분기: 포비에이션 여부와 상관없이 `maxRenderQuality`(`LifeSize4DApp.swift`)와 프레임별 `renderQuality`(`FrameRenderer.swift`)를 설정하던 AI 코드를, 포비에이션이 켜졌을 때만 설정하도록 고침 | 27.2 시뮬레이터에서 몰입 공간을 열자마자 프로세스가 중단됨: `Layer configuration not supported … Code=-18 {foveation_enabled=false}`. SDK `cp_error.h` 116~119행: `-18 = unsupported_render_quality`, render quality는 포비에이션이 켜져 있어야 한다. 시뮬레이터는 포비에이션을 지원하지 않는다 | 수정 뒤 27.2 시뮬레이터에서 정상 재생 — 자세가 다른 캡처 2장(`out/g2s27/shot1.png`·`shot2.png`), 로그 `out/g2s27/console_sim27.log`. 포비에이션 켬(기기) 경로는 실행해 보지 않음 |
