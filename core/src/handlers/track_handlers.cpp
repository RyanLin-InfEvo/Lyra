// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "track_handlers.h"

#include <optional>
#include <string>
#include <string_view>
#include <tl/expected.hpp>
#include <utility>

#include "../models/artist_alias.h"
#include "../models/relation_types.h"
#include "../models/track.h"
#include "../services/ingestion_service.h"
#include "../services/repositories/i_track_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/uuid_generator.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

using handlers::truncate_for_error;

template <typename T>
void populate_track_fields(T &dst, const json &params) {
    JsonHelper::assign_if_present(dst.pcm_hash, params, "pcm_hash");
    JsonHelper::assign_if_present(dst.work_id, params, "work_id");
    JsonHelper::assign_if_present(dst.title, params, "title");
    JsonHelper::assign_if_present(dst.recording_year, params, "recording_year");
    JsonHelper::assign_if_present(dst.recording_month, params, "recording_month");
    JsonHelper::assign_if_present(dst.recording_day, params, "recording_day");
    JsonHelper::assign_if_present(dst.recording_location, params, "recording_location");
    JsonHelper::assign_if_present(dst.duration, params, "duration");
    JsonHelper::assign_if_present(dst.isrc, params, "isrc");
    JsonHelper::assign_if_present(dst.musicbrainz_id, params, "musicbrainz_id");
    JsonHelper::assign_if_present(dst.ytm_id, params, "ytm_id");
    JsonHelper::assign_if_present(dst.spotify_id, params, "spotify_id");
}

