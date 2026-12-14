// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "services/cas_maintenance_service.h"

#include <SQLiteCpp/SQLiteCpp.h>
#include <algorithm>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <sqlite3.h>
#include <system_error>
#include <unordered_map>
#include <unordered_set>
#include <utility>

#include "services/audio_decoder.h"
#include "services/database_context.h"
#include "utils/audio_helper.h"
#include "utils/sha256.h"
#include "utils/sqlite_helper.h"
#include "utils/storage_helper.h"
#include "utils/utf8_helper.h"
#include "utils/uuid_generator.h"

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <cerrno>
#include <fcntl.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/fs.h>
#include <sys/syscall.h>
#endif
#ifdef __APPLE__
#include <cstdio>
#endif
#endif

namespace lyra {

namespace fs = std::filesystem;

namespace {

constexpr size_t kTextPreviewMaxBytes = 512;
constexpr std::string_view kPruneStagingPrefix = ".tmp_prune_";
constexpr size_t kUuidStringLength = 36;
constexpr int kMaxStagingNameAttempts = 4;

std::string to_ascii_lower(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (char c : input) {
        out.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
    }
    return out;
}

bool is_valid_sha256_hex(std::string_view value) {
    if (value.size() != 64) {
        return false;
    }
    for (char c : value) {
        if (!std::isxdigit(static_cast<unsigned char>(c))) {
            return false;
        }
    }
    return true;
}

bool is_uuid_shape(std::string_view value) {
    if (value.size() != kUuidStringLength) {
        return false;
    }
    for (size_t i = 0; i < kUuidStringLength; ++i) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (value[i] != '-') {
                return false;
            }
        } else if (!std::isxdigit(static_cast<unsigned char>(value[i]))) {
            return false;
        }
    }
    return true;
}

bool is_prune_staging_filename(std::string_view filename) {
    if (filename.rfind(kPruneStagingPrefix, 0) != 0) {
        return false;
    }
    const std::string_view rest = filename.substr(kPruneStagingPrefix.size());
    if (rest.size() < kUuidStringLength || !is_uuid_shape(rest.substr(0, kUuidStringLength))) {
        return false;
    }
    return rest.size() == kUuidStringLength ||
           (rest[kUuidStringLength] == '_' && rest.size() > kUuidStringLength + 1);
}

std::optional<std::string> parse_prune_staging_original_filename(std::string_view staged_filename) {
    if (!is_prune_staging_filename(staged_filename)) {
        return std::nullopt;
    }
    const std::string_view rest = staged_filename.substr(kPruneStagingPrefix.size());
    if (rest.size() <= kUuidStringLength + 1) {
        return std::nullopt;
    }
    const std::string_view orig = rest.substr(kUuidStringLength + 1);
    if (orig == "." || orig == ".." ||
        orig.find('/') != std::string_view::npos ||
        orig.find('\\') != std::string_view::npos ||
        orig.find('\0') != std::string_view::npos) {
        return std::nullopt;
    }
    return std::string(orig);
}

// Always preserves the full original filename so crash recovery can map the staging file
// back to its exact canonical target; if the resulting filename exceeds the filesystem limit,
// staging fails cleanly with ENAMETOOLONG and the DB savepoint rolls back untouched.
fs::path make_prune_staging_path(const fs::path &original_path) {
    const std::string token = UuidGenerator::generate_v4();
    const std::string orig_name = original_path.filename().string();
    std::string staged_name;
    staged_name.reserve(kPruneStagingPrefix.size() + token.size() + 1 + orig_name.size());
    staged_name.append(kPruneStagingPrefix);
    staged_name.append(token);
    staged_name.push_back('_');
    staged_name.append(orig_name);
    return original_path.parent_path() / staged_name;
}

std::string normalize_staging_registry_key(const fs::path &path) {
    std::error_code ec;
    const fs::path parent = path.parent_path();
    if (!parent.empty()) {
        const fs::path canonical_parent = fs::weakly_canonical(parent, ec);
        if (!ec) {
            return (canonical_parent / path.filename()).lexically_normal().string();
        }
    }
    return path.lexically_normal().string();
}

std::pair<std::mutex &, std::unordered_set<std::string> &> active_prune_staging_registry() {
    static std::mutex mu;
    static std::unordered_set<std::string> paths;
    return {mu, paths};
}

class ActiveStagedPathsGuard {
  public:
    ActiveStagedPathsGuard() = default;
    ActiveStagedPathsGuard(const ActiveStagedPathsGuard &) = delete;
    ActiveStagedPathsGuard &operator=(const ActiveStagedPathsGuard &) = delete;

    ~ActiveStagedPathsGuard() {
        if (m_owned.empty()) {
            return;
        }
        auto [mu, registry] = active_prune_staging_registry();
        std::lock_guard<std::mutex> lock(mu);
        for (const auto &key : m_owned) {
            registry.erase(key);
        }
    }

    static bool is_tracked(const fs::path &path) {
        const std::string key = normalize_staging_registry_key(path);
        auto [mu, registry] = active_prune_staging_registry();
        std::lock_guard<std::mutex> lock(mu);
        return registry.count(key) > 0;
    }

    bool try_track(const fs::path &path) {
        const std::string key = normalize_staging_registry_key(path);
        auto [mu, registry] = active_prune_staging_registry();
        std::lock_guard<std::mutex> lock(mu);
        if (!registry.insert(key).second) {
            return false;
        }
        try {
            m_owned.push_back(key);
        } catch (...) {
            registry.erase(key);
            throw;
        }
        return true;
    }

    void untrack(const fs::path &path) {
        const std::string key = normalize_staging_registry_key(path);
        auto [mu, registry] = active_prune_staging_registry();
        std::lock_guard<std::mutex> lock(mu);
        auto it = std::find(m_owned.begin(), m_owned.end(), key);
        if (it == m_owned.end()) {
            return;
        }
        m_owned.erase(it);
        registry.erase(key);
    }

  private:
    std::vector<std::string> m_owned;
};

struct StagedPruneFile {
    std::string file_hash;
    std::string source; // "db_orphan" | "disk_untracked" | "prune_staging"
    fs::path original_path;
    fs::path staged_path;
    int64_t file_size = 0;
    bool remove_failed = false;
    std::optional<OrphanItem> staging_orphan_item;
};

enum class CanonicalPrefixStatus {
    kVerifiedMatch,
    kUnverifiedOnly,
    kAbsent,
    kError,
};

struct CanonicalPrefixResult {
    CanonicalPrefixStatus status = CanonicalPrefixStatus::kAbsent;
    std::string error;
};

// Scans a CAS shard without following symlinks and requires at least one matching regular file
// whose SHA-256 digest matches exact_hash before treating the canonical slot as satisfied.
CanonicalPrefixResult inspect_canonical_prefix(const fs::path &dir, const std::string &exact_hash) {
    if (exact_hash.empty()) {
        return {CanonicalPrefixStatus::kError, "Canonical hash prefix must not be empty."};
    }
    std::error_code dir_ec;
    const fs::file_status dir_st = fs::symlink_status(dir, dir_ec);
    if (dir_ec == std::errc::no_such_file_or_directory || (!dir_ec && dir_st.type() == fs::file_type::not_found)) {
        return {CanonicalPrefixStatus::kAbsent, ""};
    }
    if (dir_ec) {
        return {CanonicalPrefixStatus::kError,
                "Failed to inspect shard directory '" + dir.string() + "': " + dir_ec.message()};
    }
    if (fs::is_symlink(dir_st) || !fs::is_directory(dir_st)) {
        return {CanonicalPrefixStatus::kError,
                "CAS shard path is a symlink or not a directory: " + dir.string()};
    }

    const std::string expected_lower = to_ascii_lower(exact_hash);
    bool saw_stat_error = false;
    std::string first_stat_error;
    bool saw_unverified_regular = false;
    std::string first_unverified_error;

    std::error_code iter_ec;
    fs::directory_iterator it(dir, iter_ec);
    if (iter_ec) {
        return {CanonicalPrefixStatus::kError,
                "Failed to open shard directory '" + dir.string() + "': " + iter_ec.message()};
    }
    for (; !iter_ec && it != fs::directory_iterator(); it.increment(iter_ec)) {
        const fs::path entry_path = it->path();
        const std::string filename = entry_path.filename().string();
        if (filename.rfind(exact_hash, 0) != 0 ||
            (filename.size() != exact_hash.size() && filename[exact_hash.size()] != '.')) {
            continue;
        }
        std::error_code st_ec;
        const fs::file_status st = it->symlink_status(st_ec);
        if (st_ec == std::errc::no_such_file_or_directory) {
            continue;
        }
        if (st_ec) {
            if (!saw_stat_error) {
                saw_stat_error = true;
                first_stat_error =
                    "Failed to stat canonical candidate '" + entry_path.string() + "': " + st_ec.message();
            }
            continue;
        }
        if (fs::is_symlink(st) || !fs::is_regular_file(st)) {
            continue;
        }
        const std::string actual_hash = utils::Sha256::hash_file(entry_path.string());
        if (!actual_hash.empty() && to_ascii_lower(actual_hash) == expected_lower) {
            return {CanonicalPrefixStatus::kVerifiedMatch, ""};
        }
        if (!saw_unverified_regular) {
            saw_unverified_regular = true;
            first_unverified_error =
                actual_hash.empty()
                    ? "Existing canonical file could not be hashed for SHA-256 verification; preserving staged copy."
                    : "Existing canonical file failed SHA-256 verification; preserving staged copy.";
        }
    }
    if (iter_ec) {
        return {CanonicalPrefixStatus::kError,
                "Failed to scan shard directory '" + dir.string() + "': " + iter_ec.message()};
    }
    if (saw_stat_error) {
        return {CanonicalPrefixStatus::kError, first_stat_error};
    }
    if (saw_unverified_regular) {
        return {CanonicalPrefixStatus::kUnverifiedOnly, first_unverified_error};
    }
    return {CanonicalPrefixStatus::kAbsent, ""};
}

enum class RestoreOutcome {
    kRestored,
    kRemovedDuplicate,
    kAlreadyGone,
    kFailed,
};

struct RestoreResult {
    RestoreOutcome outcome = RestoreOutcome::kAlreadyGone;
    std::string error;
};

RestoreResult remove_duplicate_staging_copy(const fs::path &staged_path) {
    std::error_code rm_ec;
    const bool removed = fs::remove(staged_path, rm_ec);
    if (rm_ec) {
        return {RestoreOutcome::kFailed,
                "Target file already exists, but failed to remove staging copy: " + rm_ec.message()};
    }
    if (!removed) {
        return {RestoreOutcome::kAlreadyGone, ""};
    }
    return {RestoreOutcome::kRemovedDuplicate, ""};
}

RestoreResult handle_existing_restore_destination(const fs::path &staged_path, const fs::path &original_path) {
    std::error_code dst_ec;
    const fs::file_status dst_st = fs::symlink_status(original_path, dst_ec);
    if (dst_ec) {
        return {RestoreOutcome::kFailed,
                "Restore target already exists, but status check failed: " + dst_ec.message()};
    }
    if (fs::is_symlink(dst_st) || !fs::is_regular_file(dst_st)) {
        return {RestoreOutcome::kFailed,
                "Restore target is occupied by a symlink or non-regular file; preserving staged copy."};
    }
    const std::string staged_hash = utils::Sha256::hash_file(staged_path.string());
    const std::string target_hash = utils::Sha256::hash_file(original_path.string());
    if (staged_hash.empty() || target_hash.empty()) {
        return {RestoreOutcome::kFailed,
                "Restore target already exists, but SHA-256 verification failed; preserving staged copy."};
    }
    if (to_ascii_lower(staged_hash) != to_ascii_lower(target_hash)) {
        return {RestoreOutcome::kFailed,
                "Restore target already exists with different SHA-256 content; preserving staged copy."};
    }
    return remove_duplicate_staging_copy(staged_path);
}

// Restores a staged sibling file back to original_path without ever overwriting an existing entry
// (including dangling symlinks) and without falling back to overwrite-existing file copy.
RestoreResult restore_staged_file_no_overwrite(const fs::path &staged_path, const fs::path &original_path) {
    std::error_code st_ec;
    const fs::file_status st = fs::symlink_status(staged_path, st_ec);
    if (st_ec == std::errc::no_such_file_or_directory || (!st_ec && !fs::exists(st))) {
        return {RestoreOutcome::kAlreadyGone, ""};
    }
    if (st_ec) {
        return {RestoreOutcome::kFailed, st_ec.message()};
    }
    if (fs::is_symlink(st) || !fs::is_regular_file(st)) {
        return {RestoreOutcome::kFailed, "Staged prune entry is not a regular file."};
    }

    auto check_staged_vanished = [&]() -> bool {
        std::error_code post_ec;
        const fs::file_status post_st = fs::symlink_status(staged_path, post_ec);
        return post_ec == std::errc::no_such_file_or_directory || (!post_ec && !fs::exists(post_st));
    };

#ifdef _WIN32
    if (::MoveFileExW(staged_path.c_str(), original_path.c_str(), 0) != 0) {
        return {RestoreOutcome::kRestored, ""};
    }
    const DWORD win_err = ::GetLastError();
    if (win_err == ERROR_FILE_EXISTS || win_err == ERROR_ALREADY_EXISTS) {
        return handle_existing_restore_destination(staged_path, original_path);
    }
    if (check_staged_vanished()) {
        return {RestoreOutcome::kAlreadyGone, ""};
    }
    return {RestoreOutcome::kFailed, std::error_code(static_cast<int>(win_err), std::system_category()).message()};
#else
#if defined(__linux__) && defined(SYS_renameat2) && defined(RENAME_NOREPLACE)
    if (::syscall(SYS_renameat2, AT_FDCWD, staged_path.c_str(), AT_FDCWD, original_path.c_str(), RENAME_NOREPLACE) == 0) {
        return {RestoreOutcome::kRestored, ""};
    } else {
        const int err = errno;
        if (err == EEXIST) {
            return handle_existing_restore_destination(staged_path, original_path);
        }
        if (err == ENOENT && check_staged_vanished()) {
            return {RestoreOutcome::kAlreadyGone, ""};
        }
        if (err != ENOSYS && err != EINVAL && err != EOPNOTSUPP) {
            return {RestoreOutcome::kFailed, std::error_code(err, std::generic_category()).message()};
        }
    }
#elif defined(__APPLE__)
    if (::renamex_np(staged_path.c_str(), original_path.c_str(), RENAME_EXCL) == 0) {
        return {RestoreOutcome::kRestored, ""};
    } else {
        const int err = errno;
        if (err == EEXIST) {
            return handle_existing_restore_destination(staged_path, original_path);
        }
        if (err == ENOENT && check_staged_vanished()) {
            return {RestoreOutcome::kAlreadyGone, ""};
        }
        if (err != ENOTSUP && err != EINVAL && err != ENOSYS) {
            return {RestoreOutcome::kFailed, std::error_code(err, std::generic_category()).message()};
        }
    }
#endif

    if (::link(staged_path.c_str(), original_path.c_str()) == 0) {
        std::error_code rm_ec;
        fs::remove(staged_path, rm_ec);
        if (rm_ec) {
            return {RestoreOutcome::kFailed,
                    "Restored target file, but failed to remove staging copy: " + rm_ec.message()};
        }
        return {RestoreOutcome::kRestored, ""};
    }

    const int err = errno;
    if (err == EEXIST) {
        return handle_existing_restore_destination(staged_path, original_path);
    }
    if (err == ENOENT && check_staged_vanished()) {
        return {RestoreOutcome::kAlreadyGone, ""};
    }
    if (err == EPERM || err == EOPNOTSUPP || err == ENOTSUP || err == ENOSYS) {
        std::error_code dst_ec;
        const fs::file_status dst_st = fs::symlink_status(original_path, dst_ec);
        if (!dst_ec && dst_st.type() != fs::file_type::not_found) {
            return handle_existing_restore_destination(staged_path, original_path);
        }
        if (dst_ec && dst_ec != std::errc::no_such_file_or_directory) {
            return {RestoreOutcome::kFailed, dst_ec.message()};
        }
        std::error_code rn_ec;
        fs::rename(staged_path, original_path, rn_ec);
        if (rn_ec) {
            if (check_staged_vanished()) {
                return {RestoreOutcome::kAlreadyGone, ""};
            }
            return {RestoreOutcome::kFailed, rn_ec.message()};
        }
        return {RestoreOutcome::kRestored, ""};
    }
    return {RestoreOutcome::kFailed, std::error_code(err, std::generic_category()).message()};
#endif
}

