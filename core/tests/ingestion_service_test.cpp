/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "../src/services/configuration_service.h"
#include "../src/services/database_context.h"
#include "../src/services/ingestion_service.h"
#include "../src/services/repositories/sqlite/sqlite_album_repository.h"
#include "../src/services/repositories/sqlite/sqlite_artist_repository.h"
#include "../src/services/repositories/sqlite/sqlite_asset_repository.h"
#include "../src/services/repositories/sqlite/sqlite_audio_repository.h"
#include "../src/services/repositories/sqlite/sqlite_image_repository.h"
#include "../src/services/repositories/sqlite/sqlite_source_data_repository.h"
#include "../src/services/repositories/sqlite/sqlite_track_repository.h"
#include "../src/services/waveform_service.h"
#include "../src/utils/sha256.h"
#include "../src/utils/storage_helper.h"
#include <cassert>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <thread>
#include <vector>
#ifndef _WIN32
#include <sys/stat.h>
#include <unistd.h>
#endif

using namespace lyra;

namespace {

void write_dummy_wav(const std::string &filepath, double duration = 1.0, int sample_rate = 44100, int channels = 2) {
    std::ofstream out(filepath, std::ios::binary);
    int num_samples = static_cast<int>(duration * sample_rate * channels);
    int byte_rate = sample_rate * channels * 2;
    int data_size = num_samples * 2;
    int chunk_size = 36 + data_size;

    out.write("RIFF", 4);
    uint32_t cs = chunk_size;
    out.write(reinterpret_cast<const char *>(&cs), 4);
    out.write("WAVE", 4);
    out.write("fmt ", 4);
    uint32_t sub1 = 16;
    out.write(reinterpret_cast<const char *>(&sub1), 4);
    uint16_t fmt_tag = 1; // PCM
    out.write(reinterpret_cast<const char *>(&fmt_tag), 2);
    uint16_t num_ch = static_cast<uint16_t>(channels);
    out.write(reinterpret_cast<const char *>(&num_ch), 2);
    uint32_t sr = static_cast<uint32_t>(sample_rate);
    out.write(reinterpret_cast<const char *>(&sr), 4);
    uint32_t br = static_cast<uint32_t>(byte_rate);
    out.write(reinterpret_cast<const char *>(&br), 4);
    uint16_t block_align = static_cast<uint16_t>(channels * 2);
    out.write(reinterpret_cast<const char *>(&block_align), 2);
    uint16_t bits = 16;
    out.write(reinterpret_cast<const char *>(&bits), 2);
    out.write("data", 4);
    uint32_t ds = static_cast<uint32_t>(data_size);
    out.write(reinterpret_cast<const char *>(&ds), 4);

    std::vector<int16_t> samples(num_samples, 0);
    out.write(reinterpret_cast<const char *>(samples.data()), data_size);
    out.close();
}

} // namespace

bool test_ingest_asset_workflow(const std::string &temp_dir) {
    std::cout << "Running test_ingest_asset_workflow..." << std::endl;

    std::string db_path = (std::filesystem::path(temp_dir) / "test_ingest.db").string();
    SqliteDatabaseContext ctx(db_path);

    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);

    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, temp_dir, &image_repo, &source_data_repo);

    std::string wav_path = (std::filesystem::path(temp_dir) / "test_ingest.wav").string();
    write_dummy_wav(wav_path, 1.0, 44100, 2);

    // 1. Ingest asset
    auto ingest_res = service.ingest_asset(wav_path);
    if (!ingest_res.has_value()) {
        std::cerr << "ingest_asset failed: " << ingest_res.error().message << std::endl;
        return false;
    }

    std::string file_hash = ingest_res.value().asset.file_hash;
    std::string pcm_hash = ingest_res.value().metadata["pcm_hash"].get<std::string>();

    assert(!file_hash.empty());
    assert(!pcm_hash.empty());

    // 1b. Verify Source_Data auto-recorded
    auto sd_res = source_data_repo.get_by_asset(file_hash);
    if (!sd_res.has_value()) {
        std::cerr << "Expected Source_Data after ingest_asset: " << sd_res.error() << std::endl;
        return false;
    }
    assert(!sd_res.value().id.empty());
    assert(sd_res.value().file_hash == file_hash);
    assert(sd_res.value().source_type.empty());
    assert(sd_res.value().original_path == wav_path);
    assert(!sd_res.value().created_at.empty());

    // 2. Verify CAS file exists
    auto cas_path = utils::StorageHelper::resolve_cas_path(temp_dir, file_hash, ".wav");
    if (!std::filesystem::exists(cas_path)) {
        std::cerr << "CAS file not found at " << cas_path << std::endl;
        return false;
    }

    // 3. Verify deduplication (and no duplicate Source_Data created)
    auto dup_res = service.ingest_asset(wav_path);
    if (!dup_res.has_value()) {
        std::cerr << "Duplicate ingest_asset failed: " << dup_res.error().message << std::endl;
        return false;
    }
    assert(dup_res.value().asset.file_hash == file_hash);
    assert(dup_res.value().metadata["pcm_hash"].get<std::string>() == pcm_hash);
    auto sd_list = source_data_repo.list_by_asset(file_hash);
    assert(sd_list.has_value() && sd_list.value().size() == 1);

    // 4. Non-existent file test
    auto non_existent_res = service.ingest_asset((std::filesystem::path(temp_dir) / "non_existent.wav").string());
    assert(!non_existent_res.has_value());

    return true;
}