json handle_create_track(ITrackRepository &track_repo, const json &params) {
    // TODO: Once audio file upload or decoding is implemented, calculate pcm_hash
    // on the server side from the audio payload to prevent client-side manipulation/attacks.
    if (auto err = JsonValidator::validate(params, {{.key = "pcm_hash", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::Sha256Hex},
                                                    {.key = "title", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "work_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false},
                                                    {.key = "recording_year", .expected_type = Type::Year, .is_required = false, .allow_null = false},
                                                    {.key = "recording_month", .expected_type = Type::Month, .is_required = false, .allow_null = false},
                                                    {.key = "recording_day", .expected_type = Type::Day, .is_required = false, .allow_null = false},
                                                    {.key = "recording_location", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "duration", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kUint32Max, .allow_null = false},
                                                    {.key = "isrc", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "musicbrainz_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "ytm_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "spotify_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}});
        err) return *err;

    Track track;
    populate_track_fields(track, params);
    track.id = UuidGenerator::generate_v4();
    auto res = track_repo.insert(track);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["id"] = track.id;
        response["data"]["pcm_hash"] = track.pcm_hash;
        response["data"]["title"] = track.title;
        response["message"] = "Create Track success.";
        return response;
    }
    if (res.error().find("Track not found") != std::string::npos ||
        res.error().find("Track ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, res.error()});
    }
    if (res.error().find("Work not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::WorkNotFound, res.error()});
    }
    if (res.error().find("Audio not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AudioNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_track(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    auto res = track_repo.get(params["id"].get<std::string>());
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Track not found") != std::string::npos ||
        res.error().find("Track ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_track(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{.key = "id", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::UUID},
                                                    {.key = "pcm_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::Sha256Hex, .allow_null = false},
                                                    {.key = "title", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "work_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = true},
                                                    {.key = "recording_year", .expected_type = Type::Year, .is_required = false, .allow_null = false},
                                                    {.key = "recording_month", .expected_type = Type::Month, .is_required = false, .allow_null = false},
                                                    {.key = "recording_day", .expected_type = Type::Day, .is_required = false, .allow_null = false},
                                                    {.key = "recording_location", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "duration", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kUint32Max, .allow_null = false},
                                                    {.key = "isrc", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "musicbrainz_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "ytm_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false},
                                                    {.key = "spotify_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_null = false}});
        err) return *err;

    TrackUpdate update_data;
    update_data.id = params["id"].get<std::string>();
    populate_track_fields(update_data, params);
    if (params.contains("work_id") && params["work_id"].is_null()) {
        update_data.clear_work_id = true;
    }
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = track_repo.update(update_data);
    if (res) {
        json response = ApiResponse::success({{"id", update_data.id}});
        response["message"] = "Update Track success.";
        return response;
    }
    if (res.error().find("Track not found") != std::string::npos ||
        res.error().find("Track ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, res.error()});
    }
    if (res.error().find("Work not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::WorkNotFound, res.error()});
    }
    if (res.error().find("Audio not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AudioNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_list_tracks(ITrackRepository &track_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = track_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_tracks_by_title(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{.key = "title", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}});
        err) return *err;

    auto res = track_repo.get_by_title(params["title"].get<std::string>());
    if (res) return ApiResponse::success(res.value());

    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_get_tracks_by_pcm_hash(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"pcm_hash", Type::String, true, StringFormat::SingleLineText}});
        err) {
        return *err;
    }

    auto trimmed = handlers::trim_required_string(
        params["pcm_hash"].get_ref<const std::string &>(), "pcm_hash");
    if (!trimmed) return trimmed.error();

    if (auto err = JsonValidator::validate(
            json{{"pcm_hash", *trimmed}},
            {{"pcm_hash", Type::String, true, StringFormat::Sha256Hex}});
        err) {
        return *err;
    }

    auto res = track_repo.get_by_pcm_hash(*trimmed);
    if (res) {
        json data;
        data["tracks"] = res.value();
        return ApiResponse::success(data);
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

/**
 * @brief Handles 'ProbeTrackMetadata' to inspect embedded audio tags, acoustic specs, CAS dedup status,
 *        and optional cover thumbnail without mutating the database or CAS storage.
 */
json handle_probe_track_metadata(IngestionService &ingestion_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "source_path", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = 4096},
                     {.key = "include_cover_thumbnail", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "cover_thumbnail_max_dim",
                      .expected_type = Type::Integer,
                      .is_required = false,
                      .min_int = 32,
                      .max_int = 512,
                      .allow_null = false}});
        err) {
        return *err;
    }

    TrackProbeRequest req;
    req.source_path = params["source_path"].get<std::string>();
    req.include_cover_thumbnail = JsonHelper::get_safe<bool>(params, "include_cover_thumbnail", false);
    req.cover_thumbnail_max_dim = JsonHelper::get_safe<int>(params, "cover_thumbnail_max_dim", 128);

    auto res = ingestion_service.probe_track_metadata(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json response_data;
    response_data["source_path"] = val.source_path;
    response_data["file_name"] = val.file_name;
    response_data["fallback_title"] = val.fallback_title;
    response_data["file_size"] = val.file_size;
    response_data["file_hash"] = val.file_hash;
    response_data["already_in_cas"] = val.already_in_cas;

    response_data["duration"] = val.duration;
    response_data["sample_rate"] = val.sample_rate;
    response_data["channels"] = val.channels;
    response_data["bit_depth"] = val.bit_depth;
    response_data["format"] = val.format;

    response_data["title"] = val.title.has_value() ? json(*val.title) : json(nullptr);
    response_data["artist"] = val.artist.has_value() ? json(*val.artist) : json(nullptr);
    response_data["raw_artists"] = val.raw_artists;
    response_data["album_artist"] =
        val.album_artist.has_value() ? json(*val.album_artist) : json(nullptr);
    response_data["composer"] = val.composer.has_value() ? json(*val.composer) : json(nullptr);
    response_data["album"] = val.album.has_value() ? json(*val.album) : json(nullptr);
    response_data["raw_artist"] = val.raw_artist.has_value() ? json(*val.raw_artist) : json(nullptr);
    response_data["raw_title"] = val.raw_title.has_value() ? json(*val.raw_title) : json(nullptr);
    response_data["raw_album"] = val.raw_album.has_value() ? json(*val.raw_album) : json(nullptr);
    response_data["date"] = val.date.has_value() ? json(*val.date) : json(nullptr);
    response_data["recording_year"] = val.recording_year.has_value() ? json(*val.recording_year) : json(nullptr);
    response_data["recording_month"] = val.recording_month.has_value() ? json(*val.recording_month) : json(nullptr);
    response_data["recording_day"] = val.recording_day.has_value() ? json(*val.recording_day) : json(nullptr);
    response_data["track_number"] = val.track_number.has_value() ? json(*val.track_number) : json(nullptr);
    response_data["parsed_track_position"] =
        val.parsed_track_position.has_value() ? json(*val.parsed_track_position) : json(nullptr);

    response_data["has_cover_art"] = val.has_cover_art;
    response_data["cover_width"] = val.cover_width.has_value() ? json(*val.cover_width) : json(nullptr);
    response_data["cover_height"] = val.cover_height.has_value() ? json(*val.cover_height) : json(nullptr);
    response_data["cover_codec"] = val.cover_codec.has_value() ? json(*val.cover_codec) : json(nullptr);
    response_data["cover_thumbnail_base64"] =
        val.cover_thumbnail_base64.has_value() ? json(*val.cover_thumbnail_base64) : json(nullptr);
    response_data["cover_thumbnail_mime"] =
        val.cover_thumbnail_mime.has_value() ? json(*val.cover_thumbnail_mime) : json(nullptr);

    json lyrics_json = json::array();
    for (const auto &lyr : val.embedded_lyrics) {
        lyrics_json.push_back({
            {"language", lyr.language},
            {"format", lyr.format},
            {"line_count", lyr.line_count},
            {"preview", lyr.preview},
        });
    }
    response_data["embedded_lyrics"] = std::move(lyrics_json);

    return ApiResponse::success(response_data);
}

/**
 * @brief Handles 'ImportTrack' to ingest an audio file into CAS and create Track/Artist/Album metadata.
 *
 * UI Usage Notes:
 * - Pre-import toggles: Pass optional boolean flags (`import_embedded_title`, `import_embedded_artist`,
 *   `import_embedded_album`, `import_embedded_date`, `import_embedded_cover`, `import_embedded_lyrics`,
 *   all defaulting to `true`) to match the UI preview table checkboxes for which embedded tags to import.
 * - Sibling `.lrc` sidecar files on disk are intentionally NOT scanned by Core; UI should handle sidecar
 *   discovery/encoding conversion and call `text.save` after user confirmation.
 * - Post-import undo: `data.imported_texts` lists every `Text` metadata record auto-attached during import
 *   (may be empty). UI can display a toast/banner and let the user remove any unwanted item via `text.unlink`.
 */
tl::expected<SetTrackArtistInput, json> parse_track_artist_entry(
    const json &item,
    const std::string &item_path,
    bool require_role) {
    if (!item.is_object()) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue, "'" + item_path + "' must be a JSON object."}));
    }

    if (auto err = JsonValidator::validate(
            item,
            {{.key = "role",
              .expected_type = Type::String,
              .is_required = require_role,
              .string_format = StringFormat::SingleLineText,
              .allow_null = false}},
            item_path);
        err) {
        return tl::unexpected(*err);
    }

    SetTrackArtistInput entry;
    if (item.contains("role")) {
        const std::string &role_str = item["role"].get_ref<const std::string &>();
        auto role_opt = ArtistRoleMapper::from_string(role_str);
        if (!role_opt) {
            return tl::unexpected(ApiResponse::error(
                {ErrorType::InvalidValue,
                 "Invalid artist role at '" + item_path + ".role': " + truncate_for_error(role_str)}));
        }
        entry.role = *role_opt;
    } else {
        entry.role = ArtistRole::Main;
    }

    bool has_id = false;
    bool has_name = false;

    if (item.contains("artist_id")) {
        if (auto err = JsonValidator::validate(
                item,
                {{.key = "artist_id",
                  .expected_type = Type::String,
                  .is_required = true,
                  .string_format = StringFormat::UUID,
                  .allow_null = false}},
                item_path);
            err) {
            return tl::unexpected(*err);
        }
        entry.artist_id = item["artist_id"].get<std::string>();
        has_id = true;
    }

    if (item.contains("name")) {
        if (auto err = JsonValidator::validate(
                item,
                {{.key = "name",
                  .expected_type = Type::String,
                  .is_required = true,
                  .string_format = StringFormat::SingleLineText,
                  .max_length = handlers::kMaxSingleLineFieldLength,
                  .allow_null = false}},
                item_path);
            err) {
            return tl::unexpected(*err);
        }
        const std::string trimmed =
            utils::trim_unicode_whitespace(item["name"].get_ref<const std::string &>());
        if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
            return tl::unexpected(ApiResponse::error(
                {ErrorType::InvalidValue, "'" + item_path + ".name' must not be whitespace-only."}));
        }
        entry.name = trimmed;
        has_name = true;
    }

    if (!has_id && !has_name) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::MissingParameter, "'" + item_path + "' must specify 'artist_id' or 'name'."}));
    }
    if (has_id && has_name) {
        return tl::unexpected(ApiResponse::error(
            {ErrorType::InvalidValue,
             "'" + item_path + "' must not specify both 'artist_id' and 'name'."}));
    }

    if (item.contains("position")) {
        if (item["position"].is_null() || !item["position"].is_number_integer() ||
            item["position"].is_boolean()) {
            return tl::unexpected(ApiResponse::error(
                {ErrorType::InvalidValue, "'" + item_path + ".position' must be an integer."}));
        }
        auto pos_i64 = JsonHelper::try_get_int64(item["position"]);
        if (!pos_i64 || *pos_i64 < 0 || *pos_i64 > handlers::kIntMax) {
            const std::string msg =
                (pos_i64 && *pos_i64 < 0)
                    ? "'" + item_path + ".position' must be >= 0."
                    : "'" + item_path + ".position' must be between 0 and " +
                          std::to_string(handlers::kIntMax) + ".";
            return tl::unexpected(ApiResponse::error({ErrorType::OutOfRange, msg}));
        }
        entry.position = static_cast<int>(*pos_i64);
    }

    return entry;
}