struct AssetSnapshot {
    std::unordered_set<std::string> exact_hashes;
    std::unordered_map<std::string, int64_t> lower_counts;
    std::unordered_map<std::string, std::vector<std::string>> exact_by_lower;
};

AssetSnapshot load_asset_snapshot(SQLite::Database &db) {
    AssetSnapshot snap;
    SQLite::Statement stmt(db, "SELECT file_hash FROM Asset");
    while (stmt.executeStep()) {
        std::string exact = stmt.getColumn(0).getString();
        const std::string lower = to_ascii_lower(exact);
        snap.lower_counts[lower]++;
        snap.exact_by_lower[lower].push_back(exact);
        snap.exact_hashes.insert(std::move(exact));
    }
    stmt.reset();
    return snap;
}

void reconcile_staged_on_failure(
    SQLite::Database &db,
    IDatabaseContext &db_context,
    std::unique_ptr<ITransaction> &tx,
    const std::vector<StagedPruneFile> &staged_files) noexcept {
    if (staged_files.empty()) {
        return;
    }
    try {
        const bool write_lock_still_held = (tx != nullptr) && (sqlite3_get_autocommit(db.getHandle()) == 0);
        if (write_lock_still_held) {
            for (auto it = staged_files.rbegin(); it != staged_files.rend(); ++it) {
                if (it->staged_path.empty()) {
                    continue;
                }
                (void)restore_staged_file_no_overwrite(it->staged_path, it->original_path);
            }
            return;
        }

        // SQLite already auto-rolled back and released BEGIN IMMEDIATE. Drop the guard to reset
        // transaction depth, then re-acquire BEGIN IMMEDIATE before touching disk; if locking fails,
        // leave files safely in staging for Phase 7d recovery rather than mutating unlocked.
        tx.reset();
        auto rec_tx = db_context.begin_transaction();
        const AssetSnapshot snap = load_asset_snapshot(db);
        std::unordered_set<std::string> restored_db_exact;
        for (auto it = staged_files.rbegin(); it != staged_files.rend(); ++it) {
            if (it->staged_path.empty()) {
                continue;
            }
            if (it->source == "db_orphan") {
                if (snap.exact_hashes.count(it->file_hash) > 0) {
                    if (restored_db_exact.count(it->file_hash) > 0) {
                        (void)restore_staged_file_no_overwrite(it->staged_path, it->original_path);
                        continue;
                    }
                    const CanonicalPrefixResult pchk =
                        inspect_canonical_prefix(it->original_path.parent_path(), it->file_hash);
                    if (pchk.status == CanonicalPrefixStatus::kAbsent) {
                        const RestoreResult rr = restore_staged_file_no_overwrite(it->staged_path, it->original_path);
                        if (rr.outcome == RestoreOutcome::kRestored) {
                            restored_db_exact.insert(it->file_hash);
                        }
                    } else if (pchk.status == CanonicalPrefixStatus::kVerifiedMatch) {
                        std::error_code rm_ec;
                        fs::remove(it->staged_path, rm_ec);
                    }
                } else {
                    std::error_code rm_ec;
                    fs::remove(it->staged_path, rm_ec);
                }
            } else {
                const std::string lower = to_ascii_lower(it->file_hash);
                if (snap.lower_counts.find(lower) != snap.lower_counts.end()) {
                    std::error_code rm_ec;
                    fs::remove(it->staged_path, rm_ec);
                } else {
                    (void)restore_staged_file_no_overwrite(it->staged_path, it->original_path);
                }
            }
        }
    } catch (...) {
        // Preserve the original transaction exception; any remaining .tmp_prune_* files stay safe on disk for retry.
    }
}

enum class StageOutcome {
    kStaged,
    kAlreadyAbsent,
    kSkippedNonRegular,
    kFailed,
};

std::pair<StageOutcome, size_t> stage_file_for_deletion(
    const fs::path &original_path,
    const std::string &path_key,
    const std::string &file_hash,
    const std::string &source,
    ActiveStagedPathsGuard &active_guard,
    std::vector<StagedPruneFile> &staged_files,
    std::vector<CasPruneFailedFile> &failed_files,
    std::unordered_map<std::string, size_t> &path_to_staged_idx,
    std::unordered_set<std::string> &failed_path_keys) {
    auto record_failure = [&](const std::string &reason) -> std::pair<StageOutcome, size_t> {
        failed_path_keys.insert(path_key);
        failed_files.push_back(CasPruneFailedFile{
            .file_hash = file_hash,
            .source = source,
            .path = original_path.string(),
            .stage = "stage_rename",
            .reason = reason,
        });
        return {StageOutcome::kFailed, 0};
    };

    std::error_code st_ec;
    const fs::file_status st = fs::symlink_status(original_path, st_ec);
    if (st_ec == std::errc::no_such_file_or_directory || (!st_ec && !fs::exists(st))) {
        return {StageOutcome::kAlreadyAbsent, 0};
    }
    if (st_ec) {
        return record_failure(st_ec.message());
    }
    if (fs::is_symlink(st) || !fs::is_regular_file(st)) {
        return {StageOutcome::kSkippedNonRegular, 0};
    }

    std::error_code sz_ec;
    const auto raw_size = fs::file_size(original_path, sz_ec);
    if (sz_ec == std::errc::no_such_file_or_directory) {
        return {StageOutcome::kAlreadyAbsent, 0};
    }
    const int64_t fsize = sz_ec ? 0 : static_cast<int64_t>(raw_size);

    fs::path staged_path;
    for (int attempt = 0; attempt < kMaxStagingNameAttempts; ++attempt) {
        fs::path candidate = make_prune_staging_path(original_path);
        if (!active_guard.try_track(candidate)) {
            continue;
        }
        std::error_code dst_ec;
        const fs::file_status dst_st = fs::symlink_status(candidate, dst_ec);
        if (dst_ec == std::errc::no_such_file_or_directory || (!dst_ec && dst_st.type() == fs::file_type::not_found)) {
            staged_path = std::move(candidate);
            break;
        }
        active_guard.untrack(candidate);
        if (dst_ec) {
            return record_failure(dst_ec.message());
        }
    }
    if (staged_path.empty()) {
        return record_failure("Failed to allocate unique prune staging filename.");
    }

    std::error_code rn_ec;
    fs::rename(original_path, staged_path, rn_ec);
    if (rn_ec) {
        active_guard.untrack(staged_path);
        if (rn_ec == std::errc::no_such_file_or_directory) {
            return {StageOutcome::kAlreadyAbsent, 0};
        }
        return record_failure(rn_ec.message());
    }

    try {
        const size_t idx = staged_files.size();
        staged_files.push_back(StagedPruneFile{
            .file_hash = file_hash,
            .source = source,
            .original_path = original_path,
            .staged_path = staged_path,
            .file_size = fsize,
            .remove_failed = false,
            .staging_orphan_item = std::nullopt,
        });
        path_to_staged_idx.emplace(path_key, idx);
        return {StageOutcome::kStaged, idx};
    } catch (...) {
        (void)restore_staged_file_no_overwrite(staged_path, original_path);
        active_guard.untrack(staged_path);
        throw;
    }
}

bool is_staging_temp_filename(std::string_view filename) {
    if (filename.rfind(".tmp_", 0) == 0) {
        return true;
    }
    constexpr std::string_view kTmpSuffix = ".tmp";
    if (filename.size() >= kTmpSuffix.size() &&
        filename.compare(filename.size() - kTmpSuffix.size(), kTmpSuffix.size(), kTmpSuffix) == 0) {
        return true;
    }
    return false;
}

std::optional<std::string> extract_exact_hash_from_filename(std::string_view filename) {
    if (filename.size() < 64) {
        return std::nullopt;
    }
    if (filename.size() > 64 && filename[64] != '.') {
        return std::nullopt;
    }
    const std::string_view prefix = filename.substr(0, 64);
    if (!is_valid_sha256_hex(prefix)) {
        return std::nullopt;
    }
    return std::string(prefix);
}

// Replaces invalid UTF-8 byte sequences (and embedded NUL) with U+FFFD so nlohmann::json::dump() never throws.
std::string sanitize_utf8_for_json(std::string_view input) {
    if (utils::is_valid_utf8(input)) {
        return std::string(input);
    }
    static constexpr std::string_view kReplacement = "\xEF\xBF\xBD";
    std::string out;
    out.reserve(input.size());

    size_t i = 0;
    const size_t n = input.size();
    while (i < n) {
        const auto c = static_cast<unsigned char>(input[i]);
        if (c >= 0x01 && c <= 0x7F) {
            out.push_back(static_cast<char>(c));
            ++i;
            continue;
        }
        size_t seq_len = 0;
        if ((c & 0xE0) == 0xC0) {
            seq_len = 2;
        } else if ((c & 0xF0) == 0xE0) {
            seq_len = 3;
        } else if ((c & 0xF8) == 0xF0) {
            seq_len = 4;
        }
        if (seq_len >= 2 && i + seq_len <= n && utils::is_valid_utf8(input.substr(i, seq_len))) {
            out.append(input.substr(i, seq_len));
            i += seq_len;
        } else {
            out.append(kReplacement);
            ++i;
        }
    }
    return out;
}

bool is_regular_non_symlink(const fs::path &path) {
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(path, ec);
    if (ec) {
        return false;
    }
    return fs::is_regular_file(st) && !fs::is_symlink(st);
}

int64_t safe_regular_file_size(const fs::path &path) {
    if (!is_regular_non_symlink(path)) {
        return 0;
    }
    std::error_code ec;
    const auto sz = fs::file_size(path, ec);
    if (ec) {
        return 0;
    }
    return static_cast<int64_t>(sz);
}

struct DiskObjectFile {
    fs::path path;
    std::string filename;
    std::optional<std::string> exact_hash;
    std::optional<std::string> lower_hash;
    bool in_canonical_shard = false;
    int64_t size_bytes = 0;
};

struct DiskScanResult {
    std::vector<DiskObjectFile> files;
    // Maps exact 64-hex hash -> indices of files located in their canonical shard objects/xx/yy/
    std::unordered_map<std::string, std::vector<size_t>> canonical_by_exact_hash;
    std::vector<fs::path> prune_staging_files;
    int64_t total_objects = 0;
    int64_t total_bytes = 0;
};

tl::expected<DiskScanResult, Error> scan_objects_directory(const std::string &storage_root) {
    DiskScanResult result;
    const fs::path objects_dir = fs::path(storage_root) / "objects";

    std::error_code ec;
    const fs::file_status root_st = fs::symlink_status(objects_dir, ec);
    if (ec == std::errc::no_such_file_or_directory || (!ec && !fs::exists(root_st))) {
        return result;
    }
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to inspect CAS objects directory: " + ec.message()});
    }
    if (fs::is_symlink(root_st) || !fs::is_directory(root_st)) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "CAS objects path is not a directory."});
    }

    fs::recursive_directory_iterator it(objects_dir, ec);
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to open CAS objects directory: " + ec.message()});
    }
    fs::recursive_directory_iterator end;

    while (it != end) {
        const fs::path entry_path = it->path();
        std::error_code status_ec;
        const fs::file_status st = fs::symlink_status(entry_path, status_ec);
        if (status_ec) {
            if (status_ec == std::errc::no_such_file_or_directory) {
                it.disable_recursion_pending();
                it.increment(ec);
                if (ec) {
                    return tl::unexpected(Error{
                        ErrorType::OperationFailed,
                        "Failed to traverse CAS objects directory: " + ec.message()});
                }
                continue;
            }
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to inspect CAS entry: " + status_ec.message()});
        }
        if (fs::is_symlink(st)) {
            std::error_code dir_ec;
            if (fs::is_directory(entry_path, dir_ec) && !dir_ec) {
                it.disable_recursion_pending();
            }
            it.increment(ec);
            if (ec) {
                return tl::unexpected(Error{
                    ErrorType::OperationFailed,
                    "Failed to traverse CAS objects directory: " + ec.message()});
            }
            continue;
        }
        if (fs::is_regular_file(st)) {
            const std::string fname = entry_path.filename().string();
            if (is_prune_staging_filename(fname)) {
                result.prune_staging_files.push_back(entry_path);
            } else if (!is_staging_temp_filename(fname)) {
                std::error_code sz_ec;
                const auto fsz = fs::file_size(entry_path, sz_ec);
                if (sz_ec) {
                    if (sz_ec == std::errc::no_such_file_or_directory) {
                        it.increment(ec);
                        if (ec) {
                            return tl::unexpected(Error{
                                ErrorType::OperationFailed,
                                "Failed to traverse CAS objects directory: " + ec.message()});
                        }
                        continue;
                    }
                    return tl::unexpected(Error{
                        ErrorType::OperationFailed,
                        "Failed to read CAS file size: " + sz_ec.message()});
                }

                DiskObjectFile file_info;
                file_info.path = entry_path;
                file_info.filename = fname;
                file_info.exact_hash = extract_exact_hash_from_filename(fname);
                if (file_info.exact_hash.has_value()) {
                    file_info.lower_hash = to_ascii_lower(*file_info.exact_hash);
                    const fs::path expected_dir =
                        utils::StorageHelper::is_valid_sha256_hex(*file_info.exact_hash)
                            ? utils::StorageHelper::resolve_cas_dir(storage_root, *file_info.exact_hash).lexically_normal()
                            : (fs::path(storage_root) / "objects" / file_info.exact_hash->substr(0, 2) / file_info.exact_hash->substr(2, 2))
                                  .lexically_normal();
                    file_info.in_canonical_shard =
                        (entry_path.parent_path().lexically_normal() == expected_dir);
                }
                file_info.size_bytes = static_cast<int64_t>(fsz);

                result.total_objects++;
                result.total_bytes += file_info.size_bytes;
                result.files.push_back(std::move(file_info));
            }
        }
        it.increment(ec);
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to traverse CAS objects directory: " + ec.message()});
        }
    }

    std::sort(result.files.begin(), result.files.end(),
              [](const DiskObjectFile &a, const DiskObjectFile &b) {
                  return a.path.string() < b.path.string();
              });
    std::sort(result.prune_staging_files.begin(), result.prune_staging_files.end(),
              [](const fs::path &a, const fs::path &b) {
                  return a.string() < b.string();
              });
    for (size_t i = 0; i < result.files.size(); ++i) {
        if (result.files[i].in_canonical_shard && result.files[i].exact_hash.has_value()) {
            result.canonical_by_exact_hash[*result.files[i].exact_hash].push_back(i);
        }
    }

    return result;
}

