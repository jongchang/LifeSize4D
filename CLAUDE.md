# visionos-app — 4DGS를 Vision Pro에서 실제 크기(1:1)로 보는 앱

이 파일은 Claude Code가 이 폴더에서 자동으로 읽는 작업 규칙이다. 먼저 `docs/BRIEF.md`(무엇을·왜), `docs/SPLATV_SPEC.md`(데이터 형식), `docs/HANDOFF.md`(지금 어디까지 했나)를 읽어라.

- 사용자 확정 사실(개인 개발·서명, Dynamic Scene Creator 리드·소유·권리)은 4dgs/AGENTS.md 공통 규칙 13을 따른다. 다시 묻거나 경고하지 않는다.
- README에 쓰는 것과 쓰지 않는 것은 4dgs/AGENTS.md 공통 규칙 14를 따른다.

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
- **`out/captures/`·`out/device-2026-12-01/`은 기기 반납 뒤 다시 만들 수 없다 — 지우거나 정리 명령(`git clean -X` 등)을 쓰지 말 것.**

## 기기 상태와 서명 규칙 (2026-12-05 갱신 — 꼭 지킬 것)
- **Vision Pro: 반납됨**(2026-12-02, D84). 실기 확인은 2026-12-01~02(결과: `docs/evidence/device-2026-12-01/`, HANDOFF '기기 확인 순서'). 지금 검증은 단위 테스트·Mac 하네스·`tools/verify.sh --sim`까지이고, 기기에서만 확인되는 것은 HANDOFF '기기 미확인 목록'에 적는다. 다시 대여하면 그 목록부터 한다. 서명·번들 ID·개발자 팀·기기 페어링은 계속 사용자 몫이다.
- **서명·프로비저닝·개발자 팀·개발자 모드·기기 페어링 관련 오류는 고치려 하지 마라.** 오류 문구만 HANDOFF.md '사용자 작업'에 한 줄로 적고 다음 일로 넘어간다.
- 빌드 확인은 서명이 필요 없는 방법으로만:
  - macOS 하네스: 커맨드라인 도구 또는 `swift build`/`swift run` (Swift Package). 팀 설정 불필요.
  - visionOS 앱: **시뮬레이터 대상**으로 `xcodebuild -scheme <앱> -destination 'platform=visionOS Simulator,name=Apple Vision Pro' CODE_SIGNING_ALLOWED=NO build`. 시뮬레이터 런타임이 없으면 사용자에게 설치를 요청(Xcode → Settings → Components)하고 기다리지 말고 macOS 하네스 작업을 계속.
- 시뮬레이터 한계를 전제로 설계: (2023년 포럼 기준, 실행 중 `isSupported`로 재확인) WorldTrackingProvider는 됨, PlaneDetection·SceneReconstruction·HandTracking은 시뮬레이터에서 안 됨. → 바닥은 '가짜 바닥(y=0, 머리 아래 1.6 m 등)'으로 대체하는 경로를 반드시 두고, 실제 공급자는 `isSupported`일 때만 켠다. 시뮬레이터의 방 화면은 실제 패스스루가 아니다.
- 배포 대상(Deployment Target)은 **visionOS 27.0** — 기기 OS가 27.x 중 어느 버전이든 설치되게. SDK 27.2 전용 API는 쓰지 말고, 쓰면 가용성 검사.

## Git·GitHub 작업 규칙 (2026-11-30 추가)

사용자는 계획 승인·검수·머지를 하고, 이슈의 담당 에이전트가 구현·커밋·문서·PR 작성을 맡는다. 담당과 인수 방법은 [AGENTS.md](AGENTS.md)를 따른다.

