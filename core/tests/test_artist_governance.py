# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

from contextlib import closing
import os
import sqlite3
import struct
import subprocess
import unittest
import uuid

from base_test_case import BaseLyraTestCase


def _make_flac_with_vorbis_comments(src_flac: str, dst_flac: str, comments: list[tuple[str, str]]) -> None:
    """Patch a valid FLAC file to replace its VORBIS_COMMENT block with exact multi-value entries."""
    with open(src_flac, "rb") as f:
        data = f.read()
    assert data[:4] == b"fLaC"
    pos = 4
    blocks = []
    while True:
        hdr = data[pos]
        is_last = bool(hdr & 0x80)
        btype = hdr & 0x7F
        blen = int.from_bytes(data[pos + 1 : pos + 4], "big")
        body = data[pos + 4 : pos + 4 + blen]
        pos += 4 + blen
        if btype != 4:
            blocks.append((btype, body))
        if is_last:
            break
    audio_frames = data[pos:]

    vendor = b"LyraTest"
    vc = struct.pack("<I", len(vendor)) + vendor
    vc += struct.pack("<I", len(comments))
    for k, v in comments:
        entry = f"{k}={v}".encode("utf-8")
        vc += struct.pack("<I", len(entry)) + entry
    blocks.append((4, vc))

    out = bytearray(b"fLaC")
    for i, (btype, body) in enumerate(blocks):
        is_last = 0x80 if i == len(blocks) - 1 else 0
        out.append(is_last | btype)
        out.extend(len(body).to_bytes(3, "big"))
        out.extend(body)
    out.extend(audio_frames)
    with open(dst_flac, "wb") as f:
        f.write(out)


