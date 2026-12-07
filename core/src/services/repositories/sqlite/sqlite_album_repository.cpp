// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "sqlite_album_repository.h"

namespace lyra {

SqliteAlbumRepository::SqliteAlbumRepository(IDatabaseContext &context)
    : SqliteEntityRepository(context, "Album", "album", "title") {}

tl::expected<void, std::string> SqliteAlbumRepository::insert(const Album &album) {
    return SqliteEntityRepository::insert(album);
}

tl::expected<void, std::string> SqliteAlbumRepository::update(const AlbumUpdate &update_data) {
    return SqliteEntityRepository::update(update_data);
}

tl::expected<Album, std::string> SqliteAlbumRepository::get(const std::string &album_id) {
    return SqliteEntityRepository::get(album_id);
}

tl::expected<PaginatedResult<Album>, std::string> SqliteAlbumRepository::list(
    int offset, int limit, const std::optional<std::string> &search) {
    return SqliteEntityRepository::list(offset, limit, search);
}

tl::expected<std::vector<Album>, std::string> SqliteAlbumRepository::get_by_title(const std::string &title) {
    return get_by_field("title", title);
}

tl::expected<std::vector<Album>, std::string> SqliteAlbumRepository::get_by_artist(const std::string &artist_id) {
    try {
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

        SQLite::Statement query(
            db,
            "SELECT DISTINCT al.* "
            "FROM Album al "
            "INNER JOIN Track_Album tal ON tal.album_id = al.id "
            "INNER JOIN Track_Artist ta ON ta.track_id = tal.track_id "
            "WHERE ta.artist_id = ? "
            "ORDER BY (al.release_year IS NULL) ASC, al.release_year DESC, al.title ASC, al.id ASC");
        query.bind(1, artist_id);
        return SqliteHelper::fetch_all<Album>(query);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteAlbumRepository::do_insert(SQLite::Database &db, const Album &album) {
    SQLite::Statement query(db,
                            "INSERT INTO Album (id, title, release_year, release_month, release_day) "
                            "VALUES (?, ?, ?, ?, ?)");
    query.bind(1, album.id);
    query.bind(2, album.title);
    bind_optional(query, 3, album.release_year);
    bind_optional(query, 4, album.release_month);
    bind_optional(query, 5, album.release_day);
    query.exec();
    return {};
}

void SqliteAlbumRepository::build_update(SqliteUpdateBuilder &builder, const AlbumUpdate &data) const {
    builder.set("title", data.title)
        .set("release_year", data.release_year)
        .set("release_month", data.release_month)
        .set("release_day", data.release_day);
}

tl::expected<void, std::string> SqliteAlbumRepository::delete_album(const std::string &album_id) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement check_album(db, "SELECT 1 FROM Album WHERE id = ?");
                check_album.bind(1, album_id);
                const bool exists = check_album.executeStep();
                check_album.reset();
                if (!exists) {
                    return tl::unexpected("Album not found.");
                }
            }

            {
                SQLite::Statement del_tracks(db, "DELETE FROM Track_Album WHERE album_id = ?");
                del_tracks.bind(1, album_id);
                del_tracks.exec();
                del_tracks.reset();
            }

            {
                SQLite::Statement del_album(db, "DELETE FROM Album WHERE id = ?");
                del_album.bind(1, album_id);
                const int affected = del_album.exec();
                del_album.reset();
                if (affected == 0) {
                    return tl::unexpected("Album not found.");
                }
            }

            {
                SQLite::Statement del_entity(
                    db, "DELETE FROM Entity WHERE id = ? AND entity_type = 'album'");
                del_entity.bind(1, album_id);
                const int affected = del_entity.exec();
                del_entity.reset();
                if (affected == 0) {
                    return tl::unexpected("Album not found.");
                }
            }

            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
