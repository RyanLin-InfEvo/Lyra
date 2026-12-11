// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <unordered_set>
#include <utility>
#include <vector>

#include "../../../utils/sqlite_mappers.h"
#include "sqlite_image_repository.h"

namespace lyra {

namespace {

constexpr const char *kRolePriorityOrderExpr =
    "CASE ei.role "
    "WHEN 'front' THEN 1 "
    "WHEN 'artist_avatar' THEN 2 "
    "WHEN 'thumbnail' THEN 3 "
    "WHEN 'artist_logo' THEN 4 "
    "WHEN 'artist_banner' THEN 5 "
    "WHEN 'back' THEN 6 "
    "ELSE 7 END ASC, i.image_hash ASC";

std::optional<Image> fetch_primary_image_for_entity(SQLite::Database &db, const std::string &entity_id) {
    SQLite::Statement query(
        db,
        std::string(
            "SELECT i.image_hash, i.file_hash, i.width, i.height, i.dominant_color, ei.role "
            "FROM Image i "
            "JOIN Entity_Images ei ON i.image_hash = ei.image_hash "
            "WHERE ei.entity_id = ? "
            "ORDER BY ") +
            kRolePriorityOrderExpr + " LIMIT 1");
    query.bind(1, entity_id);
    return SqliteHelper::fetch_one(query, SqliteMappers::map_image);
}

std::optional<std::string> fetch_first_album_id_for_track(SQLite::Database &db, const std::string &track_id) {
    SQLite::Statement query(
        db,
        "SELECT album_id FROM Track_Album WHERE track_id = ? ORDER BY album_id ASC LIMIT 1");
    query.bind(1, track_id);
    if (query.executeStep()) {
        std::string album_id = query.getColumn(0).getString();
        query.reset();
        return album_id;
    }
    query.reset();
    return std::nullopt;
}

ImageListEntry map_image_list_entry(SQLite::Statement &query) {
    ImageListEntry entry;
    entry.image.image_hash = query.getColumn(0).getString();
    entry.image.file_hash = query.getColumn(1).getString();
    entry.image.width = query.getColumn(2).isNull() ? 0 : query.getColumn(2).getInt();
    entry.image.height = query.getColumn(3).isNull() ? 0 : query.getColumn(3).getInt();
    entry.image.dominant_color = query.getColumn(4).isNull() ? "" : query.getColumn(4).getString();
    entry.mime_type = query.getColumn(5).isNull() ? "" : query.getColumn(5).getString();
    entry.file_size = query.getColumn(6).isNull() ? 0 : static_cast<uintmax_t>(std::max<int64_t>(0, query.getColumn(6).getInt64()));
    entry.reference_count = query.getColumn(7).isNull() ? 0 : query.getColumn(7).getInt();
    entry.source_label = query.getColumn(8).isNull() ? "" : query.getColumn(8).getString();
    return entry;
}

} // namespace

SqliteImageRepository::SqliteImageRepository(IDatabaseContext &context)
    : m_context(context) {}

tl::expected<void, std::string> SqliteImageRepository::insert(const Image &image) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        SQLite::Statement query(db,
                                "INSERT INTO Image (image_hash, file_hash, width, height, dominant_color) "
                                "VALUES (?, ?, ?, ?, ?)");
        query.bind(1, image.image_hash);
        query.bind(2, image.file_hash);
        query.bind(3, image.width);
        query.bind(4, image.height);
        if (!image.dominant_color.empty()) {
            query.bind(5, image.dominant_color);
        } else {
            query.bind(5);
        }

        query.exec();
        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<bool, std::string> SqliteImageRepository::insert_if_absent(const Image &image) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        SQLite::Statement query(db,
                                "INSERT OR IGNORE INTO Image (image_hash, file_hash, width, height, dominant_color) "
                                "VALUES (?, ?, ?, ?, ?)");
        query.bind(1, image.image_hash);
        query.bind(2, image.file_hash);
        query.bind(3, image.width);
        query.bind(4, image.height);
        if (!image.dominant_color.empty()) {
            query.bind(5, image.dominant_color);
        } else {
            query.bind(5);
        }

