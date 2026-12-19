/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "../src/utils/storage_helper.h"
#include <cassert>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#ifndef _WIN32
#include <cerrno>
#include <csignal>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

using namespace lyra::utils;

bool test_cas_resolving(const std::string &temp_dir) {
    std::cout << "Running test_cas_resolving..." << std::endl;

    std::string hash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    auto cas_dir = StorageHelper::resolve_cas_dir(temp_dir, hash);
    auto expected_dir = (std::filesystem::path(temp_dir) / "objects" / "01" / "23").lexically_normal();
    if (cas_dir != expected_dir) {
        std::cerr << "CAS dir mismatch. Expected: " << expected_dir << ", Got: " << cas_dir << std::endl;
        return false;
    }

    auto cas_path = StorageHelper::resolve_cas_path(temp_dir, hash, ".wav");
    auto expected_path = expected_dir / (hash + ".wav");
    if (cas_path != expected_path) {
        std::cerr << "CAS path mismatch. Expected: " << expected_path << ", Got: " << cas_path << std::endl;
        return false;
    }

    // [C7] Strict SHA-256 hex & extension validation
    if (!StorageHelper::is_valid_sha256_hex(hash)) {
        std::cerr << "Valid lowercase SHA-256 hash was rejected" << std::endl;
        return false;
    }
    const std::vector<std::string> invalid_hashes = {
        "",
        "short",
        "0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef", // uppercase
        "../../etc/passwd",
        "../../../../../../../../../../../../../../../../../../etc/passwd", // 64 chars with traversal
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde/", // slash
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdeg", // non-hex
        hash + "0",                                                         // 65 chars
    };
    for (const auto &bad : invalid_hashes) {
        if (StorageHelper::is_valid_sha256_hex(bad)) {
            std::cerr << "Invalid hash accepted: " << bad << std::endl;
            return false;
        }
        bool threw = false;
        try {
            (void)StorageHelper::resolve_cas_dir(temp_dir, bad);
        } catch (const std::invalid_argument &) {
            threw = true;
        }
        if (!threw) {
            std::cerr << "resolve_cas_dir did not throw on invalid hash: " << bad << std::endl;
            return false;
        }
        threw = false;
        try {
            (void)StorageHelper::resolve_cas_path(temp_dir, bad, ".wav");
        } catch (const std::invalid_argument &) {
            threw = true;
        }
        if (!threw) {
            std::cerr << "resolve_cas_path did not throw on invalid hash: " << bad << std::endl;
            return false;
        }
    }

    // Valid extensions
    if (!StorageHelper::is_valid_extension("") ||
        !StorageHelper::is_valid_extension(".wav") ||
        !StorageHelper::is_valid_extension(".FLAC") ||
        !StorageHelper::is_valid_extension(".a12345678901234")) {
        std::cerr << "Valid extension rejected" << std::endl;
        return false;
    }

    // Invalid extensions
    const std::vector<std::string> invalid_exts = {
        ".",
        "wav",
        "..",
        "./wav",
        ".wav/../../etc/passwd",
        ".wav..bak",
        ".a123456789012345", // 16 alphanumerics > 15 max
        ".wav-1",
        ".wav_1",
    };
    for (const auto &bad_ext : invalid_exts) {
        if (StorageHelper::is_valid_extension(bad_ext)) {
            std::cerr << "Invalid extension accepted: " << bad_ext << std::endl;
            return false;
        }
        bool threw = false;
        try {
            (void)StorageHelper::resolve_cas_path(temp_dir, hash, bad_ext);
        } catch (const std::invalid_argument &) {
            threw = true;
        }
        if (!threw) {
            std::cerr << "resolve_cas_path did not throw on invalid extension: " << bad_ext << std::endl;
            return false;
        }
    }

    // Empty storage_root must also be rejected
    bool empty_root_threw = false;
    try {
        (void)StorageHelper::resolve_cas_dir("", hash);
    } catch (const std::invalid_argument &) {
        empty_root_threw = true;
    }
    if (!empty_root_threw) {
        std::cerr << "resolve_cas_dir did not throw on empty storage_root" << std::endl;
        return false;
    }

    return true;
}

