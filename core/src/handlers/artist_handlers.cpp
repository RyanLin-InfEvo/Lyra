// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "artist_handlers.h"

#include <string>

#include "../models/artist.h"
#include "../services/repositories/i_album_repository.h"
#include "../services/repositories/i_artist_repository.h"
#include "../services/repositories/i_track_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/uuid_generator.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

template <typename T>
void populate_artist_fields(T &dst, const json &params) {
    JsonHelper::assign_if_present(dst.name, params, "name");
    JsonHelper::assign_if_present(dst.musicbrainz_id, params, "musicbrainz_id");
    JsonHelper::assign_if_present(dst.ytm_id, params, "ytm_id");
    JsonHelper::assign_if_present(dst.spotify_id, params, "spotify_id");
}

json handle_create_artist(IArtistRepository &artist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"name", Type::String, true, StringFormat::SingleLineText},
                                                    {"musicbrainz_id", Type::String, false, StringFormat::SingleLineText},
                                                    {"ytm_id", Type::String, false, StringFormat::SingleLineText},
                                                    {"spotify_id", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    Artist artist;
    populate_artist_fields(artist, params);
    artist.id = UuidGenerator::generate_v4();
    auto res = artist_repo.insert(artist);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["id"] = artist.id;
        response["data"]["name"] = artist.name;
        response["message"] = "Create Artist success.";
        return response;
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_artist(IArtistRepository &artist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"id", Type::String, true, StringFormat::UUID},
                                                    {"name", Type::String, false, StringFormat::SingleLineText},
                                                    {"musicbrainz_id", Type::String, false, StringFormat::SingleLineText},
                                                    {"ytm_id", Type::String, false, StringFormat::SingleLineText},
                                                    {"spotify_id", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    ArtistUpdate update_data;
    update_data.id = params["id"].get<std::string>();
    populate_artist_fields(update_data, params);
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = artist_repo.update(update_data);
    if (res) {
        json response;
        response["code"] = 200;
        response["data"]["id"] = update_data.id;
        response["message"] = "Update Artist success.";
        return response;
    }
    if (res.error().find("Artist not found") != std::string::npos ||
        res.error().find("Artist ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::ArtistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_artist(IArtistRepository &artist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = artist_repo.get(params["id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Artist not found") != std::string::npos ||
        res.error().find("Artist ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::ArtistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_artists(IArtistRepository &artist_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = artist_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_artist_tracks(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"artist_id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = track_repo.get_by_artist(params["artist_id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Artist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::ArtistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_artist_albums(IAlbumRepository &album_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"artist_id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = album_repo.get_by_artist(params["artist_id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Artist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::ArtistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_delete_artist(IArtistRepository &artist_repo, const json &params) {
    auto id_res = handlers::parse_delete_entity_id(params, "artist_id");
    if (!id_res) return id_res.error();
    const std::string &target_id = *id_res;

    auto res = artist_repo.delete_artist(target_id);
    if (res) {
        json response = ApiResponse::success({{"id", target_id}});
        response["message"] = "Delete Artist success.";
        return response;
    }
    if (res.error().find("Artist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::ArtistNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_artists_by_name(IArtistRepository &artist_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"name", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto res = artist_repo.get_by_name(params["name"].get<std::string>());
    if (res) return ApiResponse::success(res.value());

    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_artist_handlers(CommandRegistry &registry,
                              IArtistRepository &artist_repo,
                              ITrackRepository &track_repo,
                              IAlbumRepository &album_repo) {
    register_command(registry, "CreateArtist", [&artist_repo](const json &p) { return handle_create_artist(artist_repo, p); });
    register_command(registry, "UpdateArtist", [&artist_repo](const json &p) { return handle_update_artist(artist_repo, p); });
    register_command(registry, "GetArtist", [&artist_repo](const json &p) { return handle_get_artist(artist_repo, p); });
    register_command(registry, "ListArtists", [&artist_repo](const json &p) { return handle_list_artists(artist_repo, p); });
    register_command(registry, "DeleteArtist", [&artist_repo](const json &p) { return handle_delete_artist(artist_repo, p); });
    register_command(registry, "GetArtistTracks", [&track_repo](const json &p) { return handle_get_artist_tracks(track_repo, p); });
    register_command(registry, "GetArtistAlbums", [&album_repo](const json &p) { return handle_get_artist_albums(album_repo, p); });
    register_command(registry, "GetArtistsByName", [&artist_repo](const json &p) { return handle_get_artists_by_name(artist_repo, p); });
}

} // namespace lyra
