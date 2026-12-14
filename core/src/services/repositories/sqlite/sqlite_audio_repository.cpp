// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <iostream>
#include <sqlite3.h>
#include <string_view>
#include <utility>
#include <vector>

#include "../../../utils/sqlite_mappers.h"
#include "sqlite_audio_repository.h"

namespace lyra {

namespace {

std::string trim_whitespace(std::string_view raw) {
    const size_t start = raw.find_first_not_of(" \t\r\n");
    if (start == std::string_view::npos) {
        return {};
    }
    const size_t end = raw.find_last_not_of(" \t\r\n");
    return std::string(raw.substr(start, end - start + 1));
}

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
        if (!parent_stmt.executeStep()) {
            parent_stmt.reset();
            SQLite::Statement fk_stmt(db, "PRAGMA foreign_keys");
            const bool fk_enabled = fk_stmt.executeStep() && fk_stmt.getColumn(0).getInt() != 0;
            fk_stmt.reset();
            if (fk_enabled) {
                return tl::unexpected("Parent Audio not found: " + parent_hash);
            }
        } else {
            if (!parent_stmt.isColumnNull(0) && !parent_stmt.getColumn(0).getString().empty()) {
                parent_stmt.reset();
                return tl::unexpected(
                    "Star topology violation: parent Audio is already a derived version.");
            }
            parent_stmt.reset();
        }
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
        const std::string pcm_hash = trim_whitespace(audio.pcm_hash);
        const std::string parent_hash = trim_whitespace(audio.parent_hash);

        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        if (!parent_hash.empty()) {
            if (auto star_res = validate_star_topology(db, pcm_hash, parent_hash);
                !star_res) {
                return star_res;
            }
        }

