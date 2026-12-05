#!/usr/bin/env python3
"""Unit tests for tools/analyze_registration.py."""

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TOOLS_DIR.parent
sys.path.insert(0, str(TOOLS_DIR))

import analyze_registration as ar  # noqa: E402


class AnalyzeRegistrationTests(unittest.TestCase):
    def test_synthetic_fixture_parsing_and_summary(self):
        fixture = TOOLS_DIR / "fixtures" / "registration-synthetic.csv"
        rows = ar.read_registration_csv(fixture)
        self.assertEqual(len(rows), 15)

        groups = ar.build_groups(rows)
        self.assertEqual(len(groups), 3)
        self.assertEqual([g.input_mode for g in groups], ["pinch", "headRay", "headRay"])
        self.assertEqual([len(g.rows) for g in groups], [5, 5, 5])

        tape = ar.parse_tape_tokens(["1.5,2.0", "1.0", "2.5", "1.5"])
        self.assertEqual(tape, [1.5, 2.0, 1.0, 2.5, 1.5])
        tape_input = ar.infer_tape_input(rows, None)
        self.assertIn("headRay", tape_input)

        md = ar.render_summary([fixture], rows, groups, tape, tape_input)
        self.assertIn("S1 · pinch", md)
        self.assertIn("S2 · headRay", md)
        self.assertIn("S3 · headRay", md)
        self.assertIn("SLAM/VIO 계측이 아닙니다", md)
        self.assertIn("| 중앙값 (median) | 1.50 |", md)
        self.assertIn("| 평균 (mean) | 1.70 |", md)
        self.assertIn("| 최소 / 최대 (min / max) | 1.00 / 2.50 |", md)
        self.assertNotIn("%", md)
        self.assertNotIn("무손실", md)

    def test_real_simulator_evidence_csv_compatibility(self):
        sim_csv = REPO_ROOT / "docs" / "evidence" / "issue-11" / "sim27_registration.csv"
        rows = ar.read_registration_csv(sim_csv)
        self.assertEqual(len(rows), 5)
        self.assertEqual(rows[0].frame_yaw_deg, 0.0)
        self.assertAlmostEqual(rows[1].d_origin_cm or 0.0, 1.12, places=2)
        self.assertAlmostEqual(rows[1].d_baseline_cm or 0.0, -2.00, places=2)
        self.assertAlmostEqual(rows[2].saved_baseline_diff_cm or 0.0, 0.00, places=2)
        self.assertAlmostEqual(rows[3].saved_baseline_diff_cm or 0.0, 122.00, places=2)

        groups = ar.build_groups(rows)
        md = ar.render_summary([sim_csv], rows, groups, [], ar.infer_tape_input(rows, None))
        self.assertIn("fakeBelowHead", md)
        self.assertIn("줄자 실측 복원 오차가 전달되지 않았습니다", md)
        self.assertNotIn("-0.00", md)

    def test_device_registration_csv_relaunch_without_tape(self):
        device_csv = REPO_ROOT / "docs" / "evidence" / "device-2026-12-01" / "registration.csv"
        rows = ar.read_registration_csv(device_csv)
        self.assertEqual(len(rows), 12)
        groups = ar.build_groups(rows)
        md = ar.render_summary([device_csv], rows, groups, [], ar.infer_tape_input(rows, None))
        self.assertIn("같은 실행 안 재지정 (5회)", md)
        self.assertIn("2.32..2.92 cm", md)
        self.assertIn("2.30..2.71 cm", md)
        self.assertIn("3.64..8.21 cm", md)
        self.assertIn("-1.58 .. +0.91°", md)
        self.assertIn("재실행 첫 지정 기준선 차 (`attempt == 1`, 6회)", md)
        self.assertIn("-3.53 .. +2.78 cm", md)
        self.assertNotIn("%", md)

        if importlib.util.find_spec("matplotlib") is not None:
            with tempfile.TemporaryDirectory() as tmp:
                out_png = ar.render_plot(groups, [], "pinch", Path(tmp))
                self.assertTrue(out_png.is_file())
                self.assertGreater(out_png.stat().st_size, 1000)

    def test_rejects_negative_distances_and_allows_signed_deviations(self):
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "bad.csv"
            bad.write_text(
                "time,session,attempt,input,originX,originY,originZ,directionX,directionZ,baselineM,"
                "frameYawDeg,floorSource,dOriginCm,dDirectionCm,dYawDeg,dBaselineCm,dObjectCm,"
                "savedBaselineDiffCm,rayOriginToHeadCm\n"
                "2026-12-01T00:00:00Z,s1,2,headRay,0,-1.5,-1,1.5,-1,1.5,0,planeDetection,-0.5,0.5,-0.2,-0.1,0.3,-0.2,\n",
                encoding="utf-8",
            )
            with self.assertRaises(ValueError):
                ar.read_registration_csv(bad)

        with self.assertRaises(ValueError):
            ar.parse_tape_tokens(["-0.5"])

    def test_tape_file_parsing_with_comments_and_two_columns(self):
        with tempfile.TemporaryDirectory() as tmp:
            tape_file = Path(tmp) / "tape.csv"
            tape_file.write_text(
                "# Tape restore measurements (cm)\n"
                "trial,errorCm\n"
                "1,1.5\n"
                "2,2.0\n"
                "3,1.0\n"
                "4,2.5\n"
                "5,1.5\n",
                encoding="utf-8",
            )
            self.assertEqual(ar.read_tape_file(tape_file), [1.5, 2.0, 1.0, 2.5, 1.5])
            ws_file = Path(tmp) / "tape_ws.txt"
            ws_file.write_text("# space-separated\n1.5 2.0 1.0\n2.5 1.5\n", encoding="utf-8")
            self.assertEqual(ar.read_tape_file(ws_file), [1.5, 2.0, 1.0, 2.5, 1.5])

    def test_tape_file_keeps_one_and_two_column_measurements_in_order(self):
        with tempfile.TemporaryDirectory() as tmp:
            tape_file = Path(tmp) / "tape.csv"
            for text in ("error_cm\n2.5\n0\n0.75\n", "10,2.5\n20,0\n30,0.75\n",
                         "trial;errorCm\n10;2.5\n20;0\n30;0.75\n"):
                with self.subTest(text=text):
                    tape_file.write_text(text, encoding="utf-8")
                    self.assertEqual(ar.read_tape_file(tape_file), [2.5, 0.0, 0.75])

    def test_tape_file_infers_two_columns_after_plain_text_header(self):
        with tempfile.TemporaryDirectory() as tmp:
            tape_file = Path(tmp) / "tape.csv"
            for header in ("errorCm", "trial errorCm"):
                with self.subTest(header=header):
                    tape_file.write_text(f"{header}\n1,1.5\n2,0.5\n", encoding="utf-8")
                    self.assertEqual(ar.read_tape_file(tape_file), [1.5, 0.5])

    def test_two_column_tape_file_rejects_missing_or_invalid_errors(self):
        with tempfile.TemporaryDirectory() as tmp:
            tape_file = Path(tmp) / "tape.csv"
            for invalid_row in ("2,", "2, ", "2", "2,NaN", "2,n/a", "2,-0.5", "2,1.0,3.0"):
                with self.subTest(row=invalid_row):
                    tape_file.write_text(f"trial,errorCm\n1,1.5\n{invalid_row}\n3,0.5\n", encoding="utf-8")
                    with self.assertRaisesRegex(ValueError, r"tape\.csv:3:"):
                        ar.read_tape_file(tape_file)

            tape_file.write_text("1,1.5\n2,\n3,0.5\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, r"tape\.csv:2:"):
                ar.read_tape_file(tape_file)

            tape_file.write_text("trial,errorCm\n2\n3,0.5\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, r"tape\.csv:2:"):
                ar.read_tape_file(tape_file)

    def test_repeatability_tables_have_matching_column_counts(self):
        fixture = TOOLS_DIR / "fixtures" / "registration-synthetic.csv"
        rows = ar.read_registration_csv(fixture)
        lines = ar.render_summary([fixture], rows, ar.build_groups(rows), [], "unspecified").splitlines()
        for prefix, columns in (("| Group |", 13), ("| Input |", 9)):
            with self.subTest(table=prefix):
                start = next(i for i, line in enumerate(lines) if line.startswith(prefix))
                self.assertIn("abs(dYaw)", lines[start])
                for line in lines[start:start + 3]:
                    self.assertEqual(line.count("|"), columns + 1, line)

    def test_short_baseline_and_ray_origin_warnings(self):
        with tempfile.TemporaryDirectory() as tmp:
            csv_path = Path(tmp) / "warn.csv"
            csv_path.write_text(
                "time,session,attempt,input,originX,originY,originZ,directionX,directionZ,baselineM,"
                "frameYawDeg,floorSource,dOriginCm,dDirectionCm,dYawDeg,dBaselineCm,dObjectCm,"
                "savedBaselineDiffCm,rayOriginToHeadCm\n"
                "2026-12-01T00:00:00Z,s1,1,pinch,0,-1.5,-1,0.8,-1,0.8000,0.00,planeDetection,,,,,,,35.00\n",
                encoding="utf-8",
            )
            rows = ar.read_registration_csv(csv_path)
            groups = ar.build_groups(rows)
            md = ar.render_summary([csv_path], rows, groups, [], "pinch")
            self.assertIn("기준선 1.0 m 미만", md)
            self.assertIn("rayOriginToHeadCm", md)
            self.assertIn("35.00 cm", md)

    def test_cli_end_to_end_and_optional_plot(self):
        fixture = TOOLS_DIR / "fixtures" / "registration-synthetic.csv"
        has_matplotlib = importlib.util.find_spec("matplotlib") is not None
        with tempfile.TemporaryDirectory() as tmp:
            out_dir = Path(tmp) / "out"
            argv = [
                str(fixture),
                "--tape-cm", "1.5", "2.0", "1.0", "2.5", "1.5",
                "--out", str(out_dir),
            ]
            if not has_matplotlib:
                argv.append("--no-plot")
            self.assertEqual(ar.main(argv), 0)
            self.assertTrue((out_dir / "summary.md").is_file())
            if has_matplotlib:
                png = out_dir / "registration_summary.png"
                self.assertTrue(png.is_file())
                self.assertGreater(png.stat().st_size, 1000)


if __name__ == "__main__":
    unittest.main()
