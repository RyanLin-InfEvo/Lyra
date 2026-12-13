// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <iostream>
#include <sqlite3.h>
#include <vector>

#include "../../../utils/sqlite_mappers.h"
#include "sqlite_audio_repository.h"

namespace lyra {

namespace {

tl::expected<void, std::string> validate_star_topology(
    SQLite::Database &db,
    const std::string &pcm_hash,
    const std::string &parent_hash) {
    if (parent_hash.empty()) {
        return {};
    }
    if (parent_hash == pcm_hash) {
        return tl::unexpected("Star topology violation: Audio cannot be its own parent.");
    }

    {
        SQLite::Statement parent_stmt(db, "SELECT parent_hash FROM Audio WHERE pcm_hash = ?");
        parent_stmt.bind(1, parent_hash);
        if (parent_stmt.executeStep()) {
            if (!parent_stmt.isColumnNull(0) && !parent_stmt.getColumn(0).getString().empty()) {
                parent_stmt.reset();
                return tl::unexpected(
                    "Star topology violation: parent Audio is already a derived version.");
            }
        }
        parent_stmt.reset();
    }

    {
        SQLite::Statement child_stmt(db, "SELECT 1 FROM Audio WHERE parent_hash = ? LIMIT 1");
        child_stmt.bind(1, pcm_hash);
        if (child_stmt.executeStep()) {
            child_stmt.reset();
            return tl::unexpected(
                "Star topology violation: Audio with existing children cannot become a child.");
        }
        child_stmt.reset();
    }

    return {};
}

} // namespace

SqliteAudioRepository::SqliteAudioRepository(IDatabaseContext &context)
    : m_context(context) {}

tl::expected<void, std::string> SqliteAudioRepository::insert(const Audio &audio) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        if (!audio.parent_hash.empty()) {
            if (auto star_res = validate_star_topology(db, audio.pcm_hash, audio.parent_hash);
                !star_res) {
                return star_res;
            }
        }

        SQLite::Statement query(db,
                                "INSERT INTO Audio (pcm_hash, parent_hash, quality_score, bit_depth, sample_rate, channels, duration, integrated_loudness, true_peak) "
                                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)");
        query.bind(1, audio.pcm_hash);
        if (audio.parent_hash.empty()) {
            query.bind(2);
        } else {
            query.bind(2, audio.parent_hash);
        }
        query.bind(3, audio.quality_score);
        query.bind(4, audio.bit_depth);
        query.bind(5, audio.sample_rate);
        query.bind(6, audio.channels);
        query.bind(7, audio.duration);
        query.bind(8, audio.integrated_loudness);
        query.bind(9, audio.true_peak);

        query.exec();
        query.reset();
        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<void, std::string> SqliteAudioRepository::update(const AudioUpdate &data) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        if (data.parent_hash.has_value() && !data.parent_hash->empty()) {
            if (auto star_res = validate_star_topology(db, data.pcm_hash, *data.parent_hash);
                !star_res) {
                return star_res;
            }
        }

        std::string sql = "UPDATE Audio SET ";
        std::vector<std::string> fields;
        if (data.parent_hash) fields.emplace_back("parent_hash = ?");
        if (data.quality_score) fields.emplace_back("quality_score = ?");
        if (data.bit_depth) fields.emplace_back("bit_depth = ?");
        if (data.sample_rate) fields.emplace_back("sample_rate = ?");
        if (data.channels) fields.emplace_back("channels = ?");
        if (data.duration) fields.emplace_back("duration = ?");
        if (data.integrated_loudness) fields.emplace_back("integrated_loudness = ?");
        if (data.true_peak) fields.emplace_back("true_peak = ?");

        if (fields.empty()) return {};

        for (size_t i = 0; i < fields.size(); ++i) {
            sql += fields[i];
            if (i < fields.size() - 1) sql += ", ";
        }
        sql += " WHERE pcm_hash = ?";

        SQLite::Statement query(db, sql);
        int bind_idx = 1;
        if (data.parent_hash) {
            if (data.parent_hash->empty()) {
                query.bind(bind_idx++);
            } else {
                query.bind(bind_idx++, *data.parent_hash);
            }
        }
        if (data.quality_score) query.bind(bind_idx++, *data.quality_score);
        if (data.bit_depth) query.bind(bind_idx++, *data.bit_depth);
        if (data.sample_rate) query.bind(bind_idx++, *data.sample_rate);
        if (data.channels) query.bind(bind_idx++, *data.channels);
        if (data.duration) query.bind(bind_idx++, *data.duration);
        if (data.integrated_loudness) query.bind(bind_idx++, *data.integrated_loudness);
        if (data.true_peak) query.bind(bind_idx++, *data.true_peak);
        query.bind(bind_idx, data.pcm_hash);

