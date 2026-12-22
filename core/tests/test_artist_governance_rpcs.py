# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import sqlite3
import uuid

from base_test_case import BaseLyraTestCase


class TestArtistGovernanceRpcs(BaseLyraTestCase):
    """Comprehensive TDD tests for the 7 artist governance RPCs and 02b review fixes."""

    def _create_artist(self, name):
        res = self.dispatch("CreateArtist", {"name": name})
        self.assertResponseCode(res, 201)
        return res["data"]["id"]

    def _create_track(self, title, seed):
        pcm_hash = self.valid_pcm_hash(seed)
        res_audio = self.dispatch("CreateAudio", {"pcm_hash": pcm_hash, "sample_rate": 48000})
        self.assertResponseCode(res_audio, 201)
        res_track = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": title})
        self.assertResponseCode(res_track, 201)
        return res_track["data"]["id"]

    def _link_track_artist(self, track_id, artist_id, role="main", position=None):
        params = {"track_id": track_id, "artist_id": artist_id, "role": role}
        if position is not None:
            params["position"] = position
        res = self.dispatch("AddTrackArtist", params)
        self.assertResponseCode(res, 201)

    def _db_conn(self):
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA foreign_keys = ON;")
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        return conn

    def _seed_entity_image(self, entity_id, image_hash, role):
        conn = self._db_conn()
        try:
            file_hash = self.valid_pcm_hash(f"img-file-{image_hash}")
            conn.execute(
                "INSERT OR IGNORE INTO Asset (file_hash, mime_type, asset_type, file_size) "
                "VALUES (?, 'image/png', 'image', 128)",
                (file_hash,),
            )
            conn.execute(
                "INSERT OR IGNORE INTO Image (image_hash, file_hash, width, height) "
                "VALUES (?, ?, 100, 100)",
                (image_hash, file_hash),
            )
            conn.execute(
                "INSERT INTO Entity_Images (entity_id, image_hash, role) VALUES (?, ?, ?)",
                (entity_id, image_hash, role),
            )
            conn.commit()
        finally:
            conn.close()

    def _seed_entity_text(self, entity_id, text_hash, role):
        conn = self._db_conn()
        try:
            file_hash = self.valid_pcm_hash(f"txt-file-{text_hash}")
            conn.execute(
                "INSERT OR IGNORE INTO Asset (file_hash, mime_type, asset_type, file_size) "
                "VALUES (?, 'text/plain', 'text', 64)",
                (file_hash,),
            )
            conn.execute(
                "INSERT OR IGNORE INTO Text (text_hash, file_hash, language, encoding, format) "
                "VALUES (?, ?, 'en', 'utf-8', 'txt')",
                (text_hash, file_hash),
            )
            conn.execute(
                "INSERT INTO Entity_Text (entity_id, text_hash, role) VALUES (?, ?, ?)",
                (entity_id, text_hash, role),
            )
            conn.commit()
        finally:
            conn.close()

    # ------------------------------------------------------------------
    # Alias lifecycle: add_alias, list_aliases, remove_alias, resolve_name
    # ------------------------------------------------------------------

    def test_alias_crud_and_validation(self):
        """Test artist.add_alias, list_aliases, remove_alias positive/negative paths and Entity.updated_at."""
        aid = self._create_artist("YOASOBI")

        # Backdate Entity.updated_at to verify add_alias / remove_alias touch it
        conn = self._db_conn()
        conn.execute("UPDATE Entity SET updated_at = '2000-01-01 00:00:00' WHERE id = ?", (aid,))
        conn.commit()
        conn.close()

        # Add alias with each valid source
        created_ids = []
        for idx, src in enumerate(("manual", "merge", "llm_confirmed", "import")):
            res = self.dispatch(
                "artist.add_alias",
                {"artist_id": aid, "alias_name": f"Alias {idx}", "source": src},
            )
            self.assertResponseCode(res, 201)
            self.assertEqual(res["data"]["source"], src)
            self.assertEqual(res["data"]["artist_id"], aid)
            created_ids.append(res["data"]["id"])

        conn = self._db_conn()
        updated_after_add = conn.execute(
            "SELECT updated_at FROM Entity WHERE id = ?", (aid,)
        ).fetchone()[0]
        conn.close()
        self.assertNotEqual(updated_after_add, "2000-01-01 00:00:00")

        # Duplicate under Unicode NFC / casefold / whitespace -> 409 Conflict
        res_nfc = self.dispatch(
            "artist.add_alias", {"artist_id": aid, "alias_name": "Caf\u00e9 Duo"}
        )
        self.assertResponseCode(res_nfc, 201)
        res_dup = self.dispatch(
            "artist.add_alias", {"artist_id": aid, "alias_name": "  CAFE\u0301   duo  "}
        )
        self.assertResponseCode(res_dup, 409)
        self.assertEqual(res_dup["error"]["type"], "Conflict")

        # Self-alias (matches canonical name after casefold) -> 400 InvalidValue
        res_self = self.dispatch(
            "artist.add_alias", {"artist_id": aid, "alias_name": "  yoasobi "}
        )
        self.assertValidationError(res_self, expected_type="InvalidValue")

        # Unknown artist -> 404 ArtistNotFound
        res_404 = self.dispatch(
            "artist.add_alias",
            {"artist_id": str(uuid.uuid4()), "alias_name": "Ghost Alias"},
        )
        self.assertResponseCode(res_404, 404)
        self.assertEqual(res_404["error"]["type"], "ArtistNotFound")

        # Invalid source: control chars & >512 length must be caught by JsonValidator (MEDIUM #6)
        res_ctrl = self.dispatch(
            "artist.add_alias",
            {"artist_id": aid, "alias_name": "Ctrl Src", "source": "bad\nsource"},
        )
        self.assertValidationError(res_ctrl, expected_type="InvalidValue")
        self.assertNotIn("\n", res_ctrl["error"]["message"])

        res_long = self.dispatch(
            "artist.add_alias",
            {"artist_id": aid, "alias_name": "Long Src", "source": "x" * 600},
        )
        self.assertValidationError(res_long, expected_type="InvalidValue")
        self.assertIn("too long", res_long["error"]["message"])

        res_bad_src = self.dispatch(
            "artist.add_alias",
            {"artist_id": aid, "alias_name": "Unknown Src", "source": "unknown_source"},
        )
        self.assertValidationError(res_bad_src, expected_type="InvalidValue")

        # list_aliases filtered & unfiltered
        res_list = self.dispatch("artist.list_aliases", {"artist_id": aid})
        self.assertResponseCode(res_list, 200)
        self.assertEqual(len(res_list["data"]["aliases"]), 5)

        res_list_404 = self.dispatch("artist.list_aliases", {"artist_id": str(uuid.uuid4())})
        self.assertResponseCode(res_list_404, 404)
        self.assertEqual(res_list_404["error"]["type"], "ArtistNotFound")

        # remove_alias + Entity.updated_at touch + 404 on repeat
        conn = self._db_conn()
        conn.execute("UPDATE Entity SET updated_at = '2000-01-01 00:00:00' WHERE id = ?", (aid,))
        conn.commit()
        conn.close()

        res_rm = self.dispatch("artist.remove_alias", {"alias_id": created_ids[0]})
        self.assertResponseCode(res_rm, 200)
        self.assertEqual(res_rm["data"]["alias_id"], created_ids[0])

        conn = self._db_conn()
        updated_after_rm = conn.execute(
            "SELECT updated_at FROM Entity WHERE id = ?", (aid,)
        ).fetchone()[0]
        conn.close()
        self.assertNotEqual(updated_after_rm, "2000-01-01 00:00:00")

        res_rm_again = self.dispatch("artist.remove_alias", {"alias_id": created_ids[0]})
        self.assertResponseCode(res_rm_again, 404)
        self.assertEqual(res_rm_again["error"]["type"], "NotFound")

    def test_resolve_name_canonical_alias_and_ambiguity(self):
        """Test artist.resolve_name for canonical, alias, NFC/casefold, and ambiguous matches."""
        a1 = self._create_artist("Caf\u00e9 Band")
        a2 = self._create_artist("Other Band")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": a2, "alias_name": "Shared Nick"}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": a1, "alias_name": "Shared Nick"}),
            201,
        )

        # Canonical NFC + casefold match
        res_canon = self.dispatch("artist.resolve_name", {"name": "  CAFE\u0301   band "})
        self.assertResponseCode(res_canon, 200)
        self.assertEqual(len(res_canon["data"]["matches"]), 1)
        self.assertEqual(res_canon["data"]["matches"][0]["artist_id"], a1)
        self.assertEqual(res_canon["data"]["matches"][0]["matched_via"], "canonical")

        # Ambiguous alias match returns both artists
        res_alias = self.dispatch("artist.resolve_name", {"name": "shared nick"})
        self.assertResponseCode(res_alias, 200)
        self.assertEqual(len(res_alias["data"]["matches"]), 2)
        self.assertTrue(all(m["matched_via"] == "alias" for m in res_alias["data"]["matches"]))

        # Whitespace-only -> 400 InvalidValue
        self.assertValidationError(
            self.dispatch("artist.resolve_name", {"name": " \u3000 "}),
            expected_type="InvalidValue",
        )

    # ------------------------------------------------------------------
    # Merge preview & merge execution
    # ------------------------------------------------------------------

    def test_merge_preview_and_merge_role_and_position_conflicts(self):
        """MEDIUM #5(1): preview must report same-role position updates when prefer_target_role_on_conflict=false."""
        tgt = self._create_artist("Target Artist")
        src = self._create_artist("Source Artist")
        t_role = self._create_track("Role Conflict Track", "merge-role-1")
        t_pos = self._create_track("Pos Conflict Track", "merge-pos-1")
        t_only_src = self._create_track("Source Only Track", "merge-src-only-1")

        # Track 1: target featured pos=1, source main pos=0 (role conflict)
        self._link_track_artist(t_role, tgt, role="featured", position=1)
        self._link_track_artist(t_role, src, role="main", position=0)

        # Track 2: target main pos=2, source main pos=0 (same role, better source position)
        self._link_track_artist(t_pos, tgt, role="main", position=2)
        self._link_track_artist(t_pos, src, role="main", position=0)

        # Track 3: only on source
        self._link_track_artist(t_only_src, src, role="producer", position=3)

        # With prefer_target_role_on_conflict=True: only t_role is a conflict; t_pos is NOT changed
        prev_keep = self.dispatch(
            "artist.preview_merge",
            {
                "target_artist_id": tgt,
                "source_artist_ids": [src],
                "prefer_target_role_on_conflict": True,
            },
        )
        self.assertResponseCode(prev_keep, 200)
        self.assertEqual(prev_keep["data"]["migrated_track_count"], 1)
        self.assertEqual(len(prev_keep["data"]["role_conflicts"]), 1)
        self.assertEqual(prev_keep["data"]["role_conflicts"][0]["track_id"], t_role)
        self.assertEqual(prev_keep["data"]["role_conflicts"][0]["resolved_role"], "featured")

        # With prefer_target_role_on_conflict=False: BOTH t_role AND t_pos will be modified!
        prev_best = self.dispatch(
            "artist.preview_merge",
            {
                "target_artist_id": tgt,
                "source_artist_ids": [src],
                "prefer_target_role_on_conflict": False,
            },
        )
        self.assertResponseCode(prev_best, 200)
        conflicts_by_tid = {c["track_id"]: c for c in prev_best["data"]["role_conflicts"]}
        self.assertIn(t_role, conflicts_by_tid)
        self.assertEqual(conflicts_by_tid[t_role]["resolved_role"], "main")
        self.assertIn(t_pos, conflicts_by_tid)
        self.assertEqual(conflicts_by_tid[t_pos]["target_position"], 2)
        self.assertEqual(conflicts_by_tid[t_pos]["source_position"], 0)
        self.assertEqual(conflicts_by_tid[t_pos]["resolved_position"], 0)

        # Execute merge with prefer_target_role_on_conflict=False and verify DB matches preview
        res_merge = self.dispatch(
            "artist.merge",
            {
                "target_artist_id": tgt,
                "source_artist_ids": [src],
                "prefer_target_role_on_conflict": False,
                "record_source_names_as_aliases": True,
            },
        )
        self.assertResponseCode(res_merge, 200)
        self.assertEqual(res_merge["data"]["migrated_track_count"], 1)
        self.assertEqual(res_merge["data"]["aliases_added"], ["Source Artist"])

        conn = self._db_conn()
        row_role = conn.execute(
            "SELECT role, position FROM Track_Artist WHERE track_id = ? AND artist_id = ?",
            (t_role, tgt),
        ).fetchone()
        row_pos = conn.execute(
            "SELECT role, position FROM Track_Artist WHERE track_id = ? AND artist_id = ?",
            (t_pos, tgt),
        ).fetchone()
        conn.close()
        self.assertEqual(row_role, ("main", 0))
        self.assertEqual(row_pos, ("main", 0))

    def test_merge_deterministic_entity_image_and_text_role_priority(self):
        """MEDIUM #5(2): multi-source Entity_Images/Entity_Text role must be deterministic regardless of source order."""
        tgt = self._create_artist("Det Target")
        s1 = self._create_artist("Det Source Other")
        s2 = self._create_artist("Det Source Primary")

        img_hash = self.valid_pcm_hash("shared-img-hash")
        txt_hash = self.valid_pcm_hash("shared-txt-hash")

        # s1 has lower-priority 'other', s2 has higher-priority 'artist_avatar' / 'biography'.
        # Pass [s1, s2] so input order alone would have picked 'other'!
        self._seed_entity_image(s1, img_hash, "other")
        self._seed_entity_image(s2, img_hash, "artist_avatar")
        self._seed_entity_text(s1, txt_hash, "other")
        self._seed_entity_text(s2, txt_hash, "biography")

        prev = self.dispatch(
            "artist.preview_merge",
            {"target_artist_id": tgt, "source_artist_ids": [s1, s2]},
        )
        self.assertResponseCode(prev, 200)
        self.assertEqual(prev["data"]["merged_image_count"], 1)
        self.assertEqual(prev["data"]["merged_text_count"], 1)

        res = self.dispatch(
            "artist.merge",
            {"target_artist_id": tgt, "source_artist_ids": [s1, s2]},
        )
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["merged_image_count"], 1)
        self.assertEqual(res["data"]["merged_text_count"], 1)

        conn = self._db_conn()
        img_role = conn.execute(
            "SELECT role FROM Entity_Images WHERE entity_id = ? AND image_hash = ?",
            (tgt, img_hash),
        ).fetchone()[0]
        txt_role = conn.execute(
            "SELECT role FROM Entity_Text WHERE entity_id = ? AND text_hash = ?",
            (tgt, txt_hash),
        ).fetchone()[0]
        conn.close()
        self.assertEqual(img_role, "artist_avatar")
        self.assertEqual(txt_role, "biography")

    def test_merge_validation_and_uuid_array_error_path(self):
        """MEDIUM #8 & LOW #10: parse_uuid_array error path must NOT include bogus '.id' suffix."""
        tgt = self._create_artist("Merge Err Target")
        res_bad_uuid = self.dispatch(
            "artist.merge",
            {"target_artist_id": tgt, "source_artist_ids": ["not-a-uuid"]},
        )
        self.assertValidationError(res_bad_uuid, expected_type="InvalidValue")
        self.assertIn("source_artist_ids[0]", res_bad_uuid["error"]["message"])
        self.assertNotIn("source_artist_ids[0].id", res_bad_uuid["error"]["message"])

        # Target in source_artist_ids -> 400
        self.assertValidationError(
            self.dispatch(
                "artist.merge",
                {"target_artist_id": tgt, "source_artist_ids": [tgt]},
            ),
            expected_type="InvalidValue",
        )

        # Missing source -> 404 ArtistNotFound
        res_404 = self.dispatch(
            "artist.merge",
            {"target_artist_id": tgt, "source_artist_ids": [str(uuid.uuid4())]},
        )
        self.assertResponseCode(res_404, 404)
        self.assertEqual(res_404["error"]["type"], "ArtistNotFound")

    # ------------------------------------------------------------------
    # Split artist
    # ------------------------------------------------------------------

    def test_split_preserves_source_when_non_track_data_exists(self):
        """HIGH #1: split_artist with delete_source_if_empty=True must NOT cascade-delete source with aliases/images/tags/text."""
        # Case 1: source has Artist_Alias
        src_alias = self._create_artist("Combo Alias")
        t1 = self._create_track("Track Alias", "split-preserve-alias")
        self._link_track_artist(t1, src_alias)
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src_alias, "alias_name": "Keep Alias"}),
            201,
        )
        res1 = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src_alias,
                "targets": [{"name": "Split A1"}],
                "delete_source_if_empty": True,
            },
        )
        self.assertResponseCode(res1, 200)
        self.assertFalse(res1["data"]["source_deleted"])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_alias}), 200)
        aliases = self.dispatch("artist.list_aliases", {"artist_id": src_alias})["data"]["aliases"]
        self.assertEqual(len(aliases), 1)

        # Case 2: source has Entity_Images
        src_img = self._create_artist("Combo Image")
        t2 = self._create_track("Track Image", "split-preserve-img")
        self._link_track_artist(t2, src_img)
        img_hash = self.valid_pcm_hash("preserve-src-img")
        self._seed_entity_image(src_img, img_hash, "artist_avatar")
        res2 = self.dispatch(
            "artist.split",
            {"source_artist_id": src_img, "targets": [{"name": "Split A2"}]},
        )
        self.assertResponseCode(res2, 200)
        self.assertFalse(res2["data"]["source_deleted"])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_img}), 200)

        # Case 3: source has Entity_Tag
        src_tag = self._create_artist("Combo Tag")
        t3 = self._create_track("Track Tag", "split-preserve-tag")
        self._link_track_artist(t3, src_tag)
        tag_id = self.dispatch("tag.create", {"name": "PreserveTag"})["data"]["id"]
        self.assertResponseCode(
            self.dispatch("tag.assign", {"entity_id": src_tag, "tag_id": tag_id, "entity_type": "artist"}),
            201,
        )
        res3 = self.dispatch(
            "artist.split",
            {"source_artist_id": src_tag, "targets": [{"name": "Split A3"}]},
        )
        self.assertResponseCode(res3, 200)
        self.assertFalse(res3["data"]["source_deleted"])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_tag}), 200)

        # Case 4: source has Entity_Text
        src_txt = self._create_artist("Combo Text")
        t4 = self._create_track("Track Text", "split-preserve-txt")
        self._link_track_artist(t4, src_txt)
        txt_hash = self.valid_pcm_hash("preserve-src-txt")
        self._seed_entity_text(src_txt, txt_hash, "biography")
        res4 = self.dispatch(
            "artist.split",
            {"source_artist_id": src_txt, "targets": [{"name": "Split A4"}]},
        )
        self.assertResponseCode(res4, 200)
        self.assertFalse(res4["data"]["source_deleted"])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_txt}), 200)

        # Case 5: completely empty source (no tracks, aliases, images, tags, text) IS deleted
        src_empty = self._create_artist("Combo Truly Empty")
        t5 = self._create_track("Track Empty", "split-delete-empty")
        self._link_track_artist(t5, src_empty)
        res5 = self.dispatch(
            "artist.split",
            {"source_artist_id": src_empty, "targets": [{"name": "Split A5"}]},
        )
        self.assertResponseCode(res5, 200)
        self.assertTrue(res5["data"]["source_deleted"])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_empty}), 404)

    def test_split_empty_affected_rows_still_records_existing_artist_aliases(self):
        """MEDIUM #4: when affected_rows is empty, aliases_to_record for existing artists must be recorded (not silently dropped)."""
        src = self._create_artist("Zero Track Source")
        existing_tgt = self._create_artist("Existing Split Target")

        res = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src,
                "targets": [{"artist_id": existing_tgt}],
                "aliases_to_record": [
                    {"alias_name": "Recorded Alias", "artist_id": existing_tgt, "source": "manual"}
                ],
            },
        )
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["affected_track_count"], 0)
        self.assertEqual(res["data"]["aliases_added"], ["Recorded Alias"])

        aliases = self.dispatch("artist.list_aliases", {"artist_id": existing_tgt})["data"]["aliases"]
        self.assertEqual([a["alias_name"] for a in aliases], ["Recorded Alias"])

    def test_split_rejects_self_alias_and_validates_role_and_source(self):
        """LOW #13 & MEDIUM #6: split_artist rejects self-alias with 400 InvalidValue and validates role/source via JsonValidator."""
        src = self._create_artist("Split SelfAlias Source")
        tgt = self._create_artist("Canonical Target")
        t1 = self._create_track("Split Track", "split-self-alias-1")
        self._link_track_artist(t1, src)

        # Self-alias in aliases_to_record -> 400 InvalidValue (must roll back track split!)
        res_self = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src,
                "targets": [{"artist_id": tgt}],
                "aliases_to_record": [
                    {"alias_name": "  canonical target ", "artist_id": tgt}
                ],
            },
        )
        self.assertValidationError(res_self, expected_type="InvalidValue")
        # Verify rollback: source still exists and still owns t1
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src}), 200)
        self.assertEqual(len(self.dispatch("GetArtistTracks", {"artist_id": src})["data"]), 1)

        # Role with control char / excessive length -> 400 InvalidValue (MEDIUM #6)
        res_role_ctrl = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src,
                "targets": [{"artist_id": tgt, "role": "main\nfoo"}],
            },
        )
        self.assertValidationError(res_role_ctrl, expected_type="InvalidValue")
        self.assertNotIn("\n", res_role_ctrl["error"]["message"])

        res_role_long = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src,
                "targets": [{"artist_id": tgt, "role": "r" * 600}],
            },
        )
        self.assertValidationError(res_role_long, expected_type="InvalidValue")
        self.assertIn("too long", res_role_long["error"]["message"])

        # Source in aliases_to_record with control char -> 400 InvalidValue
        res_src_ctrl = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src,
                "targets": [{"artist_id": tgt}],
                "aliases_to_record": [
                    {"alias_name": "Valid Alias", "artist_id": tgt, "source": "bad\x1b[31m"}
                ],
            },
        )
        self.assertValidationError(res_src_ctrl, expected_type="InvalidValue")
        self.assertNotIn("\x1b", res_src_ctrl["error"]["message"])

    def test_list_artists_search_trims_unicode_whitespace(self):
        """LOW #11: parse_pagination search must trim Unicode whitespace (e.g., U+3000, U+00A0)."""
        self._create_artist("Unicode Search Artist")
        res_blank = self.dispatch("ListArtists", {"search": "\u3000\u00a0"})
        self.assertResponseCode(res_blank, 200)
        self.assertGreaterEqual(len(res_blank["data"]["items"]), 1)

        res_padded = self.dispatch("ListArtists", {"search": "\u3000Unicode Search Artist\u00a0"})
        self.assertResponseCode(res_padded, 200)
        self.assertEqual(len(res_padded["data"]["items"]), 1)
        self.assertEqual(res_padded["data"]["items"][0]["name"], "Unicode Search Artist")

    def test_split_partial_track_ids_and_planned_target_canonical_alias(self):
        """Test partial split with track_ids (source retained) and attaching alias to newly created target via canonical_artist_name."""
        src = self._create_artist("Duo A & B")
        t1 = self._create_track("Partial Track 1", "split-partial-1")
        t2 = self._create_track("Partial Track 2", "split-partial-2")
        self._link_track_artist(t1, src, role="main", position=0)
        self._link_track_artist(t2, src, role="main", position=0)

        res = self.dispatch(
            "artist.split",
            {
                "source_artist_id": src,
                "targets": [
                    {"name": "New Member Alpha", "role": "main", "position": 0},
                    {"name": "New Member Beta", "role": "featured", "position": 1},
                ],
                "track_ids": [t1],
                "delete_source_if_empty": True,
                "aliases_to_record": [
                    {
                        "alias_name": "Alpha Nickname",
                        "canonical_artist_name": "  new member alpha ",
                        "source": "llm_confirmed",
                    }
                ],
            },
        )
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["affected_track_count"], 1)
        self.assertFalse(res["data"]["source_deleted"])
        self.assertEqual(len(res["data"]["target_artist_ids"]), 2)
        self.assertEqual(res["data"]["aliases_added"], ["Alpha Nickname"])

        # Source still exists and owns t2 only
        src_tracks = self.dispatch("GetArtistTracks", {"artist_id": src})["data"]
        self.assertEqual([t["id"] for t in src_tracks], [t2])

        # Newly created target received the alias via planned_target_names_by_norm
        alpha_id = res["data"]["target_artist_ids"][0]
        alpha_aliases = self.dispatch("artist.list_aliases", {"artist_id": alpha_id})["data"]["aliases"]
        self.assertEqual([a["alias_name"] for a in alpha_aliases], ["Alpha Nickname"])
        self.assertEqual(alpha_aliases[0]["source"], "llm_confirmed")

    def test_split_rejects_self_target_by_id_name_and_alias(self):
        """Test artist.split rejects self-target via artist_id, normalized canonical name, or alias pointing to source."""
        src = self._create_artist("Caf\u00e9 Self")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src, "alias_name": "Self Alias"}),
            201,
        )
        t1 = self._create_track("Self Split Track", "split-self-target-1")
        self._link_track_artist(t1, src)

        for target_spec in (
            {"artist_id": src},
            {"name": "  CAFE\u0301   self  "},
            {"name": "self alias"},
        ):
            res = self.dispatch(
                "artist.split",
                {"source_artist_id": src, "targets": [target_spec]},
            )
            self.assertValidationError(res, expected_type="InvalidValue")

    def test_governance_rpcs_reject_explicit_null_on_optional_fields(self):
        """Test allow_null=false rejects explicit None on optional fields across artist.* RPCs."""
        a1 = self._create_artist("Null Guard A1")
        a2 = self._create_artist("Null Guard A2")

        null_cases = [
            ("artist.list_aliases", {"artist_id": None}),
            ("artist.add_alias", {"artist_id": a1, "alias_name": "Valid", "source": None}),
            (
                "artist.preview_merge",
                {"target_artist_id": a1, "source_artist_ids": [a2], "record_source_names_as_aliases": None},
            ),
            (
                "artist.preview_merge",
                {"target_artist_id": a1, "source_artist_ids": [a2], "prefer_target_role_on_conflict": None},
            ),
            (
                "artist.merge",
                {"target_artist_id": a1, "source_artist_ids": [a2], "record_source_names_as_aliases": None},
            ),
            (
                "artist.merge",
                {"target_artist_id": a1, "source_artist_ids": [a2], "prefer_target_role_on_conflict": None},
            ),
            (
                "artist.split",
                {"source_artist_id": a1, "targets": [{"artist_id": a2}], "delete_source_if_empty": None},
            ),
            (
                "artist.split",
                {"source_artist_id": a1, "targets": [{"artist_id": a2}], "aliases_to_record": None},
            ),
            (
                "artist.split",
                {"source_artist_id": a1, "targets": [{"artist_id": a2}], "track_ids": None},
            ),
            (
                "artist.split",
                {"source_artist_id": a1, "targets": [{"artist_id": a2, "role": None}]},
            ),
            (
                "artist.split",
                {"source_artist_id": a1, "targets": [{"artist_id": a2, "position": None}]},
            ),
        ]
        for cmd, payload in null_cases:
            res = self.dispatch(cmd, payload)
            self.assertValidationError(res, expected_type="InvalidValue")
