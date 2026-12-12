// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "../src/handlers/source_data_handlers.h"
#include "../src/services/database_context.h"
#include "../src/services/repositories/sqlite/sqlite_asset_repository.h"
#include "../src/services/repositories/sqlite/sqlite_source_data_repository.h"
#include "../src/utils/uuid_generator.h"
#include <SQLiteCpp/SQLiteCpp.h>
#include <cstdio>
#include <iostream>
#include <string>
#include <tl/expected.hpp>
#include <utility>
#include <vector>

using namespace lyra;

namespace {

bool check(bool cond, const std::string &msg) {
    if (!cond) {
        std::cerr << "FAILED: " << msg << "\n";
        return false;
    }
    return true;
}

bool test_schema_and_index(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    auto &db = ctx.get_db();

    {
        SQLite::Statement q(db, "SELECT name FROM sqlite_master WHERE type='table' AND name='Source_Data'");
        if (!check(q.executeStep(), "Source_Data table missing")) return false;
    }
    {
        SQLite::Statement q(db, "SELECT name FROM sqlite_master WHERE type='index' AND name='idx_SourceData_file_hash'");
        if (!check(q.executeStep(), "idx_SourceData_file_hash index missing")) return false;
    }
    return true;
}

bool test_source_data_crud_and_guards(const std::string &db_path) {
    SqliteDatabaseContext ctx(db_path);
    SqliteAssetRepository asset_repo(ctx);
    SqliteSourceDataRepository sd_repo(ctx);
    CommandRegistry registry;
    register_source_data_handlers(registry, sd_repo);
    const auto &create_handler = registry.at("source_data.create");
    const auto &get_by_asset_handler = registry.at("source_data.get_by_asset");

    // 1. Insert without existing Asset should fail
    SourceData orphan;
    orphan.id = UuidGenerator::generate_v4();
    orphan.file_hash = "nonexistent_hash_0000";
    orphan.source_type = "local_import";
    orphan.original_path = "/tmp/orphan.flac";
    auto orphan_res = sd_repo.insert(orphan);
    if (!check(!orphan_res.has_value(), "create with missing asset should fail")) return false;
    if (!check(orphan_res.error().find("Asset not found") != std::string::npos,
               "expected 'Asset not found' error, got: " + orphan_res.error())) return false;

    auto orphan_rpc = create_handler({{"file_hash", "nonexistent_hash_0000"},
                                      {"source_type", "local_import"},
                                      {"original_path", "/tmp/orphan.flac"}});
    if (!check(orphan_rpc.value("code", 0) == 404 &&
                   orphan_rpc.contains("error") &&
                   orphan_rpc["error"].value("type", "") == "AssetNotFound",
               "handler create with missing asset should return 404 AssetNotFound: " + orphan_rpc.dump())) return false;

    // 2. get_by_asset for missing Asset should fail with Asset not found
    auto missing_asset_res = sd_repo.get_by_asset("nonexistent_hash_0000");
    if (!check(!missing_asset_res.has_value(), "get_by_asset on missing asset should fail")) return false;
    if (!check(missing_asset_res.error().find("Asset not found") != std::string::npos,
               "expected 'Asset not found' on missing asset")) return false;

    auto missing_asset_rpc = get_by_asset_handler({{"file_hash", "nonexistent_hash_0000"}});
    if (!check(missing_asset_rpc.value("code", 0) == 404 &&
                   missing_asset_rpc.contains("error") &&
                   missing_asset_rpc["error"].value("type", "") == "AssetNotFound",
               "handler get_by_asset on missing asset should return 404 AssetNotFound: " + missing_asset_rpc.dump())) return false;

    // 3. Create Asset without SourceData -> get_by_asset fails with SourceData not found
    Asset asset;
    asset.file_hash = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    asset.mime_type = "audio/flac";
    asset.asset_type = "audio";
    asset.file_size = 1024;
    if (!check(asset_repo.insert(asset).has_value(), "asset insert failed")) return false;

    auto no_sd_res = sd_repo.get_by_asset(asset.file_hash);
    if (!check(!no_sd_res.has_value(), "get_by_asset with no source_data should fail")) return false;
    if (!check(no_sd_res.error().find("SourceData not found") != std::string::npos,
               "expected 'SourceData not found', got: " + no_sd_res.error())) return false;

    auto no_sd_rpc = get_by_asset_handler({{"file_hash", asset.file_hash}});
    if (!check(no_sd_rpc.value("code", 0) == 404 &&
                   no_sd_rpc.contains("error") &&
                   no_sd_rpc["error"].value("type", "") == "NotFound",
               "handler get_by_asset with no source_data should return 404 NotFound: " + no_sd_rpc.dump())) return false;

    // 3b. Direct repository insert with empty id should fail
    SourceData empty_id_sd;
    empty_id_sd.id = "";
    empty_id_sd.file_hash = asset.file_hash;
    empty_id_sd.source_type = "local_import";
    auto empty_id_res = sd_repo.insert(empty_id_sd);
    if (!check(!empty_id_res.has_value(), "direct repo insert with empty id should fail")) return false;
    if (!check(empty_id_res.error().find("id cannot be empty") != std::string::npos,
               "expected empty id error, got: " + empty_id_res.error())) return false;

    // 4. Create first SourceData via handler (server-side UUID + created_at)
    auto c1 = create_handler({{"id", "client-spoofed-id"},
                              {"file_hash", asset.file_hash},
                              {"source_type", "cd_rip"},
                              {"original_path", "/rips/album/01.flac"},
                              {"note", "EAC AccurateRip verified"}});
    if (!check(c1.value("code", 0) == 201 && c1.contains("data"), "create sd1 failed: " + c1.dump())) return false;
    const std::string sd1_id = c1["data"].value("id", "");
    const std::string sd1_created_at = c1["data"].value("created_at", "");
    if (!check(c1.value("message", "") == "Create SourceData success.", "unexpected sd1 message: " + c1.dump())) return false;
    if (!check(sd1_id != "client-spoofed-id" && sd1_id.size() == 36, "server must generate UUID")) return false;
    if (!check(!sd1_created_at.empty(), "created_at must be populated")) return false;
    if (!check(c1["data"].value("file_hash", "") == asset.file_hash &&
                   c1["data"].value("source_type", "") == "cd_rip" &&
                   c1["data"].value("original_path", "") == "/rips/album/01.flac" &&
                   c1["data"].value("note", "") == "EAC AccurateRip verified",
               "c1 response payload mismatch: " + c1.dump())) return false;

    auto got1_rpc = get_by_asset_handler({{"file_hash", asset.file_hash}});
    if (!check(got1_rpc.value("code", 0) == 200 && got1_rpc.contains("data") &&
                   got1_rpc["data"].value("id", "") == sd1_id &&
                   got1_rpc["data"].value("file_hash", "") == asset.file_hash &&
                   got1_rpc["data"].value("source_type", "") == "cd_rip" &&
                   got1_rpc["data"].value("original_path", "") == "/rips/album/01.flac" &&
                   got1_rpc["data"].value("note", "") == "EAC AccurateRip verified" &&
                   got1_rpc["data"].value("created_at", "") == sd1_created_at,
               "handler get_by_asset sd1 mismatch: " + got1_rpc.dump())) return false;

    auto got1 = sd_repo.get_by_asset(asset.file_hash);
    if (!check(got1.has_value(), "get_by_asset failed")) return false;
    if (!check(got1->id == sd1_id && got1->source_type == "cd_rip" &&
                   got1->original_path == "/rips/album/01.flac" &&
                   got1->note == "EAC AccurateRip verified",
               "sd1 field mismatch")) return false;

    // 5. Create second SourceData for same asset -> get_by_asset returns latest, list_by_asset returns both
    auto c2 = create_handler({{"file_hash", asset.file_hash},
                              {"source_type", "digital_download"},
                              {"original_path", ""},
                              {"note", ""}});
    if (!check(c2.value("code", 0) == 201 && c2.contains("data"), "create sd2 failed: " + c2.dump())) return false;
    const std::string sd2_id = c2["data"].value("id", "");
    const std::string sd2_created_at = c2["data"].value("created_at", "");
    if (!check(c2.value("message", "") == "Create SourceData success.", "unexpected sd2 message: " + c2.dump())) return false;
    if (!check(!sd2_created_at.empty(), "sd2 created_at must be populated: " + c2.dump())) return false;
    if (!check(c2["data"].value("file_hash", "") == asset.file_hash &&
                   c2["data"].value("source_type", "") == "digital_download" &&
                   c2["data"].value("original_path", "nonempty").empty() &&
                   c2["data"].value("note", "nonempty").empty(),
               "c2 response payload mismatch: " + c2.dump())) return false;

    auto got_latest_rpc = get_by_asset_handler({{"file_hash", asset.file_hash}});
    if (!check(got_latest_rpc.value("code", 0) == 200 && got_latest_rpc.contains("data") &&
                   got_latest_rpc["data"].value("id", "") == sd2_id &&
                   got_latest_rpc["data"].value("source_type", "") == "digital_download" &&
                   got_latest_rpc["data"].value("original_path", "nonempty").empty() &&
                   got_latest_rpc["data"].value("note", "nonempty").empty() &&
                   got_latest_rpc["data"].value("created_at", "") == sd2_created_at,
               "handler get_by_asset latest mismatch: " + got_latest_rpc.dump())) return false;

    auto got_latest = sd_repo.get_by_asset(asset.file_hash);
    if (!check(got_latest.has_value() && got_latest->id == sd2_id, "get_by_asset should return latest record")) return false;
    if (!check(got_latest->original_path.empty() && got_latest->note.empty(), "empty fields should map cleanly")) return false;

    auto all_sd = sd_repo.list_by_asset(asset.file_hash);
    if (!check(all_sd.has_value() && all_sd->size() == 2, "list_by_asset should return 2 records")) return false;
    if (!check(all_sd->at(0).id == sd2_id && all_sd->at(1).id == sd1_id, "list_by_asset should order newest first"))
        return false;

    // 6. ON DELETE CASCADE when parent Asset is deleted
    {
        auto &db = ctx.get_db();
        SQLite::Statement del(db, "DELETE FROM Asset WHERE file_hash = ?");
        del.bind(1, asset.file_hash);
        if (!check(del.exec() == 1, "asset delete failed")) return false;
    }

    auto after_cascade = sd_repo.get(sd1_id);
    if (!check(!after_cascade.has_value(), "sd1 should be cascade-deleted with Asset")) return false;
    auto after_cascade2 = sd_repo.get(sd2_id);
    if (!check(!after_cascade2.has_value(), "sd2 should be cascade-deleted with Asset")) return false;

    return true;
}

class FailingReadAfterWriteSourceDataRepo final : public ISourceDataRepository {
  public:
    explicit FailingReadAfterWriteSourceDataRepo(std::string get_error) : m_get_error(std::move(get_error)) {}

