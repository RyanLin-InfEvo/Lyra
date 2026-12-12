// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "playback_handlers.h"

#include <cmath>
#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <system_error>
#include <tl/expected.hpp>
#include <utility>
#include <vector>

#include "../services/configuration_service.h"
#include "../services/playback_service.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "../utils/utf8_helper.h"
#include "handler_helpers.h"
#include "playback_error_mapper.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

tl::expected<PlaybackTarget, json> parse_playback_target(const json &p, std::string_view missing_message) {
    if (auto empty_err = handlers::reject_empty_string_keys(p, {{"file_path", "file_path"},
                                                                {"file_hash", "file_hash"},
                                                                {"asset_id", "file_hash"},
                                                                {"track_id", "track_id"},
                                                                {"id", "track_id"},
                                                                {"pcm_hash", "pcm_hash"},
                                                                {"audio_id", "pcm_hash"}})) {
        return tl::unexpected(*empty_err);
    }

    if (auto file_path = JsonHelper::get_optional<std::string>(p, "file_path")) {
        std::error_code ec;
        if (!std::filesystem::is_regular_file(*file_path, ec) || ec) {
            return tl::unexpected(ApiResponse::error(Error{ErrorType::NotFound, "Audio file does not exist on disk: " + *file_path}));
        }
        return PlaybackTarget::from_file(*file_path);
    }
    if (auto file_hash = JsonHelper::get_first_optional<std::string>(p, {"file_hash", "asset_id"})) {
        return PlaybackTarget::from_asset(*file_hash);
    }
    if (auto track_id = JsonHelper::get_first_optional<std::string>(p, {"track_id", "id"})) {
        return PlaybackTarget::from_track(*track_id);
    }
    if (auto pcm_hash = JsonHelper::get_first_optional<std::string>(p, {"pcm_hash", "audio_id"})) {
        return PlaybackTarget::from_audio(*pcm_hash);
    }
    return tl::unexpected(ApiResponse::error(Error{ErrorType::MissingParameter, std::string(missing_message)}));
}

