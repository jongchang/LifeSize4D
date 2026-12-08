#!/usr/bin/env python3
"""Turn raw frame captures of the iPhone app (AppiOS) into PNGs and print what is in them.

Usage: python3 tools/ios_capture_to_png.py <folder with capture-*.json> [--out <folder>]
Each capture is a JSON description plus raw color and depth textures. For every capture this writes
<name>-color.png (and <name>-depth.png when depth was saved) and prints the pixel format, the GPU time and the color
of the center pixel. Float colors are taken as linear light and encoded to sRGB for the PNG.
"""
import argparse
import json
import sys
from pathlib import Path

import numpy as np

# MTLPixelFormat raw values.
RGBA16_FLOAT = 115
RGBA8 = (70, 71)            # unorm, sRGB
BGRA8 = (80, 81)
RGB10A2, BGR10A2 = 90, 94
BGRA10_XR = (552, 553)      # 64-bit, each value in the top 10 bits of 16
BGR10_XR = (554, 555)       # 32-bit, 10 bits each
DEPTH = (252, 55)           # depth32Float, r32Float


def decode(raw, info):
    """Return (image as float32 [h, w, 3] or [h, w], is_linear)."""
    h, w, fmt = info["height"], info["width"], info["pixelFormat"]
    if fmt == RGBA16_FLOAT:
        return np.frombuffer(raw, "<f2").reshape(h, w, 4)[..., :3].astype(np.float32), True
    if fmt in DEPTH:
        return np.frombuffer(raw, "<f4").reshape(h, w), True
    if fmt in RGBA8 or fmt in BGRA8:
        rgba = np.frombuffer(raw, np.uint8).reshape(h, w, 4).astype(np.float32) / 255
        return (rgba[..., :3] if fmt in RGBA8 else rgba[..., 2::-1]), False
    if fmt in BGRA10_XR:
        bgra = (np.frombuffer(raw, "<u2").reshape(h, w, 4) >> 6).astype(np.float32)
        return (bgra[..., 2::-1] - 384) / 510, False
    if fmt in (RGB10A2, BGR10A2) or fmt in BGR10_XR:
        v = np.frombuffer(raw, "<u4").reshape(h, w)
        low_first = np.stack([(v >> s) & 1023 for s in (0, 10, 20)], -1).astype(np.float32)
        if fmt in BGR10_XR:
            return (low_first[..., ::-1] - 384) / 510, False
        return (low_first if fmt == RGB10A2 else low_first[..., ::-1]) / 1023, False
    raise ValueError(f"no decoder for MTLPixelFormat {fmt}")


def to_srgb(linear):
    c = np.clip(linear, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def convert(json_path, out):
    """Convert one capture. Returns the printed summary line."""
    from PIL import Image

    d = json.loads(json_path.read_text())
    name = json_path.stem
    parts = [name]
    for label in ("color", "depth"):
        info = d.get(label, {})
        if "file" not in info:
            parts.append(f"{label}: not saved (format {info.get('pixelFormat')}, samples {info.get('sampleCount')})")
            continue
        image, is_linear = decode((json_path.parent / info["file"]).read_bytes(), info)
        center = image[info["height"] // 2, info["width"] // 2]
        if label == "depth":
            top = float(np.nanmax(image))
            shown = image / top if top > 0 else image
        else:
            shown = to_srgb(image) if is_linear else np.clip(image, 0, 1)
        pixels = np.round(np.nan_to_num(shown) * 255).astype(np.uint8)
        Image.fromarray(pixels).save(out / f"{name}-{label}.png")
        parts.append(f"{label}: {info['width']}x{info['height']} format {info['pixelFormat']} "
                     f"center {np.round(center, 4).tolist()}")
    parts.append(f"GPU {d.get('gpuTimeMs', 0):.2f} ms")
    parts.append(d.get("conditions", {}).get("settings", ""))
    return "\n  ".join(parts)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--out", type=Path, help="default: the same folder")
    args = parser.parse_args()
    out = args.out or args.folder
    out.mkdir(parents=True, exist_ok=True)
    captures = sorted(args.folder.glob("capture-*.json"))
    if not captures:
        sys.exit(f"no capture-*.json in {args.folder}")
    for path in captures:
        print(convert(path, out))


if __name__ == "__main__":
    main()
