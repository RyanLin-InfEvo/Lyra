/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "storage_helper.h"
#include "uuid_generator.h"
#include <cerrno>
#include <cstdio>
#include <stdexcept>
#include <system_error>
#ifndef _WIN32
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/fs.h>
#include <sys/syscall.h>
#endif
#endif

namespace lyra {
namespace utils {

namespace {

bool is_strictly_within(const std::filesystem::path &base, const std::filesystem::path &candidate) {
    const auto norm_base = base.lexically_normal();
    const auto norm_cand = candidate.lexically_normal();
    auto base_it = norm_base.begin();
    auto cand_it = norm_cand.begin();

    for (; base_it != norm_base.end(); ++base_it) {
        if (base_it->empty() || *base_it == ".") {
            continue;
        }
        while (cand_it != norm_cand.end() && (cand_it->empty() || *cand_it == ".")) {
            ++cand_it;
        }
        if (cand_it == norm_cand.end() || *base_it != *cand_it) {
            return false;
        }
        ++cand_it;
    }

    bool has_child = false;
    for (; cand_it != norm_cand.end(); ++cand_it) {
        if (cand_it->empty() || *cand_it == ".") {
            continue;
        }
        if (*cand_it == "..") {
            return false;
        }
        has_child = true;
    }
    return has_child;
}

#ifndef _WIN32
tl::expected<void, std::string> fsync_and_seal_readonly(const std::filesystem::path &path) {
    int fd = -1;
    do {
        fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC);
    } while (fd == -1 && errno == EINTR);
    if (fd == -1) {
        return tl::unexpected("Failed to open temp file for fsync/chmod: " + std::error_code(errno, std::generic_category()).message());
    }

    int fsync_res = 0;
    do {
        fsync_res = ::fsync(fd);
    } while (fsync_res == -1 && errno == EINTR);
    if (fsync_res == -1 && errno != EINVAL && errno != EROFS) {
        const int err = errno;
        ::close(fd);
        return tl::unexpected("Failed to fsync temp file before CAS publish: " + std::error_code(err, std::generic_category()).message());
    }

    if (::fchmod(fd, S_IRUSR | S_IRGRP | S_IROTH) == -1) {
        const int err = errno;
        ::close(fd);
        return tl::unexpected("Failed to set read-only (0444) permissions on CAS file: " + std::error_code(err, std::generic_category()).message());
    }