json handle_import_track(IngestionService &ingestion_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{.key = "source_path", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = 4096},
                     {.key = "source_type", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength, .allow_empty = true, .allow_null = false},
                     {.key = "note", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::MultilineText, .allow_empty = true, .allow_null = false},
                     {.key = "import_embedded_title", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "import_embedded_artist", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "import_embedded_album", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "import_embedded_date", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "import_embedded_cover", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "import_embedded_lyrics", .expected_type = Type::Boolean, .is_required = false, .allow_null = false},
                     {.key = "import_embedded_track_number", .expected_type = Type::Boolean, .is_required = false, .allow_null = false}});
        err) return *err;

    TrackImportRequest req;
    req.source_path = params["source_path"].get<std::string>();
    req.source_type = JsonHelper::get_safe<std::string>(params, "source_type", "");
    req.note = JsonHelper::get_safe<std::string>(params, "note", "");
    req.import_embedded_title = JsonHelper::get_safe<bool>(params, "import_embedded_title", true);
    req.import_embedded_artist = JsonHelper::get_safe<bool>(params, "import_embedded_artist", true);
    req.import_embedded_album = JsonHelper::get_safe<bool>(params, "import_embedded_album", true);
    req.import_embedded_date = JsonHelper::get_safe<bool>(params, "import_embedded_date", true);
    req.import_embedded_cover = JsonHelper::get_safe<bool>(params, "import_embedded_cover", true);
    req.import_embedded_lyrics = JsonHelper::get_safe<bool>(params, "import_embedded_lyrics", true);
    req.import_embedded_track_number = JsonHelper::get_safe<bool>(params, "import_embedded_track_number", true);

    // Optional Phase 2 override fields (fail-fast validation)
    static constexpr const char *kOverrideStrKeys[] = {
        "title_override",
        "album_override",
        "work_override",
    };
    for (const char *key : kOverrideStrKeys) {
        if (params.contains(key)) {
            if (params[key].is_null() || !params[key].is_string()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, std::string("Value of key '") + key + "' must be a non-empty string."});
            }
            if (auto err = JsonValidator::validate(
                    params, {{.key = key, .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}});
                err) {
                return *err;
            }
            const std::string trimmed = utils::trim_unicode_whitespace(params[key].get_ref<const std::string &>());
            if (trimmed.empty()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, std::string("Value of key '") + key + "' must not be whitespace-only."});
            }
            if (std::string_view(key) == "title_override") req.title_override = trimmed;
            else if (std::string_view(key) == "album_override") req.album_override = trimmed;
            else if (std::string_view(key) == "work_override") req.work_override = trimmed;
        }
    }

    if (params.contains("track_number_override")) {
        if (params["track_number_override"].is_null() ||
            !params["track_number_override"].is_number_integer() ||
            params["track_number_override"].is_boolean()) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "Value of key 'track_number_override' must be an integer >= 1."});
        }
        auto val_i64 = JsonHelper::try_get_int64(params["track_number_override"]);
        if (!val_i64 || *val_i64 < 1 || *val_i64 > handlers::kIntMax) {
            const std::string msg =
                (val_i64 && *val_i64 < 1)
                    ? "Value of key 'track_number_override' must be >= 1."
                    : "Value of key 'track_number_override' must be between 1 and " +
                          std::to_string(handlers::kIntMax) + ".";
            return ApiResponse::error({ErrorType::OutOfRange, msg});
        }
        req.track_number_override = static_cast<int>(*val_i64);
    }

    if (params.contains("artists_override")) {
        if (params["artists_override"].is_null() || !params["artists_override"].is_array()) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "Value of key 'artists_override' must be an array."});
        }
        if (params["artists_override"].size() > handlers::kMaxTrackArtists) {
            return ApiResponse::error(
                {ErrorType::OutOfRange, "Value of key 'artists_override' exceeds maximum allowed count of " +
                                            std::to_string(handlers::kMaxTrackArtists) + "."});
        }
        std::vector<SetTrackArtistInput> artists_override;
        artists_override.reserve(params["artists_override"].size());
        for (size_t i = 0; i < params["artists_override"].size(); ++i) {
            const std::string item_path = "artists_override[" + std::to_string(i) + "]";
            auto entry_res = parse_track_artist_entry(params["artists_override"][i], item_path, /*require_role=*/false);
            if (!entry_res) {
                return entry_res.error();
            }
            artists_override.push_back(std::move(*entry_res));
        }
        req.artists_override = std::move(artists_override);
    }

    if (params.contains("aliases_to_record")) {
        if (params["aliases_to_record"].is_null() || !params["aliases_to_record"].is_array()) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "Value of key 'aliases_to_record' must be an array."});
        }
        if (params["aliases_to_record"].size() > handlers::kMaxAliasesPerRequest) {
            return ApiResponse::error(
                {ErrorType::OutOfRange, "Value of key 'aliases_to_record' exceeds maximum allowed count of " +
                                            std::to_string(handlers::kMaxAliasesPerRequest) + "."});
        }
        for (size_t i = 0; i < params["aliases_to_record"].size(); ++i) {
            const auto &item = params["aliases_to_record"][i];
            const std::string item_path = "aliases_to_record[" + std::to_string(i) + "]";
            if (!item.is_object()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, "'" + item_path + "' must be an object."});
            }
            if (auto err = JsonValidator::validate(
                    item, {{.key = "alias_name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}}, item_path);
                err) {
                return *err;
            }
            AliasRecordInput alias_entry;
            alias_entry.alias_name = utils::trim_unicode_whitespace(item["alias_name"].get_ref<const std::string &>());
            if (alias_entry.alias_name.empty() || normalize_artist_name(alias_entry.alias_name).empty()) {
                return ApiResponse::error(
                    {ErrorType::InvalidValue, "'" + item_path + ".alias_name' must not be whitespace-only."});
            }
            bool has_id = false;
            bool has_canonical_name = false;
            if (item.contains("artist_id")) {
                if (item["artist_id"].is_null() || !item["artist_id"].is_string()) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "'" + item_path + ".artist_id' must be a valid UUID string."});
                }
                if (auto err = JsonValidator::validate(
                        item, {{"artist_id", Type::String, true, StringFormat::UUID}}, item_path);
                    err) {
                    return *err;
                }
                alias_entry.artist_id = item["artist_id"].get<std::string>();
                has_id = true;
            }
            if (item.contains("canonical_artist_name")) {
                if (item["canonical_artist_name"].is_null() || !item["canonical_artist_name"].is_string()) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "'" + item_path + ".canonical_artist_name' must be a non-empty string."});
                }
                if (auto err = JsonValidator::validate(
                        item, {{.key = "canonical_artist_name", .expected_type = Type::String, .is_required = true, .string_format = StringFormat::SingleLineText, .max_length = handlers::kMaxSingleLineFieldLength}}, item_path);
                    err) {
                    return *err;
                }
                const std::string trimmed = utils::trim_unicode_whitespace(item["canonical_artist_name"].get_ref<const std::string &>());
                if (trimmed.empty() || normalize_artist_name(trimmed).empty()) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "'" + item_path + ".canonical_artist_name' must not be whitespace-only."});
                }
                alias_entry.canonical_artist_name = trimmed;
                has_canonical_name = true;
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
                if (item["source"].is_null() || !item["source"].is_string()) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "'" + item_path + ".source' must be a valid source string."});
                }
                alias_entry.source = item["source"].get<std::string>();
                if (!is_valid_alias_source(alias_entry.source)) {
                    return ApiResponse::error(
                        {ErrorType::InvalidValue, "Invalid alias source at '" + item_path + ".source': " + truncate_for_error(alias_entry.source)});
                }
            } else {
                alias_entry.source = "import";
            }
            req.aliases_to_record.push_back(std::move(alias_entry));
        }
    }

    auto res = ingestion_service.import_track(req);
    if (!res) {
        return ApiResponse::error(res.error());
    }

    const auto &val = res.value();
    json response_data;
    response_data["track_id"] = val.track_id;
    response_data["pcm_hash"] = val.pcm_hash;
    response_data["title"] = val.title;
    if (val.artist_id.has_value()) response_data["artist_id"] = *val.artist_id;
    if (!val.artist_ids.empty()) response_data["artist_ids"] = val.artist_ids;
    if (val.album_id.has_value()) response_data["album_id"] = *val.album_id;
    if (val.work_id.has_value()) response_data["work_id"] = *val.work_id;
    if (val.cover_image_hash.has_value()) response_data["cover_image_hash"] = *val.cover_image_hash;

    json imported_texts_json = json::array();
    for (const auto &t : val.imported_texts) {
        imported_texts_json.push_back(t);
    }
    response_data["imported_texts"] = std::move(imported_texts_json);

    return ApiResponse::success(response_data);
}

