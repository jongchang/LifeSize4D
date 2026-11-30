# Claude Code에 붙여 넣을 지시문

모든 세션은 이 폴더(`~/Documents/resume_2026/4dgs/visionos-app`)에서 시작한다. CLAUDE.md는 자동으로 읽힌다.

## A. Fable 세션 1 — 지금 (모델: Fable 5.2)
처음 10분은 계획 모드(plan)로 계획만 받고, 승인 뒤 실행한다.
```
CLAUDE.md와 docs/BRIEF.md, docs/SPLATV_SPEC.md, docs/HANDOFF.md를 읽고 G0부터 시작해.
오늘 Fable을 쓸 수 있는 시간은 16:59(KST)까지야. 목표는 G0~G3 통과, 여유가 있으면 G4.

G0: reference/의 Apple 샘플(Interacting with virtual content blended with passthrough)과 MetalSplatter를 필요한 부분만 읽고 docs/DESIGN.md에 결정을 써. 
- 렌더 경로(Compositor Services 혼합 몰입 + Metal, RealityKit GaussianSplatComponent를 쓰지 않는 이유를 Xcode 27.2 SDK 헤더로 확인), 
- 4D 평가 컴퓨트 패스, 정렬 방식과 빈도, 블렌드 순서(웹은 앞→뒤 ONE_MINUS_DST_ALPHA), 깊이 쓰기(재투영·손 가림), 
- 좌표·스케일·접지 체계, 프레임 예산(90Hz). 숫자로 근거를 대고, 확인 못 한 것은 '가정'.
G1: tools/ref_render.py(웹 셰이더 식 그대로 CPU로)와 macOS 하네스(앱과 같은 Metal 셰이더)로 ../final/pro-cv-finalproject-cv-09/viewer/asset/penguin_walk.splatv를 t=0, 0.25, 0.5에서 렌더해 PNG로 비교하고, 이미지를 직접 열어 확인해. 위·앞 축을 확정해 DESIGN.md에 기록.
G2~G3: 샘플을 바탕으로 visionOS 앱을 만들어 오브젝트 1개를 바닥 위 실제 크기(meta.json의 realHeightM, 없으면 1.0m로 두고 TODO)로 재생해. 기기 확인이 필요하면, 내가 무엇을 보고 무엇을 붙여 넣으면 되는지 정확히 적어.

규칙: 게이트마다 HANDOFF.md 갱신. 한 문제에 30분 넘게 막히면 멈추고 가설과 필요한 정보를 말해. UI·보일러플레이트는 TODO(opus)로 남겨. 16:30이 되면 하던 일을 멈추고 HANDOFF.md와 DESIGN.md를 최종 정리해.
```

## A2. Fable 세션 1 — 기기 준비 전 버전 (지금은 이것을 쓴다)
```
CLAUDE.md(특히 '기기 상태와 서명 규칙')와 docs/BRIEF.md, docs/SPLATV_SPEC.md, docs/HANDOFF.md를 읽고 시작해.
Vision Pro는 아직 개발 준비가 안 됐어. 서명·기기 문제는 내가 따로 해결하니 절대 손대지 말고, 기기 빌드도 하지 마.
오늘 Fable 시간은 16:59(KST)까지. 순서: G0 → G1 → G2s → G3s → G4 코드 준비.

G0: reference/의 Apple 샘플과 MetalSplatter를 필요한 부분만 읽고 docs/DESIGN.md에 결정을 써(렌더 경로, 4D 평가 컴퓨트 패스, 정렬, 블렌드, 깊이, 좌표·스케일·접지, 90Hz 예산, 시뮬레이터/기기 분기). 숫자 근거, 확인 못 한 건 '가정'.
G1: tools/ref_render.py(웹 셰이더 식 그대로)와 macOS 하네스(swift run, 서명 불필요, 앱과 같은 Metal 셰이더)로 penguin_walk.splatv를 t=0/0.25/0.5 렌더 → PNG 비교, 이미지를 직접 열어 확인, 위·앞 축 확정. 이 단계가 오늘의 핵심 검증이야 — 기기 없이 렌더러 정확성을 여기서 끝내.
G2s: 샘플을 바탕으로 visionOS 앱을 만들고 시뮬레이터 대상, CODE_SIGNING_ALLOWED=NO로 빌드해. 몰입 공간에서 오브젝트가 재생되는지 확인할 방법(시뮬레이터 캡처, 콘솔 로그)을 나에게 정확히 알려 줘.
G3s: 가짜 바닥 + realHeightM 스케일 + 모든 t 최저점 접지. 실제 ARKit 공급자는 isSupported일 때만 켜지게 분기.
G4 코드 준비: 방 메시 깊이 가림·접촉 그림자·손 가림을 기기 전용 경로로 작성만 하고, 기기에서 확인할 체크리스트를 HANDOFF.md에 써.

규칙: 게이트마다 HANDOFF.md 갱신. 30분 막히면 멈추고 보고. UI·보일러플레이트는 TODO(opus). 16:30에 멈추고 HANDOFF.md·DESIGN.md 최종 정리.
기기가 준비되면 내가 '기기 준비됨'이라고 말할 거야. 그때 기기 확인 순서를 알려 줘.
```

