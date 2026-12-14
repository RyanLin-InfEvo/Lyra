// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include <SQLiteCpp/SQLiteCpp.h>
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <iostream>
#include <memory>
#include <string>
#include <thread>
#include <vector>
#ifndef _WIN32
#include <unistd.h>
#endif

#include "services/cas_maintenance_service.h"
#include "services/database_context.h"
#include "services/repositories/sqlite/sqlite_asset_repository.h"
#include "services/repositories/sqlite/sqlite_text_repository.h"
#include "services/text_service.h"
#include "services/waveform_service.h"
#include "utils/sha256.h"
#include "utils/storage_helper.h"

namespace fs = std::filesystem;
using namespace lyra;

namespace {

void write_bytes_file(const fs::path &path, const std::string &content) {
    fs::create_directories(path.parent_path());
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    assert(out.is_open());
    out.write(content.data(), static_cast<std::streamsize>(content.size()));
    out.close();
    assert(out.good());
}

// Writes a minimal valid 16-bit PCM mono WAV file (0.5s at 44100 Hz).
void write_valid_wav(const fs::path &path, uint32_t sample_rate = 44100, uint32_t num_samples = 22050) {
    fs::create_directories(path.parent_path());
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    assert(out.is_open());

    const uint16_t num_channels = 1;
    const uint16_t bits_per_sample = 16;
    const uint32_t byte_rate = sample_rate * num_channels * bits_per_sample / 8;
    const uint16_t block_align = num_channels * bits_per_sample / 8;
    const uint32_t data_size = num_samples * block_align;
    const uint32_t riff_size = 36 + data_size;

    auto write_u16 = [&](uint16_t v) { out.write(reinterpret_cast<const char *>(&v), 2); };
    auto write_u32 = [&](uint32_t v) { out.write(reinterpret_cast<const char *>(&v), 4); };

    out.write("RIFF", 4);
    write_u32(riff_size);
    out.write("WAVE", 4);
    out.write("fmt ", 4);
    write_u32(16);
    write_u16(1); // PCM
    write_u16(num_channels);
    write_u32(sample_rate);
    write_u32(byte_rate);
    write_u16(block_align);
    write_u16(bits_per_sample);
    out.write("data", 4);
    write_u32(data_size);

    for (uint32_t i = 0; i < num_samples; ++i) {
        const double t = static_cast<double>(i) / static_cast<double>(sample_rate);
        const auto sample = static_cast<int16_t>(std::sin(2.0 * 3.14159265358979 * 440.0 * t) * 16000.0);
        out.write(reinterpret_cast<const char *>(&sample), 2);
    }
    out.close();
    assert(out.good());
}

std::pair<std::string, fs::path> put_cas_file(
    const fs::path &root, const std::string &content, const std::string &ext) {
    const std::string hash = utils::Sha256::hash_string(content);
    const fs::path target = utils::StorageHelper::resolve_cas_path(root.string(), hash, ext);
    write_bytes_file(target, content);
    return {hash, target};
}

void insert_asset(SQLite::Database &db,
                  const std::string &file_hash,
                  const std::string &mime_type,
                  const std::string &asset_type,
                  int64_t file_size) {
    SQLite::Statement stmt(
        db,
        "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, ?, ?, ?)");
    stmt.bind(1, file_hash);
    stmt.bind(2, mime_type);
    stmt.bind(3, asset_type);
    stmt.bind(4, file_size);
    stmt.exec();
    stmt.reset();
}

void test_empty_storage() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_empty_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    auto stats = svc.get_stats();
    assert(stats.has_value());
    assert(stats->total_objects == 0);
    assert(stats->total_bytes == 0);
    assert(stats->disk_objects == 0);
    assert(stats->disk_bytes == 0);
    assert(!stats->has_disk_mismatch);
    assert(stats->waveform_cache_bytes == 0);
    assert(stats->database_bytes > 0);
    assert(stats->orphaned_count == 0);
    assert(stats->orphaned_bytes == 0);

    auto verify = svc.verify_all();
    assert(verify.has_value());
    assert(verify->checked == 0);
    assert(verify->valid == 0);
    assert(verify->missing == 0);
    assert(verify->corrupted == 0);
    assert(verify->untracked == 0);
    assert(verify->mismatches.empty());

    auto prune = svc.prune_orphans(true);
    assert(prune.has_value());
    assert(prune->dry_run);
    assert(prune->deleted_count == 0);
    assert(prune->freed_bytes == 0);
    assert(prune->orphans.empty());

    auto wf = svc.clear_waveforms();
    assert(wf.has_value());
    assert(wf->cleared_files == 0);
    assert(wf->freed_bytes == 0);

    fs::remove_all(dir);
    std::cout << "[PASS] test_empty_storage\n";
}

void test_stats_verify_prune_and_waveforms() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_full_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    // 1. Referenced audio asset (Audio + Audio_Asset)
    const auto [ref_audio_hash, ref_audio_path] = put_cas_file(dir, "referenced-audio-payload", ".flac");
    insert_asset(db, ref_audio_hash, "audio/flac", "audio", static_cast<int64_t>(fs::file_size(ref_audio_path)));
    db.exec("INSERT INTO Audio (pcm_hash, sample_rate, channels) VALUES ('pcm_ref_1', 44100, 2)");
    {
        SQLite::Statement s(db, "INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES ('pcm_ref_1', ?)");
        s.bind(1, ref_audio_hash);
        s.exec();
        s.reset();
    }

    // 2. Referenced image asset (Image)
    const auto [ref_img_hash, ref_img_path] = put_cas_file(dir, "referenced-image-payload", ".jpg");
    insert_asset(db, ref_img_hash, "image/jpeg", "image", static_cast<int64_t>(fs::file_size(ref_img_path)));
    {
        SQLite::Statement s(db, "INSERT INTO Image (image_hash, file_hash, width, height) VALUES ('img_ref_1', ?, 100, 100)");
        s.bind(1, ref_img_hash);
        s.exec();
        s.reset();
    }

    // 3. Referenced text asset (Text)
    const auto [ref_txt_hash, ref_txt_path] = put_cas_file(dir, "[00:01.00]Referenced Lyrics\n", ".lrc");
    insert_asset(db, ref_txt_hash, "text/plain", "text", static_cast<int64_t>(fs::file_size(ref_txt_path)));
    {
        SQLite::Statement s(db, "INSERT INTO Text (text_hash, file_hash, format) VALUES ('txt_ref_1', ?, 'lrc')");
        s.bind(1, ref_txt_hash);
        s.exec();
        s.reset();
    }

    // 4. Orphan DB audio asset (real WAV + Source_Data provenance)
    const fs::path tmp_wav = dir / "stage.wav";
    write_valid_wav(tmp_wav);
    const std::string orphan_wav_hash = utils::Sha256::hash_file(tmp_wav.string());
    const fs::path orphan_wav_path = utils::StorageHelper::resolve_cas_path(dir.string(), orphan_wav_hash, ".wav");
    fs::create_directories(orphan_wav_path.parent_path());
    fs::rename(tmp_wav, orphan_wav_path);
    const int64_t orphan_wav_size = static_cast<int64_t>(fs::file_size(orphan_wav_path));
    insert_asset(db, orphan_wav_hash, "audio/wav", "audio", orphan_wav_size);
    {
        SQLite::Statement s(
            db,
            "INSERT INTO Source_Data (id, file_hash, source_type, original_path, note) "
            "VALUES ('sd-orphan-1', ?, 'local_import', '/music/orphan.wav', 'original rip')");
        s.bind(1, orphan_wav_hash);
        s.exec();
        s.reset();
    }

    // 5. Orphan DB text asset (multi-byte UTF-8 > 512 bytes to test safe truncation)
    std::string long_utf8_lyrics;
    for (int i = 0; i < 60; ++i) {
        long_utf8_lyrics += "[00:01.00] 測試中文歌詞行\n";
    }
    const auto [orphan_txt_hash, orphan_txt_path] = put_cas_file(dir, long_utf8_lyrics, ".lrc");
    const int64_t orphan_txt_size = static_cast<int64_t>(fs::file_size(orphan_txt_path));
    insert_asset(db, orphan_txt_hash, "text/plain", "text", orphan_txt_size);

    // 6. Disk-only untracked 64-hex CAS file (no Asset row)
    const auto [untracked_hash, untracked_path] = put_cas_file(dir, "precious-disk-only-notes", ".txt");
    const int64_t untracked_size = static_cast<int64_t>(fs::file_size(untracked_path));

    // 7. Staging temp file in objects/ that MUST be ignored everywhere
    const fs::path staging_tmp = orphan_wav_path.parent_path() / ".tmp_inflight_1234";
    write_bytes_file(staging_tmp, "in-flight-write");

    // Check stats (DB has 5 assets, disk has 6 non-tmp files -> has_disk_mismatch == true)
    {
        auto stats = svc.get_stats();
        assert(stats.has_value());
        assert(stats->total_objects == 5);
        assert(stats->disk_objects == 6);
        assert(stats->has_disk_mismatch);
        assert(stats->audio_bytes == static_cast<int64_t>(fs::file_size(ref_audio_path)) + orphan_wav_size);
        assert(stats->image_bytes == static_cast<int64_t>(fs::file_size(ref_img_path)));
        assert(stats->text_bytes == static_cast<int64_t>(fs::file_size(ref_txt_path)) + orphan_txt_size);
        assert(stats->other_bytes == 0);
        assert(stats->orphaned_count == 3); // orphan_wav + orphan_txt + untracked disk file
        assert(stats->orphaned_bytes == orphan_wav_size + orphan_txt_size + untracked_size);
    }

    // Check verify_all before corruption
    {
        auto verify = svc.verify_all();
        assert(verify.has_value());
        assert(verify->checked == 5);
        assert(verify->valid == 5);
        assert(verify->missing == 0);
        assert(verify->corrupted == 0);
        assert(verify->untracked == 1);
        assert(verify->mismatches.size() == 1);
        assert(verify->mismatches[0].reason == "untracked");
    }

    // Check dry_run prune_orphans rich inspection
    {
        auto dry = svc.prune_orphans(true);
        assert(dry.has_value());
        assert(dry->dry_run);
        assert(dry->deleted_count == 3);
        assert(dry->freed_bytes == orphan_wav_size + orphan_txt_size + untracked_size);
        assert(dry->orphans.size() == 3);

        bool saw_wav = false;
        bool saw_txt = false;
        bool saw_untracked = false;
        for (const auto &item : dry->orphans) {
            if (item.file_hash == orphan_wav_hash) {
                saw_wav = true;
                assert(item.source == "db_orphan");
                assert(item.file_exists);
                assert(item.source_data.size() == 1);
                assert(item.source_data[0].original_path == "/music/orphan.wav");
                assert(item.inspection.is_object());
                assert(item.inspection["kind"] == "audio");
                assert(item.inspection["sample_rate"] == 44100);
                assert(item.inspection["channels"] == 1);
                assert(item.inspection["duration"].get<double>() > 0.4);
            } else if (item.file_hash == orphan_txt_hash) {
                saw_txt = true;
                assert(item.source == "db_orphan");
                assert(item.inspection.is_object());
                assert(item.inspection["kind"] == "text");
                assert(item.inspection["truncated"] == true);
                assert(!item.inspection["preview"].get<std::string>().empty());
            } else if (item.file_hash == untracked_hash) {
                saw_untracked = true;
                assert(item.source == "disk_untracked");
                assert(item.inspection.is_object());
                assert(item.inspection["kind"] == "text");
                assert(item.inspection["preview"] == "precious-disk-only-notes");
            }
        }
        assert(saw_wav && saw_txt && saw_untracked);
        // Dry run must NOT delete any file
        assert(fs::exists(orphan_wav_path));
        assert(fs::exists(orphan_txt_path));
        assert(fs::exists(untracked_path));
    }

    // Selective prune attempting to pass a referenced hash + one orphan hash
    {
        std::vector<std::string> targets = {ref_audio_hash, orphan_txt_hash};
        auto sel = svc.prune_orphans(false, targets);
        assert(sel.has_value());
        assert(!sel->dry_run);
        assert(sel->deleted_count == 1);
        assert(sel->freed_bytes == orphan_txt_size);
        // Referenced audio MUST remain intact!
        assert(fs::exists(ref_audio_path));
        // Selected orphan MUST be gone!
        assert(!fs::exists(orphan_txt_path));
        // Unselected orphans MUST remain intact!
        assert(fs::exists(orphan_wav_path));
        assert(fs::exists(untracked_path));
    }

    // Full prune remaining orphans
    {
        auto pruned = svc.prune_orphans(false);
        assert(pruned.has_value());
        assert(pruned->deleted_count == 2);
        assert(pruned->freed_bytes == orphan_wav_size + untracked_size);
        assert(!fs::exists(orphan_wav_path));
        assert(!fs::exists(untracked_path));
        // Source_Data for orphan_wav must have been CASCADE deleted
        SQLite::Statement s(db, "SELECT COUNT(*) FROM Source_Data WHERE id = 'sd-orphan-1'");
        assert(s.executeStep());
        assert(s.getColumn(0).getInt() == 0);
        s.reset();
        // Referenced assets & staging temp file MUST remain intact
        assert(fs::exists(ref_audio_path));
        assert(fs::exists(ref_img_path));
        assert(fs::exists(ref_txt_path));
        assert(fs::exists(staging_tmp));
    }

    // Corrupt ref_audio_path and remove ref_img_path, then verify_all
    {
        write_bytes_file(ref_audio_path, "CORRUPTED-AUDIO-BYTES!!!");
        fs::remove(ref_img_path);

        auto verify = svc.verify_all();
        assert(verify.has_value());
        assert(verify->checked == 3);
        assert(verify->valid == 1);     // ref_txt_path
        assert(verify->missing == 1);   // ref_img_path
        assert(verify->corrupted == 1); // ref_audio_path
        assert(verify->untracked == 0);
        assert(verify->mismatches.size() == 2);
    }

    // Waveform cache stats & clear_waveforms
    {
        WaveformData wf;
        wf.pcm_hash = "pcm_ref_1";
        wf.points = 10;
        wf.peaks.assign(10, {-0.5f, 0.5f});
        wf.rms.assign(10, 0.25f);
        auto save_res = WaveformService::save_to_cache(dir, wf.pcm_hash, wf);
        assert(save_res.has_value());

        const fs::path wf_file = WaveformService::get_cache_path(dir, wf.pcm_hash);
        const int64_t expected_wf_bytes = static_cast<int64_t>(fs::file_size(wf_file));
        const fs::path wf_tmp = wf_file.parent_path() / "inflight.tmp";
        write_bytes_file(wf_tmp, "temp-wf");

        auto stats_before = svc.get_stats();
        assert(stats_before.has_value());
        assert(stats_before->waveform_cache_bytes == expected_wf_bytes);

        auto clear_res = svc.clear_waveforms();
        assert(clear_res.has_value());
        assert(clear_res->cleared_files == 1);
        assert(clear_res->freed_bytes == expected_wf_bytes);
        assert(!fs::exists(wf_file));
        assert(fs::exists(wf_tmp)); // In-flight .tmp preserved

        auto stats_after = svc.get_stats();
        assert(stats_after.has_value());
        assert(stats_after->waveform_cache_bytes == 0);
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_stats_verify_prune_and_waveforms\n";
}

