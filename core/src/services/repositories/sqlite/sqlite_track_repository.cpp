// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "sqlite_track_repository.h"
#include "../../../models/artist_alias.h"
#include "../../../utils/unicode_normalizer.h"
#include "../../../utils/utf8_helper.h"
#include "../../../utils/uuid_generator.h"
#include "../../artist_governance_service.h"
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <initializer_list>
#include <limits>
#include <nlohmann/json.hpp>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace lyra {

namespace {

constexpr const char *kTrackHydratedSelectCols =
    "t.*, "
    "ar.name AS artist_name, "
    "al.title AS album_title, "
    "w.title AS work_title, "
    "asst.mime_type AS asset_mime_type, "
    "asst.file_hash AS asset_file_hash, "
    "CASE WHEN au.sample_rate > 0 THEN au.sample_rate ELSE NULL END AS sample_rate, "
    "CASE WHEN au.bit_depth > 0 THEN au.bit_depth ELSE NULL END AS bit_depth, ";

bool has_fts_indexable_char(std::string_view token) {
    for (unsigned char c : token) {
        if (std::isalnum(c) != 0 || c >= 0x80) {
            return true;
        }
    }
    return false;
}

std::string build_fts_prefix_term(std::string_view token) {
    std::string out;
    out.reserve(token.size() + 4);
    out.push_back('"');
    for (char c : token) {
        if (c == '"') {
            out.push_back('"');
            out.push_back('"');
        } else {
            out.push_back(c);
        }
    }
    out.push_back('"');
    out.push_back('*');
    return out;
}

std::vector<std::string> split_search_tokens(std::string_view raw, size_t max_tokens = 16) {
    std::vector<std::string> tokens;
    size_t i = 0;
    const size_t n = raw.size();
    while (i < n && tokens.size() < max_tokens) {
        while (i < n && std::isspace(static_cast<unsigned char>(raw[i])) != 0) {
            ++i;
        }
        if (i >= n) {
            break;
        }
        const size_t start = i;
        while (i < n && std::isspace(static_cast<unsigned char>(raw[i])) == 0) {
            ++i;
        }
        tokens.emplace_back(raw.substr(start, i - start));
    }
    return tokens;
}

std::string build_ext_match_sql(std::string_view expr, std::initializer_list<const char *> exts) {
    std::string out;
    bool first = true;
    for (const char *ext : exts) {
        if (!first) {
            out += " OR ";
        }
        first = false;
        out += expr;
        out += " LIKE '%";
        out += ext;
        out += "'";
    }
    return out;
}

const std::string &track_primary_asset_join() {
    static const std::string kAssetJoin = []() {
        const std::string trim_chars = "' ' || CHAR(9) || CHAR(10) || CHAR(13)";
        const std::string base_mime = "LOWER(TRIM(CASE "
                                      "WHEN INSTR(COALESCE(a2.mime_type, ''), ';') > 0 "
                                      "THEN SUBSTR(a2.mime_type, 1, INSTR(a2.mime_type, ';') - 1) "
                                      "ELSE COALESCE(a2.mime_type, '') "
                                      "END, " +
                                      trim_chars + "))";
        const std::string clean_hash = "LOWER(TRIM(COALESCE(a2.file_hash, ''), " + trim_chars + "))";
        const std::string lossless_ext_hash = build_ext_match_sql(clean_hash, {".flac", ".wav", ".alac", ".aiff", ".aif"});
        const std::string lossless_ext_mime = build_ext_match_sql(base_mime, {".flac", ".wav", ".alac", ".aiff", ".aif"});
        const std::string lossy_ext_mime =
            build_ext_match_sql(base_mime, {".mp3", ".aac", ".m4a", ".ogg", ".opus", ".webm"});

        std::string sql = "LEFT JOIN Audio_Asset aa_primary "
                          "  ON aa_primary.pcm_hash = t.pcm_hash "
                          " AND aa_primary.file_hash = ( "
                          "     SELECT aa2.file_hash FROM Audio_Asset aa2 "
                          "     JOIN Asset a2 ON a2.file_hash = aa2.file_hash "
                          "     WHERE aa2.pcm_hash = t.pcm_hash "
                          "     ORDER BY CASE "
                          "         WHEN (" +
                          base_mime +
                          ") IN ( "
                          "             'audio/flac', 'audio/x-flac', "
                          "             'audio/wav', 'audio/x-wav', 'audio/wave', 'audio/x-wave', "
                          "             'audio/alac', 'audio/x-alac', "
                          "             'audio/aiff', 'audio/x-aiff', 'audio/aif', 'audio/x-aif' "
                          "         ) THEN 0 "
                          "         WHEN (" +
                          base_mime +
                          ") IN ( "
                          "             '', 'audio/octet-stream', 'audio/x-octet-stream', "
                          "             'application/octet-stream', 'audio/', 'audio/x-' "
                          "         ) THEN CASE WHEN (" +
                          lossless_ext_hash +
                          ") THEN 0 ELSE 1 END "
                          "         WHEN INSTR(" +
                          base_mime +
                          ", '/') = 0 THEN CASE "
                          "             WHEN (" +
                          lossless_ext_mime +
                          ") THEN 0 "
                          "             WHEN (" +
                          lossy_ext_mime +
                          ") THEN 1 "
                          "             WHEN (" +
                          lossless_ext_hash +
                          ") THEN 0 "
                          "             ELSE 1 "
                          "         END "
                          "         ELSE 1 "
                          "     END ASC, "
                          "     COALESCE(a2.file_size, 0) DESC, "
                          "     aa2.file_hash ASC "
                          "     LIMIT 1 "
                          " ) "
                          "LEFT JOIN Asset asst ON asst.file_hash = aa_primary.file_hash ";
        return sql;
    }();
    return kAssetJoin;
}

std::string track_artist_role_priority_sql(std::string_view table_alias) {
    std::string sql = "CASE COALESCE(";
    sql += table_alias;
    sql += ".role, 'main') "
           "WHEN 'main' THEN 0 "
           "WHEN 'featured' THEN 1 "
           "WHEN 'remixer' THEN 2 "
           "WHEN 'producer' THEN 3 "
           "WHEN 'conductor' THEN 4 "
           "WHEN 'performer' THEN 5 "
           "WHEN 'engineer' THEN 6 "
           "ELSE 7 END";
    return sql;
}

// Shared 1-to-1 LEFT JOIN clauses for Work, Audio, primary Artist, and primary Asset.
const std::string &track_hydrated_common_joins() {
    static const std::string kJoins = []() {
        std::string sql = "LEFT JOIN Work w ON w.id = t.work_id "
                          "LEFT JOIN Audio au ON au.pcm_hash = t.pcm_hash "
                          "LEFT JOIN Track_Artist ta_primary " // Track_Artist, select primary artist by role priority
                          "  ON ta_primary.track_id = t.id "
                          " AND ta_primary.artist_id = ( "
                          "     SELECT ta2.artist_id FROM Track_Artist ta2 "
                          "     INNER JOIN Artist ar2 ON ar2.id = ta2.artist_id "
                          "     WHERE ta2.track_id = t.id "
                          "     ORDER BY " +
                          track_artist_role_priority_sql("ta2") +
                          " ASC, "
                          "              (ta2.position IS NULL) ASC, ta2.position ASC, "
                          "              ar2.name ASC, ta2.artist_id ASC "
                          "     LIMIT 1 "
                          " ) "
                          "LEFT JOIN Artist ar ON ar.id = ta_primary.artist_id ";
        sql += track_primary_asset_join();
        return sql;
    }();
    return kJoins;
}

// Primary Album LEFT JOIN ensuring at most 1 row per Track via PK-prefix subquery.
constexpr const char *kTrackPrimaryAlbumJoin =
    "LEFT JOIN Track_Album tal_primary "
    "  ON tal_primary.track_id = t.id "
    " AND tal_primary.album_id = ( "
    "     SELECT tal2.album_id FROM Track_Album tal2 "
    "     WHERE tal2.track_id = t.id "
    "     ORDER BY COALESCE(tal2.disc_number, 1) ASC, (tal2.position IS NULL) ASC, tal2.position ASC, "
    "              tal2.album_id ASC "
    "     LIMIT 1 "
    " ) "
    "LEFT JOIN Album al ON al.id = tal_primary.album_id ";

std::string build_hydrated_track_sql(std::string_view where_and_order_clause) {
    std::string sql = "SELECT ";
    sql += kTrackHydratedSelectCols;
    sql += "tal_primary.position AS track_number, tal_primary.disc_number AS disc_number FROM Track t ";
    sql += track_hydrated_common_joins();
    sql += kTrackPrimaryAlbumJoin;
    sql += where_and_order_clause;
    return sql;
}

bool record_exists(SQLite::Database &db, const char *sql, const std::string &id) {
    SQLite::Statement stmt(db, sql);
    stmt.bind(1, id);
    const bool exists = stmt.executeStep();
    stmt.reset();
    return exists;
}

} // namespace

