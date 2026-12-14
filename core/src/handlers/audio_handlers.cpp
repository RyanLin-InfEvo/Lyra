// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "audio_handlers.h"

#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "../models/audio.h"
#include "../services/repositories/i_audio_repository.h"
#include "../services/repositories/i_track_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

const std::vector<ValidationRule> &audio_field_rules() {
    static const std::vector<ValidationRule> rules = {
        {"pcm_hash", Type::String, true, StringFormat::SingleLineText},
        {.key = "parent_hash", .expected_type = Type::String, .is_required = false, .string_format = StringFormat::SingleLineText, .allow_empty = true},
        {.key = "quality_score", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax},
        {.key = "bit_depth", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax},
        {.key = "sample_rate", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax},
        {.key = "channels", .expected_type = Type::Integer, .is_required = false, .min_int = 0, .max_int = handlers::kIntMax},
        {.key = "duration", .expected_type = Type::Number, .is_required = false, .min_number = 0.0},
        {"integrated_loudness", Type::Number, false},
        {"true_peak", Type::Number, false}};
    return rules;
}

template <typename T>
void populate_audio_fields(T &dst, const json &params) {
    JsonHelper::assign_if_present(dst.pcm_hash, params, "pcm_hash");
    JsonHelper::assign_if_present(dst.parent_hash, params, "parent_hash");
    JsonHelper::assign_if_present(dst.quality_score, params, "quality_score");
    JsonHelper::assign_if_present(dst.bit_depth, params, "bit_depth");
    JsonHelper::assign_if_present(dst.sample_rate, params, "sample_rate");
    JsonHelper::assign_if_present(dst.channels, params, "channels");
    JsonHelper::assign_if_present(dst.duration, params, "duration");
    JsonHelper::assign_if_present(dst.integrated_loudness, params, "integrated_loudness");
    JsonHelper::assign_if_present(dst.true_peak, params, "true_peak");
}

std::string trim_optional_whitespace(std::string_view raw) {
    const size_t start = raw.find_first_not_of(" \t\r\n");
    if (start == std::string_view::npos) {
        return {};
    }
    const size_t end = raw.find_last_not_of(" \t\r\n");
    return std::string(raw.substr(start, end - start + 1));
}

json map_audio_repo_error(const std::string &err) {
    if (err.starts_with("Star topology violation:") ||
        err.starts_with("Audio conflict:") ||
        err.starts_with("UNIQUE constraint failed") ||
        err.find("CHECK constraint failed") != std::string::npos) {
        return ApiResponse::error({ErrorType::Conflict, err});
    }
    if (err.starts_with("Audio not found") ||
        err.starts_with("Audio ID not found") ||
        err.starts_with("Parent Audio not found") ||
        err.find("FOREIGN KEY constraint failed") != std::string::npos) {
        return ApiResponse::error({ErrorType::AudioNotFound, err});
    }
    return ApiResponse::error({ErrorType::DatabaseError, err});
}

json handle_create_audio(IAudioRepository &audio_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, audio_field_rules()); err)
        return *err;

    Audio audio;
    populate_audio_fields(audio, params);
    auto trimmed_pcm = handlers::trim_required_string(audio.pcm_hash, "pcm_hash");
    if (!trimmed_pcm) return trimmed_pcm.error();
    audio.pcm_hash = std::move(*trimmed_pcm);
    audio.parent_hash = trim_optional_whitespace(audio.parent_hash);

    auto res = audio_repo.insert(audio);
    if (res) {
        json response;
        response["code"] = 201;
        response["data"]["pcm_hash"] = audio.pcm_hash;
        response["message"] = "Create Audio success.";
        return response;
    }
    return map_audio_repo_error(res.error());
}