bool test_import_track_workflow(const std::string &temp_dir) {
    std::cout << "Running test_import_track_workflow..." << std::endl;

    std::string db_path = (std::filesystem::path(temp_dir) / "test_import.db").string();
    SqliteDatabaseContext ctx(db_path);

    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);

    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, temp_dir, &image_repo, &source_data_repo);

    std::string wav_path = (std::filesystem::path(temp_dir) / "my_track_song.wav").string();
    write_dummy_wav(wav_path, 1.5, 44100, 2);

    TrackImportRequest req;
    req.source_path = wav_path;

    auto import_res = service.import_track(req);
    if (!import_res.has_value()) {
        std::cerr << "import_track failed: " << import_res.error().message << std::endl;
        return false;
    }

    const auto &val = import_res.value();
    assert(!val.track_id.empty());
    assert(!val.pcm_hash.empty());
    assert(val.title == "my_track_song");

    // Verify track in repository
    auto track_res = track_repo.get(val.track_id);
    if (!track_res.has_value()) {
        std::cerr << "Track not found in repo: " << track_res.error() << std::endl;
        return false;
    }
    assert(track_res.value().pcm_hash == val.pcm_hash);
    assert(track_res.value().title.value_or("") == "my_track_song");

    // Verify Source_Data auto-recorded for imported track's asset
    auto assets_res = asset_repo.get_assets_by_audio(val.pcm_hash);
    assert(assets_res.has_value() && !assets_res.value().empty());
    auto sd_res = source_data_repo.get_by_asset(assets_res.value()[0]);
    if (!sd_res.has_value()) {
        std::cerr << "Expected Source_Data after import_track: " << sd_res.error() << std::endl;
        return false;
    }
    assert(sd_res.value().source_type.empty());
    assert(sd_res.value().original_path == wav_path);
    assert(sd_res.value().note.empty());
    assert(!sd_res.value().created_at.empty());

    // Custom source_type & note via ingest_asset
    std::string cd_wav_path = (std::filesystem::path(temp_dir) / "cd_rip_song.wav").string();
    write_dummy_wav(cd_wav_path, 1.2, 44100, 2);
    auto custom_ingest_res = service.ingest_asset(cd_wav_path, "  CD RIP  ", "EAC v1.6 lossless rip");
    if (!custom_ingest_res.has_value()) {
        std::cerr << "Custom ingest_asset failed: " << custom_ingest_res.error().message << std::endl;
        return false;
    }
    auto cd_sd_res = source_data_repo.get_by_asset(custom_ingest_res.value().asset.file_hash);
    assert(cd_sd_res.has_value());
    assert(cd_sd_res.value().source_type == "CD RIP");
    assert(cd_sd_res.value().note == "EAC v1.6 lossless rip");
    assert(cd_sd_res.value().original_path == cd_wav_path);

    // Blank source_type falls back to empty (stored as SQL NULL)
    std::string blank_wav_path = (std::filesystem::path(temp_dir) / "blank_source_type.wav").string();
    write_dummy_wav(blank_wav_path, 1.3, 44100, 2);
    auto blank_ingest_res = service.ingest_asset(blank_wav_path, "   ", "Fallback note");
    assert(blank_ingest_res.has_value());
    auto blank_sd_res = source_data_repo.get_by_asset(blank_ingest_res.value().asset.file_hash);
    assert(blank_sd_res.has_value());
    assert(blank_sd_res.value().source_type.empty());
    assert(blank_sd_res.value().note == "Fallback note");

    // Custom source_type & note via import_track
    std::string yt_wav_path = (std::filesystem::path(temp_dir) / "yt_music_song.wav").string();
    write_dummy_wav(yt_wav_path, 1.4, 44100, 2);
    TrackImportRequest custom_req;
    custom_req.source_path = yt_wav_path;
    custom_req.source_type = "YouTube Music";
    custom_req.note = "Downloaded via yt-dlp";
    auto custom_import_res = service.import_track(custom_req);
    assert(custom_import_res.has_value());
    auto yt_assets_res = asset_repo.get_assets_by_audio(custom_import_res.value().pcm_hash);
    assert(yt_assets_res.has_value() && !yt_assets_res.value().empty());
    auto yt_sd_res = source_data_repo.get_by_asset(yt_assets_res.value()[0]);
    assert(yt_sd_res.has_value());
    assert(yt_sd_res.value().source_type == "YouTube Music");
    assert(yt_sd_res.value().note == "Downloaded via yt-dlp");
    assert(yt_sd_res.value().original_path == yt_wav_path);

    return true;
}

bool test_ingestion_waveform_mode(const std::string &temp_dir) {
    std::cout << "Running test_ingestion_waveform_mode..." << std::endl;

    const std::filesystem::path root = std::filesystem::path(temp_dir) / "wf_mode_test";
    std::filesystem::remove_all(root);
    std::filesystem::create_directories(root);

    const std::string db_path = (root / "lyra.db").string();
    SqliteDatabaseContext ctx(db_path);
    ConfigurationService config_svc(ctx, root.string(), nullptr, db_path);

    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);

    IngestionService service(ctx,
                             asset_repo,
                             audio_repo,
                             artist_repo,
                             album_repo,
                             track_repo,
                             root.string(),
                             &image_repo,
                             &source_data_repo,
                             nullptr,
                             &config_svc);

    auto write_tone_wav = [](const std::string &filepath, int16_t sample_val) {
        std::ofstream out(filepath, std::ios::binary);
        const int sample_rate = 44100;
        const int channels = 2;
        const int num_frames = sample_rate / 2;
        const int num_samples = num_frames * channels;
        const int data_size = num_samples * 2;
        const uint32_t cs = static_cast<uint32_t>(36 + data_size);
        out.write("RIFF", 4);
        out.write(reinterpret_cast<const char *>(&cs), 4);
        out.write("WAVEfmt ", 8);
        uint32_t sub1 = 16;
        uint16_t fmt_tag = 1;
        uint16_t ch = channels;
        uint32_t sr = sample_rate;
        uint32_t br = sample_rate * channels * 2;
        uint16_t align = channels * 2;
        uint16_t bits = 16;
        out.write(reinterpret_cast<const char *>(&sub1), 4);
        out.write(reinterpret_cast<const char *>(&fmt_tag), 2);
        out.write(reinterpret_cast<const char *>(&ch), 2);
        out.write(reinterpret_cast<const char *>(&sr), 4);
        out.write(reinterpret_cast<const char *>(&br), 4);
        out.write(reinterpret_cast<const char *>(&align), 2);
        out.write(reinterpret_cast<const char *>(&bits), 2);
        out.write("data", 4);
        uint32_t ds = static_cast<uint32_t>(data_size);
        out.write(reinterpret_cast<const char *>(&ds), 4);
        std::vector<int16_t> samples(num_samples, sample_val);
        out.write(reinterpret_cast<const char *>(samples.data()), data_size);
    };

    // 1. fast mode skips waveform precomputation
    auto fast_res = config_svc.update_config(nlohmann::json{{"ingestion", {{"mode", "fast"}}}});
    assert(fast_res.has_value());

    std::string fast_asset_wav = (root / "fast_asset.wav").string();
    std::string fast_track_wav = (root / "fast_track.wav").string();
    write_tone_wav(fast_asset_wav, 1111);
    write_tone_wav(fast_track_wav, 2222);

    auto ingest_fast = service.ingest_asset(fast_asset_wav);
    assert(ingest_fast.has_value());
    std::string pcm_fast_asset = ingest_fast.value().metadata["pcm_hash"].get<std::string>();
    assert(!std::filesystem::exists(WaveformService::get_cache_path(root, pcm_fast_asset)));

    TrackImportRequest fast_req;
    fast_req.source_path = fast_track_wav;
    auto import_fast = service.import_track(fast_req);
    assert(import_fast.has_value());
    assert(!std::filesystem::exists(WaveformService::get_cache_path(root, import_fast.value().pcm_hash)));

    // 2. full mode precomputes waveform cache for both ingest_asset and import_track
    auto full_res = config_svc.update_config(nlohmann::json{{"ingestion", {{"mode", "full"}}}});
    assert(full_res.has_value());

    std::string full_asset_wav = (root / "full_asset.wav").string();
    std::string full_track_wav = (root / "full_track.wav").string();
    write_tone_wav(full_asset_wav, 3333);
    write_tone_wav(full_track_wav, 4444);

    auto ingest_full = service.ingest_asset(full_asset_wav);
    assert(ingest_full.has_value());
    std::string pcm_full_asset = ingest_full.value().metadata["pcm_hash"].get<std::string>();
    assert(std::filesystem::exists(WaveformService::get_cache_path(root, pcm_full_asset)));

    TrackImportRequest full_req;
    full_req.source_path = full_track_wav;
    auto import_full = service.import_track(full_req);
    assert(import_full.has_value());
    assert(std::filesystem::exists(WaveformService::get_cache_path(root, import_full.value().pcm_hash)));

    // 3. Corrupted waveform cache self-heals on re-ingest under full mode (MEDIUM-4)
    const auto full_cache_path = WaveformService::get_cache_path(root, pcm_full_asset);
    {
        std::ofstream corrupt_out(full_cache_path, std::ios::binary | std::ios::trunc);
        corrupt_out.write("BAD_DATA", 8);
    }
    assert(std::filesystem::file_size(full_cache_path) == 8);
    auto heal_res = service.ingest_asset(full_asset_wav);
    assert(heal_res.has_value());
    assert(std::filesystem::is_regular_file(full_cache_path));
    assert(std::filesystem::file_size(full_cache_path) == 12016);
    {
        std::ifstream magic_in(full_cache_path, std::ios::binary);
        char magic[4] = {};
        magic_in.read(magic, 4);
        assert(std::string(magic, 4) == "LWAV");
    }

    // 4. Dedup CAS target replaced with directory must not throw and falls back to source_path (MEDIUM-1)
    const std::string fast_file_hash = ingest_fast.value().asset.file_hash;
    const auto fast_cas_path = utils::StorageHelper::resolve_cas_path(root.string(), fast_file_hash, ".wav");
    std::filesystem::remove(fast_cas_path);
    std::filesystem::create_directories(fast_cas_path);
    const auto fast_cache_path = WaveformService::get_cache_path(root, pcm_fast_asset);
    std::filesystem::remove(fast_cache_path);

    auto dedup_dir_res = service.ingest_asset(fast_asset_wav);
    assert(dedup_dir_res.has_value());
    assert(std::filesystem::is_regular_file(fast_cache_path));
    assert(std::filesystem::file_size(fast_cache_path) == 12016);

    std::filesystem::remove_all(root);
    return true;
}

