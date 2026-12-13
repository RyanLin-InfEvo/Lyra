# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import unittest
import uuid

from base_test_case import BaseLyraTestCase


class TestLibraryQueryTracks(BaseLyraTestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls._seed_catalog()

    @classmethod
    def _dispatch_cls(cls, command, params):
        import ctypes
        import json

        req_str = json.dumps({"command": command, "params": params}).encode("utf-8")
        res_ptr = cls.lib.lyra_dispatch(req_str)
        if not res_ptr:
            raise RuntimeError("C++ returned null pointer")
        try:
            res_str = ctypes.cast(res_ptr, ctypes.c_char_p).value.decode("utf-8")
            return json.loads(res_str)
        finally:
            cls.lib.lyra_free_string(res_ptr)

    @classmethod
    def _seed_catalog(cls):
        # Audio star family 1: 3 versions (root + 2 derived)
        pcm_beeth_root = cls.valid_pcm_hash("q-pcm-beeth-root")
        pcm_beeth_v2 = cls.valid_pcm_hash("q-pcm-beeth-v2")
        pcm_beeth_v3 = cls.valid_pcm_hash("q-pcm-beeth-v3")
        pcm_chopin = cls.valid_pcm_hash("q-pcm-chopin")
        pcm_cjk = cls.valid_pcm_hash("q-pcm-cjk")
        pcm_minimal = cls.valid_pcm_hash("q-pcm-minimal")

        assert cls._dispatch_cls(
            "CreateAudio",
            {"pcm_hash": pcm_beeth_root, "sample_rate": 96000, "bit_depth": 24, "channels": 2},
        )["code"] == 201
        assert cls._dispatch_cls(
            "CreateAudio",
            {"pcm_hash": pcm_beeth_v2, "parent_hash": pcm_beeth_root, "sample_rate": 48000, "bit_depth": 16},
        )["code"] == 201
        assert cls._dispatch_cls(
            "CreateAudio",
            {"pcm_hash": pcm_beeth_v3, "parent_hash": pcm_beeth_root, "sample_rate": 44100, "bit_depth": 16},
        )["code"] == 201
        assert cls._dispatch_cls(
            "CreateAsset",
            {
                "file_hash": "q-file-beeth-flac",
                "pcm_hash": pcm_beeth_root,
                "mime_type": "audio/flac",
                "asset_type": "audio",
                "file_size": 25000000,
            },
        )["code"] == 201

        # Audio standalone 2
        assert cls._dispatch_cls(
            "CreateAudio",
            {"pcm_hash": pcm_chopin, "sample_rate": 44100, "bit_depth": 16, "channels": 2},
        )["code"] == 201
        assert cls._dispatch_cls(
            "CreateAsset",
            {
                "file_hash": "q-file-chopin-mp3",
                "pcm_hash": pcm_chopin,
                "mime_type": "audio/mpeg",
                "asset_type": "audio",
                "file_size": 8000000,
            },
        )["code"] == 201

        # Audio standalone 3 (CJK + punctuation track)
        assert cls._dispatch_cls(
            "CreateAudio",
            {"pcm_hash": pcm_cjk, "sample_rate": 192000, "bit_depth": 24, "channels": 2},
        )["code"] == 201

        # Audio standalone 4 (minimal / NULL metadata track for NULLS LAST sorting tests)
        assert cls._dispatch_cls("CreateAudio", {"pcm_hash": pcm_minimal})["code"] == 201

        # Artists
        cls.artist_beeth = cls._dispatch_cls("CreateArtist", {"name": "Ludwig van Beethoven"})["data"]["id"]
        cls.artist_pollini = cls._dispatch_cls("CreateArtist", {"name": "Maurizio Pollini"})["data"]["id"]
        cls.artist_chopin = cls._dispatch_cls("CreateArtist", {"name": "Frédéric Chopin"})["data"]["id"]
        cls.artist_cjk = cls._dispatch_cls("CreateArtist", {"name": "久石譲"})["data"]["id"]

        # Works
        cls.work_moonlight = cls._dispatch_cls("CreateWork", {"title": "Piano Sonata No. 14 Moonlight"})["data"]["id"]
        cls.work_nocturne = cls._dispatch_cls("CreateWork", {"title": "Nocturne in E-flat Major"})["data"]["id"]

        # Albums
        cls.album_sonatas = cls._dispatch_cls("CreateAlbum", {"title": "Late Piano Sonatas"})["data"]["id"]
        cls.album_nocturnes = cls._dispatch_cls("CreateAlbum", {"title": "Complete Nocturnes"})["data"]["id"]
        cls.album_ghibli = cls._dispatch_cls("CreateAlbum", {"title": "Studio Classics 100%"})["data"]["id"]

        # Tags
        cls.tag_classical = cls._dispatch_cls("tag.create", {"name": "Classical", "category": "genre"})["data"]["id"]
        cls.tag_piano = cls._dispatch_cls("tag.create", {"name": "Piano", "category": "instrument"})["data"]["id"]
        cls.tag_soundtrack = cls._dispatch_cls("tag.create", {"name": "Soundtrack", "category": "genre"})["data"]["id"]

        # Tracks
        cls.track_beeth = cls._dispatch_cls(
            "CreateTrack",
            {
                "pcm_hash": pcm_beeth_root,
                "work_id": cls.work_moonlight,
                "title": "Adagio Sostenuto",
                "recording_year": 1991,
                "duration": 360000,
            },
        )["data"]["id"]
        cls.track_chopin = cls._dispatch_cls(
            "CreateTrack",
            {
                "pcm_hash": pcm_chopin,
                "work_id": cls.work_nocturne,
                "title": "Café Nocturne Op. 9 No. 2",
                "recording_year": 1974,
                "duration": 270000,
            },
        )["data"]["id"]
        cls.track_cjk = cls._dispatch_cls(
            "CreateTrack",
            {
                "pcm_hash": pcm_cjk,
                "title": "月光の旋律 100%",
                "recording_year": 2001,
                "duration": 210000,
            },
        )["data"]["id"]
        cls.track_minimal = cls._dispatch_cls(
            "CreateTrack",
            {
                "pcm_hash": pcm_minimal,
            },
        )["data"]["id"]

        # Track-Artist links (verify main artist sorted ahead of featured/performer)
        assert cls._dispatch_cls(
            "AddTrackArtist",
            {"track_id": cls.track_beeth, "artist_id": cls.artist_pollini, "role": "performer", "position": 1},
        )["code"] == 201
        assert cls._dispatch_cls(
            "AddTrackArtist",
            {"track_id": cls.track_beeth, "artist_id": cls.artist_beeth, "role": "main", "position": 2},
        )["code"] == 201
        assert cls._dispatch_cls(
            "AddTrackArtist",
            {"track_id": cls.track_chopin, "artist_id": cls.artist_chopin, "role": "main", "position": 1},
        )["code"] == 201
        assert cls._dispatch_cls(
            "AddTrackArtist",
            {"track_id": cls.track_cjk, "artist_id": cls.artist_cjk, "role": "main", "position": 1},
        )["code"] == 201

        # Track-Album links
        assert cls._dispatch_cls(
            "AddTrackAlbum",
            {"track_id": cls.track_beeth, "album_id": cls.album_sonatas, "position": 3},
        )["code"] == 201
        assert cls._dispatch_cls(
            "AddTrackAlbum",
            {"track_id": cls.track_chopin, "album_id": cls.album_nocturnes, "position": 2},
        )["code"] == 201
        assert cls._dispatch_cls(
            "AddTrackAlbum",
            {"track_id": cls.track_cjk, "album_id": cls.album_ghibli, "position": 1},
        )["code"] == 201

        # Entity-Tag links
        assert cls._dispatch_cls(
            "tag.assign", {"entity_id": cls.track_beeth, "tag_id": cls.tag_classical}
        )["code"] == 201
        assert cls._dispatch_cls(
            "tag.assign", {"entity_id": cls.track_beeth, "tag_id": cls.tag_piano}
        )["code"] == 201
        assert cls._dispatch_cls(
            "tag.assign", {"entity_id": cls.track_chopin, "tag_id": cls.tag_classical}
        )["code"] == 201
        assert cls._dispatch_cls(
            "tag.assign", {"entity_id": cls.track_cjk, "tag_id": cls.tag_soundtrack}
        )["code"] == 201

        # Playlist
        cls.playlist_id = cls._dispatch_cls("CreatePlaylist", {"title": "Evening Study"})["data"]["id"]
        assert cls._dispatch_cls(
            "AddPlaylistTrack", {"playlist_id": cls.playlist_id, "track_id": cls.track_chopin, "position": 1}
        )["code"] == 201
        assert cls._dispatch_cls(
            "AddPlaylistTrack", {"playlist_id": cls.playlist_id, "track_id": cls.track_beeth, "position": 2}
        )["code"] == 201

    def test_batch_projection_fields_and_defaults(self):
        res = self.dispatch("library.query_tracks", {})
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["total_count"], 4)
        self.assertEqual(data["offset"], 0)
        self.assertEqual(data["limit"], 200)
        self.assertEqual(len(data["items"]), 4)

        by_id = {item["id"]: item for item in data["items"]}

        # Beethoven track: 3 audio versions, 2 ordered artists (main before performer), 2 sorted tag_ids
        beeth = by_id[self.track_beeth]
        self.assertEqual(beeth["title"], "Adagio Sostenuto")
        self.assertEqual(beeth["work_id"], self.work_moonlight)
        self.assertEqual(beeth["work_title"], "Piano Sonata No. 14 Moonlight")
        self.assertEqual(beeth["album_id"], self.album_sonatas)
        self.assertEqual(beeth["album_title"], "Late Piano Sonatas")
        self.assertEqual(beeth["track_number"], 3)
        self.assertEqual(beeth["artist_name"], "Ludwig van Beethoven")
        self.assertEqual(beeth["format"], "FLAC")
        self.assertEqual(beeth["sample_rate"], 96000)
        self.assertEqual(beeth["bit_depth"], 24)
        self.assertEqual(beeth["version_count"], 3)
        self.assertEqual(
            beeth["artists"],
            [
                {
                    "artist_id": self.artist_beeth,
                    "name": "Ludwig van Beethoven",
                    "role": "main",
                    "position": 2,
                },
                {
                    "artist_id": self.artist_pollini,
                    "name": "Maurizio Pollini",
                    "role": "performer",
                    "position": 1,
                },
            ],
        )
        self.assertEqual(beeth["tag_ids"], sorted([self.tag_classical, self.tag_piano]))

        # Minimal track: empty arrays & null derived fields, version_count == 1
        minimal = by_id[self.track_minimal]
        self.assertIsNone(minimal["title"])
        self.assertIsNone(minimal["artist_name"])
        self.assertIsNone(minimal["album_id"])
        self.assertIsNone(minimal["album_title"])
        self.assertEqual(minimal["artists"], [])
        self.assertEqual(minimal["tag_ids"], [])
        self.assertEqual(minimal["version_count"], 1)

    def test_fts5_search_across_track_work_artist_album_and_diacritics(self):
        # Match by Track title prefix
        res = self.dispatch("library.query_tracks", {"search": "Adag"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_beeth])

        # Match by Work title
        res = self.dispatch("library.query_tracks", {"search": "Moonlight"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_beeth])

        # Match by Artist name (non-primary artist Pollini)
        res = self.dispatch("library.query_tracks", {"search": "Pollini"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_beeth])

        # Match by Album title
        res = self.dispatch("library.query_tracks", {"search": "Nocturnes"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_chopin])

        # Cross-entity multi-token search (Artist + Work)
        res = self.dispatch("library.query_tracks", {"search": "Beethoven Moonlight"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_beeth])

        # Diacritics folding: "Frederic" / "Cafe" matches "Frédéric Chopin" / "Café Nocturne"
        res = self.dispatch("library.query_tracks", {"search": "Frederic Cafe"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_chopin])

        # CJK prefix search
        res = self.dispatch("library.query_tracks", {"search": "月光"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_cjk])

        # Pure punctuation fallback (%)
        res = self.dispatch("library.query_tracks", {"search": "%"})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_cjk])

        # FTS5 operator injection safety: must not throw syntax error
        res = self.dispatch("library.query_tracks", {"search": 'OR NOT (AND) "quote" * ^ :'})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["total_count"], 0)
        self.assertEqual(res["data"]["items"], [])

        # Whitespace-only search treated as unfiltered
        res = self.dispatch("library.query_tracks", {"search": "   "})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["total_count"], 4)

    def test_filters_and_combinations(self):
        # artist_id
        res = self.dispatch("library.query_tracks", {"artist_id": self.artist_pollini})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_beeth])

        # album_id
        res = self.dispatch("library.query_tracks", {"album_id": self.album_nocturnes})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_chopin])

        # work_id
        res = self.dispatch("library.query_tracks", {"work_id": self.work_moonlight})
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_beeth])

        # tag_id
        res = self.dispatch("library.query_tracks", {"tag_id": self.tag_classical})
        self.assertResponseCode(res, 200)
        self.assertEqual(set(i["id"] for i in res["data"]["items"]), {self.track_beeth, self.track_chopin})

        # playlist_id + sort_by position
        res = self.dispatch(
            "library.query_tracks",
            {"playlist_id": self.playlist_id, "sort_by": "position", "sort_dir": "asc"},
        )
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_chopin, self.track_beeth])

        # Combined filters (tag_id + search)
        res = self.dispatch(
            "library.query_tracks",
            {"tag_id": self.tag_classical, "search": "Chopin"},
        )
        self.assertResponseCode(res, 200)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_chopin])

        # Non-existent UUID filter returns empty 200
        res = self.dispatch("library.query_tracks", {"artist_id": str(uuid.uuid4())})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["total_count"], 0)
        self.assertEqual(res["data"]["items"], [])

    def test_sorting_and_pagination(self):
        # Duration DESC (NULLs last: minimal track must stay last even on DESC)
        res = self.dispatch("library.query_tracks", {"sort_by": "duration", "sort_dir": "desc"})
        self.assertResponseCode(res, 200)
        self.assertEqual(
            [i["id"] for i in res["data"]["items"]],
            [self.track_beeth, self.track_chopin, self.track_cjk, self.track_minimal],
        )

        # Year ASC (NULLs last)
        res = self.dispatch("library.query_tracks", {"sort_by": "year", "sort_dir": "asc"})
        self.assertResponseCode(res, 200)
        self.assertEqual(
            [i["id"] for i in res["data"]["items"]],
            [self.track_chopin, self.track_beeth, self.track_cjk, self.track_minimal],
        )

        # Sample rate DESC (192k -> 96k -> 44.1k -> NULL)
        res = self.dispatch("library.query_tracks", {"sort_by": "sample_rate", "sort_dir": "desc"})
        self.assertResponseCode(res, 200)
        self.assertEqual(
            [i["id"] for i in res["data"]["items"]],
            [self.track_cjk, self.track_beeth, self.track_chopin, self.track_minimal],
        )

        # Pagination: limit=2, offset=1
        res = self.dispatch(
            "library.query_tracks",
            {"sort_by": "duration", "sort_dir": "desc", "limit": 2, "offset": 1},
        )
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["total_count"], 4)
        self.assertEqual(res["data"]["limit"], 2)
        self.assertEqual(res["data"]["offset"], 1)
        self.assertEqual([i["id"] for i in res["data"]["items"]], [self.track_chopin, self.track_cjk])

        # Past-end offset must STILL return exact total_count == 4
        res_past = self.dispatch("library.query_tracks", {"limit": 2, "offset": 100})
        self.assertResponseCode(res_past, 200)
        self.assertEqual(res_past["data"]["total_count"], 4)
        self.assertEqual(res_past["data"]["items"], [])

    def test_strict_fail_fast_validation(self):
        # Null values rejected on every key
        for key in (
            "search",
            "sort_by",
            "sort_dir",
            "artist_id",
            "album_id",
            "work_id",
            "tag_id",
            "playlist_id",
            "limit",
            "offset",
        ):
            self.assertValidationError(
                self.dispatch("library.query_tracks", {key: None}),
                expected_type="InvalidValue",
            )

        # Unknown key rejected
        self.assertValidationError(
            self.dispatch("library.query_tracks", {"bogus_key": "x"}),
            expected_type="InvalidValue",
        )

        # Wrong types
        self.assertValidationError(self.dispatch("library.query_tracks", {"search": 123}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("library.query_tracks", {"limit": "50"}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("library.query_tracks", {"offset": True}), expected_type="InvalidValue")

        # Invalid enums
        self.assertValidationError(self.dispatch("library.query_tracks", {"sort_by": "invalid"}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("library.query_tracks", {"sort_dir": "up"}), expected_type="InvalidValue")

        # Invalid UUIDs
        for key in ("artist_id", "album_id", "work_id", "tag_id", "playlist_id"):
            self.assertValidationError(
                self.dispatch("library.query_tracks", {key: "not-a-uuid"}),
                expected_type="InvalidValue",
            )

        # Out-of-range limit and offset
        self.assertValidationError(self.dispatch("library.query_tracks", {"limit": 0}), expected_type="OutOfRange")
        self.assertValidationError(self.dispatch("library.query_tracks", {"limit": 2001}), expected_type="OutOfRange")
        self.assertValidationError(self.dispatch("library.query_tracks", {"offset": -1}), expected_type="OutOfRange")

        # Max limit 2000 succeeds
        self.assertResponseCode(self.dispatch("library.query_tracks", {"limit": 2000}), 200)

    def test_fts5_live_sync_on_update_and_delete(self):
        pcm = self.valid_pcm_hash(f"q-pcm-sync-{uuid.uuid4().hex[:8]}")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm}), 201)
        t_id = self.dispatch("CreateTrack", {"pcm_hash": pcm, "title": "Ephemeral Original Title"})["data"]["id"]
        art_id = self.dispatch("CreateArtist", {"name": "Ephemeral Original Artist"})["data"]["id"]
        self.assertResponseCode(
            self.dispatch(
                "AddTrackArtist",
                {"track_id": t_id, "artist_id": art_id, "role": "main", "position": 1},
            ),
            201,
        )

        # Found by original title and artist
        r1 = self.dispatch("library.query_tracks", {"search": "Ephemeral Original"})
        self.assertEqual([i["id"] for i in r1["data"]["items"]], [t_id])

        # Update Track title & Artist name -> old terms disappear, new terms match
        self.assertResponseCode(
            self.dispatch("UpdateTrack", {"id": t_id, "title": "Renamed Resonance Title"}),
            200,
        )
        self.assertResponseCode(
            self.dispatch("UpdateArtist", {"id": art_id, "name": "Renamed Resonance Artist"}),
            200,
        )
        self.assertEqual(
            self.dispatch("library.query_tracks", {"search": "Ephemeral"})["data"]["total_count"],
            0,
        )
        r_new = self.dispatch("library.query_tracks", {"search": "Renamed Resonance"})
        self.assertEqual([i["id"] for i in r_new["data"]["items"]], [t_id])

        # Delete Artist via RPC -> Artist_FTS updated
        self.assertResponseCode(self.dispatch("DeleteArtist", {"id": art_id}), 200)
        self.assertEqual(
            self.dispatch("library.query_tracks", {"search": "Renamed Resonance Artist"})["data"]["total_count"],
            0,
        )

        # Cascade-delete Track via Entity -> Track_FTS updated and integrity_check remains OK
        self.execute_raw_sqls(
            [
                ("PRAGMA foreign_keys = ON;", ()),
                ("DELETE FROM Entity WHERE id = ?;", (t_id,)),
            ]
        )
        r_del = self.dispatch("library.query_tracks", {"search": "Renamed Resonance Title"})
        self.assertEqual(r_del["data"]["total_count"], 0)

        ic = self.dispatch("db.integrity_check", {})
        self.assertResponseCode(ic, 200)
        self.assertTrue(ic["data"]["ok"])


if __name__ == "__main__":
    unittest.main()
