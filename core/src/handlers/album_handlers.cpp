// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "album_handlers.h"

#include <string>

#include "../models/album.h"
#include "../services/repositories/i_album_repository.h"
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
void populate_album_fields(T &dst, const json &params) {
    JsonHelper::assign_if_present(dst.title, params, "title");
    JsonHelper::assign_if_present(dst.release_year, params, "release_year");
    JsonHelper::assign_if_present(dst.release_month, params, "release_month");
    JsonHelper::assign_if_present(dst.release_day, params, "release_day");
}

json handle_create_album(IAlbumRepository &album_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"title", Type::String, true, StringFormat::SingleLineText},
                                                    {"release_year", Type::Year, false},
                                                    {"release_month", Type::Month, false},
                                                    {"release_day", Type::Day, false}});
        err) return *err;

    Album album;
    populate_album_fields(album, params);
    album.id = UuidGenerator::generate_v4();
    auto res = album_repo.insert(album);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["id"] = album.id;
        response["data"]["title"] = album.title;
        response["message"] = "Create Album success.";
        return response;
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_album(IAlbumRepository &album_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = album_repo.get(params["id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Album not found") != std::string::npos ||
        res.error().find("Album ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AlbumNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_album(IAlbumRepository &album_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"id", Type::String, true, StringFormat::UUID},
                                                    {"title", Type::String, false, StringFormat::SingleLineText},
                                                    {"release_year", Type::Year, false},
                                                    {"release_month", Type::Month, false},
                                                    {"release_day", Type::Day, false}});
        err) return *err;

    AlbumUpdate update_data;
    update_data.id = params["id"].get<std::string>();
    populate_album_fields(update_data, params);
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = album_repo.update(update_data);
    if (res) {
        json response = ApiResponse::success({{"id", update_data.id}});
        response["message"] = "Update Album success.";
        return response;
    }
    if (res.error().find("Album not found") != std::string::npos ||
        res.error().find("Album ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AlbumNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_albums(IAlbumRepository &album_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = album_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_album_tracks(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"album_id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = track_repo.get_by_album(params["album_id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Album not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AlbumNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_delete_album(IAlbumRepository &album_repo, const json &params) {
    auto id_res = handlers::parse_delete_entity_id(params, "album_id");
    if (!id_res) return id_res.error();
    const std::string &target_id = *id_res;

    auto res = album_repo.delete_album(target_id);
    if (res) {
        json response = ApiResponse::success({{"id", target_id}});
        response["message"] = "Delete Album success.";
        return response;
    }
    if (res.error().find("Album not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AlbumNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_albums_by_title(IAlbumRepository &album_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"title", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto res = album_repo.get_by_title(params["title"].get<std::string>());
    if (res) return ApiResponse::success(res.value());
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_album_handlers(CommandRegistry &registry,
                             IAlbumRepository &album_repo,
                             ITrackRepository &track_repo) {
    register_command(registry, "CreateAlbum", [&album_repo](const json &p) { return handle_create_album(album_repo, p); });
    register_command(registry, "UpdateAlbum", [&album_repo](const json &p) { return handle_update_album(album_repo, p); });
    register_command(registry, "GetAlbum", [&album_repo](const json &p) { return handle_get_album(album_repo, p); });
    register_command(registry, "ListAlbums", [&album_repo](const json &p) { return handle_list_albums(album_repo, p); });
    register_command(registry, "DeleteAlbum", [&album_repo](const json &p) { return handle_delete_album(album_repo, p); });
    register_command(registry, "GetAlbumTracks", [&track_repo](const json &p) { return handle_get_album_tracks(track_repo, p); });
    register_command(registry, "GetAlbumsByTitle", [&album_repo](const json &p) { return handle_get_albums_by_title(album_repo, p); });
}

} // namespace lyra
