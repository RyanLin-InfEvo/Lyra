// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "database_context.h"
#include "../models/artist_alias.h"
#include "../utils/uuid_generator.h"
#include "configuration_service.h"

#include <atomic>
#include <cstdint>
#include <set>
#include <sqlite3.h>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace lyra {

namespace {

struct ThreadLocalConnEntry {
    std::unique_ptr<SQLite::Database> db;
    uint64_t conn_epoch{0};
    uint64_t settings_gen{0};
    uint64_t owner_id{0};
};

std::atomic<uint64_t> g_connection_epoch{1};
std::atomic<uint64_t> g_next_instance_id{1};

thread_local std::unordered_map<std::string, ThreadLocalConnEntry> tl_conns;
thread_local std::unordered_map<std::string, int> tl_depths;

bool is_connection_in_tx(const std::string &db_path, const ThreadLocalConnEntry &entry) {
    if (const auto depth_it = tl_depths.find(db_path);
        depth_it != tl_depths.end() && depth_it->second > 0) {
        return true;
    }
    return entry.db && sqlite3_get_autocommit(entry.db->getHandle()) == 0;
}

DatabaseRuntimeSettings default_runtime_settings() {
    DatabaseRuntimeSettings s;
    s.cache_size_kb = ConfigurationService::DEFAULT_CACHE_SIZE_KB;
    s.mmap_size_bytes = ConfigurationService::DEFAULT_MMAP_SIZE_BYTES;
    s.busy_timeout_ms = ConfigurationService::DEFAULT_BUSY_TIMEOUT_MS;
    s.wal_autocheckpoint = ConfigurationService::DEFAULT_WAL_AUTOCHECKPOINT;
    return s;
}

void apply_pragmas_to_connection(SQLite::Database &db,
                                 const DatabaseRuntimeSettings &settings) {
    try {
        db.setBusyTimeout(settings.busy_timeout_ms);
    } catch (...) {
    }
    try {
        db.exec("PRAGMA cache_size = -" + std::to_string(settings.cache_size_kb) + ";");
    } catch (...) {
    }
    try {
        db.exec("PRAGMA mmap_size = " + std::to_string(settings.mmap_size_bytes) + ";");
    } catch (...) {
    }
    try {
        db.exec("PRAGMA wal_autocheckpoint = " + std::to_string(settings.wal_autocheckpoint) + ";");
    } catch (...) {
    }
}

int query_user_version(SQLite::Database &db) {
    SQLite::Statement stmt(db, "PRAGMA user_version;");
    int version = 0;
    if (stmt.executeStep()) {
        version = stmt.getColumn(0).getInt();
    }
    stmt.reset();
    return version;
}

bool table_exists(SQLite::Database &db, const char *table_name) {
    SQLite::Statement stmt(
        db, "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;");
    stmt.bind(1, table_name);
    const bool exists = stmt.executeStep();
    stmt.reset();
    return exists;
}

bool column_exists(SQLite::Database &db, const char *table_name, const char *column_name) {
    // table_name is strictly passed from internal schema migration constants.
    SQLite::Statement stmt(db, std::string("PRAGMA table_info(") + table_name + ");");
    bool found = false;
    while (stmt.executeStep()) {
        if (stmt.getColumn(1).getString() == column_name) {
            found = true;
            break;
        }
    }
    stmt.reset();
    return found;
}

struct ForeignKeysOffGuard {
    SQLite::Database &db;
    explicit ForeignKeysOffGuard(SQLite::Database &database) : db(database) {
        db.exec("PRAGMA foreign_keys = OFF;");
    }
    ~ForeignKeysOffGuard() {
        try {
            db.exec("PRAGMA foreign_keys = ON;");
        } catch (...) {
        }
    }
};

struct RawTransactionGuard {
    SQLite::Database &db;
    bool committed{false};
    explicit RawTransactionGuard(SQLite::Database &database) : db(database) {
        db.exec("BEGIN IMMEDIATE;");
    }
    void commit() {
        db.exec("COMMIT;");
        committed = true;
    }
    ~RawTransactionGuard() {
        if (!committed) {
            try {
                db.exec("ROLLBACK;");
            } catch (...) {
            }
        }
    }
};

void create_audio_table(SQLite::Database &db, const std::string &table_name) {
    db.exec(
        "CREATE TABLE IF NOT EXISTS " + table_name + R"( (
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
          CHECK (parent_hash IS NULL OR parent_hash != pcm_hash),
          CONSTRAINT fk_Audio_Parent
            FOREIGN KEY (parent_hash)
            REFERENCES Audio (pcm_hash)
            ON DELETE SET NULL
            ON UPDATE CASCADE
        );)");
}

void create_track_table(SQLite::Database &db, const std::string &table_name) {
    db.exec(
        "CREATE TABLE IF NOT EXISTS " + table_name + R"( (
          id TEXT NOT NULL,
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
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_Track_Work
            FOREIGN KEY (work_id)
            REFERENCES Work (id)
            ON DELETE SET NULL
            ON UPDATE CASCADE,
          CONSTRAINT fk_Track_Audio
            FOREIGN KEY (pcm_hash)
            REFERENCES Audio (pcm_hash)
            ON DELETE RESTRICT
            ON UPDATE CASCADE
        );)");
}