        SQLite::Statement query(db,
                                "INSERT INTO Audio (pcm_hash, parent_hash, quality_score, bit_depth, sample_rate, channels, duration, integrated_loudness, true_peak) "
                                "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)");
        query.bind(1, pcm_hash);
        if (parent_hash.empty()) {
            query.bind(2);
        } else {
            query.bind(2, parent_hash);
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
        const std::string pcm_hash = trim_whitespace(data.pcm_hash);
        std::optional<std::string> normalized_parent;
        if (data.parent_hash.has_value()) {
            normalized_parent = trim_whitespace(*data.parent_hash);
        }

        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        std::string current_parent;
        {
            SQLite::Statement exists_stmt(db, "SELECT parent_hash FROM Audio WHERE pcm_hash = ? LIMIT 1");
            exists_stmt.bind(1, pcm_hash);
            if (!exists_stmt.executeStep()) {
                exists_stmt.reset();
                return tl::unexpected("Audio not found.");
            }
            if (!exists_stmt.isColumnNull(0)) {
                current_parent = trim_whitespace(exists_stmt.getColumn(0).getString());
            }
            exists_stmt.reset();
        }

        if (normalized_parent.has_value() && !normalized_parent->empty()) {
            if (auto star_res = validate_star_topology(db, pcm_hash, *normalized_parent);
                !star_res) {
                return star_res;
            }
            if (*normalized_parent != current_parent) {
                if (!current_parent.empty()) {
                    return tl::unexpected(
                        "Audio conflict: Audio stream already belongs to another family. Detach it first.");
                }
                SQLite::Statement track_stmt(db, "SELECT 1 FROM Track WHERE pcm_hash = ? LIMIT 1");
                track_stmt.bind(1, pcm_hash);
                const bool referenced_by_track = track_stmt.executeStep();
                track_stmt.reset();
                if (referenced_by_track) {
                    return tl::unexpected(
                        "Audio conflict: Audio stream is currently referenced by another track and cannot be linked as a derived version.");
                }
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
        if (normalized_parent) {
            if (normalized_parent->empty()) {
                query.bind(bind_idx++);
            } else {
                query.bind(bind_idx++, *normalized_parent);
            }
        }
        if (data.quality_score) query.bind(bind_idx++, *data.quality_score);
        if (data.bit_depth) query.bind(bind_idx++, *data.bit_depth);
        if (data.sample_rate) query.bind(bind_idx++, *data.sample_rate);
        if (data.channels) query.bind(bind_idx++, *data.channels);
        if (data.duration) query.bind(bind_idx++, *data.duration);
        if (data.integrated_loudness) query.bind(bind_idx++, *data.integrated_loudness);
        if (data.true_peak) query.bind(bind_idx++, *data.true_peak);
        query.bind(bind_idx, pcm_hash);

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

tl::expected<SetFamilyRootResult, std::string> SqliteAudioRepository::set_family_root(
    const std::string &new_root_hash) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        auto finish = [&](std::string previous_root)
            -> tl::expected<SetFamilyRootResult, std::string> {
            auto versions_res = get_related_versions(new_root_hash);
            if (!versions_res) {
                return tl::unexpected(versions_res.error());
            }
            transaction->commit();
            return SetFamilyRootResult{
                .previous_root_pcm_hash = std::move(previous_root),
                .versions = std::move(versions_res.value()),
            };
        };

        std::string old_root;
        {
            SQLite::Statement query(db, "SELECT parent_hash FROM Audio WHERE pcm_hash = ?");
            query.bind(1, new_root_hash);
            if (!query.executeStep()) {
                query.reset();
                return tl::unexpected("Audio not found.");
            }
            if (!query.isColumnNull(0)) {
                old_root = query.getColumn(0).getString();
            }
            query.reset();
        }

        if (old_root.empty()) {
            return finish(std::string{});
        }

        if (old_root == new_root_hash) {
            SQLite::Statement clear_self(db, "UPDATE Audio SET parent_hash = NULL WHERE pcm_hash = ?");
            clear_self.bind(1, new_root_hash);
            const int affected = clear_self.exec();
            clear_self.reset();
            if (affected == 0) {
                return tl::unexpected("Audio not found.");
            }
            return finish(std::string{});
        }

        bool old_root_exists = false;
        {
            SQLite::Statement check_stmt(db, "SELECT 1 FROM Audio WHERE pcm_hash = ? LIMIT 1");
            check_stmt.bind(1, old_root);
            old_root_exists = check_stmt.executeStep();
            check_stmt.reset();
        }

        if (!old_root_exists) {
            SQLite::Statement heal_stmt(db, "UPDATE Audio SET parent_hash = NULL WHERE pcm_hash = ?");
            heal_stmt.bind(1, new_root_hash);
            const int affected = heal_stmt.exec();
            heal_stmt.reset();
            if (affected == 0) {
                return tl::unexpected("Audio not found.");
            }
            SQLite::Statement heal_siblings(
                db, "UPDATE Audio SET parent_hash = NULL WHERE parent_hash = ? AND pcm_hash != ?");
            heal_siblings.bind(1, old_root);
            heal_siblings.bind(2, new_root_hash);
            (void)heal_siblings.exec();
            heal_siblings.reset();
            return finish(std::string{});
        }

        std::vector<std::string> members;
        {
            SQLite::Statement sibling_stmt(
                db,
                "SELECT pcm_hash FROM Audio WHERE parent_hash = ? AND pcm_hash != ? "
                "ORDER BY pcm_hash ASC");
            sibling_stmt.bind(1, old_root);
            sibling_stmt.bind(2, new_root_hash);
            while (sibling_stmt.executeStep()) {
                members.push_back(sibling_stmt.getColumn(0).getString());
            }
            sibling_stmt.reset();
        }
        members.push_back(old_root);

        // Detach all current children first so trg_Audio_star_update never observes depth > 1.
        {
            SQLite::Statement detach_stmt(db, "UPDATE Audio SET parent_hash = NULL WHERE parent_hash = ?");
            detach_stmt.bind(1, old_root);
            detach_stmt.exec();
            detach_stmt.reset();
        }

        {
            SQLite::Statement attach_stmt(db, "UPDATE Audio SET parent_hash = ? WHERE pcm_hash = ?");
            for (const auto &member : members) {
                attach_stmt.bind(1, new_root_hash);
                attach_stmt.bind(2, member);
                const int affected = attach_stmt.exec();
                attach_stmt.reset();
                attach_stmt.clearBindings();
                if (affected == 0) {
                    return tl::unexpected("Audio not found.");
                }
            }
        }

        return finish(std::move(old_root));
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteAudioRepository::delete_audio(const std::string &pcm_hash) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();
            {
                SQLite::Statement check_stmt(db, "SELECT 1 FROM Audio WHERE pcm_hash = ?");
                check_stmt.bind(1, pcm_hash);
                const bool exists = check_stmt.executeStep();
                check_stmt.reset();
                if (!exists) {
                    return tl::unexpected("Audio not found.");
                }
            }
            {
                SQLite::Statement track_ref(db, "SELECT COUNT(*) FROM Track WHERE pcm_hash = ?");
                track_ref.bind(1, pcm_hash);
                int64_t count = 0;
                if (track_ref.executeStep()) {
                    count = track_ref.getColumn(0).getInt64();
                }
                track_ref.reset();
                if (count > 0) {
                    return tl::unexpected(
                        "Audio conflict: audio stream is still referenced by " +
                        std::to_string(count) + " track(s).");
                }
            }
            {
                SQLite::Statement child_ref(db, "SELECT COUNT(*) FROM Audio WHERE parent_hash = ?");
                child_ref.bind(1, pcm_hash);
                int64_t count = 0;
                if (child_ref.executeStep()) {
                    count = child_ref.getColumn(0).getInt64();
                }
                child_ref.reset();
                if (count > 0) {
                    return tl::unexpected(
                        "Audio conflict: audio stream is the parent root of " +
                        std::to_string(count) +
                        " child version(s). Promote another root or detach children first.");
                }
            }
            {
                SQLite::Statement del_stmt(db, "DELETE FROM Audio WHERE pcm_hash = ?");
                del_stmt.bind(1, pcm_hash);
                const int affected = del_stmt.exec();
                del_stmt.reset();
                if (affected == 0) {
                    return tl::unexpected("Audio not found.");
                }
            }
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