bool test_configuration_service_path_normalization() {
    std::cout << "Running test_configuration_service_path_normalization..." << std::endl;

    SqliteDatabaseContext mem_ctx(":memory:");

    ConfigurationService mem_cfg(mem_ctx, "", nullptr, ":memory:");
    assert(mem_cfg.get_storage_root().empty());
    assert(mem_cfg.get_database_path() == ":memory:");
    assert(mem_cfg.get_cas_objects_dir().empty());

    ConfigurationService empty_cfg(mem_ctx, "", nullptr, "");
    assert(empty_cfg.get_storage_root().empty());
    assert(empty_cfg.get_database_path().empty());
    assert(empty_cfg.get_cas_objects_dir().empty());

    ConfigurationService slash_cfg(mem_ctx, "/tmp/lyra/", nullptr, "/tmp/lyra//lyra.db");
    assert(slash_cfg.get_storage_root() == "/tmp/lyra");
    assert(slash_cfg.get_database_path() == "/tmp/lyra/lyra.db");
    assert(slash_cfg.get_cas_objects_dir() == "/tmp/lyra/objects");

    ConfigurationService root_cfg(mem_ctx, "/", nullptr, "/lyra.db");
    assert(root_cfg.get_storage_root() == "/");
    assert(root_cfg.get_database_path() == "/lyra.db");
    assert(root_cfg.get_cas_objects_dir() == "/objects");

    ConfigurationService dot_cfg(mem_ctx, ".", nullptr, "");
    assert(dot_cfg.get_storage_root() == ".");
    assert(dot_cfg.get_database_path() == "lyra.db");
    assert(dot_cfg.get_cas_objects_dir() == "objects");

    return true;
}

bool test_probe_track_metadata_readonly_and_cas_flag(const std::string &temp_dir) {
    std::cout << "Running test_probe_track_metadata_readonly_and_cas_flag..." << std::endl;

    const std::filesystem::path root = std::filesystem::path(temp_dir) / "probe_test_root";
    std::filesystem::remove_all(root);
    std::filesystem::create_directories(root);

    const std::string db_path = (root / "lyra.db").string();
    SqliteDatabaseContext ctx(db_path);

    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);

    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

    std::string wav_path = (root / "probe_sample_song.wav").string();
    write_dummy_wav(wav_path, 1.0, 44100, 2);

    // 1. Probe before import: read-only, already_in_cas == false, no objects directory written
    TrackProbeRequest probe_req;
    probe_req.source_path = wav_path;
    auto probe_before = service.probe_track_metadata(probe_req);
    assert(probe_before.has_value());
    assert(probe_before->file_name == "probe_sample_song.wav");
    assert(probe_before->fallback_title == "probe_sample_song");
    assert(probe_before->format == "WAV");
    assert(probe_before->sample_rate == 44100);
    assert(probe_before->channels == 2);
    assert(probe_before->duration > 0.5);
    assert(!probe_before->file_hash.empty());
    assert(probe_before->already_in_cas == false);
    assert(probe_before->has_cover_art == false);
    assert(!std::filesystem::exists(root / "objects"));
    auto asset_check = asset_repo.exists(probe_before->file_hash);
    assert(asset_check.has_value() && asset_check.value() == false);

    // 2. Import track, then probe again -> already_in_cas == true
    TrackImportRequest import_req;
    import_req.source_path = wav_path;
    auto import_res = service.import_track(import_req);
    assert(import_res.has_value());

    auto probe_after = service.probe_track_metadata(probe_req);
    assert(probe_after.has_value());
    assert(probe_after->file_hash == probe_before->file_hash);
    assert(probe_after->already_in_cas == true);

    // 3. Probing a directory or missing file fails fast with InvalidValue
    TrackProbeRequest dir_req;
    dir_req.source_path = root.string();
    auto dir_res = service.probe_track_metadata(dir_req);
    assert(!dir_res.has_value());
    assert(dir_res.error().type == ErrorType::InvalidValue);

    TrackProbeRequest missing_req;
    missing_req.source_path = (root / "does_not_exist.wav").string();
    auto missing_res = service.probe_track_metadata(missing_req);
    assert(!missing_res.has_value());
    assert(missing_res.error().type == ErrorType::InvalidValue);

    std::filesystem::remove_all(root);
    return true;
}

