// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "router.h"

#include <filesystem>
#include <string>
#include <utility>

#include "handlers/album_handlers.h"
#include "handlers/artist_handlers.h"
#include "handlers/asset_handlers.h"
#include "handlers/audio_handlers.h"
#include "handlers/cas_handlers.h"
#include "handlers/db_handlers.h"
#include "handlers/image_handlers.h"
#include "handlers/library_handlers.h"
#include "handlers/playback_handlers.h"
#include "handlers/playlist_handlers.h"
#include "handlers/source_data_handlers.h"
#include "handlers/system_handlers.h"
#include "handlers/tag_handlers.h"
#include "handlers/text_handlers.h"
#include "handlers/track_handlers.h"
#include "handlers/work_handlers.h"
#include "services/artist_governance_service.h"
#include "services/audio_engine.h"
#include "services/cas_maintenance_service.h"
#include "services/configuration_service.h"
#include "services/cover_art_service.h"
#include "services/database_context.h"
#include "services/database_maintenance_service.h"
#include "services/image_service.h"
#include "services/ingestion_service.h"
#include "services/playback_service.h"
#include "services/repositories/sqlite/sqlite_album_repository.h"
#include "services/repositories/sqlite/sqlite_artist_repository.h"
#include "services/repositories/sqlite/sqlite_asset_repository.h"
#include "services/repositories/sqlite/sqlite_audio_repository.h"
#include "services/repositories/sqlite/sqlite_image_repository.h"
#include "services/repositories/sqlite/sqlite_playlist_repository.h"
#include "services/repositories/sqlite/sqlite_source_data_repository.h"
#include "services/repositories/sqlite/sqlite_tag_repository.h"
#include "services/repositories/sqlite/sqlite_text_repository.h"
#include "services/repositories/sqlite/sqlite_track_repository.h"
#include "services/repositories/sqlite/sqlite_work_repository.h"
#include "services/text_service.h"
#include "utils/make_error.h"

namespace lyra {

Router::Router(const std::string &db_path) {
    m_db_context = std::make_unique<SqliteDatabaseContext>(db_path);

    m_album_repo = std::make_unique<SqliteAlbumRepository>(*m_db_context);
    m_artist_repo = std::make_unique<SqliteArtistRepository>(*m_db_context);
    m_asset_repo = std::make_unique<SqliteAssetRepository>(*m_db_context);
    m_audio_repo = std::make_unique<SqliteAudioRepository>(*m_db_context);
    m_image_repo = std::make_unique<SqliteImageRepository>(*m_db_context);
    m_playlist_repo = std::make_unique<SqlitePlaylistRepository>(*m_db_context);
    m_source_data_repo = std::make_unique<SqliteSourceDataRepository>(*m_db_context);
    m_tag_repo = std::make_unique<SqliteTagRepository>(*m_db_context);
    m_text_repo = std::make_unique<SqliteTextRepository>(*m_db_context);
    m_track_repo = std::make_unique<SqliteTrackRepository>(*m_db_context);
    m_work_repo = std::make_unique<SqliteWorkRepository>(*m_db_context);

    m_storage_root = std::filesystem::path(db_path).parent_path().string();

    m_audio_engine = std::make_unique<AudioEngine>();
    m_configuration_service = std::make_unique<ConfigurationService>(
        *m_db_context, m_storage_root, m_audio_engine.get(), db_path);
    m_text_service = std::make_unique<TextService>(
        *m_db_context,
        *m_asset_repo,
        *m_text_repo,
        m_storage_root);
    m_ingestion_service = std::make_unique<IngestionService>(
        *m_db_context,
        *m_asset_repo,
        *m_audio_repo,
        *m_artist_repo,
        *m_album_repo,
        *m_track_repo,
        m_storage_root,
        m_image_repo.get(),
        m_source_data_repo.get(),
        m_text_service.get(),
        m_configuration_service.get());
    m_cover_art_service = std::make_unique<CoverArtService>(
        *m_image_repo,
        *m_track_repo,
        *m_album_repo,
        *m_artist_repo,
        *m_playlist_repo,
        *m_asset_repo,
        m_storage_root,
        m_tag_repo.get(),
        m_work_repo.get());
    m_image_service = std::make_unique<ImageService>(
        *m_db_context,
        *m_asset_repo,
        *m_image_repo,
        m_source_data_repo.get(),
        m_storage_root);
    m_playback_service = std::make_unique<PlaybackService>(
        m_storage_root,
        *m_audio_engine,
        *m_track_repo,
        *m_audio_repo,
        *m_asset_repo);
    m_cas_maintenance_service = std::make_unique<CasMaintenanceService>(
        *m_db_context,
        m_storage_root,
        db_path);
    m_db_maintenance_service = std::make_unique<DatabaseMaintenanceService>(
        *m_db_context,
        db_path);
    m_artist_governance_service = std::make_unique<ArtistGovernanceService>(*m_db_context);

    init_handlers();
}

Router::~Router() = default;

void Router::set_event_callback(std::function<void(const std::string &)> callback) {
    if (m_audio_engine) m_audio_engine->set_event_callback(std::move(callback));
}

AudioEngine &Router::get_audio_engine() {
    return *m_audio_engine;
}

PlaybackService &Router::get_playback_service() {
    return *m_playback_service;
}

ConfigurationService &Router::get_configuration_service() {
    return *m_configuration_service;
}

void Router::init_handlers() {
    register_artist_handlers(m_handlers, *m_artist_repo, *m_track_repo, *m_album_repo, *m_artist_governance_service);
    register_track_handlers(m_handlers, *m_track_repo, *m_ingestion_service);
    register_album_handlers(m_handlers, *m_album_repo, *m_track_repo);
    register_asset_handlers(m_handlers, *m_asset_repo, *m_ingestion_service, *m_playback_service);
    register_audio_handlers(m_handlers, *m_audio_repo, *m_track_repo);
    register_work_handlers(m_handlers, *m_work_repo);
    register_playlist_handlers(m_handlers, *m_playlist_repo);
    register_image_handlers(m_handlers, *m_cover_art_service, *m_image_service);
    register_playback_handlers(m_handlers, *m_playback_service, *m_configuration_service);
    register_system_handlers(m_handlers, *m_configuration_service);
    register_tag_handlers(m_handlers, *m_tag_repo);
    register_source_data_handlers(m_handlers, *m_source_data_repo);
    register_text_handlers(m_handlers, *m_text_service);
    register_cas_handlers(m_handlers, *m_cas_maintenance_service);
    register_db_handlers(m_handlers, *m_db_maintenance_service);
    register_library_handlers(m_handlers, *m_track_repo);
}

json Router::route(const json &request) {
    if (!request.is_object() || !request.contains("command") || !request["command"].is_string()) {
        return ApiResponse::error(
            {ErrorType::InvalidCommandFormat, "Missing or invalid 'command' field"});
    }

    const std::string command = request["command"];
    json params = request.value("params", json::object());

    if (auto it = m_handlers.find(command); it != m_handlers.end()) {
        if (!params.is_object()) {
            return ApiResponse::error(
                {ErrorType::InvalidCommandFormat,
                 "'params' must be a JSON object, got " + std::string(params.type_name())});
        }
        return it->second(params);
    }

    return ApiResponse::error({ErrorType::UnknownCommand, "Unknown command: " + command});
}

} // namespace lyra