json track_artists_to_json(const std::vector<TrackArtistCredit> &credits) {
    json arr = json::array();
    for (const auto &c : credits) {
        arr.push_back({
            {"artist_id", c.artist_id},
            {"name", c.name},
            {"role", c.role},
            {"position", c.position.has_value() ? json(*c.position) : json(nullptr)},
        });
    }
    return arr;
}

json handle_get_track_artists(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"track_id", Type::String, true, StringFormat::UUID}});
        err) {
        return *err;
    }

    const std::string track_id = params["track_id"].get<std::string>();
    auto res = track_repo.get_artists(track_id);
    if (res) {
        return ApiResponse::success({
            {"track_id", track_id},
            {"artists", track_artists_to_json(res.value())},
        });
    }
    return ApiResponse::error(res.error());
}

json handle_set_track_artists(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"track_id", Type::String, true, StringFormat::UUID},
                     {"artists", Type::Array, true}});
        err) {
        return *err;
    }

    const std::string track_id = params["track_id"].get<std::string>();
    const auto &artists_json = params["artists"];
    if (artists_json.size() > handlers::kMaxTrackArtists) {
        return ApiResponse::error(
            {ErrorType::OutOfRange, "Value of key 'artists' exceeds maximum allowed count of " +
                                        std::to_string(handlers::kMaxTrackArtists) + "."});
    }
    std::vector<SetTrackArtistInput> entries;
    entries.reserve(artists_json.size());

    for (size_t i = 0; i < artists_json.size(); ++i) {
        const std::string item_path = "artists[" + std::to_string(i) + "]";
        auto entry_res = parse_track_artist_entry(artists_json[i], item_path, /*require_role=*/true);
        if (!entry_res) {
            return entry_res.error();
        }
        entries.push_back(std::move(*entry_res));
    }

    auto res = track_repo.set_artists(track_id, entries);
    if (res) {
        return ApiResponse::success({
            {"track_id", track_id},
            {"artists", track_artists_to_json(res.value())},
        });
    }
    return ApiResponse::error(res.error());
}

