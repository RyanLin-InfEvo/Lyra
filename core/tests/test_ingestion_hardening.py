# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import math
import os
import struct
import subprocess
import unittest
import wave
from base_test_case import BaseLyraTestCase


class TestIngestionHardening(BaseLyraTestCase):
    def _run_ffmpeg(self, args):
        res = subprocess.run(
            ["ffmpeg", "-y", "-v", "error", *args],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        if res.returncode != 0:
            raise RuntimeError(f"ffmpeg failed: {res.stderr.decode('utf-8', errors='replace')}")

    def _count_files_under(self, subdir):
        target_dir = os.path.join(self.test_db_dir, subdir)
        if not os.path.exists(target_dir):
            return 0
        total = 0
        for _, _, files in os.walk(target_dir):
            total += len(files)
        return total

    def _count_cas_files(self):
        return self._count_files_under("objects")

    def _count_tmp_files(self):
        return self._count_files_under("tmp")

    def _write_valid_wav(self, path, duration=0.4, freq=440.0, sample_rate=44100):
        n_frames = int(sample_rate * duration)
        samples = [
            int(16000 * math.sin(2.0 * math.pi * freq * i / sample_rate))
            for i in range(n_frames)
        ]
        with wave.open(path, "wb") as wf:
            wf.setnchannels(1)
            wf.setsampwidth(2)
            wf.setframerate(sample_rate)
            wf.writeframes(struct.pack(f"<{n_frames}h", *samples))

    def test_probe_multi_audio_stream_selects_default_stream_only(self):
        """Multi-audio-stream container must select only the default audio stream's tags."""
        mkv_path = os.path.join(self.test_db_dir, "multi_stream.mkv")
        self._run_ffmpeg([
            "-f", "lavfi", "-i", "sine=frequency=440:duration=0.4",
            "-f", "lavfi", "-i", "sine=frequency=880:duration=0.4",
            "-map", "0:a", "-map", "1:a",
            "-c:a", "flac",
            "-disposition:a:0", "0",
            "-disposition:a:1", "default",
            "-metadata:s:a:0", "ARTIST=SecondaryStreamArtist",
            "-metadata:s:a:1", "ARTIST=PrimaryStreamArtist",
            mkv_path,
        ])

        res = self.dispatch("ProbeTrackMetadata", {"source_path": mkv_path})
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data.get("artist"), "PrimaryStreamArtist")
        self.assertEqual(data.get("raw_artists"), ["PrimaryStreamArtist"])

    def test_probe_trims_and_ignores_unicode_whitespace_tags(self):
        """Fullwidth space (U+3000) and NBSP (U+00A0) tags must be trimmed or ignored when empty."""
        flac_path = os.path.join(self.test_db_dir, "unicode_ws.flac")
        self._run_ffmpeg([
            "-f", "lavfi", "-i", "sine=frequency=523:duration=0.4",
            "-c:a", "flac",
            "-metadata", "TITLE=\u3000\u00A0\u3000",
            "-metadata", "ARTIST=\u3000Alice\u00A0",
            "-metadata", "ALBUM=\u00A0My Album\u3000",
            flac_path,
        ])

        res = self.dispatch("ProbeTrackMetadata", {"source_path": flac_path})
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertIsNone(data.get("title"))
        self.assertEqual(data.get("artist"), "Alice")
        self.assertEqual(data.get("raw_artists"), ["Alice"])
        self.assertEqual(data.get("album"), "My Album")

    def test_oversized_invalid_role_and_source_are_truncated_in_errors(self):
        """Oversized invalid role/source values must be truncated in error messages (UTF-8 safe)."""
        dummy_path = os.path.join(self.test_db_dir, "dummy_truncate.flac")
        with open(dummy_path, "wb") as f:
            f.write(b"not a real flac")

        huge_role = "r" * 500
        huge_utf8_role = "あ" * 100
        huge_source = "s" * 500

        # 1. ImportTrack artists_override invalid role (ASCII)
        res = self.dispatch("ImportTrack", {
            "source_path": dummy_path,
            "artists_override": [{"name": "Tester", "role": huge_role}],
        })
        self.assertValidationError(res, "InvalidValue", "...")
        self.assertLess(len(res["error"]["message"]), 200)
        self.assertNotIn(huge_role, res["error"]["message"])

        # 2. ImportTrack artists_override invalid role (multi-byte UTF-8)
        res_utf8 = self.dispatch("ImportTrack", {
            "source_path": dummy_path,
            "artists_override": [{"name": "Tester", "role": huge_utf8_role}],
        })
        self.assertValidationError(res_utf8, "InvalidValue", "...")
        self.assertLess(len(res_utf8["error"]["message"]), 200)

        # 3. ImportTrack aliases_to_record invalid source
        res_src = self.dispatch("ImportTrack", {
            "source_path": dummy_path,
            "aliases_to_record": [{
                "alias_name": "Alt",
                "canonical_artist_name": "Canon",
                "source": huge_source,
            }],
        })
        self.assertValidationError(res_src, "InvalidValue", "...")
        self.assertLess(len(res_src["error"]["message"]), 200)
        self.assertNotIn(huge_source, res_src["error"]["message"])

        # 4. AddTrackArtist, UpdateTrackArtist, and track.set_artists invalid role
        fake_tid = "11111111-1111-4111-8111-111111111111"
        fake_aid = "22222222-2222-4222-8222-222222222222"

        res_add = self.dispatch("AddTrackArtist", {
            "track_id": fake_tid,
            "artist_id": fake_aid,
            "role": huge_role,
        })
        self.assertValidationError(res_add, "InvalidValue", "...")
        self.assertLess(len(res_add["error"]["message"]), 200)

        res_upd = self.dispatch("UpdateTrackArtist", {
            "track_id": fake_tid,
            "artist_id": fake_aid,
            "role": huge_role,
        })
        self.assertValidationError(res_upd, "InvalidValue", "...")
        self.assertLess(len(res_upd["error"]["message"]), 200)

        res_set = self.dispatch("track.set_artists", {
            "track_id": fake_tid,
            "artists": [{"artist_id": fake_aid, "role": huge_role}],
        })
        self.assertValidationError(res_set, "InvalidValue", "...")
        self.assertLess(len(res_set["error"]["message"]), 200)

    def test_import_track_static_validation_fails_fast_before_staging(self):
        """Invalid overrides/aliases fail with InvalidValue before audio staging/CAS writes."""
        valid_wav_path = os.path.join(self.test_db_dir, "valid_fast_fail.wav")
        self._write_valid_wav(valid_wav_path, duration=0.4, freq=440.0)

        cas_before = self._count_cas_files()
        self.assertEqual(self._count_tmp_files(), 0)

        cases = [
            {"source_path": valid_wav_path, "track_number_override": 0},
            {"source_path": valid_wav_path, "track_number_override": -5},
            {"source_path": valid_wav_path, "title_override": "\u3000  \u00A0"},
            {"source_path": valid_wav_path, "album_override": "\u3000"},
            {"source_path": valid_wav_path, "work_override": "   "},
            {
                "source_path": valid_wav_path,
                "aliases_to_record": [{
                    "alias_name": "\u3000",
                    "canonical_artist_name": "Artist",
                    "source": "manual",
                }],
            },
            {
                "source_path": valid_wav_path,
                "aliases_to_record": [{
                    "alias_name": "Alias",
                    "artist_id": "11111111-1111-4111-8111-111111111111",
                    "canonical_artist_name": "Artist",
                    "source": "manual",
                }],
            },
            {
                "source_path": valid_wav_path,
                "artists_override": [{"name": "Artist", "position": -1}],
            },
            {
                "source_path": valid_wav_path,
                "artists_override": [{"artist_id": "", "name": "Artist"}],
            },
            {"source_path": valid_wav_path, "title_override": "Bad\x00Title"},
            {"source_path": valid_wav_path, "album_override": "Bad\x00Album"},
            {"source_path": valid_wav_path, "work_override": "Bad\x00Work"},
            {
                "source_path": valid_wav_path,
                "artists_override": [{"name": "Bad\x00Artist"}],
            },
            {
                "source_path": valid_wav_path,
                "aliases_to_record": [{
                    "alias_name": "Bad\x00Alias",
                    "canonical_artist_name": "Artist",
                    "source": "manual",
                }],
            },
            {
                "source_path": valid_wav_path,
                "aliases_to_record": [{
                    "alias_name": "Alias",
                    "canonical_artist_name": "Bad\x00Canon",
                    "source": "manual",
                }],
            },
        ]

        for payload in cases:
            res = self.dispatch("ImportTrack", payload)
            is_out_of_range = (
                "track_number_override" in payload
                or any(
                    a.get("position", 0) < 0
                    for a in payload.get("artists_override", [])
                )
            )
            expected_err = "OutOfRange" if is_out_of_range else "InvalidValue"
            self.assertValidationError(res, expected_err)

        self.assertEqual(self._count_cas_files(), cas_before)
        self.assertEqual(self._count_tmp_files(), 0)

        # Sanity check: importing the same valid WAV without invalid overrides writes to objects/
        # (proving _count_cas_files() is non-vacuous) and leaves tmp/ empty.
        ok_res = self.dispatch("ImportTrack", {"source_path": valid_wav_path})
        self.assertResponseCode(ok_res, 200)
        self.assertEqual(self._count_cas_files(), cas_before + 1)
        self.assertEqual(self._count_tmp_files(), 0)

    def test_import_track_embedded_track_number_toggle(self):
        """import_embedded_track_number=False skips embedded TRACK tag unless track_number_override is set."""
        flac_path = os.path.join(self.test_db_dir, "embedded_track_num.flac")
        self._run_ffmpeg([
            "-f", "lavfi", "-i", "sine=frequency=440:duration=0.4",
            "-c:a", "flac",
            "-metadata", "ALBUM=TrackNumToggleAlbum",
            "-metadata", "TRACK=5",
            flac_path,
        ])

        res_disabled = self.dispatch("ImportTrack", {
            "source_path": flac_path,
            "import_embedded_track_number": False,
        })
        self.assertResponseCode(res_disabled, 200)
        get_disabled = self.dispatch("GetTrack", {"id": res_disabled["data"]["track_id"]})
        self.assertResponseCode(get_disabled, 200)
        self.assertIsNone(get_disabled["data"].get("track_number"))

        res_enabled = self.dispatch("ImportTrack", {
            "source_path": flac_path,
            "import_embedded_track_number": True,
        })
        self.assertResponseCode(res_enabled, 200)
        get_enabled = self.dispatch("GetTrack", {"id": res_enabled["data"]["track_id"]})
        self.assertResponseCode(get_enabled, 200)
        self.assertEqual(get_enabled["data"].get("track_number"), 5)

        res_override = self.dispatch("ImportTrack", {
            "source_path": flac_path,
            "import_embedded_track_number": False,
            "track_number_override": 9,
        })
        self.assertResponseCode(res_override, 200)
        get_override = self.dispatch("GetTrack", {"id": res_override["data"]["track_id"]})
        self.assertResponseCode(get_override, 200)
        self.assertEqual(get_override["data"].get("track_number"), 9)

    def test_ingest_asset_propagates_structured_error_type(self):
        """IngestAsset must propagate InvalidValue (400) for missing file and DatabaseError (500) on DB failure."""
        import sqlite3

        missing_path = os.path.join(self.test_db_dir, "does_not_exist.wav")
        res_missing = self.dispatch("IngestAsset", {"source_path": missing_path})
        self.assertValidationError(res_missing, "InvalidValue", "does not exist or is not a regular file")

        wav_path = os.path.join(self.test_db_dir, "ingest_db_err.wav")
        self._write_valid_wav(wav_path, duration=0.4, freq=660.0)
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute(
            "CREATE TRIGGER fail_asset_err_type BEFORE INSERT ON Asset "
            "BEGIN SELECT RAISE(ABORT, 'simulated db error'); END;"
        )
        conn.commit()
        conn.close()
        try:
            res_db = self.dispatch("IngestAsset", {"source_path": wav_path})
            self.assertResponseCode(res_db, 500)
            self.assertEqual(res_db["error"]["type"], "DatabaseError")
        finally:
            conn = sqlite3.connect(db_path)
            conn.execute("DROP TRIGGER IF EXISTS fail_asset_err_type;")
            conn.commit()
            conn.close()


if __name__ == "__main__":
    unittest.main()
