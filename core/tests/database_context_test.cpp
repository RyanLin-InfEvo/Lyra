// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "../src/services/configuration_service.h"
#include "../src/services/database_context.h"
#include "../src/utils/uuid_generator.h"
#include <SQLiteCpp/SQLiteCpp.h>
#include <filesystem>
#include <iostream>
#include <optional>
#include <sqlite3.h>
#include <stdexcept>
#include <string>
#include <thread>
#include <tl/expected.hpp>
#include <vector>

using namespace lyra;

namespace {
struct TableCleaner {
    SQLite::Database &db;
    std::string name;
    ~TableCleaner() {
        try {
            db.exec("DROP TABLE IF EXISTS " + name + ";");
        } catch (...) {
        }
    }
};
void remove_db_files(const std::string &path) {
    std::error_code ec;
    std::filesystem::remove(path, ec);
    std::filesystem::remove(path + "-wal", ec);
    std::filesystem::remove(path + "-shm", ec);
}

struct DbFilesGuard {
    std::vector<std::string> paths;
    ~DbFilesGuard() {
        SqliteDatabaseContext::invalidate_all_connections();
        for (const auto &p : paths) {
            remove_db_files(p);
        }
    }
};
} // namespace

bool test_basic_transaction(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();

    TableCleaner cleaner{db, "test_basic"};
    db.exec("CREATE TABLE IF NOT EXISTS test_basic (id INTEGER PRIMARY KEY, val TEXT);");
    db.exec("DELETE FROM test_basic;");

    try {
        // Test commit
        {
            auto tx = ctx.begin_transaction();
            db.exec("INSERT INTO test_basic (id, val) VALUES (1, 'commit_test');");
            tx->commit();
        }

        {
            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_basic WHERE id = 1;");
            if (!query.executeStep() || query.getColumn(0).getInt() != 1) {
                std::cerr << "test_basic_transaction FAILED: committed row missing\n";
                return false;
            }
        }

        // Test rollback on scope exit
        {
            auto tx = ctx.begin_transaction();
            db.exec("INSERT INTO test_basic (id, val) VALUES (2, 'rollback_test');");
            // No commit called
        } // `tx` been destruct

        {
            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_basic WHERE id = 2;");
            if (query.executeStep() && query.getColumn(0).getInt() != 0) {
                std::cerr << "test_basic_transaction FAILED: uncommitted row was not rolled back\n";
                return false;
            }
        }
    } catch (const std::exception &e) {
        std::cerr << "test_basic_transaction failed with exception: " << e.what() << "\n";
        return false;
    }

    return true;
}

bool test_savepoint_rollback(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();

    TableCleaner cleaner{db, "test_sp"};
    db.exec("CREATE TABLE IF NOT EXISTS test_sp (id INTEGER PRIMARY KEY, val TEXT);");
    db.exec("DELETE FROM test_sp;");

    try {
        auto tx_outer = ctx.begin_transaction();
        db.exec("INSERT INTO test_sp (id, val) VALUES (1, 'outer');");

        {
            auto tx_inner = ctx.begin_transaction();
            db.exec("INSERT INTO test_sp (id, val) VALUES (2, 'inner');");
            // tx_inner rolls back on scope exit
        }

        // Outer tx commits
        tx_outer->commit();

        SQLite::Statement query_outer(db, "SELECT COUNT(*) FROM test_sp WHERE id = 1;");
        if (!query_outer.executeStep() || query_outer.getColumn(0).getInt() != 1) {
            std::cerr << "test_savepoint_rollback FAILED: outer row missing\n";
            return false;
        }

        SQLite::Statement query_inner(db, "SELECT COUNT(*) FROM test_sp WHERE id = 2;");
        if (query_inner.executeStep() && query_inner.getColumn(0).getInt() != 0) {
            std::cerr << "test_savepoint_rollback FAILED: inner rolled-back row exists\n";
            return false;
        }
    } catch (const std::exception &e) {
        std::cerr << "test_savepoint_rollback failed with exception: " << e.what() << "\n";
        return false;
    }

    return true;
}

bool test_nested_savepoint_rollback_and_commit(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();

    TableCleaner cleaner{db, "test_tx"};
    db.exec("CREATE TABLE IF NOT EXISTS test_tx (id INTEGER PRIMARY KEY, val TEXT);");
    db.exec("DELETE FROM test_tx;");

    try {
        // Outer transaction (depth = 0)
        auto tx_outer = ctx.begin_transaction();
        db.exec("INSERT INTO test_tx (id, val) VALUES (1, 'outer');");

        // Inner savepoint 1 (depth = 1)
        {
            auto tx_inner_1 = ctx.begin_transaction();
            db.exec("INSERT INTO test_tx (id, val) VALUES (2, 'nested_1');");

            // Inner savepoint 2 (depth = 2)
            {
                auto tx_inner_2 = ctx.begin_transaction();
                db.exec("INSERT INTO test_tx (id, val) VALUES (3, 'nested_2');");
                // Rollback tx_inner_2 implicitly by leaving block without commit
            }

            // Verify inner rollback: (3, "nested_2") should be removed
            // but (1, "outer") and (2, "nested_1") should remain.
            {
                SQLite::Statement query(db, "SELECT COUNT(*) FROM test_tx WHERE id = 3;");
                if (query.executeStep() && query.getColumn(0).getInt() != 0) {
                    std::cerr << "Inner rollback failed: (3, 'nested_2') still exists\n";
                    return false;
                }
                SQLite::Statement query_outer(db, "SELECT COUNT(*) FROM test_tx WHERE id = 1;");
                if (!query_outer.executeStep() || query_outer.getColumn(0).getInt() != 1) {
                    std::cerr << "Inner rollback side effect: (1, 'outer') does not exist\n";
                    return false;
                }
                SQLite::Statement query_inner_1(db, "SELECT COUNT(*) FROM test_tx WHERE id = 2;");
                if (!query_inner_1.executeStep() || query_inner_1.getColumn(0).getInt() != 1) {
                    std::cerr << "Inner rollback side effect: (2, 'nested_1') does not exist\n";
                    return false;
                }
            }

            // Commit tx_inner_1
            tx_inner_1->commit();
        }

        // Verify tx_inner_1 commit (but outer transaction is still uncommitted)
        {
            SQLite::Statement query_inner_1(db, "SELECT COUNT(*) FROM test_tx WHERE id = 2;");
            if (!query_inner_1.executeStep() || query_inner_1.getColumn(0).getInt() != 1) {
                std::cerr << "Inner commit failed: (2, 'nested_1') does not exist inside active outer transaction\n";
                return false;
            }
        }

        // Rollback tx_outer
        // This should roll back EVERYTHING, including the committed nested_1!
        tx_outer.reset(); // implicitly rolls back since commit() is not called

        // Verify outer rollback: both (1, 'outer') and (2, 'nested_1') must be gone!
        {
            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_tx;");
            if (query.executeStep() && query.getColumn(0).getInt() != 0) {
                std::cerr << "Outer rollback failed: table is not empty\n";
                return false;
            }
        }
    } catch (const std::exception &e) {
        std::cerr << "test_nested_savepoint_rollback_and_commit failed with exception: " << e.what() << "\n";
        return false;
    }

    return true;
}

bool test_context_isolation(const std::string &db_path1, const std::string &db_path2) {
    try {
        SqliteDatabaseContext ctx1(db_path1);
        SqliteDatabaseContext ctx2(db_path2);

        // 1. Begin transaction on ctx1.
        auto tx1 = ctx1.begin_transaction();

        // 2. Begin transaction on ctx2.
        // Multiple context instances on the same thread must maintain independent transaction depths.
        auto tx2 = ctx2.begin_transaction();

        // 3. Insert an artist using ctx2's connection with a unique random UUID
        std::string artist_id = UuidGenerator::generate_v4();
        {
            auto &db2 = ctx2.get_db();
            db2.exec("INSERT INTO Entity (id, entity_type) VALUES ('" + artist_id + "', 'artist');");
            db2.exec("INSERT INTO Artist (id, name) VALUES ('" + artist_id + "', 'Test Nested Artist');");
        }

        // 4. Commit tx2.
        tx2->commit();

        // 5. Query from an independent connection db3 pointing to db_path2.
        SQLite::Database db3(db_path2, SQLite::OPEN_READONLY);
        SQLite::Statement query(db3, "SELECT COUNT(*) FROM Artist WHERE id = ?");
        query.bind(1, artist_id);
        int count = 0;
        if (query.executeStep()) {
            count = query.getColumn(0).getInt();
        }

        tx1->commit();

        if (count == 0) {
            std::cerr << "test_context_isolation FAILED: artist not committed on ctx2\n";
            return false;
        }
        return true;

    } catch (const std::exception &e) {
        std::cerr << "test_context_isolation failed with exception: " << e.what() << "\n";
        return false;
    }
}

