# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import math
import os
import sqlite3
import struct
import subprocess
import uuid
import wave
from base_test_case import BaseLyraTestCase

class TesttrackController(BaseLyraTestCase):

    def _create_track_fixture(self, seed: str, title: str, **extra):
        pcm_hash = self.valid_pcm_hash(seed)
        self.ensure_audio(pcm_hash)
        params = {"pcm_hash": pcm_hash, "title": title}
        params.update(extra)
        res = self.dispatch("CreateTrack", params)
        self.assertResponseCode(res, 201)
        return res

    # -----------
    # Create Test
    # -----------
    def test_track_create_success(self):
        """Test successful Track creation"""
        pcm_hash = self.valid_pcm_hash("fake_pcm_hash_123")
        self.ensure_audio(pcm_hash)
        title = "Automated Test Track"
        res = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": title, "duration": 180})
        
        self.assertResponseCode(res, 201)
        self.assertEqual(res["data"]["pcm_hash"], pcm_hash)
        self.assertEqual(res["data"]["title"], title)

    def test_track_create_missing_required(self):
        """Test missing required Track fields (pcm_hash): Should return 400 (MissingParameter)"""
        res = self.dispatch("CreateTrack", {"title": "Missing Hash Track"})
        self.assertValidationError(res, expected_type="MissingParameter")

    def test_track_create_type_mismatch(self):
        """Test Track creation with invalid parameter types (e.g., duration as string): Should return 400"""
        res = self.dispatch("CreateTrack", {"pcm_hash": self.valid_pcm_hash("hash_456"), "duration": "invalid_type_str"})
        self.assertValidationError(res, expected_type="InvalidValue")

    # --------
    # Get Test
    # --------

    def test_track_get_success(self):
        """Test successful retrieval of an existing Track"""
        pcm_hash = self.valid_pcm_hash("fake_pcm_hash_get")
        self.ensure_audio(pcm_hash)
        res_create = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": "Get Target Track"})
        self.assertResponseCode(res_create, 201)

        res_get = self.dispatch("GetTrack", {"id": res_create["data"]["id"]})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["id"], res_create["data"]["id"])
        self.assertEqual(res_get["data"]["pcm_hash"], pcm_hash)

    def test_track_get_invalid_uuid(self):
        """Test fetching Track with invalid UUID format: Should trigger validation error"""
        res = self.dispatch("GetTrack", {"id": "invalid-uuid"})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_track_get_not_found(self):
        """Test fetching a non-existent Track: Should return 404 (TrackNotFound)"""
        res = self.dispatch("GetTrack", {"id": str(uuid.uuid4())})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "TrackNotFound")

    # -----------
    # Update Test
    # -----------

    def test_track_update_success(self):
        """Test successful update of an existing track"""
        res_create = self._create_track_fixture("PCM Hash Update", "Track Title")

        updated_title = "Updated Track Name"
        real_id = res_create["data"]["id"]
        res_update = self.dispatch("UpdateTrack", {"id": real_id, "title": updated_title})
        self.assertResponseCode(res_update, 200)
        
        res_get = self.dispatch("GetTrack", {"id": real_id})
        self.assertEqual(res_get["data"]["title"], updated_title)

    def test_track_update_no_fields(self):
        """Test track update with valid ID but no update fields: Should return 400"""
        real_id = str(uuid.uuid4())
        res = self.dispatch("UpdateTrack", {"id": real_id, "invalid_field": "A value"})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_track_update_not_exist_uuid(self):
        """Test an not-exist uuid"""
        updated_title = "Updated Title"
        unexist_id = str(uuid.uuid4())
        res_update = self.dispatch("UpdateTrack", {"id": unexist_id, "title": updated_title})
        self.assertResponseCode(res_update, 404)
        self.assertEqual(res_update["error"]["type"], "TrackNotFound")

    # ------------------
    # Track-Artist Tests
    # ------------------
    
    def test_add_track_artist_success(self):
        """Test successful addition of a track-artist relation"""
        res_track = self._create_track_fixture("Hash TA 1", "Track TA 1")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist 1"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]
        
        res_add = self.dispatch("AddTrackArtist", {
            "track_id": track_id, 
            "artist_id": artist_id,
            "role": "main",
            "position": 1
        })
        self.assertResponseCode(res_add, 201)
        self.assertEqual(res_add["data"]["track_id"], track_id)
        self.assertEqual(res_add["data"]["artist_id"], artist_id)
        self.assertEqual(res_add["data"]["role"], "main")
        self.assertEqual(res_add["data"]["position"], 1)

    def test_remove_track_artist_success(self):
        """Test successful removal of a track-artist relation"""
        res_track = self._create_track_fixture("Hash TA 2", "Track TA 2")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist 2"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]
        
        self.dispatch("AddTrackArtist", {
            "track_id": track_id, 
            "artist_id": artist_id,
            "role": "featured"
        })
        
        res_remove = self.dispatch("RemoveTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id
        })
        self.assertResponseCode(res_remove, 200)

    def test_update_track_artist_success(self):
        """Test successful update of a track-artist relation"""
        res_track = self._create_track_fixture("Hash TA 3", "Track TA 3")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist 3"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]
        
        self.dispatch("AddTrackArtist", {
            "track_id": track_id, 
            "artist_id": artist_id,
            "role": "performer",
            "position": 5
        })
        
        res_update = self.dispatch("UpdateTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "producer"
        })
        self.assertResponseCode(res_update, 200)
        self.assertEqual(res_update["data"]["role"], "producer")

    def test_add_track_artist_invalid_role(self):
        """Test adding track artist with invalid role (e.g. vocalist): Should return 400 InvalidValue"""
        res_track = self._create_track_fixture("Hash TA 4", "Track TA 4")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist 4"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]

        res_add = self.dispatch("AddTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "vocalist",
            "position": 1
        })
        self.assertValidationError(res_add, expected_type="InvalidValue")

    def test_update_track_artist_invalid_role(self):
        """Test updating track artist with invalid role (e.g. vocalist): Should return 400 InvalidValue"""
        res_track = self._create_track_fixture("Hash TA 5", "Track TA 5")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist 5"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]

        self.dispatch("AddTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "main",
            "position": 1
        })

        res_update = self.dispatch("UpdateTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "vocalist"
        })
        self.assertValidationError(res_update, expected_type="InvalidValue")

    def test_update_track_artist_rejects_explicit_null_role_or_position(self):
        """Test UpdateTrackArtist rejects explicit null role or position with 400 InvalidValue"""
        res_track = self._create_track_fixture("Hash TA Null", "Track TA Null")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist Null Test"})
        self.assertResponseCode(res_artist, 201)
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]

        res_add = self.dispatch("AddTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "main",
            "position": 1
        })
        self.assertResponseCode(res_add, 201)

        res_null_role = self.dispatch("UpdateTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": None,
            "position": 1
        })
        self.assertEqual(res_null_role["code"], 400)
        self.assertEqual(res_null_role["error"]["type"], "InvalidValue")

        res_null_pos = self.dispatch("UpdateTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "featured",
            "position": None
        })
        self.assertEqual(res_null_pos["code"], 400)
        self.assertEqual(res_null_pos["error"]["type"], "InvalidValue")

    def test_add_track_artist_track_not_found(self):
        """Test AddTrackArtist with non-existent track ID: Should return 404 (TrackNotFound)"""
        res_artist = self.dispatch("CreateArtist", {"name": "Artist For Track NF"})
        artist_id = res_artist["data"]["id"]
        non_existent_track_id = str(uuid.uuid4())
        
        res = self.dispatch("AddTrackArtist", {
            "track_id": non_existent_track_id,
            "artist_id": artist_id,
            "role": "main"
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "TrackNotFound")

    def test_add_track_artist_artist_not_found(self):
        """Test AddTrackArtist with non-existent artist ID: Should return 404 (ArtistNotFound)"""
        res_track = self._create_track_fixture("Hash TA NF 1", "Track For Artist NF")
        track_id = res_track["data"]["id"]
        non_existent_artist_id = str(uuid.uuid4())
        
        res = self.dispatch("AddTrackArtist", {
            "track_id": track_id,
            "artist_id": non_existent_artist_id,
            "role": "main"
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "ArtistNotFound")

    def test_update_track_artist_relation_not_found(self):
        """Test UpdateTrackArtist with non-existent relation: Should return 404 (RelationNotFound)"""
        res_track = self._create_track_fixture("Hash TA NF 2", "Track For Relation NF")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist For Relation NF"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]
        
        res = self.dispatch("UpdateTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id,
            "role": "producer"
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "RelationNotFound")
        self.assertEqual(res["error"]["message"], "Relation between Track and Artist not found.")

    def test_remove_track_artist_relation_not_found(self):
        """Test RemoveTrackArtist with non-existent relation: Should return 404 (RelationNotFound)"""
        res_track = self._create_track_fixture("Hash TA NF 3", "Track For Relation NF 2")
        res_artist = self.dispatch("CreateArtist", {"name": "Artist For Relation NF 2"})
        track_id = res_track["data"]["id"]
        artist_id = res_artist["data"]["id"]
        
        res = self.dispatch("RemoveTrackArtist", {
            "track_id": track_id,
            "artist_id": artist_id
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "RelationNotFound")
        self.assertEqual(res["error"]["message"], "Relation between Track and Artist not found.")

    def test_track_create_invalid_date(self):
        """Test track creation with invalid recording month or day (OutOfRange)"""
        # Invalid month 13
        res = self.dispatch("CreateTrack", {
            "pcm_hash": self.valid_pcm_hash("track_invalid_month"),
            "title": "Invalid Month Track",
            "recording_month": 13
        })
        self.assertValidationError(res, expected_type="OutOfRange")
        self.assertIn("out of reasonable month range", res["error"]["message"])

        # Invalid day 32
        res2 = self.dispatch("CreateTrack", {
            "pcm_hash": self.valid_pcm_hash("track_invalid_day"),
            "title": "Invalid Day Track",
            "recording_day": 32
        })
        self.assertValidationError(res2, expected_type="OutOfRange")
        self.assertIn("out of reasonable day range", res2["error"]["message"])

        # Negative month -1
        res3 = self.dispatch("CreateTrack", {
            "pcm_hash": self.valid_pcm_hash("track_negative_month"),
            "title": "Negative Month Track",
            "recording_month": -1
        })
        self.assertValidationError(res3, expected_type="OutOfRange")

        # Invalid type for day (String)
        res4 = self.dispatch("CreateTrack", {
            "pcm_hash": self.valid_pcm_hash("track_string_day"),
            "title": "String Day Track",
            "recording_day": "15"
        })
        self.assertValidationError(res4, expected_type="InvalidValue")

    def test_track_update_full_validation(self):
        """Test UpdateTrack validates work_id UUID, dates, types, empty strings, and SingleLineText fields."""
        res_create = self._create_track_fixture("pcm_upd_val", "Valid Track")
        track_id = res_create["data"]["id"]

        # Invalid work_id UUID
        self.assertValidationError(
            self.dispatch("UpdateTrack", {"id": track_id, "work_id": "not-a-uuid"}),
            expected_type="InvalidValue",
            expected_message_content="not a valid UUID",
        )

        # Out-of-range year / month / day
        for bad_date, expected_msg in (
            ({"id": track_id, "recording_year": 0}, "reasonable year range"),
            ({"id": track_id, "recording_year": 3001}, "reasonable year range"),
            ({"id": track_id, "recording_month": 0}, "reasonable month range"),
            ({"id": track_id, "recording_month": 13}, "reasonable month range"),
            ({"id": track_id, "recording_day": 0}, "reasonable day range"),
            ({"id": track_id, "recording_day": 32}, "reasonable day range"),
        ):
            self.assertValidationError(
                self.dispatch("UpdateTrack", bad_date),
                expected_type="OutOfRange",
                expected_message_content=expected_msg,
            )

        # Wrong type duration -> InvalidValue (not InvalidCommandFormat)
        self.assertValidationError(
            self.dispatch("UpdateTrack", {"id": track_id, "duration": "180"}),
            expected_type="InvalidValue",
            expected_message_content="not a expected type",
        )

        # Control characters in SingleLineText fields -> InvalidValue
        for field in ("title", "recording_location", "isrc", "musicbrainz_id", "ytm_id", "spotify_id"):
            for bad in ("bad\nval", "bad\tval", "bad\x1bval", "bad\x00val", "bad\u0085val"):
                self.assertValidationError(
                    self.dispatch("UpdateTrack", {"id": track_id, field: bad}),
                    expected_type="InvalidValue",
                    expected_message_content="must be valid UTF-8 without control characters",
                )
        for bad in ("bad\nval", "bad\tval", "bad\x1bval", "bad\x00val", "bad\u0085val"):
            self.assertValidationError(
                self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": bad}),
                expected_type="InvalidValue",
            )

        # Empty optional strings rejected
        for field in ("title", "work_id", "isrc"):
            self.assertValidationError(
                self.dispatch("UpdateTrack", {"id": track_id, field: ""}),
                expected_type="InvalidValue",
                expected_message_content="should not be empty",
            )

    def _create_tagged_wav(self, filename, tags):
        raw_path = os.path.join(self.test_db_dir, f"raw_{uuid.uuid4().hex[:8]}.wav")
        out_path = os.path.join(self.test_db_dir, filename)
        sample_rate = 48000
        num_frames = int(0.25 * sample_rate)
        with wave.open(raw_path, "wb") as wf:
            wf.setnchannels(2)
            wf.setsampwidth(2)
            wf.setframerate(sample_rate)
            samples = [int(15000.0 * math.sin(2.0 * math.pi * 440.0 * (i / sample_rate)))
                       for i in range(num_frames) for _ in range(2)]
            wf.writeframes(struct.pack("<" + "h" * len(samples), *samples))
        cmd = ["ffmpeg", "-y", "-v", "error", "-i", raw_path]
        for k, v in tags.items():
            cmd.extend(["-metadata", f"{k}={v}"])
        cmd.append(out_path)
        subprocess.run(cmd, check=True)
        os.remove(raw_path)
        return out_path

    def test_track_hydration_full_and_null(self):
        """Test GetTrack returns hydrated derived fields when linked and NULL when unlinked."""
        # 1. Unlinked track: derived fields must be None and backward-compatible fields intact
        res_plain = self._create_track_fixture("pcm-plain-hydration", "Plain Track")
        plain_id = res_plain["data"]["id"]

        res_get_plain = self.dispatch("GetTrack", {"id": plain_id})
        self.assertResponseCode(res_get_plain, 200)
        pdata = res_get_plain["data"]
        self.assertEqual(pdata["id"], plain_id)
        self.assertEqual(pdata["title"], "Plain Track")
        for key in ("artist_name", "album_title", "work_title", "format", "sample_rate", "bit_depth", "track_number"):
            self.assertIn(key, pdata)
            self.assertIsNone(pdata[key])

        # 2. Track linked to Audio with sample_rate=0, bit_depth=0 -> coerced to None (not 0)
        pcm_zero = self.valid_pcm_hash("pcm-zero-specs")
        self.dispatch("CreateAudio", {"pcm_hash": pcm_zero, "sample_rate": 0, "bit_depth": 0})
        res_zero = self.dispatch("CreateTrack", {"pcm_hash": pcm_zero, "title": "Zero Specs Track"})
        self.assertResponseCode(res_zero, 201)
        res_get_zero = self.dispatch("GetTrack", {"id": res_zero["data"]["id"]})
        self.assertResponseCode(res_get_zero, 200)
        self.assertIsNone(res_get_zero["data"]["sample_rate"])
        self.assertIsNone(res_get_zero["data"]["bit_depth"])

        # 3. Fully linked track via ImportTrack + Work
        wav_path = self._create_tagged_wav("hydrated.wav", {
            "title": "Hydrated Song",
            "artist": "Hydrated Artist",
            "album": "Hydrated Album",
            "track": "4/10",
        })
        res_imp = self.dispatch("ImportTrack", {"source_path": wav_path})
        self.assertResponseCode(res_imp, 200)
        track_id = res_imp["data"]["track_id"]

        res_work = self.dispatch("CreateWork", {"title": "Hydrated Work"})
        self.assertResponseCode(res_work, 201)
        work_id = res_work["data"]["id"]
        self.assertResponseCode(self.dispatch("UpdateTrack", {"id": track_id, "work_id": work_id}), 200)

        res_get = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(res_get, 200)
        tdata = res_get["data"]
        self.assertEqual(tdata["title"], "Hydrated Song")
        self.assertEqual(tdata["artist_name"], "Hydrated Artist")
        self.assertEqual(tdata["album_title"], "Hydrated Album")
        self.assertEqual(tdata["work_title"], "Hydrated Work")
        self.assertEqual(tdata["format"], "WAV")
        self.assertEqual(tdata["sample_rate"], 48000)
        self.assertEqual(tdata["bit_depth"], 16)
        self.assertEqual(tdata["track_number"], 4)

    def test_track_work_id_unlink_and_work_not_found(self):
        """Test UpdateTrack explicit work_id=null unlink and WorkNotFound (404) symmetry on CreateTrack/UpdateTrack."""
        missing_work_id = str(uuid.uuid4())

        # CreateTrack with non-existent work_id -> 404 WorkNotFound (not 500 DatabaseError)
        pcm_work_missing = self.valid_pcm_hash("pcm-work-missing")
        self.ensure_audio(pcm_work_missing)
        res_create_missing = self.dispatch("CreateTrack", {
            "pcm_hash": pcm_work_missing,
            "title": "Missing Work Track",
            "work_id": missing_work_id,
        })
        self.assertResponseCode(res_create_missing, 404)
        self.assertEqual(res_create_missing["error"]["type"], "WorkNotFound")

        # Wrong-entity-type UUID (Artist UUID) as work_id -> 404 WorkNotFound
        artist_id = self.dispatch("CreateArtist", {"name": "Not A Work"})["data"]["id"]
        pcm_work_wrong = self.valid_pcm_hash("pcm-work-wrong-type")
        self.ensure_audio(pcm_work_wrong)
        res_create_wrong = self.dispatch("CreateTrack", {
            "pcm_hash": pcm_work_wrong,
            "title": "Wrong Work Type Track",
            "work_id": artist_id,
        })
        self.assertResponseCode(res_create_wrong, 404)
        self.assertEqual(res_create_wrong["error"]["type"], "WorkNotFound")

        # Create valid Work and Track linked to it
        work_id = self.dispatch("CreateWork", {"title": "Goldberg Variations"})["data"]["id"]
        res_create = self._create_track_fixture("pcm-work-linked", "Aria", work_id=work_id)
        track_id = res_create["data"]["id"]

        res_get = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["work_id"], work_id)
        self.assertEqual(res_get["data"]["work_title"], "Goldberg Variations")

        # UpdateTrack with non-existent work_id -> 404 WorkNotFound and original link preserved
        res_upd_missing = self.dispatch("UpdateTrack", {"id": track_id, "work_id": missing_work_id})
        self.assertResponseCode(res_upd_missing, 404)
        self.assertEqual(res_upd_missing["error"]["type"], "WorkNotFound")
        self.assertEqual(self.dispatch("GetTrack", {"id": track_id})["data"]["work_id"], work_id)

        # UpdateTrack with empty string work_id still rejected with 400 InvalidValue
        self.assertValidationError(
            self.dispatch("UpdateTrack", {"id": track_id, "work_id": ""}),
            expected_type="InvalidValue",
        )

        # UpdateTrack with explicit work_id: None clears work_id to SQL NULL
        res_unlink = self.dispatch("UpdateTrack", {"id": track_id, "work_id": None})
        self.assertResponseCode(res_unlink, 200)
        res_after = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(res_after, 200)
        self.assertIsNone(res_after["data"]["work_id"])
        self.assertIsNone(res_after["data"]["work_title"])

        # Verify SQL NULL in SQLite
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cur = conn.cursor()
        self.assertIsNone(cur.execute("SELECT work_id FROM Track WHERE id = ?", (track_id,)).fetchone()[0])
        conn.close()

        # Idempotent unlink when already NULL -> 200
        res_unlink_again = self.dispatch("UpdateTrack", {"id": track_id, "work_id": None})
        self.assertResponseCode(res_unlink_again, 200)

        # Updating a non-existent track with a non-existent work_id must fail on missing Track first (not 404 WorkNotFound)
        missing_track_id = str(uuid.uuid4())
        res_missing_track_and_work = self.dispatch("UpdateTrack", {
            "id": missing_track_id,
            "work_id": missing_work_id,
        })
        self.assertResponseCode(res_missing_track_and_work, 404)
        self.assertEqual(res_missing_track_and_work["error"]["type"], "TrackNotFound")

        # Updating a non-existent track with explicit work_id=null must also fail on missing Track
        res_missing_track_null_work = self.dispatch("UpdateTrack", {
            "id": missing_track_id,
            "work_id": None,
        })
        self.assertResponseCode(res_missing_track_null_work, 404)
        self.assertEqual(res_missing_track_null_work["error"]["type"], "TrackNotFound")

    def test_position_null_rejected_in_set_artists_and_import(self):
        """Explicit position: null must be rejected with 400 InvalidValue in track.set_artists and ImportTrack."""
        res_track = self._create_track_fixture("pcm-pos-null-sym", "Sym Position Null Track")
        track_id = res_track["data"]["id"]

        res_set = self.dispatch("track.set_artists", {
            "track_id": track_id,
            "artists": [{"name": "Null Pos Artist", "role": "main", "position": None}],
        })
        self.assertValidationError(res_set, expected_type="InvalidValue")

        res_imp = self.dispatch("ImportTrack", {
            "source_path": "/nonexistent/path.flac",
            "artists_override": [{"name": "Null Pos Artist", "role": "main", "position": None}],
        })
        self.assertValidationError(res_imp, expected_type="InvalidValue")

    def test_import_embedded_track_number_validation(self):
        """ImportTrack must reject null or non-boolean import_embedded_track_number with 400 InvalidValue."""
        for bad_val in (None, "true", 1):
            res = self.dispatch("ImportTrack", {
                "source_path": "/nonexistent/path.flac",
                "import_embedded_track_number": bad_val,
            })
            self.assertValidationError(res, expected_type="InvalidValue")

    def test_track_handler_max_length_limits(self):
        """Single-line metadata fields enforce max_length=512; source_path enforces max_length=4096."""
        too_long_513 = "a" * 513
        too_long_4097 = "/" + ("a" * 4096)
        pcm_hash = self.valid_pcm_hash("pcm-max-len-check")
        self.ensure_audio(pcm_hash)

        for field in ("title", "recording_location", "isrc", "musicbrainz_id", "ytm_id", "spotify_id"):
            res_create = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, field: too_long_513})
            self.assertValidationError(res_create, expected_type="InvalidValue")

        res_ok = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": "Short Title"})
        self.assertResponseCode(res_ok, 201)
        track_id = res_ok["data"]["id"]

        for field in ("title", "recording_location", "isrc", "musicbrainz_id", "ytm_id", "spotify_id"):
            res_upd = self.dispatch("UpdateTrack", {"id": track_id, field: too_long_513})
            self.assertValidationError(res_upd, expected_type="InvalidValue")

        self.assertValidationError(
            self.dispatch("GetTracksByTitle", {"title": too_long_513}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ListTracks", {"search": too_long_513}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ProbeTrackMetadata", {"source_path": too_long_4097}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": too_long_4097}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": "/valid/path.flac", "source_type": too_long_513}),
            expected_type="InvalidValue",
        )
        # Exact 512-byte boundary is accepted on CreateTrack.title
        res_exact_512 = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": "a" * 512})
        self.assertResponseCode(res_exact_512, 201)
        # 513-byte rejection on ImportTrack override and alias fields
        for override_field in ("title_override", "album_override", "work_override"):
            self.assertValidationError(
                self.dispatch("ImportTrack", {"source_path": "/valid/path.flac", override_field: too_long_513}),
                expected_type="InvalidValue",
            )
        self.assertValidationError(
            self.dispatch("ImportTrack", {
                "source_path": "/valid/path.flac",
                "artists_override": [{"name": too_long_513}],
            }),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {
                "source_path": "/valid/path.flac",
                "aliases_to_record": [{"alias_name": too_long_513, "canonical_artist_name": "Canon"}],
            }),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {
                "source_path": "/valid/path.flac",
                "aliases_to_record": [{"alias_name": "Alt", "canonical_artist_name": too_long_513}],
            }),
            expected_type="InvalidValue",
        )
