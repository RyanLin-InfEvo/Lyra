// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "image_handlers.h"

#include <cstddef>
#include <optional>
#include <string>
#include <utility>

#include "../services/cover_art_service.h"
#include "../services/image_service.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

json cover_resolution_to_json(const CoverResolutionResult &res) {
    json data;
    data["image_hash"] = res.image_hash;
    data["file_hash"] = res.file_hash;
    data["path"] = res.file_path;
    data["mime_type"] = res.mime_type;
    data["width"] = res.width;
    data["height"] = res.height;
    data["dominant_color"] = res.dominant_color;
    if (res.role.has_value()) {
        data["role"] = *res.role;
    } else {
        data["role"] = nullptr;
    }
    data["is_custom"] = res.is_custom;
    return data;
}

json build_image_response(const CoverResolutionResult &res) {
    json response = ApiResponse::success(cover_resolution_to_json(res));
    response["status"] = "success";
    return response;
}

template <typename ResolveFn>
json handle_entity_cover(const json &params, const std::string &id_key, ResolveFn &&resolve_fn) {
    if (auto err = JsonValidator::validate(params,
                                           {{id_key, Type::String, true, StringFormat::UUID}});
        err) return *err;

    std::string entity_id = params[id_key].get<std::string>();
    auto res = resolve_fn(entity_id);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    return build_image_response(res.value());
}

json handle_get_entity_images(CoverArtService &cover_art_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"entity_id", Type::String, true, StringFormat::UUID},
                     {"role", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    std::string entity_id = params["entity_id"].get<std::string>();
    std::optional<std::string> role = JsonHelper::get_optional<std::string>(params, "role");
    if (role.has_value() && !ImageService::is_valid_role(*role)) {
        return ApiResponse::error(Error{ErrorType::InvalidValue, "Invalid image role: " + *role});
    }

    auto res = cover_art_service.get_entity_images(entity_id, role);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    json result_list = json::array();
    for (const auto &item : res.value()) {
        json j;
        j["image_hash"] = item.image_hash;
        j["file_hash"] = item.file_hash;
        j["path"] = item.file_path;
        j["mime_type"] = item.mime_type;
        j["width"] = item.width;
        j["height"] = item.height;
        j["dominant_color"] = item.dominant_color;
        if (item.role.has_value()) {
            j["role"] = *item.role;
        } else {
            j["role"] = nullptr;
        }
        result_list.push_back(j);
    }

    json response = ApiResponse::success(result_list);
    response["status"] = "success";
    return response;
}

json handle_get_collection_cover_tiles(CoverArtService &cover_art_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"entity_id", Type::String, true, StringFormat::UUID},
                     {.key = "max_tiles", .expected_type = Type::Integer, .is_required = false, .min_int = 1, .max_int = 16}});
        err) return *err;

    std::string entity_id = params["entity_id"].get<std::string>();
    int max_tiles = JsonHelper::get_safe<int>(params, "max_tiles", 9);

    auto res = cover_art_service.get_collection_cover_tiles(entity_id, max_tiles);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json data;
    data["entity_id"] = val.entity_id;
    data["entity_type"] = val.entity_type;
    data["mode"] = val.mode;
    if (val.primary.has_value()) {
        data["primary"] = cover_resolution_to_json(*val.primary);
    } else {
        data["primary"] = nullptr;
    }

    json tiles_arr = json::array();
    for (const auto &tile : val.tiles) {
        tiles_arr.push_back(cover_resolution_to_json(tile));
    }
    data["tiles"] = std::move(tiles_arr);

    json response = ApiResponse::success(data);
    response["status"] = "success";
    return response;
}

json handle_ingest_image(ImageService &image_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"source_path", Type::String, true, StringFormat::SingleLineText},
                     {"source_type", Type::String, false, StringFormat::SingleLineText},
                     {"note", Type::String, false, StringFormat::MultilineText}});
        err) return *err;

    IngestImageRequest req;
    req.source_path = params["source_path"].get<std::string>();
    req.source_type = JsonHelper::get_safe<std::string>(params, "source_type", "local_import");
    req.note = JsonHelper::get_optional<std::string>(params, "note");

    auto res = image_service.ingest_image(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json data;
    data["image_hash"] = val.image_hash;
    data["file_hash"] = val.file_hash;
    data["path"] = val.path;
    data["mime_type"] = val.mime_type;
    data["width"] = val.width;
    data["height"] = val.height;
    data["file_size"] = val.file_size;
    data["dominant_color"] = val.dominant_color;

    json response = ApiResponse::success(data);
    response["status"] = "success";
    return response;
}

json handle_set_entity_image(ImageService &image_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"entity_id", Type::String, true, StringFormat::UUID},
                     {"image_hash", Type::String, true, StringFormat::SingleLineText},
                     {"role", Type::String, true, StringFormat::SingleLineText},
                     {"replace_role", Type::Boolean, false}});
        err) return *err;

    SetEntityImageRequest req;
    req.entity_id = params["entity_id"].get<std::string>();
    req.image_hash = params["image_hash"].get<std::string>();
    req.role = params["role"].get<std::string>();
    if (params.contains("replace_role") && !params["replace_role"].is_null()) {
        req.replace_role = params["replace_role"].get<bool>();
    }

    auto res = image_service.set_entity_image(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json data;
    data["entity_id"] = val.entity_id;
    data["image_hash"] = val.image_hash;
    data["file_hash"] = val.file_hash;
    data["path"] = val.path;
    data["mime_type"] = val.mime_type;
    data["width"] = val.width;
    data["height"] = val.height;
    data["dominant_color"] = val.dominant_color;
    data["role"] = val.role;

    json response = ApiResponse::success(data);
    response["status"] = "success";
    return response;
}