### 흐름 (GitHub Flow)
1. **이슈 하나 = 작업 하나.** 시작 전에 이슈가 있는지 확인하고, 없으면 `gh issue create`로 만든다(템플릿: 목적 · 완료 기준 · 검증 방법 · 범위 밖).
2. **브랜치**: main에서 `<type>/<짧은-설명>` (예: `feat/color-adjust`, `perf/depth-cull`). type은 아래 커밋 type과 같다. 머지 안 된 PR 브랜치에서 시작하는 경우는 아래 '쌓은 PR'을 따른다.
3. **계획 먼저**: 구현 전에 바꿀 파일과 순서, 위험을 5줄 이내로 적고 사용자 승인을 받는다.
4. **작은 커밋**: 빌드와 `tools/verify.sh`가 통과하는 논리 단위마다 커밋한다. 파일 하나 고칠 때마다 커밋하지 않는다. 깨진 상태로 커밋하지 않는다.
5. **PR**: `gh pr create`로 올리고 `.github/PULL_REQUEST_TEMPLATE.md`를 채운다. 본문에 `Closes #번호`.
6. **리뷰**: 작성자와 다른 에이전트가 PR을 교차 리뷰하고, 결과를 🔴(반드시 고칠 것) / 🟡(보류 — 이슈로 남김) / 🟢(안전)으로 PR 코멘트에 남긴다. 🔴이 남아 있으면 머지를 요청하지 않는다.
7. **머지는 사용자가 확인한 뒤**: Squash merge. 머지 후 브랜치 삭제. main은 언제나 빌드되는 상태.
8. **기기 빌드·실행은 main(원래 폴더)에서만** 한다. 워크트리에서는 시뮬레이터·Mac 하네스로만 확인한다(서명은 사용자 몫, 위 서명 규칙). 예외: iPhone 앱(`AppiOS/`)은 작업 브랜치에서 빌드·실행해도 된다(소유자 결정 2026-12-08).

### 커밋 메시지 (Conventional Commits)
- 형식: `type(scope): subject` — **제목(subject)은 영어 명령형, 72자 이내. 본문은 한국어**로 '무엇을·왜'를 적는다(사용자 확정 2026-11-30). PR 제목도 같은 형식, PR 본문은 한국어.
- type: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `chore`, `build`
- scope 예: `render`, `app`, `ui`, `telemetry`, `scenepath`, `harness`, `docs`
- 커밋 메시지에 이슈 번호를 넣지 않는다(연결은 PR 본문의 `Closes #`로 한다).
- 과거 날짜로 커밋을 만들거나 이력을 꾸미지 않는다.

### 문서 자동 갱신 (PR마다)
- `docs/HANDOFF.md`: 지금 상태와 다음 할 일
- `CHANGELOG.md`: `## [Unreleased]` 아래 Added / Changed / Fixed / Performance
- `docs/DESIGN.md`: 설계 결정이 생기거나 바뀌면 '결정 · 이유 · 검토한 대안 · 가정'
- `docs/ai-log.md`: AI가 낸 코드·주장을 사람이 고치거나 거절한 경우 한 줄(날짜 · 무엇을 · 왜 · 어떻게 확인했나)

### 병렬 작업 (워크트리)
- 동시 세션은 3개까지. 세션마다 수정할 파일 영역을 분리한다.
- 먼저 끝난 PR이 먼저 머지한다. 나머지는 머지 전에 `git rebase origin/main`으로 맞춘다. 이미 push한 브랜치는 `git merge origin/main`으로 맞춘다. 충돌을 해결한 뒤 verify를 다시 돌린다. 아래 PR이 squash 머지된 쌓은 PR은 이 대신 아래 '쌓은 PR' 4번을 따른다.
- `reference/`는 git에 없으므로 워크트리에서는 원래 폴더의 `reference/`를 경로로 참조한다.

