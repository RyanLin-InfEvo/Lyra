// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "sqlite_artist_repository.h"

#include "../../../models/artist_alias.h"

namespace lyra {

SqliteArtistRepository::SqliteArtistRepository(IDatabaseContext &context)
    : SqliteEntityRepository(context, "Artist", "artist", "name") {}

tl::expected<void, std::string> SqliteArtistRepository::insert(const Artist &artist) {
    return SqliteEntityRepository::insert(artist);
}

tl::expected<void, std::string> SqliteArtistRepository::update(const ArtistUpdate &update_data) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto res = SqliteEntityRepository::update(update_data);
            if (!res) {
                return res;
            }
            if (update_data.name.has_value()) {
                const std::string normalized_name = normalize_artist_name(*update_data.name);
                if (!normalized_name.empty()) {
                    auto &db = m_context.get_db();
                    SQLite::Statement del_alias(
                        db,
                        "DELETE FROM Artist_Alias WHERE artist_id = ? AND alias_normalized = ?");
                    del_alias.bind(1, update_data.id);
                    del_alias.bind(2, normalized_name);
                    del_alias.exec();
                    del_alias.reset();
                }
            }
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<Artist, std::string> SqliteArtistRepository::get(const std::string &artist_id) {
    return SqliteEntityRepository::get(artist_id);
}

tl::expected<PaginatedResult<Artist>, std::string> SqliteArtistRepository::list(
    int offset, int limit, const std::optional<std::string> &search) {
    return SqliteEntityRepository::list(offset, limit, search);
}

tl::expected<std::vector<Artist>, std::string> SqliteArtistRepository::get_by_name(const std::string &name) {
    return get_by_field("name", name);
}

tl::expected<void, std::string> SqliteArtistRepository::do_insert(SQLite::Database &db, const Artist &artist) {
    SQLite::Statement query(db,
                            "INSERT INTO Artist (id, name, musicbrainz_id, spotify_id, ytm_id) "
                            "VALUES (?, ?, ?, ?, ?)");
    query.bind(1, artist.id);
    query.bind(2, artist.name);
    bind_optional(query, 3, artist.musicbrainz_id);
    bind_optional(query, 4, artist.spotify_id);
    bind_optional(query, 5, artist.ytm_id);
    const int inserted = query.exec();
    query.reset();
    if (inserted == 0) {
        return tl::unexpected("Failed to insert artist.");
    }
    return {};
}

void SqliteArtistRepository::build_update(SqliteUpdateBuilder &builder, const ArtistUpdate &data) const {
    builder.set("name", data.name)
        .set("musicbrainz_id", data.musicbrainz_id)
        .set("ytm_id", data.ytm_id)
        .set("spotify_id", data.spotify_id);
}

tl::expected<void, std::string> SqliteArtistRepository::delete_artist(const std::string &artist_id) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement check_artist(db, "SELECT 1 FROM Artist WHERE id = ?");
                check_artist.bind(1, artist_id);
                const bool exists = check_artist.executeStep();
                check_artist.reset();
                if (!exists) {
                    return tl::unexpected("Artist not found.");
                }
            }

            {
                SQLite::Statement del_tracks(db, "DELETE FROM Track_Artist WHERE artist_id = ?");
                del_tracks.bind(1, artist_id);
                del_tracks.exec();
                del_tracks.reset();
            }

            {
                SQLite::Statement del_artist(db, "DELETE FROM Artist WHERE id = ?");
                del_artist.bind(1, artist_id);
                const int affected = del_artist.exec();
                del_artist.reset();
                if (affected == 0) {
                    return tl::unexpected("Artist not found.");
                }
            }

            {
                SQLite::Statement del_entity(
                    db, "DELETE FROM Entity WHERE id = ? AND entity_type = 'artist'");
                del_entity.bind(1, artist_id);
                const int affected = del_entity.exec();
                del_entity.reset();
                if (affected == 0) {
                    return tl::unexpected("Artist not found.");
                }
            }

            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
