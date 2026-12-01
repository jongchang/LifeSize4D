# Frame CSV examples

이 파일은 이슈 #4에 정의된 필드로 만든 합성 입력이다. 각 파일의 첫 프레임은 이전 프레임이 없어 간격이 비어 있다. 두 번째 프레임의 drawable 두 개는 command buffer를 공유한다. 세 번째 프레임의 GPU 타임스탬프는 비어 있다. B의 16.665 ms는 기본 임계값에 포함된다.

Mac의 저장소 루트에서 실행한다. 결과는 `out/frame-analysis/`에 저장된다.

```sh
python3 -m venv out/frame-tools-env
out/frame-tools-env/bin/python -m pip install matplotlib
out/frame-tools-env/bin/python tools/analyze_frames.py tools/fixtures/frames-synthetic-*.csv
```

A는 깊이 패스 끔, B는 깊이 패스 켬, C는 깊이 패스와 컬링을 모두 켠 조건 예시다. 실제 실행의 비교에는 같은 목표 프레임 간격으로 녹화한 파일을 함께 준다. 60 Hz 시뮬레이터 결과를 분석할 때는 `--nominal-ms 16.67`을 준다.

## Floor registration CSV example

`registration-synthetic.csv`는 이슈 #11(`Packages/SpaceModel/Sources/SpaceModel/Registration.swift`, `RegistrationCSV.columns` 19열)에 맞춰 만든 합성 입력이다(실제 기기 측정값이 아니다). `pinch` 5회(세션 1), `headRay` 5회(세션 2), 앱 재실행 후 `headRay` 복원 5회(세션 3, `savedBaselineDiffCm` 포함)를 담고 있다.

```sh
out/frame-tools-env/bin/python tools/analyze_registration.py \
  tools/fixtures/registration-synthetic.csv \
  --tape-cm 1.5 2.0 1.0 2.5 1.5
```

결과는 `out/registration-analysis/summary.md`와 `registration_summary.png`에 저장된다. 단위 테스트는 `python3 -m unittest tools/test_analyze_registration.py`로 실행한다.