json handle_get_audio(IAudioRepository &audio_repo, const json &params) {
    if (auto err = JsonValidator::validate(params,
                                           {{"pcm_hash", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto trimmed_pcm = handlers::trim_required_string(
        params["pcm_hash"].get_ref<const std::string &>(), "pcm_hash");
    if (!trimmed_pcm) return trimmed_pcm.error();

    auto res = audio_repo.get(*trimmed_pcm);
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Audio not found") != std::string::npos ||
        res.error().find("Audio ID not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AudioNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_update_audio(IAudioRepository &audio_repo, const json &params) {
    if (auto err = JsonValidator::validate(params, audio_field_rules()); err)
        return *err;

    AudioUpdate update_data;
    populate_audio_fields(update_data, params);
    auto trimmed_pcm = handlers::trim_required_string(update_data.pcm_hash, "pcm_hash");
    if (!trimmed_pcm) return trimmed_pcm.error();
    update_data.pcm_hash = std::move(*trimmed_pcm);
    if (update_data.parent_hash.has_value()) {
        *update_data.parent_hash = trim_optional_whitespace(*update_data.parent_hash);
    }
    if (!update_data.has_updates()) {
        return ApiResponse::error({ErrorType::InvalidValue, "No fields provided to update."});
    }

    auto res = audio_repo.update(update_data);
    if (res) {
        json response = ApiResponse::success({{"pcm_hash", update_data.pcm_hash}});
        response["message"] = "Update Audio success.";
        return response;
    }
    return map_audio_repo_error(res.error());
}

json handle_list_audio(IAudioRepository &audio_repo, const json &params) {
    auto parse_res = handlers::parse_pagination(params);
    if (!parse_res) {
        return parse_res.error();
    }
    const auto &p = parse_res.value();
    auto res = audio_repo.list(p.offset, p.limit, p.search);
    if (res) {
        return ApiResponse::success(res.value());
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

/**
 * @brief Handles 'GetAudioVersions' to retrieve the Star Topology audio version family with linked Assets.
 *
 * UI Usage Notes:
 * - Exclusive lookup modes (strict XOR): provide EITHER `pcm_hash` OR `track_id` (not both).
 * - Returns an array of `Audio` objects ordered with the Master Audio first (`parent_hash == ""`),
 *   followed by derived versions, each hydrated with its associated `assets` array.
 */
json handle_get_audio_versions(IAudioRepository &audio_repo, ITrackRepository &track_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"track_id", Type::String, false, StringFormat::UUID},
                     {"pcm_hash", Type::String, false, StringFormat::SingleLineText}});
        err) return *err;

    const bool has_track = JsonHelper::has_value(params, "track_id");
    const bool has_pcm = JsonHelper::has_value(params, "pcm_hash");
    if (!has_track && !has_pcm) {
        return ApiResponse::error({ErrorType::MissingParameter, "Must provide either 'pcm_hash' or 'track_id'."});
    }
    if (has_track && has_pcm) {
        return ApiResponse::error({ErrorType::InvalidValue, "Cannot provide both 'pcm_hash' and 'track_id'."});
    }

    std::string pcm_hash;
    if (has_track) {
        auto track_res = track_repo.get(params["track_id"].get<std::string>());
        if (!track_res) {
            if (track_res.error().find("Track not found") != std::string::npos) {
                return ApiResponse::error({ErrorType::TrackNotFound, track_res.error()});
            }
            return ApiResponse::error({ErrorType::DatabaseError, track_res.error()});
        }
        if (track_res->pcm_hash.empty()) {
            return ApiResponse::error({ErrorType::AudioNotFound, "Track has no associated audio."});
        }
        pcm_hash = track_res->pcm_hash;
    } else {
        auto trimmed = handlers::trim_required_string(params["pcm_hash"].get_ref<const std::string &>(), "pcm_hash");
        if (!trimmed) return trimmed.error();
        pcm_hash = std::move(*trimmed);
    }

    auto res = audio_repo.get_related_versions(pcm_hash);
    if (res) {
        return ApiResponse::success(res.value());
    }
    if (res.error().find("Audio not found") != std::string::npos) {
        return ApiResponse::error({ErrorType::AudioNotFound, res.error()});
    }
    return ApiResponse::error({ErrorType::DatabaseError, res.error()});
}

json handle_set_family_root(IAudioRepository &audio_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"pcm_hash", Type::String, true, StringFormat::SingleLineText}});
        err) return *err;

    auto trimmed = handlers::trim_required_string(params["pcm_hash"].get_ref<const std::string &>(), "pcm_hash");
    if (!trimmed) return trimmed.error();
    const std::string pcm_hash = std::move(*trimmed);

    auto set_res = audio_repo.set_family_root(pcm_hash);
    if (!set_res) {
        return map_audio_repo_error(set_res.error());
    }

    return ApiResponse::success({{"root_pcm_hash", pcm_hash},
                                 {"previous_root_pcm_hash", set_res->previous_root_pcm_hash},
                                 {"versions", set_res->versions}});
}

json handle_delete_audio(IAudioRepository &audio_repo, const json &params) {
    if (auto err = JsonValidator::validate(
            params, {{"pcm_hash", Type::String, true, StringFormat::SingleLineText}});
        err) {
        return *err;
    }
    auto trimmed = handlers::trim_required_string(params["pcm_hash"].get_ref<const std::string &>(), "pcm_hash");
    if (!trimmed) return trimmed.error();
    const std::string pcm_hash = std::move(*trimmed);

    auto res = audio_repo.delete_audio(pcm_hash);
    if (res) {
        json response = ApiResponse::success({{"pcm_hash", pcm_hash}});
        response["message"] = "Delete Audio success.";
        return response;
    }
    return map_audio_repo_error(res.error());
}

} // namespace

void register_audio_handlers(CommandRegistry &registry,
                             IAudioRepository &audio_repo,
                             ITrackRepository &track_repo) {
    register_command(registry, "CreateAudio", [&audio_repo](const json &p) { return handle_create_audio(audio_repo, p); });
    register_command(registry, "UpdateAudio", [&audio_repo](const json &p) { return handle_update_audio(audio_repo, p); });
    register_command(registry, "GetAudio", [&audio_repo](const json &p) { return handle_get_audio(audio_repo, p); });
    register_command(registry, "ListAudio", [&audio_repo](const json &p) { return handle_list_audio(audio_repo, p); });
    register_command(registry, "GetAudioVersions", [&audio_repo, &track_repo](const json &p) {
        return handle_get_audio_versions(audio_repo, track_repo, p);
    });
    register_command(registry, "audio.set_family_root", [&audio_repo](const json &p) {
        return handle_set_family_root(audio_repo, p);
    });
    register_command(registry, "audio.delete", [&audio_repo](const json &p) {
        return handle_delete_audio(audio_repo, p);
    });
}

} // namespace lyra
