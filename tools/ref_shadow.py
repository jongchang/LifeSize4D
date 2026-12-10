#!/usr/bin/env python3
"""CPU reference for the splat floor shadow (issue #88 T5, SplatShaders.metal 'Splat floor shadow').

Reads what `SplatHarness --world --extras --splat-shadow --out X` wrote (X_shadow.f32 and X_shadow.json), builds the
same two maps from the .splatv on the CPU and compares them:
  transmittance T = product over splats of (1 - B), B = alpha * exp(-d^T Sigma_xz^-1 d / 2), cut where that is < -4
  height sums     = (sum of B * height above the floor, sum of B)
Texel (col i, row j) is at world x = cx + ((i + 0.5) / size * 2 - 1) * halfExtent, z = cz + (same for j); row 0 = -z.

With --decal-png it also draws the floor decal seen from above (gray floor, shadow strength --strength), sampling the
GPU maps the way splatShadowDecalFragment does (mip level by height), to look at the shape and darkness.

Usage:
  python3 tools/ref_shadow.py out/t5/shadow [--decal-png out/t5/decal.png] [--strength <0..1>]
"""
import argparse
import json
import math
import sys

import numpy as np
from PIL import Image

import ref_render

MIN_TEMPORAL_OPACITY = 0.02     # kMinTemporalOpacity
CUTOFF_EXPONENT = -4.0          # splatShadowFragment discards below this
HEIGHT_AREA_M = 0.2             # kShadowHeightAreaM
FLOOR_GRAY = 0.45               # linear gray of the floor in --decal-png


def world_splats(d, t, solid, model):
    """World centers, x-z footprint covariances (2x2) and alphas of the splats the GPU evaluates at time t."""
    pos, rot, topacity = ref_render.eval_time(d, t)
    base_alpha = d["rgba"][:, 3]
    valid = (d["trbf_scale"] > 0) & (base_alpha > 0)
    if solid:
        topacity = np.ones_like(topacity)
    alive = valid & (topacity >= MIN_TEMPORAL_OPACITY) if not solid else valid
    w_, x_, y_, z_ = rot[:, 0], rot[:, 1], rot[:, 2], rot[:, 3]
    n = pos.shape[0]
    Rs = np.empty((n, 3, 3))
    Rs[:, 0, 0] = 1 - 2 * (y_ * y_ + z_ * z_)
    Rs[:, 0, 1] = 2 * (x_ * y_ - w_ * z_)
    Rs[:, 0, 2] = 2 * (x_ * z_ + w_ * y_)
    Rs[:, 1, 0] = 2 * (x_ * y_ + w_ * z_)
    Rs[:, 1, 1] = 1 - 2 * (x_ * x_ + z_ * z_)
    Rs[:, 1, 2] = 2 * (y_ * z_ - w_ * x_)
    Rs[:, 2, 0] = 2 * (x_ * z_ - w_ * y_)
    Rs[:, 2, 1] = 2 * (y_ * z_ + w_ * x_)
    Rs[:, 2, 2] = 1 - 2 * (x_ * x_ + y_ * y_)
    RS = Rs * d["scale"][:, None, :]
    linear = model[:3, :3]
    LRS = linear[None] @ RS
    sigma = LRS @ np.transpose(LRS, (0, 2, 1))
    world = pos @ linear.T + model[:3, 3]
    footprint = sigma[:, [0, 2]][:, :, [0, 2]]
    alpha = np.where(alive, base_alpha * topacity, 0.0)
    return world[alive], footprint[alive], alpha[alive]


def reference_maps(world, footprint, alpha, center, half_extent, size, floor_y):
    T = np.ones((size, size))
    sums = np.zeros((size, size, 2))
    texel = 2 * half_extent / size
    for p, s, a in zip(world, footprint, alpha):
        det = s[0, 0] * s[1, 1] - s[0, 1] ** 2
        if not det > 0:
            continue
        inv = np.array([[s[1, 1], -s[0, 1]], [-s[0, 1], s[0, 0]]]) / det
        reach = math.sqrt(-2 * CUTOFF_EXPONENT) * np.sqrt(np.array([s[0, 0], s[1, 1]]))
        lo = np.floor((p[[0, 2]] - reach - center + half_extent) / texel - 0.5).astype(int)
        hi = np.ceil((p[[0, 2]] + reach - center + half_extent) / texel - 0.5).astype(int)
        lo = np.clip(lo, 0, size - 1)
        hi = np.clip(hi, 0, size - 1)
        if (hi < lo).any():
            continue
        cols = np.arange(lo[0], hi[0] + 1)
        rows = np.arange(lo[1], hi[1] + 1)
        dx = center[0] - half_extent + (cols + 0.5) * texel - p[0]
        dz = center[1] - half_extent + (rows + 0.5) * texel - p[2]
        DX, DZ = np.meshgrid(dx, dz)
        A = -0.5 * (inv[0, 0] * DX * DX + 2 * inv[0, 1] * DX * DZ + inv[1, 1] * DZ * DZ)
        B = np.where(A >= CUTOFF_EXPONENT, a * np.exp(A), 0.0)
        h = max(p[1] - floor_y, 0.0)
        T[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1] *= 1 - B
        sums[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1, 0] += B * h
        sums[lo[1]:hi[1] + 1, lo[0]:hi[0] + 1, 1] += B
    return T, sums


