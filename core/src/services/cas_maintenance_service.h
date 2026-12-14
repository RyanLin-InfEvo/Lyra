// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <cstdint>
#include <nlohmann/json.hpp>
#include <optional>
#include <string>
#include <tl/expected.hpp>
#include <vector>

#include "utils/make_error.h"

namespace lyra {

class IDatabaseContext;

using json = nlohmann::json;

struct CasStatsResult {
    int64_t total_objects = 0;
    int64_t total_bytes = 0;
    int64_t audio_bytes = 0;
    int64_t image_bytes = 0;
    int64_t text_bytes = 0;
    int64_t other_bytes = 0;
    int64_t disk_objects = 0;
    int64_t disk_bytes = 0;
    bool has_disk_mismatch = false;
    int64_t waveform_cache_bytes = 0;
    int64_t database_bytes = 0;
    int64_t orphaned_count = 0;
    int64_t orphaned_bytes = 0;
};

struct CasVerifyMismatch {
    std::string file_hash;
    std::string reason; // "missing", "hash_mismatch", "read_error", "invalid_hash", "untracked"
    std::optional<std::string> expected_hash;
    std::optional<std::string> actual_hash;
    std::optional<std::string> path;
};

struct CasVerifyAllResult {
    int64_t checked = 0;
    int64_t valid = 0;
    int64_t missing = 0;
    int64_t corrupted = 0;
    int64_t untracked = 0;
    std::vector<CasVerifyMismatch> mismatches;
};

struct OrphanSourceDataInfo {
    std::string id;
    std::string source_type;
    std::string original_path;
    std::string created_at;
    std::string note;
};

struct OrphanItem {
    std::string file_hash;
    std::string source; // "db_orphan" | "disk_untracked" | "prune_staging"
    std::optional<std::string> path;
    bool file_exists = false;
    int64_t file_size = 0;
    std::string mime_type;
    std::string asset_type;
    std::optional<std::string> created_at;
    std::vector<OrphanSourceDataInfo> source_data;
    json inspection = nullptr;
};

struct CasPruneFailedFile {
    std::string file_hash;
    std::string source; // "db_orphan" | "disk_untracked" | "prune_staging"
    std::string path;
    std::string stage; // "stage_rename" | "remove" | "cleanup_staging" | "restore_staging"
    std::string reason;
};

struct CasPruneOptions {
    bool prune_unreferenced_audio = false;
    bool prune_unreferenced_images = false;
    bool prune_unreferenced_texts = false;

    bool any_entity_gc() const {
        return prune_unreferenced_audio || prune_unreferenced_images || prune_unreferenced_texts;
    }
};

struct CasPruneOrphansResult {
    bool dry_run = false;
    int64_t deleted_count = 0;
    int64_t freed_bytes = 0;
    int64_t pruned_audio_count = 0;
    int64_t pruned_image_count = 0;
    int64_t pruned_text_count = 0;
    std::vector<std::string> pruned_audio_hashes;
    std::vector<std::string> pruned_image_hashes;
    std::vector<std::string> pruned_text_hashes;
    std::vector<OrphanItem> orphans;
    std::vector<CasPruneFailedFile> failed_files;
};

struct CasClearWaveformsResult {
    int64_t cleared_files = 0;
    int64_t freed_bytes = 0;
};

class CasMaintenanceService {
  public:
    CasMaintenanceService(IDatabaseContext &db_context,
                          std::string storage_root,
                          std::string db_path);

    tl::expected<CasStatsResult, Error> get_stats();
    tl::expected<CasVerifyAllResult, Error> verify_all();
    tl::expected<CasPruneOrphansResult, Error> prune_orphans(
        bool dry_run,
        const std::optional<std::vector<std::string>> &file_hashes = std::nullopt,
        const CasPruneOptions &options = {});
    tl::expected<CasClearWaveformsResult, Error> clear_waveforms();

    static json to_json(const CasStatsResult &res);
    static json to_json(const CasVerifyAllResult &res);
    static json to_json(const CasPruneOrphansResult &res);
    static json to_json(const CasClearWaveformsResult &res);

  private:
    IDatabaseContext &m_db_context;
    std::string m_storage_root;
    std::string m_db_path;
};

} // namespace lyra
