/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <filesystem>
#include <string>
#include <tl/expected.hpp>
#include <vector>

namespace lyra {
namespace utils {

class TempCleanup {
  public:
    explicit TempCleanup(std::filesystem::path path);
    ~TempCleanup();
    void dismiss();
    void force_cleanup();

  private:
    std::filesystem::path m_path;
    bool m_active = true;
};

class StorageHelper {
  public:
    // Strict CAS input validation:
    // Validates exact 64 lowercase ASCII hexadecimal characters ([0-9a-f]).
    static bool is_valid_sha256_hex(const std::string &hash);

    // Validates that extension is empty OR starts with '.' followed by 1..15 ASCII alphanumerics ([0-9A-Za-z]).
    static bool is_valid_extension(const std::string &ext);

    // CAS directory resolving:
    // Resolves the directory storage_root/objects/xx/yy where xx and yy are the first 2 and second 2 hex characters of the file_hash.
    // Throws std::invalid_argument if file_hash is invalid or the resolved path escapes storage_root/objects.
    static std::filesystem::path resolve_cas_dir(const std::string &storage_root, const std::string &file_hash);

    // Resolves the target file path in CAS: storage_root/objects/xx/yy/file_hash.ext
    // Throws std::invalid_argument if file_hash or extension is invalid, or if the resolved path escapes storage_root/objects.
    static std::filesystem::path resolve_cas_path(const std::string &storage_root, const std::string &file_hash, const std::string &extension);

    // Temp path generation:
    // Generates a temp path storage_root/tmp/<uuid>.<ext>
    static std::filesystem::path generate_temp_path(const std::string &storage_root, const std::string &extension);

    // Safe file copying to temp:
    // Ensures temp directory exists and copies the file from source_path to temp_path.
    static tl::expected<void, std::string> copy_to_temp(const std::string &source_path, const std::filesystem::path &temp_path);

    // Durably and immutably publishes temp_path to target_path (fsync -> chmod 0444 -> atomic no-replace link/rename -> fsync parent dir).
    // Treats EEXIST as safe idempotent deduplication without overwriting existing CAS blobs.
    static tl::expected<void, std::string> move_to_cas(const std::filesystem::path &temp_path, const std::filesystem::path &target_path);

    // Durably and immutably publishes temp_path to target_path ONLY if target_path does not already exist.
    // Performs fsync(file) -> chmod(0444) -> atomic no-replace publish -> fsync(parent_dir).
    // Returns true if this call created target_path, false if target_path already existed.
    static tl::expected<bool, std::string> move_to_cas_if_absent(const std::filesystem::path &temp_path, const std::filesystem::path &target_path);

    // Directory scanning:
    // Finds a file in a target directory that starts with the given file_hash prefix.
    static tl::expected<std::string, std::string> find_file_by_prefix(const std::filesystem::path &dir, const std::string &prefix);

    // Cleanups:
    // Safely removes a file.
    static tl::expected<void, std::string> remove_file(const std::filesystem::path &path);

    // Helper to get file size
    static tl::expected<uintmax_t, std::string> get_file_size(const std::filesystem::path &path);
};

} // namespace utils
} // namespace lyra