bool test_import_rollback_and_null_image_repo_cas_cleanup(const std::string &temp_dir) {
    std::cout << "Running test_import_rollback_and_null_image_repo_cas_cleanup..." << std::endl;

    const std::filesystem::path root = std::filesystem::path(temp_dir) / "rollback_cas_test";
    std::filesystem::remove_all(root);
    std::filesystem::create_directories(root);

    const std::string db_path = (root / "lyra.db").string();
    SqliteDatabaseContext ctx(db_path);

    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);

    // Create an MP3 with cover art using ffmpeg
    const std::string cover_jpg = (root / "c.jpg").string();
    const std::string raw_wav = (root / "a.wav").string();
    const std::string mp3_path = (root / "with_cover.mp3").string();
    write_dummy_wav(raw_wav, 1.0, 44100, 2);
    int r1 = std::system(("ffmpeg -y -v error -f lavfi -i color=c=blue:s=64x64 -vframes 1 \"" + cover_jpg + "\"").c_str());
    assert(r1 == 0);
    int r2 = std::system(
        ("ffmpeg -y -v error -i \"" + raw_wav + "\" -i \"" + cover_jpg +
         "\" -map 0:0 -map 1:0 -c:a mp3 -c:v copy -id3v2_version 3 -disposition:v attached_pic "
         "-metadata title=\"Rollback Track\" -metadata artist=\"Rollback Artist\" \"" +
         mp3_path + "\"")
            .c_str());
    assert(r2 == 0);

    // Positive control: prove mp3_path carries a detectable attached_pic stream before running negative tests.
    {
        IngestionService probe_svc(
            ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);
        TrackProbeRequest pr;
        pr.source_path = mp3_path;
        auto probed = probe_svc.probe_track_metadata(pr);
        assert(probed.has_value() && probed->has_cover_art);
    }

    // 1. When m_image_repo == nullptr, import_track must NOT return a cover_image_hash or write orphan image CAS files
    {
        IngestionService no_img_service(
            ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), nullptr, &source_data_repo);
        TrackImportRequest req;
        req.source_path = mp3_path;
        auto res = no_img_service.import_track(req);
        assert(res.has_value());
        assert(!res->cover_image_hash.has_value());
        auto assets = asset_repo.list(0, 50, std::nullopt);
        assert(assets.has_value());
        for (const auto &a : assets->items) {
            assert(a.asset_type != "image");
        }
    }

    // 2. When import_track fails mid-transaction (simulated via a trigger rejecting Track insert),
    //    newly published audio AND cover CAS files must be cleaned up (zero orphan CAS files).
    {
        const std::filesystem::path root2 = std::filesystem::path(temp_dir) / "rollback_cas_test2";
        std::filesystem::remove_all(root2);
        std::filesystem::create_directories(root2);
        const std::string db_path2 = (root2 / "lyra.db").string();
        SqliteDatabaseContext ctx2(db_path2);

        SqliteAlbumRepository album_repo2(ctx2);
        SqliteArtistRepository artist_repo2(ctx2);
        SqliteAssetRepository asset_repo2(ctx2);
        SqliteAudioRepository audio_repo2(ctx2);
        SqliteTrackRepository track_repo2(ctx2);
        SqliteImageRepository image_repo2(ctx2);
        SqliteSourceDataRepository source_data_repo2(ctx2);

        // Force Track insert to fail after asset+audio+cover were ingested inside outer transaction
        ctx2.get_db().exec("CREATE TRIGGER fail_track_insert BEFORE INSERT ON Track BEGIN SELECT RAISE(ABORT, 'simulated track insert failure'); END;");

        IngestionService svc2(
            ctx2, asset_repo2, audio_repo2, artist_repo2, album_repo2, track_repo2, root2.string(), &image_repo2, &source_data_repo2);
        TrackImportRequest req;
        req.source_path = mp3_path;
        auto fail_res = svc2.import_track(req);
        assert(!fail_res.has_value());

        // Verify ZERO files exist under root2/objects
        size_t cas_file_count = 0;
        if (std::filesystem::exists(root2 / "objects")) {
            for (const auto &entry : std::filesystem::recursive_directory_iterator(root2 / "objects")) {
                if (entry.is_regular_file()) {
                    ++cas_file_count;
                }
            }
        }
        assert(cas_file_count == 0);
        std::filesystem::remove_all(root2);
    }

    // 3. When Image insert fails (BEFORE INSERT ON Image trigger), cover persistence must roll back
    //    both the cover Asset row and the cover CAS file (zero orphan image Asset / CAS file) for
    //    both standalone ingest_asset and import_track.
    {
        const std::filesystem::path root3 = std::filesystem::path(temp_dir) / "rollback_image_test3";
        std::filesystem::remove_all(root3);
        std::filesystem::create_directories(root3);
        const std::string db_path3 = (root3 / "lyra.db").string();
        SqliteDatabaseContext ctx3(db_path3);

        SqliteAlbumRepository album_repo3(ctx3);
        SqliteArtistRepository artist_repo3(ctx3);
        SqliteAssetRepository asset_repo3(ctx3);
        SqliteAudioRepository audio_repo3(ctx3);
        SqliteTrackRepository track_repo3(ctx3);
        SqliteImageRepository image_repo3(ctx3);
        SqliteSourceDataRepository source_data_repo3(ctx3);

        ctx3.get_db().exec("CREATE TRIGGER fail_image_insert BEFORE INSERT ON Image BEGIN SELECT RAISE(ABORT, 'simulated image insert failure'); END;");

        IngestionService svc3(
            ctx3, asset_repo3, audio_repo3, artist_repo3, album_repo3, track_repo3, root3.string(), &image_repo3, &source_data_repo3);

        // 3a. Standalone ingest_asset: audio succeeds, cover insert fails atomically -> no image Asset, no Image row, only 1 audio CAS file
        auto ing_res = svc3.ingest_asset(mp3_path);
        assert(ing_res.has_value());
        assert(!ing_res->cover_image_hash.has_value());

        auto assets3 = asset_repo3.list(0, 50, std::nullopt);
        assert(assets3.has_value());
        assert(assets3->items.size() == 1);
        assert(assets3->items[0].asset_type == "audio");

        size_t cas_files3 = 0;
        if (std::filesystem::exists(root3 / "objects")) {
            for (const auto &entry : std::filesystem::recursive_directory_iterator(root3 / "objects")) {
                if (entry.is_regular_file()) {
                    ++cas_files3;
                }
            }
        }
        assert(cas_files3 == 1);

        // 3b. import_track on same file: track succeeds without cover, still 0 orphan image Assets and still 1 CAS file
        TrackImportRequest req3;
        req3.source_path = mp3_path;
        auto imp_res3 = svc3.import_track(req3);
        assert(imp_res3.has_value());
        assert(!imp_res3->cover_image_hash.has_value());

        auto assets3_after = asset_repo3.list(0, 50, std::nullopt);
        assert(assets3_after.has_value());
        assert(assets3_after->items.size() == 1);
        assert(assets3_after->items[0].asset_type == "audio");

        size_t cas_files3_after = 0;
        if (std::filesystem::exists(root3 / "objects")) {
            for (const auto &entry : std::filesystem::recursive_directory_iterator(root3 / "objects")) {
                if (entry.is_regular_file()) {
                    ++cas_files3_after;
                }
            }
        }
        assert(cas_files3_after == 1);

        // Verify zero rows exist in Image table as well
        {
            SQLite::Statement img_cnt(ctx3.get_db(), "SELECT COUNT(*) FROM Image");
            assert(img_cnt.executeStep() && img_cnt.getColumn(0).getInt() == 0);
        }

        std::filesystem::remove_all(root3);
    }

    // 4. Concurrent ingest_asset race on identical content with extension case difference (.wav vs .WAV):
    //    must produce exactly 1 Source_Data row and 1 CAS object on disk.
    {
        const std::filesystem::path root4 = std::filesystem::path(temp_dir) / "concurrent_ingest_test4";
        std::filesystem::remove_all(root4);
        std::filesystem::create_directories(root4);
        const std::string db_path4 = (root4 / "lyra.db").string();
        SqliteDatabaseContext ctx4(db_path4);

        SqliteAlbumRepository album_repo4(ctx4);
        SqliteArtistRepository artist_repo4(ctx4);
        SqliteAssetRepository asset_repo4(ctx4);
        SqliteAudioRepository audio_repo4(ctx4);
        SqliteTrackRepository track_repo4(ctx4);
        SqliteImageRepository image_repo4(ctx4);
        SqliteSourceDataRepository source_data_repo4(ctx4);

        const std::string lower_wav = (root4 / "race_song.wav").string();
        const std::string upper_wav = (root4 / "race_song.WAV").string();
        write_dummy_wav(lower_wav, 1.0, 44100, 2);
        std::filesystem::copy_file(lower_wav, upper_wav);

        IngestionService svc4(
            ctx4, asset_repo4, audio_repo4, artist_repo4, album_repo4, track_repo4, root4.string(), &image_repo4, &source_data_repo4);

        tl::expected<AssetIngestResult, Error> res_a = tl::unexpected(Error{ErrorType::OperationFailed, "uninitialized"});
        tl::expected<AssetIngestResult, Error> res_b = tl::unexpected(Error{ErrorType::OperationFailed, "uninitialized"});
        std::thread t1([&]() { res_a = svc4.ingest_asset(lower_wav, "race_a", "note_a"); });
        std::thread t2([&]() { res_b = svc4.ingest_asset(upper_wav, "race_b", "note_b"); });
        t1.join();
        t2.join();

        assert(res_a.has_value() && res_b.has_value());
        assert(res_a->asset.file_hash == res_b->asset.file_hash);

        auto sd_list = source_data_repo4.list_by_asset(res_a->asset.file_hash);
        assert(sd_list.has_value() && sd_list->size() == 1);

        size_t cas_files4 = 0;
        if (std::filesystem::exists(root4 / "objects")) {
            for (const auto &entry : std::filesystem::recursive_directory_iterator(root4 / "objects")) {
                if (entry.is_regular_file()) {
                    ++cas_files4;
                }
            }
        }
        assert(cas_files4 == 1);

        std::filesystem::remove_all(root4);
    }

    std::filesystem::remove_all(root);
    return true;
}