    ::close(fd);
    return {};
}

tl::expected<void, std::string> fsync_directory(const std::filesystem::path &dir_path) {
    int dir_fd = -1;
    do {
        dir_fd = ::open(dir_path.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    } while (dir_fd == -1 && errno == EINTR);
    if (dir_fd == -1) {
        return tl::unexpected("Failed to open CAS parent directory for fsync: " + std::error_code(errno, std::generic_category()).message());
    }

    int fsync_res = 0;
    do {
        fsync_res = ::fsync(dir_fd);
    } while (fsync_res == -1 && errno == EINTR);
    const int err = errno;
    ::close(dir_fd);

    if (fsync_res == -1 && err != EINVAL && err != EROFS && err != EBADF) {
        return tl::unexpected("Failed to fsync CAS parent directory: " + std::error_code(err, std::generic_category()).message());
    }
    return {};
}

int rename_noreplace(const std::filesystem::path &src, const std::filesystem::path &dst) {
#if defined(__linux__) && defined(SYS_renameat2) && defined(RENAME_NOREPLACE)
    return static_cast<int>(::syscall(SYS_renameat2, AT_FDCWD, src.c_str(), AT_FDCWD, dst.c_str(), RENAME_NOREPLACE));
#else
    (void)src;
    (void)dst;
    errno = ENOSYS;
    return -1;
#endif
}
#endif

} // namespace

TempCleanup::TempCleanup(std::filesystem::path path)
    : m_path(std::move(path)), m_active(true) {}

TempCleanup::~TempCleanup() {
    if (m_active && !m_path.empty()) {
        std::error_code ec;
        std::filesystem::remove(m_path, ec);
    }
}

void TempCleanup::dismiss() {
    m_active = false;
}

void TempCleanup::force_cleanup() {
    if (m_active && !m_path.empty()) {
        std::error_code ec;
        std::filesystem::remove(m_path, ec);
        m_active = false;
    }
}

bool StorageHelper::is_valid_sha256_hex(const std::string &hash) {
    if (hash.size() != 64) {
        return false;
    }
    for (char ch : hash) {
        const bool is_digit = (ch >= '0' && ch <= '9');
        const bool is_lower_hex = (ch >= 'a' && ch <= 'f');
        if (!is_digit && !is_lower_hex) {
            return false;
        }
    }
    return true;
}

bool StorageHelper::is_valid_extension(const std::string &ext) {
    if (ext.empty()) {
        return true;
    }
    // Must start with '.' followed by 1..15 ASCII alphanumerics ([0-9A-Za-z])
    if (ext.size() < 2 || ext.size() > 16 || ext[0] != '.') {
        return false;
    }
    for (size_t i = 1; i < ext.size(); ++i) {
        const unsigned char c = static_cast<unsigned char>(ext[i]);
        const bool is_alnum = (c >= '0' && c <= '9') ||
                              (c >= 'a' && c <= 'z') ||
                              (c >= 'A' && c <= 'Z');
        if (!is_alnum) {
            return false;
        }
    }
    return true;
}

std::filesystem::path StorageHelper::resolve_cas_dir(const std::string &storage_root, const std::string &file_hash) {
    if (storage_root.empty()) {
        throw std::invalid_argument("Storage root must not be empty for CAS resolution");
    }
    if (!is_valid_sha256_hex(file_hash)) {
        throw std::invalid_argument("Invalid SHA-256 hash for CAS resolution");
    }
    namespace fs = std::filesystem;
    const fs::path objects_root = (fs::path(storage_root) / "objects").lexically_normal();
    const std::string xx = file_hash.substr(0, 2);
    const std::string yy = file_hash.substr(2, 2);
    const fs::path cas_dir = (objects_root / xx / yy).lexically_normal();
    if (!is_strictly_within(objects_root, cas_dir)) {
        throw std::invalid_argument("Resolved CAS directory escapes storage_root/objects");
    }
    return cas_dir;
}

std::filesystem::path StorageHelper::resolve_cas_path(const std::string &storage_root, const std::string &file_hash, const std::string &extension) {
    if (!is_valid_extension(extension)) {
        throw std::invalid_argument("Invalid file extension for CAS resolution");
    }
    namespace fs = std::filesystem;
    const fs::path objects_root = (fs::path(storage_root) / "objects").lexically_normal();
    const fs::path cas_dir = resolve_cas_dir(storage_root, file_hash);
    const fs::path cas_path = (cas_dir / (file_hash + extension)).lexically_normal();
    if (!is_strictly_within(objects_root, cas_path)) {
        throw std::invalid_argument("Resolved CAS path escapes storage_root/objects");
    }
    return cas_path;
}

std::filesystem::path StorageHelper::generate_temp_path(const std::string &storage_root, const std::string &extension) {
    const std::string temp_filename = UuidGenerator::generate_v4() + extension;
    return std::filesystem::path(storage_root) / "tmp" / temp_filename;
}

tl::expected<void, std::string> StorageHelper::copy_to_temp(const std::string &source_path, const std::filesystem::path &temp_path) {
    namespace fs = std::filesystem;
    const fs::path src_path(source_path);
    std::error_code ec;
    if (!fs::is_regular_file(src_path, ec) || ec) {
        return tl::unexpected("Source path does not exist or is not a regular file: " + source_path);
    }

    try {
        fs::create_directories(temp_path.parent_path());
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to create temporary directory: " + std::string(e.what()));
    }

    try {
        fs::copy_file(src_path, temp_path, fs::copy_options::overwrite_existing);
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to copy source file to temp path: " + std::string(e.what()));
    }

    return {};
}

tl::expected<void, std::string> StorageHelper::move_to_cas(const std::filesystem::path &temp_path, const std::filesystem::path &target_path) {
    auto res = move_to_cas_if_absent(temp_path, target_path);
    if (!res) {
        return tl::unexpected(res.error());
    }
    return {};
}

tl::expected<bool, std::string> StorageHelper::move_to_cas_if_absent(
    const std::filesystem::path &temp_path,
    const std::filesystem::path &target_path) {
    namespace fs = std::filesystem;
    std::error_code ec;
    fs::create_directories(target_path.parent_path(), ec);
    if (ec) {
        return tl::unexpected("Failed to create target directories: " + ec.message());
    }

#ifndef _WIN32
    auto is_hardlink_unsupported = [](int e) {
        return e == EPERM || e == EOPNOTSUPP || e == ENOTSUP || e == ENOSYS;
    };

    // 1. Ensure staged temp file is durable (fsync) and immutable (0444) before publishing
    if (auto seal_res = fsync_and_seal_readonly(temp_path); !seal_res) {
        return tl::unexpected(seal_res.error());
    }

    // 2. Atomic no-replace publish via link() + unlink(temp)
    if (::link(temp_path.c_str(), target_path.c_str()) == 0) {
        ::unlink(temp_path.c_str());
        if (auto dir_sync = fsync_directory(target_path.parent_path()); !dir_sync) {
            return tl::unexpected(dir_sync.error());
        }
        return true;
    }

    int err = errno;
    if (err == EEXIST) {
        ::unlink(temp_path.c_str());
        return false;
    }

    if (err == EXDEV) {
        const fs::path sibling_temp = target_path.parent_path() / (".tmp_" + UuidGenerator::generate_v4());
        TempCleanup sibling_cleanup{sibling_temp};
        fs::copy_file(temp_path, sibling_temp, fs::copy_options::none, ec);
        if (ec) {
            return tl::unexpected("Failed to stage cross-device temp file for CAS: " + ec.message());
        }
        if (auto seal_res = fsync_and_seal_readonly(sibling_temp); !seal_res) {
            return tl::unexpected(seal_res.error());
        }
        if (::link(sibling_temp.c_str(), target_path.c_str()) == 0) {
            ::unlink(sibling_temp.c_str());
            sibling_cleanup.dismiss();
            ::unlink(temp_path.c_str());
            if (auto dir_sync = fsync_directory(target_path.parent_path()); !dir_sync) {
                return tl::unexpected(dir_sync.error());
            }
            return true;
        }
        err = errno;
        if (err == EEXIST) {
            ::unlink(temp_path.c_str());
            return false;
        }
        if (is_hardlink_unsupported(err)) {
            if (rename_noreplace(sibling_temp, target_path) == 0) {
                sibling_cleanup.dismiss();
                ::unlink(temp_path.c_str());
                if (auto dir_sync = fsync_directory(target_path.parent_path()); !dir_sync) {
                    return tl::unexpected(dir_sync.error());
                }
                return true;
            }
            err = errno;
            if (err == EEXIST) {
                ::unlink(temp_path.c_str());
                return false;
            }
            return tl::unexpected("Failed to atomically publish staged CAS file: " + std::error_code(err, std::generic_category()).message());
        }
        return tl::unexpected("Failed to link staged CAS file: " + std::error_code(err, std::generic_category()).message());
    }

    if (is_hardlink_unsupported(err)) {
        if (rename_noreplace(temp_path, target_path) == 0) {
            if (auto dir_sync = fsync_directory(target_path.parent_path()); !dir_sync) {
                return tl::unexpected(dir_sync.error());
            }
            return true;
        }
        err = errno;
        if (err == EEXIST) {
            ::unlink(temp_path.c_str());
            return false;
        }
        return tl::unexpected("Failed to atomically publish file to CAS: " + std::error_code(err, std::generic_category()).message());
    }

    return tl::unexpected("Failed to publish file to CAS: " + std::error_code(err, std::generic_category()).message());
#else
    bool already_exists = fs::exists(target_path, ec);
    if (ec) {
        return tl::unexpected("Failed to inspect CAS target path: " + ec.message());
    }
    if (already_exists) {
        fs::remove(temp_path, ec);
        return false;
    }
    fs::rename(temp_path, target_path, ec);
    if (ec) {
        return tl::unexpected("Failed to publish file to CAS: " + ec.message());
    }
    return true;
#endif
}

tl::expected<std::string, std::string> StorageHelper::find_file_by_prefix(const std::filesystem::path &dir, const std::string &prefix) {
    namespace fs = std::filesystem;
    if (prefix.empty()) {
        return tl::unexpected("Prefix must not be empty");
    }
    std::error_code ec;
    if (!fs::exists(dir, ec)) {
        if (ec) {
            return tl::unexpected("Failed to inspect directory '" + dir.string() + "': " + ec.message());
        }
        return tl::unexpected("Directory not found: " + dir.string());
    }

    try {
        for (const auto &entry : fs::directory_iterator(dir)) {
            if (!entry.is_regular_file(ec) || ec) {
                ec.clear();
                continue;
            }
            if (std::string filename = entry.path().filename().string();
                filename.rfind(prefix, 0) == 0 &&
                (filename.size() == prefix.size() || filename[prefix.size()] == '.')) {
                return entry.path().string();
            }
        }
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to scan directory: " + std::string(e.what()));
    }

    return tl::unexpected("File with prefix not found: " + prefix);
}

tl::expected<void, std::string> StorageHelper::remove_file(const std::filesystem::path &path) {
    namespace fs = std::filesystem;
    std::error_code ec;
    bool exists = fs::exists(path, ec);
    if (ec) {
        return tl::unexpected("Failed to inspect file: " + ec.message());
    }
    if (exists) {
        fs::remove(path, ec);
        if (ec) {
            return tl::unexpected("Failed to remove file: " + ec.message());
        }
    }
    return {};
}

tl::expected<uintmax_t, std::string> StorageHelper::get_file_size(const std::filesystem::path &path) {
    namespace fs = std::filesystem;
    try {
        return fs::file_size(path);
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to determine file size: " + std::string(e.what()));
    }
}

} // namespace utils
} // namespace lyra
