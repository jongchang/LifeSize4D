"""Tests for ios_capture_to_png.py: one known pixel per texture format."""
import struct
import sys
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
import ios_capture_to_png as tool  # noqa: E402


def decode(raw, pixel_format):
    image, is_linear = tool.decode(raw, {"width": 1, "height": 1, "pixelFormat": pixel_format})
    return np.atleast_1d(image[0, 0]).tolist(), is_linear


class DecodeTests(unittest.TestCase):
    def assert_color(self, raw, pixel_format, expected, is_linear):
        color, linear = decode(raw, pixel_format)
        np.testing.assert_allclose(color, expected, atol=2e-3)
        self.assertEqual(linear, is_linear)

    def test_formats(self):
        self.assert_color(struct.pack("<4e", 0.25, 0.5, 2, 1), tool.RGBA16_FLOAT, [0.25, 0.5, 2], True)
        self.assert_color(bytes([0, 51, 255, 255]), tool.BGRA8[1], [1, 0.2, 0], False)
        self.assert_color(bytes([0, 51, 255, 255]), tool.RGBA8[0], [0, 0.2, 1], False)
        # Extended range: 384 is 0 and 894 is 1. Blue is stored first.
        self.assert_color(struct.pack("<4H", 384 << 6, 639 << 6, 894 << 6, 894 << 6), tool.BGRA10_XR[0], [1, 0.5, 0], False)
        self.assert_color(struct.pack("<I", 384 | 639 << 10 | 894 << 20), tool.BGR10_XR[1], [1, 0.5, 0], False)
        self.assert_color(struct.pack("<I", 1023 | 0 << 10 | 0 << 20), tool.RGB10A2, [1, 0, 0], False)
        self.assert_color(struct.pack("<f", 0.125), tool.DEPTH[0], [0.125], True)

    def test_unknown_format_is_refused(self):
        with self.assertRaises(ValueError):
            decode(b"\0\0\0\0", 1)

    def test_srgb_encoding(self):
        np.testing.assert_allclose(tool.to_srgb(np.array([0, 0.21586, 1, 3])), [0, 128 / 255, 1, 1], atol=1e-4)


if __name__ == "__main__":
    unittest.main()
