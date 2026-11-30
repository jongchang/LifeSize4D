# E-2 움직이는 천 조형물

Blender 장면의 시간별·시점별 이미지를 팀 4DGS 학습기에 넣고, 학습 결과를 팀 변환기로 `.splatv`로 내보낸다. 아래 실제 자산 단계는 12월 1일 사용자가 진행을 결정한 뒤 실행한다.

## 1. Windows PowerShell · Blender 다시점 렌더

천과 받침대를 `Subject` 컬렉션에 둔다. Blender +Z가 위이고, 정면은 예시에서 −Y로 잡는다. 조명은 컬렉션 밖에 두고, 조형물 외의 배경 메시나 무한 바닥은 렌더에서 숨긴다. Alembic 경로가 해석되는지와 지정 구간의 양 끝을 Blender에서 확인한다. Blender 자체 물리를 쓸 경우 캐시를 먼저 굽는다.

```powershell
$repo = "$env:USERPROFILE\Documents\LifeSize4D"
$blender = (Get-Command blender.exe -ErrorAction Stop).Source
& $blender -b "C:\e2\cloth.blend" --python-exit-code 1 --python "$repo\tools\e2\render_dnerf.py" -- --collection Subject --start 1 --end 72 --out "C:\e2\dnerf" --engine eevee --samples 32 --size 800
```

`blender.exe`가 PATH에 없으면 `$blender`에 실행 파일의 전체 경로를 넣는다. `--engine cycles`도 선택할 수 있다. Cycles 장치는 Blender 씬과 사용자 환경 설정을 따른다.

