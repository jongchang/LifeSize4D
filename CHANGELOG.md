# Changelog

이 프로젝트의 주요 변경을 기록한다. 형식은 [Keep a Changelog](https://keepachangelog.com/ko/1.1.0/)를 따르고, 버전은 [Semantic Versioning](https://semver.org/lang/ko/)을 따른다.
PR마다 `## [Unreleased]` 아래 Added / Changed / Fixed / Performance에 한 줄씩 적는다.

## [Unreleased]

### Added
- iPhone 앱 `M Metal`의 'Frame rate' 60 / 30(이슈 #88, 기본 30): 30이면 한 프레임이 16.7 ms를 넘어도 간격이 고르다. iPhone에서 R1은 30 fps로 고르게, M은 가까이서 60과 약 10 fps 사이를 오갔다. 1 / 60은 식힌 휴대폰을 42초 만에 발열 serious로 만들어 GPU가 약 1.7배 느려졌고, 0.75 / 30은 그 상태에서도 1 m 안팎에서 거의 30 fps였다(iPhone 15 Pro Max, Release). 그래서 기본을 0.75 / 30으로 했다(소유자 결정)
- iPhone 앱 `M Metal`의 'Render scale' 1 / 0.75 / 0.5(이슈 #88, 기본 0.75): 그리는 화소를 줄여 펭귄 가까이에서 GPU 시간을 줄인다. 카메라 영상도 함께 흐려진다. 맥 하네스 근접 장면 GPU가 화소 수에 거의 비례(1920² 15 ms, 1280² 6.7 ms, 960² 4.0 ms). iPhone 가까이(0.3\~0.6 m)에서 GPU p50이 배율 1에서 100\~134 ms, 0.75에서 72 ms, 0.5에서 47\~50 ms(발열 serious). 흐림은 아주 살짝(소유자)
- 렌더 품질 후보(이슈 #88, 모두 기본 끔): `SplatRenderer.quality`. T2 2D Mip 필터(Mip-Splatting 식 10, 0.1 px²)와 하네스 `--mip-filter`, `tools/ref_render.py --mip-filter`. 끄면 하네스 출력이 바이트까지 같고, 켜면 기준 렌더러와 67\~77 dB, 먼 거리에서 프레임 간 깜박임 46% 감소(맥)
- 렌더 품질 후보 T1 접평면 투영(이슈 #88, 기본 끔): `SplatQuality.tangentPlane`, 하네스·`ref_render.py`의 `--tangent-plane`, 카메라를 돌리는 `--turn`. 기준 렌더러와 가운데 67.6 dB, 화면 가장자리 66.1 dB. 맥 GPU +9%
- 렌더 품질 후보 T5 splat 바닥 그림자(이슈 #88, 기본 끔): `SplatShadowMap`(위에서 본 투과율·높이 맵, 정렬 없음)과 `SceneExtrasRenderer.encodeSplatShadow`(높이만큼 흐린 바닥 데칼), 하네스 `--splat-shadow`, CPU 기준 `tools/ref_shadow.py`. 기준과 T 최대 차이 0.013. 맥 GPU +0.4 ms
- iPhone AR 앱에 우리 Metal 렌더러 모드 'M Metal'(이슈 #87 1차): 카메라 영상 위에 같은 펭귄을 같은 시계로 그리고, LiDAR 깊이로 가리며, 접촉 그림자를 깐다. 배치·캡처·CSV는 RealityKit 모드와 함께 쓴다. 카메라 배경은 `SplatCore`의 `CameraBackground`이고 맥 단위 테스트로 색·회전·가림을 확인했다. iPhone 15 Pro Max에서 펭귄이 바닥에 서서 걷고 물건에 가려지는 것을 확인. 모든 모드가 AR 세션과 자리를 함께 써서 모드를 바꿔도 펭귄이 같은 곳에 남게 했다. 2차로 사람 가림, 방 빛에 맞춘 노출·색온도, 재구성 메시 가림 선택, 카메라 그레인을 더했다. iPhone에서 모드 전환 때 자리 유지, 빛 맞춤, LiDAR 깊이 가림이 메시보다 나은 것을 확인
- iPhone AR 앱에 매 프레임 4D 갱신(이슈 #85 S2): 같은 버퍼 제자리 갱신과 매 프레임 리소스 재생성을 'Motion'으로 고른다. 정렬이 현재 위치를 따라오는지 보는 'Sort test' 장면, CSV에 갱신 CPU·GPU 시간. iPhone 15 Pro Max에서 제자리 갱신으로 펭귄이 걷고 정렬이 따라오는 것을 확인(`docs/evidence/issue-85/`)
- iPhone AR 앱 `AppiOS/`(이슈 #85 S1, 별도 Xcode 프로젝트, iOS 27): 실제 바닥에 실제 크기로 선 펭귄(t 고정)을 RealityKit `GaussianSplatComponent`로 그린다. RealityView ↔ ARView 전환, 가림·그림자·사람 가림·그레인·모션 블러·정렬·투영·색 전달 스위치, 색 비교판, 캡처·프레임 CSV·로그 저장. iPhone 15 Pro Max에서 펭귄이 보이는 것까지 확인
- `SplatAttributeExporter`(이슈 #85): 시각 t의 위치·크기·회전·불투명도를 우리 렌더러와 같은 4D 식으로 계산해 배열로 낸다. 하네스 출력은 main과 바이트 동일. `tools/verify.sh --ios`, `tools/ios_capture_to_png.py`
- README 맨 위에 대표 사진 `docs/media/hero_penguin_room.jpg`(Vision Pro 실기 캡처 `r1_hero_1`을 sRGB로 변환해 1600×900 JPEG로 줄임. 색 프로필·주석·EXIF 같은 메타데이터 세그먼트 없음)과 데모 영상(v1.0.0 Release) 링크(이슈 #72)
- README '7대 실공간 과제' 아래에 실기 사진: 과제 1 가림 끔/켬 한 쌍(의자 부분, `docs/media/occlusion_off_chair.jpg`·`occlusion_on_chair.jpg`)과 과제 2 접지 45° 사진(`docs/media/grounding_side45.jpg`). 사진에 보이는 한계(사각으로 깎인 가장자리, 좌석 위에 그려진 발, 약한 접촉 그림자)를 설명에 함께 적음(이슈 #72)
- README 위쪽 '데모 영상': 메인·서브 영상이 README 안에서 바로 재생된다. 저장소에는 영상을 넣지 않으므로 H.264로 줄인 판(1080p 9.0 MB·720p 8.8 MB, 소리·메타데이터 없음)을 GitHub 첨부(user-attachments)로 올려 링크했다. 원본 4K는 v1.0.0 Release(이슈 #72)

### Changed
- iPhone 앱 'Place': 바닥 평면을 못 찾으면 화면 가운데 시선이 카메라보다 낮은 수평면(책상 위 등)과 만나는 바로 그 점에 세운다(처음에는 높이만 책상에서 가져오고 거리는 0.6 m로 잘라, 책상이 그보다 멀면 공중에 섰다 — Codex 교차 리뷰로 고침)(소유자 요청 2026-12-10, 바닥을 비추기 어려운 집 밖 확인용). 바닥이 있으면 전처럼 바닥이 먼저이고, 바닥이 나타날 때 저절로 세우는 것은 바닥에만 한다. `PhonePlacement.standingHeight` 단위 테스트 3개
- README·HANDOFF에서 [v1.0.0 Release](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)와 첨부 데모 영상 2개로 링크한다('첨부 예정' 문구 정리, 이슈 #70)
- 기기에서 어두운 방일 때 자동 노출 보정이 하한 `−2.00 EV`에 걸린 사실(`R2_console.txt`, Auto를 적용한 room light 로그 35줄 중 11줄)을 기준 문서인 HANDOFF '측정값'과 `docs/evidence/device-2026-12-01/README.md` 2-5절에 적는다. 같은 README와 ARCHITECTURE에서 범위 표시 `~`가 취소선으로, 굵게 `**`가 글자 그대로 보이던 곳도 고친다(이슈 #76)
- 나머지 문서도 GitHub에서 제대로 보이게 고친다: README 굵게 5곳, DESIGN 굵게 3곳·취소선 16곳, `Packages/ScenePath/README.md` 굵게 1곳, INTERACTION·BRIEF·SPLATV_SPEC·ai-log-before-git 취소선 각 1곳. 범위 표시는 `\~`로, 굵게는 안쪽으로 옮겼고 글 내용은 그대로다(이슈 #78)
- README 정보 위계·문체·경계 정리(이슈 #80): 상단에 국문 목적·범위 선언과 '핵심 검증 결과' 6행 표(반납 전 빌드 실측 및 프레임·GPU 행 Release·발열 `nominal` 명시)·2줄 검증 경계 콜아웃을 두고, 중복된 '왜 옮겼나' 7개 불릿을 '실공간 정합 · 렌더링 과제 7가지' 표로 통합했다. '검증 범위 및 한계'(기기 확인 완료 · 반납 전 미확인 · 반납 후 항목별 통과 환경 및 기기 미확인)와 '출처 · 기여 경계 · AI 협업 방식'(1인 프로젝트 내 본인 설계·실측·검수 vs 멀티 에이전트 구현 분담, 타사 코드 비복제)을 분리하고 내부 기호(`D84 ①`·`G1`·`R6-2`)를 정리했으며 Python 단위 테스트 개수(`21개`)를 명시했다
- README를 4dgs `AGENTS.md` 공통 규칙 14에 맞춘다(이슈 #82): '빌드 및 검증'(실행 명령·서명 안내)을 검증 층과 근거 링크만 적은 '검증 방법'으로 바꾸고, README에만 있던 실행 형태 2개(앱 번들 자산으로 `g1_check.sh`·하네스 실행)는 HANDOFF '실행 방법'으로 옮겼다. 출처 절의 담당 구분·권리 해명 줄을 출처 한 줄로 바꾸고, 사실과 달랐던 '개발자 팀 설정 미포함' 문장을 뺐다. HANDOFF 서명 항목을 실제 설정(소유자 자동 서명)에 맞추고, CLAUDE.md·AGENTS.md에 공통 규칙 13·14 안내를 넣었다
- 작업 규칙(`CLAUDE.md`)에 '쌓은 PR' 절을 더한다(이슈 #95): 언제 쓰는지, 쓰기 전에 소유자에게 설명할 것, PR 기준 브랜치와 머지 순서, 아래 PR이 squash 머지된 뒤 위 PR을 강제 push 없이 main과 맞추는 방법(아래 PR의 끝을 공통 기준으로 한 `git merge-tree` 결과를 merge 커밋으로 남김), 검증과 PR 코멘트 기록

### Fixed
- iPhone 앱 프레임 CSV·캡처 기록(이슈 #94, Codex 교차 리뷰 🟡 3건): 한 행의 값이 모두 그 행 프레임의 것이 되게 고쳤다. ① `t`는 렌더러에 넘긴 t이고, 정렬 표식도 그 t를 따른다. 갱신을 건너뛰면 전에는 표식만 앞서 바뀌어 정렬 실패처럼 보일 수 있었다. 요청한 t는 새 열 `requestedT`에 남긴다. ② GPU 시간은 그 행이 제출한 command buffer의 값이다(새 열 `submission`, `GPUTimeJoiner`). 전에는 가장 최근에 끝난 다른 프레임 값이라 반복되거나 빠질 수 있었다(#88 기록에서 반복 0.3%, p50 영향 없음). M의 인코드·정렬 CPU 시간도 한 프레임 앞 값이었다. ③ M이 실제로 쓴 품질 옵션을 새 열 `appliedQuality`와 캡처 JSON에 남긴다. `SplatRenderer`는 실패한 품질 조합을 다시 고르면 기본 파이프라인을 쓰면서 실패를 알리지 않았는데, 이제 그릴 때마다 `appliedQuality`·`qualityFailure`로 알린다. 단위 테스트 9개. iPhone 미확인
- iPhone 앱 `M Metal`(Codex 교차 리뷰): 프레임 멈춤 감시를 그리기 호출마다 먼저 돌린다. 전에는 AR 프레임이 아예 없으면(`currentFrame`이 nil) 감시 전에 그리기가 끝나, 첫 프레임이 오지 않는 멈춤은 되살리지 못했다. iPhone 미확인(빌드만)
- iPhone 앱 매 프레임 갱신(Codex 교차 리뷰): 컴퓨트 인코더를 먼저 만들고 RealityKit 버퍼를 교체한다(`LowLevelBuffer.replace(using:)`). 교체 버퍼는 초기화되지 않은 채로 넘어오므로, 전에는 인코더 생성이 실패하면 빈 버퍼가 보일 수 있었다. Apple 예제와 같은 순서다. iPhone 미확인(빌드만)
- iPhone 앱 자체 리뷰(`/code-review high`, 소유자 실행 2026-12-11): 캡처 변환 도구가 앱이 저장하는 `rg11b10Float`도 읽고, 캡처 하나를 못 바꿔도 나머지를 계속 바꾸며, 빠진 파일의 이유(`skipped`·`errors`)를 출력한다. 'Find splat limit'은 배열을 메인 스레드 밖에서 만들고, 남은 메모리보다 큰 단계 전에 멈추며, 단계마다 시간과 남은 메모리를 로그에 남긴다. 화면 복사용 blit 인코더를 못 만들면 로그를 남긴다. iPhone 미확인(빌드·도구 테스트만)
- iPhone 앱 캡처(Codex 교차 리뷰): 복사 준비(버퍼·blit 인코더)가 실패했거나 GPU 복사가 끝나지 않았거나 raw 파일 쓰기가 실패하면 그 파일을 JSON에서 빼고 `errors`에 이유를 적으며 '캡처 실패'로 알린다. 전에는 실패해도 '저장됨'이었다. 모드를 바꾼 뒤 늦게 끝난 이전 캡처는 로그만 남기고 새 캡처의 상태를 바꾸지 않는다. iPhone 미확인(빌드만)
- iPhone 앱: R1 ↔ M 전환 뒤 ARKit 프레임이 오지 않아 카메라 영상이 멈추던 문제(2026-12-10 세 번). 모든 모드가 같은 ARKit 설정을 쓴다. M·R2에서 프레임 시각이 1초 넘게 그대로이고 중단 알림이 없으면 `pause` 후 `run`, 그래도 안 되면 추적을 새로 시작한다(`FrameWatchdog`, 단위 테스트 7개). `pause` 후 `run`은 iPhone에서 두 번 다 0.4초 만에 프레임을 되살렸다. 그 뒤 펭귄을 다시 세우지 않고 제자리에 둔다(iPhone에서 한 번 확인, 0.47초에 되살림). 같은 설정 `run`은 16번 모두 효과가 없어 뺐다. 프레임 CSV의 `String(format:)` 인수를 Double로 명시했다(iOS 27 형식 경고, 기기 미확인)
- 문서: 확인되지 않은 'RealityKit은 정적 버퍼만 지원' 주장을 바로잡는다(이슈 #84). README에서 RealityKit과 비교하는 문장과 코드에 쓰지 않은 Apple 샘플 *Gaussian splats on visionOS*를 빼고, DESIGN·BRIEF·ai-log-before-git에는 원문을 남긴 채 2026-12-08 정정 메모를 붙인다. RealityKit 경로는 미시험이다(이슈 #85)

## [1.0.0] - 2026-12-05

기기 검증판. Apple Vision Pro(M2, visionOS 27.0.1)에서 2026-12-01\~02에 실기 확인을 하고(기기 반납 2026-12-02), 그 결과로 찾은 문제를 반납 뒤 고친 버전이다. 반납 뒤 바꾼 것(이슈 #49\~#52·#48·#39·#66)은 단위 테스트·Mac 하네스·visionOS 27.2 시뮬레이터까지 확인했고, 기기에서만 보이는 효과는 `docs/HANDOFF.md` '기기 미확인 목록'에 있다. 기기 측정값과 그래프는 `docs/evidence/device-2026-12-01/`.

### Added
- 기기 확인 결과와 그래프(이슈 #53): `docs/evidence/device-2026-12-01/`에 프레임 시간표·그래프, 두 점 정합 `registration.csv` 사본·요약, 추적 보류·바닥 높이 시간축. 새 스크립트 `tools/plot_tracking_log.py`(합성 fixture와 테스트 포함)
- 계측 스크립트: 프레임 CSV 요약 `tools/analyze_frames.py`(PR #19), 두 점 정합 반복 편차·줄자 복원 오차 요약 `tools/analyze_registration.py`(PR #47)
- 문서: `README.md`(PR #29), `docs/ARCHITECTURE.md`(데이터 흐름·패스 순서, PR #26), 실패 유형 표 `docs/evidence/failure-cases.md`(PR #32), 걷기 루프 경계 기록 `docs/evidence/issue-14/`(PR #18), 에이전트 규칙 `AGENTS.md`(PR #17), HANDOFF 머지 상태 반영(PR #43), git 도입 전 AI 수정 기록 `docs/ai-log-before-git.md`(PR #31)
- Head ray 바닥 표시점은 몰입 공간 핀치로도 확정한다. 창의 'Mark here'도 같은 조준점을 쓴다(이슈 #52).
- 바닥 표시점 정합(이슈 #11): 바닥 테이프 표시점 두 개로 로컬 좌표계를 정하고 배치(원안·수정안 포함)·t·색감을 그 좌표계 기준으로 `Documents/layout.lifesize4d.json`에 저장, 다시 연 뒤 같은 점을 지정하면 같은 물리 자리에 복원. 입력은 핀치(`selectionRay`)와 머리 광선 + 'Mark here' 스위치, 지정마다 편차를 로그와 `Documents/registration.csv`에. 창에 접힌 'Floor marks', 바닥에 표시점·배치점. 계산·형식은 새 패키지 `Packages/SpaceModel`(테스트 27개), 시험 훅 `LS4D_MARKS`·`LS4D_MARKS_ACTION`
- 손 관절 기록(이슈 #13): 창 Debug 안 'Hand joint log'에서 조명·반지·소매 태그를 고르고 Start/Stop, 손 업데이트마다 양손 관절 27개(손 앵커 좌표 + 앵커 방 자세, 119열)를 `Documents/hands-<시각>-<태그>.csv`에. 손 추적은 기록하는 동안만 켜는 별도 세션. 서식 `SplatCore/HandJointTelemetry.swift`(테스트 6개), 시험 훅 `LS4D_HAND_LOG=1`
- 프레임별 CSV(이슈 #4): `LS4D_CSV=1`이면 앱 Documents에 drawable마다 한 행(frameID · 간격 · 정렬 · 인코딩 · GPU 시작/끝 · splat 수 · 추적 상태 · t · 열 상태)과 실행 조건 헤더(빌드 시각 · 깊이 단계 · quality · 포비에이션 · layout · views). 깊이 단계나 quality가 바뀌면 새 파일, `LS4D_CSV_FRAMES=N`이면 파일마다 N프레임. 서식은 `SplatCore/FrameTelemetry.swift`(테스트 13개)
- 방 조명에 맞춘 자동 노출·색온도(이슈 #15): 창의 색감 영역에 'Auto (room light)'(기본 끔, 지원 안 되면 비활성). ARKit 환경 프로브 cube 텍스처를 GPU로 평균해(`EnvironmentCubeAverager`), 켠 순간의 방 대비 EV·색온도를 수동 값에 더한다(`AmbientLightEstimator`, 시간 평활 1 s). Debug 'Use this room as reference', 로그 `room light: …`, 시험용 `LS4D_AUTO_LIGHT=1`
- 색감 조절(이슈 #1): 오브젝트별 노출 · 색온도 · 채도(`ColorAdjustment`, `ObjectUniforms`의 패딩 자리 — 96 B 그대로). 창에 슬라이더 3개와 'Reset color', 하네스 `--exposure`·`--temperature`·`--saturation`. 색에만 적용하고 알파·깊이는 그대로, 기본값이면 바꾸기 전과 같은 영상
- 저장소 규칙: PR·이슈 템플릿(`.github/`), `CLAUDE.md`의 'Git·GitHub 작업 규칙', AI 활용 기록 `docs/ai-log.md`, 검증 스크립트 `tools/verify.sh`(`swift test`, `--sim`이면 시뮬레이터 빌드), 프로젝트 권한 설정 `.claude/settings.json`
- 배치 편집과 원안 ↔ 수정안 전환: 창에 X·Z 오프셋(±1.5 m, 배치할 때 보던 방향 기준)·Yaw(±180°) 슬라이더, 'Save original'·'Save revision'·'Original ↔ Revision' 버튼(배치값만 바꿔 재생 t·일시정지 유지, 27.2 시뮬레이터에서 16\~71 ms에 반영). `placement:`·`compare:` 로그에 위치·회전·어느 안인지. 계산은 `SplatCore/Placement.swift`(테스트 14개). 시험용 환경 변수 `LS4D_OFFSET_X`·`LS4D_OFFSET_Z`·`LS4D_YAW`·`LS4D_COMPARE_TEST`
- 원안 위치 반투명 잔상(이슈 #9): 창의 배치 영역에 'Ghost at original' 토글(원안을 저장해야 켜짐). 저장한 원안 자리에 같은 자산을 같은 t·색감으로 30% 레이어로 그리고, 원안을 보는 중이면 숨김. 렌더러에 오브젝트 전체 불투명도 `SplatObject.opacity`(0 = 생략, 0\~1 = 반투명 레이어: 정렬 결과를 CPU에서 나눠 레이어를 먼저 그리고 화면 전체를 ×opacity), 레이어가 있으면 바닥 데칼은 'under' 블렌드. 잔상은 깊이를 쓰지 않음. 하네스 `--ghost-x`·`--ghost-z`·`--ghost-opacity`, 시험용 환경 변수 `LS4D_GHOST=1`, `placement:` 로그에 `ghost (x, z) yaw … | off`. 끄면 바꾸기 전과 바이트까지 같은 영상

### Changed
- README를 D83 서사로 정리(이슈 #55): '실제 장소에 실제 크기로 띄워 눈앞에 있는 것처럼 보이게 하려고 무엇을 시험·구현했는가'를 앞에 두고, 원안 ↔ 수정안·잔상은 보조 기능으로 낮춤
- 기기 결과에 따른 문서 정정(이슈 #54): '안 보이면 Room mesh occlusion 끔' 안내 정정(가림과 깊이 단계를 모두 끄면 펭귄이 사라짐), 추적 가정 ②(카메라 가림은 `limited`가 아니라 `noAnchor`), `realHeightM` 1.0 m를 1:1로 확정(D84 ①), `out/captures/`·`out/device-2026-12-01/` 정리 금지 안내
- 기기 반납(2026-12-02)에 맞춰 `docs/HANDOFF.md`의 기기 상태·현재 상태·기기 미확인 목록·기기 측정값, `CLAUDE.md` 기기 상태, `penguin_walk.meta.json`의 `realHeightM` 메모를 정리(이슈 #56). 교차 리뷰에서 보류(🟡)로 남긴 6건은 이슈 #68
- splat 깊이 단계 기본값을 켬으로(이슈 #49, D84). 기기 프레임 CSV에서 켜도 90 Hz 유지(간격 p95 11.11 ms, GPU p95 끔 7.5\~7.6 / 켬 7.9\~8.9 ms). 끄면 방 메시가 없는 곳에서 합성기가 깊이 0 픽셀을 블록으로 버린다. `LS4D_DEPTH_PASS=0`·Debug 토글로 끌 수 있음. DESIGN.md 9절의 ×3\~4 보수 가정을 기기 실측으로 교체
- 'Restore layout'(이슈 #11)이 추적 제한 중 보류된 'Place in front of me'(#10)를 지운다(이슈 #39, 사용자 결정) — 회복해도 복원한 자리에서 다시 놓지 않음, 로그 `placement: held request dropped …`. 시험 훅 `LS4D_MARKS_ACTION=restore@<초>`
- 촬영 모드 창(이슈 #3): 창에는 Pause · t · 배치 · 원안/수정안 · 색감만 보이고, 개발용 스위치(Immersive space, 깊이 단계·가림·그림자·솔리드·격자·와이어프레임, Render quality, 상태 줄)는 접힌 'Debug' 안으로 옮김(기능 그대로). 몰입 공간이 닫혀 있을 때만 창 위에 'Open immersive space' 버튼. 시험용 환경 변수 `LS4D_SHOW_DEBUG=1`이면 펼친 채로 시작
- `CLAUDE.md` 기기 상태: '개발 준비 안 됨'(2026-11-17) → 준비됨, 반납 2026-12-02 오전
- 배치 거리를 `RenderSettings.placementDistance`에서 `PlacementPose.distanceM`으로 옮김(`LS4D_DISTANCE`는 그대로)
- 테스트 상자(`LS4D_TEST_BOX=1`)가 오브젝트를 따라가지 않고 배치할 때의 기준 자리에 고정됨

### Performance
- 깊이 단계 해석적 컬링(이슈 #5): 깊이 단계에서 α < τ인 splat을 버리고 남는 쿼드를 `r ≤ √ln(α/τ)` 원판 + 여유로 줄인다. 색은 그대로, 깊이는 같다(반올림으로 0.02\~0.24% 픽셀만 다름). 맥 1920² × 2뷰에서 GPU 4.70 → 3.30 ms(깊이 단계 2.04 → 0.64 ms). Debug 'Depth pass culling'·`LS4D_DEPTH_CULL=1`·하네스 `--depth-cull`, 기본 꺼짐. 프레임 CSV 헤더 끝에 `depthCull`, 하네스 원시 깊이 출력 `<out>_depth.f32`

### Fixed
- 추적 회복 직후 10cm를 넘는 바닥 높이 변화는 안정될 때까지 보류한다. 첫 평면과 작은 높이 변화는 바로 적용한다(이슈 #51).
- 흐린 테두리·잔상이 깊이 0으로 남아 합성기가 블록으로 버리던 문제(이슈 #50, 기기 결과 2-4절): 'Edge depth'(기본 켬, Debug 토글, `LS4D_EDGE_DEPTH=0`, 하네스 `--edge-depth`)가 패스 끝에서 알파 > 1/255인데 깊이가 없는 픽셀에 오브젝트(잔상은 잔상) 무게중심의 시점 깊이를 쓴다. 이미 깊이가 있는 픽셀은 memoryless stencil8로 표시해 그대로 둔다. 끄면 바꾸기 전과 바이트 동일(하네스 7조건 39개 파일), 켜면 '색 있는데 깊이 0' 0 px, 맥 GPU +0.02\~0.2 ms. 시뮬레이터는 지원 안 됨(끔과 같은 경로). 켰는데 스텐실을 얻지 못해 채우지 못한 패스는 로그 `edgeDepth on, skipped N/M passes (<이유>)`와 Debug 문구로 드러난다. 검사 스크립트 `tools/check_depth_coverage.py`
- 추적 제한·앵커 누락 중 창 값, 원안·수정안 전환, 감지한 바닥 높이가 바뀌어도 마지막으로 렌더한 배치를 유지한다. 추적이 돌아오면 최신 배치를 적용한다. 바닥 표시점 기반 복원은 즉시 접수하며 복원 뒤 새 배치 요청은 회복 시 처리한다(이슈 #41).
- 추적이 제한될 때(이슈 #10) 배치가 엉뚱한 자리로 잡히고 그때 누른 'Place in front of me'가 사라지던 문제: 머리 위치·방향이 모두 추적될 때만 배치하고, 제한 중 요청은 보류했다가 회복되면 처리. 창에 추적 상태 줄, 로그에 보류·회복. 시뮬레이터 시험 경로 `LS4D_TRACKING_TEST=<초>`
- 추적 제한 중 복원한 위치가 화면에 반영되기를 기다리는 동안 안내를 표시한다. 회복 뒤 복원과 새 Place 중 실제로 적용된 배치를 알린다(이슈 #48).
- 배치 X/Z 편집으로 오브젝트가 발밑이나 뒤에 놓이던 문제(이슈 #22): 최종 앞 거리(Distance − Z)를 0.5 m 이상으로 묶고(전에는 Distance만 0.1 m), 묶이면 창에 'Too close'
- 등록 분석기는 두 열짜리 줄자 CSV의 측정값이 비면 파일과 줄 번호를 알려 준다. 세션별·입력별 요약 표의 절댓값 열도 올바르게 표시된다(이슈 #66).
- 1.5초 프레임 로그의 간격 평균이 첫 구간 뒤에도 프레임 − 1(89)로 나눠 1.1% 크게 나오던 문제(60 Hz에서 16.85 ms → 16.67 ms): 실제로 잰 간격 수로 나눔
- 레이어가 일시정지됐다 돌아온 첫 프레임의 간격이 정지 시간 전체로 잡혀 로그의 max를 부풀리던 문제: 정지 뒤 첫 프레임은 간격 없음으로
- 바닥 등록 CSV의 열이 바뀌면 기존 파일을 보존하고 현재 헤더의 `registration-<시각>.csv`에 이어 쓴다(이슈 #39).

## [0.1.0] - 2026-11-30

2026-11-17\~18 개발분을 버전 관리 도입 시점(2026-11-30)에 한 번에 가져온 첫 버전. 코드는 2026-11-18 상태이고, 그 이전 이력은 git에 없다.

### Added
- `Renderer/SplatCore`: `.splatv` 읽기, 시간 t에서의 4D 평가, CPU 깊이 정렬, Metal 스테레오 래스터, 바닥 접지(`Grounding`), 격자·접촉 그림자·가림 상자(`SceneExtras`)
- `Renderer/SplatHarness`: macOS 하네스 — PNG/원자료 출력, `--world`·`--extras`·`--stereo`·`--ground`·`--stride`·`--bench`
- `tools/ref_render.py`·`compare.py`·`g1_check.sh`: Python 기준 렌더러와 비교(G1: PSNR 62\~69 dB)
- `App/LifeSize4D`: visionOS 27.0 대상 앱 — Compositor Services 몰입 공간에서 실제 크기(`realHeightM`)로 바닥에 세워 재생, 가짜 바닥 경로와 ARKit 평면·방 메시(`isSupported`일 때만), 방 메시 가림, 접촉 그림자, splat 깊이 단계(손 가림용, 기본 꺼짐), 배치 거리 슬라이더(0.5\~3.0 m)와 'Place in front of me'
- `Packages/ScenePath`: 광선–바닥 교점, 제스처 상태 기계, 손 경로 곡선, 따라 걷기, 웹 경로·장면 JSON 읽기·쓰기(`swift test` 45개). 앱에는 아직 연결 안 함
- 자산: 동물 자산 8개의 `meta.json`, 앱 번들용 `penguin_walk.splatv`
- 문서: `docs/BRIEF.md`, `DESIGN.md`, `HANDOFF.md`, `INTERACTION.md`, `SPLATV_SPEC.md`, `PROMPTS.md`

### Fixed
- 포비에이션이 꺼진 환경(시뮬레이터)에서 몰입 공간을 열면 `Code=-18`(`unsupported_render_quality`)로 중단되던 문제: render quality를 포비에이션이 켜졌을 때만 설정

[Unreleased]: https://github.com/jongchang/LifeSize4D/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/jongchang/LifeSize4D/compare/v0.1.0...v1.0.0
[0.1.0]: https://github.com/jongchang/LifeSize4D/releases/tag/v0.1.0