// Regression test for Finding 1 (case-sensitive Asset PK vs disk lookup & double-counting)
void test_case_sensitivity_and_no_double_counting() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_case_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    // 1a. Referenced lowercase Asset + unreferenced uppercase Asset sharing the same digest
    const auto [lower_hash, disk_path] = put_cas_file(dir, "live-referenced-audio-bytes", ".flac");
    std::string upper_hash = lower_hash;
    std::transform(upper_hash.begin(), upper_hash.end(), upper_hash.begin(),
                   [](unsigned char c) { return static_cast<char>(std::toupper(c)); });
    assert(upper_hash != lower_hash);

    const int64_t fsize = static_cast<int64_t>(fs::file_size(disk_path));
    insert_asset(db, lower_hash, "audio/flac", "audio", fsize);
    insert_asset(db, upper_hash, "audio/flac", "audio", fsize);
    db.exec("INSERT INTO Audio (pcm_hash, sample_rate, channels) VALUES ('pcm_case_1', 44100, 2)");
    {
        SQLite::Statement s(db, "INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES ('pcm_case_1', ?)");
        s.bind(1, lower_hash);
        s.exec();
        s.reset();
    }

    auto pruned = svc.prune_orphans(false);
    assert(pruned.has_value());
    // Orphan uppercase DB row is removed, but the live referenced physical file MUST survive!
    assert(fs::exists(disk_path));
    assert(pruned->freed_bytes == 0);

    // 1b. Two unreferenced DB orphans differing only by case -> must NOT double-count disk bytes
    const auto [orphan_lower, orphan_path] = put_cas_file(dir, "orphan-case-dedup-payload", ".txt");
    std::string orphan_upper = orphan_lower;
    std::transform(orphan_upper.begin(), orphan_upper.end(), orphan_upper.begin(),
                   [](unsigned char c) { return static_cast<char>(std::toupper(c)); });
    assert(orphan_upper != orphan_lower);
    const int64_t orphan_sz = static_cast<int64_t>(fs::file_size(orphan_path));
    insert_asset(db, orphan_lower, "text/plain", "text", orphan_sz);
    insert_asset(db, orphan_upper, "text/plain", "text", orphan_sz);

    auto stats = svc.get_stats();
    assert(stats.has_value());
    assert(stats->orphaned_bytes == orphan_sz);

    auto dry = svc.prune_orphans(true);
    assert(dry.has_value());
    assert(dry->freed_bytes == orphan_sz);

    auto pruned2 = svc.prune_orphans(false);
    assert(pruned2.has_value());
    assert(pruned2->deleted_count == 2);
    assert(pruned2->freed_bytes == orphan_sz);
    assert(!fs::exists(orphan_path));
    // Live referenced file from 1a must STILL exist!
    assert(fs::exists(disk_path));

    fs::remove_all(dir);
    std::cout << "[PASS] test_case_sensitivity_and_no_double_counting\n";
}

// Regression test for Finding 3 (shard directory validation & exact-case filename)
void test_verify_all_canonical_shard_and_case() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_shard_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    // Valid content placed in WRONG shard directory (objects/ff/ff/<hash>.wav)
    const std::string payload1 = "wrong-shard-payload-1";
    const std::string hash1 = utils::Sha256::hash_string(payload1);
    const std::string wrong_prefix = (hash1.substr(0, 2) == "ff") ? "00" : "ff";
    const fs::path wrong_shard_path = dir / "objects" / wrong_prefix / wrong_prefix / (hash1 + ".wav");
    write_bytes_file(wrong_shard_path, payload1);
    insert_asset(db, hash1, "audio/wav", "audio", static_cast<int64_t>(payload1.size()));

    // Valid content in right shard dir, but UPPERCASE filename while DB stores lowercase hash
    const std::string payload2 = "wrong-case-filename-payload-2";
    const std::string hash2 = utils::Sha256::hash_string(payload2);
    std::string upper_hash2 = hash2;
    std::transform(upper_hash2.begin(), upper_hash2.end(), upper_hash2.begin(),
                   [](unsigned char c) { return static_cast<char>(std::toupper(c)); });
    assert(upper_hash2 != hash2);
    const fs::path wrong_case_path = utils::StorageHelper::resolve_cas_dir(dir.string(), hash2) / (upper_hash2 + ".wav");
    write_bytes_file(wrong_case_path, payload2);
    insert_asset(db, hash2, "audio/wav", "audio", static_cast<int64_t>(payload2.size()));

    // Invalid hash format in DB
    insert_asset(db, "not-a-valid-sha256", "audio/wav", "audio", 12);

    // Unreadable file in canonical shard -> must report read_error (corrupted)
    const auto [unreadable_hash, unreadable_path] = put_cas_file(dir, "unreadable-payload", ".wav");
    insert_asset(db, unreadable_hash, "audio/wav", "audio", static_cast<int64_t>(fs::file_size(unreadable_path)));
    fs::permissions(unreadable_path, fs::perms::none, fs::perm_options::replace);

    auto verify = svc.verify_all();
    fs::permissions(unreadable_path, fs::perms::owner_all, fs::perm_options::replace);
    assert(verify.has_value());
    assert(verify->checked == 4);
    assert(verify->valid == 0);
    assert(verify->missing == 2);
    assert(verify->corrupted == 2); // invalid_hash + read_error
    assert(verify->untracked == 2); // misplaced shard + wrong-case file

    bool saw_invalid_hash = false;
    bool saw_read_error = false;
    for (const auto &m : verify->mismatches) {
        if (m.reason == "invalid_hash") saw_invalid_hash = true;
        if (m.reason == "read_error" && m.file_hash == unreadable_hash) saw_read_error = true;
    }
    assert(saw_invalid_hash && saw_read_error);

    fs::remove_all(dir);
    std::cout << "[PASS] test_verify_all_canonical_shard_and_case\n";
}

// Regression test for Finding 5 (filesystem errors must fail-fast, not silently succeed)
void test_filesystem_errors_not_swallowed() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_fserr_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    // objects/ is a regular file instead of directory -> must return OperationFailed
    write_bytes_file(dir / "objects", "not-a-directory");
    auto stats_err = svc.get_stats();
    assert(!stats_err.has_value());
    assert(stats_err.error().type == ErrorType::OperationFailed);

    auto verify_err = svc.verify_all();
    assert(!verify_err.has_value());
    assert(verify_err.error().type == ErrorType::OperationFailed);

    auto prune_err = svc.prune_orphans(true);
    assert(!prune_err.has_value());
    assert(prune_err.error().type == ErrorType::OperationFailed);

    fs::remove(dir / "objects");

    // Unreadable .cache/waveforms directory (chmod 000) -> clear_waveforms must return OperationFailed
    const fs::path wf_dir = dir / ".cache" / "waveforms";
    fs::create_directories(wf_dir);
    write_bytes_file(wf_dir / "sample.bin", "wf-bytes");
    fs::permissions(wf_dir, fs::perms::none, fs::perm_options::replace);
    auto wf_err = svc.clear_waveforms();
    fs::permissions(wf_dir, fs::perms::owner_all, fs::perm_options::replace);
    assert(!wf_err.has_value());
    assert(wf_err.error().type == ErrorType::OperationFailed);

    fs::remove_all(dir);
    std::cout << "[PASS] test_filesystem_errors_not_swallowed\n";
}