bool test_temp_path_generation(const std::string &temp_dir) {
    std::cout << "Running test_temp_path_generation..." << std::endl;

    auto temp_path = StorageHelper::generate_temp_path(temp_dir, ".wav");
    auto expected_parent = (std::filesystem::path(temp_dir) / "tmp").lexically_normal();
    if (temp_path.parent_path() != expected_parent) {
        std::cerr << "Temp path parent mismatch. Got: " << temp_path.parent_path()
                  << ", Expected: " << expected_parent << std::endl;
        return false;
    }
    if (temp_path.extension() != ".wav") {
        std::cerr << "Temp path extension mismatch. Got: " << temp_path.extension() << std::endl;
        return false;
    }

    return true;
}

bool test_copy_to_temp_and_cleanup(const std::string &temp_dir) {
    std::cout << "Running test_copy_to_temp_and_cleanup..." << std::endl;

    std::string src_file = temp_dir + "/src_test.wav";
    {
        std::ofstream f(src_file);
        f << "dummy audio content";
    }

    auto temp_path = StorageHelper::generate_temp_path(temp_dir, ".wav");
    {
        TempCleanup cleanup{temp_path};

        auto res = StorageHelper::copy_to_temp(src_file, temp_path);
        if (!res.has_value()) {
            std::cerr << "Copy to temp failed: " << res.error() << std::endl;
            return false;
        }

        if (!std::filesystem::exists(temp_path)) {
            std::cerr << "Temp file does not exist after copy" << std::endl;
            return false;
        }

        // Test file size helper
        auto size_res = StorageHelper::get_file_size(temp_path);
        if (!size_res.has_value() || size_res.value() != 19) {
            std::cerr << "File size mismatch or failed: " << size_res.value() << std::endl;
            return false;
        }
    }

    // Now cleanup destructor should have deleted the temp file
    if (std::filesystem::exists(temp_path)) {
        std::cerr << "Temp file was not cleaned up by TempCleanup destructor" << std::endl;
        return false;
    }

    // Audit Finding 2: overlong path (> NAME_MAX) must return expected error instead of throwing filesystem_error
    const std::string overlong_src = "/" + std::string(5000, 'a') + ".wav";
    auto overlong_res = StorageHelper::copy_to_temp(overlong_src, temp_path);
    if (overlong_res.has_value() ||
        overlong_res.error().find("Source path does not exist or is not a regular file") == std::string::npos) {
        std::cerr << "Overlong copy_to_temp should return expected error without throwing" << std::endl;
        return false;
    }

    return true;
}