SqliteTrackRepository::SqliteTrackRepository(IDatabaseContext &context)
    : SqliteEntityRepository(context, "Track", "track", "title") {}

tl::expected<void, std::string> SqliteTrackRepository::insert(const Track &track) {
    return SqliteEntityRepository::insert(track);
}

tl::expected<void, std::string> SqliteTrackRepository::update(const TrackUpdate &update_data) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();
            std::string existing_pcm_hash;
            {
                SQLite::Statement track_stmt(db, "SELECT pcm_hash FROM Track WHERE id = ?");
                track_stmt.bind(1, update_data.id);
                if (!track_stmt.executeStep()) {
                    track_stmt.reset();
                    return tl::unexpected("Track ID not found.");
                }
                if (!track_stmt.getColumn(0).isNull()) {
                    existing_pcm_hash = track_stmt.getColumn(0).getString();
                }
                track_stmt.reset();
            }
            if (!update_data.clear_work_id && update_data.work_id.has_value()) {
                if (!record_exists(db, "SELECT 1 FROM Work WHERE id = ?", *update_data.work_id)) {
                    return tl::unexpected("Work not found.");
                }
            }
            if (update_data.pcm_hash.has_value() &&
                !record_exists(db, "SELECT 1 FROM Audio WHERE pcm_hash = ?", *update_data.pcm_hash)) {
                SQLite::Statement fk_stmt(db, "PRAGMA foreign_keys");
                const bool fk_enabled = fk_stmt.executeStep() && fk_stmt.getColumn(0).getInt() != 0;
                fk_stmt.reset();
                if (fk_enabled) {
                    return tl::unexpected("Audio not found: " + *update_data.pcm_hash);
                }
            }
            TrackUpdate effective_update = update_data;
            if (effective_update.pcm_hash.has_value() &&
                *effective_update.pcm_hash != existing_pcm_hash &&
                !effective_update.duration.has_value() &&
                !effective_update.clear_duration) {
                SQLite::Statement audio_stmt(db, "SELECT duration FROM Audio WHERE pcm_hash = ?");
                audio_stmt.bind(1, *effective_update.pcm_hash);
                if (audio_stmt.executeStep()) {
                    if (audio_stmt.getColumn(0).isNull()) {
                        effective_update.clear_duration = true;
                    } else {
                        const double duration_sec = audio_stmt.getColumn(0).getDouble();
                        if (std::isfinite(duration_sec) && duration_sec >= 0.0) {
                            const double rounded_ms = std::round(duration_sec * 1000.0);
                            constexpr double kMaxDurationMs =
                                static_cast<double>(std::numeric_limits<uint32_t>::max());
                            const double clamped_ms = std::min(rounded_ms, kMaxDurationMs);
                            effective_update.duration = static_cast<uint32_t>(std::llround(clamped_ms));
                        } else {
                            effective_update.clear_duration = true;
                        }
                    }
                }
                audio_stmt.reset();
            }
            return SqliteEntityRepository::update(effective_update);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<Track, std::string> SqliteTrackRepository::get(const std::string &track_id) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, build_hydrated_track_sql("WHERE t.id = ? LIMIT 1"));
        query.bind(1, track_id);

        if (auto track = SqliteHelper::fetch_one<Track>(query); track) {
            return *track;
        }
        return tl::unexpected("Track not found.");
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<PaginatedResult<Track>, std::string> SqliteTrackRepository::list(
    int offset, int limit, const std::optional<std::string> &search) {
    try {
        auto &db = m_context.get_db();

        std::string where_clause;
        std::vector<std::string> search_binds;
        if (search.has_value()) {
            const auto tokens = split_search_tokens(*search);
            std::string fts_expr;
            std::vector<std::string> like_tokens;
            for (const auto &tok : tokens) {
                if (has_fts_indexable_char(tok)) {
                    if (!fts_expr.empty()) {
                        fts_expr.push_back(' ');
                    }
                    fts_expr += build_fts_prefix_term(tok);
                } else {
                    like_tokens.push_back(tok);
                }
            }

            std::vector<std::string> predicates;
            if (!fts_expr.empty()) {
                predicates.emplace_back(
                    "\"Track\".rowid IN (SELECT rowid FROM Track_FTS WHERE Track_FTS MATCH ?)");
                search_binds.push_back(std::move(fts_expr));
            }
            for (const auto &lt : like_tokens) {
                predicates.emplace_back(R"("title" LIKE ? ESCAPE '\')");
                search_binds.push_back("%" + SqliteHelper::escape_like(lt, '\\') + "%");
            }
            if (!predicates.empty()) {
                where_clause = " WHERE ";
                for (size_t i = 0; i < predicates.size(); ++i) {
                    if (i > 0) {
                        where_clause += " AND ";
                    }
                    where_clause += predicates[i];
                }
                where_clause += " ";
            }
        }

        const std::string count_sql = "SELECT COUNT(*) FROM \"Track\"" + where_clause;
        std::string select_sql = "SELECT ";
        select_sql += kTrackHydratedSelectCols;
        select_sql += "tal_primary.position AS track_number, tal_primary.disc_number AS disc_number FROM (SELECT * FROM \"Track\"";
        select_sql += where_clause;
        select_sql += R"( ORDER BY "title" ASC, "id" ASC LIMIT ? OFFSET ?) t )";
        select_sql += track_hydrated_common_joins();
        select_sql += kTrackPrimaryAlbumJoin;
        select_sql += R"( ORDER BY t."title" ASC, t."id" ASC)";

        int total = 0;
        {
            SQLite::Statement count_query(db, count_sql);
            int bind_idx = 1;
            for (const auto &val : search_binds) {
                count_query.bind(bind_idx++, val);
            }
            if (!count_query.executeStep()) {
                count_query.reset();
                return tl::unexpected("Failed to get total count.");
            }
            total = count_query.getColumn(0).getInt();
            count_query.reset();
        }

        SQLite::Statement select_query(db, select_sql);
        int bind_idx = 1;
        for (const auto &val : search_binds) {
            select_query.bind(bind_idx++, val);
        }
        select_query.bind(bind_idx++, limit);
        select_query.bind(bind_idx++, offset);

        std::vector<Track> items = SqliteHelper::fetch_all<Track>(select_query, limit);

        return PaginatedResult<Track>{
            .items = std::move(items),
            .total = total,
            .offset = offset,
            .limit = limit,
        };
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<LibraryTrackQueryResult, std::string> SqliteTrackRepository::query_tracks(
    const LibraryTrackQuery &query) {
    try {
        auto &db = m_context.get_db();

        // 1. Build shared `filtered` CTE + bind vector.
        std::string filtered_cte = "WITH filtered AS (SELECT t.id FROM Track t WHERE 1=1";
        std::vector<std::string> filter_binds;

        if (query.work_id.has_value()) {
            filtered_cte += " AND t.work_id = ?";
            filter_binds.push_back(*query.work_id);
        }
        if (query.artist_id.has_value()) {
            filtered_cte +=
                " AND EXISTS (SELECT 1 FROM Track_Artist ta_f WHERE ta_f.track_id = t.id AND ta_f.artist_id = ?)";
            filter_binds.push_back(*query.artist_id);
        }
        if (query.album_id.has_value()) {
            filtered_cte +=
                " AND EXISTS (SELECT 1 FROM Track_Album tal_f WHERE tal_f.track_id = t.id AND tal_f.album_id = ?)";
            filter_binds.push_back(*query.album_id);
        }
        if (query.tag_id.has_value()) {
            filtered_cte +=
                " AND EXISTS (SELECT 1 FROM Entity_Tag et_f WHERE et_f.entity_id = t.id AND et_f.tag_id = ?)";
            filter_binds.push_back(*query.tag_id);
        }
        if (query.playlist_id.has_value()) {
            filtered_cte +=
                " AND EXISTS (SELECT 1 FROM Playlist_Track pt_f WHERE pt_f.track_id = t.id AND pt_f.playlist_id = ?)";
            filter_binds.push_back(*query.playlist_id);
        }

        if (query.search.has_value()) {
            const auto tokens = split_search_tokens(*query.search);
            for (const auto &tok : tokens) {
                if (has_fts_indexable_char(tok)) {
                    const std::string fts_term = build_fts_prefix_term(tok);
                    filtered_cte +=
                        " AND t.id IN ("
                        "   SELECT t_s.id FROM Track_FTS f JOIN Track t_s ON t_s.rowid = f.rowid WHERE Track_FTS MATCH ?"
                        "   UNION"
                        "   SELECT t_s.id FROM Work_FTS f JOIN Work w_s ON w_s.rowid = f.rowid JOIN Track t_s ON t_s.work_id = w_s.id WHERE Work_FTS MATCH ?"
                        "   UNION"
                        "   SELECT ta_s.track_id FROM Artist_FTS f JOIN Artist ar_s ON ar_s.rowid = f.rowid JOIN Track_Artist ta_s ON ta_s.artist_id = ar_s.id WHERE Artist_FTS MATCH ?"
                        "   UNION"
                        "   SELECT tal_s.track_id FROM Album_FTS f JOIN Album al_s ON al_s.rowid = f.rowid JOIN Track_Album tal_s ON tal_s.album_id = al_s.id WHERE Album_FTS MATCH ?"
                        " )";
                    filter_binds.push_back(fts_term);
                    filter_binds.push_back(fts_term);
                    filter_binds.push_back(fts_term);
                    filter_binds.push_back(fts_term);
                } else {
                    const std::string like_pat = "%" + SqliteHelper::escape_like(tok, '\\') + "%";
                    filtered_cte +=
                        R"( AND ()"
                        R"(   t.title LIKE ? ESCAPE '\')"
                        R"(   OR EXISTS (SELECT 1 FROM Work w_s WHERE w_s.id = t.work_id AND w_s.title LIKE ? ESCAPE '\'))"
                        R"(   OR EXISTS (SELECT 1 FROM Track_Artist ta_s JOIN Artist ar_s ON ar_s.id = ta_s.artist_id WHERE ta_s.track_id = t.id AND ar_s.name LIKE ? ESCAPE '\'))"
                        R"(   OR EXISTS (SELECT 1 FROM Track_Album tal_s JOIN Album al_s ON al_s.id = tal_s.album_id WHERE tal_s.track_id = t.id AND al_s.title LIKE ? ESCAPE '\'))"
                        R"( ))";
                    filter_binds.push_back(like_pat);
                    filter_binds.push_back(like_pat);
                    filter_binds.push_back(like_pat);
                    filter_binds.push_back(like_pat);
                }
            }
        }
        filtered_cte += ")";

        // 2. Exact total_count across all matching rows (even when offset >= total_count).
        int total_count = 0;
        {
            SQLite::Statement count_stmt(db, filtered_cte + " SELECT COUNT(*) FROM filtered");
            int bind_idx = 1;
            for (const auto &val : filter_binds) {
                count_stmt.bind(bind_idx++, val);
            }
            if (!count_stmt.executeStep()) {
                count_stmt.reset();
                return tl::unexpected("Failed to query total track count.");
            }
            total_count = count_stmt.getColumn(0).getInt();
            count_stmt.reset();
        }

        LibraryTrackQueryResult result;
        result.total_count = total_count;
        result.offset = query.offset;
        result.limit = query.limit;

        if (total_count == 0 || query.offset >= total_count) {
            return result;
        }

        // 3. Sort key expression & join for `paged` CTE.
        std::string disc_sort_expr;
        std::string sort_key_expr;
        std::string paged_extra_join;
        std::vector<std::string> paged_sort_binds;
        bool is_text_sort = false;

        switch (query.sort_by) {
            case LibraryTrackSortBy::Title:
                sort_key_expr = "t.title";
                is_text_sort = true;
                break;
            case LibraryTrackSortBy::Artist:
                sort_key_expr =
                    "(SELECT ar_sort.name FROM Track_Artist ta_sort "
                    " INNER JOIN Artist ar_sort ON ar_sort.id = ta_sort.artist_id "
                    " WHERE ta_sort.track_id = t.id "
                    " ORDER BY " +
                    track_artist_role_priority_sql("ta_sort") +
                    " ASC, "
                    "          (ta_sort.position IS NULL) ASC, ta_sort.position ASC, "
                    "          ar_sort.name ASC, ta_sort.artist_id ASC "
                    " LIMIT 1)";
                is_text_sort = true;
                break;
            case LibraryTrackSortBy::Album:
                if (query.album_id.has_value()) {
                    sort_key_expr =
                        "(SELECT al_sort.title FROM Album al_sort WHERE al_sort.id = ? LIMIT 1)";
                    paged_sort_binds.push_back(*query.album_id);
                } else {
                    sort_key_expr =
                        "(SELECT al_sort.title FROM Track_Album tal_sort "
                        " INNER JOIN Album al_sort ON al_sort.id = tal_sort.album_id "
                        " WHERE tal_sort.track_id = t.id "
                        " ORDER BY COALESCE(tal_sort.disc_number, 1) ASC, (tal_sort.position IS NULL) ASC, tal_sort.position ASC, tal_sort.album_id ASC "
                        " LIMIT 1)";
                }
                is_text_sort = true;
                break;
            case LibraryTrackSortBy::Duration:
                sort_key_expr = "t.duration";
                break;
            case LibraryTrackSortBy::Year:
                sort_key_expr = "t.recording_year";
                break;
            case LibraryTrackSortBy::CreatedAt:
                paged_extra_join = "LEFT JOIN Entity e_sort ON e_sort.id = t.id ";
                sort_key_expr = "e_sort.created_at";
                break;
            case LibraryTrackSortBy::UpdatedAt:
                paged_extra_join = "LEFT JOIN Entity e_sort ON e_sort.id = t.id ";
                sort_key_expr = "e_sort.updated_at";
                break;
            case LibraryTrackSortBy::Position:
                if (query.playlist_id.has_value()) {
                    sort_key_expr =
                        "(SELECT pt_sort.position FROM Playlist_Track pt_sort "
                        " WHERE pt_sort.playlist_id = ? AND pt_sort.track_id = t.id LIMIT 1)";
                    paged_sort_binds.push_back(*query.playlist_id);
                } else if (query.album_id.has_value()) {
                    disc_sort_expr =
                        "(SELECT COALESCE(tal_sort.disc_number, 1) FROM Track_Album tal_sort "
                        " WHERE tal_sort.album_id = ? AND tal_sort.track_id = t.id LIMIT 1)";
                    paged_sort_binds.push_back(*query.album_id);
                    sort_key_expr =
                        "(SELECT tal_sort.position FROM Track_Album tal_sort "
                        " WHERE tal_sort.album_id = ? AND tal_sort.track_id = t.id LIMIT 1)";
                    paged_sort_binds.push_back(*query.album_id);
                } else {
                    disc_sort_expr =
                        "(SELECT COALESCE(tal_sort.disc_number, 1) FROM Track_Album tal_sort "
                        " WHERE tal_sort.track_id = t.id "
                        " ORDER BY COALESCE(tal_sort.disc_number, 1) ASC, (tal_sort.position IS NULL) ASC, tal_sort.position ASC, tal_sort.album_id ASC "
                        " LIMIT 1)";
                    sort_key_expr =
                        "(SELECT tal_sort.position FROM Track_Album tal_sort "
                        " WHERE tal_sort.track_id = t.id "
                        " ORDER BY COALESCE(tal_sort.disc_number, 1) ASC, (tal_sort.position IS NULL) ASC, tal_sort.position ASC, tal_sort.album_id ASC "
                        " LIMIT 1)";
                }
                break;
            case LibraryTrackSortBy::SampleRate:
                paged_extra_join = "LEFT JOIN Audio au_sort ON au_sort.pcm_hash = t.pcm_hash ";
                sort_key_expr = "CASE WHEN au_sort.sample_rate > 0 THEN au_sort.sample_rate ELSE NULL END";
                break;
            case LibraryTrackSortBy::BitDepth:
                paged_extra_join = "LEFT JOIN Audio au_sort ON au_sort.pcm_hash = t.pcm_hash ";
                sort_key_expr = "CASE WHEN au_sort.bit_depth > 0 THEN au_sort.bit_depth ELSE NULL END";
                break;
        }

        const char *dir_sql = (query.sort_dir == LibraryTrackSortDir::Desc) ? "DESC" : "ASC";
        const char *collate_sql = is_text_sort ? " COLLATE NOCASE " : " ";

        // 4. Single batch projection query over the paginated rows.
        std::string sql = filtered_cte;
        sql += ", paged AS (SELECT t.*, ";
        if (!disc_sort_expr.empty()) {
            sql += disc_sort_expr;
            sql += " AS _disc_sort_key, ";
        }
        sql += sort_key_expr;
        sql += " AS _sort_key FROM filtered f INNER JOIN Track t ON t.id = f.id ";
        sql += paged_extra_join;
        sql += "ORDER BY ";
        if (!disc_sort_expr.empty()) {
            sql += "(_disc_sort_key IS NULL) ASC, _disc_sort_key ";
            sql += dir_sql;
            sql += ", ";
        }
        sql += "(_sort_key IS NULL) ASC, _sort_key";
        sql += collate_sql;
        sql += dir_sql;
        sql += ", t.id ASC LIMIT ? OFFSET ?) ";

        sql += "SELECT "
               "t.*, "
               "e.created_at AS created_at, "
               "e.updated_at AS updated_at, "
               "w.title AS work_title, "
               "asst.mime_type AS asset_mime_type, "
               "asst.file_hash AS asset_file_hash, "
               "CASE WHEN au.sample_rate > 0 THEN au.sample_rate ELSE NULL END AS sample_rate, "
               "CASE WHEN au.bit_depth > 0 THEN au.bit_depth ELSE NULL END AS bit_depth, "
               "al.id AS album_id, "
               "al.title AS album_title, ";
        sql += query.album_id.has_value()
                   ? "tal_anchor.position AS track_number, tal_anchor.disc_number AS disc_number, "
                   : "tal_primary.position AS track_number, tal_primary.disc_number AS disc_number, ";
        sql += "CASE WHEN au.pcm_hash IS NULL THEN 0 ELSE ("
               "  SELECT COUNT(*) FROM Audio a_ver "
               "  WHERE a_ver.pcm_hash = COALESCE(au.parent_hash, au.pcm_hash) "
               "     OR a_ver.parent_hash = COALESCE(au.parent_hash, au.pcm_hash)"
               ") END AS version_count, "
               "COALESCE(("
               "  SELECT json_group_array("
               "    json_object("
               "      'artist_id', ta_all.artist_id,"
               "      'name', ar_all.name,"
               "      'role', ta_all.role,"
               "      'position', ta_all.position"
               "    )"
               "  ) "
               "  FROM Track_Artist ta_all "
               "  INNER JOIN Artist ar_all ON ar_all.id = ta_all.artist_id "
               "  WHERE ta_all.track_id = t.id"
               "), '[]') AS artists_json, "
               "COALESCE(("
               "  SELECT json_group_array(et_all.tag_id) "
               "  FROM Entity_Tag et_all "
               "  WHERE et_all.entity_id = t.id"
               "), '[]') AS tag_ids_json "
               "FROM paged t "
               "LEFT JOIN Entity e ON e.id = t.id "
               "LEFT JOIN Work w ON w.id = t.work_id "
               "LEFT JOIN Audio au ON au.pcm_hash = t.pcm_hash ";
        sql += track_primary_asset_join();
        if (query.album_id.has_value()) {
            sql += "LEFT JOIN Track_Album tal_anchor ON tal_anchor.track_id = t.id AND tal_anchor.album_id = ? "
                   "LEFT JOIN Album al ON al.id = tal_anchor.album_id ";
        } else {
            sql += kTrackPrimaryAlbumJoin;
        }
        sql += "ORDER BY ";
        if (!disc_sort_expr.empty()) {
            sql += "(t._disc_sort_key IS NULL) ASC, t._disc_sort_key ";
            sql += dir_sql;
            sql += ", ";
        }
        sql += "(t._sort_key IS NULL) ASC, t._sort_key";
        sql += collate_sql;
        sql += dir_sql;
        sql += ", t.id ASC";

        SQLite::Statement stmt(db, sql);
        int bind_idx = 1;
        for (const auto &val : filter_binds) {
            stmt.bind(bind_idx++, val);
        }
        for (const auto &val : paged_sort_binds) {
            stmt.bind(bind_idx++, val);
        }
        stmt.bind(bind_idx++, query.limit);
        stmt.bind(bind_idx++, query.offset);
        if (query.album_id.has_value()) {
            stmt.bind(bind_idx++, *query.album_id);
        }

        result.items.reserve(static_cast<size_t>(std::min(query.limit, total_count - query.offset)));
        while (stmt.executeStep()) {
            LibraryTrackProjection proj;
            proj.track = SqliteMappers::map_track(stmt);
            proj.album_id = SqliteHelper::get_optional<std::string>(stmt, "album_id");
            proj.created_at = SqliteHelper::get_optional<std::string>(stmt, "created_at");
            proj.updated_at = SqliteHelper::get_optional<std::string>(stmt, "updated_at");
            proj.version_count = SqliteHelper::get_safe<int>(stmt, "version_count", 0);

            const std::string artists_raw =
                SqliteHelper::get_safe<std::string>(stmt, "artists_json", "[]");
            if (!artists_raw.empty() && artists_raw != "[]") {
                const auto parsed_artists = nlohmann::json::parse(artists_raw);
                if (parsed_artists.is_array()) {
                    proj.artists.reserve(parsed_artists.size());
                    for (const auto &a : parsed_artists) {
                        if (!a.is_object()) continue;
                        LibraryTrackArtist artist;
                        if (a.contains("artist_id") && a["artist_id"].is_string()) {
                            artist.artist_id = a["artist_id"].get<std::string>();
                        }
                        if (a.contains("name") && a["name"].is_string()) {
                            artist.name = a["name"].get<std::string>();
                        }
                        if (a.contains("role") && a["role"].is_string()) {
                            artist.role = a["role"].get<std::string>();
                        }
                        if (a.contains("position") && a["position"].is_number_integer()) {
                            artist.position = a["position"].get<int>();
                        }
                        proj.artists.push_back(std::move(artist));
                    }
                }
            }
            if (!proj.artists.empty()) {
                auto role_priority = [](const std::optional<std::string> &role) -> int {
                    if (!role.has_value()) {
                        return ArtistRoleMapper::priority(ArtistRole::Main);
                    }
                    return ArtistRoleMapper::priority(*role);
                };
                std::sort(proj.artists.begin(), proj.artists.end(),
                          [&](const LibraryTrackArtist &lhs, const LibraryTrackArtist &rhs) {
                              const int lhs_prio = role_priority(lhs.role);
                              const int rhs_prio = role_priority(rhs.role);
                              if (lhs_prio != rhs_prio) return lhs_prio < rhs_prio;
                              const bool lhs_has_pos = lhs.position.has_value();
                              const bool rhs_has_pos = rhs.position.has_value();
                              if (lhs_has_pos != rhs_has_pos) return lhs_has_pos;
                              if (lhs_has_pos && *lhs.position != *rhs.position) {
                                  return *lhs.position < *rhs.position;
                              }
                              if (lhs.name != rhs.name) return lhs.name < rhs.name;
                              return lhs.artist_id < rhs.artist_id;
                          });
                proj.track.artist_name = proj.artists.front().name;
            }

            const std::string tags_raw =
                SqliteHelper::get_safe<std::string>(stmt, "tag_ids_json", "[]");
            if (!tags_raw.empty() && tags_raw != "[]") {
                const auto parsed_tags = nlohmann::json::parse(tags_raw);
                if (parsed_tags.is_array()) {
                    proj.tag_ids.reserve(parsed_tags.size());
                    for (const auto &tid : parsed_tags) {
                        if (tid.is_string()) {
                            proj.tag_ids.push_back(tid.get<std::string>());
                        }
                    }
                    std::sort(proj.tag_ids.begin(), proj.tag_ids.end());
                }
            }

            result.items.push_back(std::move(proj));
        }
        stmt.reset();

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Track>, std::string> SqliteTrackRepository::get_by_title(const std::string &title) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, build_hydrated_track_sql("WHERE t.title = ? ORDER BY t.id ASC"));
        query.bind(1, title);
        return SqliteHelper::fetch_all<Track>(query);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Track>, std::string> SqliteTrackRepository::get_by_pcm_hash(const std::string &pcm_hash) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, build_hydrated_track_sql("WHERE t.pcm_hash = ? ORDER BY t.id ASC"));
        query.bind(1, pcm_hash);
        return SqliteHelper::fetch_all<Track>(query);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Track>, std::string> SqliteTrackRepository::get_by_album(const std::string &album_id) {
    try {
        auto &db = m_context.get_db();
        if (!record_exists(db, "SELECT 1 FROM Album WHERE id = ?", album_id)) {
            return tl::unexpected("Album not found.");
        }

        // Anchor album_title and track_number directly to the queried album rather than
        // a generic primary-album subquery so multi-album tracks reflect this album's position.
        std::string sql = "SELECT ";
        sql += kTrackHydratedSelectCols;
        sql += "tal.position AS track_number, tal.disc_number AS disc_number "
               "FROM Track_Album tal "
               "INNER JOIN Track t ON t.id = tal.track_id "
               "INNER JOIN Album al ON al.id = tal.album_id ";
        sql += track_hydrated_common_joins();
        sql += "WHERE tal.album_id = ? "
               "ORDER BY COALESCE(tal.disc_number, 1) ASC, (tal.position IS NULL) ASC, tal.position ASC, COALESCE(t.title, '') ASC, t.id ASC";

        SQLite::Statement query(db, sql);
        query.bind(1, album_id);
        return SqliteHelper::fetch_all<Track>(query);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Track>, std::string> SqliteTrackRepository::get_by_artist(const std::string &artist_id) {
    try {
        auto &db = m_context.get_db();
        if (!record_exists(db, "SELECT 1 FROM Artist WHERE id = ?", artist_id)) {
            return tl::unexpected("Artist not found.");
        }

        std::string sql = "SELECT ";
        sql += kTrackHydratedSelectCols;
        sql += "tal_primary.position AS track_number, tal_primary.disc_number AS disc_number "
               "FROM Track_Artist ta_filter "
               "INNER JOIN Track t ON t.id = ta_filter.track_id ";
        sql += track_hydrated_common_joins();
        sql += kTrackPrimaryAlbumJoin;
        sql += "WHERE ta_filter.artist_id = ? "
               "ORDER BY COALESCE(t.title, '') ASC, t.id ASC";

        SQLite::Statement query(db, sql);
        query.bind(1, artist_id);
        return SqliteHelper::fetch_all<Track>(query);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::do_insert(SQLite::Database &db, const Track &track) {
    if (track.work_id.has_value() && !record_exists(db, "SELECT 1 FROM Work WHERE id = ?", *track.work_id)) {
        return tl::unexpected("Work not found.");
    }
    if (!record_exists(db, "SELECT 1 FROM Audio WHERE pcm_hash = ?", track.pcm_hash)) {
        SQLite::Statement fk_stmt(db, "PRAGMA foreign_keys");
        const bool fk_enabled = fk_stmt.executeStep() && fk_stmt.getColumn(0).getInt() != 0;
        fk_stmt.reset();
        if (fk_enabled) {
            return tl::unexpected("Audio not found.");
        }
    }
    SQLite::Statement query(db,
                            "INSERT INTO Track (id, work_id, pcm_hash, title, recording_year, "
                            "recording_month, recording_day, recording_location, duration, "
                            "isrc, musicbrainz_id, ytm_id, spotify_id) "
                            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)");
    query.bind(1, track.id);
    bind_optional(query, 2, track.work_id);
    query.bind(3, track.pcm_hash);
    bind_optional(query, 4, track.title);
    bind_optional(query, 5, track.recording_year);
    bind_optional(query, 6, track.recording_month);
    bind_optional(query, 7, track.recording_day);
    bind_optional(query, 8, track.recording_location);
    bind_optional(query, 9, track.duration);
    bind_optional(query, 10, track.isrc);
    bind_optional(query, 11, track.musicbrainz_id);
    bind_optional(query, 12, track.ytm_id);
    bind_optional(query, 13, track.spotify_id);
    const int inserted = query.exec();
    query.reset();
    if (inserted == 0) {
        return tl::unexpected("Failed to insert track.");
    }
    return {};
}

void SqliteTrackRepository::build_update(SqliteUpdateBuilder &builder, const TrackUpdate &data) const {
    if (data.clear_work_id) {
        builder.set_null("work_id");
    } else {
        builder.set("work_id", data.work_id);
    }
    if (data.clear_duration) {
        builder.set_null("duration");
    } else {
        builder.set("duration", data.duration);
    }
    builder.set("pcm_hash", data.pcm_hash)
        .set("title", data.title)
        .set("recording_year", data.recording_year)
        .set("recording_month", data.recording_month)
        .set("recording_day", data.recording_day)
        .set("recording_location", data.recording_location)
        .set("isrc", data.isrc)
        .set("musicbrainz_id", data.musicbrainz_id)
        .set("ytm_id", data.ytm_id)
        .set("spotify_id", data.spotify_id);
}

tl::expected<void, std::string> SqliteTrackRepository::add_artist(const TrackArtistParams &params) {
    if (params.position.has_value() && *params.position < 0) {
        return tl::unexpected("position must be >= 0.");
    }
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement check_track(db, "SELECT 1 FROM Track WHERE id = ?");
                check_track.bind(1, params.track_id);
                const bool exists = check_track.executeStep();
                check_track.reset();
                if (!exists) {
                    return tl::unexpected("Target Track not found.");
                }
            }

            {
                SQLite::Statement check_artist(db, "SELECT 1 FROM Artist WHERE id = ?");
                check_artist.bind(1, params.artist_id);
                const bool exists = check_artist.executeStep();
                check_artist.reset();
                if (!exists) {
                    return tl::unexpected("Target Artist not found.");
                }
            }

            {
                SQLite::Statement query(
                    db, "INSERT OR REPLACE INTO Track_Artist (track_id, artist_id, role, position) VALUES (?, ?, ?, ?)");
                query.bind(1, params.track_id);
                query.bind(2, params.artist_id);
                if (params.role) {
                    query.bind(3, ArtistRoleMapper::to_string(*params.role));
                } else {
                    query.bind(3);
                }
                if (params.position) {
                    query.bind(4, *params.position);
                } else {
                    query.bind(4);
                }
                const int affected = query.exec();
                query.reset();
                if (affected == 0) {
                    return tl::unexpected("Failed to add artist relation to Track.");
                }
            }

            return touch_entity(params.track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::remove_artist(
    const std::string &track_id, const std::string &artist_id) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement query(db, "DELETE FROM Track_Artist WHERE track_id = ? AND artist_id = ?");
                query.bind(1, track_id);
                query.bind(2, artist_id);
                const int affected = query.exec();
                query.reset();
                if (affected == 0) {
                    return tl::unexpected("Relation not found or already removed.");
                }
            }

            return touch_entity(track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::update_artist(const TrackArtistParams &params) {
    if (params.position.has_value() && *params.position < 0) {
        return tl::unexpected("position must be >= 0.");
    }
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement query(
                    db,
                    "UPDATE Track_Artist SET role = COALESCE(?, role), "
                    "position = COALESCE(?, position) WHERE track_id = ? AND "
                    "artist_id = ?");
                if (params.role) {
                    query.bind(1, ArtistRoleMapper::to_string(*params.role));
                } else {
                    query.bind(1);
                }
                if (params.position) {
                    query.bind(2, *params.position);
                } else {
                    query.bind(2);
                }
                query.bind(3, params.track_id);
                query.bind(4, params.artist_id);
                const int affected = query.exec();
                query.reset();
                if (affected == 0) {
                    return tl::unexpected("Relation not found. Cannot update.");
                }
            }

            return touch_entity(params.track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

namespace {

std::vector<TrackArtistCredit> fetch_track_artists_ordered(SQLite::Database &db,
                                                           const std::string &track_id) {
    const std::string sql =
        "SELECT ta.artist_id, a.name, COALESCE(ta.role, 'main') AS role, ta.position "
        "FROM Track_Artist ta "
        "JOIN Artist a ON a.id = ta.artist_id "
        "WHERE ta.track_id = ? "
        "ORDER BY " +
        track_artist_role_priority_sql("ta") +
        " ASC, "
        "  (ta.position IS NULL) ASC, "
        "  ta.position ASC, "
        "  a.name ASC, "
        "  ta.artist_id ASC";
    SQLite::Statement query(db, sql);
    query.bind(1, track_id);
    std::vector<TrackArtistCredit> result;
    while (query.executeStep()) {
        TrackArtistCredit credit;
        credit.artist_id = query.getColumn(0).getString();
        credit.name = query.getColumn(1).getString();
        credit.role = query.getColumn(2).getString();
        if (!query.getColumn(3).isNull()) {
            credit.position = query.getColumn(3).getInt();
        }
        result.push_back(std::move(credit));
    }
    query.reset();
    return result;
}

bool is_better_track_artist_credit(ArtistRole candidate_role,
                                   const std::optional<int> &candidate_pos,
                                   ArtistRole existing_role,
                                   const std::optional<int> &existing_pos) {
    const int cand_prio = ArtistRoleMapper::priority(candidate_role);
    const int exist_prio = ArtistRoleMapper::priority(existing_role);
    if (cand_prio != exist_prio) {
        return cand_prio < exist_prio;
    }
    if (candidate_pos.has_value() && !existing_pos.has_value()) {
        return true;
    }
    if (!candidate_pos.has_value() && existing_pos.has_value()) {
        return false;
    }
    if (candidate_pos.has_value() && existing_pos.has_value()) {
        return *candidate_pos < *existing_pos;
    }
    return false;
}

class ReadOnlyTransactionGuard {
  public:
    ReadOnlyTransactionGuard(SQLite::Database &db, bool already_in_tx)
        : m_db(db) {
        if (!already_in_tx) {
            m_db.exec("BEGIN DEFERRED;");
            m_active = true;
        }
    }

    ~ReadOnlyTransactionGuard() noexcept {
        if (m_active) {
            try {
                m_db.exec("ROLLBACK;");
            } catch (...) {
            }
        }
    }

    void end() {
        if (m_active) {
            m_db.exec("COMMIT;");
            m_active = false;
        }
    }

    ReadOnlyTransactionGuard(const ReadOnlyTransactionGuard &) = delete;
    ReadOnlyTransactionGuard &operator=(const ReadOnlyTransactionGuard &) = delete;

  private:
    SQLite::Database &m_db;
    bool m_active = false;
};

} // namespace

tl::expected<std::vector<TrackArtistCredit>, Error> SqliteTrackRepository::get_artists(
    const std::string &track_id) {
    if (track_id.find('\0') != std::string::npos ||
        !utils::is_valid_utf8(track_id) ||
        utils::trim_unicode_whitespace(track_id).empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "track_id must be valid non-empty UTF-8."});
    }
    try {
        auto &db = m_context.get_db();
        ReadOnlyTransactionGuard read_tx(db, m_context.is_in_transaction());
        {
            SQLite::Statement check_track(db, "SELECT 1 FROM Track WHERE id = ?");
            check_track.bind(1, track_id);
            const bool exists = check_track.executeStep();
            check_track.reset();
            if (!exists) {
                return tl::unexpected(Error{ErrorType::TrackNotFound, "Track not found: " + track_id});
            }
        }
        auto artists = fetch_track_artists_ordered(db, track_id);
        read_tx.end();
        return artists;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<std::vector<TrackArtistCredit>, Error> SqliteTrackRepository::set_artists(
    const std::string &track_id,
    const std::vector<SetTrackArtistInput> &artists) {
    if (track_id.find('\0') != std::string::npos ||
        !utils::is_valid_utf8(track_id) ||
        utils::trim_unicode_whitespace(track_id).empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "track_id must be valid non-empty UTF-8."});
    }
    for (const auto &entry : artists) {
        if (entry.position.has_value() && *entry.position < 0) {
            return tl::unexpected(Error{ErrorType::OutOfRange, "Track artist position must be >= 0."});
        }
        if (entry.artist_id.has_value() && entry.name.has_value()) {
            return tl::unexpected(Error{
                ErrorType::InvalidValue,
                "Artist reference must not specify both artist_id and name."});
        }
        if (!entry.artist_id.has_value() && !entry.name.has_value()) {
            return tl::unexpected(Error{
                ErrorType::MissingParameter,
                "Artist reference must specify either artist_id or name."});
        }
        if (entry.artist_id.has_value()) {
            if (entry.artist_id->find('\0') != std::string::npos ||
                !utils::is_valid_utf8(*entry.artist_id) ||
                utils::trim_unicode_whitespace(*entry.artist_id).empty()) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "artist_id must be valid non-empty UTF-8."});
            }
        }
        if (entry.name.has_value()) {
            if (entry.name->find('\0') != std::string::npos || !utils::is_valid_utf8(*entry.name)) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must be valid UTF-8 and must not contain NUL bytes."});
            }
            const std::string trimmed = utils::trim_unicode_whitespace(*entry.name);
            if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "Artist name must not be empty."});
            }
        }
    }
    try {
        return m_context.with_transaction([&]() -> tl::expected<std::vector<TrackArtistCredit>, Error> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement check_track(db, "SELECT 1 FROM Track WHERE id = ?");
                check_track.bind(1, track_id);
                const bool exists = check_track.executeStep();
                check_track.reset();
                if (!exists) {
                    return tl::unexpected(Error{ErrorType::TrackNotFound, "Track not found: " + track_id});
                }
            }

            struct ResolvedCredit {
                std::string artist_id;
                ArtistRole role;
                std::optional<int> position;
            };

            std::vector<ResolvedCredit> deduped;
            std::unordered_map<std::string, size_t> index_by_artist;

            for (const auto &entry : artists) {
                auto resolved = ArtistGovernanceService::resolve_or_create_artist(db, entry.artist_id, entry.name);
                if (!resolved) {
                    return tl::unexpected(resolved.error());
                }
                const std::string &aid = *resolved;
                auto it = index_by_artist.find(aid);
                if (it == index_by_artist.end()) {
                    index_by_artist.emplace(aid, deduped.size());
                    deduped.push_back(ResolvedCredit{aid, entry.role, entry.position});
                } else {
                    auto &existing = deduped[it->second];
                    if (is_better_track_artist_credit(entry.role, entry.position,
                                                      existing.role, existing.position)) {
                        existing.role = entry.role;
                        existing.position = entry.position;
                    }
                }
            }

            {
                SQLite::Statement del(db, "DELETE FROM Track_Artist WHERE track_id = ?");
                del.bind(1, track_id);
                del.exec();
                del.reset();
            }

            {
                SQLite::Statement ins(
                    db,
                    "INSERT INTO Track_Artist (track_id, artist_id, role, position) "
                    "VALUES (?, ?, ?, ?)");
                for (const auto &credit : deduped) {
                    ins.bind(1, track_id);
                    ins.bind(2, credit.artist_id);
                    ins.bind(3, ArtistRoleMapper::to_string(credit.role));
                    if (credit.position.has_value()) {
                        ins.bind(4, *credit.position);
                    } else {
                        ins.bind(4);
                    }
                    const int affected = ins.exec();
                    ins.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{
                            ErrorType::DatabaseError,
                            "Failed to insert Track_Artist row for track: " + track_id});
                    }
                }
            }

            if (auto touch_res = touch_entity(track_id); !touch_res) {
                return tl::unexpected(Error{ErrorType::DatabaseError, touch_res.error()});
            }

            return fetch_track_artists_ordered(db, track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }
}

