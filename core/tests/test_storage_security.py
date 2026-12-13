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


if __name__ == "__main__":
    unittest.main()
