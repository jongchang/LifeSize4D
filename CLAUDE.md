# visionos-app — 4DGS를 Vision Pro에서 실제 크기(1:1)로 보는 앱

이 파일은 Claude Code가 이 폴더에서 자동으로 읽는 작업 규칙이다. 먼저 `docs/BRIEF.md`(무엇을·왜), `docs/SPLATV_SPEC.md`(데이터 형식), `docs/HANDOFF.md`(지금 어디까지 했나)를 읽어라.

## 환경 (사용자 확인, 2026-11-17)
- Apple Vision Pro: visionOS 27 (대여, 약 2주). Xcode 27.2. 맥북 Apple Silicon(M3 Pro).
- 원격 GPU 없음. 집 PC(RTX 5080, WSL2 Ubuntu)는 있음 — 새 4DGS 학습이 필요할 때만.
- 원본 웹 프로젝트(읽기 전용): `../final/pro-cv-finalproject-cv-09/` (git 저장소). **이 폴더 밖의 `../final/` 나머지는 16GB짜리 작업 잔여물이다. 열거하거나 통째로 읽지 마라.** 필요한 파일은 SPLATV_SPEC.md에 경로로 적어 두었다.
- 참고 코드: `reference/` (Apple 샘플 「Interacting with virtual content blended with passthrough」, 「Gaussian splats on visionOS」, MetalSplatter MIT). 라이선스를 지키고, 복사한 코드에는 출처 주석.

## 일하는 방식
1. **결정은 문서로**: 설계 결정은 `docs/DESIGN.md`에 '결정 · 이유 · 검토한 대안 · 확인 안 된 것(가정)'으로 남긴다. 숫자(splat 수, ms, MB)로 근거를 댄다.
2. **게이트 단위로 진행**: BRIEF.md 6절의 게이트(G0~G6) 순서. 게이트마다 '통과 기준'을 확인하고 HANDOFF.md를 갱신한 뒤 다음으로 간다.
3. **30분 규칙**: 한 문제에 30분 이상 진전이 없으면 멈추고, 가설·시도한 것·필요한 정보(로그, 스크린샷)를 사용자에게 요청한다.
4. **결과를 미리 예측**: 시도하기 전에 예상 결과를 한 줄로 적고, 결과가 거의 확실하면 건너뛰는 안을 먼저 제안한다.
5. **스스로 검증**: 기기 없이 확인할 수 있는 것은 먼저 확인한다 — Python 기준 렌더러(`tools/ref_render.py`)와 macOS 하네스 PNG를 비교하고, 이미지는 직접 열어 본다. 기기에서만 확인되는 것은 사용자에게 무엇을 보고 무엇을 붙여 달라고 할지 정확히 적는다.
6. **핵심 경로에 집중**: 데이터 읽기, 4D 평가, 정렬, 스테레오 래스터, 깊이·가림, 좌표·스케일. SwiftUI 창, 파일 선택 UI, 설정 화면 같은 보일러플레이트는 `TODO(opus)`로 남긴다.
7. **HANDOFF.md는 언제나 최신**: 다음 세션이 다른 모델이어도 이 파일만 보고 이어갈 수 있게. 매 게이트, 그리고 세션 종료 전에 반드시 갱신.
8. 사용자에게 명령을 줄 때는 명령 전체, 어느 터미널·기기에서 실행하는지, 결과가 어디에 남는지를 함께 적는다.
9. 한국어로 답한다. 코드 주석은 영어.

## 하지 않을 것
- 원본 웹 저장소(`../final/pro-cv-finalproject-cv-09/`) 수정.
- 저작권 캐릭터 자산(pikachu, nemo, grok)을 데모·스크린샷·영상에 쓰기. 동물 자산(penguin, flamingo, bear, cat, seal, fluffy_fur)만 쓴다.
- 확인 안 된 API 동작을 사실처럼 쓰기. Xcode 27.2 SDK 헤더나 문서로 확인하고, 못 하면 '가정'이라고 적는다.

## 기기 상태와 서명 규칙 (2026-11-17 11:49 갱신 — 꼭 지킬 것)
- **지금 Vision Pro는 개발 준비가 안 됨**(이전 사용자 계정 로그아웃 중 → 사용자 계정 로그인, 개발자 모드, Xcode 페어링, 서명은 사용자가 Fable 없이 따로 함). 사용자가 HANDOFF.md의 '기기 상태'를 '준비됨'으로 바꾸거나 채팅으로 알리기 전까지 **기기 빌드·실행을 시도하지 마라.**
- **서명·프로비저닝·개발자 팀·개발자 모드·기기 페어링 관련 오류는 고치려 하지 마라.** 오류 문구만 HANDOFF.md '사용자 작업'에 한 줄로 적고 다음 일로 넘어간다.
- 빌드 확인은 서명이 필요 없는 방법으로만:
  - macOS 하네스: 커맨드라인 도구 또는 `swift build`/`swift run` (Swift Package). 팀 설정 불필요.
  - visionOS 앱: **시뮬레이터 대상**으로 `xcodebuild -scheme <앱> -destination 'platform=visionOS Simulator,name=Apple Vision Pro' CODE_SIGNING_ALLOWED=NO build`. 시뮬레이터 런타임이 없으면 사용자에게 설치를 요청(Xcode → Settings → Components)하고 기다리지 말고 macOS 하네스 작업을 계속.
- 시뮬레이터 한계를 전제로 설계: (2023년 포럼 기준, 실행 중 `isSupported`로 재확인) WorldTrackingProvider는 됨, PlaneDetection·SceneReconstruction·HandTracking은 시뮬레이터에서 안 됨. → 바닥은 '가짜 바닥(y=0, 머리 아래 1.6 m 등)'으로 대체하는 경로를 반드시 두고, 실제 공급자는 `isSupported`일 때만 켠다. 시뮬레이터의 방 화면은 실제 패스스루가 아니다.
- 배포 대상(Deployment Target)은 **visionOS 27.0** — 기기 OS가 27.x 중 어느 버전이든 설치되게. SDK 27.2 전용 API는 쓰지 말고, 쓰면 가용성 검사.
