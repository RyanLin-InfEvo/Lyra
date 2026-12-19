/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "storage_helper.h"
#include "uuid_generator.h"
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <stdexcept>
#include <system_error>
#include <vector>
#ifndef _WIN32
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#ifdef __linux__
#include <linux/fs.h>
#include <sys/syscall.h>
#endif
#else
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#if defined(_WIN32_WINNT) && (_WIN32_WINNT < 0x0600)
#undef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <windows.h>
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
struct FdGuard {
    int fd = -1;
    explicit FdGuard(int f = -1) noexcept : fd(f) {}
    ~FdGuard() noexcept { reset(); }
    FdGuard(const FdGuard &) = delete;
    FdGuard &operator=(const FdGuard &) = delete;
    void reset(int next = -1) noexcept {
        if (fd != -1) {
            ::close(fd);
        }
        fd = next;
    }
    int get() const noexcept { return fd; }
};

tl::expected<int, std::string> open_verified_regular_fd(const std::filesystem::path &path, const char *context, struct stat *out_stat = nullptr) {
    int fd = -1;
    do {
        fd = ::open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    } while (fd == -1 && errno == EINTR);
    if (fd == -1) {
        return tl::unexpected(std::string("Failed to open ") + context + ": " + std::error_code(errno, std::generic_category()).message());
    }

    struct stat st{};
    errno = 0;
    const int fstat_res = ::fstat(fd, &st);
    if (fstat_res != 0 || !S_ISREG(st.st_mode)) {
        const int err = (fstat_res != 0) ? errno : 0;
        ::close(fd);
        return tl::unexpected(std::string(context) + " is not a regular file: " +
                              (err != 0 ? std::error_code(err, std::generic_category()).message() : std::string("non-regular file")));
    }

    if (out_stat != nullptr) {
        *out_stat = st;
    }
    return fd;
}

tl::expected<void, std::string> fsync_and_seal_fd(int fd, const char *context) {
    int fsync_res = 0;
    do {
        fsync_res = ::fsync(fd);
    } while (fsync_res == -1 && errno == EINTR);
    if (fsync_res == -1 && errno != EINVAL && errno != EROFS) {
        const int err = errno;
        return tl::unexpected(std::string("Failed to fsync ") + context + " before CAS publish: " +
                              std::error_code(err, std::generic_category()).message());
    }

    if (::fchmod(fd, S_IRUSR | S_IRGRP | S_IROTH) == -1) {
        const int err = errno;
        return tl::unexpected("Failed to set read-only (0444) permissions on CAS file: " +
                              std::error_code(err, std::generic_category()).message());
    }
    return {};
}

tl::expected<void, std::string> copy_fd_to_new_sibling_and_seal(int src_fd, const std::filesystem::path &sibling_path) {
    if (::lseek(src_fd, 0, SEEK_SET) == -1) {
        return tl::unexpected("Failed to rewind staged temp file for cross-device copy: " +
                              std::error_code(errno, std::generic_category()).message());
    }

    int raw_dst = -1;
    do {
        raw_dst = ::open(sibling_path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR);
    } while (raw_dst == -1 && errno == EINTR);
    if (raw_dst == -1) {
        return tl::unexpected("Failed to create cross-device temp file for CAS: " +
                              std::error_code(errno, std::generic_category()).message());
    }
    FdGuard dst_guard(raw_dst);

    std::vector<char> buffer(65536);
    while (true) {
        ssize_t n_read = ::read(src_fd, buffer.data(), buffer.size());
        if (n_read == -1) {
            if (errno == EINTR) {
                continue;
            }
            return tl::unexpected("Failed to read staged temp file for cross-device CAS copy: " +
                                  std::error_code(errno, std::generic_category()).message());
        }
        if (n_read == 0) {
            break;
        }
        ssize_t written = 0;
        while (written < n_read) {
            ssize_t n_write = ::write(dst_guard.get(), buffer.data() + written, static_cast<size_t>(n_read - written));
            if (n_write == -1) {
                if (errno == EINTR) {
                    continue;
                }
                return tl::unexpected("Failed to write cross-device temp file for CAS: " +
                                      std::error_code(errno, std::generic_category()).message());
            }
            written += n_write;
        }
    }

    return fsync_and_seal_fd(dst_guard.get(), "cross-device temp file");
}

void unlink_redundant_temp_quiet(const std::filesystem::path &temp_path) {
    if (::unlink(temp_path.c_str()) != 0 && errno != ENOENT) {
        std::cerr << "[WARN] Failed to remove redundant temp file " << temp_path
                  << ": " << std::error_code(errno, std::generic_category()).message() << "\n";
    }
}

