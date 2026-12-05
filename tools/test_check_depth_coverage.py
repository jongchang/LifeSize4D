#!/usr/bin/env python3
"""Unit tests for tools/check_depth_coverage.py (run: python3 tools/test_check_depth_coverage.py)."""

import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np

TOOLS_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS_DIR))

import check_depth_coverage as cdc  # noqa: E402


def write_output(directory: Path, name: str, alpha, depth) -> str:
    """Writes a tiny SplatHarness-style output (gray premultiplied color) and returns its base path."""
    alpha = np.asarray(alpha, dtype=np.float32)
    rgba = np.stack([alpha * 0.5, alpha * 0.5, alpha * 0.5, alpha], axis=1).astype(np.float32)
    base = str(directory / name)
    rgba.tofile(base + ".f32")
    np.asarray(depth, dtype=np.float32).tofile(base + "_depth.f32")
    return base


class CheckDepthCoverageTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self._tmp.name)
        # Four pixels: opaque with depth, faint edge without depth, below-threshold halo, empty.
        self.alpha = [0.9, 0.1, 0.002, 0.0]
        self.off = write_output(self.dir, "off", self.alpha, [0.07, 0.0, 0.0, 0.0])

    def tearDown(self):
        self._tmp.cleanup()

    def test_baseline_without_edge_depth_violates_the_invariant(self):
        result = cdc.check(self.off)
        self.assertEqual(result.colored, 2)
        self.assertEqual(result.without_depth, 1)
        self.assertFalse(result.is_ok)

    def test_filled_edge_passes(self):
        on = write_output(self.dir, "on", self.alpha, [0.07, 0.05, 0.0, 0.0])
        result = cdc.check(on, self.off)
        self.assertEqual((result.without_depth, result.filled, result.filled_below_threshold, result.changed_depth),
                         (0, 1, 0, 0))
        self.assertTrue(result.is_color_identical)
        self.assertTrue(result.is_ok)
        self.assertEqual(cdc.main([on, "--baselines", self.off]), 0)

    def test_changed_existing_depth_fails(self):
        on = write_output(self.dir, "on", self.alpha, [0.05, 0.05, 0.0, 0.0])
        self.assertEqual(cdc.check(on, self.off).changed_depth, 1)
        self.assertEqual(cdc.main([on, "--baselines", self.off]), 1)

    def test_fill_below_threshold_fails(self):
        on = write_output(self.dir, "on", self.alpha, [0.07, 0.05, 0.05, 0.0])
        self.assertEqual(cdc.check(on, self.off).filled_below_threshold, 1)

    def test_changed_color_is_reported_but_does_not_fail(self):
        on = write_output(self.dir, "on", [0.9, 0.11, 0.002, 0.0], [0.07, 0.05, 0.0, 0.0])
        result = cdc.check(on, self.off)
        self.assertEqual(result.color_changed, 1)
        self.assertAlmostEqual(result.max_color_delta, 0.01, places=6)
        self.assertTrue(result.is_ok)

    def test_table_has_one_row_per_output(self):
        on = write_output(self.dir, "on", self.alpha, [0.07, 0.05, 0.0, 0.0])
        table = cdc.render_table([cdc.check(on, self.off)], has_baseline=True)
        self.assertIn("| on | 2 | 0 | 1 | 0 | 0 | 0 |", table)


if __name__ == "__main__":
    unittest.main()