def mip_chain(image):
    levels = [image]
    while levels[-1].shape[0] > 1:
        a = levels[-1]
        levels.append(0.25 * (a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]))
    return levels


def bilinear(level, uv):
    h, w = level.shape[:2]
    x = np.clip(uv[..., 0] * w - 0.5, 0, w - 1)
    y = np.clip(uv[..., 1] * h - 0.5, 0, h - 1)
    x0 = np.floor(x).astype(int)
    y0 = np.floor(y).astype(int)
    x1 = np.minimum(x0 + 1, w - 1)
    y1 = np.minimum(y0 + 1, h - 1)
    fx = (x - x0)[..., None] if level.ndim == 3 else x - x0
    fy = (y - y0)[..., None] if level.ndim == 3 else y - y0
    top = level[y0, x0] * (1 - fx) + level[y0, x1] * fx
    bottom = level[y1, x0] * (1 - fx) + level[y1, x1] * fx
    return top * (1 - fy) + bottom * fy


def trilinear(chain, uv, lod):
    lod = np.clip(lod, 0, len(chain) - 1)
    l0 = np.floor(lod).astype(int)
    out = None
    for level in range(len(chain)):
        mask = (l0 == level) | ((l0 + 1 == level) & (lod > l0))
        if not mask.any():
            continue
        value = bilinear(chain[level], uv)
        weight = np.where(l0 == level, 1 - (lod - l0), np.where(l0 + 1 == level, lod - l0, 0.0))
        weight = weight[..., None] if value.ndim == 3 else weight
        out = value * weight if out is None else out + value * weight
    return out


def decal_darkness(T, sums, half_extent, penumbra_slope, strength):
    """splatShadowDecalFragment at the texel centers of level 0."""
    size = T.shape[0]
    texel = 2 * half_extent / size
    j, i = np.mgrid[0:size, 0:size]
    uv = np.stack([(i + 0.5) / size, (j + 0.5) / size], axis=-1)
    max_level = math.log2(size)
    height_lod = np.full((size, size), min(max(math.log2(HEIGHT_AREA_M / texel), 0), max_level))
    s = trilinear(mip_chain(sums), uv, height_lod)
    height = np.where(s[..., 1] > 1e-4, s[..., 0] / np.maximum(s[..., 1], 1e-12), 0.0)
    lod = np.clip(np.log2(np.maximum(penumbra_slope * height / texel, 1.0)), 0, max_level)
    return strength * (1 - trilinear(mip_chain(T), uv, lod))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("prefix", help="harness --out prefix (reads <prefix>_shadow.f32 and <prefix>_shadow.json)")
    ap.add_argument("--decal-png", help="write the decal over a gray floor, seen from above")
    ap.add_argument("--strength", type=float, help="shadow strength (default: the harness value in the json)")
    args = ap.parse_args()

    info = json.load(open(args.prefix + "_shadow.json"))
    size = info["size"]
    gpu = np.fromfile(args.prefix + "_shadow.f32", np.float32)
    gpu_T = gpu[:size * size].reshape(size, size).astype(np.float64)
    gpu_sums = gpu[size * size:].reshape(size, size, 2).astype(np.float64)

    _, tex = ref_render.load_splatv(info["asset"])
    d = ref_render.decode(tex)
    model = np.array(info["modelColumnMajor"]).reshape(4, 4).T
    world, footprint, alpha = world_splats(d, info["t"], info["solid"], model)
    T, sums = reference_maps(world, footprint, alpha, np.array(info["center"]), info["halfExtentM"], size,
                             info["floorY"])

    diff = np.abs(gpu_T - T)
    shadowed = T < 0.99
    with np.errstate(divide="ignore", invalid="ignore"):
        gpu_h = gpu_sums[..., 0] / gpu_sums[..., 1]
        ref_h = sums[..., 0] / sums[..., 1]
    covered = sums[..., 1] > 0.05
    print(f"splats {len(alpha)}, shadowed texels {shadowed.sum()} (T < 0.99), darkest T {T.min():.4f}")
    print(f"T  |gpu - ref| max {diff.max():.4f}, mean over shadowed {diff[shadowed].mean():.5f}")
    print(f"mean height |gpu - ref| max {np.abs(gpu_h - ref_h)[covered].max():.4f} m over {covered.sum()} texels, "
          f"ref mean {np.nanmean(ref_h[covered]):.3f} m")

    if args.decal_png:
        strength = args.strength if args.strength is not None else info["strength"]
        darkness = decal_darkness(gpu_T, gpu_sums, info["halfExtentM"], info["penumbraSlope"], strength)
        floor = FLOOR_GRAY * (1 - darkness)
        png = ref_render.linear_to_srgb(np.clip(floor, 0, 1))
        Image.fromarray((png * 255 + 0.5).astype(np.uint8)).save(args.decal_png)
        print(f"decal darkness max {darkness.max():.3f}, area above 0.1: {(darkness > 0.1).sum() * (2 * info['halfExtentM'] / size) ** 2:.3f} m^2"
              f" -> {args.decal_png}")
    ok = diff.max() < 0.02
    print("match" if ok else "MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
