// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <array>
#include <cstdint>
#include <mutex>
#include <nlohmann/json.hpp>
#include <optional>
#include <string>
#include <string_view>
#include <tl/expected.hpp>
#include <vector>

#include "utils/make_error.h"

namespace lyra {

class IDatabaseContext;

using json = nlohmann::json;

struct AllowedTableSpec {
    std::string_view name;
    std::string_view role;
    bool is_junction;
};

struct TableStatEntry {
    std::string table_name;
    int64_t record_count = 0;
    std::string role;
    bool is_junction = false;
    std::optional<std::string> details;
};

struct DatabaseStatsResult {
    std::string database_path;
    int64_t database_size_bytes = 0;
    int64_t wal_size_bytes = 0;
    int64_t wal_uncommitted_pages = 0;
    int64_t reclaimable_size_bytes = 0;
    std::string integrity_status = "Unknown";
    int64_t page_size_bytes = 0;
    int64_t page_count = 0;
    int64_t schema_version = 0;
    std::string sqlite_version;
    std::string journal_mode;
    std::vector<TableStatEntry> table_stats;
};

struct TableBrowseResult {
    std::string table;
    std::vector<std::string> columns;
    std::vector<json> rows;
    int64_t total = 0;
    int64_t table_total = 0;
    int offset = 0;
    int limit = 50;
};

struct DatabaseCheckpointResult {
    bool busy = false;
    int64_t log_frames = 0;
    int64_t checkpointed_frames = 0;
    int64_t remaining_frames = 0;
    int64_t wal_size_bytes = 0;
};

struct DatabaseVacuumResult {
    int64_t size_before_bytes = 0;
    int64_t size_after_bytes = 0;
    int64_t reclaimed_bytes = 0;
    bool checkpoint_busy = false;
};

struct DatabaseIntegrityCheckResult {
    bool ok = false;
    std::string status = "FAILED";
    std::vector<std::string> errors;
};

class DatabaseMaintenanceService {
  public:
    static constexpr int DEFAULT_BROWSE_LIMIT = 50;
    static constexpr int MIN_BROWSE_LIMIT = 1;
    static constexpr int MAX_BROWSE_LIMIT = 1000;
    static constexpr int MAX_INTEGRITY_ERRORS = 100;

    // Compile-time static whitelist of all Lyra schema tables (SQL injection defense).
    static constexpr std::array<AllowedTableSpec, 21> kAllowedTables = {{
        {"Entity", "Polymorphic Entity Registry", false},
        {"Track", "Playback Track Records", false},
        {"Artist", "Creator & Performer Entities", false},
        {"Artist_Alias", "Artist Name Aliases & Legal Names", false},
        {"Album", "Release Collections", false},
        {"Work", "Musical Compositions", false},
        {"Playlist", "User Collections", false},
        {"Tag", "Classification Tags", false},
        {"Asset", "Physical CAS Blobs", false},
        {"Audio", "Decoded Audio Entities", false},
        {"Image", "Cover & Visual Assets", false},
        {"Text", "Lyrics & Text Assets", false},
        {"Source_Data", "Asset Provenance Records", false},
        {"System_Config", "Engine Configuration Store", false},
        {"Audio_Asset", "Audio ↔ Asset Links", true},
        {"Track_Artist", "Track ↔ Artist Credits", true},
        {"Track_Album", "Track ↔ Album Placements", true},
        {"Playlist_Track", "Playlist ↔ Track Entries", true},
        {"Entity_Images", "Entity ↔ Image Associations", true},
        {"Entity_Tag", "Entity ↔ Tag Assignments", true},
        {"Entity_Text", "Entity ↔ Text Associations", true},
    }};

    static const AllowedTableSpec *find_allowed_table(std::string_view table_name) noexcept;

    DatabaseMaintenanceService(IDatabaseContext &db_context, std::string db_path);

    tl::expected<DatabaseStatsResult, Error> get_stats();
    tl::expected<TableBrowseResult, Error> browse_table(
        std::string_view table_name,
        int offset,
        int limit,
        const std::optional<std::string> &search);
    tl::expected<DatabaseCheckpointResult, Error> checkpoint();
    tl::expected<DatabaseVacuumResult, Error> vacuum();
    tl::expected<DatabaseIntegrityCheckResult, Error> integrity_check();

    static json to_json(const DatabaseStatsResult &res);
    static json to_json(const TableBrowseResult &res);
    static json to_json(const DatabaseCheckpointResult &res);
    static json to_json(const DatabaseVacuumResult &res);
    static json to_json(const DatabaseIntegrityCheckResult &res);

  private:
    IDatabaseContext &m_db_context;
    std::string m_db_path;
    mutable std::mutex m_integrity_mutex;
    std::string m_last_integrity_status = "Unknown";
};

} // namespace lyra