bool test_dedup_skips_temp_copy_while_new_ingest_requires_temp(const std::string &temp_dir) {
    std::cout << "Running test_dedup_skips_temp_copy_while_new_ingest_requires_temp..." << std::endl;
    namespace fs = std::filesystem;
    const fs::path root = fs::path(temp_dir) / "lyra_dedup_prehash_test";
    std::error_code ec;
    fs::remove_all(root, ec);
    fs::create_directories(root);

    const std::string db_path = (root / "test.db").string();
    SqliteDatabaseContext ctx(db_path);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);
    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

    const fs::path wav1 = root / "orig.wav";
    const fs::path wav1_dup = root / "dup_copy.wav";
    const fs::path wav2 = root / "distinct.wav";
    write_dummy_wav(wav1.string(), 0.5, 44100, 2);
    fs::copy_file(wav1, wav1_dup, fs::copy_options::overwrite_existing);
    write_dummy_wav(wav2.string(), 0.75, 44100, 2);

    auto first = service.ingest_asset(wav1.string(), "local", "first");
    assert(first.has_value());
    assert(!first->asset.file_hash.empty());

#ifndef _WIN32
    if (::geteuid() != 0) {
        const fs::path tmp_dir = root / "tmp";
        fs::create_directories(tmp_dir);
        fs::permissions(tmp_dir, fs::perms::owner_read | fs::perms::owner_exec, fs::perm_options::replace);
        struct RestorePerms {
            fs::path dir;
            ~RestorePerms() {
                std::error_code restore_ec;
                fs::permissions(dir, fs::perms::owner_all, fs::perm_options::replace, restore_ec);
            }
        } guard{tmp_dir};

        // Re-ingesting byte-identical files hits CAS pre-hash dedup without writing to tmp/.
        auto dup_same = service.ingest_asset(wav1.string(), "local", "dup1");
        assert(dup_same.has_value());
        assert(dup_same->asset.file_hash == first->asset.file_hash);

        auto dup_other = service.ingest_asset(wav1_dup.string(), "local", "dup2");
        assert(dup_other.has_value());
        assert(dup_other->asset.file_hash == first->asset.file_hash);

        // New file must still copy to tmp/ first to preserve anti-TOCTOU protection.
        auto new_blocked = service.ingest_asset(wav2.string(), "local", "new_blocked");
        assert(!new_blocked.has_value());
    }
#endif

    // Once tmp/ is writable again, the distinct file ingests normally.
    auto second = service.ingest_asset(wav2.string(), "local", "second");
    assert(second.has_value());
    assert(second->asset.file_hash != first->asset.file_hash);

    fs::remove_all(root, ec);
    return true;
}

bool test_empty_storage_root_returns_error(const std::string &temp_dir) {
    std::cout << "Running test_empty_storage_root_returns_error..." << std::endl;
    namespace fs = std::filesystem;
    const fs::path root = fs::path(temp_dir) / "lyra_empty_storage_root_test";
    std::error_code ec;
    fs::remove_all(root, ec);
    fs::create_directories(root);

    const std::string db_path = (root / "test.db").string();
    SqliteDatabaseContext ctx(db_path);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);
    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, "", &image_repo, &source_data_repo);

    const fs::path wav = root / "empty_root.wav";
    write_dummy_wav(wav.string(), 0.25, 44100, 2);

    bool ok = false;
    try {
        auto res = service.ingest_asset(wav.string(), "local", "empty_root");
        if (res.has_value()) {
            std::cerr << "ingest_asset unexpectedly succeeded with empty storage_root" << std::endl;
        } else if (res.error().type != ErrorType::OperationFailed ||
                   res.error().message.find("Storage root must not be empty") == std::string::npos) {
            std::cerr << "ingest_asset returned unexpected error for empty storage_root: " << res.error().message << std::endl;
        } else {
            ok = true;
        }
    } catch (const std::exception &e) {
        std::cerr << "ingest_asset threw instead of returning tl::unexpected: " << e.what() << std::endl;
    }

    fs::remove_all(root, ec);
    return ok;
}

bool test_reused_existing_cas_is_resealed_to_readonly(const std::string &temp_dir) {
    std::cout << "Running test_reused_existing_cas_is_resealed_to_readonly..." << std::endl;
#ifdef _WIN32
    (void)temp_dir;
    return true;
#else
    namespace fs = std::filesystem;
    const fs::path root = fs::path(temp_dir) / "lyra_reused_cas_reseal_test";
    std::error_code ec;
    fs::remove_all(root, ec);
    fs::create_directories(root);

    const std::string db_path = (root / "test.db").string();
    SqliteDatabaseContext ctx(db_path);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);

    class ExistingCasRaceAssetRepo : public SqliteAssetRepository {
      public:
        ExistingCasRaceAssetRepo(IDatabaseContext &db, std::string storage_root, fs::path wav_src)
            : SqliteAssetRepository(db), m_root(std::move(storage_root)), m_wav(std::move(wav_src)) {}
        tl::expected<bool, std::string> exists(const std::string &file_hash) override {
            cas_path = utils::StorageHelper::resolve_cas_path(m_root, file_hash, ".wav");
            fs::create_directories(cas_path.parent_path());
            fs::copy_file(m_wav, cas_path, fs::copy_options::overwrite_existing);
            if (::chmod(cas_path.c_str(), 0644) != 0) {
                return tl::unexpected("chmod failed in test");
            }
            return true;
        }
        fs::path cas_path;

      private:
        std::string m_root;
        fs::path m_wav;
    };

    const fs::path wav = root / "race.wav";
    write_dummy_wav(wav.string(), 0.25, 44100, 2);

    ExistingCasRaceAssetRepo race_asset_repo(ctx, root.string(), wav);
    IngestionService service(ctx, race_asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

    auto res = service.ingest_asset(wav.string(), "local", "race");
    struct stat st{};
    const bool ok = res.has_value() && !race_asset_repo.cas_path.empty() &&
                    ::stat(race_asset_repo.cas_path.c_str(), &st) == 0 &&
                    (st.st_mode & 0777) == 0444;
    if (!ok) {
        std::cerr << "reused_existing_cas branch did not re-seal writable CAS file to 0444" << std::endl;
    }

    fs::remove_all(root, ec);
    return ok;
#endif
}