// Regression test for Finding 6 (symmetric missing-vs-untracked drift) & Finding 7 (non-UTF-8 filenames)
void test_symmetric_drift_and_non_utf8_filename() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_drift_utf8_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    // 1 missing DB Asset (100 bytes) + 1 untracked disk file (100 bytes)
    const std::string missing_hash = utils::Sha256::hash_string("missing-asset-A");
    insert_asset(db, missing_hash, "text/plain", "text", 100);
    const std::string untracked_payload(100, 'X');
    const auto [untracked_hash, untracked_path] = put_cas_file(dir, untracked_payload, ".txt");
    (void)untracked_hash;
    (void)untracked_path;

    auto stats = svc.get_stats();
    assert(stats.has_value());
    assert(stats->total_objects == 1);
    assert(stats->disk_objects == 1);
    assert(stats->total_bytes == 100);
    assert(stats->disk_bytes == 100);
    assert(stats->has_disk_mismatch); // Symmetric drift MUST still be flagged!

    // Non-UTF-8 filename AND 64-hex untracked file with non-UTF-8 extension must NOT throw during JSON dump
    const fs::path bad_utf8_path = dir / "objects" / "\xff\xfe_non_utf8.bin";
    write_bytes_file(bad_utf8_path, "raw-bytes");
    const std::string ext_payload = "untracked-with-bad-utf8-extension";
    const std::string ext_hash = utils::Sha256::hash_string(ext_payload);
    const fs::path bad_ext_path =
        utils::StorageHelper::resolve_cas_dir(dir.string(), ext_hash) / (ext_hash + ".\xff\xfe");
    write_bytes_file(bad_ext_path, ext_payload);

    auto verify = svc.verify_all();
    assert(verify.has_value());
    const json verify_json = CasMaintenanceService::to_json(verify.value());
    assert(!verify_json.dump().empty());

    auto dry_prune = svc.prune_orphans(true);
    assert(dry_prune.has_value());
    const json prune_json = CasMaintenanceService::to_json(dry_prune.value());
    assert(!prune_json.dump().empty());

    fs::remove_all(dir);
    std::cout << "[PASS] test_symmetric_drift_and_non_utf8_filename\n";
}

// Regression test for Finding 2 (TOCTOU concurrency between prune_orphans and TextService::save_text)
void test_concurrent_prune_and_text_save_no_data_loss() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_toctou_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    SqliteAssetRepository asset_repo(db_ctx);
    SqliteTextRepository text_repo(db_ctx);
    TextService text_svc(db_ctx, asset_repo, text_repo, dir.string());
    CasMaintenanceService cas_svc(db_ctx, dir.string(), db_path);

    const std::string entity_id = "11111111-2222-4333-8444-555555555555";
    {
        SQLite::Statement s(db, "INSERT INTO Entity (id, entity_type) VALUES (?, 'track')");
        s.bind(1, entity_id);
        s.exec();
        s.reset();
    }

    std::atomic<bool> stop{false};
    std::atomic<bool> failed{false};

    std::thread pruner([&]() {
        while (!stop.load()) {
            auto r = cas_svc.prune_orphans(false);
            if (!r.has_value()) {
                failed.store(true);
                break;
            }
        }
    });

    // Concurrently create and unlink ephemeral staging files in objects/aa/bb/ (tests R1 ENOENT resilience)
    std::thread temp_churn([&]() {
        const fs::path shard = dir / "objects" / "aa" / "bb";
        std::error_code ec;
        fs::create_directories(shard, ec);
        int seq = 0;
        while (!stop.load()) {
            const fs::path tmp = shard / (".tmp_churn_" + std::to_string(seq++));
            std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
            out << "staging";
            out.close();
            fs::remove(tmp, ec);
        }
    });

    for (int i = 0; i < 40; ++i) {
        const std::string content = "Concurrent lyrics iteration #" + std::to_string(i % 5) + "\n";
        // Seed an orphan of the same hash or re-save live text repeatedly
        SaveTextRequest req;
        req.entity_id = entity_id;
        req.role = "lyrics";
        req.format = "txt";
        req.content = content;
        auto save_res = text_svc.save_text(req);
        if (!save_res.has_value()) {
            failed.store(true);
            break;
        }
        // Immediately unlink every other iteration to create real churn
        if (i % 2 == 0) {
            (void)text_svc.unlink_entity_text(entity_id, save_res->text.text_hash);
        }
    }

    stop.store(true);
    pruner.join();
    temp_churn.join();
    assert(!failed.load());

    // After concurrent churn, EVERY Asset still in DB MUST exist on disk with valid SHA-256!
    auto verify = cas_svc.verify_all();
    assert(verify.has_value());
    assert(verify->missing == 0);
    assert(verify->corrupted == 0);
    if (fs::exists(dir / "objects")) {
        for (const auto &entry : fs::recursive_directory_iterator(dir / "objects")) {
            assert(entry.path().filename().string().rfind(".tmp_prune_", 0) != 0);
        }
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_concurrent_prune_and_text_save_no_data_loss\n";
}


class CommitHookTransaction : public ITransaction {
  public:
    CommitHookTransaction(std::unique_ptr<ITransaction> inner,
                          std::function<void(std::unique_ptr<ITransaction> &)> on_commit)
        : m_inner(std::move(inner)), m_on_commit(std::move(on_commit)) {}

    void commit() override {
        if (m_on_commit) {
            m_on_commit(m_inner);
        } else if (m_inner) {
            m_inner->commit();
        }
    }

  private:
    std::unique_ptr<ITransaction> m_inner;
    std::function<void(std::unique_ptr<ITransaction> &)> m_on_commit;
};

class CommitHookDatabaseContext : public IDatabaseContext {
  public:
    CommitHookDatabaseContext(SqliteDatabaseContext &inner,
                              std::function<void(std::unique_ptr<ITransaction> &)> on_commit)
        : m_inner(inner), m_on_commit(std::move(on_commit)) {}

    std::unique_ptr<ITransaction> begin_transaction() override {
        return std::make_unique<CommitHookTransaction>(m_inner.begin_transaction(), m_on_commit);
    }

    SQLite::Database &get_db() override { return m_inner.get_db(); }
    bool is_in_transaction() const override { return m_inner.is_in_transaction(); }

  private:
    SqliteDatabaseContext &m_inner;
    std::function<void(std::unique_ptr<ITransaction> &)> m_on_commit;
};

std::string read_bytes_file(const fs::path &path) {
    std::ifstream in(path, std::ios::binary);
    assert(in.is_open());
    return std::string((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
}

std::string to_upper_ascii(std::string s) {
    std::transform(s.begin(), s.end(), s.begin(),
                   [](unsigned char c) { return static_cast<char>(std::toupper(c)); });
    return s;
}

std::pair<std::string, std::string> find_payload_with_alpha_shard(const std::string &seed) {
    for (int i = 0; i < 10000; ++i) {
        const std::string payload = seed + "-" + std::to_string(i);
        const std::string h = utils::Sha256::hash_string(payload);
        for (size_t k = 0; k < 4; ++k) {
            if (h[k] >= 'a' && h[k] <= 'f') {
                return {payload, h};
            }
        }
    }
    assert(false && "Failed to find SHA-256 prefix with hex letter");
    return {};
}

std::vector<fs::path> list_prune_staging_files(const fs::path &root) {
    std::vector<fs::path> out;
    const fs::path objects_dir = root / "objects";
    if (!fs::exists(objects_dir)) {
        return out;
    }
    for (const auto &entry : fs::recursive_directory_iterator(objects_dir)) {
        if (entry.is_regular_file() &&
            entry.path().filename().string().rfind(".tmp_prune_", 0) == 0) {
            out.push_back(entry.path());
        }
    }
    return out;
}

void insert_live_audio(SQLite::Database &db, const std::string &pcm_hash, const std::string &file_hash, int64_t size) {
    insert_asset(db, file_hash, "audio/wav", "audio", size);
    SQLite::Statement a(db, "INSERT INTO Audio (pcm_hash, sample_rate, channels) VALUES (?, 44100, 2)");
    a.bind(1, pcm_hash);
    a.exec();
    a.reset();
    SQLite::Statement aa(db, "INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)");
    aa.bind(1, pcm_hash);
    aa.bind(2, file_hash);
    aa.exec();
    aa.reset();
}

void test_prune_commit_failure_restores_staged_files() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_commit_fail_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext real_ctx(db_path);
    auto &db = real_ctx.get_db();

    const std::string db_orphan_bytes = "db-orphan-payload-preserved-on-sqlite-full";
    const auto [db_orphan_hash, db_orphan_path] = put_cas_file(dir, db_orphan_bytes, ".flac");
    insert_asset(db, db_orphan_hash, "audio/flac", "audio", static_cast<int64_t>(db_orphan_bytes.size()));
    {
        SQLite::Statement s(db, "INSERT INTO Source_Data (id, file_hash, source_type, original_path) VALUES ('sd-1', ?, 'file', '/music/orphan.flac')");
        s.bind(1, db_orphan_hash);
        s.exec();
        s.reset();
    }

    const std::string disk_orphan_bytes = "disk-orphan-payload-preserved-on-sqlite-full";
    const auto [disk_orphan_hash, disk_orphan_path] = put_cas_file(dir, disk_orphan_bytes, ".txt");
    (void)disk_orphan_hash;

    const std::string live_bytes = "live-referenced-audio-payload";
    const auto [live_hash, live_path] = put_cas_file(dir, live_bytes, ".wav");
    insert_live_audio(db, "pcm_commit_fail", live_hash, static_cast<int64_t>(live_bytes.size()));

    bool hook_invoked = false;
    CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &) {
        hook_invoked = true;
        assert(!fs::exists(db_orphan_path));
        assert(!fs::exists(disk_orphan_path));
        assert(list_prune_staging_files(dir).size() == 2);
        throw SQLite::Exception("database or disk is full");
    });

    CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
    auto res = svc.prune_orphans(false);
    assert(hook_invoked);
    assert(!res.has_value());
    assert(res.error().type == ErrorType::DatabaseError);
    assert(res.error().message.find("database or disk is full") != std::string::npos);

    SQLite::Statement asset_cnt(db, "SELECT COUNT(*) FROM Asset WHERE file_hash = ?");
    asset_cnt.bind(1, db_orphan_hash);
    assert(asset_cnt.executeStep() && asset_cnt.getColumn(0).getInt() == 1);
    asset_cnt.reset();

    SQLite::Statement sd_cnt(db, "SELECT COUNT(*) FROM Source_Data WHERE id = 'sd-1'");
    assert(sd_cnt.executeStep() && sd_cnt.getColumn(0).getInt() == 1);
    sd_cnt.reset();

    assert(fs::exists(db_orphan_path) && read_bytes_file(db_orphan_path) == db_orphan_bytes);
    assert(fs::exists(disk_orphan_path) && read_bytes_file(disk_orphan_path) == disk_orphan_bytes);
    assert(fs::exists(live_path) && read_bytes_file(live_path) == live_bytes);
    assert(list_prune_staging_files(dir).empty());

    auto verify = svc.verify_all();
    assert(verify.has_value() && verify->missing == 0 && verify->corrupted == 0);

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_commit_failure_restores_staged_files\n";
}

