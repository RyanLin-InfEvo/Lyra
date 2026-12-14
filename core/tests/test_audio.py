# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import shutil
import sqlite3
import subprocess
import sys
import time
import unittest
import uuid
from base_test_case import BaseLyraTestCase

class TestAudioController(BaseLyraTestCase):

    def test_audio_get_without_assets(self):
        """Test GetAudio returns empty assets array when no assets are linked"""
        pcm_hash = "pcm-no-assets"
        res_create = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 90,
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_create, 201)

        res_get = self.dispatch("GetAudio", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["assets"], [])

    def test_audio_get_with_single_asset(self):
        """Test GetAudio returns single linked asset with matching fields"""
        pcm_hash = "pcm-single-asset"
        file_hash = "file-hash-single"
        mime_type = "audio/flac"
        asset_type = "audio"
        file_size = 1048576

        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 95,
            "bit_depth": 24,
            "sample_rate": 48000,
            "channels": 2,
            "duration": 180.0
        })
        self.assertResponseCode(res_audio, 201)

        res_asset = self.dispatch("CreateAsset", {
            "file_hash": file_hash,
            "pcm_hash": pcm_hash,
            "mime_type": mime_type,
            "asset_type": asset_type,
            "file_size": file_size
        })
        self.assertResponseCode(res_asset, 201)

        res_get = self.dispatch("GetAudio", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res_get, 200)
        assets = res_get["data"]["assets"]
        self.assertEqual(len(assets), 1)
        self.assertEqual(assets[0]["file_hash"], file_hash)
        self.assertEqual(assets[0]["mime_type"], mime_type)
        self.assertEqual(assets[0]["asset_type"], asset_type)
        self.assertEqual(assets[0]["file_size"], file_size)

    def test_audio_get_with_multiple_assets(self):
        """Test GetAudio returns multiple linked assets with matching file hashes"""
        pcm_hash = "pcm-multi-assets"
        file_hash_1 = "file-hash-multi-1"
        file_hash_2 = "file-hash-multi-2"

        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 88,
            "sample_rate": 44100
        })
        self.assertResponseCode(res_audio, 201)

        res_asset_1 = self.dispatch("CreateAsset", {
            "file_hash": file_hash_1,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 204800
        })
        self.assertResponseCode(res_asset_1, 201)

        res_asset_2 = self.dispatch("CreateAsset", {
            "file_hash": file_hash_2,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/mp3",
            "asset_type": "audio",
            "file_size": 51200
        })
        self.assertResponseCode(res_asset_2, 201)

        res_get = self.dispatch("GetAudio", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res_get, 200)
        assets = res_get["data"]["assets"]
        self.assertEqual(len(assets), 2)
        asset_hashes = [a["file_hash"] for a in assets]
        self.assertIn(file_hash_1, asset_hashes)
        self.assertIn(file_hash_2, asset_hashes)

    def test_audio_create_success(self):
        """Test successful Audio creation"""
        pcm_hash = "pcm-abc123xyz"
        res = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 95,
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 180.5,
            "integrated_loudness": -14.2,
            "true_peak": -1.0
        })
        
        self.assertResponseCode(res, 201)
        self.assertEqual(res["data"]["pcm_hash"], pcm_hash)

    def test_audio_create_missing_required(self):
        """Test missing required parameter pcm_hash"""
        res = self.dispatch("CreateAudio", {
            "quality_score": 90
        })
        self.assertValidationError(res, expected_type="MissingParameter")

    def test_audio_get_success(self):
        """Test successful retrieval of an existing Audio"""
        pcm_hash = "pcm-get-test"
        res_create = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 80,
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 6,
            "duration": 320.0,
            "integrated_loudness": -18.0,
            "true_peak": -2.5
        })
        self.assertResponseCode(res_create, 201)

        res_get = self.dispatch("GetAudio", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["sample_rate"], 96000)
        self.assertEqual(res_get["data"]["duration"], 320.0)

    def test_audio_get_not_found(self):
        """Test fetching a non-existent Audio"""
        res = self.dispatch("GetAudio", {"pcm_hash": "non-existent-pcm"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

    def test_audio_update_success(self):
        """Test successful update of an existing Audio"""
        pcm_hash = "pcm-update-test"
        res_create = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 75,
            "bit_depth": 16,
            "sample_rate": 48000,
            "channels": 2,
            "duration": 120.0
        })
        self.assertResponseCode(res_create, 201)

        res_update = self.dispatch("UpdateAudio", {
            "pcm_hash": pcm_hash,
            "quality_score": 85,
            "duration": 125.5
        })
        self.assertResponseCode(res_update, 200)

        res_get = self.dispatch("GetAudio", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["quality_score"], 85)
        self.assertEqual(res_get["data"]["duration"], 125.5)

    def test_audio_list_success(self):
        """Test listing Audio with offset/limit"""
        self.dispatch("CreateAudio", {"pcm_hash": "pcm-list-1", "sample_rate": 44100})
        self.dispatch("CreateAudio", {"pcm_hash": "pcm-list-2", "sample_rate": 48000})

        res_list = self.dispatch("ListAudio", {"offset": 0, "limit": 10})
        self.assertResponseCode(res_list, 200)
        self.assertGreaterEqual(res_list["data"]["total"], 2)

    def test_audio_list_search_and_pagination(self):
        """Test search filter and pagination for listing Audio"""
        # Create parent audio
        self.dispatch("CreateAudio", {"pcm_hash": "parent-audio", "sample_rate": 44100})
        # Create child audios
        self.dispatch("CreateAudio", {"pcm_hash": "child-1", "parent_hash": "parent-audio", "sample_rate": 44100})
        self.dispatch("CreateAudio", {"pcm_hash": "child-2", "parent_hash": "parent-audio", "sample_rate": 48000})
        self.dispatch("CreateAudio", {"pcm_hash": "other-audio", "sample_rate": 96000})

        # Test search by parent_hash
        res = self.dispatch("ListAudio", {"offset": 0, "limit": 10, "search": "parent-audio"})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["total"], 2)
        self.assertEqual(res["data"]["items"][0]["pcm_hash"], "child-1")
        self.assertEqual(res["data"]["items"][1]["pcm_hash"], "child-2")

        # Test pagination
        res = self.dispatch("ListAudio", {"offset": 1, "limit": 1, "search": "parent-audio"})
        self.assertResponseCode(res, 200)
        self.assertEqual(len(res["data"]["items"]), 1)
        self.assertEqual(res["data"]["items"][0]["pcm_hash"], "child-2")

    def test_audio_foreign_key_violation(self):
        """Test CreateAudio returns 404 AudioNotFound when parent_hash does not exist"""
        res = self.dispatch("CreateAudio", {
            "pcm_hash": "child-orphan",
            "parent_hash": "non-existent-parent"
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

    def test_audio_validation_errors(self):
        """Test Audio validation with incorrect parameter types"""
        # duration should be number, passing string
        res = self.dispatch("CreateAudio", {
            "pcm_hash": "val-audio-1",
            "duration": "not-a-number"
        })
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_audio_update_non_existent(self):
        """Test updating a non-existent Audio"""
        res = self.dispatch("UpdateAudio", {
            "pcm_hash": "non-existent-pcm",
            "quality_score": 90
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

    def test_audio_update_no_fields(self):
        """Test updating an Audio with no fields provided"""
        res = self.dispatch("UpdateAudio", {
            "pcm_hash": "some-pcm"
        })
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_compare_versions_with_pcm_hashes(self):
        """Test Case 1: Hi-Res FLAC (24bit/96kHz, stereo, lossless, size=52428800) and MP3 (16bit/44.1kHz, stereo, duration=180s, size=7200000 -> 320kbps)"""
        # Create Audio 1: Lossless Hi-Res FLAC 24-bit 96kHz
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-flac-24-96",
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-flac",
            "pcm_hash": "pcm-flac-24-96",
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 52428800
        })

        # Create Audio 2: High quality MP3 16-bit 44.1kHz (320kbps)
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-mp3-320",
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-mp3-320",
            "pcm_hash": "pcm-mp3-320",
            "mime_type": "audio/mpeg",
            "asset_type": "audio",
            "file_size": 7200000  # 7,200,000 * 8 / 180 = 320,000 bps
        })

        # Create Audio 3: Medium quality MP3 16-bit 44.1kHz (128kbps)
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-mp3-128",
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-mp3-128",
            "pcm_hash": "pcm-mp3-128",
            "mime_type": "audio/mp3",
            "asset_type": "audio",
            "file_size": 2880000  # 2,880,000 * 8 / 180 = 128,000 bps
        })

        res = self.dispatch("audio.compare_versions", {
            "pcm_hashes": ["pcm-mp3-128", "pcm-flac-24-96", "pcm-mp3-320"]
        })
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["recommended_master"], "pcm-flac-24-96")
        versions = data["versions"]
        self.assertEqual(len(versions), 3)

        # 1st: FLAC
        self.assertEqual(versions[0]["pcm_hash"], "pcm-flac-24-96")
        self.assertEqual(versions[0]["format"], "FLAC 24-bit / 96kHz")
        self.assertEqual(versions[0]["quality_score"], 97)
        self.assertTrue(versions[0]["is_lossless"])
        self.assertEqual(versions[0]["file_size"], 52428800)
        self.assertTrue(versions[0]["is_master"])

        # 2nd: MP3 320k
        self.assertEqual(versions[1]["pcm_hash"], "pcm-mp3-320")
        self.assertEqual(versions[1]["format"], "MP3 16-bit / 44.1kHz")
        self.assertEqual(versions[1]["quality_score"], 68)
        self.assertFalse(versions[1]["is_lossless"])
        self.assertEqual(versions[1]["file_size"], 7200000)
        self.assertFalse(versions[1]["is_master"])

        # 3rd: MP3 128k
        self.assertEqual(versions[2]["pcm_hash"], "pcm-mp3-128")
        self.assertEqual(versions[2]["format"], "MP3 16-bit / 44.1kHz")
        self.assertEqual(versions[2]["quality_score"], 48)
        self.assertFalse(versions[2]["is_lossless"])
        self.assertEqual(versions[2]["file_size"], 2880000)
        self.assertFalse(versions[2]["is_master"])

    def test_compare_versions_with_track_id(self):
        """Test Case 2: Comparison via track_id (parent-child relationship in Audio table)"""
        root_pcm = self.valid_pcm_hash("pcm-track-root")
        child_pcm = self.valid_pcm_hash("pcm-track-child")

        # Create root audio and child audio
        self.dispatch("CreateAudio", {
            "pcm_hash": root_pcm,
            "bit_depth": 24,
            "sample_rate": 192000,
            "channels": 2,
            "duration": 240.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-root-wav",
            "pcm_hash": root_pcm,
            "mime_type": "audio/x-wav",
            "asset_type": "audio",
            "file_size": 90000000
        })

        self.dispatch("CreateAudio", {
            "pcm_hash": child_pcm,
            "parent_hash": root_pcm,
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 240.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-child-aac",
            "pcm_hash": child_pcm,
            "mime_type": "audio/aac",
            "asset_type": "audio",
            "file_size": 7680000  # 256kbps
        })

        # Create Track linking to child audio
        res_track = self.dispatch("CreateTrack", {
            "title": "Masterpiece",
            "pcm_hash": child_pcm
        })
        self.assertResponseCode(res_track, 201)
        track_id = res_track["data"]["id"]

        # Call compare_versions using track_id
        res = self.dispatch("audio.compare_versions", {
            "track_id": track_id
        })
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["recommended_master"], root_pcm)
        self.assertEqual(len(data["versions"]), 2)
        self.assertEqual(data["versions"][0]["pcm_hash"], root_pcm)
        self.assertEqual(data["versions"][0]["format"], "WAV 24-bit / 192kHz")
        self.assertTrue(data["versions"][0]["is_master"])
        self.assertEqual(data["versions"][1]["pcm_hash"], child_pcm)
        self.assertEqual(data["versions"][1]["format"], "AAC 16-bit / 44.1kHz")
        self.assertFalse(data["versions"][1]["is_master"])

    def test_compare_versions_with_dangling_parent_auto_healing(self):
        """Test audio.compare_versions with dangling parent_hash triggers auto-healing"""
        dangling_pcm = self.valid_pcm_hash("pcm-track-dangling")
        self.assertResponseCode(self.dispatch("CreateAudio", {
            "pcm_hash": dangling_pcm,
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 120.0
        }), 201)
        self.execute_raw_sqls([
            ("PRAGMA foreign_keys = OFF;", ()),
            ("UPDATE Audio SET parent_hash = ? WHERE pcm_hash = ?;", ("non-existent-master-hash", dangling_pcm)),
            ("PRAGMA foreign_keys = ON;", ()),
        ])
        self.dispatch("CreateAsset", {
            "file_hash": "file-dangling-wav",
            "pcm_hash": dangling_pcm,
            "mime_type": "audio/x-wav",
            "asset_type": "audio",
            "file_size": 20000000
        })

        res_track = self.dispatch("CreateTrack", {
            "title": "Dangling Track",
            "pcm_hash": dangling_pcm
        })
        self.assertResponseCode(res_track, 201)
        track_id = res_track["data"]["id"]

        res = self.dispatch("audio.compare_versions", {
            "track_id": track_id
        })
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["recommended_master"], dangling_pcm)
        self.assertEqual(len(data["versions"]), 1)
        self.assertEqual(data["versions"][0]["pcm_hash"], dangling_pcm)

        res_audio = self.dispatch("GetAudio", {"pcm_hash": dangling_pcm})
        self.assertResponseCode(res_audio, 200)
        self.assertEqual(res_audio["data"]["parent_hash"], "")

    def test_compare_versions_sorting_tie_breaking(self):
        """Test Case 5: Tie breaking (equal score -> lossless wins; equal score & both lossy/lossless -> larger file size wins)"""
        # Part A: Equal score where lossless wins (Score 71: lossless 8-bit mono FLAC vs lossy 24-bit stereo MP3 256k)
        # Lossless: bit_depth=8 (8) + sample_rate=48k (16) + lossless (45) + channels=1 (2) = 71
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-tie-lossless-71",
            "bit_depth": 8,
            "sample_rate": 48000,
            "channels": 1,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-tie-lossless-71",
            "pcm_hash": "pcm-tie-lossless-71",
            "mime_type": "audio/flac",
            "file_size": 5000000
        })

        # Lossy: bit_depth=24 (25) + sample_rate=48k (16) + 256kbps (25) + channels=2 (5) = 71
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-tie-lossy-71",
            "bit_depth": 24,
            "sample_rate": 48000,
            "channels": 2,
            "duration": 100.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-tie-lossy-71",
            "pcm_hash": "pcm-tie-lossy-71",
            "mime_type": "audio/mp3",
            "file_size": 3200000  # 3,200,000 * 8 / 100 = 256,000 bps
        })

        # Part B: Equal score & both lossy -> larger file size wins (MP3 320k 7.5MB vs 7.2MB, Score 68)
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-tie-lossy-small",
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-tie-lossy-small",
            "pcm_hash": "pcm-tie-lossy-small",
            "mime_type": "audio/mpeg",
            "file_size": 7200000
        })

        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-tie-lossy-large",
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-tie-lossy-large",
            "pcm_hash": "pcm-tie-lossy-large",
            "mime_type": "audio/mpeg",
            "file_size": 7500000
        })

        # Part C: Equal score & both lossless -> larger file size wins (FLAC 97 score, 50MB vs 52.4MB)
        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-tie-lossless-small",
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-tie-lossless-small",
            "pcm_hash": "pcm-tie-lossless-small",
            "mime_type": "audio/flac",
            "file_size": 50000000
        })

        self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-tie-lossless-large",
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 180.0
        })
        self.dispatch("CreateAsset", {
            "file_hash": "file-tie-lossless-large",
            "pcm_hash": "pcm-tie-lossless-large",
            "mime_type": "audio/flac",
            "file_size": 52428800
        })

        # Test A: Equal score (71) -> Lossless wins over Lossy
        res_a = self.dispatch("audio.compare_versions", {
            "pcm_hashes": ["pcm-tie-lossy-71", "pcm-tie-lossless-71"]
        })
        self.assertResponseCode(res_a, 200)
        v_a = res_a["data"]["versions"]
        self.assertEqual(v_a[0]["quality_score"], 71)
        self.assertEqual(v_a[1]["quality_score"], 71)
        self.assertEqual(v_a[0]["pcm_hash"], "pcm-tie-lossless-71")
        self.assertTrue(v_a[0]["is_lossless"])
        self.assertEqual(v_a[1]["pcm_hash"], "pcm-tie-lossy-71")
        self.assertFalse(v_a[1]["is_lossless"])

        # Test B: Equal score & both lossy -> Larger file size wins
        res_b = self.dispatch("audio.compare_versions", {
            "pcm_hashes": ["pcm-tie-lossy-small", "pcm-tie-lossy-large"]
        })
        self.assertResponseCode(res_b, 200)
        v_b = res_b["data"]["versions"]
        self.assertEqual(v_b[0]["pcm_hash"], "pcm-tie-lossy-large")
        self.assertEqual(v_b[1]["pcm_hash"], "pcm-tie-lossy-small")

        # Test C: Equal score & both lossless -> Larger file size wins
        res_c = self.dispatch("audio.compare_versions", {
            "pcm_hashes": ["pcm-tie-lossless-small", "pcm-tie-lossless-large"]
        })
        self.assertResponseCode(res_c, 200)
        v_c = res_c["data"]["versions"]
        self.assertEqual(v_c[0]["pcm_hash"], "pcm-tie-lossless-large")
        self.assertEqual(v_c[1]["pcm_hash"], "pcm-tie-lossless-small")

    def test_compare_versions_errors(self):
        """Test all error cases for audio.compare_versions"""
        # 1. Missing both parameters
        res = self.dispatch("audio.compare_versions", {})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 2. Empty track_id
        res = self.dispatch("audio.compare_versions", {"track_id": ""})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 3. Invalid track_id type
        res = self.dispatch("audio.compare_versions", {"track_id": 12345})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # 4. Non-existent track_id
        res = self.dispatch("audio.compare_versions", {"track_id": "00000000-0000-0000-0000-000000000000"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "TrackNotFound")

        # 5. Track has non-existent audio (seeded directly bypassing fk_Track_Audio to verify legacy/corrupt DB handling)
        no_audio_track_id = str(uuid.uuid4())
        self.execute_raw_sqls([
            ("PRAGMA foreign_keys = OFF;", ()),
            ("INSERT INTO Entity (id, entity_type) VALUES (?, 'track');", (no_audio_track_id,)),
            ("INSERT INTO Track (id, pcm_hash, title) VALUES (?, ?, ?);", (no_audio_track_id, self.valid_pcm_hash("pcm-non-existent-track-audio"), "No Audio Track")),
            ("PRAGMA foreign_keys = ON;", ()),
        ])

        res = self.dispatch("audio.compare_versions", {"track_id": no_audio_track_id})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

        # 6. Empty pcm_hashes list
        res = self.dispatch("audio.compare_versions", {"pcm_hashes": []})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 7. Invalid pcm_hashes type
        res = self.dispatch("audio.compare_versions", {"pcm_hashes": "not-a-list"})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # 8. Non-string in pcm_hashes
        res = self.dispatch("audio.compare_versions", {"pcm_hashes": ["valid", 123]})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # 9. Non-existent pcm_hash
        res = self.dispatch("audio.compare_versions", {"pcm_hashes": ["non-existent-hash"]})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

    def _generate_wav_file(self, filename="sample.wav", duration=1.0, freq=440.0):
        filepath = os.path.abspath(os.path.join(self.test_db_dir, filename))
        subprocess.run([
            "ffmpeg", "-y", "-v", "error", "-f", "lavfi",
            "-i", f"sine=frequency={freq}:duration={duration}",
            "-c:a", "pcm_s16le", filepath
        ], check=True)
        return filepath

    def test_get_waveform_via_track_id(self):
        """Test audio.get_waveform using track_id with default points (300)"""
        wav_path = self._generate_wav_file("track_waveform.wav", 1.5)
        res_ingest = self.dispatch("IngestAsset", {"source_path": wav_path})
        self.assertResponseCode(res_ingest, 200)
        pcm_hash = res_ingest["data"]["audio"]["pcm_hash"]

        res_track = self.dispatch("CreateTrack", {
            "title": "Track with Waveform",
            "pcm_hash": pcm_hash
        })
        self.assertResponseCode(res_track, 201)
        track_id = res_track["data"]["id"]

        res_wf = self.dispatch("audio.get_waveform", {"track_id": track_id})
        self.assertResponseCode(res_wf, 200)
        data = res_wf["data"]
        self.assertEqual(data["pcm_hash"], pcm_hash)
        self.assertEqual(data["points"], 300)
        self.assertEqual(len(data["peaks"]), 300)
        self.assertEqual(len(data["rms"]), 300)

        for min_val, max_val in data["peaks"]:
            self.assertLessEqual(min_val, 0.0)
            self.assertGreaterEqual(max_val, 0.0)
            self.assertGreaterEqual(min_val, -1.0)
            self.assertLessEqual(max_val, 1.0)

        for rms_val in data["rms"]:
            self.assertGreaterEqual(rms_val, 0.0)
            self.assertLessEqual(rms_val, 1.0)

    def test_get_waveform_via_pcm_hash_custom_points(self):
        """Test audio.get_waveform using pcm_hash and custom points (500)"""
        wav_path = self._generate_wav_file("hash_waveform.wav", 1.0)
        res_ingest = self.dispatch("IngestAsset", {"source_path": wav_path})
        self.assertResponseCode(res_ingest, 200)
        pcm_hash = res_ingest["data"]["audio"]["pcm_hash"]

        res_wf = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash, "points": 500})
        self.assertResponseCode(res_wf, 200)
        data = res_wf["data"]
        self.assertEqual(data["pcm_hash"], pcm_hash)
        self.assertEqual(data["points"], 500)
        self.assertEqual(len(data["peaks"]), 500)
        self.assertEqual(len(data["rms"]), 500)

    def test_get_waveform_points_boundary_values(self):
        """Test audio.get_waveform boundary values for points (30, 1200)"""
        wav_path = self._generate_wav_file("boundary_waveform.wav", 1.0)
        res_ingest = self.dispatch("IngestAsset", {"source_path": wav_path})
        self.assertResponseCode(res_ingest, 200)
        pcm_hash = res_ingest["data"]["audio"]["pcm_hash"]

        # Lower boundary (30)
        res_min = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash, "points": 30})
        self.assertResponseCode(res_min, 200)
        self.assertEqual(res_min["data"]["points"], 30)
        self.assertEqual(len(res_min["data"]["peaks"]), 30)
        self.assertEqual(len(res_min["data"]["rms"]), 30)

        # Upper boundary (1200)
        res_max = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash, "points": 1200})
        self.assertResponseCode(res_max, 200)
        self.assertEqual(res_max["data"]["points"], 1200)
        self.assertEqual(len(res_max["data"]["peaks"]), 1200)
        self.assertEqual(len(res_max["data"]["rms"]), 1200)

    def test_get_waveform_cache_acceleration(self):
        """Test waveform cache creation and cache hit performance acceleration"""
        wav_path = self._generate_wav_file("cached_waveform.wav", 2.0)
        set_fast = self.dispatch("system.set_config", {"ingestion": {"mode": "fast"}})
        self.assertResponseCode(set_fast, 200)
        try:
            res_ingest = self.dispatch("IngestAsset", {"source_path": wav_path})
            self.assertResponseCode(res_ingest, 200)
            pcm_hash = res_ingest["data"]["audio"]["pcm_hash"]

            cache_file = os.path.join(self.test_db_dir, ".cache", "waveforms", f"{pcm_hash}.bin")
            self.assertFalse(os.path.exists(cache_file))

            # First call: computes and creates binary cache
            res_1 = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash})
            self.assertResponseCode(res_1, 200)

            self.assertTrue(os.path.exists(cache_file))
            # 16 bytes header + 1000 points * 12 bytes = 12016 bytes
            self.assertEqual(os.path.getsize(cache_file), 12016)

            # Second call: cache hit
            res_2 = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash})
            self.assertResponseCode(res_2, 200)

            self.assertEqual(res_1["data"]["peaks"], res_2["data"]["peaks"])
            self.assertEqual(res_1["data"]["rms"], res_2["data"]["rms"])
        finally:
            self.dispatch("system.set_config", {"ingestion": {"mode": "full"}})

    def test_get_waveform_cache_corruption_self_healing(self):
        """Test that corrupted cache file is detected, removed, and self-healed"""
        wav_path = self._generate_wav_file("corrupt_heal_waveform.wav", 1.0)
        res_ingest = self.dispatch("IngestAsset", {"source_path": wav_path})
        self.assertResponseCode(res_ingest, 200)
        pcm_hash = res_ingest["data"]["audio"]["pcm_hash"]

        cache_dir = os.path.join(self.test_db_dir, ".cache", "waveforms")
        os.makedirs(cache_dir, exist_ok=True)
        cache_file = os.path.join(cache_dir, f"{pcm_hash}.bin")

        # Write corrupted garbage bytes
        with open(cache_file, "wb") as f:
            f.write(b"INVALID_HEADER_GARBAGE_DATA_12345678")

        # API call should detect corrupt cache, remove it, recompute from audio file, and restore cache
        res = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["pcm_hash"], pcm_hash)
        self.assertEqual(res["data"]["points"], 300)

        # Verify cache file was self-healed and has valid size
        self.assertTrue(os.path.exists(cache_file))
        self.assertEqual(os.path.getsize(cache_file), 12016)

        # Verify header is now valid LWAV
        with open(cache_file, "rb") as f:
            magic = f.read(4)
            self.assertEqual(magic, b"LWAV")

    def test_get_waveform_errors(self):
        """Test all error cases for audio.get_waveform"""
        # 1. Missing parameter
        res = self.dispatch("audio.get_waveform", {})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 2. Empty track_id
        res = self.dispatch("audio.get_waveform", {"track_id": ""})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 3. Invalid track_id type
        res = self.dispatch("audio.get_waveform", {"track_id": 12345})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # 4. Non-existent track_id
        res = self.dispatch("audio.get_waveform", {"track_id": "00000000-0000-0000-0000-000000000000"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "TrackNotFound")

        # 5. Track has non-existent audio (seeded directly bypassing fk_Track_Audio to verify legacy/corrupt DB handling)
        no_audio_track_id = str(uuid.uuid4())
        self.execute_raw_sqls([
            ("PRAGMA foreign_keys = OFF;", ()),
            ("INSERT INTO Entity (id, entity_type) VALUES (?, 'track');", (no_audio_track_id,)),
            ("INSERT INTO Track (id, pcm_hash, title) VALUES (?, ?, ?);", (no_audio_track_id, self.valid_pcm_hash("pcm-non-existent-track-audio-wf"), "Track No Audio")),
            ("PRAGMA foreign_keys = ON;", ()),
        ])

        res = self.dispatch("audio.get_waveform", {"track_id": no_audio_track_id})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

        # 6. Empty pcm_hash
        res = self.dispatch("audio.get_waveform", {"pcm_hash": ""})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 7. Invalid pcm_hash type
        res = self.dispatch("audio.get_waveform", {"pcm_hash": True})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # 8. Non-existent pcm_hash
        res = self.dispatch("audio.get_waveform", {"pcm_hash": "non-existent-pcm-hash"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

        # 8b. Non-existent pcm_hash embedding "Track not found: " still maps to AudioNotFound
        res = self.dispatch("audio.get_waveform", {"pcm_hash": "Track not found: probe"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AudioNotFound")

        # 9. Audio exists but has no linked assets
        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-audio-no-assets",
            "quality_score": 80,
            "sample_rate": 44100
        })
        self.assertResponseCode(res_audio, 201)

        res = self.dispatch("audio.get_waveform", {"pcm_hash": "pcm-audio-no-assets"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AssetNotFound")

        # 10. Audio and Asset exist in DB, but file is missing on disk
        res_audio_2 = self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-audio-missing-file",
            "quality_score": 80,
            "sample_rate": 44100
        })
        self.assertResponseCode(res_audio_2, 201)
        res_asset_2 = self.dispatch("CreateAsset", {
            "file_hash": self.valid_pcm_hash("file-missing-on-disk"),
            "pcm_hash": "pcm-audio-missing-file",
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 1000
        })
        self.assertResponseCode(res_asset_2, 201)

        res = self.dispatch("audio.get_waveform", {"pcm_hash": "pcm-audio-missing-file"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AssetNotFound")

        # 10b. Corrupt CAS file maps WaveformError to 404 NotFound
        corrupt_hash = "9999888877776666555544443333222211110000aaaabbbbccccddddeeeeffff"
        cas_dir = os.path.join(self.test_db_dir, "objects", corrupt_hash[:2], corrupt_hash[2:4])
        os.makedirs(cas_dir, exist_ok=True)
        with open(os.path.join(cas_dir, f"{corrupt_hash}.wav"), "wb") as f:
            f.write(b"corrupt-audio-payload")
        res_audio_corrupt = self.dispatch("CreateAudio", {
            "pcm_hash": "pcm-audio-corrupt-wf",
            "quality_score": 80,
            "sample_rate": 44100
        })
        self.assertResponseCode(res_audio_corrupt, 201)
        res_asset_corrupt = self.dispatch("CreateAsset", {
            "file_hash": corrupt_hash,
            "pcm_hash": "pcm-audio-corrupt-wf",
            "mime_type": "audio/wav",
            "asset_type": "audio",
            "file_size": 21
        })
        self.assertResponseCode(res_asset_corrupt, 201)
        res = self.dispatch("audio.get_waveform", {"pcm_hash": "pcm-audio-corrupt-wf"})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "NotFound")
        self.assertTrue(res["error"]["message"].startswith("Failed to compute waveform: "))

        # 11. Valid audio ingested, but invalid points type / range
        wav_path = self._generate_wav_file("valid_for_err.wav", 1.0)
        res_ingest = self.dispatch("IngestAsset", {"source_path": wav_path})
        self.assertResponseCode(res_ingest, 200)
        valid_pcm = res_ingest["data"]["audio"]["pcm_hash"]

        # Invalid points type (string)
        res = self.dispatch("audio.get_waveform", {"pcm_hash": valid_pcm, "points": "three_hundred"})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # Invalid points type (float)
        res = self.dispatch("audio.get_waveform", {"pcm_hash": valid_pcm, "points": 300.5})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # Out of range (points < 30)
        res = self.dispatch("audio.get_waveform", {"pcm_hash": valid_pcm, "points": 29})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "OutOfRange")

        # Out of range (points > 1200)
        res = self.dispatch("audio.get_waveform", {"pcm_hash": valid_pcm, "points": 1201})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "OutOfRange")

    def test_audio_list_devices(self):
        """Test enumerating audio output devices via audio.list_devices"""
        res = self.dispatch("audio.list_devices", {})
        self.assertResponseCode(res, 200)
        self.assertIn("devices", res["data"])
        self.assertIn("current_device_id", res["data"])
        self.assertIsInstance(res["data"]["devices"], list)
        self.assertGreaterEqual(len(res["data"]["devices"]), 1)

        # Check first device structure
        dev = res["data"]["devices"][0]
        self.assertIn("id", dev)
        self.assertIn("name", dev)
        self.assertIn("is_default", dev)
        self.assertIn("min_channels", dev)
        self.assertIn("max_channels", dev)
        self.assertIn("min_sample_rate", dev)
        self.assertIn("max_sample_rate", dev)

    def test_audio_set_output_device_success(self):
        """Test setting output device via audio.set_output_device"""
        # Set to default device
        res = self.dispatch("audio.set_output_device", {"device_id": "default"})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["device_id"], "default")
        self.assertTrue(res["data"]["success"])

        # Verify state reflects current device
        state_res = self.dispatch("audio.get_state", {})
        self.assertResponseCode(state_res, 200)
        self.assertEqual(state_res["data"]["device_id"], "default")

    def test_audio_set_output_device_errors(self):
        """Test setting output device with missing or invalid parameters"""
        # Missing device_id
        res = self.dispatch("audio.set_output_device", {})
        self.assertValidationError(res, expected_type="MissingParameter")

        # Invalid type
        res = self.dispatch("audio.set_output_device", {"device_id": 12345})
        self.assertValidationError(res, expected_type="InvalidValue")

        # Empty string: verify symmetry between audio.set_output_device and system.set_config
        res = self.dispatch("audio.set_output_device", {"device_id": ""})
        self.assertValidationError(res, expected_type="InvalidValue", expected_message_content="empty")

        cfg_res = self.dispatch("system.set_config", {"audio": {"output_device_id": ""}})
        self.assertValidationError(cfg_res, expected_type="InvalidValue", expected_message_content="cannot be empty")

        # Non-hex non-default device id
        res = self.dispatch("audio.set_output_device", {"device_id": "invalid-device-id"})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

    def test_audio_queue_next_with_file_path(self):
        """Test preloading next track via file_path and verifying get_state"""
        wav1 = self._generate_wav_file("queue_track1.wav", 10.0, freq=440.0)
        wav2 = self._generate_wav_file("queue_track2.wav", 10.0, freq=880.0)

        # Play track 1
        res_play = self.dispatch("audio.play", {"file_path": wav1})
        self.assertResponseCode(res_play, 200)

        # Queue track 2
        res_queue = self.dispatch("audio.queue_next", {"file_path": wav2})
        self.assertResponseCode(res_queue, 200)
        self.assertEqual(res_queue["data"]["next_file_path"], wav2)
        self.assertTrue(res_queue["data"]["queued"])

        # Check state contains next_file_path
        res_state = self.dispatch("audio.get_state", {})
        self.assertResponseCode(res_state, 200)
        self.assertEqual(res_state["data"]["next_file_path"], wav2)

        self.dispatch("audio.stop", {})

    def test_audio_queue_next_with_track_id(self):
        """Test preloading next track via track_id and verifying resolution"""
        wav1 = self._generate_wav_file("queue_track_initial.wav", 10.0, freq=330.0)
        self.dispatch("audio.play", {"file_path": wav1})

        wav = self._generate_wav_file("queue_track_id.wav", 10.0, freq=550.0)
        res_import = self.dispatch("ImportTrack", {"source_path": wav})
        self.assertResponseCode(res_import, 200)
        track_id = res_import["data"]["track_id"]

        # Queue track by track_id
        res_queue = self.dispatch("audio.queue_next", {"track_id": track_id})
        self.assertResponseCode(res_queue, 200)
        self.assertTrue(res_queue["data"]["queued"])
        self.assertTrue(len(res_queue["data"]["next_file_path"]) > 0)
        self.assertTrue(os.path.exists(res_queue["data"]["next_file_path"]))

        # Check state
        res_state = self.dispatch("audio.get_state", {})
        self.assertResponseCode(res_state, 200)
        self.assertEqual(res_state["data"]["next_file_path"], res_queue["data"]["next_file_path"])

        self.dispatch("audio.stop", {})

    def test_audio_queue_next_clear(self):
        """Test clearing preloaded next track by passing empty params or empty string"""
        wav1 = self._generate_wav_file("queue_clear1.wav", 10.0, freq=440.0)
        wav2 = self._generate_wav_file("queue_clear2.wav", 10.0, freq=880.0)

        self.dispatch("audio.play", {"file_path": wav1})
        self.dispatch("audio.queue_next", {"file_path": wav2})

        # Clear queue
        res_clear = self.dispatch("audio.queue_next", {})
        self.assertResponseCode(res_clear, 200)
        self.assertEqual(res_clear["data"]["next_file_path"], "")
        self.assertFalse(res_clear["data"]["queued"])

        res_state = self.dispatch("audio.get_state", {})
        self.assertEqual(res_state["data"]["next_file_path"], "")

        self.dispatch("audio.stop", {})

    def test_gapless_playback_seamless_transition(self):
        """Test gapless playback seamless transition when track 1 ends"""
        wav1 = self._generate_wav_file("gapless1.wav", 0.5, freq=440.0)
        wav2 = self._generate_wav_file("gapless2.wav", 1.0, freq=880.0)

        res_play = self.dispatch("audio.play", {"file_path": wav1})
        self.assertResponseCode(res_play, 200)

        res_queue = self.dispatch("audio.queue_next", {"file_path": wav2})
        self.assertResponseCode(res_queue, 200)

        # Poll for transition to track 2
        transitioned = False
        for _ in range(100):
            res_state = self.dispatch("audio.get_state", {})
            if res_state["data"]["file_path"] == wav2:
                transitioned = True
                break
            time.sleep(0.02)

        self.assertTrue(transitioned, "Playback did not seamlessly transition to queued track 2")
        self.dispatch("audio.stop", {})

    def test_multi_asset_quality_selection(self):
        """Test that the asset with higher quality score (FLAC) is selected over MP3 for same pcm_hash"""
        pcm_hash = "pcm-multi-asset-quality-test"
        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_audio, 201)

        flac_hash = "1" * 64
        mp3_hash = "2" * 64

        flac_dir = os.path.join(self.test_db_dir, "objects", flac_hash[:2], flac_hash[2:4])
        os.makedirs(flac_dir, exist_ok=True)
        flac_file = os.path.join(flac_dir, f"{flac_hash}.flac")
        with open(flac_file, "wb") as f:
            f.write(b"dummy flac content")

        mp3_dir = os.path.join(self.test_db_dir, "objects", mp3_hash[:2], mp3_hash[2:4])
        os.makedirs(mp3_dir, exist_ok=True)
        mp3_file = os.path.join(mp3_dir, f"{mp3_hash}.mp3")
        with open(mp3_file, "wb") as f:
            f.write(b"dummy mp3 content")

        res_flac = self.dispatch("CreateAsset", {
            "file_hash": flac_hash,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 30000000
        })
        self.assertResponseCode(res_flac, 201)

        res_mp3 = self.dispatch("CreateAsset", {
            "file_hash": mp3_hash,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/mpeg",
            "asset_type": "audio",
            "file_size": 2000000
        })
        self.assertResponseCode(res_mp3, 201)

        res = self.dispatch("GetResourcePath", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["mime_type"], "audio/flac")
        self.assertEqual(res["data"]["path"], os.path.normpath(flac_file))

    def test_multi_asset_format_preference(self):
        """Test that format preference (+1000 pts) prefers requested format over natural quality score"""
        pcm_hash = "pcm-multi-asset-pref-test"
        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_audio, 201)

        flac_hash = "3" * 64
        mp3_hash = "4" * 64

        flac_dir = os.path.join(self.test_db_dir, "objects", flac_hash[:2], flac_hash[2:4])
        os.makedirs(flac_dir, exist_ok=True)
        flac_file = os.path.join(flac_dir, f"{flac_hash}.flac")
        with open(flac_file, "wb") as f:
            f.write(b"dummy flac content")

        mp3_dir = os.path.join(self.test_db_dir, "objects", mp3_hash[:2], mp3_hash[2:4])
        os.makedirs(mp3_dir, exist_ok=True)
        mp3_file = os.path.join(mp3_dir, f"{mp3_hash}.mp3")
        with open(mp3_file, "wb") as f:
            f.write(b"dummy mp3 content")

        self.dispatch("CreateAsset", {
            "file_hash": flac_hash,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 30000000
        })
        self.dispatch("CreateAsset", {
            "file_hash": mp3_hash,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/mpeg",
            "asset_type": "audio",
            "file_size": 2000000
        })

        # Request mp3 preference via preferred_format
        res_pref_mp3 = self.dispatch("GetResourcePath", {
            "pcm_hash": pcm_hash,
            "preferred_format": "mp3"
        })
        self.assertResponseCode(res_pref_mp3, 200)
        self.assertEqual(res_pref_mp3["data"]["mime_type"], "audio/mpeg")
        self.assertEqual(res_pref_mp3["data"]["path"], os.path.normpath(mp3_file))

        # Request mp3 preference via format
        res_fmt_mp3 = self.dispatch("GetResourcePath", {
            "pcm_hash": pcm_hash,
            "format": "mp3"
        })
        self.assertResponseCode(res_fmt_mp3, 200)
        self.assertEqual(res_fmt_mp3["data"]["mime_type"], "audio/mpeg")
        self.assertEqual(res_fmt_mp3["data"]["path"], os.path.normpath(mp3_file))

        # Request flac preference
        res_pref_flac = self.dispatch("GetResourcePath", {
            "pcm_hash": pcm_hash,
            "preferred_format": "flac"
        })
        self.assertResponseCode(res_pref_flac, 200)
        self.assertEqual(res_pref_flac["data"]["mime_type"], "audio/flac")
        self.assertEqual(res_pref_flac["data"]["path"], os.path.normpath(flac_file))

    def test_multi_asset_disk_fallback(self):
        """Test disk fallback when top asset is missing on disk and verify diagnostic warning is logged"""
        pcm_hash = "pcm-multi-asset-fallback-test"
        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_audio, 201)

        flac_hash = "5" * 64
        mp3_hash = "6" * 64

        flac_dir = os.path.join(self.test_db_dir, "objects", flac_hash[:2], flac_hash[2:4])
        os.makedirs(flac_dir, exist_ok=True)
        flac_file = os.path.join(flac_dir, f"{flac_hash}.flac")
        with open(flac_file, "wb") as f:
            f.write(b"dummy flac content")

        mp3_dir = os.path.join(self.test_db_dir, "objects", mp3_hash[:2], mp3_hash[2:4])
        os.makedirs(mp3_dir, exist_ok=True)
        mp3_file = os.path.join(mp3_dir, f"{mp3_hash}.mp3")
        with open(mp3_file, "wb") as f:
            f.write(b"dummy mp3 content")

        self.dispatch("CreateAsset", {
            "file_hash": flac_hash,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 30000000
        })
        self.dispatch("CreateAsset", {
            "file_hash": mp3_hash,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/mpeg",
            "asset_type": "audio",
            "file_size": 2000000
        })

        # Delete the top asset file from disk
        os.remove(flac_file)
        self.assertFalse(os.path.exists(flac_file))

        # Capture stderr to assert the warning message
        stderr_fd = 2
        saved_stderr = os.dup(stderr_fd)
        pipe_r, pipe_w = os.pipe()
        os.dup2(pipe_w, stderr_fd)
        os.close(pipe_w)

        try:
            res = self.dispatch("GetResourcePath", {"pcm_hash": pcm_hash})
        finally:
            sys.stderr.flush()
            os.dup2(saved_stderr, stderr_fd)
            os.close(saved_stderr)

        captured_warning = os.read(pipe_r, 4096).decode("utf-8", errors="ignore")
        os.close(pipe_r)

        # Fallback should cleanly select the MP3 asset
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["mime_type"], "audio/mpeg")
        self.assertEqual(res["data"]["path"], os.path.normpath(mp3_file))

        # Warning should be observable
        self.assertIn(f"[WARN] CAS physical file missing for asset: {flac_hash}", captured_warning)

    def test_multi_asset_all_missing_returns_404(self):
        """Test that 404 is returned when all physical assets are missing on disk, and pinning semantics"""
        pcm_hash = "pcm-multi-asset-all-missing-test"
        res_audio = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_hash,
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_audio, 201)

        hash1 = "7" * 64
        hash2 = "8" * 64

        self.dispatch("CreateAsset", {
            "file_hash": hash1,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 20000000
        })
        self.dispatch("CreateAsset", {
            "file_hash": hash2,
            "pcm_hash": pcm_hash,
            "mime_type": "audio/mpeg",
            "asset_type": "audio",
            "file_size": 3000000
        })

        # Neither hash1 nor hash2 exists on disk
        res = self.dispatch("GetResourcePath", {"pcm_hash": pcm_hash})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "AssetNotFound")
        self.assertIn("Asset not found on disk", res["error"]["message"])

        # Pinning semantics test: if hash2 exists on disk but hash1 is requested directly, it must return 404
        hash2_dir = os.path.join(self.test_db_dir, "objects", hash2[:2], hash2[2:4])
        os.makedirs(hash2_dir, exist_ok=True)
        hash2_file = os.path.join(hash2_dir, f"{hash2}.mp3")
        with open(hash2_file, "wb") as f:
            f.write(b"dummy mp3")

        # hash2 is on disk, hash1 is missing
        res_pinned_missing = self.dispatch("GetResourcePath", {"file_hash": hash1})
        self.assertResponseCode(res_pinned_missing, 404)
        self.assertEqual(res_pinned_missing["error"]["type"], "AssetNotFound")

        # hash2 requested directly succeeds
        res_pinned_exists = self.dispatch("GetResourcePath", {"file_hash": hash2})
        self.assertResponseCode(res_pinned_exists, 200)
        self.assertEqual(res_pinned_exists["data"]["path"], os.path.normpath(hash2_file))

    def test_pin_version_in_get_resource_path_and_queue_next(self):
        """Test that pin_version is respected by both GetResourcePath and audio.queue_next."""
        # 1. Master Audio (24-bit 96kHz)
        pcm_master = self.valid_pcm_hash("pcm-pin-test-master-96k")
        file_master = "a" * 64
        res_m = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_master,
            "sample_rate": 96000,
            "bit_depth": 24,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_m, 201)

        wav_master = self._generate_wav_file("pin_master.wav", 1.0, freq=440.0)
        wav_sec = self._generate_wav_file("pin_sec.wav", 1.0, freq=880.0)

        m_dir = os.path.join(self.test_db_dir, "objects", file_master[:2], file_master[2:4])
        os.makedirs(m_dir, exist_ok=True)
        m_path = os.path.join(m_dir, f"{file_master}.wav")
        shutil.copyfile(wav_master, m_path)

        self.dispatch("CreateAsset", {
            "file_hash": file_master,
            "pcm_hash": pcm_master,
            "mime_type": "audio/wav",
            "asset_type": "audio",
            "file_size": os.path.getsize(m_path)
        })

        # 2. Secondary Audio (16-bit 44.1kHz, parent -> master)
        pcm_sec = self.valid_pcm_hash("pcm-pin-test-sec-44k")
        file_sec = "b" * 64
        res_s = self.dispatch("CreateAudio", {
            "pcm_hash": pcm_sec,
            "parent_hash": pcm_master,
            "sample_rate": 44100,
            "bit_depth": 16,
            "channels": 2,
            "duration": 60.0
        })
        self.assertResponseCode(res_s, 201)

        s_dir = os.path.join(self.test_db_dir, "objects", file_sec[:2], file_sec[2:4])
        os.makedirs(s_dir, exist_ok=True)
        s_path = os.path.join(s_dir, f"{file_sec}.wav")
        shutil.copyfile(wav_sec, s_path)

        self.dispatch("CreateAsset", {
            "file_hash": file_sec,
            "pcm_hash": pcm_sec,
            "mime_type": "audio/wav",
            "asset_type": "audio",
            "file_size": os.path.getsize(s_path)
        })

        # 3. Track referencing the secondary audio
        res_track = self.dispatch("CreateTrack", {
            "title": "Pin Version Test Track",
            "pcm_hash": pcm_sec
        })
        self.assertResponseCode(res_track, 201)
        track_id = res_track["data"]["id"]

        # 4. GetResourcePath without pin_version -> resolves to master
        res_unpinned_path = self.dispatch("GetResourcePath", {"track_id": track_id})
        self.assertResponseCode(res_unpinned_path, 200)
        self.assertEqual(res_unpinned_path["data"]["path"], os.path.normpath(m_path))

        # 5. GetResourcePath with pin_version: True -> resolves to pinned secondary
        res_pinned_path = self.dispatch("GetResourcePath", {"track_id": track_id, "pin_version": True})
        self.assertResponseCode(res_pinned_path, 200)
        self.assertEqual(res_pinned_path["data"]["path"], os.path.normpath(s_path))

        # 6. audio.queue_next without pin_version -> preloads master
        res_unpinned_queue = self.dispatch("audio.queue_next", {"track_id": track_id})
        self.assertResponseCode(res_unpinned_queue, 200)
        self.assertEqual(res_unpinned_queue["data"]["next_file_path"], os.path.normpath(m_path))

        # 7. audio.queue_next with pin_version: True -> preloads secondary
        res_pinned_queue = self.dispatch("audio.queue_next", {"track_id": track_id, "pin_version": True})
        self.assertResponseCode(res_pinned_queue, 200)
        self.assertEqual(res_pinned_queue["data"]["next_file_path"], os.path.normpath(s_path))

        # 8. audio.play without pin_version -> plays master
        res_unpinned_play = self.dispatch("audio.play", {"track_id": track_id})
        self.assertResponseCode(res_unpinned_play, 200)
        self.assertEqual(res_unpinned_play["data"]["file_path"], os.path.normpath(m_path))
        self.dispatch("audio.stop", {})

        # 9. audio.play with pin_version: True -> plays secondary
        res_pinned_play = self.dispatch("audio.play", {"track_id": track_id, "pin_version": True})
        self.assertResponseCode(res_pinned_play, 200)
        self.assertEqual(res_pinned_play["data"]["file_path"], os.path.normpath(s_path))
        self.dispatch("audio.stop", {})

    def test_audio_queue_next_invalid_or_null_parameters(self):
        """Test audio.queue_next with null or invalid parameters returns 400 error and does not pass through."""
        # 1. Null track_id
        res = self.dispatch("audio.queue_next", {"track_id": None})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 2. Null pcm_hash
        res = self.dispatch("audio.queue_next", {"pcm_hash": None})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 3. Null file_hash
        res = self.dispatch("audio.queue_next", {"file_hash": None})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 4. Null aliases (id, audio_id, asset_id)
        res = self.dispatch("audio.queue_next", {"id": None})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        res = self.dispatch("audio.queue_next", {"audio_id": None})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        res = self.dispatch("audio.queue_next", {"asset_id": None})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 5. Non-string types
        res = self.dispatch("audio.queue_next", {"track_id": 12345})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        res = self.dispatch("audio.queue_next", {"pcm_hash": True})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        res = self.dispatch("audio.queue_next", {"file_path": 12345})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "InvalidValue")

        # 6. Empty strings
        res = self.dispatch("audio.queue_next", {"track_id": ""})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        res = self.dispatch("audio.queue_next", {"pcm_hash": ""})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        res = self.dispatch("audio.queue_next", {"file_hash": ""})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

        # 7. Unrelated parameter keys
        res = self.dispatch("audio.queue_next", {"unknown_key": "some_value"})
        self.assertResponseCode(res, 400)
        self.assertEqual(res["error"]["type"], "MissingParameter")

    def test_playback_error_code_alignment_and_seam(self):
        """Test PlaybackErrorCode::InvalidParameter returns 400 InvalidValue and GetResourcePath passes target.type"""
        # 1. Invalid file_hash format (not 64 hex characters) -> returns 400 InvalidValue (not 404 AssetNotFound)
        res_invalid_hash = self.dispatch("GetResourcePath", {"file_hash": "not-a-valid-64-hex-hash"})
        self.assertResponseCode(res_invalid_hash, 400)
        self.assertEqual(res_invalid_hash["error"]["type"], "InvalidValue")

        # 2. Non-existent pcm_hash -> returns 404 AudioNotFound (not AssetNotFound)
        res_missing_pcm = self.dispatch("GetResourcePath", {"pcm_hash": "pcm-non-existent-12345"})
        self.assertResponseCode(res_missing_pcm, 404)
        self.assertEqual(res_missing_pcm["error"]["type"], "AudioNotFound")

    def test_playback_and_waveform_json_validation(self):
        """Verify JsonValidator rules across audio.play, audio.compare_versions, audio.get_waveform, and audio.queue_next."""
        # 1. Non-object params -> 400 InvalidCommandFormat
        for cmd in ("audio.play", "audio.compare_versions", "audio.get_waveform", "audio.queue_next", "audio.preload_next", "audio.seek", "audio.set_volume"):
            for bad_params in ([], 123, "bad", None):
                res = self.raw_dispatch({"command": cmd, "params": bad_params})
                self.assertValidationError(
                    res,
                    expected_type="InvalidCommandFormat",
                    expected_message_content="'params' must be a JSON object",
                )

        # 2. SingleLineText & UUID rejections -> 400 InvalidValue (asserting exact SingleLineText error message)
        bad_single = ["a\nb", "a\tb", "a\rb", "a\x1bb", "a\x00b", "a\x7fb", "a\u0085b"]
        single_msg = "must be valid UTF-8 without control characters"
        for bad in bad_single:
            for field in ("file_path", "file_hash", "asset_id", "pcm_hash", "audio_id", "preferred_format", "format"):
                self.assertValidationError(
                    self.dispatch("audio.play", {field: bad}),
                    expected_type="InvalidValue",
                    expected_message_content=single_msg,
                )
                self.assertValidationError(
                    self.dispatch("audio.queue_next", {field: bad}),
                    expected_type="InvalidValue",
                    expected_message_content=single_msg,
                )
            for field in ("pcm_hash", "preferred_format", "format"):
                self.assertValidationError(
                    self.dispatch("audio.get_waveform", {field: bad}),
                    expected_type="InvalidValue",
                    expected_message_content=single_msg,
                )
            for field in ("preferred_format", "format"):
                self.assertValidationError(
                    self.dispatch("audio.compare_versions", {"pcm_hashes": ["h1"], field: bad}),
                    expected_type="InvalidValue",
                    expected_message_content=single_msg,
                )
            self.assertValidationError(
                self.dispatch("audio.compare_versions", {"pcm_hashes": [bad]}),
                expected_type="InvalidValue",
                expected_message_content="must be non-empty valid UTF-8 without control characters",
            )

        self.assertValidationError(
            self.dispatch("audio.compare_versions", {"pcm_hashes": [""]}),
            expected_type="InvalidValue",
            expected_message_content="must be non-empty valid UTF-8 without control characters",
        )

        # Wrong option types & empty preferred_format
        for bad_opt_payload, expected_msg in (
            ({"file_path": "/tmp/nonexistent.wav", "start_position": "1.0"}, "not a expected type"),
            ({"file_path": "/tmp/nonexistent.wav", "start_position_seconds": "1.0"}, "not a expected type"),
            ({"file_path": "/tmp/nonexistent.wav", "pin_version": "yes"}, "not a expected type"),
            ({"file_path": "/tmp/nonexistent.wav", "preferred_format": 123}, "not a expected type"),
            ({"file_path": "/tmp/nonexistent.wav", "format": 123}, "not a expected type"),
            ({"file_path": "/tmp/nonexistent.wav", "preferred_format": ""}, "should not be empty"),
        ):
            self.assertValidationError(
                self.dispatch("audio.play", bad_opt_payload),
                expected_type="InvalidValue",
                expected_message_content=expected_msg,
            )

        for cmd in ("audio.play", "audio.compare_versions", "audio.get_waveform", "audio.queue_next"):
            self.assertValidationError(
                self.dispatch(cmd, {"track_id": "not-a-uuid"}),
                expected_type="InvalidValue",
                expected_message_content="not a vaild UUID",
            )
        for cmd in ("audio.play", "audio.queue_next"):
            self.assertValidationError(
                self.dispatch(cmd, {"id": "not-a-uuid"}),
                expected_type="InvalidValue",
                expected_message_content="not a vaild UUID",
            )

        # 3. Empty string contracts preserved -> MissingParameter (except queue_next file_path: "" without other ids clears queue)
        for field in ("file_path", "file_hash", "asset_id", "track_id", "id", "pcm_hash", "audio_id"):
            self.assertValidationError(
                self.dispatch("audio.play", {field: ""}),
                expected_type="MissingParameter",
                expected_message_content="cannot be empty",
            )
        self.assertValidationError(
            self.dispatch("audio.compare_versions", {"track_id": ""}),
            expected_type="MissingParameter",
            expected_message_content="cannot be empty",
        )
        self.assertValidationError(
            self.dispatch("audio.get_waveform", {"track_id": ""}),
            expected_type="MissingParameter",
            expected_message_content="cannot be empty",
        )
        self.assertValidationError(
            self.dispatch("audio.get_waveform", {"pcm_hash": ""}),
            expected_type="MissingParameter",
            expected_message_content="cannot be empty",
        )

        res_clear = self.dispatch("audio.queue_next", {"file_path": ""})
        self.assertResponseCode(res_clear, 200)
        self.assertFalse(res_clear["data"]["queued"])

        # HIGH-2: queue_next with file_path="" AND another id must fail with MissingParameter, whereas all-null clears queue
        res_empty_fp_with_tid = self.dispatch(
            "audio.queue_next",
            {"file_path": "", "track_id": str(uuid.uuid4())},
        )
        self.assertValidationError(
            res_empty_fp_with_tid,
            expected_type="MissingParameter",
            expected_message_content="cannot be empty",
        )

        res_null_fp_and_tid = self.dispatch(
            "audio.queue_next",
            {"file_path": None, "track_id": None},
        )
        self.assertResponseCode(res_null_fp_and_tid, 200)
        self.assertFalse(res_null_fp_and_tid["data"]["queued"])

        # 4. Null track_id + pcm_hashes maps errors as AudioNotFound, not TrackNotFound
        res_null_tid = self.dispatch(
            "audio.compare_versions",
            {"track_id": None, "pcm_hashes": ["non-existent-hash"]},
        )
        self.assertResponseCode(res_null_tid, 404)
        self.assertEqual(res_null_tid["error"]["type"], "AudioNotFound")

        # 5. HIGH-1: overlong path & directory path return 404 NotFound (no uncaught filesystem_error)
        overlong_path = "/" + ("a" * 5000) + ".wav"
        for cmd in ("audio.play", "audio.queue_next"):
            for bad_path in (overlong_path, self.test_db_dir):
                res_path = self.dispatch(cmd, {"file_path": bad_path})
                self.assertResponseCode(res_path, 404)
                self.assertEqual(res_path["error"]["type"], "NotFound")

        # 6. LOW-2 & LOW-4: compare_versions validates pcm_hashes even when track_id is present; get_waveform checks points before DB
        self.assertValidationError(
            self.dispatch("audio.compare_versions", {"track_id": str(uuid.uuid4()), "pcm_hashes": [123]}),
            expected_type="InvalidValue",
            expected_message_content="pcm_hashes items must be strings",
        )
        self.assertValidationError(
            self.dispatch("audio.get_waveform", {"track_id": str(uuid.uuid4()), "points": 5}),
            expected_type="OutOfRange",
            expected_message_content="must be >= 30",
        )
        for bad_pts in (1201, 9223372036854775808, 18446744073709551615):
            self.assertValidationError(
                self.dispatch("audio.get_waveform", {"track_id": str(uuid.uuid4()), "points": bad_pts}),
                expected_type="OutOfRange",
                expected_message_content="must be <= 1200",
            )

        # 7. HIGH-3: audio.seek alias null fallback & upfront position_seconds type validation + Finding 4 secondary empty-string checks
        wav_seek = self._generate_wav_file("seek_alias_val.wav", 3.0)
        self.assertResponseCode(self.dispatch("audio.play", {"file_path": wav_seek}), 200)
        try:
            res_seek_fallback = self.dispatch("audio.seek", {"position": None, "position_seconds": 1.0})
            self.assertResponseCode(res_seek_fallback, 200)
            self.assertAlmostEqual(res_seek_fallback["data"]["position"], 1.0, delta=0.2)

            res_seek_bad_sec = self.dispatch("audio.seek", {"position": 1.0, "position_seconds": "not-a-number"})
            self.assertValidationError(
                res_seek_bad_sec,
                expected_type="InvalidValue",
                expected_message_content="must be a number",
            )
        finally:
            self.dispatch("audio.stop", {})

        # Finding 4: secondary empty-string parameters must not be silently ignored when a higher-priority ID is present
        try:
            self.assertValidationError(
                self.dispatch("audio.play", {"file_path": wav_seek, "track_id": ""}),
                expected_type="MissingParameter",
                expected_message_content="track_id cannot be empty",
            )
            self.assertValidationError(
                self.dispatch("audio.play", {"file_hash": "a" * 64, "asset_id": ""}),
                expected_type="MissingParameter",
                expected_message_content="file_hash cannot be empty",
            )
            self.assertValidationError(
                self.dispatch("audio.queue_next", {"file_path": wav_seek, "track_id": ""}),
                expected_type="MissingParameter",
                expected_message_content="track_id cannot be empty",
            )
            self.assertValidationError(
                self.dispatch("audio.get_waveform", {"track_id": str(uuid.uuid4()), "pcm_hash": ""}),
                expected_type="MissingParameter",
                expected_message_content="pcm_hash cannot be empty",
            )
            self.assertValidationError(
                self.dispatch("audio.compare_versions", {"track_id": str(uuid.uuid4()), "pcm_hashes": []}),
                expected_type="MissingParameter",
                expected_message_content="pcm_hashes cannot be empty",
            )
        finally:
            self.dispatch("audio.stop", {})

    def test_get_audio_versions_star_topology_and_validation(self):
        """Test GetAudioVersions via pcm_hash and track_id with Star Topology, Assets, and strict XOR errors."""
        master_pcm = self.valid_pcm_hash("pcm-ver-master")
        child_a = self.valid_pcm_hash("pcm-ver-child-a")
        child_b = self.valid_pcm_hash("pcm-ver-child-b")

        self.assertResponseCode(self.dispatch("CreateAudio", {
            "pcm_hash": master_pcm,
            "bit_depth": 24,
            "sample_rate": 96000,
            "channels": 2,
            "duration": 200.0,
        }), 201)
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "file-ver-master-flac",
            "pcm_hash": master_pcm,
            "mime_type": "audio/flac",
            "asset_type": "audio",
            "file_size": 45000000,
        }), 201)
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "file-ver-master-aaa",
            "pcm_hash": master_pcm,
            "mime_type": "audio/x-wav",
            "asset_type": "audio",
            "file_size": 55000000,
        }), 201)

        self.assertResponseCode(self.dispatch("CreateAudio", {
            "pcm_hash": child_a,
            "parent_hash": master_pcm,
            "bit_depth": 16,
            "sample_rate": 44100,
            "channels": 2,
            "duration": 200.0,
        }), 201)
        self.assertResponseCode(self.dispatch("CreateAsset", {
            "file_hash": "file-ver-child-a-mp3",
            "pcm_hash": child_a,
            "mime_type": "audio/mpeg",
            "asset_type": "audio",
            "file_size": 8000000,
        }), 201)

        self.assertResponseCode(self.dispatch("CreateAudio", {
            "pcm_hash": child_b,
            "parent_hash": master_pcm,
            "bit_depth": 16,
            "sample_rate": 48000,
            "channels": 2,
            "duration": 200.0,
        }), 201)

        res_track = self.dispatch("CreateTrack", {"pcm_hash": child_a, "title": "Version Track"})
        self.assertResponseCode(res_track, 201)
        track_id = res_track["data"]["id"]

        # 1. Lookup via child pcm_hash -> Master first, all 3 family nodes, linked assets hydrated
        res_by_child = self.dispatch("GetAudioVersions", {"pcm_hash": child_a})
        self.assertResponseCode(res_by_child, 200)
        versions = res_by_child["data"]
        self.assertEqual(len(versions), 3)
        self.assertEqual(versions[0]["pcm_hash"], master_pcm)
        self.assertEqual(versions[0]["parent_hash"], "")
        self.assertEqual(len(versions[0]["assets"]), 2)
        self.assertEqual(versions[0]["assets"][0]["file_hash"], "file-ver-master-aaa")
        self.assertEqual(versions[0]["assets"][0]["mime_type"], "audio/x-wav")
        self.assertEqual(versions[0]["assets"][1]["file_hash"], "file-ver-master-flac")
        self.assertEqual(versions[0]["assets"][1]["mime_type"], "audio/flac")
        self.assertEqual({v["pcm_hash"] for v in versions[1:]}, {child_a, child_b})

        # 2. Lookup via track_id -> identical Star Topology result
        res_by_track = self.dispatch("GetAudioVersions", {"track_id": track_id})
        self.assertResponseCode(res_by_track, 200)
        self.assertEqual(res_by_track["data"], versions)

        # 3. Null companion key is accepted when the other XOR key is present
        res_null_companion = self.dispatch("GetAudioVersions", {"pcm_hash": master_pcm, "track_id": None})
        self.assertResponseCode(res_null_companion, 200)
        self.assertEqual(len(res_null_companion["data"]), 3)

        # 4. Strict XOR & validation error matrix
        self.assertValidationError(self.dispatch("GetAudioVersions", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("GetAudioVersions", {"pcm_hash": None, "track_id": None}), expected_type="MissingParameter")
        self.assertValidationError(
            self.dispatch("GetAudioVersions", {"pcm_hash": master_pcm, "track_id": track_id}),
            expected_type="InvalidValue",
            expected_message_content="Cannot provide both",
        )
        self.assertValidationError(self.dispatch("GetAudioVersions", {"track_id": "bad-uuid"}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("GetAudioVersions", {"pcm_hash": ""}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("GetAudioVersions", {"pcm_hash": "   "}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("GetAudioVersions", {"pcm_hash": "abc\ndef"}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("GetAudioVersions", {"pcm_hash": 123}), expected_type="InvalidValue")

        # 5. Not found errors (TrackNotFound & AudioNotFound)
        res_nf_track = self.dispatch("GetAudioVersions", {"track_id": str(uuid.uuid4())})
        self.assertResponseCode(res_nf_track, 404)
        self.assertEqual(res_nf_track["error"]["type"], "TrackNotFound")

        res_nf_audio = self.dispatch("GetAudioVersions", {"pcm_hash": "non-existent-pcm-ver"})
        self.assertResponseCode(res_nf_audio, 404)
        self.assertEqual(res_nf_audio["error"]["type"], "AudioNotFound")

        orphan_track_id = str(uuid.uuid4())
        self.execute_raw_sqls([
            ("PRAGMA foreign_keys = OFF;", ()),
            ("INSERT INTO Entity (id, entity_type) VALUES (?, 'track');", (orphan_track_id,)),
            ("INSERT INTO Track (id, pcm_hash, title) VALUES (?, ?, ?);", (orphan_track_id, self.valid_pcm_hash("missing-audio-ver"), "Orphan Ver")),
            ("PRAGMA foreign_keys = ON;", ()),
        ])
        res_nf_track_audio = self.dispatch("GetAudioVersions", {"track_id": orphan_track_id})
        self.assertResponseCode(res_nf_track_audio, 404)
        self.assertEqual(res_nf_track_audio["error"]["type"], "AudioNotFound")

        # 6. Dangling parent_hash auto-healing via GetAudioVersions
        dangling_pcm = "pcm-ver-dangling"
        self.assertResponseCode(self.dispatch("CreateAudio", {
            "pcm_hash": dangling_pcm,
            "parent_hash": master_pcm,
            "bit_depth": 16,
            "sample_rate": 44100,
        }), 201)
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA foreign_keys = OFF;")
        conn.execute("UPDATE Audio SET parent_hash = 'non-existent-parent-ver' WHERE pcm_hash = ?", (dangling_pcm,))
        conn.commit()
        conn.close()

        res_healed = self.dispatch("GetAudioVersions", {"pcm_hash": dangling_pcm})
        self.assertResponseCode(res_healed, 200)
        self.assertEqual(len(res_healed["data"]), 1)
        self.assertEqual(res_healed["data"][0]["pcm_hash"], dangling_pcm)
        self.assertEqual(res_healed["data"][0]["parent_hash"], "")


class TestGetAudioVersionsDbError(BaseLyraTestCase):

    def test_get_audio_versions_track_db_error_returns_500(self):
        """Test GetAudioVersions maps Track query database errors to 500 DatabaseError, not 404 TrackNotFound."""
        self.execute_raw_sql("DROP TABLE Track_Artist;")
        res = self.dispatch("GetAudioVersions", {"track_id": str(uuid.uuid4())})
        self.assertResponseCode(res, 500)
        self.assertEqual(res["error"]["type"], "DatabaseError")