std::string classify_asset_category(std::string_view asset_type,
                                    std::string_view mime_type,
                                    std::string_view extension) {
    const std::string lower_type = to_ascii_lower(asset_type);
    const std::string lower_mime = to_ascii_lower(mime_type);
    const std::string lower_ext = to_ascii_lower(extension);

    if (lower_type == "audio" || lower_mime.rfind("audio/", 0) == 0) {
        return "audio";
    }
    if (lower_type == "image" || lower_type == "cover" ||
        lower_type.find("image") != std::string::npos ||
        lower_type.find("cover") != std::string::npos ||
        lower_mime.rfind("image/", 0) == 0) {
        return "image";
    }
    if (lower_type == "text" || lower_type == "lyrics" ||
        lower_mime.rfind("text/", 0) == 0) {
        return "text";
    }

    if (lower_ext == ".flac" || lower_ext == ".wav" || lower_ext == ".mp3" ||
        lower_ext == ".ogg" || lower_ext == ".opus" || lower_ext == ".m4a" ||
        lower_ext == ".aac" || lower_ext == ".alac" || lower_ext == ".aiff" ||
        lower_ext == ".aif" || lower_ext == ".wv" || lower_ext == ".ape" ||
        lower_ext == ".dsf" || lower_ext == ".dff" || lower_ext == ".webm") {
        return "audio";
    }
    if (lower_ext == ".jpg" || lower_ext == ".jpeg" || lower_ext == ".png" ||
        lower_ext == ".webp" || lower_ext == ".gif" || lower_ext == ".bmp" ||
        lower_ext == ".tiff" || lower_ext == ".tif") {
        return "image";
    }
    if (lower_ext == ".lrc" || lower_ext == ".txt" || lower_ext == ".srt" ||
        lower_ext == ".ttml" || lower_ext == ".vtt" || lower_ext == ".json" ||
        lower_ext == ".xml") {
        return "text";
    }
    return "other";
}

std::string infer_mime_from_extension(std::string_view extension) {
    const std::string ext = to_ascii_lower(extension);
    if (ext == ".flac") return "audio/flac";
    if (ext == ".wav") return "audio/wav";
    if (ext == ".mp3") return "audio/mpeg";
    if (ext == ".ogg") return "audio/ogg";
    if (ext == ".opus") return "audio/opus";
    if (ext == ".m4a" || ext == ".aac") return "audio/aac";
    if (ext == ".aiff" || ext == ".aif") return "audio/aiff";
    if (ext == ".jpg" || ext == ".jpeg") return "image/jpeg";
    if (ext == ".png") return "image/png";
    if (ext == ".webp") return "image/webp";
    if (ext == ".gif") return "image/gif";
    if (ext == ".bmp") return "image/bmp";
    if (ext == ".lrc" || ext == ".txt") return "text/plain";
    if (ext == ".srt") return "text/plain";
    if (ext == ".ttml") return "application/ttml+xml";
    return "";
}

std::string format_label_from_ext_or_mime(std::string_view mime_type, std::string_view extension) {
    if (auto fmt = utils::AudioHelper::format_from_mime_type(mime_type, extension)) {
        return *fmt;
    }
    if (!extension.empty() && extension.front() == '.') {
        std::string out;
        out.reserve(extension.size() - 1);
        for (size_t i = 1; i < extension.size(); ++i) {
            out.push_back(static_cast<char>(std::toupper(static_cast<unsigned char>(extension[i]))));
        }
        return out;
    }
    return "";
}

// Truncates a UTF-8 buffer at a valid codepoint boundary without exceeding max_bytes.
std::string truncate_utf8_prefix(const std::string &raw, size_t max_bytes) {
    if (raw.size() <= max_bytes) {
        return raw;
    }
    size_t cut = max_bytes;
    while (cut > 0 && (static_cast<unsigned char>(raw[cut]) & 0xC0) == 0x80) {
        --cut;
    }
    return raw.substr(0, cut);
}

json inspect_orphan_file(const fs::path &file_path,
                         std::string_view category,
                         std::string_view mime_type) {
    const std::string ext = file_path.extension().string();
    const std::string format_label =
        sanitize_utf8_for_json(format_label_from_ext_or_mime(mime_type, ext));

    if (category == "audio") {
        json info = {
            {"kind", "audio"},
            {"format", format_label},
        };
        auto meta_res = utils::AudioHelper::extract_metadata(file_path.string());
        if (meta_res.has_value()) {
            const auto &meta = meta_res.value();
            info["duration"] = meta.duration;
            info["sample_rate"] = meta.sample_rate;
            info["channels"] = meta.channels;
            info["has_cover_art"] = meta.has_cover_art;
            info["title"] = meta.title.has_value() ? json(sanitize_utf8_for_json(*meta.title)) : json(nullptr);
            info["artist"] = meta.artist.has_value() ? json(sanitize_utf8_for_json(*meta.artist)) : json(nullptr);
            info["album"] = meta.album.has_value() ? json(sanitize_utf8_for_json(*meta.album)) : json(nullptr);
        } else {
            AudioDecoder decoder;
            if (decoder.open(file_path.string())) {
                info["duration"] = decoder.get_duration();
                info["sample_rate"] = static_cast<int>(decoder.get_sample_rate());
                info["channels"] = static_cast<int>(decoder.get_channels());
                info["has_cover_art"] = false;
                info["title"] = nullptr;
                info["artist"] = nullptr;
                info["album"] = nullptr;
                decoder.close();
            } else {
                info["probe_error"] = sanitize_utf8_for_json(meta_res.error());
            }
        }
        return info;
    }

    if (category == "image") {
        json info = {
            {"kind", "image"},
            {"format", format_label},
        };
        auto meta_res = utils::AudioHelper::extract_metadata(file_path.string());
        if (meta_res.has_value()) {
            const auto &meta = meta_res.value();
            info["width"] = meta.video_width.has_value() ? json(*meta.video_width) : json(nullptr);
            info["height"] = meta.video_height.has_value() ? json(*meta.video_height) : json(nullptr);
            if (info["format"].get<std::string>().empty() && meta.video_codec.has_value()) {
                info["format"] = sanitize_utf8_for_json(*meta.video_codec);
            }
        } else {
            info["width"] = nullptr;
            info["height"] = nullptr;
            info["probe_error"] = sanitize_utf8_for_json(meta_res.error());
        }
        return info;
    }

    if (category == "text") {
        json info = {
            {"kind", "text"},
            {"format", format_label},
        };
        std::ifstream in(file_path, std::ios::binary);
        if (!in.is_open()) {
            info["preview"] = nullptr;
            info["truncated"] = false;
            info["probe_error"] = "Failed to open text file for preview";
            return info;
        }
        std::string buffer(kTextPreviewMaxBytes + 4, '\0');
        in.read(buffer.data(), static_cast<std::streamsize>(buffer.size()));
        const auto bytes_read = static_cast<size_t>(in.gcount());
        buffer.resize(bytes_read);

        const int64_t total_size = safe_regular_file_size(file_path);
        const bool truncated = total_size > static_cast<int64_t>(kTextPreviewMaxBytes) ||
                               bytes_read > kTextPreviewMaxBytes;
        const std::string preview = truncate_utf8_prefix(buffer, kTextPreviewMaxBytes);

        if (utils::is_valid_utf8(preview)) {
            info["preview"] = preview;
            info["truncated"] = truncated;
        } else {
            info["preview"] = nullptr;
            info["truncated"] = truncated;
            info["probe_error"] = "File content is not valid UTF-8";
        }
        return info;
    }

    return json{
        {"kind", "other"},
        {"format", format_label},
    };
}

std::vector<OrphanSourceDataInfo> fetch_source_data_for_asset(SQLite::Database &db,
                                                              const std::string &file_hash) {
    std::vector<OrphanSourceDataInfo> items;
    SQLite::Statement query(
        db,
        "SELECT id, source_type, original_path, created_at, note "
        "FROM Source_Data "
        "WHERE file_hash = ? "
        "ORDER BY created_at ASC, id ASC");
    query.bind(1, file_hash);
    while (query.executeStep()) {
        OrphanSourceDataInfo sd;
        sd.id = query.getColumn(0).getString();
        sd.source_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
        sd.original_path = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
        sd.created_at = query.getColumn(3).isNull() ? "" : query.getColumn(3).getString();
        sd.note = query.getColumn(4).isNull() ? "" : query.getColumn(4).getString();
        items.push_back(std::move(sd));
    }
    query.reset();
    return items;
}

tl::expected<int64_t, Error> calculate_waveform_cache_bytes(const fs::path &storage_root) {
    const fs::path cache_dir = storage_root / ".cache" / "waveforms";
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(cache_dir, ec);
    if (ec == std::errc::no_such_file_or_directory || (!ec && !fs::exists(st))) {
        return 0;
    }
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to inspect waveform cache directory: " + ec.message()});
    }
    if (fs::is_symlink(st) || !fs::is_directory(st)) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Waveform cache path is not a directory."});
    }

    fs::directory_iterator it(cache_dir, ec);
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to open waveform cache directory: " + ec.message()});
    }
    fs::directory_iterator end;

    int64_t total = 0;
    while (it != end) {
        const fs::path p = it->path();
        if (is_regular_non_symlink(p) && p.extension() == ".bin") {
            total += safe_regular_file_size(p);
        }
        it.increment(ec);
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to traverse waveform cache directory: " + ec.message()});
        }
    }
    return total;
}

int64_t calculate_database_disk_bytes(const std::string &db_path) {
    if (db_path.empty()) {
        return 0;
    }
    return safe_regular_file_size(db_path) +
           safe_regular_file_size(db_path + "-wal") +
           safe_regular_file_size(db_path + "-shm");
}

void cleanup_empty_cas_parent_dirs(const fs::path &objects_dir, const fs::path &removed_file) {
    std::error_code ec;
    fs::path cur = removed_file.parent_path();
    const fs::path canonical_root = fs::weakly_canonical(objects_dir, ec);
    if (ec) {
        return;
    }

    for (int depth = 0; depth < 2; ++depth) {
        const fs::path canonical_cur = fs::weakly_canonical(cur, ec);
        if (ec || canonical_cur == canonical_root) {
            break;
        }
        if (!fs::is_directory(cur, ec) || ec) {
            break;
        }
        if (!fs::is_empty(cur, ec) || ec) {
            break;
        }
        fs::remove(cur, ec);
        if (ec) {
            break;
        }
        cur = cur.parent_path();
    }
}

struct DbAssetRow {
    std::string file_hash;
    std::string mime_type;
    std::string asset_type;
    int64_t file_size = 0;
    std::string created_at;
};

struct CandidateStagingFile {
    fs::path staged_path;
    std::optional<std::string> orig_filename;
    std::optional<std::string> exact_hash;
    std::optional<std::string> lower_hash;
    bool in_canonical_shard = false;
};

CandidateStagingFile parse_candidate_staging_file(const fs::path &staged_path, const std::string &storage_root) {
    CandidateStagingFile cand;
    cand.staged_path = staged_path;
    cand.orig_filename = parse_prune_staging_original_filename(staged_path.filename().string());
    if (cand.orig_filename.has_value()) {
        cand.exact_hash = extract_exact_hash_from_filename(*cand.orig_filename);
        if (cand.exact_hash.has_value()) {
            cand.lower_hash = to_ascii_lower(*cand.exact_hash);
            const fs::path expected_dir =
                utils::StorageHelper::is_valid_sha256_hex(*cand.exact_hash)
                    ? utils::StorageHelper::resolve_cas_dir(storage_root, *cand.exact_hash).lexically_normal()
                    : (fs::path(storage_root) / "objects" / cand.exact_hash->substr(0, 2) / cand.exact_hash->substr(2, 2))
                          .lexically_normal();
            cand.in_canonical_shard =
                (staged_path.parent_path().lexically_normal() == expected_dir);
        }
    }
    return cand;
}

enum class UnmappedStagingSafety {
    kSafeToDelete,
    kBlockedError,
    kMatchesMissingTrackedAsset,
};

struct UnmappedStagingCheck {
    UnmappedStagingSafety safety = UnmappedStagingSafety::kSafeToDelete;
    std::string error;
};

UnmappedStagingCheck inspect_unmapped_staging_file(
    const fs::path &staged_path,
    const std::string &storage_root,
    const std::unordered_map<std::string, std::vector<std::string>> &exact_by_lower) {
    const std::string actual_hash = utils::Sha256::hash_file(staged_path.string());
    if (actual_hash.empty()) {
        return {UnmappedStagingSafety::kBlockedError,
                "Failed to compute SHA-256 of unmapped staged prune file."};
    }
    const std::string actual_lower = to_ascii_lower(actual_hash);
    auto it = exact_by_lower.find(actual_lower);
    if (it == exact_by_lower.end()) {
        return {UnmappedStagingSafety::kSafeToDelete, ""};
    }
    for (const auto &tracked_exact : it->second) {
        const fs::path shard_dir =
            utils::StorageHelper::is_valid_sha256_hex(tracked_exact)
                ? utils::StorageHelper::resolve_cas_dir(storage_root, tracked_exact)
                : (fs::path(storage_root) / "objects" / tracked_exact.substr(0, 2) / tracked_exact.substr(2, 2));
        const CanonicalPrefixResult pchk = inspect_canonical_prefix(shard_dir, tracked_exact);
        if (pchk.status == CanonicalPrefixStatus::kError) {
            return {UnmappedStagingSafety::kBlockedError, pchk.error};
        }
        if (pchk.status == CanonicalPrefixStatus::kAbsent) {
            return {UnmappedStagingSafety::kMatchesMissingTrackedAsset,
                    "Unmapped staged prune file matches a tracked Asset missing its canonical file; refusing deletion."};
        }
        if (pchk.status == CanonicalPrefixStatus::kUnverifiedOnly) {
            return {UnmappedStagingSafety::kMatchesMissingTrackedAsset,
                    "Unmapped staged prune file matches a tracked Asset whose canonical file failed SHA-256 verification; refusing deletion."};
        }
    }
    return {UnmappedStagingSafety::kSafeToDelete, ""};
}

