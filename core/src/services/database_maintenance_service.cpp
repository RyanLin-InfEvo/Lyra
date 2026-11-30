// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "services/database_maintenance_service.h"

#include <SQLiteCpp/SQLiteCpp.h>
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <sqlite3.h>
#include <utility>
#include <vector>

#include "services/database_context.h"
#include "utils/sqlite_helper.h"
#include "utils/utf8_helper.h"

namespace lyra {

namespace fs = std::filesystem;

namespace {

constexpr uint32_t kWalMagicLittleEndian = 0x377f0682U;
constexpr uint32_t kWalMagicBigEndian = 0x377f0683U;
constexpr uint32_t kWalFormatVersion = 3007000U;
constexpr size_t kWalHeaderSize = 32;
constexpr size_t kWalFrameHeaderSize = 24;
constexpr size_t kShmWalIndexHdrSize = 48;
constexpr size_t kShmMinHeaderBytes = 136; // 2 * WalIndexHdr (96) + WalCkptInfo (40)

uint32_t read_be32(const uint8_t *buf) {
    return (static_cast<uint32_t>(buf[0]) << 24) |
           (static_cast<uint32_t>(buf[1]) << 16) |
           (static_cast<uint32_t>(buf[2]) << 8) |
           static_cast<uint32_t>(buf[3]);
}

uint32_t read_le32(const uint8_t *buf) {
    return static_cast<uint32_t>(buf[0]) |
           (static_cast<uint32_t>(buf[1]) << 8) |
           (static_cast<uint32_t>(buf[2]) << 16) |
           (static_cast<uint32_t>(buf[3]) << 24);
}

uint32_t read_native_u32(const uint8_t *buf) {
    uint32_t v = 0;
    std::memcpy(&v, buf, sizeof(v));
    return v;
}

bool is_valid_sqlite_page_size(uint32_t page_size) {
    return page_size >= 512U && page_size <= 65536U && (page_size & (page_size - 1U)) == 0U;
}

int64_t safe_regular_file_size(const fs::path &path) {
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(path, ec);
    if (ec || !fs::is_regular_file(st) || fs::is_symlink(st)) {
        return 0;
    }
    const auto sz = fs::file_size(path, ec);
    return ec ? 0 : static_cast<int64_t>(sz);
}

// SQLite WAL cumulative checksum algorithm (official specification).
void wal_checksum_bytes(bool big_endian_words,
                        const uint8_t *data,
                        size_t n_bytes,
                        uint32_t &s0,
                        uint32_t &s1) {
    for (size_t i = 0; i + 8 <= n_bytes; i += 8) {
        const uint32_t w0 = big_endian_words ? read_be32(data + i) : read_le32(data + i);
        const uint32_t w1 = big_endian_words ? read_be32(data + i + 4) : read_le32(data + i + 4);
        s0 += w0 + s1;
        s1 += w1 + s0;
    }
}

// Attempts to read uncheckpointed committed frame count (mxFrame - nBackfill) from lyra.db-shm
// WAL-index header without mutating WAL state. Returns std::nullopt if -shm is absent/inconsistent.
std::optional<int64_t> try_read_uncheckpointed_frames_from_shm(
    const fs::path &shm_path, const uint8_t *wal_salt_bytes) {
    if (safe_regular_file_size(shm_path) < static_cast<int64_t>(kShmMinHeaderBytes)) {
        return std::nullopt;
    }

    std::ifstream in(shm_path, std::ios::binary);
    if (!in.is_open()) {
        return std::nullopt;
    }

    uint8_t buf[kShmMinHeaderBytes];
    in.read(reinterpret_cast<char *>(buf), kShmMinHeaderBytes);
    if (in.gcount() != static_cast<std::streamsize>(kShmMinHeaderBytes)) {
        return std::nullopt;
    }

    const uint8_t *hdr1 = buf;
    const uint8_t *hdr2 = buf + kShmWalIndexHdrSize;
    const uint8_t *ckpt_info = buf + (2 * kShmWalIndexHdrSize);

    // SQLite atomic WAL-index consistency invariant: both WalIndexHdr copies must match identically
    if (std::memcmp(hdr1, hdr2, kShmWalIndexHdrSize) != 0) {
        return std::nullopt;
    }

    const uint32_t version = read_native_u32(hdr1 + 0);
    const uint8_t is_init = hdr1[12];
    if (version != kWalFormatVersion || is_init != 1U) {
        return std::nullopt;
    }

    // Verify aSalt[2] (bytes 32..39 of WalIndexHdr) matches the active -wal header salt
    if (std::memcmp(hdr1 + 32, wal_salt_bytes, 8) != 0) {
        return std::nullopt;
    }

    const uint32_t mx_frame = read_native_u32(hdr1 + 16);
    const uint32_t n_backfill = read_native_u32(ckpt_info + 0);
    return (mx_frame > n_backfill) ? static_cast<int64_t>(mx_frame - n_backfill) : 0;
}

// Pure read-only SQLite uncheckpointed WAL frame counter:
// 1. Prefers -shm WAL-index (mxFrame - nBackfill) so already-backfilled PASSIVE checkpoint frames
//    and uncommitted/rolled-back frames are accurately excluded.
// 2. Falls back to validating -wal cumulative frame checksums and commit boundaries (db_size != 0)
//    when -shm is absent.
int64_t count_wal_frames_readonly(const fs::path &wal_path, const fs::path &shm_path) {
    const int64_t wal_size = safe_regular_file_size(wal_path);
    if (wal_size < static_cast<int64_t>(kWalHeaderSize)) {
        return 0;
    }

    std::ifstream in(wal_path, std::ios::binary);
    if (!in.is_open()) {
        return 0;
    }

    uint8_t header[kWalHeaderSize];
    in.read(reinterpret_cast<char *>(header), kWalHeaderSize);
    if (in.gcount() != static_cast<std::streamsize>(kWalHeaderSize)) {
        return 0;
    }

    const uint32_t magic = read_be32(header);
    const uint32_t format_ver = read_be32(header + 4);
    const uint32_t page_size = read_be32(header + 8);
    if ((magic != kWalMagicLittleEndian && magic != kWalMagicBigEndian) ||
        format_ver != kWalFormatVersion ||
        !is_valid_sqlite_page_size(page_size)) {
        return 0;
    }

    const bool big_endian_cksum = (magic == kWalMagicBigEndian);
    uint32_t s0 = 0;
    uint32_t s1 = 0;
    wal_checksum_bytes(big_endian_cksum, header, 24, s0, s1);
    if (s0 != read_be32(header + 24) || s1 != read_be32(header + 28)) {
        return 0;
    }

    // Fast, exact path via -shm WAL-index (handles PASSIVE checkpoint backfill & rollbacks)
    if (auto shm_frames = try_read_uncheckpointed_frames_from_shm(shm_path, header + 16);
        shm_frames.has_value()) {
        return *shm_frames;
    }

    // Fallback when -shm is unavailable: validate cumulative WAL checksums and commit markers
    const uint32_t header_salt1 = read_be32(header + 16);
    const uint32_t header_salt2 = read_be32(header + 20);

    const int64_t frame_stride = static_cast<int64_t>(kWalFrameHeaderSize) + static_cast<int64_t>(page_size);
    const int64_t max_frames = (wal_size - static_cast<int64_t>(kWalHeaderSize)) / frame_stride;

    int64_t committed_frames = 0;
    std::vector<uint8_t> frame_buf(static_cast<size_t>(frame_stride));
    for (int64_t i = 0; i < max_frames; ++i) {
        in.read(reinterpret_cast<char *>(frame_buf.data()), static_cast<std::streamsize>(frame_buf.size()));
        if (in.gcount() != static_cast<std::streamsize>(frame_buf.size())) {
            break;
        }

        const uint32_t pgno = read_be32(frame_buf.data() + 0);
        const uint32_t db_size = read_be32(frame_buf.data() + 4);
        const uint32_t frame_salt1 = read_be32(frame_buf.data() + 8);
        const uint32_t frame_salt2 = read_be32(frame_buf.data() + 12);
        const uint32_t expected_cksum0 = read_be32(frame_buf.data() + 16);
        const uint32_t expected_cksum1 = read_be32(frame_buf.data() + 20);
        if (pgno == 0U || frame_salt1 != header_salt1 || frame_salt2 != header_salt2) {
            break;
        }

        wal_checksum_bytes(big_endian_cksum, frame_buf.data(), 8, s0, s1);
        wal_checksum_bytes(big_endian_cksum, frame_buf.data() + kWalFrameHeaderSize, page_size, s0, s1);
        if (s0 != expected_cksum0 || s1 != expected_cksum1) {
            break;
        }

        // Only frames up to a commit boundary (db_size != 0) are committed; trailing rolled-back frames are ignored
        if (db_size != 0U) {
            committed_frames = i + 1;
        }
    }

    return committed_frames;
}

std::string to_ascii_upper(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (char c : input) {
        out.push_back(static_cast<char>(std::toupper(static_cast<unsigned char>(c))));
    }
    return out;
}

std::string to_ascii_lower(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (char c : input) {
        out.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
    }
    return out;
}

int64_t query_single_int64(SQLite::Database &db, const char *sql, int64_t fallback = 0) {
    SQLite::Statement stmt(db, sql);
    int64_t val = fallback;
    if (stmt.executeStep()) {
        val = stmt.getColumn(0).getInt64();
    }
    stmt.reset();
    return val;
}

std::string query_single_string(SQLite::Database &db, const char *sql, const std::string &fallback = "") {
    SQLite::Statement stmt(db, sql);
    std::string val = fallback;
    if (stmt.executeStep() && !stmt.getColumn(0).isNull()) {
        val = stmt.getColumn(0).getString();
    }
    stmt.reset();
    return val;
}

json serialize_sqlite_column(const SQLite::Column &col) {
    if (col.isNull()) {
        return nullptr;
    }
    const int col_type = col.getType();
    if (col_type == SQLite::INTEGER) {
        return col.getInt64();
    }
    if (col_type == SQLite::FLOAT) {
        const double d = col.getDouble();
        if (std::isnan(d) || std::isinf(d)) {
            return nullptr;
        }
        return d;
    }
    if (col_type == SQLite::TEXT) {
        std::string text = col.getString();
        if (utils::is_valid_utf8(text)) {
            return text;
        }
        return "<BINARY TEXT " + std::to_string(text.size()) + " bytes>";
    }
    if (col_type == SQLite::BLOB) {
        return "<BLOB " + std::to_string(col.getBytes()) + " bytes>";
    }
    return nullptr;
}

} // namespace

const AllowedTableSpec *DatabaseMaintenanceService::find_allowed_table(std::string_view table_name) noexcept {
    for (const auto &spec : kAllowedTables) {
        if (spec.name == table_name) {
            return &spec;
        }
    }
    return nullptr;
}

DatabaseMaintenanceService::DatabaseMaintenanceService(IDatabaseContext &db_context, std::string db_path)
    : m_db_context(db_context), m_db_path(std::move(db_path)) {}

tl::expected<DatabaseStatsResult, Error> DatabaseMaintenanceService::get_stats() {
    try {
        auto &db = m_db_context.get_db();
        DatabaseStatsResult res;

        res.database_path = m_db_path.empty() ? "" : fs::path(m_db_path).lexically_normal().string();
        res.database_size_bytes = safe_regular_file_size(m_db_path);
        res.wal_size_bytes = m_db_path.empty() ? 0 : safe_regular_file_size(m_db_path + "-wal");
        res.wal_uncommitted_pages =
            m_db_path.empty() ? 0 : count_wal_frames_readonly(m_db_path + "-wal", m_db_path + "-shm");

        res.page_size_bytes = query_single_int64(db, "PRAGMA page_size;", 4096);
        res.page_count = query_single_int64(db, "PRAGMA page_count;", 0);
        const int64_t freelist_count = query_single_int64(db, "PRAGMA freelist_count;", 0);
        res.reclaimable_size_bytes = freelist_count * res.page_size_bytes;

        res.schema_version = query_single_int64(db, "PRAGMA user_version;", 0);
        res.sqlite_version = query_single_string(db, "SELECT sqlite_version();", "");
        res.journal_mode = to_ascii_upper(query_single_string(db, "PRAGMA journal_mode;", ""));

        {
            std::lock_guard<std::mutex> lock(m_integrity_mutex);
            res.integrity_status = m_last_integrity_status;
        }

        res.table_stats.reserve(kAllowedTables.size());
        for (const auto &spec : kAllowedTables) {
            const std::string quoted = SqliteHelper::quote_identifier(spec.name);
            const std::string sql = "SELECT COUNT(*) FROM " + quoted;
            const int64_t count = query_single_int64(db, sql.c_str(), 0);
            res.table_stats.push_back(TableStatEntry{
                .table_name = std::string(spec.name),
                .record_count = count,
                .role = std::string(spec.role),
                .is_junction = spec.is_junction,
                .details = std::nullopt,
            });
        }

        return res;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to query database stats: ") + e.what()});
    }
}

tl::expected<TableBrowseResult, Error> DatabaseMaintenanceService::browse_table(
    std::string_view table_name,
    int offset,
    int limit,
    const std::optional<std::string> &search) {
    // 1. Strict compile-time static whitelist enforcement (SQL injection defense)
    const AllowedTableSpec *spec = find_allowed_table(table_name);
    if (!spec) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Table '" + std::string(table_name) + "' is not in the allowed table whitelist."});
    }

