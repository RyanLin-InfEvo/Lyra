// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <vector>

#include "../../../utils/sqlite_mappers.h"
#include "sqlite_asset_repository.h"

namespace lyra {

SqliteAssetRepository::SqliteAssetRepository(IDatabaseContext &context)
    : m_context(context) {}

tl::expected<void, std::string> SqliteAssetRepository::insert(const Asset &asset) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        SQLite::Statement query(db,
                                "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size, created_at) "
                                "VALUES (?, ?, ?, ?, datetime('now'))");
        query.bind(1, asset.file_hash);
        if (asset.mime_type.empty()) {
            query.bind(2);
        } else {
            query.bind(2, asset.mime_type);
        }
        if (asset.asset_type.empty()) {
            query.bind(3);
        } else {
            query.bind(3, asset.asset_type);
        }
        query.bind(4, asset.file_size);

        query.exec();
        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<void, std::string> SqliteAssetRepository::insert_if_absent(const Asset &asset) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();
            SQLite::Statement query(
                db,
                "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size, created_at) "
                "VALUES (?, ?, ?, ?, datetime('now')) "
                "ON CONFLICT(file_hash) DO NOTHING");
            query.bind(1, asset.file_hash);
            if (asset.mime_type.empty()) {
                query.bind(2);
            } else {
                query.bind(2, asset.mime_type);
            }
            if (asset.asset_type.empty()) {
                query.bind(3);
            } else {
                query.bind(3, asset.asset_type);
            }
            query.bind(4, asset.file_size);
            query.exec();
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteAssetRepository::update(const AssetUpdate &data) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        std::string sql = "UPDATE Asset SET ";
        std::vector<std::string> fields;
        if (data.mime_type) fields.emplace_back("mime_type = ?");
        if (data.asset_type) fields.emplace_back("asset_type = ?");
        if (data.file_size) fields.emplace_back("file_size = ?");
        if (data.created_at) fields.emplace_back("created_at = ?");

        if (fields.empty()) return {};

        for (size_t i = 0; i < fields.size(); ++i) {
            sql += fields[i];
            if (i < fields.size() - 1) sql += ", ";
        }
        sql += " WHERE file_hash = ?";

        SQLite::Statement query(db, sql);
        int bind_idx = 1;
        if (data.mime_type) {
            if (data.mime_type->empty()) {
                query.bind(bind_idx++);
            } else {
                query.bind(bind_idx++, *data.mime_type);
            }
        }
        if (data.asset_type) {
            if (data.asset_type->empty()) {
                query.bind(bind_idx++);
            } else {
                query.bind(bind_idx++, *data.asset_type);
            }
        }
        if (data.file_size) query.bind(bind_idx++, *data.file_size);
        if (data.created_at) query.bind(bind_idx++, *data.created_at);
        query.bind(bind_idx, data.file_hash);

