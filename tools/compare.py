#!/usr/bin/env python3
"""Compare a reference render (.npy from ref_render.py) with a Metal harness render (.f32).

Both are float32 HxWx4 premultiplied RGBA in the blend space. Prints PSNR (peak 1.0) and writes
a side-by-side PNG: reference | metal | |difference| x 8.

Usage: python3 tools/compare.py <ref.npy> <metal.f32> <out.png> [--linear]
"""
import sys

import numpy as np
from PIL import Image


def srgb(c):
    c = np.clip(c, 0, None)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def psnr(a, b):
    mse = float(np.mean((a - b) ** 2))
    return float("inf") if mse == 0 else 10 * np.log10(1.0 / mse)


def main():
    ref_path, metal_path, out_path = sys.argv[1:4]
    linear = "--linear" in sys.argv
    ref = np.load(ref_path).astype(np.float64)
    h, w, _ = ref.shape
    metal = np.fromfile(metal_path, dtype=np.float32).reshape(h, w, 4).astype(np.float64)
    diff = np.abs(ref - metal)
    enc = srgb if linear else (lambda x: x)
    ref8 = np.round(np.clip(enc(ref[..., :3]), 0, 1) * 255)
    metal8 = np.round(np.clip(enc(metal[..., :3]), 0, 1) * 255)
    covered = (ref[..., 3] > 0.01) | (metal[..., 3] > 0.01)
    print(f"{out_path}: PSNR rgba(float) {psnr(ref, metal):.2f} dB | rgb 8-bit {psnr(ref8 / 255, metal8 / 255):.2f} dB | "
          f"alpha {psnr(ref[..., 3], metal[..., 3]):.2f} dB | max abs diff {diff.max():.4f} | "
          f"mean abs diff on covered px {diff[covered].mean():.5f} | covered px ref {int((ref[..., 3] > 0.01).sum())} "
          f"metal {int((metal[..., 3] > 0.01).sum())}")
    panel = np.concatenate([ref8, metal8, np.clip(enc(diff[..., :3]) * 8, 0, 1) * 255], axis=1).astype(np.uint8)
    Image.fromarray(panel).save(out_path)


if __name__ == "__main__":
    main()
