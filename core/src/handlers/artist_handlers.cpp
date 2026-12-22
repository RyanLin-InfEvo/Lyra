// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "artist_handlers.h"

#include <initializer_list>
#include <string>
#include <utility>

#include "../models/artist.h"
#include "../models/artist_alias.h"
#include "../models/relation_types.h"
#include "../services/artist_governance_service.h"
#include "../services/repositories/i_album_repository.h"
#include "../services/repositories/i_artist_repository.h"
#include "../services/repositories/i_track_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/unicode_normalizer.h"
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
    if (auto err = JsonValidator::validate(params, {{.key = "name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength},
                                                    {.key = "musicbrainz_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "ytm_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "spotify_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}});
        err) return *err;

    Artist artist;
    populate_artist_fields(artist, params);
    artist.name = utils::trim_unicode_whitespace(artist.name);
    if (artist.name.empty() || normalize_artist_name(artist.name).empty()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'name' must not be whitespace-only."});
    }
    for (auto [key, field] : std::initializer_list<std::pair<const char *, std::optional<std::string> *>>{
             {"musicbrainz_id", &artist.musicbrainz_id},
             {"ytm_id", &artist.ytm_id},
             {"spotify_id", &artist.spotify_id}}) {
        if (field->has_value()) {
            **field = utils::trim_unicode_whitespace(**field);
            if ((*field)->empty()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, std::string("Value of key '") + key + "' must not be whitespace-only."});
            }
        }
    }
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
                                                    {.key = "name", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "musicbrainz_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "ytm_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "spotify_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}});
        err) return *err;

    ArtistUpdate update_data;
    update_data.id = params["id"].get<std::string>();
    populate_artist_fields(update_data, params);
    if (update_data.name.has_value()) {
        *update_data.name = utils::trim_unicode_whitespace(*update_data.name);
        if (update_data.name->empty() || normalize_artist_name(*update_data.name).empty()) {
            return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'name' must not be whitespace-only."});
        }
    }
    for (auto [key, field] : std::initializer_list<std::pair<const char *, std::optional<std::string> *>>{
             {"musicbrainz_id", &update_data.musicbrainz_id},
             {"ytm_id", &update_data.ytm_id},
             {"spotify_id", &update_data.spotify_id}}) {
        if (field->has_value()) {
            **field = utils::trim_unicode_whitespace(**field);
            if ((*field)->empty()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, std::string("Value of key '") + key + "' must not be whitespace-only."});
            }
        }
    }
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
                                           {{.key = "name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}});
        err) return *err;

    const std::string trimmed = utils::trim_unicode_whitespace(params["name"].get_ref<const std::string &>());
    if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'name' must not be whitespace-only."});
    }

    auto res = artist_repo.get_by_name(trimmed);
    if (res) return ApiResponse::success(res.value());

    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_artist_aliases(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "artist_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false}});
        err) {
        return *err;
    }
    std::optional<std::string> artist_id;
    if (params.contains("artist_id")) {
        artist_id = params["artist_id"].get<std::string>();
    }

    auto res = svc.list_aliases(artist_id);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    json aliases_json = json::array();
    for (const auto &alias : res.value()) {
        aliases_json.push_back(ArtistGovernanceService::to_json(alias));
    }
    return ApiResponse::success({{"aliases", std::move(aliases_json)}});
}

json handle_add_artist_alias(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"artist_id", Type::String, true, StringFormat::UUID},
                     {.key = "alias_name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength},
                     {.key = "source", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}});
        err) {
        return *err;
    }

    const std::string artist_id = params["artist_id"].get<std::string>();
    const std::string alias_name = utils::trim_unicode_whitespace(params["alias_name"].get_ref<const std::string &>());
    if (alias_name.empty() || normalize_artist_name(alias_name).empty()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'alias_name' must not be whitespace-only."});
    }

    std::string source = "manual";
    if (params.contains("source")) {
        const std::string &src_ref = params["source"].get_ref<const std::string &>();
        if (!is_valid_alias_source(src_ref)) {
            return ApiResponse::error({ErrorType::InvalidValue, "Invalid alias source: " + handlers::truncate_for_error(src_ref)});
        }
        source = src_ref;
    }

    auto res = svc.add_alias(artist_id, alias_name, source);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    json response;
    response["code"] = 201;
    response["data"] = ArtistGovernanceService::to_json(res.value());
    response["message"] = "Add Artist_Alias success.";
    return response;
}

