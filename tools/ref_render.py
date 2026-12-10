#!/usr/bin/env python3
"""CPU reference renderer for .splatv (4DGS, splaTV family).

This is a line-by-line port of the web viewer shader
(../final/pro-cv-finalproject-cv-09/viewer/web_viewer_final/hybrid.js, lines 350-440)
and its draw state (front-to-back order, blendFuncSeparate(ONE_MINUS_DST_ALPHA, ONE, ...)).
It exists to verify the Metal renderer without a device (gate G1).

Math notes (why the web shader is a standard Gaussian):
  GLSL mat3(...) is column-major, so the shader's `R` is the transpose of the usual
  rotation matrix R_std of quaternion (w,x,y,z) = (rot.x, rot.y, rot.z, rot.w).
  M = S * R = S * R_std^T,  Vrk = 4 * M^T M = 4 * R_std S^2 R_std^T = 4 * Sigma.
  T = transpose(mat3(view)) * J (J written column-major = J_std^T), so
  cov2d = T^T Vrk T = 4 * J_std W Sigma W^T J_std^T  (pixel units, y up because of -focal.y).
  Quad corner = +-2, pixel offset = corner * axis / 2 with axis = sqrt(2*lambda) = sqrt(8)*sigma.
  Fragment B = exp(-|corner|^2) * a  ->  exp(-d^2 / (2 sigma^2)) * a, cut at |corner| = 2 (d = 2*sqrt(2)*sigma).

Camera convention (web getViewMatrix/getProjectionMatrix): camera space is x right, y down,
z forward (OpenCV style). `rotation` rows are stored so that view3x3 = R^T, t = -R^T * position.

Usage:
  python3 tools/ref_render.py --asset <file.splatv> --t 0.25 --out out/ref_t025 [--yaw 0 --elev 0 --dist 3]
      [--size 800] [--color gamma|linear] [--sort eval|static|dist]
Outputs: <out>.npy (float32 HxWx4, premultiplied RGBA, in the blend space),
         <out>.png (8-bit view: premultiplied RGB over black; linear mode is sRGB-encoded).
"""
import argparse
import json
import struct
import sys
import time

import numpy as np
from PIL import Image

MAGIC = 0x674B


def load_splatv(path):
    with open(path, "rb") as f:
        data = f.read()
    magic, json_len = struct.unpack_from("<II", data, 0)
    if magic != MAGIC:
        raise ValueError(f"bad magic 0x{magic:x}")
    meta = json.loads(data[8 : 8 + json_len].decode("utf-8"))
    chunk = meta[0]
    tex = np.frombuffer(data, dtype="<u4", offset=8 + json_len, count=chunk["size"] // 4)
    n = tex.size // 16
    tex = tex[: n * 16].reshape(n, 16)
    return meta, tex


def half2(word):
    """unpackHalf2x16: low 16 bits -> x, high 16 bits -> y."""
    lo = (word & 0xFFFF).astype(np.uint16).view(np.float16).astype(np.float64)
    hi = (word >> 16).astype(np.uint16).view(np.float16).astype(np.float64)
    return lo, hi


def decode(tex):
    d = {}
    d["p"] = tex[:, 0:3].copy().view(np.float32).astype(np.float64)
    q0, q1 = half2(tex[:, 3])
    q2, q3 = half2(tex[:, 4])
    d["rot"] = np.stack([q0, q1, q2, q3], axis=1)
    sx, sy = half2(tex[:, 5])
    sz, _ = half2(tex[:, 6])
    d["scale"] = np.stack([sx, sy, sz], axis=1)
    rgba = tex[:, 7]
    d["rgba"] = np.stack([(rgba >> s) & 0xFF for s in (0, 8, 16, 24)], axis=1).astype(np.float64) / 255.0
    m = []
    for w in range(8, 13):
        a, b = half2(tex[:, w])
        m += [a, b]
    d["m"] = np.stack(m[:9], axis=1)  # m0..m8
    o0, o1 = half2(tex[:, 13])
    o2, o3 = half2(tex[:, 14])
    d["omega"] = np.stack([o0, o1, o2, o3], axis=1)
    c, s = half2(tex[:, 15])
    d["trbf_center"], d["trbf_scale"] = c, s
    return d


def eval_time(d, t):
    """Positions/rotations/temporal opacity at time t (web vertex shader, first half)."""
    dt = t - d["trbf_center"]
    with np.errstate(divide="ignore", invalid="ignore"):  # padding entries have trbf_scale == 0
        topacity = np.exp(-1.0 * (dt / d["trbf_scale"]) ** 2)
    m = d["m"]
    dt1 = dt[:, None]
    tpos = m[:, 0:3] * dt1 + m[:, 3:6] * dt1**2 + m[:, 6:9] * dt1**3
    pos = d["p"] + tpos
    rot = d["rot"] + d["omega"] * dt1
    with np.errstate(divide="ignore", invalid="ignore"):
        rot = rot / np.sqrt(np.sum(rot * rot, axis=1, keepdims=True))
    return pos, rot, topacity


def orbit_camera(yaw_deg, elev_deg, dist):
    """Camera on a sphere around the file origin. yaw=elev=0, dist=3 reproduces the json camera
    (position (0,0,-3), identity rotation). Returns (R cam-to-world with columns = cam x,y,z; position)."""
    yaw, elev = np.radians(yaw_deg), np.radians(elev_deg)
    cy, sy = np.cos(yaw), np.sin(yaw)
    ce, se = np.cos(elev), np.sin(elev)
    Ry = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    Rx = np.array([[1, 0, 0], [0, ce, -se], [0, se, ce]])
    R = Ry @ Rx
    position = R @ np.array([0.0, 0.0, -dist])
    return R, position


def srgb_to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c):
    c = np.clip(c, 0.0, None)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