    if (offset < 0) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "Parameter 'offset' must be >= 0."});
    }
    if (limit < MIN_BROWSE_LIMIT || limit > MAX_BROWSE_LIMIT) {
        return tl::unexpected(Error{
            ErrorType::OutOfRange,
            "Parameter 'limit' must be between " + std::to_string(MIN_BROWSE_LIMIT) +
                " and " + std::to_string(MAX_BROWSE_LIMIT) + "."});
    }

    try {
        auto &db = m_db_context.get_db();
        // Always build SQL exclusively from the compile-time literal spec->name
        const std::string quoted_table = SqliteHelper::quote_identifier(spec->name);

        TableBrowseResult res;
        res.table = std::string(spec->name);
        res.offset = offset;
        res.limit = limit;

        // 2. Discover real table columns via PRAGMA table_info
        {
            SQLite::Statement info_stmt(db, "PRAGMA table_info(" + quoted_table + ");");
            while (info_stmt.executeStep()) {
                res.columns.push_back(info_stmt.getColumn("name").getString());
            }
            info_stmt.reset();
        }

        // 3. Unfiltered table total
        res.table_total = query_single_int64(db, ("SELECT COUNT(*) FROM " + quoted_table).c_str(), 0);

        // 4. Optional full-column search clause (escaped LIKE on every column)
        const bool has_search = search.has_value() && !search->empty();
        std::string where_clause;
        std::string like_pattern;
        if (has_search && !res.columns.empty()) {
            like_pattern = "%" + SqliteHelper::escape_like(*search, '\\') + "%";
            where_clause = " WHERE ";
            for (size_t i = 0; i < res.columns.size(); ++i) {
                if (i > 0) {
                    where_clause += " OR ";
                }
                where_clause += "CAST(" + SqliteHelper::quote_identifier(res.columns[i]) +
                                R"( AS TEXT) LIKE ? ESCAPE '\')";
            }
        }

        if (has_search && !res.columns.empty()) {
            SQLite::Statement count_stmt(db, "SELECT COUNT(*) FROM " + quoted_table + where_clause);
            for (size_t i = 0; i < res.columns.size(); ++i) {
                count_stmt.bind(static_cast<int>(i + 1), like_pattern);
            }
            if (count_stmt.executeStep()) {
                res.total = count_stmt.getColumn(0).getInt64();
            }
            count_stmt.reset();
        } else {
            res.total = res.table_total;
        }

        // 5. Fetch paginated rows with deterministic rowid ordering
        const std::string select_sql =
            "SELECT * FROM " + quoted_table + where_clause + " ORDER BY rowid ASC LIMIT ? OFFSET ?";
        SQLite::Statement select_stmt(db, select_sql);
        int bind_idx = 1;
        if (has_search && !res.columns.empty()) {
            for (size_t i = 0; i < res.columns.size(); ++i) {
                select_stmt.bind(bind_idx++, like_pattern);
            }
        }
        select_stmt.bind(bind_idx++, limit);
        select_stmt.bind(bind_idx, offset);

        const int col_count = select_stmt.getColumnCount();
        while (select_stmt.executeStep()) {
            json row_obj = json::object();
            for (int c = 0; c < col_count; ++c) {
                const char *col_name = select_stmt.getColumnName(c);
                row_obj[col_name] = serialize_sqlite_column(select_stmt.getColumn(c));
            }
            res.rows.push_back(std::move(row_obj));
        }
        select_stmt.reset();

        return res;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to browse table: ") + e.what()});
    }
}