tl::expected<bool, std::string> finish_already_exists_posix(
    const std::filesystem::path &temp_path,
    const std::filesystem::path &target_path) {
    unlink_redundant_temp_quiet(temp_path);
    if (auto seal_res = StorageHelper::ensure_readonly(target_path); !seal_res) {
        return tl::unexpected(seal_res.error());
    }
    return false;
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

tl::expected<bool, std::string> finalize_posix_publish(
    const std::filesystem::path &parent_dir,
    const std::filesystem::path *sibling_temp,
    TempCleanup *sibling_cleanup,
    const std::filesystem::path *temp_path) {
    auto dir_sync = fsync_directory(parent_dir);
    std::string cleanup_err;

    if (sibling_temp != nullptr) {
        if (::unlink(sibling_temp->c_str()) == 0 || errno == ENOENT) {
            if (sibling_cleanup != nullptr) {
                sibling_cleanup->dismiss();
            }
        } else {
            cleanup_err = "Failed to remove staged sibling temp file after CAS publish: " +
                          std::error_code(errno, std::generic_category()).message();
        }
    }
    if (temp_path != nullptr) {
        if (::unlink(temp_path->c_str()) != 0 && errno != ENOENT) {
            const std::string temp_err = "Failed to remove staged temp file after CAS publish: " +
                                         std::error_code(errno, std::generic_category()).message();
            cleanup_err = cleanup_err.empty() ? temp_err : (cleanup_err + "; " + temp_err);
        }
    }

    if (!dir_sync) {
        return tl::unexpected(cleanup_err.empty() ? dir_sync.error() : (dir_sync.error() + "; " + cleanup_err));
    }
    if (!cleanup_err.empty()) {
        return tl::unexpected(cleanup_err);
    }
    return true;
}

int rename_noreplace(const std::filesystem::path &src, const std::filesystem::path &dst) {
#if defined(__linux__) && defined(SYS_renameat2) && defined(RENAME_NOREPLACE)
    return static_cast<int>(::syscall(SYS_renameat2, AT_FDCWD, src.c_str(), AT_FDCWD, dst.c_str(), RENAME_NOREPLACE));
#elif defined(__APPLE__) && defined(RENAME_EXCL)
    return ::renamex_np(src.c_str(), dst.c_str(), RENAME_EXCL);
#else
    (void)src;
    (void)dst;
    errno = ENOSYS;
    return -1;
#endif
}
#else
std::string format_win32_error(DWORD err) {
    return std::system_category().message(static_cast<int>(err));
}

struct HandleGuard {
    HANDLE handle = INVALID_HANDLE_VALUE;
    explicit HandleGuard(HANDLE h = INVALID_HANDLE_VALUE) noexcept : handle(h) {}
    ~HandleGuard() noexcept { reset(); }
    HandleGuard(const HandleGuard &) = delete;
    HandleGuard &operator=(const HandleGuard &) = delete;
    void reset(HANDLE next = INVALID_HANDLE_VALUE) noexcept {
        if (handle != INVALID_HANDLE_VALUE && handle != nullptr) {
            ::CloseHandle(handle);
        }
        handle = next;
    }
    HANDLE get() const noexcept { return handle; }
};

struct Win32FileIdentity {
    bool valid = false;
    bool is_128bit = false;
    ULONGLONG volume_serial = 0;
    DWORD file_index_high = 0;
    DWORD file_index_low = 0;
    BYTE id_128[16] = {};
};

bool has_nonzero_win32_file_id(const Win32FileIdentity &id) noexcept {
    if (id.is_128bit) {
        for (BYTE b : id.id_128) {
            if (b != 0) {
                return true;
            }
        }
        return false;
    }
    return id.file_index_high != 0 || id.file_index_low != 0;
}

Win32FileIdentity capture_win32_file_identity(HANDLE handle, const BY_HANDLE_FILE_INFORMATION &info) noexcept {
    Win32FileIdentity id;
#if defined(_WIN32_WINNT) && (_WIN32_WINNT >= 0x0602)
    FILE_ID_INFO id_info{};
    if (::GetFileInformationByHandleEx(handle, FileIdInfo, &id_info, sizeof(id_info))) {
        id.is_128bit = true;
        id.volume_serial = id_info.VolumeSerialNumber;
        std::memcpy(id.id_128, id_info.FileId.Identifier, sizeof(id.id_128));
        if (has_nonzero_win32_file_id(id)) {
            id.valid = true;
            return id;
        }
        id = {};
    }
#else
    (void)handle;
#endif
    if (info.nFileIndexHigh != 0 || info.nFileIndexLow != 0) {
        id.valid = true;
        id.is_128bit = false;
        id.volume_serial = info.dwVolumeSerialNumber;
        id.file_index_high = info.nFileIndexHigh;
        id.file_index_low = info.nFileIndexLow;
    }
    return id;
}

bool same_win32_file_identity(const Win32FileIdentity &a, const Win32FileIdentity &b) noexcept {
    if (!a.valid || !b.valid || a.is_128bit != b.is_128bit ||
        !has_nonzero_win32_file_id(a) || !has_nonzero_win32_file_id(b)) {
        return false;
    }
    if (a.is_128bit) {
        return a.volume_serial == b.volume_serial &&
               std::memcmp(a.id_128, b.id_128, sizeof(a.id_128)) == 0;
    }
    return a.volume_serial == b.volume_serial &&
           a.file_index_high == b.file_index_high &&
           a.file_index_low == b.file_index_low;
}

bool is_same_win32_file_path(const Win32FileIdentity &expected_id, const std::filesystem::path &other_path) noexcept {
    if (!expected_id.valid) {
        return false;
    }
    HANDLE raw = ::CreateFileW(
        other_path.c_str(),
        FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (raw == INVALID_HANDLE_VALUE) {
        return false;
    }
    HandleGuard guard(raw);
    if (::GetFileType(guard.get()) != FILE_TYPE_DISK) {
        return false;
    }
    BY_HANDLE_FILE_INFORMATION other_info{};
    if (!::GetFileInformationByHandle(guard.get(), &other_info)) {
        return false;
    }
    if ((other_info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (other_info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
        return false;
    }
    return same_win32_file_identity(expected_id, capture_win32_file_identity(guard.get(), other_info));
}

tl::expected<void, std::string> delete_readonly_hardlink_win32(
    const std::filesystem::path &path,
    bool require_hardlinked_readonly = false) {
#ifdef FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE
    HANDLE raw = ::CreateFileW(
        path.c_str(),
        DELETE | FILE_READ_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (raw == INVALID_HANDLE_VALUE) {
        const DWORD err = ::GetLastError();
        if (err == ERROR_FILE_NOT_FOUND) {
            return {};
        }
        return tl::unexpected("Failed to open read-only staged hardlink for removal: " + format_win32_error(err));
    }
    HandleGuard guard(raw);
    if (::GetFileType(guard.get()) != FILE_TYPE_DISK) {
        return tl::unexpected("Read-only staged hardlink is not a regular disk file");
    }
    BY_HANDLE_FILE_INFORMATION info{};
    if (!::GetFileInformationByHandle(guard.get(), &info)) {
        return tl::unexpected("Failed to inspect read-only staged hardlink: " + format_win32_error(::GetLastError()));
    }
    if ((info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
        return tl::unexpected("Read-only staged hardlink is not a regular file");
    }
    if (require_hardlinked_readonly &&
        (info.nNumberOfLinks <= 1 || (info.dwFileAttributes & FILE_ATTRIBUTE_READONLY) == 0)) {
        return tl::unexpected("Staged file state changed before read-only hardlink removal");
    }
    FILE_DISPOSITION_INFO_EX disp{};
    disp.Flags = FILE_DISPOSITION_FLAG_DELETE |
                 FILE_DISPOSITION_FLAG_POSIX_SEMANTICS |
                 FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE;
    if (!::SetFileInformationByHandle(guard.get(), FileDispositionInfoEx, &disp, sizeof(disp))) {
        const DWORD err = ::GetLastError();
        if (err == ERROR_INVALID_PARAMETER || err == ERROR_NOT_SUPPORTED) {
            disp.Flags = FILE_DISPOSITION_FLAG_DELETE | FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE;
            if (!::SetFileInformationByHandle(guard.get(), FileDispositionInfoEx, &disp, sizeof(disp))) {
                return tl::unexpected("Failed to remove read-only staged hardlink without clearing read-only attribute: " +
                                      format_win32_error(::GetLastError()));
            }
            return {};
        }
        return tl::unexpected("Failed to mark read-only staged hardlink for deletion: " + format_win32_error(err));
    }
    return {};
#else
    (void)path;
    (void)require_hardlinked_readonly;
    return tl::unexpected("Cannot remove read-only staged hardlink without mutating shared CAS inode on this Windows SDK");
#endif
}

tl::expected<void, std::string> set_readonly_attribute_win32(
    const std::filesystem::path &path,
    bool readonly,
    bool skip_if_hardlinked,
    BY_HANDLE_FILE_INFORMATION *out_info = nullptr,
    Win32FileIdentity *out_identity = nullptr,
    DWORD *out_win32_err = nullptr) {
    HANDLE raw = ::CreateFileW(
        path.c_str(),
        FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (raw == INVALID_HANDLE_VALUE) {
        const DWORD err = ::GetLastError();
        if (out_win32_err != nullptr) {
            *out_win32_err = err;
        }
        return tl::unexpected("Failed to open file for attribute update: " + format_win32_error(err));
    }
    HandleGuard guard(raw);

    if (::GetFileType(guard.get()) != FILE_TYPE_DISK) {
        return tl::unexpected("Target path is not a regular disk file");
    }

    BY_HANDLE_FILE_INFORMATION file_info{};
    if (!::GetFileInformationByHandle(guard.get(), &file_info)) {
        const DWORD err = ::GetLastError();
        return tl::unexpected("Failed to inspect file handle: " + format_win32_error(err));
    }
    if ((file_info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (file_info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
        return tl::unexpected("Target path is not a regular file");
    }

    if (!readonly && skip_if_hardlinked && file_info.nNumberOfLinks > 1) {
        if (out_info != nullptr) {
            *out_info = file_info;
        }
        if (out_identity != nullptr) {
            *out_identity = capture_win32_file_identity(guard.get(), file_info);
        }
        return {};
    }

    const bool is_readonly = (file_info.dwFileAttributes & FILE_ATTRIBUTE_READONLY) != 0;
    if (is_readonly != readonly) {
        FILE_BASIC_INFO basic_info{};
        basic_info.FileAttributes = readonly
                                        ? (file_info.dwFileAttributes | FILE_ATTRIBUTE_READONLY)
                                        : (file_info.dwFileAttributes & ~FILE_ATTRIBUTE_READONLY);
        if (basic_info.FileAttributes == 0) {
            basic_info.FileAttributes = FILE_ATTRIBUTE_NORMAL;
        }
        if (!::SetFileInformationByHandle(guard.get(), FileBasicInfo, &basic_info, sizeof(basic_info))) {
            const DWORD err = ::GetLastError();
            return tl::unexpected(
                std::string(readonly ? "Failed to set read-only attribute on CAS file: "
                                     : "Failed to clear read-only attribute on file: ") +
                format_win32_error(err));
        }
        file_info.dwFileAttributes = basic_info.FileAttributes;
    }

    if (out_info != nullptr) {
        *out_info = file_info;
    }
    if (out_identity != nullptr) {
        *out_identity = capture_win32_file_identity(guard.get(), file_info);
    }
    return {};
}

void clear_readonly_attribute_win32(const std::filesystem::path &path, bool skip_if_hardlinked = true) noexcept {
    try {
        (void)set_readonly_attribute_win32(path, false, skip_if_hardlinked);
    } catch (...) {
    }
}

tl::expected<void, std::string> remove_file_win32(const std::filesystem::path &path) {
    BY_HANDLE_FILE_INFORMATION info{};
    DWORD attr_err = ERROR_SUCCESS;
    auto clear_res = set_readonly_attribute_win32(path, false, /*skip_if_hardlinked=*/true, &info, nullptr, &attr_err);
    if (!clear_res) {
        if (attr_err == ERROR_FILE_NOT_FOUND) {
            return {};
        }
        return tl::unexpected(clear_res.error());
    }
    if (info.nNumberOfLinks > 1 && (info.dwFileAttributes & FILE_ATTRIBUTE_READONLY) != 0) {
        return delete_readonly_hardlink_win32(path, /*require_hardlinked_readonly=*/true);
    }
    if (!::DeleteFileW(path.c_str())) {
        const DWORD err = ::GetLastError();
        if (err != ERROR_FILE_NOT_FOUND) {
            return tl::unexpected(format_win32_error(err));
        }
    }
    return {};
}

void remove_file_win32_quiet(const std::filesystem::path &path) noexcept {
    try {
        if (auto rm_res = remove_file_win32(path); !rm_res) {
            const std::u8string u8 = path.u8string();
            std::cerr << "[WARN] Failed to remove temp file ";
            std::cerr.write(reinterpret_cast<const char *>(u8.data()), static_cast<std::streamsize>(u8.size()));
            std::cerr << ": " << rm_res.error() << "\n";
        }
    } catch (...) {
    }
}

tl::expected<void, std::string> seal_readonly_attribute_win32(const std::filesystem::path &path) {
    return set_readonly_attribute_win32(path, true, /*skip_if_hardlinked=*/false);
}

tl::expected<void, std::string> open_and_flush_source_win32(
    const std::filesystem::path &path,
    HandleGuard &out_handle,
    Win32FileIdentity &out_identity,
    const Win32FileIdentity *expected_identity = nullptr,
    const std::filesystem::path *retry_target = nullptr,
    bool *out_already_published = nullptr) {
    if (out_already_published != nullptr) {
        *out_already_published = false;
    }

    BY_HANDLE_FILE_INFORMATION attr_info{};
    Win32FileIdentity attr_identity{};
    if (auto clear_res = set_readonly_attribute_win32(path, false, /*skip_if_hardlinked=*/true, &attr_info, &attr_identity);
        !clear_res) {
        return tl::unexpected(clear_res.error());
    }
    if (expected_identity != nullptr && !same_win32_file_identity(attr_identity, *expected_identity)) {
        return tl::unexpected("Temp file changed during CAS publish");
    }
    if (attr_info.nNumberOfLinks > 1 && (attr_info.dwFileAttributes & FILE_ATTRIBUTE_READONLY) != 0) {
        if (retry_target != nullptr && out_already_published != nullptr &&
            is_same_win32_file_path(attr_identity, *retry_target)) {
            *out_already_published = true;
            return {};
        }
        return tl::unexpected("Temp file is already hardlinked and read-only");
    }

    HANDLE raw = ::CreateFileW(
        path.c_str(),
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ,
        nullptr,
        OPEN_EXISTING,
        FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (raw == INVALID_HANDLE_VALUE) {
        const DWORD err = ::GetLastError();
        return tl::unexpected("Failed to open temp file for FlushFileBuffers: " + format_win32_error(err));
    }
    HandleGuard guard(raw);

    if (::GetFileType(guard.get()) != FILE_TYPE_DISK) {
        return tl::unexpected("Temp file is not a regular disk file for FlushFileBuffers");
    }

    BY_HANDLE_FILE_INFORMATION file_info{};
    if (!::GetFileInformationByHandle(guard.get(), &file_info)) {
        const DWORD err = ::GetLastError();
        return tl::unexpected("Failed to inspect temp file handle for FlushFileBuffers: " + format_win32_error(err));
    }
    if ((file_info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) ||
        (file_info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)) {
        return tl::unexpected("Temp file is not a regular file for FlushFileBuffers");
    }
    const Win32FileIdentity file_identity = capture_win32_file_identity(guard.get(), file_info);
    if (!same_win32_file_identity(file_identity, attr_identity)) {
        return tl::unexpected("Temp file changed during FlushFileBuffers validation");
    }

    if (!::FlushFileBuffers(guard.get())) {
        const DWORD err = ::GetLastError();
        if (err != ERROR_INVALID_FUNCTION) {
            return tl::unexpected("Failed to flush temp file before CAS publish: " + format_win32_error(err));
        }
    }

    out_identity = file_identity;
    out_handle.reset(guard.get());
    guard.handle = INVALID_HANDLE_VALUE;
    return {};
}

tl::expected<void, std::string> copy_handle_to_new_sibling_and_flush_win32(
    HANDLE src_handle,
    const std::filesystem::path &sibling_path) {
    LARGE_INTEGER zero{};
    if (!::SetFilePointerEx(src_handle, zero, nullptr, FILE_BEGIN)) {
        return tl::unexpected("Failed to rewind staged temp file for cross-volume copy: " +
                              format_win32_error(::GetLastError()));
    }

    HANDLE raw_dst = ::CreateFileW(
        sibling_path.c_str(),
        GENERIC_WRITE,
        FILE_SHARE_READ,
        nullptr,
        CREATE_NEW,
        FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr);
    if (raw_dst == INVALID_HANDLE_VALUE) {
        return tl::unexpected("Failed to create cross-volume temp file for CAS publish: " +
                              format_win32_error(::GetLastError()));
    }
    HandleGuard dst_guard(raw_dst);

    std::vector<char> buffer(65536);
    while (true) {
        DWORD bytes_read = 0;
        if (!::ReadFile(src_handle, buffer.data(), static_cast<DWORD>(buffer.size()), &bytes_read, nullptr)) {
            return tl::unexpected("Failed to read staged temp file for cross-volume CAS copy: " +
                                  format_win32_error(::GetLastError()));
        }
        if (bytes_read == 0) {
            break;
        }
        DWORD total_written = 0;
        while (total_written < bytes_read) {
            DWORD bytes_written = 0;
            if (!::WriteFile(dst_guard.get(), buffer.data() + total_written, bytes_read - total_written, &bytes_written, nullptr)) {
                return tl::unexpected("Failed to write cross-volume temp file for CAS publish: " +
                                      format_win32_error(::GetLastError()));
            }
            if (bytes_written == 0) {
                return tl::unexpected("Short zero-byte write during cross-volume CAS copy");
            }
            total_written += bytes_written;
        }
    }

    if (!::FlushFileBuffers(dst_guard.get())) {
        const DWORD err = ::GetLastError();
        if (err != ERROR_INVALID_FUNCTION) {
            return tl::unexpected("Failed to flush cross-volume temp file before CAS publish: " +
                                  format_win32_error(err));
        }
    }
    return {};
}

tl::expected<bool, std::string> finish_hardlink_publish_win32(
    const std::filesystem::path &src_path,
    TempCleanup *src_cleanup,
    const std::filesystem::path &target_path) {
    // Leave src_path writable until after DeleteFileW(src_path) so we never have to
    // clear FILE_ATTRIBUTE_READONLY on the shared NTFS inode after linking.
    // Once CreateHardLinkW succeeds, target_path is an irreversible commit point and
    // must NOT be deleted on subsequent unlink/seal failures.
    const BOOL deleted = ::DeleteFileW(src_path.c_str());
    const DWORD del_err = deleted ? ERROR_SUCCESS : ::GetLastError();
    if (!deleted && del_err != ERROR_FILE_NOT_FOUND) {
        // Still seal target_path so a transient DeleteFileW failure cannot leave a mutable CAS blob.
        // Keep src_cleanup active: TempCleanup skips clearing READONLY when nNumberOfLinks > 1 and
        // falls back to delete_readonly_hardlink_win32() if std::filesystem::remove() fails.
        auto seal_res = seal_readonly_attribute_win32(target_path);
        std::string msg = "Failed to remove staged temp file after CAS publish: " + format_win32_error(del_err);
        if (!seal_res) {
            msg += "; " + seal_res.error();
        }
        return tl::unexpected(msg);
    }
    if (src_cleanup != nullptr) {
        src_cleanup->dismiss();
    }
    if (auto seal_res = seal_readonly_attribute_win32(target_path); !seal_res) {
        return tl::unexpected(seal_res.error());
    }
    return true;
}

tl::expected<bool, std::string> finish_move_publish_win32(
    TempCleanup *src_cleanup,
    const std::filesystem::path &target_path) {
    // Once MoveFileExW succeeds, target_path is an irreversible commit point and
    // must NOT be deleted if sealing read-only fails.
    if (src_cleanup != nullptr) {
        src_cleanup->dismiss();
    }
    if (auto seal_res = seal_readonly_attribute_win32(target_path); !seal_res) {
        return tl::unexpected(seal_res.error());
    }
    return true;
}

tl::expected<bool, std::string> finish_already_exists_win32(
    const std::filesystem::path &src_path,
    const std::filesystem::path &target_path) {
    remove_file_win32_quiet(src_path);
    if (auto seal_res = seal_readonly_attribute_win32(target_path); !seal_res) {
        return tl::unexpected(seal_res.error());
    }
    return false;
}

bool is_hardlink_unsupported_win32(DWORD err) {
    return err == ERROR_INVALID_FUNCTION || err == ERROR_NOT_SUPPORTED || err == ERROR_ACCESS_DENIED;
}

bool is_already_exists_win32(DWORD err) {
    return err == ERROR_ALREADY_EXISTS || err == ERROR_FILE_EXISTS;
}
#endif

} // namespace

TempCleanup::TempCleanup(std::filesystem::path path)
    : m_path(std::move(path)), m_active(true) {}

TempCleanup::~TempCleanup() {
    if (m_active && !m_path.empty()) {
#ifdef _WIN32
        clear_readonly_attribute_win32(m_path);
#endif
        std::error_code ec;
        std::filesystem::remove(m_path, ec);
#ifdef _WIN32
        if (ec) {
            try {
                (void)delete_readonly_hardlink_win32(m_path, /*require_hardlinked_readonly=*/true);
            } catch (...) {
            }
        }
#endif
    }
}

void TempCleanup::dismiss() {
    m_active = false;
}

void TempCleanup::force_cleanup() {
    if (m_active && !m_path.empty()) {
#ifdef _WIN32
        clear_readonly_attribute_win32(m_path);
#endif
        std::error_code ec;
        std::filesystem::remove(m_path, ec);
#ifdef _WIN32
        if (ec) {
            try {
                (void)delete_readonly_hardlink_win32(m_path, /*require_hardlinked_readonly=*/true);
            } catch (...) {
            }
        }
#endif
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
    if (storage_root.empty()) {
        throw std::invalid_argument("Storage root must not be empty for temp path generation");
    }
    if (!is_valid_extension(extension)) {
        throw std::invalid_argument("Invalid file extension for temp path generation");
    }
    namespace fs = std::filesystem;
    const fs::path tmp_root = (fs::path(storage_root) / "tmp").lexically_normal();
    const std::string temp_filename = UuidGenerator::generate_v4() + extension;
    const fs::path temp_path = (tmp_root / temp_filename).lexically_normal();
    if (!is_strictly_within(tmp_root, temp_path)) {
        throw std::invalid_argument("Generated temp path escapes storage_root/tmp");
    }
    return temp_path;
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

#ifdef _WIN32
    clear_readonly_attribute_win32(temp_path);
#endif
    try {
        fs::copy_file(src_path, temp_path, fs::copy_options::overwrite_existing);
    } catch (const std::exception &e) {
        return tl::unexpected("Failed to copy source file to temp path: " + std::string(e.what()));
    }
#ifdef _WIN32
    clear_readonly_attribute_win32(temp_path);
#endif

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

    // 1. Open once (O_NOFOLLOW | O_NONBLOCK + S_ISREG), fsync, and seal (0444) before publishing.
    // Keeping src_fd open avoids reopening temp_path by path during cross-device copy fallback.
    auto src_fd_res = open_verified_regular_fd(temp_path, "temp file");
    if (!src_fd_res) {
        return tl::unexpected(src_fd_res.error());
    }
    FdGuard src_fd(src_fd_res.value());
    if (auto seal_res = fsync_and_seal_fd(src_fd.get(), "temp file"); !seal_res) {
        return tl::unexpected(seal_res.error());
    }

    // 2. Atomic no-replace publish via link() + fsync_directory() + unlink(temp).
    // Once target_path is linked/renamed into CAS, it is an irreversible commit point:
    // never unlink target_path if post-publish fsync_directory() or temp unlink fails,
    // because concurrent writers (EEXIST) and lock-free readers may already observe it.
    if (::link(temp_path.c_str(), target_path.c_str()) == 0) {
        return finalize_posix_publish(target_path.parent_path(), nullptr, nullptr, &temp_path);
    }

    int err = errno;
    if (err == EEXIST) {
        return finish_already_exists_posix(temp_path, target_path);
    }

    auto publish_cross_device = [&]() -> tl::expected<bool, std::string> {
        const fs::path sibling_temp = target_path.parent_path() / (".tmp_" + UuidGenerator::generate_v4());
        TempCleanup sibling_cleanup{sibling_temp};
        if (auto copy_res = copy_fd_to_new_sibling_and_seal(src_fd.get(), sibling_temp); !copy_res) {
            return tl::unexpected(copy_res.error());
        }
        if (::link(sibling_temp.c_str(), target_path.c_str()) == 0) {
            return finalize_posix_publish(target_path.parent_path(), &sibling_temp, &sibling_cleanup, &temp_path);
        }
        int sib_err = errno;
        if (sib_err == EEXIST) {
            return finish_already_exists_posix(temp_path, target_path);
        }
        if (is_hardlink_unsupported(sib_err)) {
            if (rename_noreplace(sibling_temp, target_path) == 0) {
                sibling_cleanup.dismiss();
                return finalize_posix_publish(target_path.parent_path(), nullptr, nullptr, &temp_path);
            }
            sib_err = errno;
            if (sib_err == EEXIST) {
                return finish_already_exists_posix(temp_path, target_path);
            }
            return tl::unexpected("Failed to atomically publish staged CAS file: " + std::error_code(sib_err, std::generic_category()).message());
        }
        return tl::unexpected("Failed to link staged CAS file: " + std::error_code(sib_err, std::generic_category()).message());
    };

    if (err == EXDEV) {
        return publish_cross_device();
    }

    if (is_hardlink_unsupported(err)) {
        if (rename_noreplace(temp_path, target_path) == 0) {
            return finalize_posix_publish(target_path.parent_path(), nullptr, nullptr, nullptr);
        }
        err = errno;
        if (err == EEXIST) {
            return finish_already_exists_posix(temp_path, target_path);
        }
        if (err == EXDEV) {
            return publish_cross_device();
        }
        return tl::unexpected("Failed to atomically publish file to CAS: " + std::error_code(err, std::generic_category()).message());
    }

    return tl::unexpected("Failed to publish file to CAS: " + std::error_code(err, std::generic_category()).message());
#else
    HandleGuard src_handle;
    Win32FileIdentity src_identity{};
    bool already_published = false;
    if (auto flush_res = open_and_flush_source_win32(
            temp_path, src_handle, src_identity, nullptr, &target_path, &already_published);
        !flush_res) {
        return tl::unexpected(flush_res.error());
    }
    if (already_published) {
        return finish_already_exists_win32(temp_path, target_path);
    }

    auto publish_same_volume = [&](const fs::path &src_path, TempCleanup *src_cleanup, bool &published) -> tl::expected<bool, std::string> {
        published = false;

        if (::CreateHardLinkW(target_path.c_str(), src_path.c_str(), nullptr)) {
            published = true;
            return finish_hardlink_publish_win32(src_path, src_cleanup, target_path);
        }

        DWORD err = ::GetLastError();
        if (is_already_exists_win32(err)) {
            return finish_already_exists_win32(src_path, target_path);
        }

        if (is_hardlink_unsupported_win32(err)) {
            if (::MoveFileExW(src_path.c_str(), target_path.c_str(), MOVEFILE_WRITE_THROUGH)) {
                published = true;
                return finish_move_publish_win32(src_cleanup, target_path);
            }
            err = ::GetLastError();
            if (is_already_exists_win32(err)) {
                return finish_already_exists_win32(src_path, target_path);
            }
            return tl::unexpected("Failed to atomically publish file to CAS: " + format_win32_error(err));
        }

        return tl::unexpected("Failed to publish file to CAS: " + format_win32_error(err));
    };

    auto publish_cross_device = [&]() -> tl::expected<bool, std::string> {
        if (src_handle.get() == INVALID_HANDLE_VALUE) {
            const Win32FileIdentity expected_identity = src_identity;
            if (auto reopen_res = open_and_flush_source_win32(temp_path, src_handle, src_identity, &expected_identity);
                !reopen_res) {
                return tl::unexpected(reopen_res.error());
            }
        }
        const fs::path sibling_temp = target_path.parent_path() / (".tmp_" + UuidGenerator::generate_v4());
        TempCleanup sibling_cleanup{sibling_temp};
        if (auto copy_res = copy_handle_to_new_sibling_and_flush_win32(src_handle.get(), sibling_temp); !copy_res) {
            return tl::unexpected(copy_res.error());
        }
        src_handle.reset();
        bool sib_published = false;
        auto pub_res = publish_same_volume(sibling_temp, &sibling_cleanup, sib_published);
        if (!pub_res) {
            std::string msg = pub_res.error();
            if (sib_published) {
                if (auto rm_res = remove_file_win32(temp_path); !rm_res) {
                    msg += "; Failed to remove staged temp file after CAS publish: " + rm_res.error();
                }
            }
            return tl::unexpected(msg);
        }
        if (pub_res.value()) {
            if (auto rm_res = remove_file_win32(temp_path); !rm_res) {
                return tl::unexpected("Failed to remove staged temp file after CAS publish: " + rm_res.error());
            }
        } else {
            remove_file_win32_quiet(temp_path);
        }
        return pub_res.value();
    };

    if (::CreateHardLinkW(target_path.c_str(), temp_path.c_str(), nullptr)) {
        src_handle.reset();
        return finish_hardlink_publish_win32(temp_path, nullptr, target_path);
    }

    DWORD err = ::GetLastError();
    if (is_already_exists_win32(err)) {
        src_handle.reset();
        return finish_already_exists_win32(temp_path, target_path);
    }

    if (err == ERROR_NOT_SAME_DEVICE) {
        return publish_cross_device();
    }

    if (is_hardlink_unsupported_win32(err)) {
        src_handle.reset();
        if (::MoveFileExW(temp_path.c_str(), target_path.c_str(), MOVEFILE_WRITE_THROUGH)) {
            return finish_move_publish_win32(nullptr, target_path);
        }
        err = ::GetLastError();
        if (is_already_exists_win32(err)) {
            return finish_already_exists_win32(temp_path, target_path);
        }
        if (err == ERROR_NOT_SAME_DEVICE) {
            return publish_cross_device();
        }
        return tl::unexpected("Failed to atomically publish file to CAS: " + format_win32_error(err));
    }

    src_handle.reset();
    return tl::unexpected("Failed to publish file to CAS: " + format_win32_error(err));
#endif
}

tl::expected<void, std::string> StorageHelper::ensure_readonly(const std::filesystem::path &path) {
#ifndef _WIN32
    struct stat st{};
    auto fd_res = open_verified_regular_fd(path, "CAS file", &st);
    if (!fd_res) {
        return tl::unexpected(fd_res.error());
    }
    FdGuard fd(fd_res.value());
    if ((st.st_mode & 0777) != 0444) {
        if (::fchmod(fd.get(), S_IRUSR | S_IRGRP | S_IROTH) == -1) {
            return tl::unexpected("Failed to set read-only (0444) permissions on CAS file: " +
                                  std::error_code(errno, std::generic_category()).message());
        }
    }
    return {};
#else
    return seal_readonly_attribute_win32(path);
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
#ifdef _WIN32
        clear_readonly_attribute_win32(path, /*skip_if_hardlinked=*/false);
#endif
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
