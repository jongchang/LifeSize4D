#!/bin/zsh
# Re-runs gate G1: CPU reference renderer vs the Metal harness for penguin_walk at t = 0, 0.25, 0.5.
# Run in a Mac terminal from the visionos-app folder:  zsh tools/g1_check.sh
# Output: out/g1/cmp_t000.png, cmp_t025.png, cmp_t050.png (reference | Metal | difference x 8) and PSNR lines.
set -e
cd "$(dirname "$0")/.."
ASSET=${1:-../final/pro-cv-finalproject-cv-09/viewer/asset/penguin_walk.splatv}
mkdir -p out/g1
(cd Renderer && swift build -c release 2>&1 | tail -1)
for t in 0 0.25 0.5; do
  n=$(python3 -c "print('%03d' % round($t * 100))")
  python3 tools/ref_render.py --asset "$ASSET" --t $t --sort dist --out out/g1/ref_t$n > /dev/null &
done
wait
for t in 0 0.25 0.5; do
  n=$(python3 -c "print('%03d' % round($t * 100))")
  Renderer/.build/release/SplatHarness --asset "$ASSET" --t $t --out out/g1/metal_t$n > /dev/null
  python3 tools/compare.py out/g1/ref_t$n.npy out/g1/metal_t$n.f32 out/g1/cmp_t$n.png
done
