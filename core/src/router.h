/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <functional>
#include <memory>
#include <nlohmann/json.hpp>
#include <string>

#include "handlers/command_registry.h"

namespace lyra {

using json = nlohmann::json;

class IDatabaseContext;
class IAlbumRepository;
class IArtistRepository;
class IAssetRepository;
class IAudioRepository;
class IImageRepository;
class IPlaylistRepository;
class ISourceDataRepository;
class ITagRepository;
class ITextRepository;
class ITrackRepository;
class IWorkRepository;

class AudioEngine;
class IngestionService;
class ImageService;
class CoverArtService;
class PlaybackService;
class ConfigurationService;
class TextService;
class CasMaintenanceService;
class DatabaseMaintenanceService;
class ArtistGovernanceService;

class Router {
  public:
    explicit Router(const std::string &db_path);
    ~Router();

    json route(const json &request);
    void set_event_callback(std::function<void(const std::string &)> callback);
    AudioEngine &get_audio_engine();
    PlaybackService &get_playback_service();
    ConfigurationService &get_configuration_service();

  private:
    void init_handlers();

    // Dependencies (kept ahead of m_handlers so closures are destroyed first)
    std::string m_storage_root;
    std::unique_ptr<IDatabaseContext> m_db_context;

    std::unique_ptr<IAlbumRepository> m_album_repo;
    std::unique_ptr<IArtistRepository> m_artist_repo;
    std::unique_ptr<IAssetRepository> m_asset_repo;
    std::unique_ptr<IAudioRepository> m_audio_repo;
    std::unique_ptr<IImageRepository> m_image_repo;
    std::unique_ptr<IPlaylistRepository> m_playlist_repo;
    std::unique_ptr<ISourceDataRepository> m_source_data_repo;
    std::unique_ptr<ITagRepository> m_tag_repo;
    std::unique_ptr<ITextRepository> m_text_repo;
    std::unique_ptr<ITrackRepository> m_track_repo;
    std::unique_ptr<IWorkRepository> m_work_repo;

    std::unique_ptr<AudioEngine> m_audio_engine;
    std::unique_ptr<ConfigurationService> m_configuration_service;
    std::unique_ptr<TextService> m_text_service;
    std::unique_ptr<IngestionService> m_ingestion_service;
    std::unique_ptr<CoverArtService> m_cover_art_service;
    std::unique_ptr<ImageService> m_image_service;
    std::unique_ptr<PlaybackService> m_playback_service;
    std::unique_ptr<CasMaintenanceService> m_cas_maintenance_service;
    std::unique_ptr<DatabaseMaintenanceService> m_db_maintenance_service;
    std::unique_ptr<ArtistGovernanceService> m_artist_governance_service;

    // Handler Mapping (must remain last)
    CommandRegistry m_handlers;
};

} // namespace lyra