    tl::expected<void, std::string> insert(const SourceData &source_data) override {
        last_inserted_id = source_data.id;
        return {};
    }
    tl::expected<SourceData, std::string> get(const std::string &id) override {
        last_fetched_id = id;
        return tl::unexpected(m_get_error);
    }
    tl::expected<SourceData, std::string> get_by_asset(const std::string &) override {
        return tl::unexpected("unused");
    }
    tl::expected<std::vector<SourceData>, std::string> list_by_asset(const std::string &) override {
        return tl::unexpected("unused");
    }

    std::string last_inserted_id;
    std::string last_fetched_id;

  private:
    std::string m_get_error;
};

bool test_source_data_read_after_write_failure() {
    {
        FailingReadAfterWriteSourceDataRepo repo("disk I/O error");
        CommandRegistry registry;
        register_source_data_handlers(registry, repo);
        auto res = registry.at("source_data.create")({{"file_hash", "hash_123"}, {"source_type", "local_import"}});
        if (!check(!repo.last_inserted_id.empty() && repo.last_inserted_id == repo.last_fetched_id,
                   "handler should read back the inserted id")) return false;
        if (!check(res.value("code", 0) == 500 &&
                       res.contains("error") &&
                       res["error"].value("type", "") == "DatabaseError",
                   "read-after-write DB failure should return 500 DatabaseError: " + res.dump())) return false;
    }
    {
        FailingReadAfterWriteSourceDataRepo repo("Asset not found");
        CommandRegistry registry;
        register_source_data_handlers(registry, repo);
        auto res = registry.at("source_data.create")({{"file_hash", "hash_123"}, {"source_type", "local_import"}});
        if (!check(res.value("code", 0) == 404 &&
                       res.contains("error") &&
                       res["error"].value("type", "") == "AssetNotFound",
                   "read-after-write missing asset failure should return 404 AssetNotFound: " + res.dump())) return false;
    }
    return true;
}

class RecordingUnusedSourceDataRepo final : public ISourceDataRepository {
  public:
    bool called = false;