class TestArtistGovernanceApi(BaseLyraTestCase):
    def _create_audio_and_track(self, title: str, pcm_char: str = "a") -> str:
        pcm_hash = pcm_char * 64
        self.ensure_audio(pcm_hash)
        track_res = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": title})
        self.assertResponseCode(track_res, 201)
        return track_res["data"]["id"]

    def _create_artist(self, name: str) -> str:
        res = self.dispatch("CreateArtist", {"name": name})
        self.assertResponseCode(res, 201)
        return res["data"]["id"]

    def _seed_entity_image(self, entity_id: str, image_hash: str, role: str = "artist_avatar") -> None:
        with closing(sqlite3.connect(os.path.join(self.test_db_dir, "lyra.db"))) as conn:
            conn.execute(
                "INSERT OR IGNORE INTO Asset (file_hash, mime_type, asset_type, file_size) "
                "VALUES (?, 'image/png', 'image', 128)",
                (image_hash,),
            )
            conn.execute(
                "INSERT OR IGNORE INTO Image (image_hash, file_hash, width, height) VALUES (?, ?, 64, 64)",
                (image_hash, image_hash),
            )
            conn.execute(
                "INSERT OR IGNORE INTO Entity_Images (entity_id, image_hash, role) VALUES (?, ?, ?)",
                (entity_id, image_hash, role),
            )
            conn.commit()

    def test_alias_crud_shared_alias_and_resolve_name(self):
        a1 = self._create_artist("AliasCrud Ayase")
        a2 = self._create_artist("AliasCrud Kenshi Yonezu")

        # Self-alias rejected with 400 InvalidValue (exact, case-insensitive, collapsed whitespace)
        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": a1, "alias_name": "AliasCrud Ayase"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": a2, "alias_name": "  ALIASCRUD   KENSHI    YONEZU  "}),
            expected_type="InvalidValue",
        )

        # Add alias to a1 (internal whitespace collapsed in alias_normalized)
        r1 = self.dispatch("artist.add_alias", {
            "artist_id": a1,
            "alias_name": "  Hachi   /   Producer  ",
            "source": "manual",
        })
        self.assertResponseCode(r1, 201)
        al1 = r1["data"]
        self.assertEqual(al1["artist_id"], a1)
        self.assertEqual(al1["artist_name"], "AliasCrud Ayase")
        self.assertEqual(al1["alias_name"], "Hachi   /   Producer")
        self.assertEqual(al1["alias_normalized"], "hachi / producer")
        self.assertEqual(al1["source"], "manual")
        self.assertTrue(len(al1["created_at"]) > 0)

        # Duplicate on same artist (different casing/spaces) -> 409 Conflict
        dup = self.dispatch("artist.add_alias", {
            "artist_id": a1,
            "alias_name": "HACHI / PRODUCER",
            "source": "import",
        })
        self.assertEqual(dup["code"], 409)
        self.assertEqual(dup["error"]["type"], "Conflict")

        # Same normalized alias on a DIFFERENT artist -> ALLOWED (composite UNIQUE(artist_id, alias_normalized))
        r2 = self.dispatch("artist.add_alias", {
            "artist_id": a2,
            "alias_name": "hachi / producer",
            "source": "llm_confirmed",
        })
        self.assertResponseCode(r2, 201)
        al2 = r2["data"]

        # List all aliases (subset check for order independence across shared class DB)
        all_res = self.dispatch("artist.list_aliases", {})
        self.assertResponseCode(all_res, 200)
        all_ids = {a["id"] for a in all_res["data"]["aliases"]}
        self.assertTrue({al1["id"], al2["id"]}.issubset(all_ids))

        # Filter by artist_id
        a1_res = self.dispatch("artist.list_aliases", {"artist_id": a1})
        self.assertResponseCode(a1_res, 200)
        self.assertEqual(len(a1_res["data"]["aliases"]), 1)
        self.assertEqual(a1_res["data"]["aliases"][0]["id"], al1["id"])

        # resolve_name: ambiguous (2 matches) with extra internal whitespace
        ambig = self.dispatch("artist.resolve_name", {"name": "  HACHI   /  PRODUCER  "})
        self.assertResponseCode(ambig, 200)
        self.assertEqual(ambig["data"]["normalized"], "hachi / producer")
        self.assertEqual(len(ambig["data"]["matches"]), 2)

        # Remove a2's alias -> updates parent artist Entity.updated_at & resolve_name becomes unique
        with closing(sqlite3.connect(os.path.join(self.test_db_dir, "lyra.db"))) as conn:
            conn.execute("UPDATE Entity SET updated_at = '2000-01-01 00:00:00' WHERE id = ?", (a2,))
            conn.commit()

        rem = self.dispatch("artist.remove_alias", {"alias_id": al2["id"]})
        self.assertResponseCode(rem, 200)

        with closing(sqlite3.connect(os.path.join(self.test_db_dir, "lyra.db"))) as conn:
            updated_at = conn.execute("SELECT updated_at FROM Entity WHERE id = ?", (a2,)).fetchone()[0]
            self.assertNotEqual(updated_at, "2000-01-01 00:00:00")

        uniq = self.dispatch("artist.resolve_name", {"name": "Hachi / Producer"})
        self.assertResponseCode(uniq, 200)
        self.assertEqual(len(uniq["data"]["matches"]), 1)
        self.assertEqual(uniq["data"]["matches"][0]["artist_id"], a1)
        self.assertEqual(uniq["data"]["matches"][0]["matched_via"], "alias")
        self.assertEqual(uniq["data"]["matches"][0]["alias_name"], "Hachi   /   Producer")

        # resolve_name: canonical match (case-insensitive & collapsed whitespace)
        canon = self.dispatch("artist.resolve_name", {"name": "  aliascrud   kenshi   yonezu "})
        self.assertResponseCode(canon, 200)
        self.assertEqual(len(canon["data"]["matches"]), 1)
        self.assertEqual(canon["data"]["matches"][0]["artist_id"], a2)
        self.assertEqual(canon["data"]["matches"][0]["matched_via"], "canonical")

        # resolve_name: no match
        none_res = self.dispatch("artist.resolve_name", {"name": "Nobody Known"})
        self.assertResponseCode(none_res, 200)
        self.assertEqual(none_res["data"]["matches"], [])

        # Negative fail-fast validation & 404 tests
        missing_uuid = str(uuid.uuid4())
        r_404_list = self.dispatch("artist.list_aliases", {"artist_id": missing_uuid})
        self.assertEqual(r_404_list["code"], 404)
        self.assertEqual(r_404_list["error"]["type"], "ArtistNotFound")

        r_404_add = self.dispatch("artist.add_alias", {"artist_id": missing_uuid, "alias_name": "X"})
        self.assertEqual(r_404_add["code"], 404)
        self.assertEqual(r_404_add["error"]["type"], "ArtistNotFound")

        r_404_rem = self.dispatch("artist.remove_alias", {"alias_id": missing_uuid})
        self.assertEqual(r_404_rem["code"], 404)
        self.assertEqual(r_404_rem["error"]["type"], "NotFound")

        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": a1, "alias_name": "X", "source": "bogus"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": a1, "alias_name": "   "}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.list_aliases", {"artist_id": None}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.resolve_name", {}),
            expected_type="MissingParameter",
        )

    def test_get_and_set_track_artists_ordering_dedup_alias_and_rollback(self):
        track_id = self._create_audio_and_track("Collab Track", "b")
        a_main = self._create_artist("Main Singer")
        a_feat = self._create_artist("Featured Vocal")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": a_feat, "alias_name": "Feat Alias"}),
            201,
        )

        # SetTrackArtists with:
        # - duplicate artist_id (a_main as engineer pos=1 AND main pos=2 -> main wins!)
        # - duplicate artist_id with same role (a_feat via id pos=5 AND via unique alias pos=1 -> pos=1 wins!)
        # - new artist by name ("Remix DJ", role=remixer)
        # - producer with null position
        set_res = self.dispatch("track.set_artists", {
            "track_id": track_id,
            "artists": [
                {"artist_id": a_main, "role": "engineer", "position": 1},
                {"name": "Remix DJ", "role": "remixer", "position": 1},
                {"artist_id": a_feat, "role": "featured", "position": 5},
                {"name": "feat alias", "role": "featured", "position": 1},
                {"artist_id": a_main, "role": "main", "position": 2},
                {"name": "Sound Producer", "role": "producer"},
            ],
        })
        self.assertResponseCode(set_res, 200)
        artists = set_res["data"]["artists"]
        self.assertEqual(len(artists), 4)
        # Ordered by role weight ASC: main, featured, remixer, producer
        self.assertEqual([a["role"] for a in artists], ["main", "featured", "remixer", "producer"])
        self.assertEqual(artists[0]["artist_id"], a_main)
        self.assertEqual(artists[0]["position"], 2)
        self.assertEqual(artists[1]["artist_id"], a_feat)
        self.assertEqual(artists[1]["position"], 1)
        self.assertEqual(artists[2]["name"], "Remix DJ")
        self.assertEqual(artists[3]["name"], "Sound Producer")
        self.assertIsNone(artists[3]["position"])

        # GetTrackArtists returns identical ordered list
        get_res = self.dispatch("track.get_artists", {"track_id": track_id})
        self.assertResponseCode(get_res, 200)
        self.assertEqual(get_res["data"]["artists"], artists)

        # Rollback test: one invalid artist_id fails atomically with 404 ArtistNotFound, preserving existing links
        bad_set = self.dispatch("track.set_artists", {
            "track_id": track_id,
            "artists": [
                {"name": "Should Rollback Artist", "role": "main", "position": 1},
                {"artist_id": str(uuid.uuid4()), "role": "featured", "position": 2},
            ],
        })
        self.assertEqual(bad_set["code"], 404)
        self.assertEqual(bad_set["error"]["type"], "ArtistNotFound")

        # Existing track artists untouched, and "Should Rollback Artist" was NOT created
        after_rollback = self.dispatch("track.get_artists", {"track_id": track_id})
        self.assertResponseCode(after_rollback, 200)
        self.assertEqual(after_rollback["data"]["artists"], artists)
        by_name = self.dispatch("GetArtistsByName", {"name": "Should Rollback Artist"})
        self.assertResponseCode(by_name, 200)
        self.assertEqual(by_name["data"], [])

        # Ambiguous alias (>= 2 artists share same alias) -> returns 409 Conflict without creating duplicate artist
        amb1 = self._create_artist("Ambiguous Owner 1")
        amb2 = self._create_artist("Ambiguous Owner 2")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": amb1, "alias_name": "Shared Alias Name"}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": amb2, "alias_name": "shared alias name"}),
            201,
        )
        amb_set = self.dispatch("track.set_artists", {
            "track_id": track_id,
            "artists": [{"name": "Shared Alias Name", "role": "main", "position": 1}],
        })
        self.assertResponseCode(amb_set, 409)
        self.assertEqual(amb_set["error"]["type"], "Conflict")
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Shared Alias Name"})["data"], [])
        self.assertEqual(self.dispatch("track.get_artists", {"track_id": track_id})["data"]["artists"], artists)

        # Ambiguous canonical name (>= 2 artists normalize to same key) -> returns 409 Conflict without creating duplicate
        canon1 = self._create_artist("Ambiguous Canon")
        canon2 = self._create_artist("ambiguous  canon")
        self.assertNotEqual(canon1, canon2)
        amb_canon_set = self.dispatch("track.set_artists", {
            "track_id": track_id,
            "artists": [{"name": "AMBIGUOUS CANON", "role": "main", "position": 1}],
        })
        self.assertResponseCode(amb_canon_set, 409)
        self.assertEqual(amb_canon_set["error"]["type"], "Conflict")
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "AMBIGUOUS CANON"})["data"], [])
        self.assertEqual(self.dispatch("track.get_artists", {"track_id": track_id})["data"]["artists"], artists)

        # Empty artists: [] clears all track artists cleanly
        clear_res = self.dispatch("track.set_artists", {"track_id": track_id, "artists": []})
        self.assertResponseCode(clear_res, 200)
        self.assertEqual(clear_res["data"]["artists"], [])
        self.assertEqual(self.dispatch("track.get_artists", {"track_id": track_id})["data"]["artists"], [])

        # 404 TrackNotFound on both GetTrackArtists and SetTrackArtists
        missing_track_id = str(uuid.uuid4())
        missing_track = self.dispatch("track.get_artists", {"track_id": missing_track_id})
        self.assertEqual(missing_track["code"], 404)
        self.assertEqual(missing_track["error"]["type"], "TrackNotFound")

        missing_set = self.dispatch("track.set_artists", {"track_id": missing_track_id, "artists": []})
        self.assertEqual(missing_set["code"], 404)
        self.assertEqual(missing_set["error"]["type"], "TrackNotFound")

        # Negative fail-fast tests
        self.assertValidationError(
            self.dispatch("track.set_artists", {"track_id": track_id, "artists": None}),
            expected_type="MissingParameter",
        )
        self.assertValidationError(
            self.dispatch("track.set_artists", {"track_id": track_id, "artists": [{"name": "X", "role": "invalid_role"}]}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("track.set_artists", {"track_id": track_id, "artists": [{"role": "main"}]}),
            expected_type="MissingParameter",
        )
        self.assertValidationError(
            self.dispatch("track.set_artists", {"track_id": track_id, "artists": [{"name": "X", "role": "main", "position": -1}]}),
            expected_type="OutOfRange",
        )

    def test_merge_artist_preview_execution_conflicts_and_rollback(self):
        target_id = self._create_artist("YOASOBI")
        src1_id = self._create_artist("Yoasobi (JP)")
        src2_id = self._create_artist("YOASOBI Project")

        t1 = self._create_audio_and_track("Conflict Track", "c")
        t2 = self._create_audio_and_track("Source Only Track", "c")

        # t1: target is featured, src1 is main -> conflict!
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": target_id, "role": "featured", "position": 2}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": src1_id, "role": "main", "position": 1}),
            201,
        )
        # t2: only src2
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t2, "artist_id": src2_id, "role": "producer", "position": 1}),
            201,
        )

        # Attach images (1 shared, 1 unique to src1)
        img_shared = "1" * 64
        img_unique = "2" * 64
        self._seed_entity_image(target_id, img_shared, "artist_avatar")
        self._seed_entity_image(src1_id, img_shared, "artist_avatar")
        self._seed_entity_image(src1_id, img_unique, "artist_banner")

        # Attach tags (1 shared, 1 unique to src1) and text to src1
        tag_shared = self.dispatch("tag.create", {"name": "J-Pop"})["data"]["id"]
        tag_unique = self.dispatch("tag.create", {"name": "Duo"})["data"]["id"]
        self.assertResponseCode(self.dispatch("tag.assign", {"entity_id": target_id, "tag_id": tag_shared}), 201)
        self.assertResponseCode(self.dispatch("tag.assign", {"entity_id": src1_id, "tag_id": tag_shared}), 201)
        self.assertResponseCode(self.dispatch("tag.assign", {"entity_id": src1_id, "tag_id": tag_unique}), 201)

        txt_res = self.dispatch("text.save", {
            "entity_id": src1_id,
            "role": "biography",
            "content": "Japanese music duo.",
            "format": "txt",
        })
        self.assertResponseCode(txt_res, 201)

        # Add alias on src2 before merge
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src2_id, "alias_name": "Yoa Legacy"}),
            201,
        )

        # Preview with default prefer_target_role_on_conflict=True -> resolved_role == "featured"
        prev_default = self.dispatch("artist.preview_merge", {
            "target_artist_id": target_id,
            "source_artist_ids": [src1_id, src2_id],
        })
        self.assertResponseCode(prev_default, 200)
        pdata_def = prev_default["data"]
        self.assertEqual(pdata_def["migrated_track_count"], 1)
        self.assertEqual(len(pdata_def["role_conflicts"]), 1)
        self.assertEqual(pdata_def["role_conflicts"][0]["track_id"], t1)
        self.assertEqual(pdata_def["role_conflicts"][0]["target_role"], "featured")
        self.assertEqual(pdata_def["role_conflicts"][0]["source_role"], "main")
        self.assertEqual(pdata_def["role_conflicts"][0]["resolved_role"], "featured")
        self.assertEqual(pdata_def["merged_image_count"], 1)
        self.assertEqual(pdata_def["merged_tag_count"], 1)
        self.assertEqual(pdata_def["merged_text_count"], 1)

        # Preview with prefer_target_role_on_conflict=False -> resolved_role == "main"
        prev = self.dispatch("artist.preview_merge", {
            "target_artist_id": target_id,
            "source_artist_ids": [src1_id, src2_id],
            "prefer_target_role_on_conflict": False,
        })
        self.assertResponseCode(prev, 200)
        pdata = prev["data"]
        self.assertEqual(pdata["role_conflicts"][0]["resolved_role"], "main")
        self.assertIn("Yoasobi (JP)", pdata["aliases_to_add"])
        self.assertIn("YOASOBI Project", pdata["aliases_to_add"])
        self.assertIn("Yoa Legacy", pdata["aliases_to_add"])

        # Missing target_artist_id -> 404 ArtistNotFound on both preview and merge
        missing_target = str(uuid.uuid4())
        miss_prev = self.dispatch("artist.preview_merge", {
            "target_artist_id": missing_target,
            "source_artist_ids": [src1_id],
        })
        self.assertEqual(miss_prev["code"], 404)
        self.assertEqual(miss_prev["error"]["type"], "ArtistNotFound")

        miss_merge = self.dispatch("artist.merge", {
            "target_artist_id": missing_target,
            "source_artist_ids": [src1_id],
        })
        self.assertEqual(miss_merge["code"], 404)
        self.assertEqual(miss_merge["error"]["type"], "ArtistNotFound")

        # Rollback check: missing source in list fails atomically with 404 ArtistNotFound
        bad_merge = self.dispatch("artist.merge", {
            "target_artist_id": target_id,
            "source_artist_ids": [src1_id, str(uuid.uuid4())],
        })
        self.assertEqual(bad_merge["code"], 404)
        self.assertEqual(bad_merge["error"]["type"], "ArtistNotFound")
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src1_id}), 200)

        # Execute merge (prefer_target_role_on_conflict=False -> main wins over featured)
        mres = self.dispatch("artist.merge", {
            "target_artist_id": target_id,
            "source_artist_ids": [src1_id, src2_id],
            "record_source_names_as_aliases": True,
            "prefer_target_role_on_conflict": False,
        })
        self.assertResponseCode(mres, 200)
        mdata = mres["data"]
        self.assertEqual(mdata["migrated_track_count"], 1)
        self.assertEqual(mdata["merged_image_count"], 1)
        self.assertEqual(mdata["merged_tag_count"], 1)
        self.assertEqual(mdata["merged_text_count"], 1)
        self.assertIsInstance(mdata["aliases_added"], list)
        self.assertEqual(set(mdata["aliases_added"]), {"Yoasobi (JP)", "YOASOBI Project", "Yoa Legacy"})
        self.assertEqual(len(mdata["aliases_added"]), 3)

        # Verify Entity_Images preserved on target (shared + unique = 2)
        with closing(sqlite3.connect(os.path.join(self.test_db_dir, "lyra.db"))) as conn:
            imgs = {
                row[0]
                for row in conn.execute(
                    "SELECT image_hash FROM Entity_Images WHERE entity_id = ?", (target_id,)
                ).fetchall()
            }
            self.assertEqual(imgs, {img_shared, img_unique})

        # Sources deleted
        g_src1 = self.dispatch("GetArtist", {"id": src1_id})
        self.assertEqual(g_src1["code"], 404)
        self.assertEqual(g_src1["error"]["type"], "ArtistNotFound")
        g_src2 = self.dispatch("GetArtist", {"id": src2_id})
        self.assertEqual(g_src2["code"], 404)
        self.assertEqual(g_src2["error"]["type"], "ArtistNotFound")

        # Track 1 upgraded to main (matching preview with prefer_target_role_on_conflict=False)
        t1_art = self.dispatch("track.get_artists", {"track_id": t1})["data"]["artists"]
        self.assertEqual(len(t1_art), 1)
        self.assertEqual(t1_art[0]["artist_id"], target_id)
        self.assertEqual(t1_art[0]["role"], "main")

        # Track 2 migrated to target
        t2_art = self.dispatch("track.get_artists", {"track_id": t2})["data"]["artists"]
        self.assertEqual(len(t2_art), 1)
        self.assertEqual(t2_art[0]["artist_id"], target_id)
        self.assertEqual(t2_art[0]["role"], "producer")

        # Aliases transferred & recorded
        aliases = self.dispatch("artist.list_aliases", {"artist_id": target_id})["data"]["aliases"]
        alias_names = {a["alias_name"] for a in aliases}
        self.assertEqual(alias_names, {"Yoasobi (JP)", "YOASOBI Project", "Yoa Legacy"})

        # Validation errors: target in sources, empty sources, null bool
        self.assertValidationError(
            self.dispatch("artist.merge", {"target_artist_id": target_id, "source_artist_ids": [target_id]}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.preview_merge", {"target_artist_id": target_id, "source_artist_ids": []}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.merge", {
                "target_artist_id": target_id,
                "source_artist_ids": [str(uuid.uuid4())],
                "prefer_target_role_on_conflict": None,
            }),
            expected_type="InvalidValue",
        )

    def test_merge_no_source_aliases_collision_and_multi_source_no_target(self):
        tgt = self._create_artist("Merge Branch Target")
        s1 = self._create_artist("Merge Branch Src1")
        s2 = self._create_artist("Merge Branch Src2")

        # Alias collision: target already has "Colliding Alias", s1 also has "colliding alias" + "Clean Alias"
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": tgt, "alias_name": "Colliding Alias"}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": s1, "alias_name": "colliding alias"}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": s1, "alias_name": "Clean Alias"}),
            201,
        )

        # Track where target is NOT present, but both s1 (featured pos=2) and s2 (main pos=1) are
        t_no_tgt = self._create_audio_and_track("No Target Multi Source Track", "9")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t_no_tgt, "artist_id": s1, "role": "featured", "position": 2}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t_no_tgt, "artist_id": s2, "role": "main", "position": 1}),
            201,
        )

        prev = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt,
            "source_artist_ids": [s1, s2],
        })
        self.assertResponseCode(prev, 200)
        self.assertEqual(prev["data"]["migrated_track_count"], 1)
        self.assertEqual(prev["data"]["role_conflicts"], [])

        # record_source_names_as_aliases=False -> source canonical names NOT added; colliding alias skipped
        mres = self.dispatch("artist.merge", {
            "target_artist_id": tgt,
            "source_artist_ids": [s1, s2],
            "record_source_names_as_aliases": False,
        })
        self.assertResponseCode(mres, 200)
        self.assertEqual(mres["data"]["migrated_track_count"], 1)
        self.assertEqual(mres["data"]["aliases_added"], ["Clean Alias"])

        # Target's aliases contain original "Colliding Alias" + transferred "Clean Alias" (no source names)
        aliases = self.dispatch("artist.list_aliases", {"artist_id": tgt})["data"]["aliases"]
        self.assertEqual({a["alias_name"] for a in aliases}, {"Colliding Alias", "Clean Alias"})

        # Track migrated once with highest-priority role ('main', position=1)
        t_art = self.dispatch("track.get_artists", {"track_id": t_no_tgt})["data"]["artists"]
        self.assertEqual(len(t_art), 1)
        self.assertEqual(t_art[0]["artist_id"], tgt)
        self.assertEqual(t_art[0]["role"], "main")
        self.assertEqual(t_art[0]["position"], 1)

    def test_split_artist_and_rollback(self):
        joint_id = self._create_artist("Ayase feat. ikura")
        existing_ikura = self._create_artist("ikura")

        t1 = self._create_audio_and_track("Split Track 1", "d")
        t2 = self._create_audio_and_track("Split Track 2", "d")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": joint_id, "role": "main", "position": 1}),
            201,
        )
        # On t1, existing_ikura is ALREADY linked as engineer -> splitting with featured should upgrade to featured!
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": existing_ikura, "role": "engineer", "position": 5}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t2, "artist_id": joint_id, "role": "main", "position": 1}),
            201,
        )

        # Rollback test: non-existent track_id in track_ids -> 404 TrackNotFound, nothing mutated
        bad_split = self.dispatch("artist.split", {
            "source_artist_id": joint_id,
            "targets": [{"name": "Rollback Ayase", "role": "main"}],
            "track_ids": [t1, str(uuid.uuid4())],
        })
        self.assertEqual(bad_split["code"], 404)
        self.assertEqual(bad_split["error"]["type"], "TrackNotFound")
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Rollback Ayase"})["data"], [])

        # Partial split on t1 only -> source kept because t2 still references joint_id
        s1 = self.dispatch("artist.split", {
            "source_artist_id": joint_id,
            "targets": [
                {"name": "Ayase", "role": "main", "position": 1},
                {"artist_id": existing_ikura, "role": "featured", "position": 2},
            ],
            "aliases_to_record": [
                {"alias_name": "Lilas Ikuta", "artist_id": existing_ikura, "source": "llm_confirmed"},
            ],
            "track_ids": [t1],
            "delete_source_if_empty": True,
        })
        self.assertResponseCode(s1, 200)
        self.assertFalse(s1["data"]["source_deleted"])
        self.assertEqual(s1["data"]["affected_track_count"], 1)
        self.assertEqual(s1["data"]["aliases_added"], ["Lilas Ikuta"])

        t1_art = self.dispatch("track.get_artists", {"track_id": t1})["data"]["artists"]
        self.assertEqual(len(t1_art), 2)
        self.assertEqual(t1_art[0]["name"], "Ayase")
        self.assertEqual(t1_art[0]["role"], "main")
        self.assertEqual(t1_art[1]["artist_id"], existing_ikura)
        self.assertEqual(t1_art[1]["role"], "featured")  # upgraded from engineer!

        # Split remaining t2 -> source has 0 remaining tracks and is deleted!
        s2 = self.dispatch("artist.split", {
            "source_artist_id": joint_id,
            "targets": [
                {"name": "Ayase", "role": "main", "position": 1},
                {"name": "Lilas Ikuta", "role": "featured", "position": 2},  # resolves to existing_ikura via alias!
            ],
            "delete_source_if_empty": True,
        })
        self.assertResponseCode(s2, 200)
        self.assertTrue(s2["data"]["source_deleted"])
        self.assertEqual(s2["data"]["affected_track_count"], 1)
        self.assertEqual(s2["data"]["aliases_added"], [])
        g_joint = self.dispatch("GetArtist", {"id": joint_id})
        self.assertEqual(g_joint["code"], 404)
        self.assertEqual(g_joint["error"]["type"], "ArtistNotFound")

        t2_art = self.dispatch("track.get_artists", {"track_id": t2})["data"]["artists"]
        self.assertEqual(len(t2_art), 2)
        self.assertEqual(t2_art[1]["artist_id"], existing_ikura)

        # Negative fail-fast tests
        self.assertValidationError(
            self.dispatch("artist.split", {"source_artist_id": existing_ikura, "targets": []}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.split", {"source_artist_id": existing_ikura, "targets": [{"name": "A"}], "track_ids": None}),
            expected_type="InvalidValue",
        )

    def test_split_artist_keep_source_inherit_dedup_and_canonical_rollback(self):
        src_id = self._create_artist("Keep Source Joint")
        existing_id = self._create_artist("Existing Split Member")
        t1 = self._create_audio_and_track("Inherit And Dedup Track", "8")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": src_id, "role": "producer", "position": 4}),
            201,
        )

        # 404 rollback via missing canonical_artist_name: verify DB state completely unchanged
        bad_canon = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"name": "Ghost Rollback Artist", "role": "main", "position": 1}],
            "delete_source_if_empty": True,
            "aliases_to_record": [
                {"alias_name": "Ghost Alias", "canonical_artist_name": "Nonexistent Artist", "source": "manual"},
            ],
        })
        self.assertEqual(bad_canon["code"], 404)
        self.assertEqual(bad_canon["error"]["type"], "ArtistNotFound")
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_id}), 200)
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Ghost Rollback Artist"})["data"], [])
        t1_after_rb = self.dispatch("track.get_artists", {"track_id": t1})["data"]["artists"]
        self.assertEqual(len(t1_after_rb), 1)
        self.assertEqual(t1_after_rb[0]["artist_id"], src_id)
        self.assertEqual(t1_after_rb[0]["role"], "producer")
        self.assertEqual(t1_after_rb[0]["position"], 4)

        # Execute with delete_source_if_empty=False, omitted role/position inheritance,
        # duplicate target dedup, and canonical_artist_name alias resolution
        res = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "delete_source_if_empty": False,
            "targets": [
                {"name": "Inherited Role Member"},
                {"artist_id": existing_id, "role": "engineer", "position": 5},
                {"name": "existing split member", "role": "main", "position": 1},
            ],
            "aliases_to_record": [
                {"alias_name": "Inherited Alt Name", "canonical_artist_name": "Inherited Role Member", "source": "import"},
            ],
        })
        self.assertResponseCode(res, 200)
        self.assertFalse(res["data"]["source_deleted"])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_id}), 200)
        self.assertEqual(len(res["data"]["target_artist_ids"]), 2)
        self.assertEqual(res["data"]["aliases_added"], ["Inherited Alt Name"])

        t1_art = self.dispatch("track.get_artists", {"track_id": t1})["data"]["artists"]
        self.assertEqual(len(t1_art), 2)
        self.assertEqual(t1_art[0]["artist_id"], existing_id)
        self.assertEqual(t1_art[0]["role"], "main")
        self.assertEqual(t1_art[0]["position"], 1)
        self.assertEqual(t1_art[1]["name"], "Inherited Role Member")
        self.assertEqual(t1_art[1]["role"], "producer")
        self.assertEqual(t1_art[1]["position"], 4)

        resolved = self.dispatch("artist.resolve_name", {"name": "Inherited Alt Name"})
        self.assertResponseCode(resolved, 200)
        self.assertEqual(len(resolved["data"]["matches"]), 1)
        self.assertEqual(resolved["data"]["matches"][0]["name"], "Inherited Role Member")

    def test_probe_multi_value_vorbis_tags_and_import_track_overrides(self):
        base_flac = os.path.join(self.test_db_dir, "base_multi.flac")
        multi_flac = os.path.join(self.test_db_dir, "multi_artist.flac")
        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "0.3",
            base_flac,
        ], check=True, capture_output=True, timeout=30)

        _make_flac_with_vorbis_comments(base_flac, multi_flac, [
            ("TITLE", "Embedded Title"),
            ("ARTIST", "YOASOBI"),
            ("ARTIST", "Ayase"),
            ("ARTIST", "ikura"),
            ("ALBUM_ARTIST", "YOASOBI"),
            ("COMPOSER", "Ayase"),
            ("ALBUM", "Embedded Album"),
            ("TRACKNUMBER", "2/9"),
        ])

        # 1. ProbeTrackMetadata preserves all multi-value Vorbis ARTIST tags + composer + raw_* fields
        probe = self.dispatch("ProbeTrackMetadata", {"source_path": multi_flac})
        self.assertResponseCode(probe, 200)
        pdata = probe["data"]
        self.assertEqual(pdata["source_path"], multi_flac)
        self.assertEqual(pdata["raw_artists"], ["YOASOBI", "Ayase", "ikura"])
        self.assertEqual(pdata["album_artist"], "YOASOBI")
        self.assertEqual(pdata["composer"], "Ayase")
        self.assertEqual(pdata["raw_title"], "Embedded Title")
        self.assertEqual(pdata["raw_album"], "Embedded Album")
        self.assertIsNotNone(pdata["raw_artist"])
        self.assertEqual(pdata["parsed_track_position"], 2)

        # 2. ImportTrack with overrides + aliases_to_record (including self-alias skipped cleanly)
        imp = self.dispatch("ImportTrack", {
            "source_path": multi_flac,
            "title_override": "Canonical Title",
            "album_override": "Canonical Album",
            "work_override": "Canonical Work",
            "track_number_override": 7,
            "artists_override": [
                {"name": "ProbeAyase", "role": "producer", "position": 2},
                {"name": "ProbeAyase", "role": "main", "position": 1},  # higher priority wins!
                {"name": "ProbeIkura", "role": "featured", "position": 2},
            ],
            "aliases_to_record": [
                {"alias_name": "Lilas", "canonical_artist_name": "ProbeIkura", "source": "import"},
                {"alias_name": "PROBEIKURA", "canonical_artist_name": "ProbeIkura", "source": "import"},  # self-alias skipped!
            ],
        })
        self.assertResponseCode(imp, 200)
        idata = imp["data"]
        track_id = idata["track_id"]
        work_id = idata["work_id"]
        self.assertEqual(idata["title"], "Canonical Title")
        self.assertTrue(len(work_id) > 0)

        # Verify track metadata + album position + work + artists
        track_got = self.dispatch("GetTrack", {"id": track_id})["data"]
        self.assertEqual(track_got["title"], "Canonical Title")
        self.assertEqual(track_got["album_title"], "Canonical Album")
        self.assertEqual(track_got["work_title"], "Canonical Work")
        self.assertEqual(track_got["track_number"], 7)

        t_artists = self.dispatch("track.get_artists", {"track_id": track_id})["data"]["artists"]
        self.assertEqual(len(t_artists), 2)
        self.assertEqual(t_artists[0]["name"], "ProbeAyase")
        self.assertEqual(t_artists[0]["role"], "main")
        self.assertEqual(t_artists[1]["name"], "ProbeIkura")
        self.assertEqual(t_artists[1]["role"], "featured")

        # Verify self-alias was NOT inserted on ikura, only "Lilas"
        ikura_aliases = self.dispatch("artist.list_aliases", {"artist_id": t_artists[1]["artist_id"]})["data"]["aliases"]
        self.assertEqual([a["alias_name"] for a in ikura_aliases], ["Lilas"])

        # 3. Verify work_override reuse AND artists_override: [] (0 linked artists)
        empty_art_flac = os.path.join(self.test_db_dir, "empty_artists.flac")
        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100", "-t", "0.2",
            empty_art_flac,
        ], check=True, capture_output=True, timeout=30)
        imp_empty = self.dispatch("ImportTrack", {
            "source_path": empty_art_flac,
            "title_override": "Instrumental No Artist",
            "work_override": "Canonical Work",
            "artists_override": [],
        })
        self.assertResponseCode(imp_empty, 200)
        self.assertEqual(imp_empty["data"]["work_id"], work_id)
        self.assertEqual(
            self.dispatch("track.get_artists", {"track_id": imp_empty["data"]["track_id"]})["data"]["artists"],
            [],
        )

        # 4. Verify alias recorded & that a subsequent default ImportTrack resolves via unique alias!
        alias_flac = os.path.join(self.test_db_dir, "alias_match.flac")
        _make_flac_with_vorbis_comments(base_flac, alias_flac, [
            ("TITLE", "Solo Song"),
            ("ARTIST", "LILAS"),  # matches "Lilas" alias of ikura!
        ])
        imp2 = self.dispatch("ImportTrack", {"source_path": alias_flac})
        self.assertResponseCode(imp2, 200)
        self.assertEqual(imp2["data"]["artist_id"], t_artists[1]["artist_id"])

        # 5. Ambiguous alias in default ImportTrack returns 409 Conflict without creating a duplicate artist
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": t_artists[0]["artist_id"], "alias_name": "Lilas"}),
            201,
        )
        ambig_flac = os.path.join(self.test_db_dir, "ambig_alias.flac")
        _make_flac_with_vorbis_comments(base_flac, ambig_flac, [
            ("TITLE", "Ambiguous Alias Song"),
            ("ARTIST", "Lilas"),
        ])
        imp3 = self.dispatch("ImportTrack", {"source_path": ambig_flac})
        self.assertResponseCode(imp3, 409)
        self.assertEqual(imp3["error"]["type"], "Conflict")
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Lilas"})["data"], [])

        # Negative fail-fast validation tests on ImportTrack overrides
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": multi_flac, "title_override": None}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": multi_flac, "track_number_override": 0}),
            expected_type="OutOfRange",
        )
        self.assertValidationError(
            self.dispatch("ImportTrack", {"source_path": multi_flac, "artists_override": "not-an-array"}),
            expected_type="InvalidValue",
        )
        r_404 = self.dispatch("ImportTrack", {
            "source_path": multi_flac,
            "artists_override": [{"artist_id": str(uuid.uuid4()), "role": "main"}],
        })
        self.assertEqual(r_404["code"], 404)
        self.assertEqual(r_404["error"]["type"], "ArtistNotFound")

    def test_probe_id3v24_nul_separated_mp3_with_attached_pic(self):
        cover_png = os.path.join(self.test_db_dir, "cover_pic.png")
        mp3_nul = os.path.join(self.test_db_dir, "id3v24_nul.mp3")
        mp3_multi = os.path.join(self.test_db_dir, "id3v24_multi.mp3")

        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "color=c=blue:s=16x16:d=0.1",
            "-frames:v", "1", cover_png,
        ], check=True, capture_output=True, timeout=30)

        # 1. Real ID3v2.4 MP3 with attached_pic video stream + NUL-separated TPE1 bytes
        # Intentionally omit format title so we prove video attached_pic title does NOT leak!
        subprocess.run([
            "ffmpeg", "-y",
            "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
            "-i", cover_png,
            "-t", "0.3",
            "-map", "0:a", "-map", "1:v",
            "-c:a", "libmp3lame", "-b:a", "64k",
            "-c:v", "png", "-disposition:v:0", "attached_pic",
            "-id3v2_version", "4",
            "-metadata", "artist=Alpha_Beta_Gamma",
            "-metadata:s:v:0", "title=Attached Pic Cover Title",
            "-metadata:s:v:0", "artist=Attached Pic Cover Artist",
            mp3_nul,
        ], check=True, capture_output=True, timeout=30)

        with open(mp3_nul, "rb") as f:
            raw_bytes = bytearray(f.read())
        needle = b"Alpha_Beta_Gamma"
        idx = raw_bytes.find(needle)
        self.assertNotEqual(idx, -1, "Expected TPE1 payload in ID3v2.4 MP3")
        raw_bytes[idx : idx + len(needle)] = b"Alpha\x00Beta\x00Gamma"
        with open(mp3_nul, "wb") as f:
            f.write(raw_bytes)

        # Verify attached_pic video stream tags never leak into ProbeTrackMetadata
        probe_nul = self.dispatch("ProbeTrackMetadata", {"source_path": mp3_nul})
        self.assertResponseCode(probe_nul, 200)
        p_nul = probe_nul["data"]
        self.assertNotEqual(p_nul.get("raw_title"), "Attached Pic Cover Title")
        self.assertNotIn("Attached Pic Cover Artist", p_nul["raw_artists"])
        # Check what ffprobe emits for NUL-separated TPE1 on this FFmpeg version
        ffp = subprocess.run(
            ["ffprobe", "-v", "error", "-show_entries", "format_tags=artist", "-of", "flat", "-i", mp3_nul],
            check=True, capture_output=True, text=True, timeout=30,
        ).stdout
        if "Beta" in ffp:
            self.assertEqual(p_nul["raw_artists"], ["Alpha", "Beta", "Gamma"])
        else:
            # Older FFmpeg 5.x demuxer truncates TPE1 at the first NUL byte
            self.assertEqual(p_nul["raw_artists"], ["Alpha"])

        # 2. Real ID3v2.4 MP3 with attached_pic + multi-artist semicolon values & case-insensitive dedup
        subprocess.run([
            "ffmpeg", "-y",
            "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
            "-i", cover_png,
            "-t", "0.3",
            "-map", "0:a", "-map", "1:v",
            "-c:a", "libmp3lame", "-b:a", "64k",
            "-c:v", "png", "-disposition:v:0", "attached_pic",
            "-id3v2_version", "4",
            "-metadata", "title=Real MP3 Song",
            "-metadata", "artist=Alpha; Beta; alpha;  BETA ",
            "-metadata:s:v:0", "title=Cover Title Ignored",
            mp3_multi,
        ], check=True, capture_output=True, timeout=30)

        probe_multi = self.dispatch("ProbeTrackMetadata", {"source_path": mp3_multi})
        self.assertResponseCode(probe_multi, 200)
        p_multi = probe_multi["data"]
        self.assertEqual(p_multi["raw_title"], "Real MP3 Song")
        self.assertEqual(p_multi["raw_artists"], ["Alpha", "Beta"])

    def test_merge_prefer_target_role_self_alias_and_multi_source_preview(self):
        # Finding 7b: prefer_target_role_on_conflict=True (now default) preserves target's lower-priority role
        tgt_id = self._create_artist("Target Keep Role")
        src_id = self._create_artist("Source Higher Role")
        t1 = self._create_audio_and_track("Keep Role Track", "e")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": tgt_id, "role": "featured", "position": 2}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": src_id, "role": "main", "position": 1}),
            201,
        )

        # Finding 3: source alias matching target canonical name must NOT become self-alias
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src_id, "alias_name": "target keep role", "source": "manual"}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src_id, "alias_name": "Keep Legacy", "source": "manual"}),
            201,
        )

        prev = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt_id,
            "source_artist_ids": [src_id],
        })
        self.assertResponseCode(prev, 200)
        self.assertEqual(len(prev["data"]["aliases_to_add"]), 2)
        self.assertEqual(prev["data"]["role_conflicts"][0]["resolved_role"], "featured")

        # Default MergeArtist (omitting prefer_target_role_on_conflict) defaults to True -> keeps target role
        mres = self.dispatch("artist.merge", {
            "target_artist_id": tgt_id,
            "source_artist_ids": [src_id],
            "record_source_names_as_aliases": True,
        })
        self.assertResponseCode(mres, 200)
        self.assertIsInstance(mres["data"]["aliases_added"], list)
        self.assertEqual(set(mres["data"]["aliases_added"]), set(prev["data"]["aliases_to_add"]))
        self.assertEqual(len(mres["data"]["aliases_added"]), 2)

        # Target's lower-priority role ('featured') preserved, matching preview
        t1_art = self.dispatch("track.get_artists", {"track_id": t1})["data"]["artists"]
        self.assertEqual(len(t1_art), 1)
        self.assertEqual(t1_art[0]["artist_id"], tgt_id)
        self.assertEqual(t1_art[0]["role"], "featured")

        # No self-alias inserted on target
        aliases = self.dispatch("artist.list_aliases", {"artist_id": tgt_id})["data"]["aliases"]
        self.assertNotIn("target keep role", {a["alias_normalized"] for a in aliases})

        # Finding 6: multi-source conflict preview reports overall winning resolved_role
        # under both prefer_target_role_on_conflict=True (default) and False
        mtgt = self._create_artist("Multi Preview Target")
        msrc1 = self._create_artist("Multi Preview Src1")
        msrc2 = self._create_artist("Multi Preview Src2")
        t2 = self._create_audio_and_track("Multi Conflict FFI Track", "f")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t2, "artist_id": mtgt, "role": "engineer", "position": 3}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t2, "artist_id": msrc1, "role": "featured", "position": 2}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t2, "artist_id": msrc2, "role": "main", "position": 1}),
            201,
        )
        mprev_def = self.dispatch("artist.preview_merge", {
            "target_artist_id": mtgt,
            "source_artist_ids": [msrc1, msrc2],
        })
        self.assertResponseCode(mprev_def, 200)
        self.assertEqual(len(mprev_def["data"]["role_conflicts"]), 2)
        for c in mprev_def["data"]["role_conflicts"]:
            self.assertEqual(c["track_id"], t2)
            self.assertEqual(c["resolved_role"], "engineer")

        mprev_false = self.dispatch("artist.preview_merge", {
            "target_artist_id": mtgt,
            "source_artist_ids": [msrc1, msrc2],
            "prefer_target_role_on_conflict": False,
        })
        self.assertResponseCode(mprev_false, 200)
        self.assertEqual(len(mprev_false["data"]["role_conflicts"]), 2)
        for c in mprev_false["data"]["role_conflicts"]:
            self.assertEqual(c["track_id"], t2)
            self.assertEqual(c["resolved_role"], "main")

    def test_split_empty_track_ids_and_deleted_source_alias(self):
        src_id = self._create_artist("Split Audit Source")
        t1 = self._create_audio_and_track("Split Audit Track", "0")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t1, "artist_id": src_id, "role": "main", "position": 1}),
            201,
        )

        # Finding 4a: empty track_ids rejected with 400 InvalidValue
        self.assertValidationError(
            self.dispatch("artist.split", {
                "source_artist_id": src_id,
                "targets": [{"name": "New Member", "role": "main"}],
                "track_ids": [],
            }),
            expected_type="InvalidValue",
        )

        # Finding 4b: alias targeting deleted source fails with 404 ArtistNotFound & rolls back
        r_ghost = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"name": "New Member", "role": "main"}],
            "delete_source_if_empty": True,
            "aliases_to_record": [
                {"alias_name": "Ghost Alias", "artist_id": src_id, "source": "manual"},
            ],
        })
        self.assertEqual(r_ghost["code"], 404)
        self.assertEqual(r_ghost["error"]["type"], "ArtistNotFound")
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_id}), 200)

    def test_import_track_db_failure_maps_to_500_database_error(self):
        wav_path = os.path.join(self.test_db_dir, "db_fail.flac")
        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "0.2",
            wav_path,
        ], check=True, capture_output=True, timeout=30)

        with closing(sqlite3.connect(os.path.join(self.test_db_dir, "lyra.db"))) as conn:
            conn.execute(
                "CREATE TRIGGER fail_work_insert_ffi BEFORE INSERT ON Work "
                "BEGIN SELECT RAISE(ABORT, 'forced_work_db_error'); END;"
            )
            conn.commit()
            try:
                res = self.dispatch("ImportTrack", {
                    "source_path": wav_path,
                    "work_override": "Fail Work",
                })
                self.assertEqual(res["code"], 500)
                self.assertEqual(res["error"]["type"], "DatabaseError")
            finally:
                conn.execute("DROP TRIGGER IF EXISTS fail_work_insert_ffi;")
                conn.commit()

    def test_preview_merge_record_source_names_as_aliases_and_validation(self):
        # 1. Source with NO existing aliases: false -> empty aliases_to_add, true/omitted -> [src_name]
        tgt1 = self._create_artist("Preview Alias Target 1")
        src1 = self._create_artist("Preview Alias Source 1")

        prev_omitted = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt1,
            "source_artist_ids": [src1],
        })
        self.assertResponseCode(prev_omitted, 200)
        self.assertEqual(prev_omitted["data"]["aliases_to_add"], ["Preview Alias Source 1"])

        prev_true = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt1,
            "source_artist_ids": [src1],
            "record_source_names_as_aliases": True,
        })
        self.assertResponseCode(prev_true, 200)
        self.assertEqual(prev_true["data"]["aliases_to_add"], ["Preview Alias Source 1"])

        prev_false = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt1,
            "source_artist_ids": [src1],
            "record_source_names_as_aliases": False,
        })
        self.assertResponseCode(prev_false, 200)
        self.assertEqual(prev_false["data"]["aliases_to_add"], [])

        # Exact parity with artist.merge when record_source_names_as_aliases=False
        merge_false = self.dispatch("artist.merge", {
            "target_artist_id": tgt1,
            "source_artist_ids": [src1],
            "record_source_names_as_aliases": False,
        })
        self.assertResponseCode(merge_false, 200)
        self.assertEqual(merge_false["data"]["aliases_added"], prev_false["data"]["aliases_to_add"])

        # 2. Source WITH existing alias: false includes transferred alias only; true includes both
        tgt2 = self._create_artist("Preview Alias Target 2")
        src2 = self._create_artist("Preview Alias Source 2")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src2, "alias_name": "Carried Alias"}),
            201,
        )

        prev2_false = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt2,
            "source_artist_ids": [src2],
            "record_source_names_as_aliases": False,
        })
        self.assertResponseCode(prev2_false, 200)
        self.assertEqual(prev2_false["data"]["aliases_to_add"], ["Carried Alias"])

        prev2_true = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt2,
            "source_artist_ids": [src2],
            "record_source_names_as_aliases": True,
        })
        self.assertResponseCode(prev2_true, 200)
        self.assertEqual(
            prev2_true["data"]["aliases_to_add"],
            ["Carried Alias", "Preview Alias Source 2"],
        )

        # 3. Fail-fast validation for invalid types (null, string, int -> 400 InvalidValue)
        for bad_val in (None, "false", "true", 1, 0):
            with self.subTest(record_source_names_as_aliases=bad_val):
                res = self.dispatch("artist.preview_merge", {
                    "target_artist_id": tgt2,
                    "source_artist_ids": [src2],
                    "record_source_names_as_aliases": bad_val,
                })
                self.assertValidationError(res, expected_type="InvalidValue")

    def test_governance_handlers_fuzzing_invalid_types_nulls_and_non_uuids(self):
        valid_uuid = str(uuid.uuid4())
        bad_cases = [
            # artist.list_aliases
            ("artist.list_aliases", {"artist_id": None}, "InvalidValue"),
            ("artist.list_aliases", {"artist_id": 123}, "InvalidValue"),
            ("artist.list_aliases", {"artist_id": "not-a-uuid"}, "InvalidValue"),
            # artist.add_alias
            ("artist.add_alias", {}, "MissingParameter"),
            ("artist.add_alias", {"artist_id": None, "alias_name": "X"}, "MissingParameter"),
            ("artist.add_alias", {"artist_id": "not-a-uuid", "alias_name": "X"}, "InvalidValue"),
            ("artist.add_alias", {"artist_id": valid_uuid, "alias_name": None}, "MissingParameter"),
            ("artist.add_alias", {"artist_id": valid_uuid, "alias_name": 42}, "InvalidValue"),
            ("artist.add_alias", {"artist_id": valid_uuid, "alias_name": "X", "source": None}, "InvalidValue"),
            ("artist.add_alias", {"artist_id": valid_uuid, "alias_name": "X", "source": 99}, "InvalidValue"),
            # artist.remove_alias
            ("artist.remove_alias", {}, "MissingParameter"),
            ("artist.remove_alias", {"alias_id": None}, "MissingParameter"),
            ("artist.remove_alias", {"alias_id": 123}, "InvalidValue"),
            ("artist.remove_alias", {"alias_id": "not-a-uuid"}, "InvalidValue"),
            # artist.resolve_name
            ("artist.resolve_name", {}, "MissingParameter"),
            ("artist.resolve_name", {"name": None}, "MissingParameter"),
            ("artist.resolve_name", {"name": 123}, "InvalidValue"),
            ("artist.resolve_name", {"name": "   "}, "InvalidValue"),
            # artist.preview_merge
            ("artist.preview_merge", {}, "MissingParameter"),
            ("artist.preview_merge", {"target_artist_id": "bad-uuid", "source_artist_ids": [valid_uuid]}, "InvalidValue"),
            ("artist.preview_merge", {"target_artist_id": valid_uuid, "source_artist_ids": None}, "MissingParameter"),
            ("artist.preview_merge", {"target_artist_id": valid_uuid, "source_artist_ids": "not-array"}, "InvalidValue"),
            ("artist.preview_merge", {"target_artist_id": valid_uuid, "source_artist_ids": [None]}, "InvalidValue"),
            ("artist.preview_merge", {"target_artist_id": valid_uuid, "source_artist_ids": ["bad-uuid"]}, "InvalidValue"),
            ("artist.preview_merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "prefer_target_role_on_conflict": None,
            }, "InvalidValue"),
            ("artist.preview_merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "prefer_target_role_on_conflict": "yes",
            }, "InvalidValue"),
            ("artist.preview_merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "record_source_names_as_aliases": None,
            }, "InvalidValue"),
            ("artist.preview_merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "record_source_names_as_aliases": "false",
            }, "InvalidValue"),
            ("artist.preview_merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "record_source_names_as_aliases": 1,
            }, "InvalidValue"),
            # artist.merge
            ("artist.merge", {}, "MissingParameter"),
            ("artist.merge", {"target_artist_id": None, "source_artist_ids": [valid_uuid]}, "MissingParameter"),
            ("artist.merge", {"target_artist_id": valid_uuid, "source_artist_ids": [123]}, "InvalidValue"),
            ("artist.merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "record_source_names_as_aliases": None,
            }, "InvalidValue"),
            ("artist.merge", {
                "target_artist_id": valid_uuid,
                "source_artist_ids": [str(uuid.uuid4())],
                "record_source_names_as_aliases": "true",
            }, "InvalidValue"),
            # artist.split
            ("artist.split", {}, "MissingParameter"),
            ("artist.split", {"source_artist_id": "not-a-uuid", "targets": [{"name": "A"}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": None}, "MissingParameter"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [123]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"artist_id": "bad-uuid"}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": None}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A", "role": None}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A", "role": "bogus"}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A", "position": "first"}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A", "position": -1}]}, "OutOfRange"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A", "position": True}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A", "position": 2147483648}]}, "OutOfRange"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "delete_source_if_empty": None}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "track_ids": ["bad-uuid"]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": None}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": "not-array"}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [123]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [{"artist_id": valid_uuid}]}, "MissingParameter"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [{"alias_name": "   ", "artist_id": valid_uuid}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [{"alias_name": "Alias"}]}, "MissingParameter"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [{"alias_name": "Alias", "artist_id": valid_uuid, "source": "bogus"}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [{"alias_name": "Alias", "artist_id": valid_uuid, "source": None}]}, "InvalidValue"),
            ("artist.split", {"source_artist_id": valid_uuid, "targets": [{"name": "A"}], "aliases_to_record": [{"alias_name": "Alias", "artist_id": "bad-uuid"}]}, "InvalidValue"),
            # track.get_artists & track.set_artists
            ("track.get_artists", {}, "MissingParameter"),
            ("track.get_artists", {"track_id": None}, "MissingParameter"),
            ("track.get_artists", {"track_id": "not-a-uuid"}, "InvalidValue"),
            ("track.set_artists", {}, "MissingParameter"),
            ("track.set_artists", {"track_id": "not-a-uuid", "artists": []}, "InvalidValue"),
            ("track.set_artists", {"track_id": valid_uuid, "artists": "not-array"}, "InvalidValue"),
            ("track.set_artists", {"track_id": valid_uuid, "artists": [None]}, "InvalidValue"),
            ("track.set_artists", {"track_id": valid_uuid, "artists": [{"artist_id": "bad-uuid", "role": "main"}]}, "InvalidValue"),
            ("track.set_artists", {"track_id": valid_uuid, "artists": [{"name": 123, "role": "main"}]}, "InvalidValue"),
            ("track.set_artists", {"track_id": valid_uuid, "artists": [{"artist_id": valid_uuid, "role": None}]}, "MissingParameter"),
        ]
        for cmd, params, expected_type in bad_cases:
            with self.subTest(cmd=cmd, params=params, expected_type=expected_type):
                res = self.dispatch(cmd, params)
                self.assertValidationError(res, expected_type=expected_type)



    def test_adr0003_no_legacy_pascal_aliases_for_phase2_commands(self):
        for legacy_cmd in (
            "GetMergeArtistPreview",
            "MergeArtist",
            "SplitArtist",
            "GetTrackArtists",
            "SetTrackArtists",
        ):
            with self.subTest(legacy_cmd=legacy_cmd):
                res = self.dispatch(legacy_cmd, {})
                self.assertEqual(res["code"], 404)
                self.assertEqual(res["error"]["type"], "UnknownCommand")

    def test_unified_canonical_then_alias_resolution_and_alias_hijack_prevention(self):
        # Canonical artist "CanonHijack Band" vs another artist who has alias "canonhijack band"
        canon_id = self._create_artist("CanonHijack Band")
        hijack_id = self._create_artist("Other Hijack Group")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": hijack_id, "alias_name": "canonhijack band"}),
            201,
        )

        # 1. track.set_artists must resolve case/whitespace variant to canonical artist, NOT alias owner
        trk_id = self._create_audio_and_track("Canonical Resolution Track", "7")
        set_res = self.dispatch("track.set_artists", {
            "track_id": trk_id,
            "artists": [{"name": "  CANONHIJACK    BAND  ", "role": "main", "position": 1}],
        })
        self.assertResponseCode(set_res, 200)
        self.assertEqual(len(set_res["data"]["artists"]), 1)
        self.assertEqual(set_res["data"]["artists"][0]["artist_id"], canon_id)

        # 2. ImportTrack (default embedded artist) must also resolve case/whitespace variant to canonical artist
        base_flac = os.path.join(self.test_db_dir, "base_canon.flac")
        canon_flac = os.path.join(self.test_db_dir, "canon_variant.flac")
        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "0.2",
            base_flac,
        ], check=True, capture_output=True, timeout=30)
        _make_flac_with_vorbis_comments(base_flac, canon_flac, [
            ("TITLE", "Canonical Import Song"),
            ("ARTIST", "  canonhijack   band  "),
        ])
        imp = self.dispatch("ImportTrack", {"source_path": canon_flac})
        self.assertResponseCode(imp, 200)
        self.assertEqual(imp["data"]["artist_id"], canon_id)
        self.assertEqual(imp["data"]["artist_ids"], [canon_id])

        # 3. Multi-value raw_artists preserved on default ImportTrack (no artists_override)
        #    with deduplication by resolved artist_id and sequential main positions
        member_id = self._create_artist("CanonHijack Producer")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": member_id, "alias_name": "Producer Alias Tag"}),
            201,
        )
        multi_default_flac = os.path.join(self.test_db_dir, "multi_default.flac")
        _make_flac_with_vorbis_comments(base_flac, multi_default_flac, [
            ("TITLE", "Multi Raw Artists Default Import"),
            ("ARTIST", "  canonhijack   band "),
            ("ARTIST", "Producer Alias Tag"),
            ("ARTIST", "CanonHijack Producer"),  # resolves to same member_id -> deduped!
            ("ARTIST", "CanonHijack Vocalist"),
        ])
        imp_multi = self.dispatch("ImportTrack", {"source_path": multi_default_flac})
        self.assertResponseCode(imp_multi, 200)
        multi_ids = imp_multi["data"]["artist_ids"]
        self.assertEqual(len(multi_ids), 3)
        self.assertEqual(imp_multi["data"]["artist_id"], canon_id)
        self.assertEqual(multi_ids[0], canon_id)
        self.assertEqual(multi_ids[1], member_id)

        linked = self.dispatch("track.get_artists", {"track_id": imp_multi["data"]["track_id"]})["data"]["artists"]
        self.assertEqual(len(linked), 3)
        self.assertEqual([a["artist_id"] for a in linked], multi_ids)
        self.assertEqual([a["role"] for a in linked], ["main", "main", "main"])
        self.assertEqual([a["position"] for a in linked], [0, 1, 2])
        self.assertEqual(linked[2]["name"], "CanonHijack Vocalist")

    def test_split_artist_self_target_and_zero_match_no_orphans(self):
        src_id = self._create_artist("Self Split Source")
        other_id = self._create_artist("Existing Split Target")
        self.assertResponseCode(
            self.dispatch("artist.add_alias", {"artist_id": src_id, "alias_name": "Self Split Alias"}),
            201,
        )
        t_linked = self._create_audio_and_track("Linked Track", "5")
        t_unlinked = self._create_audio_and_track("Unlinked Track", "6")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": t_linked, "artist_id": src_id, "role": "main", "position": 1}),
            201,
        )

        # 1. Self-target by artist_id, normalized canonical name, and unique alias -> 400 InvalidValue, 0 orphans
        for target_entry in (
            {"artist_id": src_id, "role": "main"},
            {"name": "  self   split   source ", "role": "main"},
            {"name": "self split alias", "role": "main"},
        ):
            with self.subTest(target_entry=target_entry):
                res = self.dispatch("artist.split", {
                    "source_artist_id": src_id,
                    "targets": [
                        {"name": "Must Not Create Orphan", "role": "featured"},
                        target_entry,
                    ],
                })
                self.assertValidationError(res, expected_type="InvalidValue")
                self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Must Not Create Orphan"})["data"], [])

        # 2. Zero-match split (track_ids has no match for source_artist_id) -> affected_track_count == 0, 0 orphans
        zero_res = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "track_ids": [t_unlinked],
            "targets": [
                {"artist_id": other_id, "role": "main"},
                {"name": "Zero Match Orphan Artist", "role": "featured"},
            ],
            "delete_source_if_empty": True,
        })
        self.assertResponseCode(zero_res, 200)
        self.assertEqual(zero_res["data"]["affected_track_count"], 0)
        self.assertFalse(zero_res["data"]["source_deleted"])
        self.assertEqual(zero_res["data"]["target_artist_ids"], [other_id])
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Zero Match Orphan Artist"})["data"], [])
        self.assertResponseCode(self.dispatch("GetArtist", {"id": src_id}), 200)

        # 3. Zero-match split must still validate aliases_to_record before early return
        zero_bad_id = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "track_ids": [t_unlinked],
            "targets": [{"artist_id": other_id, "role": "main"}],
            "aliases_to_record": [{"alias_name": "Ghost Alias", "artist_id": str(uuid.uuid4())}],
        })
        self.assertResponseCode(zero_bad_id, 404)
        self.assertEqual(zero_bad_id["error"]["type"], "ArtistNotFound")

        zero_uncreated_canon = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "track_ids": [t_unlinked],
            "targets": [{"name": "Zero Match Uncreated Target", "role": "main"}],
            "aliases_to_record": [{"alias_name": "Uncreated Alias", "canonical_artist_name": "Zero Match Uncreated Target"}],
        })
        self.assertResponseCode(zero_uncreated_canon, 404)
        self.assertEqual(zero_uncreated_canon["error"]["type"], "ArtistNotFound")
        self.assertEqual(self.dispatch("GetArtistsByName", {"name": "Zero Match Uncreated Target"})["data"], [])

        zero_valid_alias = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "track_ids": [t_unlinked],
            "targets": [{"artist_id": other_id, "role": "main"}],
            "aliases_to_record": [{"alias_name": "Valid Existing Target Alias", "artist_id": other_id}],
        })
        self.assertResponseCode(zero_valid_alias, 200)
        self.assertEqual(zero_valid_alias["data"]["affected_track_count"], 0)
        self.assertEqual(zero_valid_alias["data"]["aliases_added"], ["Valid Existing Target Alias"])
        other_aliases = self.dispatch("artist.list_aliases", {"artist_id": other_id})
        self.assertResponseCode(other_aliases, 200)
        self.assertEqual(
            [a["alias_name"] for a in other_aliases["data"]["aliases"]],
            ["Valid Existing Target Alias"],
        )

    def test_import_track_missing_artist_id_and_name_returns_400(self):
        wav_path = os.path.join(self.test_db_dir, "missing_artist_fields.flac")
        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "0.2",
            wav_path,
        ], check=True, capture_output=True, timeout=30)
        res = self.dispatch("ImportTrack", {
            "source_path": wav_path,
            "artists_override": [{"role": "main"}],
        })
        self.assertValidationError(res, expected_type="MissingParameter")

    def test_audit_hardening_split_mutual_exclusion_limits_unicode_and_bounds(self):
        src_id = self._create_artist("Split Bounds Source")
        tgt_id = self._create_artist("Split Bounds Target")
        track_id = self._create_audio_and_track("Split Bounds Track", "f")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": track_id, "artist_id": src_id, "role": "main", "position": 0}),
            201,
        )

        # 1. artist.split mutual exclusion: targets[i] with both artist_id and name -> 400 InvalidValue
        both_target = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"artist_id": tgt_id, "name": "Split Bounds Target", "role": "main"}],
        })
        self.assertValidationError(both_target, expected_type="InvalidValue")

        # 2. artist.split mutual exclusion: aliases_to_record[i] with both artist_id and canonical_artist_name -> 400 InvalidValue
        both_alias = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"artist_id": tgt_id, "role": "main"}],
            "aliases_to_record": [{
                "alias_name": "Old Source",
                "artist_id": tgt_id,
                "canonical_artist_name": "Split Bounds Target",
            }],
        })
        self.assertValidationError(both_alias, expected_type="InvalidValue")

        # 3. Array size limits & string max_length (512) in artist_handlers
        too_many_targets = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"name": f"T{i}", "role": "main"} for i in range(129)],
        })
        self.assertValidationError(too_many_targets, expected_type="OutOfRange")

        too_many_aliases = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"artist_id": tgt_id, "role": "main"}],
            "aliases_to_record": [{"alias_name": f"A{i}", "artist_id": tgt_id} for i in range(129)],
        })
        self.assertValidationError(too_many_aliases, expected_type="OutOfRange")

        too_many_sources = self.dispatch("artist.preview_merge", {
            "target_artist_id": tgt_id,
            "source_artist_ids": [str(uuid.uuid4()) for _ in range(129)],
        })
        self.assertValidationError(too_many_sources, expected_type="OutOfRange")

        long_name = "x" * 513
        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": tgt_id, "alias_name": long_name}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.resolve_name", {"name": long_name}),
            expected_type="InvalidValue",
        )

        # 4. Unicode whitespace-only inputs rejected with 400 InvalidValue, and NFC/case folding works end-to-end
        for ws in ("\u3000", "\u3000\u00a0"):
            self.assertValidationError(
                self.dispatch("artist.add_alias", {"artist_id": tgt_id, "alias_name": ws}),
                expected_type="InvalidValue",
            )
        self.assertValidationError(
            self.dispatch("artist.resolve_name", {"name": "\u3000"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("track.set_artists", {
                "track_id": track_id,
                "artists": [{"name": "\u3000", "role": "main"}],
            }),
            expected_type="InvalidValue",
        )
        bjork_id = self._create_artist("Björk")
        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": bjork_id, "alias_name": "BJÖRK"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("artist.add_alias", {"artist_id": bjork_id, "alias_name": "Bjo\u0308rk"}),
            expected_type="InvalidValue",
        )
        add_u = self.dispatch("artist.add_alias", {"artist_id": bjork_id, "alias_name": "米津\u3000玄師"})
        self.assertResponseCode(add_u, 201)
        res_u = self.dispatch("artist.resolve_name", {"name": "米津 玄師"})
        self.assertResponseCode(res_u, 200)
        self.assertEqual(len(res_u["data"]["matches"]), 1)
        self.assertEqual(res_u["data"]["matches"][0]["artist_id"], bjork_id)

        # 5. Upper-bound > INT_MAX error message must reflect upper bound (not just ">= 0")
        over_pos = self.dispatch("track.set_artists", {
            "track_id": track_id,
            "artists": [{"artist_id": tgt_id, "role": "main", "position": 2147483648}],
        })
        self.assertValidationError(over_pos, expected_type="OutOfRange")
        self.assertIn("2147483647", over_pos["error"]["message"])

        # 6. Duplicate ARTIST tags in Vorbis comments: raw_artists preserves split entries;
        #    raw_artist matches artist (FFmpeg joins duplicate Vorbis comments with ';')
        base_flac = os.path.join(self.test_db_dir, "dup_artist_base.flac")
        dup_flac = os.path.join(self.test_db_dir, "dup_artist.flac")
        subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "0.2",
            base_flac,
        ], check=True, capture_output=True, timeout=30)
        _make_flac_with_vorbis_comments(base_flac, dup_flac, [
            ("TITLE", "Dup Artist Song"),
            ("ARTIST", "First Artist"),
            ("ARTIST", "Second Artist"),
        ])
        probe_res = self.dispatch("ProbeTrackMetadata", {"source_path": dup_flac})
        self.assertResponseCode(probe_res, 200)
        self.assertEqual(probe_res["data"]["raw_artists"], ["First Artist", "Second Artist"])
        self.assertEqual(probe_res["data"]["raw_artist"], probe_res["data"]["artist"])
        self.assertEqual(probe_res["data"]["raw_artist"], "First Artist;Second Artist")

        # 7. Ambiguous canonical_artist_name in aliases_to_record returns 409 Conflict,
        #    and artist.split rejects self-name (400) and ambiguous canonical target (409)
        ambig_a = self._create_artist("Ambig Canonical")
        ambig_b = self._create_artist("ambig  canonical")
        self.assertNotEqual(ambig_a, ambig_b)
        ambig_split = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"artist_id": tgt_id, "role": "main"}],
            "aliases_to_record": [{"alias_name": "Ambig Alias", "canonical_artist_name": "AMBIG CANONICAL"}],
        })
        self.assertResponseCode(ambig_split, 409)
        self.assertEqual(ambig_split["error"]["type"], "Conflict")

        self_name_ambig_split = self.dispatch("artist.split", {
            "source_artist_id": ambig_a,
            "targets": [{"name": "AMBIG CANONICAL", "role": "main"}],
        })
        self.assertValidationError(self_name_ambig_split, expected_type="InvalidValue")

        ambig_target_split = self.dispatch("artist.split", {
            "source_artist_id": src_id,
            "targets": [{"name": "AMBIG CANONICAL", "role": "main"}],
        })
        self.assertResponseCode(ambig_target_split, 409)
        self.assertEqual(ambig_target_split["error"]["type"], "Conflict")

        # 8. artist.preview_merge role_conflicts deterministically sorted by (track_id ASC, source_artist_id ASC)
        s_a = self._create_artist("Merge Conflict A")
        s_b = self._create_artist("Merge Conflict B")
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": track_id, "artist_id": tgt_id, "role": "featured", "position": 1}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": track_id, "artist_id": s_a, "role": "producer", "position": 2}),
            201,
        )
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": track_id, "artist_id": s_b, "role": "remixer", "position": 3}),
            201,
        )
        p1 = self.dispatch("artist.preview_merge", {"target_artist_id": tgt_id, "source_artist_ids": [s_a, s_b]})
        p2 = self.dispatch("artist.preview_merge", {"target_artist_id": tgt_id, "source_artist_ids": [s_b, s_a]})
        self.assertResponseCode(p1, 200)
        self.assertResponseCode(p2, 200)
        expected_ids = sorted([s_a, s_b])
        self.assertEqual([c["source_artist_id"] for c in p1["data"]["role_conflicts"]], expected_ids)
        self.assertEqual([c["source_artist_id"] for c in p2["data"]["role_conflicts"]], expected_ids)

        # 9. artist.list_aliases rejects non-object params with 400 InvalidCommandFormat
        for bad_params in ([], "not-an-object", 123, None):
            bad_list = self.dispatch("artist.list_aliases", bad_params)
            self.assertValidationError(bad_list, expected_type="InvalidCommandFormat")


    def test_embedded_nul_bytes_rejected_with_400_invalid_value(self):
        artist_id = self._create_artist("Nul FFI Artist")
        track_id = self._create_audio_and_track("Nul FFI Track", "7")

        for bad in ("\x00", "  \x00  ", "Alpha\x00Beta"):
            self.assertValidationError(
                self.dispatch("artist.add_alias", {"artist_id": artist_id, "alias_name": bad}),
                expected_type="InvalidValue",
            )
            self.assertValidationError(
                self.dispatch("artist.resolve_name", {"name": bad}),
                expected_type="InvalidValue",
            )
            self.assertValidationError(
                self.dispatch("track.set_artists", {
                    "track_id": track_id,
                    "artists": [{"name": bad, "role": "main"}],
                }),
                expected_type="InvalidValue",
            )
            self.assertValidationError(
                self.dispatch("artist.split", {
                    "source_artist_id": artist_id,
                    "targets": [{"name": bad, "role": "main"}],
                }),
                expected_type="InvalidValue",
            )
            self.assertValidationError(
                self.dispatch("CreateArtist", {"name": bad}),
                expected_type="InvalidValue",
            )

    def test_create_and_update_artist_reject_whitespace_only_name(self):
        for ws in ("   ", "\u3000", " \t\u3000\u00a0 "):
            res = self.dispatch("CreateArtist", {"name": ws})
            self.assertValidationError(res, expected_type="InvalidValue")

        valid_id = self._create_artist("  Valid Artist Name  ")
        got = self.dispatch("GetArtist", {"id": valid_id})
        self.assertResponseCode(got, 200)
        self.assertEqual(got["data"]["name"], "Valid Artist Name")

        for ws in ("   ", "\u3000", " \t\u3000\u00a0 "):
            upd = self.dispatch("UpdateArtist", {"id": valid_id, "name": ws})
            self.assertValidationError(upd, expected_type="InvalidValue")

        got_after = self.dispatch("GetArtist", {"id": valid_id})
        self.assertResponseCode(got_after, 200)
        self.assertEqual(got_after["data"]["name"], "Valid Artist Name")

    def test_add_track_artist_rejects_negative_position(self):
        art_id = self._create_artist("Pos Artist")
        trk_id = self._create_audio_and_track("Pos Track")
        resp = self.dispatch(
            "AddTrackArtist",
            {"track_id": trk_id, "artist_id": art_id, "role": "main", "position": -1},
        )
        self.assertValidationError(resp, expected_type="OutOfRange")

        ok = self.dispatch(
            "AddTrackArtist",
            {"track_id": trk_id, "artist_id": art_id, "role": "main", "position": 1},
        )
        self.assertResponseCode(ok, 201)
        upd_resp = self.dispatch(
            "UpdateTrackArtist",
            {"track_id": trk_id, "artist_id": art_id, "position": -1},
        )
        self.assertValidationError(upd_resp, expected_type="OutOfRange")

    def test_exact_match_does_not_bypass_normalized_ambiguity_conflict(self):
        upper_id = self._create_artist("ExactConflictBand")
        lower_id = self._create_artist("exactconflictband")
        src_id = self._create_artist("Joint Source")
        trk_id = self._create_audio_and_track("Ambiguous Track")
        self.assertResponseCode(
            self.dispatch(
                "AddTrackArtist",
                {"track_id": trk_id, "artist_id": src_id, "role": "main", "position": 1},
            ),
            201,
        )

        # track.set_artists with exact spelling "ExactConflictBand" must return 409 Conflict
        res_set = self.dispatch(
            "track.set_artists",
            {"track_id": trk_id, "artists": [{"name": "ExactConflictBand", "role": "main", "position": 1}]},
        )
        self.assertResponseCode(res_set, 409)
        self.assertEqual(res_set["error"]["type"], "Conflict")

        # artist.split targeting exact spelling "ExactConflictBand" must return 409 Conflict
        res_split = self.dispatch(
            "artist.split",
            {"source_artist_id": src_id, "targets": [{"name": "ExactConflictBand", "role": "main"}]},
        )
        self.assertResponseCode(res_split, 409)
        self.assertEqual(res_split["error"]["type"], "Conflict")

        # Disambiguating by explicit artist_id still succeeds
        res_ok = self.dispatch(
            "track.set_artists",
            {"track_id": trk_id, "artists": [{"artist_id": upper_id, "role": "main", "position": 1}]},
        )
        self.assertResponseCode(res_ok, 200)
        self.assertNotEqual(upper_id, lower_id)

    def test_explicit_null_rejected_on_optional_artist_pagination_and_delete_fields(self):
        # CreateArtist optional external IDs
        for field in ("musicbrainz_id", "ytm_id", "spotify_id"):
            res = self.dispatch("CreateArtist", {"name": f"NullTest {field}", field: None})
            self.assertValidationError(res, expected_type="InvalidValue")

        art_id = self._create_artist("Null Check Artist")

        # UpdateArtist optional fields
        for field in ("name", "musicbrainz_id", "ytm_id", "spotify_id"):
            payload = {"id": art_id, field: None}
            if field != "name":
                payload["name"] = "Updated Name"
            res = self.dispatch("UpdateArtist", payload)
            self.assertValidationError(res, expected_type="InvalidValue")

        # artist.split targets[i].position = null
        res_split_pos = self.dispatch(
            "artist.split",
            {
                "source_artist_id": art_id,
                "targets": [{"name": "Split Target", "role": "main", "position": None}],
            },
        )
        self.assertValidationError(res_split_pos, expected_type="InvalidValue")

        # parse_pagination: ListArtists with explicit null offset/limit/search
        for field in ("offset", "limit", "search"):
            res_list = self.dispatch("ListArtists", {field: None})
            self.assertValidationError(res_list, expected_type="InvalidValue")

        # parse_delete_entity_id: explicit null companion key must be rejected with InvalidValue
        res_del_alias_null = self.dispatch("DeleteArtist", {"id": art_id, "artist_id": None})
        self.assertValidationError(res_del_alias_null, expected_type="InvalidValue")

        res_del_id_null = self.dispatch("DeleteArtist", {"id": None, "artist_id": art_id})
        self.assertValidationError(res_del_id_null, expected_type="InvalidValue")

        # parse_delete_entity_id: solo-null and both-null payloads must return 400 InvalidValue (not MissingParameter)
        for null_payload in (
            {"id": None},
            {"artist_id": None},
            {"id": None, "artist_id": None},
        ):
            res_del_null = self.dispatch("DeleteArtist", null_payload)
            self.assertEqual(res_del_null["code"], 400)
            self.assertEqual(res_del_null["error"]["type"], "InvalidValue")

        # Artist must still exist after rejected delete attempts
        self.assertResponseCode(self.dispatch("GetArtist", {"id": art_id}), 200)

    def test_merge_and_split_trigger_abort_rollback_500(self):
        """Trigger-induced mid-tx failures in artist.merge and artist.split return 500 DatabaseError and roll back cleanly."""
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        src = self.dispatch("CreateArtist", {"name": "Py RB Source"})["data"]["id"]
        tgt = self.dispatch("CreateArtist", {"name": "Py RB Target"})["data"]["id"]
        pcm_hash = self.valid_pcm_hash("py_rb_500_audio")
        self.ensure_audio(pcm_hash, duration=1000)

        track_id = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": "Py RB Track"})["data"]["id"]
        self.assertResponseCode(
            self.dispatch("AddTrackArtist", {"track_id": track_id, "artist_id": src, "role": "main", "position": 0}),
            201,
        )

        with closing(sqlite3.connect(db_path)) as conn:
            conn.execute(
                "CREATE TRIGGER fail_artist_del_py BEFORE DELETE ON Artist "
                "BEGIN SELECT RAISE(ABORT, 'forced mid-tx failure'); END;"
            )
            conn.commit()

        try:
            res_merge = self.dispatch("artist.merge", {"target_artist_id": tgt, "source_artist_ids": [src]})
            self.assertEqual(res_merge["code"], 500)
            self.assertEqual(res_merge["error"]["type"], "DatabaseError")

            res_split = self.dispatch(
                "artist.split",
                {
                    "source_artist_id": src,
                    "targets": [{"name": "Py Split Orphan A"}, {"name": "Py Split Orphan B"}],
                    "delete_source_if_empty": True,
                },
            )
            self.assertEqual(res_split["code"], 500)
            self.assertEqual(res_split["error"]["type"], "DatabaseError")

            # Verify full restoration
            with closing(sqlite3.connect(db_path)) as conn:
                self.assertEqual(conn.execute("SELECT COUNT(*) FROM Artist WHERE id = ?", (src,)).fetchone()[0], 1)
                self.assertEqual(
                    conn.execute("SELECT COUNT(*) FROM Artist WHERE name IN ('Py Split Orphan A', 'Py Split Orphan B')").fetchone()[0],
                    0,
                )
                self.assertEqual(
                    conn.execute("SELECT COUNT(*) FROM Track_Artist WHERE track_id = ? AND artist_id = ?", (track_id, src)).fetchone()[0],
                    1,
                )
                self.assertEqual(
                    conn.execute("SELECT COUNT(*) FROM Track_Artist WHERE track_id = ?", (track_id,)).fetchone()[0],
                    1,
                )
        finally:
            with closing(sqlite3.connect(db_path)) as conn:
                conn.execute("DROP TRIGGER IF EXISTS fail_artist_del_py;")
                conn.commit()


if __name__ == "__main__":
    unittest.main()