json handle_remove_artist_alias(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"alias_id", Type::String, true, StringFormat::UUID}});
        err) {
        return *err;
    }
    const std::string alias_id = params["alias_id"].get<std::string>();
    auto res = svc.remove_alias(alias_id);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    json response = ApiResponse::success({{"alias_id", alias_id}});
    response["message"] = "Remove Artist_Alias success.";
    return response;
}

json handle_resolve_artist_name(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}});
        err) {
        return *err;
    }
    const std::string trimmed = utils::trim_unicode_whitespace(params["name"].get_ref<const std::string &>());
    if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'name' must not be whitespace-only."});
    }
    auto res = svc.resolve_name(trimmed);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(ArtistGovernanceService::to_json(res.value()));
}

tl::expected<std::vector<std::string>, json> parse_uuid_array(
    const json &arr,
    const std::string &key,
    bool require_non_empty,
    size_t max_size) {
    if (!arr.is_array()) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue, "Value of key '" + key + "' must be an array."}));
    }
    if (require_non_empty && arr.empty()) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue, "Value of key '" + key + "' must not be empty."}));
    }
    if (arr.size() > max_size) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::OutOfRange, "Value of key '" + key + "' exceeds maximum allowed count of " +
                                        std::to_string(max_size) + "."}));
    }
    std::vector<std::string> ids;
    ids.reserve(arr.size());
    for (size_t i = 0; i < arr.size(); ++i) {
        const std::string item_path = key + "[" + std::to_string(i) + "]";
        if (arr[i].is_null() || !arr[i].is_string()) {
            return tl::unexpected(ApiResponse::error(
                {ErrorType::InvalidValue, "'" + item_path + "' must be a valid UUID string."}));
        }
        const std::string &id_str = arr[i].get_ref<const std::string &>();
        if (!JsonValidator::is_valid_uuid(id_str)) {
            return tl::unexpected(ApiResponse::error(
                {ErrorType::InvalidValue, "Value of key '" + item_path + "' is not a valid UUID."}));
        }
        ids.push_back(id_str);
    }
    return ids;
}

json handle_get_merge_artist_preview(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"target_artist_id", Type::String, true, StringFormat::UUID},
                     {"source_artist_ids", Type::Array, true},
                     {.key = "record_source_names_as_aliases", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "prefer_target_role_on_conflict", .expected_type = Type::Boolean, .is_required = false, .allow_null = false}});
        err) {
        return *err;
    }
    auto sources = parse_uuid_array(params["source_artist_ids"], "source_artist_ids", true, handlers::kMaxMergeSources);
    if (!sources) {
        return sources.error();
    }
    const bool prefer_target_role =
        JsonHelper::get_safe<bool>(params, "prefer_target_role_on_conflict", true);
    const bool record_source_names =
        JsonHelper::get_safe<bool>(params, "record_source_names_as_aliases", true);
    auto res = svc.get_merge_preview(
        params["target_artist_id"].get<std::string>(), *sources, prefer_target_role,
        record_source_names);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(ArtistGovernanceService::to_json(res.value()));
}

json handle_merge_artist(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"target_artist_id", Type::String, true, StringFormat::UUID},
                     {"source_artist_ids", Type::Array, true},
                     {.key = "record_source_names_as_aliases", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "prefer_target_role_on_conflict", .expected_type = Type::Boolean, .is_required = false, .allow_null = false}});
        err) {
        return *err;
    }
    auto sources = parse_uuid_array(params["source_artist_ids"], "source_artist_ids", true, handlers::kMaxMergeSources);
    if (!sources) {
        return sources.error();
    }

    MergeArtistRequest req;
    req.target_artist_id = params["target_artist_id"].get<std::string>();
    req.source_artist_ids = std::move(*sources);
    req.record_source_names_as_aliases =
        JsonHelper::get_safe<bool>(params, "record_source_names_as_aliases", true);
    req.prefer_target_role_on_conflict =
        JsonHelper::get_safe<bool>(params, "prefer_target_role_on_conflict", true);

    auto res = svc.merge_artist(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(ArtistGovernanceService::to_json(res.value()));
}