// Determines whether an inactive abandoned staging entry would be reclaimed (as opposed to restored
// or held back in failed_files) during read-only inspection (get_stats / prune_orphans dry_run).
bool is_staging_file_reclaimable_preview(
    const CandidateStagingFile &cand,
    const std::string &storage_root,
    const std::unordered_set<std::string> &surviving_db_exact,
    const std::unordered_map<std::string, std::vector<std::string>> &surviving_db_by_lower,
    std::unordered_set<std::string> &reserved_for_restore) {
    if (cand.orig_filename.has_value()) {
        if (cand.exact_hash.has_value() && cand.in_canonical_shard &&
            surviving_db_exact.count(*cand.exact_hash) > 0) {
            const CanonicalPrefixResult pchk =
                inspect_canonical_prefix(cand.staged_path.parent_path(), *cand.exact_hash);
            if (pchk.status == CanonicalPrefixStatus::kError ||
                pchk.status == CanonicalPrefixStatus::kUnverifiedOnly) {
                return false;
            }
            if (pchk.status == CanonicalPrefixStatus::kAbsent && reserved_for_restore.count(*cand.exact_hash) == 0) {
                const fs::path restore_target = cand.staged_path.parent_path() / *cand.orig_filename;
                std::error_code dst_ec;
                const fs::file_status dst_st = fs::symlink_status(restore_target, dst_ec);
                if ((dst_ec && dst_ec != std::errc::no_such_file_or_directory) ||
                    (!dst_ec && dst_st.type() != fs::file_type::not_found)) {
                    return false;
                }
                const std::string actual = utils::Sha256::hash_file(cand.staged_path.string());
                if (!actual.empty() && to_ascii_lower(actual) == *cand.lower_hash) {
                    reserved_for_restore.insert(*cand.exact_hash);
                }
                return false;
            }
        }
        return true;
    }
    return inspect_unmapped_staging_file(cand.staged_path, storage_root, surviving_db_by_lower).safety ==
           UnmappedStagingSafety::kSafeToDelete;
}

OrphanItem make_prune_staging_orphan_item(const CandidateStagingFile &cand, int64_t fsize) {
    OrphanItem item;
    item.file_hash = cand.exact_hash.value_or(cand.staged_path.filename().string());
    item.source = "prune_staging";
    item.path = cand.staged_path.string();
    item.file_exists = true;
    item.file_size = fsize;
    const std::string ext = cand.orig_filename.has_value()
                                ? fs::path(*cand.orig_filename).extension().string()
                                : std::string{};
    item.mime_type = infer_mime_from_extension(ext);
    item.asset_type = classify_asset_category("", item.mime_type, ext);
    item.created_at = std::nullopt;
    item.inspection = nullptr;
    return item;
}

} // namespace

CasMaintenanceService::CasMaintenanceService(IDatabaseContext &db_context,
                                             std::string storage_root,
                                             std::string db_path)
    : m_db_context(db_context),
      m_storage_root(std::move(storage_root)),
      m_db_path(std::move(db_path)) {}

tl::expected<CasStatsResult, Error> CasMaintenanceService::get_stats() {
    try {
        auto &db = m_db_context.get_db();
        CasStatsResult stats;

        // 1. Aggregate DB Asset counts and type breakdown
        std::unordered_set<std::string> db_hashes_exact;
        std::unordered_map<std::string, int64_t> db_lower_counts;
        {
            SQLite::Statement query(
                db,
                "SELECT file_hash, mime_type, asset_type, COALESCE(file_size, 0) FROM Asset");
            while (query.executeStep()) {
                const std::string file_hash = query.getColumn(0).getString();
                const std::string mime_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
                const std::string asset_type = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
                const int64_t file_size = std::max<int64_t>(0, query.getColumn(3).getInt64());

                db_hashes_exact.insert(file_hash);
                db_lower_counts[to_ascii_lower(file_hash)]++;
                stats.total_objects++;
                stats.total_bytes += file_size;

                const std::string category = classify_asset_category(asset_type, mime_type, "");
                if (category == "audio") {
                    stats.audio_bytes += file_size;
                } else if (category == "image") {
                    stats.image_bytes += file_size;
                } else if (category == "text") {
                    stats.text_bytes += file_size;
                } else {
                    stats.other_bytes += file_size;
                }
            }
            query.reset();
        }

        // 2. Scan physical objects/ directory on disk (fail-fast on filesystem errors)
        auto disk_scan_res = scan_objects_directory(m_storage_root);
        if (!disk_scan_res) {
            return tl::unexpected(disk_scan_res.error());
        }
        const DiskScanResult &disk_scan = disk_scan_res.value();
        stats.disk_objects = disk_scan.total_objects;
        stats.disk_bytes = disk_scan.total_bytes;

        // Detect count/byte drift as well as symmetric missing-vs-untracked drift
        bool drift_detected =
            (stats.total_objects != stats.disk_objects) || (stats.total_bytes != stats.disk_bytes);
        if (!drift_detected) {
            for (const auto &raw_hash : db_hashes_exact) {
                if (disk_scan.canonical_by_exact_hash.find(raw_hash) == disk_scan.canonical_by_exact_hash.end()) {
                    drift_detected = true;
                    break;
                }
            }
        }
        if (!drift_detected) {
            for (const auto &disk_file : disk_scan.files) {
                if (!disk_file.in_canonical_shard || !disk_file.exact_hash.has_value() ||
                    db_hashes_exact.find(*disk_file.exact_hash) == db_hashes_exact.end()) {
                    drift_detected = true;
                    break;
                }
            }
        }
        stats.has_disk_mismatch = drift_detected;

        // 3. Measure waveform cache and SQLite database disk footprint
        auto wf_bytes_res = calculate_waveform_cache_bytes(fs::path(m_storage_root));
        if (!wf_bytes_res) {
            return tl::unexpected(wf_bytes_res.error());
        }
        stats.waveform_cache_bytes = wf_bytes_res.value();
        stats.database_bytes = calculate_database_disk_bytes(m_db_path);

        // 4. Count DB orphan Assets + disk-only untracked 64-hex CAS files (deduplicating physical files)
        std::unordered_map<std::string, int64_t> orphan_lower_counts;
        std::vector<std::string> db_orphan_hashes;
        {
            SQLite::Statement query(
                db,
                "SELECT a.file_hash "
                "FROM Asset a "
                "WHERE NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = a.file_hash)");
            while (query.executeStep()) {
                std::string raw_hash = query.getColumn(0).getString();
                orphan_lower_counts[to_ascii_lower(raw_hash)]++;
                db_orphan_hashes.push_back(std::move(raw_hash));
            }
            query.reset();
        }

        std::unordered_set<size_t> counted_disk_indices;
        for (const auto &raw_hash : db_orphan_hashes) {
            stats.orphaned_count++;
            const std::string lower_hash = to_ascii_lower(raw_hash);
            // Physical disk bytes are only reclaimable if no live sibling Asset shares the same case-folded hash
            const bool has_live_sibling = db_lower_counts[lower_hash] > orphan_lower_counts[lower_hash];
            if (!has_live_sibling) {
                if (auto it = disk_scan.canonical_by_exact_hash.find(raw_hash);
                    it != disk_scan.canonical_by_exact_hash.end()) {
                    for (size_t file_idx : it->second) {
                        if (counted_disk_indices.insert(file_idx).second) {
                            stats.orphaned_bytes += disk_scan.files[file_idx].size_bytes;
                        }
                    }
                }
            }
        }

        for (size_t i = 0; i < disk_scan.files.size(); ++i) {
            const auto &disk_file = disk_scan.files[i];
            if (!disk_file.exact_hash.has_value() || !disk_file.lower_hash.has_value()) {
                continue;
            }
            const bool tracked_in_canonical =
                disk_file.in_canonical_shard &&
                db_hashes_exact.find(*disk_file.exact_hash) != db_hashes_exact.end();
            // Do not count disk files that alias a live DB Asset (same case-folded hash)
            const bool aliases_db_asset = db_lower_counts.find(*disk_file.lower_hash) != db_lower_counts.end();
            if (!tracked_in_canonical && !aliases_db_asset) {
                stats.orphaned_count++;
                if (counted_disk_indices.insert(i).second) {
                    stats.orphaned_bytes += disk_file.size_bytes;
                }
            }
        }

        std::unordered_set<std::string> surviving_db_exact = db_hashes_exact;
        for (const auto &oh : db_orphan_hashes) {
            surviving_db_exact.erase(oh);
        }
        std::unordered_map<std::string, std::vector<std::string>> surviving_db_by_lower;
        for (const auto &sh : surviving_db_exact) {
            surviving_db_by_lower[to_ascii_lower(sh)].push_back(sh);
        }
        std::unordered_set<std::string> reserved_for_restore;
        for (const auto &staged_path : disk_scan.prune_staging_files) {
            if (ActiveStagedPathsGuard::is_tracked(staged_path)) {
                continue;
            }
            if (!is_regular_non_symlink(staged_path)) {
                continue;
            }
            const int64_t fsize = safe_regular_file_size(staged_path);
            stats.disk_objects++;
            stats.disk_bytes += fsize;
            stats.has_disk_mismatch = true;
            const CandidateStagingFile cand = parse_candidate_staging_file(staged_path, m_storage_root);
            if (is_staging_file_reclaimable_preview(
                    cand, m_storage_root, surviving_db_exact, surviving_db_by_lower, reserved_for_restore)) {
                stats.orphaned_count++;
                stats.orphaned_bytes += fsize;
            }
        }

        return stats;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to compute CAS stats: ") + e.what()});
    }
}

