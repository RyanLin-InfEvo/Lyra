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
#include <iostream>
#include <string>
#include <thread>
#include <vector>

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

    fs::remove_all(dir);
    std::cout << "[PASS] test_concurrent_prune_and_text_save_no_data_loss\n";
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
    std::cout << "All CasMaintenanceService tests passed!\n";
    return 0;
}
