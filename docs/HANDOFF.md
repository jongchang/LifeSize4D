# HANDOFF — 지금 어디까지 했나

- 마지막 갱신: 2026-12-11 (이슈 #94 — 교차 리뷰 🟡 3건: 프레임 CSV의 `t`·GPU 시간·적용된 품질을 그 행 프레임의 값으로 고침. 빌드·단위 테스트만, iPhone 미확인 → 'iPhone 기록 확인 (이슈 #94)'. 그 전: PR #90\~#93을 아래부터 차례로 squash 머지해 #85·#87·#88이 닫힘. 쌓은 PR을 맞추는 순서를 `CLAUDE.md` '쌓은 PR'에 적음. 그 전: PR #90\~#93 Codex 교차 리뷰 🔴 5건 고침, 🟡 3건은 #94. 그 전: 이슈 #88 iPhone 확인 끝 → `docs/evidence/issue-88/`, M 기본 0.75 / 30. 이전 2026-12-10: 이슈 #88 — 렌더 품질 후보 T2 2D Mip 필터·T1 접평면 투영·T5 splat 바닥 그림자. 모두 기본 끔, 맥 확인, iPhone 확인 중. 근접에서 M이 무거워 렌더 배율·프레임 상한 스위치 추가, R1↔M 전환 뒤 ARKit 프레임 멈춤은 #92에서 고쳐 합침 — 1차(같은 설정 run)는 iPhone에서 효과 없음, 2차(같은 ARKit 설정 + 단계 복구)는 완전 멈춤 없음·`pause` 후 `run`이 0.4초에 되살림, 3차(바로 `pause` 후 `run`, 펭귄 제자리)는 iPhone에서 한 번 0.47초에 되살림. 소유자 확인 1\~4번: Splat shape 그림자가 Round보다 나음, R1 Floor shadow는 안 보임, Mip·Tangent·팝핑은 차이 없음. Release(디버거 없음)에서 M 1 / 60은 42초 만에 발열 serious, 같은 자리 GPU가 식었을 때의 약 1.7배 → 'iPhone 렌더 품질 확인'. 이전 2026-12-08: 이슈 #87 1차 — iPhone 앱에 우리 Metal 렌더러 모드 'M Metal' 추가. **iPhone에서 펭귄이 바닥에 서서 걷고 의자에 가려지는 것을 확인(2026-12-09)** → 'iPhone Metal 확인'. 이슈 #85 S2 — iPhone 앱에 매 프레임 4D 갱신과 정렬 시험 추가. **RealityKit 제자리 갱신(A)으로 펭귄이 걷고 정렬도 따라오는 것을 확인** → `docs/evidence/issue-85/`. 이슈 #85 S1 — iPhone AR 앱 `AppiOS/` 추가. iPhone에서 펭귄이 보이는 것까지 확인, 나머지는 아래 'iPhone 확인 순서'. 이전 이슈 #84 — 'RealityKit은 정적 버퍼만 지원' 주장 정정: README에서 삭제, DESIGN 1절·11절 등에 정정 메모. RealityKit 경로는 미시험 → 이슈 #85. 이전 이슈 #82 — README를 4dgs `AGENTS.md` 공통 규칙 14에 맞춤: '빌드 및 검증' → '검증 방법', 실행 명령은 아래 '실행 방법'으로, 서명·권리 문장 정리. 이슈 #80 — README 정보 위계·핵심 검증 결과 표·실기/비기기 검증 경계·기여 범위 개편; 이전 이슈 #56 R3-8 **v1.0.0 기기 검증판** 정리, Release 링크(#70), README 시각 자료(#72), 문서 동기화·보강·렌더링 수정(#74·#76·#78). 기기는 2026-12-02 반납(D84). 반납 뒤 바꾼 것(#49\~#52·#48·#39·#66)은 각 항목의 비기기 환경(단위 테스트·Mac 하네스·시뮬레이터·Python 테스트)까지 확인했고, 기기에서만 보이는 것은 아래 '기기 미확인' 목록에 모았다)
- 작성 모델: Opus 5.5 · Gemini (이전: Fable 5.2, 11-17)

## 기기 상태
- Vision Pro: **반납됨**(2026-12-02, D84). 실기 확인은 2026-12-01 저녁 \~ 12-02 새벽(visionOS 27.0.1, `RealityDevice14,1`). 원자료는 git 밖 `out/device-2026-12-01/`·`out/captures/`(107개) — **다시 만들 수 없으니 읽기만**. 저장소 요약은 `docs/evidence/device-2026-12-01/`. 다시 대여하면 아래 '기기 미확인' 목록부터.
- 기기 모델: MQL83LL/A(2024 첫 모델), **M2 8코어 CPU · 10코어 GPU, 16 GB** → 예산은 DESIGN.md 9절(처음엔 맥 수치의 3\~4배로 가정 → 2026-12-01 기기 실측으로 교체, 9절 '기기 실측').

## 현재 상태 — v1.0.0 기기 검증판 (2026-12-05)
2D 웹 뷰어의 4DGS(`.splatv`)를 Vision Pro의 실제 방에 1:1 크기로 띄운 앱. v1.0.0 = 기기 확인(12-01\~02) + 반납 뒤 그 결과로 고친 것(3차 이슈, R3).
- **릴리스(2026-12-05)**: annotated tag `v1.0.0` → `fbb7b82`(PR #69 머지), [GitHub Release 'v1.0.0 — 기기 검증판'](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)(비공개 저장소). 첨부: `represent_1.mp4`(데모 메인, 24초, 134 MB)·`represent_2.mp4`(서브, 44초, 249 MB) — 원본은 `out/captures/`, 반납 전 빌드로 찍어 #49\~#52는 영상에 없다. Release 본문은 PR #69 본문의 초안 + '데모 영상' 절. README 맨 위 대표 사진은 `docs/media/hero_penguin_room.jpg`(원본 `out/captures/r1_hero_1.PNG`, sRGB로 변환해 1600×900으로 줄이고, JPEG에는 영상 부호화 세그먼트(DQT·DHT·SOF0·SOS)만 남김 — 색 프로필·주석·EXIF 없음, 이슈 #72) — 클릭하면 Release로 간다. '7대 실공간 과제' 아래 사진: 가림 끔/켬 한 쌍(`r2_1_Room mesh occlusion_off/on.PNG`의 의자 부분)과 접지 45°(`r1_side45.PNG`, 위쪽 창 잘라 냄), 같은 처리. README '데모 영상'은 GitHub 첨부(user-attachments, PR #73 코멘트에 사용자가 올림)라 README 안에서 재생된다: 메인 `ee3c10fe…`(1080p, H.264 2-pass 3 Mbps, 9.0 MB) · 서브 `a0a366f2…`(720p, 1.6 Mbps, 8.8 MB), 소리·메타데이터 없음, 일반 범위(BT.709). 무료 요금제 첨부 한도 10 MB에 맞춤. 로컬 사본은 작업 폴더 `out/readme-video/`(git 제외).

**기기에서 확인한 것**(자세한 상태는 아래 '기기 확인 순서'의 표시, 숫자는 '측정값'):
- G2·G3 통과: layered 양안·포비에이션·90 Hz, `planeDetection` 바닥 접지, `penguin_walk` `realHeightM = 1.0 m`를 1:1로 확정(줄자 약 1.1 m, D84 ①).
- G4 대부분 통과: 방 메시 가림·접촉 그림자·손 앞뒤 가림. 뒤에 방 메시가 없는 곳에서 깊이 0 픽셀이 블록으로 빠지는 합성기 한계를 발견 → #49·#50.
- 색감·방 조명 자동 색, 추적 보류(카메라 가림으로 생긴 보류는 모두 `noAnchor`, 회복 8회 모두 X/Z·yaw 유지. 세션 끝의 미회복 1건은 별도) → 첫 회복에서 바닥 높이 튐 발견 → #51. 두 점 정합(재지정 2.3\~2.9 cm, 재실행 기준선 차 −3.5\~+2.8 cm), 원안 잔상, 깊이 단계 A/B/C 프레임 측정.

**반납 뒤 바꾼 것(R3)** — 모두 기기 미확인:

| 이슈 | PR | 무엇 | 확인한 방법 |
| --- | --- | --- | --- |
| #49 | #57 | splat 깊이 단계 기본 켬 | 기기 프레임 CSV 11개를 근거로 정함, 시뮬레이터 기본값 |
| #50 | #58 | Edge depth: 색이 칠해진 픽셀에 깊이 | 하네스 7조건(끔 바이트 동일, 켬 '색 있는데 깊이 0' 0 px), 단위 테스트 8개. 시뮬레이터는 지원 안 됨 |
| #51 | #59 | 회복 직후 바닥 높이 튐 보류(10 cm·1.5 s) | 기기 값(0.669 m × 109프레임) 재현 단위 테스트 |
| #52 | #60 | Head ray 확정을 몰입 공간 핀치로도 | 단위 테스트(`pinchAim`), `LS4D_MARKS` 회귀 |
| #48 | #62 | 추적 제한 중 복원 시 '위치는 회복 때 반영' 안내 | 시뮬레이터 `LS4D_TRACKING_TEST=4` + `restore@5` |
| #39 | #65 | `registration.csv` 헤더가 바뀌면 새 파일로 | 단위 테스트, 시뮬레이터 Documents |
| #66 | #67 | 줄자 CSV 검사·요약 표 머리글 | Python 테스트 |
| #53·#54·#55 | #61·#63·#64 | 기기 증거·그래프, 문서 정정, README(D83 서사) | 문서 대조 |

**기기 미확인 목록**(다시 대여하면 이 순서로. 각 번호는 아래 '기기 확인 순서'):
0. **#49 깊이 단계 기본 켬**(1번 G2): 설정을 바꾸지 않은 1.0.0 빌드로 실행했을 때 Debug 'Splat depth pass'가 켜져 있고 1.5초 로그가 `depthPass on`, 프레임 CSV 헤더가 `depthPass=true`이며 90 Hz가 유지되는가. 기기에서 깊이 켬을 측정한 것(Block 2)은 Debug에서 켠 상태였다.
1. **#50 Edge depth**: 뒤에 방 메시가 없는 곳에서 블록 깨짐이 사라지는가(1.5초 로그 `edgeDepth on`인지 `on, skipped …`인지 함께), 기기 Metal이 별도 stencil8 + memoryless + rate map + layered를 받는가, 흐린 테두리가 손을 가리는 범위가 커진 것이 보이는가. 문제가 생기면 Debug에서 끄거나 `LS4D_EDGE_DEPTH=0`.
2. **#51 회복 바닥**(8번 '[미확인] 회복 직후 바닥 높이 보류'): 카메라 가림 회복 직후 바닥 높이가 10 cm 넘게 바뀌면 `floor: deferring recovery height …` 한 줄이 찍히고, 1.5초 안정될 때까지 펭귄 높이가 그대로인가. ±3 cm 변화는 바로 따라가는가.
3. **#52 Head ray 핀치**(11-2번): 핀치 한 번 = 점 하나인가, 점이 흰 조준점과 맞는가, 창의 'Mark here'를 누를 때 점이 두 번 찍히지 않는가.
4. **#41·#39·#48 추적 제한 중 창 조작·복원 순서·복원 안내**(8번 하위 항목). 배치(X/Z·yaw·원안 ↔ 수정안) 확인이고, 바닥 높이는 2번(#51)에서 따로 본다.
5. **#39 CSV 회전**: 앱을 업데이트한 뒤 Documents가 유지되고, 헤더가 바뀌면 `registration-<UTC시각>.csv`로 이어 쓰는가.
6. **#23 몰입 공간 다시 열기**(10번, `needs-device`).
7. 그 밖 '기기 확인 순서'의 미확인: 3번 깊이 단계 켬/끔 떨림 비교, 4번 'Reset color', 5번 'Original ↔ Revision' 반복 전환·`compare:` 로그, 6번 'Open immersive space' 복구, 9번 최소 앞 거리. 건너뛴 것(사용자 판단): 11번 5단계 줄자 실측, 12번 손 관절 기록.

**후속 후보**: 교차 리뷰에서 🟡(보류)로 남긴 6건 — 로그 보강(바닥 보류의 끝, Head ray 핀치·버튼 구분, 회전된 CSV 이름), 보류 직전 평면이 잠깐 사라진 경우, 몰입 공간이 닫힐 때 남은 복원 요청, 한 열 줄자 CSV의 끝 쉼표 → 이슈 #68(`on-hold`). 기기를 다시 대여하기 전에 1·3번 로그를 넣어 두면 위 2·3번 확인이 빨라진다.

## 사용자 작업 (Claude가 고치지 않는 것: 서명·기기·런타임)
- ~~visionOS 27.x 시뮬레이터 런타임 설치~~ → 완료(27.2, 2026-11-18 확인).
- **서명·번들 ID**: 소유자 개인 Apple Developer 계정의 자동 서명(`CODE_SIGN_STYLE = Automatic`, Team ID는 `project.pbxproj`에 있음 — 정상, 4dgs `AGENTS.md` 공통 규칙 13). 번들 ID는 지금 임시 `com.example.LifeSize4D`이고, 출시를 준비할 때 정식 값으로 정한다(D91). 그때 아래 시뮬레이터 명령의 `simctl launch … com.example.LifeSize4D`도 같이 바꾼다.
- **자산별 `realHeightM` 정하기**: `App/LifeSize4D/Assets/*.meta.json`. **penguin_walk는 1.0 m를 1:1로 확정**(D84 ①, 기기 줄자 약 1.1 m — 0.5\~99.5 백분위 높이라 보이는 윗끝이 더 높음, 추론). 다른 자산은 아직 `null`(앱은 1.0 m로 대체)이고 `suggestedRealHeightM`에 제안값·근거만 있다.
- 서명 관련 오류: 없음(2026-11-18·12-01 기기 빌드·실행 때 보고 없음).

## 현재 게이트
- 통과: **G0**(DESIGN.md) · **G1**(기준 vs Metal PSNR 62\~69 dB, 축 확정) · **G2s**(2.5 시뮬레이터에서 몰입 공간에 재생, 캡처·로그) · **G3s**(가짜 바닥 + realHeightM + 모든 t 접지, 숫자 로그)
- **G2s-27 통과(2026-11-18)**: 27.0 대상 빌드를 **27.2 시뮬레이터**에서 실행. 처음엔 몰입 공간을 열자마자 프로세스가 중단됐다 — `Layer configuration not supported … Code=-18 {foveation_enabled=false}`. SDK `cp_error.h` 116\~119행: `-18 = unsupported_render_quality`, **render quality는 포비에이션이 켜져 있어야 한다**. 시뮬레이터는 포비에이션을 지원하지 않는데 26+ 분기가 `maxRenderQuality`를 설정했기 때문. 수정: 포비에이션이 켜졌을 때만 `maxRenderQuality`(`LifeSize4DApp.swift`)와 프레임별 `renderQuality`(`FrameRenderer.swift`)를 설정. 수정 뒤 정상 재생(`out/g2s27/shot1.png`·`shot2.png` — 자세가 달라 재생 확인, 펭귄이 바로 섬), 로그 `out/g2s27/console_sim27.log`.
  - 이걸로 실제로 실행해 본 것: `queryDrawables()` 분기, **layered 레이아웃**(27.2 시뮬레이터는 layout 2 = layered, 뷰 1개 — 2.5는 dedicated였음), 26+ 분기의 `#available` 처리.
  - 기기에서는 포비에이션이 켜지므로 원래 코드도 중단되지 않았을 것(가정). 다만 설정에서 포비에이션을 끄면 기기에서도 같은 중단이 났을 것 → 이제 안전.
- **E2 경로·장면 모듈 완료(2026-11-18, 기기 불필요, 사용자 승인)**: `Packages/ScenePath/`(순수 Swift) — 광선–바닥 교점·원기둥 고르기·제스처 상태 기계(탭/끌기, 바닥 이동, 두 손 요·크기, 시간 문지르기)·손 경로(RDP → 구심 Catmull–Rom → 1 cm 호 길이 표 → 급커브 평활)·따라 걷기·웹 경로/장면 읽기·쓰기·장면 JSON v1. `swift test` **45개 통과**, visionOS 27 대상 타입 검사 통과, 경고 0. 웹 곡선은 웹 원본 JS를 node로 돌린 기준값과 오차 2e-6 이하. **앱에는 아직 연결 안 함**(README 8절). 결정·측정: `Packages/ScenePath/README.md`.
  - **새 사실**: 자산 8개 중 6개가 파일 안에서 몸이 움직인다(penguin_walk: 1.0 m 기준 한 주기에 앞 259 mm · 옆 −53 mm). → 따라 걷기는 파일 속 진행을 빼고 경로 진행으로 바꾸는 방식으로 결정(INTERACTION 6.3 갱신). bear2는 **뒤로** 105 mm → 정면 축 재확인 필요.
  - **새 사실**: 웹은 경로 편집기에 자연 3차 스플라인을 그리지만 오브젝트는 균등 Catmull–Rom으로 움직인다(같은 경로에서 최대 57.6 mm 차이). 가져온 웹 경로는 이동 곡선을 쓴다.
- **G2 진행 중 — 첫 기기 실행(2026-11-18 저녁, 사용자 확인)**: Xcode에서 기기에 빌드·실행, 책상 앞에서 거리를 줄여 **펭귄이 보이는 것까지 확인**. 서명 오류 보고 없음. 남은 것: 두 눈 상 일치, 머리 움직일 때 떨림, 콘솔 `layer:`·`ARKit support:`·`placement:`·`frame` 줄, 버튼·슬라이더 동작(`(re-placed)` 줄).
- **배치 거리 조절 추가(2026-11-18, 사용자 요청)**: 책상 앞(앞이 벽)에서는 기본 1.5 m 자리가 벽 너머라 방 메시 가림에 가려 안 보였다. 창에 **Distance 슬라이더**(0.5\~3.0 m, 끌면 처음 정한 방향을 따라 앞뒤로 이동)와 **Place in front of me** 버튼(지금 보는 방향으로 다시 놓기)을 추가. `LS4D_DISTANCE`는 이제 이 슬라이더의 시작값. 27.2 시뮬레이터에서 `LS4D_DISTANCE=3`·`0.7`로 `placement: … distance 3.00 m / 0.70 m` 로그와 슬라이더 표시값 확인(`out/placement/`). **버튼·슬라이더를 눌러 보는 확인은 못 함**(시뮬레이터 제어 도구가 visionOS 시뮬레이터에 탭을 못 보냄: `hid digitizer not vended`) → 기기에서 확인.
- **색감 조절 추가(2026-11-30, 이슈 #1)**: 펭귄이 방 조명과 따로 놀아 형광처럼 보이는 문제(사용자 관찰 11-19). 창에 **Exposure**(−2\~+1 EV) · **Temperature**(−1\~+1, + = 따뜻하게) · **Saturation**(×0\~2) 슬라이더와 **Reset color** 버튼. splat 색에만 적용(알파·깊이·그림자·격자는 그대로). 기본값이면 바꾸기 전과 바이트까지 같은 영상(하네스 4조건 PSNR inf). 결정·실측: DESIGN.md 4절 '색감 조절'. **기기에서 방 조명에 맞춘 전후 사진은 아직** → 아래 '기기 확인 순서' 4.
- **배치 편집·원안 ↔ 수정안(2026-11-30, 이슈 #2, PR #7 머지)**: 창에 Distance·X·Z(±1.5 m, 배치할 때 보던 방향 기준: X + = 오른쪽, Z + = 내 쪽)·Yaw(±180°) 슬라이더, Save original·Save revision·Original ↔ Revision 버튼. 전환은 배치값만 바꾼다(t·일시정지 그대로). 계산은 `Renderer/Sources/SplatCore/Placement.swift`(테스트 14개), 결정은 DESIGN.md 6절 '배치 편집과 원안 ↔ 수정안'. 27.2 시뮬레이터에서 시험 훅 `LS4D_COMPARE_TEST=4`로 4초마다 전환 5회: 창 표시값·`Showing:`이 바뀌고, 오브젝트가 x 0 ↔ 0.6 m로 옮겨지며, 전환 로그 → 새 배치 첫 프레임 16\~71 ms, t는 이어짐(`docs/evidence/issue-2/`). **슬라이더·버튼을 손으로 눌러 보는 확인은 못 함**(시뮬레이터가 자동화 탭을 안 받음) → 기기 확인 순서 5번.
- **촬영 모드 창(2026-11-30, 이슈 #3)**: 영상에 개발용 스위치 목록이 보이면 미완성처럼 읽혀서, 창에는 **Pause · t · 배치(Distance·X·Z·Yaw, Place in front of me, 원안/수정안) · 색감**만 두고 나머지(Immersive space 토글, 깊이 단계·가림·그림자·솔리드·격자·와이어프레임, Render quality, 상태 줄)는 접힌 **Debug** 안으로 옮김(기능 그대로). 27.2 시뮬레이터 캡처에서 창 높이 약 1,330 → 1,005 px(약 25% 짧음, 펼치면 약 1,415 px. 3840×2160 화면, 캡처를 확대해 눈으로 읽은 값 ±10 px) — `docs/evidence/issue-3/`. 폭은 520 pt 그대로(원안/수정안 버튼 3개가 한 줄에 들어가야 함). 시뮬레이터는 탭을 안 받으므로 펼친 모습은 `LS4D_SHOW_DEBUG=1`로 확인. 몰입 공간이 닫혀 있으면(Debug에서 끔, 또는 열기 실패) 창 맨 위에 **Open immersive space** 버튼이 보인다. **Debug를 손으로 펼치고 접는 확인은 못 함** → 기기 확인 순서 6번.
- **프레임별 CSV(2026-12-01, 이슈 #4, PR #25)**: `LS4D_CSV=1`이면 앱 Documents에 `frames-<시작시각>-<번호>.csv` — drawable(= command buffer)마다 한 행: frameID·drawableIndex·target·commandBufferID·intervalMs·sortMs·encodeMs·gpuStartS·gpuEndS·splats·trackingState·t·thermalState. 첫 줄 `# build=…,depthPass=…,quality=…,foveation=…,layout=…,views=…,segment=…`. 깊이 단계나 (포비에이션 켬일 때) quality가 바뀌면 기록을 멈추고 45프레임 그대로면 새 파일, `LS4D_CSV_FRAMES=N`이면 파일마다 N프레임. 열 이름은 Codex의 `tools/analyze_frames.py`(PR #19)와 같고, 27.2 시뮬레이터 300프레임 CSV를 그 스크립트가 그대로 읽음(p50/p95 16.67 ms, GPU 행 300/300) — `docs/evidence/issue-4/`. 함께 **1.5초 로그의 간격 평균 분모를 고침**: 첫 구간 뒤에도 89로 나눠 60 Hz에서 16.85 ms로 나왔다(측정값 표의 예전 값). 결정: DESIGN.md 9절 '프레임별 CSV'. **기기 측정(깊이 단계 끔/켬 × 300 × 3)은 아직** → 기기 확인 순서 7번.
- **추적이 제한될 때 배치 보류(2026-12-01, 이슈 #10, PR #34)**: 머리 추적을 `tracked / limited / noAnchor / notSupported`로 나눠, 배치(첫 배치·'Place in front of me')는 `tracked`(위치·방향 모두 추적)와 `notSupported`(world tracking 없음, 예전 동작)에서만 확정한다. 제한 중 요청은 보류하고 마지막 유효 배치를 유지, 회복되면 처리(로그 `placement: request held …` → `tracking: tracked` → `placement: tracking recovered …` → `placement: … (re-placed after tracking recovered)`). 가짜 바닥 높이도 추적된 머리 위치로만 정한다. 창의 'Place in front of me' 아래에 `Tracking: …` 줄. 판단은 `SplatCore/PlacementHold.swift`(테스트 9개), 앱 쪽은 `TrackingHold.swift`. 27.2 시뮬레이터에서 시험 경로 `LS4D_TRACKING_TEST=4`로 보류 → 회복 3주기(8·16·24초 = frame 481·960·1440에 다시 배치), 창 캡처 — `docs/evidence/issue-10/`. 결정: DESIGN.md 6절 '추적이 제한될 때'. **기기에서 카메라를 가려 재현하는 확인은 아직** → 기기 확인 순서 8번.
- **배치 최소 앞 거리(2026-12-01, 이슈 #22, PR #35)**: 전에는 Distance만 ≥ 0.1 m로 보정한 뒤 Z를 빼서, 창에서 고를 수 있는 값만으로 오브젝트가 발밑(Distance 1.5 · Z +1.5)이나 1 m 뒤(0.5 · +1.5)에 놓였다. **사용자 결정(2026-12-01): 앞에만 두고 최종 앞 거리(Distance − Z)를 0.5 m(Distance 슬라이더 최솟값) 이상으로 묶는다.** X·Yaw는 묶지 않는다. 묶이면 창의 Z 아래에 `Too close: stays 0.50 m in front`. 계산은 `SplatCore/Placement.swift`(`forwardDistanceM`·`isForwardDistanceClamped`), 테스트 5개(원점·회전 anchor × Distance·Z·X 끝값, 다시 놓기). 순수 계산이라 시뮬레이터 실행은 생략. 기기 확인 9번. 같은 PR에 **이슈 #23(시스템이 몰입 공간을 닫은 뒤 다시 열기) 기기 재현 절차** — 기기 확인 10번, 코드는 재현 뒤.
- **바닥 표시점 정합 — 저장·다시 열기(2026-12-01, 이슈 #11, PR #36)**: 바닥 테이프 표시점 A(원점)·B(방향점)로 로컬 좌표계를 정하고, 배치(기준 자세 + 창 값 + 원안·수정안)·t·색감을 그 좌표계 기준으로 `Documents/layout.lifesize4d.json`에 저장. 다시 연 뒤 A·B를 지정하고 'Restore layout'이면 같은 물리 자리에 복원. 창에 접힌 **Floor marks**(입력 Pinch / Head ray, Mark floor points, Save layout, Restore layout, Show marks). 지정마다 `registration:` 로그와 `Documents/registration.csv`(직전 지정 대비 편차 cm·°, 저장 때 기준선과의 차, 광선 원점 ↔ 머리). 바닥에 빨강(A)·초록(B)·청록(배치점) 점. 계산·형식은 새 패키지 `Packages/SpaceModel`(테스트 27개), 결정·오차 모델: DESIGN.md 6절 '바닥 표시점'. 27.2 시뮬레이터 시험 훅 `LS4D_MARKS`로 저장 → 재실행 → 20° 회전 + 0.3 m 옮긴 표시점으로 복원: 기대값과 0.38 mm 이내 — `docs/evidence/issue-11/`. **핀치 광선과 실제 바닥의 교점, 줄자로 잰 복원 오차 5회는 기기에서만** → 기기 확인 순서 11번.
- **복원하면 보류된 배치 요청을 버림(2026-12-01, 이슈 #39 앞 건, 사용자 결정)**: 추적 제한 중 보류된 'Place in front of me'는 'Restore layout'이 적용되는 프레임에 지우고 로그 `placement: held request dropped, the restored layout stays …`. 회복해도 다시 놓지 않는다. `SplatCore/PlacementHold.swift`(`acceptRestoredPlacement`, 테스트 4개), 시뮬레이터 확인 `docs/evidence/issue-39/`. #39의 다른 건(registration.csv 헤더)은 기기 확인 결과를 보고 정한다.
- **손 관절 기록(2026-12-01, 이슈 #13 선택, PR #40)**: 창 Debug 안 **Hand joint log** — 조명·반지·소매 태그, Start/Stop, 행 수. Start하면 기록하는 동안만 쓰는 `ARKitSession` + `HandTrackingProvider`로 손 업데이트마다 `Documents/hands-<시각>-<태그>.csv` 한 행(손 앵커 방 자세 + 관절 27개 앵커 좌표·추적 여부, 119열). 서식 `SplatCore/HandJointTelemetry.swift`(테스트 6개), 결정: DESIGN.md 9절 '손 관절 기록'. 27.2 시뮬레이터: `JointName.allCases` 27개 이름·순서가 CSV 열과 일치, 손 추적 미지원이라 기록 안 함 — `docs/evidence/issue-13/`. **실제 기록은 기기에서만** → 기기 확인 순서 12번.
- **G2·G3·G4 기기 확인(2026-12-01\~02)**: G2·G3 통과, G4 대부분 통과(떨림 비교만 미확인) — 아래 '기기 확인 순서' 1\~3번, 위 '현재 상태'.
- 막힌 것: 없음.
- **원안 위치 반투명 잔상(2026-12-01, 이슈 #9, PR #33)**: 창의 배치 영역에 **Ghost at original** 토글(원안을 저장해야 켜짐). 켜면 저장한 원안 자리에 같은 자산을 같은 t·색감으로 **30% 레이어**로 그린다(원안을 보는 중이면 숨김). 처음 계획한 'splat 알파 ×0.3'은 잔상이 거의 불투명(쌓인 알파 중앙값 0.996)이라, 사람이 정한 대로 '잔상 splat을 먼저 그리고 화면 전체 ×0.3'으로 바꿨다 → 중앙값 0.300. 정렬은 한 번만 하고 CPU에서 [보통 | 레이어]로 나눈다(셰이더 분기는 잔상이 없을 때도 영상을 바이트 단위로 바꿔서 쓰지 않음). 잔상은 깊이를 쓰지 않고(1.0.0부터 Edge depth(#50)가 켜진 패스에서는 깊이가 비어 있는 잔상 픽셀에 잔상 무게중심의 시점 깊이를 채운다 — 잔상 레이어 자체는 그대로 깊이를 쓰지 않음), 바닥 데칼은 잔상 아래에 깔린다. 끄면 바꾸기 전과 바이트 동일(하네스 5조건). 한계: 잔상은 늘 수정안 뒤에 깔린다(수정안이 더 뒤에 있으면 앞뒤가 틀림). 켜면 GPU +2.0 ms(맥 1920² × 2뷰). 결정: DESIGN.md 6절 '원안 잔상', 증거 `docs/evidence/issue-9/`. 27.2 시뮬레이터(`LS4D_TEST_BOX=1 LS4D_OFFSET_X=0.6 LS4D_COMPARE_TEST=4 LS4D_GHOST=1`)에서 4초마다 전환 6회: 수정안이면 `placement: … | ghost (0.00, -1.50)`·그린 splat 120,182개이고, 원안이면 `ghost off`·60,091개. 캡처에서 잔상 너머로 소파·바닥이 비친다(`docs/evidence/issue-9/sim27_ghost_crop.png`·`sim27_console.log`). 시뮬레이터 정렬 0.33 → 0.9\~1.5 ms. **토글을 손으로 누르는 확인과 기기 사진은 아직** → 기기 확인 순서 13.
- **기기에서 처음 실행된 것(2026-12-01)**: 포비에이션 켬 상태의 `renderQuality`(0.50), 뷰 2개 layered 스테레오, 실제 ARKit 평면·방 메시·손 가림, 90 Hz. `surfaceClassification` 값은 로그로 따로 확인하지 않았다.
- **깊이 단계 해석적 컬링(2026-12-01, 이슈 #5, PR #37)**: 깊이 단계에서 α < τ인 splat은 버리고, 남는 쿼드를 r ≤ √ln(α/τ) + 0.05로 줄인다(색 경로 그대로). Debug **Depth pass culling**(깊이 단계가 켜졌을 때만) 또는 `LS4D_DEPTH_CULL=1`, 기본 꺼짐. 맥: GPU 4.70 → 3.30 ms(깊이 단계 2.04 → 0.64 ms). 색 바이트 동일, 깊이는 쓴 픽셀의 0.02\~0.24%만 다름(임계값 반올림). 프레임 CSV 헤더 끝에 `depthCull`. 결정: DESIGN.md 5절 '해석적 컬링', 증거 `docs/evidence/issue-5/`. **기기 A/B/C 측정은 아직** → 기기 확인 순서 14.
- **방 조명에 맞춘 자동 노출·색온도(2026-12-01, 이슈 #15, PR #38)**: 창의 색감 영역에 **Auto (room light)**(기본 끔). 켜면 그 순간의 방을 기준으로, 방 조명이 바뀐 만큼 EV([−2, +1])·색온도([−1, 1])를 수동 슬라이더 값에 더한다(1 s 평활). ARKit `EnvironmentLightEstimationProvider`의 환경 cube 텍스처를 GPU로 평균한다(입체각 가중). Debug 'Use this room as reference'로 기준을 다시 잡는다. 로그 `room light: mean P3 … | auto … EV`. 맥 단위 테스트 16개, 하네스는 main과 바이트 동일. 27.2 시뮬레이터(`LS4D_AUTO_LIGHT=1`): `ARKit support: … light=false`, 창에 'Room light estimation is not available here', 수동 슬라이더는 그대로(`docs/evidence/issue-15/`). 결정·가정: DESIGN.md 4절 '방 조명'. **실제 추정값·인증·텍스처는 기기에서만 확인 가능** → 기기 확인 순서 15.

- **splat 깊이 단계 기본 켬(2026-12-05, 이슈 #49, D84)**: `RenderSettings.splatDepthPass` 기본값을 `true`로 바꿨다. 끄려면 Debug 'Splat depth pass'나 `LS4D_DEPTH_PASS=0`. 근거는 기기 프레임 CSV 11개(Release, 60,091개, 90 Hz). 간격 p95는 11.11 ms였고, GPU p95는 끔 7.51\~7.60 ms, 켬 7.93\~8.90 ms였다. ×3\~4 보수 가정은 비관적이었다. 끄면 방 메시가 없는 곳에서 합성기가 깊이 0 픽셀을 블록으로 버린다(기기 결과 2-4절). 결정은 DESIGN.md 9절 '기기 실측'. 하네스는 원래 깊이 켬이 기본이라 출력이 같다. 'Depth pass culling'은 그대로 기본 끔이고, 이제 처음부터 누를 수 있다. 27.2 시뮬레이터(`LS4D_SHOW_DEBUG=1`): 실행 직후 'Splat depth pass' 켬·'Depth pass culling' 활성, 로그 `depthPass on` — `docs/evidence/issue-49/`.
- **색이 칠해진 픽셀의 깊이 — 흐린 테두리·잔상(2026-12-05, 이슈 #50)**: 기기에서 펭귄 뒤에 방 메시가 없으면 테두리가 블록으로 깎였다. 깊이 단계(α ≥ 0.35)와 방 메시가 깊이를 쓰지 않은 픽셀이 깊이 0으로 남아, 합성기가 버린 것으로 본다.
  - 이제 **Edge depth**(기본 켬, Debug 토글, `LS4D_EDGE_DEPTH=0`으로 끔, 하네스 `--edge-depth`)가 패스 끝에서 그런 픽셀만 채운다. 대상은 알파 > 1/255인데 깊이가 없는 픽셀이고, 값은 오브젝트 무게중심의 시점 깊이다(잔상 픽셀은 잔상 무게중심).
  - 어떤 픽셀에 이미 깊이가 있는지는 memoryless stencil8로 표시한다. 그래서 이미 깊이가 있는 픽셀(방 메시, 깊이 단계)은 그대로이고, 손 가림 실루엣도 그대로다.
  - 하네스(penguin_walk, 7조건):
    - 끄면 origin/main과 39개 파일 바이트 동일.
    - 켜면 '색 있는데 깊이 0' 0 px이다(켜기 전 잔상 조건 52%). 원래 깊이는 바뀌지 않았다.
    - 색은 데칼 6 px만 half 한 단계 다르고 나머지는 같다.
  - 비용(맥 1920² × 2뷰): GPU +0.02\~0.07 ms, 잔상이 있으면 +0.17\~0.20 ms.
  - 1.5초 로그의 `edgeDepth`는 실제로 채운 패스를 본다. 켰는데 스텐실을 얻지 못한 패스가 있으면 `edgeDepth on, skipped N/M passes (<이유>)`와 `edge depth: pass skipped …` 한 줄, Debug에 'On, but some passes drew without it'(Codex 리뷰 반영).
  - 단위 테스트 8개(`EdgeDepthTests`), 검사 스크립트 `tools/check_depth_coverage.py`(테스트 6개). 결정은 DESIGN.md 5절 '색이 칠해진 픽셀의 깊이', 증거는 `docs/evidence/issue-50/`.
  - **27.2 시뮬레이터에서는 지원 안 됨**: 시뮬레이터 Metal이 depth32Float + 별도 stencil8 파이프라인을 단언으로 중단시킨다. 그래서 끔과 같은 경로로 그리고, Debug에 'Not supported here', 로그 `edge depth: not supported …`가 나온다. 앱은 정상 재생한다.
  - **기기 미확인**:
    - 실제 블록 깨짐이 사라지는지. 붙일 것: 같은 시각의 1.5초 로그 `edgeDepth …` 필드(`on`인지, `on, skipped …`인지).
    - 기기 Metal이 별도 stencil8 + memoryless + rate map + layered를 받는지(스텐실 파이프라인은 처음 켤 때 만든다. 문제가 생기면 Debug에서 끄거나 `LS4D_EDGE_DEPTH=0`).
    - 흐린 테두리가 손을 가리는 범위가 조금 커진 것이 보이는지.

## 실행 방법 (지금 상태로)
모두 맥 터미널, `~/Documents/resume_2026/4dgs/visionos-app`에서.
- G1 한 번에 재현: `zsh tools/g1_check.sh` → PSNR 3줄 + `out/g1/cmp_t000.png`·`cmp_t025.png`·`cmp_t050.png`. 기본 자산 경로는 `../final/…`이라, `../final`이 없는 워크트리에서는 앱 번들 사본을 넘긴다: `zsh tools/g1_check.sh App/LifeSize4D/Assets/penguin_walk.splatv`(README에서 옮김, #82)
- 단위 테스트: `tools/verify.sh`(셋 다) 또는 `cd Renderer && swift test` → 158개 통과 / `cd Packages/ScenePath && swift test` → 45개 통과 / `cd Packages/SpaceModel && swift test` → 32개 통과. 시뮬레이터 빌드까지: `tools/verify.sh --sim`. iPhone 앱 빌드까지(서명 없음): `--ios`. Python 도구: `python3 -m unittest discover -s tools -p 'test_*.py'` → 24개 통과
- 기기 자료 분석(Python, matplotlib 필요, 사용법 `tools/fixtures/README.md`): 프레임 `tools/analyze_frames.py`, 두 점 정합 `tools/analyze_registration.py`(줄자 오차는 `--tape-file`. 두 열 CSV면 둘째 열을 cm로 읽고, 빈 값·잘못된 값은 파일과 줄 번호로 알린다 — #66. 미측정이면 옵션을 생략), 추적 보류 시간축 `tools/plot_tracking_log.py`. 기기 결과는 `docs/evidence/device-2026-12-01/`에 이미 만들어 두었다
  - 합성 입력으로 바로 돌려 보기(README에서 옮김, #82): `python3 tools/analyze_frames.py tools/fixtures/frames-synthetic-*.csv` · `python3 tools/analyze_registration.py tools/fixtures/registration-synthetic.csv --tape-cm 1.5 2.0 1.0 2.5 1.5` · `python3 tools/plot_tracking_log.py tools/fixtures/tracking-console-synthetic.txt`. 결과는 기본으로 `out/frame-analysis/`·`out/registration-analysis/`·`out/tracking-analysis/`(`--out`으로 바꿀 수 있음)
- 파일 속 이동(보폭) 측정: `cd Renderer && swift run -c release SplatHarness --asset <x.splatv> --meta ../App/LifeSize4D/Assets/<x>.meta.json --stride` (렌더 없이 숫자만)
- Metal 하네스: `cd Renderer && swift run -c release SplatHarness --asset ../../final/pro-cv-finalproject-cv-09/viewer/asset/penguin_walk.splatv --t 0.25 --out ../out/g1/metal_t025`
  - `../final` 없이 앱 번들 사본으로: `--asset ../App/LifeSize4D/Assets/penguin_walk.splatv --meta ../App/LifeSize4D/Assets/penguin_walk.meta.json --world --extras --solid --color linear --t 0.25 --depth-cull --out ../out/preview`(README에서 옮김, #82)
  - 바닥에 세운 실제 크기 + 격자·그림자·상자 가림: `--world --extras --solid --meta ../App/LifeSize4D/Assets/penguin_walk.meta.json --real-height 1.0 --color linear`
  - 접지 숫자: `--ground`, 스테레오: `--stereo`, 성능: `--bench 300 --stereo --size 1920 --world --color linear --focal 1700`
  - 색감 조절: `--exposure 0.5 --temperature 0.5 --saturation 0.5`(배수 · −1\~1 · 배수, 기본 1 · 0 · 1)
  - 원안 잔상(이슈 #9): `--ghost-x 0.35 --ghost-z -0.3`(잔상을 world x·z로 옮김, m) `--ghost-opacity 0.3`(기본 0.3, 0이면 숨김)
  - 깊이 단계 해석적 컬링(이슈 #5): `--depth-cull`(깊이 단계에만). 원시 깊이는 `<out>_depth.f32`(float32)로도 나온다 → 컬링 켬·끔을 바이트·픽셀 단위로 비교
  - 색이 칠해진 픽셀의 깊이(이슈 #50): `--edge-depth`(기본 끔이라 하네스 기본 출력은 그대로). 검사: `python3 tools/check_depth_coverage.py <켬 out> --baselines <끔 out>`(양안이면 `_L`·`_R`를 둘 다) → '색 있는데 깊이 0'·바뀐 깊이·채운 픽셀 표, 어기면 종료 코드 1
- 앱 빌드(27.0 대상, 서명 없음): `cd App && xcodebuild -project LifeSize4D.xcodeproj -scheme LifeSize4D -configuration Debug -destination 'generic/platform=visionOS Simulator' -derivedDataPath ../build/DerivedData CODE_SIGNING_ALLOWED=NO build`
- **27.2 시뮬레이터 실행**(기본): 시뮬레이터 기기 `Apple Vision Pro`(27.2, `5D3DDA04-E68B-4950-8467-59A644F3F467`).
  1. 빌드: 위 앱 빌드 명령에서 `-destination 'platform=visionOS Simulator,id=5D3DDA04-E68B-4950-8467-59A644F3F467'`
  2. `xcrun simctl boot 5D3DDA04-E68B-4950-8467-59A644F3F467` → `xcrun simctl install 5D3DDA04-E68B-4950-8467-59A644F3F467 build/DerivedData/Build/Products/Debug-xrsimulator/LifeSize4D.app`
  3. `SIMCTL_CHILD_LS4D_DISTANCE=3 xcrun simctl launch --console-pty --terminate-running-process 5D3DDA04-E68B-4950-8467-59A644F3F467 com.example.LifeSize4D` → `layer:` 줄에 `layout … rawValue: 2 … views 1 … foveation false`, 이어서 `frame …` 줄
  4. 캡처 `xcrun simctl io 5D3DDA04-E68B-4950-8467-59A644F3F467 screenshot out/g2s27/shot.png`, 끝 `xcrun simctl shutdown 5D3DDA04-E68B-4950-8467-59A644F3F467`
  - 원안 ↔ 수정안 확인(이슈 #2): 3번 명령 앞에 `SIMCTL_CHILD_LS4D_TEST_BOX=1 SIMCTL_CHILD_LS4D_OFFSET_X=0.6 SIMCTL_CHILD_LS4D_COMPARE_TEST=4`를 붙인다 → 콘솔에 `compare: switch to …`와 `placement: variant original|revision … t … paused …`가 4초마다. 원안은 펭귄 아래 오른쪽 절반이 상자에 가려진다(오브젝트가 창 뒤라 발 근처만 보임). 상자를 완전히 벗어나게 하려면 `LS4D_OFFSET_X=1.0`(계산, 미실행).
  - 바닥 표시점 저장·복원(이슈 #11): 3번 명령 앞에 `SIMCTL_CHILD_LS4D_OFFSET_X=0.6 SIMCTL_CHILD_LS4D_YAW=30 SIMCTL_CHILD_LS4D_MARKS='0,-1,1.5,-1;0.01,-1.005,1.49,-1.01' SIMCTL_CHILD_LS4D_MARKS_ACTION=save`(표시점 x0,z0,x1,z1 — 쌍마다 지정 1회) → 콘솔 `registration:` 2줄(둘째에 `vs previous`)·`layout: saved`. 그다음 같은 명령을 `SIMCTL_CHILD_LS4D_MARKS='-0.034333,-0.947811,1.354702,-1.458700' SIMCTL_CHILD_LS4D_MARKS_ACTION=restore`로(표시점을 20° 회전 + x 0.3 m. `restore@5`면 표시점 지정 5초 뒤에 복원 — `LS4D_TRACKING_TEST=4`와 함께 쓰면 보류 중 복원, 이슈 #39) → `layout: restored … window check 0.0 mm`. 바닥 점은 시뮬레이터 카메라가 약 3 m 안쪽 바닥을 못 보므로 `LS4D_MARKS='0.9,-4.6,2.4,-4.6'`처럼 멀리 둬야 보인다. 다른 세션과 시뮬레이터가 겹치지 않게 이번엔 전용 기기 `LifeSize4D-AVP-floor`(27.2, `6E15A538-55EF-4DBB-989B-5E6D2006A5E9`)를 썼다(지울 때 `xcrun simctl delete 6E15A538-55EF-4DBB-989B-5E6D2006A5E9`).
  - 원안 잔상 확인(이슈 #9): 위 원안 ↔ 수정안 명령에 `SIMCTL_CHILD_LS4D_GHOST=1`을 더 붙인다 → 수정안일 때 원안 자리에 반투명 펭귄, `placement:` 줄에 `ghost (x, z) yaw …`, 원안일 때 `ghost off`. 펭귄이 화면 아래에 있어 머리 쪽만 보인다(가짜 바닥 −1.6 m).
  - 앱이 `immersive space opened` 직후 조용히 끝나면: `xcrun simctl spawn <id> log show --last 3m --style compact --predicate 'process == "LifeSize4D"' | grep -i "not supported\|error"`로 Compositor 오류를 찾는다(이번 -18이 이렇게 나왔다).
- **2.5 시험 실행**(구 런타임, 26 미만 분기 확인용): 위 빌드 명령에서 `-derivedDataPath ../build/DerivedData-sim25`로 바꾸고 끝에 `XROS_DEPLOYMENT_TARGET=2.5`를 붙여 빌드한 뒤:
  1. `xcrun simctl boot 2B382FBC-8B2B-4A4D-9CA7-042F3786B869` (시뮬레이터 기기 `LifeSize4D-AVP-2.5`, 이 세션에서 만듦. 지금은 꺼 둠). 화면을 보려면 `open -a Simulator`
  2. `xcrun simctl install booted build/DerivedData-sim25/Build/Products/Debug-xrsimulator/LifeSize4D.app`
  3. `SIMCTL_CHILD_LS4D_DISTANCE=3 xcrun simctl launch --console-pty booted com.example.LifeSize4D` → 콘솔에 1.5초마다 `[LifeSize4D] frame N | interval … | cpu sort … | gpu … | splats 60091/60091 | t … | floor … | head …`
  4. 캡처: `xcrun simctl io booted screenshot out/g2s/shot.png` (두 번 찍으면 자세가 달라야 함)
  5. 끝: `xcrun simctl shutdown 2B382FBC-8B2B-4A4D-9CA7-042F3786B869`
  - 통과 모습: 방 안 격자 바닥 위에 펭귄이 바로 서서 나를 보고 움직임. 예: `out/g2s/sim25_final.png`
  - 프레임 CSV(이슈 #4): 3번 명령 앞에 `SIMCTL_CHILD_LS4D_CSV=1 SIMCTL_CHILD_LS4D_CSV_FRAMES=300`을 붙인다 → 콘솔 `frame CSV: on, …/Documents/frames-<시각>-<n>.csv`·`frame CSV: file 1 …`. 꺼내기: `cp "$(xcrun simctl get_app_container 5D3DDA04-E68B-4950-8467-59A644F3F467 com.example.LifeSize4D data)"/Documents/frames-*.csv out/issue4/` (시뮬레이터가 켜져 있을 때). 요약: PR #19가 머지되면 `python3 tools/analyze_frames.py --nominal-ms 16.67 out/issue4/frames-*.csv`(matplotlib 필요, 결과 `out/frame-analysis/`)
  - 시험용 환경 변수(`SIMCTL_CHILD_` 접두어를 붙임): `LS4D_TRACKING_TEST=4`(4초마다 추적을 limited로 강제하고 그때 배치 요청 한 번 — 이슈 #10 시험 경로)·`LS4D_HAND_LOG=1`(손 관절 기록을 바로 시작, 이슈 #13), `LS4D_CSV=1`(프레임 CSV)·`LS4D_CSV_FRAMES=300`(파일마다 프레임 수, 기본 무제한), `LS4D_DISTANCE=3`(배치 거리, 기본 1.5 m), `LS4D_OFFSET_X=0.6`·`LS4D_OFFSET_Z`(m, X + = 오른쪽, Z + = 내 쪽)·`LS4D_YAW`(도) — 슬라이더 시작값, `LS4D_COMPARE_TEST=4`(오프셋 없는 자리를 원안, 시작값을 수정안으로 저장하고 4초마다 전환), `LS4D_TEST_BOX=1`(가구 대역 상자, 배치할 때의 기준 자리에 고정), `LS4D_SHOW_DEBUG=1`(창의 Debug를 펼친 채로 시작), `LS4D_GHOST=1`('Ghost at original'을 켠 채로 시작, 원안 잔상), `LS4D_DEPTH_PASS=0`(깊이 단계 끄기, 기본 켬 — 이슈 #49), `LS4D_DEPTH_CULL=1`(깊이 단계 컬링, 이슈 #5), `LS4D_EDGE_DEPTH=0`(색이 칠해진 픽셀의 깊이 끄기, 기본 켬 — 이슈 #50, 시뮬레이터는 지원 안 됨), `LS4D_AUTO_LIGHT=1`('Auto (room light)'를 켠 채로 시작, 이슈 #15), `LS4D_SOLID=0`(웹 방식 페이드), `LS4D_GRID`, `LS4D_SHADOW`, `LS4D_OCCLUSION`, `LS4D_WIREFRAME`, `LS4D_QUALITY=0.5`

## 측정값

| 항목 | 값 | 조건 |
| --- | --- | --- |
| PSNR 기준 vs Metal | 62.1 / 67.6 / 68.6 dB (t 0 / 0.25 / 0.5), 솔리드 모드 t 0: 68.7 dB | 맥 M3 Pro, penguin_walk 60,091개, 800² |
| CPU 정렬 | 평균 0.30 ms, 최대 0.40 ms | 맥 하네스, 300프레임 |
| GPU 전체 | 4.5 ms(깊이 단계 끄면 2.6 ms) | 맥, 1920² × 2뷰, 1.5 m |
| 스테레오 시차 | 25.8 px (기대 23\~25 px) | 맥 하네스, 초점 700 px, IPD 63 mm |
| 접지(penguin_walk, 솔리드) | 파일 높이 1.4931 → 1.000 m(스케일 0.6697 m/단위), 접지 오프셋 0.7518 단위 = 503.5 mm, floater 여유 29.9 mm, 발 들림 최대 29.1 mm | 61단계, 불투명도 ≥ 0.1, 0.5 백분위 |
| 시뮬레이터(2.5) | 간격 16.67 ms(60 Hz), 정렬 0.3 → 1.1\~1.9 ms, 뷰 1개, layout dedicated | Debug, 맥 위 시뮬레이터 |
| ARKit isSupported(시뮬레이터 2.5) | world = true, plane = false, mesh = false, hand = false | 로그 |
| 시뮬레이터(27.2) | 간격 16.67 ms(60 Hz; 예전 기록 16.85 ms는 로그 분모 오류, 이슈 #4), 정렬 0.3\~1.7 ms, 인코딩 0.03\~0.54 ms, layout layered(2), 뷰 1개, 포비에이션 꺼짐, 머리 (0,0,0) → `fakeBelowHead` | Debug, 2,520프레임. 시뮬레이터 GPU 값(0.2 ms)은 의미 없음 |
| ARKit isSupported(시뮬레이터 27.2) | world = true, plane = false, mesh = false, hand = false | 로그(2.5와 같음) |
| 파일 속 이동(한 주기, 1.0 m 기준) | penguin_walk 앞 +259 / 옆 −53 mm, flamingo +187, cat_rotate +214, seal +140, fluffy_fur +134, bear2 −105, bear +5, penguin_slide −15 | `--stride`, 61단계, 불투명도 ≥ 0.1 |
| 웹 곡선 차이 | 편집기(자연 3차) vs 이동(균등 CR) 최대 57.6 mm / 4.5단위 경로(1단위 = 1 m로 볼 때). 우리 경로 → 웹 내보내기 → 웹 재생 최대 6.1 mm / 4.35 m | ScenePath 테스트 |
| 색감 조절 | 기본값: 바꾸기 전과 PSNR inf(바이트 동일, t 0/0.25, gamma·linear·world). 조절값(0.5/+0.5/0.5): 알파·깊이 바이트 동일, 합성 결과 vs 선형 예측 87 dB. GPU 4.59 → 4.44 ms(기본) / 4.44 ms(조절) | 맥 하네스, 800² / 1920² × 2뷰 300프레임 |
| 방 조명 자동 색(이슈 #15) | cube 평균: 균일색 오차 < 1e-5, 면 1\~6 → 3.5, 입체각 가중·mip 선택 확인. 추정기: 1 τ 뒤 63%, 기준 대비 EV·색온도, 범위 제한(노출 −2\~+1 EV). 기기 결과는 아래 '기기 방 조명' 행 | 맥 `swift test`(AmbientLightTests 16개) |
| 시뮬레이터(27.2) 프레임 CSV | 300프레임: 간격 p50 / p95 16.67 / 16.67 ms, 1.5배(25 ms) 넘는 간격 2개(시작 직후 33.3 ms), GPU p50 / p95 0.15 / 0.27 ms(의미 없음), 정렬 0.3\~0.7 ms. 로그 평균 vs CSV 평균: 첫 구간 17.04 = 17.04 ms, 둘째 구간 16.667 ms(예전 식이면 16.854) | `LS4D_CSV=1 LS4D_CSV_FRAMES=300`, Debug, 깊이 단계 끔, `docs/evidence/issue-4/` |
| 바닥 표시점 복원(시뮬레이터 27.2) | 저장 뒤 재실행, 표시점 20° 회전 + x 0.3 m: 현재·원안·수정안 자리 차 0.38 / 0.10 / 0.38 mm(로그 반올림 한계), yaw 차 0.00°, `window check 0.0 mm`. 1 cm 어긋난 재지정: 원점 1.1 cm·방향점 1.4 cm·축 0.19°·오브젝트 0.8 cm | 시험 훅 `LS4D_MARKS`, `docs/evidence/issue-11/` |
| 원안 잔상(이슈 #9) | 끔: 바꾸기 전과 바이트 동일(5조건). 잔상 알파 중앙값: splat ×0.3 = 0.996, 레이어 ×0.3 = 0.300. GPU 4.68\~4.75 ms(끔) → 6.65\~6.70 ms(켬), 정렬 0.29\~0.31 → 0.79\~1.32 ms | 맥 하네스, 1920² × 2뷰 300프레임, 번갈아 3회 |
| 깊이 단계 컬링(이슈 #5) | GPU 4.70 → 3.30 ms(깊이 끔 2.66 ms → 깊이 단계 2.04 → 0.64 ms, −69%), 정렬 그대로. 색 바이트 동일, 깊이 13\~42 px만 다름 / 쓴 1.8만\~10만 px | 맥 하네스, 1920² × 2뷰 300프레임 번갈아 3회, penguin_walk |
| 기기(M2) 프레임 | 간격: 11개 CSV 전체(유효 간격 2,777개) p95 11.11 ms(90 Hz), 12 ms 넘는 간격 0 / 2,777. GPU p95: 조건별 300프레임 구간 3개씩 — 깊이 끔 7.51\~7.60 / 켬 7.93\~8.90 / 켬 + 컬링 7.86\~8.71 ms(전환 중 짧은 켬 구간 20·58프레임은 6.66·7.81 ms로 범위에서 뺌) | Release, penguin_walk 60,091개, Render quality 0.50, 포비에이션 켬, layered 양안. `frames-*.csv` 11개 → `docs/evidence/device-2026-12-01/frames_summary.md` |
| 기기 두 점 정합 | 같은 실행 재지정 5회: 오브젝트 2.32\~2.92 cm, 원점 2.30\~2.71 cm, 방향점 3.64\~8.21 cm, 축 −1.58\~+0.91°. 재실행 첫 지정 기준선 차 6회 −3.53\~+2.78 cm. 복원 육안 '거의 같은 자리'(줄자 실측 건너뜀) | `registration.csv` 12행 → `registration_summary.md` |
| 기기 추적 보류 | 회복까지 마친 보류 8회 모두 `noAnchor`(`limited` 0), 회복 때 오브젝트 X/Z·yaw 8/8 그대로(세션 끝의 미회복 보류 1건은 별도). 회복 바닥 높이: 첫 회 +0.669 m × 109프레임(약 1.21 s) 뒤 +0.001 m, 나머지 7회 ±0.030 m | `R3_console.txt` → `tracking_summary.md` |
| 기기 방 조명(이슈 #1·#15) | 수동 보정(주광색 형광등) `−0.5 EV` · `+0.20` · `×1.00`. `Auto (room light)`: 밝기 변화를 지연 뒤 2\~3단계로 이산 적용. 조명을 어둡게 한 두 구간에서 자동 노출이 하한 **−2.00 EV에 포화**(room light 로그 50줄 중 Auto 적용(`applied`) 35줄, 그중 11줄. `log2 L` −6.29\~+3.15 vs 기준 +9.22) | `block3_memo.txt`·`R2_memo.txt`·`R2_console.txt` → `docs/evidence/device-2026-12-01/README.md` 2-5절 |

## 다음에 할 일 (순서대로)
1. 기기 없이 할 수 있는 것: 이슈 #68(교차 리뷰 🟡 후속 후보) 중 로그 보강 — 다시 대여했을 때 '기기 미확인' 확인이 빨라진다. 이슈는 `on-hold`라 사용자가 풀 때 착수.
2. 기기를 다시 대여하면: 위 '기기 미확인 목록' 순서로.
3. G5(Opus): `TODO(opus)` 검색 — 자산 선택(지금은 penguin_walk 하나만 번들, 다른 `.splatv`는 메타만 있음), 여러 오브젝트(렌더러는 8개까지 지원, 앱은 1개), 손으로 배치·회전, UI. 따라 걷기(#14)·E-2(#20·#21)는 보류(D82).
4. 기기에서 더 보고 정할 값: `occluderBiasM`(0.03), 그림자 크기·세기, `lowPassPx2`. (깊이 단계 기본값은 켬으로 결정, 이슈 #49)
5. iPhone AR 비교(소유자 결정 2026-12-08, Vision Pro 불필요): **#85** RealityKit S1 정지(iPhone에서 펭귄이 보임, 나머지 점검은 'iPhone 확인 순서') → S2 4D 관문(iPhone에서 움직임·정렬 확인, PR #90·#91 머지로 닫힘) → 소유자 범위 확정(완료) → **#87** iPhone Metal AR(iPhone 확인 끝, PR #92 머지로 닫힘) → **#88** 렌더 품질 후보(iPhone 확인 끝, 결과 `docs/evidence/issue-88/README.md`, PR #93 머지로 닫힘) → **#89** 비교 측정과 문서. PR #90 ← #91 ← #92 ← #93은 쌓은 PR이었고 2026-12-11에 이 순서로 squash 머지했다. 머지마다 위 PR을 main과 맞춘 과정은 각 PR의 '머지 준비' 코멘트에 있다. #90(S1 'iPhone 확인 순서' 2\~11번)과 #91('B recreate' 화면·CSV)에 남은 iPhone 점검은 #89 비교에서 함께 본다(소유자 결정 2026-12-11). Codex 교차 리뷰 🔴 5건(#90 캡처 실패·늦은 완료, #91 버퍼 교체 순서, #92 첫 프레임 없는 멈춤, #93 책상 위 배치)은 2026-12-11에 고쳤다(빌드·단위 테스트만, iPhone 미확인 — 캡처 저장과 책상 위 'Place'는 #89 확인 목록에 넣음). 🟡 3건(정렬 표식의 `t`, GPU 시간 표본, 적용된 품질 기록)은 #94에서 고쳤다(빌드·단위 테스트만, iPhone 미확인 — #89 첫 실행에서 'iPhone 기록 확인 (이슈 #94)'을 함께 본다).

## iPhone 기록 확인 (이슈 #94 — #89 첫 실행에서 함께)
프레임 CSV 한 행의 값이 모두 그 행 프레임의 것이 되게 고쳤다(DESIGN 13절 '결정(2026-12-11, 이슈 #94)'). 맥에서는 단위 테스트(`GPUTimeJoinerTests` 7개, `QualityTests`에 2개 추가)와 `tools/verify.sh --ios --sim`까지 확인했다. **iPhone 미확인.**

- CSV 맨 뒤에 열 3개를 붙였다: `requestedT`(시계나 슬라이더가 요청한 t), `submission`(그 행이 제출한 command buffer 번호), `appliedQuality`(M이 실제로 쓴 품질 옵션). 기존 열 위치는 그대로다.
- `t`는 이제 렌더러에 넘긴 t다. `updateGPU_ms`·`frameGPU_ms`는 그 행이 제출한 일의 GPU 시간이다(전에는 가장 최근에 끝난 다른 프레임의 값). M의 `frameEncode_ms`·`sort_ms`도 그 행 프레임 값이다(전에는 한 프레임 앞).
- 행은 GPU 시간이 들어올 때까지 2\~3프레임 늦게 파일에 쓰인다. 설정이나 모드를 바꾸면 그 파일의 마지막 몇 행은 GPU 칸이 빈다.
- 캡처 JSON: `conditions.requestedT`가 붙고, M 캡처의 `drawn.appliedQuality`가 붙는다.

**#89 첫 실행에서 볼 것**(iPhone 15 Pro Max, 이 PR이 머지된 main에서 Xcode로 `AppiOS/LifeSize4DAR.xcodeproj` 실행. Debug면 된다)
1. 'M Metal', Show 'Penguin', Motion 'A in place', 펭귄 앞에서 30초. 그 CSV에서 확인할 것:
   - `frameGPU_ms`가 빈 행이 파일 끝 몇 행과 `frameEncode_ms`도 빈 행뿐인지.
   - 같은 `submission` 번호가 두 행에 없는지.
2. 'R1 RealityView', Show 'Sort test', Motion 'A in place', 1분.
   - 화면: 위의 작은 사각형 색이 아래 큰 판 색과 늘 같은지. 판이 자리를 바꾸는 순간 1\~2프레임 어긋나는 것은 남을 수 있다.
   - CSV: `t`와 `requestedT`가 다른 행이 `updateEncode_ms`가 빈 행과 같은지, `updateGPU_ms`가 행마다 따로 들어오는지.
3. 'M Metal'에서 'Metal quality' → '2D Mip filter'를 켰다가 끈다.
   - 새 CSV 머리줄의 `quality=`와 행의 `appliedQuality`가 같은지(`mipFilter` → `none`).
   - 로그에 `quality … failed`가 있으면 그 줄을 붙여 준다(있으면 그 옵션은 iPhone에서 적용되지 않은 것이다).
4. 앱 파일은 'iPhone 확인 순서' 4번 명령으로 꺼낸다. 받는 폴더 이름만 그날 날짜로 바꾼다. 그 폴더 경로를 알려 주면 Claude가 `frames-*.csv`와 `log-*.txt`를 집계한다.

## iPhone 렌더 품질 확인 (이슈 #88)
**정리(2026-12-11)**: 1\~6번을 마쳤다. 결과 표와 측정값은 `docs/evidence/issue-88/README.md`에 옮겼다. PR #93 머지(2026-12-11)로 #88이 닫혔다. 아래는 실행별 기록이다.

렌더할 때 바꿀 수 있는 후보 세 가지와 렌더 배율·프레임 상한을 `M Metal` 모드의 설정 'Metal quality'에 넣었다. 후보 세 가지는 기본 끔이다. 렌더 배율·프레임 상한은 기본 0.75 / 30이라(2026-12-11 소유자 결정, 아래 02:14 실행) #87 때보다 M이 조금 흐리고 초당 30 프레임이다. visionOS 앱에는 켜는 경로가 없다. 맥 결과와 설계는 DESIGN 14절에 있다.

| 스위치 | 무엇 | 맥 결과 |
|---|---|---|
| Shadow shape: Round / Splat shape (T5) | 펭귄을 위에서 본 불투명도로 만든 바닥 그림자. 높을수록 흐리다 | 기준과 T 최대 차이 0.013, GPU +0.4 ms |
| 2D Mip filter (T2) | 픽셀보다 작은 splat을 한 픽셀 폭으로 넓히고 그만큼 옅게 | 먼 거리 깜박임 −46%, GPU 차이 없음 |
| Tangent-plane projection (T1) | 화면 가장자리에서 splat이 늘어나는 근사 오차 제거 | 가장자리에서 평균 차이 0.0032, GPU +9% |
| Render scale: 1 / 0.75 / 0.5(기본 0.75) | M의 그리는 화소를 가로세로 그 배율로 줄인다. 카메라 영상도 함께 흐려진다 | 같은 근접 장면 GPU 1920² 15 ms, 1280² 6.7 ms, 960² 4.0 ms |
| Frame rate: 60 / 30(기본 30) | M이 요청하는 초당 프레임. 30이면 한 프레임이 16.7 ms를 넘을 때도 간격이 고르다(R1은 iPhone에서 30 fps로 고르게 돌았다) | 맥 측정 없음 |

**소유자 확인 순서**(iPhone 15 Pro Max, 이 브랜치 `feat/render-quality-options`에서 Xcode로 `AppiOS/LifeSize4DAR.xcodeproj` 실행, Debug). 설정을 바꿀 때마다 로그와 CSV 머리줄에 `shadowShape=… quality=…`가 남는다.
1. `M Metal`, 'Place'로 0.6\~1 m 앞에 세운다. Shadow shape를 Round ↔ Splat shape로 바꾸며 서서 본다. 그림자가 펭귄 모양을 따르는지, 바닥에 서 있는 느낌이 나아졌는지, 너무 진하거나 흐린지(세기 0.6, 흐림 0.3 × 높이는 조정 가능) 말해 준다. 같은 자리에서 `R1 RealityView`의 Floor shadow(RealityKit `GroundingShadowComponent`)와도 견준다.
2. 1 m와 5 m에서 옆으로 천천히 움직이며 2D Mip filter를 켜고 끈다. 깃털·발 같은 작은 부분의 반짝임이 줄어드는지(5 m), 가까이서 흐려 보이는지(1 m) 본다.
3. 펭귄을 화면 왼쪽이나 오른쪽 끝에 두고(1 m 안) Tangent-plane projection을 켜고 끈다. 차이가 보이는지 본다. 맥에서도 차이가 작았다. `R1 RealityView`에서 Projection을 tangential ↔ perspective로 바꿔 같은 자리를 본 것과 견준다.
4. (T3) 셋 다 끈 채 펭귄 둘레를 천천히 반 바퀴 돈다. 층이 갑자기 바뀌며 번쩍이는 곳이 있는지 본다. 같은 길을 `R1 RealityView`로 한 번 더 돈다.
5. (T4, 2026-12-11 02:14 완료 → 아래 기록) Xcode에서 Product → Scheme → Edit Scheme → Run → Build Configuration을 Release로 바꿔 Run 한다. 앱이 뜨면 Xcode에서 Stop을 누르고 케이블을 뺀다(맥에서 충전되며 데워지는 것을 막고, 디버거 없이 잰다). 휴대폰을 10\~15분 식힌 뒤 홈 화면의 앱 아이콘으로 연다. `M Metal`로 펭귄 앞 1 m쯤에서 1분, 0.75 / 30으로 1분 서 있는다. 다시 케이블을 꽂고 알려 주면 Claude가 `xcrun devicectl device copy from … --domain-type appDataContainer --domain-identifier com.example.LifeSize4DAR`로 Documents를 새 폴더 `out/iphone-2026-12-1x/`에 복사한다. 로그와 CSV는 실행마다 새 파일이고, 앱을 다시 설치해도 Documents는 남는다(12-08부터의 로그 21개가 그대로 있다). 예상: Release에서 줄어드는 것은 CPU 쪽(인코드 3\~4 ms, 정렬 0.7 ms)이고 GPU 시간은 거의 같다. 발열 `nominal`에서 시작한 수치를 얻는 것이 주목적이다.
6. (렌더 배율·프레임 상한) `M Metal`에서 펭귄 가까이(수평 0.3\~0.6 m) Render scale을 1 → 0.75 → 0.5로 바꾼다. 덜덜거림이 줄어드는지, 펭귄과 카메라 영상이 얼마나 흐려지는지 본다. 그다음 Frame rate를 30으로 두고 0.75·0.5를 다시 본다. 같은 자리에서 `R1`의 부드러움과 견준다. 바꿀 때마다 로그에 `Metal drawable …px, render scale …` 줄과 설정 요약(`renderScale=… fps=…`)이 남고, CSV GPU·프레임 간격으로 비용을 잰다.

모드(R1 ↔ M)를 바꾼 뒤 카메라 영상이 멈추면, 앱이 1초 뒤 세션을 멈췄다 다시 돌리고 펭귄은 제자리에 둔다. 3초 안에 안 돌아오면 추적을 새로 시작해 펭귄이 바닥에 다시 선다(#92 3차 고침, iPhone 미확인 → 'iPhone Metal 확인'의 2026-12-10 항목). 10초 넘게 움직이지 않으면 앱을 다시 실행한 뒤 알려 준다.

- **2026-12-10 19:20 실행(iPhone 15 Pro Max, iOS 27.2.1, Debug, 소유자 확인)**:
  - 1번 일부: `M Metal`이 `R1`보다 펭귄이 또렷하다. Splat shape가 Round보다 그림자가 진하다. 펭귄 모양을 따르는지, 흐림, R1 Floor shadow와의 비교는 아직.
  - 멈춤: 19:23:44에 R1에서 M으로 바꾼 지 0.7초 뒤부터 ARKit 프레임이 오지 않았다. 15초 안의 다섯 번째 전환이었고, 직전 R1은 2.1초 켜져 있었다. CSV의 `arTimestamp_s`가 4분 넘게 103082.041080 하나다. 렌더러는 마지막 카메라 프레임으로 계속 그렸다(약 26 fps, GPU 38 ms). 그래서 화면이 멈춘 것처럼 보였다. 세션 중단·실패 로그는 없다. Xcode 일시정지 때 메인 스레드는 drawable을 기다리고 있었다(`MetalStage.encode` → `currentRenderPassDescriptor`).
    - #88 옵션과는 무관하다. 그 뒤 Round·quality none으로 바꿔도 계속 멈춰 있었다. 앞의 M 실행 15개는 프레임이 끝까지 왔다.
    - 누가 세션을 멈췄는지는 모른다. 가정: R1의 RealityKit 정리가 M의 `session.run`보다 늦게 도착했다. 12-09 기록의 44.6초 정지는 앱을 나간 동안의 'AR session interrupted'라 다른 경우다.
    - 멈춘 채 펭귄을 0.3 m 앞(휴대폰 높이 0.97 m)에 놓자 GPU가 45 → 83 ms가 됐다.
  - 기록: `out/iphone-2026-12-10/documents-q1/`(로그와 그날 CSV 16개, `devicectl`로 복사)
- **2026-12-10 19:48 실행(같은 기기, 집 밖 책상 앞)**: 'Place'를 35번 눌렀지만 펭귄이 뜨지 않았다. 추적은 정상이었고, 2분 30초 동안 바닥 평면(`.floor` 분류)이 한 번도 잡히지 않았다. 책상이 가린 것이 아니다.
  - 고침(iPhone 미확인): 바닥 평면이 없으면 'Place'가 화면 가운데 시선이 카메라보다 낮은 수평면(책상 위 등)과 만나는 바로 그 점에 세운다(처음에는 높이만 책상에서 가져오고 거리는 0.6 m로 잘라, 책상이 그보다 멀면 공중에 섰다 — Codex 교차 리뷰로 고침). 상태 줄에 `on the surface in view: no floor found`, 로그에 `on a level surface without a floor plane`이 남는다. 책상 위에서 본 것은 #89의 '바닥에 선 펭귄' 비교로 쓰지 않는다(DESIGN 13절 배치 결정).
  - 다시 해 볼 것: 휴대폰으로 책상 위를 비추고 몇 초 천천히 움직인 뒤 'Place'. 펭귄 키가 1 m라 앉은 자리에서는 머리가 화면 위로 나갈 수 있다. 그러면 뒤로 물러서거나 휴대폰을 위로 든다.
  - 기록: `out/iphone-2026-12-10/documents-q2/`(로그와 CSV 2개)
- **2026-12-10 21:37 실행(같은 기기, 집 밖)**: 책상 위 'Place'가 됐다(0.4 m). 그 뒤 바닥 평면이 잡혀 다시 누르자 바닥 0.3 m 앞에 섰다(휴대폰은 바닥 위 0.82 m).
  - 무거움(소유자: "M Metal로 펭귄을 비추면 화면이 덜덜거리며 무겁다"): 그 자리에서 M은 GPU p50 72\~95 ms, 10\~15 fps. 같은 자리 R1은 24\~28 fps. 12-09 집 기록에서도 M GPU p95가 펭귄과의 수평 거리 0.75 m 안에서 60\~83 ms, 1\~1.25 m에서 28\~41 ms, 1.5 m 밖에서 6\~14 ms였다. 캡처 크기는 두 모드 모두 1290×2796이다.
  - 맥 하네스(M3 Pro, 같은 근접 장면, 60프레임 2회): GPU 1920² 15 ms, 1280² 6.7 ms, 960² 4.0 ms. 화소 수에 거의 비례하니 근접에서는 채우기 비용이 대부분이다. 후보: M의 렌더 배율 스위치(iPhone 효과 미측정).
  - 멈춤 2번째: 21:40:39 R1(5.3초) → M에서 새 ARKit 프레임이 하나도 오지 않았다(62초 동안 `arTimestamp_s` 한 값, 'camera image' 로그 줄도 없음). 첫 번째와 같은 모양이고, 직전 R1이 5초 넘게 켜져 있었으니 '아주 빠른 전환'만의 문제는 아니다.
  - 기록: `out/iphone-2026-12-10/documents-q3/`(이 실행의 로그·CSV 8개와 19:48 실행의 나머지 로그)
- **2026-12-10 21:59 실행(같은 기기, `FrameWatchdog` 들어간 빌드)**: R1 ↔ M을 빠르게 바꾸다 세 번째로 멈췄다(소유자 확인).
  - 이번에는 R1에서 멈췄다: M(1.3초) → R1로 바꾼 지 0.43초 뒤부터 ARKit 프레임이 오지 않았다. 그 사이 R1을 끄는 일은 없었다(22:00:04.649 R1 시작, 04.677 `tracking.run` 끝, 약 05.08 멈춤). 그 뒤 M → R1(2.0초, `tracking.run` 다시) → M에서도 프레임은 한 장도 오지 않았다.
  - 감시는 동작했다: M에서 1.0초 뒤 `AR frames stopped … running the session again`, 그 뒤 3초마다 14번. 같은 설정의 `session.run`으로는 프레임이 돌아오지 않았다.
  - 세 번 모두 첫 전환에서는 멈추지 않았다(멈춘 것은 5번째, 7번째, 6번째 전환 뒤).
  - 기록: `out/iphone-2026-12-10/documents-q4/`(로그 2개, CSV 5개)
- **2026-12-10 23:01 실행(같은 기기, #92 2차 고침이 들어간 빌드, Debug)**: R1 ↔ M을 10번 넘게 바꿨고 완전히 멈추지는 않았다(소유자 확인).
  - 같은 ARKit 설정: 세션을 돌릴 때마다 `mesh=true depth=true people=true environment=true`였고 `AR session failed`는 없었다. 그래도 R1 → M 직후 두 번 프레임이 멈췄다(23:02:41, 23:03:41, R1 → M 전환 8번 중). 모드마다 설정이 달라 멈춘다는 가정은 이것으로 약해졌다.
  - 되살리기: 두 번 다 1단계(같은 설정 `run`)로는 돌아오지 않았고, 2단계(`pause` 후 `run`)에서 0.4초 만에 돌아왔다. 멈춘 시간은 4.4초.
  - 펭귄 위치가 바뀐 이유(소유자: "다시 조금 다른 위치에"): 2단계 뒤 추적이 initializing → normal로 바뀌자 앱이 새 월드로 보고 바닥에 다시 세웠다. 그러나 카메라 좌표는 1초쯤 흔들린 뒤 멈추기 전 자리 근처로 돌아왔다(새 월드라면 원점 근처에서 시작한다). 월드는 유지된 것으로 보인다.
  - 무거움(소유자: "R1이 확실히 가볍고, M은 덜덜거린다", Render scale은 아직 안 해 봄): M은 대부분 60 fps(프레임 간격 p50 16.7 ms, GPU p50 7\~9 ms)이고, 펭귄이 화면을 채우는 가까운 거리에서 프레임 간격 p95 84\~117 ms, GPU p95 87\~112 ms로 떨어진다. R1은 거리와 상관없이 30 fps(p50 33.4 ms)로 고르다. M이 60과 10 fps 사이를 오가는 것이 덜덜거림으로 보이는 것으로 추정한다.
  - 가림(소유자): R1에서는 앞의 물체가 펭귄을 가리지 않는 것 같고, M은 가린다. #89 비교 항목.
  - 낮은 불투명도 splat의 사각형을 1/255 경계까지 줄이는 안(계산만): `penguin_walk` t 0·0.3·0.7에서 면적 가중으로 사각형 넓이의 85\~91%가 남는다. 채우기 절감은 9\~15%로 작다.
  - 기록: `out/iphone-2026-12-10/documents-q5/`(로그, CSV 18개)
- **2026-12-10 23:15 실행(같은 기기, 렌더 배율·프레임 상한이 들어간 빌드, Debug)**: 확인 순서 6번.
  - 소유자 확인: Render scale을 1 → 0.75 → 0.5로 내리면 아주 살짝 흐려지지만 큰 차이는 없고, 덜덜거림은 확실히 준다. Frame rate 30에 0.75나 0.5를 두면 R1보다 가볍고 부드럽게 느껴진다.
  - 로그: drawable이 1290×2796 → 968×2097(0.75) → 645×1398(0.5)로 바뀌었다.
  - 멈춤 한 번(23:21:32, 이 실행의 뒷부분, 처음 복사 뒤에 기록됨): R1 → M(0.5 / 30) 직후 프레임이 멈췄다. 1.0초 뒤 `pause` 후 `run`, 0.47초 뒤 프레임이 돌아왔다(#92 3차 고침이 처음 쓰임). 새 월드로 보지 않아 펭귄을 다시 세우지 않았다. 그 뒤 재위치(relocalizing) 2.7초 동안 카메라 좌표가 최대 약 0.65 m 흔들렸고, 추적이 정상으로 돌아온 뒤에는 멈추기 전 자리에서 약 10 cm 안이었다(그 사이 휴대폰을 움직였을 수 있다). 그동안 펭귄이 흔들려 보였을 것이다. 소유자 확인은 '전과 비슷'.
  - CSV(펭귄 중심이 화면 가운데 20° 안에 있는 프레임만, 펭귄 중심까지 거리별, 구간마다 몇 초씩이라 참고용):

    | M 배율 / fps | 0.3\~0.6 m GPU p50 | 프레임 간격 p50 | 0.6\~0.9 m GPU p50 | 프레임 간격 p50 |
    |---|---|---|---|---|
    | 1 / 60 | 134 ms | 133 ms | 120 ms | 117 ms |
    | 1 / 30 | 100 ms | 100 ms | 130 ms | 133 ms |
    | 0.75 / 60·30 | 72 ms | 68 ms | 79\~87 ms | 81\~87 ms |
    | 0.5 / 60·30 | 47\~50 ms | 50\~56 ms | 78 ms | 74 ms |
    | R1 | – | 33 ms | – | 86 ms |

    표본이 20개 미만인 칸은 뺐다. 0.75는 0.3\~0.6 m에서 60 fps 구간만, 0.5는 0.6\~0.9 m에서 30 fps 구간만 있다.

  - 0.5에서 GPU가 화소 수(1/4)만큼 줄지 않았다(약 0.4\~0.65배). 화소와 상관없는 비용(splat 6만 개의 정점 처리, 카메라·깊이, 함께 도는 ARKit 메시·깊이·사람 분리)이 남는다고 본다(가정).
  - 발열: 이 실행과 앞 실행(23:01)은 프레임 전부가 `thermal=serious`였다. 12-10 19:24부터 대부분 serious다. 오늘 iPhone 수치는 모두 발열로 느려진 상태의 값이고, 12-09 같은 거리 값(M 1 / 60 GPU p95 60\~83 ms)보다 크다. T4 Release 측정은 휴대폰을 식힌 뒤(충전기를 빼고 10\~15분) `nominal`에서 시작한다.
  - 기록: `out/iphone-2026-12-10/documents-q6/`(로그, CSV 20개). 23:19:44 뒤의 로그와 CSV는 `out/iphone-2026-12-11/documents-r1/`에 있다.
- **2026-12-11 00:53 실행(같은 기기, Debug, 케이블 연결)**: 확인 순서 1\~4번. M은 렌더 배율 0.75 / 30 fps로 봤다.
  - 1번 그림자(소유자): Splat shape가 그림자 모양이 펭귄을 따르는지는 분간이 안 되지만, Round보다 그림자가 있는 것이 낫고 바닥에 서 있는 느낌이 낫다. R1의 Floor shadow(`GroundingShadowComponent`)는 그림자가 보이지 않아, 같은 자리인데도 떠 있는 것처럼 보인다. #89 비교에 넣는다. R1에서 그림자가 안 보이는 이유는 모른다.
  - 2번 2D Mip filter(소유자): 차이를 못 느꼈다. 켠 2분 동안 펭귄 중심까지 0.46\~1.21 m였다. 케이블 때문에 멀리 가지 못했다. 맥에서도 펭귄이 화면에서 451 px일 때(거리 3) 바뀐 정도가 평균 0.0020으로 거의 없었고, 깜박임이 줄어든 것은 109 px(거리 12)일 때다. iPhone에서 펭귄이 그만큼 작게(화면 세로의 4\~8%) 보이려면 10 m 넘게 떨어져야 할 것으로 추정한다. 실제 크기로 보는 이 앱의 거리(0.5\~3 m)에서는 효과가 보이지 않는 것이 맞다.
  - 3번 Tangent-plane(소유자): 차이를 모르겠다. `R1`의 Projection tangential ↔ perspective도 마찬가지. 맥에서도 시야 90°의 가장자리에서 평균 차이 0.0032(PSNR 54 dB)였다. 켜고 끈 동안 펭귄 중심은 화면 가운데에서 3\~39° 안이었다.
  - 4번 T3 팝핑(소유자): 층이 갑자기 바뀌며 번쩍이는 곳은 못 봤다. M과 R1 모두 아주 작은 점이 생겼다 사라지는 느낌이 아주 살짝 있다. 원인은 모른다. 후보는 카메라 그레인(두 모드 모두 `grain=true`, 매 프레임 바뀌는 잡음), 픽셀보다 작은 splat, 작은 splat끼리의 순서 바뀜이다. 설정의 'Camera grain'을 끄고 보면 첫 번째를 가를 수 있다.
  - 멈춤 없음(모드 전환 7번). 발열은 `fair`에서 시작해 00:59부터 `serious`.
  - 기록: `out/iphone-2026-12-11/documents-r1/`(이 실행의 로그와 CSV 46개, 23:15 실행의 나머지 로그)
- **2026-12-11 01:36 Release를 Xcode로 실행**: Xcode가 'LLDB가 기기 메모리에서 기호를 읽는 중'이라며 오래 걸렸고, 그동안 화면에는 설정 창만 보였다. 앱은 70초 뒤(01:37:52) R1을 시작했다. 디버거가 붙는 동안 앱이 붙잡혀 있던 것으로 본다(가정, Debug 실행에서는 없었다). 측정에는 쓰지 않았다.
- **2026-12-11 02:14 실행(같은 기기, Release, 케이블 없이 홈 화면에서 실행, 디버거 없음)**: 확인 순서 5번(T4). 식힌 뒤 R1 36초, M 1 / 60 126초, M 0.75 / 30 88초. 펭귄 중심까지 약 0.7\~1.1 m.
  - 발열: R1과 M 시작 때 `nominal`이었다. M 1 / 60을 켠 지 22초에 `fair`, 42초에 `serious`가 됐고 끝까지 serious였다.
  - 같은 실행·같은 설정(1 / 60)·같은 거리(0.8\~0.9 m, 펭귄이 화면 가운데 20° 안)에서 GPU p50이 nominal 34.6 ms, fair 41.2 ms, serious 58.5 ms다. 발열만으로 GPU가 약 1.7배 느려졌다. 그래서 12-10 이후 수치(모두 serious)는 식은 상태보다 크다.
  - 0.75 / 30(serious, 0.8\~1.1 m): 프레임 간격 p50 35.1 ms, p95 49.9 ms, GPU p50 35.4 ms. 1 m 안팎에서는 뜨거운 상태에서도 거의 30 fps다.
  - Release와 Debug: CPU 인코드 p50이 3.4\~4.8 ms(Debug)에서 1.8\~2.1 ms로 약 절반이 됐다. GPU는 발열과 서 있던 자리가 달라 두 빌드를 가르지 못했다. 정렬 p50은 0.6\~1.0 ms(Debug), 1.1\~1.3 ms(Release)로 작다.
  - 기록: `out/iphone-2026-12-11/documents-r3/`(이 실행과 01:36 실행의 로그, CSV 5개)

## iPhone Metal 확인 (이슈 #87)
- **2026-12-09 00:00 실행(iPhone 15 Pro Max, iOS 27.2.1, Debug, 소유자 확인)**: 카메라 영상이 똑바르고 펭귄이 바닥 한 자리에 선다. 걷는다. 물건이 펭귄을 가린다. 발·그림자가 잘리는지, 여유 거리 5 cm와 10 cm의 차이는 눈으로 구분되지 않는다.
  - 펭귄이 다른 곳에 다시 나타남: Motion을 바꾸기 0.4초 전에 ARKit 추적이 새로 시작돼 월드 원점이 바뀌었다(로그·CSV). 그때 프레임이 0.86초 비었다. 멈춘 원인은 모른다.
  - R1로 돌아가면 펭귄이 없음: RealityKit 바닥 앵커가 추적이 정상이 된 뒤 5.5초까지 붙지 않았다(캡처 3장의 위치가 0).
  - 고침(iPhone 미확인): 모든 모드가 AR 세션 하나와 자리 하나를 함께 쓴다. 추적이 새로 시작되면 자리를 버리고 바닥 평면에 다시 세운다. 앱을 나갔다 오면 ARKit이 원래 방을 10초 동안 찾는다.
  - 기록: `out/iphone-2026-12-09/documents-m1/`
- **2026-12-09 00:18 실행(같은 iPhone, Debug, 소유자 확인)**
  - R1 ↔ M 전환: 펭귄이 같은 자리에 있다. 다른 앱에 갔다 오면 사라지거나 다른 곳에 나타났다 → 원인(방을 다시 찾기 직전에 자리를 버림)을 고침, iPhone 미확인.
  - 사람 가림: 펭귄 뒤로 뻗은 손은 완전히 가려진다(visionOS에서는 안개처럼 흐리게 가려졌다). 앞에 둔 손은 따로 보고받지 않았다.
  - 빛 맞춤: 방 불을 끄고 켜면 펭귄도 어두워졌다 밝아진다. 아주 가끔 깜박인다(원인 모름).
  - 가림 비교: `LiDAR depth`가 `Room mesh`보다 경계가 잘 맞는다. 메시는 일부가 안 가려져 원근감이 깨진다 → **기본값 LiDAR depth 확정**.
  - Place가 안 되거나 공중에 뜸: 가구 윗면을 바닥으로 받았다 → 바닥 높이에만 놓게 고침, iPhone 미확인.
  - 그레인: 텍스처는 rgba16Float 256×256×10, 평균 0, 층 0\~8의 표준편차 0.016\~0.085, 층 9는 비어 있음. 세기는 캡처 두 번 모두 0. 어두운 방 결과는 아래 01:00 항목.
  - 기록: `out/iphone-2026-12-09/documents-m2/`

- **2026-12-09 00:35 실행(같은 iPhone, Debug)**: 'Place'를 눌러도 펭귄이 잘 안 보였다. 놓인 거리가 대부분 2.7\~3.7 m였다. 화면 가운데 선이 벽을 지나 닿은 먼 바닥에 놓았기 때문이다 → 보고 있는 면의 앞쪽 바닥, 가까운 거리에 놓게 고침(`PhonePlacement`, 맥 시험 5개). 다시 실행해 눈앞에 놓이는 것을 소유자가 확인했다. 앱 전환 뒤에는 ARKit이 매번 1\~2초 만에 원래 방을 다시 찾았다(로그). 기록: `out/iphone-2026-12-09/documents-m3/`

- **2026-12-09 00:48 실행(같은 iPhone, Debug, 소유자 확인)**: 'Place'하면 바로 앞에 보인다. 다른 앱에 갔다 와도 같은 자리다. 펭귄 앞의 손이 펭귄을 가린다(손가락 사이 경계는 살짝 깨짐). 어두운 방에서 그레인을 켜면 펭귄이 점묘화처럼 자글자글하다. 그레인 세기는 어두울수록 올라가 1까지 간다(CSV). 기록: `out/iphone-2026-12-09/documents-m4/`

- **2026-12-09 01:00 어두운 방 캡처(M 2장, R1 1장)**: 우리 그레인이 카메라 노이즈보다 13\~23배 강했고, 빛 보정이 +1 EV라 펭귄이 빛나 보였다 → 둘 다 고침(DESIGN 13절). **다시 실행해 소유자가 확인**: 불을 끄면 펭귄도 어두워지고, 점묘화 같은 느낌이 많이 사라졌다. 0.6 m 거리도 괜찮다. 설정 창은 절반 높이 시트에 배경 검정 35%다. 더 투명하게도 해 봤지만 소유자가 이 상태를 골랐다. 같은 장면의 R1 펭귄도 밝기가 어두운 방을 따라가지 않고, 배에서 잰 노이즈는 0.003이다. 'Place' 거리는 0.6 m로 줄였다(소유자 요청). 기록: `out/iphone-2026-12-09/documents-m5/`, `png-m5/`
- **2026-12-10 멈춤과 고침(iPhone 미확인)**: #88 확인 중에 R1 ↔ M 전환 뒤 ARKit 새 프레임이 오지 않는 멈춤이 세 번 나왔다(19:23:44, 21:40:39, 22:00:05, iPhone 15 Pro Max, iOS 27.2.1, Debug). 세션 중단 로그는 없었고, 렌더러는 마지막 카메라 프레임을 계속 그렸다. 세 번째는 M → R1 전환 0.43초 뒤 R1 안에서 멈췄다. 세 번 모두 첫 전환에서는 멈추지 않았다. 누가 세션을 멈췄는지는 모른다.
  - 1차 고침(`7c8f84f`): M·R2에서 프레임 시각이 1초 넘게 그대로이고 중단 알림이 없으면 같은 설정으로 `session.run`. **iPhone에서 효과 없음**: 22:00:07부터 3초마다 14번 다시 돌렸지만 프레임이 오지 않았다. R1의 `tracking.run`으로도 돌아오지 않았다.
  - 2차 고침(iPhone 미확인): ① 모든 모드가 같은 ARKit 설정을 쓴다(메시·환경 텍스처·LiDAR 깊이·사람 분리를 설정에 따라 함께 켬). 모드를 바꿔도 ARKit을 재설정하지 않게 하려는 것이다. 세션을 돌릴 때마다 로그에 `session run: mesh=… depth=… people=… environment=…`가 남는다. ② 감시가 단계를 올린다: 1초 뒤 같은 설정으로 `run` → 3초 뒤 `pause` 후 `run` → 3초 뒤 추적을 새로 시작(`resetTracking`, 펭귄은 바닥이 잡히면 다시 선다), 그 뒤로는 3초마다 새로 시작. 로그 `AR frames stopped for … s without an interruption: <단계>`, 돌아오면 `AR frames came back after <단계>`.
  - iPhone에서 볼 것: R1 ↔ M을 10번 넘게 바꿔도 멈추지 않는지. 멈추면 몇 초 안에 다시 움직이는지와 어느 단계에서 돌아왔는지(로그). M의 GPU·fps가 1차보다 나빠졌는지(M도 메시와 환경 텍스처를 돌린다). `AR session failed`가 찍히면 이 설정 조합을 기기가 받지 않는 것이다.
  - 2차 결과(23:01, 소유자 확인): R1 ↔ M을 10번 넘게 바꿔 완전히 멈추지는 않았다. 같은 설정이었는데도 R1 → M 직후 두 번 멈췄고(설정 차이 가정은 약해짐), 두 번 다 같은 설정 `run`으로는 돌아오지 않고 `pause` 후 `run`에서 0.4초 만에 돌아왔다. 그 뒤 앱이 새 월드로 보고 펭귄을 다시 세워 위치가 바뀌었다. 카메라 좌표는 멈추기 전 자리 근처로 돌아왔다.
  - 3차 고침(`d8815e5`): 효과가 없던 같은 설정 `run`을 빼고 1초 뒤 바로 `pause` 후 `run`. 이때 생기는 추적 재시작은 새 월드로 보지 않아 펭귄이 제자리에 남는다. 그래도 3초 안에 안 돌아오면 추적을 새로 시작한다. 같은 ARKit 설정은 유지한다(#89에서 두 모드의 ARKit 부하를 같게).
  - 3차 결과(2026-12-10 23:21, 소유자 확인 '전과 비슷'): R1 → M 직후 한 번 멈췄고, 1.0초 뒤 `pause` 후 `run`, 0.47초 뒤 프레임이 돌아왔다. 새 월드로 보지 않아 펭귄을 다시 세우지 않았다. 재위치(relocalizing) 2.7초 동안 카메라 좌표가 크게 흔들렸다가 멈추기 전 자리 근처로 돌아왔다. 그동안 펭귄이 흔들려 보인다. 증거: `docs/evidence/issue-87/log-m6-freeze-recovery.txt`.
  - 기록: `out/iphone-2026-12-10/documents-q1/`, `documents-q3/`, `documents-q4/`, `documents-q5/`

**정리(2026-12-10)**: 기능 확인이 끝나 결과 표를 `docs/evidence/issue-87/README.md`에 옮겼다. PR #92 머지(2026-12-11)로 #87이 닫혔다. 녹화는 소유자 결정으로 #89로 옮겼다. #88에서 렌더 품질이 바뀔 수 있어, 비교 영상은 그 뒤에 조건(C1\~C5)을 갖춰 찍는다.

**#89 녹화 초안**(그때 조건에 맞게 고친다): 화면 녹화를 켜고 'Hide'로 버튼을 숨긴다. Motion `A in place`. 같은 자리에서 `M Metal`로 한 번, `R1 RealityView`로 한 번, 같은 순서로 찍는다(각 1분).
1. 'Place' 뒤 2 m까지 물러나 5초 멈춤 → 천천히 다가가 30 cm 앞까지 → 다시 2 m
2. 펭귄 둘레를 반 바퀴
3. 의자 뒤에 펭귄이 가려지는 쪽으로 이동
4. 손을 펭귄 앞, 뒤로 5초씩
5. 방 불 끄고 5초, 켜고 5초

## iPhone S2 확인 (이슈 #85 — 움직임 A·정렬 확인)
- **2026-12-08 13:37 실행**: 정렬 시험(A)에서 `depth`·`distance` 모두 큰 판과 작은 사각형의 색이 늘 같다(소유자 확인). 수정 뒤 B → A 전환 1번, 멈추지 않음. 결과 표: `docs/evidence/issue-85/README.md`.
- **2026-12-08 13:27 실행(iPhone 15 Pro Max, iOS 27.2.1, R1 RealityView, Debug, sorting `depth`)**
  - `A in place`: 펭귄이 걷는다(소유자 확인). 37초 동안 오류 기록 없음.
  - `B recreate`: 10초 동안 오류 기록 없음. B에서 A로 되돌릴 때 앱이 멈췄다. 설정 변경 로그 다음 줄이 없고, RealityKit 경고 `Attempting to parent entity … but the new parent is currently being removed`가 남았다.
  - 원인은 확정하지 못했다. 의심되는 세 곳(갱신을 멈추기 전에 엔티티 제거, 매 프레임 바뀌던 엔티티 제거, RealityKit과 엮인 큐에서 완료 대기)을 모두 없앴다. 다시 멈추면 로그의 마지막 `rebuild:` 줄이 위치다.
  - 프레임 속도 어림: 프레임마다 찍히는 것으로 보이는 콘솔 줄이 정지 55, A 45, B 29줄/초였다. 디버거를 붙인 Debug 실행이라 측정값으로 쓰지 않는다. CSV로 다시 잰다.
  - 기록: `out/iphone-2026-12-08/console/B_recreate_stop.txt`, `documents-s2/`

확인 방법(남은 것은 B의 화면과 비용. 따로 하지 않고 #89 비교에서 함께 본다 — 소유자 결정 2026-12-11). 빌드·실행 방법은 아래 S1의 1번과 같다(앱이 바뀌었으므로 다시 Run). 녹화 없이 결과만 알려 줘도 된다. 증거 영상은 나중에 찍는다.

1. **움직임**: Penguin을 'Place'하고 Settings → Motion을 바꾼다.
   - `A in place`: 같은 버퍼에 매 프레임 새 값을 쓴다. 펭귄이 걷는가?
   - `B recreate`: 매 프레임 리소스를 새로 만든다. 걷는가, 깜박이는가?
   - `A2 in place + set`: A가 안 움직일 때만 본다(같은 컴포넌트를 다시 넣는다).
2. **정렬**: Show를 `Sort test`로 바꾸고 'Place', 1 m 앞에서 폰을 낮춰 정면으로 본다. 빨강·파랑 판이 3초마다 앞뒤로 자리를 바꾼다. **큰 판의 색이 위쪽 작은 사각형과 늘 같으면 정렬이 따라오는 것**이다(두 판이 겹치는 순간의 짧은 깜박임은 정상). 움직이는 방식(A, B)마다 Sorting `depth`와 `distance`를 10초씩 본다.
3. **비용**: Penguin으로 돌아가 Still·A·B를 10초씩 둔다. CSV는 설정이 바뀔 때마다 자동으로 새 파일에 남는다.

## iPhone 확인 순서 (이슈 #85 S1 — 1번 일부만 확인, 나머지는 #89에서)
- **2026-12-08 첫 실행(iPhone 15 Pro Max, iOS 27.2.1, R1 RealityView)**: 펭귄이 보인다(소유자 확인). 앱 로그: splat 60,091개, 가림·그림자 'all available', 오류 없음. LiDAR 깊이(`smoothedSceneDepth`)와 사람 분리(`personSegmentationWithDepth`)는 동시에 지원된다고 나온다.
- 바닥 밀착·키와 2\~11번은 따로 하지 않고 #89(R1 대 M 비교)에서 함께 본다(소유자 결정 2026-12-11). 상당수가 #89 비교 항목과 겹친다. 녹화도 #89에서 한다.

iPhone 15 Pro Max, iOS 27.2.1. 작업 브랜치에서 빌드해도 된다(`CLAUDE.md` Git 규칙 8). 빌드·서명·설치는 소유자.

1. 맥 터미널, 작업 브랜치가 있는 폴더에서 `open AppiOS/LifeSize4DAR.xcodeproj` → 실행 대상을 iPhone으로 → Run. 카메라를 허용한다.
2. iPhone **화면 녹화를 켠 채** 아래를 한 번에 한다. 설정을 바꾼 시각은 앱 로그에 남으므로 따로 적지 않아도 된다. 'Hide'는 버튼을 숨기고, 화면을 누르면 다시 나온다.

| # | 할 일 | 볼 것 |
| --- | --- | --- |
| 1 | 2 m쯤 앞 바닥을 화면 가운데에 두고 'Place' | 펭귄이 보이는가, 바닥에 붙어 있는가, 키가 1 m쯤인가 |
| 2 | Settings → Show 'Color chart' → 'Place' → 60 cm 앞에서 'Capture'. Color를 `linear`로 바꿔 한 번 더 | 가운데 줄(스플랫)이 위·아래 줄(사각형)과 같은 색인가 |
| 3 | 다시 'Penguin'. 의자 뒤에 'Place', Occlusion 끔/켬 | 의자가 펭귄을 가리는가 |
| 4 | Grounding shadow 끔/켬 | 실제 바닥에 그림자가 생기는가 |
| 5 | 사람 다리나 손을 펭귄 앞에, People occlusion 끔/켬 | 사람이 펭귄을 가리는가 |
| 6 | 방을 조금 어둡게 하고 폰을 빠르게 돌리며 Camera grain·Motion blur 끔/켬 | 펭귄에도 그레인·블러가 생기는가 |
| 7 | 펭귄 안까지 다가갔다가 2 m 물러나기 3번 | 사라졌다 돌아오는가, 잔상이 남는가 |
| 8 | Occlusion·People occlusion을 끄고 Hide camera image 켬 → 'Capture' | 검은 배경에 펭귄만 남는가 |
| 9 | 'Find splat limit'. Copies를 1 → 16으로 바꾸며 10초씩 | 아래 fps와 status |
| 10 | Copies 1로 돌리고 Sorting·Projection을 바꾸며 한 바퀴 돌기 | 깜박임이나 모양 차이 |
| 11 | Framework를 'R2 ARView'로 바꿔 1\~8을 다시 | ARView에서도 펭귄이 보이는가 |

3. 녹화 영상은 `~/Documents/resume_2026/4dgs/visionos-app/out/iphone-2026-12-08/`에 둔다(저장소에 넣지 않음).
4. 앱 파일 꺼내기: iPhone을 케이블로 연결하고 맥 터미널에서 실행한다. 기기 이름은 `xcrun devicectl list devices`에 나온다. 안 되면 Finder → iPhone → 파일 → 'Life-size 4D AR'에서 끌어온다.
   - `xcrun devicectl device copy from --device <기기 이름> --domain-type appDataContainer --domain-identifier com.example.LifeSize4DAR --source Documents --destination ~/Documents/resume_2026/4dgs/visionos-app/out/iphone-2026-12-08/documents`
   - 캡처를 PNG로: `python3 tools/ios_capture_to_png.py <위 documents 폴더>`
5. 앱이 안 뜨거나 꺼지면 그 시점의 Xcode 콘솔 마지막 부분을 붙인다.

## 기기 확인 순서 ('기기 준비됨' 이후 — 2026-12-01\~02 실기 결과 표시)
> 2026-12-01 저녁 \~ 2026-12-02 새벽 Apple Vision Pro(M2, visionOS 27.0.1) 실기 확인 결과(`out/device-2026-12-01/`, `out/captures/` 107개)를 각 항목에 표시했다(기기 반납 2026-12-02).

Xcode에서 `App/LifeSize4D.xcodeproj`를 열고 대상을 Vision Pro로(팀·서명은 사용자). 실행 뒤 Xcode 콘솔의 `[LifeSize4D]` 줄을 붙여 준다(PROMPTS.md B 양식).
0. **[안내 정정]** 앉아서(책상 앞) 할 때: 창의 **Distance**를 0.7 m 근처로 내리고 **Place in front of me**를 누른다. ~~책상·벽이 가리면 Room mesh occlusion을 잠시 끈다.~~ **주의(R2-1 실측 정정)**: 기기에서 **Room mesh occlusion**과 **Splat depth pass**를 모두 끄면 펭귄이 사라졌다(뒤에 방 메시 깊이와 splat 깊이가 모두 없으면 합성기가 깊이 0 픽셀을 버림). 책상·벽이 가릴 때는 거리를 줄이거나 트인 곳으로 옮기고, Room mesh occlusion을 잠시 꺼야 하면 반드시 **Splat depth pass를 먼저 켠 상태**에서 끈다. 서서 트인 쪽을 보고 하면 기본 1.5 m 그대로.
1. **G2 — `[완료]`**: 설정 그대로. **1.0.0부터 splat 깊이 단계 기본 켬(#49)** — 2026-12-01 결과(깊이 단계 꺼짐)와 같은 조건을 재현하려면 Debug에서 'Splat depth pass'를 끄거나 `LS4D_DEPTH_PASS=0`. 기본값 자체의 확인은 위 '기기 미확인 목록' 0번. 볼 것: 펭귄이 1.5 m 앞에 서서 재생되는가 / 두 눈 상이 맞는가(한쪽 눈씩 감아 보기) / 머리를 움직일 때 떨림. 붙일 것: `layer:` 줄(layout·views·foveation — 기대값 `rawValue: 2`, `views 2`, `foveation true`), `ARKit support:` 줄, `frame …` 줄 3개. 앱이 몰입 공간을 열자마자 끝나면 Xcode 콘솔에서 `Layer configuration not supported` 줄을 찾아 붙인다(코드 번호가 원인: `cp_error.h`). *(실측: `block1_console`·`block2_console.txt` — `layout rawValue: 2`, `views 2`, `foveation true`, `ARKit support` 전 항목 `true`, 90 Hz, `r1_hero_1~3`·`r1_front/side45/back`·`b3_cut1_hero_1·2.MP4`.)*
2. **G3 — `[완료]`**: `placement:` 줄의 floor 출처(`planeDetection`이면 정상, 처음 몇 초는 `fakeOrigin`일 수 있음)와 머리 높이(서 있으면 1.4\~1.8이어야 원점 = 바닥 가정이 맞음). 발이 바닥에 닿는가. 줄자 옆 사진(높이 = realHeightM). *(실측: `block1_console`·`block1_memo.txt` — `planeDetection`, 서 있을 때 머리 약 1.45\~1.52 m, 발 접지 정상, 줄자 약 1.1 m → `penguin_walk` `realHeightM = 1.0 m` 1:1 확정, D84 ①.)*
3. **G4 체크리스트 — `[완료 (일부 미확인)]`**
   - [x] **[완료]** 'Room mesh wireframe' 켜기: 초록 선이 실제 가구·바닥과 겹치는가, `frame` 줄의 `meshes` > 0 (`meshes 8`, `default_wirframe.PNG`, `wireframe.MP4`, `r2_1_*_wireframe.PNG`, `r6_wireframe.PNG`)
   - [x] **[완료]** 소파·의자 뒤에 서서 보면 펭귄이 가려지는가(사진). 경계가 3 cm쯤 뒤로 밀려 보이는 것은 `occluderBiasM` 때문(정상) (`r2_1_Room mesh occlusion_on/off*`, `R2_memo.txt`: 와이어프레임이 덮은 영역만큼 가리며 경계가 밀려 보이는 느낌)
   - [x] **[완료]** 바닥 메시가 발·그림자를 잘라먹지 않는가(잘리면 bias 0.05로) (`block1_memo.txt`: 바닥 접지 정상)
   - [x] **[완료]** 접촉 그림자가 발 아래 바닥에 붙어 보이는가, 가구 뒤에서는 가려지는가 (`r2_2_Contact shadow_off/on(×3)`, `R2_memo.txt`: 토글 시 약한 차이 감지, 사진상 차이 작음)
   - [x] **[완료]** 'Splat depth pass' 켜기 → 손을 펭귄 앞·뒤에 놓았을 때 가림이 맞는가, 가장자리 헤일로, `gpu` 값 변화 (`r2_5_Splat depth pass_*`, `R2_memo.txt`: 켬에서 손이 펭귄 뒤에 가려지나 겹친 영역 테두리 흐림; Block 2 GPU p95 끔 7.5\~7.6 ms → 켬 7.9\~8.9 ms(300프레임 구간; 전환 단기 구간 20·58프레임 6.66·7.81 ms 제외))
   - [ ] **[미확인]** 깊이 단계 켬/끔에서 머리를 움직일 때 떨림 차이 (별도 떨림 비교 메모 없음)
   - [x] **[완료 — 문제 발견]** 가상 콘텐츠가 없는 곳에서 손·패스스루가 이상하지 않은가(방 메시 깊이만 남는 영역) (`R2/R5/R6_memo.txt`, `r5_depth_*`, `r6_depth_*`: 뒤에 방 메시가 없는 곳에서 깊이 패스 끔이면 펭귄 상반신·머리 사각 블록 소실, 켬이면 흐린 테두리만 계단 깎임)
   - [x] **[완료]** 'Solid' 끄고 켜며 t 양 끝에서 비침 차이 확인 (`r2_6_solid_on/off*`, `r2_6_solid.MP4`, `R2_memo.txt`: 끄면 클립 끝 테두리 흐림)
   - [x] **[완료]** 프레임: interval 평균이 11.1 ms 근처인가. 넘으면 Render quality를 낮추고 다시 기록 (Block 2 Release `frames-*.csv` 11개 전 구간 p95 11.11 ms, 12 ms 초과 0건)
4. **색감 조절(이슈 #1) — `[완료]`**: 같은 자리·같은 방 조명에서 (a) 기본값, (b) Exposure·Temperature·Saturation을 방에 맞춘 상태로 사진 2장. 맞춘 세 값과 방 조명(전구색/주광색 등)을 적어 붙인다. Temperature를 끝까지(+1) 올려도 모자라면 알려 준다(`temperatureStops` 0.5를 키울지 결정, DESIGN.md 4절 가정). 'Reset color'를 누르면 처음 모습으로 돌아오는가. *(실측: `block3_memo.txt`, `b3_color_default/matched_*.PNG` — 주광색 형광등 `Exposure −0.5 EV`, `Temperature +0.20`, `Saturation ×1.00`. `Reset color` 별도 확인은 미확인.)*
5. **배치 편집·원안 ↔ 수정안(이슈 #2) — `[미확인 (일부 간접 확인)]`**: 가림이 생기는 자리(소파·의자 뒤)에 놓고 'Save original' → X·Z·Yaw로 옮겨 가림을 벗어나게 → 'Save revision' → 'Original ↔ Revision'을 몇 번. 볼 것: 전환이 바로 되는가, 펭귄 동작(t)이 끊기거나 처음으로 돌아가지 않는가, Pause를 켠 채 전환해도 멈춘 자세 그대로인가. 붙일 것: `compare:`·`placement: variant …` 줄. 찍을 것: 같은 자리에서 원안·수정안 사진 또는 화면 녹화(핵심 장면). *(결과: `R6_memo.txt`·`r6_ghost*`에서 원안 저장·이동·잔상은 동작했으나, `Original ↔ Revision` 반복 전환과 `compare:` 콘솔 로그는 기기에서 미기록.)*
6. **촬영 모드 창(이슈 #3) — `[완료 (일부 미확인)]`**: 앱을 켜면 Debug가 접혀 있고 Pause · t · 배치 · 색감만 보이는가. 'Debug'를 눌러 펼치고 접기, 펼친 안의 스위치(예: Floor grid)가 전처럼 동작하는가, 상태 줄이 1초마다 바뀌는가. Debug에서 Immersive space를 끄면 창 위에 'Open immersive space'가 나타나고 누르면 다시 열리는가. *(결과: Block 2·R2·R5·R6에서 접힌 Debug를 펼쳐 토글·슬라이더를 실제 조작함; `Open immersive space` 복구 단독 확인은 미확인.)*
7. **프레임 CSV — 깊이 단계 끔/켬 × 300프레임 × 3회(이슈 #4) — `[완료 (Block 2) / 건너뜀(사용자 판단: 새벽 R5-4·R6 발열 구간)]`**: Xcode → Product → Scheme → Edit Scheme… → Run → Arguments → Environment Variables에 `LS4D_CSV` = `1`, `LS4D_CSV_FRAMES` = `300`을 넣고 실행. 서서 펭귄을 바라보고(머리를 크게 움직이지 않기) 첫 파일(깊이 단계 끔)이 다 찰 때까지 약 4초(90 Hz) 기다린 뒤 Debug에서 'Splat depth pass'를 켬 → 0.5초 뒤 새 파일이 300프레임을 채우면 끔 … 이렇게 **5번 바꿔 파일 6개**(끔 3 · 켬 3). 콘솔에 `frame CSV: file N … depthPass …`가 6줄 나와야 한다. *(실측: 14번 A/B/C와 함께 Block 2 Release에서 `documents/frames-*.csv` 11개 확보 — 전 구간 p95 11.11 ms, GPU p95 끔 7.5\~7.6 ms / 켬 7.9\~8.9 ms(300프레임 구간; 전환 단기 구간 20·58프레임 6.66·7.81 ms 제외), 모두 `nominal`. 새벽 R5-4·R6 frames CSV는 발열 성능 최적화가 프로젝트 목적이 아니므로 사용자 판단으로 건너뜀.)*
   - 꺼내기(맥 터미널, 저장소 폴더, 기기 연결 상태): `xcrun devicectl device copy from --device <기기 이름 또는 UDID> --domain-type appDataContainer --domain-identifier <번들 ID> --source Documents --destination out/device-csv` → `out/device-csv/`에 `frames-*.csv`. 번들 ID는 지금 `com.example.LifeSize4D`(사용자가 바꾸면 그 ID).
   - Xcode로 꺼내기(대안): Window → Devices and Simulators → 기기 선택 → Installed Apps에서 LifeSize4D 선택 → 아래 '⋯'(톱니) → Download Container… → 저장한 `.xcappdata`를 Finder에서 우클릭 → 패키지 내용 보기 → `AppData/Documents/frames-*.csv`. (Xcode 15\~16에서 쓰던 메뉴 이름. 27.2에서 이름이 다르면 알려 달라 — 확인 안 됨)
   - 붙일 것: CSV 6개(또는 `out/device-csv/` 폴더째), 콘솔의 `frame CSV:` 줄과 `frame …` 줄 몇 개. 열 상태(`thermalState`)가 `serious` 이상이면 잠시 쉬었다가 다시.
8. **추적이 제한될 때 배치 보류(이슈 #10·#41) — `[완료 (카메라 가림 8회) / 미확인 (제한 중 창 조작·복원 순서·#48 안내)]`**: 펭귄이 보이는 상태에서 (a) 손바닥으로 기기 앞 카메라들을 2\~3초 가리거나 아주 어두운 곳을 보게 한다 → 창의 `Tracking:` 줄이 `limited` 또는 `noAnchor`로 바뀌는가(Xcode 콘솔 `tracking: …`). (b) 가린 채로 'Place in front of me'를 누른다 → 펭귄이 그 자리에 그대로 있고 창에 `placement on hold`, 콘솔 `placement: request held …`. (c) 손을 떼고 다른 방향을 본다 → 회복되는 순간 지금 보는 방향 앞에 다시 놓이고 콘솔 `placement: tracking recovered …`·`… (re-placed after tracking recovered)`. 붙일 것: `tracking:`·`placement:` 줄 전부. 가려도 `tracked`에서 바뀌지 않으면 그대로 알려 준다(기기에서 제한 상태를 만드는 방법을 다시 찾는다). 앱을 처음 켤 때 추적이 늦게 잡히면 `Tracking: … placement on hold` 뒤 첫 배치가 되는 것도 정상. *(실측: `R3_console.txt`·`R3_memo.txt`·`R3-1.MP4` — 카메라 가림 8회 모두 `noAnchor`(`limited` 0회), 펭귄 X/Z `(1.68, −0.77)`·yaw `−90.5°` 8회 동일 유지; 첫 회복 직후 바닥 높이 `0.669 m`가 약 1.2초(109프레임) 적용됐다가 `0.001 m`로 복귀, 나머지 7회 ±3 cm.)*
   - **[미확인] 창 값·바닥 높이 보류(이슈 #41)**. 제한 중 거리·X/Z·yaw를 바꾸거나 원안·수정안을 전환한다. 본체와 잔상의 월드 위치·향은 유지되고 회복되는 첫 프레임에 최신 배치가 적용되어야 한다. 바닥 높이는 #51 이후 회복 직후 10 cm 넘게 바뀌면 1.5초 안정될 때까지 보류하므로, 여기서는 배치만 보고 높이는 아래 '[미확인] 회복 직후 바닥 높이 보류'에서 따로 본다. **붙일 것**은 제한 시작부터 회복 첫 배치까지의 `tracking:`·`placement:` 줄과 제한 중 바꾼 창 값이다.
   - **[미확인] 회복 직후 바닥 높이 보류(이슈 #51)**. (a)\~(c)를 몇 번 반복한다. 볼 것: 회복 직후 바닥 높이가 10 cm 넘게 바뀌면 펭귄이 뜨지 않고 그대로 있다가, 같은 값이 1.5초 이어질 때만 옮겨지는가. ±3 cm 변화는 바로 따라가는가. **붙일 것**은 `tracking:`·`floor: deferring recovery height …` 줄과 그 뒤 몇 초의 `frame …` 줄(`floor` 값)이다. 앱을 켠 뒤 첫 바닥 감지는 지연 없이 적용되어야 한다.
   - **[미확인] 복원·저장(이슈 #39·#41)**. 11번에서 표시점을 미리 잡은 뒤, 제한 중 Place → Restore와 Restore → Place를 각각 시도한다. 첫 순서는 기존 보류 요청이 지워지고 회복 때 복원 위치가 표시된다. 둘째 순서는 새 요청이 보류됐다가 처리된다. 복원 접수 뒤 제한 중에도 Save를 눌러 저장할 수 있다. **붙일 것**은 두 순서의 `tracking:`·`placement:`·`layout: restored` 줄과 Save 뒤 `layout: saved` 줄 또는 창의 저장 상태다.
   - **[미확인] 복원 위치 안내(#48)**. 제한 중에는 'Position will update when tracking recovers'를 표시한다. 회복해서 그린 위치에 따라 'Layout restored' 또는 'Placed in front after loading the layout'로 끝난다. **기기 미확인**. 실제 패스스루에서 안내가 위치 반영과 맞는지 보려면 창 상태와 `layout:`·`placement:` 줄을 함께 확인한다.
9. **배치 최소 앞 거리(이슈 #22) — `[미확인]`**: Distance를 0.5 m로 두고 Z(toward you +)를 끝까지(+1.50) 당긴다 → 펭귄이 0.5 m 앞에서 멈추고(발밑·뒤로 가지 않음) Z 아래에 `Too close: stays 0.50 m in front`. Z를 0으로 돌리면 문구가 사라지는가(창 높이는 그대로). 붙일 것: `placement:` 줄(object 좌표, 묶였으면 끝에 `(front clamped to 0.50 m)`). *(기기 로그 미기록; `SplatCore` 단위 테스트 통과.)*
10. **#23 재현 — 시스템이 몰입 공간을 닫은 뒤 다시 열기(코드는 아직 안 고침) — `[미확인]`**: 목적은 '앱 밖의 동작으로 몰입 공간이 닫혔을 때 창이 그걸 알고 다시 열 수 있는가'를 확인하는 것. *(참고: `block1_memo.txt`에 홈 복귀·재착용 시 창만 보이거나 펭귄만 보이는 관찰은 있으나 아래 1\~5단계 체계적 재현·콘솔/캡처는 미수행 → 이슈 #23 `needs-device`.)*
    1. 앱을 켜서 펭귄이 보이는 상태, 창의 Debug는 접힌 채(창 맨 위에 'Open immersive space' 버튼이 **없어야** 정상).
    2. 앱 밖의 동작으로 몰입 공간을 닫는다. 하나씩 따로 해 보고 각각 기록: (a) Digital Crown을 한 번 눌러 홈 화면으로, (b) 홈 화면에서 다른 앱을 열기, (c) 다른 앱의 몰입 공간(예: 환경)을 열기. 어느 동작이 몰입 공간을 닫는지는 확인 안 됨(가정) — 펭귄이 사라지면 닫힌 것.
    3. LifeSize4D 창으로 돌아와서 볼 것: 창 맨 위에 'Open immersive space' 버튼이 보이는가(이슈의 예상: **안 보인다**). Debug를 펼쳐 'Immersive space' 토글이 켜짐/꺼짐 중 무엇인가.
    4. 다시 열기: 버튼이 보이면 한 번 누른다. 안 보이면 Debug의 'Immersive space'를 껐다 켠다. 펭귄이 다시 나오는가, 몇 번 눌러야 했는가.
    5. 붙일 것: 2단계 동작마다 Xcode 콘솔의 `layer invalidated, render loop ends` · `immersive space opened` · `immersive space failed to open` 줄(있는 것만, 시각 포함), 3단계 창 사진 한 장, 4단계 결과. 이 결과로 #23의 고칠 방법(몰입 공간 쪽 `onDisappear`·`scenePhase`로 `showImmersiveSpace`를 맞출지)을 정한다.

11. **바닥 표시점 정합 — 저장·다시 열기(이슈 #11) — `[완료 (반복 지정·재실행 복원 육안 확인) / 건너뜀(사용자 판단: 5단계 줄자 실측) / 미확인(#52 공간 핀치 확정)]`**: 준비 — 마스킹 테이프로 바닥에 X 표시 두 개: A(원점)·B(방향점), **1.5 m 이상** 떨어지게. 펭귄은 A·B 근처에 둘 것(멀수록 축 오차가 커짐). 줄자. *(실측: `documents_final/registration.csv` 12행, `R4-1`/`R4-4` 콘솔, `R4_memo.txt`, `R4_1·2.MP4`, `R4-2_1~5.PNG` — 같은 실행 재지정 5회: 펭귄 2.3\~2.9 cm, 원점 2.3\~2.7 cm, 먼 방향점 3.6\~8.2 cm, 축 −1.58°\~+0.91°; 재실행 기준선 차 6회: −3.5\~+2.8 cm; 복원 육안 확인 "거의 같은 자리", `window check 0.0 mm`. 5단계 줄자 실측은 사용자 판단으로 건너뜀, 2026-12-02 05:16.)*
    1. **핀치 지정**: 창 'Floor marks'를 펼친다 → Input = **Pinch** → 'Mark floor points' → A를 보고 핀치(빨간 점이 A 위에 찍히는가) → B를 보고 핀치(초록 점이 B 위에, 펭귄 발밑에 청록 점). 같은 A·B를 **5번** 반복('Mark floor points'부터). 볼 것: 점과 테이프의 어긋남(눈대중 cm). 붙일 것: `floor mark:`·`registration:` 줄 전부 — `vs previous`의 origin·direction cm가 반복 편차, `ray origin to head`가 수 cm이면 광선 좌표계 가정이 맞다(수십 cm 이상이면 그대로 알려 줌).
    2. 점이 테이프에서 3 cm 넘게 어긋나거나 엉뚱한 곳에 찍히면(점이 안 찍혀도) Input = **Head ray**로 같은 5번. 흰 조준점을 표시점에 맞춘 상태에서 몰입 공간을 향해 핀치한다. 창의 'Mark here'도 같은 입력이다. 아래 단계는 편차가 작은 입력으로 한다. **기기 미확인(#52)**. 실제 핀치가 점 하나만 확정하고 조준점과 일치하는지 확인한다. `floor mark: headRay` 로그와 `registration.csv` 행을 붙인다.
    3. **저장**: 'Place in front of me'와 X·Z·Yaw로 펭귄을 A·B 근처에 놓고(원안·수정안도 저장해 두면 함께 확인됨) A·B를 지정 → 'Save layout' → 청록 점(펭귄 바닥 기준점) 위에 테이프로 C 표시. 붙일 것: `layout: saved …` 줄.
    4. **앱 완전 종료 → 다시 열기**: Xcode에서 Stop(■) 뒤 다시 Run(또는 기기에서 앱을 닫고 다시 실행). 펭귄이 처음엔 머리 앞에 놓이는 것은 정상.
    5. **복원 5회 — `[육안 확인 완료 / 줄자 실측 건너뜀(사용자 판단)]`**: 'Mark floor points'로 A·B → 'Restore layout'(표시점을 지정해야 켜짐) → 청록 점 중심과 테이프 C 중심 사이를 줄자로 잰다(cm, 0.5 cm 단위). 펭귄 방향, 창의 슬라이더·'Showing:'·색감이 저장 때와 같은가. 다시 'Mark floor points' → 'Restore layout' … 모두 5번.
    6. 붙일 것: 측정 5개(cm)와 쓴 입력, `registration:`·`layout: restored …` 줄(특히 `vs saved baseline`·`window check`), CSV. 꺼내기(맥 터미널, 저장소 폴더, 기기 연결): `xcrun devicectl device copy from --device <기기 이름 또는 UDID> --domain-type appDataContainer --domain-identifier <번들 ID> --source Documents --destination out/device-issue11` → `out/device-issue11/`에 `registration.csv`·`layout.lifesize4d.json`.
    - 예측(DESIGN.md 6절 '바닥 표시점'): Pinch는 표시점당 3\~4 cm(시선 1° 가정) → 펭귄이 A에서 2 m면 7\~9 cm. Head ray는 표시점당 약 1 cm → 약 3 cm.
12. **손 관절 기록(이슈 #13, 선택 — 시간이 남을 때) — `[건너뜀(사용자 판단: R6-2, 2026-12-02 04:12 — 기록 도구만 있고 인식은 미구현)]`**: 몰입 공간이 열린 상태(펭귄이 보임)에서 창 Debug를 펼쳐 아래 'Hand joint log'.
    1. 조건 태그를 지금 상태로 고른다: Lighting(bright = 평소 방 조명 / dim = 조명을 줄인 방), Ring(반지 낌 여부), Sleeve(bare = 손목 드러남 / sleeve = 소매가 손목을 덮음).
    2. 'Start' → 처음이면 손 추적 권한 창에서 허용. 콘솔 `hand log: joint order matches …`·`hand log: recording hands-<시각>-<태그>.csv`. 창의 행 수가 1초마다 늘어야 한다(양손이 보이면 초당 약 180행 예상).
    3. 1\~2분 동안 손을 앞에 두고 엄지를 검지 옆면에 대고 문지르기·두드리기 같은 작은 동작을 섞는다(동작 메모를 시각과 함께 적어 두면 나중에 맞추기 쉽다). → 'Stop' → 콘솔 `hand log: stopped, N rows …`.
    4. 조건을 바꿔 반복(가능한 만큼: bright/dim × 반지 × 소매).
    5. 붙일 것: `hand log:` 줄 전부. 행 수가 0에서 안 늘면 `ARKitSession.run failed`나 권한 줄을 붙인다(별도 세션 가정이 틀린 경우 — DESIGN.md 9절). 꺼내기(맥 터미널, 저장소 폴더, 기기 연결): `xcrun devicectl device copy from --device <기기 이름 또는 UDID> --domain-type appDataContainer --domain-identifier <번들 ID> --source Documents --destination out/device-hands` → `out/device-hands/hands-*.csv`.
13. **원안 잔상(이슈 #9) — `[완료]`**: 가구 뒤처럼 가려지는 자리에 놓고 'Save original' → X·Z로 옮겨 'Save revision' → **Ghost at original** 켜기. 볼 것: 원안 자리에 반투명 펭귄이 같은 동작(t)으로 보이는가, 가구 뒤면 잔상도 가구에 가려지는가, 'Original ↔ Revision'으로 원안을 보면 잔상이 사라지고 수정안으로 돌아오면 다시 나타나는가, 잔상 너머로 방이 비쳐 보이는가(30%가 사진에서 너무 옅거나 진하지 않은가), Debug에서 깊이 단계를 켜고 머리를 좌우로 움직일 때 잔상만 흔들리지 않는가(잔상 레이어는 깊이를 쓰지 않는다. 1.0.0부터는 Edge depth가 켜진 패스에서 깊이가 비어 있는 잔상 픽셀에 잔상 무게중심 깊이를 채우므로, Edge depth 켬·끔에서 각각 본다 — 기기 미확인). 붙일 것: `placement: … | ghost (x, z) yaw …` 줄, 켰을 때와 껐을 때의 `frame …` 줄(`cpu sort`·`gpu`). 찍을 것: 같은 자리에서 '수정안 + 잔상' 사진 1장(포트폴리오 핵심 컷). *(실측: `R6_memo.txt`, `r6_ghost*.PNG` — 실제 방 위 반투명 및 너머 가구 비침 확인; 뒤에 방 메시가 없을 때 깊이 미기록으로 인한 사각 블록 깨짐도 함께 발견.)*
14. **깊이 단계 컬링(이슈 #5) — 깊이 끔 / 켬 / 켬 + 컬링 × 300프레임 × 3회 — `[완료]`**: 7번과 같이 `LS4D_CSV=1`, `LS4D_CSV_FRAMES=300`으로 실행하고, Debug에서 'Splat depth pass'와 'Depth pass culling'을 바꿔 가며 A(깊이 끔) → B(깊이 켬) → C(켬 + 컬링) 순서로 3번 돌린다(파일 9개). CSV 헤더 끝의 `depthCull=true|false`와 콘솔 `frame CSV: file N … depthPass … depthCull …`으로 구분된다. 볼 것: C에서 손을 펭귄 앞뒤로 움직일 때 손 가림이 B와 같아 보이는가(깊이는 같아야 함). 붙일 것: CSV 9개, `frame …` 줄 몇 개(`depthPass on, culled`). *(실측: Block 2 Release `documents/frames-*.csv` 11개 — A 3회·B 3회·C 3회 + 전환 단기 B 2회, 전 구간 90 Hz p95 11.11 ms, C GPU p95 7.86\~8.71 ms.)*
15. **방 조명 자동 색(이슈 #15) — `[완료]`**: 밝은 방에서 펭귄을 보며 색감 슬라이더를 방에 맞춘 뒤 'Auto (room light)'를 켠다(창 문구가 'Adding +0.0 EV, temperature +0.00'). 그다음 (a) 방 불을 끄거나 줄이고, (b) 전구색 조명만 켠다. 볼 것: 펭귄이 몇 초 안에 방과 함께 어두워지거나 따뜻해지는가, 너무 많이·적게 바뀌지 않는가, 흔들리지 않는가. 'Auto'를 끄면 슬라이더 값으로 돌아오는가. 처음에 창 문구가 'not available'이면 `ARKit support:` 줄의 `light=` 값과 `ARKit:` 오류 줄을 붙여 준다. 붙일 것: 밝을 때·어두울 때 같은 자리 사진 2장(Auto 켬), 콘솔 `room light: …` 줄 몇 개(밝을 때·어두울 때). *(실측: `R2_console.txt`, `R2_memo.txt`, `r2_4_*.PNG` — `ARKit support: light=true`, 밝기 변화 감지 후 지연이 있으며 2\~3단계 이산적으로 밝기·색온도 적용 확인.)*

## 함정·주의
- **GitHub Markdown에서 범위 표시 `~`**: 한 문단에 홑 `~`가 두 번 나오면(예: `2026-12-01~02 … #49~#52`) GitHub이 그 사이를 취소선으로 그린다. 코드 표기 밖의 범위는 `\~`로 적는다(화면에는 `~`). 2026-12-05 README·CHANGELOG·HANDOFF를 이렇게 고쳤다(Codex 리뷰, PR #73). 2026-12-06에는 나머지 문서(기기 README·DESIGN·INTERACTION·BRIEF·SPLATV_SPEC·ai-log-before-git)도 고쳤다(이슈 #76·#78). 확인: `gh api markdown -f mode=gfm -F text=@파일 | grep -c '<del>'`. 의도한 `~~취소선~~`은 HANDOFF 2·DESIGN 2·INTERACTION 2개다.
- **GitHub Markdown에서 굵게 뒤의 조사**: 닫는 `**` 바로 앞이 문장부호(백틱·따옴표·링크의 `)`)이고 바로 뒤에 조사 같은 글자가 오면 굵게가 풀리고 `**`가 화면에 그대로 남는다(예: `` **`0.669 m`**로 ``, `**[파일](경로)**에`). 굵게를 안쪽으로 넣는다(`**0.669 m**로`, `[**파일**](경로)에`, `'**목록**'에`). 2026-12-06 기기 README·ARCHITECTURE(이슈 #76)와 README·DESIGN·`Packages/ScenePath/README.md`(이슈 #78)의 이런 곳을 고쳤다. 확인: 렌더 결과의 코드 밖에 `**`가 남는지 본다.
- json 카메라 그대로 보면 오브젝트가 거꾸로다. **축은 자산마다 다르다**(DESIGN.md 7절 표): 위는 cat_rotate만 −y, 정면은 +x / −x / +z / 비스듬함. 사이드카 없이 새 자산을 쓰지 말 것.
- 모든 동물 자산의 trbf_center = trbf_scale = 0.5(SPEC의 '0\~0.5'와 다름) → 웹 식 그대로면 t 양 끝에서 전체가 0.37배로 흐려진다. 앱 기본은 솔리드 모드(DESIGN.md 8절). G1 비교는 솔리드 없이.
- 파일의 splat 수에는 0으로 채운 자리가 들어 있다(penguin_walk 60,416 중 325). 읽을 때 뺀다.
- 셰이더는 `Renderer/Sources/SplatCore/Shaders/SplatShaders.metal` 하나를 실행 중 소스 컴파일한다. Swift 쪽 구조체(`ShaderTypes.swift`: FrameUniforms 304 B, ObjectUniforms 96 B / `SceneExtras.swift`)와 크기를 맞출 것.
- 2.5 시뮬레이터는 머리 위치가 (0,0,0) → 가짜 바닥이 '머리 아래 1.6 m'. 카메라가 정면만 보므로 발까지 보려면 `LS4D_DISTANCE=3`.
- `#available(visionOS 26.0, *)` 분기(`FrameRenderer.swift`, `LifeSize4DApp.swift`, `WorldSensing.swift`)는 2.5 시험 실행용이다. 지우지 말 것.
- **render quality는 포비에이션이 켜져 있을 때만** 설정한다(`maxRenderQuality`·`renderQuality`). 꺼진 상태에서 설정하면 레이어 생성이 -18로 실패하고 프로세스가 중단된다(SDK `cp_error.h` 116\~119행, 27.2 시뮬레이터에서 실측). 포비에이션이 꺼지면 'Render quality' 슬라이더는 효과가 없다.
- 27.2 시뮬레이터에서 `--console-pty`로 띄운 앱이 오류 없이 끝나면 앱 로그가 아니라 시스템 로그(`simctl spawn … log show`)에 원인이 있다.
- penguin_walk는 t가 커질수록 최저점이 약 30 mm 올라간다(자산 특성, 다른 자산은 2\~63 mm). 접지는 모든 t의 최저점 기준이라 t = 1 근처에서 살짝 떠 보일 수 있다.
- `build/`와 일반 하네스·시뮬레이터 산출물은 다시 만들 수 있지만, **`out/captures/`·`out/device-2026-12-01/`은 기기 반납 뒤 다시 만들 수 없다 — 지우거나 정리 명령(`git clean -X` 등)을 쓰지 말 것.**
- 시뮬레이터 카메라(머리 (0,0,0), 정면)는 약 3 m 안쪽 바닥을 못 본다 → 바닥 점·격자를 보려면 표시점·오브젝트를 3 m 넘게 둔다(이슈 #11).
- 창의 Debug를 펼치면 창이 시뮬레이터 화면보다 길어진다(아래 'Hand joint log'의 상태 줄이 잘림, 이슈 #13). 기기에서는 창을 옮겨 본다.

## 2026-12-05 (Opus 5.5) 바꾼 파일 — 이슈 #49·#50·#56(R3-1·R3-2·R3-8)
- #49(PR #57): `App/LifeSize4D/RenderSettings.swift`(`splatDepthPass = true`), `docs/DESIGN.md` 9절 '기기 실측', 증거 `docs/evidence/issue-49/`
- #50(PR #58): 새 파일 `Renderer/Sources/SplatCore/Shaders/EdgeDepthShaders.metal`·`Renderer/Tests/SplatCoreTests/EdgeDepthTests.swift`·`tools/check_depth_coverage.py`·`tools/test_check_depth_coverage.py`. `SplatRenderer.swift`(스텐실 파이프라인, `configureEdgeDepth`·`encodeEdgeDepth`·`edgeDepthUsage`), `SceneExtras.swift`, `ShaderTypes.swift`, `Package.swift`, 하네스 `--edge-depth`, 앱 `RenderSettings`·`DebugControls`·`FrameRenderer`. DESIGN 5절, 증거 `docs/evidence/issue-50/`
- #56(R3-8): `docs/HANDOFF.md`(기기 상태·현재 상태·기기 미확인·측정값), `CHANGELOG.md`(1.0.0), `README.md`(상태·테스트 수), `CLAUDE.md`(기기 상태). 후속 이슈 #68

## 2026-12-05 (Codex) — 이슈 #39 등록 CSV 헤더

- **바닥 등록 CSV 파일 찾기(#39)**. `Documents/registration.csv`의 헤더가 다르면 기존 파일을 보존한다. 현재 헤더와 같은 `registration-<UTC시각>.csv`를 쓰거나 처음이면 만든다. 분석 도구에는 보고 싶은 파일을 명시한다. **기기 미확인**. 실제 기기 앱 업그레이드의 Documents 유지 여부는 확인하지 않았다.

## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #39 앞 건(복원과 보류 요청)
- `Renderer/Sources/SplatCore/PlacementHold.swift`(`acceptRestoredPlacement`), `Renderer/Tests/SplatCoreTests/PlacementHoldTests.swift`(4개 추가)
- 연결만: `App/LifeSize4D/TrackingHold.swift`(`PlacementTrackingMonitor.acceptRestoredPlacement` — 로그·창 상태), `FrameRenderer.swift`(복원 블록 1줄), `FloorRegistrationModel.swift`(시험 훅 `restore@<초>`)
- 문서 `docs/DESIGN.md`(6절 '바닥 표시점'), `docs/HANDOFF.md`, `CHANGELOG.md`, 증거 `docs/evidence/issue-39/`

## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #15 방 조명 자동 색
- 새 파일: `Renderer/Sources/SplatCore/AmbientLight.swift`(`AmbientLightReading`·`AutoLightCorrection`·`AmbientLightEstimator`·`EnvironmentCubeAverager`), `Renderer/Tests/SplatCoreTests/AmbientLightTests.swift`(15개), `App/LifeSize4D/RoomLight.swift`(`RoomLightTracker`)
- `Shaders/SplatShaders.metal`(`averageEnvironmentCube` 커널만 추가), `App/LifeSize4D/WorldSensing.swift`(공급자, `onEnvironmentProbe`), `RenderSettings.swift`(`isAutoLightEnabled`, `LS4D_AUTO_LIGHT`, SharedRenderState의 추정기), `LifeSize4DApp.swift`(켤 때 기준), `FrameRenderer.swift`(연결, 색 합산), `ControlView.swift`(`AutoLightRow`), `DebugControls.swift`(기준 버튼)
- 문서 `docs/DESIGN.md`(4절 '방 조명', 12절), `docs/HANDOFF.md`, `CHANGELOG.md`
## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #5 깊이 단계 해석적 컬링
- `Renderer/Sources/SplatCore/Shaders/SplatShaders.metal`(function constant `kIsDepthCullEnabled`, `kDepthCullMargin`), `SplatRenderer.swift`(깊이 파이프라인 끔·켬, `isDepthCullEnabled`, `depthCullQuadRadius`), `FrameTelemetry.swift`(`FrameRunConditions.isDepthCullEnabled`, 헤더 `depthCull`)
- `Renderer/Sources/SplatHarness/main.swift`(`--depth-cull`, 원시 깊이 `_depth.f32`), 테스트 `DepthCullTests.swift`(3개)·`FrameTelemetryTests`(1개)
- `App/LifeSize4D/RenderSettings.swift`(`isDepthCullEnabled`, `LS4D_DEPTH_CULL`), `DebugControls.swift`(토글), `FrameRenderer.swift`(연결, 로그), `FrameRecorder.swift`(로그)
- 문서 `docs/DESIGN.md`(5절 '해석적 컬링', 12절), `docs/HANDOFF.md`, `CHANGELOG.md`(Performance), 증거 `docs/evidence/issue-5/`

## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #11 바닥 표시점 정합
- 새 패키지 `Packages/SpaceModel/`(`FloorFrame`·`FloorPose`, `MarkCapture`, `FrameDeviation`·`RegistrationRecord`·`RegistrationCSV`, `LayoutDocument`; 테스트 27개, ScenePath에 의존), `tools/verify.sh`(SpaceModel 단계), PR 템플릿 문구
- 새 파일: `App/LifeSize4D/FloorRegistrationModel.swift`(`FloorRegistrationLink`·`FloorRegistrationModel`, 저장·복원·CSV·시험 훅), `FloorRegistrationControls.swift`(접힌 'Floor marks'), `Renderer/Sources/SplatCore/PlacementRestore.swift` + `PlacementRestoreTests.swift`(6개)
- 연결만: `FrameRenderer.swift`(복원 기준 자세 받기, 프레임 스냅샷·바닥 점), `ControlView.swift`(섹션 1줄), `RenderSettings.swift`(`SharedRenderState.floorRegistration`), `LifeSize4DApp.swift`(`AppModel.floorRegistration`, `onSpatialEvent`), `project.pbxproj`(SpaceModel 패키지)
- 문서 `docs/DESIGN.md`(0·6·11·12절), `docs/HANDOFF.md`(기기 확인 11번), `CHANGELOG.md`, `docs/ai-log.md`, 증거 `docs/evidence/issue-11/`. 원본 `out/issue11/`. 시뮬레이터 기기 `LifeSize4D-AVP-floor` 생성


## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #13 손 관절 기록
- 새 파일: `Renderer/Sources/SplatCore/HandJointTelemetry.swift`(`HandRecordingConditions`·`HandJointSample`·`HandJointCSV`), `Renderer/Tests/SplatCoreTests/HandJointTelemetryTests.swift`(6개), `App/LifeSize4D/HandRecorder.swift`(`HandRecorder`·`HandCSVWriter`), `App/LifeSize4D/HandRecordingControls.swift`
- 연결만: `LifeSize4DApp.swift`(`AppModel.handRecorder`), `DebugControls.swift`(섹션, `LS4D_HAND_LOG` 자동 시작)
- 문서 `docs/DESIGN.md`(9·11·12절), `docs/HANDOFF.md`(기기 확인 12번), `CHANGELOG.md`, 증거 `docs/evidence/issue-13/`. 원본 `out/issue13/`

## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #9 원안 잔상
- `Renderer/Sources/SplatCore/SplatRenderer.swift`(`SplatObject.opacity`, 숨김 생략, 정렬 결과 분할 `partition`, `encodeTranslucentLayer`·풀스크린 곱하기 파이프라인, `encodeDraw`는 레이어 제외), `Shaders/SplatShaders.metal`(풀스크린 삼각형·곱하기 프래그먼트만 추가, splat 셰이더는 그대로), `SceneExtras.swift`(와이어프레임 분리 `encodeOccluderWireframe`, 데칼 `shouldDrawUnderExistingColor`), `Placement.swift`(`ghostPose(current:)`, `ghostOpacity`)
- `Renderer/Sources/SplatHarness/main.swift`(`--ghost-x/--ghost-z/--ghost-opacity`, 그리기 순서를 앱과 같게), 테스트 7개(`SplatCoreTests` 4 · `PlacementTests` 3)
- `App/LifeSize4D/FrameRenderer.swift`(오브젝트 2개, 잔상 갱신, 그리기 순서, placement 로그 `ghost`), `PlacementModel.swift`(`PlacementState.ghostPose`, `LS4D_GHOST`), `LifeSize4DApp.swift`(`isOriginalGhostEnabled`), `PlacementControls.swift`(토글)
- 문서 `docs/DESIGN.md`(5절 순서, 6절 '원안 잔상', 11절 가정 10, 12절), `docs/HANDOFF.md`, `CHANGELOG.md`, `docs/ai-log.md`, 증거 `docs/evidence/issue-9/`
## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #10 추적 제한 시 배치 보류
- 새 파일: `Renderer/Sources/SplatCore/PlacementHold.swift`(`PlacementTracking`·`PlacementHold`), `Renderer/Tests/SplatCoreTests/PlacementHoldTests.swift`(9개), `App/LifeSize4D/TrackingHold.swift`(`DeviceAnchor` → 추적 상태, `PlacementTrackingMonitor`, `TrackingTestHook`, `TrackingStatusRow`)
- 연결만: `FrameRenderer.swift`(배치 블록 — 판단기 호출, 바닥에는 추적된 머리만, `(re-placed …)` 꼬리표), `RenderSettings.swift`(`SharedRenderState.placementTracking`), `PlacementControls.swift`(`TrackingStatusRow()` 한 줄)
- 문서 `docs/DESIGN.md`(6절), `docs/HANDOFF.md`, `CHANGELOG.md`, 증거 `docs/evidence/issue-10/`(창 캡처 2장, 콘솔 발췌). 원본 `out/issue10/`
## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #22 배치 최소 앞 거리, #23 재현 절차
- `Renderer/Sources/SplatCore/Placement.swift`(`minimumDistanceM` 0.1 → 0.5 m = `distanceRangeM.lowerBound`, `requestedForwardDistanceM`·`forwardDistanceM`·`isForwardDistanceClamped`, `resolved(in:)`), `Renderer/Tests/SplatCoreTests/PlacementTests.swift`(5개 추가), `App/LifeSize4D/PlacementControls.swift`('Too close' 한 줄)
- 문서 `docs/DESIGN.md`(6절), `docs/HANDOFF.md`(기기 확인 9·10번), `CHANGELOG.md`

## 2026-12-01 (Opus 5.5) 바꾼 파일 — 이슈 #4 프레임별 CSV
- 새 파일: `Renderer/Sources/SplatCore/FrameTelemetry.swift`(`FrameRunConditions`·`FrameRunInfo`·`FrameSample`·`FrameCSV`·`FrameIntervalStats`·`FrameCSVGate`), `Renderer/Tests/SplatCoreTests/FrameTelemetryTests.swift`(13개), `App/LifeSize4D/FrameRecorder.swift`(`LS4D_CSV`·`LS4D_CSV_FRAMES`, 직렬 큐 파일 쓰기, 빌드 시각·OS·기기·열 상태·추적 상태 이름)
- `App/LifeSize4D/FrameRenderer.swift`(drawable별 행, command buffer 번호·라벨, 완료 콜백에서 GPU 시각, 간격 평균 분모)
- 문서 `docs/DESIGN.md`(9절 '프레임별 CSV', 10절 27.2 간격 값, 12절), `docs/HANDOFF.md`, `docs/ai-log.md`, `CHANGELOG.md`, 증거 `docs/evidence/issue-4/`(시뮬레이터 300프레임 CSV, PR #19 스크립트 요약, 콘솔 발췌). 원본·그래프 `out/issue4/`

## 2026-11-30 (Opus 5.5) 바꾼 파일 — 이슈 #3 촬영 모드 창
- `App/LifeSize4D/ControlView.swift`(창을 Pause·t / 배치 / 색감 / Debug로 나눔, `PlaybackControls`·`TimeScrubberRow`), 새 파일 `App/LifeSize4D/DebugControls.swift`(`DebugSection`·`DebugSwitchesView`·`RenderQualityRow`·`StatusLine`, `LS4D_SHOW_DEBUG`)
- `docs/HANDOFF.md`, `CHANGELOG.md`, 증거 `docs/evidence/issue-3/`(전 | 후 접힘 | 후 펼침 캡처 1장, 실행 로그). 원본 캡처는 `out/issue3/`

## 2026-11-30 (Opus 5.5) 바꾼 파일 — 이슈 #2
- 새 파일: `Renderer/Sources/SplatCore/Placement.swift`, `Renderer/Tests/SplatCoreTests/PlacementTests.swift`, `App/LifeSize4D/PlacementModel.swift`, `App/LifeSize4D/PlacementControls.swift`
- `App/LifeSize4D/RenderSettings.swift`(`placementDistance` 제거, `SharedRenderState.placement`), `LifeSize4DApp.swift`(`AppModel.placementPose`·`comparison`), `ControlView.swift`(배치 줄을 `PlacementControlsView`로), `FrameRenderer.swift`(배치 계산·로그, 테스트 상자 고정)
- `docs/DESIGN.md`(6절), `docs/HANDOFF.md`, `docs/ai-log.md`, `CHANGELOG.md`, 증거 `docs/evidence/issue-2/`(캡처 4장, 로그 발췌). 원본 캡처·로그는 `out/issue2/`

## 2026-11-30 (Opus 5.5) 바꾼 파일 — 이슈 #1 색감 조절
- `Renderer/Sources/SplatCore/Shaders/SplatShaders.metal`(`ObjectUniforms` 패딩 → `exposure`·`temperature`·`saturation`, `applyColorAdjustment`), `ShaderTypes.swift`(같은 필드 + 공개 `ColorAdjustment`와 CPU 기준식), `SplatRenderer.swift`(`SplatObject.colorAdjustment`, `updateObject(colorAdjustment:)`)
- `Renderer/Sources/SplatHarness/main.swift`(`--exposure`·`--temperature`·`--saturation`), `Renderer/Tests/SplatCoreTests/SplatCoreTests.swift`(테스트 3개 추가: 유니폼 배치, 기준식, 1-splat GPU 렌더)
- `App/LifeSize4D/RenderSettings.swift`(`exposureEV`·`colorTemperature`·`saturation`, `resetColorAdjustment`), `FrameRenderer.swift`(매 프레임 전달), `ControlView.swift`(`ColorAdjustmentSection`·`LabeledSlider`)
- 문서 `docs/DESIGN.md`(4절, 12절), `CHANGELOG.md`, 증거 `docs/evidence/color-adjust/penguin_t025_color_adjust.png`(기본 | 노출 ×0.5·색온도 +0.5 | 채도 ×0.4, 회색 배경 위)

## 2026-11-18 (Opus 5.5) 바꾼 파일
- `App/LifeSize4D/LifeSize4DApp.swift`(포비에이션 켬일 때만 `maxRenderQuality`), `App/LifeSize4D/FrameRenderer.swift`(같은 조건으로 프레임별 `renderQuality`)
- `docs/HANDOFF.md`, `docs/DESIGN.md`(9절 스위치 2, 10절 27.2 실측)
- 배치 거리: `App/LifeSize4D/RenderSettings.swift`(`placementDistance`, `requestPlacement`), `FrameRenderer.swift`(배치 = 머리 위치 + 방향 × 거리, 다시 놓기, `placement:` 로그에 distance), `ControlView.swift`(슬라이더·버튼). 산출물 `out/placement/`
- 산출물 `out/g2s27/`(로그·캡처)
- **E2**: `Packages/ScenePath/`(새로 만듦: `Package.swift`, `README.md`, `Sources/ScenePath/{MathUtil,Geometry,Manipulation,Curves,FloorPath,FollowWalk,WebFormat,SceneDocument}.swift`, `Tests/ScenePathTests/*.swift` 7개), `Renderer/Sources/SplatHarness/main.swift`(`--stride` 추가, 렌더 경로는 그대로), `docs/INTERACTION.md`(6.3 ①·8절), `docs/DESIGN.md`(0절 폴더 한 줄)
- 산출물 `out/stride/stride_all.txt`(자산 8개 파일 속 이동), `out/scenepath/swift_test.log`

## 2026-11-17 (Fable 5.2) 만든·바꾼 파일
- `docs/DESIGN.md`, `docs/HANDOFF.md`
- `tools/ref_render.py`, `tools/compare.py`, `tools/g1_check.sh`
- `Renderer/Package.swift`, `Renderer/Sources/SplatCore/{SplatvAsset,Grounding,SplatSorter,ShaderTypes,SplatRenderer,SceneExtras}.swift`, `Renderer/Sources/SplatCore/Shaders/SplatShaders.metal`, `Renderer/Sources/SplatHarness/main.swift`, `Renderer/Tests/SplatCoreTests/SplatCoreTests.swift`
- `App/LifeSize4D.xcodeproj/project.pbxproj`, `App/LifeSize4D/{LifeSize4DApp,ControlView,FrameRenderer,WorldSensing,RenderSettings}.swift`, `App/LifeSize4D/Info.plist`, `App/LifeSize4D/Assets/penguin_walk.splatv`(웹 저장소에서 복사), `App/LifeSize4D/Assets/*.meta.json` 8개
- 시뮬레이터 기기 `LifeSize4D-AVP-2.5` 생성(지울 때: `xcrun simctl delete 2B382FBC-8B2B-4A4D-9CA7-042F3786B869`)