tl::expected<CasVerifyAllResult, Error> CasMaintenanceService::verify_all() {
    try {
        auto &db = m_db_context.get_db();
        CasVerifyAllResult result;

        // 1. Load all DB Asset file_hashes
        std::vector<std::string> db_hashes;
        {
            SQLite::Statement query(db, "SELECT file_hash FROM Asset ORDER BY file_hash ASC");
            while (query.executeStep()) {
                db_hashes.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        // 2. Scan physical objects/ directory (fail-fast on filesystem errors)
        auto disk_scan_res = scan_objects_directory(m_storage_root);
        if (!disk_scan_res) {
            return tl::unexpected(disk_scan_res.error());
        }
        const DiskScanResult &disk_scan = disk_scan_res.value();

        // Track which physical disk files were matched canonically by a DB Asset
        std::vector<bool> matched_disk_file(disk_scan.files.size(), false);

        // 3. Forward verification: DB Asset -> canonical shard objects/xx/yy/<exact_hash>[.ext]
        for (const auto &raw_hash : db_hashes) {
            result.checked++;

            if (!is_valid_sha256_hex(raw_hash)) {
                result.corrupted++;
                result.mismatches.push_back(CasVerifyMismatch{
                    .file_hash = raw_hash,
                    .reason = "invalid_hash",
                    .expected_hash = raw_hash,
                    .actual_hash = std::nullopt,
                    .path = std::nullopt,
                });
                continue;
            }

            const std::string expected_lower = to_ascii_lower(raw_hash);
            auto it = disk_scan.canonical_by_exact_hash.find(raw_hash);
            if (it == disk_scan.canonical_by_exact_hash.end() || it->second.empty()) {
                result.missing++;
                result.mismatches.push_back(CasVerifyMismatch{
                    .file_hash = raw_hash,
                    .reason = "missing",
                    .expected_hash = expected_lower,
                    .actual_hash = std::nullopt,
                    .path = std::nullopt,
                });
                continue;
            }

            bool all_ok = true;
            for (size_t file_idx : it->second) {
                matched_disk_file[file_idx] = true;
                const auto &disk_file = disk_scan.files[file_idx];
                const std::string actual_hash = utils::Sha256::hash_file(disk_file.path.string());
                if (actual_hash.empty()) {
                    all_ok = false;
                    result.mismatches.push_back(CasVerifyMismatch{
                        .file_hash = raw_hash,
                        .reason = "read_error",
                        .expected_hash = expected_lower,
                        .actual_hash = std::nullopt,
                        .path = disk_file.path.string(),
                    });
                } else if (to_ascii_lower(actual_hash) != expected_lower) {
                    all_ok = false;
                    result.mismatches.push_back(CasVerifyMismatch{
                        .file_hash = raw_hash,
                        .reason = "hash_mismatch",
                        .expected_hash = expected_lower,
                        .actual_hash = to_ascii_lower(actual_hash),
                        .path = disk_file.path.string(),
                    });
                }
            }

            if (all_ok) {
                result.valid++;
            } else {
                result.corrupted++;
            }
        }

        // 4. Reverse scan: any disk file not canonically owned by a DB Asset (including misplaced shards/wrong case)
        for (size_t i = 0; i < disk_scan.files.size(); ++i) {
            if (matched_disk_file[i]) {
                continue;
            }
            const auto &disk_file = disk_scan.files[i];
            result.untracked++;
            const std::string actual_hash = utils::Sha256::hash_file(disk_file.path.string());
            result.mismatches.push_back(CasVerifyMismatch{
                .file_hash = disk_file.exact_hash.value_or(disk_file.filename),
                .reason = "untracked",
                .expected_hash = std::nullopt,
                .actual_hash = actual_hash.empty() ? std::nullopt : std::optional<std::string>(to_ascii_lower(actual_hash)),
                .path = disk_file.path.string(),
            });
        }

        for (const auto &staged_path : disk_scan.prune_staging_files) {
            if (ActiveStagedPathsGuard::is_tracked(staged_path)) {
                continue;
            }
            if (!is_regular_non_symlink(staged_path)) {
                continue;
            }
            const CandidateStagingFile cand = parse_candidate_staging_file(staged_path, m_storage_root);
            result.untracked++;
            const std::string actual_hash = utils::Sha256::hash_file(staged_path.string());
            result.mismatches.push_back(CasVerifyMismatch{
                .file_hash = cand.exact_hash.value_or(staged_path.filename().string()),
                .reason = "untracked",
                .expected_hash = std::nullopt,
                .actual_hash = actual_hash.empty() ? std::nullopt : std::optional<std::string>(to_ascii_lower(actual_hash)),
                .path = staged_path.string(),
            });
        }

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to verify CAS objects: ") + e.what()});
    }
}

namespace {

struct UnreferencedEntityCandidates {
    std::vector<std::string> audio_children;
    std::vector<std::string> audio_roots;
    std::vector<std::string> image_hashes;
    std::vector<std::string> text_hashes;
    std::unordered_set<std::string> audio_set;
    std::unordered_set<std::string> image_set;
    std::unordered_set<std::string> text_set;

    bool empty() const {
        return audio_children.empty() && audio_roots.empty() &&
               image_hashes.empty() && text_hashes.empty();
    }
};

std::string cas_ascii_lower_local(std::string s) {
    for (char &c : s) {
        if (c >= 'A' && c <= 'Z') {
            c = static_cast<char>(c - 'A' + 'a');
        }
    }
    return s;
}

bool matches_asset_filter(
    const std::string &file_hash,
    const std::optional<std::unordered_set<std::string>> &filter_exact,
    const std::optional<std::unordered_set<std::string>> &filter_lower) {
    if (!filter_exact.has_value()) {
        return true;
    }
    return filter_exact->count(file_hash) > 0 ||
           filter_lower->count(cas_ascii_lower_local(file_hash)) > 0;
}

UnreferencedEntityCandidates compute_unreferenced_entities(
    SQLite::Database &db,
    const CasPruneOptions &options,
    const std::optional<std::unordered_set<std::string>> &filter_exact,
    const std::optional<std::unordered_set<std::string>> &filter_lower) {
    UnreferencedEntityCandidates out;
    if (!options.any_entity_gc()) {
        return out;
    }

    auto expand_audio_parents = [](const std::unordered_map<std::string, std::string> &parents,
                                   std::unordered_set<std::string> &kept_set) {
        bool expanded = true;
        while (expanded) {
            expanded = false;
            std::vector<std::string> to_add;
            for (const auto &pcm : kept_set) {
                auto it = parents.find(pcm);
                if (it != parents.end() && !it->second.empty() &&
                    kept_set.count(it->second) == 0 &&
                    parents.count(it->second) > 0) {
                    to_add.push_back(it->second);
                }
            }
            for (auto &p : to_add) {
                if (kept_set.insert(std::move(p)).second) {
                    expanded = true;
                }
            }
        }
    };

    std::unordered_map<std::string, std::string> parent_by_audio;
    std::vector<std::string> all_audio;
    std::unordered_set<std::string> uncond_kept_audio;
    if (options.prune_unreferenced_audio) {
        {
            SQLite::Statement q(db, "SELECT pcm_hash, parent_hash FROM Audio ORDER BY pcm_hash ASC");
            while (q.executeStep()) {
                std::string pcm = q.getColumn(0).getString();
                std::string parent = q.isColumnNull(1) ? "" : q.getColumn(1).getString();
                parent_by_audio.emplace(pcm, std::move(parent));
                all_audio.push_back(std::move(pcm));
            }
            q.reset();
        }
        {
            SQLite::Statement q(db, "SELECT DISTINCT pcm_hash FROM Track WHERE pcm_hash IS NOT NULL AND pcm_hash != ''");
            while (q.executeStep()) {
                uncond_kept_audio.insert(q.getColumn(0).getString());
            }
            q.reset();
        }
        expand_audio_parents(parent_by_audio, uncond_kept_audio);
    }

    std::unordered_set<std::string> existing_assets;
    std::unordered_set<std::string> pinned_assets;
    std::unordered_map<std::string, std::vector<std::string>> assets_by_audio;
    if (filter_exact.has_value()) {
        {
            SQLite::Statement q(db, "SELECT file_hash FROM Asset");
            while (q.executeStep()) {
                existing_assets.insert(q.getColumn(0).getString());
            }
            q.reset();
        }
        if (!options.prune_unreferenced_audio) {
            SQLite::Statement q(
                db,
                "SELECT file_hash FROM Audio_Asset WHERE file_hash IS NOT NULL AND file_hash != ''");
            while (q.executeStep()) {
                pinned_assets.insert(q.getColumn(0).getString());
            }
            q.reset();
        } else {
            SQLite::Statement q(db, "SELECT pcm_hash, file_hash FROM Audio_Asset");
            while (q.executeStep()) {
                if (q.isColumnNull(1)) {
                    continue;
                }
                const std::string pcm = q.getColumn(0).getString();
                const std::string fh = q.getColumn(1).getString();
                if (!fh.empty() && uncond_kept_audio.count(pcm) > 0) {
                    pinned_assets.insert(fh);
                }
                assets_by_audio[pcm].push_back(fh);
            }
            q.reset();
        }
        {
            const char *img_sql = options.prune_unreferenced_images
                ? "SELECT i.file_hash FROM Image i "
                  "WHERE i.file_hash IS NOT NULL AND i.file_hash != '' "
                  "  AND EXISTS (SELECT 1 FROM Entity_Images ei WHERE ei.image_hash = i.image_hash)"
                : "SELECT file_hash FROM Image WHERE file_hash IS NOT NULL AND file_hash != ''";
            SQLite::Statement q(db, img_sql);
            while (q.executeStep()) {
                pinned_assets.insert(q.getColumn(0).getString());
            }
            q.reset();
        }
        {
            const char *txt_sql = options.prune_unreferenced_texts
                ? "SELECT t.file_hash FROM Text t "
                  "WHERE t.file_hash IS NOT NULL AND t.file_hash != '' "
                  "  AND EXISTS (SELECT 1 FROM Entity_Text et WHERE et.text_hash = t.text_hash)"
                : "SELECT file_hash FROM Text WHERE file_hash IS NOT NULL AND file_hash != ''";
            SQLite::Statement q(db, txt_sql);
            while (q.executeStep()) {
                pinned_assets.insert(q.getColumn(0).getString());
            }
            q.reset();
        }
    }

    auto requires_unselected_blob = [&](const std::string &fh) -> bool {
        return filter_exact.has_value() && !fh.empty() &&
               existing_assets.count(fh) > 0 &&
               pinned_assets.count(fh) == 0 &&
               !matches_asset_filter(fh, filter_exact, filter_lower);
    };

    if (options.prune_unreferenced_audio) {
        std::unordered_set<std::string> kept_audio = uncond_kept_audio;
        if (filter_exact.has_value()) {
            for (const auto &pcm : all_audio) {
                if (kept_audio.count(pcm) > 0) {
                    continue;
                }
                auto it = assets_by_audio.find(pcm);
                if (it == assets_by_audio.end() || it->second.empty()) {
                    continue;
                }
                for (const auto &fh : it->second) {
                    if (requires_unselected_blob(fh)) {
                        kept_audio.insert(pcm);
                        break;
                    }
                }
            }
            // Preserve any parent_hash that backs a filter-kept Audio row (fixed-point closure).
            expand_audio_parents(parent_by_audio, kept_audio);
        }

        for (const auto &pcm : all_audio) {
            if (kept_audio.count(pcm) > 0) {
                continue;
            }
            const auto &parent = parent_by_audio[pcm];
            if (!parent.empty()) {
                out.audio_children.push_back(pcm);
            } else {
                out.audio_roots.push_back(pcm);
            }
            out.audio_set.insert(pcm);
        }
    }

    if (options.prune_unreferenced_images) {
        SQLite::Statement q(
            db,
            "SELECT i.image_hash, i.file_hash "
            "FROM Image i "
            "WHERE NOT EXISTS (SELECT 1 FROM Entity_Images ei WHERE ei.image_hash = i.image_hash) "
            "ORDER BY i.image_hash ASC");
        while (q.executeStep()) {
            std::string image_hash = q.getColumn(0).getString();
            const std::string file_hash = q.isColumnNull(1) ? std::string{} : q.getColumn(1).getString();
            if (requires_unselected_blob(file_hash)) {
                continue;
            }
            out.image_set.insert(image_hash);
            out.image_hashes.push_back(std::move(image_hash));
        }
        q.reset();
    }

    if (options.prune_unreferenced_texts) {
        SQLite::Statement q(
            db,
            "SELECT t.text_hash, t.file_hash "
            "FROM Text t "
            "WHERE NOT EXISTS (SELECT 1 FROM Entity_Text et WHERE et.text_hash = t.text_hash) "
            "ORDER BY t.text_hash ASC");
        while (q.executeStep()) {
            std::string text_hash = q.getColumn(0).getString();
            const std::string file_hash = q.isColumnNull(1) ? std::string{} : q.getColumn(1).getString();
            if (requires_unselected_blob(file_hash)) {
                continue;
            }
            out.text_set.insert(text_hash);
            out.text_hashes.push_back(std::move(text_hash));
        }
        q.reset();
    }

    return out;
}

} // namespace

tl::expected<CasPruneOrphansResult, Error> CasMaintenanceService::prune_orphans(
    bool dry_run,
    const std::optional<std::vector<std::string>> &file_hashes,
    const CasPruneOptions &options) {
    if (!dry_run && m_db_context.is_in_transaction()) {
        return tl::unexpected(Error{
            ErrorType::Conflict,
            "Cannot execute prune_orphans while a database transaction is active."});
    }

    try {
        auto &db = m_db_context.get_db();
        CasPruneOrphansResult result;
        result.dry_run = dry_run;

        std::optional<std::unordered_set<std::string>> filter_set_exact;
        std::optional<std::unordered_set<std::string>> filter_set_lower;
        if (file_hashes.has_value()) {
            filter_set_exact.emplace();
            filter_set_lower.emplace();
            for (const auto &h : *file_hashes) {
                filter_set_exact->insert(h);
                filter_set_lower->insert(to_ascii_lower(h));
            }
        }

        // 1. Collect all DB Asset hashes (exact + case-folded counts)
        std::unordered_set<std::string> all_db_hashes_exact;
        std::unordered_map<std::string, int64_t> all_db_lower_counts;
        {
            SQLite::Statement query(db, "SELECT file_hash FROM Asset");
            while (query.executeStep()) {
                std::string h = query.getColumn(0).getString();
                all_db_lower_counts[to_ascii_lower(h)]++;
                all_db_hashes_exact.insert(std::move(h));
            }
            query.reset();
        }

        // 2. Scan disk objects/ (fail-fast on filesystem errors)
        auto disk_scan_res = scan_objects_directory(m_storage_root);
        if (!disk_scan_res) {
            return tl::unexpected(disk_scan_res.error());
        }
        const DiskScanResult &disk_scan = disk_scan_res.value();
        const fs::path objects_dir = fs::path(m_storage_root) / "objects";

        // 2b. Optionally compute unreferenced upper-layer Audio / Image / Text rows (read-only pre-scan)
        const UnreferencedEntityCandidates preview_entities =
            compute_unreferenced_entities(db, options, filter_set_exact, filter_set_lower);

        // 3. Query DB orphan Assets (including those that become unreferenced after optional entity GC)
        std::vector<DbAssetRow> db_orphans;
        std::unordered_map<std::string, int64_t> selected_orphan_lower_counts;
        if (!preview_entities.empty()) {
            std::unordered_set<std::string> surviving_referenced_assets;
            {
                SQLite::Statement q(db, "SELECT pcm_hash, file_hash FROM Audio_Asset");
                while (q.executeStep()) {
                    if (preview_entities.audio_set.count(q.getColumn(0).getString()) == 0) {
                        surviving_referenced_assets.insert(q.getColumn(1).getString());
                    }
                }
                q.reset();
            }
            {
                SQLite::Statement q(db, "SELECT image_hash, file_hash FROM Image");
                while (q.executeStep()) {
                    if (!q.isColumnNull(1) &&
                        preview_entities.image_set.count(q.getColumn(0).getString()) == 0) {
                        surviving_referenced_assets.insert(q.getColumn(1).getString());
                    }
                }
                q.reset();
            }
            {
                SQLite::Statement q(db, "SELECT text_hash, file_hash FROM Text");
                while (q.executeStep()) {
                    if (!q.isColumnNull(1) &&
                        preview_entities.text_set.count(q.getColumn(0).getString()) == 0) {
                        surviving_referenced_assets.insert(q.getColumn(1).getString());
                    }
                }
                q.reset();
            }
            SQLite::Statement query(
                db,
                "SELECT a.file_hash, a.mime_type, a.asset_type, COALESCE(a.file_size, 0), a.created_at "
                "FROM Asset a ORDER BY a.file_hash ASC");
            while (query.executeStep()) {
                DbAssetRow row;
                row.file_hash = query.getColumn(0).getString();
                if (surviving_referenced_assets.count(row.file_hash) > 0) {
                    continue;
                }
                row.mime_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
                row.asset_type = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
                row.file_size = std::max<int64_t>(0, query.getColumn(3).getInt64());
                row.created_at = query.getColumn(4).isNull() ? "" : query.getColumn(4).getString();
                if (!filter_set_exact.has_value() ||
                    filter_set_exact->count(row.file_hash) > 0 ||
                    filter_set_lower->count(to_ascii_lower(row.file_hash)) > 0) {
                    selected_orphan_lower_counts[to_ascii_lower(row.file_hash)]++;
                    db_orphans.push_back(std::move(row));
                }
            }
            query.reset();
        } else {
            SQLite::Statement query(
                db,
                "SELECT a.file_hash, a.mime_type, a.asset_type, COALESCE(a.file_size, 0), a.created_at "
                "FROM Asset a "
                "WHERE NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = a.file_hash) "
                "ORDER BY a.file_hash ASC");
            while (query.executeStep()) {
                DbAssetRow row;
                row.file_hash = query.getColumn(0).getString();
                row.mime_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
                row.asset_type = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
                row.file_size = std::max<int64_t>(0, query.getColumn(3).getInt64());
                row.created_at = query.getColumn(4).isNull() ? "" : query.getColumn(4).getString();
                if (!filter_set_exact.has_value() ||
                    filter_set_exact->count(row.file_hash) > 0 ||
                    filter_set_lower->count(to_ascii_lower(row.file_hash)) > 0) {
                    selected_orphan_lower_counts[to_ascii_lower(row.file_hash)]++;
                    db_orphans.push_back(std::move(row));
                }
            }
            query.reset();
        }

        // 4. Identify disk-only 64-hex untracked files (excluding .tmp_* and any file aliasing a DB Asset)
        struct UntrackedCandidate {
            std::string file_hash;
            std::string lower_hash;
            fs::path path;
            size_t disk_index = 0;
            int64_t size_bytes = 0;
        };
        std::vector<UntrackedCandidate> disk_orphans;
        for (size_t i = 0; i < disk_scan.files.size(); ++i) {
            const auto &disk_file = disk_scan.files[i];
            if (!disk_file.exact_hash.has_value() || !disk_file.lower_hash.has_value()) {
                continue;
            }
            if (all_db_lower_counts.find(*disk_file.lower_hash) != all_db_lower_counts.end()) {
                continue;
            }
            if (filter_set_lower.has_value() &&
                filter_set_lower->count(*disk_file.lower_hash) == 0) {
                continue;
            }
            disk_orphans.push_back(UntrackedCandidate{
                .file_hash = *disk_file.exact_hash,
                .lower_hash = *disk_file.lower_hash,
                .path = disk_file.path,
                .disk_index = i,
                .size_bytes = disk_file.size_bytes,
            });
        }

        // 5. Build rich inspection metadata OUTSIDE write transaction (avoids holding DB lock during ffprobe)
        struct PreparedDbOrphan {
            OrphanItem item;
            std::string lower_hash;
            std::vector<std::pair<size_t, fs::path>> disk_files;
            int64_t reclaimable_disk_bytes = 0;
        };
        std::vector<PreparedDbOrphan> prepared_db_orphans;
        prepared_db_orphans.reserve(db_orphans.size());
        std::unordered_set<size_t> counted_disk_indices;

        for (const auto &row : db_orphans) {
            PreparedDbOrphan prep;
            prep.item.file_hash = row.file_hash;
            prep.item.source = "db_orphan";
            prep.item.mime_type = row.mime_type;
            prep.item.asset_type = row.asset_type;
            prep.lower_hash = to_ascii_lower(row.file_hash);
            if (!row.created_at.empty()) {
                prep.item.created_at = row.created_at;
            }
            prep.item.source_data = fetch_source_data_for_asset(db, row.file_hash);

            const bool has_live_sibling =
                all_db_lower_counts[prep.lower_hash] > selected_orphan_lower_counts[prep.lower_hash];

            // Match strictly by exact hash in canonical shard (prevents cross-case data loss)
            if (auto it = disk_scan.canonical_by_exact_hash.find(row.file_hash);
                it != disk_scan.canonical_by_exact_hash.end() && !it->second.empty()) {
                prep.item.file_exists = true;
                prep.item.path = disk_scan.files[it->second.front()].path.string();
                int64_t total_file_sz = 0;
                for (size_t idx : it->second) {
                    prep.disk_files.emplace_back(idx, disk_scan.files[idx].path);
                    total_file_sz += disk_scan.files[idx].size_bytes;
                    if (!has_live_sibling && counted_disk_indices.insert(idx).second) {
                        prep.reclaimable_disk_bytes += disk_scan.files[idx].size_bytes;
                    }
                }
                prep.item.file_size = total_file_sz;

                const fs::path &primary_path = prep.disk_files.front().second;
                const std::string ext = primary_path.extension().string();
                if (prep.item.mime_type.empty()) {
                    prep.item.mime_type = infer_mime_from_extension(ext);
                }
                const std::string category = classify_asset_category(
                    prep.item.asset_type, prep.item.mime_type, ext);
                if (prep.item.asset_type.empty()) {
                    prep.item.asset_type = category;
                }
                prep.item.inspection = inspect_orphan_file(primary_path, category, prep.item.mime_type);
            } else {
                prep.item.file_exists = false;
                prep.item.path = std::nullopt;
                prep.item.file_size = row.file_size;
                prep.item.inspection = nullptr;
            }

            prepared_db_orphans.push_back(std::move(prep));
        }

        struct PreparedDiskOrphan {
            OrphanItem item;
            std::string lower_hash;
            fs::path path;
            size_t disk_index = 0;
        };
        std::vector<PreparedDiskOrphan> prepared_disk_orphans;
        prepared_disk_orphans.reserve(disk_orphans.size());

        for (const auto &cand : disk_orphans) {
            PreparedDiskOrphan prep;
            prep.path = cand.path;
            prep.lower_hash = cand.lower_hash;
            prep.disk_index = cand.disk_index;
            prep.item.file_hash = cand.file_hash;
            prep.item.source = "disk_untracked";
            prep.item.path = cand.path.string();
            prep.item.file_exists = true;
            prep.item.file_size = cand.size_bytes;
            const std::string ext = cand.path.extension().string();
            prep.item.mime_type = infer_mime_from_extension(ext);
            const std::string category = classify_asset_category("", prep.item.mime_type, ext);
            prep.item.asset_type = category;
            prep.item.created_at = std::nullopt;
            prep.item.inspection = inspect_orphan_file(cand.path, category, prep.item.mime_type);
            prepared_disk_orphans.push_back(std::move(prep));
        }

        // Collect inactive abandoned .tmp_prune_<uuid>[_<orig>] files matching the optional filter
        std::vector<CandidateStagingFile> candidate_staging_files;
        for (const auto &staged_path : disk_scan.prune_staging_files) {
            if (ActiveStagedPathsGuard::is_tracked(staged_path)) {
                continue;
            }
            CandidateStagingFile cand = parse_candidate_staging_file(staged_path, m_storage_root);
            if (filter_set_lower.has_value()) {
                const bool hash_matches =
                    cand.lower_hash.has_value() && filter_set_lower->count(*cand.lower_hash) > 0;
                const bool name_matches =
                    filter_set_lower->count(to_ascii_lower(cand.staged_path.filename().string())) > 0;
                if (!hash_matches && !name_matches) {
                    continue;
                }
            }
            candidate_staging_files.push_back(std::move(cand));
        }

        // 6. Dry-run path: return complete preview (including reclaimable abandoned staging files) without mutating DB or disk
        if (dry_run) {
            result.pruned_audio_hashes.reserve(
                preview_entities.audio_children.size() + preview_entities.audio_roots.size());
            result.pruned_audio_hashes.insert(
                result.pruned_audio_hashes.end(),
                preview_entities.audio_children.begin(),
                preview_entities.audio_children.end());
            result.pruned_audio_hashes.insert(
                result.pruned_audio_hashes.end(),
                preview_entities.audio_roots.begin(),
                preview_entities.audio_roots.end());
            std::sort(result.pruned_audio_hashes.begin(), result.pruned_audio_hashes.end());
            result.pruned_audio_count = static_cast<int64_t>(result.pruned_audio_hashes.size());
            result.pruned_image_hashes = preview_entities.image_hashes;
            result.pruned_image_count = static_cast<int64_t>(result.pruned_image_hashes.size());
            result.pruned_text_hashes = preview_entities.text_hashes;
            result.pruned_text_count = static_cast<int64_t>(result.pruned_text_hashes.size());

            std::unordered_set<std::string> surviving_db_exact = all_db_hashes_exact;
            for (auto &prep : prepared_db_orphans) {
                surviving_db_exact.erase(prep.item.file_hash);
                result.deleted_count++;
                result.freed_bytes += prep.reclaimable_disk_bytes;
                result.orphans.push_back(std::move(prep.item));
            }
            for (auto &prep : prepared_disk_orphans) {
                result.deleted_count++;
                if (counted_disk_indices.insert(prep.disk_index).second) {
                    result.freed_bytes += prep.item.file_size;
                }
                result.orphans.push_back(std::move(prep.item));
            }
            std::unordered_map<std::string, std::vector<std::string>> surviving_db_by_lower;
            for (const auto &sh : surviving_db_exact) {
                surviving_db_by_lower[to_ascii_lower(sh)].push_back(sh);
            }
            std::unordered_set<std::string> reserved_for_restore;
            for (const auto &cand : candidate_staging_files) {
                if (!is_regular_non_symlink(cand.staged_path)) {
                    continue;
                }
                if (is_staging_file_reclaimable_preview(
                        cand, m_storage_root, surviving_db_exact, surviving_db_by_lower, reserved_for_restore)) {
                    const int64_t fsize = safe_regular_file_size(cand.staged_path);
                    result.deleted_count++;
                    result.freed_bytes += fsize;
                    result.orphans.push_back(make_prune_staging_orphan_item(cand, fsize));
                }
            }
            return result;
        }

        // 7. Real deletion path: two-phase staging rename inside BEGIN IMMEDIATE followed by
        //    post-commit unlink of unique sibling staging paths outside the write lock.
        if (!preview_entities.empty() || !prepared_db_orphans.empty() || !prepared_disk_orphans.empty() || !candidate_staging_files.empty()) {
            struct PendingDbOrphan {
                OrphanItem item;
                std::vector<size_t> staged_indices;
            };
            struct PendingDiskOrphan {
                OrphanItem item;
                size_t staged_index = 0;
            };

            ActiveStagedPathsGuard active_guard;
            std::vector<StagedPruneFile> staged_files;
            std::vector<StagedPruneFile> post_commit_cleanup_staging;
            std::vector<PendingDbOrphan> pending_db_orphans;
            std::vector<PendingDiskOrphan> pending_disk_orphans;
            std::vector<OrphanItem> deduplicated_staging_orphans;
            int64_t freed_duplicate_staging_bytes = 0;

            {
                auto tx = m_db_context.begin_transaction();
                try {
                    // Phase 7.0: Recompute (intersected with pre-lock preview so backing Assets were prepared)
                    // and delete opt-in unreferenced Audio / Image / Text rows under a savepoint so any
                    // downstream blob stage failure rolls back the owning entity rows (and Audio ancestors).
                    bool has_entity_savepoint = false;
                    UnreferencedEntityCandidates live_entities;
                    std::unordered_map<std::string, std::string> text_lower_by_hash;
                    std::unordered_map<std::string, std::string> image_lower_by_hash;
                    std::unordered_map<std::string, std::vector<std::string>> audio_lowers_by_hash;
                    std::unordered_map<std::string, std::string> audio_parent_by_hash;
                    std::unordered_set<std::string> failed_group_lowers;

                    auto run_entity_gc = [&](const std::unordered_set<std::string> &blocked_lowers) {
                        result.pruned_text_hashes.clear();
                        result.pruned_image_hashes.clear();
                        result.pruned_audio_hashes.clear();
                        result.pruned_text_count = 0;
                        result.pruned_image_count = 0;
                        result.pruned_audio_count = 0;

                        if (!live_entities.text_hashes.empty()) {
                            SQLite::Statement del_txt(
                                db,
                                "DELETE FROM Text WHERE text_hash = ? "
                                "  AND NOT EXISTS (SELECT 1 FROM Entity_Text et WHERE et.text_hash = Text.text_hash)");
                            for (const auto &th : live_entities.text_hashes) {
                                auto it = text_lower_by_hash.find(th);
                                if (it != text_lower_by_hash.end() && blocked_lowers.count(it->second) > 0) {
                                    continue;
                                }
                                del_txt.bind(1, th);
                                const int affected = del_txt.exec();
                                del_txt.reset();
                                del_txt.clearBindings();
                                if (affected > 0) {
                                    result.pruned_text_hashes.push_back(th);
                                }
                            }
                            result.pruned_text_count = static_cast<int64_t>(result.pruned_text_hashes.size());
                        }
                        if (!live_entities.image_hashes.empty()) {
                            SQLite::Statement del_img(
                                db,
                                "DELETE FROM Image WHERE image_hash = ? "
                                "  AND NOT EXISTS (SELECT 1 FROM Entity_Images ei WHERE ei.image_hash = Image.image_hash)");
                            for (const auto &ih : live_entities.image_hashes) {
                                auto it = image_lower_by_hash.find(ih);
                                if (it != image_lower_by_hash.end() && blocked_lowers.count(it->second) > 0) {
                                    continue;
                                }
                                del_img.bind(1, ih);
                                const int affected = del_img.exec();
                                del_img.reset();
                                del_img.clearBindings();
                                if (affected > 0) {
                                    result.pruned_image_hashes.push_back(ih);
                                }
                            }
                            result.pruned_image_count = static_cast<int64_t>(result.pruned_image_hashes.size());
                        }
                        if (!live_entities.audio_children.empty() || !live_entities.audio_roots.empty()) {
                            std::unordered_set<std::string> blocked_audio;
                            if (!blocked_lowers.empty()) {
                                for (const auto &pcm : live_entities.audio_set) {
                                    auto it = audio_lowers_by_hash.find(pcm);
                                    if (it == audio_lowers_by_hash.end()) {
                                        continue;
                                    }
                                    for (const auto &lh : it->second) {
                                        if (blocked_lowers.count(lh) > 0) {
                                            blocked_audio.insert(pcm);
                                            break;
                                        }
                                    }
                                }
                                bool expanded = true;
                                while (expanded) {
                                    expanded = false;
                                    std::vector<std::string> parents_to_block;
                                    for (const auto &pcm : blocked_audio) {
                                        auto pit = audio_parent_by_hash.find(pcm);
                                        if (pit != audio_parent_by_hash.end() && !pit->second.empty() &&
                                            blocked_audio.count(pit->second) == 0) {
                                            parents_to_block.push_back(pit->second);
                                        }
                                    }
                                    for (auto &parent : parents_to_block) {
                                        if (blocked_audio.insert(std::move(parent)).second) {
                                            expanded = true;
                                        }
                                    }
                                }
                            }
                            SQLite::Statement del_aud(
                                db,
                                "DELETE FROM Audio WHERE pcm_hash = ? "
                                "  AND NOT EXISTS (SELECT 1 FROM Track t WHERE t.pcm_hash = Audio.pcm_hash) "
                                "  AND NOT EXISTS (SELECT 1 FROM Audio c WHERE c.parent_hash = Audio.pcm_hash)");
                            auto delete_audio_pass = [&](std::vector<std::string> &remaining) {
                                std::vector<std::string> next_remaining;
                                size_t deleted_this_pass = 0;
                                for (const auto &pcm : remaining) {
                                    if (blocked_audio.count(pcm) > 0) {
                                        continue;
                                    }
                                    del_aud.bind(1, pcm);
                                    const int affected = del_aud.exec();
                                    del_aud.reset();
                                    del_aud.clearBindings();
                                    if (affected > 0) {
                                        result.pruned_audio_hashes.push_back(pcm);
                                        deleted_this_pass++;
                                    } else {
                                        next_remaining.push_back(pcm);
                                    }
                                }
                                remaining = std::move(next_remaining);
                                return deleted_this_pass;
                            };
                            // Repeat over children until convergence so multi-hop unreferenced chains match dry_run.
                            std::vector<std::string> remaining_children = live_entities.audio_children;
                            while (!remaining_children.empty() && delete_audio_pass(remaining_children) > 0) {
                            }
                            std::vector<std::string> remaining_roots = live_entities.audio_roots;
                            (void)delete_audio_pass(remaining_roots);
                            std::sort(result.pruned_audio_hashes.begin(), result.pruned_audio_hashes.end());
                            result.pruned_audio_count = static_cast<int64_t>(result.pruned_audio_hashes.size());
                        }
                    };

                    if (options.any_entity_gc() && !preview_entities.empty()) {
                        const UnreferencedEntityCandidates raw_live =
                            compute_unreferenced_entities(db, options, filter_set_exact, filter_set_lower);
                        for (const auto &th : raw_live.text_hashes) {
                            if (preview_entities.text_set.count(th) > 0) {
                                live_entities.text_hashes.push_back(th);
                                live_entities.text_set.insert(th);
                            }
                        }
                        for (const auto &ih : raw_live.image_hashes) {
                            if (preview_entities.image_set.count(ih) > 0) {
                                live_entities.image_hashes.push_back(ih);
                                live_entities.image_set.insert(ih);
                            }
                        }
                        for (const auto &pcm : raw_live.audio_children) {
                            if (preview_entities.audio_set.count(pcm) > 0) {
                                live_entities.audio_children.push_back(pcm);
                                live_entities.audio_set.insert(pcm);
                            }
                        }
                        for (const auto &pcm : raw_live.audio_roots) {
                            if (preview_entities.audio_set.count(pcm) > 0) {
                                live_entities.audio_roots.push_back(pcm);
                                live_entities.audio_set.insert(pcm);
                            }
                        }
                        if (!live_entities.text_set.empty()) {
                            SQLite::Statement q(db, "SELECT text_hash, file_hash FROM Text");
                            while (q.executeStep()) {
                                const std::string th = q.getColumn(0).getString();
                                if (!q.isColumnNull(1) && live_entities.text_set.count(th) > 0) {
                                    const std::string fh = q.getColumn(1).getString();
                                    if (!fh.empty()) {
                                        text_lower_by_hash.emplace(th, to_ascii_lower(fh));
                                    }
                                }
                            }
                            q.reset();
                        }
                        if (!live_entities.image_set.empty()) {
                            SQLite::Statement q(db, "SELECT image_hash, file_hash FROM Image");
                            while (q.executeStep()) {
                                const std::string ih = q.getColumn(0).getString();
                                if (!q.isColumnNull(1) && live_entities.image_set.count(ih) > 0) {
                                    const std::string fh = q.getColumn(1).getString();
                                    if (!fh.empty()) {
                                        image_lower_by_hash.emplace(ih, to_ascii_lower(fh));
                                    }
                                }
                            }
                            q.reset();
                        }
                        if (!live_entities.audio_set.empty()) {
                            {
                                SQLite::Statement q(db, "SELECT pcm_hash, parent_hash FROM Audio");
                                while (q.executeStep()) {
                                    const std::string pcm = q.getColumn(0).getString();
                                    if (live_entities.audio_set.count(pcm) > 0) {
                                        audio_parent_by_hash.emplace(
                                            pcm, q.isColumnNull(1) ? std::string{} : q.getColumn(1).getString());
                                    }
                                }
                                q.reset();
                            }
                            {
                                SQLite::Statement q(db, "SELECT pcm_hash, file_hash FROM Audio_Asset");
                                while (q.executeStep()) {
                                    const std::string pcm = q.getColumn(0).getString();
                                    if (live_entities.audio_set.count(pcm) > 0) {
                                        audio_lowers_by_hash[pcm].push_back(
                                            to_ascii_lower(q.getColumn(1).getString()));
                                    }
                                }
                                q.reset();
                            }
                        }
                        if (!live_entities.empty()) {
                            db.exec("SAVEPOINT lyra_prune_entities;");
                            has_entity_savepoint = true;
                            run_entity_gc(failed_group_lowers);
                        }
                    }

                    AssetSnapshot snap = load_asset_snapshot(db);
                    std::unordered_map<std::string, size_t> path_to_staged_idx;
                    std::unordered_set<std::string> failed_path_keys;

                    // Phase 7a/7b: Group DB orphans by lower_hash and wrap each group's DELETE + stage_rename
                    // in a direct SQLite SAVEPOINT so cross-case pairs drop counts together while any
                    // stage_rename failure rolls back Asset/Source_Data and restores already-staged group files.
                    if (!prepared_db_orphans.empty()) {
                        std::vector<std::string> group_order;
                        std::unordered_map<std::string, std::vector<size_t>> groups_by_lower;
                        for (size_t i = 0; i < prepared_db_orphans.size(); ++i) {
                            const std::string &lower = prepared_db_orphans[i].lower_hash;
                            auto [it, inserted] = groups_by_lower.emplace(lower, std::vector<size_t>{});
                            if (inserted) {
                                group_order.push_back(lower);
                            }
                            it->second.push_back(i);
                        }

                        SQLite::Statement del_stmt(
                            db,
                            "DELETE FROM Asset "
                            "WHERE file_hash = ? "
                            "  AND NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = Asset.file_hash) "
                            "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = Asset.file_hash) "
                            "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = Asset.file_hash)");

                        for (const auto &group_lower : group_order) {
                            const auto &indices = groups_by_lower[group_lower];
                            db.exec("SAVEPOINT lyra_prune_grp;");

                            std::vector<size_t> deleted_indices;
                            std::vector<std::string> deleted_exact_hashes;
                            deleted_indices.reserve(indices.size());
                            deleted_exact_hashes.reserve(indices.size());

                            for (size_t idx : indices) {
                                const auto &prep = prepared_db_orphans[idx];
                                del_stmt.bind(1, prep.item.file_hash);
                                const int affected = del_stmt.exec();
                                del_stmt.reset();
                                del_stmt.clearBindings();
                                if (affected > 0) {
                                    if (auto it = snap.lower_counts.find(group_lower);
                                        it != snap.lower_counts.end() && it->second > 0) {
                                        it->second--;
                                        if (it->second == 0) {
                                            snap.lower_counts.erase(it);
                                        }
                                    }
                                    snap.exact_hashes.erase(prep.item.file_hash);
                                    if (auto vec_it = snap.exact_by_lower.find(group_lower);
                                        vec_it != snap.exact_by_lower.end()) {
                                        auto &vec = vec_it->second;
                                        if (auto pos = std::find(vec.begin(), vec.end(), prep.item.file_hash);
                                            pos != vec.end()) {
                                            vec.erase(pos);
                                        }
                                        if (vec.empty()) {
                                            snap.exact_by_lower.erase(vec_it);
                                        }
                                    }
                                    deleted_indices.push_back(idx);
                                    deleted_exact_hashes.push_back(prep.item.file_hash);
                                }
                            }

                            if (deleted_indices.empty()) {
                                db.exec("RELEASE SAVEPOINT lyra_prune_grp;");
                                continue;
                            }

                            const size_t group_staged_start = staged_files.size();
                            std::vector<std::string> group_staged_keys;
                            std::vector<PendingDbOrphan> group_pending;
                            group_pending.reserve(deleted_indices.size());
                            bool group_had_stage_failure = false;

                            const bool still_owned_by_other_row =
                                (snap.lower_counts.find(group_lower) != snap.lower_counts.end() &&
                                 snap.lower_counts[group_lower] > 0);

                            for (size_t idx : deleted_indices) {
                                auto &prep = prepared_db_orphans[idx];
                                PendingDbOrphan pending;
                                pending.item = prep.item;
                                if (!still_owned_by_other_row) {
                                    for (const auto &[disk_idx, p] : prep.disk_files) {
                                        (void)disk_idx;
                                        const std::string key = normalize_staging_registry_key(p);
                                        if (auto it = path_to_staged_idx.find(key); it != path_to_staged_idx.end()) {
                                            pending.staged_indices.push_back(it->second);
                                            continue;
                                        }
                                        if (failed_path_keys.count(key) > 0) {
                                            group_had_stage_failure = true;
                                            continue;
                                        }
                                        const auto [outcome, staged_idx] = stage_file_for_deletion(
                                            p,
                                            key,
                                            pending.item.file_hash,
                                            "db_orphan",
                                            active_guard,
                                            staged_files,
                                            result.failed_files,
                                            path_to_staged_idx,
                                            failed_path_keys);
                                        if (outcome == StageOutcome::kStaged) {
                                            pending.staged_indices.push_back(staged_idx);
                                            group_staged_keys.push_back(key);
                                        } else if (outcome == StageOutcome::kFailed) {
                                            group_had_stage_failure = true;
                                        }
                                    }
                                }
                                group_pending.push_back(std::move(pending));
                            }

                            if (group_had_stage_failure) {
                                failed_group_lowers.insert(group_lower);
                                for (size_t s = staged_files.size(); s > group_staged_start; --s) {
                                    const auto &sf = staged_files[s - 1];
                                    const RestoreResult rres =
                                        restore_staged_file_no_overwrite(sf.staged_path, sf.original_path);
                                    active_guard.untrack(sf.staged_path);
                                    if (rres.outcome == RestoreOutcome::kFailed) {
                                        result.failed_files.push_back(CasPruneFailedFile{
                                            .file_hash = sf.file_hash,
                                            .source = "prune_staging",
                                            .path = sf.staged_path.string(),
                                            .stage = "restore_staging",
                                            .reason = rres.error,
                                        });
                                    }
                                }
                                staged_files.resize(group_staged_start);
                                for (const auto &key : group_staged_keys) {
                                    path_to_staged_idx.erase(key);
                                }
                                db.exec("ROLLBACK TO SAVEPOINT lyra_prune_grp;");
                                db.exec("RELEASE SAVEPOINT lyra_prune_grp;");
                                for (const auto &restored_hash : deleted_exact_hashes) {
                                    snap.lower_counts[group_lower]++;
                                    snap.exact_hashes.insert(restored_hash);
                                    snap.exact_by_lower[group_lower].push_back(restored_hash);
                                }
                            } else {
                                db.exec("RELEASE SAVEPOINT lyra_prune_grp;");
                                for (auto &pending : group_pending) {
                                    pending_db_orphans.push_back(std::move(pending));
                                }
                            }
                        }
                    }

                    if (has_entity_savepoint) {
                        bool entity_backed_stage_failure = false;
                        if (!failed_group_lowers.empty()) {
                            for (const auto &th : result.pruned_text_hashes) {
                                auto it = text_lower_by_hash.find(th);
                                if (it != text_lower_by_hash.end() && failed_group_lowers.count(it->second) > 0) {
                                    entity_backed_stage_failure = true;
                                    break;
                                }
                            }
                            if (!entity_backed_stage_failure) {
                                for (const auto &ih : result.pruned_image_hashes) {
                                    auto it = image_lower_by_hash.find(ih);
                                    if (it != image_lower_by_hash.end() && failed_group_lowers.count(it->second) > 0) {
                                        entity_backed_stage_failure = true;
                                        break;
                                    }
                                }
                            }
                            if (!entity_backed_stage_failure) {
                                for (const auto &pcm : result.pruned_audio_hashes) {
                                    auto it = audio_lowers_by_hash.find(pcm);
                                    if (it == audio_lowers_by_hash.end()) {
                                        continue;
                                    }
                                    for (const auto &lh : it->second) {
                                        if (failed_group_lowers.count(lh) > 0) {
                                            entity_backed_stage_failure = true;
                                            break;
                                        }
                                    }
                                    if (entity_backed_stage_failure) {
                                        break;
                                    }
                                }
                            }
                        }

                        if (entity_backed_stage_failure) {
                            db.exec("ROLLBACK TO SAVEPOINT lyra_prune_entities;");
                            std::unordered_set<std::string> replay_blocked_lowers = failed_group_lowers;
                            std::unordered_set<std::string> blocked_audio;
                            bool changed = true;
                            while (changed) {
                                changed = false;
                                for (const auto &pcm : live_entities.audio_set) {
                                    if (blocked_audio.count(pcm) > 0) {
                                        continue;
                                    }
                                    auto it = audio_lowers_by_hash.find(pcm);
                                    if (it == audio_lowers_by_hash.end()) {
                                        continue;
                                    }
                                    for (const auto &lh : it->second) {
                                        if (replay_blocked_lowers.count(lh) > 0) {
                                            blocked_audio.insert(pcm);
                                            changed = true;
                                            break;
                                        }
                                    }
                                }
                                std::vector<std::string> parents_to_block;
                                for (const auto &pcm : blocked_audio) {
                                    auto pit = audio_parent_by_hash.find(pcm);
                                    if (pit != audio_parent_by_hash.end() && !pit->second.empty() &&
                                        blocked_audio.count(pit->second) == 0) {
                                        parents_to_block.push_back(pit->second);
                                    }
                                }
                                for (auto &parent : parents_to_block) {
                                    if (blocked_audio.insert(std::move(parent)).second) {
                                        changed = true;
                                    }
                                }
                                for (const auto &pcm : blocked_audio) {
                                    auto it = audio_lowers_by_hash.find(pcm);
                                    if (it == audio_lowers_by_hash.end()) {
                                        continue;
                                    }
                                    for (const auto &lh : it->second) {
                                        if (!lh.empty() && replay_blocked_lowers.insert(lh).second) {
                                            changed = true;
                                        }
                                    }
                                }
                            }
                            run_entity_gc(replay_blocked_lowers);

                            std::vector<std::string> replay_group_order;
                            std::unordered_map<std::string, std::vector<size_t>> replay_groups;
                            for (size_t i = 0; i < pending_db_orphans.size(); ++i) {
                                const std::string lh = to_ascii_lower(pending_db_orphans[i].item.file_hash);
                                auto [it, inserted] = replay_groups.emplace(lh, std::vector<size_t>{});
                                if (inserted) {
                                    replay_group_order.push_back(lh);
                                }
                                it->second.push_back(i);
                            }

                            SQLite::Statement replay_del_stmt(
                                db,
                                "DELETE FROM Asset "
                                "WHERE file_hash = ? "
                                "  AND NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = Asset.file_hash) "
                                "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = Asset.file_hash) "
                                "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = Asset.file_hash)");

                            std::vector<PendingDbOrphan> kept_pending;
                            kept_pending.reserve(pending_db_orphans.size());
                            std::unordered_set<size_t> still_used_staged;
                            std::vector<size_t> candidate_restore_indices;

                            for (const auto &gl : replay_group_order) {
                                const auto &idxs = replay_groups[gl];
                                db.exec("SAVEPOINT lyra_prune_replay_grp;");
                                bool group_ok = true;
                                for (size_t pi : idxs) {
                                    replay_del_stmt.bind(1, pending_db_orphans[pi].item.file_hash);
                                    const int affected = replay_del_stmt.exec();
                                    replay_del_stmt.reset();
                                    replay_del_stmt.clearBindings();
                                    if (affected == 0) {
                                        group_ok = false;
                                        break;
                                    }
                                }
                                if (group_ok) {
                                    db.exec("RELEASE SAVEPOINT lyra_prune_replay_grp;");
                                    for (size_t pi : idxs) {
                                        for (size_t sidx : pending_db_orphans[pi].staged_indices) {
                                            still_used_staged.insert(sidx);
                                        }
                                        kept_pending.push_back(std::move(pending_db_orphans[pi]));
                                    }
                                } else {
                                    db.exec("ROLLBACK TO SAVEPOINT lyra_prune_replay_grp;");
                                    db.exec("RELEASE SAVEPOINT lyra_prune_replay_grp;");
                                    for (size_t pi : idxs) {
                                        const std::string &fh = pending_db_orphans[pi].item.file_hash;
                                        snap.lower_counts[gl]++;
                                        snap.exact_hashes.insert(fh);
                                        snap.exact_by_lower[gl].push_back(fh);
                                        for (size_t sidx : pending_db_orphans[pi].staged_indices) {
                                            candidate_restore_indices.push_back(sidx);
                                        }
                                    }
                                }
                            }

                            std::sort(candidate_restore_indices.rbegin(), candidate_restore_indices.rend());
                            candidate_restore_indices.erase(
                                std::unique(candidate_restore_indices.begin(), candidate_restore_indices.end()),
                                candidate_restore_indices.end());
                            for (size_t sidx : candidate_restore_indices) {
                                if (still_used_staged.count(sidx) > 0 || staged_files[sidx].staged_path.empty()) {
                                    continue;
                                }
                                auto &sf = staged_files[sidx];
                                const RestoreResult rres =
                                    restore_staged_file_no_overwrite(sf.staged_path, sf.original_path);
                                active_guard.untrack(sf.staged_path);
                                if (rres.outcome == RestoreOutcome::kFailed) {
                                    result.failed_files.push_back(CasPruneFailedFile{
                                        .file_hash = sf.file_hash,
                                        .source = "prune_staging",
                                        .path = sf.staged_path.string(),
                                        .stage = "restore_staging",
                                        .reason = rres.error,
                                    });
                                }
                                sf.staged_path.clear();
                                for (auto pit = path_to_staged_idx.begin(); pit != path_to_staged_idx.end();) {
                                    if (pit->second == sidx) {
                                        pit = path_to_staged_idx.erase(pit);
                                    } else {
                                        ++pit;
                                    }
                                }
                            }
                            pending_db_orphans = std::move(kept_pending);
                        }
                        db.exec("RELEASE SAVEPOINT lyra_prune_entities;");
                    }

                    // Phase 7c: Atomically stage disk-only untracked files ONLY if still absent from Asset
                    pending_disk_orphans.reserve(prepared_disk_orphans.size());
                    for (auto &prep : prepared_disk_orphans) {
                        const bool now_tracked =
                            (snap.lower_counts.find(prep.lower_hash) != snap.lower_counts.end() &&
                             snap.lower_counts[prep.lower_hash] > 0);
                        if (now_tracked) {
                            continue;
                        }
                        const std::string key = normalize_staging_registry_key(prep.path);
                        if (auto it = path_to_staged_idx.find(key); it != path_to_staged_idx.end()) {
                            pending_disk_orphans.push_back(PendingDiskOrphan{
                                .item = std::move(prep.item),
                                .staged_index = it->second,
                            });
                            continue;
                        }
                        if (failed_path_keys.count(key) > 0) {
                            continue;
                        }
                        const auto [outcome, staged_idx] = stage_file_for_deletion(
                            prep.path,
                            key,
                            prep.item.file_hash,
                            "disk_untracked",
                            active_guard,
                            staged_files,
                            result.failed_files,
                            path_to_staged_idx,
                            failed_path_keys);
                        if (outcome == StageOutcome::kStaged) {
                            pending_disk_orphans.push_back(PendingDiskOrphan{
                                .item = std::move(prep.item),
                                .staged_index = staged_idx,
                            });
                        }
                    }

                    // Phase 7d: Reconcile abandoned .tmp_prune_<uuid>[_<orig>] files left by prior crashes or unlink failures
                    for (const auto &cand : candidate_staging_files) {
                        if (!active_guard.try_track(cand.staged_path)) {
                            continue;
                        }
                        std::error_code st_ec;
                        const fs::file_status st = fs::symlink_status(cand.staged_path, st_ec);
                        if (st_ec == std::errc::no_such_file_or_directory || (!st_ec && !fs::exists(st))) {
                            active_guard.untrack(cand.staged_path);
                            continue;
                        }
                        if (st_ec) {
                            active_guard.untrack(cand.staged_path);
                            result.failed_files.push_back(CasPruneFailedFile{
                                .file_hash = cand.exact_hash.value_or(cand.staged_path.filename().string()),
                                .source = "prune_staging",
                                .path = cand.staged_path.string(),
                                .stage = "cleanup_staging",
                                .reason = st_ec.message(),
                            });
                            continue;
                        }
                        if (fs::is_symlink(st) || !fs::is_regular_file(st)) {
                            active_guard.untrack(cand.staged_path);
                            continue;
                        }

                        const int64_t fsize = safe_regular_file_size(cand.staged_path);
                        auto queue_staging_cleanup = [&]() {
                            post_commit_cleanup_staging.push_back(StagedPruneFile{
                                .file_hash = cand.exact_hash.value_or(cand.staged_path.filename().string()),
                                .source = "prune_staging",
                                .original_path = cand.staged_path,
                                .staged_path = cand.staged_path,
                                .file_size = fsize,
                                .remove_failed = false,
                                .staging_orphan_item = make_prune_staging_orphan_item(cand, fsize),
                            });
                        };

                        if (!cand.orig_filename.has_value()) {
                            const UnmappedStagingCheck chk =
                                inspect_unmapped_staging_file(cand.staged_path, m_storage_root, snap.exact_by_lower);
                            if (chk.safety != UnmappedStagingSafety::kSafeToDelete) {
                                active_guard.untrack(cand.staged_path);
                                result.failed_files.push_back(CasPruneFailedFile{
                                    .file_hash = cand.staged_path.filename().string(),
                                    .source = "prune_staging",
                                    .path = cand.staged_path.string(),
                                    .stage = "cleanup_staging",
                                    .reason = chk.error,
                                });
                            } else {
                                queue_staging_cleanup();
                            }
                            continue;
                        }

                        const bool exact_tracked_in_canonical =
                            cand.exact_hash.has_value() && cand.in_canonical_shard &&
                            snap.exact_hashes.count(*cand.exact_hash) > 0;
                        if (!exact_tracked_in_canonical) {
                            queue_staging_cleanup();
                            continue;
                        }

                        const CanonicalPrefixResult pchk =
                            inspect_canonical_prefix(cand.staged_path.parent_path(), *cand.exact_hash);
                        if (pchk.status == CanonicalPrefixStatus::kError ||
                            pchk.status == CanonicalPrefixStatus::kUnverifiedOnly) {
                            active_guard.untrack(cand.staged_path);
                            result.failed_files.push_back(CasPruneFailedFile{
                                .file_hash = *cand.exact_hash,
                                .source = "prune_staging",
                                .path = cand.staged_path.string(),
                                .stage = "restore_staging",
                                .reason = pchk.error,
                            });
                            continue;
                        }
                        if (pchk.status == CanonicalPrefixStatus::kVerifiedMatch) {
                            queue_staging_cleanup();
                            continue;
                        }

                        const std::string actual_hash = utils::Sha256::hash_file(cand.staged_path.string());
                        if (actual_hash.empty() || to_ascii_lower(actual_hash) != *cand.lower_hash) {
                            active_guard.untrack(cand.staged_path);
                            result.failed_files.push_back(CasPruneFailedFile{
                                .file_hash = *cand.exact_hash,
                                .source = "prune_staging",
                                .path = cand.staged_path.string(),
                                .stage = "restore_staging",
                                .reason = actual_hash.empty()
                                              ? "Failed to compute SHA-256 of staged prune file before restore."
                                              : "SHA-256 mismatch while restoring staged prune file.",
                            });
                            continue;
                        }

                        const fs::path restore_target = cand.staged_path.parent_path() / *cand.orig_filename;
                        const RestoreResult restore_res =
                            restore_staged_file_no_overwrite(cand.staged_path, restore_target);
                        active_guard.untrack(cand.staged_path);
                        if (restore_res.outcome == RestoreOutcome::kRemovedDuplicate) {
                            freed_duplicate_staging_bytes += fsize;
                            deduplicated_staging_orphans.push_back(make_prune_staging_orphan_item(cand, fsize));
                        } else if (restore_res.outcome == RestoreOutcome::kFailed) {
                            result.failed_files.push_back(CasPruneFailedFile{
                                .file_hash = *cand.exact_hash,
                                .source = "prune_staging",
                                .path = cand.staged_path.string(),
                                .stage = "restore_staging",
                                .reason = restore_res.error,
                            });
                        }
                    }

                    tx->commit();
                } catch (...) {
                    reconcile_staged_on_failure(db, m_db_context, tx, staged_files);
                    throw;
                }
            }

            // Phase 8: Post-commit unlink of unique staged paths (outside the write lock).
            //          Failures leave residual .tmp_prune_* files and are reported in failed_files for retry.
            result.freed_bytes += freed_duplicate_staging_bytes;
            for (auto &item : deduplicated_staging_orphans) {
                result.deleted_count++;
                result.orphans.push_back(std::move(item));
            }

            std::vector<fs::path> dirs_to_cleanup;
            dirs_to_cleanup.reserve(staged_files.size() + post_commit_cleanup_staging.size());

            auto unlink_staged = [&](std::vector<StagedPruneFile> &entries, const char *stage_label, bool record_as_orphan) {
                for (auto &entry : entries) {
                    if (entry.staged_path.empty()) {
                        continue;
                    }
                    std::error_code rm_ec;
                    const bool removed = fs::remove(entry.staged_path, rm_ec);
                    if (rm_ec) {
                        entry.remove_failed = true;
                        result.failed_files.push_back(CasPruneFailedFile{
                            .file_hash = entry.file_hash,
                            .source = entry.source,
                            .path = entry.staged_path.string(),
                            .stage = stage_label,
                            .reason = rm_ec.message(),
                        });
                    } else if (removed) {
                        result.freed_bytes += entry.file_size;
                        dirs_to_cleanup.push_back(entry.staged_path);
                        if (record_as_orphan && entry.staging_orphan_item.has_value()) {
                            result.deleted_count++;
                            result.orphans.push_back(std::move(*entry.staging_orphan_item));
                        }
                    }
                }
            };

            unlink_staged(staged_files, "remove", false);
            unlink_staged(post_commit_cleanup_staging, "cleanup_staging", true);

            std::unordered_set<std::string> failed_cleanup_hashes_lower;
            for (const auto &entry : post_commit_cleanup_staging) {
                if (entry.remove_failed && !entry.file_hash.empty()) {
                    failed_cleanup_hashes_lower.insert(to_ascii_lower(entry.file_hash));
                }
            }

            for (auto &pending : pending_db_orphans) {
                bool has_disk_failure =
                    failed_cleanup_hashes_lower.count(to_ascii_lower(pending.item.file_hash)) > 0;
                for (size_t sidx : pending.staged_indices) {
                    if (staged_files[sidx].remove_failed) {
                        has_disk_failure = true;
                    }
                }
                if (!has_disk_failure) {
                    result.deleted_count++;
                    result.orphans.push_back(std::move(pending.item));
                }
            }

            for (auto &pending : pending_disk_orphans) {
                if (!staged_files[pending.staged_index].remove_failed) {
                    result.deleted_count++;
                    result.orphans.push_back(std::move(pending.item));
                }
            }

            if (!dirs_to_cleanup.empty()) {
                try {
                    auto dir_lock_tx = m_db_context.begin_transaction();
                    std::unordered_set<std::string> visited_parents;
                    for (const auto &removed_path : dirs_to_cleanup) {
                        const std::string parent_key = normalize_staging_registry_key(removed_path.parent_path());
                        if (visited_parents.insert(parent_key).second) {
                            cleanup_empty_cas_parent_dirs(objects_dir, removed_path);
                        }
                    }
                } catch (...) {
                    // Best-effort empty shard cleanup after commit must never fail prune_orphans().
                }
            }
        }

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to prune CAS orphans: ") + e.what()});
    }
}

tl::expected<CasClearWaveformsResult, Error> CasMaintenanceService::clear_waveforms() {
    try {
        CasClearWaveformsResult result;
        const fs::path cache_dir = fs::path(m_storage_root) / ".cache" / "waveforms";

        std::error_code ec;
        const fs::file_status st = fs::symlink_status(cache_dir, ec);
        if (ec == std::errc::no_such_file_or_directory || (!ec && !fs::exists(st))) {
            return result;
        }
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to inspect waveform cache directory: " + ec.message()});
        }
        if (fs::is_symlink(st) || !fs::is_directory(st)) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Waveform cache path is not a directory."});
        }

        fs::directory_iterator it(cache_dir, ec);
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to open waveform cache directory: " + ec.message()});
        }
        fs::directory_iterator end;

        std::vector<fs::path> targets;
        while (it != end) {
            const fs::path p = it->path();
            if (is_regular_non_symlink(p) && p.extension() == ".bin") {
                targets.push_back(p);
            }
            it.increment(ec);
            if (ec) {
                return tl::unexpected(Error{
                    ErrorType::OperationFailed,
                    "Failed to traverse waveform cache directory: " + ec.message()});
            }
        }

        for (const auto &target : targets) {
            const int64_t fsize = safe_regular_file_size(target);
            std::error_code rm_ec;
            const bool removed = fs::remove(target, rm_ec);
            if (rm_ec && rm_ec != std::errc::no_such_file_or_directory) {
                return tl::unexpected(Error{
                    ErrorType::OperationFailed,
                    "Failed to remove waveform cache file: " + rm_ec.message()});
            }
            if (removed) {
                result.cleared_files++;
                result.freed_bytes += fsize;
            }
        }

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::OperationFailed, std::string("Failed to clear waveform cache: ") + e.what()});
    }
}

