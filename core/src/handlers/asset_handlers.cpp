// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "asset_handlers.h"

#include <string>

#include "../models/asset.h"
#include "../models/audio.h"
#include "../services/ingestion_service.h"
#include "../services/playback_service.h"
#include "../services/repositories/i_asset_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "handler_helpers.h"
#include "playback_error_mapper.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

template <typename T>
void populate_asset_fields(T &dst, const json &params) {
    JsonHelper::assign_if_present(dst.file_hash, params, "file_hash");
    JsonHelper::assign_if_present(dst.mime_type, params, "mime_type");
    JsonHelper::assign_if_present(dst.asset_type, params, "asset_type");
    JsonHelper::assign_if_present(dst.file_size, params, "file_size");
}

json handle_create_asset(IAssetRepository &asset_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"file_hash", Type::String, true, StringFormat::SingleLineText},
                     {"pcm_hash", Type::String, false, StringFormat::SingleLineText},
                     {.key = "mime_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "asset_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "file_size", .expected_type = Type::Integer, .is_required = false, .min_int = 0}});
        err) return *err;

    Asset asset;
    populate_asset_fields(asset, params);

    // When a `pcm_hash` is provided, link this physical file asset to the logical audio entity
    // via the Audio_Asset junction table within an atomic transaction.
    if (auto pcm_hash = JsonHelper::get_optional<std::string>(params, "pcm_hash")) {
        Audio audio;
        audio.pcm_hash = *pcm_hash;
        auto res = asset_repo.insert_asset_with_audio(asset, audio);
        if (res) {
            json response;
            response["code"] = 201;
            response["data"]["file_hash"] = asset.file_hash;
            response["message"] = "Create Asset success.";
            return response;
        }
        return ApiResponse::error({ErrorType::DatabaseError, res.error()});
    }

    // Otherwise, insert standalone non-audio asset (e.g. cover art, lyrics) without Audio relationship.
    auto res = asset_repo.insert(asset);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["file_hash"] = asset.file_hash;
        response["message"] = "Create Asset success.";
        return response;
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_asset(IAssetRepository &asset_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"file_hash", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto res = asset_repo.get(params["file_hash"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Asset not found") != std::string::npos ||
        res.error().find("Asset ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AssetNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_asset(IAssetRepository &asset_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"file_hash", Type::String, true, StringFormat::SingleLineText},
                     {.key = "mime_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "asset_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "file_size", .expected_type = Type::Integer, .is_required = false, .min_int = 0}});
        err) return *err;

    AssetUpdate update_data;
    populate_asset_fields(update_data, params);
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = asset_repo.update(update_data);
    if (res) {
        json response = ApiResponse::success({{"file_hash", update_data.file_hash}});
        response["message"] = "Update Asset success.";
        return response;
    }
    if (res.error().find("Asset not found") != std::string::npos ||
        res.error().find("Asset ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AssetNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_assets(IAssetRepository &asset_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = asset_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_ingest_asset(IngestionService &ingestion_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"source_path", Type::String, true, StringFormat::SingleLineText},
                     {.key = "source_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "note", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::MultilineText, .allow_empty = true}});
        err) return *err;

    std::string source_type = JsonHelper::get_safe<std::string>(params, "source_type", "");
    std::string note = JsonHelper::get_safe<std::string>(params, "note", "");

    auto res = ingestion_service.ingest_asset(params["source_path"].get<std::string>(), source_type, note);
    if (res) {
        json data;
        const auto &ingest_val = res.value();
        data["asset"] = ingest_val.asset;
        data[ingest_val.asset.asset_type] = ingest_val.metadata;
        data["already_existed"] = ingest_val.already_existed;
        if (ingest_val.cover_image_hash.has_value()) {
            data["cover_image_hash"] = *ingest_val.cover_image_hash;
        }
        if (ingest_val.cover_file_hash.has_value()) {
            data["cover_file_hash"] = *ingest_val.cover_file_hash;
        }
        return ApiResponse::success(data);
    }
    return ApiResponse::error({ErrorType::InvalidValue, res.error()});
}

/**
 * @brief Handles 'GetResourcePath' to resolve the physical disk file path of an audio resource.
 *
 * Implements polymorphic Target resolution and fail-fast defensive parameter validation:
 * 1. Schema Validation:
 *    Enforces UUID format if track_id is present, and validates expected data types.
 * 2. Option Extraction:
 *    Parses `pin_version` (controls Star Topology arbitration vs pinned PCM playback)
 *    and format preference (`preferred_format` or legacy `format`).
 * 3. Polymorphic Target Extraction & Boundary Defense:
 *    Inspects parameters in priority order (`file_hash` -> Asset, `track_id` -> Track, `pcm_hash` -> Audio).
 *    Explicitly validates non-nullity, string type, and non-emptiness. Rejecting null or empty
 *    strings prevents silent fallthroughs or database scans against uninitialized keys.
 * 4. Resolution & Error Mapping:
 *    Delegates resolution to `PlaybackService::resolve` and maps domain errors to API status codes
 *    via `api_error_from_playback_error`.
 */
json handle_get_resource_path(PlaybackService &playback_service, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, false, StringFormat::UUID},
                                                    {"file_hash", Type::String, false, StringFormat::SingleLineText},
                                                    {"pcm_hash", Type::String, false, StringFormat::SingleLineText},
                                                    {"preferred_format", Type::String, false, StringFormat::SingleLineText},
                                                    {"format", Type::String, false, StringFormat::SingleLineText},
                                                    {"pin_version", Type::Boolean, false}});
        err) return *err;

    PlaybackTarget target;
    PlaybackOptions options;
    options.pin_version = JsonHelper::get_safe<bool>(params, "pin_version", false);
    options.preferred_format = JsonHelper::get_first_optional<std::string>(params, {"preferred_format", "format"});

    if (auto file_hash = JsonHelper::get_optional<std::string>(params, "file_hash")) {
        target = PlaybackTarget::from_asset(*file_hash);
    } else if (auto track_id = JsonHelper::get_optional<std::string>(params, "track_id")) {
        target = PlaybackTarget::from_track(*track_id);
    } else if (auto pcm_hash = JsonHelper::get_optional<std::string>(params, "pcm_hash")) {
        target = PlaybackTarget::from_audio(*pcm_hash);
    } else {
        return ApiResponse::error({ErrorType::MissingParameter, "Must provide track_id, pcm_hash, or file_hash"});
    }

    auto resolved_res = playback_service.resolve(target, options);
    if (!resolved_res) {
        return handlers::api_error_from_playback_error(resolved_res.error(), target.type);
    }

    json response_data;
    response_data["path"] = resolved_res->file_path;
    response_data["mime_type"] = resolved_res->mime_type;

    return ApiResponse::success(response_data);
}

