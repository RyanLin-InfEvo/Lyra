# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import contextlib
import os
import sqlite3
import struct
import tempfile
import unittest
import wave
from base_test_case import BaseLyraTestCase

class TestAssetController(BaseLyraTestCase):

    def test_asset_create_success(self):
        """Test successful Asset creation"""
        file_hash = "sha256-abc123xyz"
        mime_type = "audio/flac"
        asset_type = "audio"
        file_size = 1048576
        res = self.dispatch("CreateAsset", {
            "file_hash": file_hash,
            "mime_type": mime_type,
            "asset_type": asset_type,
            "file_size": file_size
        })
        
        self.assertResponseCode(res, 201)
        self.assertEqual(res["data"]["file_hash"], file_hash)

    def test_asset_create_missing_required(self):
        """Test missing required parameter file_hash"""
        res = self.dispatch("CreateAsset", {
            "mime_type": "audio/flac"
        })
        self.assertValidationError(res, expected_type="MissingParameter")

    def test_asset_get_success(self):
        """Test successful retrieval of an existing Asset"""
        file_hash = "sha256-get-test"
        res_create = self.dispatch("CreateAsset", {
            "file_hash": file_hash,
            "mime_type": "audio/mp3",
            "asset_type": "audio",
            "file_size": 2048
        })
        self.assertResponseCode(res_create, 201)

        res_get = self.dispatch("GetAsset", {"file_hash": file_hash})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["mime_type"], "audio/mp3")
        self.assertEqual(res_get["data"]["file_size"], 2048)

    def test_asset_get_not_found(self):
        """Test fetching a non-existent Asset"""
        res = self.dispatch("GetAsset", {"file_hash": "non-existent-hash"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AssetNotFound")

    def test_asset_update_success(self):
        """Test successful update of an existing Asset"""
        file_hash = "sha256-update-test"
        res_create = self.dispatch("CreateAsset", {
            "file_hash": file_hash,
            "mime_type": "audio/wav",
            "asset_type": "audio",
            "file_size": 4096
        })
        self.assertResponseCode(res_create, 201)

        res_update = self.dispatch("UpdateAsset", {
            "file_hash": file_hash,
            "mime_type": "audio/ogg",
            "file_size": 8192
        })
        self.assertResponseCode(res_update, 200)

        res_get = self.dispatch("GetAsset", {"file_hash": file_hash})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["mime_type"], "audio/ogg")
        self.assertEqual(res_get["data"]["file_size"], 8192)

    def test_asset_list_success(self):
        """Test listing Assets with offset/limit"""
        self.dispatch("CreateAsset", {"file_hash": "list-1", "mime_type": "text/plain", "asset_type": "text", "file_size": 100})
        self.dispatch("CreateAsset", {"file_hash": "list-2", "mime_type": "image/png", "asset_type": "image", "file_size": 200})

        res_list = self.dispatch("ListAssets", {"offset": 0, "limit": 10})
        self.assertResponseCode(res_list, 200)
        self.assertGreaterEqual(res_list["data"]["total"], 2)

    def test_asset_list_search_and_pagination(self):
        """Test search filter and pagination for listing Assets"""
        self.dispatch("CreateAsset", {"file_hash": "search-1", "mime_type": "audio/flac", "asset_type": "audio", "file_size": 300})
        self.dispatch("CreateAsset", {"file_hash": "search-2", "mime_type": "audio/mp3", "asset_type": "audio", "file_size": 400})
        self.dispatch("CreateAsset", {"file_hash": "search-3", "mime_type": "text/html", "asset_type": "document", "file_size": 500})

        # Test search by asset_type
        res = self.dispatch("ListAssets", {"offset": 0, "limit": 10, "search": "audio"})
        self.assertResponseCode(res, 200)
        self.assertGreaterEqual(res["data"]["total"], 2)
        hashes = [item["file_hash"] for item in res["data"]["items"]]
        self.assertIn("search-1", hashes)
        self.assertIn("search-2", hashes)

        # Test search by mime_type
        res = self.dispatch("ListAssets", {"offset": 0, "limit": 10, "search": "html"})
        self.assertResponseCode(res, 200)
        self.assertGreaterEqual(res["data"]["total"], 1)
        hashes = [item["file_hash"] for item in res["data"]["items"]]
        self.assertIn("search-3", hashes)

        # Test pagination
        res = self.dispatch("ListAssets", {"offset": 0, "limit": 1, "search": "html"})
        self.assertResponseCode(res, 200)
        self.assertEqual(len(res["data"]["items"]), 1)
        self.assertEqual(res["data"]["items"][0]["file_hash"], "search-3")

    def test_asset_validation_errors(self):
        """Test Asset validation with incorrect parameter types"""
        # file_size should be Integer, passing String
        res = self.dispatch("CreateAsset", {
            "file_hash": "val-1",
            "file_size": "not-an-integer"
        })
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_asset_update_non_existent(self):
        """Test updating a non-existent Asset"""
        res = self.dispatch("UpdateAsset", {
            "file_hash": "non-existent-hash",
            "mime_type": "audio/wav"
        })
        self.assertResponseCode(res, 500)
        self.assertEqual(res["error"]["type"], "DatabaseError")

    def test_asset_update_no_fields(self):
        """Test updating an Asset with no fields provided"""
        res = self.dispatch("UpdateAsset", {
            "file_hash": "some-hash"
        })
        self.assertValidationError(res, expected_type="InvalidValue")


class TestAssetReferenceCount(BaseLyraTestCase):

    def test_asset_reference_count_single_multi_orphan_and_pagination(self):
        """Test cross-table reference_count in ListAssets and GetAsset (orphan, single, multi, pagination)"""
        # 1. Orphan asset (no references)
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "ref-01-orphan",
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 100
        }), 201)

        # 2. Single Audio_Asset reference via CreateAsset(pcm_hash=...)
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "ref-02-audio-single",
            "pcm_hash": "pcm-ref-1",
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 200
        }), 201)

        # 3. Single Image reference
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "ref-03-image-single",
            "mime_type": "image/png",
            "asset_type": "image",
            "file_size": 300
        }), 201)

        # 4. Single Text reference
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "ref-04-text-single",
            "mime_type": "text/plain",
            "asset_type": "text",
            "file_size": 400
        }), 201)

        # 5. Multi-reference across Audio_Asset (2), Image (2), Text (1) => total 5
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "ref-05-cross-multi",
            "pcm_hash": "pcm-ref-1",
            "mime_type": "application/octet-stream",
            "asset_type": "mixed",
            "file_size": 500
        }), 201)
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "ref-05-cross-multi",
            "pcm_hash": "pcm-ref-2",
            "mime_type": "application/octet-stream",
            "asset_type": "mixed",
            "file_size": 500
        }), 201)

        # Insert Image and Text references directly into SQLite
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        with contextlib.closing(sqlite3.connect(db_path)) as conn:
            conn.execute("PRAGMA foreign_keys=ON;")
            conn.execute(
                "INSERT INTO Image (image_hash, file_hash, width, height) VALUES (?, ?, 512, 512)",
                ("img-single-1", "ref-03-image-single"),
            )
            conn.execute(
                "INSERT INTO Image (image_hash, file_hash, width, height) VALUES (?, ?, 256, 256)",
                ("img-multi-1", "ref-05-cross-multi"),
            )
            conn.execute(
                "INSERT INTO Image (image_hash, file_hash, width, height) VALUES (?, ?, 128, 128)",
                ("img-multi-2", "ref-05-cross-multi"),
            )
            conn.execute(
                "INSERT INTO Text (text_hash, file_hash, format) VALUES (?, ?, 'lrc')",
                ("txt-single-1", "ref-04-text-single"),
            )
            conn.execute(
                "INSERT INTO Text (text_hash, file_hash, format) VALUES (?, ?, 'txt')",
                ("txt-multi-1", "ref-05-cross-multi"),
            )
            conn.commit()

        expected_counts = {
            "ref-01-orphan": 0,
            "ref-02-audio-single": 1,
            "ref-03-image-single": 1,
            "ref-04-text-single": 1,
            "ref-05-cross-multi": 5,
        }

        # Verify GetAsset returns integer reference_count + backward-compatible fields
        for fh, expected_rc in expected_counts.items():
            res = self.dispatch("GetAsset", {"file_hash": fh})
            self.assertResponseCode(res, 200)
            data = res["data"]
            self.assertEqual(data["file_hash"], fh)
            self.assertIn("mime_type", data)
            self.assertIn("asset_type", data)
            self.assertIn("file_size", data)
            self.assertIn("created_at", data)
            self.assertIsInstance(data["reference_count"], int)
            self.assertEqual(data["reference_count"], expected_rc)

        # Verify ListAssets pagination (ORDER BY file_hash ASC, 2 per page)
        page1 = self.dispatch("ListAssets", {"offset": 0, "limit": 2})
        self.assertResponseCode(page1, 200)
        self.assertEqual(page1["data"]["total"], 5)
        self.assertEqual(
            [(it["file_hash"], it["reference_count"]) for it in page1["data"]["items"]],
            [("ref-01-orphan", 0), ("ref-02-audio-single", 1)],
        )

        page2 = self.dispatch("ListAssets", {"offset": 2, "limit": 2})
        self.assertResponseCode(page2, 200)
        self.assertEqual(page2["data"]["total"], 5)
        self.assertEqual(
            [(it["file_hash"], it["reference_count"]) for it in page2["data"]["items"]],
            [("ref-03-image-single", 1), ("ref-04-text-single", 1)],
        )

        page3 = self.dispatch("ListAssets", {"offset": 4, "limit": 2})
        self.assertResponseCode(page3, 200)
        self.assertEqual(page3["data"]["total"], 5)
        self.assertEqual(
            [(it["file_hash"], it["reference_count"]) for it in page3["data"]["items"]],
            [("ref-05-cross-multi", 5)],
        )

        # Verify ListAssets with search filter preserves accurate reference_count
        search_res = self.dispatch("ListAssets", {"offset": 0, "limit": 10, "search": "audio"})
        self.assertResponseCode(search_res, 200)
        self.assertEqual(search_res["data"]["total"], 2)
        self.assertEqual(
            [(it["file_hash"], it["reference_count"]) for it in search_res["data"]["items"]],
            [("ref-01-orphan", 0), ("ref-02-audio-single", 1)],
        )

        # Verify GetAudio and GetAudioVersions embed accurate reference_count on linked assets
        audio_res = self.dispatch("GetAudio", {"pcm_hash": "pcm-ref-1"})
        self.assertResponseCode(audio_res, 200)
        self.assertEqual(
            [(it["file_hash"], it["reference_count"]) for it in audio_res["data"]["assets"]],
            [("ref-02-audio-single", 1), ("ref-05-cross-multi", 5)],
        )

        versions_res = self.dispatch("GetAudioVersions", {"pcm_hash": "pcm-ref-1"})
        self.assertResponseCode(versions_res, 200)
        self.assertEqual(len(versions_res["data"]), 1)
        self.assertEqual(
            [(it["file_hash"], it["reference_count"]) for it in versions_res["data"][0]["assets"]],
            [("ref-02-audio-single", 1), ("ref-05-cross-multi", 5)],
        )

    def test_ingest_asset_fresh_and_idempotent_reference_count(self):
        """Fresh IngestAsset and deduplicated re-ingest must both emit reference_count == 1"""
        with tempfile.TemporaryDirectory() as tmpdir:
            wav_path = os.path.join(tmpdir, "refcount_tone.wav")
            with wave.open(wav_path, "wb") as wf:
                wf.setnchannels(1)
                wf.setsampwidth(2)
                wf.setframerate(44100)
                wf.writeframes(struct.pack("<" + "h" * 4410, *([1000] * 4410)))

            first = self.dispatch("IngestAsset", {"source_path": wav_path})
            self.assertResponseCode(first, 200)
            self.assertEqual(first["data"]["asset"]["reference_count"], 1)
            self.assertTrue(first["data"]["asset"]["created_at"])

            second = self.dispatch("IngestAsset", {"source_path": wav_path})
            self.assertResponseCode(second, 200)
            self.assertEqual(second["data"]["asset"]["reference_count"], 1)
            self.assertEqual(second["data"]["asset"]["created_at"], first["data"]["asset"]["created_at"])