json CasMaintenanceService::to_json(const CasStatsResult &res) {
    return json{
        {"total_objects", res.total_objects},
        {"total_bytes", res.total_bytes},
        {"audio_bytes", res.audio_bytes},
        {"image_bytes", res.image_bytes},
        {"text_bytes", res.text_bytes},
        {"other_bytes", res.other_bytes},
        {"disk_objects", res.disk_objects},
        {"disk_bytes", res.disk_bytes},
        {"has_disk_mismatch", res.has_disk_mismatch},
        {"waveform_cache_bytes", res.waveform_cache_bytes},
        {"database_bytes", res.database_bytes},
        {"orphaned_count", res.orphaned_count},
        {"orphaned_bytes", res.orphaned_bytes},
    };
}

json CasMaintenanceService::to_json(const CasVerifyAllResult &res) {
    json mismatches_arr = json::array();
    for (const auto &m : res.mismatches) {
        mismatches_arr.push_back(json{
            {"file_hash", sanitize_utf8_for_json(m.file_hash)},
            {"reason", m.reason},
            {"expected_hash", m.expected_hash.has_value() ? json(sanitize_utf8_for_json(*m.expected_hash)) : json(nullptr)},
            {"actual_hash", m.actual_hash.has_value() ? json(sanitize_utf8_for_json(*m.actual_hash)) : json(nullptr)},
            {"path", m.path.has_value() ? json(sanitize_utf8_for_json(*m.path)) : json(nullptr)},
        });
    }
    return json{
        {"checked", res.checked},
        {"valid", res.valid},
        {"missing", res.missing},
        {"corrupted", res.corrupted},
        {"untracked", res.untracked},
        {"mismatches", std::move(mismatches_arr)},
    };
}

