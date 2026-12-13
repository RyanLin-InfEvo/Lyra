// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "playlist_handlers.h"

#include <string>

#include "../models/playlist.h"
#include "../services/repositories/i_playlist_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/uuid_generator.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

json handle_create_playlist(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"title", Type::String, true, StringFormat::SingleLineText},
                     {.key = "description", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::MultilineText, .allow_empty = true}});
        err) return *err;

    Playlist playlist;
    playlist.title = params["title"].get<std::string>();
    playlist.description = JsonHelper::get_optional<std::string>(params, "description");
    playlist.id = UuidGenerator::generate_v4();
    auto res = playlist_repo.insert(playlist);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"] = playlist;
        response["message"] = "Create Playlist success.";
        return response;
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_playlist(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = playlist_repo.get(params["id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Playlist not found") != std::string::npos ||
        res.error().find("Playlist ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::PlaylistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_playlist(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"id", Type::String, true, StringFormat::UUID},
                     {"title", Type::String, false, StringFormat::SingleLineText},
                     {.key = "description", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::MultilineText, .allow_empty = true}});
        err) return *err;

    PlaylistUpdate update_data;
    update_data.id = params["id"].get<std::string>();
    update_data.title = JsonHelper::get_optional<std::string>(params, "title");
    update_data.description = JsonHelper::get_optional<std::string>(params, "description");
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = playlist_repo.update(update_data);
    if (res) {
        json response = ApiResponse::success({{"id", update_data.id}});
        response["message"] = "Update Playlist success.";
        return response;
    }
    if (res.error().find("Playlist not found") != std::string::npos ||
        res.error().find("Playlist ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::PlaylistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_playlists(IPlaylistRepository &playlist_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = playlist_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_delete_playlist(IPlaylistRepository &playlist_repo, const json &params) {
    auto id_res = handlers::parse_delete_entity_id(params, "playlist_id");
    if (!id_res) return id_res.error();
    const std::string &target_id = *id_res;

    auto res = playlist_repo.delete_playlist(target_id);
    if (res) {
        json response = ApiResponse::success({{"id", target_id}});
        response["message"] = "Delete Playlist success.";
        return response;
    }
    if (res.error().find("Playlist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::PlaylistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_add_playlist_track(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"playlist_id", Type::String, true, StringFormat::UUID},
                                                    {"track_id", Type::String, true, StringFormat::UUID},
                                                    {.key = "position", .expected_type = Type::Integer, .is_required = false, .min_int = handlers::kIntMin, .max_int = handlers::kIntMax}});
        err) return *err;

    auto pos_opt = JsonHelper::get_optional<int>(params, "position");
    auto res = playlist_repo.add_track(params["playlist_id"].get<std::string>(),
                                       params["track_id"].get<std::string>(),
                                       pos_opt);
    if (res) {
        json response;
        response["code"] = 201;
        response["message"] = "Add PlaylistTrack success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Playlist ID not found") != std::string::npos || err_msg.find("Playlist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::PlaylistNotFound, err_msg});
    } else if (err_msg.find("Track ID not found") != std::string::npos || err_msg.find("Track not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, err_msg});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_remove_playlist_track(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"playlist_id", Type::String, true, StringFormat::UUID},
                                                    {"track_id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = playlist_repo.remove_track(params["playlist_id"].get<std::string>(),
                                          params["track_id"].get<std::string>());
    if (res) {
        json response;
        response["code"] = 200;
        response["message"] = "Remove PlaylistTrack success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Track not found in playlist") != std::string::npos) {
        return ApiResponse::error({ErrorType::RelationNotFound, "Track not found in playlist."});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_get_playlist_tracks(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"id", Type::String, false, StringFormat::UUID},
                                                    {"playlist_id", Type::String, false, StringFormat::UUID}});
        err) return *err;

    auto playlist_id = JsonHelper::get_first_optional<std::string>(params, {"id", "playlist_id"});
    if (!playlist_id) {
        return ApiResponse::error({ErrorType::MissingParameter, "Missing 'id' or 'playlist_id' parameter"});
    }

    auto tracks = playlist_repo.get_tracks(*playlist_id);
    if (tracks) return ApiResponse::success(tracks.value());

    if (tracks.error().find("Playlist not found") != std::string::npos ||
        tracks.error().find("Playlist ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::PlaylistNotFound, tracks.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, tracks.error()});
}

/**
 * @brief Handles 'ReorderPlaylistTracks' to atomically reorder tracks in a playlist.
 *
 * UI Usage Notes:
 * - Index semantics: `old_index` and `new_index` are 0-based destination indices in `[0, count - 1]`
 *   (e.g., moving index `0` to `2` on `[A, B, C]` yields `[B, C, A]`).
 * - Flutter `ReorderableListView.onReorder(oldIndex, newIndex)` passes `newIndex` relative to the
 *   pre-removal list (so dragging down passes `newIndex == count` at the end). UI callers MUST apply
 *   `if (oldIndex < newIndex) newIndex -= 1;` before calling this RPC, because `new_index >= count`
 *   is rejected with HTTP 400 `OutOfRange`.
 */
json handle_reorder_playlist_tracks(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"playlist_id", Type::String, true, StringFormat::UUID},
                     {.key = "old_index", .expected_type = Type::Integer, .is_required = true, .min_int = 0, .max_int = handlers::kIntMax},
                     {.key = "new_index", .expected_type = Type::Integer, .is_required = true, .min_int = 0, .max_int = handlers::kIntMax}});
        err) return *err;

    const std::string playlist_id = params["playlist_id"].get<std::string>();
    const int old_index = params["old_index"].get<int>();
    const int new_index = params["new_index"].get<int>();

    auto res = playlist_repo.reorder_tracks(playlist_id, old_index, new_index);
    if (res) {
        json response = ApiResponse::success({{"playlist_id", playlist_id}, {"track_ids", res.value()}});
        response["message"] = "Reorder PlaylistTracks success.";
        return response;
    }

    const std::string &err_msg = res.error();
    if (err_msg.find("Playlist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::PlaylistNotFound, err_msg});
    }
    if (err_msg.find("Index out of range") != std::string::npos) {
        return ApiResponse::error({ErrorType::OutOfRange, err_msg});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_get_playlists_by_title(IPlaylistRepository &playlist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"title", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto res = playlist_repo.get_by_title(params["title"].get<std::string>());
    if (res) return ApiResponse::success(res.value());
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_playlist_handlers(CommandRegistry &registry, IPlaylistRepository &playlist_repo) {
    register_command(registry, "CreatePlaylist", [&playlist_repo](const json &p) { return handle_create_playlist(playlist_repo, p); });
    register_command(registry, "UpdatePlaylist", [&playlist_repo](const json &p) { return handle_update_playlist(playlist_repo, p); });
    register_command(registry, "GetPlaylist", [&playlist_repo](const json &p) { return handle_get_playlist(playlist_repo, p); });
    register_command(registry, "ListPlaylists", [&playlist_repo](const json &p) { return handle_list_playlists(playlist_repo, p); });
    register_command(registry, "DeletePlaylist", [&playlist_repo](const json &p) { return handle_delete_playlist(playlist_repo, p); });
    register_command(registry, "AddPlaylistTrack", [&playlist_repo](const json &p) { return handle_add_playlist_track(playlist_repo, p); });
    register_command(registry, "RemovePlaylistTrack", [&playlist_repo](const json &p) { return handle_remove_playlist_track(playlist_repo, p); });
    register_command(registry, "GetPlaylistTracks", [&playlist_repo](const json &p) { return handle_get_playlist_tracks(playlist_repo, p); });
    register_command(registry, "ReorderPlaylistTracks", [&playlist_repo](const json &p) { return handle_reorder_playlist_tracks(playlist_repo, p); });
    register_command(registry, "GetPlaylistsByTitle", [&playlist_repo](const json &p) { return handle_get_playlists_by_title(playlist_repo, p); });
}

} // namespace lyra