json handle_add_track_artist(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, true, StringFormat::UUID},
                                                    {"artist_id", Type::String, true, StringFormat::UUID},
                                                    {"role", Type::String, true, StringFormat::SingleLineText},
                                                    {.key = "position", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax, .allow_null = false}});
        err) return *err;

    std::string role_str = params["role"].get<std::string>();
    auto role_opt = ArtistRoleMapper::from_string(role_str);
    if (!role_opt) {
        return ApiResponse::error({ErrorType::InvalidValue, "Invalid artist role: " + truncate_for_error(role_str)});
    }

    TrackArtistParams track_artist;
    track_artist.track_id = params["track_id"].get<std::string>();
    track_artist.artist_id = params["artist_id"].get<std::string>();
    track_artist.role = *role_opt;
    track_artist.position = JsonHelper::get_optional<int>(params, "position");
    auto res = track_repo.add_artist(track_artist);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["track_id"] = track_artist.track_id;
        response["data"]["artist_id"] = track_artist.artist_id;
        if (track_artist.role)
            response["data"]["role"] = *track_artist.role;
        if (track_artist.position)
            response["data"]["position"] = *track_artist.position;
        response["message"] = "Add Track_Artist success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Track not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, err_msg});
    } else if (err_msg.find("Artist not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::ArtistNotFound, err_msg});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_remove_track_artist(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, true, StringFormat::UUID},
                                                    {"artist_id", Type::String, true, StringFormat::UUID}});
        err) return *err;

    const std::string track_id = params["track_id"].get<std::string>();
    const std::string artist_id = params["artist_id"].get<std::string>();
    auto res = track_repo.remove_artist(track_id, artist_id);
    if (res) {
        json response;
        response["code"] = 200;
        response["message"] = "Remove Track_Artist success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Relation not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::RelationNotFound, "Relation between Track and Artist not found."});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_update_track_artist(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, true, StringFormat::UUID},
                                                    {"artist_id", Type::String, true, StringFormat::UUID},
                                                    {.key = "role", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_null = false},
                                                    {.key = "position", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax, .allow_null = false}});
        err) return *err;

    std::optional<ArtistRole> role_opt;
    if (auto role_str = JsonHelper::get_optional<std::string>(params, "role")) {
        role_opt = ArtistRoleMapper::from_string(*role_str);
        if (!role_opt) {
            return ApiResponse::error({ErrorType::InvalidValue, "Invalid artist role: " + truncate_for_error(*role_str)});
        }
    }

    auto pos_opt = JsonHelper::get_optional<int>(params, "position");
    if (!role_opt.has_value() && !pos_opt.has_value()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    TrackArtistParams track_artist;
    track_artist.track_id = params["track_id"].get<std::string>();
    track_artist.artist_id = params["artist_id"].get<std::string>();
    track_artist.role = role_opt;
    track_artist.position = pos_opt;
    auto res = track_repo.update_artist(track_artist);
    if (res) {
        json response;
        response["code"] = 200;
        response["data"]["track_id"] = track_artist.track_id;
        response["data"]["artist_id"] = track_artist.artist_id;
        if (track_artist.role)
            response["data"]["role"] = *track_artist.role;
        if (track_artist.position)
            response["data"]["position"] = *track_artist.position;
        response["message"] = "Update Track_Artist success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Relation not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::RelationNotFound, "Relation between Track and Artist not found."});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_add_track_album(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, true, StringFormat::UUID},
                                                    {"album_id", Type::String, true, StringFormat::UUID},
                                                    {.key = "position", .expected_type = Type::Integer, .is_required = false, .min_int = handlers::kIntMin, .max_int = handlers::kIntMax, .allow_null = false},
                                                    {.key = "disc_number", .expected_type = Type::Integer, .is_required = false, .min_int = 1, .max_int = handlers::kIntMax, .allow_null = false}});
        err) return *err;

    TrackAlbumParams track_album;
    track_album.track_id = params["track_id"].get<std::string>();
    track_album.album_id = params["album_id"].get<std::string>();
    track_album.position = JsonHelper::get_optional<int>(params, "position");
    track_album.disc_number = JsonHelper::get_optional<int>(params, "disc_number");
    auto res = track_repo.add_album(track_album);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["track_id"] = track_album.track_id;
        response["data"]["album_id"] = track_album.album_id;
        if (track_album.position)
            response["data"]["position"] = *track_album.position;
        if (track_album.disc_number)
            response["data"]["disc_number"] = *track_album.disc_number;
        response["message"] = "Add Track_Album success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Track not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, err_msg});
    } else if (err_msg.find("Album not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AlbumNotFound, err_msg});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_remove_track_album(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, true, StringFormat::UUID},
                                                    {.key = "album_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_null = false}});
        err) return *err;

    const std::string track_id = params["track_id"].get<std::string>();
    auto album_id_opt = JsonHelper::get_optional<std::string>(params, "album_id");
    auto res = album_id_opt.has_value() ? track_repo.remove_album(track_id, *album_id_opt)
                                        : track_repo.remove_all_albums(track_id);
    if (res) {
        json response;
        response["code"] = 200;
        response["message"] = "Remove Track_Album success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Track not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::TrackNotFound, err_msg});
    }
    if (err_msg.find("Relation not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::RelationNotFound, "Relation between Track and Album not found."});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_update_track_album(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, {{"track_id", Type::String, true, StringFormat::UUID},
                                                    {"album_id", Type::String, true, StringFormat::UUID},
                                                    {.key = "position", .expected_type = Type::Integer, .is_required = false, .min_int = handlers::kIntMin, .max_int = handlers::kIntMax, .allow_null = false},
                                                    {.key = "disc_number", .expected_type = Type::Integer, .is_required = false, .min_int = 1, .max_int = handlers::kIntMax, .allow_null = true}});
        err) return *err;

    const bool has_position = JsonHelper::has_value(params, "position");
    const bool has_disc_key = params.contains("disc_number");
    const bool clear_disc = has_disc_key && params["disc_number"].is_null();
    const bool has_disc_val = JsonHelper::has_value(params, "disc_number");
    if (!has_position && !has_disc_key) {
        return ApiResponse::error({ErrorType::MissingParameter, "Must provide 'position' or 'disc_number'."});
    }

    TrackAlbumParams track_album;
    track_album.track_id = params["track_id"].get<std::string>();
    track_album.album_id = params["album_id"].get<std::string>();
    if (has_position) {
        track_album.position = params["position"].get<int>();
    }
    if (clear_disc) {
        track_album.clear_disc_number = true;
    } else if (has_disc_val) {
        track_album.disc_number = params["disc_number"].get<int>();
    }
    auto res = track_repo.update_album(track_album);
    if (res) {
        json response;
        response["code"] = 200;
        response["data"]["track_id"] = track_album.track_id;
        response["data"]["album_id"] = track_album.album_id;
        if (track_album.position)
            response["data"]["position"] = *track_album.position;
        if (track_album.clear_disc_number)
            response["data"]["disc_number"] = nullptr;
        else if (track_album.disc_number)
            response["data"]["disc_number"] = *track_album.disc_number;
        response["message"] = "Update Track_Album success.";
        return response;
    }
    std::string err_msg = res.error();
    if (err_msg.find("Relation not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::RelationNotFound, "Relation between Track and Album not found."});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err_msg});
}

json handle_delete_track(ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"id", Type::String, true, StringFormat::SingleLineText}});
        err) {
        return *err;
    }
    auto trimmed = handlers::trim_required_string(
        params["id"].get_ref<const std::string &>(), "id");
    if (!trimmed) {
        return trimmed.error();
    }
    const std::string track_id = std::move(*trimmed);
    if (auto err = JsonValidator::validate(
            json{{"id", track_id}},
            {{"id", Type::String, true, StringFormat::UUID}});
        err) {
        return *err;
    }
    auto res = track_repo.delete_track(track_id);
    if (res) {
        json response = ApiResponse::success({{"id", track_id}});
        response["message"] = "Delete Track success.";
        return response;
    }
    if (res.error().starts_with("Track not found")) {
        return ApiResponse::error({ErrorType::TrackNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

} // namespace

void register_track_handlers(CommandRegistry &registry,
                             ITrackRepository &track_repo,
                             IngestionService &ingestion_service) {
    register_command(registry, "CreateTrack", [&track_repo](const json &p) { return handle_create_track(track_repo, p); });
    register_command(registry, "UpdateTrack", [&track_repo](const json &p) { return handle_update_track(track_repo, p); });
    register_command(registry, "GetTrack", [&track_repo](const json &p) { return handle_get_track(track_repo, p); });
    register_command(registry, "ListTracks", [&track_repo](const json &p) { return handle_list_tracks(track_repo, p); });
    register_command(registry, "GetTracksByTitle", [&track_repo](const json &p) { return handle_get_tracks_by_title(track_repo, p); });
    register_command(registry, "track.get_by_pcm_hash", [&track_repo](const json &p) { return handle_get_tracks_by_pcm_hash(track_repo, p); });
    register_command(registry, "ProbeTrackMetadata", [&ingestion_service](const json &p) { return handle_probe_track_metadata(ingestion_service, p); });
    register_command(registry, "ImportTrack", [&ingestion_service](const json &p) { return handle_import_track(ingestion_service, p); });
    register_command(registry, "track.get_artists", [&track_repo](const json &p) { return handle_get_track_artists(track_repo, p); });
    register_command(registry, "track.set_artists", [&track_repo](const json &p) { return handle_set_track_artists(track_repo, p); });
    register_command(registry, "AddTrackArtist", [&track_repo](const json &p) { return handle_add_track_artist(track_repo, p); });
    register_command(registry, "RemoveTrackArtist", [&track_repo](const json &p) { return handle_remove_track_artist(track_repo, p); });
    register_command(registry, "UpdateTrackArtist", [&track_repo](const json &p) { return handle_update_track_artist(track_repo, p); });
    register_command(registry, "AddTrackAlbum", [&track_repo](const json &p) { return handle_add_track_album(track_repo, p); });
    register_command(registry, "RemoveTrackAlbum", [&track_repo](const json &p) { return handle_remove_track_album(track_repo, p); });
    register_command(registry, "UpdateTrackAlbum", [&track_repo](const json &p) { return handle_update_track_album(track_repo, p); });
    register_command(registry, "track.delete", [&track_repo](const json &p) { return handle_delete_track(track_repo, p); });
}

} // namespace lyra