json CasMaintenanceService::to_json(const CasPruneOrphansResult &res) {
    json orphans_arr = json::array();
    for (const auto &item : res.orphans) {
        json sd_arr = json::array();
        for (const auto &sd : item.source_data) {
            sd_arr.push_back(json{
                {"id", sanitize_utf8_for_json(sd.id)},
                {"source_type", sanitize_utf8_for_json(sd.source_type)},
                {"original_path", sanitize_utf8_for_json(sd.original_path)},
                {"created_at", sanitize_utf8_for_json(sd.created_at)},
                {"note", sanitize_utf8_for_json(sd.note)},
            });
        }
        orphans_arr.push_back(json{
            {"file_hash", sanitize_utf8_for_json(item.file_hash)},
            {"source", item.source},
            {"path", item.path.has_value() ? json(sanitize_utf8_for_json(*item.path)) : json(nullptr)},
            {"file_exists", item.file_exists},
            {"file_size", item.file_size},
            {"mime_type", sanitize_utf8_for_json(item.mime_type)},
            {"asset_type", sanitize_utf8_for_json(item.asset_type)},
            {"created_at", item.created_at.has_value() ? json(sanitize_utf8_for_json(*item.created_at)) : json(nullptr)},
            {"source_data", std::move(sd_arr)},
            {"inspection", item.inspection},
        });
    }
    json failed_arr = json::array();
    for (const auto &f : res.failed_files) {
        failed_arr.push_back(json{
            {"file_hash", sanitize_utf8_for_json(f.file_hash)},
            {"source", f.source},
            {"path", sanitize_utf8_for_json(f.path)},
            {"stage", f.stage},
            {"reason", sanitize_utf8_for_json(f.reason)},
        });
    }
    return json{
        {"dry_run", res.dry_run},
        {"deleted_count", res.deleted_count},
        {"freed_bytes", res.freed_bytes},
        {"pruned_audio_count", res.pruned_audio_count},
        {"pruned_image_count", res.pruned_image_count},
        {"pruned_text_count", res.pruned_text_count},
        {"pruned_audio_hashes",
         [&]() {
             json arr = json::array();
             for (const auto &h : res.pruned_audio_hashes) {
                 arr.push_back(sanitize_utf8_for_json(h));
             }
             return arr;
         }()},
        {"pruned_image_hashes",
         [&]() {
             json arr = json::array();
             for (const auto &h : res.pruned_image_hashes) {
                 arr.push_back(sanitize_utf8_for_json(h));
             }
             return arr;
         }()},
        {"pruned_text_hashes",
         [&]() {
             json arr = json::array();
             for (const auto &h : res.pruned_text_hashes) {
                 arr.push_back(sanitize_utf8_for_json(h));
             }
             return arr;
         }()},
        {"orphans", std::move(orphans_arr)},
        {"failed_files", std::move(failed_arr)},
    };
}

json CasMaintenanceService::to_json(const CasClearWaveformsResult &res) {
    return json{
        {"cleared_files", res.cleared_files},
        {"freed_bytes", res.freed_bytes},
    };
}

} // namespace lyra