tl::expected<DatabaseCheckpointResult, Error> DatabaseMaintenanceService::checkpoint() {
    if (m_db_context.is_in_transaction()) {
        return tl::unexpected(Error{
            ErrorType::Conflict,
            "Cannot execute WAL checkpoint while a database transaction is active."});
    }

    try {
        auto &db = m_db_context.get_db();
        DatabaseCheckpointResult res;

        SQLite::Statement stmt(db, "PRAGMA wal_checkpoint(TRUNCATE);");
        if (stmt.executeStep()) {
            const int busy = stmt.getColumn(0).getInt();
            const int64_t log_frames = stmt.getColumn(1).getInt64();
            const int64_t ckpt_frames = stmt.getColumn(2).getInt64();
            res.busy = (busy != 0);
            res.log_frames = log_frames;
            res.checkpointed_frames = ckpt_frames;
            res.remaining_frames = (log_frames >= 0 && ckpt_frames >= 0 && log_frames >= ckpt_frames)
                                       ? (log_frames - ckpt_frames)
                                       : 0;
        }
        stmt.reset();

        res.wal_size_bytes = m_db_path.empty() ? 0 : safe_regular_file_size(m_db_path + "-wal");
        return res;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("WAL checkpoint failed: ") + e.what()});
    }
}