bool test_move_to_cas_and_dismiss(const std::string &temp_dir) {
    std::cout << "Running test_move_to_cas_and_dismiss..." << std::endl;

    std::string src_file = temp_dir + "/src_test2.wav";
    {
        std::ofstream f(src_file);
        f << "some more dummy content";
    }

    auto temp_path = StorageHelper::generate_temp_path(temp_dir, ".wav");
    TempCleanup cleanup{temp_path};

    auto copy_res = StorageHelper::copy_to_temp(src_file, temp_path);
    assert(copy_res.has_value());

    std::string hash = "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789";
    auto cas_path = StorageHelper::resolve_cas_path(temp_dir, hash, ".wav");

    auto move_res = StorageHelper::move_to_cas(temp_path, cas_path);
    if (!move_res.has_value()) {
        std::cerr << "Move to CAS failed: " << move_res.error() << std::endl;
        return false;
    }

    cleanup.dismiss();

    if (!std::filesystem::exists(cas_path)) {
        std::cerr << "CAS file not found after move" << std::endl;
        return false;
    }

    if (std::filesystem::exists(temp_path)) {
        std::cerr << "Temp file still exists after move" << std::endl;
        return false;
    }

#ifndef _WIN32
    // [H6] Verify published CAS object is sealed read-only (0444)
    {
        struct stat st{};
        if (::stat(cas_path.c_str(), &st) != 0) {
            std::cerr << "stat failed on published CAS file" << std::endl;
            return false;
        }
        if ((st.st_mode & 0777) != 0444) {
            std::cerr << "Expected CAS file mode 0444, got octal: " << std::oct << (st.st_mode & 0777) << std::dec << std::endl;
            return false;
        }
    }
#endif

    // [H6] Verify move_to_cas treats existing CAS blob as idempotent dedup (never overwrites)
    {
        auto temp_dup = StorageHelper::generate_temp_path(temp_dir, ".wav");
        {
            std::ofstream f(temp_dup, std::ios::binary);
            f << "malicious overwrite attempt";
        }
        auto dup_move = StorageHelper::move_to_cas(temp_dup, cas_path);
        if (!dup_move.has_value()) {
            std::cerr << "Idempotent move_to_cas failed: " << dup_move.error() << std::endl;
            return false;
        }
        if (std::filesystem::exists(temp_dup)) {
            std::cerr << "Duplicate temp file was not removed by move_to_cas" << std::endl;
            return false;
        }
        std::ifstream verify(cas_path, std::ios::binary);
        std::string content((std::istreambuf_iterator<char>(verify)), std::istreambuf_iterator<char>());
        if (content != "some more dummy content") {
            std::cerr << "move_to_cas overwrote existing CAS file! Got: " << content << std::endl;
            return false;
        }
    }

    // Test directory scanning
    auto cas_dir = StorageHelper::resolve_cas_dir(temp_dir, hash);
    auto find_res = StorageHelper::find_file_by_prefix(cas_dir, hash);
    if (!find_res.has_value()) {
        std::cerr << "Find file by prefix failed: " << find_res.error() << std::endl;
        return false;
    }

    if (find_res.value() != cas_path.string()) {
        std::cerr << "Find file by prefix path mismatch. Got: " << find_res.value() << std::endl;
        return false;
    }

    // Test safe remove
    auto remove_res = StorageHelper::remove_file(cas_path);
    if (!remove_res.has_value()) {
        std::cerr << "Remove file failed: " << remove_res.error() << std::endl;
        return false;
    }

    if (std::filesystem::exists(cas_path)) {
        std::cerr << "File still exists after remove_file" << std::endl;
        return false;
    }

    // Stray files sharing prefix without '.' delimiter must NOT match
    {
        std::filesystem::create_directories(cas_dir);
        std::filesystem::path stray_underscore = cas_dir / (hash + "_stray");
        std::filesystem::path stray_extra = cas_dir / (hash + "extra.txt");
        {
            std::ofstream f1(stray_underscore);
            f1 << "stray1";
            std::ofstream f2(stray_extra);
            f2 << "stray2";
        }
        auto stray_res = StorageHelper::find_file_by_prefix(cas_dir, hash);
        std::filesystem::remove(stray_underscore);
        std::filesystem::remove(stray_extra);
        if (stray_res.has_value()) {
            std::cerr << "find_file_by_prefix falsely matched stray prefix file: " << stray_res.value() << std::endl;
            return false;
        }
    }

    // [MED-2] Empty prefix in find_file_by_prefix must fail (must not match dotfiles like .tmp_foo)
    {
        std::filesystem::create_directories(cas_dir);
        std::filesystem::path dotfile = cas_dir / ".tmp_foo";
        {
            std::ofstream f(dotfile);
            f << "dot";
        }
        auto empty_prefix_res = StorageHelper::find_file_by_prefix(cas_dir, "");
        std::filesystem::remove(dotfile);
        if (empty_prefix_res.has_value()) {
            std::cerr << "find_file_by_prefix(\"\") falsely matched: " << empty_prefix_res.value() << std::endl;
            return false;
        }
    }

    // [MED-2] move_to_cas_if_absent: first publish returns true, duplicate returns false and preserves original
    {
        auto target = StorageHelper::resolve_cas_path(temp_dir, hash, ".txt");
        auto tmp1 = StorageHelper::generate_temp_path(temp_dir, ".txt");
        std::filesystem::create_directories(tmp1.parent_path());
        {
            std::ofstream f(tmp1, std::ios::binary);
            f << "original_cas_payload";
        }
        auto r1 = StorageHelper::move_to_cas_if_absent(tmp1, target);
        if (!r1.has_value() || !r1.value()) {
            std::cerr << "move_to_cas_if_absent first publish should return true" << std::endl;
            return false;
        }
        if (std::filesystem::exists(tmp1) || !std::filesystem::exists(target)) {
            std::cerr << "move_to_cas_if_absent first publish file state invalid" << std::endl;
            return false;
        }

        auto tmp2 = StorageHelper::generate_temp_path(temp_dir, ".txt");
        {
            std::ofstream f(tmp2, std::ios::binary);
            f << "overwrite_attempt";
        }
        auto r2 = StorageHelper::move_to_cas_if_absent(tmp2, target);
        if (!r2.has_value() || r2.value()) {
            std::cerr << "move_to_cas_if_absent duplicate publish should return false" << std::endl;
            return false;
        }
        if (std::filesystem::exists(tmp2)) {
            std::cerr << "move_to_cas_if_absent should delete redundant temp file on duplicate" << std::endl;
            return false;
        }
        std::ifstream verify(target, std::ios::binary);
        std::string content((std::istreambuf_iterator<char>(verify)), std::istreambuf_iterator<char>());
        if (content != "original_cas_payload") {
            std::cerr << "move_to_cas_if_absent clobbered existing target! Got: " << content << std::endl;
            return false;
        }
        StorageHelper::remove_file(target);
    }

    return true;
}

