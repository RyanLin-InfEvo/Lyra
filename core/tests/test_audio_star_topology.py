# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import sqlite3
import unittest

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


if __name__ == "__main__":
    unittest.main()