bool test_wal_checkpoint_visibility(const std::string &db_path) {
    try {
        SqliteDatabaseContext ctx(db_path);
        auto &db = ctx.get_db();

        TableCleaner cleaner{db, "test_wal_visibility"};
        db.exec("CREATE TABLE IF NOT EXISTS test_wal_visibility (id INTEGER PRIMARY KEY, val TEXT);");
        db.exec("DELETE FROM test_wal_visibility;");

        // Open a secondary reader connection before/during transaction
        SQLite::Database reader(db_path, SQLite::OPEN_READONLY);

        {
            auto tx = ctx.begin_transaction();
            db.exec("INSERT INTO test_wal_visibility (id, val) VALUES (1, 'wal_visibility_test');");
            tx->commit();
        }

        // Assert that reader can immediately query and find the committed row
        SQLite::Statement query(reader, "SELECT val FROM test_wal_visibility WHERE id = 1;");
        if (!query.executeStep()) {
            std::cerr << "test_wal_checkpoint_visibility FAILED: reader connection could not find committed row\n";
            return false;
        }

        std::string val = query.getColumn(0).getText();
        if (val != "wal_visibility_test") {
            std::cerr << "test_wal_checkpoint_visibility FAILED: unexpected value '" << val << "'\n";
            return false;
        }

        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_wal_checkpoint_visibility failed with exception: " << e.what() << "\n";
        return false;
    }
}

bool test_with_transaction(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();

    TableCleaner cleaner{db, "test_with_tx"};
    db.exec("CREATE TABLE IF NOT EXISTS test_with_tx (id INTEGER PRIMARY KEY, val TEXT);");
    db.exec("DELETE FROM test_with_tx;");

    try {
        // 1. lambda returning tl::expected<void, std::string> committing on success
        {
            auto res = ctx.with_transaction([&]() -> tl::expected<void, std::string> {
                db.exec("INSERT INTO test_with_tx (id, val) VALUES (1, 'success');");
                return {};
            });
            if (!res.has_value()) {
                std::cerr << "test_with_transaction FAILED: expected success, got error: " << res.error() << "\n";
                return false;
            }

            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_with_tx WHERE id = 1;");
            if (!query.executeStep() || query.getColumn(0).getInt() != 1) {
                std::cerr << "test_with_transaction FAILED: successful transaction row missing\n";
                return false;
            }
        }

        // 2. rolling back when returning tl::unexpected
        {
            auto res = ctx.with_transaction([&]() -> tl::expected<void, std::string> {
                db.exec("INSERT INTO test_with_tx (id, val) VALUES (2, 'should_rollback');");
                return tl::unexpected("manual error");
            });
            if (res.has_value()) {
                std::cerr << "test_with_transaction FAILED: expected error return, but got value\n";
                return false;
            }
            if (res.error() != "manual error") {
                std::cerr << "test_with_transaction FAILED: unexpected error content: " << res.error() << "\n";
                return false;
            }

            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_with_tx WHERE id = 2;");
            if (query.executeStep() && query.getColumn(0).getInt() != 0) {
                std::cerr << "test_with_transaction FAILED: row from unexpected error was not rolled back\n";
                return false;
            }
        }

        // 3. rolling back when throwing an exception
        {
            bool exception_caught = false;
            try {
                ctx.with_transaction([&]() -> tl::expected<void, std::string> {
                    db.exec("INSERT INTO test_with_tx (id, val) VALUES (3, 'throw_rollback');");
                    throw std::runtime_error("simulated crash");
                    return {};
                });
            } catch (const std::runtime_error &e) {
                exception_caught = true;
                if (std::string(e.what()) != "simulated crash") {
                    std::cerr << "test_with_transaction FAILED: unexpected exception message: " << e.what() << "\n";
                    return false;
                }
            }

            if (!exception_caught) {
                std::cerr << "test_with_transaction FAILED: exception was not rethrown\n";
                return false;
            }

            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_with_tx WHERE id = 3;");
            if (query.executeStep() && query.getColumn(0).getInt() != 0) {
                std::cerr << "test_with_transaction FAILED: row from thrown exception was not rolled back\n";
                return false;
            }
        }

        // 4. lambda returning std::optional<std::string>(std::nullopt) MUST commit (not rollback)
        {
            auto res = ctx.with_transaction([&]() -> std::optional<std::string> {
                db.exec("INSERT INTO test_with_tx (id, val) VALUES (4, 'optional_nullopt_commit');");
                return std::nullopt;
            });
            if (res.has_value()) {
                std::cerr << "test_with_transaction FAILED: expected nullopt, got value\n";
                return false;
            }

            SQLite::Statement query(db, "SELECT COUNT(*) FROM test_with_tx WHERE id = 4;");
            if (!query.executeStep() || query.getColumn(0).getInt() != 1) {
                std::cerr << "test_with_transaction FAILED: transaction returning nullopt was rolled back instead of committed\n";
                return false;
            }
        }

        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_with_transaction failed with unexpected exception: " << e.what() << "\n";
        return false;
    }
}