void test_prune_auto_rollback_reconciles_under_lock_no_overwrite_or_resurrection() {
    // Case A1: mismatched file placed at same path after auto-rollback is neither overwritten nor allowed to drop valid staging
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_repub_mismatch";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "orphan-content-before-auto-rollback";
        const std::string sentinel = "concurrently-written-mismatched-bytes";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            write_bytes_file(cas_path, sentinel);
            throw std::runtime_error("simulated SQLITE_FULL after auto-rollback");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(fs::exists(cas_path) && read_bytes_file(cas_path) == sentinel);
        const auto staged = list_prune_staging_files(dir);
        assert(staged.size() == 1 && read_bytes_file(staged[0]) == orig_bytes);

        // Follow-up stats, dry-run, and Phase 7d must keep the valid staged backup when canonical bytes mismatch SHA-256.
        {
            SQLite::Statement s(real_ctx.get_db(), "DELETE FROM Asset WHERE file_hash = ?");
            s.bind(1, hash);
            s.exec();
        }
        insert_live_audio(real_ctx.get_db(), "pcm_corrupt_canonical", hash, static_cast<int64_t>(orig_bytes.size()));
        CasMaintenanceService followup_svc(real_ctx, dir.string(), db_path);
        auto st_res = followup_svc.get_stats();
        assert(st_res.has_value() && st_res->has_disk_mismatch && st_res->orphaned_count == 0);
        auto dry_res = followup_svc.prune_orphans(true);
        assert(dry_res.has_value() && dry_res->deleted_count == 0 && dry_res->orphans.empty());
        auto run_res = followup_svc.prune_orphans(false);
        assert(run_res.has_value() && run_res->deleted_count == 0 && run_res->freed_bytes == 0);
        assert(run_res->failed_files.size() == 1);
        assert(run_res->failed_files[0].file_hash == hash);
        assert(run_res->failed_files[0].source == "prune_staging");
        assert(run_res->failed_files[0].stage == "restore_staging");
        assert(read_bytes_file(cas_path) == sentinel);
        const auto staged_after_7d = list_prune_staging_files(dir);
        assert(staged_after_7d.size() == 1 && read_bytes_file(staged_after_7d[0]) == orig_bytes);
        fs::remove_all(dir);
    }

    // Case A2: matching SHA-256 file concurrently republished at same path is kept untouched and duplicate staging is removed
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_repub_match";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "orphan-content-before-auto-rollback";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        const fs::path probe_link = dir / "republished_inode_probe";
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            write_bytes_file(cas_path, orig_bytes);
            fs::create_hard_link(cas_path, probe_link);
            throw std::runtime_error("simulated SQLITE_FULL after valid republish");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(fs::exists(cas_path) && read_bytes_file(cas_path) == orig_bytes);
        assert(fs::equivalent(cas_path, probe_link));
        assert(list_prune_staging_files(dir).empty());
        fs::remove_all(dir);
    }

    // Case B: after auto-rollback, a concurrent prune deletes the Asset row -> staged file must NOT be resurrected
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_pruned";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "orphan-deleted-by-concurrent-pruner";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CasMaintenanceService concurrent_svc(real_ctx, dir.string(), db_path);
        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            auto other = concurrent_svc.prune_orphans(false);
            assert(other.has_value() && other->deleted_count == 1);
            throw std::runtime_error("simulated SQLITE_FULL after concurrent prune");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(!fs::exists(cas_path));
        assert(list_prune_staging_files(dir).empty());
        fs::remove_all(dir);
    }

    // Case C: after auto-rollback, same hash is republished under sibling extension .lrc -> .txt must NOT be resurrected
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_sibling_ext";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "lyrics-republished-as-lrc";
        const auto [hash, txt_path] = put_cas_file(dir, orig_bytes, ".txt");
        const fs::path lrc_path = utils::StorageHelper::resolve_cas_path(dir.string(), hash, ".lrc");
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            write_bytes_file(lrc_path, orig_bytes);
            throw std::runtime_error("simulated SQLITE_FULL after sibling republish");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(!fs::exists(txt_path));
        assert(fs::exists(lrc_path) && read_bytes_file(lrc_path) == orig_bytes);
        assert(list_prune_staging_files(dir).empty());
        fs::remove_all(dir);
    }

#ifndef _WIN32
    // Case D: dangling symlink placed at original_path after auto-rollback must NOT be replaced
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_symlink";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "orphan-replaced-by-dangling-symlink";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            fs::create_symlink(dir / "nonexistent_target", cas_path);
            throw std::runtime_error("simulated SQLITE_FULL with dangling symlink");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        std::error_code ec;
        assert(fs::is_symlink(fs::symlink_status(cas_path, ec)) && !ec);
        const auto staged_after_rb = list_prune_staging_files(dir);
        assert(staged_after_rb.size() == 1);
        assert(read_bytes_file(staged_after_rb[0]) == orig_bytes);

        // If the Asset is actively referenced, Phase 7d must also keep the staged copy intact and report restore_staging failure.
        {
            SQLite::Statement s(real_ctx.get_db(), "DELETE FROM Asset WHERE file_hash = ?");
            s.bind(1, hash);
            s.exec();
        }
        insert_live_audio(real_ctx.get_db(), "pcm_dangling_sym", hash, static_cast<int64_t>(orig_bytes.size()));
        CasMaintenanceService recovery_svc(real_ctx, dir.string(), db_path);
        auto rec_res = recovery_svc.prune_orphans(false);
        assert(rec_res.has_value());
        assert(rec_res->deleted_count == 0);
        assert(rec_res->freed_bytes == 0);
        assert(rec_res->failed_files.size() == 1);
        assert(rec_res->failed_files[0].file_hash == hash);
        assert(rec_res->failed_files[0].source == "prune_staging");
        assert(rec_res->failed_files[0].stage == "restore_staging");
        assert(fs::is_symlink(fs::symlink_status(cas_path, ec)) && !ec);
        const auto staged_after_7d = list_prune_staging_files(dir);
        assert(staged_after_7d.size() == 1);
        assert(read_bytes_file(staged_after_7d[0]) == orig_bytes);
        fs::remove_all(dir);
    }
#endif

#ifndef _WIN32
    // Case D2: non-dangling symlink pointing to a regular file (even with matching bytes) must NOT satisfy canonical check
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_live_symlink";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "orphan-replaced-by-non-dangling-symlink";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        const fs::path external_target = dir / "external_target.bin";
        write_bytes_file(external_target, orig_bytes);
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            fs::create_symlink(external_target, cas_path);
            throw std::runtime_error("simulated SQLITE_FULL with non-dangling symlink");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        std::error_code ec;
        assert(fs::is_symlink(fs::symlink_status(cas_path, ec)) && !ec);
        const auto staged_after_rb = list_prune_staging_files(dir);
        assert(staged_after_rb.size() == 1 && read_bytes_file(staged_after_rb[0]) == orig_bytes);

        {
            SQLite::Statement s(real_ctx.get_db(), "DELETE FROM Asset WHERE file_hash = ?");
            s.bind(1, hash);
            s.exec();
        }
        insert_live_audio(real_ctx.get_db(), "pcm_live_sym", hash, static_cast<int64_t>(orig_bytes.size()));
        CasMaintenanceService recovery_svc(real_ctx, dir.string(), db_path);
        auto st_res = recovery_svc.get_stats();
        assert(st_res.has_value() && st_res->orphaned_count == 0);
        auto dry_res = recovery_svc.prune_orphans(true);
        assert(dry_res.has_value() && dry_res->deleted_count == 0 && dry_res->orphans.empty());
        auto rec_res = recovery_svc.prune_orphans(false);
        assert(rec_res.has_value() && rec_res->deleted_count == 0 && rec_res->freed_bytes == 0);
        assert(rec_res->failed_files.size() == 1 && rec_res->failed_files[0].stage == "restore_staging");
        assert(fs::is_symlink(fs::symlink_status(cas_path, ec)) && !ec);
        const auto staged_after_7d = list_prune_staging_files(dir);
        assert(staged_after_7d.size() == 1 && read_bytes_file(staged_after_7d[0]) == orig_bytes);

        // Once a genuine regular file with matching SHA-256 coexists beside the symlink, duplicate staging is reclaimed.
        const fs::path real_sibling = cas_path.parent_path() / (hash + ".wav");
        write_bytes_file(real_sibling, orig_bytes);
        auto cleanup_res = recovery_svc.prune_orphans(false);
        assert(cleanup_res.has_value() && cleanup_res->deleted_count == 1 && cleanup_res->failed_files.empty());
        assert(list_prune_staging_files(dir).empty());
        assert(fs::exists(real_sibling) && read_bytes_file(real_sibling) == orig_bytes);
        fs::remove_all(dir);
    }
