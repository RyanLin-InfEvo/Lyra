# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import sqlite3
import struct
import tempfile
import unittest
import wave

from base_test_case import BaseLyraTestCase


class TestAudioStarTopology(BaseLyraTestCase):
    def test_valid_single_level_star_and_promotion(self):
        """Root with multiple children works; promoting a child to root lets it adopt new children."""
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "star-root-1", "sample_rate": 96000, "bit_depth": 24}),
            201,
        )
        self.assertResponseCode(
            self.dispatch(
                "CreateAudio",
                {"pcm_hash": "star-child-1", "parent_hash": "star-root-1", "sample_rate": 48000, "bit_depth": 16},
            ),
            201,
        )
        self.assertResponseCode(
            self.dispatch(
                "CreateAudio",
                {"pcm_hash": "star-child-2", "parent_hash": "star-root-1", "sample_rate": 44100, "bit_depth": 16},
            ),
            201,
        )

        # Promote star-child-2 back to root by clearing parent_hash
        self.assertResponseCode(
            self.dispatch("UpdateAudio", {"pcm_hash": "star-child-2", "parent_hash": ""}),
            200,
        )
        # Now star-child-2 is a root, so a new child may attach to it
        self.assertResponseCode(
            self.dispatch(
                "CreateAudio",
                {"pcm_hash": "star-child-2a", "parent_hash": "star-child-2", "sample_rate": 44100},
            ),
            201,
        )

    def test_reject_self_parent_on_insert_and_update(self):
        """parent_hash == pcm_hash must be rejected via both CreateAudio and UpdateAudio."""
        res_insert = self.dispatch(
            "CreateAudio",
            {"pcm_hash": "star-self-insert", "parent_hash": "star-self-insert"},
        )
        self.assertNotEqual(res_insert["code"], 201)
        self.assertIn("Star topology", res_insert["error"]["message"])

        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "star-self-update"}),
            201,
        )
        res_update = self.dispatch(
            "UpdateAudio",
            {"pcm_hash": "star-self-update", "parent_hash": "star-self-update"},
        )
        self.assertNotEqual(res_update["code"], 200)
        self.assertIn("Star topology", res_update["error"]["message"])

    def test_reject_grandchild_on_insert_and_update(self):
        """Setting parent_hash to an Audio that already has a parent_hash must be rejected."""
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "gc-root"}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "gc-child", "parent_hash": "gc-root"}),
            201,
        )

        # Reject on CreateAudio (insert)
        res_insert = self.dispatch(
            "CreateAudio",
            {"pcm_hash": "gc-grandchild", "parent_hash": "gc-child"},
        )
        self.assertNotEqual(res_insert["code"], 201)
        self.assertIn("Star topology", res_insert["error"]["message"])

        # Reject on UpdateAudio (update)
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "gc-standalone"}), 201)
        res_update = self.dispatch(
            "UpdateAudio",
            {"pcm_hash": "gc-standalone", "parent_hash": "gc-child"},
        )
        self.assertNotEqual(res_update["code"], 200)
        self.assertIn("Star topology", res_update["error"]["message"])

    def test_reject_reparenting_audio_with_existing_children(self):
        """Setting parent_hash on a root Audio that already has children must be rejected."""
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "parent-a"}), 201)
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "parent-b"}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "child-of-b", "parent_hash": "parent-b"}),
            201,
        )

        # Attempting to make parent-b a child of parent-a would create child-of-b -> parent-b -> parent-a
        res_update = self.dispatch(
            "UpdateAudio",
            {"pcm_hash": "parent-b", "parent_hash": "parent-a"},
        )
        self.assertNotEqual(res_update["code"], 200)
        self.assertIn("Star topology", res_update["error"]["message"])

    def test_raw_sqlite_check_and_triggers_enforce_star_topology(self):
        """Even raw SQL bypassing the repository must be blocked by CHECK + triggers."""
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "sql-root-a"}), 201)
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "sql-root-b"}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "sql-child-b", "parent_hash": "sql-root-b"}),
            201,
        )

        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA foreign_keys = ON;")
        try:
            with self.assertRaises(sqlite3.IntegrityError):
                conn.execute("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('sql-self', 'sql-self')")

            with self.assertRaises(sqlite3.IntegrityError):
                conn.execute("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('sql-gc', 'sql-child-b')")

            with self.assertRaises(sqlite3.IntegrityError):
                conn.execute("UPDATE Audio SET parent_hash = 'sql-root-a' WHERE pcm_hash = 'sql-root-b'")
        finally:
            conn.rollback()
            conn.close()


    def test_star_topology_and_duplicate_return_409_and_missing_parent_404(self):
        """CreateAudio/UpdateAudio return 409 Conflict for star violations and duplicates, 404 for missing parent."""
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "http-root"}), 201)
        dup = self.dispatch("CreateAudio", {"pcm_hash": "http-root"})
        self.assertResponseCode(dup, 409)
        self.assertEqual(dup["error"]["type"], "Conflict")

        self_parent = self.dispatch("CreateAudio", {"pcm_hash": "http-self", "parent_hash": "http-self"})
        self.assertResponseCode(self_parent, 409)
        self.assertEqual(self_parent["error"]["type"], "Conflict")

        missing_parent = self.dispatch("CreateAudio", {"pcm_hash": "http-orphan", "parent_hash": "does-not-exist"})
        self.assertResponseCode(missing_parent, 404)
        self.assertEqual(missing_parent["error"]["type"], "AudioNotFound")

        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "http-child", "parent_hash": "http-root"}), 201)
        gc = self.dispatch("CreateAudio", {"pcm_hash": "http-gc", "parent_hash": "http-child"})
        self.assertResponseCode(gc, 409)
        self.assertEqual(gc["error"]["type"], "Conflict")

        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "http-other-root"}), 201)
        demote = self.dispatch("UpdateAudio", {"pcm_hash": "http-root", "parent_hash": "http-other-root"})
        self.assertResponseCode(demote, 409)
        self.assertEqual(demote["error"]["type"], "Conflict")

        upd_missing_parent = self.dispatch("UpdateAudio", {"pcm_hash": "http-other-root", "parent_hash": "missing-p"})
        self.assertResponseCode(upd_missing_parent, 404)
        self.assertEqual(upd_missing_parent["error"]["type"], "AudioNotFound")

    def test_set_family_root_promotes_child_atomically_with_siblings(self):
        """audio.set_family_root promotes a derived child to master and re-parents old root and siblings."""
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "fam-root", "sample_rate": 44100}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "fam-child-a", "parent_hash": "fam-root", "sample_rate": 96000}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "fam-child-b", "parent_hash": "fam-root", "sample_rate": 48000}),
            201,
        )
        # Unrelated family must remain untouched
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "other-root"}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "other-child", "parent_hash": "other-root"}),
            201,
        )

        res = self.dispatch("audio.set_family_root", {"pcm_hash": "fam-child-a"})
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["root_pcm_hash"], "fam-child-a")
        self.assertEqual(data["previous_root_pcm_hash"], "fam-root")
        versions = {v["pcm_hash"]: v["parent_hash"] for v in data["versions"]}
        self.assertEqual(versions, {
            "fam-child-a": "",
            "fam-root": "fam-child-a",
            "fam-child-b": "fam-child-a",
        })
        self.assertEqual(data["versions"][0]["pcm_hash"], "fam-child-a")

        # Calling again on the current root is an idempotent no-op
        idem = self.dispatch("audio.set_family_root", {"pcm_hash": "fam-child-a"})
        self.assertResponseCode(idem, 200)
        self.assertEqual(idem["data"]["previous_root_pcm_hash"], "")

        # Unrelated family untouched
        other_res = self.dispatch("GetAudio", {"pcm_hash": "other-child"})
        self.assertEqual(other_res["data"]["parent_hash"], "other-root")

        # Error handling
        self.assertResponseCode(self.dispatch("audio.set_family_root", {"pcm_hash": "no-such-audio"}), 404)
        self.assertValidationError(self.dispatch("audio.set_family_root", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("audio.set_family_root", {"pcm_hash": "   "}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("audio.set_family_root", {"pcm_hash": "a\nb"}), expected_type="InvalidValue")

    def test_set_family_root_heals_dangling_parent(self):
        """audio.set_family_root clears dangling parent_hash when former root no longer exists."""
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": "dangling-leaf"}), 201)
        self.execute_raw_sqls([
            ("PRAGMA foreign_keys = OFF;", ()),
            ("UPDATE Audio SET parent_hash = 'ghost-root' WHERE pcm_hash = 'dangling-leaf';", ()),
            ("PRAGMA foreign_keys = ON;", ()),
        ])
        res = self.dispatch("audio.set_family_root", {"pcm_hash": "dangling-leaf"})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["root_pcm_hash"], "dangling-leaf")
        self.assertEqual(res["data"]["previous_root_pcm_hash"], "")
        self.assertEqual(self.dispatch("GetAudio", {"pcm_hash": "dangling-leaf"})["data"]["parent_hash"], "")

    def test_update_audio_blocks_cross_family_hijack_and_allows_idempotent_or_detached(self):
        """UpdateAudio returns 409 if re-parenting another family's child directly; detach-first and idempotent succeed."""
        for h in ("fam-a-root", "fam-b-root"):
            self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": h}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": "fam-a-child", "parent_hash": "fam-a-root"}),
            201,
        )

        # Direct hijack into family B fails with 409 Conflict
        hijack = self.dispatch("UpdateAudio", {"pcm_hash": " fam-a-child ", "parent_hash": " fam-b-root "})
        self.assertResponseCode(hijack, 409)
        self.assertEqual(hijack["error"]["type"], "Conflict")
        self.assertIn("already belongs to another family", hijack["error"]["message"])

        # Idempotent update keeping the same parent succeeds
        idem = self.dispatch("UpdateAudio", {"pcm_hash": "fam-a-child", "parent_hash": "fam-a-root", "quality_score": 88})
        self.assertResponseCode(idem, 200)

        # Detach first, then link to family B succeeds
        detach = self.dispatch("UpdateAudio", {"pcm_hash": "fam-a-child", "parent_hash": ""})
        self.assertResponseCode(detach, 200)
        relink = self.dispatch("UpdateAudio", {"pcm_hash": "fam-a-child", "parent_hash": "fam-b-root"})
        self.assertResponseCode(relink, 200)
        self.assertEqual(self.dispatch("GetAudio", {"pcm_hash": "fam-a-child"})["data"]["parent_hash"], "fam-b-root")

    def test_update_audio_blocks_track_referenced_stream_and_track_get_by_pcm_hash(self):
        """UpdateAudio returns 409 for Track-referenced Audio; track.get_by_pcm_hash lists referencing tracks."""
        root_hash = self.valid_pcm_hash("slice5-family-root")
        owned_hash = self.valid_pcm_hash("slice5-track-owned")
        orphan_hash = self.valid_pcm_hash("slice5-unreferenced")
        missing_hash = self.valid_pcm_hash("slice5-missing-audio")
        for h in (root_hash, owned_hash, orphan_hash):
            self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": h}), 201)

        create_track = self.dispatch("CreateTrack", {"title": "Owned Track", "pcm_hash": owned_hash})
        self.assertResponseCode(create_track, 201)
        track_id = create_track["data"]["id"]

        # Linking an audio referenced by a Track is rejected with 409 Conflict
        blocked = self.dispatch("UpdateAudio", {"pcm_hash": owned_hash, "parent_hash": root_hash})
        self.assertResponseCode(blocked, 409)
        self.assertEqual(blocked["error"]["type"], "Conflict")
        self.assertIn("referenced by another track", blocked["error"]["message"])

        # track.get_by_pcm_hash returns matching tracks (trimming whitespace)
        lookup = self.dispatch("track.get_by_pcm_hash", {"pcm_hash": f"  {owned_hash}  "})
        self.assertResponseCode(lookup, 200)
        tracks = lookup["data"]["tracks"]
        self.assertEqual(len(tracks), 1)
        self.assertEqual(tracks[0]["id"], track_id)
        self.assertEqual(tracks[0]["title"], "Owned Track")
        self.assertEqual(tracks[0]["pcm_hash"], owned_hash)

        # Unreferenced stream returns empty tracks list
        empty_lookup = self.dispatch("track.get_by_pcm_hash", {"pcm_hash": orphan_hash})
        self.assertResponseCode(empty_lookup, 200)
        self.assertEqual(empty_lookup["data"]["tracks"], [])

        # Missing or blank pcm_hash fails validation
        self.assertValidationError(self.dispatch("track.get_by_pcm_hash", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("track.get_by_pcm_hash", {"pcm_hash": "   "}), expected_type="InvalidValue")

        # UpdateTrack pointing at a missing Audio maps to 404 AudioNotFound
        bad_update = self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": missing_hash})
        self.assertResponseCode(bad_update, 404)
        self.assertEqual(bad_update["error"]["type"], "AudioNotFound")

    def test_ingest_asset_reports_already_existed_flag(self):
        """IngestAsset returns already_existed=False on first ingest and True on duplicate ingest."""
        with tempfile.TemporaryDirectory() as tmpdir:
            wav_path = os.path.join(tmpdir, "slice5_tone.wav")
            sample_rate = 44100
            num_frames = 4410
            with wave.open(wav_path, "wb") as wf:
                wf.setnchannels(1)
                wf.setsampwidth(2)
                wf.setframerate(sample_rate)
                wf.writeframes(struct.pack("<" + "h" * num_frames, *([1000, -1000] * (num_frames // 2))))

            first = self.dispatch("IngestAsset", {"source_path": wav_path})
            self.assertResponseCode(first, 200)
            self.assertIs(first["data"]["already_existed"], False)

            second = self.dispatch("IngestAsset", {"source_path": wav_path})
            self.assertResponseCode(second, 200)
            self.assertIs(second["data"]["already_existed"], True)
            self.assertEqual(second["data"]["asset"]["file_hash"], first["data"]["asset"]["file_hash"])

    def test_update_track_syncs_cached_duration_on_pcm_hash_change(self):
        """UpdateTrack recomputes cached Track.duration (ms) from Audio.duration (s) when pcm_hash changes."""
        hash_a = self.valid_pcm_hash("slice3-duration-a")
        hash_b = self.valid_pcm_hash("slice3-duration-b")
        hash_c = self.valid_pcm_hash("slice3-duration-c")
        hash_d = self.valid_pcm_hash("slice3-duration-d")

        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": hash_a, "duration": 200.0}), 201)
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": hash_b, "duration": 123.456}), 201)
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": hash_c, "duration": 0.0}), 201)
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": hash_d, "duration": 310.5}), 201)

        created = self.dispatch("CreateTrack", {"title": "Duration Sync Track", "pcm_hash": hash_a, "duration": 200000})
        self.assertResponseCode(created, 201)
        track_id = created["data"]["id"]
        fetched_init = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(fetched_init, 200)
        self.assertEqual(fetched_init["data"]["pcm_hash"], hash_a)
        self.assertEqual(fetched_init["data"]["duration"], 200000)

        # Switching pcm_hash without explicit duration syncs duration from Audio.duration (seconds -> rounded ms).
        sw_b = self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": hash_b})
        self.assertResponseCode(sw_b, 200)
        fetched_b = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(fetched_b, 200)
        self.assertEqual(fetched_b["data"]["pcm_hash"], hash_b)
        self.assertEqual(fetched_b["data"]["duration"], 123456)

        # Zero-second Audio syncs Track.duration to 0 rather than keeping stale duration.
        sw_c = self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": hash_c})
        self.assertResponseCode(sw_c, 200)
        fetched_c = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(fetched_c, 200)
        self.assertEqual(fetched_c["data"]["duration"], 0)

        # Explicit duration provided alongside a new pcm_hash takes precedence.
        sw_d = self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": hash_d, "duration": 99999})
        self.assertResponseCode(sw_d, 200)
        fetched_d = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(fetched_d, 200)
        self.assertEqual(fetched_d["data"]["duration"], 99999)

        # Re-submitting the same pcm_hash leaves stored duration untouched.
        same = self.dispatch("UpdateTrack", {"id": track_id, "pcm_hash": hash_d})
        self.assertResponseCode(same, 200)
        fetched_same = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(fetched_same, 200)
        self.assertEqual(fetched_same["data"]["duration"], 99999)


if __name__ == "__main__":
    unittest.main()