tl::expected<void, std::string> SqliteTrackRepository::add_album(const TrackAlbumParams &params) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement check_track(db, "SELECT 1 FROM Track WHERE id = ?");
                check_track.bind(1, params.track_id);
                if (!check_track.executeStep()) {
                    check_track.reset();
                    return tl::unexpected("Target Track not found.");
                }
                check_track.reset();
            }

            {
                SQLite::Statement check_album(db, "SELECT 1 FROM Album WHERE id = ?");
                check_album.bind(1, params.album_id);
                if (!check_album.executeStep()) {
                    check_album.reset();
                    return tl::unexpected("Target Album not found.");
                }
                check_album.reset();
            }

            SQLite::Statement query(
                db, "INSERT OR REPLACE INTO Track_Album (track_id, album_id, position, disc_number) VALUES (?, ?, ?, ?)");
            query.bind(1, params.track_id);
            query.bind(2, params.album_id);
            if (params.position) {
                query.bind(3, *params.position);
            } else {
                query.bind(3);
            }
            if (params.disc_number) {
                query.bind(4, *params.disc_number);
            } else {
                query.bind(4);
            }
            const int affected = query.exec();
            query.reset();
            if (affected == 0) {
                return tl::unexpected("Failed to add album to track.");
            }

            return touch_entity(params.track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::remove_album(
    const std::string &track_id, const std::string &album_id) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            SQLite::Statement query(db, "DELETE FROM Track_Album WHERE track_id = ? AND album_id = ?");
            query.bind(1, track_id);
            query.bind(2, album_id);

            const int deleted = query.exec();
            query.reset();
            if (deleted == 0) {
                return tl::unexpected("Relation not found or already removed.");
            }

            return touch_entity(track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::remove_all_albums(const std::string &track_id) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            {
                SQLite::Statement check_track(db, "SELECT 1 FROM Track WHERE id = ?");
                check_track.bind(1, track_id);
                if (!check_track.executeStep()) {
                    check_track.reset();
                    return tl::unexpected("Target Track not found.");
                }
                check_track.reset();
            }

            SQLite::Statement query(db, "DELETE FROM Track_Album WHERE track_id = ?");
            query.bind(1, track_id);
            const int deleted = query.exec();
            query.reset();
            if (deleted > 0) {
                return touch_entity(track_id);
            }
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::update_album(const TrackAlbumParams &params) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();

            std::string sql = "UPDATE Track_Album SET ";
            std::vector<std::string> sets;
            if (params.position.has_value()) {
                sets.emplace_back("position = ?");
            }
            if (params.clear_disc_number || params.disc_number.has_value()) {
                sets.emplace_back("disc_number = ?");
            }
            if (sets.empty()) {
                return tl::unexpected("No fields provided to update.");
            }
            for (size_t i = 0; i < sets.size(); ++i) {
                if (i > 0) sql += ", ";
                sql += sets[i];
            }
            sql += " WHERE track_id = ? AND album_id = ?";
            SQLite::Statement query(db, sql);
            int bind_idx = 1;
            if (params.position.has_value()) {
                query.bind(bind_idx++, *params.position);
            }
            if (params.clear_disc_number) {
                query.bind(bind_idx++);
            } else if (params.disc_number.has_value()) {
                query.bind(bind_idx++, *params.disc_number);
            }
            query.bind(bind_idx++, params.track_id);
            query.bind(bind_idx, params.album_id);

            const int affected = query.exec();
            query.reset();
            if (affected == 0) {
                return tl::unexpected("Relation not found. Cannot update.");
            }

            return touch_entity(params.track_id);
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::optional<std::string>, std::string> SqliteTrackRepository::get_album_id_by_track(
    const std::string &track_id) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, "SELECT album_id FROM Track_Album WHERE track_id = ? LIMIT 1");
        query.bind(1, track_id);
        return SqliteHelper::fetch_one(query, [](SQLite::Statement &q) {
            return q.getColumn("album_id").getString();
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteTrackRepository::delete_track(const std::string &track_id) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();
            {
                SQLite::Statement del_track(db, "DELETE FROM Track WHERE id = ?");
                del_track.bind(1, track_id);
                const int affected = del_track.exec();
                del_track.reset();
                if (affected == 0) {
                    return tl::unexpected("Track not found.");
                }
            }
            {
                SQLite::Statement del_entity(
                    db, "DELETE FROM Entity WHERE id = ? AND entity_type = 'track'");
                del_entity.bind(1, track_id);
                const int affected = del_entity.exec();
                del_entity.reset();
                if (affected == 0) {
                    return tl::unexpected("Track not found.");
                }
            }
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
