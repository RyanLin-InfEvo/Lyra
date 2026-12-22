// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <cassert>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "services/database_context.h"
#include "services/database_maintenance_service.h"

namespace fs = std::filesystem;
using namespace lyra;

namespace {

void test_static_whitelist_and_sqli_defense() {
    const fs::path dir = fs::temp_directory_path() / "lyra_db_maint_sqli_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    DatabaseMaintenanceService svc(db_ctx, db_path);

    // All 21 schema tables must be whitelisted and browsable
    assert(DatabaseMaintenanceService::kAllowedTables.size() == 21);
    int junction_count = 0;
    for (const auto &spec : DatabaseMaintenanceService::kAllowedTables) {
        assert(DatabaseMaintenanceService::find_allowed_table(spec.name) != nullptr);
        if (spec.is_junction) {
            junction_count++;
        }
        auto res = svc.browse_table(spec.name, 0, 10, std::nullopt);
        assert(res.has_value());
        assert(res->table == spec.name);
        assert(!res->columns.empty());
    }
    assert(junction_count == 7);

    // SQL injection & invalid table names must be rejected with InvalidValue
    const std::vector<std::string> bad_tables = {
        "Track; DROP TABLE Track--",
        "Track' OR '1'='1",
        "Asset UNION SELECT * FROM sqlite_master",
        "sqlite_master",
        "sqlite_schema",
        "track",
        "ARTIST",
        "",
        "NonExistentTable",
    };
    for (const auto &bad : bad_tables) {
        auto res = svc.browse_table(bad, 0, 50, std::nullopt);
        assert(!res.has_value());
        assert(res.error().type == ErrorType::InvalidValue);
    }

    // Out-of-range pagination bounds
    {
        auto r1 = svc.browse_table("Track", -1, 50, std::nullopt);
        assert(!r1.has_value() && r1.error().type == ErrorType::OutOfRange);

        auto r2 = svc.browse_table("Track", 0, 0, std::nullopt);
        assert(!r2.has_value() && r2.error().type == ErrorType::OutOfRange);

        auto r3 = svc.browse_table("Track", 0, 1001, std::nullopt);
        assert(!r3.has_value() && r3.error().type == ErrorType::OutOfRange);

        auto r4 = svc.browse_table("Track", 0, 1000, std::nullopt);
        assert(r4.has_value());
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_static_whitelist_and_sqli_defense\n";
}

void test_browse_pagination_search_and_like_escaping() {
    const fs::path dir = fs::temp_directory_path() / "lyra_db_maint_browse_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    DatabaseMaintenanceService svc(db_ctx, db_path);

    // Seed 3 artists including LIKE special chars (% and _)
    const std::vector<std::pair<std::string, std::string>> artists = {
        {"00000000-0000-4000-8000-000000000001", "100% Pure Mozart"},
        {"00000000-0000-4000-8000-000000000002", "Bach_Baroque"},
        {"00000000-0000-4000-8000-000000000003", "BachXBaroque"},
    };
    for (const auto &[id, name] : artists) {
        SQLite::Statement e(db, "INSERT INTO Entity (id, entity_type) VALUES (?, 'artist')");
        e.bind(1, id);
        e.exec();
        e.reset();

        SQLite::Statement a(db, "INSERT INTO Artist (id, name) VALUES (?, ?)");
        a.bind(1, id);
        a.bind(2, name);
        a.exec();
        a.reset();
    }

    // Pagination
    {
        auto page1 = svc.browse_table("Artist", 0, 2, std::nullopt);
        assert(page1.has_value());
        assert(page1->table_total == 3);
        assert(page1->total == 3);
        assert(page1->rows.size() == 2);
        assert(page1->rows[0]["name"] == "100% Pure Mozart");
        assert(page1->rows[1]["name"] == "Bach_Baroque");

        auto page2 = svc.browse_table("Artist", 2, 2, std::nullopt);
        assert(page2.has_value());
        assert(page2->rows.size() == 1);
        assert(page2->rows[0]["name"] == "BachXBaroque");
    }

    // LIKE special character escaping ('_' must NOT match 'X', '%' must match literal '%')
    {
        auto res_underscore = svc.browse_table("Artist", 0, 50, std::string("Bach_"));
        assert(res_underscore.has_value());
        assert(res_underscore->table_total == 3);
        assert(res_underscore->total == 1);
        assert(res_underscore->rows.size() == 1);
        assert(res_underscore->rows[0]["name"] == "Bach_Baroque");

        auto res_percent = svc.browse_table("Artist", 0, 50, std::string("100%"));
        assert(res_percent.has_value());
        assert(res_percent->total == 1);
        assert(res_percent->rows[0]["name"] == "100% Pure Mozart");
    }

    // Non-empty Artist_Alias browse: verify column serialization, pagination, and search
    {
        db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) VALUES "
                "('alias-1', '00000000-0000-4000-8000-000000000001', 'W. A. Mozart', 'w. a. mozart', 'manual'),"
                "('alias-2', '00000000-0000-4000-8000-000000000002', 'J. S. Bach', 'j. s. bach', 'merge'),"
                "('alias-3', '00000000-0000-4000-8000-000000000002', 'Bach_Alias', 'bach_alias', 'import');");

        auto page = svc.browse_table("Artist_Alias", 0, 2, std::nullopt);
        assert(page.has_value());
        assert(page->table == "Artist_Alias");
        assert(page->table_total == 3);
        assert(page->total == 3);
        assert(page->rows.size() == 2);
        assert(page->rows[0]["id"] == "alias-1");
        assert(page->rows[0]["alias_name"] == "W. A. Mozart");
        assert(page->rows[0]["alias_normalized"] == "w. a. mozart");
        assert(page->rows[0]["source"] == "manual");
        assert(page->rows[1]["id"] == "alias-2");

        auto filtered = svc.browse_table("Artist_Alias", 0, 10, std::string("Bach_"));
        assert(filtered.has_value());
        assert(filtered->table_total == 3);
        assert(filtered->total == 1);
        assert(filtered->rows.size() == 1);
        assert(filtered->rows[0]["id"] == "alias-3");
        assert(filtered->rows[0]["source"] == "import");
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_browse_pagination_search_and_like_escaping\n";
}

void test_stats_checkpoint_vacuum_and_integrity() {
    const fs::path dir = fs::temp_directory_path() / "lyra_db_maint_ops_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    DatabaseMaintenanceService svc(db_ctx, db_path);

    // Initial stats
    {
        auto stats = svc.get_stats();
        assert(stats.has_value());
        assert(stats->database_size_bytes > 0);
        assert(stats->page_size_bytes > 0);
        assert(stats->page_count > 0);
        assert(stats->schema_version == 3);
        assert(!stats->sqlite_version.empty());
        assert(stats->journal_mode == "WAL");
        assert(stats->integrity_status == "Unknown");
        assert(stats->table_stats.size() == 21);
    }

    // Open transaction guard: vacuum and checkpoint MUST fail with Conflict
    {
        auto tx = db_ctx.begin_transaction();
        assert(db_ctx.is_in_transaction());

        auto vac_err = svc.vacuum();
        assert(!vac_err.has_value());
        assert(vac_err.error().type == ErrorType::Conflict);

        auto ckpt_err = svc.checkpoint();
        assert(!ckpt_err.has_value());
        assert(ckpt_err.error().type == ErrorType::Conflict);
    }
    assert(!db_ctx.is_in_transaction());

    // Populate then delete bulk rows to create freelist space
    {
        auto tx = db_ctx.begin_transaction();
        SQLite::Statement ins(db, "INSERT INTO System_Config (key, value) VALUES (?, ?)");
        const std::string payload(4096, 'Z');
        for (int i = 0; i < 60; ++i) {
            ins.bind(1, "bulk.key." + std::to_string(i));
            ins.bind(2, payload);
            ins.exec();
            ins.reset();
            ins.clearBindings();
        }
        tx->commit();
    }
    db.exec("DELETE FROM System_Config WHERE key LIKE 'bulk.key.%';");

    // Checkpoint WAL
    {
        auto ckpt = svc.checkpoint();
        assert(ckpt.has_value());
        assert(!ckpt->busy);
        assert(ckpt->remaining_frames == 0);
        assert(ckpt->wal_size_bytes == 0);
    }

    // Verify reclaimable space > 0 before VACUUM, then 0 after VACUUM
    {
        auto stats_before = svc.get_stats();
        assert(stats_before.has_value());
        assert(stats_before->reclaimable_size_bytes > 0);

        auto vac = svc.vacuum();
        assert(vac.has_value());
        assert(vac->size_before_bytes >= vac->size_after_bytes);
        assert(vac->reclaimed_bytes > 0);

        auto stats_after = svc.get_stats();
        assert(stats_after.has_value());
        assert(stats_after->reclaimable_size_bytes == 0);
    }

    // Integrity check updates cached integrity_status to "OK"
    {
        auto ic = svc.integrity_check();
        assert(ic.has_value());
        assert(ic->ok);
        assert(ic->status == "OK");
        assert(ic->errors.empty());

        auto stats_after = svc.get_stats();
        assert(stats_after.has_value());
        assert(stats_after->integrity_status == "OK");
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_stats_checkpoint_vacuum_and_integrity\n";
}

// Regression test for Finding 4 (accurate wal_uncommitted_pages after PASSIVE checkpoint,
// blocked checkpoint, and rollback)
void test_wal_uncommitted_pages_accuracy() {
    const fs::path dir = fs::temp_directory_path() / "lyra_db_maint_wal_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    DatabaseMaintenanceService svc(db_ctx, db_path);

    // 1. After TRUNCATE checkpoint, wal_uncommitted_pages == 0
    {
        auto ckpt = svc.checkpoint();
        assert(ckpt.has_value());
        auto stats = svc.get_stats();
        assert(stats.has_value());
        assert(stats->wal_uncommitted_pages == 0);
    }

    // 2. Write + PASSIVE checkpoint leaves non-zero -wal file on disk,
    //    but wal_uncommitted_pages MUST be 0 (frames are already backfilled!).
    {
        db.exec("PRAGMA wal_autocheckpoint=0;");
        {
            auto tx = db_ctx.begin_transaction();
            SQLite::Statement ins(db, "INSERT INTO System_Config (key, value) VALUES (?, ?)");
            for (int i = 0; i < 10; ++i) {
                ins.bind(1, "wal.passive." + std::to_string(i));
                ins.bind(2, std::string(1024, 'P'));
                ins.exec();
                ins.reset();
                ins.clearBindings();
            }
            tx->commit();
        }
        // Explicitly run PASSIVE checkpoint (commit() no longer forces per-commit checkpointing)
        db.exec("PRAGMA wal_checkpoint(PASSIVE);");
        auto stats = svc.get_stats();
        assert(stats.has_value());
        assert(stats->wal_size_bytes > 0);
        assert(stats->wal_uncommitted_pages == 0);
    }

    // 3. Open a separate reader holding an old snapshot so PASSIVE checkpoint cannot backfill,
    //    then commit writes -> wal_uncommitted_pages MUST be > 0!
    {
        SQLite::Database reader(db_path, SQLite::OPEN_READONLY);
        reader.exec("BEGIN;");
        {
            SQLite::Statement q(reader, "SELECT COUNT(*) FROM System_Config;");
            assert(q.executeStep());
            q.reset();
        }

        // Write committed pages while reader blocks checkpointing
        {
            auto tx = db_ctx.begin_transaction();
            SQLite::Statement ins(db, "INSERT INTO System_Config (key, value) VALUES (?, ?)");
            for (int i = 0; i < 10; ++i) {
                ins.bind(1, "wal.blocked." + std::to_string(i));
                ins.bind(2, std::string(1024, 'B'));
                ins.exec();
                ins.reset();
                ins.clearBindings();
            }
            tx->commit();
        }

        auto stats_blocked = svc.get_stats();
        assert(stats_blocked.has_value());
        assert(stats_blocked->wal_uncommitted_pages > 0);

        reader.exec("COMMIT;");
    }

    // 4. After explicit TRUNCATE checkpoint, wal_uncommitted_pages == 0
    {
        auto ckpt = svc.checkpoint();
        assert(ckpt.has_value());
        assert(!ckpt->busy);
        auto stats_after = svc.get_stats();
        assert(stats_after.has_value());
        assert(stats_after->wal_uncommitted_pages == 0);
    }

    // 5. Rolled-back transaction must NOT increase wal_uncommitted_pages
    {
        {
            auto tx = db_ctx.begin_transaction();
            SQLite::Statement ins(db, "INSERT INTO System_Config (key, value) VALUES (?, ?)");
            for (int i = 0; i < 20; ++i) {
                ins.bind(1, "wal.rollback." + std::to_string(i));
                ins.bind(2, std::string(2048, 'R'));
                ins.exec();
                ins.reset();
                ins.clearBindings();
            }
            // Deliberately drop tx without committing (ROLLBACK)
        }
        auto stats_rb = svc.get_stats();
        assert(stats_rb.has_value());
        assert(stats_rb->wal_uncommitted_pages == 0);
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_wal_uncommitted_pages_accuracy\n";
}

// Regression test for Finding 8 (BLOB / FLOAT / NULL / non-UTF-8 TEXT serialization & corrupted DB integrity_check)
void test_browse_special_types_and_corrupted_integrity() {
    const fs::path dir = fs::temp_directory_path() / "lyra_db_maint_types_corrupt_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    {
        SqliteDatabaseContext db_ctx(db_path);
        auto &db = db_ctx.get_db();
        DatabaseMaintenanceService svc(db_ctx, db_path);

        // Insert Audio row with FLOAT and NULL values
        db.exec("INSERT INTO Audio (pcm_hash, duration, integrated_loudness) VALUES ('pcm_flt', 123.45, NULL)");
        auto audio_browse = svc.browse_table("Audio", 0, 10, std::nullopt);
        assert(audio_browse.has_value());
        assert(audio_browse->rows.size() == 1);
        assert(audio_browse->rows[0]["duration"].is_number_float());
        assert(audio_browse->rows[0]["integrated_loudness"].is_null());

        // Insert BLOB into System_Config.value (SQLite dynamic typing allows BLOB in TEXT column)
        {
            SQLite::Statement ins(db, "INSERT INTO System_Config (key, value) VALUES ('blob.key', X'DEADBEEF')");
            ins.exec();
            ins.reset();
        }
        // Insert invalid UTF-8 bytes as TEXT via cast
        {
            SQLite::Statement ins(db, "INSERT INTO System_Config (key, value) VALUES ('badutf8.key', ?)");
            const std::string invalid_utf8 = std::string("\xff\xfe\x80", 3);
            ins.bind(1, invalid_utf8);
            ins.exec();
            ins.reset();
        }

        auto cfg_browse = svc.browse_table("System_Config", 0, 50, std::nullopt);
        assert(cfg_browse.has_value());
        const json cfg_json = DatabaseMaintenanceService::to_json(cfg_browse.value());
        const std::string dumped = cfg_json.dump(); // must not throw on BLOB or invalid UTF-8
        assert(dumped.find("<BLOB 4 bytes>") != std::string::npos);
        assert(dumped.find("<BINARY TEXT 3 bytes>") != std::string::npos);
    }

    // Corrupt a separate SQLite DB file (copied so thread_local tl_conns opens a fresh handle)
    // to verify integrity_check reports FAILED + non-empty errors and updates cached db.stats().
    {
        const fs::path corrupt_dir = dir / "corrupt";
        fs::create_directories(corrupt_dir);
        const std::string src_db_path = (corrupt_dir / "src.db").string();
        {
            SqliteDatabaseContext c_ctx(src_db_path);
            auto &cdb = c_ctx.get_db();
            SQLite::Statement ins(cdb, "INSERT INTO System_Config (key, value) VALUES (?, ?)");
            for (int i = 0; i < 40; ++i) {
                ins.bind(1, "k" + std::to_string(i));
                ins.bind(2, std::string(512, 'A'));
                ins.exec();
                ins.reset();
                ins.clearBindings();
            }
            DatabaseMaintenanceService tmp_svc(c_ctx, src_db_path);
            (void)tmp_svc.checkpoint();
        }

        const std::string damaged_db_path = (corrupt_dir / "damaged.db").string();
        fs::copy_file(src_db_path, damaged_db_path, fs::copy_options::overwrite_existing);

        // Corrupt the B-tree page header of the last page (leaving page 1 schema intact for init_schema)
        const auto sz = fs::file_size(damaged_db_path);
        assert(sz >= 12288);
        {
            std::fstream f(damaged_db_path, std::ios::in | std::ios::out | std::ios::binary);
            assert(f.is_open());
            f.seekp(static_cast<std::streamoff>(sz - 4096));
            const std::string garbage(128, '\xFF');
            f.write(garbage.data(), static_cast<std::streamsize>(garbage.size()));
            f.close();
        }

        SqliteDatabaseContext c_ctx2(damaged_db_path);
        DatabaseMaintenanceService c_svc(c_ctx2, damaged_db_path);
        auto ic = c_svc.integrity_check();
        assert(ic.has_value());
        assert(!ic->ok);
        assert(ic->status == "FAILED");
        assert(!ic->errors.empty());

        auto stats = c_svc.get_stats();
        assert(stats.has_value());
        assert(stats->integrity_status == "FAILED");
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_browse_special_types_and_corrupted_integrity\n";
}

} // namespace

int main() {
    test_static_whitelist_and_sqli_defense();
    test_browse_pagination_search_and_like_escaping();
    test_stats_checkpoint_vacuum_and_integrity();
    test_wal_uncommitted_pages_accuracy();
    test_browse_special_types_and_corrupted_integrity();
    std::cout << "All DatabaseMaintenanceService tests passed!\n";
    return 0;
}
