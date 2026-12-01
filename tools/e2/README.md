# E-2 움직이는 천 조형물

Blender 장면의 시간별·시점별 이미지를 팀 4DGS 학습기에 넣고, 학습 결과를 팀 변환기로 `.splatv`로 내보낸다. 실제 자산은 사용자가 진행을 결정한 뒤 처리한다.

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

### 2.1 RTX 5080용 드라이버·CUDA·PyTorch

RTX 5080은 Blackwell, compute capability 12.0(`sm_120`)이다. 환경은 WSL2 Ubuntu 22.04 x86_64, Python 3.10, PyTorch 2.7.1 `cu128`와 CUDA Toolkit 12.8로 시작한다. Torch 2.7은 공식 Blackwell 지원을 도입했다. 아래 명령은 학습기가 고정한 Torch 1.13.1 계열 세 줄을 빼고 같은 `cu128` 빌드의 Torch 세 패키지를 설치한다. [NVIDIA GPU 사양](https://developer.nvidia.com/cuda/gpus) · [PyTorch 2.7 릴리스](https://pytorch.org/blog/pytorch-2-7/) · [PyTorch 버전별 휠](https://pytorch.org/get-started/previous-versions/#v271)

**확인 안 됨.** RTX 5080 집 PC에서 팀 소스의 CUDA 확장 컴파일·커널 실행·학습·변환은 직접 확인하지 않았다. 위 조합은 공개 지원 범위를 기준으로 정한 시작점이다.

Windows에 RTX 5080을 지원하는 NVIDIA Windows 드라이버를 설치한다. PowerShell에서 `wsl --update`를 실행하고 `wsl -l -v`에서 대상 Ubuntu의 VERSION이 2인지 확인한다. WSL은 Windows 드라이버를 사용하므로 Ubuntu에는 컴파일러가 포함된 `cuda-toolkit-12-8`만 설치한다. NVIDIA의 `cuda`, `cuda-12-8`, `cuda-drivers` 메타 패키지는 Linux 드라이버를 끌어올 수 있다. [NVIDIA CUDA on WSL](https://docs.nvidia.com/cuda/archive/12.8.1/wsl-user-guide/index.html) · [CUDA 12.8 Linux 지원 표](https://docs.nvidia.com/cuda/archive/12.8.2/cuda-installation-guide-linux/index.html#system-requirements)

```bash
nvidia-smi
setup="$HOME/e2-setup"
mkdir -p "$setup"
sudo apt-get update
sudo apt-get install -y curl git build-essential python3-dev python3-venv libgl1 libglib2.0-0
curl -fL -o "$setup/cuda-keyring.deb" \
    https://developer.download.nvidia.com/compute/cuda/repos/wsl-ubuntu/x86_64/cuda-keyring_1.1-1_all.deb
sudo dpkg -i "$setup/cuda-keyring.deb"
sudo apt-get update
sudo apt-get install -y cuda-toolkit-12-8
export CUDA_HOME=/usr/local/cuda-12.8
export PATH="$CUDA_HOME/bin:$PATH"
nvcc --version

python3 -m venv "$setup/venv"
source "$setup/venv/bin/activate"
python -m pip install --upgrade pip setuptools wheel ninja
python -m pip install torch==2.7.1 torchvision==0.22.1 torchaudio==2.7.1 \
    --index-url https://download.pytorch.org/whl/cu128
python - <<'PY'
import torch

assert torch.version.cuda == "12.8", torch.version.cuda
assert torch.cuda.is_available()
assert torch.cuda.get_device_capability() == (12, 0), torch.cuda.get_device_capability()
assert "sm_120" in torch.cuda.get_arch_list(), torch.cuda.get_arch_list()
print(torch.__version__, torch.cuda.get_device_name(), torch.ones(1, device="cuda"))
PY
```

`nvidia-smi`의 CUDA Version은 드라이버 지원 범위를 표시한다. 실제 빌드 도구는 `nvcc --version`, 휠은 `torch.version.cuda`로 각각 확인한다. `nvidia-smi` 명령만 PATH에 없다면 `/usr/lib/wsl/lib/nvidia-smi`로 확인한다. [NVIDIA WSL 문제 해결](https://docs.nvidia.com/cuda/archive/12.8.1/wsl-user-guide/index.html#troubleshooting)

### 2.2 팀 소스 복사·CUDA 확장 빌드

`team`을 WSL에 옮겨 둔 팀 저장소 경로에 맞춘다. 팀 `external/4dgs`에 커밋되지 않은 학습기 변경이 있어 현재 커밋과 추적 파일의 차이를 함께 `$HOME/e2-setup/4dgs`에 옮긴다. 아래는 그 작업 폴더를 처음 만드는 명령이다. 두 CUDA 서브모듈을 원본이 지정한 커밋에서 재귀적으로 초기화하면 rasterizer에 딸린 GLM도 받는다. [4DGaussians 기준 소스](https://github.com/hustvl/4DGaussians/tree/843d5ac636c37e4b611242287754f3d4ed150144) · [Rasterizer의 GLM 서브모듈](https://github.com/ingra14m/depth-diff-gaussian-rasterization/blob/e49506654e8e11ed8a62d22bcb693e943fdecacf/.gitmodules)

```bash
team="$HOME/pro-cv-finalproject-cv-09"
team_trainer="$team/external/4dgs"
trainer="$setup/4dgs"
git clone --no-hardlinks --no-checkout "$team_trainer" "$trainer"
git -C "$trainer" switch --detach "$(git -C "$team_trainer" rev-parse HEAD)"
git -C "$team_trainer" diff --binary --no-ext-diff --ignore-submodules=all HEAD > "$setup/team.patch"
if [ -s "$setup/team.patch" ]; then
    git -C "$trainer" apply "$setup/team.patch"
fi
git -C "$trainer" submodule update --init --recursive -- \
    submodules/simple-knn submodules/depth-diff-gaussian-rasterization
git -C "$trainer" submodule status --recursive

sed -E '/^(torch|torchvision|torchaudio|argparse)([=<>!~[:space:]]|$)/d' \
    "$trainer/requirements.txt" > "$setup/requirements-blackwell.txt"
python -m pip install -r "$setup/requirements-blackwell.txt" numpy==1.26.4 mmengine scipy scikit-learn

export TORCH_CUDA_ARCH_LIST="12.0"
export MAX_JOBS=2
(
    set -o pipefail
    python -m pip install --no-build-isolation --no-cache-dir -v \
        "$trainer/submodules/simple-knn" "$trainer/submodules/depth-diff-gaussian-rasterization" \
        2>&1 | tee "$setup/extensions-build.log"
)
python -m pip check
python - <<'PY'
import torch
from diff_gaussian_rasterization import _C as rasterizer
from mmcv import Config
from mmengine.config import Config as EngineConfig
from simple_knn._C import distCUDA2

assert hasattr(rasterizer, "rasterize_gaussians")
points = torch.rand(32, 3, device="cuda", dtype=torch.float32)
distances = distCUDA2(points)
torch.cuda.synchronize()
assert distances.shape == (32,) and torch.isfinite(distances).all().item()
print("simple-knn kernel OK; rasterizer and config imports OK")
PY
```

팀 학습기는 `mmcv.Config`, 변환기는 `mmengine.config.Config`를 사용한다. 마지막 확인은 simple-knn 커널을 실행하고 rasterizer의 로딩을 검사한다. 깊이 rasterizer의 실제 forward·backward는 첫 소형 학습에서 확인한다. 새 터미널에서는 `source "$HOME/e2-setup/venv/bin/activate"`를 다시 실행한다.

| 증상 | 확인과 조치 |
| --- | --- |
| `setup.py` 또는 `glm/glm.hpp` 누락 | `git submodule status --recursive`에서 초기화되지 않은 `-` 표시를 확인하고, 위 두 경로를 `--init --recursive`로 다시 받는다. 원격이 응답하지 않으면 로그에 나온 주소와 고정 커밋을 확인한다. 학습기가 깊이 출력을 쓰므로 다른 rasterizer로 바꾸면 반환 형식이 달라질 수 있다. |
| `No module named 'torch'` (빌드 중) | `which python`과 `python -m pip show torch`로 venv를 확인한다. 빌드 스크립트가 Torch를 가져오므로 그 venv에서 `--no-build-isolation`으로 다시 빌드한다. |
| `CUDA_HOME` 누락, CUDA 버전 불일치, `Unsupported gpu architecture 'compute_120'` | `command -v nvcc`, `nvcc --version`, `torch.version.cuda`를 확인한다. `CUDA_HOME`과 PATH가 12.8 Toolkit을, Torch가 `cu128` 휠을 가리키게 한다. verbose 로그에서 `compute_120`과 `sm_120` 컴파일 인수를 확인한다. |
| `simple_knn.cu`에서 `FLT_MAX is undefined` | 다른 `sm_120`·CUDA 12.8 빌드에서 보고된 오류다. 같은 첫 오류가 나오면 작업 복제본의 해당 `.cu` 파일에 `#include <cfloat>`를 추가하고 다시 빌드한다. 팀의 고정 커밋에서 이 오류가 나는지는 **확인 안 됨**. [빌드 로그와 수정 보고](https://github.com/graphdeco-inria/gaussian-splatting/issues/1296) |
| `no kernel image` 또는 import 중 `undefined symbol` | 다른 GPU용 또는 다른 Torch에서 빌드한 확장이 섞였는지 확인한다. 위 venv와 현재 CUDA 환경에서 두 확장을 함께 다시 컴파일한다. 오래된 빌드 산출물이 남았다면 새 작업 복제본에서 빌드한다. |
| `unsupported GNU version` 또는 컴파일러가 `Killed` | `gcc --version`과 로그의 호스트 컴파일러를 확인한다. CUDA 12.8 지원 범위의 컴파일러(예시 환경에서는 Ubuntu 22.04 기본 GCC)를 쓰고, 메모리 부족이면 `MAX_JOBS=1`로 재시도한다. `ninja: build stopped` 위에 있는 첫 컴파일 오류를 확인한다. |

[PyTorch CUDA 확장 빌드 문서](https://docs.pytorch.org/docs/2.7/cpp_extension.html) · [고정 rasterizer 빌드 정의](https://github.com/ingra14m/depth-diff-gaussian-rasterization/blob/e49506654e8e11ed8a62d22bcb693e943fdecacf/setup.py)

### 2.3 학습과 변환

```bash
life="$(wslpath "$(cmd.exe /c 'echo %USERPROFILE%' | tr -d '\r')")/Documents/LifeSize4D"
team="$HOME/pro-cv-finalproject-cv-09"
trainer="$HOME/e2-setup/4dgs"
dataset="/mnt/c/e2/dnerf"
run_dir="$(realpath -m "$HOME/e2-runs/cloth")"
config="$life/tools/e2/configs/cloth.py"

source "$HOME/e2-setup/venv/bin/activate"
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