json handle_delete_asset(IAssetRepository &asset_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"file_hash", Type::String, true, StringFormat::SingleLineText}});
        err) {
        return *err;
    }
    auto trimmed = handlers::trim_required_string(params["file_hash"].get_ref<const std::string &>(), "file_hash");
    if (!trimmed) return trimmed.error();
    const std::string file_hash = std::move(*trimmed);

    auto res = asset_repo.delete_asset(file_hash);
    if (res) {
        json response = ApiResponse::success({{"file_hash", file_hash}});
        response["message"] = "Delete Asset success.";
        return response;
    }
    if (res.error().starts_with("Asset not found")) {
        return ApiResponse::error({ErrorType::AssetNotFound, res.error()});
    }
    if (res.error().starts_with("Asset conflict:")) {
        return ApiResponse::error({ErrorType::Conflict, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_asset_handlers(CommandRegistry &registry,
                             IAssetRepository &asset_repo,
                             IngestionService &ingestion_service,
                             PlaybackService &playback_service) {
    register_command(registry, "CreateAsset", [&asset_repo](const json &p) { return handle_create_asset(asset_repo, p); });
    register_command(registry, "UpdateAsset", [&asset_repo](const json &p) { return handle_update_asset(asset_repo, p); });
    register_command(registry, "GetAsset", [&asset_repo](const json &p) { return handle_get_asset(asset_repo, p); });
    register_command(registry, "ListAssets", [&asset_repo](const json &p) { return handle_list_assets(asset_repo, p); });
    register_command(registry, "IngestAsset", [&ingestion_service](const json &p) { return handle_ingest_asset(ingestion_service, p); });
    register_command(registry, "GetResourcePath", [&playback_service](const json &p) { return handle_get_resource_path(playback_service, p); });
    register_command(registry, "asset.delete", [&asset_repo](const json &p) { return handle_delete_asset(asset_repo, p); });
}

} // namespace lyra
