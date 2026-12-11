// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "database_context.h"
#include <sqlite3.h>
#include <unordered_map>

namespace lyra {

namespace {
thread_local std::unordered_map<std::string, std::unique_ptr<SQLite::Database>> tl_conns;
thread_local std::unordered_map<std::string, int> tl_depths;
} // namespace

SqliteDatabaseContext::SqliteDatabaseContext(const std::string &db_path)
    : m_db_path(db_path) {
    init_schema();
}

SQLite::Database &SqliteDatabaseContext::get_db() {
    auto &db_ptr = tl_conns[m_db_path];

    if (!db_ptr) {
        db_ptr = std::make_unique<SQLite::Database>(m_db_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
        db_ptr->exec("PRAGMA journal_mode=WAL;");
        db_ptr->exec("PRAGMA wal_autocheckpoint=1;");
        db_ptr->exec("PRAGMA synchronous=NORMAL;");
        db_ptr->exec("PRAGMA foreign_keys=ON;");
        db_ptr->setBusyTimeout(30000);
    }
    return *db_ptr;
}

void SqliteDatabaseContext::init_schema() {
    auto &m_db = get_db();

    m_db.exec(R"(
        CREATE TABLE IF NOT EXISTS System_Config (
          key TEXT NOT NULL,
          value TEXT NOT NULL,
          updated_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (key)
        );
    )");

    m_db.exec(R"(
        CREATE TABLE IF NOT EXISTS Asset (
          file_hash TEXT NOT NULL,
          mime_type TEXT NULL DEFAULT NULL,
          asset_type TEXT NULL DEFAULT NULL,
          file_size INTEGER NULL DEFAULT NULL,
          created_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (file_hash)
        );
    )");

    m_db.exec(R"(
        CREATE TABLE IF NOT EXISTS Audio (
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
            FOREIGN KEY (parent_hash)
            REFERENCES Audio (pcm_hash)
            ON DELETE SET NULL
            ON UPDATE CASCADE
        );
    )");

    m_db.exec(R"(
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

    m_db.exec(R"(
        CREATE TABLE IF NOT EXISTS Entity (
          id TEXT NOT NULL,
          entity_type TEXT NULL CHECK( entity_type IN ('track', 'album', 'artist', 'work', 'playlist', 'tag') ),
          created_at TEXT DEFAULT (datetime('now')),
          updated_at TEXT DEFAULT (datetime('now')),
          PRIMARY KEY (id)
        );
    )");

    m_db.exec(R"(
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

    m_db.exec(R"(
        CREATE TABLE IF NOT EXISTS Track (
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
            FOREIGN KEY (id)
            REFERENCES Entity (id)
            ON DELETE CASCADE
            ON UPDATE CASCADE,
          CONSTRAINT fk_Track_Work
            FOREIGN KEY (work_id)
            REFERENCES Work (id)
            ON DELETE SET NULL
            ON UPDATE CASCADE
        );
    )");

    m_db.exec(R"(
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

    m_db.exec(R"(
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

    m_db.exec(R"(
        CREATE TABLE IF NOT EXISTS Track_Album (
          track_id TEXT NOT NULL,
          album_id TEXT NOT NULL,
          position INTEGER NULL DEFAULT NULL,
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


    m_db.exec(R"(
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

    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Work_iswc ON Work (iswc);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Work_musicbrainz_id ON Work (musicbrainz_id);");

    m_db.exec(R"(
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

    m_db.exec(R"(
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

    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Artist_name ON Artist (name);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Album_title ON Album (title);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Playlist_title ON Playlist (title);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Track_title ON Track (title);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Track_pcm_hash ON Track (pcm_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Track_work_id ON Track (work_id);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Work_title ON Work (title);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Audio_parent_hash ON Audio (parent_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Asset_asset_type ON Asset (asset_type);");
    m_db.exec("DROP INDEX IF EXISTS idx_TrackAlbum_Album;");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_TrackAlbum_album_position ON Track_Album (album_id, position, track_id);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_TrackArtist_artist_id ON Track_Artist (artist_id);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_AudioAsset_file_hash ON Audio_Asset (file_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_PlaylistTrack_playlist_position ON Playlist_Track (playlist_id, position, track_id);");

    m_db.exec(R"(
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

    m_db.exec(R"(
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

    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Image_file_hash ON Image (file_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_EntityImages_image_hash ON Entity_Images (image_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_EntityImages_entity_role ON Entity_Images (entity_id, role, image_hash);");

    m_db.exec(R"(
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

    m_db.exec(R"(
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

    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Tag_name ON Tag (name);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Entity_Tag_tag_id ON Entity_Tag (tag_id);");

    m_db.exec(R"(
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

    m_db.exec("CREATE INDEX IF NOT EXISTS idx_SourceData_file_hash ON Source_Data (file_hash);");

    m_db.exec(R"(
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

    m_db.exec(R"(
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

    m_db.exec("CREATE INDEX IF NOT EXISTS idx_Text_file_hash ON Text (file_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_EntityText_text_hash ON Entity_Text (text_hash);");
    m_db.exec("CREATE INDEX IF NOT EXISTS idx_EntityText_entity_role ON Entity_Text (entity_id, role, text_hash);");

    m_db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Album_updated_at
        AFTER UPDATE ON Album
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    m_db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Artist_updated_at
        AFTER UPDATE ON Artist
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    m_db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Track_updated_at
        AFTER UPDATE ON Track
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    m_db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Work_updated_at
        AFTER UPDATE ON Work
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    m_db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Playlist_updated_at
        AFTER UPDATE ON Playlist
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");

    m_db.exec(R"(
        CREATE TRIGGER IF NOT EXISTS trg_Tag_updated_at
        AFTER UPDATE ON Tag
        BEGIN
          UPDATE Entity SET updated_at = datetime('now') WHERE id = NEW.id;
        END;
    )");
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
        conn_it != tl_conns.end() && conn_it->second != nullptr) {
        return sqlite3_get_autocommit(conn_it->second->getHandle()) == 0;
    }
    return false;
}

} // namespace lyra
