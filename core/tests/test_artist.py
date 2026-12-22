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
import json
import ctypes
from base_test_case import BaseLyraTestCase

class TestArtistController(BaseLyraTestCase):

    # -----------
    # Create Test
    # -----------

    def test_artist_create_success(self):
        """Test successful Artist creation with valid ID and name"""
        artist_name = "Automated Test Artist"
        artist_id = str(uuid.uuid4())
        res = self.dispatch("CreateArtist", {"id": artist_id, "name": artist_name})
        
        self.assertResponseCode(res, 201)
        self.assertEqual(res["data"]["name"], artist_name)
        self.assertTrue("id" in res["data"])

    def test_artist_create_missing_required(self):
        """Test missing required parameters (name): JsonValidator should return 400"""
        res = self.dispatch("CreateArtist", {"id": str(uuid.uuid4())})
        self.assertValidationError(res, expected_type="MissingParameter")

    def test_artist_create_type_mismatch(self):
        """Test parameter type mismatch (e.g., name as integer): Should return 400"""
        res = self.dispatch("CreateArtist", {"id": str(uuid.uuid4()), "name": 12345})
        self.assertValidationError(res, expected_type="InvalidValue")

    # -----------
    # Get Test
    # -----------

    def test_artist_get_success(self):
        """Test successful retrieval of an existing Artist"""
        artist_id = str(uuid.uuid4())
        artist_name = "Get Artist Test"
        res_create = self.dispatch("CreateArtist", {"id": artist_id, "name": artist_name})
        self.assertResponseCode(res_create, 201)

        real_id = res_create["data"]["id"]
        res_get = self.dispatch("GetArtist", {"id": real_id})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["name"], artist_name)

    def test_artist_get_invalid_uuid(self):
        """Test fetching Artist with invalid UUID format: Should trigger validation error (InvalidValue)"""
        res = self.dispatch("GetArtist", {"id": "not-a-valid-uuid-format"})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_artist_get_not_found(self):
        """Test fetching a non-existent Artist: Should return 404 (ArtistNotFound)"""
        res = self.dispatch("GetArtist", {"id": str(uuid.uuid4())})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "ArtistNotFound")

    # -----------
    # Update Test
    # -----------

    def test_artist_update_success(self):
        """Test successful update of an existing Artist"""
        artist_id = str(uuid.uuid4())
        res_create = self.dispatch("CreateArtist", {"id": artist_id, "name": "Initial Name"})
        self.assertResponseCode(res_create, 201)

        updated_name = "Updated Name"
        real_id = res_create["data"]["id"]
        res_update = self.dispatch("UpdateArtist", {"id": real_id, "name": updated_name})
        self.assertResponseCode(res_update, 200)
        
        res_get = self.dispatch("GetArtist", {"id": real_id})
        self.assertEqual(res_get["data"]["name"], updated_name)

    def test_artist_update_no_fields(self):
        """Test Artist update with valid ID but no update fields: Should return 400"""
        artist_id = str(uuid.uuid4())
        res = self.dispatch("UpdateArtist", {"id": artist_id})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_artist_update_not_exist_uuid(self):
        """Test an not-exist uuid"""
        updated_name = "Updated Name"
        unexist_id = str(uuid.uuid4())
        res_update = self.dispatch("UpdateArtist", {"id": unexist_id, "name": updated_name})
        self.assertResponseCode(res_update, 404)
        self.assertEqual(res_update["error"]["type"], "ArtistNotFound")

    def test_artist_update_rename_cleans_conflicting_self_alias(self):
        """Renaming an artist to one of its own aliases must atomically remove the conflicting self-alias."""
        res_a1 = self.dispatch("CreateArtist", {"name": "Original Artist"})
        self.assertResponseCode(res_a1, 201)
        a1_id = res_a1["data"]["id"]

        res_a2 = self.dispatch("CreateArtist", {"name": "Other Artist"})
        self.assertResponseCode(res_a2, 201)
        a2_id = res_a2["data"]["id"]

        # Add target alias (with case/whitespace variation) + unrelated alias on a1, and same alias on a2
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": a1_id, "alias_name": "  CAFE\u0301   Alias  "}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": a1_id, "alias_name": "Keep Me Alias"}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": a2_id, "alias_name": "Caf\u00e9 Alias"}),
            201,
        )

        # Rename a1 to "Café Alias" -> conflicting self-alias must be deleted, others preserved
        res_upd = self.dispatch("UpdateArtist", {"id": a1_id, "name": "Caf\u00e9 Alias"})
        self.assertResponseCode(res_upd, 200)

        a1_aliases = self.dispatch("artist.list_aliases", {"artist_id": a1_id})["data"]["aliases"]
        self.assertEqual([al["alias_name"] for al in a1_aliases], ["Keep Me Alias"])

        a2_aliases = self.dispatch("artist.list_aliases", {"artist_id": a2_id})["data"]["aliases"]
        self.assertEqual([al["alias_name"] for al in a2_aliases], ["Caf\u00e9 Alias"])

    def _create_tagged_wav(self, filename, tags, freq=440.0):
        raw_path = os.path.join(self.test_db_dir, f"raw_{uuid.uuid4().hex[:8]}.wav")
        out_path = os.path.join(self.test_db_dir, filename)
        sample_rate = 44100
        num_frames = int(0.2 * sample_rate)
        with wave.open(raw_path, "wb") as wf:
            wf.setnchannels(2)
            wf.setsampwidth(2)
            wf.setframerate(sample_rate)
            samples = [int(15000.0 * math.sin(2.0 * math.pi * freq * (i / sample_rate)))
                       for i in range(num_frames) for _ in range(2)]
            wf.writeframes(struct.pack("<" + "h" * len(samples), *samples))
        cmd = ["ffmpeg", "-y", "-v", "error", "-i", raw_path]
        for k, v in tags.items():
            cmd.extend(["-metadata", f"{k}={v}"])
        cmd.append(out_path)
        subprocess.run(cmd, check=True)
        os.remove(raw_path)
        return out_path

    def test_get_artist_tracks_and_albums(self):
        """Test GetArtistTracks and GetArtistAlbums deduplication, hydration, and error handling."""
        w1 = self._create_tagged_wav("art_a1_t1.wav", {
            "title": "Beta Track",
            "artist": "Solo Artist",
            "album": "Album Older",
            "date": "2018",
            "track": "1",
        }, freq=440.0)
        w2 = self._create_tagged_wav("art_a1_t2.wav", {
            "title": "Alpha Track",
            "artist": "Solo Artist",
            "album": "Album Older",
            "date": "2018",
            "track": "2",
        }, freq=520.0)
        w3 = self._create_tagged_wav("art_a2_t1.wav", {
            "title": "Gamma Track",
            "artist": "Solo Artist",
            "album": "Album Newer",
            "date": "2024",
            "track": "1",
        }, freq=660.0)

        r1 = self.dispatch("ImportTrack", {"source_path": w1})
        r2 = self.dispatch("ImportTrack", {"source_path": w2})
        r3 = self.dispatch("ImportTrack", {"source_path": w3})
        self.assertResponseCode(r1, 200)
        self.assertResponseCode(r2, 200)
        self.assertResponseCode(r3, 200)

        artist_id = r1["data"]["artist_id"]
        alb_older_id = r1["data"]["album_id"]
        alb_newer_id = r3["data"]["album_id"]

        # Update album release_year to verify release_year DESC ordering on GetArtistAlbums
        self.assertResponseCode(self.dispatch("UpdateAlbum", {"id": alb_older_id, "release_year": 2018}), 200)
        self.assertResponseCode(self.dispatch("UpdateAlbum", {"id": alb_newer_id, "release_year": 2024}), 200)

        res_tracks = self.dispatch("GetArtistTracks", {"artist_id": artist_id})
        self.assertResponseCode(res_tracks, 200)
        tracks = res_tracks["data"]
        self.assertEqual(len(tracks), 3)
        self.assertEqual([t["title"] for t in tracks], ["Alpha Track", "Beta Track", "Gamma Track"])
        self.assertEqual(tracks[0]["artist_name"], "Solo Artist")
        self.assertEqual(tracks[0]["album_title"], "Album Older")
        self.assertEqual(tracks[0]["format"], "WAV")

        # Import an album with NULL release_year to verify NULL release_year sorts LAST
        w4 = self._create_tagged_wav("art_a3_t1.wav", {
            "title": "Delta Track",
            "artist": "Solo Artist",
            "album": "Album Undated",
            "track": "1",
        }, freq=770.0)
        r4 = self.dispatch("ImportTrack", {"source_path": w4})
        self.assertResponseCode(r4, 200)
        alb_undated_id = r4["data"]["album_id"]

        res_albums = self.dispatch("GetArtistAlbums", {"artist_id": artist_id})
        self.assertResponseCode(res_albums, 200)
        albums = res_albums["data"]
        # Album Older had 2 tracks -> must appear once (deduplicated), after 2024 Album Newer, before NULL year album
        self.assertEqual([a["id"] for a in albums], [alb_newer_id, alb_older_id, alb_undated_id])

        # Empty artist -> 200 []
        res_empty_art = self.dispatch("CreateArtist", {"name": "New Empty Artist"})
        self.assertResponseCode(res_empty_art, 201)
        empty_id = res_empty_art["data"]["id"]
        self.assertEqual(self.dispatch("GetArtistTracks", {"artist_id": empty_id})["data"], [])
        self.assertEqual(self.dispatch("GetArtistAlbums", {"artist_id": empty_id})["data"], [])

        # 404 ArtistNotFound (including wrong-entity-type Track UUID) and 400 validation errors
        missing_id = str(uuid.uuid4())
        for cmd in ("GetArtistTracks", "GetArtistAlbums"):
            for bad_art_id in (missing_id, r1["data"]["track_id"]):
                res_404 = self.dispatch(cmd, {"artist_id": bad_art_id})
                self.assertResponseCode(res_404, 404)
                self.assertEqual(res_404["error"]["type"], "ArtistNotFound")
            self.assertValidationError(self.dispatch(cmd, {}), expected_type="MissingParameter")
            self.assertValidationError(self.dispatch(cmd, {"artist_id": "invalid"}), expected_type="InvalidValue")

    def test_delete_artist_transactional(self):
        """Test DeleteArtist atomically removes Artist/Track_Artist/Entity/Entity_Tag while preserving Tracks and Audio."""
        res_art = self.dispatch("CreateArtist", {"name": "Artist To Delete"})
        self.assertResponseCode(res_art, 201)
        art_id = res_art["data"]["id"]

        pcm_hash = self.valid_pcm_hash("pcm-del-art-1")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_hash, "sample_rate": 48000}), 201)
        res_t = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": "Artist Survivor Track"})
        self.assertResponseCode(res_t, 201)
        track_id = res_t["data"]["id"]
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": track_id, "artist_id": art_id, "role": "main", "position": 1}),
            201,
        )

        res_tag = self.dispatch("tag.create", {"name": "ArtistDeleteTag"})
        self.assertResponseCode(res_tag, 201)
        tag_id = res_tag["data"]["id"]
        self.assertResponseCode(
            self.dispatch("tag.assign", {"entity_id": art_id, "tag_id": tag_id, "entity_type": "artist"}),
            201,
        )

        # Wrong-entity-type UUID (Track UUID) -> 404 ArtistNotFound, Track intact
        res_wrong = self.dispatch("DeleteArtist", {"id": track_id})
        self.assertResponseCode(res_wrong, 404)
        self.assertEqual(res_wrong["error"]["type"], "ArtistNotFound")
        self.assertResponseCode(self.dispatch("GetTrack", {"id": track_id}), 200)

        # Validation errors
        self.assertValidationError(
            self.dispatch("DeleteArtist", {"id": art_id, "artist_id": str(uuid.uuid4())}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(self.dispatch("DeleteArtist", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("DeleteArtist", {"id": None, "artist_id": None}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("DeleteArtist", {"id": "not-a-uuid"}), expected_type="InvalidValue")

        # Valid deletion via artist_id alias
        res_del = self.dispatch("DeleteArtist", {"artist_id": art_id})
        self.assertResponseCode(res_del, 200)
        self.assertEqual(res_del["data"]["id"], art_id)

        # Artist gone; Track and Audio strictly preserved
        res_get_art = self.dispatch("GetArtist", {"id": art_id})
        self.assertResponseCode(res_get_art, 404)
        self.assertEqual(res_get_art["error"]["type"], "ArtistNotFound")
        self.assertResponseCode(self.dispatch("GetTrack", {"id": track_id}), 200)
        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_hash}), 200)

        # Verify SQLite rows cleaned up
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cur = conn.cursor()
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Artist WHERE id = ?", (art_id,)).fetchone()[0], 0)
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Track_Artist WHERE artist_id = ?", (art_id,)).fetchone()[0], 0)
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Entity WHERE id = ?", (art_id,)).fetchone()[0], 0)
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Entity_Tag WHERE entity_id = ?", (art_id,)).fetchone()[0], 0)
        conn.close()

        # Matching pair {"id": a2, "artist_id": a2} -> 200
        a2_id = self.dispatch("CreateArtist", {"name": "Pair Delete Artist"})["data"]["id"]
        res_del2 = self.dispatch("DeleteArtist", {"id": a2_id, "artist_id": a2_id})
        self.assertResponseCode(res_del2, 200)
        self.assertEqual(res_del2["data"]["id"], a2_id)

        # Idempotent re-delete -> 404 ArtistNotFound
        res_again = self.dispatch("DeleteArtist", {"id": art_id})
        self.assertResponseCode(res_again, 404)
        self.assertEqual(res_again["error"]["type"], "ArtistNotFound")

    def test_get_artists_by_name_trims_and_rejects_whitespace_only(self):
        """GetArtistsByName trims Unicode whitespace and rejects whitespace-only names with 400 InvalidValue."""
        res_create = self.dispatch("CreateArtist", {"name": "Trim Lookup Artist"})
        self.assertResponseCode(res_create, 201)

        res_found = self.dispatch("GetArtistsByName", {"name": " \u3000Trim Lookup Artist\u00a0 "})
        self.assertResponseCode(res_found, 200)
        self.assertEqual(len(res_found["data"]), 1)
        self.assertEqual(res_found["data"][0]["name"], "Trim Lookup Artist")

        for ws in ("   ", "\u3000\u00a0"):
            res_ws = self.dispatch("GetArtistsByName", {"name": ws})
            self.assertValidationError(res_ws, expected_type="InvalidValue")

    def test_list_artist_aliases_non_object_params(self):
        """artist.list_aliases must return InvalidCommandFormat when params is not a JSON object."""
        res = self.dispatch("artist.list_aliases", [])
        self.assertValidationError(res, expected_type="InvalidCommandFormat")

    def test_create_and_update_artist_trim_and_reject_whitespace_external_ids(self):
        """CreateArtist and UpdateArtist trim external IDs and reject whitespace-only values with 400 InvalidValue."""
        for field in ("musicbrainz_id", "ytm_id", "spotify_id"):
            for ws in ("   ", "\u3000"):
                res_create = self.dispatch("CreateArtist", {"name": "ExtId Artist", field: ws})
                self.assertEqual(res_create["code"], 400)
                self.assertEqual(res_create["error"]["type"], "InvalidValue")

        res_ok = self.dispatch(
            "CreateArtist",
            {
                "name": "ExtId Trim Artist",
                "musicbrainz_id": "  mb-123  ",
                "ytm_id": "\u3000ytm-456\u3000",
                "spotify_id": " sp-789 ",
            },
        )
        self.assertResponseCode(res_ok, 201)
        art_id = res_ok["data"]["id"]
        got = self.dispatch("GetArtist", {"id": art_id})
        self.assertResponseCode(got, 200)
        self.assertEqual(got["data"]["musicbrainz_id"], "mb-123")
        self.assertEqual(got["data"]["ytm_id"], "ytm-456")
        self.assertEqual(got["data"]["spotify_id"], "sp-789")

        for field in ("musicbrainz_id", "ytm_id", "spotify_id"):
            for ws in ("   ", "\u3000"):
                res_upd = self.dispatch("UpdateArtist", {"id": art_id, field: ws})
                self.assertEqual(res_upd["code"], 400)
                self.assertEqual(res_upd["error"]["type"], "InvalidValue")

        res_upd_ok = self.dispatch("UpdateArtist", {"id": art_id, "spotify_id": "  sp-999  "})
        self.assertResponseCode(res_upd_ok, 200)
        got2 = self.dispatch("GetArtist", {"id": art_id})
        self.assertEqual(got2["data"]["spotify_id"], "sp-999")
