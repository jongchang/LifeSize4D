# DESIGN — 렌더러·좌표·예산 결정

작성: Claude(Fable 5.2), 2026-11-17. 형식: 결정 · 이유 · 검토한 대안 · 확인 안 된 것(가정).
측정값은 9절 표에 모으고, 무엇을 어떻게 검증했는지는 12절에 있다. '가정'이라고 적힌 것은 SDK 헤더나 실행으로 확인하지 못한 것이다.

읽은 것: Apple 샘플 `reference/InteractingWithVirtualContentBlendedWithPassthrough`(Renderer.swift, Uniforms.swift, App, Scene, Shaders.metal), `reference/RealityKitGaussianSplats`(SplatEntityBuilder.swift, USDLoader.swift), MetalSplatter(Resources/*.metal·h, SplatRenderer.swift의 깊이·블렌드 부분, SplatSorter.swift 머리말), 웹 `hybrid.js` 61~98행(정렬), 350~440행(셰이더), 536행(블렌드), 1217~1238행(투영·뷰 행렬), Xcode 27.2 SDK(`XROS27.2.sdk`, `XRSimulator27.2.sdk`).

## 0. 폴더 구조
- `Renderer/` — Swift Package `SplatCore`(읽기·4D 평가·정렬·래스터·접지, Metal 셰이더 원본 1개) + 실행 파일 `SplatHarness`(macOS, `swift run`, 서명 불필요).
- `App/` — visionOS 앱(Xcode 프로젝트). `SplatCore`를 로컬 패키지로 쓴다. 앱과 하네스가 **같은 셰이더 파일·같은 Swift 렌더 코드**를 쓴다.
- `tools/ref_render.py` — 웹 셰이더 식을 그대로 옮긴 CPU 기준 렌더러(numpy). `tools/compare.py`(PSNR + 나란히 놓은 그림), `tools/g1_check.sh`(G1 한 번에 재현).
- `Renderer/Tests/SplatCoreTests` — `swift test`(합성 `.splatv`로 읽기·정렬·접지·축·재생 확인).
- `Packages/ScenePath/` — G5·G6 상호작용 계산과 장면·경로 파일 형식(순수 Swift, 렌더러와 무관, 2026-11-18). 결정·측정은 그 폴더의 README.md와 `docs/INTERACTION.md`. 앱은 아직 직접 쓰지 않는다(SpaceModel을 통해 `intersectFloor`만 씀).
- `Packages/SpaceModel/` — 바닥 표시점 두 개로 정하는 로컬 좌표계, 지정 상태 기계, 편차 기록, 저장 파일 형식(순수 Swift, ScenePath에 의존, 2026-12-01, 이슈 #11). 6절 '바닥 표시점'.
- 셰이더는 `Renderer/Sources/SplatCore/Shaders/SplatShaders.metal` 하나이고, 실행 중 `MTLDevice.makeLibrary(source:)`로 컴파일한다. 이유: `swift build`는 `.metal`을 컴파일하지 않는다 → 하네스와 앱이 같은 원본·같은 경로를 쓰게 하려면 소스 컴파일이 가장 단순. 비용은 시작할 때 1회(9절).

## 1. 렌더 경로 — Compositor Services(혼합 몰입) + Metal 직접 렌더
- **결정**: `ImmersiveSpace { CompositorLayer }` + `LayerRenderer`, Apple 샘플의 프레임 루프(`queryNextFrame → predictTiming → queryDrawable → optimalInputTime까지 대기 → deviceAnchor 조회 → encodePresent`)를 그대로 쓰고 그리기 부분만 교체. 색 `rgba16Float`, 깊이 `depth32Float`, 역방향 Z(clearDepth 0, compare greater) — 샘플과 동일.
- **이유(SDK로 확인)**: RealityKit의 `GaussianSplatResource`(`XROS27.2.sdk/.../RealityFoundation.swiftmodule/arm64e-apple-xros.swiftinterface` 7259~7337행)는 버퍼가 `position · scale · rotation · opacity · sphericalHarmonics` 5개뿐이다. 시간·속도·trbf 입력이 없다 → 4D(시간에 따라 위치·회전·불투명도가 바뀜)를 직접 표현할 수 없다. 또 시뮬레이터 SDK(`XRSimulator27.2.sdk`)의 같은 인터페이스에는 `GaussianSplat` 문자열이 0건이고, Apple 샘플도 시뮬레이터에서는 `throw`한다(`SplatEntityBuilder.swift` 44~49행) → 오늘(기기 없음) 검증할 수 없다.
- **검토한 대안**
  - RealityKit `GaussianSplatComponent` + 매 프레임 `LowLevelBuffer` 갱신(컴퓨트로 pos·rot·opacity를 다시 써 넣기): 접지 그림자·가림을 RealityKit이 해 주는 장점. 기각 — 매 프레임 갱신이 지원되는지·정렬이 따라오는지 확인 불가(**가정: 정적 전용**), 시뮬레이터 불가, 정렬·블렌드·깊이를 제어할 수 없음.
  - MetalSplatter를 의존성으로 그대로 사용: 정적 `Splat` 구조(위치·색·공분산 고정)와 비동기 정렬 전제. 4D는 매 프레임 순서가 바뀌므로 구조를 바꿔야 함 → 셰이더 수식(공분산 투영·고유분해)과 깊이 방식만 참고하고 새로 씀(출처 주석).
- **가정**: 혼합 몰입에서 `CompositorLayer` 출력은 알파 사전곱(premultiplied)으로 패스스루 위에 합성된다(샘플 셰이더 주석 "Premultiply color channel by alpha channel"에 근거, 기기에서 확인).

## 2. 데이터와 4D 평가 — 프레임당 1회 컴퓨트 패스
- **결정**
  - GPU 입력: `.splatv`의 texdata를 그대로(64 B/splat, uint32×16) `MTLBuffer`로 올린다. penguin_walk 60,416개 = 3.87 MB.
  - 컴퓨트 커널 `evaluateSplats`(오브젝트마다 프레임당 1회): 입력 texdata + `t` → 출력 `EvalSplat`(48 B: `center.xyz + alpha`, `covA.xyz + rgb(8비트×3, uint 비트)`, `covB.xyz + pad`). 식은 SPLATV_SPEC 1절(=웹 셰이더)과 같다: `dt = t − c`, `topacity = exp(−(dt/s)²)`, `topacity < 0.02`면 `alpha = 0`(정점 셰이더가 버림), `pos = p + m₀dt + m₁dt² + m₂dt³`, `q = normalize(q + ω·dt)`, `Σ = R S² Rᵀ`. 웹의 `Vrk = 4·MᵀM`의 계수 4는 정점 셰이더의 축 길이 `sqrt(2λ)`와 묶여 결국 표준 가우시안 `exp(−d²/2σ²)`, 절단 `2√2σ`가 된다(유도는 `ref_render.py` 머리말). 우리 셰이더도 같은 값이 나오게 한다.
  - 공분산은 **파일(오브젝트) 좌표·float32**로 둔다. 모델 행렬(축 보정·스케일·배치)은 정점 셰이더에서 `Σ_view = (W·M₃)Σ(W·M₃)ᵀ`로 곱한다 → 굽지 않고 오브젝트별 행렬만 넘긴다(SPEC 4절 요구).
- **이유**: 정점 셰이더에서 평가하면(웹 방식) splat당 4정점 × 2눈 = 8번 반복(half 풀기 18개, 쿼터니언, 3×3 곱). 컴퓨트는 1번. 60,416개 기준 483,328회 → 60,416회. 또 정렬 키·접지 계산과 같은 `pos(t)`를 쓴다.
- **half 대신 float32인 이유**: 스케일 중앙값 3~9 mm(파일 단위) → σ² ≈ 9e-6~8e-5. half의 최소 정규값 6.1e-5보다 작아 비정규 구간(간격 6e-8)에 들어가고, 실제 크기 축소(예: ×0.38)까지 구우면 오차가 5% 수준이 된다. MetalSplatter의 `packed_half3 covA/covB`를 그대로 쓰지 않는 이유.
- **대안**: 웹처럼 정점 셰이더에서 전부 평가(코드 최소, 버퍼 없음) — 반복 계산과 정렬 키 분리 때문에 기각. 단 G1에서 결과는 같아야 한다.
- **가정**: 없음(G1에서 기준 렌더와 PSNR로 확인).

## 3. 정렬 — CPU 16비트 계수 정렬, 매 프레임, 두 눈 공용
- **결정**: 키 = 두 눈 가운데 위치(머리)에서 `pos(t)`까지의 **거리**(오브젝트 좌표로 눈 위치를 옮겨 계산). CPU에서 `pos(t)`(위치 다항식만, 미리 풀어 둔 float SoA 48 B/splat)를 평가해 16비트(65,536칸) 계수 정렬 → 인덱스 버퍼(uint32)로 올린다. 뒤→앞 순서. 한 번 정렬해 두 눈이 같이 쓴다. 오브젝트 여러 개는 전체를 한 배열로 합쳐 정렬(오브젝트 id 8비트 + splat 인덱스 24비트).
- **이유**
  - 4D는 머리가 안 움직여도 `t`가 바뀌면 순서가 바뀐다 → MetalSplatter의 '비동기·몇 프레임 늦은 정렬'은 걷는 다리처럼 빠른 부분에서 깜빡임. 60,416개는 CPU 계수 정렬이 프레임 예산 안(9절 측정)이라 동기 정렬이 가능.
  - 거리 기준: 머리 회전만으로는 순서가 안 바뀜(헤드셋은 회전이 잦다). MetalSplatter도 `sortByDistance = true`.
  - 웹은 **정적 위치 p**로 정렬한다(`hybrid.js` 78~80행: texdata 워드 0~2만 사용) → 움직임이 큰 splat은 순서가 틀릴 수 있는 근사. 우리는 `pos(t)`로 정렬(더 정확). 기준 렌더러는 두 방식 모두 지원해 차이를 수치로 남긴다.
- **대안**: GPU 기수 정렬(컴퓨트) — 배경 50만~100만 개가 들어올 때 필요해질 수 있음. 지금은 구현·검증 비용이 큼. 배경은 정적이므로 MetalSplatter식 비동기 정렬로 충분할 것(2주 차 결정). / 비토닉 정렬 — 65,536개에 136패스, 기각.
- **가정**: 동공 간 거리 약 63 mm에서 눈마다 순서가 달라져 생기는 오류는 1.5 m 거리에서 보이지 않는다(기기에서 확인: 한쪽 눈씩 감고 가장자리 깜빡임 보기).

## 4. 블렌드 — 뒤→앞, 사전곱 'over'
- **결정**: 정렬 뒤→앞, `src = ONE, dst = ONE_MINUS_SRC_ALPHA`(rgb·alpha 모두). 프래그먼트 출력 `(B·rgb, B)`, `B = exp(−r²)·a`, `r² > 4`면 discard(웹과 같은 식, 사각형 좌표 ±2).
- **웹과 같은 이유**: 웹은 앞→뒤 + `ONE_MINUS_DST_ALPHA, ONE`('under'). 두 방식 모두 픽셀 결과가 `C = Σᵢ cᵢ aᵢ Πⱼ₍앞₎(1−aⱼ)`, `A = 1 − Π(1−aᵢ)`로 같다(부동소수 오차만 다름). G1에서 기준 렌더러(웹 방식 그대로)와 PSNR로 확인.
- **뒤→앞을 고른 이유**: 같은 렌더 패스에서 splat보다 먼저 그린 것(접촉 그림자, 디버그 바닥) 위에 자연스럽게 합성된다. 'under'는 먼저 그린 것을 '앞에 있는 것'으로 취급해 그림자가 오브젝트를 덮는다.
- **색 공간**: 파일 RGB는 sRGB 8비트. 웹은 감마 공간에서 섞는다. visionOS 드로어블 `rgba16Float`는 선형 값을 기대한다(**가정**, MetalSplatter도 sRGB→선형 후 블렌드) → 앱은 `sRGB→선형` 변환 후 선형 공간에서 섞는다. 반투명 가장자리가 웹보다 약간 밝다. 셰이더 유니폼 `colorMode`(0 = 감마 그대로, 1 = 선형)로 G1에서 두 방식 모두 기준과 비교해 차이를 수치로 남긴다.
- **저역 필터**: 웹에는 `cov2d += 0.3`(픽셀 단위 최소 크기)이 없다. 기본 0(웹과 동일), 유니폼 `lowPassPx2`로 켤 수 있게만 둔다. 멀리서 깜빡임이 보이면 0.3으로(기기 확인 항목).

### 색감 조절 — splat별, 블렌드 공간에서 (2026-11-30, 이슈 #1)
- **배경**: 기기에서 펭귄이 방 조명과 따로 놀아 형광·홀로그램처럼 보인다(사용자 관찰 2026-11-19). 대표 컷에서 손으로 방 조명에 맞출 수 있게 한다. 자동 조명 추정·재조명은 범위 밖.
- **결정**: `ObjectUniforms`의 패딩 `pad0~2`(12 B)를 `exposure`(배수) · `temperature`(−1~1) · `saturation`으로 바꾼다(구조체 96 B 그대로, 오프셋 84/88/92 — 단위 테스트로 고정). `splatVertex`에서 색 공간 변환 뒤 rgb에만 적용: `c = rgb · exposure · (2^(0.5t), 1, 2^(−0.5t))` → `luma = Rec.709 가중합` → `luma + s·(c − luma)` → `[0, 1]`로 자름. 알파·깊이·`evaluateSplats`는 그대로. 세 값이 기본값(1, 0, 1)이면 계산을 건너뛴다. 앱 UI는 노출을 EV(−2~+1, 배수 = 2^EV)로 보여 준다.
- **이유**: 변환이 rgb에 선형이고 사전곱 블렌드도 rgb에 선형이므로, splat마다 적용한 결과가 합성된 화면에 한 번 적용한 결과와 같다(잘림이 없을 때). 실측(하네스, penguin_walk t 0.25, 노출 0.5·색온도 +0.5·채도 0.5): 합성 결과 vs '바꾸기 전 영상에 같은 3×3 변환을 적용한 예측'이 PSNR 87 dB(최대 차 0.0019, float16 반올림 수준), **알파·깊이는 바이트까지 같다**. 비용은 정점 4개당 몇 번의 곱셈뿐: GPU 4.59 → 4.44 ms(기본값) / 4.44 ms(조절값), 1920² × 2뷰 — 잡음 범위. 기본값은 건너뛰므로 바꾸기 전과 **바이트까지 같은 영상**(PSNR inf, 4가지 조건).
- **검토한 대안**: (1) 풀스크린 후처리 패스 — 중간 타깃과 1920² × 2뷰 추가 패스가 필요하고, 접촉 그림자·격자까지 같이 바뀐다. (2) CPU에서 파일 색(8비트)을 다시 써서 올리기 — 버퍼 재업로드, 8비트 양자화, 슬라이더를 끌 때마다 6만 개 갱신. (3) 3×3 색 행렬 유니폼 — 더 일반적이지만 36 B 이상이라 구조체가 커진다(지금 필요한 것은 세 손잡이뿐).
- **가정**: 색온도 범위 ±0.5 stop(R/B 비 최대 2배, 대략 3,500 K 백열등 쪽까지)이 실제 방 조명에 충분하다 — 기기에서 맞춰 보고 모자라면 `temperatureStops`(Swift `ColorAdjustment`와 셰이더 `kTemperatureStops`를 함께) 키운다. `[0, 1]` 자름은 사전곱 'over'가 성립하게(rgb ≤ 1) 하고, `rgba16Float` 드로어블에서 1을 넘는 값이 EDR로 더 밝게 보이는 일을 막는다(EDR 동작 자체는 확인 안 함). 감마 모드(하네스 기본, 웹 방식)에서는 sRGB 값에 그대로 적용된다 — 앱은 선형 모드만 쓴다.

### 방 조명에 맞춘 자동 노출·색온도 (2026-12-01, 이슈 #15)
- **결정**: ARKit `EnvironmentLightEstimationProvider`(visionOS 2.0+, `isSupported`일 때만)의 `EnvironmentProbeAnchor.environmentTexture`(cube, 선형 HDR, Display P3 — SDK `environment_light_estimation.h` 76~92행)를 GPU에서 평균한다. 6면, 면 크기 16에 가까운 mip, 입체각 가중 `1/(1+u²+v²)^1.5`(`averageEnvironmentCube`, 스레드그룹 하나). 평균을 선형 sRGB로 바꾸고 `cameraScaleReference`를 곱해 휘도 L과 R/B 비를 얻는다. **창의 'Auto (room light)'를 켠 순간의 방을 기준**으로, 자동 EV = log2(L / L기준)([−2, +1]), 자동 색온도 = log2((R/B) / (R/B)기준) / (2 × 0.5)([−1, 1], `temperature`가 R/B 비를 2^t로 바꾸므로)를 수동 값에 더한다(노출은 EV끼리, 색온도는 더한 뒤 [−1, 1]로 자름, 채도는 수동만). 시간 평활은 로그 공간 지수 평활(시간 상수 1 s)로 한다. 기본은 끔이고, Debug 'Use this room as reference'로 기준을 다시 잡는다.
- **이유**: (1) 절대값이 아니라 **기준 대비**로 정한 까닭: `cameraScaleReference`의 단위와 '어느 밝기에서 촬영 색이 맞는가'를 알 수 없고, 프로브 색이 이미 화이트밸런스된 값인지도 문서에 없다. 기준 방에서는 사람이 슬라이더로 맞추고, 자동은 거기서 달라진 만큼만 따라가게 하면 어느 쪽이든 틀리지 않는다. (2) 빛 2배 = +1 EV(비율 1:1): 반사 물체는 조도에 비례해 밝아진다. (3) 평균은 '전체 노출·화이트밸런스' 맞춤이 범위이므로 방향을 버린다(방향성 조명·재조명은 범위 밖). (4) 프로브가 오지 않아도 토글을 켠 그 순간에 기준이 잡히도록, 자동이 꺼져 있어도 프로브를 읽어 둔다(16² × 6 텍셀 축소 한 번, 최소 0.25 s 간격).
- **검토한 대안**: (a) 절대 기준(L기준 상수) — 근거가 없는 숫자가 하나 생기고 방에 따라 크게 틀릴 수 있어 기각. (b) 카메라 프레임(`CameraFrameProvider`)의 평균 — 엔터프라이즈 권한이 필요하고 노출이 자동이라 기각. (c) 프로브를 CPU로 읽기 — private 저장일 수 있고(확인 안 됨) GPU 축소가 간단하다. (d) 수동 값을 자동으로 덮어쓰기 — 이슈가 '합산'을 요구하고, 사람이 맞춘 값을 잃는다.
- **확인한 것**: 맥 단위 테스트 16개(색역 밖의 주황빛은 값을 버리지 않고 따뜻한 쪽 한계로). 합성 cube 텍스처로 균일색 평균, 면 값 1~6 → 3.5(면마다 입체각이 같음), 면 가운데만 밝을 때 텍셀 비율보다 큰 값(입체각 가중 — 가중을 빼면 실패), mip 선택. 추정기의 기준·평활(1 τ 뒤 63%)·범위·되돌아간 시간, 수동과 합산(자동 0이면 수동과 같은 값). 하네스 5조건은 main과 바이트 동일(셰이더 라이브러리에 커널만 추가). 27.2 시뮬레이터에서는 `isSupported` false(`light=false`) → 토글 비활성 문구, 수동만. GPU 축소가 실패하면(command buffer status) 값을 쓰지 않고, 스레드 수가 커널과 다르면 커널이 가중치 0을 돌려 값이 없다.
- **가정(기기 확인)**: `environmentTexture`가 `shaderRead`로 읽힌다. Display P3는 D65 백색이다. 프로브 갱신 주기와 `cameraScaleReference`가 방 밝기 변화를 따라간다. world sensing 외의 인증은 필요 없다(런타임에 확인하고, 다르면 시작하지 않고 로그를 남김). 

## 5. 깊이 — 한 패스 안에서 4단계
역방향 Z, clearDepth 0. 한 `MTLRenderCommandEncoder` 안에서 순서대로:
1. **방 메시(기기 전용)**: 깊이만 쓰기(colorWriteMask 없음). 실제 가구가 가상 오브젝트를 가리게 하는 가림막.
2. **접촉 그림자**: 바닥 평면 위 부드러운 타원(검정, 알파 사전곱). 깊이 테스트만(쓰기 없음) → 가구 뒤 그림자는 가려짐.
3. **splat 색**: 깊이 테스트 `greaterEqual`(방 메시보다 가까운 것만), 깊이 쓰기 없음, 4절 블렌드.
4. **splat 깊이**: 같은 splat을 다시 그리되 `B < 0.35`인 프래그먼트는 discard, 깊이 쓰기 + `greater`, colorWriteMask 없음. '충분히 불투명한 가장 가까운 면'의 깊이가 남는다.
- 원안 잔상(이슈 #9)이 있으면 1 다음에 **반투명 레이어**(디버그 와이어프레임이 켜져 있으면 데칼은 그 아래로 깔린다)(잔상 splat → 화면 전체 ×0.3)를 그리고, 디버그 와이어프레임은 그 뒤로 옮기며, 2의 데칼은 'under' 블렌드로 그린다. 3·4는 잔상을 빼고 그린다(6절 '원안 잔상').
- **이유**: 컴포지터는 깊이로 재투영(머리 움직임 보정)을 하고, `upperLimbVisibility(.automatic)`의 손 가림도 깊이를 쓴다(**가정**, 기기 확인). 블렌드 패스에서 깊이를 쓰면 가장 먼저 그린(가장 먼) splat 깊이가 남거나, 테스트를 켜면 블렌드가 깨진다 → 별도 단계가 필요.
- **대안**: MetalSplatter의 다단계 경로(타일 메모리 imageblock으로 알파 가중 평균 깊이, `MultiStageRenderPath.metal`) — 더 연속적인 깊이. 기각(지금): 시뮬레이터에서 타일 셰이더 지원이 확인 안 됨, 방 메시 깊이 테스트와 합치려면 구조가 더 복잡. 떨림이 보이면 2차로 검토. / 깊이를 아예 안 쓰기: 재투영이 기본 깊이로 되어 머리 움직일 때 오브젝트가 흔들릴 수 있음.
- **비용**: 4단계는 래스터를 한 번 더 한다(블렌드 없음, discard 있음). 9절 측정으로 예산 확인. 설정으로 끌 수 있게. 아래 '해석적 컬링'으로 줄일 수 있다.

### 깊이 단계 해석적 컬링 (2026-12-01, 이슈 #5)
- **결정**: 깊이 단계에서만, α < τ(`depthAlphaThreshold`, 0.35)인 splat은 정점에서 버리고, 나머지는 쿼드 반경을 `R = min(2, √ln(α/τ) + 0.05)`로 줄인다(코너 좌표 × R/2). α는 시간 감쇠를 곱한 값(`EvalSplat.alpha`)이다. 픽셀 discard(`r² > 4`, `B < τ`)는 그대로다. `splatVertex`의 function constant `kIsDepthCullEnabled`로 고르며, 색 파이프라인과 보통 깊이 파이프라인은 false로 만든다. 앱은 `RenderSettings.isDepthCullEnabled`(Debug 토글, `LS4D_DEPTH_CULL=1`), 하네스는 `--depth-cull`이다. 기본은 꺼짐이다.
- **이유**: 깊이 조각은 `B = exp(−r²)·α ≥ τ`일 때만 남으므로, 남는 영역은 해석적으로 `r² ≤ ln(α/τ)`인 원판이다. α ≤ 1, τ = 0.35면 r ≤ 1.03인데 쿼드는 r = 2까지라 넓이의 약 3/4을 래스터만 하고 버린다. 코너 좌표가 쿼드와 함께 줄어 각 픽셀의 r·B·깊이(쿼드 안에서 z가 일정)는 그대로다. 실측(맥 M3 Pro, penguin_walk, 1920² × 2뷰, 깊이 단계 켬, 번갈아 3회): **GPU 4.70 → 3.30 ms**, 깊이 단계 자체(켬 − 끔 2.66 ms)는 **2.04 → 0.64 ms(−69%)**. 예측(약 3.2 ms)과 맞는다.
- **같은 깊이인가**: 색은 바이트 동일(5조건·양안). 원시 깊이(`<out>_depth.f32`)는 쓴 픽셀 1.8만~10만 개 중 **13~42개만 다르다**(B에만 0~13, C에만 0~20, 나머지는 가장 가까운 '남는' splat이 바뀐 픽셀). 여유를 0.5로 크게 해도 14~30개로 같은 수준이고, 다른 픽셀은 실루엣 가장자리가 아니라 몸 안에 흩어져 있다. 원판이 잘린 것이 아니라 꼭짓점이 바뀌어 보간 반올림이 달라지면서 B ≈ τ인 조각이 뒤집힌 것이다(τ를 1e-6쯤 바꾼 것과 같은 효과). 컬링을 끄면 바꾸기 전과 바이트 동일이다(function constant false).
- **검토한 대안**: (a) 정점 셰이더의 런타임 분기 — 이슈 #9에서 분기 하나로 다른 패스의 FMA 묶음이 바뀌어 영상이 바이트 단위로 달라진 일이 있어, 파이프라인별로 정해지는 function constant를 골랐다. (b) 깊이 전용 정점 함수를 따로 복사 — 같은 효과지만 투영 코드가 두 벌이 된다(function constant가 색 경로를 바꿨다면 이걸로 갔을 예비안). (c) 이슈 문구 그대로 `min(2, √ln(α/τ)) + 여유` — τ가 아주 작으면 원래 쿼드(2)보다 커질 수 있어, 여유를 min 안에 넣어 원래 쿼드를 넘지 않게 했다(τ 0.35에서는 같은 값).
- **가정**: 기기(M2, 포비에이션·layered 양안)에서도 비슷한 비율로 줄어든다 → HANDOFF 기기 확인의 CSV A/B/C로 잰다. 컴포지터의 재투영·손 가림에서 13~42 px(0.02~0.24%)의 차이는 보이지 않는다.
- **가정**: (a) 가상 콘텐츠가 없는(알파 0) 영역에 방 메시 깊이가 남아도 합성·손 가림에 문제가 없다. (b) 깊이 임계 0.35가 가장자리 헤일로를 만들지 않는다. 둘 다 기기 확인 항목(HANDOFF G4 체크리스트).
- **MSAA**: 쓰지 않음(샘플은 4×). splat은 가우시안이라 가장자리가 이미 부드럽고, 4×는 블렌드·저장 비용이 는다. 방 메시 가림 경계는 계단이 보일 수 있음(기기 확인).

## 6. 좌표·스케일·접지
- 월드: ARKit 월드(미터, +y 위, 오른손). 뷰 행렬 = `(deviceAnchor.originFromAnchorTransform · view.transform)⁻¹`, 투영 = `drawable.computeProjection(convention: .rightUpBack, viewIndex:)`(샘플 `Uniforms.swift`와 동일).
- 오브젝트 모델 행렬(굽지 않고 유니폼으로): `M = Placement · T(접지) · S(s) · A`
  - `A`(축 보정): 파일 좌표 → 정준 좌표(+y 위, +z가 오브젝트 정면). G1에서 확정한 값은 7절.
  - `s = realHeightM / fileHeight`. `fileHeight` = 모든 t(61단계)에서 '위' 방향 범위(불투명도 ≥ 0.1인 splat만, 0.5~99.5 백분위 — floater 제외).
  - `T(접지)`: 모든 t에서의 최저점(같은 필터, 0.5 백분위)을 y = 0에, 수평은 t = 0의 중심을 원점에.
  - `Placement`: 바닥 위 위치 + yaw. 바닥 높이는 `FloorProvider`가 준다. 창에서 편집하는 값과 계산은 아래 '배치 편집과 원안 ↔ 수정안'(`Renderer/Sources/SplatCore/Placement.swift`).
- 바닥(`FloorProvider`): `PlaneDetectionProvider.isSupported`이면 분류 floor인 평면 중 머리 아래 가장 가까운 것의 y. 아니면 **가짜 바닥**: y = 0(월드 원점 높이). 머리 높이가 0.3 m보다 낮게 나오면(원점이 바닥이 아닌 경우) `머리 y − 1.6`으로 대체.
- 공분산 변환: `Σ_view = (W₃·M₃) Σ (W₃·M₃)ᵀ` — 균일 스케일·회전·반사 모두 한 식으로 처리.
- 투영 야코비안: `rightUpBack`(카메라가 −z를 봄)에서 NDC 단위로 `J = [[P₀₀/(−z), 0, P₀₀·x/z²], [0, P₁₁/(−z), P₁₁·y/z²]]`. 비대칭(눈마다 다른) 투영의 중심 이동 항은 미분에서 사라지므로 `P₀₀, P₁₁`만 쓴다. 사각형 크기도 NDC 단위로 주므로 포비에이션(rasterization rate map)과 무관하다.
- **가정**: 혼합 몰입에서 ARKit 월드 원점의 y = 0이 바닥 근처다(시뮬레이터·기기에서 머리 높이 로그로 확인).

### 배치 편집과 원안 ↔ 수정안 (2026-11-30, 이슈 #2)
- **결정**: 배치 = 기준(`PlacementAnchor`: 배치할 때의 머리 위치 + 수평 정면) + 창의 값(`PlacementPose`: 거리 0.5~3.0 m, X·Z 오프셋 ±1.5 m, yaw ±180°). 위치 = 원점 + 정면 × max(거리 − Z, 0.5 m) + 오른쪽 × X(최소 앞 거리는 아래 '최소 앞 거리', 이슈 #22), yaw = '보는 사람을 향함' + 편집 yaw. 원안·수정안(`PlacementComparison`)은 이 네 값의 스냅샷이고, 전환은 창의 값만 바꾼다.
- **이유**: '가림 발견 → 옮김 → 같은 자리에서 전후 비교'에서 사람이 생각하는 축은 '내 오른쪽·내 쪽'이다. 전환이 배치값만 바꾸므로 `Playback`(t·일시정지)은 구조적으로 그대로이고, 렌더 스레드가 매 프레임 상태를 읽어 그다음 그리는 프레임에 반영된다. 27.2 시뮬레이터 실측(5회): 창의 `compare: switch` 로그 → 새 배치로 그린 첫 프레임의 `placement:` 로그 16~71 ms(60 Hz에서 1~4프레임), 전환 사이 t는 끊기지 않고 이어짐(`docs/evidence/issue-2/sim27_compare.log`). 창의 값과 '어느 안인지'는 한 덩어리(`PlacementState`)로 넘겨, 전환 프레임에 새 위치가 옛 이름으로 기록되는 일이 없다. 순수 계산은 SplatCore에 두어 `swift test`로 확인한다(앱에는 테스트 대상이 없고, `Packages/ScenePath`는 아직 앱에 연결 전 — ScenePath README 8절).
- **검토한 대안**: (a) 월드 X·Z 축 — 기각: 기기의 ARKit 월드 축은 앱을 켠 방향에 따라 달라 사람이 쓸 수 없다. (b) 원안·수정안을 월드 좌표로 고정 저장 — 보류: 렌더 스레드가 가진 기준을 UI로 넘겨야 하고, 한 자리에서 비교하는 지금 용도에는 필요 없다. (c) 슬라이더 로그를 0.1 m·5°마다 — 기각: 끌기를 멈춘 마지막 값이 빠질 수 있다 → 값이 30프레임 그대로이면 기록, 저장·전환은 그 프레임에 바로 기록.
- **테스트 상자**(`LS4D_TEST_BOX=1`, 가구 대역)는 배치할 때의 기준 자리(오프셋·편집 yaw 없음)에 고정한다. 전에는 매 프레임 오브젝트를 따라가 '옮겨서 가림을 벗어남'을 보일 수 없었다. 상자는 기준 자리에서 보는 사람의 오른쪽 x 0.05~0.6 m, 높이 0.45 m → 원안(오프셋 0)은 아래 오른쪽 절반이 가려지고, X +0.6 m 수정안은 왼쪽 가장자리만 가려진다(두 캡처에서 가림 경계 위치가 같음 = 상자 고정 확인). 완전히 벗어나려면 X +1.0 m 정도(계산, 미실행).
- **가정**: 비교는 한 자리에서 한다 — 'Place in front of me'를 누르면 기준이 바뀌고 두 안도 함께 따라온다. 슬라이더 조작·장면 촬영은 기기에서 확인(시뮬레이터는 자동화 도구의 탭을 받지 않음 → 시험 훅 `LS4D_COMPARE_TEST`로 같은 전환 함수를 돌려 확인).
### 추적이 제한될 때 — 배치 보류 (2026-12-01, 이슈 #10)
- **결정**: 머리 추적을 넷으로 본다 — `tracked`(`DeviceAnchor.isTracked`이고 `trackingState == .tracked`), `limited`(앵커는 있으나 그 외), `noAnchor`(world tracking은 도는데 앵커 없음), `notSupported`(world tracking 없음). 배치 기준(`PlacementAnchor`)은 `tracked`와 `notSupported`일 때만 새로 잡는다. 첫 배치도 기다리고(그동안은 원점 앞 1.5 m 대체 자리), 제한 중 'Place in front of me'는 한 건으로 보류했다가 회복되는 첫 프레임에 그때의 머리 자세로 처리한다. 그동안 오브젝트는 마지막 유효 배치에 그대로. 가짜 바닥 높이(첫 머리 높이로 한 번 정함)도 `tracked`인 머리로만 정한다. 판단은 `SplatCore/PlacementHold.swift`(테스트 9개), 매핑·로그·창 표시·시험 경로는 `App/LifeSize4D/TrackingHold.swift`.
- **이유**: 배치는 머리 자세에 붙는다. 위치를 잃은 자세로 잡으면 엉뚱한 자리(바닥 아래, 벽 너머)에 놓이고 사용자는 원인을 알 수 없다. 요청을 버리면 버튼이 안 먹은 것처럼 보이므로 보류해 두고, 상태를 창에 보여 준다. `notSupported`를 막지 않는 것은 그때의 자세가 원래 고정된 대체값이라 기다려도 나아지지 않기 때문(2.5 시험 실행 경로 유지).
- **검토한 대안**: (a) 제한 중 요청을 버리고 창에만 알림 — 다시 눌러야 해서 기각. (b) 회복 뒤 일정 시간(예: 0.5초) 안정되면 처리 — 추적이 깜빡일 때 더 안전하지만 지연이 생기고, 기기 실측 전이라 근거가 없어 보류(기기에서 깜빡임이 보이면 다시 봄). (c) `isTracked`만 보기 — 아래 가정 ① 때문에 `trackingState`도 함께 본다.
- **가정(확인 안 됨)**: ① `isTracked`는 방향만 추적될 때도 true일 수 있다(SDK에서 두 값의 관계를 문서로 확인하지 못함). 그래서 둘 다 본다. ② 기기에서 카메라를 가리면 `trackingState`가 `limited` 계열로 바뀐다 — 기기 확인 순서 8번. ③ 회복 직후 첫 `tracked` 자세는 믿을 만하다(위 대안 b).
- **시뮬레이터 확인**: 시뮬레이터는 늘 `tracked`라서 `LS4D_TRACKING_TEST=<초>`로 한 주기 걸러 `limited`를 강제하고 그때마다 배치 요청을 한 번 넣는다. 27.2 시뮬레이터, 4초: 보류 → 회복 3주기, 다시 놓인 프레임 481·960·1440(8·16·24초, 60 Hz), 창에 `Tracking: limited — placement on hold` ↔ `Tracking: tracked` — `docs/evidence/issue-10/`.
- **렌더에 적용하는 배치(#41)**. 제한 중에는 마지막으로 그린 오브젝트·잔상의 월드 X/Z·yaw와 공통 바닥 높이를 유지한다. 창의 요청값과 바닥 감지는 갱신될 수 있고, 회복되는 첫 프레임에 모아 적용한다. 복원 앵커는 방 좌표의 표시점에서 계산하므로 제한 중에도 즉시 꺼내 기준으로 삼고, 앞서 보류된 배치 요청은 #39의 처리로 지운다. 제한 중 복원 위치의 화면 반영은 회복 시점까지 기다린다. 기존 추적 미지원 대체 경로는 매 프레임 값을 적용한다.
- **검토한 대안(#41)**. 복원 앵커를 회복할 때까지 큐에 두면 앞선 배치 요청이 회복 시 먼저 처리되고, 복원 뒤에 새로 누른 배치도 같은 프레임에 덮인다. 복원은 즉시 접수하고 화면의 배치 계산만 보류한다.
- **가정(#41)**. 현재 방에서 이미 지정한 바닥 표시점의 월드 좌표는 해당 복원을 계산하는 동안 유효하다고 본다. 보류 중 복원 시 화면과 창의 시간 차이가 실기기에서 어떻게 읽히는지는 확인하지 않았다.
### 최소 앞 거리 — Distance − Z를 0.5 m 이상으로 (2026-12-01, 이슈 #22)
- **결정(사용자 결정 2026-12-01)**: 오브젝트는 항상 보는 사람 앞에 둔다. 보정 기준을 Distance 하나가 아니라 **최종 앞 거리(Distance − Z)**로 옮기고, 최소를 Distance 슬라이더 최솟값과 같은 **0.5 m**로 한다(`PlacementPose.minimumDistanceM = distanceRangeM.lowerBound`, 전에는 0.1 m). X·Yaw는 묶지 않는다. 묶이면 창의 Z 아래에 'Too close: stays 0.50 m in front'(경계의 float 오차 1 mm 이내는 묶임으로 보지 않음. 줄은 늘 자리를 차지하고 묶이지 않으면 투명 — Z를 끄는 중 창 높이가 바뀌지 않게). `placement:` 로그 끝에 `(front clamped to 0.50 m)`.
- **이유**: 전에는 Distance만 ≥ 0.1 m로 보정한 뒤 Z를 빼서, 창이 허용하는 값만으로 최종 앞 거리가 −1.0 ~ +4.5 m였다 — Distance 1.5 · Z +1.5는 발밑(0, 0), 0.5 · +1.5는 1 m 뒤(Codex 리뷰, 이슈 #22 재현). Distance만으로 0.5 m보다 가까이 둘 수 없는데 Z로는 가능한 것도 어긋난다. 0.1 m는 사실상 몸 안이다.
- **검토한 대안**: (a) 뒤쪽 배치를 허용하고 UI·주석에 명시 — 사용자가 기각(가림을 피해 옮기는 용도에서 뒤로 가는 것은 실수에 가깝다). (b) 같은 방식, 최소 0.1 m 유지 — 기각(위 이유). (c) Z 슬라이더 범위를 Distance에 따라 줄이기 — 슬라이더 범위가 끄는 중에 바뀌어 손에 걸리는 값이 튀므로 기각, 대신 문구로 알림.
- **가정**: 0.5 m 앞이면 몸과 겹쳐 보이지 않는다(오브젝트 발자국 반지름은 자산마다 다르고, 큰 자산은 0.5 m에서도 몸에 걸칠 수 있다 — 기기 확인 9번에서 펭귄으로만 확인 예정).

### 바닥 표시점 두 개로 기준 좌표 — 저장 · 다시 열기 (2026-12-01, 이슈 #11)
- **결정**: '물리 기준점 기반 로컬 좌표계 정합'(SLAM이 아님). 바닥 테이프 표시점 A(원점)·B(방향점) → 좌표계: 원점 A, +x = 수평 (B − A) 방향, +y 위, +z = x × y. 저장 파일 `Documents/layout.lifesize4d.json`(`lifesize4d_layout` v1)의 위치는 모두 이 좌표계 기준이다: 자산 ID·realHeightM, 배치 기준 자세(`PlacementAnchor` → 로컬 x·z·yaw), 창 값(current·original·revision, shown), 그 값이 놓는 자리(로컬 x·z·yaw), t·일시정지, 색감 3값. 다시 연 뒤 A·B를 지정하고 'Restore layout' → 기준 자세를 새 좌표계로 방에 놓고 창 값을 그대로 되돌린다 → 슬라이더·원안 ↔ 수정안이 저장 때와 같다. 계산·형식은 새 패키지 `Packages/SpaceModel`(순수 Swift, 테스트 27개), 연결은 `App/LifeSize4D/FloorRegistrationModel.swift`·`FloorRegistrationControls.swift`, 원안·수정안 재구성은 `SplatCore/PlacementRestore.swift`(테스트 6개).
- **입력**(창의 스위치): (a) **Pinch** — `LayerRenderer.onSpatialEvent`(메인 액터, SDK 27.2 `_CompositorServices_SwiftUI`), 핀치마다 첫 `.active` 이벤트의 `selectionRay`(visionOS 1.0+)와 바닥의 교점. 광선이 없으면 손 위치(`inputDevicePose`)에서 수직 아래. (b) **Head ray + 'Mark here'** — 머리 −z 광선의 교점에 흰 조준점, 머리로 맞춘 뒤 눈으로 버튼을 보고 핀치. 교점은 ScenePath `intersectFloor`(8° 미만 스침·20 m 넘음 거부). 추적이 `tracked`가 아니면 지정을 거부(#10). 두 점이 0.3 m 미만이면 거부, 1.0 m 미만이면 로그에 경고.
- **기록**: 지정마다 `registration:` 로그 + `Documents/registration.csv` 한 행 — 같은 실행 안에서 직전 지정 대비 원점·방향점 편차(cm), 축 각(°), 기준선 차(cm), 그 차이로 지금 오브젝트가 움직일 거리(cm). 저장 파일이 있으면 저장 때 기준선과의 차(세션이 달라도 같아야 하는 불변량). Pinch면 광선 원점 ↔ 머리 거리(cm).
- **바닥 점**: A 빨강·B 초록(지름 8 cm), 오브젝트 배치점 청록(5 cm, 줄자로 잴 기준), 조준점 흰색. 기존 바닥 데칼(shadow 모드는 rgb를 그대로 쓴다). 'Show marks on the floor'로 끈다.
- **이유**: 앱을 다시 열면 ARKit 월드 원점이 바뀌어 머리 기준 배치가 다른 자리에 놓인다. 바닥의 두 점은 방에 고정되어 있고 사람이 다시 찾을 수 있으며, 두 점이면 바닥 위 강체 변환(x·z·yaw)이 정해진다(높이는 그때의 바닥에서 다시 얻는다). 창 값과 기준 자세를 함께 저장하면 편집 상태(슬라이더, 원안 ↔ 수정안)가 그대로 돌아오고, 같은 파일의 좌표계 기준 x·z·yaw와 비교해 배치 규칙이 바뀌었는지(#22 같은 변경) 복원 로그의 `window check … mm`로 드러난다.
- **오차 모델**: 표시점마다 오차 e(독립), 기준선 L, 원점에서 r 떨어진 오브젝트의 오차 ≈ e + r·√2·e/L(원점 이동 + 축 회전, `FrameDeviation.predictedObjectErrorM`). e 1 cm, L 1.5 m, r 2 m → 2.9 cm. 시선 정확도가 1°라면(가정) 서서 1~2 m 앞 표시점을 볼 때 교점 오차 e ≈ 3~4 cm(약 2 m × tan 1° / sin 60°) → 같은 조건에서 7~9 cm. 머리 광선은 조준점이 보여 e ≈ 1 cm로 예상 → 약 3 cm. 그래서 기준선 1.5 m 이상, 오브젝트는 두 점 근처, 측정은 편차가 작은 입력으로 한다.
- **검토한 대안**: (a) ARKit 월드 앵커 저장·자동 복원 — 이슈 범위 밖(다음 단계 후보). (b) 표시점 하나 + 머리 방향으로 yaw — 머리 방향 오차가 그대로 축 오차라 기각. (c) 셋 이상 + 최소제곱 — 바닥 위 강체 변환은 두 점이면 정해지고 지정 시간이 늘어 보류(편차가 크면 같은 점 여러 번 평균이 먼저). (d) ScenePath `SceneDocument` v1 재사용 — 원안·수정안, 창 기준 자세, 색감 자리가 없어 앱 기능 하나 때문에 ScenePath 스키마를 바꿔야 해서 따로 둠. G5에서 여러 오브젝트를 저장할 때 합칠지 다시 본다. (e) 좌표계 기준 x·z·yaw만 저장하고 창 값을 역산 — Distance·Z 나누기가 정해지지 않고 슬라이더 범위를 넘을 수 있어 기각.
- **가정(확인 안 됨)**: ① `selectionRay`가 ARKit 월드(device anchor와 같은) 좌표다 — `ray origin to head`가 수 cm(눈 ↔ 기기 원점)이면 맞다. ② 간접 핀치의 첫 `.active` 이벤트에 광선이 있다. ③ 바닥 높이가 세션마다 같다(x·z만 쓰므로 높이 차는 그릴 높이에만 영향). ④ 시뮬레이터에서 마우스 클릭이 간접 핀치가 된다(INTERACTION 0절, 자동화로는 확인 불가).
- **복원과 보류된 배치 요청(사용자 결정 2026-12-01, 이슈 #39)**: 추적 제한 중 보류된 'Place in front of me'(#10)는 복원하면 **버린다** — 복원한 자리가 이긴다. 렌더 스레드가 복원 기준 자세를 적용하는 프레임에 `PlacementHold.acceptRestoredPlacement()`가 보류 요청을 지우고 '첫 배치 완료'로 표시하며(아직 첫 배치 전이어도 복원 자리를 덮지 않게), 지운 요청이 있으면 로그 `placement: held request dropped, the restored layout stays (tracking …)` 한 줄. 복원 뒤의 새 요청은 전처럼 보류·처리된다. 이유: 보류 요청은 복원 전의 머리 자세를 기준으로 한 의도라, 회복 때 처리하면 사용자가 방금 맞춘 물리 자리에서 오브젝트가 튀어 나간다. 테스트 4개(`PlacementHoldTests`), 27.2 시뮬레이터 `LS4D_TRACKING_TEST=4` + `LS4D_MARKS_ACTION=restore@5`: 보류 → 복원 → 지움 → 8초에 회복해도 다시 놓지 않음 — `docs/evidence/issue-39/`.
- **시뮬레이터 확인**(27.2, 이 작업 전용 기기 `LifeSize4D-AVP-floor`): 시험 훅 `LS4D_MARKS`(머리에서 바닥점을 지나는 광선을 Pinch와 같은 함수에 넣음)·`LS4D_MARKS_ACTION`. ① 저장: 1 cm 어긋난 두 번째 지정 → 원점 1.1 cm·방향점 1.4 cm·축 +0.19°·오브젝트 0.8 cm. ② 앱을 다시 실행하고 표시점을 20° 회전 + x 0.3 m로 옮겨 복원 → 현재·원안·수정안 자리가 같은 강체 변환의 기대값과 0.38 mm 이내(로그 소수 셋째 자리 반올림 한계), yaw 차 0.00°, `window check 0.0 mm`, 창 값 Distance 3.00·X +0.60·Yaw +30°·'Showing: revision'·t 0.356 복원. ③ 먼 표시점으로 빨강·초록 점이 그 자리에 그려짐. 색감 복원은 시험 훅이 없어 저장 파일 값으로만 확인(기본값) — `docs/evidence/issue-11/`.

### 원안 잔상 — 반투명 레이어 (2026-12-01, 이슈 #9)
- **배경**: 포트폴리오 사진 한 장에 '가려진 원안 → 옮긴 수정안'이 함께 보여야 한다. 'Ghost at original'을 켜면 저장한 원안 자리에 같은 자산(같은 t·색감)을 불투명도 0.3으로 한 번 더 그린다. 지금 보이는 안이 원안이면 같은 자리에 겹치므로 숨긴다(`PlacementComparison.ghostPose(current:)`).
- **결정(사람이 정함)**: 잔상을 오브젝트 전체 불투명도(`SplatObject.opacity`)로 다룬다. 0 = 숨김(계산·정렬·그리기 생략), 1 = 보통, 그 사이 = **반투명 레이어**. 정렬은 모든 오브젝트를 합쳐 한 번만 하고, CPU에서 정렬 결과를 [보통 오브젝트 | 레이어]로 나눈다(안정 분할, 각 부분은 뒤→앞 그대로). 한 렌더 패스 안의 순서는 방 메시(깊이만) → **레이어 splat**(투명으로 지운 타깃에 보통 'over') → **전체 곱하기 패스**(풀스크린 삼각형, blend source = zero, destination = blend color·blend alpha = 0.3, 양안은 vertex amplification) → 와이어프레임(디버그) → 데칼 → 나머지 splat 색 → 깊이(레이어 제외)다. 타깃이 투명에서 시작하고 레이어가 처음 색을 쓰므로, 곱한 결과 `0.3·L`은 레이어 L을 30%로 합성한 것과 같다.
- **이유 — 실측(하네스, penguin_walk t 0.25, 잔상만 따로 놓고)**: 처음 계획한 'splat마다 알파 ×0.3'(A)은 펭귄 속 splat이 겹겹이 쌓여 잔상 픽셀의 쌓인 알파 **중앙값 0.996**(70%가 0.9 초과)이었다. 반투명하게 보이지 않고, 원래는 가려지던 속 splat이 드러나 거칠다. ×0.1로 줄여도 중앙값은 0.89다. 레이어 방식(D)은 **중앙값 0.300**이고, '불투명 잔상 × 0.3' 예측과 최대 2e-4(float16 반올림) 안에서 맞는다. 비교 그림 `docs/evidence/issue-9/ghost_options_ACD.png`.
- **세부 결정**:
  - **거르기는 CPU 분할로 한다(셰이더 분기가 아니라)**: 정점 셰이더에서 대상 오브젝트가 아니면 버리는 분기를 넣었더니, 잔상이 없을 때도 world 조건 영상이 바이트 단위로 달라졌다(PSNR 105 dB, 최대 차 0.003, 실행마다는 같음). 분기 때문에 컴파일러의 FMA 묶음이 바뀐 것으로 본다(단위 모델 행렬인 orbit 조건만 같았음). 분할은 셰이더를 건드리지 않고, 정점 작업도 두 배가 되지 않는다(각 splat을 한 번씩만 그림).
  - **데칼은 레이어가 있을 때 'under'**(`dst + (1 − dstA)·src`, 그리는 순서는 반대)로 그린다. 바닥에 선 잔상 실루엣 안에 보이는 바닥은 거의 다 잔상 뒤쪽인데, 보통 'over'로 그리면 격자·그림자가 잔상 몸 위에 덮인다.
  - **잔상은 깊이를 쓰지 않는다**: 반투명 잔상이 손 가림(재투영)에 끼지 않게 한다. 대신 깊이 단계를 켠 기기에서는 잔상 픽셀이 방 메시·무한대 깊이로 재투영되어 머리를 움직일 때 흔들릴 수 있다(기기 확인). 방 메시 깊이 검사는 받으므로, 원안이 가구 뒤에 있으면 잔상도 가구에 가려진다(사진 의도와 맞음).
  - 앱은 처음부터 오브젝트 2개([0] 배치 오브젝트, [1] 잔상)를 잡고, 끄면 opacity 0으로 둔다. 다시 할당하지 않으므로 전환할 때 끊김이 없다. 메모리는 약 +10 MB(60,091 splat × 약 180 B).
- **비용(맥 M3 Pro, 1920² × 2뷰, 300프레임, 깊이 단계 켬, 번갈아 3회)**: 잔상 끔 GPU 4.68~4.75 ms · 정렬 0.29~0.31 ms. opacity 0(앱의 '끔')도 4.65~4.68 / 0.29~0.32로 같다. main과 번갈아 재도 4.67~4.81로 같다. **켬**이면 GPU 6.65~6.70 ms(+2.0 ms: splat 6만 개 색 단계 + 풀스크린 곱하기), 정렬 0.79~1.32 ms(splat 2배 + 분할).
- **검토한 대안**: (A) splat 알파 ×0.3 — 위 측정으로 기각. (C) 화면 픽셀 30%만 그리기(4×4 Bayer 스티플, 시험판) — 평균 알파 0.31로 반투명은 맞지만 1:1로 보면 망점 무늬이고, 기기의 재투영·캡처에서 반짝임·모아레가 날 수 있다 → 레이어 방식이 안 되면 스위치로 넣을 예비안. (E) 잔상을 별도 텍스처에 그려 ×0.3으로 합성 — 순서를 오브젝트 단위로 고를 수 있지만 텍스처·패스가 늘고, 포비에이션(rate map)·양안 layered 동작은 기기에서만 확인된다. (F) 정점 셰이더에서 대상 오브젝트만 남기기(사람이 처음 제안한 방식) — 위 '거르기' 이유로 CPU 분할로 바꿈.
- **한계**: 잔상은 늘 나중에 그린 것들(수정안·데칼) 뒤에 깔린다. 수정안이 잔상보다 뒤에 있으면 겹친 부분의 앞뒤가 틀린다(테스트 `testTranslucentLayerLiesUnderTheOtherObjects`가 이 동작을 고정). 반투명 오브젝트가 여러 개면 한 레이어를 같이 쓰고 가장 낮은 불투명도로 합성한다(지금 용도는 잔상 하나).
- **가정**: 기기(포비에이션 rate map + layered 양안)에서도 풀스크린 곱하기가 두 눈 모두 덮는다(맥 하네스 `--stereo` 2층 + amplification에서는 확인). 0.3이 실제 방 사진에서 잘 보인다. M2에서 켬일 때 +2 ms 정도가 예산 안이다 → 기기 확인.

## 7. 축 — G1에서 확정 (2026-11-17)
- **결정**: `.splatv` 오브젝트 파일 좌표는 **위 = +y, 정면(부리 방향) = +x**, 오른손 좌표계. 정준 좌표(+y 위, +z 정면)로 가는 `A`는 y축 둘레 회전(반사 없음): 정준 x = −파일 z, 정준 y = 파일 y, 정준 z = 파일 x. 코드: `AxisConvention.splatvDefault`(`Renderer/Sources/SplatCore/Grounding.swift`), 사이드카 `upAxis`·`forward`로 자산별 덮어쓰기.
- **근거(이미지를 직접 확인)**: json 카메라(위치 (0,0,−3), 단위 회전)를 웹 코드 그대로 OpenCV식(y 아래, z 앞)으로 해석하면 penguin_walk가 **거꾸로** 나온다 — 머리·부리가 화면 아래(= +y), 발이 위(`out/g1/ref_t025.png`, `cmp_t000.png`). yaw 0에서 부리가 화면 오른쪽(+x), yaw 90(카메라가 −x에서 +x를 봄)에서는 등만 보인다(`out/g1/ref_t025_yaw90.png`) → 배가 +x 쪽. 위 = +y, 정면 = +x로 놓고 월드(y 위)에 세운 렌더 `out/g3/world_t025.png`에서 펭귄이 바로 서서 카메라를 본다.
- SPEC의 '카메라는 OpenCV식' 가정은 **카메라 해석으로는 맞고**(웹 `getViewMatrix`/`getProjectionMatrix`가 그렇게 씀), 다만 그 카메라로 보면 오브젝트가 뒤집혀 있다. 웹 Scene Composer는 레이어 회전으로 세운 것으로 보인다(**가정**, 확인 안 함 — 우리에겐 필요 없음).
- **다른 자산은 축이 다르다(확인함, 처음 가정은 틀렸음)**: 8개를 네 방향 + 위에서 렌더(`out/assets/axes_sheet_0.png`, `axes_sheet_1.png`)하고 수평 주축·머리 쪽 치우침을 수치로 계산해 정했다. 사이드카 `App/LifeSize4D/Assets/<이름>.meta.json`에 기록, 그 메타로 바닥에 세운 확인 렌더는 `out/assets/world_sheet.png`(8개 모두 바로 서서 카메라를 봄).
  | 자산 | 위 | 정면 | 비고 |
  | --- | --- | --- | --- |
  | penguin_walk | +y | +x | |
  | bear | +y | +x | |
  | fluffy_fur | +y | +x | |
  | seal | +y | −x | |
  | penguin_slide | +y | −x | 엎드린 자세 |
  | bear2 | +y | +z | |
  | flamingo | +y | (−0.55, 0, −0.83) | −z에서 34° 틀어짐 → `forwardVector`로 기록 |
  | cat_rotate | **−y** | +x | 파일이 다른 자산과 위아래 반대(다리가 +y 쪽) |
- 따라서 `AxisConvention.splatvDefault`(위 +y, 정면 +x)는 기본값일 뿐이고, **자산마다 사이드카가 있어야 한다**. 새 자산은 `SplatHarness --world --meta <파일>`로 한 장 렌더해 확인한다.
- 사이드카의 `realHeightM`은 사용자가 정한다(BRIEF 4.2). 지금은 `null`(앱은 1.0 m로 대체)이고 `suggestedRealHeightM`에 Claude 제안값과 근거만 적어 두었다(penguin_walk만 임시 1.0 m).

### G1 결과 — 기준 렌더러와 Metal 비교 (penguin_walk, 800×800, 60,091개 유효)
| 조건 | PSNR(RGBA float) | 8비트 RGB | 최대 절대 오차 |
| --- | --- | --- | --- |
| t = 0, 감마 블렌드 | 62.1 dB | 61.1 dB | 0.019 |
| t = 0.25, 감마 | 67.6 dB | 64.3 dB | 0.043 |
| t = 0.5, 감마 | 68.6 dB | 64.9 dB | 0.050 |
| t = 0.25, 선형 블렌드(기준도 선형) | 69.3 dB | 65.8 dB | 0.060 |
| t = 0.25, yaw 90 | 69.0 dB | 65.6 dB | 0.064 |
| t = 0.5, yaw 200·elev 25·dist 2 | 63.7 dB | 60.5 dB | 0.038 |
- 기준: `tools/ref_render.py`(웹 식 그대로, 앞→뒤 'under', float64) `--sort dist`. Metal: 뒤→앞 'over', rgba16Float, 16비트 계수 정렬. → 4절의 '두 블렌드가 같다'와 2절의 컴퓨트 평가가 맞음을 확인. 남은 차이는 정렬 양자화(65,536칸)와 half 정밀도.
- 정렬 기준에 따른 차이(같은 Metal 그림 대비): 웹 방식(정적 위치의 z) 46.4 dB, pos(t)의 z 47.4 dB, 최대 오차 0.31 — 겹친 splat의 순서가 달라지는 몇몇 픽셀. 거리 기준을 유지(3절).
- 파일의 60,416개 중 325개는 0으로 채운 자리(텍스처 폭 맞춤, trbf_scale = 0). 웹은 NaN으로 우연히 안 그려진다. 우리는 읽을 때 뺀다 → 유효 60,091개.

## 8. 시간(재생)
- 위상 `t ∈ [0,1]`. `durationS`(메타, 없으면 웹과 같은 느낌의 3.14 s 반주기 → 기본 3 s), 모드 `pingpong`(웹 `sin` 왕복과 같은 방향 전환) 또는 `loop`. 일시정지·문지르기는 위상을 직접 설정.
- 프레임의 `t`는 벽시계가 아니라 `drawable.frameTiming.presentationTime` 기준으로 계산(표시 시각과 맞춰 떨림 방지).
- `loop`에서는 t = 1 → 0 경계에서 자세가 튄다(자산이 순환 동작으로 만들어지지 않음). 기본은 `pingpong`.

### 시간 불투명도 — 앱은 '솔리드' 모드가 기본 (2026-11-17 추가)
- **확인한 사실**: 동물 자산 8개 모두 **모든 splat의 trbf_center = 0.5, trbf_scale = 0.5**다(SPEC의 'center 0~0.5'는 실제와 다름). 그러면 `topacity = exp(−((t−0.5)/0.5)²)`는 splat마다 다른 타이밍이 아니라 **오브젝트 전체에 걸리는 하나의 페이드**다: t = 0.5에서 1, t = 0과 1에서 0.37.
- **결정**: `asset.hasUniformTrbf`인 자산은 앱에서 시간 불투명도를 무시한다(`SplatObject.solidOpacity`, 설정 `solidTemporalOpacity`, 기본 켬). 셰이더 `ObjectUniforms.flags` 비트 0, CPU 정렬·접지 계산도 같은 플래그를 쓴다.
- **이유**: 실제 크기로 방에 서 있는 오브젝트가 3초마다 반투명(속이 비쳐 보임)해졌다 돌아오면 '거기 있다'는 느낌이 깨진다. 비교 그림 `out/g1b/web_vs_solid_t000.png`: t = 0에서 웹 방식은 몸통 안쪽이 얼룩처럼 비친다(불투명 영역 평균 알파 0.916 → 솔리드 0.976). 웹은 `sin` 시간이라 양 끝에 오래 머물러 대부분의 시간 동안 흐린 상태다.
- **검증**: 기준 렌더러에도 `--solid`를 넣어 비교 — t = 0에서 68.7 dB, t = 0.5에서는 웹 방식과 같은 그림(68.6 dB). G1 비교(웹과 같은 식)는 그대로 `solid` 없이 한다.
- **대안**: 웹 그대로(충실하지만 흐림) / 균일하지 않은 trbf를 가진 자산이 들어오면 자동으로 웹 방식(`hasUniformTrbf == false`).

## 9. 프레임 예산 (90 Hz = 11.1 ms) — 맥 실측 + M2 보수적 가정
| 단계 | 예산 | 측정(M3 Pro, penguin_walk 60,091개, 300프레임 평균/최대) | 비고 |
| --- | --- | --- | --- |
| CPU 키 계산 + 계수 정렬 | ≤ 1.5 ms | 0.30 / 0.40 ms | 5개(약 30만 개)면 약 1.5 ms 예상 |
| CPU 인코딩(컴퓨트 + 그리기 명령) | ≤ 0.3 ms | 0.02 / 0.08 ms | |
| GPU 전체(4D 평가 + 색 + 깊이), 1920×1920 × 2뷰 | ≤ 7 ms | 4.5 ms(깊이 패스 끔: 2.6 ms) | 오브젝트가 1.5 m 앞, 화면 높이의 약 1/3 |
| GPU 전체, 800×800 × 1뷰 | — | 1.3 ms | G1 비교 조건 |
| 셰이더 소스 컴파일 + 파이프라인(시작 1회) | — | 약 325 ms(캐시 뒤 2~43 ms) | |
| 자산 읽기 + 접지 계산(시작 1회) | — | 2.7~12 ms + 32 ms | 61단계 |
| 여유 | ≥ 2 ms | | |
- 측정 명령: `cd Renderer && swift run -c release SplatHarness --asset <penguin_walk.splatv> --bench 300 --stereo --size 1920 --world --color linear --focal 1700`. GPU 시간은 `commandBuffer.gpuEndTime − gpuStartTime`. 최대값(27.9 ms)은 첫 몇 프레임의 준비 비용이 섞인 값.
- 깊이 패스가 GPU 시간의 약 43%(1.9 ms)다 → 기기에서 예산이 모자라면 가장 먼저 줄일 곳(해상도 절반 깊이, 또는 imageblock 방식).
### 기기와 보수적 예산 (사용자 확인, 2026-11-17)
- **기기**: Apple Vision Pro MQL83LL/A(2024년 첫 모델) — **M2, 8코어 CPU · 10코어 GPU, 16 GB**. 위 표의 맥(M3 Pro, 18코어 GPU급) 수치는 **낙관적 하한**으로만 쓴다. 근거: GPU 코어 수가 적고, 기기는 같은 SoC로 추적·패스스루 합성도 함께 돌리며, 눈당 렌더 해상도가 맥 시험(1920²)보다 크고, 열 제한이 있다. → 기기 GPU 시간을 맥의 **3~4배로 가정**하고 계획한다(가정, 첫 기기 실행에서 실측으로 교체 → **교체됨**, 아래 '기기 실측': 비관적이었음).
- **보수적 예산(M2, 90 Hz = 11.1 ms)**
  | 구성 | splat 수 | 맥 실측/추정 GPU | M2 가정(×3~4) | 판단 |
  | --- | --- | --- | --- | --- |
  | 오브젝트 1개, 깊이 단계 켬 | 6만 | 4.5 ms | 14~18 ms | **초과 가능** → 깊이 단계 끄거나 품질 낮춤 |
  | 오브젝트 1개, 깊이 단계 끔 | 6만 | 2.6 ms | 8~10 ms | 경계 |
  | 오브젝트 3~5개, 깊이 단계 끔 | 18만~30만 | 화면 점유에 비례(추정 4~8 ms) | 12~30 ms | 품질 스위치 필수 |
  | 배경 | 25만~50만부터 | 미측정 | — | 2주 차, 기기 실측 뒤 결정 |
- **계획 한도**: 동시 오브젝트 **3~5개**(코드 한도 `SplatRenderer.maxObjects = 8`), 배경은 **25만~50만 개부터** 시작해 실측으로 올린다(100만은 M2에서 기본값으로 두지 않는다).
- **끌 수 있는 스위치(유지할 것)** — `App/LifeSize4D/RenderSettings.swift`
  1. `splatDepthPass`(splat 깊이 단계): 끄면 GPU 약 43% 절감(맥 기준). 끄면 재투영·손 가림이 방 메시 깊이만 쓴다.
  2. `renderQuality`(Compositor `LayerRenderer.Configuration.maxRenderQuality` + 포비에이션): 눈당 해상도를 낮춘다. **포비에이션이 켜져 있을 때만 쓸 수 있다**(SDK `cp_error.h` 116~119행 `unsupported_render_quality = -18`: "foveation is disabled" 이면 레이어 생성 실패 → 프로세스 중단, 27.2 시뮬레이터에서 실측 2026-11-18). 포비에이션이 꺼진 환경(시뮬레이터)에서는 이 스위치가 없는 것으로 보고 1·3·4만 쓴다.
  3. `maxSplatPixelRadius`(큰 splat 상한, 지금은 웹과 같은 1024) · `lowPassPx2` — 덮어그리기(overdraw) 조절.
  4. 접촉 그림자·방 메시 가림 각각 켬/끔.
  - 기본값: ~~기기 첫 실행은 `splatDepthPass = false`로 시작해 프레임 시간을 본 뒤 켠다~~ → **2026-12-05부터 `splatDepthPass = true`**(이슈 #49, D84). 프레임 시간을 본 결과가 아래 '기기 실측'이고, 끌 이유가 없어졌다. `LS4D_DEPTH_PASS=0`이나 Debug 토글로 끌 수 있다.
- **기기 실측(2026-12-01 밤, 반납 전)** — 위 ×3~4 가정을 대신한다.
  - 조건: Release, penguin_walk 60,091개, Render quality 0.50, 포비에이션 켬, layered 2뷰, 90 Hz, 발열 `nominal`.
  - 출처: 프레임 CSV 11개 `out/device-2026-12-01/documents/frames-20261201-215807-616-*.csv`(git 제외, 원래 폴더). 분석은 `tools/analyze_frames.py`.
  - 프레임 간격 p95: **11.11 ms**. 모든 파일에서 같았고, 16.7 ms(1.5프레임) 넘는 간격은 0개였다.

  | 조건 | 파일(300프레임) | GPU p95 (ms) | GPU p50 (ms) |
  | --- | --- | --- | --- |
  | A 깊이 단계 끔 | 3개 | 7.51 · 7.58 · 7.60 | 5.4~5.9 |
  | B 깊이 단계 켬 | 3개(+짧은 파일 58·20프레임: 7.81 · 6.66) | 7.93 · 8.70 · 8.90 | 5.9~6.5 |
  | C 켬 + 컬링(이슈 #5) | 3개 | 7.86 · 7.95 · 8.71 | 6.1~6.4 |

  - **판단**: 깊이 단계를 켜도 GPU p95는 8.9 ms 이하로 11.1 ms 안이다. 보수적 가정(맥 4.5 ms × 3~4 = 14~18 ms, '초과 가능')은 실제보다 **비관적이었다**.
    - [추론] 기기 GPU 시간 대부분은 깊이 단계와 무관한 비용이다(끔에서도 p50 5.4~5.9 ms). 깊이 단계 몫(B − A)은 p50 약 0.5 ms, p95 0.3~1.4 ms로, 맥 실측(1.9 ms)보다도 작았다. 포비에이션과 quality 0.5 때문에 실제 픽셀 수가 맥 시험(1920² × 2)보다 적은 것이 이유로 보인다(확인 안 됨).
  - **기본값을 켬으로 바꾼 이유(기능)**: 깊이 단계를 끄면, 펭귄 뒤에 방 메시가 없는 곳(유리문·먼 곳·메시 구멍)에서 시스템 합성기가 깊이 0 픽셀을 사각 블록으로 버려 상반신·머리가 사라졌다. 켜면 몸통은 나오고 테두리만 계단 모양이 남는다(기기 결과 2-4절, 캡처 `r5_depth_*_glass*`·`r6_depth_off*`·`r6_depth_on`, 메모 `R5_memo.txt`·`R6_memo.txt`).
    - 남는 테두리 문제는 이슈 #50(색이 칠해진 픽셀에는 깊이를 남김)이 다룬다.
  - 컬링(C): 같은 회차에서 B 바로 다음에 잰 3쌍에서 p95가 0.07 · 0.19 · 0.75 ms 낮았다. B끼리도 1 ms쯤 흩어져 있어 이 차이를 효과로 단정하지 않는다. 컬링 기본값은 그대로 끔이다(5절 '해석적 컬링').
- CPU 쪽은 여유가 크다: 정렬 0.3 ms/6만 개(M3 Pro) → M2에서 2배로 봐도 5개(30만) 약 3 ms. 3 ms를 넘으면 오브젝트별로 프레임을 번갈아 정렬(2주 차).
- 기기에서 첫 실행 때 로그의 `sort/encode ms`와 Metal HUD GPU 시간을 HANDOFF 측정값 표에 기록한다.
### 프레임별 CSV (2026-12-01, 이슈 #4)
- **결정**: `LS4D_CSV=1`이면 drawable(= command buffer)마다 한 행을 앱 Documents의 `frames-<시작시각>-<번호>.csv`에 쓴다. 열 13개: frameID · drawableIndex · target(`builtIn`/`capture`) · commandBufferID(앱이 매기는 번호, Metal 라벨에도) · intervalMs(presentationTime 차, 첫 프레임 빈 칸) · sortMs · encodeMs(그 drawable의 pass 합) · gpuStartS · gpuEndS(`MTLCommandBuffer` 완료 콜백, 완료 안 되면 빈 칸) · splats(그린 수) · trackingState(`DeviceAnchor.trackingState`, 없으면 `noAnchor`) · t · thermalState. 첫 줄은 `# build=…,depthPass=…,quality=…,foveation=…,layout=…,views=…,segment=…,started=…,asset=…,splatsTotal=…,os=…,device=…`. 서식·판단은 `SplatCore/FrameTelemetry.swift`(테스트 13개), 파일은 `App/LifeSize4D/FrameRecorder.swift`.
- **파일 나누기**: 실행 중 바뀌는 헤더 조건은 깊이 단계와 적용된 render quality(포비에이션 켬일 때만, 0.01 단위)다. 바뀌면 그 프레임부터 기록을 멈추고, 같은 값이 45프레임(90 Hz에서 0.5초) 유지되면 새 파일을 연다. `LS4D_CSV_FRAMES=N`이면 파일마다 N프레임을 쓰고 멈춘다 → 한 번 실행으로 깊이 단계 끔/켬 × 300 × 3 = 파일 6개.
- **이유**: 평균 로그로는 p95·놓친 프레임을 볼 수 없다. 파일 하나 = 조건 하나여야 분석 스크립트(`tools/analyze_frames.py`, 이슈 #12)가 헤더만 보고 A/B를 나눌 수 있다. 슬라이더를 끄는 동안 바로 새 파일을 열면 작은 파일이 쏟아지고, 기록을 멈추지 않으면 헤더와 다른 조건의 행이 섞인다. GPU 시각은 완료 콜백에서만 알 수 있으므로 행을 그때 쓰고, 행이 frameID를 들고 간다.
- **스레드·비용**: 렌더 스레드는 조건 판단과 값 수집만 한다. 문자열 만들기·파일 열기·쓰기·닫기는 직렬 큐 하나(`qos: .utility`)에서. 파일을 바꾼 뒤 늦게 온 이전 파일의 행은 버린다(닫힌 핸들에 쓰지 않음). 행마다 `write` 한 번(90 Hz × drawable 1~2개 ≈ 초당 90~180회, 행 약 95 B) — 버퍼링하지 않는 것은 Xcode에서 앱을 멈춰도 마지막 행까지 남기려고. 기록이 꺼져 있으면 추가 비용은 `Optional` 검사와 command buffer 라벨 문자열(drawable당 1개)뿐.
- **함께 고친 것**: 1.5초 로그의 간격 평균이 `합 / (프레임 − 1)`이라 첫 구간 뒤에도 89로 나눴다(90 표본). 60 Hz에서 16.667 → 16.854 ms로 1.1% 크게 나왔고, 10절의 '27.2 간격 16.85 ms'가 이 값이었다. 이제 실제로 더한 간격 수로 나눈다(`FrameIntervalStats`). 27.2 시뮬레이터에서 로그 평균과 CSV 평균이 구간별로 같음(17.04 = 17.04, 16.667 = 16.667 ms).
- **검토한 대안**: (a) 한 파일에 조건 열(depthPass·quality)을 행마다 넣기 — 열이 이슈 정의와 달라지고 분석 스크립트가 파일 단위로 조건을 읽으므로 기각. (b) 행을 모아 몇 KB씩 쓰기 — 쓰기 횟수는 줄지만 강제 종료 때 끝부분을 잃는다. 백그라운드 큐에서 초당 200회 미만은 부담이 작다고 보고 기각(기기에서 CPU 값이 변하면 다시 봄). (c) 빌드 시각을 Run Script로 Info.plist에 넣기 — pbxproj와 스크립트 샌드박스를 건드려 위험 대비 이득이 작아 기각.
- **가정(확인 안 됨)**: ① `build`는 앱 실행 파일의 수정 시각이다. 시뮬레이터 설치에서는 빌드 시각과 같음(2026-11-30T14:12:11Z = 산출물 `stat`). 기기 설치에서도 유지되는지는 미확인. ② `ProcessInfo.thermalState`를 프레임마다 읽는 비용은 무시할 만하다(측정 안 함). ③ `drawable.target`이 `capture`인 drawable은 화면 녹화·AirPlay 중에만 생긴다(SDK `drawable.h` 주석 기준, 실행해 보지 않음). ④ 시뮬레이터의 GPU 시각은 의미가 없다(0.15 ms) — 기기 값으로만 판단.

### 손 관절 기록 (2026-12-01, 이슈 #13, 선택)
- **결정**: 창 Debug 안 'Hand joint log'에서 조명(bright/dim)·반지(noRing/ring)·소매(bare/sleeve) 태그를 고르고 Start → 손 앵커 업데이트마다 `Documents/hands-<시각>-<태그>.csv` 한 행: 시각(ARKit 업데이트 timestamp), 손, 손 추적 여부, fidelity(visionOS 26+), 손 앵커의 방 위치·자세(쿼터니언), 관절 27개의 **앵커 좌표** x·y·z와 추적 여부(119열, 첫 줄 `# started=…,lighting=…,ring=…,sleeve=…,jointFrame=handAnchor,…`). 서식은 `SplatCore/HandJointTelemetry.swift`(테스트 6개), 기록은 `App/LifeSize4D/HandRecorder.swift`.
- **이유**: 목적이 엄지 미세 제스처 평가라 손 안의 관절 배치가 핵심이다 — 앵커 좌표면 머리·손 이동과 분리되어 바로 쓸 수 있고, 앵커의 방 자세를 같이 두면 방 좌표도 다시 만들 수 있다(손실 없음). 손 추적은 **기록하는 동안만 켜는 별도 `ARKitSession`**: 앱을 켤 때 손 추적 권한을 묻지 않고, 기록하지 않을 때 비용이 없다. 관절 열 순서는 SDK 헤더(`hand_skeleton.h` 0–26)에서 정했고, 시작할 때마다 `HandSkeleton.JointName.allCases`와 이름·순서를 비교해 로그에 남긴다 — 27.2 시뮬레이터에서 일치 확인.
- **크기 추정**: 한 행 약 0.8 KB, 손 업데이트가 손마다 90 Hz라면(가정) 초당 약 180행 → 분당 약 9 MB. 조건별 1~2분이면 20 MB 안쪽.
- **검토한 대안**: (a) `WorldSensing`의 세션에 손 공급자 추가 — 앱 시작 때 권한을 묻고 공유 파일을 고쳐야 해서 보류(아래 가정 ①이 틀리면 이쪽으로). (b) 방 좌표만 기록 — 손 안 관절 배치를 보려면 매번 역변환이 필요해 기각. (c) 관절별 세로형(관절 하나 = 한 행) — 행이 27배라 한 시각의 손 모양을 보기 불편해 가로형으로.
- **가정(확인 안 됨)**: ① `WorldSensing`의 세션과 별도 `ARKitSession`을 동시에 돌려도 된다 — 기기에서 `hand log: recording …` 뒤 행 수가 늘면 맞음, `ARKitSession.run failed`면 (a)로. ② 손 앵커는 몰입 공간이 열려 있을 때만 온다(닫히면 행 수가 멈춤). ③ 업데이트 빈도 90 Hz.

## 10. 시뮬레이터/기기 분기
| 기능 | 기기 | 시뮬레이터 | 분기 방법 |
| --- | --- | --- | --- |
| WorldTracking(머리 포즈) | 됨 | 됨(2023 포럼 기준, 가정) | `WorldTrackingProvider.isSupported` |
| 바닥 | PlaneDetection(floor) | 가짜 바닥 y = 0 | `PlaneDetectionProvider.isSupported` |
| 방 메시 가림 | SceneReconstruction | 없음(가림 없이 그림) | `SceneReconstructionProvider.isSupported` |
| 손 가림 | `upperLimbVisibility(.automatic)` + splat 깊이 | 없음 | 장면 수식어는 항상 적용 |
| 손 추적(경로 그리기, G6) | HandTracking | 없음 | `HandTrackingProvider.isSupported` |
| 스테레오 | layered + 정점 증폭 | **뷰 1개, dedicated**(2.5 런타임 실측) | `drawable.views.count`, `configuration.layout` |
- 컴파일 분기(`#if targetEnvironment(simulator)`)는 쓰지 않고 실행 중 `isSupported`만 쓴다. `isSupported`는 SDK C 헤더에 `ar_*_provider_is_supported`로 있음(`ARKit.framework/Headers/plane_detection.h` 506행, `scene_reconstruction.h` 704행, `hand_tracking.h` 307행, `world_tracking.h` 397행).
- 배포 대상 visionOS 27.0. **이 맥에는 visionOS 시뮬레이터 런타임이 2.5만 있다**(27.x 없음) → 27.0 대상 앱은 빌드만 되고 실행은 런타임 설치 뒤.
- **2.5 런타임 시험 실행(결정)**: SDK 27.2는 배포 대상 2.5를 허용한다(`SDKSettings.json`의 `ValidDeploymentTargets`). 프로젝트 설정은 27.0으로 두고, 명령줄에서만 `XROS_DEPLOYMENT_TARGET=2.5`로 낮춘 빌드를 2.5 시뮬레이터에서 돌려 프레임 루프·셰이더·접지·가림 경로를 실제로 실행해 본다. 이를 위해 visionOS 26+ API(`queryDrawables`, `renderQuality`, `surfaceClassification`)는 `#available(visionOS 26.0, *)`로 감싸고 이전 API로 대체한다. 27.x에서만 타는 분기(`queryDrawables` 등)는 **아직 실행해 보지 못했다**.
- **2.5 시뮬레이터 실측(2026-11-17, 로그 `out/g2s/console_sim25_final.log`)**: `isSupported` — world = true, plane = false, mesh = false, hand = false(포럼 내용과 일치). layout = dedicated(rawValue 0), 뷰 1개, 포비에이션 꺼짐, 60 Hz(간격 16.67 ms). 장치 앵커는 `isTracked = true`이지만 **위치가 (0, 0, 0)** — 월드 원점이 바닥이 아니라 머리다 → 가짜 바닥은 '머리 아래 1.6 m'(`fakeBelowHead`) 경로를 탄다. 기기에서는 원점이 바닥일 것(11절 가정 4)이라 `fakeOrigin` 또는 평면 검출 경로가 된다.
- **27.2 시뮬레이터 실측(2026-11-18, Opus 5.5, 로그 `out/g2s27/console_sim27.log`)**: 27.0 대상 빌드가 실행됨. `isSupported`는 2.5와 같음(world만 true). layout = **layered**(rawValue 2, 2.5는 dedicated), 뷰 1개, 포비에이션 꺼짐(`supportsFoveation` false), 60 Hz(간격 16.67 ms — 처음 기록한 16.85 ms는 로그 평균의 분모 오류였다, 9절 '프레임별 CSV'), 머리 위치 (0,0,0) → `fakeBelowHead`. 정렬 0.3~1.7 ms(2.5와 같은 경향, 11절 가정 9). `queryDrawables()` 분기와 layered(1층) 렌더 타깃 경로가 이걸로 처음 실행됐다. 처음 실행에서 render quality 설정 때문에 중단 → 9절 스위치 2의 조건 추가.
- 시뮬레이터에서 가림 경로 확인: 환경 변수 `LS4D_TEST_BOX=1`로 가구 대역 상자를 넣으면 상자 뒤의 펭귄 아래쪽·격자가 잘리고 방이 그대로 보인다(`out/g2s/sim25_box_zoom.png`). 깊이 단계(`LS4D_DEPTH_PASS=1`)도 같이 켠 상태.

## 11. 확인 안 된 것 모음(가정)
1. `CompositorLayer` 혼합 몰입의 합성은 알파 사전곱, 색은 선형 `rgba16Float`.
2. 손 가림(`.automatic`)·재투영이 우리가 쓴 깊이를 쓴다.
3. 알파 0 영역의 방 메시 깊이가 부작용이 없다.
4. ARKit 월드 원점 y = 0 ≈ 바닥.
5. 시뮬레이터에서 WorldTracking이 되고 PlaneDetection·SceneReconstruction·HandTracking은 안 된다(실행 중 `isSupported` 로그로 확인).
6. RealityKit `GaussianSplatResource`는 매 프레임 버퍼 갱신을 전제로 하지 않는다(공개 인터페이스에 시간 입력이 없다는 것만 확인).
7. 한 번의 정렬을 두 눈이 공유해도 눈에 띄는 오류가 없다.
8. 27.x 런타임·기기에서 `queryDrawables`가 드로어블 1개(layered, 뷰 2개)를 준다. 여러 개를 주면 드로어블마다 다시 정렬한다(코드는 대응, 실행 안 해 봄).
9. 시뮬레이터에서 정렬 시간이 실행 초반 0.31 ms(하네스와 같음 → 패키지의 `-O`는 적용된 것으로 판단)에서 1.1~1.9 ms로 올라간다. 시뮬레이터와 CPU를 나눠 쓰기 때문으로 본다(가정). 기기에서 `cpu sort` 값을 보고 1 ms를 넘으면 원인을 다시 본다.
10. 공간 이벤트의 `selectionRay`가 ARKit 월드 좌표이고 간접 핀치의 첫 이벤트에 있다(이슈 #11, 6절 '바닥 표시점'). 기기에서 `ray origin to head`로 확인.
11. 손 관절 기록용 별도 `ARKitSession`을 `WorldSensing`의 세션과 동시에 돌릴 수 있다(이슈 #13, 9절 '손 관절 기록').
12. 원안 잔상의 풀스크린 곱하기 패스가 기기의 포비에이션(rate map)·layered 양안에서도 화면 전체를 덮는다(맥 하네스 `--stereo`에서만 확인, 6절 '원안 잔상').

## 12. 검증 수단 요약
| 무엇을 | 어떻게 | 결과 |
| --- | --- | --- |
| 4D 평가·투영·블렌드 | `zsh tools/g1_check.sh`(기준 렌더러 vs Metal) | 62~69 dB |
| 읽기·정렬 순서·접지·축·재생·유니폼 배치·색감 조절·반투명 레이어(1-splat GPU 렌더)·배치 계산 | `cd Renderer && swift test` | 32개 통과 |
| 색감 조절: 기본값 = 바꾸기 전, 알파·깊이 불변 | 하네스 `--exposure/--temperature/--saturation` + `tools/compare.py` | 기본값 PSNR inf, 조절값 알파·깊이 바이트 동일, `docs/evidence/color-adjust/` |
| 원안 잔상: 끄면 바꾸기 전과 같음, 레이어 = 0.3 × 잔상, 깊이 안 씀 | 하네스 `--ghost-x/--ghost-z/--ghost-opacity` + `cmp`, 1-splat GPU 테스트 4개 | 5조건 바이트 동일, 잔상 알파 중앙값 0.300, `docs/evidence/issue-9/` |
| 깊이 단계 해석적 컬링: 색 동일, 깊이 같음, 비용 | 하네스 `--depth-cull` + 원시 깊이 `_depth.f32` 비교, `--bench`, 1-splat GPU 테스트(`DepthCullTests`) | 색 바이트 동일, 깊이 13~42 px만 다름(반올림), GPU 4.70 → 3.30 ms, `docs/evidence/issue-5/` |
| 방 조명 자동 색: cube 평균·추정기·합산 | `cd Renderer && swift test`(`AmbientLightTests` 16개), 하네스 5조건 `cmp`, 27.2 시뮬레이터 | 통과, 바이트 동일, 시뮬레이터는 지원 안 됨 → 수동만. 기기에서만 실제 추정값 |
| 스테레오(2층 타깃 + 정점 증폭) | `SplatHarness --stereo` | 시차 25.8 px(기대 23~25 px, 방향 맞음), `out/g3/world_stereo_LR.png` |
| 가림막·그림자·격자 | `SplatHarness --world --extras`, 시뮬레이터 `LS4D_TEST_BOX=1` | `out/g3/world_extras_t025_over_white.png`, `out/g2s/sim25_box_zoom.png` |
| 앱 프레임 루프 | 2.5 시뮬레이터 시험 실행 | `out/g2s/sim25_final.png`, 콘솔 로그 |
| 26+ 분기(`queryDrawables`, layered 1층) | 27.2 시뮬레이터 실행 | `out/g2s27/shot1.png`, `console_sim27.log` |
| 프레임별 CSV: 서식·간격 평균 분모·파일 나누기 | `cd Renderer && swift test`(`FrameTelemetryTests`) | 13개 통과 |
| 프레임별 CSV: 앱에서 생성, 분석 스크립트로 읽기 | 27.2 시뮬레이터 `LS4D_CSV=1 LS4D_CSV_FRAMES=300` + PR #19 `tools/analyze_frames.py` | 300행 × 13열, GPU 300/300, p50/p95 16.67 ms, `docs/evidence/issue-4/` |
| 바닥 표시점 좌표계·지정·편차·저장 형식 | `cd Packages/SpaceModel && swift test` | 27개 통과(같은 표시점의 강체 이동 → 같은 물리 자리) |
| 표시점 저장 → 재실행 → 옮긴 표시점으로 복원 | 27.2 시뮬레이터 `LS4D_MARKS`·`LS4D_MARKS_ACTION` | 기대값과 0.38 mm 이내, `docs/evidence/issue-11/` |
| 손 관절 CSV 서식·관절 순서 | `cd Renderer && swift test`(`HandJointTelemetryTests`) + 27.2 시뮬레이터 `LS4D_HAND_LOG=1`(`JointName.allCases` 비교) | 6개 통과, 27개 이름·순서 일치, `docs/evidence/issue-13/` |
| 기기에서만 | HANDOFF '기기 확인 순서' | 대기 |