# Variance of the 2D Mip filter in pixels^2 (Mip-Splatting section 6.1), kMipFilterVariancePx2 in SplatShaders.metal.
# cov2d below is 4x the covariance of the drawn Gaussian (Vrk = 4 Sigma, pixel offset = corner * axis / 2).
MIP_FILTER_VARIANCE_PX2 = 0.1
VRK_SCALE = 4.0


def render(d, t, R, position, fx, fy, W, H, color="gamma", sort="eval", stats=None, solid=False, mip_filter=False):
    pos, rot, topacity = eval_time(d, t)
    if solid:  # app mode for assets with uniform trbf: no temporal fade (padding entries stay hidden)
        topacity = np.where(d["trbf_scale"] > 0, 1.0, 0.0)
    n = pos.shape[0]

    # view (world -> camera, y down, z forward) and web projection
    Wm = R.T
    tvec = -R.T @ position
    cam = pos @ Wm.T + tvec
    znear, zfar = 0.2, 200.0
    clip_x = (2 * fx / W) * cam[:, 0]
    clip_y = -(2 * fy / H) * cam[:, 1]
    clip_z = cam[:, 2] * zfar / (zfar - znear) - (zfar * znear) / (zfar - znear)
    clip_w = cam[:, 2]

    keep = topacity >= 0.02
    lim = 1.2 * clip_w
    keep &= ~((clip_z < -lim) | (clip_x < -lim) | (clip_x > lim) | (clip_y < -lim) | (clip_y > lim))

    # covariance (Vrk = 4 * Sigma)
    w_, x_, y_, z_ = rot[:, 0], rot[:, 1], rot[:, 2], rot[:, 3]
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
    Vrk = 4.0 * RS @ np.transpose(RS, (0, 2, 1))

    with np.errstate(divide="ignore", invalid="ignore"):
        cz = cam[:, 2]
        J = np.zeros((n, 2, 3))
        J[:, 0, 0] = fx / cz
        J[:, 0, 2] = -(fx * cam[:, 0]) / (cz * cz)
        J[:, 1, 1] = -fy / cz
        J[:, 1, 2] = (fy * cam[:, 1]) / (cz * cz)
        T = J @ Wm  # (n,2,3)
        cov2d = T @ Vrk @ np.transpose(T, (0, 2, 1))
        a, b, dd = cov2d[:, 0, 0], cov2d[:, 0, 1], cov2d[:, 1, 1]
        mip_scale = np.ones(n)
        if mip_filter:  # Mip-Splatting eq. 10: wider by the filter, fainter by sqrt(det before / det after)
            det_before = a * dd - b * b
            a = a + VRK_SCALE * MIP_FILTER_VARIANCE_PX2
            dd = dd + VRK_SCALE * MIP_FILTER_VARIANCE_PX2
            mip_scale = np.sqrt(np.maximum(det_before, 0.0) / (a * dd - b * b))
        mid = (a + dd) / 2
        radius = np.hypot((a - dd) / 2, b)
        lam1, lam2 = mid + radius, mid - radius
        keep &= ~(lam2 < 0.0)
        diag = np.stack([b, lam1 - a], axis=1)
        dlen = np.linalg.norm(diag, axis=1)
        # GLSL normalize(vec2(0)) is undefined (NaN on most GPUs); guard like the Metal shader does.
        degenerate = dlen < 1e-20
        diag = np.where(degenerate[:, None], np.array([1.0, 0.0]), diag / np.maximum(dlen, 1e-30)[:, None])
        major = np.minimum(np.sqrt(2 * np.maximum(lam1, 0)), 1024.0)[:, None] * diag
        minor = np.minimum(np.sqrt(2 * np.maximum(lam2, 0)), 1024.0)[:, None] * np.stack([diag[:, 1], -diag[:, 0]], axis=1)
        fade = np.clip(clip_z / clip_w + 1.0, 0.0, 1.0)
        ndc_x = clip_x / clip_w
        ndc_y = clip_y / clip_w

    rgb = d["rgba"][:, :3]
    if color == "linear":
        rgb = srgb_to_linear(rgb)
    vcolor = np.concatenate([rgb, (d["rgba"][:, 3] * topacity * mip_scale)[:, None]], axis=1) * fade[:, None]

    # pixel-space center and half-axes (image y down). pixel offset = corner * axis / 2.
    cx = (ndc_x + 1) * 0.5 * W
    cy = (1 - ndc_y) * 0.5 * H
    ax1 = np.stack([major[:, 0], -major[:, 1]], axis=1) * 0.5  # per unit of corner coordinate
    ax2 = np.stack([minor[:, 0], -minor[:, 1]], axis=1) * 0.5

    # order: front to back (web draws nearest first with ONE_MINUS_DST_ALPHA)
    if sort == "static":
        scam = d["p"] @ Wm.T + tvec  # web sorts by the static position (texdata words 0..2)
        depth = scam[:, 2]
    elif sort == "dist":
        depth = np.linalg.norm(cam, axis=1)  # distance from the eye (what the Metal renderer sorts by)
    else:
        depth = cam[:, 2]
    idx = np.nonzero(keep)[0]
    idx = idx[np.argsort(depth[idx], kind="stable")]

    fb = np.zeros((H, W, 4), dtype=np.float64)
    drawn = 0
    for i in idx:
        u, v = ax1[i], ax2[i]
        ex = 2 * (abs(u[0]) + abs(v[0]))
        ey = 2 * (abs(u[1]) + abs(v[1]))
        x0 = max(int(np.floor(cx[i] - ex)), 0)
        x1 = min(int(np.ceil(cx[i] + ex)) + 1, W)
        y0 = max(int(np.floor(cy[i] - ey)), 0)
        y1 = min(int(np.ceil(cy[i] + ey)) + 1, H)
        if x0 >= x1 or y0 >= y1:
            continue
        lu = u[0] * u[0] + u[1] * u[1]
        lv = v[0] * v[0] + v[1] * v[1]
        if lu <= 0 or lv <= 0:
            continue
        px = (np.arange(x0, x1) + 0.5 - cx[i])[None, :]
        py = (np.arange(y0, y1) + 0.5 - cy[i])[:, None]
        # corner coordinates (axes are orthogonal)
        qx = (px * u[0] + py * u[1]) / lu
        qy = (px * v[0] + py * v[1]) / lv
        A = -(qx * qx + qy * qy)
        mask = (A >= -4.0) & (np.abs(qx) <= 2.0) & (np.abs(qy) <= 2.0)
        if not mask.any():
            continue
        B = np.where(mask, np.exp(A) * vcolor[i, 3], 0.0)
        dst = fb[y0:y1, x0:x1]
        one_minus_da = 1.0 - dst[..., 3]
        dst[..., :3] += (one_minus_da * B)[..., None] * vcolor[i, :3]
        dst[..., 3] += one_minus_da * B
        drawn += 1
    if stats is not None:
        stats.update(total=n, time_visible=int((topacity >= 0.02).sum()), kept=int(idx.size), drawn=drawn)
    return fb


