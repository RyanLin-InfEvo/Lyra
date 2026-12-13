# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import stat
import struct
import subprocess
import unittest
from base_test_case import BaseLyraTestCase


def _make_png_header(width: int, height: int, salt: int = 0) -> bytes:
    return (
        b"\x89PNG\r\n\x1a\n"
        + struct.pack(">I", 13)
        + b"IHDR"
        + struct.pack(">II", width, height)
        + bytes([8, 2, 0, 0, 0, salt, 0, 0, 0])
    )


class TestStorageSecurity(BaseLyraTestCase):
    """[C7 + H6] Regression tests for CAS hash/path validation and durable 0444 immutable writes."""

    def test_cpp_storage_helper_security_suite(self):
        """Run C++ storage_helper_test covering strict SHA-256 hex, extension validation, traversal rejection, and 0444 sealing."""
        executable = "./core/build/storage_helper_test"
        self.assertTrue(
            os.path.exists(executable),
            f"Executable not found at {executable}. Make sure the project is built.",
        )
        res = subprocess.run([executable, self.test_db_dir], capture_output=True, text=True)
        self.assertEqual(
            res.returncode,
            0,
            f"storage_helper_test failed with code {res.returncode}.\nSTDOUT: {res.stdout}\nSTDERR: {res.stderr}",
        )
        self.assertIn("ALL_TESTS_PASSED", res.stdout)

    def test_cas_published_image_is_readonly_0444(self):
        """Ingesting an image via FFI must seal the published CAS blob as 0444 (read-only)."""
        src_path = os.path.join(self.test_db_dir, "valid_cover.png")
        with open(src_path, "wb") as f:
            f.write(_make_png_header(256, 256, salt=42))

        res = self.dispatch("IngestImage", {"source_path": src_path})
        self.assertResponseCode(res, 200)
        cas_path = res["data"]["path"]
        self.assertTrue(os.path.exists(cas_path))

        mode = stat.S_IMODE(os.stat(cas_path).st_mode)
        self.assertEqual(
            mode,
            0o444,
            f"Expected CAS object to have mode 0o444, got {oct(mode)} at {cas_path}",
        )

    def test_traversal_and_invalid_hashes_rejected_across_ffi(self):
        """Path traversal payloads and malformed hashes must never escape storage_root/objects or succeed."""
        malicious_hashes = [
            "../../etc/passwd",
            "../lyra.db",
            "../../../../../../../../../../../../../../../../../../etc/passwd",
            "0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef",
            "not-a-valid-hash",
            "",
        ]

        for bad_hash in malicious_hashes:
            res_asset = self.dispatch("GetAsset", {"file_hash": bad_hash})
            self.assertNotEqual(res_asset.get("code"), 200, f"GetAsset should reject {bad_hash!r}: {res_asset}")

            res_play = self.dispatch("ResolvePlayback", {"asset_hash": bad_hash})
            self.assertNotEqual(res_play.get("code"), 200, f"ResolvePlayback should reject {bad_hash!r}: {res_play}")

            res_text = self.dispatch("text.get", {"text_hash": bad_hash})
            self.assertNotEqual(res_text.get("code"), 200, f"text.get should reject {bad_hash!r}: {res_text}")

    def test_corrupted_db_traversal_hash_in_image_list_returns_empty_path(self):
        """Even if a DB Image row contains a traversal file_hash, ImageService::resolve_cas_file_path must refuse to resolve it."""
        traversal_hash = "../../etc/passwd"
        self.execute_raw_sqls(
            [
                (
                    "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, 'image/png', 'image', 100)",
                    (traversal_hash,),
                ),
                (
                    "INSERT INTO Image (image_hash, file_hash, width, height, dominant_color) VALUES (?, ?, 100, 100, '')",
                    (traversal_hash, traversal_hash),
                ),
            ]
        )

        try:
            res = self.dispatch("ListImages", {"offset": 0, "limit": 50})
            self.assertResponseCode(res, 200)
            matching = [item for item in res["data"]["items"] if item["image_hash"] == traversal_hash]
            self.assertEqual(len(matching), 1)
            self.assertEqual(
                matching[0]["path"],
                "",
                f"ImageService::resolve_cas_file_path must return empty path for traversal hash, got: {matching[0]['path']!r}",
            )
        finally:
            self.execute_raw_sqls(
                [
                    ("DELETE FROM Image WHERE image_hash = ?", (traversal_hash,)),
                    ("DELETE FROM Asset WHERE file_hash = ?", (traversal_hash,)),
                ]
            )

    def _create_dummy_wav(self, path: str, duration_sec: float = 0.5) -> str:
        sample_rate = 44100
        channels = 2
        num_samples = int(duration_sec * sample_rate * channels)
        data_size = num_samples * 2
        chunk_size = 36 + data_size
        with open(path, "wb") as f:
            f.write(b"RIFF")
            f.write(struct.pack("<I", chunk_size))
            f.write(b"WAVE")
            f.write(b"fmt ")
            f.write(struct.pack("<IHHIIHH", 16, 1, channels, sample_rate, sample_rate * channels * 2, channels * 2, 16))
            f.write(b"data")
            f.write(struct.pack("<I", data_size))
            f.write(b"\x00" * data_size)
        return path

    def test_audio_play_uppercase_file_hash_returns_invalid_value(self):
        """[Finding 1a] audio.play with uppercase 64-hex file_hash must return 400 InvalidValue (not InvalidCommandFormat)."""
        upper_hash = "A" * 64
        self.execute_raw_sqls(
            [
                (
                    "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, 'audio/wav', 'audio', 1024)",
                    (upper_hash,),
                ),
            ]
        )
        try:
            res = self.dispatch("audio.play", {"file_hash": upper_hash})
            self.assertEqual(res.get("code"), 400, f"Expected 400, got: {res}")
            self.assertEqual(
                res.get("error", {}).get("type"),
                "InvalidValue",
                f"Expected InvalidValue (NOT InvalidCommandFormat), got: {res}",
            )
        finally:
            self.execute_raw_sqls([("DELETE FROM Asset WHERE file_hash = ?", (upper_hash,))])

    def test_audio_play_pcm_hash_skips_invalid_asset_hash_candidate(self):
        """[Finding 1b] audio.play by pcm_hash with a higher-score invalid/uppercase asset hash skips it and plays the valid on-disk asset."""
        wav_path = self._create_dummy_wav(os.path.join(self.test_db_dir, "fallback_valid.wav"))
        ingest_res = self.dispatch("IngestAsset", {"source_path": wav_path, "source_type": "local_import"})
        self.assertResponseCode(ingest_res, 200)
        valid_file_hash = ingest_res["data"]["asset"]["file_hash"]
        pcm_hash = ingest_res["data"]["audio"]["pcm_hash"]

        bad_upper_hash = "B" * 64
        self.execute_raw_sqls(
            [
                (
                    "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, 'audio/flac', 'audio', 999999999)",
                    (bad_upper_hash,),
                ),
                (
                    "INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)",
                    (pcm_hash, bad_upper_hash),
                ),
            ]
        )
        try:
            play_res = self.dispatch("audio.play", {"pcm_hash": pcm_hash})
            self.assertResponseCode(play_res, 200)
            self.assertEqual(play_res["data"]["state"], "PLAYING")
            self.assertIn(valid_file_hash, play_res["data"]["file_path"])
            self.dispatch("audio.stop", {})
        finally:
            self.execute_raw_sqls(
                [
                    ("DELETE FROM Audio_Asset WHERE file_hash = ?", (bad_upper_hash,)),
                    ("DELETE FROM Asset WHERE file_hash = ?", (bad_upper_hash,)),
                ]
            )

    def test_ingest_audio_with_non_alnum_and_long_extensions(self):
        """[Finding 2] Ingesting audio files with non-alphanumeric or >15-char extensions must succeed on both fresh and dedup re-ingest."""
        for fname in ("track.hi-res", "track.flac_backup", "track.superlongextension12345"):
            src = self._create_dummy_wav(os.path.join(self.test_db_dir, fname))
            res1 = self.dispatch("IngestAsset", {"source_path": src, "source_type": "local_import"})
            self.assertIn(
                res1.get("code"),
                (200, 201),
                f"Fresh IngestAsset failed for {fname}: {res1}",
            )
            # Dedup re-ingest of the same file with invalid extension must also succeed cleanly
            res2 = self.dispatch("IngestAsset", {"source_path": src, "source_type": "local_import"})
            self.assertIn(
                res2.get("code"),
                (200, 201),
                f"Dedup re-ingest IngestAsset failed for {fname}: {res2}",
            )


if __name__ == "__main__":
    unittest.main()