        const int affected = query.exec();
        query.reset();
        if (affected == 0) return tl::unexpected("Audio not found.");

        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<Audio, std::string> SqliteAudioRepository::get(const std::string &pcm_hash) {
    try {
        auto &db = m_context.get_db();

        SQLite::Statement query(db, "SELECT * FROM Audio WHERE pcm_hash = ?");
        query.bind(1, pcm_hash);

        if (auto audio = SqliteHelper::fetch_one(query, SqliteMappers::map_audio);
            audio) {
            SQLite::Statement asset_query(
                db,
                std::string(SqliteMappers::kAssetSelectWithRefCount) +
                    "FROM Audio_Asset aa_filter JOIN Asset a ON aa_filter.file_hash = a.file_hash "
                    "WHERE aa_filter.pcm_hash = ? "
                    "ORDER BY a.file_hash ASC");
            asset_query.bind(1, pcm_hash);

            audio->assets = SqliteHelper::fetch_all(asset_query, SqliteMappers::map_asset);
            return *audio;
        }
        return tl::unexpected("Audio not found.");
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<PaginatedResult<Audio>, std::string> SqliteAudioRepository::list(
    int offset, int limit, const std::optional<std::string> &search) {
    try {
        auto &db = m_context.get_db();
        std::string count_sql = "SELECT COUNT(*) FROM Audio";
        std::string select_sql = "SELECT * FROM Audio";

        if (search.has_value()) {
            count_sql += R"( WHERE parent_hash LIKE ? ESCAPE '\' )";
            select_sql += R"( WHERE parent_hash LIKE ? ESCAPE '\' )";
        }

        select_sql += " ORDER BY pcm_hash ASC LIMIT ? OFFSET ?";

        int total = 0;
        {
            SQLite::Statement count_query(db, count_sql);
            if (search.has_value()) {
                std::string query_param = "%" + SqliteHelper::escape_like(search.value(), '\\') + "%";
                count_query.bind(1, query_param);
            }
            if (!count_query.executeStep()) {
                return tl::unexpected("Failed to get total count.");
            }
            total = count_query.getColumn(0).getInt();
        }

        SQLite::Statement select_query(db, select_sql);
        int bind_idx = 1;
        if (search.has_value()) {
            std::string query_param = "%" + SqliteHelper::escape_like(search.value(), '\\') + "%";
            select_query.bind(bind_idx++, query_param);
        }
        select_query.bind(bind_idx++, limit);
        select_query.bind(bind_idx++, offset);

        std::vector<Audio> items = SqliteHelper::fetch_all(select_query, SqliteMappers::map_audio, limit);

        return PaginatedResult<Audio>{
            .items = std::move(items),
            .total = total,
            .offset = offset,
            .limit = limit,
        };
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Audio>, std::string> SqliteAudioRepository::get_related_versions(
    const std::string &pcm_hash) {
    try {
        auto &db = m_context.get_db();

        std::string parent_hash;
        bool has_parent = false;
        {
            SQLite::Statement p_query(db, "SELECT parent_hash FROM Audio WHERE pcm_hash = ?");
            p_query.bind(1, pcm_hash);
            if (!p_query.executeStep()) {
                p_query.reset();
                return tl::unexpected("Audio not found.");
            }
            if (!p_query.isColumnNull(0)) {
                parent_hash = p_query.getColumn(0).getString();
                if (!parent_hash.empty()) {
                    has_parent = true;
                }
            }
            p_query.reset();
        }

        std::string root_hash = pcm_hash;
        if (has_parent) {
            bool parent_exists = false;
            {
                SQLite::Statement check_parent(db, "SELECT 1 FROM Audio WHERE pcm_hash = ?");
                check_parent.bind(1, parent_hash);
                if (check_parent.executeStep()) {
                    parent_exists = true;
                }
                check_parent.reset();
            }

            if (parent_exists) {
                root_hash = parent_hash;
            } else {
                std::cerr << "[Warning] Dangling parent_hash detected: Audio '" << pcm_hash
                          << "' references non-existent parent '" << parent_hash
                          << "'. Auto-healing database record..." << std::endl;
                auto transaction = m_context.begin_transaction();
                SQLite::Statement heal_stmt(db, "UPDATE Audio SET parent_hash = NULL WHERE parent_hash = ?");
                heal_stmt.bind(1, parent_hash);
                heal_stmt.exec();
                heal_stmt.reset();
                transaction->commit();
                root_hash = pcm_hash;
            }
        }

        std::vector<std::string> hashes;
        {
            SQLite::Statement family_query(
                db,
                "SELECT pcm_hash FROM Audio WHERE pcm_hash = ? OR parent_hash = ? "
                "ORDER BY CASE WHEN pcm_hash = ? THEN 0 ELSE 1 END ASC, pcm_hash ASC");
            family_query.bind(1, root_hash);
            family_query.bind(2, root_hash);
            family_query.bind(3, root_hash);

            while (family_query.executeStep()) {
                hashes.push_back(family_query.getColumn(0).getString());
            }
            family_query.reset();
        }

        std::vector<Audio> results;
        results.reserve(hashes.size());
        for (const auto &h : hashes) {
            auto audio_res = get(h);
            if (audio_res) {
                results.push_back(std::move(audio_res.value()));
            } else if (audio_res.error() != "Audio not found.") {
                return tl::unexpected(audio_res.error());
            }
        }

        if (results.empty()) {
            return tl::unexpected("Audio not found.");
        }

        return results;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