#ifndef _WIN32
bool test_post_publish_fsync_dir_failure_preserves_target(const std::string &temp_dir) {
    std::cout << "Running test_post_publish_fsync_dir_failure_preserves_target..." << std::endl;
    if (::geteuid() == 0) {
        std::cout << "Skipping permission-based fsync_directory test as root" << std::endl;
        return true;
    }

    const std::string hash = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";
    const auto cas_dir = StorageHelper::resolve_cas_dir(temp_dir, hash);
    const auto target_path = StorageHelper::resolve_cas_path(temp_dir, hash, ".bin");
    std::filesystem::remove_all(cas_dir);
    std::filesystem::create_directories(cas_dir);

    struct DirPermGuard {
        std::filesystem::path dir;
        bool active = false;
        ~DirPermGuard() {
            if (active) {
                ::chmod(dir.c_str(), 0755);
            }
        }
    } perm_guard{cas_dir, false};

    auto temp_path = StorageHelper::generate_temp_path(temp_dir, ".bin");
    std::filesystem::create_directories(temp_path.parent_path());
    {
        std::ofstream f(temp_path, std::ios::binary);
        f << "immutable_payload";
    }
    TempCleanup temp_cleanup{temp_path};

    if (::chmod(cas_dir.c_str(), 0300) != 0) {
        std::cerr << "chmod(0300) failed on cas_dir" << std::endl;
        return false;
    }
    perm_guard.active = true;

    errno = 0;
    const int probe_fd = ::open(cas_dir.c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (probe_fd != -1) {
        ::close(probe_fd);
        std::cout << "Skipping fsync_directory permission test (filesystem ignores chmod 0300)" << std::endl;
        return true;
    }

    auto move_res = StorageHelper::move_to_cas_if_absent(temp_path, target_path);

    // Restore directory permissions before inspecting target_path
    ::chmod(cas_dir.c_str(), 0755);
    perm_guard.active = false;

    if (move_res.has_value()) {
        std::cerr << "Expected move_to_cas_if_absent to report fsync_directory failure" << std::endl;
        StorageHelper::remove_file(target_path);
        return false;
    }
    if (move_res.error().find("CAS parent directory") == std::string::npos) {
        std::cerr << "Unexpected error for fsync_directory failure: " << move_res.error() << std::endl;
        StorageHelper::remove_file(target_path);
        return false;
    }
    if (!std::filesystem::exists(target_path)) {
        std::cerr << "move_to_cas_if_absent deleted already-published target_path on fsync_directory failure!" << std::endl;
        return false;
    }
    if (std::filesystem::exists(temp_path)) {
        std::cerr << "move_to_cas_if_absent should clean up its own temp_path even when post-publish fsync_directory fails" << std::endl;
        StorageHelper::remove_file(target_path);
        return false;
    }

    struct stat st{};
    if (::stat(target_path.c_str(), &st) != 0 || (st.st_mode & 0777) != 0444) {
        std::cerr << "Published target_path must remain sealed 0444" << std::endl;
        StorageHelper::remove_file(target_path);
        return false;
    }
    std::ifstream verify(target_path, std::ios::binary);
    std::string content((std::istreambuf_iterator<char>(verify)), std::istreambuf_iterator<char>());
    StorageHelper::remove_file(target_path);
    if (content != "immutable_payload") {
        std::cerr << "Published target_path content corrupted: " << content << std::endl;
        return false;
    }
    return true;
}

bool test_rejects_fifo_and_symlink_without_blocking(const std::string &temp_dir) {
    std::cout << "Running test_rejects_fifo_and_symlink_without_blocking..." << std::endl;

    const std::string hash = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff";
    const auto fifo_path = std::filesystem::path(temp_dir) / "tmp" / "named_pipe.fifo";
    const auto fifo_target = StorageHelper::resolve_cas_path(temp_dir, hash, ".fifo");
    std::filesystem::create_directories(fifo_path.parent_path());
    std::filesystem::remove(fifo_path);
    StorageHelper::remove_file(fifo_target);

    if (::mkfifo(fifo_path.c_str(), 0600) != 0) {
        std::cerr << "mkfifo failed: " << errno << std::endl;
        return false;
    }

    const pid_t pid = ::fork();
    if (pid == -1) {
        std::filesystem::remove(fifo_path);
        std::cerr << "fork failed" << std::endl;
        return false;
    }
    if (pid == 0) {
        auto res = StorageHelper::move_to_cas_if_absent(fifo_path, fifo_target);
        if (res.has_value()) {
            ::_exit(1);
        }
        if (res.error().find("not a regular file") == std::string::npos) {
            ::_exit(2);
        }
        ::_exit(0);
    }

    int status = 0;
    bool exited = false;
    for (int i = 0; i < 200; ++i) {
        const pid_t waited = ::waitpid(pid, &status, WNOHANG);
        if (waited == pid) {
            exited = true;
            break;
        }
        if (waited == -1) {
            break;
        }
        ::usleep(10000);
    }
    if (!exited) {
        ::kill(pid, SIGKILL);
        ::waitpid(pid, &status, 0);
        std::filesystem::remove(fifo_path);
        StorageHelper::remove_file(fifo_target);
        std::cerr << "move_to_cas_if_absent blocked on FIFO!" << std::endl;
        return false;
    }
    std::filesystem::remove(fifo_path);
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
        StorageHelper::remove_file(fifo_target);
        std::cerr << "move_to_cas_if_absent should fail cleanly on FIFO" << std::endl;
        return false;
    }
    if (std::filesystem::exists(fifo_target)) {
        StorageHelper::remove_file(fifo_target);
        std::cerr << "FIFO must never be published to CAS target" << std::endl;
        return false;
    }

    // Symlink must also be rejected via O_NOFOLLOW
    const auto real_file = std::filesystem::path(temp_dir) / "tmp" / "real_target.bin";
    const auto sym_path = std::filesystem::path(temp_dir) / "tmp" / "symlink_src.bin";
    const auto sym_target = StorageHelper::resolve_cas_path(temp_dir, hash, ".bin");
    std::filesystem::remove(sym_path);
    StorageHelper::remove_file(sym_target);
    {
        std::ofstream f(real_file, std::ios::binary);
        f << "secret";
    }
    if (::symlink(real_file.c_str(), sym_path.c_str()) != 0) {
        std::filesystem::remove(real_file);
        std::cerr << "symlink failed: " << errno << std::endl;
        return false;
    }
    struct stat real_st_before{};
    if (::stat(real_file.c_str(), &real_st_before) != 0) {
        std::filesystem::remove(sym_path);
        std::filesystem::remove(real_file);
        std::cerr << "stat failed on real_file" << std::endl;
        return false;
    }
    auto sym_res = StorageHelper::move_to_cas_if_absent(sym_path, sym_target);
    struct stat real_st_after{};
    const int after_rc = ::stat(real_file.c_str(), &real_st_after);
    std::filesystem::remove(sym_path);
    std::filesystem::remove(real_file);
    const std::string expected_eloop = std::error_code(ELOOP, std::generic_category()).message();
    if (sym_res.has_value() || sym_res.error().find(expected_eloop) == std::string::npos) {
        StorageHelper::remove_file(sym_target);
        std::cerr << "move_to_cas_if_absent should reject symlink with ELOOP, got: "
                  << (sym_res.has_value() ? std::string("success") : sym_res.error()) << std::endl;
        return false;
    }
    if (after_rc != 0 || (real_st_after.st_mode & 0777) != (real_st_before.st_mode & 0777) ||
        (real_st_after.st_mode & 0777) == 0444) {
        StorageHelper::remove_file(sym_target);
        std::cerr << "move_to_cas_if_absent followed symlink and altered real_file mode" << std::endl;
        return false;
    }
    if (std::filesystem::exists(sym_target)) {
        StorageHelper::remove_file(sym_target);
        std::cerr << "Symlink must never be published to CAS target" << std::endl;
        return false;
    }

    return true;
}

