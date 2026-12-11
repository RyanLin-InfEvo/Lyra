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
#include <unordered_map>

namespace lyra {

using json = nlohmann::json;

struct Image;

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

class AlbumController;
class ArtistController;
class AssetController;
class AudioController;
class ImageController;
class PlaylistController;
class SourceDataController;
class TagController;
class TrackController;
class WorkController;

class AudioEngine;
class IngestionService;
class ImageService;
class CoverArtService;
class PlaybackService;
class ConfigurationService;
class TextService;
class CasMaintenanceService;
class DatabaseMaintenanceService;
struct CoverResolutionResult;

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

    // Handler Member Functions
    json handleCreateArtist(const json &p);
    json handleUpdateArtist(const json &p);
    json handleGetArtist(const json &p);
    json handleListArtists(const json &p);
    json handleDeleteArtist(const json &p);
    json handleGetArtistTracks(const json &p);
    json handleGetArtistAlbums(const json &p);

    json handleCreateTrack(const json &p);
    json handleUpdateTrack(const json &p);
    json handleGetTrack(const json &p);
    json handleListTracks(const json &p);
    json handleProbeTrackMetadata(const json &p);
    json handleImportTrack(const json &p);

    json handleCreateAlbum(const json &p);
    json handleUpdateAlbum(const json &p);
    json handleGetAlbum(const json &p);
    json handleListAlbums(const json &p);
    json handleDeleteAlbum(const json &p);
    json handleGetAlbumTracks(const json &p);

    json handleCreateAsset(const json &p);
    json handleUpdateAsset(const json &p);
    json handleGetAsset(const json &p);
    json handleListAssets(const json &p);
    json handleIngestAsset(const json &p);
    json handleGetResourcePath(const json &p);

    json handleCreateAudio(const json &p);
    json handleUpdateAudio(const json &p);
    json handleGetAudio(const json &p);
    json handleListAudio(const json &p);
    json handleGetAudioVersions(const json &p);

    json handleCreateWork(const json &p);
    json handleUpdateWork(const json &p);
    json handleGetWork(const json &p);
    json handleListWorks(const json &p);
    json handleDeleteWork(const json &p);

    json handleAddTrackArtist(const json &p);
    json handleRemoveTrackArtist(const json &p);
    json handleUpdateTrackArtist(const json &p);
    json handleAddTrackAlbum(const json &p);
    json handleRemoveTrackAlbum(const json &p);
    json handleUpdateTrackAlbum(const json &p);

    json handleCreatePlaylist(const json &p);
    json handleUpdatePlaylist(const json &p);
    json handleGetPlaylist(const json &p);
    json handleListPlaylists(const json &p);
    json handleDeletePlaylist(const json &p);
    json handleAddPlaylistTrack(const json &p);
    json handleRemovePlaylistTrack(const json &p);
    json handleGetPlaylistTracks(const json &p);
    json handleReorderPlaylistTracks(const json &p);

    json handleGetTracksByTitle(const json &p);
    json handleGetArtistsByName(const json &p);
    json handleGetAlbumsByTitle(const json &p);
    json handleGetWorksByTitle(const json &p);
    json handleGetPlaylistsByTitle(const json &p);

    json handleGetAlbumCover(const json &p);
    json handleGetTrackCover(const json &p);
    json handleGetArtistCover(const json &p);
    json handleGetPlaylistCover(const json &p);
    json handleGetTagCover(const json &p);
    json handleGetWorkCover(const json &p);
    json handleGetCollectionCoverTiles(const json &p);
    json handleGetEntityImages(const json &p);
    json handleIngestImage(const json &p);
    json handleSetEntityImage(const json &p);
    json handleUnlinkEntityImage(const json &p);
    json handleListImages(const json &p);

    json build_image_response(const CoverResolutionResult &res);

    // Audio Engine Handlers
    json handleAudioPlay(const json &p);
    json handleAudioPause(const json &p);
    json handleAudioResume(const json &p);
    json handleAudioSeek(const json &p);
    json handleAudioStop(const json &p);
    json handleAudioSetVolume(const json &p);
    json handleAudioGetState(const json &p);
    json handleAudioCompareVersions(const json &p);
    json handleAudioGetWaveform(const json &p);
    json handleAudioListDevices(const json &p);
    json handleAudioSetOutputDevice(const json &p);
    json handleAudioQueueNext(const json &p);

    // System Config Handlers
    json handleSystemGetConfig(const json &p);
    json handleSystemSetConfig(const json &p);

    // Tag Handlers
    json handleTagList(const json &p);
    json handleTagCreate(const json &p);
    json handleTagUpdate(const json &p);
    json handleTagDelete(const json &p);
    json handleTagAssign(const json &p);
    json handleTagRemove(const json &p);
    json handleTagGetEntityTags(const json &p);
    json handleTagGetEntities(const json &p);

    // SourceData Handlers
    json handleSourceDataGetByAsset(const json &p);
    json handleSourceDataCreate(const json &p);

    // Text Handlers
    json handleTextSave(const json &p);
    json handleTextGet(const json &p);
    json handleTextGetEntityTexts(const json &p);
    json handleTextUnlink(const json &p);

    // CAS Maintenance Handlers
    json handleCasStats(const json &p);
    json handleCasVerifyAll(const json &p);
    json handleCasPruneOrphans(const json &p);
    json handleCasClearWaveforms(const json &p);

    // Database Maintenance & Explorer Handlers
    json handleDbStats(const json &p);
    json handleDbBrowseTable(const json &p);
    json handleDbCheckpoint(const json &p);
    json handleDbVacuum(const json &p);
    json handleDbIntegrityCheck(const json &p);

    // Dependencies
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

    std::unique_ptr<AlbumController> m_album_controller;
    std::unique_ptr<ArtistController> m_artist_controller;
    std::unique_ptr<AssetController> m_asset_controller;
    std::unique_ptr<AudioController> m_audio_controller;
    std::unique_ptr<ImageController> m_image_controller;
    std::unique_ptr<PlaylistController> m_playlist_controller;
    std::unique_ptr<SourceDataController> m_source_data_controller;
    std::unique_ptr<TagController> m_tag_controller;
    std::unique_ptr<TrackController> m_track_controller;
    std::unique_ptr<WorkController> m_work_controller;
    std::unique_ptr<AudioEngine> m_audio_engine;
    std::unique_ptr<ConfigurationService> m_configuration_service;
    std::unique_ptr<TextService> m_text_service;
    std::unique_ptr<IngestionService> m_ingestion_service;
    std::unique_ptr<ImageService> m_image_service;
    std::unique_ptr<CoverArtService> m_cover_art_service;
    std::unique_ptr<PlaybackService> m_playback_service;
    std::unique_ptr<CasMaintenanceService> m_cas_maintenance_service;
    std::unique_ptr<DatabaseMaintenanceService> m_db_maintenance_service;

    // Handler Mapping
    using Handler = std::function<json(const json &)>;
    std::unordered_map<std::string, Handler> m_handlers;
};

} // namespace lyra