tl::expected<DatabaseVacuumResult, Error> DatabaseMaintenanceService::vacuum() {
    if (m_db_context.is_in_transaction()) {
        return tl::unexpected(Error{
            ErrorType::Conflict,
            "Cannot execute VACUUM while a database transaction is active."});
    }

    try {
        auto &db = m_db_context.get_db();
        DatabaseVacuumResult res;
        auto measure_total_db_wal_bytes = [&]() -> int64_t {
            if (m_db_path.empty()) {
                return 0;
            }
            return safe_regular_file_size(m_db_path) + safe_regular_file_size(m_db_path + "-wal");
        };

        res.size_before_bytes = measure_total_db_wal_bytes();

        db.exec("VACUUM;");

        // Truncate WAL after VACUUM so physical main DB file reflects compacted size in WAL mode.
        try {
            SQLite::Statement ckpt(db, "PRAGMA wal_checkpoint(TRUNCATE);");
            if (ckpt.executeStep()) {
                res.checkpoint_busy = (ckpt.getColumn(0).getInt() != 0);
            }
            ckpt.reset();
        } catch (...) {
            res.checkpoint_busy = true;
        }

        res.size_after_bytes = measure_total_db_wal_bytes();
        res.reclaimed_bytes = (res.size_before_bytes > res.size_after_bytes)
                                  ? (res.size_before_bytes - res.size_after_bytes)
                                  : 0;
        return res;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Database VACUUM failed: ") + e.what()});
    }
}

