# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import ctypes
import json
import os
import shutil
import sqlite3
import unittest
import uuid


class TestSchemaMigrationV0ToV1(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        so_file_path = "./core/build/liblyra_core.so"
        if not os.path.exists(so_file_path):
            raise FileNotFoundError(
                f"Shared library not found at {so_file_path}. Please build the project first."
            )
        cls.lib = ctypes.CDLL(so_file_path)
        cls.lib.lyra_init.argtypes = [ctypes.c_char_p]
        cls.lib.lyra_init.restype = ctypes.c_int
        cls.lib.lyra_deinit.argtypes = []
        cls.lib.lyra_deinit.restype = ctypes.c_int
        cls.lib.lyra_dispatch.argtypes = [ctypes.c_char_p]
        cls.lib.lyra_dispatch.restype = ctypes.c_void_p
        cls.lib.lyra_free_string.argtypes = [ctypes.c_void_p]
        cls.lib.lyra_free_string.restype = None

    def setUp(self):
        self.test_dir = f"./test_run_SchemaMigration_{uuid.uuid4().hex[:8]}"
        if os.path.exists(self.test_dir):
            shutil.rmtree(self.test_dir)
        os.makedirs(self.test_dir)
        self.db_path = os.path.join(self.test_dir, "lyra.db")

    def tearDown(self):
        self.lib.lyra_deinit()
        if os.path.exists(self.test_dir):
            shutil.rmtree(self.test_dir)

    def dispatch(self, command, params):
        req_str = json.dumps({"command": command, "params": params}).encode("utf-8")
        res_ptr = self.lib.lyra_dispatch(req_str)
        if not res_ptr:
            raise RuntimeError("C++ returned null pointer")
        try:
            res_str = ctypes.cast(res_ptr, ctypes.c_char_p).value.decode("utf-8")
            return json.loads(res_str)
        finally:
            self.lib.lyra_free_string(res_ptr)

    def _seed_v0_database(self):
        """Create a genuine pre-v1 (user_version=0) schema with legacy quirks and rows."""
        conn = sqlite3.connect(self.db_path)
        conn.execute("PRAGMA user_version = 0;")
        conn.executescript(
            """
            CREATE TABLE Entity (
              id TEXT NOT NULL,
              entity_type TEXT NULL CHECK( entity_type IN ('track', 'album', 'artist', 'work', 'playlist', 'tag') ),
              created_at TEXT DEFAULT (datetime('now')),
              updated_at TEXT DEFAULT (datetime('now')),
              PRIMARY KEY (id)
            );
            CREATE TABLE Audio (
              pcm_hash TEXT NOT NULL,
              parent_hash TEXT NULL DEFAULT NULL,
              quality_score INTEGER NULL DEFAULT NULL,
              bit_depth INTEGER NULL DEFAULT NULL,
              sample_rate INTEGER NULL DEFAULT NULL,
              channels INTEGER NULL DEFAULT NULL,
              duration REAL NULL DEFAULT NULL,
              integrated_loudness REAL NULL DEFAULT NULL,
              true_peak REAL NULL DEFAULT NULL,
              PRIMARY KEY (pcm_hash),
              CONSTRAINT fk_Audio_Parent
                FOREIGN KEY (parent_hash) REFERENCES Audio (pcm_hash)
                ON DELETE SET NULL ON UPDATE CASCADE
            );
            CREATE TABLE Artist (
              id TEXT NOT NULL,
              name TEXT NOT NULL,
              musicbrainz_id TEXT NULL DEFAULT NULL,
              spotify_id TEXT NULL DEFAULT NULL,
              ytm_id TEXT NULL DEFAULT NULL,
              PRIMARY KEY (id),
              FOREIGN KEY (id) REFERENCES Entity (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            CREATE TABLE Album (
              id TEXT NOT NULL,
              title TEXT NOT NULL,
              release_year INTEGER NULL DEFAULT NULL,
              release_month INTEGER NULL DEFAULT NULL,
              release_day INTEGER NULL DEFAULT NULL,
              PRIMARY KEY (id),
              FOREIGN KEY (id) REFERENCES Entity (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            CREATE TABLE Work (
              id TEXT NOT NULL,
              title TEXT NOT NULL,
              composition_start_year INTEGER NULL DEFAULT NULL,
              composition_end_year INTEGER NULL DEFAULT NULL,
              composition_date_text TEXT NULL DEFAULT NULL,
              iswc TEXT NULL DEFAULT NULL UNIQUE,
              musicbrainz_id TEXT NULL DEFAULT NULL,
              PRIMARY KEY (id),
              FOREIGN KEY (id) REFERENCES Entity (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            CREATE INDEX idx_Work_iswc ON Work (iswc);
            CREATE TABLE Track (
              id TEXT NOT NULL UNIQUE,
              work_id TEXT NULL DEFAULT NULL,
              pcm_hash TEXT NOT NULL,
              title TEXT NULL DEFAULT NULL,
              recording_year INTEGER NULL DEFAULT NULL,
              recording_month INTEGER NULL DEFAULT NULL,
              recording_day INTEGER NULL DEFAULT NULL,
              recording_location TEXT NULL DEFAULT NULL,
              duration INTEGER NULL DEFAULT NULL,
              isrc TEXT NULL DEFAULT NULL,
              musicbrainz_id TEXT NULL DEFAULT NULL,
              ytm_id TEXT NULL DEFAULT NULL,
              spotify_id TEXT NULL DEFAULT NULL,
              PRIMARY KEY (id),
              CONSTRAINT fk_Track_Entity FOREIGN KEY (id) REFERENCES Entity (id) ON DELETE CASCADE ON UPDATE CASCADE,
              CONSTRAINT fk_Track_Work FOREIGN KEY (work_id) REFERENCES Work (id) ON DELETE SET NULL ON UPDATE CASCADE
            );
            CREATE TABLE Track_Artist (
              track_id TEXT NOT NULL,
              artist_id TEXT NOT NULL,
              role TEXT NULL DEFAULT NULL,
              position INTEGER NULL DEFAULT NULL,
              PRIMARY KEY (track_id, artist_id),
              FOREIGN KEY (track_id) REFERENCES Track (id) ON DELETE CASCADE ON UPDATE CASCADE,
              FOREIGN KEY (artist_id) REFERENCES Artist (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            CREATE TABLE Track_Album (
              track_id TEXT NOT NULL,
              album_id TEXT NOT NULL,
              position INTEGER NULL DEFAULT NULL,
              PRIMARY KEY (track_id, album_id),
              FOREIGN KEY (track_id) REFERENCES Track (id) ON DELETE CASCADE ON UPDATE CASCADE,
              FOREIGN KEY (album_id) REFERENCES Album (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            CREATE TABLE Playlist (
              id TEXT NOT NULL,
              title TEXT NOT NULL,
              description TEXT NULL DEFAULT NULL,
              PRIMARY KEY (id),
              FOREIGN KEY (id) REFERENCES Entity (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            CREATE TABLE Playlist_Track (
              playlist_id TEXT NOT NULL,
              track_id TEXT NOT NULL,
              position INTEGER NULL DEFAULT NULL,
              PRIMARY KEY (playlist_id, track_id),
              FOREIGN KEY (playlist_id) REFERENCES Playlist (id) ON DELETE CASCADE ON UPDATE CASCADE,
              FOREIGN KEY (track_id) REFERENCES Track (id) ON DELETE CASCADE ON UPDATE CASCADE
            );
            """
        )

        self.work_id = str(uuid.uuid4())
        self.artist_id = str(uuid.uuid4())
        self.album_id = str(uuid.uuid4())
        self.track_valid_id = str(uuid.uuid4())
        self.track_orphan_id = str(uuid.uuid4())

        conn.executemany(
            "INSERT INTO Entity (id, entity_type) VALUES (?, ?)",
            [
                (self.work_id, "work"),
                (self.artist_id, "artist"),
                (self.album_id, "album"),
                (self.track_valid_id, "track"),
                (self.track_orphan_id, "track"),
            ],
        )
        conn.execute(
            "INSERT INTO Work (id, title, iswc) VALUES (?, ?, ?)",
            (self.work_id, "Moonlight Sonata", "T-000.000.001-0"),
        )
        conn.execute(
            "INSERT INTO Artist (id, name) VALUES (?, ?)",
            (self.artist_id, "Ludwig van Beethoven"),
        )
        conn.execute(
            "INSERT INTO Album (id, title) VALUES (?, ?)",
            (self.album_id, "Complete Piano Sonatas"),
        )
        conn.executemany(
            "INSERT INTO Audio (pcm_hash, parent_hash, sample_rate, bit_depth) VALUES (?, ?, ?, ?)",
            [
                ("pcm-root", None, 96000, 24),
                ("pcm-mid", "pcm-root", 48000, 16),
                ("pcm-leaf", "pcm-mid", 44100, 16),
                ("pcm-self", "pcm-self", 44100, 16),
            ],
        )
        conn.executemany(
            "INSERT INTO Track (id, work_id, pcm_hash, title, duration) VALUES (?, ?, ?, ?, ?)",
            [
                (self.track_valid_id, self.work_id, "pcm-root", "Adagio Sostenuto", 360000),
                (self.track_orphan_id, None, "pcm-missing-in-v0", "Orphan Legacy Recording", 180000),
            ],
        )
        conn.execute(
            "INSERT INTO Track_Artist (track_id, artist_id, role, position) VALUES (?, ?, 'main', 1)",
            (self.track_valid_id, self.artist_id),
        )
        conn.execute(
            "INSERT INTO Track_Album (track_id, album_id, position) VALUES (?, ?, 1)",
            (self.track_valid_id, self.album_id),
        )
        conn.commit()
        conn.close()

    def _seed_v2_database(self):
        """Create a genuine frozen v2 (user_version=2) database directly via SQLite DDL (no v3 bootstrap)."""
        conn = sqlite3.connect(self.db_path)
        conn.executescript("""
        PRAGMA foreign_keys = ON;
        CREATE TABLE System_Config (
          key TEXT NOT NULL,
          value TEXT NOT NULL,
          updated_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (key)
        );
        CREATE TABLE Asset (
          file_hash TEXT NOT NULL,
          file_size INTEGER NOT NULL,
          asset_type TEXT NOT NULL CHECK( asset_type IN ('audio', 'image', 'text', 'document', 'video') ),
          mime_type TEXT NOT NULL,
          reference_count INTEGER NOT NULL DEFAULT 1,
          created_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (file_hash)
        );
        CREATE TABLE Source_Data (
          id TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          source_type TEXT NULL DEFAULT NULL,
          original_path TEXT NULL DEFAULT NULL,
          import_date TEXT DEFAULT (datetime('now')),
          note TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_SourceData_Asset
            FOREIGN KEY (file_hash) REFERENCES Asset (file_hash)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Audio (
          pcm_hash TEXT NOT NULL,
          parent_hash TEXT NULL DEFAULT NULL,
          sample_rate INTEGER NULL DEFAULT NULL,
          bit_depth INTEGER NULL DEFAULT NULL,
          channels INTEGER NULL DEFAULT NULL,
          duration REAL NULL DEFAULT NULL,
          integrated_loudness REAL NULL DEFAULT NULL,
          true_peak REAL NULL DEFAULT NULL,
          PRIMARY KEY (pcm_hash),
          CONSTRAINT fk_Audio_Parent
            FOREIGN KEY (parent_hash) REFERENCES Audio (pcm_hash)
            ON DELETE SET NULL ON UPDATE CASCADE
        );
        CREATE TABLE Audio_Asset (
          pcm_hash TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          PRIMARY KEY (pcm_hash, file_hash),
          CONSTRAINT fk_AudioAsset_Audio
            FOREIGN KEY (pcm_hash) REFERENCES Audio (pcm_hash)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_AudioAsset_Asset
            FOREIGN KEY (file_hash) REFERENCES Asset (file_hash)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Entity (
          id TEXT NOT NULL,
          entity_type TEXT NULL CHECK( entity_type IN ('track', 'album', 'artist', 'work', 'playlist', 'tag') ),
          created_at TEXT DEFAULT (datetime('now')),
          updated_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (id)
        );
        CREATE TABLE Artist (
          id TEXT NOT NULL,
          name TEXT NOT NULL,
          musicbrainz_id TEXT NULL DEFAULT NULL,
          spotify_id TEXT NULL DEFAULT NULL,
          ytm_id TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Artist_Entity
            FOREIGN KEY (id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Work (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          composition_start_year INTEGER NULL DEFAULT NULL,
          composition_end_year INTEGER NULL DEFAULT NULL,
          composition_date_text TEXT NULL DEFAULT NULL,
          iswc TEXT NULL DEFAULT NULL UNIQUE,
          musicbrainz_id TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Work_Entity
            FOREIGN KEY (id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Album (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          release_year INTEGER NULL DEFAULT NULL,
          release_month INTEGER NULL DEFAULT NULL,
          release_day INTEGER NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Album_Entity
            FOREIGN KEY (id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Track (
          id TEXT NOT NULL UNIQUE,
          work_id TEXT NULL DEFAULT NULL,
          pcm_hash TEXT NOT NULL,
          title TEXT NULL DEFAULT NULL,
          recording_year INTEGER NULL DEFAULT NULL,
          recording_month INTEGER NULL DEFAULT NULL,
          recording_day INTEGER NULL DEFAULT NULL,
          recording_location TEXT NULL DEFAULT NULL,
          duration INTEGER NULL DEFAULT NULL,
          isrc TEXT NULL DEFAULT NULL,
          musicbrainz_id TEXT NULL DEFAULT NULL,
          ytm_id TEXT NULL DEFAULT NULL,
          spotify_id TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Track_Entity
            FOREIGN KEY (id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_Track_Work
            FOREIGN KEY (work_id) REFERENCES Work (id)
            ON DELETE SET NULL ON UPDATE CASCADE,
          CONSTRAINT fk_Track_Audio
            FOREIGN KEY (pcm_hash) REFERENCES Audio (pcm_hash)
            ON DELETE RESTRICT ON UPDATE CASCADE
        );
        CREATE TABLE Track_Artist (
          track_id TEXT NOT NULL,
          artist_id TEXT NOT NULL,
          role TEXT NULL DEFAULT NULL CHECK( role IN ('main', 'featured', 'remixer', 'producer', 'conductor', 'performer', 'engineer') ),
          position INTEGER NULL DEFAULT NULL,
          PRIMARY KEY (track_id, artist_id),
          CONSTRAINT fk_TrackArtist_Track
            FOREIGN KEY (track_id) REFERENCES Track (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_TrackArtist_Artist
            FOREIGN KEY (artist_id) REFERENCES Artist (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Track_Album (
          track_id TEXT NOT NULL,
          album_id TEXT NOT NULL,
          position INTEGER NULL DEFAULT NULL,
          disc_number INTEGER NULL DEFAULT NULL CHECK (disc_number IS NULL OR disc_number >= 1),
          PRIMARY KEY (track_id, album_id),
          CONSTRAINT fk_TrackAlbum_Track
            FOREIGN KEY (track_id) REFERENCES Track (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_TrackAlbum_Album
            FOREIGN KEY (album_id) REFERENCES Album (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Playlist (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          description TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Playlist_Entity
            FOREIGN KEY (id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Playlist_Track (
          playlist_id TEXT NOT NULL,
          track_id TEXT NOT NULL,
          position INTEGER NOT NULL,
          added_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (playlist_id, track_id),
          CONSTRAINT fk_PlaylistTrack_Playlist
            FOREIGN KEY (playlist_id) REFERENCES Playlist (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_PlaylistTrack_Track
            FOREIGN KEY (track_id) REFERENCES Track (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Tag (
          id TEXT NOT NULL,
          name TEXT NOT NULL UNIQUE,
          PRIMARY KEY (id),
          CONSTRAINT fk_Tag_Entity
            FOREIGN KEY (id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Entity_Tag (
          entity_id TEXT NOT NULL,
          tag_id TEXT NOT NULL,
          PRIMARY KEY (entity_id, tag_id),
          CONSTRAINT fk_EntityTag_Entity
            FOREIGN KEY (entity_id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_EntityTag_Tag
            FOREIGN KEY (tag_id) REFERENCES Tag (id)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Image (
          image_hash TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          width INTEGER NULL DEFAULT NULL,
          height INTEGER NULL DEFAULT NULL,
          PRIMARY KEY (image_hash),
          CONSTRAINT fk_Image_Asset
            FOREIGN KEY (file_hash) REFERENCES Asset (file_hash)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Entity_Images (
          entity_id TEXT NOT NULL,
          image_hash TEXT NOT NULL,
          role TEXT NOT NULL,
          PRIMARY KEY (entity_id, image_hash, role),
          CONSTRAINT fk_EntityImages_Entity
            FOREIGN KEY (entity_id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_EntityImages_Image
            FOREIGN KEY (image_hash) REFERENCES Image (image_hash)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Text (
          text_hash TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          language TEXT NULL DEFAULT NULL,
          encoding TEXT NOT NULL DEFAULT 'utf-8',
          format TEXT NOT NULL DEFAULT 'txt',
          PRIMARY KEY (text_hash),
          CONSTRAINT fk_Text_Asset
            FOREIGN KEY (file_hash) REFERENCES Asset (file_hash)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        CREATE TABLE Entity_Text (
          entity_id TEXT NOT NULL,
          text_hash TEXT NOT NULL,
          role TEXT NOT NULL,
          PRIMARY KEY (entity_id, text_hash, role),
          CONSTRAINT fk_EntityText_Entity
            FOREIGN KEY (entity_id) REFERENCES Entity (id)
            ON DELETE CASCADE ON UPDATE CASCADE,
          CONSTRAINT fk_EntityText_Text
            FOREIGN KEY (text_hash) REFERENCES Text (text_hash)
            ON DELETE CASCADE ON UPDATE CASCADE
        );
        PRAGMA user_version = 2;
""")

        self.v2_artist_a = str(uuid.uuid4())
        self.v2_artist_b = str(uuid.uuid4())
        self.v2_album_id = str(uuid.uuid4())
        self.v2_track_id = str(uuid.uuid4())
        pcm_hash = "e" * 64

        conn.execute("INSERT INTO Entity (id, entity_type) VALUES (?, 'artist')", (self.v2_artist_a,))
        conn.execute("INSERT INTO Artist (id, name) VALUES (?, 'YOASOBI')", (self.v2_artist_a,))
        conn.execute("INSERT INTO Entity (id, entity_type) VALUES (?, 'artist')", (self.v2_artist_b,))
        conn.execute("INSERT INTO Artist (id, name) VALUES (?, 'Ayase')", (self.v2_artist_b,))
        conn.execute("INSERT INTO Entity (id, entity_type) VALUES (?, 'album')", (self.v2_album_id,))
        conn.execute("INSERT INTO Album (id, title) VALUES (?, 'THE BOOK 3')", (self.v2_album_id,))
        conn.execute(
            "INSERT INTO Audio (pcm_hash, sample_rate, bit_depth) VALUES (?, 44100, 16)",
            (pcm_hash,),
        )
        conn.execute("INSERT INTO Entity (id, entity_type) VALUES (?, 'track')", (self.v2_track_id,))
        conn.execute(
            "INSERT INTO Track (id, pcm_hash, title, duration) VALUES (?, ?, 'Idol', 213000)",
            (self.v2_track_id, pcm_hash),
        )
        conn.execute(
            "INSERT INTO Track_Artist (track_id, artist_id, role, position) VALUES (?, ?, 'main', 1)",
            (self.v2_track_id, self.v2_artist_a),
        )
        conn.execute(
            "INSERT INTO Track_Album (track_id, album_id, position, disc_number) VALUES (?, ?, 1, 2)",
            (self.v2_track_id, self.v2_album_id),
        )
        conn.commit()
        conn.close()

    def test_v0_to_v1_migration_preserves_data_and_enforces_constraints(self):
        self._seed_v0_database()

        rc = self.lib.lyra_init(self.test_dir.encode("utf-8"))
        self.assertEqual(rc, 0, "lyra_init failed to migrate v0 database")

        # 1. Verify schema_version == 3 and integrity_check == OK via RPC
        stats = self.dispatch("db.stats", {})
        self.assertEqual(stats["code"], 200)
        self.assertEqual(stats["data"]["schema_version"], 3)

        ic = self.dispatch("db.integrity_check", {})
        self.assertEqual(ic["code"], 200)
        self.assertTrue(ic["data"]["ok"])

        # 2. Verify migrated rows, orphan Audio healing, and FTS5 search via library.query_tracks
        #    (works across all SQLite versions without aggregate ORDER BY)
        q_beeth = self.dispatch("library.query_tracks", {"search": "Beethoven Adagio"})
        self.assertEqual(q_beeth["code"], 200)
        self.assertEqual(q_beeth["data"]["total_count"], 1)
        item = q_beeth["data"]["items"][0]
        self.assertEqual(item["id"], self.track_valid_id)
        self.assertEqual(item["version_count"], 3)  # pcm-root, pcm-mid, flattened pcm-leaf
        self.assertEqual(item["album_id"], self.album_id)
        self.assertEqual(item["album_title"], "Complete Piano Sonatas")
        self.assertEqual(len(item["artists"]), 1)
        self.assertEqual(item["artists"][0]["name"], "Ludwig van Beethoven")

        q_orphan = self.dispatch("library.query_tracks", {"search": "Orphan Legacy"})
        self.assertEqual(q_orphan["code"], 200)
        self.assertEqual(q_orphan["data"]["total_count"], 1)
        self.assertEqual(q_orphan["data"]["items"][0]["id"], self.track_orphan_id)
        self.assertEqual(q_orphan["data"]["items"][0]["version_count"], 1)

        # 3. Verify sqlite_master schema details directly
        conn = sqlite3.connect(self.db_path)
        conn.execute("PRAGMA foreign_keys = ON;")

        self.assertEqual(conn.execute("PRAGMA user_version;").fetchone()[0], 3)
        ta_cols = {row[1] for row in conn.execute("PRAGMA table_info(Track_Album);").fetchall()}
        self.assertIn("disc_number", ta_cols)
        aa_cols = {row[1] for row in conn.execute("PRAGMA table_info(Artist_Alias);").fetchall()}
        self.assertEqual(
            aa_cols,
            {"id", "artist_id", "alias_name", "alias_normalized", "source", "created_at"},
        )
        self.assertEqual(conn.execute("PRAGMA foreign_key_check;").fetchall(), [])

        # Duplicate / legacy indexes removed
        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='idx_Work_iswc'"
            ).fetchone()[0],
            0,
        )
        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_artist_id'"
            ).fetchone()[0],
            0,
        )

        # Track has no duplicate UNIQUE index on id (only PK autoindex)
        track_auto_indexes = [
            row for row in conn.execute("PRAGMA index_list('Track')").fetchall() if row[3] in ("pk", "u")
        ]
        self.assertEqual(len(track_auto_indexes), 1)

        # New composite & Artist_Alias indexes present
        for idx_name, tbl_name in [
            ("idx_PlaylistTrack_track_id", "Playlist_Track"),
            ("idx_TrackAlbum_track_pos", "Track_Album"),
            ("idx_TrackArtist_track_role_pos", "Track_Artist"),
            ("idx_ArtistAlias_normalized", "Artist_Alias"),
        ]:
            cnt = conn.execute(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name=? AND tbl_name=?",
                (idx_name, tbl_name),
            ).fetchone()[0]
            self.assertEqual(cnt, 1, f"Missing index {idx_name} on {tbl_name}")

        # Audio star topology healed during migration
        self.assertEqual(
            conn.execute("SELECT parent_hash FROM Audio WHERE pcm_hash='pcm-leaf'").fetchone()[0],
            "pcm-root",
        )
        self.assertIsNone(
            conn.execute("SELECT parent_hash FROM Audio WHERE pcm_hash='pcm-self'").fetchone()[0]
        )

        # fk_Track_Audio ON DELETE RESTRICT rejects deleting referenced Audio
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute("DELETE FROM Audio WHERE pcm_hash = 'pcm-root'")

        # fk_Track_Audio ON UPDATE CASCADE propagates pcm_hash rename
        conn.execute("UPDATE Audio SET pcm_hash = 'pcm-missing-renamed' WHERE pcm_hash = 'pcm-missing-in-v0'")
        self.assertEqual(
            conn.execute("SELECT pcm_hash FROM Track WHERE id = ?", (self.track_orphan_id,)).fetchone()[0],
            "pcm-missing-renamed",
        )
        conn.rollback()
        conn.close()

        # 4. CreateTrack with valid-format but nonexistent pcm_hash MUST be rejected with 404 AudioNotFound
        bad_track = self.dispatch(
            "CreateTrack",
            {"pcm_hash": "f" * 64, "title": "Should Fail FK"},
        )
        self.assertEqual(bad_track["code"], 404)
        self.assertEqual(bad_track["error"]["type"], "AudioNotFound")

        # 5. Re-opening already-migrated DB is idempotent
        self.assertEqual(self.lib.lyra_deinit(), 0)
        self.assertEqual(self.lib.lyra_init(self.test_dir.encode("utf-8")), 0)
        stats_reopen = self.dispatch("db.stats", {})
        self.assertEqual(stats_reopen["code"], 200)
        self.assertEqual(stats_reopen["data"]["schema_version"], 3)

    def test_v2_to_v3_migration_preserves_data_and_enforces_artist_alias_constraints(self):
        self._seed_v2_database()

        rc = self.lib.lyra_init(self.test_dir.encode("utf-8"))
        self.assertEqual(rc, 0, "lyra_init failed to migrate v2 database to v3")

        # 1. Verify schema_version == 3 & integrity_check == OK
        stats = self.dispatch("db.stats", {})
        self.assertEqual(stats["code"], 200)
        self.assertEqual(stats["data"]["schema_version"], 3)

        ic = self.dispatch("db.integrity_check", {})
        self.assertEqual(ic["code"], 200)
        self.assertTrue(ic["data"]["ok"])

        # 2. Verify pre-existing v2 rows are retained intact
        a_res = self.dispatch("GetArtist", {"id": self.v2_artist_a})
        self.assertEqual(a_res["code"], 200)
        self.assertEqual(a_res["data"]["name"], "YOASOBI")

        t_res = self.dispatch("GetTrack", {"id": self.v2_track_id})
        self.assertEqual(t_res["code"], 200)
        self.assertEqual(t_res["data"]["title"], "Idol")
        self.assertEqual(t_res["data"]["album_title"], "THE BOOK 3")
        self.assertEqual(t_res["data"]["disc_number"], 2)

        ta_res = self.dispatch("track.get_artists", {"track_id": self.v2_track_id})
        self.assertEqual(ta_res["code"], 200)
        self.assertEqual(len(ta_res["data"]["artists"]), 1)
        self.assertEqual(ta_res["data"]["artists"][0]["artist_id"], self.v2_artist_a)

        # 3. Verify Artist_Alias table, indexes, UNIQUE, CHECK, and ON DELETE CASCADE constraints
        conn = sqlite3.connect(self.db_path)
        conn.execute("PRAGMA foreign_keys = ON;")

        self.assertEqual(conn.execute("PRAGMA user_version;").fetchone()[0], 3)
        self.assertEqual(conn.execute("PRAGMA foreign_key_check;").fetchall(), [])

        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='table' AND name='Artist_Alias'"
            ).fetchone()[0],
            1,
        )
        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_normalized' AND tbl_name='Artist_Alias'"
            ).fetchone()[0],
            1,
            "Missing index idx_ArtistAlias_normalized",
        )
        # Redundant idx_ArtistAlias_artist_id is omitted (covered by UNIQUE(artist_id, alias_normalized) autoindex)
        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_artist_id' AND tbl_name='Artist_Alias'"
            ).fetchone()[0],
            0,
            "Redundant index idx_ArtistAlias_artist_id should not exist",
        )

        # UNIQUE(artist_id, alias_normalized) rejects duplicate on same artist, allows on different artist
        conn.execute(
            "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
            "VALUES (?, ?, 'Yoa JP', 'yoa jp', 'manual')",
            (str(uuid.uuid4()), self.v2_artist_a),
        )
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, 'YOA JP', 'yoa jp', 'import')",
                (str(uuid.uuid4()), self.v2_artist_a),
            )
        conn.execute(
            "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
            "VALUES (?, ?, 'Yoa JP', 'yoa jp', 'llm_confirmed')",
            (str(uuid.uuid4()), self.v2_artist_b),
        )

        # source CHECK constraint rejects invalid values
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, 'Bad Source Alias', 'bad source alias', 'bogus_source')",
                (str(uuid.uuid4()), self.v2_artist_a),
            )

        # alias_name CHECK constraint rejects empty or whitespace-only strings
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, '', 'valid_norm', 'manual')",
                (str(uuid.uuid4()), self.v2_artist_a),
            )
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, '   ', 'valid_norm', 'manual')",
                (str(uuid.uuid4()), self.v2_artist_a),
            )
        # alias_normalized CHECK constraint rejects empty or whitespace-only strings
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, 'Valid Alias', '', 'manual')",
                (str(uuid.uuid4()), self.v2_artist_a),
            )
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, 'Valid Alias', '   ', 'manual')",
                (str(uuid.uuid4()), self.v2_artist_a),
            )
        # Foreign key rejects nonexistent artist_id
        with self.assertRaises(sqlite3.IntegrityError):
            conn.execute(
                "INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) "
                "VALUES (?, ?, 'Orphan Alias', 'orphan alias', 'manual')",
                (str(uuid.uuid4()), str(uuid.uuid4())),
            )

        # ON DELETE CASCADE removes Artist_Alias rows when parent Artist is deleted
        conn.execute("DELETE FROM Artist WHERE id = ?", (self.v2_artist_b,))
        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = ?", (self.v2_artist_b,)
            ).fetchone()[0],
            0,
        )
        self.assertEqual(
            conn.execute(
                "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = ?", (self.v2_artist_a,)
            ).fetchone()[0],
            1,
        )
        conn.rollback()
        conn.close()

        # 4. Verify alias RPCs work on migrated v3 DB & re-open is idempotent
        add_res = self.dispatch("artist.add_alias", {
            "artist_id": self.v2_artist_a,
            "alias_name": "夜遊",
            "source": "manual",
        })
        self.assertEqual(add_res["code"], 201)
        res_name = self.dispatch("artist.resolve_name", {"name": "夜遊"})
        self.assertEqual(res_name["code"], 200)
        self.assertEqual(len(res_name["data"]["matches"]), 1)
        self.assertEqual(res_name["data"]["matches"][0]["artist_id"], self.v2_artist_a)

        self.assertEqual(self.lib.lyra_deinit(), 0)
        self.assertEqual(self.lib.lyra_init(self.test_dir.encode("utf-8")), 0)
        stats_reopen = self.dispatch("db.stats", {})
        self.assertEqual(stats_reopen["code"], 200)
        self.assertEqual(stats_reopen["data"]["schema_version"], 3)

    def test_future_schema_version_is_rejected(self):
        conn = sqlite3.connect(self.db_path)
        conn.execute("PRAGMA user_version = 99;")
        conn.commit()
        conn.close()

        rc = self.lib.lyra_init(self.test_dir.encode("utf-8"))
        self.assertNotEqual(rc, 0, "lyra_init must reject unsupported future schema_version")


if __name__ == "__main__":
    unittest.main()