#endif

    // Case F1: write lock still held + EEXIST against mismatched regular file preserves both target and staged backup
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_locked_rb_mismatch";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "locked-rollback-valid-staged-bytes";
        const std::string corrupt_bytes = "locked-rollback-external-corrupt";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &) {
            write_bytes_file(cas_path, corrupt_bytes);
            throw SQLite::Exception("database or disk is full");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(fs::exists(cas_path) && read_bytes_file(cas_path) == corrupt_bytes);
        const auto staged = list_prune_staging_files(dir);
        assert(staged.size() == 1 && read_bytes_file(staged[0]) == orig_bytes);
        fs::remove_all(dir);
    }

    // Case F2: write lock still held + EEXIST against identical regular file keeps target inode and removes duplicate staging
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_locked_rb_match";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "locked-rollback-identical-bytes";
        const auto [hash, cas_path] = put_cas_file(dir, orig_bytes, ".txt");
        const fs::path probe_link = dir / "locked_probe_link";
        insert_asset(real_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &) {
            write_bytes_file(cas_path, orig_bytes);
            fs::create_hard_link(cas_path, probe_link);
            throw SQLite::Exception("database or disk is full");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(fs::exists(cas_path) && fs::equivalent(cas_path, probe_link));
        assert(list_prune_staging_files(dir).empty());
        fs::remove_all(dir);
    }

    // Case E: multi-extension db_orphan staged in one failed auto-rollback transaction restores all sibling copies
    {
        const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_auto_rb_multi_ext";
        fs::remove_all(dir);
        fs::create_directories(dir);
        const std::string db_path = (dir / "lyra.db").string();
        SqliteDatabaseContext real_ctx(db_path);

        const std::string orig_bytes = "multi-ext-orphan-bytes";
        const auto [hash, flac_path] = put_cas_file(dir, orig_bytes, ".flac");
        const fs::path wav_path = flac_path.parent_path() / (hash + ".wav");
        write_bytes_file(wav_path, "legacy-sibling-bytes-different-content");
        insert_asset(real_ctx.get_db(), hash, "audio/flac", "audio", static_cast<int64_t>(orig_bytes.size()));

        CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
            inner.reset();
            throw std::runtime_error("simulated SQLITE_FULL with multi-ext orphan");
        });

        CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
        auto res = svc.prune_orphans(false);
        assert(!res.has_value() && res.error().type == ErrorType::DatabaseError);
        assert(fs::exists(flac_path) && read_bytes_file(flac_path) == orig_bytes);
        assert(fs::exists(wav_path) && read_bytes_file(wav_path) == "legacy-sibling-bytes-different-content");
        assert(list_prune_staging_files(dir).empty());
        fs::remove_all(dir);
    }

    std::cout << "[PASS] test_prune_auto_rollback_reconciles_under_lock_no_overwrite_or_resurrection\n";
}

void test_prune_stage_rename_failure_rolls_back_group_savepoint_and_reports() {
#ifndef _WIN32
    if (::geteuid() == 0) {
        std::cout << "[SKIP] test_prune_stage_rename_failure_rolls_back_group_savepoint_and_reports (running as root)\n";
        return;
    }
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_stage_fail_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();

    const auto [pair_bytes, pair_lower] = find_payload_with_alpha_shard("cross-case-savepoint-pair");
    const std::string pair_upper = to_upper_ascii(pair_lower);
    const fs::path lower_path = utils::StorageHelper::resolve_cas_path(dir.string(), pair_lower, ".txt");
    const fs::path upper_path = dir / "objects" / pair_upper.substr(0, 2) / pair_upper.substr(2, 2) / (pair_upper + ".txt");
    assert(lower_path.parent_path() != upper_path.parent_path());
    write_bytes_file(lower_path, pair_bytes);
    write_bytes_file(upper_path, pair_bytes);
    insert_asset(db, pair_lower, "text/plain", "text", static_cast<int64_t>(pair_bytes.size()));
    insert_asset(db, pair_upper, "text/plain", "text", static_cast<int64_t>(pair_bytes.size()));
    {
        SQLite::Statement s(db, "INSERT INTO Source_Data (id, file_hash, source_type, original_path) VALUES ('sd-lower', ?, 'file', '/docs/lower.txt')");
        s.bind(1, pair_lower);
        s.exec();
        s.reset();
        SQLite::Statement s2(db, "INSERT INTO Source_Data (id, file_hash, source_type, original_path) VALUES ('sd-upper', ?, 'file', '/docs/upper.txt')");
        s2.bind(1, pair_upper);
        s2.exec();
        s2.reset();
    }

    const std::string disk_bytes = "readonly-disk-orphan-content";
    const auto [disk_hash, disk_path_obj] = put_cas_file(dir, disk_bytes, ".txt");

    const std::string ok_bytes = "writable-disk-orphan-content";
    const auto [ok_hash, ok_path_obj] = put_cas_file(dir, ok_bytes, ".txt");

    const auto ro_perms = fs::perms::owner_read | fs::perms::owner_exec |
                          fs::perms::group_read | fs::perms::group_exec |
                          fs::perms::others_read | fs::perms::others_exec;
    const auto rw_perms = ro_perms | fs::perms::owner_write;
    fs::permissions(upper_path.parent_path(), ro_perms, fs::perm_options::replace);
    fs::permissions(disk_path_obj.parent_path(), ro_perms, fs::perm_options::replace);

    CasMaintenanceService svc(db_ctx, dir.string(), db_path);
    auto res = svc.prune_orphans(false);

    fs::permissions(upper_path.parent_path(), rw_perms, fs::perm_options::replace);
    fs::permissions(disk_path_obj.parent_path(), rw_perms, fs::perm_options::replace);

    assert(res.has_value());
    assert(res->deleted_count == 1);
    assert(res->orphans.size() == 1 && res->orphans[0].file_hash == ok_hash);
    assert(res->freed_bytes == static_cast<int64_t>(ok_bytes.size()));
    assert(!fs::exists(ok_path_obj));
    assert(fs::exists(lower_path) && read_bytes_file(lower_path) == pair_bytes);
    assert(fs::exists(upper_path) && read_bytes_file(upper_path) == pair_bytes);
    assert(fs::exists(disk_path_obj));
    assert(list_prune_staging_files(dir).empty());
    assert(res->failed_files.size() == 2);

    SQLite::Statement acnt(db, "SELECT COUNT(*) FROM Asset WHERE file_hash IN (?, ?)");
    acnt.bind(1, pair_lower);
    acnt.bind(2, pair_upper);
    assert(acnt.executeStep() && acnt.getColumn(0).getInt() == 2);
    acnt.reset();

    SQLite::Statement scnt(db, "SELECT COUNT(*) FROM Source_Data WHERE id IN ('sd-lower', 'sd-upper')");
    assert(scnt.executeStep() && scnt.getColumn(0).getInt() == 2);
    scnt.reset();

    bool saw_db_fail = false;
    bool saw_disk_fail = false;
    for (const auto &f : res->failed_files) {
        assert(f.stage == "stage_rename" && !f.reason.empty());
        if (f.file_hash == pair_upper) {
            assert(f.source == "db_orphan" && f.path == upper_path.string());
            saw_db_fail = true;
        } else if (f.file_hash == disk_hash) {
            assert(f.source == "disk_untracked" && f.path == disk_path_obj.string());
            saw_disk_fail = true;
        }
    }
    assert(saw_db_fail && saw_disk_fail);

    auto retry = svc.prune_orphans(false);
    assert(retry.has_value());
    assert(retry->deleted_count == 3);
    assert(retry->orphans.size() == 3);
    assert(retry->failed_files.empty());
    assert(retry->freed_bytes == static_cast<int64_t>(pair_bytes.size() * 2 + disk_bytes.size()));
    int db_orphan_retried = 0;
    for (const auto &o : retry->orphans) {
        if (o.file_hash == pair_lower || o.file_hash == pair_upper) {
            assert(o.source == "db_orphan");
            assert(o.source_data.size() == 1);
            db_orphan_retried++;
        }
    }
    assert(db_orphan_retried == 2);

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_stage_rename_failure_rolls_back_group_savepoint_and_reports\n";
#endif
}

void test_prune_post_commit_remove_failure_reported_visible_and_retried() {
#ifndef _WIN32
    if (::geteuid() == 0) {
        std::cout << "[SKIP] test_prune_post_commit_remove_failure_reported_visible_and_retried (running as root)\n";
        return;
    }
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_post_commit_fail_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext real_ctx(db_path);
    const std::string db_bytes = "post-commit-remove-fail-db-orphan";
    const auto [db_hash, db_path_obj] = put_cas_file(dir, db_bytes, ".txt");
    insert_asset(real_ctx.get_db(), db_hash, "text/plain", "text", static_cast<int64_t>(db_bytes.size()));

    const std::string disk_bytes = "post-commit-remove-fail-disk-orphan";
    const auto [disk_hash, disk_path_obj] = put_cas_file(dir, disk_bytes, ".txt");
    const int64_t expected_total = static_cast<int64_t>(db_bytes.size() + disk_bytes.size());

    const auto ro_perms = fs::perms::owner_read | fs::perms::owner_exec |
                          fs::perms::group_read | fs::perms::group_exec |
                          fs::perms::others_read | fs::perms::others_exec;
    const auto rw_perms = ro_perms | fs::perms::owner_write;

    bool lock_applied = false;
    CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &inner) {
        inner->commit();
        if (!lock_applied) {
            lock_applied = true;
            fs::permissions(db_path_obj.parent_path(), ro_perms, fs::perm_options::replace);
            fs::permissions(disk_path_obj.parent_path(), ro_perms, fs::perm_options::replace);
        }
    });

    CasMaintenanceService svc(hook_ctx, dir.string(), db_path);
    auto res = svc.prune_orphans(false);

    assert(lock_applied);
    assert(res.has_value());
    assert(res->deleted_count == 0 && res->orphans.empty() && res->freed_bytes == 0);
    assert(!fs::exists(db_path_obj) && !fs::exists(disk_path_obj));
    assert(res->failed_files.size() == 2);
    for (const auto &f : res->failed_files) {
        assert(f.stage == "remove" && !f.reason.empty());
        assert(fs::exists(f.path));
        assert(fs::path(f.path).filename().string().rfind(".tmp_prune_", 0) == 0);
        assert((f.file_hash == db_hash && f.source == "db_orphan") ||
               (f.file_hash == disk_hash && f.source == "disk_untracked"));
    }

    CasMaintenanceService plain_svc(real_ctx, dir.string(), db_path);
    auto stats = plain_svc.get_stats();
    assert(stats.has_value());
    assert(stats->disk_objects == 2);
    assert(stats->disk_bytes == expected_total);
    assert(stats->has_disk_mismatch);
    assert(stats->orphaned_count == 2);
    assert(stats->orphaned_bytes == expected_total);

    auto verify = plain_svc.verify_all();
    assert(verify.has_value());
    assert(verify->untracked == 2);
    assert(verify->mismatches.size() == 2);

    auto dry = plain_svc.prune_orphans(true);
    assert(dry.has_value());
    assert(dry->deleted_count == 2);
    assert(dry->freed_bytes == expected_total);
    assert(dry->orphans.size() == 2);
    assert(dry->failed_files.empty());
    for (const auto &o : dry->orphans) {
        assert(o.source == "prune_staging");
    }

    fs::permissions(db_path_obj.parent_path(), rw_perms, fs::perm_options::replace);
    fs::permissions(disk_path_obj.parent_path(), rw_perms, fs::perm_options::replace);

    auto retry = plain_svc.prune_orphans(false);
    assert(retry.has_value());
    assert(retry->failed_files.empty());
    assert(retry->deleted_count == 2);
    assert(retry->orphans.size() == 2);
    assert(retry->orphans[0].source == "prune_staging");
    assert(retry->freed_bytes == expected_total);
    assert(list_prune_staging_files(dir).empty());
    assert(!fs::exists(db_path_obj.parent_path()));
    assert(!fs::exists(disk_path_obj.parent_path()));

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_post_commit_remove_failure_reported_visible_and_retried\n";
#endif
}

