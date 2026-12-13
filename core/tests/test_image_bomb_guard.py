# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import struct
import subprocess
import unittest
import zlib
from base_test_case import BaseLyraTestCase


def _make_valid_compressed_png(width: int, height: int) -> bytes:
    """Create a 100% valid tiny zlib-compressed 1-bit grayscale PNG with arbitrary dimensions."""
    def _chunk(ctype: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(ctype + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + ctype + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 1, 0, 0, 0, 0)
    row_bytes = (width + 7) // 8
    # Each scanline has 1 filter byte (0) + row_bytes of zeros
    raw_scanlines = b"\x00" * ((1 + row_bytes) * height)
    idat = zlib.compress(raw_scanlines, level=9)
    return (
        b"\x89PNG\r\n\x1a\n"
        + _chunk(b"IHDR", ihdr)
        + _chunk(b"IDAT", idat)
        + _chunk(b"IEND", b"")
    )


def _make_png(width: int, height: int, salt: int = 0) -> bytes:
    return (
        b"\x89PNG\r\n\x1a\n"
        + struct.pack(">I", 13)
        + b"IHDR"
        + struct.pack(">II", width, height)
        + bytes([8, 2, 0, 0, 0, salt, 0, 0, 0])
    )


def _make_jpeg(width: int, height: int) -> bytes:
    return (
        b"\xff\xd8"
        b"\xff\xe0\x00\x04\x00\x00"
        b"\xff\xc0\x00\x0b\x08"
        + struct.pack(">HH", height, width)
        + b"\x03\x01\x11\x00"
        b"\xff\xd9"
    )


def _make_gif(width: int, height: int) -> bytes:
    return b"GIF89a" + struct.pack("<HH", width, height) + b"\x00\x00\x00"


def _make_bmp(width: int, height: int) -> bytes:
    buf = bytearray(54)
    buf[0:2] = b"BM"
    struct.pack_into("<I", buf, 2, 54)
    struct.pack_into("<I", buf, 10, 54)
    struct.pack_into("<I", buf, 14, 40)
    struct.pack_into("<ii", buf, 18, width, height)
    return bytes(buf)


def _make_webp_vp8x(width: int, height: int) -> bytes:
    wm1 = width - 1
    hm1 = height - 1
    buf = bytearray(30)
    buf[0:4] = b"RIFF"
    buf[8:12] = b"WEBP"
    buf[12:16] = b"VP8X"
    buf[24] = wm1 & 0xFF
    buf[25] = (wm1 >> 8) & 0xFF
    buf[26] = (wm1 >> 16) & 0xFF
    buf[27] = hm1 & 0xFF
    buf[28] = (hm1 >> 8) & 0xFF
    buf[29] = (hm1 >> 16) & 0xFF
    return bytes(buf)


class TestImageBombGuard(BaseLyraTestCase):
    """[H4] Regression tests for ImageService 0x0 and decompression bomb dimension guards."""

    def _write_temp_file(self, name: str, data: bytes) -> str:
        path = os.path.join(self.test_db_dir, name)
        with open(path, "wb") as f:
            f.write(data)
        return path

    def _count_cas_objects(self) -> int:
        objects_dir = os.path.join(self.test_db_dir, "objects")
        if not os.path.exists(objects_dir):
            return 0
        count = 0
        for _, _, files in os.walk(objects_dir):
            count += len(files)
        return count

    def test_rejects_zero_dimension_and_decompression_bombs(self):
        """All 0x0, >16384-dim, and >100MP images must be rejected with 400 InvalidValue before CAS/DB write."""
        bad_cases = [
            ("zero_0x0.png", _make_png(0, 0, salt=1)),
            ("zero_w.png", _make_png(0, 512, salt=2)),
            ("zero_h.png", _make_png(512, 0, salt=3)),
            ("zero_0x0.jpg", _make_jpeg(0, 0)),
            ("zero_0x0.gif", _make_gif(0, 0)),
            ("zero_0x0.bmp", _make_bmp(0, 0)),
            ("bomb_65535.png", _make_png(65535, 65535, salt=4)),
            ("bomb_65535.jpg", _make_jpeg(65535, 65535)),
            ("bomb_65535.gif", _make_gif(65535, 65535)),
            ("bomb_65535.webp", _make_webp_vp8x(65535, 65535)),
            ("over_width_16385.png", _make_png(16385, 1, salt=5)),
            ("over_height_16385.png", _make_png(1, 16385, salt=6)),
            ("over_100mp.png", _make_png(10001, 10000, salt=7)),
            ("overflow_u32.png", _make_png(0xFFFFFFFF, 0xFFFFFFFF, salt=8)),
        ]

        initial_cas_count = self._count_cas_objects()
        initial_list = self.dispatch("ListImages", {"offset": 0, "limit": 50})
        self.assertResponseCode(initial_list, 200)
        initial_image_total = initial_list["data"]["total"]

        for filename, payload in bad_cases:
            fpath = self._write_temp_file(filename, payload)
            res = self.dispatch("IngestImage", {"source_path": fpath})
            self.assertValidationError(
                res,
                expected_type="InvalidValue",
            )

        # Verify ZERO CAS files and ZERO DB Image rows were created
        self.assertEqual(
            self._count_cas_objects(),
            initial_cas_count,
            "Rejected bomb/0x0 images must never write files to CAS",
        )
        list_res = self.dispatch("ListImages", {"offset": 0, "limit": 50})
        self.assertResponseCode(list_res, 200)
        self.assertEqual(
            list_res["data"]["total"],
            initial_image_total,
            "Rejected bomb/0x0 images must never insert DB rows",
        )

    def test_accepts_boundary_valid_dimensions(self):
        """Boundary-valid images (10000x10000 == 100 MP, 16384x1) must succeed."""
        ok_100mp = self._write_temp_file("ok_100mp.png", _make_png(10000, 10000, salt=20))
        res1 = self.dispatch("IngestImage", {"source_path": ok_100mp})
        self.assertResponseCode(res1, 200)
        self.assertEqual(res1["data"]["width"], 10000)
        self.assertEqual(res1["data"]["height"], 10000)

        ok_wide = self._write_temp_file("ok_16384x1.png", _make_png(16384, 1, salt=21))
        res2 = self.dispatch("IngestImage", {"source_path": ok_wide})
        self.assertResponseCode(res2, 200)
        self.assertEqual(res2["data"]["width"], 16384)
        self.assertEqual(res2["data"]["height"], 1)

    def test_embedded_bomb_cover_art_skipped_on_import_and_probe(self):
        """[Finding 3] Embedded oversized cover art must be skipped during ProbeTrackMetadata thumbnail and ImportTrack CAS persistence."""
        bomb_png_path = self._write_temp_file("embedded_bomb_16385x1.png", _make_valid_compressed_png(16385, 1))
        mp3_with_bomb = os.path.join(self.test_db_dir, "track_with_bomb_cover.mp3")

        gen = subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "anullsrc=r=44100:cl=stereo:d=1",
                "-i",
                bomb_png_path,
                "-map",
                "0:a",
                "-map",
                "1:v",
                "-c:a",
                "libmp3lame",
                "-b:a",
                "128k",
                "-c:v",
                "copy",
                "-disposition:v:0",
                "attached_pic",
                "-id3v2_version",
                "3",
                mp3_with_bomb,
            ],
            capture_output=True,
            text=True,
        )
        self.assertEqual(gen.returncode, 0, f"ffmpeg failed to build test MP3: {gen.stderr}")

        initial_list = self.dispatch("ListImages", {"offset": 0, "limit": 50})
        self.assertResponseCode(initial_list, 200)
        initial_image_total = initial_list["data"]["total"]

        # 1. ProbeTrackMetadata with include_cover_thumbnail=True must succeed and skip thumbnail decoding
        probe_res = self.dispatch(
            "ProbeTrackMetadata",
            {
                "source_path": mp3_with_bomb,
                "include_cover_thumbnail": True,
                "cover_thumbnail_max_dim": 128,
            },
        )
        self.assertResponseCode(probe_res, 200)
        self.assertTrue(probe_res["data"]["has_cover_art"])
        self.assertFalse(
            probe_res["data"].get("cover_thumbnail_base64"),
            f"Oversized embedded cover must NOT produce a thumbnail: {probe_res['data']}",
        )

        # 2. ImportTrack must succeed for the audio, while skipping persisting the bomb cover into CAS/Image
        import_res = self.dispatch(
            "ImportTrack",
            {
                "source_path": mp3_with_bomb,
                "title": "Bomb Cover Track",
            },
        )
        self.assertIn(import_res.get("code"), (200, 201), f"ImportTrack failed: {import_res}")

        after_list = self.dispatch("ListImages", {"offset": 0, "limit": 50})
        self.assertResponseCode(after_list, 200)
        self.assertEqual(
            after_list["data"]["total"],
            initial_image_total,
            f"Oversized embedded cover art must NOT be persisted in Image table: {after_list['data']}",
        )


if __name__ == "__main__":
    unittest.main()