bool test_sqlite_full_auto_rollback_cleans_cas_files(const std::string &temp_dir) {
    std::cout << "Running test_sqlite_full_auto_rollback_cleans_cas_files..." << std::endl;
    namespace fs = std::filesystem;

    auto count_cas_files = [](const fs::path &root) -> size_t {
        size_t count = 0;
        const fs::path objects_dir = root / "objects";
        if (fs::exists(objects_dir)) {
            for (const auto &entry : fs::recursive_directory_iterator(objects_dir)) {
                if (entry.is_regular_file()) {
                    ++count;
                }
            }
        }
        return count;
    };

    // 1. Force SQLITE_FULL auto-rollback during import_track (exercises CasRollbackCleanup)
    {
        const fs::path root = fs::path(temp_dir) / "lyra_sqlite_full_import_track";
        std::error_code ec;
        fs::remove_all(root, ec);
        fs::create_directories(root);

        const std::string db_path = (root / "test.db").string();
        SqliteDatabaseContext ctx(db_path);
        SqliteAlbumRepository album_repo(ctx);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAssetRepository asset_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        SqliteImageRepository image_repo(ctx);
        SqliteSourceDataRepository source_data_repo(ctx);
        IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

        const fs::path wav_path = root / "full_import.wav";
        write_dummy_wav(wav_path.string(), 0.5, 44100, 2);

        int page_count = 0;
        {
            SQLite::Statement stmt(ctx.get_db(), "PRAGMA page_count");
            if (!stmt.executeStep()) {
                std::cerr << "Failed to query PRAGMA page_count" << std::endl;
                fs::remove_all(root, ec);
                return false;
            }
            page_count = stmt.getColumn(0).getInt();
            stmt.reset();
            if (page_count <= 0) {
                std::cerr << "Invalid PRAGMA page_count: " << page_count << std::endl;
                fs::remove_all(root, ec);
                return false;
            }
        }
        ctx.get_db().exec("PRAGMA max_page_count = " + std::to_string(page_count));

        TrackImportRequest req;
        req.source_path = wav_path.string();
        // Large title forces overflow page allocation during Track insert -> SQLITE_FULL auto-rollback
        req.title_override = std::string(16384, 't');

        auto res = service.import_track(req);
        if (res.has_value()) {
            std::cerr << "Expected import_track to fail under tight PRAGMA max_page_count" << std::endl;
            fs::remove_all(root, ec);
            return false;
        }
        if (res.error().type != ErrorType::DatabaseError) {
            std::cerr << "Expected DatabaseError on import_track SQLITE_FULL, got: " << res.error().message << std::endl;
            fs::remove_all(root, ec);
            return false;
        }

        const size_t orphans = count_cas_files(root);
        if (orphans != 0) {
            std::cerr << "Expected 0 orphaned CAS files after import_track SQLITE_FULL auto-rollback, found "
                      << orphans << std::endl;
            fs::remove_all(root, ec);
            return false;
        }

        fs::remove_all(root, ec);
    }

    // 2. Force SQLITE_FULL auto-rollback during ingest_asset (exercises SingleCasRollbackGuard)
    {
        const fs::path root = fs::path(temp_dir) / "lyra_sqlite_full_ingest_asset";
        std::error_code ec;
        fs::remove_all(root, ec);
        fs::create_directories(root);

        const std::string db_path = (root / "test.db").string();
        SqliteDatabaseContext ctx(db_path);
        SqliteAlbumRepository album_repo(ctx);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAssetRepository asset_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        SqliteImageRepository image_repo(ctx);
        SqliteSourceDataRepository source_data_repo(ctx);
        IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

        const fs::path wav_path = root / "full_ingest.wav";
        write_dummy_wav(wav_path.string(), 0.6, 44100, 2);

        int page_count = 0;
        {
            SQLite::Statement stmt(ctx.get_db(), "PRAGMA page_count");
            if (!stmt.executeStep()) {
                std::cerr << "Failed to query PRAGMA page_count" << std::endl;
                fs::remove_all(root, ec);
                return false;
            }
            page_count = stmt.getColumn(0).getInt();
            stmt.reset();
            if (page_count <= 0) {
                std::cerr << "Invalid PRAGMA page_count: " << page_count << std::endl;
                fs::remove_all(root, ec);
                return false;
            }
        }
        ctx.get_db().exec("PRAGMA max_page_count = " + std::to_string(page_count));

        // Large note forces overflow page allocation during Source_Data insert -> SQLITE_FULL auto-rollback
        auto res = service.ingest_asset(wav_path.string(), "local", std::string(16384, 'n'));
        if (res.has_value()) {
            std::cerr << "Expected ingest_asset to fail under tight PRAGMA max_page_count" << std::endl;
            fs::remove_all(root, ec);
            return false;
        }
        if (res.error().type != ErrorType::DatabaseError) {
            std::cerr << "Expected DatabaseError on ingest_asset SQLITE_FULL, got: " << res.error().message << std::endl;
            fs::remove_all(root, ec);
            return false;
        }

        const size_t orphans = count_cas_files(root);
        if (orphans != 0) {
            std::cerr << "Expected 0 orphaned CAS files after ingest_asset SQLITE_FULL auto-rollback, found "
                      << orphans << std::endl;
            fs::remove_all(root, ec);
            return false;
        }

        fs::remove_all(root, ec);
    }

    // 3. Force SQLite ON CONFLICT / RAISE(ROLLBACK) auto-rollback during import_track (exercises CasRollbackCleanup with autocommit == 1)
    {
        const fs::path root = fs::path(temp_dir) / "lyra_sqlite_rollback_trigger_import_track";
        std::error_code ec;
        fs::remove_all(root, ec);
        fs::create_directories(root);

        const std::string db_path = (root / "test.db").string();
        SqliteDatabaseContext ctx(db_path);
        SqliteAlbumRepository album_repo(ctx);
        SqliteArtistRepository artist_repo(ctx);
        SqliteAssetRepository asset_repo(ctx);
        SqliteAudioRepository audio_repo(ctx);
        SqliteTrackRepository track_repo(ctx);
        SqliteImageRepository image_repo(ctx);
        SqliteSourceDataRepository source_data_repo(ctx);
        IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

        ctx.get_db().exec("CREATE TRIGGER fail_track_rollback BEFORE INSERT ON Track BEGIN SELECT RAISE(ROLLBACK, 'simulated auto-rollback'); END;");

        const fs::path wav_path = root / "rollback_trigger.wav";
        write_dummy_wav(wav_path.string(), 0.7, 44100, 2);

        TrackImportRequest req;
        req.source_path = wav_path.string();

        auto res = service.import_track(req);
        if (res.has_value()) {
            std::cerr << "Expected import_track to fail under RAISE(ROLLBACK) trigger" << std::endl;
            fs::remove_all(root, ec);
            return false;
        }
        if (res.error().type != ErrorType::DatabaseError) {
            std::cerr << "Expected DatabaseError on RAISE(ROLLBACK) trigger, got: " << res.error().message << std::endl;
            fs::remove_all(root, ec);
            return false;
        }

        const size_t orphans = count_cas_files(root);
        if (orphans != 0) {
            std::cerr << "Expected 0 orphaned CAS files after import_track RAISE(ROLLBACK) auto-rollback, found "
                      << orphans << std::endl;
            fs::remove_all(root, ec);
            return false;
        }

        fs::remove_all(root, ec);
    }

    return true;
}

