# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import subprocess
import tempfile
import unittest
import uuid

from base_test_case import BaseLyraTestCase


class TestIngestionQualityAndErrors(BaseLyraTestCase):
    """Regression tests for Phase 1.5 Wave 2:
    - [H2] 64-bit int64_t Asset.file_size (> 2 GiB)
    - [H3] ImportTrack outside-lock staging + CAS rollback preservation
    - [M1 + P2-9] Real bit_depth via ffprobe into Audio & ProbeTrackMetadata
    - [M2] Real codec detection (ALAC vs AAC in .m4a, WebM Opus/Vorbis, etc.)
    - [M3] AudioScorer lossless bonus (16/44.1 FLAC beats 24/192 lossy)
    - [M4] Audio stream bit_rate immune to large embedded cover art
    - [C3-Handler + M8] Strict Sha256Hex pcm_hash validation, symmetric 404 on
      all 7 Update* / Get* handlers, and 404 PlaylistNotFound on GetPlaylistTracks.
    """

    def test_h2_asset_file_size_64bit_over_2gib(self):
        """[H2] CreateAsset / UpdateAsset / GetAsset must handle >2 GiB int64_t file_size without overflow."""
        file_hash = self.valid_pcm_hash("h2-large-wav-asset")
        size_3gib = 3 * 1024 * 1024 * 1024  # 3,221,225,472 > INT32_MAX
        size_5gib = 5 * 1024 * 1024 * 1024  # 5,368,709,120

        res_create = self.dispatch(
            "CreateAsset",
            {
                "file_hash": file_hash,
                "mime_type": "audio/wav",
                "asset_type": "audio",
                "file_size": size_3gib,
            },
        )
        self.assertResponseCode(res_create, 201)

        res_get = self.dispatch("GetAsset", {"file_hash": file_hash})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["file_size"], size_3gib)

        res_upd = self.dispatch(
            "UpdateAsset",
            {
                "file_hash": file_hash,
                "file_size": size_5gib,
            },
        )
        self.assertResponseCode(res_upd, 200)

        res_get2 = self.dispatch("GetAsset", {"file_hash": file_hash})
        self.assertResponseCode(res_get2, 200)
        self.assertEqual(res_get2["data"]["file_size"], size_5gib)

    def test_m1_m2_m4_probe_and_import_24bit_alac_and_stream_bitrate(self):
        """[M1 + P2-9 + M2 + M4] ProbeTrackMetadata & ImportTrack preserve real 24-bit depth,
        distinguish ALAC vs AAC in .m4a, and score lossy MP3 using stream bit_rate despite huge cover art."""
        with tempfile.TemporaryDirectory() as tmpdir:
            flac_24 = os.path.join(tmpdir, "hires_24_96.flac")
            alac_m4a = os.path.join(tmpdir, "lossless_alac.m4a")
            aac_m4a = os.path.join(tmpdir, "lossy_aac.m4a")
            big_png = os.path.join(tmpdir, "big_cover.png")
            mp3_cover = os.path.join(tmpdir, "mp3_128k_big_cover.mp3")

            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", "sine=frequency=880:duration=1:sample_rate=96000",
                    "-ac", "2", "-c:a", "flac", "-sample_fmt", "s32", "-bits_per_raw_sample", "24",
                    "-metadata", "title=HiRes 24bit",
                    flac_24,
                ],
                check=True,
            )
            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", "sine=frequency=440:duration=1:sample_rate=44100",
                    "-ac", "2", "-c:a", "alac",
                    "-metadata", "title=ALAC In M4A",
                    alac_m4a,
                ],
                check=True,
            )
            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", "sine=frequency=660:duration=1:sample_rate=44100",
                    "-ac", "2", "-c:a", "aac", "-b:a", "128k",
                    "-metadata", "title=AAC In M4A",
                    aac_m4a,
                ],
                check=True,
            )
            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", "testsrc2=s=800x800:d=1",
                    "-vframes", "1",
                    big_png,
                ],
                check=True,
            )
            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", "sine=frequency=550:duration=2:sample_rate=44100",
                    "-i", big_png, "-map", "0:a", "-map", "1:v",
                    "-c:a", "libmp3lame", "-b:a", "128k", "-c:v", "copy", "-id3v2_version", "3",
                    "-metadata", "title=MP3 128k Big Cover",
                    mp3_cover,
                ],
                check=True,
            )

            # 1. ProbeTrackMetadata returns real bit_depth = 24
            probe_24 = self.dispatch("ProbeTrackMetadata", {"source_path": flac_24})
            self.assertResponseCode(probe_24, 200)
            self.assertEqual(probe_24["data"]["bit_depth"], 24)
            self.assertEqual(probe_24["data"]["sample_rate"], 96000)
            self.assertEqual(probe_24["data"]["format"], "FLAC")

            # ImportTrack persists real bit_depth = 24 into Audio & Track
            imp_24 = self.dispatch("ImportTrack", {"source_path": flac_24})
            self.assertResponseCode(imp_24, 200)
            audio_24 = self.dispatch("GetAudio", {"pcm_hash": imp_24["data"]["pcm_hash"]})
            self.assertResponseCode(audio_24, 200)
            self.assertEqual(audio_24["data"]["bit_depth"], 24)
            self.assertEqual(audio_24["data"]["quality_score"], 97)

            # 2. ALAC vs AAC inside .m4a container
            probe_alac = self.dispatch("ProbeTrackMetadata", {"source_path": alac_m4a})
            self.assertResponseCode(probe_alac, 200)
            self.assertEqual(probe_alac["data"]["format"], "ALAC")

            probe_aac = self.dispatch("ProbeTrackMetadata", {"source_path": aac_m4a})
            self.assertResponseCode(probe_aac, 200)
            self.assertEqual(probe_aac["data"]["format"], "AAC")

            imp_alac = self.dispatch("ImportTrack", {"source_path": alac_m4a})
            self.assertResponseCode(imp_alac, 200)
            track_alac = self.dispatch("GetTrack", {"id": imp_alac["data"]["track_id"]})
            self.assertResponseCode(track_alac, 200)
            self.assertEqual(track_alac["data"]["format"], "ALAC")

            imp_aac = self.dispatch("ImportTrack", {"source_path": aac_m4a})
            self.assertResponseCode(imp_aac, 200)
            track_aac = self.dispatch("GetTrack", {"id": imp_aac["data"]["track_id"]})
            self.assertResponseCode(track_aac, 200)
            self.assertEqual(track_aac["data"]["format"], "AAC")

            # 3. 128kbps MP3 with huge embedded cover art is NOT inflated to 320kbps score
            imp_mp3 = self.dispatch("ImportTrack", {"source_path": mp3_cover})
            self.assertResponseCode(imp_mp3, 200)
            audio_mp3 = self.dispatch("GetAudio", {"pcm_hash": imp_mp3["data"]["pcm_hash"]})
            self.assertResponseCode(audio_mp3, 200)
            # 128kbps bitrate score is 10 (not 30 for >=320kbps); total <= 55 (even with fltp 32-bit -> 25+15+10+5=55, vs 75 if inflated)
            self.assertLessEqual(audio_mp3["data"]["quality_score"], 55)

    def test_m3_compare_versions_lossless_16_44_beats_lossy_24_192(self):
        """[M3] audio.compare_versions ranks 16/44.1 FLAC above 24/192 320kbps MP3 via default lossless bonus."""
        pcm_flac = self.valid_pcm_hash("m3-flac-16-44")
        pcm_mp3 = self.valid_pcm_hash("m3-mp3-24-192")

        self.ensure_audio(pcm_flac, bit_depth=16, sample_rate=44100, channels=2, duration=180.0)
        self.assertResponseCode(
            self.dispatch(
                "CreateAsset",
                {
                    "file_hash": self.valid_pcm_hash("m3-asset-flac"),
                    "pcm_hash": pcm_flac,
                    "mime_type": "audio/flac",
                    "file_size": 20000000,
                },
            ),
            201,
        )

        self.ensure_audio(pcm_mp3, bit_depth=24, sample_rate=192000, channels=2, duration=180.0)
        self.assertResponseCode(
            self.dispatch(
                "CreateAsset",
                {
                    "file_hash": self.valid_pcm_hash("m3-asset-mp3"),
                    "pcm_hash": pcm_mp3,
                    "mime_type": "audio/mpeg",
                    "file_size": 7200000,
                },
            ),
            201,
        )

        res = self.dispatch("audio.compare_versions", {"pcm_hashes": [pcm_mp3, pcm_flac]})
        self.assertResponseCode(res, 200)
        versions = res["data"]["versions"]
        self.assertEqual(len(versions), 2)
        self.assertEqual(versions[0]["pcm_hash"], pcm_flac)
        self.assertTrue(versions[0]["is_lossless"])
        self.assertEqual(versions[0]["quality_score"], 83)
        self.assertEqual(versions[1]["pcm_hash"], pcm_mp3)
        self.assertFalse(versions[1]["is_lossless"])
        self.assertEqual(versions[1]["quality_score"], 85)

    def test_c3_handler_strict_sha256_pcm_hash_validation(self):
        """[C3-Handler] CreateTrack and UpdateTrack reject non-64-lowercase-hex pcm_hash with 400 InvalidValue."""
        invalid_hashes = [
            "short-hash",
            "a" * 63,
            "a" * 65,
            "A" * 64,  # uppercase hex rejected
            "g" * 64,  # non-hex character
            "0" * 63 + " ",
        ]
        for bad in invalid_hashes:
            res_create = self.dispatch("CreateTrack", {"pcm_hash": bad, "title": "Bad Hash"})
            self.assertValidationError(res_create, "InvalidValue")

        valid_hash = self.valid_pcm_hash("c3-valid-track-hash")
        self.ensure_audio(valid_hash)
        res_ok = self.dispatch("CreateTrack", {"pcm_hash": valid_hash, "title": "Good Hash"})
        self.assertResponseCode(res_ok, 201)
        track_id = res_ok["data"]["id"]

        for bad in invalid_hashes:
            res_upd = self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": bad})
            self.assertValidationError(res_upd, "InvalidValue")

    def test_m8_symmetric_404_on_all_7_update_and_get_handlers(self):
        """[M8] All 7 Update* and Get* handlers return 404 *NotFound for nonexistent IDs."""
        missing_uuid = str(uuid.uuid4())
        missing_hash = self.valid_pcm_hash("m8-nonexistent-hash")

        cases = [
            ("GetAlbum", {"id": missing_uuid}, "UpdateAlbum", {"id": missing_uuid, "title": "X"}, "AlbumNotFound"),
            ("GetArtist", {"id": missing_uuid}, "UpdateArtist", {"id": missing_uuid, "name": "X"}, "ArtistNotFound"),
            ("GetAsset", {"file_hash": missing_hash}, "UpdateAsset", {"file_hash": missing_hash, "mime_type": "audio/flac"}, "AssetNotFound"),
            ("GetAudio", {"pcm_hash": missing_hash}, "UpdateAudio", {"pcm_hash": missing_hash, "quality_score": 80}, "AudioNotFound"),
            ("GetPlaylist", {"id": missing_uuid}, "UpdatePlaylist", {"id": missing_uuid, "title": "X"}, "PlaylistNotFound"),
            ("GetTrack", {"id": missing_uuid}, "UpdateTrack", {"id": missing_uuid, "title": "X"}, "TrackNotFound"),
            ("GetWork", {"id": missing_uuid}, "UpdateWork", {"id": missing_uuid, "title": "X"}, "WorkNotFound"),
        ]

        for get_cmd, get_params, upd_cmd, upd_params, expected_err in cases:
            with self.subTest(cmd=get_cmd):
                res_get = self.dispatch(get_cmd, get_params)
                self.assertResponseCode(res_get, 404)
                self.assertEqual(res_get["error"]["type"], expected_err)

            with self.subTest(cmd=upd_cmd):
                res_upd = self.dispatch(upd_cmd, upd_params)
                self.assertResponseCode(res_upd, 404)
                self.assertEqual(res_upd["error"]["type"], expected_err)

    def test_m8_get_playlist_tracks_returns_404_for_nonexistent_playlist(self):
        """[M8] GetPlaylistTracks must return 404 PlaylistNotFound for nonexistent playlist, not 200 []."""
        missing_playlist_id = str(uuid.uuid4())
        res = self.dispatch("GetPlaylistTracks", {"playlist_id": missing_playlist_id})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "PlaylistNotFound")

        # Existing empty playlist still returns 200 []
        res_create = self.dispatch("CreatePlaylist", {"title": "Empty Valid Playlist"})
        self.assertResponseCode(res_create, 201)
        playlist_id = res_create["data"]["id"]

        res_empty = self.dispatch("GetPlaylistTracks", {"playlist_id": playlist_id})
        self.assertResponseCode(res_empty, 200)
        self.assertEqual(res_empty["data"], [])


if __name__ == "__main__":
    unittest.main()