bool test_schema_indexes(const std::string &db_path) {
    try {
        SqliteDatabaseContext ctx(db_path);
        auto &db = ctx.get_db();

        SQLite::Statement query(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_AudioAsset_file_hash' AND tbl_name = 'Audio_Asset';");
        if (!query.executeStep() || query.getColumn(0).getInt() != 1) {
            std::cerr << "test_schema_indexes FAILED: idx_AudioAsset_file_hash index missing\n";
            return false;
        }

        SQLite::Statement query_artist(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_TrackArtist_artist_id' AND tbl_name = 'Track_Artist';");
        if (!query_artist.executeStep() || query_artist.getColumn(0).getInt() != 1) {
            std::cerr << "test_schema_indexes FAILED: idx_TrackArtist_artist_id index missing\n";
            return false;
        }

        SQLite::Statement query_track_work(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_Track_work_id' AND tbl_name = 'Track';");
        if (!query_track_work.executeStep() || query_track_work.getColumn(0).getInt() != 1) {
            std::cerr << "test_schema_indexes FAILED: idx_Track_work_id index missing\n";
            return false;
        }
        SQLite::Statement query_track_work_col(db, "PRAGMA index_info('idx_Track_work_id');");
        if (!query_track_work_col.executeStep() || query_track_work_col.getColumn(2).getString() != "work_id") {
            std::cerr << "test_schema_indexes FAILED: idx_Track_work_id does not index column work_id\n";
            return false;
        }

        // Verify v1 user_version
        {
            SQLite::Statement uv(db, "PRAGMA user_version;");
            if (!uv.executeStep() || uv.getColumn(0).getInt() != SqliteDatabaseContext::kCurrentSchemaVersion) {
                std::cerr << "test_schema_indexes FAILED: expected user_version == " << SqliteDatabaseContext::kCurrentSchemaVersion << "\n";
                return false;
            }
            uv.reset();
        }

        // Verify duplicate index idx_Work_iswc is NOT present
        {
            SQLite::Statement dup(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = 'idx_Work_iswc';");
            if (!dup.executeStep() || dup.getColumn(0).getInt() != 0) {
                std::cerr << "test_schema_indexes FAILED: duplicate idx_Work_iswc should not exist\n";
                return false;
            }
            dup.reset();
        }

        // Verify Track has only 1 autoindex (PRIMARY KEY, no duplicate UNIQUE on id)
        {
            SQLite::Statement idx_list(db, "PRAGMA index_list('Track');");
            int autoindex_count = 0;
            while (idx_list.executeStep()) {
                const std::string origin = idx_list.getColumn(3).getString();
                if (origin == "pk" || origin == "u") {
                    ++autoindex_count;
                }
            }
            idx_list.reset();
            if (autoindex_count != 1) {
                std::cerr << "test_schema_indexes FAILED: expected exactly 1 pk/u autoindex on Track, got "
                          << autoindex_count << "\n";
                return false;
            }
        }

        // Verify 3 new composite indexes exist
        const char *expected_indexes[][2] = {
            {"idx_PlaylistTrack_track_id", "Playlist_Track"},
            {"idx_TrackAlbum_track_pos", "Track_Album"},
            {"idx_TrackArtist_track_role_pos", "Track_Artist"},
        };
        for (const auto &pair : expected_indexes) {
            SQLite::Statement q(
                db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'index' AND name = ? AND tbl_name = ?;");
            q.bind(1, pair[0]);
            q.bind(2, pair[1]);
            if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                std::cerr << "test_schema_indexes FAILED: missing index " << pair[0] << " on " << pair[1] << "\n";
                return false;
            }
            q.reset();
        }

        // Verify 4 FTS5 virtual tables exist
        for (const char *fts_name : {"Track_FTS", "Work_FTS", "Artist_FTS", "Album_FTS"}) {
            SQLite::Statement q(
                db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = ?;");
            q.bind(1, fts_name);
            if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                std::cerr << "test_schema_indexes FAILED: missing FTS5 table " << fts_name << "\n";
                return false;
            }
            q.reset();
        }

        // Verify fk_Track_Audio foreign key exists on Track
        {
            SQLite::Statement fk(db, "PRAGMA foreign_key_list('Track');");
            bool found_audio_fk = false;
            while (fk.executeStep()) {
                if (fk.getColumn(2).getString() == "Audio" &&
                    fk.getColumn(3).getString() == "pcm_hash" &&
                    fk.getColumn(4).getString() == "pcm_hash" &&
                    fk.getColumn(5).getString() == "CASCADE" &&
                    fk.getColumn(6).getString() == "RESTRICT") {
                    found_audio_fk = true;
                }
            }
            fk.reset();
            if (!found_audio_fk) {
                std::cerr << "test_schema_indexes FAILED: fk_Track_Audio missing or misconfigured\n";
                return false;
            }
        }
        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_schema_indexes failed with unexpected exception: " << e.what() << "\n";
        return false;
    }
}

bool test_post_commit_before_scope_exit_starts_fresh_top_level_tx(const std::string &db_path) {
    try {
        SqliteDatabaseContext ctx(db_path);
        auto &db = ctx.get_db();

        TableCleaner cleaner{db, "test_post_commit"};
        db.exec("CREATE TABLE IF NOT EXISTS test_post_commit (id INTEGER PRIMARY KEY, val TEXT);");
        db.exec("DELETE FROM test_post_commit;");

        SQLite::Database reader(db_path, SQLite::OPEN_READONLY);

        // 1. Commit tx1 while keeping tx1 alive in scope!
        auto tx1 = ctx.begin_transaction();
        db.exec("INSERT INTO test_post_commit (id, val) VALUES (1, 'first');");
        tx1->commit();

        // 2. Start tx2 while tx1 is still in scope. If m_depth leaked == 1, tx2 would open SAVEPOINT sp_1
        // instead of BEGIN IMMEDIATE + COMMIT + wal_checkpoint(PASSIVE), and visibility to reader would fail.
        {
            auto tx2 = ctx.begin_transaction();
            db.exec("INSERT INTO test_post_commit (id, val) VALUES (2, 'second');");
            tx2->commit();
        }

        // Reader must immediately see id=2 before tx1 goes out of scope.
        {
            SQLite::Statement q(reader, "SELECT COUNT(*) FROM test_post_commit WHERE id = 2;");
            if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                std::cerr << "test_post_commit FAILED: reader did not see tx2 committed row (m_depth leaked!)\n";
                return false;
            }
        }

        // 3. Also ensure rolling back tx3 while tx1 is still in scope does NOT roll back tx1,
        // and starting tx3 uses BEGIN IMMEDIATE (no active SQLite transaction leaked).
        {
            auto tx3 = ctx.begin_transaction();
            db.exec("INSERT INTO test_post_commit (id, val) VALUES (3, 'rolled_back');");
            // let tx3 roll back without commit
        }
        {
            SQLite::Statement q1(db, "SELECT COUNT(*) FROM test_post_commit WHERE id = 1;");
            SQLite::Statement q3(db, "SELECT COUNT(*) FROM test_post_commit WHERE id = 3;");
            if (!q1.executeStep() || q1.getColumn(0).getInt() != 1 ||
                !q3.executeStep() || q3.getColumn(0).getInt() != 0) {
                std::cerr << "test_post_commit FAILED: tx3 rollback corrupted committed state\n";
                return false;
            }
        }
        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_post_commit failed with unexpected exception: " << e.what() << "\n";
        return false;
    }
}

bool test_default_pragmas_and_cross_thread_propagation(const std::string &base_path) {
    const std::string db_path = base_path + "_pragmas.db";
    std::filesystem::remove(db_path);
    std::filesystem::remove(db_path + "-wal");
    std::filesystem::remove(db_path + "-shm");

    try {
        SqliteDatabaseContext ctx(db_path);
        auto &main_db = ctx.get_db();

        // [M5] Verify default wal_autocheckpoint == 1000 and busy_timeout == 30000
        {
            SQLite::Statement q_wal(main_db, "PRAGMA wal_autocheckpoint;");
            if (!q_wal.executeStep() || q_wal.getColumn(0).getInt() != ConfigurationService::DEFAULT_WAL_AUTOCHECKPOINT) {
                std::cerr << "test_default_pragmas FAILED: unexpected default wal_autocheckpoint\n";
                return false;
            }
            q_wal.reset();

            SQLite::Statement q_bt(main_db, "PRAGMA busy_timeout;");
            if (!q_bt.executeStep() || q_bt.getColumn(0).getInt() != ConfigurationService::DEFAULT_BUSY_TIMEOUT_MS) {
                std::cerr << "test_default_pragmas FAILED: unexpected default busy_timeout\n";
                return false;
            }
            q_bt.reset();
        }

        // [M6] Open connection on worker thread, then change runtime settings on main thread,
        // and verify worker thread automatically picks up all 4 PRAGMAs on next get_db().
        int worker_cache = 0;
        int64_t worker_mmap = -1;
        int worker_bt = 0;
        int worker_wal = 0;

        bool worker_initial_ok = false;
        std::thread worker([&]() {
            auto &wdb = ctx.get_db();
            SQLite::Statement q(wdb, "PRAGMA wal_autocheckpoint;");
            worker_initial_ok = (q.executeStep() && q.getColumn(0).getInt() == 1000);
            q.reset();
        });
        worker.join();
        if (!worker_initial_ok) {
            std::cerr << "test_default_pragmas FAILED: worker initial wal_autocheckpoint != 1000\n";
            return false;
        }

        // Use a persistent worker thread to verify an ALREADY-OPEN thread_local connection updates!
        bool synced_ok = false;
        std::atomic<bool> ready_for_update{false};
        std::atomic<bool> update_done{false};
        std::thread persistent_worker([&]() {
            (void)ctx.get_db(); // open thread_local connection before settings update
            ready_for_update.store(true, std::memory_order_release);
            while (!update_done.load(std::memory_order_acquire)) {
                std::this_thread::yield();
            }
            auto &wdb = ctx.get_db(); // must observe bumped settings_generation and apply PRAGMAs
            {
                SQLite::Statement q(wdb, "PRAGMA cache_size;");
                if (q.executeStep()) worker_cache = q.getColumn(0).getInt();
                q.reset();
            }
            {
                SQLite::Statement q(wdb, "PRAGMA mmap_size;");
                if (q.executeStep()) worker_mmap = q.getColumn(0).getInt64();
                q.reset();
            }
            {
                SQLite::Statement q(wdb, "PRAGMA busy_timeout;");
                if (q.executeStep()) worker_bt = q.getColumn(0).getInt();
                q.reset();
            }
            {
                SQLite::Statement q(wdb, "PRAGMA wal_autocheckpoint;");
                if (q.executeStep()) worker_wal = q.getColumn(0).getInt();
                q.reset();
            }
            synced_ok = (worker_cache == -4096 && worker_mmap == 0 && worker_bt == 5000 && worker_wal == 250);
        });

        while (!ready_for_update.load(std::memory_order_acquire)) {
            std::this_thread::yield();
        }
        DatabaseRuntimeSettings updated{
            .cache_size_kb = 4096,
            .mmap_size_bytes = 0,
            .busy_timeout_ms = 5000,
            .wal_autocheckpoint = 250,
        };
        ctx.set_runtime_settings(updated);
        update_done.store(true, std::memory_order_release);
        persistent_worker.join();

        if (!synced_ok) {
            std::cerr << "test_default_pragmas FAILED: cross-thread PRAGMA sync mismatch: cache="
                      << worker_cache << " mmap=" << worker_mmap << " bt=" << worker_bt
                      << " wal=" << worker_wal << "\n";
            return false;
        }

        // [M6] Verify invalidate_all_connections() closes and reopens connection cleanly
        sqlite3 *handle_before = ctx.get_db().getHandle();
        SqliteDatabaseContext::invalidate_all_connections();
        auto &reopened_db = ctx.get_db();
        if (reopened_db.getHandle() == nullptr) {
            std::cerr << "test_default_pragmas FAILED: reopened handle is null\n";
            return false;
        }
        (void)handle_before;
        // Reopened connection must still have latest runtime settings applied
        {
            SQLite::Statement q(reopened_db, "PRAGMA wal_autocheckpoint;");
            if (!q.executeStep() || q.getColumn(0).getInt() != 250) {
                std::cerr << "test_default_pragmas FAILED: reopened connection lost runtime wal_autocheckpoint\n";
                return false;
            }
            q.reset();
        }

        SqliteDatabaseContext::invalidate_all_connections();
        std::filesystem::remove(db_path);
        std::filesystem::remove(db_path + "-wal");
        std::filesystem::remove(db_path + "-shm");
        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_default_pragmas failed with exception: " << e.what() << "\n";
        return false;
    }
}

bool test_v0_to_v1_migration_and_star_topology(const std::string &base_path) {
    const std::string db_path = base_path + "_mig_v0.db";
    std::filesystem::remove(db_path);
    std::filesystem::remove(db_path + "-wal");
    std::filesystem::remove(db_path + "-shm");

    try {
        // 1. Seed a genuine v0 schema DB (user_version=0, Track without fk_Track_Audio & with duplicate UNIQUE(id),
        //    Work with duplicate idx_Work_iswc, orphaned Track.pcm_hash, and multi-level Audio parent chain).
        {
            SQLite::Database raw(db_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
            raw.exec("PRAGMA user_version = 0;");
            raw.exec("CREATE TABLE Entity (id TEXT PRIMARY KEY, entity_type TEXT, created_at TEXT DEFAULT (datetime('now')), updated_at TEXT DEFAULT (datetime('now')));");
            raw.exec("CREATE TABLE Audio (pcm_hash TEXT PRIMARY KEY, parent_hash TEXT NULL REFERENCES Audio(pcm_hash) ON DELETE SET NULL ON UPDATE CASCADE, quality_score INTEGER, bit_depth INTEGER, sample_rate INTEGER, channels INTEGER, duration REAL, integrated_loudness REAL, true_peak REAL);");
            raw.exec("CREATE TABLE Work (id TEXT PRIMARY KEY REFERENCES Entity(id) ON DELETE CASCADE, title TEXT NOT NULL, composition_start_year INTEGER, composition_end_year INTEGER, composition_date_text TEXT, iswc TEXT NULL UNIQUE, musicbrainz_id TEXT);");
            raw.exec("CREATE INDEX idx_Work_iswc ON Work (iswc);");
            raw.exec("CREATE TABLE Track (id TEXT NOT NULL UNIQUE PRIMARY KEY REFERENCES Entity(id) ON DELETE CASCADE, work_id TEXT NULL REFERENCES Work(id) ON DELETE SET NULL, pcm_hash TEXT NOT NULL, title TEXT, recording_year INTEGER, recording_month INTEGER, recording_day INTEGER, recording_location TEXT, duration INTEGER, isrc TEXT, musicbrainz_id TEXT, ytm_id TEXT, spotify_id TEXT);");

            raw.exec("INSERT INTO Entity (id, entity_type) VALUES ('w1', 'work'), ('t1', 'track'), ('t2', 'track');");
            raw.exec("INSERT INTO Work (id, title) VALUES ('w1', 'Migrated Work');");
            raw.exec("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('a_root', NULL), ('a_mid', 'a_root'), ('a_leaf', 'a_mid'), ('a_self', 'a_self');");
            // t1 references existing Audio, t2 references orphaned pcm_hash 'a_orphan'
            raw.exec("INSERT INTO Track (id, work_id, pcm_hash, title) VALUES ('t1', 'w1', 'a_root', 'Migrated Track One');");
            raw.exec("INSERT INTO Track (id, work_id, pcm_hash, title) VALUES ('t2', NULL, 'a_orphan', 'Orphan Audio Track');");
        }

        // 2. Open with SqliteDatabaseContext -> must migrate v0 -> v1 cleanly
        SqliteDatabaseContext ctx(db_path);
        auto &db = ctx.get_db();

        // Check user_version == 1
        {
            SQLite::Statement q(db, "PRAGMA user_version;");
            if (!q.executeStep() || q.getColumn(0).getInt() != SqliteDatabaseContext::kCurrentSchemaVersion) {
                std::cerr << "test_v0_to_v1_migration FAILED: user_version != kCurrentSchemaVersion\n";
                return false;
            }
            q.reset();
        }

        // Orphaned Track 't2' must be preserved AND placeholder Audio 'a_orphan' must exist
        {
            SQLite::Statement q(db, "SELECT COUNT(*) FROM Audio WHERE pcm_hash = 'a_orphan';");
            if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                std::cerr << "test_v0_to_v1_migration FAILED: placeholder Audio for orphan Track missing\n";
                return false;
            }
            q.reset();
        }

        // Multi-level chain a_leaf -> a_mid -> a_root must be flattened to a_leaf -> a_root, and a_self -> NULL
        {
            SQLite::Statement q1(db, "SELECT parent_hash FROM Audio WHERE pcm_hash = 'a_leaf';");
            if (!q1.executeStep() || q1.getColumn(0).getString() != "a_root") {
                std::cerr << "test_v0_to_v1_migration FAILED: a_leaf was not flattened to a_root\n";
                return false;
            }
            q1.reset();
            SQLite::Statement q2(db, "SELECT parent_hash FROM Audio WHERE pcm_hash = 'a_self';");
            if (!q2.executeStep() || !q2.isColumnNull(0)) {
                std::cerr << "test_v0_to_v1_migration FAILED: a_self self-loop was not healed to NULL\n";
                return false;
            }
            q2.reset();
        }

        // FTS5 tables must already be populated with migrated rows
        {
            SQLite::Statement q(db, "SELECT COUNT(*) FROM Track_FTS WHERE Track_FTS MATCH '\"Migrated\"*';");
            if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                std::cerr << "test_v0_to_v1_migration FAILED: Track_FTS not rebuilt with migrated rows\n";
                return false;
            }
            q.reset();
        }

        // fk_Track_Audio must reject deleting referenced Audio and reject inserting Track with missing Audio
        bool delete_restricted = false;
        try {
            db.exec("DELETE FROM Audio WHERE pcm_hash = 'a_root';");
        } catch (const SQLite::Exception &) {
            delete_restricted = true;
        }
        if (!delete_restricted) {
            std::cerr << "test_v0_to_v1_migration FAILED: fk_Track_Audio ON DELETE RESTRICT did not fire\n";
            return false;
        }

        // [M7] Star topology SQLite CHECK/trigger enforcement
        bool self_rejected = false;
        try {
            db.exec("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('bad_self', 'bad_self');");
        } catch (const SQLite::Exception &) {
            self_rejected = true;
        }
        bool grandchild_rejected = false;
        try {
            db.exec("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('bad_grandchild', 'a_mid');");
        } catch (const SQLite::Exception &) {
            grandchild_rejected = true;
        }
        bool reparent_root_with_children_rejected = false;
        try {
            db.exec("UPDATE Audio SET parent_hash = 'a_self' WHERE pcm_hash = 'a_root';");
        } catch (const SQLite::Exception &) {
            reparent_root_with_children_rejected = true;
        }
        if (!self_rejected || !grandchild_rejected || !reparent_root_with_children_rejected) {
            std::cerr << "test_v0_to_v1_migration FAILED: star topology SQLite triggers failed ("
                      << self_rejected << ", " << grandchild_rejected << ", "
                      << reparent_root_with_children_rejected << ")\n";
            return false;
        }

        SqliteDatabaseContext::invalidate_all_connections();
        std::filesystem::remove(db_path);
        std::filesystem::remove(db_path + "-wal");
        std::filesystem::remove(db_path + "-shm");
        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_v0_to_v1_migration failed with exception: " << e.what() << "\n";
        return false;
    }
}

bool test_invalidate_deferred_during_active_transaction(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    struct DeferredTableCleaner {
        SqliteDatabaseContext &context;
        ~DeferredTableCleaner() {
            try {
                // Re-fetch via get_db() instead of holding a SQLite::Database&
                // across invalidate_all_connections(), which resets entry.db.
                context.get_db().exec("DROP TABLE IF EXISTS test_invalidate_tx;");
            } catch (...) {
            }
        }
    } cleaner{ctx};
    {
        auto &initial_db = ctx.get_db();
        initial_db.exec("CREATE TABLE IF NOT EXISTS test_invalidate_tx (id INTEGER PRIMARY KEY, val TEXT);");
        initial_db.exec("DELETE FROM test_invalidate_tx;");
    }

    // Cross-thread invalidation during an active transaction must not reset the
    // thread-local SQLite::Database handle until the transaction completes.
    sqlite3 *handle_before = nullptr;
    {
        auto tx = ctx.begin_transaction();
        auto &db_in_tx = ctx.get_db();
        handle_before = db_in_tx.getHandle();
        db_in_tx.exec("INSERT INTO test_invalidate_tx (id, val) VALUES (1, 'cross_thread');");

        std::thread invalidator([] { SqliteDatabaseContext::invalidate_all_connections(); });
        invalidator.join();

        auto &db_after_inval = ctx.get_db();
        if (&db_after_inval != &db_in_tx || db_after_inval.getHandle() != handle_before) {
            std::cerr << "Connection was reset mid-transaction after cross-thread invalidation\n";
            return false;
        }
        if (!ctx.is_in_transaction()) {
            std::cerr << "Transaction depth lost after cross-thread invalidation\n";
            return false;
        }
        db_after_inval.exec("INSERT INTO test_invalidate_tx (id, val) VALUES (2, 'still_same_tx');");
        tx->commit();
    }

    // Once the transaction commits, the next get_db() must reopen a fresh connection.
    auto &reopened_db = ctx.get_db();
    if (reopened_db.getHandle() == handle_before) {
        std::cerr << "Warning/Note: sqlite3 reused exact address; verifying committed rows...\n";
    }
    {
        SQLite::Statement q(reopened_db, "SELECT COUNT(*) FROM test_invalidate_tx;");
        if (!q.executeStep() || q.getColumn(0).getInt() != 2) {
            std::cerr << "Committed rows missing after deferred cross-thread invalidation\n";
            return false;
        }
    }

    // Same-thread invalidation while holding an active transaction must also defer
    // erasing entry.db and tl_depths until the transaction finishes.
    {
        auto tx = ctx.begin_transaction();
        auto &db_in_tx = ctx.get_db();
        sqlite3 *same_handle = db_in_tx.getHandle();
        db_in_tx.exec("INSERT INTO test_invalidate_tx (id, val) VALUES (3, 'same_thread');");
        SqliteDatabaseContext::invalidate_all_connections();
        auto &db_after_inval = ctx.get_db();
        if (&db_after_inval != &db_in_tx || db_after_inval.getHandle() != same_handle ||
            !ctx.is_in_transaction()) {
            std::cerr << "Connection or tx depth reset mid-transaction on same-thread invalidation\n";
            return false;
        }
        tx->commit();
    }
    {
        SQLite::Statement q(ctx.get_db(), "SELECT COUNT(*) FROM test_invalidate_tx;");
        if (!q.executeStep() || q.getColumn(0).getInt() != 3) {
            std::cerr << "Committed row missing after deferred same-thread invalidation\n";
            return false;
        }
    }

    // After commit on same-thread invalidation, connection must also survive rolling back cleanly
    // when reopened and reflect a fresh connection epoch (verify by replacing DB at a temp path).
    const std::string swap_path = db_path + ".swap_inval.db";
    std::error_code ec;
    std::filesystem::remove(swap_path, ec);
    {
        SqliteDatabaseContext swap_ctx(swap_path);
        {
            auto &swap_db = swap_ctx.get_db();
            swap_db.exec("CREATE TABLE marker (v INTEGER);");
            auto tx = swap_ctx.begin_transaction();
            swap_db.exec("INSERT INTO marker (v) VALUES (42);");
            std::thread invalidator([] { SqliteDatabaseContext::invalidate_all_connections(); });
            invalidator.join();
            tx->commit();
        }
        // Now outside tx: replace file on disk before next get_db().
        std::filesystem::remove(swap_path, ec);
        std::filesystem::remove(swap_path + "-wal", ec);
        std::filesystem::remove(swap_path + "-shm", ec);
        auto &fresh_db = swap_ctx.get_db();
        SQLite::Statement check(fresh_db, "SELECT name FROM sqlite_master WHERE type='table' AND name='marker';");
        if (check.executeStep()) {
            std::cerr << "Stale connection was not refreshed on post-commit get_db()\n";
            std::filesystem::remove(swap_path, ec);
            return false;
        }
    }
    std::filesystem::remove(swap_path, ec);
    std::filesystem::remove(swap_path + "-wal", ec);
    std::filesystem::remove(swap_path + "-shm", ec);
    return true;
}

bool test_v1_to_v2_migration_edge_cases(const std::string &base_path) {
    // Case 1: v1 DB whose Track_Album already has disc_number column containing invalid values (0 and -1).
    for (int bad_disc : {0, -1}) {
        const std::string bad_path = base_path + "_v1_bad_disc_" + std::to_string(bad_disc) + ".db";
        remove_db_files(bad_path);
        SqliteDatabaseContext::invalidate_all_connections();
        {
            SQLite::Database raw(bad_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
            raw.exec("CREATE TABLE Track_Album ("
                     "track_id TEXT NOT NULL, "
                     "album_id TEXT NOT NULL, "
                     "position INTEGER, "
                     "disc_number INTEGER, "
                     "PRIMARY KEY (track_id, album_id));");
            raw.exec("INSERT INTO Track_Album (track_id, album_id, position, disc_number) "
                     "VALUES ('t1', 'a1', 1, " +
                     std::to_string(bad_disc) + ");");
            raw.exec("PRAGMA user_version = 1;");
        }
        bool threw = false;
        try {
            SqliteDatabaseContext ctx(bad_path);
            (void)ctx;
        } catch (const std::runtime_error &) {
            threw = true;
        }
        SqliteDatabaseContext::invalidate_all_connections();
        int version_after = -1;
        {
            SQLite::Database raw(bad_path, SQLite::OPEN_READONLY);
            SQLite::Statement q(raw, "PRAGMA user_version;");
            if (q.executeStep()) {
                version_after = q.getColumn(0).getInt();
            }
            q.reset();
        }
        remove_db_files(bad_path);
        if (!threw || version_after != 1) {
            std::cerr << "test_v1_to_v2_migration_edge_cases FAILED for bad_disc=" << bad_disc
                      << " (threw=" << threw << ", version_after=" << version_after << ")\n";
            return false;
        }
    }

    // Case 2: v0 DB containing only legacy Track_Album (no Track or Audio tables) enters migration path to kCurrentSchemaVersion (v3).
    const std::string ta_only_path = base_path + "_v0_track_album_only.db";
    remove_db_files(ta_only_path);
    SqliteDatabaseContext::invalidate_all_connections();
    {
        SQLite::Database raw(ta_only_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
        raw.exec("CREATE TABLE Track_Album ("
                 "track_id TEXT NOT NULL, "
                 "album_id TEXT NOT NULL, "
                 "position INTEGER, "
                 "PRIMARY KEY (track_id, album_id));");
        raw.exec("PRAGMA user_version = 0;");
    }
    try {
        SqliteDatabaseContext ctx(ta_only_path);
        auto &db = ctx.get_db();
        int version = 0;
        {
            SQLite::Statement q(db, "PRAGMA user_version;");
            if (q.executeStep()) {
                version = q.getColumn(0).getInt();
            }
            q.reset();
        }
        bool has_disc_col = false;
        {
            SQLite::Statement q(db, "PRAGMA table_info(Track_Album);");
            while (q.executeStep()) {
                if (q.getColumn(1).getString() == "disc_number") {
                    has_disc_col = true;
                }
            }
            q.reset();
        }
        bool has_disc_idx = false;
        {
            SQLite::Statement q(
                db,
                "SELECT 1 FROM sqlite_master WHERE type='index' AND name='idx_TrackAlbum_album_disc_pos';");
            has_disc_idx = q.executeStep();
            q.reset();
        }
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(ta_only_path);
        if (version != SqliteDatabaseContext::kCurrentSchemaVersion || !has_disc_col || !has_disc_idx) {
            std::cerr << "test_v1_to_v2_migration_edge_cases FAILED for Track_Album-only v0 DB "
                      << "(version=" << version << ", has_disc_col=" << has_disc_col
                      << ", has_disc_idx=" << has_disc_idx << ")\n";
            return false;
        }
    } catch (const std::exception &e) {
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(ta_only_path);
        std::cerr << "test_v1_to_v2_migration_edge_cases threw unexpectedly: " << e.what() << "\n";
        return false;
    }

    // Case 3: v1 DB with non-integer disc_number storage classes ('abc', 1.5) must fail cleanly at user_version 1.
    const struct {
        const char *label;
        const char *sql_literal;
    } non_int_cases[] = {{"text", "'abc'"}, {"real", "1.5"}};
    for (const auto &tc : non_int_cases) {
        const std::string bad_path = base_path + "_v1_non_int_disc_" + tc.label + ".db";
        remove_db_files(bad_path);
        SqliteDatabaseContext::invalidate_all_connections();
        {
            SQLite::Database raw(bad_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
            raw.exec("CREATE TABLE Track_Album ("
                     "track_id TEXT NOT NULL, "
                     "album_id TEXT NOT NULL, "
                     "position INTEGER, "
                     "disc_number INTEGER, "
                     "PRIMARY KEY (track_id, album_id));");
            raw.exec(std::string("INSERT INTO Track_Album (track_id, album_id, position, disc_number) "
                                 "VALUES ('t1', 'a1', 1, ") +
                     tc.sql_literal + ");");
            raw.exec("PRAGMA user_version = 1;");
        }
        bool threw = false;
        try {
            SqliteDatabaseContext ctx(bad_path);
            (void)ctx;
        } catch (const std::runtime_error &) {
            threw = true;
        }
        SqliteDatabaseContext::invalidate_all_connections();
        int version_after = -1;
        {
            SQLite::Database raw(bad_path, SQLite::OPEN_READONLY);
            SQLite::Statement q(raw, "PRAGMA user_version;");
            if (q.executeStep()) {
                version_after = q.getColumn(0).getInt();
            }
            q.reset();
        }
        remove_db_files(bad_path);
        if (!threw || version_after != 1) {
            std::cerr << "test_v1_to_v2_migration_edge_cases FAILED for non-int disc=" << tc.label
                      << " (threw=" << threw << ", version_after=" << version_after << ")\n";
            return false;
        }
    }

    // Case 4: v1 DB with valid pre-existing integer/NULL disc_number values migrates cleanly to kCurrentSchemaVersion (v3).
    const std::string valid_path = base_path + "_v1_valid_disc.db";
    remove_db_files(valid_path);
    SqliteDatabaseContext::invalidate_all_connections();
    {
        SQLite::Database raw(valid_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
        raw.exec("CREATE TABLE Track_Album ("
                 "track_id TEXT NOT NULL, "
                 "album_id TEXT NOT NULL, "
                 "position INTEGER, "
                 "disc_number INTEGER, "
                 "PRIMARY KEY (track_id, album_id));");
        raw.exec("INSERT INTO Track_Album (track_id, album_id, position, disc_number) "
                 "VALUES ('t1', 'a1', 1, 2), ('t2', 'a1', 2, NULL);");
        raw.exec("PRAGMA user_version = 1;");
    }
    try {
        SqliteDatabaseContext ctx(valid_path);
        auto &db = ctx.get_db();
        int version_after = -1;
        {
            SQLite::Statement q(db, "PRAGMA user_version;");
            if (q.executeStep()) {
                version_after = q.getColumn(0).getInt();
            }
            q.reset();
        }
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(valid_path);
        if (version_after != SqliteDatabaseContext::kCurrentSchemaVersion) {
            std::cerr << "test_v1_to_v2_migration_edge_cases FAILED for valid disc column "
                      << "(version_after=" << version_after << ")\n";
            return false;
        }
    } catch (const std::exception &e) {
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(valid_path);
        std::cerr << "test_v1_to_v2_migration_edge_cases valid disc threw unexpectedly: " << e.what() << "\n";
        return false;
    }
    return true;
}

bool test_v2_to_v3_migration_and_artist_alias_constraints(const std::string &base_path) {
    const std::string v2_path = base_path + "_v2_to_v3.db";
    const std::string fresh_path = base_path + "_v3_constraints.db";
    DbFilesGuard cleanup{{v2_path, fresh_path}};
    remove_db_files(v2_path);
    remove_db_files(fresh_path);
    SqliteDatabaseContext::invalidate_all_connections();

    // Seed a v2 database with an Artist and a pre-existing legacy index idx_ArtistAlias_artist_id
    {
        SQLite::Database raw(v2_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
        raw.exec("CREATE TABLE Entity (id TEXT PRIMARY KEY, entity_type TEXT NOT NULL);");
        raw.exec("CREATE TABLE Artist (id TEXT PRIMARY KEY, name TEXT NOT NULL);");
        raw.exec("INSERT INTO Entity (id, entity_type) VALUES ('art-1', 'artist'), ('art-2', 'artist');");
        raw.exec("INSERT INTO Artist (id, name) VALUES ('art-1', 'Ludwig van Beethoven'), ('art-2', 'Wolfgang Amadeus Mozart');");
        // Simulate a legacy Artist_Alias index that migrate_v2_to_v3 must drop
        raw.exec(R"(
            CREATE TABLE Artist_Alias (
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
        raw.exec("CREATE INDEX idx_ArtistAlias_artist_id ON Artist_Alias (artist_id);");
        raw.exec("PRAGMA user_version = 2;");
    }

    try {
        SqliteDatabaseContext ctx(v2_path);
        auto &db = ctx.get_db();

        // 1. Verify user_version == 3, legacy index dropped, new normalized index created
        {
            SQLite::Statement q(db, "PRAGMA user_version;");
            if (!q.executeStep() || q.getColumn(0).getInt() != 3) {
                std::cerr << "test_v2_to_v3 FAILED: expected user_version 3\n";
                return false;
            }
            q.reset();
        }
        {
            SQLite::Statement q(db, "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_artist_id';");
            if (!q.executeStep() || q.getColumn(0).getInt() != 0) {
                std::cerr << "test_v2_to_v3 FAILED: legacy idx_ArtistAlias_artist_id was not dropped\n";
                return false;
            }
            q.reset();
        }
        {
            SQLite::Statement q(db, "SELECT COUNT(*) FROM sqlite_master WHERE type='index' AND name='idx_ArtistAlias_normalized' AND tbl_name='Artist_Alias';");
            if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                std::cerr << "test_v2_to_v3 FAILED: idx_ArtistAlias_normalized missing\n";
                return false;
            }
            q.reset();
        }

        // 2. Verify fresh v3 DB table creation and CHECK / UNIQUE / CASCADE constraints
        SqliteDatabaseContext::invalidate_all_connections();
        {
            SqliteDatabaseContext fresh_ctx(fresh_path);
            auto &fdb = fresh_ctx.get_db();
            fdb.exec("INSERT INTO Entity (id, entity_type) VALUES ('a1', 'artist'), ('a2', 'artist');");
            fdb.exec("INSERT INTO Artist (id, name) VALUES ('a1', 'Artist One'), ('a2', 'Artist Two');");

            auto expect_sql_fail = [&](const std::string &sql, int expected_ext_code, const char *label) -> bool {
                try {
                    fdb.exec(sql);
                    std::cerr << "test_v2_to_v3 FAILED: expected SQL constraint failure for " << label << "\n";
                    return false;
                } catch (const SQLite::Exception &e) {
                    if (e.getErrorCode() != SQLITE_CONSTRAINT || e.getExtendedErrorCode() != expected_ext_code) {
                        std::cerr << "test_v2_to_v3 FAILED: unexpected SQLite error for " << label
                                  << " (code=" << e.getErrorCode() << ", ext=" << e.getExtendedErrorCode()
                                  << ", expected_ext=" << expected_ext_code << "): " << e.what() << "\n";
                        return false;
                    }
                    return true;
                }
            };

            // CHECK constraints: empty, ASCII space, and control whitespace (\t,\n,\v,\f,\r) must all be rejected
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('c1', 'a1', '', 'ok');", SQLITE_CONSTRAINT_CHECK, "empty alias_name")) return false;
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('c2', 'a1', '   ', 'ok');", SQLITE_CONSTRAINT_CHECK, "space alias_name")) return false;
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('c3', 'a1', char(9, 10, 11, 12, 13, 32), 'ok');", SQLITE_CONSTRAINT_CHECK, "ascii control whitespace alias_name")) return false;
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('c4', 'a1', 'ok', '');", SQLITE_CONSTRAINT_CHECK, "empty alias_normalized")) return false;
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('c5', 'a1', 'ok', char(9, 10, 11, 12, 13));", SQLITE_CONSTRAINT_CHECK, "ascii control whitespace alias_normalized")) return false;
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) VALUES ('c6', 'a1', 'ok', 'ok', 'invalid_source');", SQLITE_CONSTRAINT_CHECK, "invalid source")) return false;

            // Valid sources must all succeed
            fdb.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized, source) VALUES "
                     "('ok1', 'a1', 'Alias Manual', 'alias manual', 'manual'),"
                     "('ok2', 'a1', 'Alias Merge', 'alias merge', 'merge'),"
                     "('ok3', 'a1', 'Alias LLM', 'alias llm', 'llm_confirmed'),"
                     "('ok4', 'a1', 'Alias Import', 'alias import', 'import');");

            // UNIQUE (artist_id, alias_normalized) rejects duplicate for same artist, allows for different artist
            if (!expect_sql_fail("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('dup1', 'a1', 'ALIAS MANUAL', 'alias manual');", SQLITE_CONSTRAINT_UNIQUE, "duplicate (artist_id, alias_normalized)")) return false;
            fdb.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES ('other1', 'a2', 'Alias Manual', 'alias manual');");

            // ON UPDATE CASCADE
            fdb.exec("UPDATE Entity SET id = 'a1-renamed' WHERE id = 'a1';");
            {
                SQLite::Statement q(fdb, "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = 'a1-renamed';");
                if (!q.executeStep() || q.getColumn(0).getInt() != 4) {
                    std::cerr << "test_v2_to_v3 FAILED: ON UPDATE CASCADE did not update Artist_Alias.artist_id\n";
                    return false;
                }
                q.reset();
            }

            // ON DELETE CASCADE
            fdb.exec("DELETE FROM Entity WHERE id = 'a1-renamed';");
            {
                SQLite::Statement q(fdb, "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = 'a1-renamed';");
                if (!q.executeStep() || q.getColumn(0).getInt() != 0) {
                    std::cerr << "test_v2_to_v3 FAILED: ON DELETE CASCADE did not delete Artist_Alias rows\n";
                    return false;
                }
                q.reset();
            }
            {
                SQLite::Statement q(fdb, "SELECT COUNT(*) FROM Artist_Alias WHERE artist_id = 'a2';");
                if (!q.executeStep() || q.getColumn(0).getInt() != 1) {
                    std::cerr << "test_v2_to_v3 FAILED: unrelated artist alias was affected by CASCADE\n";
                    return false;
                }
                q.reset();
            }
        }
        return true;
    } catch (const std::exception &e) {
        std::cerr << "test_v2_to_v3_migration_and_artist_alias_constraints threw: " << e.what() << "\n";
        return false;
    }
}

bool test_backfill_artist_alias_normalized(const std::string &base_path) {
    const std::string bf_path = base_path + "_backfill_alias.db";
    DbFilesGuard cleanup{{bf_path}};
    remove_db_files(bf_path);
    SqliteDatabaseContext::invalidate_all_connections();

    try {
        // Step 1: Create clean v3 DB and seed all backfill scenarios via raw SQL
        {
            SqliteDatabaseContext init_ctx(bf_path);
            auto &db = init_ctx.get_db();
            db.exec("INSERT INTO Entity (id, entity_type) VALUES ('a1', 'artist'), ('a2', 'artist');");
            db.exec("INSERT INTO Artist (id, name) VALUES ('a1', 'Mozart'), ('a2', 'Bach');");

            // Branch 1: Unicode-whitespace-only alias (passes SQLite CHECK, normalizes to empty -> must be deleted)
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('01-invalid', 'a1', '\xC2\xA0\xE3\x80\x80\xEF\xBB\xBF', 'placeholder-invalid');");

            // Branch 2: Self-alias (Unicode whitespace + case-folding normalizes to 'mozart' == normalize('Mozart') -> must be deleted)
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('02-self', 'a1', '  \xC2\xA0MOZART\xE3\x80\x80 ', 'stale-self');");

            // Branch 3: Duplicate (artist_id, expected_norm) -> keep smallest id ('03-dup-keep'), delete '04-dup-drop'
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('03-dup-keep', 'a1', 'W. A. Mozart', 'stale-dup-1'),"
                    "('04-dup-drop', 'a1', 'w.  a.  mozart', 'stale-dup-2');");

            // Branch 4a: Swapped stale_updates (stale_updates.size() > 1 -> UUID temporary staging avoids UNIQUE collision)
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('05-swap-a', 'a1', 'Alpha', 'beta'),"
                    "('06-swap-b', 'a1', 'Beta', 'alpha');");

            // Branch 4b: Literal "__lyra_backfill_tmp__05-swap-a" unchanged row must not collide with UUID temp values
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('07-literal-tmp', 'a1', '__lyra_backfill_tmp__05-swap-a', '__lyra_backfill_tmp__05-swap-a');");

            // Branch 6: Orphan Artist_Alias row inserted with foreign_keys = OFF -> must be cleaned up on v3 startup
            db.exec("PRAGMA foreign_keys = OFF;");
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('08-orphan', 'nonexistent-artist', 'Orphan Alias', 'orphan alias');");
            db.exec("PRAGMA foreign_keys = ON;");
        }
        SqliteDatabaseContext::invalidate_all_connections();

        // Step 2: Re-open DB -> triggers backfill_artist_alias_normalized on v3 DB
        {
            SqliteDatabaseContext ctx(bf_path);
            auto &db = ctx.get_db();

            auto get_norm = [&](const std::string &id) -> std::optional<std::string> {
                SQLite::Statement q(db, "SELECT alias_normalized FROM Artist_Alias WHERE id = ?;");
                q.bind(1, id);
                if (q.executeStep()) {
                    std::string val = q.getColumn(0).getString();
                    q.reset();
                    return val;
                }
                q.reset();
                return std::nullopt;
            };

            if (get_norm("01-invalid").has_value()) {
                std::cerr << "test_backfill FAILED: Unicode-whitespace invalid alias was not deleted\n";
                return false;
            }
            if (get_norm("02-self").has_value()) {
                std::cerr << "test_backfill FAILED: self-alias was not deleted\n";
                return false;
            }
            if (get_norm("03-dup-keep") != std::optional<std::string>("w. a. mozart")) {
                std::cerr << "test_backfill FAILED: lowest-id duplicate was not preserved/updated\n";
                return false;
            }
            if (get_norm("04-dup-drop").has_value()) {
                std::cerr << "test_backfill FAILED: higher-id duplicate was not deleted\n";
                return false;
            }
            if (get_norm("05-swap-a") != std::optional<std::string>("alpha") ||
                get_norm("06-swap-b") != std::optional<std::string>("beta")) {
                std::cerr << "test_backfill FAILED: swapped stale updates did not converge\n";
                return false;
            }
            if (get_norm("07-literal-tmp") != std::optional<std::string>("__lyra_backfill_tmp__05-swap-a")) {
                std::cerr << "test_backfill FAILED: literal tmp row was altered\n";
                return false;
            }
            if (get_norm("08-orphan").has_value()) {
                std::cerr << "test_backfill FAILED: orphan Artist_Alias row was not deleted\n";
                return false;
            }

            // Also verify single stale update path (stale_updates.size() == 1)
            db.exec("INSERT INTO Artist_Alias (id, artist_id, alias_name, alias_normalized) VALUES "
                    "('09-single', 'a2', 'J. S. Bach', 'stale-single');");
        }
        SqliteDatabaseContext::invalidate_all_connections();

        {
            SqliteDatabaseContext ctx(bf_path);
            auto &db = ctx.get_db();
            SQLite::Statement q(db, "SELECT alias_normalized FROM Artist_Alias WHERE id = '09-single';");
            if (!q.executeStep() || q.getColumn(0).getString() != "j. s. bach") {
                std::cerr << "test_backfill FAILED: single stale update did not normalize\n";
                return false;
            }
            q.reset();
        }
        SqliteDatabaseContext::invalidate_all_connections();

        // Step 3: Branch 5 — Clean v3 DB no-op path must NOT acquire a write lock on startup
        {
            SQLite::Database writer_holder(bf_path, SQLite::OPEN_READWRITE);
            writer_holder.exec("BEGIN IMMEDIATE;");
            // While writer_holder holds the WAL write lock, opening SqliteDatabaseContext on a clean DB
            // must succeed via the read-only probe without attempting BEGIN IMMEDIATE.
            {
                SqliteDatabaseContext clean_ctx(bf_path);
                auto &db = clean_ctx.get_db();
                SQLite::Statement q(db, "SELECT COUNT(*) FROM Artist_Alias;");
                if (!q.executeStep() || q.getColumn(0).getInt() != 5) {
                    std::cerr << "test_backfill FAILED: unexpected row count on clean DB reopen\n";
                    writer_holder.exec("ROLLBACK;");
                    return false;
                }
                q.reset();
            }
            writer_holder.exec("ROLLBACK;");
        }

        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(bf_path);
        return true;
    } catch (const std::exception &e) {
        SqliteDatabaseContext::invalidate_all_connections();
        remove_db_files(bf_path);
        std::cerr << "test_backfill_artist_alias_normalized threw: " << e.what() << "\n";
        return false;
    }
}

bool test_unmanaged_transaction_nesting(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();

    TableCleaner cleaner{db, "test_unmanaged_tx"};
    db.exec("CREATE TABLE IF NOT EXISTS test_unmanaged_tx (id INTEGER PRIMARY KEY, val TEXT);");
    db.exec("DELETE FROM test_unmanaged_tx;");

    try {
        // Case 1: Unmanaged outer transaction committed after nested SqliteTransaction commit & rollback
        db.exec("BEGIN IMMEDIATE;");
        db.exec("INSERT INTO test_unmanaged_tx (id, val) VALUES (1, 'outer_unmanaged');");

        {
            auto inner_commit = ctx.begin_transaction();
            db.exec("INSERT INTO test_unmanaged_tx (id, val) VALUES (2, 'inner_commit');");
            inner_commit->commit();
        }
        if (!ctx.is_in_transaction()) {
            std::cerr << "test_unmanaged_transaction_nesting FAILED: outer unmanaged tx closed by inner commit\n";
            db.exec("ROLLBACK;");
            return false;
        }

        {
            auto inner_rollback = ctx.begin_transaction();
            db.exec("INSERT INTO test_unmanaged_tx (id, val) VALUES (3, 'inner_rollback');");
            // Let inner_rollback roll back on scope exit
        }
        if (!ctx.is_in_transaction()) {
            std::cerr << "test_unmanaged_transaction_nesting FAILED: outer unmanaged tx closed by inner rollback\n";
            db.exec("ROLLBACK;");
            return false;
        }

        db.exec("COMMIT;");
        if (ctx.is_in_transaction()) {
            std::cerr << "test_unmanaged_transaction_nesting FAILED: expected autocommit after outer COMMIT\n";
            return false;
        }

        {
            SQLite::Statement q1(db, "SELECT COUNT(*) FROM test_unmanaged_tx WHERE id IN (1, 2);");
            if (!q1.executeStep() || q1.getColumn(0).getInt() != 2) {
                std::cerr << "test_unmanaged_transaction_nesting FAILED: expected rows 1 and 2 committed\n";
                return false;
            }
            q1.reset();

            SQLite::Statement q3(db, "SELECT COUNT(*) FROM test_unmanaged_tx WHERE id = 3;");
            if (!q3.executeStep() || q3.getColumn(0).getInt() != 0) {
                std::cerr << "test_unmanaged_transaction_nesting FAILED: expected row 3 rolled back\n";
                return false;
            }
            q3.reset();
        }

        // Case 2: Unmanaged outer transaction rollback must also roll back a committed nested savepoint
        db.exec("BEGIN IMMEDIATE;");
        {
            auto inner_commit = ctx.begin_transaction();
            db.exec("INSERT INTO test_unmanaged_tx (id, val) VALUES (4, 'rolled_back_by_outer');");
            inner_commit->commit();
        }
        db.exec("ROLLBACK;");

        {
            SQLite::Statement q4(db, "SELECT COUNT(*) FROM test_unmanaged_tx WHERE id = 4;");
            if (!q4.executeStep() || q4.getColumn(0).getInt() != 0) {
                std::cerr << "test_unmanaged_transaction_nesting FAILED: row 4 survived outer ROLLBACK\n";
                return false;
            }
            q4.reset();
        }

        return true;
    } catch (const std::exception &e) {
        try {
            if (ctx.is_in_transaction()) {
                db.exec("ROLLBACK;");
            }
        } catch (...) {
        }
        std::cerr << "test_unmanaged_transaction_nesting failed with exception: " << e.what() << "\n";
        return false;
    }
}

int main(int argc, char *argv[]) {
    if (argc < 2) {
        std::cerr << "Usage: " << argv[0] << " <db_path>\n";
        return 2;
    }
    std::string db_path1 = argv[1];
    std::string db_path2 = db_path1 + "_2";

    bool all_passed = true;

    std::cout << "[1/10] Running test_basic_transaction..." << std::endl;
    if (!test_basic_transaction(db_path1)) {
        std::cerr << "test_basic_transaction FAILED\n";
        all_passed = false;
    }

    std::cout << "[2/10] Running test_savepoint_rollback..." << std::endl;
    if (!test_savepoint_rollback(db_path1)) {
        std::cerr << "test_savepoint_rollback FAILED\n";
        all_passed = false;
    }

    std::cout << "[3/10] Running test_nested_savepoint_rollback_and_commit..." << std::endl;
    if (!test_nested_savepoint_rollback_and_commit(db_path1)) {
        std::cerr << "test_nested_savepoint_rollback_and_commit FAILED\n";
        all_passed = false;
    }

    std::cout << "[4/10] Running test_context_isolation..." << std::endl;
    if (!test_context_isolation(db_path1, db_path2)) {
        std::cerr << "test_context_isolation FAILED\n";
        all_passed = false;
    }

    std::cout << "[5/10] Running test_wal_checkpoint_visibility..." << std::endl;
    if (!test_wal_checkpoint_visibility(db_path1)) {
        std::cerr << "test_wal_checkpoint_visibility FAILED\n";
        all_passed = false;
    }

    std::cout << "[6/10] Running test_with_transaction..." << std::endl;
    if (!test_with_transaction(db_path1)) {
        std::cerr << "test_with_transaction FAILED\n";
        all_passed = false;
    }

    std::cout << "[7/10] Running test_schema_indexes..." << std::endl;
    if (!test_schema_indexes(db_path1)) {
        std::cerr << "test_schema_indexes FAILED\n";
        all_passed = false;
    }

    std::cout << "[8/10] Running test_post_commit_before_scope_exit_starts_fresh_top_level_tx..." << std::endl;
    if (!test_post_commit_before_scope_exit_starts_fresh_top_level_tx(db_path1)) {
        std::cerr << "test_post_commit_before_scope_exit_starts_fresh_top_level_tx FAILED\n";
        all_passed = false;
    }

    std::cout << "[9/10] Running test_default_pragmas_and_cross_thread_propagation..." << std::endl;
    if (!test_default_pragmas_and_cross_thread_propagation(db_path1)) {
        std::cerr << "test_default_pragmas_and_cross_thread_propagation FAILED\n";
        all_passed = false;
    }

    std::cout << "[10/11] Running test_v0_to_v1_migration_and_star_topology..." << std::endl;
    if (!test_v0_to_v1_migration_and_star_topology(db_path1)) {
        std::cerr << "test_v0_to_v1_migration_and_star_topology FAILED\n";
        all_passed = false;
    }

    std::cout << "[11/12] Running test_invalidate_deferred_during_active_transaction..." << std::endl;
    if (!test_invalidate_deferred_during_active_transaction(db_path1)) {
        std::cerr << "test_invalidate_deferred_during_active_transaction FAILED\n";
        all_passed = false;
    }

    std::cout << "[12/13] Running test_v1_to_v2_migration_edge_cases..." << std::endl;
    if (!test_v1_to_v2_migration_edge_cases(db_path1)) {
        std::cerr << "test_v1_to_v2_migration_edge_cases FAILED\n";
        all_passed = false;
    }

    std::cout << "[13/15] Running test_unmanaged_transaction_nesting..." << std::endl;
    if (!test_unmanaged_transaction_nesting(db_path1)) {
        std::cerr << "test_unmanaged_transaction_nesting FAILED\n";
        all_passed = false;
    }

    std::cout << "[14/15] Running test_v2_to_v3_migration_and_artist_alias_constraints..." << std::endl;
    if (!test_v2_to_v3_migration_and_artist_alias_constraints(db_path1)) {
        std::cerr << "test_v2_to_v3_migration_and_artist_alias_constraints FAILED\n";
        all_passed = false;
    }

    std::cout << "[15/15] Running test_backfill_artist_alias_normalized..." << std::endl;
    if (!test_backfill_artist_alias_normalized(db_path1)) {
        std::cerr << "test_backfill_artist_alias_normalized FAILED\n";
        all_passed = false;
    }

    if (all_passed) {
        std::cout << "All database context tests passed successfully! BUG_FIXED\n";
        return 0;
    } else {
        std::cerr << "Some database context tests failed. BUG_PRESENT\n";
        return 1;
    }
}