기본 카메라는 −10°·20°·50° 링마다 13대와 상단 1대다. 시점을 32/4/4대로 나눠 각 시점에서 같은 프레임 구간을 렌더한다. `transforms_{train,val,test}.json`의 `file_path`는 확장자를 생략하고, 시간은 첫 프레임 0에서 마지막 프레임 1까지다. `meta.json`에는 프레임 구간 전체의 경계를 감싸는 구의 중심과 정규화 배율을 기록한다. PNG에서 원래 조명과 물리를 유지하기 위해 장면은 그대로 렌더하고 저장하는 카메라 위치의 좌표만 정규화한다. 출력 폴더는 새 폴더여야 한다. [Blender 명령줄 문서](https://docs.blender.org/manual/en/4.5/advanced/command_line/index.html)

## 2. WSL2 Ubuntu · 팀 4DGS 학습 및 변환

아래는 팀 저장소의 학습 환경과 두 CUDA 확장이 설치되어 있는 경우의 명령이다. RTX 5080은 `sm_120`을 지원하는 PyTorch와 CUDA 확장 빌드가 필요하다. 팀 환경에서 아래 사전 확인을 먼저 한다. [NVIDIA GPU 사양](https://developer.nvidia.com/cuda/gpus) · [PyTorch Blackwell 지원](https://pytorch.org/blog/pytorch-2-7/)

```bash
life="$(wslpath "$(cmd.exe /c 'echo %USERPROFILE%' | tr -d '\r')")/Documents/LifeSize4D"
team="$HOME/pro-cv-finalproject-cv-09"
trainer="$team/external/4dgs"
dataset="/mnt/c/e2/dnerf"
run_dir="$(realpath -m "$HOME/e2-runs/cloth")"
config="$life/tools/e2/configs/cloth.py"

nvidia-smi
PYTHONPATH="$trainer" python -c 'import torch, diff_gaussian_rasterization, simple_knn._C; from mmcv import Config; from mmengine.config import Config as EngineConfig; print(torch.version.cuda, torch.cuda.get_device_name(), torch.cuda.get_arch_list()); print(torch.ones(1, device="cuda"))'
mkdir -p "$run_dir"
cd "$run_dir"
python "$trainer/train.py" -s "$dataset" -m "$run_dir/model" \
    --configs "$config" --save_iterations 20000 --port 6017
PYTHONPATH="$trainer${PYTHONPATH:+:$PYTHONPATH}" python "$team/viewer/convert_hexplane_to_splatv.py" \
    -s "$dataset" -m "$run_dir/model" --configs "$config" --iteration 20000 \
    --num_samples 21 --output "$run_dir/cloth_e2.splatv"
```

`team`은 WSL에 둔 팀 저장소 경로에 맞춘다. 학습 결과는 팀 저장소 밖의 `model/point_cloud/iteration_20000/`에 저장된다. 팀 로더는 PNG를 800×800 RGB 텐서로 메모리에 올리고 train·test 매니페스트를 사용한다. 기본 설정의 train+test 2,592장은 float32 RGB 텐서만 약 18.5 GiB를 차지한다. WSL 메모리가 부족하면 해상도만 낮추기보다 카메라나 프레임 수를 먼저 줄인다. 변환에서 21개 시점을 샘플링하면 변환기가 기준으로 쓰는 t=0.5가 정확히 들어간다. 복잡한 주름이 모델과 변환 후에도 이어지는지는 다음 단계에서 확인한다.

## 3. Mac 터미널 · 앱용 sidecar와 하네스 비교

WSL의 `cloth_e2.splatv`와 렌더 출력의 `meta.json`을 Mac 저장소의 `out/e2/`로 복사한다. 아래 두 번째 인자 `1.20`은 조형물 실제 높이(m)의 예시다. 실제 높이와 정면 축을 확인한 뒤 실행한다.

```bash
root="$PWD"
python3 - "$root/out/e2/meta.json" 1.20 -y <<'PY'
import json
import sys
from pathlib import Path

dataset_meta = Path(sys.argv[1])
duration = json.loads(dataset_meta.read_text())["duration_s"]
sidecar = {
    "upAxis": "+z",
    "forward": sys.argv[3],
    "realHeightM": float(sys.argv[2]),
    "loop": "pingpong",
    "durationS": duration,
    "public": False,
}
dataset_meta.with_name("cloth_e2.meta.json").write_text(json.dumps(sidecar, indent=2) + "\n")
PY

cd "$root/Renderer"
asset="$root/out/e2/cloth_e2.splatv"
for t in 0 0.5 1; do
    swift run -c release SplatHarness --asset "$asset" --world --world-dist 2 \
        --color linear --solid --t "$t" --out "$root/out/e2/check/front_$t"
    swift run -c release SplatHarness --asset "$asset" --yaw -90 --dist 3.3 --focal 800 \
        --color linear --solid --t "$t" --out "$root/out/e2/check/side_$t"
    sips -r 270 "$root/out/e2/check/side_$t.png" >/dev/null
done
```

정면은 sidecar가 적용된 실물 크기 뷰다. 측면은 +Z가 화면 위에 오도록 파일 공간의 +X 방향 렌더를 회전한다. `out/e2/check/`에서 들뜸, 축, 시작·중간·끝의 실루엣을 본다. 기준 소스 렌더와 대조해 확인한 뒤에만 `cloth_e2.splatv`와 `cloth_e2.meta.json`을 앱의 `App/LifeSize4D/Assets/`에 전달한다.

## 4. 작은 시험 · Mac 터미널

LifeSize4D 저장소 루트에서 Blender 4.5 LTS 실행 파일 경로를 지정한다. 결과는 `out/e2/smoke/`에 남는다.

```bash
blender=/Applications/Blender.app/Contents/MacOS/Blender
"$blender" -b --factory-startup --python-exit-code 1 \
    -P tools/e2/make_smoke_scene.py -- "$PWD/out/e2/cloth-smoke.blend"
"$blender" -b "$PWD/out/e2/cloth-smoke.blend" --python-exit-code 1 \
    -P tools/e2/render_dnerf.py -- --collection Subject --start 1 --end 10 \
    --ring-counts 2 2 1 --engine eevee --samples 4 --size 96 --out "$PWD/out/e2/smoke"
```

예상 출력은 6대 × 10프레임 = RGBA PNG 60장이다. 시점별로 train 40장, val 10장, test 10장이다.