def to_png(fb, color):
    rgb = fb[..., :3]
    if color == "linear":
        rgb = linear_to_srgb(rgb)
    return (np.clip(rgb, 0, 1) * 255 + 0.5).astype(np.uint8)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--asset", required=True)
    ap.add_argument("--t", type=float, default=0.0)
    ap.add_argument("--yaw", type=float, default=0.0)
    ap.add_argument("--elev", type=float, default=0.0)
    ap.add_argument("--dist", type=float, default=3.0)
    ap.add_argument("--size", type=int, default=800)
    ap.add_argument("--focal", type=float, default=None, help="pixels; default = json camera fx scaled to --size")
    ap.add_argument("--color", choices=["gamma", "linear"], default="gamma")
    ap.add_argument("--sort", choices=["eval", "static", "dist"], default="eval",
                    help="eval: view depth of pos(t); static: view depth of the static position (web); dist: distance of pos(t)")
    ap.add_argument("--solid", action="store_true", help="ignore the temporal opacity (not what the web does)")
    ap.add_argument("--mip-filter", action="store_true", help="2D Mip filter (issue #88 T2), as SplatHarness --mip-filter")
    ap.add_argument("--out", required=True, help="output path without extension")
    args = ap.parse_args()

    meta, tex = load_splatv(args.asset)
    d = decode(tex)
    cam0 = meta[0]["cameras"][0]
    W = H = args.size
    f = args.focal if args.focal is not None else cam0["fx"] * args.size / cam0["width"]
    R, position = orbit_camera(args.yaw, args.elev, args.dist)
    stats = {}
    t0 = time.time()
    fb = render(d, args.t, R, position, f, f, W, H, color=args.color, sort=args.sort, stats=stats, solid=args.solid,
                mip_filter=args.mip_filter)
    np.save(args.out + ".npy", fb.astype(np.float32))
    Image.fromarray(to_png(fb, args.color)).save(args.out + ".png")
    print(f"ref_render: {args.asset} t={args.t} yaw={args.yaw} elev={args.elev} color={args.color} sort={args.sort} "
          f"stats={stats} cam_pos={np.round(position, 4).tolist()} f={f} {time.time() - t0:.1f}s -> {args.out}.png")


if __name__ == "__main__":
    sys.exit(main())