json handle_unlink_entity_image(ImageService &image_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"entity_id", Type::String, true, StringFormat::UUID},
                     {"image_hash", Type::String, false, StringFormat::SingleLineText},
                     {"role", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    UnlinkEntityImageRequest req;
    req.entity_id = params["entity_id"].get<std::string>();
    req.image_hash = JsonHelper::get_optional<std::string>(params, "image_hash");
    req.role = JsonHelper::get_optional<std::string>(params, "role");

    auto res = image_service.unlink_entity_image(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json data;
    data["entity_id"] = val.entity_id;
    data["removed_count"] = val.removed_count;

    json response = ApiResponse::success(data);
    response["status"] = "success";
    return response;
}

json handle_list_images(ImageService &image_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "offset", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax},
                     {.key = "limit", .expected_type = Type::Integer, .is_required = false, .min_int = 1, .max_int = 200},
                     {"entity_id", Type::String, false, StringFormat::UUID},
                     {.key = "search", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true}});
        err) return *err;

    int offset = JsonHelper::get_safe<int>(params, "offset", 0);
    int limit = JsonHelper::get_safe<int>(params, "limit", 50);
    std::optional<std::string> entity_id = JsonHelper::get_optional<std::string>(params, "entity_id");
    std::optional<std::string> search = std::nullopt;
    if (auto opt_s = JsonHelper::get_optional<std::string>(params, "search")) {
        size_t start = opt_s->find_first_not_of(" \t");
        if (start != std::string::npos) {
            size_t end = opt_s->find_last_not_of(" \t");
            search = opt_s->substr(start, end - start + 1);
        }
    }

    auto res = image_service.list_images(offset, limit, entity_id, search);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json items = json::array();
    for (const auto &it : val.items) {
        json j;
        j["image_hash"] = it.image_hash;
        j["file_hash"] = it.file_hash;
        j["path"] = it.path;
        j["mime_type"] = it.mime_type;
        j["width"] = it.width;
        j["height"] = it.height;
        j["file_size"] = it.file_size;
        j["dominant_color"] = it.dominant_color;
        j["reference_count"] = it.reference_count;
        j["source_label"] = it.source_label;
        items.push_back(std::move(j));
    }

    json data;
    data["items"] = std::move(items);
    data["total"] = val.total;
    data["offset"] = val.offset;
    data["limit"] = val.limit;

    json response = ApiResponse::success(data);
    response["status"] = "success";
    return response;
}

} // namespace

void register_image_handlers(CommandRegistry &registry,
                             CoverArtService &cover_art_service,
                             ImageService &image_service) {
    register_command(registry, "GetAlbumCover", [&cover_art_service](const json &p) {
        return handle_entity_cover(p, "album_id", [&cover_art_service](const std::string &id) {
            return cover_art_service.get_album_cover(id);
        });
    });
    register_command(registry, "GetTrackCover", [&cover_art_service](const json &p) {
        return handle_entity_cover(p, "track_id", [&cover_art_service](const std::string &id) {
            return cover_art_service.get_track_cover(id);
        });
    });
    register_command(registry, "GetArtistCover", [&cover_art_service](const json &p) {
        return handle_entity_cover(p, "artist_id", [&cover_art_service](const std::string &id) {
            return cover_art_service.get_artist_cover(id);
        });
    });
    register_command(registry, "GetPlaylistCover", [&cover_art_service](const json &p) {
        return handle_entity_cover(p, "playlist_id", [&cover_art_service](const std::string &id) {
            return cover_art_service.get_playlist_cover(id);
        });
    });
    register_command(registry, "GetTagCover", [&cover_art_service](const json &p) {
        return handle_entity_cover(p, "tag_id", [&cover_art_service](const std::string &id) {
            return cover_art_service.get_tag_cover(id);
        });
    });
    register_command(registry, "GetWorkCover", [&cover_art_service](const json &p) {
        return handle_entity_cover(p, "work_id", [&cover_art_service](const std::string &id) {
            return cover_art_service.get_work_cover(id);
        });
    });
    register_command(registry, "GetCollectionCoverTiles", [&cover_art_service](const json &p) {
        return handle_get_collection_cover_tiles(cover_art_service, p);
    });
    register_command(registry, "GetEntityImages", [&cover_art_service](const json &p) {
        return handle_get_entity_images(cover_art_service, p);
    });
    register_command(registry, "IngestImage", [&image_service](const json &p) {
        return handle_ingest_image(image_service, p);
    });
    register_command(registry, "SetEntityImage", [&image_service](const json &p) {
        return handle_set_entity_image(image_service, p);
    });
    register_command(registry, "UnlinkEntityImage", [&image_service](const json &p) {
        return handle_unlink_entity_image(image_service, p);
    });
    register_command(registry, "ListImages", [&image_service](const json &p) {
        return handle_list_images(image_service, p);
    });
}

} // namespace lyra
