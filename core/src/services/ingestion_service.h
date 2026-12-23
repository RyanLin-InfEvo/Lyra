/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <cstdint>
#include <filesystem>
#include <memory>
#include <nlohmann/json.hpp>
#include <optional>
#include <string>
#include <tl/expected.hpp>
#include <vector>

#include "../models/album.h"
#include "../models/artist.h"
#include "../models/artist_alias.h"
#include "../models/asset.h"
#include "../models/audio.h"
#include "../models/text.h"
#include "../models/track.h"
#include "../utils/make_error.h"
#include "repositories/i_track_repository.h"

namespace lyra {

namespace utils {
struct MediaMetadata;
}

class IDatabaseContext;
class IAssetRepository;
class IAudioRepository;
class IArtistRepository;
class IAlbumRepository;
class ITrackRepository;
class IImageRepository;
class ISourceDataRepository;
class TextService;
class ConfigurationService;

struct AssetIngestResult {
    Asset asset;
    nlohmann::json metadata;
    bool already_existed = false;
    std::optional<std::string> cover_image_hash = std::nullopt;
    std::optional<std::string> cover_file_hash = std::nullopt;
};

struct TrackProbeRequest {
    std::string source_path;
    bool include_cover_thumbnail = false;
    int cover_thumbnail_max_dim = 128;
};

struct ProbedLyricsSummary {
    std::string language;
    std::string format;
    int line_count = 0;
    std::string preview;
};

struct TrackProbeResult {
    std::string source_path;
    std::string file_name;
    std::string fallback_title;
    uint64_t file_size = 0;
    std::string file_hash;
    bool already_in_cas = false;

    double duration = 0.0;
    int sample_rate = 0;
    int channels = 0;
    int bit_depth = 0;
    std::string format;

    std::optional<std::string> title = std::nullopt;
    std::optional<std::string> artist = std::nullopt;
    std::vector<std::string> raw_artists;
    std::optional<std::string> album_artist = std::nullopt;
    std::optional<std::string> composer = std::nullopt;
    std::optional<std::string> album = std::nullopt;
    std::optional<std::string> raw_artist = std::nullopt;
    std::optional<std::string> raw_title = std::nullopt;
    std::optional<std::string> raw_album = std::nullopt;
    std::optional<std::string> date = std::nullopt;
    std::optional<uint16_t> recording_year = std::nullopt;
    std::optional<uint8_t> recording_month = std::nullopt;
    std::optional<uint8_t> recording_day = std::nullopt;
    std::optional<std::string> track_number = std::nullopt;
    std::optional<int> parsed_track_position = std::nullopt;

    bool has_cover_art = false;
    std::optional<int> cover_width = std::nullopt;
    std::optional<int> cover_height = std::nullopt;
    std::optional<std::string> cover_codec = std::nullopt;
    std::optional<std::string> cover_thumbnail_base64 = std::nullopt;
    std::optional<std::string> cover_thumbnail_mime = std::nullopt;

    std::vector<ProbedLyricsSummary> embedded_lyrics;
};

struct TrackImportRequest {
    std::string source_path;
    std::string source_type = "";
    std::string note = "";
    bool import_embedded_title = true;
    bool import_embedded_artist = true;
    bool import_embedded_album = true;
    bool import_embedded_date = true;
    bool import_embedded_track_number = true;
    bool import_embedded_cover = true;
    bool import_embedded_lyrics = true;

    // Optional overrides (Phase 2)
    std::optional<std::string> title_override = std::nullopt;
    std::optional<std::string> album_override = std::nullopt;
    std::optional<std::string> work_override = std::nullopt;
    std::optional<int> track_number_override = std::nullopt;
    std::optional<std::vector<SetTrackArtistInput>> artists_override = std::nullopt;
    std::vector<AliasRecordInput> aliases_to_record;
};

struct TrackImportResult {
    std::string track_id;
    std::string pcm_hash;
    std::string title;
    std::optional<std::string> artist_id = std::nullopt;
    std::vector<std::string> artist_ids;
    std::optional<std::string> album_id = std::nullopt;
    std::optional<std::string> work_id = std::nullopt;
    std::optional<std::string> cover_image_hash = std::nullopt;
    std::vector<Text> imported_texts;
};

class IngestionService {
  public:
    IngestionService(
        IDatabaseContext &db_context,
        IAssetRepository &asset_repo,
        IAudioRepository &audio_repo,
        IArtistRepository &artist_repo,
        IAlbumRepository &album_repo,
        ITrackRepository &track_repo,
        const std::string &storage_root,
        IImageRepository *image_repo = nullptr,
        ISourceDataRepository *source_data_repo = nullptr,
        TextService *text_service = nullptr,
        const ConfigurationService *config_service = nullptr);

    tl::expected<TrackProbeResult, Error> probe_track_metadata(const TrackProbeRequest &request);
    tl::expected<AssetIngestResult, Error> ingest_asset(
        const std::string &source_path,
        const std::string &source_type = "",
        const std::string &note = "");
    tl::expected<TrackImportResult, Error> import_track(const TrackImportRequest &request);

  private:
    struct StagedCoverArt;
    struct StagedAudioIngest;

    std::optional<StagedCoverArt> stage_cover_art(
        const std::filesystem::path &audio_path,
        const std::string &fallback_source_path,
        const utils::MediaMetadata &meta);

    std::optional<std::string> commit_staged_cover_art(
        StagedCoverArt &staged_cover,
        std::vector<std::filesystem::path> *out_created_cas_files = nullptr);

    tl::expected<StagedAudioIngest, Error> stage_audio_ingest(
        const std::string &source_path,
        const std::string &source_type,
        const std::string &note,
        bool extract_cover_art,
        bool require_extracted_meta);

    tl::expected<AssetIngestResult, Error> commit_staged_audio_ingest(
        StagedAudioIngest &staged,
        std::filesystem::path *out_audio_path = nullptr,
        std::vector<std::filesystem::path> *out_created_cas_files = nullptr);

    void precompute_waveform_if_needed(
        const std::string &pcm_hash,
        const std::filesystem::path &audio_file_path) const;

    IDatabaseContext &m_db_context;
    IAssetRepository &m_asset_repo;
    IAudioRepository &m_audio_repo;
    IArtistRepository &m_artist_repo;
    IAlbumRepository &m_album_repo;
    ITrackRepository &m_track_repo;
    std::string m_storage_root;
    IImageRepository *m_image_repo;
    ISourceDataRepository *m_source_data_repo;
    TextService *m_text_service;
    const ConfigurationService *m_config_service;
};

} // namespace lyra