json handle_split_artist(ArtistGovernanceService &svc, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"source_artist_id", Type::String, true, StringFormat::UUID},
                     {"targets", Type::Array, true},
                     {.key = "delete_source_if_empty", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "aliases_to_record", .expected_type = Type::Array, .is_required = false, .allow_null = false},
                     {.key = "track_ids", .expected_type = Type::Array, .is_required = false, .allow_null = false}});
        err) {
        return *err;
    }
    if (params["targets"].empty()) {
        return ApiResponse::error({ErrorType::InvalidValue, "Value of key 'targets' must not be empty."});
    }
    if (params["targets"].size() > handlers::kMaxTrackArtists) {
        return ApiResponse::error(
            {ErrorType::OutOfRange, "Value of key 'targets' exceeds maximum allowed count of " +
                                        std::to_string(handlers::kMaxTrackArtists) + "."});
    }

    SplitArtistRequest req;
    req.source_artist_id = params["source_artist_id"].get<std::string>();
    req.delete_source_if_empty = JsonHelper::get_safe<bool>(params, "delete_source_if_empty", true);

    for (size_t i = 0; i < params["targets"].size(); ++i) {
        const auto &item = params["targets"][i];
        const std::string item_path = "targets[" + std::to_string(i) + "]";
        if (!item.is_object()) {
            return ApiResponse::error({ErrorType::InvalidValue, "'" + item_path + "' must be an object."});
        }
        if (auto err = JsonValidator::validate(
                item, {{.key = "artist_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false}, {.key = "name", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}, {.key = "role", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}, {.key = "position", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax, .allow_null = false}},
                item_path);
            err) {
            return *err;
        }
        SplitArtistTarget target;
        const bool has_id = item.contains("artist_id");
        const bool has_name = item.contains("name");
        if (has_id) {
            target.artist_id = item["artist_id"].get<std::string>();
        }
        if (has_name) {
            const std::string trimmed = utils::trim_unicode_whitespace(item["name"].get_ref<const std::string &>());
            if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, "'" + item_path + ".name' must not be whitespace-only."});
            }
            target.name = trimmed;
        }
        if (!has_id && !has_name) {
            return ApiResponse::error(
                {ErrorType::MissingParameter, "'" + item_path + "' must provide 'artist_id' or 'name'."});
        }
        if (has_id && has_name) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "'" + item_path + "' must not specify both 'artist_id' and 'name'."});
        }
        if (item.contains("role")) {
            const std::string &role_ref = item["role"].get_ref<const std::string &>();
            auto role_opt = ArtistRoleMapper::from_string(role_ref);
            if (!role_opt) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, "Invalid artist role at '" + item_path + ".role': " + handlers::truncate_for_error(role_ref)});
            }
            target.role = *role_opt;
        }
        if (item.contains("position")) {
            target.position = static_cast<int>(*JsonHelper::try_get_int64(item["position"]));
        }
        req.targets.push_back(std::move(target));
    }

    if (params.contains("aliases_to_record")) {
        if (params["aliases_to_record"].size() > handlers::kMaxAliasesPerRequest) {
            return ApiResponse::error(
                {ErrorType::OutOfRange, "Value of key 'aliases_to_record' exceeds maximum allowed count of " +
                                            std::to_string(handlers::kMaxAliasesPerRequest) + "."});
        }
        for (size_t i = 0; i < params["aliases_to_record"].size(); ++i) {
            const auto &item = params["aliases_to_record"][i];
            const std::string item_path = "aliases_to_record[" + std::to_string(i) + "]";
            if (!item.is_object()) {
                return ApiResponse::error({ErrorType::InvalidValue, "'" + item_path + "' must be an object."});
            }
            if (auto err = JsonValidator::validate(
                    item, {{.key = "alias_name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}, {.key = "artist_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false}, {.key = "canonical_artist_name", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}, {.key = "source", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}},
                    item_path);
                err) {
                return *err;
            }
            AliasRecordInput alias_entry;
            alias_entry.alias_name = utils::trim_unicode_whitespace(item["alias_name"].get_ref<const std::string &>());
            if (alias_entry.alias_name.empty() || normalize_artist_name(alias_entry.alias_name).empty()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, "'" + item_path + ".alias_name' must not be whitespace-only."});
            }
            const bool has_id = item.contains("artist_id");
            const bool has_canonical_name = item.contains("canonical_artist_name");
            if (has_id) {
                alias_entry.artist_id = item["artist_id"].get<std::string>();
            }
            if (has_canonical_name) {
                const std::string trimmed = utils::trim_unicode_whitespace(item["canonical_artist_name"].get_ref<const std::string &>());
                if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "'" + item_path + ".canonical_artist_name' must not be whitespace-only."});
                }
                alias_entry.canonical_artist_name = trimmed;
            }
            if (!has_id && !has_canonical_name) {
                return ApiResponse::error(
                    {ErrorType::MissingParameter, "'" + item_path + "' must specify 'artist_id' or 'canonical_artist_name'."});
            }
            if (has_id && has_canonical_name) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, "'" + item_path + "' must not specify both 'artist_id' and 'canonical_artist_name'."});
            }
            if (item.contains("source")) {
                const std::string &src_ref = item["source"].get_ref<const std::string &>();
                if (!is_valid_alias_source(src_ref)) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "Invalid alias source at '" + item_path + ".source': " + handlers::truncate_for_error(src_ref)});
                }
                alias_entry.source = src_ref;
            } else {
                alias_entry.source = "manual";
            }
            req.aliases_to_record.push_back(std::move(alias_entry));
        }
    }

    if (params.contains("track_ids")) {
        auto tids = parse_uuid_array(params["track_ids"], "track_ids", true, handlers::kMaxSplitTrackIds);
        if (!tids) {
            return tids.error();
        }
        req.track_ids = std::move(*tids);
    }

    auto res = svc.split_artist(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }
    return ApiResponse::success(ArtistGovernanceService::to_json(res.value()));
}

} // namespace