bool test_post_publish_temp_unlink_failure_reported_and_preserves_target(const std::string &temp_dir) {
    std::cout << "Running test_post_publish_temp_unlink_failure_reported_and_preserves_target..." << std::endl;
    if (::geteuid() == 0) {
        std::cout << "Skipping permission-based temp unlink test as root" << std::endl;
        return true;
    }

    const std::string hash = "1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef";
    const auto ro_tmp_dir = std::filesystem::path(temp_dir) / "ro_tmp_unlink";
    const auto target_path = StorageHelper::resolve_cas_path(temp_dir, hash, ".bin");
    std::filesystem::remove_all(ro_tmp_dir);
    std::filesystem::create_directories(ro_tmp_dir);
    StorageHelper::remove_file(target_path);

    const auto temp_path = ro_tmp_dir / "staged.bin";
    {
        std::ofstream f(temp_path, std::ios::binary);
        f << "survives_unlink_failure";
    }

    struct DirPermGuard {
        std::filesystem::path dir;
        bool active = false;
        ~DirPermGuard() {
            if (active) {
                ::chmod(dir.c_str(), 0755);
            }
        }
    } perm_guard{ro_tmp_dir, false};

    if (::chmod(ro_tmp_dir.c_str(), 0555) != 0) {
        std::filesystem::remove_all(ro_tmp_dir);
        std::cerr << "chmod(0555) failed on ro_tmp_dir" << std::endl;
        return false;
    }
    perm_guard.active = true;

    auto move_res = StorageHelper::move_to_cas_if_absent(temp_path, target_path);

    ::chmod(ro_tmp_dir.c_str(), 0755);
    perm_guard.active = false;
    const bool temp_still_exists = std::filesystem::exists(temp_path);

    if (move_res.has_value() || move_res.error().find("Failed to remove staged temp file") == std::string::npos) {
        std::filesystem::remove_all(ro_tmp_dir);
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected unlink failure error after CAS publish, got: "
                  << (move_res.has_value() ? std::string("success") : move_res.error()) << std::endl;
        return false;
    }
    if (!temp_still_exists || !std::filesystem::exists(target_path)) {
        std::filesystem::remove_all(ro_tmp_dir);
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected target_path to remain intact when temp unlink fails" << std::endl;
        return false;
    }
    struct stat st{};
    if (::stat(target_path.c_str(), &st) != 0 || (st.st_mode & 0777) != 0444) {
        std::filesystem::remove_all(ro_tmp_dir);
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected target_path to remain sealed 0444 when temp unlink fails" << std::endl;
        return false;
    }
    {
        std::ifstream verify(target_path, std::ios::binary);
        std::string content((std::istreambuf_iterator<char>(verify)), std::istreambuf_iterator<char>());
        if (content != "survives_unlink_failure") {
            std::filesystem::remove_all(ro_tmp_dir);
            StorageHelper::remove_file(target_path);
            std::cerr << "Expected target_path content intact when temp unlink fails, got: " << content << std::endl;
            return false;
        }
    }

    // Retry recovery directly against the leftover read-only hardlink (mode 0444, nlink == 2)
    struct stat leftover_st{};
    if (::stat(temp_path.c_str(), &leftover_st) != 0 || (leftover_st.st_mode & 0777) != 0444 ||
        leftover_st.st_nlink != 2) {
        std::filesystem::remove_all(ro_tmp_dir);
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected leftover temp_path to be a 0444 hardlink (nlink == 2) before retry" << std::endl;
        return false;
    }
    auto retry_res = StorageHelper::move_to_cas_if_absent(temp_path, target_path);
    const bool retry_temp_exists = std::filesystem::exists(temp_path);
    std::filesystem::remove_all(ro_tmp_dir);
    if (!retry_res.has_value() || retry_res.value() || retry_temp_exists) {
        StorageHelper::remove_file(target_path);
        std::cerr << "Retry move_to_cas_if_absent should return false and remove leftover temp_path" << std::endl;
        return false;
    }
    if (::stat(target_path.c_str(), &st) != 0 || (st.st_mode & 0777) != 0444) {
        StorageHelper::remove_file(target_path);
        std::cerr << "Retry move_to_cas_if_absent must keep target_path sealed 0444" << std::endl;
        return false;
    }
    StorageHelper::remove_file(target_path);
    return true;
}

