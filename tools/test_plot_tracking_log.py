#!/usr/bin/env python3
"""Unit tests for tools/plot_tracking_log.py."""

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS_DIR))

import plot_tracking_log as ptl  # noqa: E402


class PlotTrackingLogTests(unittest.TestCase):
    def test_synthetic_fixture_parsing_and_spike_detection(self):
        fixture = TOOLS_DIR / "fixtures" / "tracking-console-synthetic.txt"
        data = ptl.parse_tracking_log(fixture)

        # Dual-printed Xcode lines must be deduplicated cleanly.
        self.assertEqual(len(data.placements), 4)
        self.assertEqual(len(data.tracking_events), 6)

        recovered = [h for h in data.holds if h.recovered]
        trailing = [h for h in data.holds if not h.recovered]
        self.assertEqual(len(recovered), 2)
        self.assertEqual(len(trailing), 1)

        # First hold: noAnchor -> recovery at frame 240 with 0.520 m floor spike until frame 360 (120 frames).
        h1 = recovered[0]
        self.assertEqual(h1.state, "noAnchor")
        self.assertEqual(h1.start_frame, 180)
        self.assertEqual(h1.end_frame, 240)
        self.assertIsNotNone(h1.recovery_placement)
        assert h1.recovery_placement is not None
        self.assertAlmostEqual(h1.recovery_placement.x, 1.20)
        self.assertAlmostEqual(h1.recovery_placement.z, -0.80)
        self.assertAlmostEqual(h1.recovery_placement.floor_y, 0.520)
        self.assertEqual(h1.return_frame, 360)
        self.assertAlmostEqual(h1.return_floor_y or 0.0, 0.002)
        self.assertEqual(h1.spike_frames, 120)

        # Second hold: limited -> normal recovery (-0.018 m, no spike).
        h2 = recovered[1]
        self.assertEqual(h2.state, "limited")
        self.assertEqual(h2.end_frame, 420)
        self.assertIsNone(h2.spike_frames)
        assert h2.recovery_placement is not None
        self.assertAlmostEqual(h2.recovery_placement.floor_y, -0.018)

        # Trailing unrecovered hold at session end.
        self.assertEqual(trailing[0].state, "noAnchor")
        self.assertEqual(trailing[0].start_frame, 450)

        md = ptl.render_summary(data, hz=90.0)
        self.assertIn("`noAnchor` 1회, `limited` 1회", md)
        self.assertIn("+0.520 m", md)
        self.assertIn("120프레임", md)
        self.assertIn("세션 종료(미회복)", md)

    def test_flicker_suffix_and_recovery_placement_bound(self):
        log_text = "\n".join([
            "[LifeSize4D] tracking: tracked",
            "[LifeSize4D] frame 90 | interval avg 11.11 ms max 11.11 ms | cpu sort 1.00 ms encode 0.50 ms | gpu 5.00 ms | splats 60091/60091 | t 0.33 | floor 0.000 (planeDetection) planes 1 meshes 6 | head (0.00, 1.45, 0.00) tracked | depthPass off",
            "[LifeSize4D] tracking: noAnchor — placement on hold (after 2 changes)",
            "[LifeSize4D] tracking: tracked (after 3 changes)",
            # No placement logged before the next hold starts.
            "[LifeSize4D] frame 180 | interval avg 11.11 ms max 11.11 ms | cpu sort 1.00 ms encode 0.50 ms | gpu 5.00 ms | splats 60091/60091 | t 0.66 | floor 0.000 (planeDetection) planes 1 meshes 6 | head (0.00, 1.45, 0.00) tracked | depthPass off",
            "[LifeSize4D] tracking: noAnchor — placement on hold",
            "[LifeSize4D] tracking: tracked (after 4 changes)",
            "[LifeSize4D] placement: variant edit | object (1.00, 0.00, -1.00) yaw 0.0° | distance 1.50 m, offset x +0.00 z +0.00 m, yaw +0° | ghost off | head (0.00, 1.45, 0.00) | floor y 0.002 (planeDetection) | deviceAnchor tracked=true | frame 210 t 0.700 paused false",
        ]) + "\n"
        with tempfile.TemporaryDirectory() as tmp:
            log_path = Path(tmp) / "flicker.txt"
            log_path.write_text(log_text, encoding="utf-8")
            data = ptl.parse_tracking_log(log_path)

        recovered = [h for h in data.holds if h.recovered]
        trailing = [h for h in data.holds if not h.recovered]
        self.assertEqual(len(recovered), 2)
        self.assertEqual(len(trailing), 0)
        # Hold #1 had no placement before Hold #2 began; it must not borrow Hold #2's placement.
        self.assertIsNone(recovered[0].recovery_placement)
        self.assertIsNotNone(recovered[1].recovery_placement)
        assert recovered[1].recovery_placement is not None
        self.assertEqual(recovered[1].recovery_placement.frame, 210)

        md = ptl.render_summary(data, hz=90.0)
        self.assertIn("`noAnchor` 2회, `limited` 0회", md)
        self.assertIn("회복 배치 미확인", md)

    def test_rejects_empty_or_unmatched_log(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "empty.txt"
            bad.write_text("unrelated log line\nanother line\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                ptl.parse_tracking_log(bad)

    def test_cli_end_to_end_and_optional_plot(self):
        fixture = TOOLS_DIR / "fixtures" / "tracking-console-synthetic.txt"
        has_matplotlib = importlib.util.find_spec("matplotlib") is not None
        with tempfile.TemporaryDirectory() as tmp:
            out_dir = Path(tmp) / "out"
            argv = [str(fixture), "--out", str(out_dir)]
            if not has_matplotlib:
                argv.append("--no-plot")
            self.assertEqual(ptl.main(argv), 0)
            self.assertTrue((out_dir / "tracking_summary.md").is_file())
            if has_matplotlib:
                png = out_dir / "tracking_timeline.png"
                self.assertTrue(png.is_file())
                self.assertGreater(png.stat().st_size, 1000)


if __name__ == "__main__":
    unittest.main()