        int changes = query.exec();
        transaction->commit();
        return changes > 0;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<Image, std::string> SqliteImageRepository::get(const std::string &image_hash) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db,
                                "SELECT image_hash, file_hash, width, height, dominant_color "
                                "FROM Image WHERE image_hash = ?");
        query.bind(1, image_hash);

        if (auto img = SqliteHelper::fetch_one(query, SqliteMappers::map_image);
            img) {
            return *img;
        }
        return tl::unexpected("Image not found.");
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<PaginatedResult<Image>, std::string> SqliteImageRepository::list(
    int offset, int limit, const std::optional<std::string> &search) {
    try {
        auto &db = m_context.get_db();
        std::string count_sql = "SELECT COUNT(*) FROM Image";
        std::string select_sql = "SELECT image_hash, file_hash, width, height, dominant_color FROM Image";

        if (search.has_value() && !search->empty()) {
            count_sql += R"( WHERE image_hash LIKE ? ESCAPE '\' OR file_hash LIKE ? ESCAPE '\' )";
            select_sql += R"( WHERE image_hash LIKE ? ESCAPE '\' OR file_hash LIKE ? ESCAPE '\' )";
        }

        select_sql += " ORDER BY image_hash ASC LIMIT ? OFFSET ?";

        int total = 0;
        {
            SQLite::Statement count_query(db, count_sql);
            if (search.has_value() && !search->empty()) {
                std::string param = "%" + SqliteHelper::escape_like(search.value(), '\\') + "%";
                count_query.bind(1, param);
                count_query.bind(2, param);
            }
            if (!count_query.executeStep()) {
                return tl::unexpected("Failed to get total count.");
            }
            total = count_query.getColumn(0).getInt();
        }

        SQLite::Statement select_query(db, select_sql);
        int bind_idx = 1;
        if (search.has_value() && !search->empty()) {
            std::string param = "%" + SqliteHelper::escape_like(search.value(), '\\') + "%";
            select_query.bind(bind_idx++, param);
            select_query.bind(bind_idx++, param);
        }
        select_query.bind(bind_idx++, limit);
        select_query.bind(bind_idx++, offset);

        std::vector<Image> items = SqliteHelper::fetch_all(select_query, SqliteMappers::map_image, limit);

        return PaginatedResult<Image>{
            .items = std::move(items),
            .total = total,
            .offset = offset,
            .limit = limit,
        };
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<PaginatedResult<ImageListEntry>, std::string> SqliteImageRepository::list_with_stats(
    int offset,
    int limit,
    const std::optional<std::string> &entity_id,
    const std::optional<std::string> &search) {
    try {
        auto &db = m_context.get_db();

        std::vector<std::string> conditions;
        int entity_bind_count = 0;

        if (entity_id.has_value()) {
            auto type_res = get_entity_type(*entity_id);
            if (!type_res) {
                return tl::unexpected(type_res.error());
            }
            if (!type_res->has_value()) {
                return tl::unexpected("Entity not found.");
            }
            const std::string &entity_type = **type_res;

            if (entity_type == "playlist") {
                conditions.push_back(
                    "i.image_hash IN ("
                    "  SELECT DISTINCT ei.image_hash FROM Entity_Images ei "
                    "  WHERE ei.entity_id = ? "
                    "     OR ei.entity_id IN (SELECT track_id FROM Playlist_Track WHERE playlist_id = ?) "
                    "     OR ei.entity_id IN ("
                    "         SELECT ta.album_id FROM Track_Album ta "
                    "         JOIN Playlist_Track pt ON ta.track_id = pt.track_id "
                    "         WHERE pt.playlist_id = ?"
                    "     )"
                    ")");
                entity_bind_count = 3;
            } else if (entity_type == "tag") {
                conditions.push_back(
                    "i.image_hash IN ("
                    "  SELECT DISTINCT ei.image_hash FROM Entity_Images ei "
                    "  WHERE ei.entity_id = ? "
                    "     OR ei.entity_id IN ("
                    "         SELECT et.entity_id FROM Entity_Tag et "
                    "         JOIN Entity e ON et.entity_id = e.id "
                    "         WHERE et.tag_id = ? AND e.entity_type IN ('track', 'album')"
                    "     ) "
                    "     OR ei.entity_id IN ("
                    "         SELECT ta.album_id FROM Track_Album ta "
                    "         JOIN Entity_Tag et ON ta.track_id = et.entity_id "
                    "         WHERE et.tag_id = ?"
                    "     )"
                    ")");
                entity_bind_count = 3;
            } else if (entity_type == "album") {
                conditions.push_back(
                    "i.image_hash IN ("
                    "  SELECT DISTINCT ei.image_hash FROM Entity_Images ei "
                    "  WHERE ei.entity_id = ? "
                    "     OR ei.entity_id IN (SELECT track_id FROM Track_Album WHERE album_id = ?)"
                    ")");
                entity_bind_count = 2;
            } else if (entity_type == "artist") {
                conditions.push_back(
                    "i.image_hash IN ("
                    "  SELECT DISTINCT ei.image_hash FROM Entity_Images ei "
                    "  WHERE ei.entity_id = ? "
                    "     OR ei.entity_id IN (SELECT track_id FROM Track_Artist WHERE artist_id = ?) "
                    "     OR ei.entity_id IN ("
                    "         SELECT ta.album_id FROM Track_Album ta "
                    "         JOIN Track_Artist tar ON ta.track_id = tar.track_id "
                    "         WHERE tar.artist_id = ?"
                    "     )"
                    ")");
                entity_bind_count = 3;
            } else if (entity_type == "track") {
                conditions.push_back(
                    "i.image_hash IN ("
                    "  SELECT DISTINCT ei.image_hash FROM Entity_Images ei "
                    "  WHERE ei.entity_id = ? "
                    "     OR ei.entity_id IN (SELECT album_id FROM Track_Album WHERE track_id = ?)"
                    ")");
                entity_bind_count = 2;
            } else {
                // work or other entity types
                conditions.push_back(
                    "i.image_hash IN ("
                    "  SELECT DISTINCT ei.image_hash FROM Entity_Images ei "
                    "  WHERE ei.entity_id = ? "
                    "     OR ei.entity_id IN (SELECT id FROM Track WHERE work_id = ?) "
                    "     OR ei.entity_id IN ("
                    "         SELECT ta.album_id FROM Track_Album ta "
                    "         JOIN Track t ON ta.track_id = t.id "
                    "         WHERE t.work_id = ?"
                    "     )"
                    ")");
                entity_bind_count = 3;
            }
        }

        const bool has_search = search.has_value() && !search->empty();
        constexpr int kSearchBindCount = 10;
        std::string search_param;
        if (has_search) {
            search_param = "%" + SqliteHelper::escape_like(*search, '\\') + "%";
            conditions.push_back(
                "(i.image_hash LIKE ? ESCAPE '\\' "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Track t ON eis.entity_id = t.id "
                "            WHERE eis.image_hash = i.image_hash AND t.title LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Album al ON eis.entity_id = al.id "
                "            WHERE eis.image_hash = i.image_hash AND al.title LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Track_Album ta ON eis.entity_id = ta.track_id "
                "            JOIN Album al ON ta.album_id = al.id "
                "            WHERE eis.image_hash = i.image_hash AND al.title LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Artist ar ON eis.entity_id = ar.id "
                "            WHERE eis.image_hash = i.image_hash AND ar.name LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Track_Artist tar ON eis.entity_id = tar.track_id "
                "            JOIN Artist ar ON tar.artist_id = ar.id "
                "            WHERE eis.image_hash = i.image_hash AND ar.name LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Track_Album ta ON eis.entity_id = ta.album_id "
                "            JOIN Track_Artist tar ON ta.track_id = tar.track_id "
                "            JOIN Artist ar ON tar.artist_id = ar.id "
                "            WHERE eis.image_hash = i.image_hash AND ar.name LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Playlist p ON eis.entity_id = p.id "
                "            WHERE eis.image_hash = i.image_hash AND p.title LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Tag tg ON eis.entity_id = tg.id "
                "            WHERE eis.image_hash = i.image_hash AND tg.name LIKE ? ESCAPE '\\') "
                " OR EXISTS (SELECT 1 FROM Entity_Images eis JOIN Work w ON eis.entity_id = w.id "
                "            WHERE eis.image_hash = i.image_hash AND w.title LIKE ? ESCAPE '\\'))");
        }

        std::string where_clause;
        if (!conditions.empty()) {
            where_clause = " WHERE " + conditions[0];
            for (size_t idx = 1; idx < conditions.size(); ++idx) {
                where_clause += " AND " + conditions[idx];
            }
        }

        const std::string count_sql =
            "SELECT COUNT(*) FROM Image i JOIN Asset a ON i.file_hash = a.file_hash" + where_clause;

        int total = 0;
        {
            SQLite::Statement count_query(db, count_sql);
            int bind_idx = 1;
            for (int i = 0; i < entity_bind_count; ++i) {
                count_query.bind(bind_idx++, *entity_id);
            }
            if (has_search) {
                for (int i = 0; i < kSearchBindCount; ++i) {
                    count_query.bind(bind_idx++, search_param);
                }
            }
            if (!count_query.executeStep()) {
                return tl::unexpected("Failed to get total image count.");
            }
            total = count_query.getColumn(0).getInt();
            count_query.reset();
        }

        const std::string select_sql =
            "SELECT i.image_hash, i.file_hash, i.width, i.height, i.dominant_color, "
            "a.mime_type, a.file_size, "
            "(SELECT COUNT(*) FROM Entity_Images ei_ref WHERE ei_ref.image_hash = i.image_hash) AS reference_count, "
            "COALESCE("
            "  (SELECT al2.title FROM Entity_Images ei2 JOIN Album al2 ON ei2.entity_id = al2.id "
            "   WHERE ei2.image_hash = i.image_hash ORDER BY al2.title ASC LIMIT 1), "
            "  (SELECT t2.title FROM Entity_Images ei2 JOIN Track t2 ON ei2.entity_id = t2.id "
            "   WHERE ei2.image_hash = i.image_hash ORDER BY t2.title ASC LIMIT 1), "
            "  (SELECT ar2.name FROM Entity_Images ei2 JOIN Artist ar2 ON ei2.entity_id = ar2.id "
            "   WHERE ei2.image_hash = i.image_hash ORDER BY ar2.name ASC LIMIT 1), "
            "  (SELECT p2.title FROM Entity_Images ei2 JOIN Playlist p2 ON ei2.entity_id = p2.id "
            "   WHERE ei2.image_hash = i.image_hash ORDER BY p2.title ASC LIMIT 1), "
            "  (SELECT tg2.name FROM Entity_Images ei2 JOIN Tag tg2 ON ei2.entity_id = tg2.id "
            "   WHERE ei2.image_hash = i.image_hash ORDER BY tg2.name ASC LIMIT 1), "
            "  (SELECT w2.title FROM Entity_Images ei2 JOIN Work w2 ON ei2.entity_id = w2.id "
            "   WHERE ei2.image_hash = i.image_hash ORDER BY w2.title ASC LIMIT 1), "
            "  ''"
            ") AS source_label "
            "FROM Image i "
            "JOIN Asset a ON i.file_hash = a.file_hash" +
            where_clause +
            " ORDER BY a.created_at DESC, i.image_hash ASC LIMIT ? OFFSET ?";

        SQLite::Statement select_query(db, select_sql);
        int bind_idx = 1;
        for (int i = 0; i < entity_bind_count; ++i) {
            select_query.bind(bind_idx++, *entity_id);
        }
        if (has_search) {
            for (int i = 0; i < kSearchBindCount; ++i) {
                select_query.bind(bind_idx++, search_param);
            }
        }
        select_query.bind(bind_idx++, limit);
        select_query.bind(bind_idx++, offset);

        std::vector<ImageListEntry> items = SqliteHelper::fetch_all(select_query, map_image_list_entry, limit);

        return PaginatedResult<ImageListEntry>{
            .items = std::move(items),
            .total = total,
            .offset = offset,
            .limit = limit,
        };
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteImageRepository::link_entity(
    const std::string &entity_id, const std::string &image_hash,
    const std::optional<std::string> &role) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        {
            SQLite::Statement check_entity(db, "SELECT 1 FROM Entity WHERE id = ?");
            check_entity.bind(1, entity_id);
            if (!check_entity.executeStep()) {
                return tl::unexpected("Target Entity not found.");
            }
        }

        {
            SQLite::Statement check_image(db, "SELECT 1 FROM Image WHERE image_hash = ?");
            check_image.bind(1, image_hash);
            if (!check_image.executeStep()) {
                return tl::unexpected("Target Image not found.");
            }
        }

        SQLite::Statement query(db,
                                "INSERT OR REPLACE INTO Entity_Images (entity_id, image_hash, role) "
                                "VALUES (?, ?, ?)");
        query.bind(1, entity_id);
        query.bind(2, image_hash);
        if (role.has_value() && !role->empty()) {
            query.bind(3, *role);
        } else {
            query.bind(3);
        }

        query.exec();
        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<void, std::string> SqliteImageRepository::set_entity_image(
    const std::string &entity_id, const std::string &image_hash,
    const std::string &role, bool replace_role) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        {
            SQLite::Statement check_entity(db, "SELECT 1 FROM Entity WHERE id = ?");
            check_entity.bind(1, entity_id);
            if (!check_entity.executeStep()) {
                return tl::unexpected("Target Entity not found.");
            }
        }

        {
            SQLite::Statement check_image(db, "SELECT 1 FROM Image WHERE image_hash = ?");
            check_image.bind(1, image_hash);
            if (!check_image.executeStep()) {
                return tl::unexpected("Target Image not found.");
            }
        }

        if (replace_role) {
            SQLite::Statement del_query(
                db,
                "DELETE FROM Entity_Images WHERE entity_id = ? AND role = ?");
            del_query.bind(1, entity_id);
            del_query.bind(2, role);
            del_query.exec();
        }

        {
            SQLite::Statement ins_query(
                db,
                "INSERT OR REPLACE INTO Entity_Images (entity_id, image_hash, role) "
                "VALUES (?, ?, ?)");
            ins_query.bind(1, entity_id);
            ins_query.bind(2, image_hash);
            ins_query.bind(3, role);
            ins_query.exec();
        }

        {
            SQLite::Statement touch_query(
                db,
                "UPDATE Entity SET updated_at = datetime('now') WHERE id = ?");
            touch_query.bind(1, entity_id);
            touch_query.exec();
        }

        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<void, std::string> SqliteImageRepository::unlink_entity(
    const std::string &entity_id, const std::string &image_hash) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        SQLite::Statement query(db, "DELETE FROM Entity_Images WHERE entity_id = ? AND image_hash = ?");
        query.bind(1, entity_id);
        query.bind(2, image_hash);

        if (query.exec() == 0) {
            return tl::unexpected("Relation not found or already removed.");
        }

        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<int, std::string> SqliteImageRepository::unlink_entity_images(
    const std::string &entity_id,
    const std::optional<std::string> &image_hash,
    const std::optional<std::string> &role) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        {
            SQLite::Statement check_entity(db, "SELECT 1 FROM Entity WHERE id = ?");
            check_entity.bind(1, entity_id);
            if (!check_entity.executeStep()) {
                return tl::unexpected("Target Entity not found.");
            }
        }

        std::string sql = "DELETE FROM Entity_Images WHERE entity_id = ?";
        if (image_hash.has_value()) {
            sql += " AND image_hash = ?";
        }
        if (role.has_value()) {
            sql += " AND role = ?";
        }

        int removed = 0;
        {
            SQLite::Statement query(db, sql);
            int bind_idx = 1;
            query.bind(bind_idx++, entity_id);
            if (image_hash.has_value()) {
                query.bind(bind_idx++, *image_hash);
            }
            if (role.has_value()) {
                query.bind(bind_idx++, *role);
            }
            removed = query.exec();
        }

        if (removed > 0) {
            SQLite::Statement touch_query(
                db,
                "UPDATE Entity SET updated_at = datetime('now') WHERE id = ?");
            touch_query.bind(1, entity_id);
            touch_query.exec();
        }

        transaction->commit();
        return removed;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Image>, std::string> SqliteImageRepository::get_images_by_entity(
    const std::string &entity_id, const std::optional<std::string> &role) {
    try {
        auto &db = m_context.get_db();
        std::string sql =
            "SELECT i.image_hash, i.file_hash, i.width, i.height, i.dominant_color, ei.role "
            "FROM Image i "
            "JOIN Entity_Images ei ON i.image_hash = ei.image_hash "
            "WHERE ei.entity_id = ?";
        if (role.has_value() && !role->empty()) {
            sql += " AND ei.role = ? ORDER BY i.image_hash ASC";
        } else {
            sql += std::string(" ORDER BY ") + kRolePriorityOrderExpr;
        }

        SQLite::Statement query(db, sql);
        query.bind(1, entity_id);
        if (role.has_value() && !role->empty()) query.bind(2, *role);

        return SqliteHelper::fetch_all(query, SqliteMappers::map_image);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<bool, std::string> SqliteImageRepository::entity_exists(const std::string &entity_id) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, "SELECT 1 FROM Entity WHERE id = ?");
        query.bind(1, entity_id);
        bool exists = query.executeStep();
        query.reset();
        return exists;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::optional<std::string>, std::string> SqliteImageRepository::get_entity_type(
    const std::string &entity_id) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, "SELECT entity_type FROM Entity WHERE id = ?");
        query.bind(1, entity_id);
        if (query.executeStep()) {
            std::string type = query.getColumn(0).isNull() ? "" : query.getColumn(0).getString();
            query.reset();
            return std::optional<std::string>(std::move(type));
        }
        query.reset();
        return std::nullopt;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<CoverCandidate>, std::string> SqliteImageRepository::get_playlist_cover_candidates(
    const std::string &playlist_id, int max_tiles) {
    try {
        std::vector<CoverCandidate> results;
        if (max_tiles <= 0) return results;

        auto &db = m_context.get_db();
        std::vector<std::string> track_ids;
        {
            SQLite::Statement query(
                db,
                "SELECT track_id FROM Playlist_Track "
                "WHERE playlist_id = ? "
                "ORDER BY (position IS NULL) ASC, position ASC, track_id ASC");
            query.bind(1, playlist_id);
            while (query.executeStep()) {
                track_ids.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        std::unordered_set<std::string> seen;
        results.reserve(static_cast<size_t>(max_tiles));

        for (const auto &track_id : track_ids) {
            if (static_cast<int>(results.size()) >= max_tiles) break;

            if (auto direct = fetch_primary_image_for_entity(db, track_id); direct) {
                if (seen.insert(direct->image_hash).second) {
                    results.push_back(CoverCandidate{std::move(*direct), "track", track_id});
                }
                continue;
            }

            if (auto album_id = fetch_first_album_id_for_track(db, track_id); album_id) {
                if (auto album_img = fetch_primary_image_for_entity(db, *album_id); album_img) {
                    if (seen.insert(album_img->image_hash).second) {
                        results.push_back(CoverCandidate{std::move(*album_img), "album", *album_id});
                    }
                }
            }
        }

        return results;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<CoverCandidate>, std::string> SqliteImageRepository::get_tag_cover_candidates(
    const std::string &tag_id, int max_tiles) {
    try {
        std::vector<CoverCandidate> results;
        if (max_tiles <= 0) return results;

        auto &db = m_context.get_db();
        std::vector<std::pair<std::string, std::string>> tagged_entities;
        {
            SQLite::Statement query(
                db,
                "SELECT e.id, e.entity_type "
                "FROM Entity_Tag et "
                "JOIN Entity e ON et.entity_id = e.id "
                "WHERE et.tag_id = ? AND e.entity_type IN ('track', 'album') "
                "ORDER BY e.created_at DESC, e.id ASC");
            query.bind(1, tag_id);
            while (query.executeStep()) {
                tagged_entities.emplace_back(
                    query.getColumn(0).getString(),
                    query.getColumn(1).getString());
            }
            query.reset();
        }

        std::unordered_set<std::string> seen;
        results.reserve(static_cast<size_t>(max_tiles));

        for (const auto &[ent_id, ent_type] : tagged_entities) {
            if (static_cast<int>(results.size()) >= max_tiles) break;

            if (auto direct = fetch_primary_image_for_entity(db, ent_id); direct) {
                if (seen.insert(direct->image_hash).second) {
                    results.push_back(CoverCandidate{std::move(*direct), ent_type, ent_id});
                }
                continue;
            }

            if (ent_type == "track") {
                if (auto album_id = fetch_first_album_id_for_track(db, ent_id); album_id) {
                    if (auto album_img = fetch_primary_image_for_entity(db, *album_id); album_img) {
                        if (seen.insert(album_img->image_hash).second) {
                            results.push_back(CoverCandidate{std::move(*album_img), "album", *album_id});
                        }
                    }
                }
            }
        }

        return results;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<CoverCandidate>, std::string> SqliteImageRepository::get_album_cover_candidates(
    const std::string &album_id, int max_tiles) {
    try {
        std::vector<CoverCandidate> results;
        if (max_tiles <= 0) return results;

        auto &db = m_context.get_db();
        std::vector<std::string> track_ids;
        {
            SQLite::Statement query(
                db,
                "SELECT track_id FROM Track_Album "
                "WHERE album_id = ? "
                "ORDER BY (position IS NULL) ASC, position ASC, track_id ASC");
            query.bind(1, album_id);
            while (query.executeStep()) {
                track_ids.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        std::unordered_set<std::string> seen;
        results.reserve(static_cast<size_t>(max_tiles));

        for (const auto &track_id : track_ids) {
            if (static_cast<int>(results.size()) >= max_tiles) break;

            if (auto direct = fetch_primary_image_for_entity(db, track_id); direct) {
                if (seen.insert(direct->image_hash).second) {
                    results.push_back(CoverCandidate{std::move(*direct), "track", track_id});
                }
            }
        }

        return results;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<CoverCandidate>, std::string> SqliteImageRepository::get_artist_cover_candidates(
    const std::string &artist_id, int max_tiles) {
    try {
        std::vector<CoverCandidate> results;
        if (max_tiles <= 0) return results;

        auto &db = m_context.get_db();
        std::unordered_set<std::string> seen;
        results.reserve(static_cast<size_t>(max_tiles));

        // 1. Artist's latest albums
        std::vector<std::string> album_ids;
        {
            SQLite::Statement query(
                db,
                "SELECT DISTINCT a.id, a.release_year, a.release_month, a.release_day "
                "FROM Album a "
                "JOIN Track_Album ta ON a.id = ta.album_id "
                "JOIN Track_Artist tar ON ta.track_id = tar.track_id "
                "WHERE tar.artist_id = ? "
                "ORDER BY a.release_year DESC, a.release_month DESC, a.release_day DESC, a.id ASC");
            query.bind(1, artist_id);
            while (query.executeStep()) {
                album_ids.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        for (const auto &album_id : album_ids) {
            if (static_cast<int>(results.size()) >= max_tiles) break;
            if (auto direct = fetch_primary_image_for_entity(db, album_id); direct) {
                if (seen.insert(direct->image_hash).second) {
                    results.push_back(CoverCandidate{std::move(*direct), "album", album_id});
                }
            }
        }

        if (static_cast<int>(results.size()) >= max_tiles) {
            return results;
        }

        // 2. Artist's latest tracks
        std::vector<std::string> track_ids;
        {
            SQLite::Statement query(
                db,
                "SELECT t.id "
                "FROM Track t "
                "JOIN Entity e ON t.id = e.id "
                "JOIN Track_Artist tar ON t.id = tar.track_id "
                "WHERE tar.artist_id = ? "
                "ORDER BY e.created_at DESC, t.id ASC");
            query.bind(1, artist_id);
            while (query.executeStep()) {
                track_ids.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        for (const auto &track_id : track_ids) {
            if (static_cast<int>(results.size()) >= max_tiles) break;
            if (auto direct = fetch_primary_image_for_entity(db, track_id); direct) {
                if (seen.insert(direct->image_hash).second) {
                    results.push_back(CoverCandidate{std::move(*direct), "track", track_id});
                }
            }
        }

        return results;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<CoverCandidate>, std::string> SqliteImageRepository::get_work_cover_candidates(
    const std::string &work_id, int max_tiles) {
    try {
        std::vector<CoverCandidate> results;
        if (max_tiles <= 0) return results;

        auto &db = m_context.get_db();
        std::vector<std::string> track_ids;
        {
            SQLite::Statement query(
                db,
                "SELECT t.id "
                "FROM Track t "
                "JOIN Entity e ON t.id = e.id "
                "WHERE t.work_id = ? "
                "ORDER BY e.created_at DESC, t.id ASC");
            query.bind(1, work_id);
            while (query.executeStep()) {
                track_ids.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        std::unordered_set<std::string> seen;
        results.reserve(static_cast<size_t>(max_tiles));

        for (const auto &track_id : track_ids) {
            if (static_cast<int>(results.size()) >= max_tiles) break;

            if (auto direct = fetch_primary_image_for_entity(db, track_id); direct) {
                if (seen.insert(direct->image_hash).second) {
                    results.push_back(CoverCandidate{std::move(*direct), "track", track_id});
                }
                continue;
            }

            if (auto album_id = fetch_first_album_id_for_track(db, track_id); album_id) {
                if (auto album_img = fetch_primary_image_for_entity(db, *album_id); album_img) {
                    if (seen.insert(album_img->image_hash).second) {
                        results.push_back(CoverCandidate{std::move(*album_img), "album", *album_id});
                    }
                }
            }
        }

        return results;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
