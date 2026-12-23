# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import base64
import os
import sqlite3
import wave
import struct
import subprocess
from base_test_case import BaseLyraTestCase

class TestImportTrack(BaseLyraTestCase):

    def write_dummy_wav(self, filepath, duration=1.0, sample_rate=44100, channels=2, freq=440.0):
        import math
        with wave.open(filepath, 'wb') as wav_file:
            wav_file.setnchannels(channels)
            wav_file.setsampwidth(2) # 16-bit
            wav_file.setframerate(sample_rate)
            num_frames = int(duration * sample_rate)
            samples = []
            for i in range(num_frames):
                sample_val = int(30000.0 * math.sin(2.0 * math.pi * freq * (i / sample_rate)))
                for _ in range(channels):
                    samples.append(sample_val)
            data = struct.pack('<' + 'h' * len(samples), *samples)
            wav_file.writeframes(data)

    def create_tagged_wav(self, filepath, tags: dict, duration=1.0, freq=440.0):
        # First write a temp untagged wav
        temp_wav = filepath + ".temp.wav"
        self.write_dummy_wav(temp_wav, duration=duration, freq=freq)
        
        # Build ffmpeg command
        cmd = ["ffmpeg", "-y", "-i", temp_wav]
        for k, v in tags.items():
            cmd.extend(["-metadata", f"{k}={v}"])
        cmd.append(filepath)
        
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if res.returncode != 0:
            raise RuntimeError(f"ffmpeg failed to write tags: {res.stderr.decode('utf-8')}")
        
        # Clean up temp file
        if os.path.exists(temp_wav):
            os.remove(temp_wav)

    def test_import_track_success(self):
        """Creates a small dummy WAV file with tags, calls dispatch('ImportTrack', {'source_path': ...}),
        and asserts that track, artist, and album records are created and correctly linked."""
        wav_path = os.path.join(self.test_db_dir, "test_success.wav")
        tags = {
            "title": "Success Track",
            "artist": "Success Artist",
            "album": "Success Album",
            "date": "2026-07-14",
            "track": "3/12"
        }
        self.create_tagged_wav(wav_path, tags, duration=1.5, freq=550.0)
        self.assertTrue(os.path.exists(wav_path))

        res = self.dispatch("ImportTrack", {"source_path": wav_path})
        self.assertResponseCode(res, 200)

        track_id = res["data"]["track_id"]
        pcm_hash = res["data"]["pcm_hash"]
        artist_id = res["data"]["artist_id"]
        album_id = res["data"]["album_id"]

        self.assertTrue(len(track_id) > 0)
        self.assertTrue(len(pcm_hash) > 0)
        self.assertTrue(len(artist_id) > 0)
        self.assertTrue(len(album_id) > 0)

        # Check values in SQLite database directly
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cursor = conn.cursor()

        # Check Track
        cursor.execute("SELECT pcm_hash, title, recording_year, recording_month, recording_day, duration FROM Track WHERE id = ?", (track_id,))
        track_row = cursor.fetchone()
        self.assertIsNotNone(track_row)
        self.assertEqual(track_row[0], pcm_hash)
        self.assertEqual(track_row[1], "Success Track")
        self.assertEqual(track_row[2], 2026)
        self.assertEqual(track_row[3], 7)
        self.assertEqual(track_row[4], 14)
        # Duration should be around 1500ms (1.5 seconds)
        self.assertAlmostEqual(track_row[5], 1500, delta=100)

        # Check Artist
        cursor.execute("SELECT name FROM Artist WHERE id = ?", (artist_id,))
        artist_row = cursor.fetchone()
        self.assertIsNotNone(artist_row)
        self.assertEqual(artist_row[0], "Success Artist")

        # Check Album
        cursor.execute("SELECT title FROM Album WHERE id = ?", (album_id,))
        album_row = cursor.fetchone()
        self.assertIsNotNone(album_row)
        self.assertEqual(album_row[0], "Success Album")

        # Check Track-Artist link
        cursor.execute("SELECT artist_id, role, position FROM Track_Artist WHERE track_id = ?", (track_id,))
        ta_rows = cursor.fetchall()
        self.assertEqual(len(ta_rows), 1)
        self.assertEqual(ta_rows[0][0], artist_id)
        self.assertEqual(ta_rows[0][1], "main")
        self.assertEqual(ta_rows[0][2], 0)

        # Check Track-Album link
        cursor.execute("SELECT album_id, position FROM Track_Album WHERE track_id = ?", (track_id,))
        tal_rows = cursor.fetchall()
        self.assertEqual(len(tal_rows), 1)
        self.assertEqual(tal_rows[0][0], album_id)
        self.assertEqual(tal_rows[0][1], 3)

        conn.close()

    def test_import_track_deduplication(self):
        """Imports the same file twice, verifying that duplicate files are not stored in CAS
        and the same Artist and Album entries are reused."""
        wav_path = os.path.join(self.test_db_dir, "test_dedup.wav")
        tags = {
            "title": "Dedup Track",
            "artist": "Shared Artist",
            "album": "Shared Album",
            "date": "2026",
            "track": "1"
        }
        self.create_tagged_wav(wav_path, tags, duration=1.0, freq=770.0)

        # First import
        res1 = self.dispatch("ImportTrack", {"source_path": wav_path})
        self.assertResponseCode(res1, 200)
        track_id1 = res1["data"]["track_id"]
        artist_id1 = res1["data"]["artist_id"]
        album_id1 = res1["data"]["album_id"]

        # Second import from the same path
        res2 = self.dispatch("ImportTrack", {"source_path": wav_path})
        self.assertResponseCode(res2, 200)
        track_id2 = res2["data"]["track_id"]
        artist_id2 = res2["data"]["artist_id"]
        album_id2 = res2["data"]["album_id"]

        # Track IDs should be different (new track instance)
        self.assertNotEqual(track_id1, track_id2)
        # Artist and Album IDs should be the same (deduplicated)
        self.assertEqual(artist_id1, artist_id2)
        self.assertEqual(album_id1, album_id2)

        # Verify database only has one Artist and one Album with those names
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cursor = conn.cursor()

        cursor.execute("SELECT COUNT(*) FROM Artist WHERE name = ?", ("Shared Artist",))
        self.assertEqual(cursor.fetchone()[0], 1)

        cursor.execute("SELECT COUNT(*) FROM Album WHERE title = ?", ("Shared Album",))
        self.assertEqual(cursor.fetchone()[0], 1)

        conn.close()

    def test_import_track_no_tags(self):
        """Imports a file with no tags, verifying it falls back to using the filename as the track title."""
        wav_path = os.path.join(self.test_db_dir, "no_tags_test_filename.wav")
        self.write_dummy_wav(wav_path, duration=1.0, freq=660.0)
        self.assertTrue(os.path.exists(wav_path))

        res = self.dispatch("ImportTrack", {"source_path": wav_path})
        self.assertResponseCode(res, 200)

        track_id = res["data"]["track_id"]
        title = res["data"]["title"]

        self.assertTrue(len(track_id) > 0)
        self.assertEqual(title, "no_tags_test_filename")

        # Let's verify it created no Artist or Album link
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        cursor = conn.cursor()

        cursor.execute("SELECT COUNT(*) FROM Track_Artist WHERE track_id = ?", (track_id,))
        self.assertEqual(cursor.fetchone()[0], 0)

        cursor.execute("SELECT COUNT(*) FROM Track_Album WHERE track_id = ?", (track_id,))
        self.assertEqual(cursor.fetchone()[0], 0)

        conn.close()

    def create_rich_mp3_with_cover_and_lyrics(
        self,
        output_mp3_path,
        tags: dict,
        freq=520.0,
        color="purple",
        cover_size="240x240",
    ):
        cover_jpg_path = output_mp3_path + ".cover.jpg"
        audio_wav_path = output_mp3_path + ".audio.wav"
        try:
            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", f"color=c={color}:s={cover_size}",
                    "-vframes", "1", cover_jpg_path,
                ],
                check=True,
            )
            subprocess.run(
                [
                    "ffmpeg", "-y", "-v", "error",
                    "-f", "lavfi", "-i", f"sine=frequency={freq}:duration=1.2",
                    audio_wav_path,
                ],
                check=True,
            )
            cmd = [
                "ffmpeg", "-y", "-v", "error",
                "-i", audio_wav_path,
                "-i", cover_jpg_path,
                "-map", "0:0", "-map", "1:0",
                "-c:a", "mp3", "-c:v", "copy",
                "-id3v2_version", "3",
                "-disposition:v", "attached_pic",
            ]
            for k, v in tags.items():
                cmd.extend(["-metadata", f"{k}={v}"])
            cmd.append(output_mp3_path)
            subprocess.run(cmd, check=True)
        finally:
            for p in (cover_jpg_path, audio_wav_path):
                if os.path.exists(p):
                    os.remove(p)

    def test_probe_track_metadata_readonly_tags_cover_lyrics_and_cas_dedup(self):
        """Probes a rich MP3 file without mutating DB/CAS, checks thumbnail opt-in,
        and verifies already_in_cas flips from False to True after ImportTrack."""
        mp3_path = os.path.join(self.test_db_dir, "single_filename_fallback.mp3")
        lrc_content = "[00:01.00]夜に駆ける\n[00:04.50]沈むように溶けてゆくように"
        self.create_rich_mp3_with_cover_and_lyrics(
            mp3_path,
            tags={
                "title": "夜に駆ける",
                "artist": "YOASOBI",
                "album_artist": "YOASOBI Project",
                "album": "夜に駆ける",
                "date": "2019-12-15",
                "track": "1/1",
                "lyrics-jpn": lrc_content,
            },
            freq=640.0,
            color="teal",
            cover_size="240x240",
        )

        def snapshot_cas_and_db():
            objects_dir = os.path.join(self.test_db_dir, "objects")
            cas_files = []
            if os.path.exists(objects_dir):
                cas_files = sorted(
                    os.path.join(dp, f)
                    for dp, _, filenames in os.walk(objects_dir)
                    for f in filenames
                )
            db_path = os.path.join(self.test_db_dir, "lyra.db")
            conn = sqlite3.connect(db_path)
            conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
            cursor = conn.cursor()
            counts = {}
            for table in ("Track", "Artist", "Album", "Asset", "Audio", "Image", "Entity_Images", "Text", "Entity_Text"):
                cursor.execute(f"SELECT COUNT(*) FROM {table}")
                counts[table] = cursor.fetchone()[0]
            conn.close()
            return cas_files, counts

        cas_before, counts_before = snapshot_cas_and_db()

        # 1. Default probe (no cover thumbnail)
        res = self.dispatch("ProbeTrackMetadata", {"source_path": mp3_path})
        self.assertResponseCode(res, 200)
        data = res["data"]

        self.assertEqual(data["source_path"], mp3_path)
        self.assertEqual(data["file_name"], "single_filename_fallback.mp3")
        self.assertEqual(data["fallback_title"], "single_filename_fallback")
        self.assertGreater(data["file_size"], 0)
        self.assertEqual(len(data["file_hash"]), 64)
        self.assertFalse(data["already_in_cas"])

        self.assertEqual(data["format"], "MP3")
        self.assertGreater(data["duration"], 0.5)
        self.assertGreater(data["sample_rate"], 0)
        self.assertGreater(data["channels"], 0)

        self.assertEqual(data["title"], "夜に駆ける")
        self.assertEqual(data["artist"], "YOASOBI")
        self.assertEqual(data["album_artist"], "YOASOBI Project")
        self.assertEqual(data["album"], "夜に駆ける")
        self.assertEqual(data["date"], "2019-12-15")
        self.assertEqual(data["recording_year"], 2019)
        self.assertEqual(data["recording_month"], 12)
        self.assertEqual(data["recording_day"], 15)
        self.assertEqual(data["track_number"], "1/1")
        self.assertEqual(data["parsed_track_position"], 1)

        self.assertTrue(data["has_cover_art"])
        self.assertEqual(data["cover_width"], 240)
        self.assertEqual(data["cover_height"], 240)
        self.assertIsNotNone(data["cover_codec"])
        self.assertIsNone(data["cover_thumbnail_base64"])
        self.assertIsNone(data["cover_thumbnail_mime"])

        self.assertEqual(len(data["embedded_lyrics"]), 1)
        self.assertEqual(data["embedded_lyrics"][0]["language"], "jpn")
        self.assertEqual(data["embedded_lyrics"][0]["format"], "lrc")
        self.assertEqual(data["embedded_lyrics"][0]["line_count"], 2)
        self.assertIn("夜に駆ける", data["embedded_lyrics"][0]["preview"])

        # Verify 100% read-only: no DB rows and no CAS objects added by ProbeTrackMetadata
        cas_after_probe, counts_after_probe = snapshot_cas_and_db()
        self.assertEqual(cas_after_probe, cas_before)
        self.assertEqual(counts_after_probe, counts_before)

        # 2. Probe with cover thumbnail enabled (also read-only)
        res_thumb = self.dispatch(
            "ProbeTrackMetadata",
            {"source_path": mp3_path, "include_cover_thumbnail": True, "cover_thumbnail_max_dim": 64},
        )
        self.assertResponseCode(res_thumb, 200)
        thumb_data = res_thumb["data"]
        self.assertEqual(thumb_data["cover_thumbnail_mime"], "image/jpeg")
        self.assertIsNotNone(thumb_data["cover_thumbnail_base64"])
        raw_jpeg = base64.b64decode(thumb_data["cover_thumbnail_base64"])
        self.assertTrue(raw_jpeg.startswith(b"\xff\xd8\xff"))
        cas_after_thumb, counts_after_thumb = snapshot_cas_and_db()
        self.assertEqual(cas_after_thumb, cas_before)
        self.assertEqual(counts_after_thumb, counts_before)

        # 3. Import track, then probe again -> already_in_cas flips to True
        imp_res = self.dispatch("ImportTrack", {"source_path": mp3_path})
        self.assertResponseCode(imp_res, 200)

        res_after = self.dispatch("ProbeTrackMetadata", {"source_path": mp3_path})
        self.assertResponseCode(res_after, 200)
        self.assertTrue(res_after["data"]["already_in_cas"])
        self.assertEqual(res_after["data"]["file_hash"], data["file_hash"])

    def test_probe_track_metadata_validation_and_error_paths(self):
        """Verifies fail-fast validation and error codes for ProbeTrackMetadata."""
        # Missing source_path
        self.assertValidationError(self.dispatch("ProbeTrackMetadata", {}), expected_type="MissingParameter")
        # Empty source_path
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": ""}),
            expected_type="InvalidValue",
        )
        # Non-existent file
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": os.path.join(self.test_db_dir, "missing.flac")}),
            expected_type="InvalidValue",
        )
        # Directory path
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": self.test_db_dir}),
            expected_type="InvalidValue",
        )
        # Non-audio text file
        txt_path = os.path.join(self.test_db_dir, "not_audio.txt")
        with open(txt_path, "w", encoding="utf-8") as f:
            f.write("just plain text")
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": txt_path}),
            expected_type="InvalidValue",
        )

        wav_path = os.path.join(self.test_db_dir, "probe_valid.wav")
        self.write_dummy_wav(wav_path, duration=1.0, freq=440.0)

        # Explicit null and wrong types on optional parameters
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": wav_path, "include_cover_thumbnail": None}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": wav_path, "include_cover_thumbnail": "true"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": wav_path, "cover_thumbnail_max_dim": None}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": wav_path, "cover_thumbnail_max_dim": "128"}),
            expected_type="InvalidValue",
        )
        # Out-of-range cover_thumbnail_max_dim
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": wav_path, "cover_thumbnail_max_dim": 31}),
            expected_type="OutOfRange",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": wav_path, "cover_thumbnail_max_dim": 513}),
            expected_type="OutOfRange",
        )

    def test_import_track_selective_embedded_flags(self):
        """Tests all 6 import_embedded_* flags individually, together, and cover CAS isolation + re-import."""
        # Case 1: Single track where ALBUM == TITLE: disable album only, keep title/artist/date/cover/lyrics
        single_path = os.path.join(self.test_db_dir, "single_no_album.mp3")
        self.create_rich_mp3_with_cover_and_lyrics(
            single_path,
            tags={
                "title": "Single Song",
                "artist": "Single Artist",
                "album": "Single Song",
                "date": "2025-06-20",
                "track": "1/1",
                "lyrics-eng": "Hello single world",
            },
            freq=510.0,
            color="orange",
        )
        res_single = self.dispatch(
            "ImportTrack",
            {"source_path": single_path, "import_embedded_album": False},
        )
        self.assertResponseCode(res_single, 200)
        d_single = res_single["data"]
        self.assertEqual(d_single["title"], "Single Song")
        self.assertIn("artist_id", d_single)
        self.assertNotIn("album_id", d_single)
        self.assertIn("cover_image_hash", d_single)
        self.assertEqual(len(d_single["imported_texts"]), 1)

        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cursor = conn.cursor()
        cursor.execute("SELECT COUNT(*) FROM Album WHERE title = ?", ("Single Song",))
        self.assertEqual(cursor.fetchone()[0], 0)
        cursor.execute("SELECT COUNT(*) FROM Track_Album WHERE track_id = ?", (d_single["track_id"],))
        self.assertEqual(cursor.fetchone()[0], 0)
        cursor.execute("SELECT recording_year, recording_month, recording_day FROM Track WHERE id = ?", (d_single["track_id"],))
        self.assertEqual(cursor.fetchone(), (2025, 6, 20))
        cursor.execute("SELECT COUNT(*) FROM Entity_Images WHERE entity_id = ?", (d_single["track_id"],))
        self.assertEqual(cursor.fetchone()[0], 1)

        # Case 2: All 6 flags False -> raw audio only, filename stem as title, ZERO orphan image assets in CAS/DB
        raw_path = os.path.join(self.test_db_dir, "fallback_raw_stem.mp3")
        self.create_rich_mp3_with_cover_and_lyrics(
            raw_path,
            tags={
                "title": "Ignored Embedded Title",
                "artist": "Ignored Artist",
                "album": "Ignored Album",
                "date": "2024-03-10",
                "track": "4/10",
                "lyrics-eng": "Ignored embedded lyrics",
            },
            freq=730.0,
            color="lime",
        )
        cursor.execute("SELECT COUNT(*) FROM Asset WHERE asset_type = 'image'")
        img_assets_before = cursor.fetchone()[0]
        cursor.execute("SELECT COUNT(*) FROM Image")
        images_before = cursor.fetchone()[0]

        res_raw = self.dispatch(
            "ImportTrack",
            {
                "source_path": raw_path,
                "import_embedded_title": False,
                "import_embedded_artist": False,
                "import_embedded_album": False,
                "import_embedded_date": False,
                "import_embedded_cover": False,
                "import_embedded_lyrics": False,
            },
        )
        self.assertResponseCode(res_raw, 200)
        d_raw = res_raw["data"]
        self.assertEqual(d_raw["title"], "fallback_raw_stem")
        self.assertNotIn("artist_id", d_raw)
        self.assertNotIn("album_id", d_raw)
        self.assertNotIn("cover_image_hash", d_raw)
        self.assertEqual(d_raw["imported_texts"], [])

        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cursor.execute("SELECT title, recording_year, recording_month, recording_day FROM Track WHERE id = ?", (d_raw["track_id"],))
        self.assertEqual(cursor.fetchone(), ("fallback_raw_stem", None, None, None))
        cursor.execute("SELECT COUNT(*) FROM Artist WHERE name = ?", ("Ignored Artist",))
        self.assertEqual(cursor.fetchone()[0], 0)
        cursor.execute("SELECT COUNT(*) FROM Album WHERE title = ?", ("Ignored Album",))
        self.assertEqual(cursor.fetchone()[0], 0)
        cursor.execute("SELECT COUNT(*) FROM Entity_Images WHERE entity_id = ?", (d_raw["track_id"],))
        self.assertEqual(cursor.fetchone()[0], 0)
        # Critical CAS/DB isolation check: no orphan cover image asset or Image record created!
        cursor.execute("SELECT COUNT(*) FROM Asset WHERE asset_type = 'image'")
        self.assertEqual(cursor.fetchone()[0], img_assets_before)
        cursor.execute("SELECT COUNT(*) FROM Image")
        self.assertEqual(cursor.fetchone()[0], images_before)

        # Case 3: Re-importing the SAME file (already in CAS) with import_embedded_cover=True DOES extract & link cover
        res_reimport = self.dispatch(
            "ImportTrack",
            {"source_path": raw_path, "import_embedded_cover": True},
        )
        self.assertResponseCode(res_reimport, 200)
        d_reimport = res_reimport["data"]
        self.assertIn("cover_image_hash", d_reimport)
        self.assertTrue(len(d_reimport["cover_image_hash"]) == 64)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cursor.execute(
            "SELECT image_hash FROM Entity_Images WHERE entity_id = ?",
            (d_reimport["track_id"],),
        )
        row = cursor.fetchone()
        self.assertIsNotNone(row)
        self.assertEqual(row[0], d_reimport["cover_image_hash"])
        conn.close()

    def test_import_track_boolean_flag_validation(self):
        """Rejects non-boolean and explicit null values for all 6 import_embedded_* flags."""
        wav_path = os.path.join(self.test_db_dir, "flag_validation.wav")
        self.write_dummy_wav(wav_path, duration=1.0, freq=440.0)

        flag_keys = [
            "import_embedded_title",
            "import_embedded_artist",
            "import_embedded_album",
            "import_embedded_date",
            "import_embedded_cover",
            "import_embedded_lyrics",
        ]
        for key in flag_keys:
            for bad_val in (None, "false", 0, []):
                res = self.dispatch("ImportTrack", {"source_path": wav_path, key: bad_val})
                self.assertValidationError(res, expected_type="InvalidValue")

    def test_audit_remediation_regressions(self):
        """Regression tests for adversarial audit findings:
        1. ImportTrack rejects URL/directory/missing paths; Probe/Import handle leading '-' & ':' paths.
        2. Dedup IngestAsset after ImportTrack(import_embedded_cover=False) still extracts cover art.
        3. Date/track parsing trims whitespace and never produces orphan month/day values.
        4. Extensionless audio file returns non-empty format; BOM+whitespace lyrics are filtered out.
        5. Negative fuzzing (source_path null/control chars, bool/float max_dim, CJK >120B preview) & single-flag isolation.
        """
        # 1a. ImportTrack rejects URL, directory, and nonexistent path fast
        for bad_path in (
            "http://127.0.0.1:1/ssrf.mp3",
            "concat:/etc/passwd",
            self.test_db_dir,
            os.path.join(self.test_db_dir, "does_not_exist.wav"),
        ):
            self.assertValidationError(
                self.dispatch("ImportTrack", {"source_path": bad_path}),
                expected_type="InvalidValue",
            )

        # 1b. Leading '-' and ':' in filename work for both ProbeTrackMetadata and ImportTrack
        tricky_path = os.path.join(self.test_db_dir, "-01: tricky_track.wav")
        self.write_dummy_wav(tricky_path, duration=0.8, freq=480.0)
        res_tricky_probe = self.dispatch("ProbeTrackMetadata", {"source_path": tricky_path})
        self.assertResponseCode(res_tricky_probe, 200)
        self.assertEqual(res_tricky_probe["data"]["fallback_title"], "-01: tricky_track")
        res_tricky_imp = self.dispatch("ImportTrack", {"source_path": tricky_path})
        self.assertResponseCode(res_tricky_imp, 200)

        # 2. ImportTrack(import_embedded_cover=False) followed by IngestAsset on same file extracts cover art
        dedup_cover_mp3 = os.path.join(self.test_db_dir, "dedup_ingest_cover.mp3")
        self.create_rich_mp3_with_cover_and_lyrics(
            dedup_cover_mp3,
            tags={"title": "Dedup Cover", "artist": "Dedup Artist"},
            freq=610.0,
            color="cyan",
        )
        r_no_cov = self.dispatch(
            "ImportTrack",
            {"source_path": dedup_cover_mp3, "import_embedded_cover": False},
        )
        self.assertResponseCode(r_no_cov, 200)
        self.assertNotIn("cover_image_hash", r_no_cov["data"])

        r_ingest = self.dispatch("IngestAsset", {"source_path": dedup_cover_mp3})
        self.assertResponseCode(r_ingest, 200)
        self.assertIn("cover_image_hash", r_ingest["data"])
        self.assertEqual(len(r_ingest["data"]["cover_image_hash"]), 64)

        # 3. Date & track parsing edge cases (orphan month/day, leading whitespace, YYYY-MM)
        def probe_tagged_flac(name, tags):
            flac_path = os.path.join(self.test_db_dir, name)
            tmp_wav = flac_path + ".src.wav"
            self.write_dummy_wav(tmp_wav, duration=0.6, freq=440.0)
            cmd = ["ffmpeg", "-y", "-v", "error", "-i", tmp_wav]
            for k, v in tags.items():
                cmd.extend(["-metadata", f"{k}={v}"])
            cmd.extend(["-f", "flac", flac_path])
            subprocess.run(cmd, check=True)
            os.remove(tmp_wav)
            return flac_path, self.dispatch("ProbeTrackMetadata", {"source_path": flac_path})

        _, r_bad_yr = probe_tagged_flac("bad_year.flac", {"date": "abcd-07-14"})
        self.assertResponseCode(r_bad_yr, 200)
        self.assertIsNone(r_bad_yr["data"]["recording_year"])
        self.assertIsNone(r_bad_yr["data"]["recording_month"])
        self.assertIsNone(r_bad_yr["data"]["recording_day"])

        _, r_bad_mo = probe_tagged_flac("bad_month.flac", {"date": "2026-99-14"})
        self.assertResponseCode(r_bad_mo, 200)
        self.assertEqual(r_bad_mo["data"]["recording_year"], 2026)
        self.assertIsNone(r_bad_mo["data"]["recording_month"])
        self.assertIsNone(r_bad_mo["data"]["recording_day"])

        _, r_ws = probe_tagged_flac("ws_date_track.flac", {"date": " 2026-07-14 ", "track": " 3/12"})
        self.assertResponseCode(r_ws, 200)
        self.assertEqual(r_ws["data"]["recording_year"], 2026)
        self.assertEqual(r_ws["data"]["recording_month"], 7)
        self.assertEqual(r_ws["data"]["recording_day"], 14)
        self.assertEqual(r_ws["data"]["parsed_track_position"], 3)

        _, r_ym = probe_tagged_flac("year_month.flac", {"date": "2026-07"})
        self.assertResponseCode(r_ym, 200)
        self.assertEqual(r_ym["data"]["recording_year"], 2026)
        self.assertEqual(r_ym["data"]["recording_month"], 7)
        self.assertIsNone(r_ym["data"]["recording_day"])

        # 4. Extensionless FLAC returns "FLAC" format; BOM+whitespace lyrics ignored; >120B CJK preview safely truncated
        long_cjk = "あ" * 60  # 180 bytes in UTF-8
        _, r_extless = probe_tagged_flac(
            "extensionless_flac_file",
            {
                "lyrics-jpn": long_cjk,
                "lyrics-eng": "\ufeff   \n  ",
            },
        )
        self.assertResponseCode(r_extless, 200)
        self.assertEqual(r_extless["data"]["format"], "FLAC")
        self.assertIsNone(r_extless["data"]["album_artist"])
        self.assertEqual(len(r_extless["data"]["embedded_lyrics"]), 1)
        self.assertEqual(r_extless["data"]["embedded_lyrics"][0]["language"], "jpn")
        self.assertTrue(r_extless["data"]["embedded_lyrics"][0]["preview"].endswith("..."))
        self.assertLessEqual(len(r_extless["data"]["embedded_lyrics"][0]["preview"].encode("utf-8")), 123)

        # 4b. album_artist variants: Vorbis ALBUMARTIST (no underscore) and whitespace-only -> None
        _, r_albumartist_alias = probe_tagged_flac(
            "albumartist_alias.flac",
            {"albumartist": "Fallback Album Artist"},
        )
        self.assertResponseCode(r_albumartist_alias, 200)
        self.assertEqual(r_albumartist_alias["data"]["album_artist"], "Fallback Album Artist")

        _, r_albumartist_ws = probe_tagged_flac(
            "albumartist_ws.flac",
            {"album_artist": "   "},
        )
        self.assertResponseCode(r_albumartist_ws, 200)
        self.assertIsNone(r_albumartist_ws["data"]["album_artist"])

        # 5. Negative fuzzing on ProbeTrackMetadata & single-flag isolation on ImportTrack
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": None}),
            expected_type="MissingParameter",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": "bad\npath.wav"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": tricky_path, "cover_thumbnail_max_dim": True}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": tricky_path, "cover_thumbnail_max_dim": 64.5}),
            expected_type="InvalidValue",
        )

        # Individual flag isolation checks (title=False only, artist=False only, date=False only)
        iso_path = os.path.join(self.test_db_dir, "iso_stem_name.mp3")
        self.create_rich_mp3_with_cover_and_lyrics(
            iso_path,
            tags={"title": "Iso Title", "artist": "Iso Artist", "album": "Iso Album", "date": "2023-05-09"},
            freq=580.0,
            color="magenta",
        )
        r_no_title = self.dispatch("ImportTrack", {"source_path": iso_path, "import_embedded_title": False})
        self.assertResponseCode(r_no_title, 200)
        self.assertEqual(r_no_title["data"]["title"], "iso_stem_name")
        self.assertIn("artist_id", r_no_title["data"])
        self.assertIn("album_id", r_no_title["data"])

        r_no_artist = self.dispatch("ImportTrack", {"source_path": iso_path, "import_embedded_artist": False})
        self.assertResponseCode(r_no_artist, 200)
        self.assertEqual(r_no_artist["data"]["title"], "Iso Title")
        self.assertNotIn("artist_id", r_no_artist["data"])
        self.assertIn("album_id", r_no_artist["data"])

        r_no_date = self.dispatch("ImportTrack", {"source_path": iso_path, "import_embedded_date": False})
        self.assertResponseCode(r_no_date, 200)
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cursor = conn.cursor()
        cursor.execute(
            "SELECT recording_year, recording_month, recording_day FROM Track WHERE id = ?",
            (r_no_date["data"]["track_id"],),
        )
        self.assertEqual(cursor.fetchone(), (None, None, None))
        conn.close()

    def test_wave1b_import_null_and_bom_lyrics_regressions(self):
        """Wave 1B: ImportTrack rejects explicit null source_type/note and normalizes BOM+CRLF lyrics before LRC detection."""
        flac_path = os.path.join(self.test_db_dir, "bom_crlf_lrc.flac")
        bom_crlf_lrc = "\ufeff[00:01.00]First line\r\n[00:02.50]Second line\r\n"
        cmd = [
            "ffmpeg", "-y", "-v", "error",
            "-f", "lavfi", "-i", "sine=frequency=523.25:duration=0.4",
            "-c:a", "flac",
            "-metadata", "title=BOM Lyrics Track",
            "-metadata", f"lyrics-eng={bom_crlf_lrc}",
            flac_path,
        ]
        subprocess.run(cmd, check=True)

        # 1. Explicit null source_type and note must be rejected with 400 InvalidValue
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": flac_path, "source_type": None}),
            expected_type="InvalidValue",
            expected_message_content="must not be null",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": flac_path, "note": None}),
            expected_type="InvalidValue",
            expected_message_content="must not be null",
        )

        # 2. Import succeeds and detects format == "lrc" after stripping UTF-8 BOM & normalizing CRLF
        res = self.dispatch("ImportTrack", {"source_path": flac_path})
        self.assertResponseCode(res, 200)
        imported_texts = res["data"].get("imported_texts", [])
        self.assertEqual(len(imported_texts), 1)
        self.assertEqual(imported_texts[0]["format"], "lrc")
        text_res = self.dispatch("text.get", {"text_hash": imported_texts[0]["text_hash"]})
        self.assertResponseCode(text_res, 200)
        body = text_res["data"]["content"]
        self.assertFalse(body.startswith("\ufeff"))
        self.assertNotIn("\r", body)