void create_artist_alias_table(SQLite::Database &db) {
    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Artist_Alias (
          id TEXT NOT NULL PRIMARY KEY,
          artist_id TEXT NOT NULL,
          alias_name TEXT NOT NULL CHECK( length(trim(alias_name, char(9, 10, 11, 12, 13, 32))) > 0 ),
          alias_normalized TEXT NOT NULL CHECK( length(trim(alias_normalized, char(9, 10, 11, 12, 13, 32))) > 0 ),
          source TEXT NOT NULL DEFAULT 'manual' CHECK( source IN ('manual', 'merge', 'llm_confirmed', 'import') ),
          created_at TEXT DEFAULT (datetime('now')),
          UNIQUE (artist_id, alias_normalized),
          CONSTRAINT fk_ArtistAlias_Artist
            FOREIGN KEY (artist_id)
            REFERENCES Artist (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");
}

void create_non_rebuilt_tables(SQLite::Database &db) {
    db.exec(R"(
        CREATE TABLE IF NOT EXISTS System_Config (
          key TEXT NOT NULL,
          value TEXT NOT NULL,
          updated_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (key)
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Asset (
          file_hash TEXT NOT NULL,
          mime_type TEXT NULL DEFAULT NULL,
          asset_type TEXT NULL DEFAULT NULL,
          file_size INTEGER NULL DEFAULT NULL,
          created_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (file_hash)
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Audio_Asset (
          pcm_hash TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          PRIMARY KEY (pcm_hash, file_hash),
          CONSTRAINT fk_AudioAsset_Audio
            FOREIGN KEY (pcm_hash)
            REFERENCES Audio (pcm_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_AudioAsset_Asset
            FOREIGN KEY (file_hash)
            REFERENCES Asset (file_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Entity (
          id TEXT NOT NULL,
          entity_type TEXT NULL CHECK( entity_type IN ('track', 'album', 'artist', 'work', 'playlist', 'tag') ),
          created_at TEXT DEFAULT (datetime('now')),
          updated_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (id)
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Artist (
          id TEXT NOT NULL,
          name TEXT NOT NULL,
          musicbrainz_id TEXT NULL DEFAULT NULL,
          spotify_id TEXT NULL DEFAULT NULL,
          ytm_id TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Artist_Entity
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    create_artist_alias_table(db);

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Work (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          composition_start_year INTEGER NULL DEFAULT NULL,
          composition_end_year INTEGER NULL DEFAULT NULL,
          composition_date_text TEXT NULL DEFAULT NULL,
          iswc TEXT NULL DEFAULT NULL UNIQUE,
          musicbrainz_id TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Work_Entity
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CHECK (composition_start_year <= composition_end_year)
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Track_Artist (
          track_id TEXT NOT NULL,
          artist_id TEXT NOT NULL,
          role TEXT NULL DEFAULT NULL CHECK( role IN ('main', 'featured', 'remixer', 'producer', 'conductor', 'performer', 'engineer') ),
          position INTEGER NULL DEFAULT NULL,
          PRIMARY KEY (track_id, artist_id),
          CONSTRAINT fk_TrackArtist_Track
            FOREIGN KEY (track_id)
            REFERENCES Track (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_TrackArtist_Artist
            FOREIGN KEY (artist_id)
            REFERENCES Artist (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Album (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          release_year INTEGER NULL DEFAULT NULL,
          release_month INTEGER NULL DEFAULT NULL,
          release_day INTEGER NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Album_Entity
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Track_Album (
          track_id TEXT NOT NULL,
          album_id TEXT NOT NULL,
          position INTEGER NULL DEFAULT NULL,
          disc_number INTEGER NULL DEFAULT NULL CHECK (disc_number IS NULL OR disc_number >= 1),
          PRIMARY KEY (track_id, album_id),
          CONSTRAINT fk_TrackAlbum_Track
            FOREIGN KEY (track_id)
            REFERENCES Track (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_TrackAlbum_Album
            FOREIGN KEY (album_id)
            REFERENCES Album (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Playlist (
          id TEXT NOT NULL,
          title TEXT NOT NULL,
          description TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_Playlist_Entity
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Playlist_Track (
          playlist_id TEXT NOT NULL,
          track_id TEXT NOT NULL,
          position INTEGER NULL DEFAULT NULL,
          PRIMARY KEY (playlist_id, track_id),
          CONSTRAINT fk_PlaylistTrack_Playlist
            FOREIGN KEY (playlist_id)
            REFERENCES Playlist (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_PlaylistTrack_Track
            FOREIGN KEY (track_id)
            REFERENCES Track (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Image (
          image_hash TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          width INTEGER NULL DEFAULT NULL,
          height INTEGER NULL DEFAULT NULL,
          dominant_color TEXT NULL DEFAULT NULL,
          PRIMARY KEY (image_hash),
          CONSTRAINT fk_Image_Asset
            FOREIGN KEY (file_hash)
            REFERENCES Asset (file_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Entity_Images (
          entity_id TEXT NOT NULL,
          image_hash TEXT NOT NULL,
          role TEXT NULL DEFAULT NULL CHECK( role IN ('front', 'back', 'leaflet', 'medium', 'matrix', 'spine', 'tray', 'sleeve', 'artist_avatar', 'artist_banner', 'artist_logo', 'live', 'studio', 'series_logo', 'thumbnail', 'other') ),
          PRIMARY KEY (entity_id, image_hash),
          CONSTRAINT fk_EntityImages_Image
            FOREIGN KEY (image_hash)
            REFERENCES Image (image_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_EntityImages_Entity
            FOREIGN KEY (entity_id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Tag (
          id TEXT NOT NULL,
          name TEXT NOT NULL,
          category TEXT NOT NULL DEFAULT 'general',
          created_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (id),
          CONSTRAINT fk_Tag_Entity
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Entity_Tag (
          entity_id TEXT NOT NULL,
          tag_id TEXT NOT NULL,
          PRIMARY KEY (entity_id, tag_id),
          CONSTRAINT fk_EntityTag_Entity
            FOREIGN KEY (entity_id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_EntityTag_Tag
            FOREIGN KEY (tag_id)
            REFERENCES Tag (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Source_Data (
          id TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          source_type TEXT NULL DEFAULT NULL,
          original_path TEXT NULL DEFAULT NULL,
          created_at TEXT DEFAULT (datetime('now')),
          note TEXT NULL DEFAULT NULL,
          PRIMARY KEY (id),
          CONSTRAINT fk_SourceData_Asset
            FOREIGN KEY (file_hash)
            REFERENCES Asset (file_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Text (
          text_hash TEXT NOT NULL,
          file_hash TEXT NOT NULL,
          language TEXT NULL DEFAULT NULL,
          encoding TEXT NULL DEFAULT 'utf-8',
          format TEXT NOT NULL CHECK( format IN ('lrc', 'txt', 'srt', 'ttml') ),
          PRIMARY KEY (text_hash),
          CONSTRAINT fk_Text_Asset
            FOREIGN KEY (file_hash)
            REFERENCES Asset (file_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");

    db.exec(R"(
        CREATE TABLE IF NOT EXISTS Entity_Text (
          entity_id TEXT NOT NULL,
          text_hash TEXT NOT NULL,
          role TEXT NOT NULL CHECK( role IN ('lyrics', 'lyrics_translation', 'lyrics_transliteration', 'description', 'biography', 'liner_notes', 'credits', 'review', 'trivia', 'other') ),
          PRIMARY KEY (entity_id, text_hash),
          CONSTRAINT fk_EntityText_Text
            FOREIGN KEY (text_hash)
            REFERENCES Text (text_hash)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_EntityText_Entity
            FOREIGN KEY (entity_id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE
        );
    )");
}

void create_all_indexes(SQLite::Database &db) {
    // Drop legacy/duplicate indexes
    db.exec("DROP INDEX IF EXISTS idx_Work_iswc;");
    db.exec("DROP INDEX IF EXISTS idx_TrackAlbum_Album;");
    db.exec("DROP INDEX IF EXISTS idx_ArtistAlias_artist_id;");

    db.exec("CREATE INDEX IF NOT EXISTS idx_Work_musicbrainz_id ON Work (musicbrainz_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Artist_name ON Artist (name);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_ArtistAlias_normalized ON Artist_Alias (alias_normalized);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Album_title ON Album (title);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Playlist_title ON Playlist (title);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Track_title ON Track (title);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Track_pcm_hash ON Track (pcm_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Track_work_id ON Track (work_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Work_title ON Work (title);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Audio_parent_hash ON Audio (parent_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Asset_asset_type ON Asset (asset_type);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_TrackAlbum_album_position ON Track_Album (album_id, position, track_id);");
    if (column_exists(db, "Track_Album", "disc_number")) {
        db.exec("CREATE INDEX IF NOT EXISTS idx_TrackAlbum_album_disc_pos ON Track_Album (album_id, disc_number, position, track_id);");
    }
    db.exec("CREATE INDEX IF NOT EXISTS idx_TrackAlbum_track_pos ON Track_Album (track_id, position, album_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_TrackArtist_artist_id ON Track_Artist (artist_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_TrackArtist_track_role_pos ON Track_Artist (track_id, role, position, artist_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_AudioAsset_file_hash ON Audio_Asset (file_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_PlaylistTrack_playlist_position ON Playlist_Track (playlist_id, position, track_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_PlaylistTrack_track_id ON Playlist_Track (track_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Image_file_hash ON Image (file_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_EntityImages_image_hash ON Entity_Images (image_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_EntityImages_entity_role ON Entity_Images (entity_id, role, image_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Tag_name ON Tag (name);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Entity_Tag_tag_id ON Entity_Tag (tag_id);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_SourceData_file_hash ON Source_Data (file_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_Text_file_hash ON Text (file_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_EntityText_text_hash ON Entity_Text (text_hash);");
    db.exec("CREATE INDEX IF NOT EXISTS idx_EntityText_entity_role ON Entity_Text (entity_id, role, text_hash);");
}

void create_all_triggers(SQLite::Database &db) {
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Album_updated_at
        AFTER UPDATE ON Album
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Artist_updated_at
        AFTER UPDATE ON Artist
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Track_updated_at
        AFTER UPDATE ON Track
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Work_updated_at
        AFTER UPDATE ON Work
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Playlist_updated_at
        AFTER UPDATE ON Playlist
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Tag_updated_at
        AFTER UPDATE ON Tag
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    // [M7] Enforce Single-Level Star Topology for Audio.parent_hash
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Audio_star_insert
        BEFORE INSERT ON Audio
        WHEN NEW.parent_hash IS NOT NULL
        BEGIN
          SELECT CASE
            WHEN NEW.parent_hash = NEW.pcm_hash THEN
              RAISE(ABORT, 'Star topology violation: Audio cannot be its own parent.')
            WHEN EXISTS (
              SELECT 1 FROM Audio WHERE pcm_hash = NEW.parent_hash AND parent_hash IS NOT NULL
            ) THEN
              RAISE(ABORT, 'Star topology violation: parent Audio is already a derived version.')
            WHEN EXISTS (
              SELECT 1 FROM Audio WHERE parent_hash = NEW.pcm_hash
            ) THEN
              RAISE(ABORT, 'Star topology violation: Audio with existing children cannot become a child.')
          END;
        END;
    )");

    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Audio_star_update
        BEFORE UPDATE OF parent_hash, pcm_hash ON Audio
        WHEN NEW.parent_hash IS NOT NULL
        BEGIN
          SELECT CASE
            WHEN NEW.parent_hash = NEW.pcm_hash THEN
              RAISE(ABORT, 'Star topology violation: Audio cannot be its own parent.')
            WHEN EXISTS (
              SELECT 1 FROM Audio WHERE pcm_hash = NEW.parent_hash AND parent_hash IS NOT NULL
            ) THEN
              RAISE(ABORT, 'Star topology violation: parent Audio is already a derived version.')
            WHEN EXISTS (
              SELECT 1 FROM Audio WHERE parent_hash = OLD.pcm_hash
            ) THEN
              RAISE(ABORT, 'Star topology violation: Audio with existing children cannot become a child.')
          END;
        END;
    )");
}

void create_fts5_tables_and_triggers(SQLite::Database &db, bool rebuild_existing) {
    db.exec(R"(
        CREATE VIRTUAL TABLE IF NOT EXISTS Track_FTS USING fts5(
          title,
          content='Track',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        );
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Track_fts_ai
        AFTER INSERT ON Track
        BEGIN
          INSERT INTO Track_FTS(rowid, title) VALUES (new.rowid, new.title);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Track_fts_ad
        AFTER DELETE ON Track
        BEGIN
          INSERT INTO Track_FTS(Track_FTS, rowid, title) VALUES ('delete', old.rowid, old.title);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Track_fts_au
        AFTER UPDATE OF title ON Track
        BEGIN
          INSERT INTO Track_FTS(Track_FTS, rowid, title) VALUES ('delete', old.rowid, old.title);
          INSERT INTO Track_FTS(rowid, title) VALUES (new.rowid, new.title);
        END;
    )");

    db.exec(R"(
        CREATE VIRTUAL TABLE IF NOT EXISTS Work_FTS USING fts5(
          title,
          content='Work',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        );
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Work_fts_ai
        AFTER INSERT ON Work
        BEGIN
          INSERT INTO Work_FTS(rowid, title) VALUES (new.rowid, new.title);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Work_fts_ad
        AFTER DELETE ON Work
        BEGIN
          INSERT INTO Work_FTS(Work_FTS, rowid, title) VALUES ('delete', old.rowid, old.title);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Work_fts_au
        AFTER UPDATE OF title ON Work
        BEGIN
          INSERT INTO Work_FTS(Work_FTS, rowid, title) VALUES ('delete', old.rowid, old.title);
          INSERT INTO Work_FTS(rowid, title) VALUES (new.rowid, new.title);
        END;
    )");

    db.exec(R"(
        CREATE VIRTUAL TABLE IF NOT EXISTS Artist_FTS USING fts5(
          name,
          content='Artist',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        );
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Artist_fts_ai
        AFTER INSERT ON Artist
        BEGIN
          INSERT INTO Artist_FTS(rowid, name) VALUES (new.rowid, new.name);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Artist_fts_ad
        AFTER DELETE ON Artist
        BEGIN
          INSERT INTO Artist_FTS(Artist_FTS, rowid, name) VALUES ('delete', old.rowid, old.name);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Artist_fts_au
        AFTER UPDATE OF name ON Artist
        BEGIN
          INSERT INTO Artist_FTS(Artist_FTS, rowid, name) VALUES ('delete', old.rowid, old.name);
          INSERT INTO Artist_FTS(rowid, name) VALUES (new.rowid, new.name);
        END;
    )");

    db.exec(R"(
        CREATE VIRTUAL TABLE IF NOT EXISTS Album_FTS USING fts5(
          title,
          content='Album',
          content_rowid='rowid',
          tokenize='unicode61 remove_diacritics 2'
        );
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Album_fts_ai
        AFTER INSERT ON Album
        BEGIN
          INSERT INTO Album_FTS(rowid, title) VALUES (new.rowid, new.title);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Album_fts_ad
        AFTER DELETE ON Album
        BEGIN
          INSERT INTO Album_FTS(Album_FTS, rowid, title) VALUES ('delete', old.rowid, old.title);
        END;
    )");
    db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Album_fts_au
        AFTER UPDATE OF title ON Album
        BEGIN
          INSERT INTO Album_FTS(Album_FTS, rowid, title) VALUES ('delete', old.rowid, old.title);
          INSERT INTO Album_FTS(rowid, title) VALUES (new.rowid, new.title);
        END;
    )");

    if (rebuild_existing) {
        db.exec("INSERT INTO Track_FTS(Track_FTS) VALUES('rebuild');");
        db.exec("INSERT INTO Work_FTS(Work_FTS) VALUES('rebuild');");
        db.exec("INSERT INTO Artist_FTS(Artist_FTS) VALUES('rebuild');");
        db.exec("INSERT INTO Album_FTS(Album_FTS) VALUES('rebuild');");
    }
}

void verify_foreign_key_check(SQLite::Database &db) {
    SQLite::Statement fk_stmt(db, "PRAGMA foreign_key_check;");
    if (fk_stmt.executeStep()) {
        std::string table = fk_stmt.getColumn(0).isNull() ? "" : fk_stmt.getColumn(0).getString();
        std::string parent = fk_stmt.getColumn(2).isNull() ? "" : fk_stmt.getColumn(2).getString();
        fk_stmt.reset();
        throw std::runtime_error(
            "Schema migration foreign_key_check failed on table '" + table +
            "' referencing '" + parent + "'.");
    }
    fk_stmt.reset();
}

void migrate_v0_to_v1(SQLite::Database &db) {
    // PRAGMA foreign_keys = OFF must be executed outside any transaction.
    ForeignKeysOffGuard fk_guard(db);
    RawTransactionGuard tx(db);

    if (query_user_version(db) >= 1) {
        tx.commit();
        return;
    }

    // Ensure all other v1 tables exist before rebuilding Audio and Track.
    create_non_rebuilt_tables(db);
    const bool had_audio = table_exists(db, "Audio");
    const bool had_track = table_exists(db, "Track");
    if (!had_audio) {
        create_audio_table(db, "Audio");
    }

    if (had_track) {
        // 1. Safely heal orphaned Track.pcm_hash references so existing Track rows are preserved.
        db.exec(R"(
            INSERT OR IGNORE INTO Audio (pcm_hash)
            SELECT DISTINCT t.pcm_hash
            FROM Track t
            WHERE t.pcm_hash IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM Audio a WHERE a.pcm_hash = t.pcm_hash);
        )");
    }

    // 2. Safely heal legacy Audio.parent_hash rows to satisfy single-level star topology.
    db.exec("UPDATE Audio SET parent_hash = NULL WHERE parent_hash = pcm_hash;");
    db.exec(R"(
        UPDATE Audio
        SET parent_hash = NULL
        WHERE parent_hash IS NOT NULL
          AND parent_hash NOT IN (SELECT pcm_hash FROM Audio);
    )");
    for (int iter = 0; iter < 8; ++iter) {
        const int changed = db.exec(R"(
            UPDATE Audio
            SET parent_hash = (SELECT p.parent_hash FROM Audio p WHERE p.pcm_hash = Audio.parent_hash)
            WHERE parent_hash IS NOT NULL
              AND EXISTS (SELECT 1 FROM Audio p WHERE p.pcm_hash = Audio.parent_hash AND p.parent_hash IS NOT NULL);
        )");
        if (changed == 0) {
            break;
        }
    }
    db.exec("UPDATE Audio SET parent_hash = NULL WHERE parent_hash = pcm_hash;");
    db.exec(R"(
        UPDATE Audio
        SET parent_hash = NULL
        WHERE parent_hash IS NOT NULL
          AND EXISTS (SELECT 1 FROM Audio p WHERE p.pcm_hash = Audio.parent_hash AND p.parent_hash IS NOT NULL);
    )");

    // 3. Rebuild Audio table with CHECK (parent_hash IS NULL OR parent_hash != pcm_hash).
    if (had_audio) {
        db.exec("DROP TABLE IF EXISTS Audio_v1_migration;");
        create_audio_table(db, "Audio_v1_migration");
        db.exec(R"(
            INSERT INTO Audio_v1_migration (
              pcm_hash, parent_hash, quality_score, bit_depth, sample_rate,
              channels, duration, integrated_loudness, true_peak
            )
            SELECT
              pcm_hash, parent_hash, quality_score, bit_depth, sample_rate,
              channels, duration, integrated_loudness, true_peak
            FROM Audio;
        )");
        db.exec("DROP TABLE Audio;");
        db.exec("ALTER TABLE Audio_v1_migration RENAME TO Audio;");
    }

    // 4. Rebuild Track table: drop duplicate UNIQUE on Track.id, add fk_Track_Audio.
    if (had_track) {
        db.exec("DROP TABLE IF EXISTS Track_v1_migration;");
        create_track_table(db, "Track_v1_migration");
        db.exec(R"(
            INSERT INTO Track_v1_migration (
              id, work_id, pcm_hash, title, recording_year, recording_month,
              recording_day, recording_location, duration, isrc,
              musicbrainz_id, ytm_id, spotify_id
            )
            SELECT
              id, work_id, pcm_hash, title, recording_year, recording_month,
              recording_day, recording_location, duration, isrc,
              musicbrainz_id, ytm_id, spotify_id
            FROM Track;
        )");
        db.exec("DROP TABLE Track;");
        db.exec("ALTER TABLE Track_v1_migration RENAME TO Track;");
    } else {
        create_track_table(db, "Track");
    }

    // 5. Indexes (drops idx_Work_iswc & adds 3 new composite indexes), triggers, and FTS5.
    create_all_indexes(db);
    create_all_triggers(db);
    create_fts5_tables_and_triggers(db, /*rebuild_existing=*/true);

    // 6. Verify referential integrity across all tables before bumping user_version.
    verify_foreign_key_check(db);

    db.exec("PRAGMA user_version = 1;");
    tx.commit();
}

void migrate_v1_to_v2(SQLite::Database &db) {
    RawTransactionGuard tx(db);
    if (query_user_version(db) >= 2) {
        tx.commit();
        return;
    }
    if (!column_exists(db, "Track_Album", "disc_number")) {
        db.exec("ALTER TABLE Track_Album ADD COLUMN disc_number INTEGER NULL DEFAULT NULL "
                "CHECK (disc_number IS NULL OR disc_number >= 1);");
    } else {
        SQLite::Statement check_stmt(
            db,
            "SELECT 1 FROM Track_Album WHERE disc_number IS NOT NULL "
            "AND (typeof(disc_number) != 'integer' OR disc_number < 1) LIMIT 1;");
        const bool has_invalid_disc = check_stmt.executeStep();
        check_stmt.reset();
        if (has_invalid_disc) {
            throw std::runtime_error(
                "Migration v1->v2 failed: Track_Album contains invalid disc_number (must be integer >= 1).");
        }
    }
    db.exec("CREATE INDEX IF NOT EXISTS idx_TrackAlbum_album_disc_pos "
            "ON Track_Album (album_id, disc_number, position, track_id);");
    verify_foreign_key_check(db);
    db.exec("PRAGMA user_version = 2;");
    tx.commit();
}

void migrate_v2_to_v3(SQLite::Database &db) {
    RawTransactionGuard tx(db);
    if (query_user_version(db) >= 3) {
        tx.commit();
        return;
    }
    create_artist_alias_table(db);
    db.exec("DROP INDEX IF EXISTS idx_ArtistAlias_artist_id;");
    db.exec("CREATE INDEX IF NOT EXISTS idx_ArtistAlias_normalized ON Artist_Alias (alias_normalized);");
    verify_foreign_key_check(db);
    db.exec("PRAGMA user_version = 3;");
    tx.commit();
}

void backfill_artist_alias_normalized(SQLite::Database &db) {
    if (!table_exists(db, "Artist_Alias") || !table_exists(db, "Artist")) {
        return;
    }

    // Fast read-only probe first so clean databases never acquire a BEGIN IMMEDIATE write lock on startup.
    bool needs_backfill = false;
    {
        std::unordered_map<std::string, std::string> artist_norm_cache;
        SQLite::Statement sel(
            db,
            "SELECT aa.artist_id, aa.alias_name, aa.alias_normalized, a.name "
            "FROM Artist_Alias aa "
            "LEFT JOIN Artist a ON a.id = aa.artist_id");
        while (sel.executeStep()) {
            if (sel.getColumn(3).isNull()) {
                needs_backfill = true;
                break;
            }
            const std::string artist_id = sel.getColumn(0).getString();
            const std::string alias_name = sel.getColumn(1).getString();
            const std::string current_norm = sel.getColumn(2).getString();
            const std::string expected_norm = normalize_artist_name(alias_name);
            auto [it, inserted] = artist_norm_cache.try_emplace(artist_id);
            if (inserted) {
                it->second = normalize_artist_name(sel.getColumn(3).getString());
            }
            if (expected_norm != current_norm || expected_norm.empty() || expected_norm == it->second) {
                needs_backfill = true;
                break;
            }
        }
        sel.reset();
    }
    if (!needs_backfill) {
        return;
    }

    // Re-scan and apply updates atomically inside BEGIN IMMEDIATE to prevent read-then-write TOCTOU races.
    // Two-phase backfill eliminates order dependency where a valid lower-id row could falsely collide
    // with a higher-id invalid/self-alias row pending deletion.
    struct AliasBackfillRow {
        std::string id;
        std::string artist_id;
        std::string current_norm;
        std::string expected_norm;
        bool is_invalid = false;
    };
    RawTransactionGuard tx(db);
    std::vector<AliasBackfillRow> all_rows;
    {
        std::unordered_map<std::string, std::string> artist_norm_cache;
        SQLite::Statement sel(
            db,
            "SELECT aa.id, aa.artist_id, aa.alias_name, aa.alias_normalized, a.name "
            "FROM Artist_Alias aa "
            "LEFT JOIN Artist a ON a.id = aa.artist_id "
            "ORDER BY aa.id ASC");
        while (sel.executeStep()) {
            const std::string id = sel.getColumn(0).getString();
            const std::string artist_id = sel.getColumn(1).getString();
            const std::string alias_name = sel.getColumn(2).getString();
            const std::string current_norm = sel.getColumn(3).getString();
            if (sel.getColumn(4).isNull()) {
                all_rows.push_back(AliasBackfillRow{id, artist_id, current_norm, {}, true});
                continue;
            }
            const std::string expected_norm = normalize_artist_name(alias_name);
            auto [it, inserted] = artist_norm_cache.try_emplace(artist_id);
            if (inserted) {
                it->second = normalize_artist_name(sel.getColumn(4).getString());
            }
            const bool is_invalid = expected_norm.empty() || (expected_norm == it->second);
            all_rows.push_back(AliasBackfillRow{id, artist_id, current_norm, expected_norm, is_invalid});
        }
        sel.reset();
    }

    // Reuse prepared statements across Phase 1/2 deletes and stale updates.
    SQLite::Statement del(db, "DELETE FROM Artist_Alias WHERE id = ?");

    // Phase 1: Delete all invalid (orphan, empty normalized, or self-alias) rows first.
    for (const auto &row : all_rows) {
        if (row.is_invalid) {
            del.clearBindings();
            del.bind(1, row.id);
            del.exec();
            del.reset();
        }
    }

    // Phase 2: Deduplicate surviving rows by (artist_id, expected_norm) in id ASC order,
    // then update stale alias_normalized values without transient UNIQUE collisions.
    std::set<std::pair<std::string, std::string>> seen_keys;
    std::vector<AliasBackfillRow> stale_updates;
    for (const auto &row : all_rows) {
        if (row.is_invalid) {
            continue;
        }
        if (!seen_keys.emplace(row.artist_id, row.expected_norm).second) {
            del.clearBindings();
            del.bind(1, row.id);
            del.exec();
            del.reset();
            continue;
        }
        if (row.expected_norm != row.current_norm) {
            stale_updates.push_back(row);
        }
    }

    // Move stale rows through a unique per-row UUID temporary value before writing final expected_norm
    // so swapped or chained re-normalizations cannot trigger intermediate UNIQUE violations or collide
    // with an unchanged alias literally named "__lyra_backfill_tmp__" + row.id.
    if (!stale_updates.empty()) {
        SQLite::Statement upd(db, "UPDATE Artist_Alias SET alias_normalized = ? WHERE id = ?");
        if (stale_updates.size() > 1) {
            for (const auto &row : stale_updates) {
                upd.clearBindings();
                upd.bind(1, "__lyra_backfill_tmp__" + UuidGenerator::generate_v4());
                upd.bind(2, row.id);
                upd.exec();
                upd.reset();
            }
        }
        for (const auto &row : stale_updates) {
            upd.clearBindings();
            upd.bind(1, row.expected_norm);
            upd.bind(2, row.id);
            upd.exec();
            upd.reset();
        }
    }
    tx.commit();
}

} // namespace

SqliteDatabaseContext::SqliteDatabaseContext(const std::string &db_path)
    : m_db_path(db_path),
      m_instance_id(g_next_instance_id.fetch_add(1, std::memory_order_relaxed)),
      m_runtime_settings(default_runtime_settings()) {
    init_schema();
}

SQLite::Database &SqliteDatabaseContext::get_db() {
    const uint64_t global_epoch = g_connection_epoch.load(std::memory_order_acquire);
    auto &entry = tl_conns[m_db_path];

    if (entry.db && entry.conn_epoch != global_epoch &&
        !is_connection_in_tx(m_db_path, entry)) {
        entry.db.reset();
        entry.settings_gen = 0;
        entry.owner_id = 0;
        tl_depths[m_db_path] = 0;
    }

    if (!entry.db) {
        auto db = std::make_unique<SQLite::Database>(
            m_db_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);

        DatabaseRuntimeSettings snap;
        uint64_t gen = 0;
        {
            std::lock_guard<std::mutex> lock(m_settings_mutex);
            snap = m_runtime_settings;
            gen = m_settings_generation.load(std::memory_order_acquire);
        }

        // [M5] Configure busy timeout BEFORE startup PRAGMAs so journal_mode=WAL
        // never fails immediately with SQLITE_BUSY under contention.
        db->setBusyTimeout(snap.busy_timeout_ms);
        db->exec("PRAGMA journal_mode=WAL;");
        db->exec("PRAGMA synchronous=NORMAL;");
        db->exec("PRAGMA foreign_keys=ON;");
        apply_pragmas_to_connection(*db, snap);

        entry.db = std::move(db);
        entry.conn_epoch = global_epoch;
        entry.settings_gen = gen;
        entry.owner_id = m_instance_id;
    } else {
        const uint64_t cur_gen = m_settings_generation.load(std::memory_order_acquire);
        if (entry.owner_id != m_instance_id || entry.settings_gen != cur_gen) {
            if (!is_connection_in_tx(m_db_path, entry)) {
                DatabaseRuntimeSettings snap;
                uint64_t snap_gen = 0;
                {
                    std::lock_guard<std::mutex> lock(m_settings_mutex);
                    snap = m_runtime_settings;
                    snap_gen = m_settings_generation.load(std::memory_order_acquire);
                }
                apply_pragmas_to_connection(*entry.db, snap);
                entry.settings_gen = snap_gen;
                entry.owner_id = m_instance_id;
            }
        }
    }

    return *entry.db;
}

bool SqliteDatabaseContext::set_runtime_settings(const DatabaseRuntimeSettings &settings) {
    {
        std::lock_guard<std::mutex> lock(m_settings_mutex);
        m_runtime_settings = settings;
        m_settings_generation.fetch_add(1, std::memory_order_release);
    }
    try {
        (void)get_db();
    } catch (...) {
    }
    return true;
}

void SqliteDatabaseContext::invalidate_all_connections() noexcept {
    g_connection_epoch.fetch_add(1, std::memory_order_acq_rel);
    try {
        for (auto it = tl_conns.begin(); it != tl_conns.end();) {
            if (is_connection_in_tx(it->first, it->second)) {
                ++it;
            } else {
                tl_depths.erase(it->first);
                it = tl_conns.erase(it);
            }
        }
    } catch (...) {
    }
}

void SqliteDatabaseContext::init_schema() {
    auto &m_db = get_db();

    const int current_version = query_user_version(m_db);
    if (current_version > kCurrentSchemaVersion) {
        throw std::runtime_error(
            "Unsupported database schema version " + std::to_string(current_version) +
            " (maximum supported version is " + std::to_string(kCurrentSchemaVersion) + ").");
    }
    if (current_version == kCurrentSchemaVersion) {
        backfill_artist_alias_normalized(m_db);
        return;
    }

    if (current_version > 0 || table_exists(m_db, "Track") || table_exists(m_db, "Audio") || table_exists(m_db, "Track_Album")) {
        if (current_version < 1) {
            migrate_v0_to_v1(m_db);
        }
        if (query_user_version(m_db) < 2) {
            migrate_v1_to_v2(m_db);
        }
        if (query_user_version(m_db) < 3) {
            migrate_v2_to_v3(m_db);
        }
        backfill_artist_alias_normalized(m_db);
        return;
    }

    // Fresh database -> initialize directly to current schema (v3) atomically.
    RawTransactionGuard tx(m_db);
    if (query_user_version(m_db) >= kCurrentSchemaVersion) {
        tx.commit();
        return;
    }

    create_audio_table(m_db, "Audio");
    create_non_rebuilt_tables(m_db);
    create_track_table(m_db, "Track");
    create_all_indexes(m_db);
    create_all_triggers(m_db);
    create_fts5_tables_and_triggers(m_db, /*rebuild_existing=*/false);

    m_db.exec("PRAGMA user_version = " + std::to_string(kCurrentSchemaVersion) + ";");
    tx.commit();
}

SqliteDatabaseContext::SqliteTransaction::SqliteTransaction(SQLite::Database &db, int &depth)
    : m_db(db),
      m_depth(depth),
      m_owns_outer_tx(depth == 0 && sqlite3_get_autocommit(db.getHandle()) != 0) {
    if (m_owns_outer_tx) {
        m_db.exec("BEGIN IMMEDIATE;");
    } else {
        m_savepoint_name = "sp_" + std::to_string(m_depth);
        m_db.exec("SAVEPOINT " + m_savepoint_name + ";");
    }
    m_depth++;
}

SqliteDatabaseContext::SqliteTransaction::~SqliteTransaction() {
    if (!m_active) return;
    if (!m_committed) {
        try {
            if (m_owns_outer_tx) {
                m_db.exec("ROLLBACK;");
            } else {
                m_db.exec("ROLLBACK TO SAVEPOINT " + m_savepoint_name + ";");
                m_db.exec("RELEASE SAVEPOINT " + m_savepoint_name + ";");
            }
        } catch (...) {
            // Critical: Destructors must not throw.
        }
    }
    m_active = false;
    m_depth--;
}

void SqliteDatabaseContext::SqliteTransaction::commit() {
    if (!m_active || m_committed) return;
    if (m_owns_outer_tx) {
        m_db.exec("COMMIT;");
    } else {
        m_db.exec("RELEASE SAVEPOINT " + m_savepoint_name + ";");
    }
    m_committed = true;
    m_active = false;
    m_depth--;
}

std::unique_ptr<ITransaction> SqliteDatabaseContext::begin_transaction() {
    int &depth = tl_depths[m_db_path];
    return std::make_unique<SqliteTransaction>(get_db(), depth);
}

bool SqliteDatabaseContext::is_in_transaction() const {
    if (auto depth_it = tl_depths.find(m_db_path);
        depth_it != tl_depths.end() && depth_it->second > 0) {
        return true;
    }
    if (auto conn_it = tl_conns.find(m_db_path);
        conn_it != tl_conns.end() && conn_it->second.db != nullptr) {
        return sqlite3_get_autocommit(conn_it->second.db->getHandle()) == 0;
    }
    return false;
}

} // namespace lyra