void test_prune_reconciles_abandoned_staging_safely() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_reconcile_staging_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();

    // A: live Asset missing canonical, two staged extensions (.flac and .wav) -> restore .flac only, remove .wav duplicate
    const std::string bytes_a = "referenced-asset-a-two-staged-extensions";
    const std::string hash_a = utils::Sha256::hash_string(bytes_a);
    const fs::path canon_a_flac = utils::StorageHelper::resolve_cas_path(dir.string(), hash_a, ".flac");
    const fs::path canon_a_wav = utils::StorageHelper::resolve_cas_path(dir.string(), hash_a, ".wav");
    const fs::path staged_a_flac = canon_a_flac.parent_path() / (".tmp_prune_11111111-2222-4333-8444-555555555551_" + hash_a + ".flac");
    const fs::path staged_a_wav = canon_a_wav.parent_path() / (".tmp_prune_11111111-2222-4333-8444-555555555552_" + hash_a + ".wav");
    write_bytes_file(staged_a_flac, bytes_a);
    write_bytes_file(staged_a_wav, bytes_a);
    insert_live_audio(db, "pcm_rec_a", hash_a, static_cast<int64_t>(bytes_a.size()));

    // B: live Asset already exists as .lrc, stale staging is sibling .txt -> keep .lrc only, delete stale .txt staging
    const std::string bytes_b = "referenced-asset-b-sibling-extension-lrc";
    const auto [hash_b, canon_b_lrc] = put_cas_file(dir, bytes_b, ".lrc");
    const fs::path canon_b_txt = utils::StorageHelper::resolve_cas_path(dir.string(), hash_b, ".txt");
    const fs::path staged_b_txt = canon_b_lrc.parent_path() / (".tmp_prune_11111111-2222-4333-8444-555555555553_" + hash_b + ".txt");
    write_bytes_file(staged_b_txt, bytes_b);
    insert_live_audio(db, "pcm_rec_b", hash_b, static_cast<int64_t>(bytes_b.size()));

    // C: only lowercase Asset exists, uppercase staging sits in uppercase shard -> remove uppercase staging
    const auto [bytes_c, hash_c_lower] = find_payload_with_alpha_shard("referenced-asset-c-case-strict");
    const std::string hash_c_upper = to_upper_ascii(hash_c_lower);
    const fs::path canon_c_lower = utils::StorageHelper::resolve_cas_path(dir.string(), hash_c_lower, ".flac");
    const fs::path canon_c_upper = dir / "objects" / hash_c_upper.substr(0, 2) / hash_c_upper.substr(2, 2) / (hash_c_upper + ".flac");
    const fs::path staged_c_upper = canon_c_upper.parent_path() / (".tmp_prune_11111111-2222-4333-8444-555555555554_" + hash_c_upper + ".flac");
    write_bytes_file(canon_c_lower, bytes_c);
    write_bytes_file(staged_c_upper, bytes_c);
    insert_live_audio(db, "pcm_rec_c", hash_c_lower, static_cast<int64_t>(bytes_c.size()));

    // D: live Asset missing canonical, staged bytes corrupted -> keep staged, do NOT restore, report restore_staging failure
    const std::string bytes_d = "referenced-asset-d-expected-bytes";
    const std::string hash_d = utils::Sha256::hash_string(bytes_d);
    const fs::path canon_d = utils::StorageHelper::resolve_cas_path(dir.string(), hash_d, ".wav");
    const fs::path staged_d = canon_d.parent_path() / (".tmp_prune_11111111-2222-4333-8444-555555555555_" + hash_d + ".wav");
    write_bytes_file(staged_d, "corrupted-bytes-do-not-promote");
    insert_live_audio(db, "pcm_rec_d", hash_d, static_cast<int64_t>(bytes_d.size()));

    // E: untracked committed staging file -> removed selectively
    const std::string bytes_e = "committed-orphan-e-abandoned-staging";
    const std::string hash_e = utils::Sha256::hash_string(bytes_e);
    const fs::path staged_e = utils::StorageHelper::resolve_cas_dir(dir.string(), hash_e) /
                              (".tmp_prune_11111111-2222-4333-8444-555555555556_" + hash_e + ".flac");
    write_bytes_file(staged_e, bytes_e);

    // F: unrelated StorageHelper staging temp file -> never touched
    const fs::path foreign_tmp = dir / "objects" / "ab" / "cd" / ".tmp_11111111-2222-4333-8444-555555555557";
    write_bytes_file(foreign_tmp, "in-flight-upload-staging");

    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    auto empty_sel = svc.prune_orphans(false, std::vector<std::string>{});
    assert(empty_sel.has_value() && empty_sel->deleted_count == 0 && empty_sel->freed_bytes == 0 && empty_sel->failed_files.empty());
    assert(fs::exists(staged_e));

    auto sel_e = svc.prune_orphans(false, std::vector<std::string>{hash_e});
    assert(sel_e.has_value() && sel_e->deleted_count == 1 && sel_e->orphans.size() == 1);
    assert(sel_e->orphans[0].source == "prune_staging" && sel_e->orphans[0].file_hash == hash_e);
    assert(sel_e->freed_bytes == static_cast<int64_t>(bytes_e.size()));
    assert(sel_e->failed_files.empty());
    assert(!fs::exists(staged_e));
    assert(fs::exists(staged_a_flac) && fs::exists(staged_b_txt) && fs::exists(staged_c_upper) && fs::exists(staged_d));

    auto dry = svc.prune_orphans(true);
    assert(dry.has_value());
    assert(dry->deleted_count == 3);
    assert(dry->freed_bytes == static_cast<int64_t>(bytes_a.size() + bytes_b.size() + bytes_c.size()));
    assert(fs::exists(staged_a_flac) && fs::exists(staged_a_wav) && fs::exists(staged_b_txt) && fs::exists(staged_c_upper) && fs::exists(staged_d));

    auto full = svc.prune_orphans(false);
    assert(full.has_value());
    assert(full->deleted_count == 3);
    assert(full->orphans.size() == 3);
    assert(full->freed_bytes == static_cast<int64_t>(bytes_a.size() + bytes_b.size() + bytes_c.size()));
    assert(fs::exists(canon_a_flac) && read_bytes_file(canon_a_flac) == bytes_a);
    assert(!fs::exists(canon_a_wav) && !fs::exists(staged_a_flac) && !fs::exists(staged_a_wav));
    assert(fs::exists(canon_b_lrc) && read_bytes_file(canon_b_lrc) == bytes_b);
    assert(!fs::exists(canon_b_txt) && !fs::exists(staged_b_txt));
    assert(fs::exists(canon_c_lower) && !fs::exists(canon_c_upper) && !fs::exists(staged_c_upper));
    assert(!fs::exists(canon_d) && fs::exists(staged_d));
    assert(full->failed_files.size() == 1);
    assert(full->failed_files[0].file_hash == hash_d);
    assert(full->failed_files[0].source == "prune_staging");
    assert(full->failed_files[0].stage == "restore_staging");
    assert(full->failed_files[0].reason.find("SHA-256 mismatch") != std::string::npos);
    assert(fs::exists(foreign_tmp));

    fs::remove_all(dir);
#ifndef _WIN32
    // Case G: db_orphan whose only disk copy is an abandoned staging file failing Phase 8 cleanup
    //         must NOT simultaneously appear in result.orphans / deleted_count.
    if (::geteuid() != 0) {
        const fs::path dir_g = fs::temp_directory_path() / "lyra_cas_maint_cleanup_staging_fail";
        fs::remove_all(dir_g);
        fs::create_directories(dir_g);
        const std::string db_path_g = (dir_g / "lyra.db").string();
        SqliteDatabaseContext real_ctx_g(db_path_g);

        const std::string payload = "db-orphan-only-in-abandoned-staging";
        const std::string hash = utils::Sha256::hash_string(payload);
        const fs::path shard = utils::StorageHelper::resolve_cas_dir(dir_g.string(), hash);
        const fs::path staged = shard / (".tmp_prune_99999999-8888-4777-8666-555555555555_" + hash + ".txt");
        write_bytes_file(staged, payload);
        insert_asset(real_ctx_g.get_db(), hash, "text/plain", "text", static_cast<int64_t>(payload.size()));

        CommitHookDatabaseContext hook_ctx_g(real_ctx_g, [&](std::unique_ptr<ITransaction> &inner) {
            inner->commit();
            fs::permissions(shard, fs::perms::owner_read | fs::perms::owner_exec, fs::perm_options::replace);
        });

        CasMaintenanceService svc_g(hook_ctx_g, dir_g.string(), db_path_g);
        auto res_g = svc_g.prune_orphans(false);
        fs::permissions(shard, fs::perms::owner_all, fs::perm_options::replace);
        assert(res_g.has_value());
        assert(res_g->deleted_count == 0);
        assert(res_g->orphans.empty());
        assert(res_g->failed_files.size() == 1);
        assert(res_g->failed_files[0].file_hash == hash);
        assert(res_g->failed_files[0].source == "prune_staging");
        assert(res_g->failed_files[0].stage == "cleanup_staging");
        assert(fs::exists(staged));
        fs::remove_all(dir_g);
    }
#endif

    std::cout << "[PASS] test_prune_reconciles_abandoned_staging_safely\n";
}