        if (query.exec() == 0)
            return tl::unexpected("Asset not found.");

        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<Asset, std::string> SqliteAssetRepository::get(const std::string &file_hash) {
    try {
        auto &db = m_context.get_db();

        SQLite::Statement query(
            db,
            std::string(SqliteMappers::kAssetSelectWithRefCount) + "FROM Asset a WHERE a.file_hash = ?");
        query.bind(1, file_hash);

        if (auto asset = SqliteHelper::fetch_one(query, SqliteMappers::map_asset);
            asset) {
            return *asset;
        }
        return tl::unexpected("Asset not found.");
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<bool, std::string> SqliteAssetRepository::exists(const std::string &file_hash) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, "SELECT 1 FROM Asset WHERE file_hash = ?");
        query.bind(1, file_hash);
        bool found = query.executeStep();
        query.reset();
        return found;
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<PaginatedResult<Asset>, std::string> SqliteAssetRepository::list(
    int offset, int limit, const std::optional<std::string> &search) {
    try {
        auto &db = m_context.get_db();
        std::string count_sql = "SELECT COUNT(*) FROM Asset a";
        std::string select_sql = std::string(SqliteMappers::kAssetSelectWithRefCount) + "FROM Asset a";

        if (search.has_value()) {
            constexpr const char *kWhereClause =
                R"( WHERE a.asset_type LIKE ? ESCAPE '\' OR a.mime_type LIKE ? ESCAPE '\' )";
            count_sql += kWhereClause;
            select_sql += kWhereClause;
        }

        select_sql += " ORDER BY a.file_hash ASC LIMIT ? OFFSET ?";

        int total = 0;
        {
            SQLite::Statement count_query(db, count_sql);
            if (search.has_value()) {
                std::string query_param = "%" + SqliteHelper::escape_like(search.value(), '\\') + "%";
                count_query.bind(1, query_param);
                count_query.bind(2, query_param);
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
            select_query.bind(bind_idx++, query_param);
        }
        select_query.bind(bind_idx++, limit);
        select_query.bind(bind_idx++, offset);

        std::vector<Asset> items = SqliteHelper::fetch_all(select_query, SqliteMappers::map_asset, limit);

        return PaginatedResult<Asset>{
            .items = std::move(items),
            .total = total,
            .offset = offset,
            .limit = limit};
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteAssetRepository::insert_asset_with_audio(const Asset &asset, const Audio &audio) {
    try {
        auto transaction = m_context.begin_transaction();
        auto &db = m_context.get_db();

        // 1. Insert into Asset (INSERT OR IGNORE)
        {
            SQLite::Statement query(db,
                                    "INSERT OR IGNORE INTO Asset (file_hash, mime_type, asset_type, file_size, created_at) "
                                    "VALUES (?, ?, ?, ?, datetime('now'))");
            query.bind(1, asset.file_hash);
            if (asset.mime_type.empty()) {
                query.bind(2);
            } else {
                query.bind(2, asset.mime_type);
            }
            if (asset.asset_type.empty()) {
                query.bind(3);
            } else {
                query.bind(3, asset.asset_type);
            }
            query.bind(4, asset.file_size);
            query.exec();
        }

        // 2. Insert into Audio (INSERT OR IGNORE)
        {
            SQLite::Statement query(db,
                                    "INSERT OR IGNORE INTO Audio (pcm_hash, parent_hash, quality_score, bit_depth, sample_rate, channels, duration, integrated_loudness, true_peak) "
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
        }

        // 3. Insert into Audio_Asset (INSERT OR IGNORE)
        {
            SQLite::Statement query(db,
                                    "INSERT OR IGNORE INTO Audio_Asset (pcm_hash, file_hash) "
                                    "VALUES (?, ?)");
            query.bind(1, audio.pcm_hash);
            query.bind(2, asset.file_hash);
            query.exec();
        }

        transaction->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
    return {};
}

tl::expected<std::vector<std::string>, std::string> SqliteAssetRepository::get_assets_by_audio(const std::string &pcm_hash) {
    // Get the file_hash by given pcm_hash
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, "SELECT file_hash FROM Audio_Asset WHERE pcm_hash = ?");
        query.bind(1, pcm_hash);

        return SqliteHelper::fetch_all(query, [](SQLite::Statement &q) {
            return q.getColumn("file_hash").getString();
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<Asset>, std::string> SqliteAssetRepository::get_assets_by_pcm(const std::string &pcm_hash) {
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(
            db,
            std::string(SqliteMappers::kAssetSelectWithRefCount) +
                "FROM Audio_Asset aa_filter JOIN Asset a ON aa_filter.file_hash = a.file_hash "
                "WHERE aa_filter.pcm_hash = ?");
        query.bind(1, pcm_hash);

        return SqliteHelper::fetch_all(query, SqliteMappers::map_asset);
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<std::vector<std::string>, std::string> SqliteAssetRepository::get_audio_by_asset(const std::string &file_hash) {
    // Get the pcm_hash by given file_hash
    try {
        auto &db = m_context.get_db();
        SQLite::Statement query(db, "SELECT pcm_hash FROM Audio_Asset WHERE file_hash = ?");
        query.bind(1, file_hash);

        return SqliteHelper::fetch_all(query, [](SQLite::Statement &q) {
            return q.getColumn("pcm_hash").getString();
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

tl::expected<void, std::string> SqliteAssetRepository::delete_asset(const std::string &file_hash) {
    try {
        return m_context.with_transaction([&]() -> tl::expected<void, std::string> {
            auto &db = m_context.get_db();
            {
                SQLite::Statement check_stmt(db, "SELECT 1 FROM Asset WHERE file_hash = ?");
                check_stmt.bind(1, file_hash);
                const bool exists = check_stmt.executeStep();
                check_stmt.reset();
                if (!exists) {
                    return tl::unexpected("Asset not found.");
                }
            }
            {
                SQLite::Statement img_ref(db, "SELECT 1 FROM Image WHERE file_hash = ? LIMIT 1");
                img_ref.bind(1, file_hash);
                const bool has_img = img_ref.executeStep();
                img_ref.reset();
                if (has_img) {
                    return tl::unexpected("Asset conflict: asset is referenced by an image record.");
                }
            }
            {
                SQLite::Statement txt_ref(db, "SELECT 1 FROM Text WHERE file_hash = ? LIMIT 1");
                txt_ref.bind(1, file_hash);
                const bool has_txt = txt_ref.executeStep();
                txt_ref.reset();
                if (has_txt) {
                    return tl::unexpected("Asset conflict: asset is referenced by a text record.");
                }
            }
            {
                SQLite::Statement sole_ref(
                    db,
                    "SELECT aa.pcm_hash "
                    "FROM Audio_Asset aa "
                    "WHERE aa.file_hash = ? "
                    "  AND (SELECT COUNT(*) FROM Audio_Asset aa2 WHERE aa2.pcm_hash = aa.pcm_hash) <= 1 "
                    "LIMIT 1");
                sole_ref.bind(1, file_hash);
                if (sole_ref.executeStep()) {
                    const std::string pcm_hash = sole_ref.getColumn(0).getString();
                    sole_ref.reset();
                    return tl::unexpected(
                        "Asset conflict: asset is the sole remaining physical container backing audio stream '" +
                        pcm_hash + "'.");
                }
                sole_ref.reset();
            }
            {
                SQLite::Statement del_stmt(db, "DELETE FROM Asset WHERE file_hash = ?");
                del_stmt.bind(1, file_hash);
                const int affected = del_stmt.exec();
                del_stmt.reset();
                if (affected == 0) {
                    return tl::unexpected("Asset not found.");
                }
            }
            return {};
        });
    } catch (const std::exception &e) {
        return tl::unexpected(e.what());
    }
}

} // namespace lyra