    tl::expected<void, std::string> insert(const SourceData &) override {
        called = true;
        return tl::unexpected("should not be called");
    }
    tl::expected<SourceData, std::string> get(const std::string &) override {
        called = true;
        return tl::unexpected("should not be called");
    }
    tl::expected<SourceData, std::string> get_by_asset(const std::string &) override {
        called = true;
        return tl::unexpected("should not be called");
    }
    tl::expected<std::vector<SourceData>, std::string> list_by_asset(const std::string &) override {
        called = true;
        return tl::unexpected("should not be called");
    }
};

bool test_source_data_input_validation() {
    RecordingUnusedSourceDataRepo repo;
    CommandRegistry registry;
    register_source_data_handlers(registry, repo);

    auto expect_400 = [&](const std::string &cmd, const json &params, const std::string &expected_type) {
        const json res = registry.at(cmd)(params);
        return check(res.value("code", 0) == 400 && res.contains("error") &&
                         res["error"].value("type", "") == expected_type,
                     cmd + " with " + params.dump() + " should return 400 " + expected_type + ": " + res.dump());
    };

    bool ok = true;
    ok &= expect_400("source_data.create", json::object(), "MissingParameter");
    ok &= expect_400("source_data.create", json{{"file_hash", "   "}}, "InvalidValue");
    ok &= expect_400("source_data.create", json{{"file_hash", 123}}, "InvalidValue");
    ok &= expect_400("source_data.create", json{{"file_hash", "hash_123"}, {"source_type", 42}}, "InvalidValue");
    ok &= expect_400("source_data.get_by_asset", json::object(), "MissingParameter");
    ok &= expect_400("source_data.get_by_asset", json{{"file_hash", "   "}}, "InvalidValue");
    ok &= expect_400("source_data.get_by_asset", json{{"file_hash", 999}}, "InvalidValue");
    ok &= check(!repo.called, "repository must not be invoked when handler input validation fails");
    return ok;
}

} // namespace

int main() {
    const std::string db_path = "source_data_repository_test.db";
    std::remove(db_path.c_str());

    bool ok = true;
    ok &= test_schema_and_index(db_path);
    ok &= test_source_data_crud_and_guards(db_path);
    ok &= test_source_data_read_after_write_failure();
    ok &= test_source_data_input_validation();

    std::remove(db_path.c_str());
    std::remove((db_path + "-wal").c_str());
    std::remove((db_path + "-shm").c_str());

    if (!ok) {
        return 1;
    }
    std::cout << "ALL_TESTS_PASSED\n";
    return 0;
}
