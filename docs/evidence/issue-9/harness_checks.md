# 이슈 #9 원안 잔상 — 하네스 확인 (2026-12-01, 맥 M3 Pro)

자산 `App/LifeSize4D/Assets/penguin_walk.splatv`(60,091 splat). 하네스는 `cd Renderer && swift build -c release --product SplatHarness`로 빌드했다. 출력 원본은 로컬 `out/issue-9/`(git 밖)에 있다.

## 1. 잔상이 꺼져 있으면 바꾸기 전과 같은가
바꾸기 전 main 하네스와 이 브랜치 하네스로 같은 조건을 렌더하고 `cmp`로 비교했다.

| 조건 | 잔상 없음 | `--ghost-x 0.35 --ghost-z -0.3 --ghost-opacity 0` |
| --- | --- | --- |
| `--t 0` (orbit, gamma) | 바이트 동일 | 바이트 동일 |
| `--t 0.25` (orbit, gamma) | 바이트 동일 | 바이트 동일 |
| `--t 0.25 --color linear` | 바이트 동일 | 바이트 동일 |
| `--t 0.25 --world --solid --color linear` | 바이트 동일 | 바이트 동일 |
| `--t 0.25 --world --solid --color linear --extras --stereo` (L·R) | 바이트 동일 | 바이트 동일 |

조건마다 `.f32`(float RGBA)·`.png`·`_depth.png`를 비교했다(18개 파일 × 2).

## 2. 잔상의 쌓인 알파 (잔상만 따로: `--world --solid --color linear --ghost-x 0.6`, t 0.25)
| 방식 | 잔상 픽셀 알파 p10 / 중앙값 / p90 |
| --- | --- |
| A splat 알파 ×1 (참고: 불투명) | 0.374 / 1.000 / 1.000 |
| A splat 알파 ×0.3 (처음 계획) | 0.214 / 0.996 / 0.999 — 픽셀 70.5%가 0.9 초과 |
| A splat 알파 ×0.1 | 0.122 / 0.888 / 0.979 |
| C 화면 픽셀 30% (스티플 시험판, 4×4 평균) | 0.169 / 0.312 / 0.312 |
| **D 레이어 ×0.3 (채택)** | **0.177 / 0.300 / 0.300** |

D는 같은 자리의 '불투명 잔상 × 0.3'과 최대 절대 차 0.0002(float16 반올림)다. 그림: `ghost_options_ACD.png`(격자 위 잔상 확대, 왼쪽부터 A ×0.3 · C · D).

## 3. 겹침·깊이·양안
- `ghost_overlap.png`: 왼쪽부터 잔상 없음 / 잔상이 오른쪽 뒤(x +0.35, z −0.30 m) / 오른쪽 앞(z +0.30 m). `--extras`라 격자·그림자·상자 가림이 있다. 잔상이 뒤에 있으면 수정안이 앞을 덮는다(맞음). 잔상이 앞에 있어도 수정안 뒤에 깔린다(알려진 한계, DESIGN 6절).
- 깊이 PNG: 잔상이 뒤·앞 어느 쪽이든 잔상 없음과 바이트 동일(99,411 px). 잔상은 깊이를 쓰지 않는다.
- `ghost_stereo.png`: `--stereo`(2층 타깃 + vertex amplification)의 왼쪽·오른쪽 눈. 두 층 모두 잔상이 반투명하다(곱하기 패스가 두 층 모두에 적용됨).

## 4. 성능 (`--bench 300 --stereo --size 1920 --world --color linear --focal 1700 --solid`, 깊이 단계 켬, 번갈아 3회)
| 상태 | 정렬 평균 (ms) | GPU 평균 (ms) |
| --- | --- | --- |
| 잔상 없음 | 0.29 ~ 0.31 | 4.68 ~ 4.75 |
| 잔상 opacity 0 (앱의 '끔') | 0.29 ~ 0.32 | 4.65 ~ 4.68 |
| 잔상 켬 (0.3) | 0.79 ~ 1.32 | 6.65 ~ 6.70 |
| 참고: main 하네스와 번갈아 4회 (잔상 없음) | main 0.29 ~ 0.68 / 브랜치 0.29 ~ 0.77 | main 4.67 ~ 4.81 / 브랜치 4.68 ~ 4.79 |

정렬은 처음 몇 회에 0.6 ~ 0.8 ms로 튀는 실행이 있다(다른 세션이 같은 맥에서 빌드 중). 기기(M2)는 미측정이다.

## 5. 27.2 시뮬레이터 (앱 경로)
`SIMCTL_CHILD_LS4D_TEST_BOX=1 SIMCTL_CHILD_LS4D_OFFSET_X=0.6 SIMCTL_CHILD_LS4D_COMPARE_TEST=4 SIMCTL_CHILD_LS4D_GHOST=1 xcrun simctl launch --console-pty …`, 약 30초 동안 4초마다 원안 ↔ 수정안 전환 6회.
- `sim27_console.log`: 수정안이면 `placement: variant revision | object (0.60, …) | … | ghost (0.00, -1.50) yaw 0.0°`, 원안이면 `ghost off`. `frame` 줄의 그린 splat은 수정안 + 잔상 120,182 / 원안 60,091이다(이 실행의 분모는 자산 1개 기준 60,091이었고, 실행 뒤 커밋에서 '보이는 오브젝트의 splat 합'으로 고쳤다). 정렬은 0.33 ms(원안)에서 0.9~1.5 ms(잔상 켬)로 늘었다(시뮬레이터는 CPU를 같이 써서 맥 하네스보다 큼).
- `sim27_ghost_crop.png`: 위는 수정안(오른쪽) + 원안 자리 잔상(가운데, 소파·바닥이 비침), 아래는 원안(잔상 없음). 펭귄이 화면 아래에 있어 머리 쪽만 보인다. 토글을 손으로 누르는 확인은 못 했다(시뮬레이터가 자동화 탭을 받지 않음 → `LS4D_GHOST=1`로 켬).
