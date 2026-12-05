#!/usr/bin/env python3
"""Check SplatHarness raw outputs for edge depth (issue #50): every pixel with color has depth.

Reads <base>.f32 (float32 RGBA, premultiplied) and <base>_depth.f32 (float32 depth, reverse-Z: 0 = nothing written)
written by SplatHarness, and checks the invariant

    alpha > 1/255  ->  depth > 0

With --baselines (the same render without --edge-depth), it also checks that edge depth keeps every depth the baseline
already had and fills only pixels with alpha above the threshold. Color changes are reported (pixel count and largest
difference) but do not fail the check: edge depth writes no color, yet the floor decals are drawn with pipelines built
for a pass with a stencil attachment and can round differently by one half-float step (DESIGN.md section 5).

Usage (Mac terminal, repo root, after rendering with SplatHarness --out <base>):
  python3 tools/check_depth_coverage.py out/edge/ghost_on_L out/edge/ghost_on_R \\
      --baselines out/edge/ghost_off_L out/edge/ghost_off_R
Exits 1 if any check fails.
"""

import argparse
import sys
from dataclasses import dataclass
from pathlib import Path

import numpy as np

# Same value as SplatRenderer.edgeDepthAlphaThreshold.
ALPHA_THRESHOLD = np.float32(1.0 / 255.0)


@dataclass
class Coverage:
    name: str
    colored: int            # pixels with alpha above the threshold
    without_depth: int      # ... of which depth is 0 (invariant violations)
    filled: int = 0         # baseline depth 0, now depth > 0 (only with a baseline)
    filled_below_threshold: int = 0   # filled pixels whose alpha is at or below the threshold
    changed_depth: int = 0  # baseline depth > 0 but a different value now
    color_changed: int = 0  # pixels whose RGBA differs from the baseline
    max_color_delta: float = 0.0

    @property
    def is_color_identical(self) -> bool:
        return self.color_changed == 0

    @property
    def is_ok(self) -> bool:
        return self.without_depth == 0 and self.filled_below_threshold == 0 and self.changed_depth == 0


def load(base: str):
    """Returns (rgba bytes, alpha array, depth array) for a SplatHarness output base path."""
    rgba = np.fromfile(base + ".f32", dtype=np.float32).reshape(-1, 4)
    depth = np.fromfile(base + "_depth.f32", dtype=np.float32)
    if depth.size != rgba.shape[0]:
        raise ValueError(f"{base}: {rgba.shape[0]} color pixels but {depth.size} depth values")
    return rgba, rgba[:, 3], depth


def check(base: str, baseline: str | None = None) -> Coverage:
    rgba, alpha, depth = load(base)
    colored = alpha > ALPHA_THRESHOLD
    coverage = Coverage(name=Path(base).name, colored=int(colored.sum()),
                        without_depth=int((colored & (depth <= 0)).sum()))
    if baseline is not None:
        base_rgba, _, base_depth = load(baseline)
        if base_depth.size != depth.size:
            raise ValueError(f"{base} and {baseline} differ in size")
        had_depth = base_depth > 0
        filled = ~had_depth & (depth > 0)
        coverage.filled = int(filled.sum())
        coverage.filled_below_threshold = int((filled & ~colored).sum())
        coverage.changed_depth = int((had_depth & (depth != base_depth)).sum())
        # Compare bit patterns, so that a NaN or a signed zero also counts as a change.
        changed = np.any(rgba.view(np.uint32) != base_rgba.view(np.uint32), axis=1)
        coverage.color_changed = int(changed.sum())
        if coverage.color_changed:
            coverage.max_color_delta = float(np.abs(rgba[changed] - base_rgba[changed]).max())
    return coverage


def render_table(rows: list[Coverage], has_baseline: bool) -> str:
    header = "| output | alpha > 1/255 | of which depth 0 |"
    rule = "| --- | ---: | ---: |"
    if has_baseline:
        header += " filled | filled at alpha <= 1/255 | baseline depth changed | color changed (max abs diff) |"
        rule += " ---: | ---: | ---: | ---: |"
    lines = [header, rule]
    for r in rows:
        line = f"| {r.name} | {r.colored} | {r.without_depth} |"
        if has_baseline:
            color = "0" if r.is_color_identical else f"{r.color_changed} ({r.max_color_delta:.2g})"
            line += f" {r.filled} | {r.filled_below_threshold} | {r.changed_depth} | {color} |"
        lines.append(line)
    return "\n".join(lines)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("bases", nargs="+", help="SplatHarness --out paths (without .f32)")
    parser.add_argument("--baselines", nargs="+", help="same renders without --edge-depth, one per base")
    args = parser.parse_args(argv)
    if args.baselines is not None and len(args.baselines) != len(args.bases):
        parser.error("--baselines needs one path per base")
    baselines = args.baselines or [None] * len(args.bases)
    rows = [check(base, baseline) for base, baseline in zip(args.bases, baselines)]
    print(render_table(rows, args.baselines is not None))
    is_ok = all(r.is_ok for r in rows)
    print("OK" if is_ok else "FAILED")
    return 0 if is_ok else 1


if __name__ == "__main__":
    sys.exit(main())