void test_prune_long_filename_and_unmapped_bare_staging_guard() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_long_name_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext real_ctx(db_path);
    auto &db = real_ctx.get_db();

    // 193-byte canonical filename -> staged name is 241 bytes and retains full original filename suffix.
    const std::string long_ext = "." + std::string(128, 'a');
    const std::string long_bytes = "long-extension-orphan-content";
    const std::string long_hash = utils::Sha256::hash_string(long_bytes);
    const fs::path long_path = utils::StorageHelper::resolve_cas_dir(dir.string(), long_hash) / (long_hash + long_ext);
    write_bytes_file(long_path, long_bytes);
    assert(long_path.filename().string().size() == 193);
    insert_asset(db, long_hash, "application/octet-stream", "other", static_cast<int64_t>(long_bytes.size()));

    CommitHookDatabaseContext hook_ctx(real_ctx, [&](std::unique_ptr<ITransaction> &) {
        const auto staged = list_prune_staging_files(dir);
        assert(staged.size() == 1);
        const std::string sname = staged[0].filename().string();
        assert(sname.size() == 48 + 193);
        assert(sname.substr(48) == long_path.filename().string());
        throw SQLite::Exception("database or disk is full");
    });

    CasMaintenanceService hook_svc(hook_ctx, dir.string(), db_path);
    auto fail_res = hook_svc.prune_orphans(false);
    assert(!fail_res.has_value() && fail_res.error().type == ErrorType::DatabaseError);
    assert(fs::exists(long_path) && read_bytes_file(long_path) == long_bytes);

    // Pre-existing unmapped bare .tmp_prune_<uuid> matching a tracked Asset missing its canonical file MUST NOT be deleted.
    const std::string protected_bytes = "unmapped-bare-staging-matches-live-asset";
    const std::string protected_hash = utils::Sha256::hash_string(protected_bytes);
    const fs::path bare_protected =
        utils::StorageHelper::resolve_cas_dir(dir.string(), protected_hash) /
        ".tmp_prune_22222222-3333-4444-8555-666666666661";
    write_bytes_file(bare_protected, protected_bytes);
    insert_live_audio(db, "pcm_bare_prot", protected_hash, static_cast<int64_t>(protected_bytes.size()));

    // Pre-existing unmapped bare .tmp_prune_<uuid> NOT matching any missing tracked Asset is safely cleaned up.
    const std::string stray_bytes = "unmapped-bare-staging-stray-orphan";
    const fs::path bare_stray = dir / "objects" / "00" / "11" / ".tmp_prune_22222222-3333-4444-8555-666666666662";
    write_bytes_file(bare_stray, stray_bytes);

    CasMaintenanceService svc(real_ctx, dir.string(), db_path);
    // Selective dry-run and delete by filename emitted for hashless prune_staging entries
    const std::string stray_name = bare_stray.filename().string();
    auto dry_sel = svc.prune_orphans(true, std::vector<std::string>{stray_name});
    assert(dry_sel.has_value());
    assert(dry_sel->orphans.size() == 1);
    assert(dry_sel->orphans[0].file_hash == stray_name);
    assert(dry_sel->orphans[0].source == "prune_staging");

    auto sel_res = svc.prune_orphans(false, std::vector<std::string>{stray_name});
    assert(sel_res.has_value());
    assert(sel_res->deleted_count == 1);
    assert(sel_res->orphans.size() == 1 && sel_res->orphans[0].file_hash == stray_name);
    assert(sel_res->failed_files.empty());
    assert(!fs::exists(bare_stray));
    assert(fs::exists(long_path));
    assert(fs::exists(bare_protected));

    auto res = svc.prune_orphans(false);
    assert(res.has_value());
    assert(!fs::exists(long_path));
    assert(fs::exists(bare_protected));
    assert(res->failed_files.size() == 1);
    assert(res->failed_files[0].file_hash == bare_protected.filename().string());
    assert(res->failed_files[0].source == "prune_staging");
    assert(res->failed_files[0].stage == "cleanup_staging");
    assert(res->failed_files[0].path == bare_protected.string());

    // Placing a corrupted canonical file for protected_hash must STILL keep the valid bare staging backup.
    const fs::path corrupt_canonical =
        utils::StorageHelper::resolve_cas_dir(dir.string(), protected_hash) / (protected_hash + ".wav");
    write_bytes_file(corrupt_canonical, "corrupted-canonical-payload");
    auto st_corrupt = svc.get_stats();
    assert(st_corrupt.has_value() && st_corrupt->orphaned_count == 0);
    auto dry_corrupt = svc.prune_orphans(true);
    assert(dry_corrupt.has_value() && dry_corrupt->deleted_count == 0);
    auto res_corrupt = svc.prune_orphans(false);
    assert(res_corrupt.has_value() && res_corrupt->deleted_count == 0);
    assert(fs::exists(bare_protected));
    assert(res_corrupt->failed_files.size() == 1 && res_corrupt->failed_files[0].stage == "cleanup_staging");
    fs::remove(corrupt_canonical);

#ifndef _WIN32
    // Placing a non-dangling symlink pointing to matching bytes must ALSO keep the valid bare staging backup.
    const fs::path sym_target = dir / "bare_sym_target.wav";
    write_bytes_file(sym_target, protected_bytes);
    fs::create_symlink(sym_target, corrupt_canonical);
    auto res_sym = svc.prune_orphans(false);
    assert(res_sym.has_value() && res_sym->deleted_count == 0);
    assert(fs::exists(bare_protected));
    assert(res_sym->failed_files.size() == 1 && res_sym->failed_files[0].stage == "cleanup_staging");
    fs::remove(corrupt_canonical);
#endif

    // Replacing canonical with genuine matching bytes allows bare staging cleanup to succeed.
    write_bytes_file(corrupt_canonical, protected_bytes);
    auto res_valid = svc.prune_orphans(false);
    assert(res_valid.has_value() && res_valid->deleted_count == 1 && res_valid->failed_files.empty());
    assert(!fs::exists(bare_protected));

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_long_filename_and_unmapped_bare_staging_guard\n";
}

void test_prune_rejects_nested_outer_transaction() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_nested_tx_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    CasMaintenanceService svc(db_ctx, dir.string(), db_path);

    {
        auto outer_tx = db_ctx.begin_transaction();
        auto empty_res = svc.prune_orphans(false);
        assert(!empty_res.has_value());
        assert(empty_res.error().type == ErrorType::Conflict);

        auto empty_filter_res = svc.prune_orphans(false, std::vector<std::string>{});
        assert(!empty_filter_res.has_value());
        assert(empty_filter_res.error().type == ErrorType::Conflict);

        auto dry_res = svc.prune_orphans(true);
        assert(dry_res.has_value());
    }

    const std::string payload = "orphan-inside-outer-tx";
    const auto [hash, cas_path] = put_cas_file(dir, payload, ".txt");
    insert_asset(db_ctx.get_db(), hash, "text/plain", "text", static_cast<int64_t>(payload.size()));
    {
        auto outer_tx = db_ctx.begin_transaction();
        auto res = svc.prune_orphans(false);
        assert(!res.has_value());
        assert(res.error().type == ErrorType::Conflict);
        assert(fs::exists(cas_path));
        assert(list_prune_staging_files(dir).empty());
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_rejects_nested_outer_transaction\n";
}

void test_prune_entity_gc_filter_parity() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_gc_filter_parity_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();

    const std::string bytes1 = "slice8-parity-blob-one";
    const std::string bytes2 = "slice8-parity-blob-two";
    const auto [f1, p1] = put_cas_file(dir, bytes1, ".flac");
    const auto [f2, p2] = put_cas_file(dir, bytes2, ".flac");
    insert_asset(db, f1, "audio/flac", "audio", static_cast<int64_t>(bytes1.size()));
    insert_asset(db, f2, "audio/flac", "audio", static_cast<int64_t>(bytes2.size()));
    db.exec("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('pcm_zero', NULL), ('pcm_1', NULL), ('pcm_2', NULL);");
    {
        SQLite::Statement s(db, "INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)");
        s.bind(1, "pcm_1");
        s.bind(2, f1);
        s.exec();
        s.reset();
        s.clearBindings();
        s.bind(1, "pcm_2");
        s.bind(2, f2);
        s.exec();
        s.reset();
    }

    CasMaintenanceService svc(db_ctx, dir.string(), db_path);
    CasPruneOptions opts;
    opts.prune_unreferenced_audio = true;

    // Explicit empty file_hashes touches zero blobs while surfacing zero-blob unreferenced audio.
    const std::vector<std::string> empty_filter{};
    auto dry_empty = svc.prune_orphans(true, empty_filter, opts);
    assert(dry_empty.has_value());
    assert(dry_empty->deleted_count == 0);
    assert(dry_empty->orphans.empty());
    assert(dry_empty->pruned_audio_count == 1);
    assert(dry_empty->pruned_audio_hashes == (std::vector<std::string>{"pcm_zero"}));

    // Non-empty subset admits matching blob-backed audio AND zero-blob audio without touching unselected f2 / pcm_2.
    const std::vector<std::string> subset_filter{f1};
    auto dry_sub = svc.prune_orphans(true, subset_filter, opts);
    assert(dry_sub.has_value());
    assert(dry_sub->deleted_count == 1);
    assert(dry_sub->orphans.size() == 1 && dry_sub->orphans[0].file_hash == f1);
    assert(dry_sub->pruned_audio_count == 2);
    assert(dry_sub->pruned_audio_hashes == (std::vector<std::string>{"pcm_1", "pcm_zero"}));

    auto live_sub = svc.prune_orphans(false, subset_filter, opts);
    assert(live_sub.has_value());
    assert(live_sub->deleted_count == dry_sub->deleted_count);
    assert(live_sub->pruned_audio_count == dry_sub->pruned_audio_count);
    assert(live_sub->pruned_audio_hashes == dry_sub->pruned_audio_hashes);
    assert(!fs::exists(p1));
    assert(fs::exists(p2));

    // Live run with explicit empty file_hashes prunes only zero-blob audio and leaves f2 / pcm_2 intact.
    db.exec("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('pcm_zero2', NULL);");
    auto live_empty = svc.prune_orphans(false, empty_filter, opts);
    assert(live_empty.has_value());
    assert(live_empty->deleted_count == 0);
    assert(live_empty->pruned_audio_hashes == (std::vector<std::string>{"pcm_zero2"}));
    assert(fs::exists(p2));

    {
        SQLite::Statement q(db, "SELECT COUNT(*) FROM Audio WHERE pcm_hash = 'pcm_2'");
        assert(q.executeStep() && q.getColumn(0).getInt() == 1);
    }

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_entity_gc_filter_parity\n";
}

void test_prune_entity_gc_fixed_point_blocked_closure() {
#ifndef _WIN32
    if (::geteuid() == 0) {
        std::cout << "[SKIP] test_prune_entity_gc_fixed_point_blocked_closure (running as root)\n";
        return;
    }
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_gc_fixed_point_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();

    struct ShardFile {
        std::string hash;
        fs::path path;
        int64_t size = 0;
    };
    std::vector<fs::path> used_dirs;
    auto put_distinct_shard = [&](const std::string &seed, const std::string &ext) -> ShardFile {
        for (int i = 0; i < 10000; ++i) {
            const std::string payload = seed + "-" + std::to_string(i);
            const std::string h = utils::Sha256::hash_string(payload);
            const fs::path target = utils::StorageHelper::resolve_cas_path(dir.string(), h, ext);
            const fs::path shard = target.parent_path();
            if (std::find(used_dirs.begin(), used_dirs.end(), shard) == used_dirs.end()) {
                used_dirs.push_back(shard);
                write_bytes_file(target, payload);
                return ShardFile{h, target, static_cast<int64_t>(payload.size())};
            }
        }
        assert(false && "Failed to find distinct CAS shard directory");
        return ShardFile{};
    };

    const auto [f_root, p_root, sz_root] = put_distinct_shard("fp-root", ".flac");
    const auto [f_child, p_child, sz_child] = put_distinct_shard("fp-child", ".flac");
    const auto [f_sib2, p_sib2, sz_sib2] = put_distinct_shard("fp-sib2", ".flac");
    const auto [f_ok, p_ok, sz_ok] = put_distinct_shard("fp-ok", ".flac");

    insert_asset(db, f_root, "audio/flac", "audio", sz_root);
    insert_asset(db, f_child, "audio/flac", "audio", sz_child);
    insert_asset(db, f_sib2, "audio/flac", "audio", sz_sib2);
    insert_asset(db, f_ok, "audio/flac", "audio", sz_ok);

    db.exec(
        "INSERT INTO Audio (pcm_hash, parent_hash) VALUES "
        "('pcm_root', NULL), ('pcm_child', 'pcm_root'), ('pcm_sibling', NULL), ('pcm_ok', NULL);");
    auto link_audio = [&](const std::string &pcm, const std::string &fh) {
        SQLite::Statement s(db, "INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)");
        s.bind(1, pcm);
        s.bind(2, fh);
        s.exec();
        s.reset();
    };
    link_audio("pcm_root", f_root);
    link_audio("pcm_child", f_child);
    link_audio("pcm_sibling", f_root);
    link_audio("pcm_sibling", f_sib2);
    link_audio("pcm_ok", f_ok);
    {
        SQLite::Statement s(db, "INSERT INTO Image (image_hash, file_hash) VALUES ('img_on_root', ?)");
        s.bind(1, f_root);
        s.exec();
        s.reset();
    }

    const auto ro_perms = fs::perms::owner_read | fs::perms::owner_exec |
                          fs::perms::group_read | fs::perms::group_exec |
                          fs::perms::others_read | fs::perms::others_exec;
    const auto rw_perms = ro_perms | fs::perms::owner_write;
    fs::permissions(p_child.parent_path(), ro_perms, fs::perm_options::replace);

    CasMaintenanceService svc(db_ctx, dir.string(), db_path);
    CasPruneOptions opts;
    opts.prune_unreferenced_audio = true;
    opts.prune_unreferenced_images = true;
    const std::vector<std::string> requested{f_root, f_child, f_sib2, f_ok};
    auto res = svc.prune_orphans(false, requested, opts);

    fs::permissions(p_child.parent_path(), rw_perms, fs::perm_options::replace);

    assert(res.has_value());
    assert(!res->failed_files.empty());
    assert(res->pruned_audio_hashes == (std::vector<std::string>{"pcm_ok"}));
    assert(res->pruned_image_count == 0);
    assert(fs::exists(p_child));
    assert(fs::exists(p_root));
    assert(fs::exists(p_sib2));
    assert(!fs::exists(p_ok));

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_entity_gc_fixed_point_blocked_closure\n";
#else
    std::cout << "[SKIP] test_prune_entity_gc_fixed_point_blocked_closure (Windows)\n";
#endif
}