tl::expected<DatabaseIntegrityCheckResult, Error> DatabaseMaintenanceService::integrity_check() {
    try {
        auto &db = m_db_context.get_db();
        DatabaseIntegrityCheckResult res;

        std::vector<std::string> messages;
        const std::string sql = "PRAGMA integrity_check(" + std::to_string(MAX_INTEGRITY_ERRORS) + ");";
        SQLite::Statement stmt(db, sql);
        while (stmt.executeStep()) {
            if (!stmt.getColumn(0).isNull()) {
                messages.push_back(stmt.getColumn(0).getString());
            }
        }
        stmt.reset();

        if (messages.size() == 1 && to_ascii_lower(messages[0]) == "ok") {
            res.ok = true;
            res.status = "OK";
            res.errors.clear();
        } else {
            res.ok = false;
            res.status = "FAILED";
            res.errors = std::move(messages);
        }

        {
            std::lock_guard<std::mutex> lock(m_integrity_mutex);
            m_last_integrity_status = res.status;
        }

        return res;
    } catch (const SQLite::Exception &e) {
        {
            std::lock_guard<std::mutex> lock(m_integrity_mutex);
            m_last_integrity_status = "FAILED";
        }
        if (e.getErrorCode() == SQLITE_CORRUPT || e.getErrorCode() == SQLITE_NOTADB) {
            DatabaseIntegrityCheckResult res;
            res.ok = false;
            res.status = "FAILED";
            res.errors.emplace_back(e.what());
            return res;
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Integrity check failed: ") + e.what()});
    } catch (const std::exception &e) {
        {
            std::lock_guard<std::mutex> lock(m_integrity_mutex);
            m_last_integrity_status = "FAILED";
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Integrity check failed: ") + e.what()});
    }
}

json DatabaseMaintenanceService::to_json(const DatabaseStatsResult &res) {
    json tables_arr = json::array();
    for (const auto &t : res.table_stats) {
        tables_arr.push_back(json{
            {"table_name", t.table_name},
            {"record_count", t.record_count},
            {"role", t.role},
            {"is_junction", t.is_junction},
            {"details", t.details.has_value() ? json(*t.details) : json(nullptr)},
        });
    }
    return json{
        {"database_path", res.database_path},
        {"database_size_bytes", res.database_size_bytes},
        {"wal_size_bytes", res.wal_size_bytes},
        {"wal_uncommitted_pages", res.wal_uncommitted_pages},
        {"reclaimable_size_bytes", res.reclaimable_size_bytes},
        {"integrity_status", res.integrity_status},
        {"page_size_bytes", res.page_size_bytes},
        {"page_count", res.page_count},
        {"schema_version", res.schema_version},
        {"sqlite_version", res.sqlite_version},
        {"journal_mode", res.journal_mode},
        {"table_stats", std::move(tables_arr)},
    };
}

json DatabaseMaintenanceService::to_json(const TableBrowseResult &res) {
    return json{
        {"table", res.table},
        {"columns", res.columns},
        {"rows", res.rows},
        {"total", res.total},
        {"table_total", res.table_total},
        {"offset", res.offset},
        {"limit", res.limit},
    };
}

json DatabaseMaintenanceService::to_json(const DatabaseCheckpointResult &res) {
    return json{
        {"busy", res.busy},
        {"log_frames", res.log_frames},
        {"checkpointed_frames", res.checkpointed_frames},
        {"remaining_frames", res.remaining_frames},
        {"wal_size_bytes", res.wal_size_bytes},
    };
}

json DatabaseMaintenanceService::to_json(const DatabaseVacuumResult &res) {
    return json{
        {"size_before_bytes", res.size_before_bytes},
        {"size_after_bytes", res.size_after_bytes},
        {"reclaimed_bytes", res.reclaimed_bytes},
        {"checkpoint_busy", res.checkpoint_busy},
    };
}

json DatabaseMaintenanceService::to_json(const DatabaseIntegrityCheckResult &res) {
    return json{
        {"ok", res.ok},
        {"status", res.status},
        {"errors", res.errors},
    };
}

} // namespace lyra