bool test_ensure_readonly_and_eexist_sealing(const std::string &temp_dir) {
    std::cout << "Running test_ensure_readonly_and_eexist_sealing..." << std::endl;

    const std::string hash = "22223333444455556666777788889999aaaabbbbccccddddeeeeffff00001111";
    const auto target_path = StorageHelper::resolve_cas_path(temp_dir, hash, ".bin");
    std::filesystem::create_directories(target_path.parent_path());
    StorageHelper::remove_file(target_path);

    {
        std::ofstream f(target_path, std::ios::binary);
        f << "existing_writable";
    }
    ::chmod(target_path.c_str(), 0644);

    auto temp_dup = StorageHelper::generate_temp_path(temp_dir, ".bin");
    std::filesystem::create_directories(temp_dup.parent_path());
    {
        std::ofstream f(temp_dup, std::ios::binary);
        f << "dup_content";
    }
    TempCleanup dup_cleanup{temp_dup};

    auto move_res = StorageHelper::move_to_cas_if_absent(temp_dup, target_path);
    if (!move_res.has_value() || move_res.value()) {
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected EEXIST dedup (false) and sealed target_path" << std::endl;
        return false;
    }
    if (std::filesystem::exists(temp_dup)) {
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected EEXIST path to unlink redundant temp_dup" << std::endl;
        return false;
    }
    struct stat st{};
    if (::stat(target_path.c_str(), &st) != 0 || (st.st_mode & 0777) != 0444) {
        StorageHelper::remove_file(target_path);
        std::cerr << "Expected EEXIST path to seal existing writable CAS file to 0444" << std::endl;
        return false;
    }
    {
        std::ifstream verify(target_path, std::ios::binary);
        std::string content((std::istreambuf_iterator<char>(verify)), std::istreambuf_iterator<char>());
        if (content != "existing_writable") {
            StorageHelper::remove_file(target_path);
            std::cerr << "Expected EEXIST path to preserve existing target content, got: " << content << std::endl;
            return false;
        }
    }
    StorageHelper::remove_file(target_path);

    // ensure_readonly directly seals a writable regular file to 0444
    const auto writable_file = std::filesystem::path(temp_dir) / "tmp" / "ensure_ro_direct.bin";
    std::filesystem::create_directories(writable_file.parent_path());
    {
        std::ofstream f(writable_file, std::ios::binary);
        f << "direct";
    }
    ::chmod(writable_file.c_str(), 0644);
    auto direct_res = StorageHelper::ensure_readonly(writable_file);
    const int direct_rc = ::stat(writable_file.c_str(), &st);
    StorageHelper::remove_file(writable_file);
    if (!direct_res.has_value() || direct_rc != 0 || (st.st_mode & 0777) != 0444) {
        std::cerr << "ensure_readonly must directly seal a writable regular file to 0444" << std::endl;
        return false;
    }

    // ensure_readonly rejects a FIFO without blocking
    const auto fifo_path = std::filesystem::path(temp_dir) / "tmp" / "ensure_ro.fifo";
    std::filesystem::remove(fifo_path);
    if (::mkfifo(fifo_path.c_str(), 0600) != 0) {
        std::cerr << "mkfifo failed in ensure_readonly test" << std::endl;
        return false;
    }
    const pid_t fifo_pid = ::fork();
    if (fifo_pid == -1) {
        std::filesystem::remove(fifo_path);
        std::cerr << "fork failed in ensure_readonly test" << std::endl;
        return false;
    }
    if (fifo_pid == 0) {
        auto res = StorageHelper::ensure_readonly(fifo_path);
        if (res.has_value()) {
            ::_exit(1);
        }
        if (res.error().find("not a regular file") == std::string::npos) {
            ::_exit(2);
        }
        ::_exit(0);
    }
    int fifo_status = 0;
    bool fifo_exited = false;
    for (int i = 0; i < 200; ++i) {
        const pid_t waited = ::waitpid(fifo_pid, &fifo_status, WNOHANG);
        if (waited == fifo_pid) {
            fifo_exited = true;
            break;
        }
        if (waited == -1) {
            break;
        }
        ::usleep(10000);
    }
    if (!fifo_exited) {
        ::kill(fifo_pid, SIGKILL);
        ::waitpid(fifo_pid, &fifo_status, 0);
        std::filesystem::remove(fifo_path);
        std::cerr << "ensure_readonly blocked on FIFO!" << std::endl;
        return false;
    }
    std::filesystem::remove(fifo_path);
    if (!WIFEXITED(fifo_status) || WEXITSTATUS(fifo_status) != 0) {
        std::cerr << "ensure_readonly should reject FIFO as non-regular file" << std::endl;
        return false;
    }

    // ensure_readonly rejects symlink with ELOOP
    const auto real_file = std::filesystem::path(temp_dir) / "tmp" / "ensure_ro_real.bin";
    const auto sym_path = std::filesystem::path(temp_dir) / "tmp" / "ensure_ro_sym.bin";
    std::filesystem::remove(sym_path);
    {
        std::ofstream f(real_file, std::ios::binary);
        f << "real";
    }
    ::chmod(real_file.c_str(), 0644);
    if (::symlink(real_file.c_str(), sym_path.c_str()) != 0) {
        std::filesystem::remove(real_file);
        std::cerr << "symlink failed" << std::endl;
        return false;
    }
    auto sym_res = StorageHelper::ensure_readonly(sym_path);
    struct stat real_st{};
    const int st_rc = ::stat(real_file.c_str(), &real_st);
    std::filesystem::remove(sym_path);
    std::filesystem::remove(real_file);
    const std::string expected_eloop = std::error_code(ELOOP, std::generic_category()).message();
    if (sym_res.has_value() || sym_res.error().find(expected_eloop) == std::string::npos ||
        st_rc != 0 || (real_st.st_mode & 0777) != 0644) {
        std::cerr << "ensure_readonly must reject symlink with ELOOP without altering target" << std::endl;
        return false;
    }

    return true;
}
#endif