bool test_try_build_dedup_staged_propagates_db_error(const std::string &temp_dir) {
    std::cout << "Running test_try_build_dedup_staged_propagates_db_error..." << std::endl;
    namespace fs = std::filesystem;

    const fs::path root = fs::path(temp_dir) / "lyra_dedup_db_error_propagation";
    std::error_code ec;
    fs::remove_all(root, ec);
    fs::create_directories(root);

    const std::string db_path = (root / "test.db").string();
    SqliteDatabaseContext ctx(db_path);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);
    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

    const fs::path wav_path = root / "dedup_db_err.wav";
    write_dummy_wav(wav_path.string(), 0.4, 44100, 2);

    // Drop Asset table so m_asset_repo.get() fails with a real SQLite DB error (not "Asset not found.").
    ctx.get_db().exec("PRAGMA foreign_keys = OFF; DROP TABLE Asset;");

    TrackImportRequest req;
    req.source_path = wav_path.string();
    auto res = service.import_track(req);
    if (res.has_value()) {
        std::cerr << "Expected import_track to propagate DB error from try_build_dedup_staged" << std::endl;
        fs::remove_all(root, ec);
        return false;
    }
    if (res.error().type != ErrorType::DatabaseError) {
        std::cerr << "Expected DatabaseError, got: " << res.error().message << std::endl;
        fs::remove_all(root, ec);
        return false;
    }
    size_t cas_files = 0;
    const fs::path objects_dir = root / "objects";
    if (fs::exists(objects_dir, ec)) {
        for (const auto &entry : fs::recursive_directory_iterator(objects_dir, ec)) {
            if (entry.is_regular_file(ec)) ++cas_files;
        }
    }
    if (cas_files != 0) {
        std::cerr << "Expected 0 CAS files written when dedup check fails with DB error" << std::endl;
        fs::remove_all(root, ec);
        return false;
    }

    fs::remove_all(root, ec);
    return true;
}

