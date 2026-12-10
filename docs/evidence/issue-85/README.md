# 이슈 #85 — iPhone AR에서 RealityKit 스플랫 (2026-12-08)

기기: iPhone 15 Pro Max(iPhone16,2), iOS 27.2.1. Xcode에서 Debug로 실행. 자산 `penguin_walk` 60,091 splat. 모두 R1 RealityView.

| 확인한 것 | 결과 | 근거 |
| --- | --- | --- |
| 정지 펭귄이 AR에서 보이는가 | 보인다 | 소유자 확인, `log-s1-first-run.txt` |
| 제자리 갱신(A, `LowLevelBuffer.replace`)으로 움직이는가 | 걷는다 | 소유자 확인, `log-s2-freeze.txt` 37초 |
| 정렬이 현재 위치를 따라오는가(A, 정렬 시험 882 splat) | `.depth`(배치 뒤 약 60초)와 `.distance`(약 45초)에서 늘 맞는다 | 소유자 확인("늘 같아요"), `log-s2-sort.txt` |
| 매 프레임 재생성(B) | 10초와 24초 동안 오류 기록 없음. 화면이 어땠는지는 기록 없음 | `log-s2-freeze.txt`, `log-s2-sort.txt` |
| B → A 전환 | 첫 실행에서 앱이 멈춤. 의심 원인 세 곳을 없앤 뒤 1번 전환해 멈추지 않음 | 위와 같음 |
| LiDAR 깊이 + 사람 분리 동시 지원 | `supportsFrameSemantics`가 true | 로그 2번째 줄 |

못 확인한 것
- 가림, 바닥 그림자, 사람 가림, 그레인, 모션 블러, 색, splat 한도, ARView(R2), `B recreate`의 화면과 비용. 영상도 아직 없다. → 따로 하지 않고 #89의 R1 대 M 비교에서 함께 본다(소유자 결정 2026-12-11). #88 확인 중 R1 Floor shadow가 보이지 않는 것은 이미 봤다(`docs/evidence/issue-88/`).
- 프레임 시간. 이 로그에는 CSV가 없다(이후 빌드부터 자동 기록).
- 정렬 시험은 떨어져 있는 두 판의 앞뒤만 본다. 펭귄 안의 촘촘한 splat에서 순서가 튀는지(popping)는 #88에서 봤다: 층이 바뀌는 번쩍임은 없었다(R1 · M, 소유자 확인 2026-12-11).
- 추적이 'initializing'으로 돌아간 적이 있다(13:27:40, 13:37:18, 13:37:28). 원인은 모른다.

Vision Pro에서는 시험하지 않았다.
