# LifeSize4D

LifeSize4D brings 4D Gaussian Splatting (`.splatv`) assets from a 2D web viewer into a real room at 1:1 physical scale on Apple Vision Pro, exploring what it takes to make dynamic splats feel physically present.

[![실제 거실에 1:1 크기로 선 4DGS 펭귄(발은 앞 탁자에 가려짐) — Apple Vision Pro 실기 캡처](docs/media/hero_penguin_room.jpg)](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)

<sub>실제 거실에 실제 크기(`realHeightM` 1.0 m)로 세운 4DGS 펭귄(`penguin_walk`, 60,091 splats). 발은 앞 탁자에 가려져 있습니다. Apple Vision Pro 실기 화면 캡처, 기기 확인(2026-12-01\~02) 중. ▶ 데모 영상: 아래 [데모 영상](#데모-영상)에서 바로 재생(원본 4K는 [v1.0.0 Release](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0))</sub>

**팀 프로젝트 「Dynamic Scene Creator」에서 2D 모니터(웹 뷰어)로 보던 4D Gaussian Splatting(`.splatv`)을 Apple Vision Pro로 옮겨, 실제 장소에 실제 크기(1:1)로 띄웠을 때 눈앞에 있는 것처럼 보이게 하려고 무엇을 시험·구현했는가를 정리한 visionOS 프로젝트입니다.**

> 현재 상태: **v1.0.0 기기 검증판**(2026-12-05, [Release와 데모 영상](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)). Apple Vision Pro(M2, `RealityDevice14,1`, visionOS 27.0.1)에서 2026-12-01\~02 실기 확인을 마쳤습니다(기기 반납 2026-12-02). 실측 데이터·그래프는 [docs/evidence/device-2026-12-01/](docs/evidence/device-2026-12-01/)에, 항목별 기기 확인 상태(완료·건너뜀·미확인)는 [docs/HANDOFF.md](docs/HANDOFF.md)에 정리되어 있습니다.
>
> 반납 뒤에는 실기에서 찾은 문제를 고쳤습니다: splat 깊이 단계 기본 켬, 흐린 테두리·잔상 픽셀에도 깊이를 남기는 Edge depth, 추적 회복 직후 바닥 높이 튐 보류, Head ray 핀치 확정 등. 이 변경은 단위 테스트·Mac 하네스·visionOS 시뮬레이터까지 확인했고, **기기에서의 효과는 아직 확인하지 못했습니다**(HANDOFF '기기 미확인 목록'). 변경 목록은 [CHANGELOG.md](CHANGELOG.md).

### 데모 영상

https://github.com/user-attachments/assets/ee3c10fe-e79f-4174-b3af-d2bae666aec0

<sub>**메인(24초)** — 실제 거실 바닥에 실제 크기로 선 펭귄이 걷는 모습. 가구·탁자 옆에서의 크기와 접지, 창의 색감·Floor marks 화면이 함께 나옵니다.</sub>

https://github.com/user-attachments/assets/a0a366f2-211b-46d3-aaf1-e1c4a4933b8d

<sub>**서브(44초)** — 창으로 배치·색감을 조절하고, 손을 펭귄 가까이 가져갔을 때의 손 가림과 아주 가까이서 본 스플랫의 모습입니다.</sub>

<sub>둘 다 2026-12-01\~02 Apple Vision Pro 실기 화면 녹화입니다. 반납 전 빌드로 찍어서 반납 뒤 고친 것(#49\~#52)은 나오지 않습니다. README에서 바로 재생되도록 H.264로 줄인 판(1080p·720p, 소리 없음)이고, 원본(3840×2160)은 [v1.0.0 Release](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)의 `represent_1.mp4`·`represent_2.mp4`입니다.</sub>

---

## 왜 2D 모니터에서 HMD로 옮겼나

2D 화면 위의 4DGS는 프레임 안에 갇힌 영상으로 보입니다. 같은 `.splatv` 자산을 실제 방 바닥에 1:1 크기로 세워 양안으로 보면, 2D 뷰어에서는 드러나지 않던 물리·그래픽스 문제가 바로 나타납니다.

- 실제 의자·소파 뒤로 걸어 들어가도 가려지지 않고 앞에 떠 보이는 **실물 가림**
- 파일 단위가 아닌 물리 치수(`realHeightM`)와 전 시간 최저점 **바닥 접지·접촉 그림자**
- 촬영 시 구워진 색이 실제 방 조명(패스스루)과 따로 놀아 형광처럼 보이는 **조명 색**
- 표면이 없는 가우시안 스플랫과 실제 손·시스템 합성기 사이의 **깊이 표현**
- 균일 `trbf` 자산이 클립 양 끝에서 주기적으로 흐려지는 **시간 불투명도**
- 카메라 가림 등으로 추적이 끊길 때 위치가 튀는 **추적 보류와 바닥 회복**
- 앱을 다시 켤 때마다 ARKit 월드 원점이 바뀌는 **물리 자리 재현**

LifeSize4D는 범용 3D 저작·편집기나 배치 검수 도구를 표방하지 않습니다. 2D 웹 뷰어의 4DGS를 실제 방에 1:1로 띄워 눈앞에 있는 것처럼 보이게 하기 위해 필요한 렌더링·공간 정합 과제를 하나씩 구현하고, 오프라인 하네스·시뮬레이터·Vision Pro 실기에서 검증한 기록입니다.

---

## 무엇을 시험·구현했나 (핵심 기술 과제와 증거)

### 기반: 커스텀 Metal 4DGS 렌더러 (`Renderer/Sources/SplatCore`)
Xcode 27.2 SDK 확인 기준 RealityKit `GaussianSplatResource`는 `position · scale · rotation · opacity · sphericalHarmonics` 5개 정적 버퍼만 제공하며 시간·속도 입력이 없어([docs/DESIGN.md](docs/DESIGN.md) 1절), `CompositorServices` + Metal 파이프라인을 직접 구성했습니다.
- 64 B/splat `.splatv` 원자료 파싱 및 0 패딩 제거(`penguin_walk` 60,416 → 유효 60,091개)
- 프레임당 1회 GPU 컴퓨트 4D 평가(`evaluateSplats`)와 `float32` 공분산(`Vrk = 4·MᵀM`) 유지
- `pos(t)` 유클리드 거리 기반 16비트(65,536칸) CPU 동기 계수 정렬(뒤→앞) + 양안 단일 패스 정점 증폭(`amplification_id`) EWA 래스터 · 선형 사전곱 `over` 블렌드
- Python CPU 기준 렌더러(`tools/ref_render.py`) 대조 PSNR **62.1 / 67.6 / 68.6 dB**(`t = 0 / 0.25 / 0.5`, 800×800)

### 7대 실공간 과제와 검증 결과

| 과제 | 구현한 방법 | 실측 · 확인 결과 | 증거 위치 |
| --- | --- | --- | --- |
| **1. 가림** | 단일 역방향 Z 패스 맨 앞에서 `SceneReconstructionProvider` 방 메시를 깊이 전용 가림막(`occluderBiasM = 0.03 m`)으로 렌더 | 기기에서 방 메시가 덮은 의자 영역 뒤로 펭귄이 가려짐 확인. 메시 구멍·경계 오차와 가구 관통(충돌 회피 미구현)은 남은 한계로 기록 | [failure-cases.md](docs/evidence/failure-cases.md) · [device-2026-12-01/](docs/evidence/device-2026-12-01/) · [DESIGN.md](docs/DESIGN.md) 5절 |
| **2. 접지 · 그림자** | 동물 자산 8종 파일 축을 사이드카(`.meta.json`)로 분리, 61단계 0.5\~99.5 백분위 필터(`GroundingInfo`)로 floater 제외 전 시간 최저점 접지 + 바닥 접촉 그림자 | `penguin_walk` `realHeightM = 1.0 m`을 1:1 실제 크기로 확정(D84 ①; 기기 줄자 약 1.1 m, 0.5\~99.5 백분위 높이라 윗끝이 더 높다는 추론). 접촉 그림자는 토글 시 약한 차이 확인 | [device-2026-12-01/](docs/evidence/device-2026-12-01/) · [DESIGN.md](docs/DESIGN.md) 6·7절 |
| **3. 조명 색** | `ObjectUniforms`(96 B) 패딩에 노출·색온도·채도를 실어 스플랫 색에만 선형 보정 + `EnvironmentLightEstimationProvider` 큐브맵 GPU 입체각 가중 평균 기반 `Auto (room light)`(1 s 지수 평활 합산) | 하네스 기본값 PSNR `inf`(알파·깊이 바이트 동일). 기기 주광색 형광등 수동 보정(`−0.5 EV`, `+0.20`, `×1.00`), `Auto`는 지연 후 2\~3단계 이산 적용 확인 | [color-adjust/](docs/evidence/color-adjust/penguin_t025_color_adjust.png) · [issue-15/](docs/evidence/issue-15/) · [device-2026-12-01/](docs/evidence/device-2026-12-01/) |
| **4. 손 앞뒤와 깊이 패스** | `B ≥ 0.35` 스플랫 깊이 패스 분리 + 깊이 전용 해석적 쿼드 축소 컬링(`kIsDepthCullEnabled`, 색 경로 무변경) | Mac 하네스 GPU 4.70 → 3.30 ms(컬링). Vision Pro Release(60,091 splats, Render quality 0.50, 90 Hz) 전 구간 간격 p95 **11.11 ms**(12 ms 초과 0/2,777), GPU p95 끔 **7.51\~7.60 ms** / 켬·컬링 300f **7.86\~8.90 ms**. 기기에서 손 앞뒤 가림 확인 및 **배경 방 메시 없는 곳에서 깊이 0 픽셀이 사각 블록으로 빠지고 흐린 테두리가 계단처럼 깎이는 합성기 깊이 한계 발견** | [issue-4/](docs/evidence/issue-4/) · [issue-5/](docs/evidence/issue-5/) · [device-2026-12-01/](docs/evidence/device-2026-12-01/) |
| **5. 클립 끝** | 8개 동물 자산 모두 `trbf_center = trbf_scale = 0.5`로 균일해 양 끝에서 불투명도 0.37배로 흐려지는 문제를 막는 솔리드 모드 기본 적용 | G1 `t = 0` 기준 대조 68.7 dB, 기기 on/off 비교로 클립 끝 흐림 억제 확인. 왕복 재생(`pingpong`)에 따른 뒤로 걷기는 남은 한계로 기록 | [failure-cases.md](docs/evidence/failure-cases.md) · [issue-14/](docs/evidence/issue-14/) · [device-2026-12-01/](docs/evidence/device-2026-12-01/) |
| **6. 추적 보류** | 머리 추적이 `tracked`가 아닐 때 새 배치를 보류하고 마지막 유효 배치(X/Z·yaw·바닥 높이)를 유지(`PlacementHold.swift`, `TrackingHold.swift`) | 기기 카메라 가림 8회 모두 `noAnchor`(`limited` 0회), 8회 모두 펭귄 `(1.68, −0.77)` m · `yaw −90.5°` 유지. **첫 회복 직후 바닥 높이가 `0.669 m`로 튀어 약 1.2 s(109프레임) 동안 떠 있다가 `0.001 m`로 복귀**(나머지 7회 ±3 cm)한 현상을 로그로 포착 | [issue-10/](docs/evidence/issue-10/) · [issue-39/](docs/evidence/issue-39/) · [device-2026-12-01/](docs/evidence/device-2026-12-01/) |
| **7. 두 점 정합** | 바닥 테이프 표시점 A(원점)·B(방향점)로 로컬 좌표계를 만들어 `layout.lifesize4d.json` 저장 및 재실행 후 복원(`Packages/SpaceModel`, **물리 기준점 정합이며 SLAM이 아님**) | 시뮬레이터 재실행 복원 기대값 대비 **0.38 mm 이내**. 기기 `registration.csv`(12행): 같은 실행 재지정 5회 오브젝트 차 **2.32\~2.92 cm**(원점 2.30\~2.71 cm, 방향점 3.64\~8.21 cm, 축 −1.58°\~+0.91°), 재실행 첫 지정 기준선 차 6회 **−3.53\~+2.78 cm**, 복원 육안 확인(`window check 0.0 mm`, 줄자 실측은 생략) | [issue-11/](docs/evidence/issue-11/) · [device-2026-12-01/](docs/evidence/device-2026-12-01/) |

#### 사진으로 보기 — 가림(과제 1)과 접지(과제 2)

| 가림 끔 | 가림 켬 |
| :---: | :---: |
| ![가림 끔: 의자 뒤에 있는 펭귄이 등받이 앞에 그려진 Vision Pro 실기 캡처](docs/media/occlusion_off_chair.jpg) | ![가림 켬: 펭귄 몸이 의자 등받이 뒤로 가려진 Vision Pro 실기 캡처](docs/media/occlusion_on_chair.jpg) |

<sub>**과제 1. 가림** — 같은 자리에서 'Room mesh occlusion'만 바꾼 실기 캡처(2026-12-01\~02, 의자 부분만 잘라 냄). 끄면 실제로는 의자 뒤에 있는 펭귄이 등받이 앞에 그려져 합성한 것처럼 떠 보이고, 켜면 몸이 등받이 뒤로 들어가 방 안에 있는 것처럼 보입니다.<br>
**이 사진에 남은 한계**: ① 두 장 모두 몸 가장자리 일부가 사각형으로 깎여 있습니다. 깊이가 없는 흐린 픽셀을 시스템 합성기가 블록 단위로 버린 현상으로 봅니다(추론, [DESIGN.md](docs/DESIGN.md) 5절 '색이 칠해진 픽셀의 깊이'). 반납 뒤 이런 깊이 0 픽셀의 깨짐을 줄이려고 Edge depth(#50)를 추가했지만, 이 장면에서의 효과는 기기에서 확인하지 못했습니다. ② '켬'에서 발 일부가 의자 좌석과 등받이 경계에 그대로 보입니다. 방 메시 경계 오차(위 표 1행) 때문인지 깊이 0 픽셀이 빠진 것인지는 이 사진만으로 구분할 수 없습니다.</sub>

![러그 위에 발을 딛고 선 펭귄을 45도 옆에서 본 Vision Pro 실기 캡처](docs/media/grounding_side45.jpg)

<sub>**과제 2. 접지** — 러그 위에 발을 딛고 선 펭귄을 45° 옆에서 본 실기 캡처(2026-12-01\~02, 위쪽 창 부분만 잘라 냄). 옆 의자·탁자와 크기를 비교할 수 있습니다. 접촉 그림자는 기기에서도 켬·끔 차이가 작았고, 이 사진에서도 거의 보이지 않습니다.</sub>

### 보조 기능 (비교 · 촬영 · 계측 · 미연결 모듈)
- **배치 미세 이동과 `Original ↔ Revision` 전환**(`Placement.swift`, 이슈 #2·#22): 시험·촬영 중 가구 앞뒤 위치를 옮겨 비교하기 위한 보조 기능입니다(머리 포즈 기준 Distance·X·Z·Yaw 조절, 최종 앞 거리 `Distance − Z ≥ 0.5 m` 유지, `t`·일시정지 연속 유지). 시뮬레이터 전환 **16\~71 ms**([docs/evidence/issue-2/](docs/evidence/issue-2/)).
- **원안 반투명 잔상 (`Ghost at original`)**(이슈 #9): 한 화면에 이전 자리와 옮긴 자리를 겹쳐 보기 위한 보조 기능입니다(정렬 결과 CPU 분할 + 풀스크린 ×0.3 곱하기 레이어, 잔상 레이어는 깊이 미기록(1.0.0부터 Edge depth가 켜진 패스에서는 깊이가 비어 있는 잔상 픽셀에 잔상 무게중심 깊이를 채움), 끄면 바이트 동일, 하네스 잔상 알파 중앙값 **0.300** · GPU **6.65\~6.70 ms**, 기기 반투명 표시 확인 — [docs/evidence/issue-9/](docs/evidence/issue-9/)).
- **접힌 Debug UI와 계측 스크립트**(이슈 #3·#4·#12·#13): 개발 스위치를 접어 둔 창([docs/evidence/issue-3/](docs/evidence/issue-3/)), `LS4D_CSV=1` 프레임 CSV와 `tools/analyze_frames.py`, `registration.csv`와 `tools/analyze_registration.py`, `R3_console.txt` 추적 시간축 시각화 `tools/plot_tracking_log.py`, 선택 기능인 손 관절 27개 기록([docs/evidence/issue-13/](docs/evidence/issue-13/), 실기에서는 R6-2 판단으로 생략·미기록).
- **경로·상호작용 모듈 (`Packages/ScenePath`)**: 현재 앱은 `SpaceModel`을 통해 `intersectFloor`만 사용하며, `FollowWalk`와 손 경로 그리기는 앱에 미연결 상태입니다(0단계 루프 경계 비교: [docs/evidence/issue-14/](docs/evidence/issue-14/)).

---

## 검증 증거와 데이터 그래프

대용량 실기 사진·영상(`out/captures/` 107개)과 전체 콘솔 로그는 git에 포함하지 않으며(로컬 보관), 대표 데모 영상 2개(`represent_1.mp4` 메인 24초, `represent_2.mp4` 서브 44초, 반납 전 빌드로 실기 녹화)는 위 [데모 영상](#데모-영상)에서 줄인 판으로 바로 재생되고, 원본은 [v1.0.0 Release](https://github.com/jongchang/LifeSize4D/releases/tag/v1.0.0)에 첨부했습니다. 저장소에는 작은 요약·CSV 사본·데이터 그래프·시뮬레이터 증거를 남깁니다.

- **Vision Pro 기기 실측 요약 및 그래프 (2026-12-01\~02)**: [docs/evidence/device-2026-12-01/](docs/evidence/device-2026-12-01/)
  - 90 Hz 프레임·GPU 시간표 및 그래프: `frames_summary.md`, `frame_timings.png`, `abc_comparison.png`
  - 두 점 정합 원시 CSV 및 그래프: `registration.csv`, `registration_summary.md`, `registration_summary.png`
  - 추적 보류·바닥 높이 3단 시간축 그래프: `tracking_summary.md`, `tracking_timeline.png`
- **실패 유형·한계 정리**: [docs/evidence/failure-cases.md](docs/evidence/failure-cases.md)
- **오프라인 하네스 · 시뮬레이터 27.2 증거**:
  - 색감 보정: [docs/evidence/color-adjust/penguin_t025_color_adjust.png](docs/evidence/color-adjust/penguin_t025_color_adjust.png) · 방 조명 자동 색: [docs/evidence/issue-15/](docs/evidence/issue-15/)
  - 프레임 CSV: [docs/evidence/issue-4/](docs/evidence/issue-4/) · 깊이 단계 컬링: [docs/evidence/issue-5/](docs/evidence/issue-5/)
  - 추적 보류: [docs/evidence/issue-10/](docs/evidence/issue-10/) · 보류 중 복원: [docs/evidence/issue-39/](docs/evidence/issue-39/) · 두 점 정합: [docs/evidence/issue-11/](docs/evidence/issue-11/)
  - 보조 기능(전환·창·잔상·손 기록·루프 경계): [docs/evidence/issue-2/](docs/evidence/issue-2/) · [docs/evidence/issue-3/](docs/evidence/issue-3/) · [docs/evidence/issue-9/](docs/evidence/issue-9/) · [docs/evidence/issue-13/](docs/evidence/issue-13/) · [docs/evidence/issue-14/](docs/evidence/issue-14/)

---

## 구조

전체 데이터 흐름(Mermaid), 단일 렌더 패스 합성 순서, 모듈별 책임, 시스템 제공 vs 직접 구현 경계는 [**docs/ARCHITECTURE.md**](docs/ARCHITECTURE.md)에 정리되어 있습니다.

```text
LifeSize4D/
├── App/LifeSize4D/            # visionOS 앱 (CompositorServices, ARKit, 추적 보류, 표시점 정합, CSV/손 기록, 방 조명, UI)
├── Renderer/
│   ├── Sources/SplatCore/     # 공용 Metal 4DGS 렌더러, 셰이더, 접지, 정렬, 배치, 잔상, 깊이 컬링, 조명, 텔레메트리
│   ├── Sources/SplatHarness/  # macOS CLI 검증·벤치마크·보폭·잔상·깊이 컬링 하네스 (서명 불필요)
│   └── Tests/SplatCoreTests/  # SplatCore 단위 테스트 (110개)
├── Packages/
│   ├── SpaceModel/            # 바닥 두 표시점 로컬 좌표계·지정 상태 기계·편차 CSV·레이아웃 저장 v1 (32개 테스트)
│   └── ScenePath/             # 경로·상호작용·장면 JSON 순수 Swift 패키지 (45개 테스트, intersectFloor만 앱 연결)
├── tools/                     # ref_render.py, compare.py, verify.sh, analyze_frames.py, analyze_registration.py, plot_tracking_log.py, fixtures/
└── docs/                      # ARCHITECTURE, BRIEF, DESIGN, SPLATV_SPEC, HANDOFF, ai-log, evidence/
```

주요 문서: [ARCHITECTURE.md](docs/ARCHITECTURE.md) · [DESIGN.md](docs/DESIGN.md) · [BRIEF.md](docs/BRIEF.md) · [SPLATV_SPEC.md](docs/SPLATV_SPEC.md) · [HANDOFF.md](docs/HANDOFF.md) · [INTERACTION.md](docs/INTERACTION.md) · [CHANGELOG.md](CHANGELOG.md)

---

## 빌드 및 검증 방법

### 요구 환경
- macOS (Apple Silicon), Xcode 27.2, visionOS 27.2 시뮬레이터 런타임
- 배포 대상: **visionOS 27.0** (기기 실행 시 Apple Vision Pro visionOS 27 필요)

### 1. 단위 테스트 (서명 불필요)
```bash
# Renderer(110개) + Packages/ScenePath(45개) + Packages/SpaceModel(32개)
./tools/verify.sh

# Python 분석 스크립트 단위 테스트
python3 -m unittest discover -s tools -p "test_*.py" -v
```

### 2. macOS 하네스 및 기준 렌더 대조 (서명 불필요)
```bash
# Python CPU 기준 렌더러 vs Metal 하네스 PSNR 검증
zsh tools/g1_check.sh App/LifeSize4D/Assets/penguin_walk.splatv

# 단일 프레임 렌더 / 깊이 컬링 검증 (예시)
cd Renderer
swift run -c release SplatHarness \
  --asset ../App/LifeSize4D/Assets/penguin_walk.splatv \
  --meta ../App/LifeSize4D/Assets/penguin_walk.meta.json \
  --world --extras --solid --color linear --t 0.25 --depth-cull --out ../out/preview
```

### 3. 데이터 분석 및 그래프 스크립트 (Python)
```bash
# matplotlib 환경에서 합성 fixture 검증 (자세한 사용법은 tools/fixtures/README.md)
python3 tools/analyze_frames.py tools/fixtures/frames-synthetic-*.csv
python3 tools/analyze_registration.py tools/fixtures/registration-synthetic.csv --tape-cm 1.5 2.0 1.0 2.5 1.5
python3 tools/plot_tracking_log.py tools/fixtures/tracking-console-synthetic.txt
```

### 4. visionOS 시뮬레이터 빌드 (서명 불필요)
```bash
# 테스트 + 시뮬레이터 빌드 한 번에
./tools/verify.sh --sim
```

### 5. Apple Vision Pro 기기 빌드 (서명은 각자 설정)
저장소에는 개인 인증서·개발자 팀 설정을 포함하지 않으며 기본 Bundle Identifier는 임시값(`com.example.LifeSize4D`)입니다.
1. Xcode에서 `App/LifeSize4D.xcodeproj`를 엽니다.
2. `LifeSize4D` 타깃의 **Signing & Capabilities**에서 본인의 **Development Team**을 선택하고 **Bundle Identifier**를 고유 값으로 변경합니다.
3. 실행 대상을 페어링된 Apple Vision Pro로 선택해 빌드·실행합니다(기기 확인 절차와 결과 상태는 [docs/HANDOFF.md](docs/HANDOFF.md) 참고).

---

## 팀 프로젝트 출처 및 본인 담당 범위

- **원본 팀 프로젝트**: **부스트캠프 AI Tech 8기 CV-09 최종 프로젝트 「Dynamic Scene Creator」** (5인 팀, 2025-12\~2026-02)
- **팀 프로젝트에서의 본인 담당 범위**: 주제 제안, 파이프라인 모듈 구조·단일 CLI 설계 일부, 웹 4DGS 뷰어 및 Scene Composer 개발, AI 협업 개발 흐름 정리.
- **본 저장소(`LifeSize4D`)의 범위**: 팀 프로젝트에서 생성한 `.splatv` 동물 자산(`penguin_walk.splatv` 등)과 웹 뷰어의 4D 평가 수식을 입력으로 삼아, visionOS용 Metal 4DGS 렌더러(`SplatCore`), 1:1 접지·축 정합, ARKit 방 메시 가림 합성, 깊이 패스·컬링, 방 조명 색감 보정, 추적 보류, 바닥 두 점 정합(`SpaceModel`), 계측·오프라인 검증 하네스를 **개인 프로젝트로 새로 설계·구현**했습니다.
- **사용 권한**: 팀원 전원으로부터 팀 4DGS 자산 및 웹 뷰어 코드의 공개·재사용·추가 개발에 대한 동의를 받았습니다(2026-11-30). 저작권 캐릭터 자산은 사용하지 않고 동물 자산만 사용합니다.

---

## 참고 코드 및 라이선스 출처

- **[MetalSplatter](https://github.com/scier/MetalSplatter)** (MIT License, Copyright (c) 2026 Sean Cier): 3D→2D 공분산 투영·고유분해 구조, 별도 깊이 출력 아이디어, 동기 렌더 스레드 루프 변형(`VisionSceneRenderer.swift`)을 참고했습니다. 4D 평가·정렬을 위해 코드는 직접 작성했으며 관련 파일 상단에 출처 주석을 남겼습니다.
- **Apple 샘플 코드**:
  - *Interacting with virtual content blended with passthrough*: `CompositorServices` 혼합 몰입 앱 구조와 프레임 루프 순서를 참고했습니다.
  - *Gaussian splats on visionOS*: RealityKit `GaussianSplatResource`의 정적 버퍼 범위 확인에 참고했습니다.
  - 타사 참고 코드(`reference/`)는 저장소에 포함하지 않습니다(`.gitignore`).

---

## AI와 함께 만든 방식

- **역할과 통제**: 사람이 문제 정의·범위·설계 승인·기기 확인·PR 머지를 책임지고, 구현과 분석 도구·문서화는 에이전트별 담당 라벨(`agent:claude`, `agent:codex`, `agent:gemini`)을 나누어 독립 `git worktree`에서 진행합니다.
- **운영 규칙**: 저장소 워크플로와 코딩·검증 기준은 [**CLAUDE.md**](CLAUDE.md)와 [**AGENTS.md**](AGENTS.md)에 고정되어 있습니다(이슈 1개 = 작업 1개, Conventional Commits, PR 템플릿, `tools/verify.sh`, 교차 리뷰 후 사람 검수 Squash merge).
- **투명한 변경·검증 추적**:
  - 모든 기능·도구·문서 변경은 [GitHub Pull Requests](https://github.com/jongchang/LifeSize4D/pulls)에서 `AI 활용 기록`(사람이 정한 것 / AI에게 맡긴 것 / 고치거나 거절한 것)과 `🔴 / 🟡 / 🟢` 리뷰 결과와 함께 기록합니다.
  - AI가 낸 코드·주장을 실행 로그·SDK 헤더·실측으로 반증해 수정한 사례는 [**docs/ai-log.md**](docs/ai-log.md)에, 버전 관리 도입 이전(2026-11-17\~18)의 주요 수정 사례는 [**docs/ai-log-before-git.md**](docs/ai-log-before-git.md)에 정리되어 있습니다.