int main(int argc, char *argv[]) {
    if (argc < 2) {
        std::cerr << "Usage: " << argv[0] << " <temp_dir>\n";
        return 2;
    }
    std::string temp_dir = argv[1];
    std::filesystem::create_directories(temp_dir);

    if (!test_cas_resolving(temp_dir))
        return 1;
    if (!test_temp_path_generation(temp_dir))
        return 1;
    {
        bool threw_empty = false;
        try {
            (void)StorageHelper::generate_temp_path("", ".wav");
        } catch (const std::invalid_argument &) {
            threw_empty = true;
        }
        if (!threw_empty) {
            std::cerr << "generate_temp_path did not throw on empty storage_root" << std::endl;
            return 1;
        }
        for (const std::string &bad_ext : {"..", "./wav", ".wav/../../etc/passwd", ".wav..bak"}) {
            bool threw_ext = false;
            try {
                (void)StorageHelper::generate_temp_path(temp_dir, bad_ext);
            } catch (const std::invalid_argument &) {
                threw_ext = true;
            }
            if (!threw_ext) {
                std::cerr << "generate_temp_path did not throw on invalid extension: " << bad_ext << std::endl;
                return 1;
            }
        }
    }
    if (!test_copy_to_temp_and_cleanup(temp_dir))
        return 1;
    if (!test_move_to_cas_and_dismiss(temp_dir))
        return 1;
#ifndef _WIN32
    bool ok_posix = true;
    ok_posix &= test_post_publish_fsync_dir_failure_preserves_target(temp_dir);
    ok_posix &= test_rejects_fifo_and_symlink_without_blocking(temp_dir);
    ok_posix &= test_post_publish_temp_unlink_failure_reported_and_preserves_target(temp_dir);
    ok_posix &= test_ensure_readonly_and_eexist_sealing(temp_dir);
    if (!ok_posix)
        return 1;
#endif

    std::cout << "ALL_TESTS_PASSED" << std::endl;
    return 0;
}
