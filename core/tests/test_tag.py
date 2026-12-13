# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import uuid
from base_test_case import BaseLyraTestCase


class TestTagController(BaseLyraTestCase):

    def test_tag_create_default_and_custom_categories(self):
        res_default = self.dispatch("tag.create", {"name": "Live Recording"})
        self.assertResponseCode(res_default, 201)
        self.assertEqual(res_default["data"]["name"], "Live Recording")
        self.assertEqual(res_default["data"]["category"], "general")
        self.assertTrue("id" in res_default["data"] and len(res_default["data"]["id"]) == 36)
        self.assertTrue("created_at" in res_default["data"] and res_default["data"]["created_at"] is not None)

        for cat in ["general", "mood", "era", "style", "quality", "genre"]:
            res = self.dispatch("tag.create", {"id": "", "name": f"Tag {cat}", "category": cat})
            self.assertResponseCode(res, 201)
            self.assertEqual(res["data"]["category"], cat)

    def test_tag_create_validation_errors(self):
        res_missing = self.dispatch("tag.create", {})
        self.assertValidationError(res_missing, expected_type="MissingParameter")

        res_null = self.dispatch("tag.create", {"name": None})
        self.assertValidationError(res_null, expected_type="MissingParameter")

        res_empty = self.dispatch("tag.create", {"name": ""})
        self.assertValidationError(res_empty, expected_type="InvalidValue")

        res_blank = self.dispatch("tag.create", {"name": "   "})
        self.assertValidationError(res_blank, expected_type="InvalidValue")

        res_bad_type = self.dispatch("tag.create", {"name": 123})
        self.assertValidationError(res_bad_type, expected_type="InvalidValue")

        res_bad_cat = self.dispatch("tag.create", {"name": "Jazz", "category": ""})
        self.assertValidationError(res_bad_cat, expected_type="InvalidValue")

    def test_tag_list_filters_and_pagination(self):
        prefix = f"Filter_{uuid.uuid4().hex[:8]}"
        self.dispatch("tag.create", {"name": f"{prefix}_Post-Bop", "category": "genre"})
        self.dispatch("tag.create", {"name": f"{prefix}_Cool Jazz", "category": "genre"})
        self.dispatch("tag.create", {"name": f"{prefix}_Melancholic", "category": "mood"})

        res_all = self.dispatch("tag.list", {"offset": 0, "limit": 2, "search": prefix})
        self.assertResponseCode(res_all, 200)
        self.assertEqual(res_all["data"]["total"], 3)
        self.assertEqual(len(res_all["data"]["items"]), 2)

        res_cat = self.dispatch("tag.list", {"search": prefix, "category": "genre"})
        self.assertResponseCode(res_cat, 200)
        self.assertEqual(res_cat["data"]["total"], 2)

        res_search = self.dispatch("tag.list", {"search": f"{prefix}_Cool", "category": "genre"})
        self.assertResponseCode(res_search, 200)
        self.assertEqual(res_search["data"]["total"], 1)
        self.assertEqual(res_search["data"]["items"][0]["name"], f"{prefix}_Cool Jazz")

        res_bad_offset = self.dispatch("tag.list", {"offset": -1})
        self.assertValidationError(res_bad_offset, expected_type="OutOfRange")

        res_bad_cat = self.dispatch("tag.list", {"category": 42})
        self.assertValidationError(res_bad_cat, expected_type="InvalidValue")

    def test_tag_delete(self):
        created = self.dispatch("tag.create", {"name": "Temp Tag"})
        self.assertResponseCode(created, 201)
        tag_id = created["data"]["id"]

        res_del = self.dispatch("tag.delete", {"id": tag_id})
        self.assertResponseCode(res_del, 200)

        res_del_again = self.dispatch("tag.delete", {"id": tag_id})
        self.assertResponseCode(res_del_again, 404)
        self.assertEqual(res_del_again["error"]["type"], "TagNotFound")

        res_bad_uuid = self.dispatch("tag.delete", {"id": "not-a-uuid"})
        self.assertValidationError(res_bad_uuid, expected_type="InvalidValue")

        res_missing = self.dispatch("tag.delete", {})
        self.assertValidationError(res_missing, expected_type="MissingParameter")

    def test_tag_assign_remove_and_get_entity_tags(self):
        artist = self.dispatch("CreateArtist", {"name": "Bill Evans"})
        self.assertResponseCode(artist, 201)
        artist_id = artist["data"]["id"]

        t1 = self.dispatch("tag.create", {"name": "Modal Jazz", "category": "genre"})["data"]["id"]
        t2 = self.dispatch("tag.create", {"name": "1960s", "category": "era"})["data"]["id"]

        # Assign multiple tags to the same entity
        res_a1 = self.dispatch("tag.assign", {"entity_id": artist_id, "tag_id": t1, "entity_type": "artist"})
        self.assertResponseCode(res_a1, 201)
        res_a2 = self.dispatch("tag.assign", {"entity_id": artist_id, "tag_id": t2})
        self.assertResponseCode(res_a2, 201)

        res_get = self.dispatch("tag.get_entity_tags", {"entity_id": artist_id, "entity_type": "artist"})
        self.assertResponseCode(res_get, 200)
        names = [item["name"] for item in res_get["data"]]
        self.assertEqual(names, ["1960s", "Modal Jazz"])

        # Remove one tag
        res_rem = self.dispatch("tag.remove", {"entity_id": artist_id, "tag_id": t1})
        self.assertResponseCode(res_rem, 200)

        # Removing again returns 404 RelationNotFound
        res_rem_missing = self.dispatch("tag.remove", {"entity_id": artist_id, "tag_id": t1})
        self.assertResponseCode(res_rem_missing, 404)
        self.assertEqual(res_rem_missing["error"]["type"], "RelationNotFound")

        # Assign validation & 404 errors
        res_missing_entity = self.dispatch("tag.assign", {"entity_id": str(uuid.uuid4()), "tag_id": t2})
        self.assertResponseCode(res_missing_entity, 404)
        self.assertEqual(res_missing_entity["error"]["type"], "NotFound")

        res_missing_tag = self.dispatch("tag.assign", {"entity_id": artist_id, "tag_id": str(uuid.uuid4())})
        self.assertResponseCode(res_missing_tag, 404)
        self.assertEqual(res_missing_tag["error"]["type"], "TagNotFound")

        res_invalid_type = self.dispatch("tag.assign", {"entity_id": artist_id, "tag_id": t2, "entity_type": "invalid"})
        self.assertValidationError(res_invalid_type, expected_type="InvalidValue")

        res_mismatched_type = self.dispatch("tag.assign", {"entity_id": artist_id, "tag_id": t2, "entity_type": "track"})
        self.assertResponseCode(res_mismatched_type, 404)
        self.assertEqual(res_mismatched_type["error"]["type"], "NotFound")

        res_assign_to_tag = self.dispatch("tag.assign", {"entity_id": t1, "tag_id": t2})
        self.assertResponseCode(res_assign_to_tag, 404)
        self.assertEqual(res_assign_to_tag["error"]["type"], "NotFound")

        res_rem_invalid_type = self.dispatch("tag.remove", {"entity_id": artist_id, "tag_id": t2, "entity_type": "invalid"})
        self.assertValidationError(res_rem_invalid_type, expected_type="InvalidValue")

        res_rem_mismatched_type = self.dispatch("tag.remove", {"entity_id": artist_id, "tag_id": t2, "entity_type": "track"})
        self.assertResponseCode(res_rem_mismatched_type, 404)
        self.assertEqual(res_rem_mismatched_type["error"]["type"], "NotFound")

        res_bad_get = self.dispatch("tag.get_entity_tags", {"entity_id": "bad"})
        self.assertValidationError(res_bad_get, expected_type="InvalidValue")

        res_get_invalid_type = self.dispatch("tag.get_entity_tags", {"entity_id": artist_id, "entity_type": "invalid"})
        self.assertValidationError(res_get_invalid_type, expected_type="InvalidValue")

        res_get_mismatched_type = self.dispatch("tag.get_entity_tags", {"entity_id": artist_id, "entity_type": "track"})
        self.assertResponseCode(res_get_mismatched_type, 404)
        self.assertEqual(res_get_mismatched_type["error"]["type"], "NotFound")

        res_get_missing_entity = self.dispatch("tag.get_entity_tags", {"entity_id": str(uuid.uuid4())})
        self.assertResponseCode(res_get_missing_entity, 404)
        self.assertEqual(res_get_missing_entity["error"]["type"], "NotFound")

        res_get_tag_as_entity = self.dispatch("tag.get_entity_tags", {"entity_id": t1})
        self.assertResponseCode(res_get_tag_as_entity, 404)
        self.assertEqual(res_get_tag_as_entity["error"]["type"], "NotFound")

    def test_tag_update_success_and_validation(self):
        created = self.dispatch("tag.create", {"name": "Initial Tag", "category": "mood"})
        self.assertResponseCode(created, 201)
        tag_id = created["data"]["id"]
        created_at = created["data"]["created_at"]

        # Update name only (with whitespace trimming)
        res_name = self.dispatch("tag.update", {"id": tag_id, "name": "  Renamed Tag  "})
        self.assertResponseCode(res_name, 200)
        self.assertEqual(res_name["data"]["id"], tag_id)
        self.assertEqual(res_name["data"]["name"], "Renamed Tag")
        self.assertEqual(res_name["data"]["category"], "mood")
        self.assertEqual(res_name["data"]["created_at"], created_at)

        # Update category only (with whitespace trimming)
        res_cat = self.dispatch("tag.update", {"id": tag_id, "category": "  genre  "})
        self.assertResponseCode(res_cat, 200)
        self.assertEqual(res_cat["data"]["name"], "Renamed Tag")
        self.assertEqual(res_cat["data"]["category"], "genre")

        # Update both name and category
        res_both = self.dispatch("tag.update", {"id": tag_id, "name": "Final Tag", "category": "era"})
        self.assertResponseCode(res_both, 200)
        self.assertEqual(res_both["data"]["name"], "Final Tag")
        self.assertEqual(res_both["data"]["category"], "era")

        # Verify persisted via tag.list
        res_list = self.dispatch("tag.list", {"search": "Final Tag", "category": "era"})
        self.assertResponseCode(res_list, 200)
        self.assertEqual(res_list["data"]["total"], 1)
        self.assertEqual(res_list["data"]["items"][0]["id"], tag_id)

        # Validation errors: missing/invalid id
        self.assertValidationError(self.dispatch("tag.update", {"name": "X"}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("tag.update", {"id": "not-a-uuid", "name": "X"}), expected_type="InvalidValue")

        # Validation errors: neither field provided
        self.assertValidationError(self.dispatch("tag.update", {"id": tag_id}), expected_type="InvalidValue")

        # Validation errors: null, empty, blank, bad type, control chars
        for payload in (
            {"id": tag_id, "name": None},
            {"id": tag_id, "category": None},
            {"id": tag_id, "name": None, "category": "genre"},
            {"id": tag_id, "name": "Valid", "category": None},
            {"id": tag_id, "name": ""},
            {"id": tag_id, "category": ""},
            {"id": tag_id, "name": "   "},
            {"id": tag_id, "category": "\t  "},
            {"id": tag_id, "name": 123},
            {"id": tag_id, "category": 456},
            {"id": tag_id, "name": "bad\nname"},
            {"id": tag_id, "category": "bad\tcat"},
        ):
            self.assertValidationError(self.dispatch("tag.update", payload), expected_type="InvalidValue")

        # 404 TagNotFound for missing UUID and wrong-entity-type UUID (Artist)
        artist = self.dispatch("CreateArtist", {"name": "Not A Tag Artist"})
        self.assertResponseCode(artist, 201)
        for bad_id in (str(uuid.uuid4()), artist["data"]["id"]):
            res_404 = self.dispatch("tag.update", {"id": bad_id, "name": "Ghost"})
            self.assertResponseCode(res_404, 404)
            self.assertEqual(res_404["error"]["type"], "TagNotFound")

    def test_tag_get_entities_and_filtering(self):
        tag_id = self.dispatch("tag.create", {"name": "Cross Entity Tag", "category": "style"})["data"]["id"]

        # Empty tag -> 200 []
        res_empty = self.dispatch("tag.get_entities", {"tag_id": tag_id})
        self.assertResponseCode(res_empty, 200)
        self.assertEqual(res_empty["data"], [])

        # Create one of each taggable entity type plus a second track to verify entity_id ASC ordering
        album_id = self.dispatch("CreateAlbum", {"title": "Tagged Album"})["data"]["id"]
        artist_id = self.dispatch("CreateArtist", {"name": "Tagged Artist"})["data"]["id"]
        playlist_id = self.dispatch("CreatePlaylist", {"title": "Tagged Playlist"})["data"]["id"]
        pcm_1 = self.valid_pcm_hash("pcm-tag-ent-1")
        pcm_2 = self.valid_pcm_hash("pcm-tag-ent-2")
        self.ensure_audio(pcm_1)
        self.ensure_audio(pcm_2)
        track_id_1 = self.dispatch("CreateTrack", {"pcm_hash": pcm_1, "title": "Tagged Track 1"})["data"]["id"]
        track_id_2 = self.dispatch("CreateTrack", {"pcm_hash": pcm_2, "title": "Tagged Track 2"})["data"]["id"]
        work_id = self.dispatch("CreateWork", {"title": "Tagged Work"})["data"]["id"]

        for eid, etype in (
            (work_id, "work"),
            (track_id_2, "track"),
            (playlist_id, "playlist"),
            (artist_id, "artist"),
            (album_id, "album"),
            (track_id_1, "track"),
        ):
            self.assertResponseCode(
                self.dispatch("tag.assign", {"entity_id": eid, "tag_id": tag_id, "entity_type": etype}),
                201,
            )

        # Unfiltered -> ordered by entity_type ASC, entity_id ASC
        res_all = self.dispatch("tag.get_entities", {"tag_id": tag_id})
        self.assertResponseCode(res_all, 200)
        expected_all = sorted(
            [
                {"entity_id": album_id, "entity_type": "album"},
                {"entity_id": artist_id, "entity_type": "artist"},
                {"entity_id": playlist_id, "entity_type": "playlist"},
                {"entity_id": track_id_1, "entity_type": "track"},
                {"entity_id": track_id_2, "entity_type": "track"},
                {"entity_id": work_id, "entity_type": "work"},
            ],
            key=lambda x: (x["entity_type"], x["entity_id"]),
        )
        self.assertEqual(res_all["data"], expected_all)

        # Filtered by entity_type
        res_tracks = self.dispatch("tag.get_entities", {"tag_id": tag_id, "entity_type": "track"})
        self.assertResponseCode(res_tracks, 200)
        self.assertEqual(
            res_tracks["data"],
            [{"entity_id": tid, "entity_type": "track"} for tid in sorted([track_id_1, track_id_2])],
        )

        res_albums = self.dispatch("tag.get_entities", {"tag_id": tag_id, "entity_type": "album"})
        self.assertResponseCode(res_albums, 200)
        self.assertEqual(res_albums["data"], [{"entity_id": album_id, "entity_type": "album"}])

        # 404 TagNotFound for missing UUID and non-tag entity UUID
        for bad_tag_id in (str(uuid.uuid4()), artist_id):
            res_404 = self.dispatch("tag.get_entities", {"tag_id": bad_tag_id})
            self.assertResponseCode(res_404, 404)
            self.assertEqual(res_404["error"]["type"], "TagNotFound")

        # Validation errors
        self.assertValidationError(self.dispatch("tag.get_entities", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("tag.get_entities", {"tag_id": None}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("tag.get_entities", {"tag_id": "bad-uuid"}), expected_type="InvalidValue")
        self.assertValidationError(
            self.dispatch("tag.get_entities", {"tag_id": tag_id, "entity_type": "invalid"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("tag.get_entities", {"tag_id": tag_id, "entity_type": "tag"}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(
            self.dispatch("tag.get_entities", {"tag_id": tag_id, "entity_type": ""}),
            expected_type="InvalidValue",
        )