bool test_import_track_step0b_validation_and_embedded_track_number(const std::string &temp_dir) {
    std::cout << "Running test_import_track_step0b_validation_and_embedded_track_number..." << std::endl;
    namespace fs = std::filesystem;

    const fs::path root = fs::path(temp_dir) / "lyra_step0b_and_track_num_test";
    std::error_code ec;
    fs::remove_all(root, ec);
    fs::create_directories(root);

    const std::string db_path = (root / "test.db").string();
    SqliteDatabaseContext ctx(db_path);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);
    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

    const fs::path flac_path = root / "embedded_track_num.flac";
    auto fail = [&](const std::string &msg) -> bool {
        std::cerr << msg << std::endl;
        fs::remove_all(root, ec);
        return false;
    };

    int r_flac = std::system(
        ("ffmpeg -y -v error -f lavfi -i sine=frequency=440:duration=0.3 -c:a flac "
         "-metadata \"ALBUM=Embedded TrackNum Album\" -metadata \"TRACK=7\" \"" +
         flac_path.string() + "\" > /dev/null 2>&1")
            .c_str());
    if (r_flac != 0) {
        return fail("ffmpeg failed to generate embedded_track_num.flac");
    }

    auto count_cas_files = [&]() -> size_t {
        size_t count = 0;
        const fs::path objects_dir = root / "objects";
        if (fs::exists(objects_dir, ec)) {
            for (const auto &entry : fs::recursive_directory_iterator(objects_dir, ec)) {
                if (entry.is_regular_file(ec)) ++count;
            }
        }
        return count;
    };

    auto expect_err = [&](const TrackImportRequest &req, ErrorType expected_type, const char *label) -> bool {
        auto res = service.import_track(req);
        if (res.has_value()) {
            std::cerr << "Expected failure for " << label << ", but import_track succeeded." << std::endl;
            return false;
        }
        if (res.error().type != expected_type) {
            std::cerr << "Unexpected error type for " << label << ": " << res.error().message << std::endl;
            return false;
        }
        return true;
    };

    // 1. Step 0b: OutOfRange for track_number_override < 1 and artists_override position < 0
    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        req.track_number_override = 0;
        if (!expect_err(req, ErrorType::OutOfRange, "track_number_override=0")) return fail("step0b failed");
    }
    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        SetTrackArtistInput artist_in;
        artist_in.name = "Valid Artist";
        artist_in.position = -1;
        req.artists_override = std::vector<SetTrackArtistInput>{artist_in};
        if (!expect_err(req, ErrorType::OutOfRange, "artists_override.position=-1")) return fail("step0b failed");
    }

    // 2. Step 0b: Reject artist_id.has_value() && name.has_value() even when one is empty string
    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        SetTrackArtistInput artist_in;
        artist_in.artist_id = "";
        artist_in.name = "Valid Artist";
        req.artists_override = std::vector<SetTrackArtistInput>{artist_in};
        if (!expect_err(req, ErrorType::InvalidValue, "empty artist_id + name")) return fail("step0b failed");
    }
    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        SetTrackArtistInput artist_in;
        artist_in.artist_id = "11111111-1111-4111-8111-111111111111";
        artist_in.name = "";
        req.artists_override = std::vector<SetTrackArtistInput>{artist_in};
        if (!expect_err(req, ErrorType::InvalidValue, "artist_id + empty name")) return fail("step0b failed");
    }

    // 3. Step 0b: Reject NUL bytes and invalid UTF-8 on string overrides, artists_override, and aliases_to_record
    const std::string with_nul("abc\0def", 7);
    const std::string bad_utf8("\xFF\xFE", 2);
    for (const std::string &bad : {with_nul, bad_utf8}) {
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            req.title_override = bad;
            if (!expect_err(req, ErrorType::InvalidValue, "title_override bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            req.album_override = bad;
            if (!expect_err(req, ErrorType::InvalidValue, "album_override bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            req.work_override = bad;
            if (!expect_err(req, ErrorType::InvalidValue, "work_override bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            SetTrackArtistInput a;
            a.artist_id = bad;
            req.artists_override = std::vector<SetTrackArtistInput>{a};
            if (!expect_err(req, ErrorType::InvalidValue, "artists_override.artist_id bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            SetTrackArtistInput a;
            a.name = bad;
            req.artists_override = std::vector<SetTrackArtistInput>{a};
            if (!expect_err(req, ErrorType::InvalidValue, "artists_override.name bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            AliasRecordInput alias;
            alias.alias_name = bad;
            alias.canonical_artist_name = "Canon";
            alias.source = "manual";
            req.aliases_to_record.push_back(alias);
            if (!expect_err(req, ErrorType::InvalidValue, "alias_name bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            AliasRecordInput alias;
            alias.alias_name = "Alt";
            alias.canonical_artist_name = bad;
            alias.source = "manual";
            req.aliases_to_record.push_back(alias);
            if (!expect_err(req, ErrorType::InvalidValue, "canonical_artist_name bad bytes")) return fail("step0b failed");
        }
        {
            TrackImportRequest req;
            req.source_path = flac_path.string();
            AliasRecordInput alias;
            alias.alias_name = "Alt";
            alias.artist_id = bad;
            alias.source = "manual";
            req.aliases_to_record.push_back(alias);
            if (!expect_err(req, ErrorType::InvalidValue, "alias artist_id bad bytes")) return fail("step0b failed");
        }
    }
    // Fail-fast guarantee: zero CAS files written during static validation failures
    if (count_cas_files() != 0) {
        return fail("Expected 0 CAS files after static validation failures");
    }

    // 4. import_embedded_track_number toggle behavior
    auto query_album_position = [&](const std::string &track_id, std::optional<int> &out_pos) -> bool {
        SQLite::Statement stmt(ctx.get_db(), "SELECT position FROM Track_Album WHERE track_id = ?");
        stmt.bind(1, track_id);
        if (!stmt.executeStep()) {
            stmt.reset();
            return false;
        }
        if (stmt.getColumn(0).isNull()) {
            out_pos = std::nullopt;
        } else {
            out_pos = stmt.getColumn(0).getInt();
        }
        stmt.reset();
        return true;
    };

    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        req.import_embedded_track_number = false;
        auto res = service.import_track(req);
        std::optional<int> pos;
        if (!res.has_value() || !query_album_position(res->track_id, pos) || pos.has_value()) {
            return fail("Expected null Track_Album.position when import_embedded_track_number=false");
        }
    }
    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        req.import_embedded_track_number = true;
        auto res = service.import_track(req);
        std::optional<int> pos;
        if (!res.has_value() || !query_album_position(res->track_id, pos) || !pos.has_value() || *pos != 7) {
            return fail("Expected Track_Album.position == 7 when import_embedded_track_number=true");
        }
    }
    {
        TrackImportRequest req;
        req.source_path = flac_path.string();
        req.import_embedded_track_number = false;
        req.track_number_override = 12;
        auto res = service.import_track(req);
        std::optional<int> pos;
        if (!res.has_value() || !query_album_position(res->track_id, pos) || !pos.has_value() || *pos != 12) {
            return fail("Expected Track_Album.position == 12 when track_number_override=12");
        }
    }

    fs::remove_all(root, ec);
    return true;
}


bool test_stage_audio_ingest_rejects_non_audio_asset_collision(const std::string &temp_dir) {
    std::cout << "Running test_stage_audio_ingest_rejects_non_audio_asset_collision..." << std::endl;
    namespace fs = std::filesystem;

    const fs::path root = fs::path(temp_dir) / "lyra_non_audio_collision";
    std::error_code ec;
    fs::remove_all(root, ec);
    fs::create_directories(root);

    const std::string db_path = (root / "test.db").string();
    SqliteDatabaseContext ctx(db_path);
    SqliteAlbumRepository album_repo(ctx);
    SqliteArtistRepository artist_repo(ctx);
    SqliteAssetRepository asset_repo(ctx);
    SqliteAudioRepository audio_repo(ctx);
    SqliteTrackRepository track_repo(ctx);
    SqliteImageRepository image_repo(ctx);
    SqliteSourceDataRepository source_data_repo(ctx);
    IngestionService service(ctx, asset_repo, audio_repo, artist_repo, album_repo, track_repo, root.string(), &image_repo, &source_data_repo);

    const fs::path wav_path = root / "collide_non_audio.wav";
    write_dummy_wav(wav_path.string(), 0.4, 44100, 2);

    std::string wav_hash = utils::Sha256::hash_file(wav_path.string());
    if (wav_hash.empty()) {
        std::cerr << "Failed to hash wav_path" << std::endl;
        fs::remove_all(root, ec);
        return false;
    }
    Asset img_asset;
    img_asset.file_hash = wav_hash;
    img_asset.file_size = static_cast<int64_t>(fs::file_size(wav_path));
    img_asset.asset_type = "image";
    img_asset.mime_type = "image/png";
    if (auto ins = asset_repo.insert(img_asset); !ins.has_value()) {
        std::cerr << "Failed to seed colliding image asset: " << ins.error() << std::endl;
        fs::remove_all(root, ec);
        return false;
    }

    TrackImportRequest req;
    req.source_path = wav_path.string();
    auto res = service.import_track(req);
    if (res.has_value()) {
        std::cerr << "Expected import_track to reject non-audio asset collision" << std::endl;
        fs::remove_all(root, ec);
        return false;
    }
    if (res.error().type != ErrorType::InvalidValue) {
        std::cerr << "Expected InvalidValue on non-audio collision, got: " << res.error().message << std::endl;
        fs::remove_all(root, ec);
        return false;
    }
    if (res.error().message.find("non-audio asset") == std::string::npos) {
        std::cerr << "Expected message to mention non-audio asset, got: " << res.error().message << std::endl;
        fs::remove_all(root, ec);
        return false;
    }

    fs::remove_all(root, ec);
    return true;
}


int main(int argc, char *argv[]) {
    std::string temp_dir = ".";
    if (argc > 1) {
        temp_dir = argv[1];
    }

    bool success = true;
    try {
        if (!test_ingest_asset_workflow(temp_dir)) success = false;
        if (!test_import_track_workflow(temp_dir)) success = false;
        if (!test_ingestion_waveform_mode(temp_dir)) success = false;
        if (!test_configuration_service_path_normalization()) success = false;
        if (!test_probe_track_metadata_readonly_and_cas_flag(temp_dir)) success = false;
        if (!test_import_rollback_and_null_image_repo_cas_cleanup(temp_dir)) success = false;
        if (!test_dedup_skips_temp_copy_while_new_ingest_requires_temp(temp_dir)) success = false;
        if (!test_empty_storage_root_returns_error(temp_dir)) success = false;
        if (!test_reused_existing_cas_is_resealed_to_readonly(temp_dir)) success = false;
        if (!test_sqlite_full_auto_rollback_cleans_cas_files(temp_dir)) success = false;
        if (!test_try_build_dedup_staged_propagates_db_error(temp_dir)) success = false;
        if (!test_import_track_step0b_validation_and_embedded_track_number(temp_dir)) success = false;
        if (!test_stage_audio_ingest_rejects_non_audio_asset_collision(temp_dir)) success = false;
    } catch (const std::exception &e) {
        std::cerr << "Exception in IngestionService tests: " << e.what() << std::endl;
        success = false;
    }

    if (success) {
        std::cout << "ALL_INGESTION_SERVICE_TESTS_PASSED" << std::endl;
        return 0;
    } else {
        std::cerr << "SOME INGESTION SERVICE TESTS FAILED" << std::endl;
        return 1;
    }
}