### 쌓은 PR (stacked PR, 2026-12-11 추가)
아직 머지되지 않은 PR(아래 PR)의 브랜치에서 갈라져 다음 작업(위 PR)을 이어 가는 방식이다. 유리하면 쓰되, 소유자가 매 단계를 알고 나중에 순서대로 따라 읽을 수 있어야 한다(소유자 결정 2026-12-11).
1. **언제**: 위 작업이 아래 PR의 코드에 기대고, 머지를 기다리면 작업이 멈출 때만 쓴다. 기대지 않는 작업은 main에서 시작한다.
2. **쓰기 전에** 쌓는 이유와 머지 때 드는 일을 소유자에게 설명한다. 아래 PR이 squash 머지될 때마다 위 PR을 main과 맞춰야 한다.
3. **PR**: 위 PR은 `gh pr create --base <아래 PR 브랜치>`로 열고, 본문에 머지 순서(예: `#90 ← #91 ← #92`)를 적는다. 머지는 아래 PR부터 하나씩 한다. 아래 PR이 리뷰로 바뀌면 그 끝 커밋을 위 PR들에 차례로 merge한다. 아래 PR이 머지되면 브랜치 자동 삭제로 위 PR의 기준이 main으로 바뀌었는지 본다(`gh pr view <위 번호> --json baseRefName`).
4. **머지 뒤 맞추기**: squash 머지는 main에 새 커밋 하나를 만든다. 위 브랜치는 같은 내용을 원래 커밋들로 갖고 있어서, main을 그냥 merge하면 같은 내용끼리 add/add·내용 충돌이 난다. 그래서 아래 PR의 끝 커밋 L을 공통 기준으로 삼아, 위 PR 작업(L 이후)만 main 위에 얹는다. 실무에서 흔한 `git rebase --onto origin/main <L>`과 같은 내용을, 이력을 다시 쓰지 않고(강제 push 없이) merge 커밋 하나로 남기는 방법이다. 위 브랜치에서:
   1. L(`gh pr view <아래 번호> --json headRefOid`)이 위 브랜치에 있는지 본다(`git merge-base --is-ancestor <L> HEAD`). 없으면 먼저 L을 merge한다. 맞추기 전 위 브랜치 끝을 U로 적어 둔다.
   2. `tree=$(git merge-tree --write-tree --merge-base=<L> origin/main HEAD)`: 결과 내용을 계산만 한다. 충돌이 있으면 0이 아닌 값으로 끝나며 충돌 파일을 알려 준다. 그때는 멈추고 소유자에게 알린다.
   3. `commit=$(git commit-tree "$tree" -p HEAD -p origin/main -m "<제목>" -m "<한국어 이유>") && git merge --ff-only "$commit"`: 그 내용을 U와 main을 부모로 하는 merge 커밋으로 남긴다. `$(…)`를 `git merge` 인자에 바로 넣지 않는다. 커밋 만들기가 실패하면 인자 없는 `git merge`가 업스트림을 대상으로 돌아 성공처럼 끝난다.
   - `git merge -s ours`로 맞추지 않는다. main에 다른 PR이 끼어 있으면, 그 PR의 변경이나 위 PR이 아래 PR의 변경을 되돌린 것이 충돌 표시 없이 사라질 수 있다(교차 리뷰에서 찾고 임시 저장소에서 재현, 2026-12-11).
5. **검증과 기록**: push 전에 확인한다.
   - `git merge-base --is-ancestor origin/main HEAD`가 성공해야 맞추기가 끝난 것이다.
   - PR이 보여 줄 파일(`git diff --name-only origin/main HEAD`)이 위 PR 작업(`git diff --name-only <L> <U>`)과 같다. main에 다른 PR이 끼지 않았으면 `git diff origin/main HEAD`와 `git diff <L> <U>`가 글자까지 같다.
   - 맞추기로 바뀐 것(`git diff <U> HEAD`)은 main에서 들어온 다른 PR의 변경뿐이어야 한다. 비어 있지 않으면 verify를 다시 돌린다.
   - 무엇을 했는지, 왜 했는지, 어떻게 확인했는지를 그 PR에 '머지 준비' 코멘트로 남긴다(예: [PR #91 코멘트](https://github.com/jongchang/LifeSize4D/pull/91#issuecomment-7598474981)).

### 저장소에 넣지 않는 것
- `build/`, `out/`, `.build/`, `DerivedData`, `xcuserdata`, `reference/`(타사 코드), 영상(`*.mov`, `*.mp4`)
- 개인정보·인증서·키. (권리 관련 사항은 4dgs/AGENTS.md 공통 규칙 13) 증거로 남길 작은 파일(PNG·로그 일부)은 `docs/evidence/`로 골라 옮긴다.
- 큰 영상과 데모는 GitHub Release에 첨부한다.

### Swift 스타일 (팀 스타일 가이드에서 가져온 것)
- 이름: 변수·함수 `lowerCamelCase`, 타입 `UpperCamelCase`, Bool은 `is`/`has`/`should`, 복수는 `s`. 축약하지 않는다.
- 주석: 공개 함수는 `///`로 무엇을·무엇을 반환하는지. 구역은 `// MARK: -`. 미완성은 `// TODO:` / `// FIXME:`. 코드 주석은 영어.
- 들여쓰기 4칸, 콜론 오른쪽 한 칸, import는 알파벳순.
- 값 하드코딩 금지: 의미 있는 이름의 상수로.
- SwiftUI: 하위 뷰는 `@ViewBuilder` 함수나 계산 프로퍼티가 아니라 `struct`로. 한 뷰 struct에 레이아웃 컨테이너(VStack·HStack·ZStack·Grid)는 하나까지. (가독성 + 타입 추론 시간 감소)
- 느린 타입 추론 확인: 필요할 때 `-Xfrontend -warn-long-function-bodies=100 -Xfrontend -warn-long-expression-type-checking=100`.