void register_artist_handlers(CommandRegistry &registry,
                              IArtistRepository &artist_repo,
                              ITrackRepository &track_repo,
                              IAlbumRepository &album_repo,
                              ArtistGovernanceService &governance_service) {
    register_command(registry, "CreateArtist", [&artist_repo](const json &p) { return handle_create_artist(artist_repo, p); });
    register_command(registry, "UpdateArtist", [&artist_repo](const json &p) { return handle_update_artist(artist_repo, p); });
    register_command(registry, "GetArtist", [&artist_repo](const json &p) { return handle_get_artist(artist_repo, p); });
    register_command(registry, "ListArtists", [&artist_repo](const json &p) { return handle_list_artists(artist_repo, p); });
    register_command(registry, "DeleteArtist", [&artist_repo](const json &p) { return handle_delete_artist(artist_repo, p); });
    register_command(registry, "GetArtistTracks", [&track_repo](const json &p) { return handle_get_artist_tracks(track_repo, p); });
    register_command(registry, "GetArtistAlbums", [&album_repo](const json &p) { return handle_get_artist_albums(album_repo, p); });
    register_command(registry, "GetArtistsByName", [&artist_repo](const json &p) { return handle_get_artists_by_name(artist_repo, p); });
    register_command(registry, "artist.list_aliases", [&governance_service](const json &p) { return handle_list_artist_aliases(governance_service, p); });
    register_command(registry, "artist.add_alias", [&governance_service](const json &p) { return handle_add_artist_alias(governance_service, p); });
    register_command(registry, "artist.remove_alias", [&governance_service](const json &p) { return handle_remove_artist_alias(governance_service, p); });
    register_command(registry, "artist.resolve_name", [&governance_service](const json &p) { return handle_resolve_artist_name(governance_service, p); });
    register_command(registry, "artist.preview_merge", [&governance_service](const json &p) { return handle_get_merge_artist_preview(governance_service, p); });
    register_command(registry, "artist.merge", [&governance_service](const json &p) { return handle_merge_artist(governance_service, p); });
    register_command(registry, "artist.split", [&governance_service](const json &p) { return handle_split_artist(governance_service, p); });
}

} // namespace lyra