## B. 기기에서 확인한 결과를 줄 때 (매번)
```
[기기 결과] 게이트: G?
- 본 것: (예: 펭귄이 보이지만 위아래가 뒤집힘 / 왼눈만 보임 / 떨림)
- 스크린샷·영상: (첨부)
- Xcode 콘솔 마지막 30줄: (붙여 넣기)
- 프레임 시간(로그 또는 Metal HUD): 
다음에 할 일을 하나만 정해서 진행해.
```

## C. 16:30 마무리 (Fable)
```
지금 하던 일을 멈추고 마무리해. HANDOFF.md를 다른 모델이 이어받는다고 가정하고 갱신해:
통과한 게이트, 지금 빌드·실행 방법, 측정값, 막힌 것과 가설, 다음 할 일 순서, 함정. DESIGN.md의 결정도 최신으로.
마지막으로 오늘 바꾼 파일 목록을 보여 줘.
```

## D. 17:00 이후 이어가기 (모델: Opus 5.5)
```
CLAUDE.md, docs/BRIEF.md, docs/DESIGN.md, docs/HANDOFF.md, docs/INTERACTION.md를 읽고 HANDOFF의 '다음에 할 일'부터 이어가. (INTERACTION.md는 HANDOFF 마지막 갱신 뒤 Fable이 추가한 G5·G6 상호작용 설계) 
렌더러 핵심(4D 평가·정렬·래스터·깊이)은 DESIGN.md 결정을 바꾸지 말고, 바꿔야 하면 먼저 이유를 말해.
```

## E. 병렬 Fable 세션 (한도가 남을 때만, 메인 세션과 파일이 겹치지 않게)
메인 세션(A2)은 `App/`, `Renderer/`, `docs/DESIGN.md`를 맡는다. 병렬 세션은 아래 폴더만 쓴다. 각 세션 시작할 때 "메인 세션 파일은 읽기만 하고 고치지 마"를 함께 붙인다.

### E1. 자산 도구 (`tools/assets/`, Python, 기기 불필요)
```
CLAUDE.md와 docs/SPLATV_SPEC.md를 읽어. 메인 세션 파일(App/, Renderer/, docs/DESIGN.md)은 읽기만 하고 고치지 마. 너는 tools/assets/만 쓴다.
1) splatv 분석기: 오브젝트마다 모든 t(0~1, 60단계)의 바운딩 박스, 최저점(접지용), floater 통계(불투명도·밀도 기준)를 계산해 *.meta.json 초안(realHeightM은 null)을 만들어. 대상: ../final/pro-cv-finalproject-cv-09/viewer/asset/의 동물 자산만(pikachu, nemo, grok 제외).
2) 배경 줄이기: .splat(200만~370만)을 중요도(불투명도×부피, 화면 기여 근사) 상위 N(25만/50만/100만)으로 줄이고, 줄이기 전후를 같은 시점에서 렌더한 PNG를 나란히 저장해 직접 비교해.
3) floater 필터: 알파·밀도 임계값별로 오브젝트 PNG를 만들어 추천값을 표로.
결과와 추천값을 tools/assets/REPORT.md에 써.
```

### E2. 경로·장면 모듈 (`Packages/ScenePath/`, Swift Package, 기기 불필요)
```
CLAUDE.md와 docs/SPLATV_SPEC.md 3·4절을 읽어. 메인 세션 파일은 읽기만 하고 고치지 마. 너는 Packages/ScenePath/만 쓴다.
1) 웹 bezier-math.js(Natural Cubic Spline)와 object-animator.js의 진행 방향 회전(yaw = atan2(dx,dz) - π/2)을 Swift로 옮기고, 호 길이 기준 일정 속도 재생을 넣어.
2) 웹 *_path.json 읽기, 그리고 visionOS용 장면 JSON(오브젝트 파일, 실제 크기, 배치 변환, 경로, 재생 설정) 스키마와 읽기/쓰기. 웹 Scene Composer와 서로 읽을 수 있게 변환 규칙을 문서로.
3) 손으로 그린 점 시퀀스(잡음 있음) → 단순화(Douglas-Peucker) → 스플라인 변환.
swift test로 단위 테스트를 돌려 통과시키고, 결과를 Packages/ScenePath/README.md에 써.
```