json handle_audio_play(PlaybackService &playback_service, const json &p) {
    // Play a file_path, track_id, id, asset_id, or audio_id
    if (auto err = JsonValidator::validate(
            p, {{"start_position", Type::Number, false},
                {"start_position_seconds", Type::Number, false},
                {"preferred_format", Type::String, false, StringFormat::SingleLineText},
                {"format", Type::String, false, StringFormat::SingleLineText},
                {"pin_version", Type::Boolean, false},
                {.key = "file_path", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                {.key = "file_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                {.key = "asset_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                {.key = "track_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_empty = true},
                {.key = "id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_empty = true},
                {.key = "pcm_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                {.key = "audio_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true}});
        err) return *err;

    auto target_res = parse_playback_target(
        p, "Missing 'file_path', 'track_id', 'id', 'asset_id', or 'audio_id' parameter");
    if (!target_res) {
        return target_res.error();
    }

    PlaybackOptions options;
    if (auto start_pos = JsonHelper::get_first_optional<double>(p, {"start_position", "start_position_seconds"})) {
        options.start_position_seconds = *start_pos;
    }
    options.preferred_format = JsonHelper::get_first_optional<std::string>(p, {"preferred_format", "format"});
    options.pin_version = JsonHelper::get_safe<bool>(p, "pin_version", false);

    if (auto play_res = playback_service.play(*target_res, options); !play_res) {
        return handlers::api_error_from_playback_error(play_res.error(), target_res->type);
    }

    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_pause(PlaybackService &playback_service, [[maybe_unused]] const json &p) {
    if (!playback_service.pause()) {
        return ApiResponse::error(Error{
            ErrorType::InvalidValue,
            "Cannot pause playback: audio is not playing"});
    }
    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_resume(PlaybackService &playback_service, [[maybe_unused]] const json &p) {
    if (auto res = playback_service.resume(); !res) {
        return handlers::api_error_from_playback_error(res.error(), std::nullopt);
    }
    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_seek(PlaybackService &playback_service, const json &p) {
    const json *pos_val = JsonHelper::find_value(p, "position");
    if (pos_val) {
        if (!pos_val->is_number()) {
            return ApiResponse::error(Error{ErrorType::InvalidValue, "'position' must be a number"});
        }
        if (!std::isfinite(pos_val->get<double>())) {
            return ApiResponse::error(Error{ErrorType::InvalidValue, "'position' must be a finite number"});
        }
    }
    const json *pos_sec_val = JsonHelper::find_value(p, "position_seconds");
    if (pos_sec_val) {
        if (!pos_sec_val->is_number()) {
            return ApiResponse::error(Error{ErrorType::InvalidValue, "'position_seconds' must be a number"});
        }
        if (!std::isfinite(pos_sec_val->get<double>())) {
            return ApiResponse::error(Error{ErrorType::InvalidValue, "'position_seconds' must be a finite number"});
        }
    }
    const json *rel_val = JsonHelper::find_value(p, "relative");
    if (rel_val && !rel_val->is_boolean()) {
        return ApiResponse::error(Error{ErrorType::InvalidValue, "'relative' parameter must be a boolean"});
    }

    auto pos_opt = JsonHelper::get_first_optional<double>(p, {"position", "position_seconds"});
    if (!pos_opt) {
        if (p.contains("position") && !p.contains("position_seconds")) {
            return ApiResponse::error(Error{ErrorType::MissingParameter, "Missing required parameter: position"});
        }
        if (p.contains("position_seconds") && !p.contains("position")) {
            return ApiResponse::error(Error{ErrorType::MissingParameter, "Missing required parameter: position_seconds"});
        }
        return ApiResponse::error(Error{ErrorType::MissingParameter, "Missing required parameter: 'position' or 'position_seconds'"});
    }

    double pos = *pos_opt;
    bool relative = JsonHelper::get_safe<bool>(p, "relative", false);

    if (!playback_service.seek(pos, relative)) {
        return ApiResponse::error(Error{
            ErrorType::InvalidValue,
            "Cannot seek playback: no active audio stream"});
    }
    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_stop(PlaybackService &playback_service, [[maybe_unused]] const json &p) {
    playback_service.stop();
    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_set_volume(PlaybackService &playback_service,
                             ConfigurationService &configuration_service,
                             const json &p) {
    const json *vol_val = JsonHelper::find_value(p, "volume");
    if (!vol_val) {
        return ApiResponse::error(Error{ErrorType::MissingParameter, "Missing required parameter: volume"});
    }
    if (!vol_val->is_number()) {
        return ApiResponse::error(Error{ErrorType::InvalidValue, "Invalid type for parameter 'volume': expected number"});
    }
    const double vol = vol_val->get<double>();
    if (auto res = configuration_service.update_config(json{{"audio", {{"volume", vol}}}}); !res) {
        return res.error();
    }
    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_get_state(PlaybackService &playback_service, [[maybe_unused]] const json &p) {
    return ApiResponse::success(playback_service.get_state_json());
}

json handle_audio_compare_versions(PlaybackService &playback_service, const json &p) {
    if (auto err = JsonValidator::validate(
            p, {{"preferred_format", Type::String, false, StringFormat::SingleLineText},
                {"format", Type::String, false, StringFormat::SingleLineText},
                {.key = "track_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_empty = true},
                {"pcm_hashes", Type::Array, false}});
        err) return *err;

    PlaybackOptions options;
    options.preferred_format = JsonHelper::get_first_optional<std::string>(p, {"preferred_format", "format"});

    tl::expected<VersionComparisonResult, PlaybackError> cmp_res;
    auto track_id = JsonHelper::get_optional<std::string>(p, "track_id");
    if (track_id && track_id->empty()) {
        return ApiResponse::error({ErrorType::MissingParameter, "track_id cannot be empty"});
    }

    std::vector<std::string> hashes;
    const json *pcm_hashes_val = JsonHelper::find_value(p, "pcm_hashes");
    if (pcm_hashes_val) {
        if (pcm_hashes_val->empty()) {
            return ApiResponse::error({ErrorType::MissingParameter, "pcm_hashes cannot be empty"});
        }
        hashes.reserve(pcm_hashes_val->size());
        for (const auto &item : *pcm_hashes_val) {
            if (!item.is_string()) {
                return ApiResponse::error({ErrorType::InvalidValue, "pcm_hashes items must be strings"});
            }
            const std::string &h = item.get_ref<const std::string &>();
            if (h.empty() || !utils::is_valid_utf8(h) || utils::contains_control_chars(h, false)) {
                return ApiResponse::error({ErrorType::InvalidValue, "pcm_hashes items must be non-empty valid UTF-8 without control characters"});
            }
            hashes.push_back(h);
        }
    }

    if (track_id) {
        cmp_res = playback_service.compare_versions(PlaybackTarget::from_track(*track_id), options);
    } else if (pcm_hashes_val) {
        cmp_res = playback_service.compare_versions(hashes, options);
    } else {
        return ApiResponse::error({ErrorType::MissingParameter, "Missing 'pcm_hashes' or 'track_id' parameter"});
    }

    if (!cmp_res) {
        PlaybackTargetType target_type = track_id.has_value() ? PlaybackTargetType::Track : PlaybackTargetType::Audio;
        return handlers::api_error_from_playback_error(cmp_res.error(), target_type);
    }

    json versions_array = json::array();
    for (const auto &v : cmp_res->versions) {
        json item;
        item["pcm_hash"] = v.pcm_hash;
        item["format"] = v.format;
        item["quality_score"] = v.quality_score;
        item["is_lossless"] = v.is_lossless;
        item["file_size"] = v.file_size;
        item["is_master"] = v.is_master;
        versions_array.push_back(item);
    }

    return ApiResponse::success({{"recommended_master", cmp_res->recommended_master},
                                 {"versions", versions_array}});
}

json handle_audio_get_waveform(PlaybackService &playback_service, const json &p) {
    if (auto err = JsonValidator::validate(
            p, {{.key = "track_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_empty = true},
                {.key = "pcm_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                {.key = "points", .expected_type = Type::Integer, .is_required = false, .min_int = static_cast<int64_t>(PlaybackService::kMinWaveformPoints), .max_int = static_cast<int64_t>(PlaybackService::kMaxWaveformPoints)},
                {"preferred_format", Type::String, false, StringFormat::SingleLineText},
                {"format", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    const uint32_t points = JsonHelper::get_safe<uint32_t>(p, "points", PlaybackService::kDefaultWaveformPoints);

    if (auto empty_err = handlers::reject_empty_string_keys(p, {{"track_id", "track_id"},
                                                                {"pcm_hash", "pcm_hash"}})) {
        return *empty_err;
    }

    PlaybackTarget target;
    if (auto track_id = JsonHelper::get_optional<std::string>(p, "track_id")) {
        target = PlaybackTarget::from_track(std::move(*track_id));
    } else if (auto pcm_hash = JsonHelper::get_optional<std::string>(p, "pcm_hash")) {
        target = PlaybackTarget::from_audio(std::move(*pcm_hash));
    } else {
        return ApiResponse::error({ErrorType::MissingParameter, "Missing 'pcm_hash' or 'track_id' parameter"});
    }

    PlaybackOptions options;
    options.preferred_format = JsonHelper::get_first_optional<std::string>(p, {"preferred_format", "format"});

    auto wf_res = playback_service.get_waveform(target, points, options);
    if (!wf_res) {
        return handlers::api_error_from_playback_error(wf_res.error(), target.type);
    }

    json data;
    data["pcm_hash"] = wf_res->pcm_hash;
    data["points"] = wf_res->points;
    json peaks_array = json::array();
    for (const auto &pk : wf_res->peaks) {
        peaks_array.push_back({pk.first, pk.second});
    }
    data["peaks"] = std::move(peaks_array);
    data["rms"] = wf_res->rms;

    return ApiResponse::success(data);
}

json handle_audio_list_devices(PlaybackService &playback_service, [[maybe_unused]] const json &params) {
    auto devices = playback_service.list_devices();
    json data;
    data["devices"] = devices;
    data["current_device_id"] = playback_service.get_output_device();
    return ApiResponse::success(data);
}

json handle_audio_set_output_device(ConfigurationService &configuration_service,
                                    const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"device_id", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    std::string device_id = params["device_id"].get<std::string>();

    if (auto res = configuration_service.update_config(json{{"audio", {{"output_device_id", device_id}}}});
        !res) {
        return res.error();
    }

    json data;
    data["device_id"] = device_id;
    data["success"] = true;
    json response = ApiResponse::success(data);
    response["message"] = "Output device updated successfully.";
    return response;
}

/**
 * @brief Handles 'audio.preload_next' and 'audio.queue_next' to buffer the subsequent track.
 *
 * Implements polymorphic Target resolution and defensive parameter validation:
 * 1. Queue Cancellation Handling:
 *    If parameters are empty, or `file_path` is explicitly null/empty with no other identifiers,
 *    this indicates an explicit command to clear the preload queue.
 *    Delegates to `PlaybackService::clear_preload_next()` and returns `{ "next_file_path": "", "queued": false }`.
 * 2. Option Parsing:
 *    Extracts `pin_version` (to prevent/allow Star Topology auto-arbitration) and format preferences.
 * 3. Polymorphic Target Resolution & Boundary Defense:
 *    - `file_path`: Validates file existence on local storage and creates DirectFile target.
 *    - Backwards-compatibility Aliases: Normalizes `id` -> `track_id`, `audio_id` -> `pcm_hash`,
 *      and `asset_id` -> `file_hash`.
 *    - Defensive validation: Guarantees parameters are valid string types and non-empty.
 *      Empty strings fail-fast with `ErrorType::MissingParameter`.
 * 4. Preload Execution & Error Translation:
 *    Calls `PlaybackService::preload_next(target, options)` and maps any resolution or
 *    engine failure via `api_error_from_playback_error`.
 */
json handle_audio_queue_next(PlaybackService &playback_service, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"preferred_format", Type::String, false, StringFormat::SingleLineText},
                     {"format", Type::String, false, StringFormat::SingleLineText},
                     {"pin_version", Type::Boolean, false},
                     {.key = "file_path", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "file_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "asset_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "track_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_empty = true},
                     {.key = "id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::UUID, .allow_empty = true},
                     {.key = "pcm_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
                     {.key = "audio_id", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true}});
        err) return *err;

    const bool has_other_id =
        JsonHelper::has_value(params, "file_hash") || JsonHelper::has_value(params, "asset_id") ||
        JsonHelper::has_value(params, "track_id") || JsonHelper::has_value(params, "id") ||
        JsonHelper::has_value(params, "pcm_hash") || JsonHelper::has_value(params, "audio_id");

    const bool is_clear_file_path =
        params.contains("file_path") &&
        (params["file_path"].is_null() ||
         (params["file_path"].is_string() && params["file_path"].get_ref<const std::string &>().empty()));

    if (params.empty() || (is_clear_file_path && !has_other_id)) {
        playback_service.clear_preload_next();
        json data;
        data["next_file_path"] = "";
        data["queued"] = false;
        return ApiResponse::success(data);
    }

    auto target_res = parse_playback_target(
        params, "Missing 'file_path', 'track_id', or 'pcm_hash' parameter");
    if (!target_res) {
        return target_res.error();
    }

    PlaybackOptions options;
    options.pin_version = JsonHelper::get_safe<bool>(params, "pin_version", false);
    options.preferred_format = JsonHelper::get_first_optional<std::string>(params, {"preferred_format", "format"});

    auto preload_res = playback_service.preload_next(*target_res, options);
    if (!preload_res) {
        return handlers::api_error_from_playback_error(preload_res.error(), target_res->type);
    }

    json data;
    data["next_file_path"] = preload_res->file_path;
    data["queued"] = true;
    return ApiResponse::success(data);
}

} // namespace

void register_playback_handlers(CommandRegistry &registry,
                                PlaybackService &playback_service,
                                ConfigurationService &configuration_service) {
    register_command(registry, "audio.play", [&playback_service](const json &p) { return handle_audio_play(playback_service, p); });
    register_command(registry, "audio.pause", [&playback_service](const json &p) { return handle_audio_pause(playback_service, p); });
    register_command(registry, "audio.resume", [&playback_service](const json &p) {
        return handle_audio_resume(playback_service, p);
    });
    register_command(registry, "audio.seek", [&playback_service](const json &p) { return handle_audio_seek(playback_service, p); });
    register_command(registry, "audio.stop", [&playback_service](const json &p) { return handle_audio_stop(playback_service, p); });
    register_command(registry, "audio.set_volume", [&playback_service, &configuration_service](const json &p) {
        return handle_audio_set_volume(playback_service, configuration_service, p);
    });
    register_command(registry, "audio.get_state", [&playback_service](const json &p) { return handle_audio_get_state(playback_service, p); });
    register_command(registry, "audio.compare_versions", [&playback_service](const json &p) {
        return handle_audio_compare_versions(playback_service, p);
    });
    register_command(registry, "audio.get_waveform", [&playback_service](const json &p) {
        return handle_audio_get_waveform(playback_service, p);
    });
    register_command(registry, "audio.list_devices", [&playback_service](const json &p) {
        return handle_audio_list_devices(playback_service, p);
    });
    register_command(registry, "audio.set_output_device", [&configuration_service](const json &p) {
        return handle_audio_set_output_device(configuration_service, p);
    });
    register_command(registry, "audio.preload_next", [&playback_service](const json &p) {
        return handle_audio_queue_next(playback_service, p);
    });
    register_command(registry, "audio.queue_next", [&playback_service](const json &p) {
        return handle_audio_queue_next(playback_service, p);
    });
}

} // namespace lyra