void test_prune_result_to_json_sanitizes_entity_hashes() {
    CasPruneOrphansResult r;
    r.dry_run = true;
    r.pruned_audio_count = 1;
    r.pruned_image_count = 1;
    r.pruned_text_count = 1;
    const char bad_byte = static_cast<char>(0xFF);
    r.pruned_audio_hashes.push_back(std::string("aud_") + bad_byte + "_bad");
    r.pruned_image_hashes.push_back(std::string("img_") + bad_byte + "_bad");
    r.pruned_text_hashes.push_back(std::string("txt_") + bad_byte + "_bad");

    const json j = CasMaintenanceService::to_json(r);
    const std::string dumped = j.dump();
    assert(!dumped.empty());
    for (const char *field : {"pruned_audio_hashes", "pruned_image_hashes", "pruned_text_hashes"}) {
        assert(j[field].is_array() && j[field].size() == 1);
        const std::string val = j[field][0].get<std::string>();
        assert(val.find(bad_byte) == std::string::npos);
    }
    std::cout << "[PASS] test_prune_result_to_json_sanitizes_entity_hashes\n";
}

void test_prune_entity_gc_pinned_shared_asset_parity() {
    const fs::path dir = fs::temp_directory_path() / "lyra_cas_maint_gc_pinned_shared_test";
    fs::remove_all(dir);
    fs::create_directories(dir);
    const std::string db_path = (dir / "lyra.db").string();

    SqliteDatabaseContext db_ctx(db_path);
    auto &db = db_ctx.get_db();
    db.exec("PRAGMA foreign_keys = ON;");

    const auto [h_pinned_img, p_pinned_img] = put_cas_file(dir, "pinned-shared-img", ".png");
    const auto [h_pinned_disabled, p_pinned_disabled] = put_cas_file(dir, "pinned-disabled-txt", ".txt");
    const auto [h_pinned_parent, p_pinned_parent] = put_cas_file(dir, "pinned-audio-parent", ".flac");
    const auto [h_unpinned, p_unpinned] = put_cas_file(dir, "unpinned-shared-img", ".png");

    insert_asset(db, h_pinned_img, "image/png", "image", 17);
    insert_asset(db, h_pinned_disabled, "text/plain", "text", 19);
    insert_asset(db, h_pinned_parent, "audio/flac", "audio", 19);
    insert_asset(db, h_unpinned, "image/png", "image", 19);

    auto exec_bind2 = [&](const char *sql, const std::string &a, const std::string &b) {
        SQLite::Statement s(db, sql);
        s.bind(1, a);
        s.bind(2, b);
        s.exec();
        s.reset();
    };

    // 1. Pinned via Entity_Images-linked sibling Image.
    db.exec("INSERT INTO Entity (id, entity_type) VALUES ('ent-live', 'album');");
    exec_bind2("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", "img_live", h_pinned_img);
    exec_bind2("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", "img_dead_shared", h_pinned_img);
    db.exec("INSERT INTO Entity_Images (entity_id, image_hash, role) VALUES ('ent-live', 'img_live', 'front');");

    // 2. Pinned via disabled entity-GC class (prune_unreferenced_texts = false).
    exec_bind2("INSERT INTO Text (text_hash, file_hash, format) VALUES (?, ?, 'txt')", "txt_disabled", h_pinned_disabled);
    exec_bind2("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", "img_dead_cross", h_pinned_disabled);

    // 3. Pinned via parent_hash upward closure of a Track-referenced child Audio.
    db.exec(
        "INSERT INTO Audio (pcm_hash, parent_hash) VALUES "
        "('pcm_live_root', NULL), ('pcm_live_child', 'pcm_live_root'), ('pcm_dead_shared', NULL);");
    db.exec("INSERT INTO Entity (id, entity_type) VALUES ('00000000-0000-4000-8000-000000000101', 'track');");
    db.exec("INSERT INTO Track (id, title, pcm_hash) VALUES ('00000000-0000-4000-8000-000000000101', 'Live', 'pcm_live_child');");
    exec_bind2("INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)", "pcm_live_root", h_pinned_parent);
    exec_bind2("INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)", "pcm_dead_shared", h_pinned_parent);

    // 4. Control: two unreferenced Images sharing an unpinned Asset must NOT be pruned under empty file_hashes.
    exec_bind2("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", "img_unpinned_a", h_unpinned);
    exec_bind2("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", "img_unpinned_b", h_unpinned);

    CasMaintenanceService svc(db_ctx, dir.string(), db_path);
    CasPruneOptions opts;
    opts.prune_unreferenced_audio = true;
    opts.prune_unreferenced_images = true;
    opts.prune_unreferenced_texts = false;

    auto dry_all = svc.prune_orphans(true, std::nullopt, opts);
    assert(dry_all.has_value());
    assert(dry_all->orphans.size() == 1 && dry_all->orphans[0].file_hash == h_unpinned);
    assert(dry_all->pruned_audio_hashes == (std::vector<std::string>{"pcm_dead_shared"}));
    assert(dry_all->pruned_image_hashes ==
           (std::vector<std::string>{"img_dead_cross", "img_dead_shared", "img_unpinned_a", "img_unpinned_b"}));
    assert(dry_all->pruned_text_count == 0);

    const std::vector<std::string> empty_filter{};
    auto dry_empty = svc.prune_orphans(true, empty_filter, opts);
    assert(dry_empty.has_value());
    assert(dry_empty->deleted_count == 0);
    assert(dry_empty->orphans.empty());
    assert(dry_empty->pruned_audio_hashes == (std::vector<std::string>{"pcm_dead_shared"}));
    assert(dry_empty->pruned_image_hashes == (std::vector<std::string>{"img_dead_cross", "img_dead_shared"}));
    assert(dry_empty->pruned_text_count == 0);

    auto live_empty = svc.prune_orphans(false, empty_filter, opts);
    assert(live_empty.has_value());
    assert(live_empty->deleted_count == 0);
    assert(live_empty->pruned_audio_hashes == dry_empty->pruned_audio_hashes);
    assert(live_empty->pruned_image_hashes == dry_empty->pruned_image_hashes);
    assert(fs::exists(p_pinned_img));
    assert(fs::exists(p_pinned_disabled));
    assert(fs::exists(p_pinned_parent));
    assert(fs::exists(p_unpinned));

    auto count_rows = [&](const char *sql) -> int {
        SQLite::Statement q(db, sql);
        assert(q.executeStep());
        const int n = q.getColumn(0).getInt();
        q.reset();
        return n;
    };
    assert(count_rows("SELECT COUNT(*) FROM Asset") == 4);
    assert(count_rows("SELECT COUNT(*) FROM Image WHERE image_hash IN ('img_live', 'img_unpinned_a', 'img_unpinned_b')") == 3);
    assert(count_rows("SELECT COUNT(*) FROM Image WHERE image_hash IN ('img_dead_shared', 'img_dead_cross')") == 0);
    assert(count_rows("SELECT COUNT(*) FROM Text WHERE text_hash = 'txt_disabled'") == 1);
    assert(count_rows("SELECT COUNT(*) FROM Audio WHERE pcm_hash IN ('pcm_live_root', 'pcm_live_child')") == 2);
    assert(count_rows("SELECT COUNT(*) FROM Audio WHERE pcm_hash = 'pcm_dead_shared'") == 0);

    const std::vector<std::string> unpinned_filter{h_unpinned};
    auto live_unpinned = svc.prune_orphans(false, unpinned_filter, opts);
    assert(live_unpinned.has_value());
    assert(live_unpinned->deleted_count == 1);
    assert(live_unpinned->pruned_image_hashes == (std::vector<std::string>{"img_unpinned_a", "img_unpinned_b"}));
    assert(!fs::exists(p_unpinned));
    assert(fs::exists(p_pinned_img));
    assert(fs::exists(p_pinned_disabled));
    assert(fs::exists(p_pinned_parent));

    fs::remove_all(dir);
    std::cout << "[PASS] test_prune_entity_gc_pinned_shared_asset_parity\n";
}

} // namespace

int main() {
    test_empty_storage();
    test_stats_verify_prune_and_waveforms();
    test_case_sensitivity_and_no_double_counting();
    test_verify_all_canonical_shard_and_case();
    test_filesystem_errors_not_swallowed();
    test_symmetric_drift_and_non_utf8_filename();
    test_concurrent_prune_and_text_save_no_data_loss();
    test_prune_commit_failure_restores_staged_files();
    test_prune_auto_rollback_reconciles_under_lock_no_overwrite_or_resurrection();
    test_prune_stage_rename_failure_rolls_back_group_savepoint_and_reports();
    test_prune_post_commit_remove_failure_reported_visible_and_retried();
    test_prune_reconciles_abandoned_staging_safely();
    test_prune_long_filename_and_unmapped_bare_staging_guard();
    test_prune_rejects_nested_outer_transaction();
    test_prune_entity_gc_filter_parity();
    test_prune_entity_gc_fixed_point_blocked_closure();
    test_prune_result_to_json_sanitizes_entity_hashes();
    test_prune_entity_gc_pinned_shared_asset_parity();
    std::cout << "All CasMaintenanceService tests passed!\n";
    return 0;
}
