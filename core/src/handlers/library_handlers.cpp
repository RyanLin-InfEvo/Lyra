// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "library_handlers.h"

#include <array>
#include <cctype>
#include <optional>
#include <string>
#include <string_view>

#include "../services/repositories/i_track_repository.h"
#include "../utils/json_helper.h"
#include "../utils/json_validator.h"
#include "../utils/make_error.h"
#include "handler_helpers.h"

namespace lyra {
namespace {

using Type = JsonFieldType;

constexpr int kDefaultQueryLimit = 200;
constexpr int kMaxQueryLimit = 2000;

constexpr std::array<std::string_view, 10> kAllowedQueryKeys = {
    "search",
    "sort_by",
    "sort_dir",
    "artist_id",
    "album_id",
    "work_id",
    "tag_id",
    "playlist_id",
    "limit",
    "offset",
};

bool is_allowed_query_key(std::string_view key) {
    for (std::string_view allowed : kAllowedQueryKeys) {
        if (allowed == key) {
            return true;
        }
    }
    return false;
}

std::optional<LibraryTrackSortBy> parse_sort_by(std::string_view val) {
    if (val == "title") return LibraryTrackSortBy::Title;
    if (val == "artist") return LibraryTrackSortBy::Artist;
    if (val == "album") return LibraryTrackSortBy::Album;
    if (val == "duration") return LibraryTrackSortBy::Duration;
    if (val == "year") return LibraryTrackSortBy::Year;
    if (val == "created_at") return LibraryTrackSortBy::CreatedAt;
    if (val == "updated_at") return LibraryTrackSortBy::UpdatedAt;
    if (val == "position") return LibraryTrackSortBy::Position;
    if (val == "sample_rate") return LibraryTrackSortBy::SampleRate;
    if (val == "bit_depth") return LibraryTrackSortBy::BitDepth;
    return std::nullopt;
}

std::optional<LibraryTrackSortDir> parse_sort_dir(std::string_view val) {
    if (val == "asc") return LibraryTrackSortDir::Asc;
    if (val == "desc") return LibraryTrackSortDir::Desc;
    return std::nullopt;
}

template <typename T>
json optional_to_json(const std::optional<T> &opt) {
    return opt.has_value() ? json(*opt) : json(nullptr);
}

json serialize_track_projection(const LibraryTrackProjection &proj) {
    const auto &t = proj.track;

    json artists_arr = json::array();
    for (const auto &a : proj.artists) {
        artists_arr.push_back(json{
            {"artist_id", a.artist_id},
            {"name", a.name},
            {"role", optional_to_json(a.role)},
            {"position", optional_to_json(a.position)},
        });
    }

    json tag_ids_arr = json::array();
    for (const auto &tid : proj.tag_ids) {
        tag_ids_arr.push_back(tid);
    }

    return json{
        {"id", t.id},
        {"pcm_hash", t.pcm_hash},
        {"work_id", optional_to_json(t.work_id)},
        {"work_title", optional_to_json(t.work_title)},
        {"title", optional_to_json(t.title)},
        {"recording_year", optional_to_json(t.recording_year)},
        {"recording_month", optional_to_json(t.recording_month)},
        {"recording_day", optional_to_json(t.recording_day)},
        {"recording_location", optional_to_json(t.recording_location)},
        {"duration", optional_to_json(t.duration)},
        {"isrc", optional_to_json(t.isrc)},
        {"musicbrainz_id", optional_to_json(t.musicbrainz_id)},
        {"ytm_id", optional_to_json(t.ytm_id)},
        {"spotify_id", optional_to_json(t.spotify_id)},
        {"created_at", optional_to_json(proj.created_at)},
        {"updated_at", optional_to_json(proj.updated_at)},
        {"artist_name", optional_to_json(t.artist_name)},
        {"album_id", optional_to_json(proj.album_id)},
        {"album_title", optional_to_json(t.album_title)},
        {"track_number", optional_to_json(t.track_number)},
        {"disc_number", optional_to_json(t.disc_number)},
        {"format", optional_to_json(t.format)},
        {"sample_rate", optional_to_json(t.sample_rate)},
        {"bit_depth", optional_to_json(t.bit_depth)},
        {"version_count", proj.version_count},
        {"artists", std::move(artists_arr)},
        {"tag_ids", std::move(tag_ids_arr)},
    };
}

json handle_library_query_tracks(ITrackRepository &track_repo, const json &params) {
    if (!params.is_object()) {
        return ApiResponse::error(
            {ErrorType::InvalidCommandFormat,
             "'params' must be a JSON object, got " + std::string(params.type_name())});
    }

    // Strict fail-fast boundary check: reject unknown keys and explicit null values.
    for (auto it = params.begin(); it != params.end(); ++it) {
        const std::string &key = it.key();
        if (!is_allowed_query_key(key)) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "Unknown parameter: '" + key + "'."});
        }
        if (it.value().is_null()) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "Value of key '" + key + "' cannot be null."});
        }
    }

    if (auto err = JsonValidator::validate(
            params,
            {{.key = "search",
              .expected_type = Type::String,
              .is_required = false,
              .string_format = StringFormat::SingleLineText,
              .allow_empty = true},
             {.key = "sort_by",
              .expected_type = Type::String,
              .is_required = false,
              .string_format = StringFormat::SingleLineText,
              .allow_empty = false},
             {.key = "sort_dir",
              .expected_type = Type::String,
              .is_required = false,
              .string_format = StringFormat::SingleLineText,
              .allow_empty = false},
             {"artist_id", Type::String, false, StringFormat::UUID},
             {"album_id", Type::String, false, StringFormat::UUID},
             {"work_id", Type::String, false, StringFormat::UUID},
             {"tag_id", Type::String, false, StringFormat::UUID},
             {"playlist_id", Type::String, false, StringFormat::UUID},
             {.key = "limit",
              .expected_type = Type::Integer,
              .is_required = false,
              .min_int = 1,
              .max_int = kMaxQueryLimit},
             {.key = "offset",
              .expected_type = Type::Integer,
              .is_required = false,
              .min_int = 0,
              .max_int = handlers::kIntMax}});
        err) {
        return *err;
    }

    LibraryTrackQuery query;
    query.limit = JsonHelper::get_safe<int>(params, "limit", kDefaultQueryLimit);
    query.offset = JsonHelper::get_safe<int>(params, "offset", 0);

    if (auto sort_by_str = JsonHelper::get_optional<std::string>(params, "sort_by")) {
        auto parsed = parse_sort_by(*sort_by_str);
        if (!parsed) {
            return ApiResponse::error(
                {ErrorType::InvalidValue, "Invalid sort_by value: '" + *sort_by_str + "'."});
        }
        query.sort_by = *parsed;
    }

    if (auto sort_dir_str = JsonHelper::get_optional<std::string>(params, "sort_dir")) {
        auto parsed = parse_sort_dir(*sort_dir_str);
        if (!parsed) {
            return ApiResponse::error(
                {ErrorType::InvalidValue,
                 "Invalid sort_dir value: '" + *sort_dir_str + "'. Must be 'asc' or 'desc'."});
        }
        query.sort_dir = *parsed;
    }

    if (auto raw_search = JsonHelper::get_optional<std::string>(params, "search")) {
        size_t start = 0;
        while (start < raw_search->size() &&
               std::isspace(static_cast<unsigned char>((*raw_search)[start])) != 0) {
            ++start;
        }
        size_t end = raw_search->size();
        while (end > start &&
               std::isspace(static_cast<unsigned char>((*raw_search)[end - 1])) != 0) {
            --end;
        }
        if (end > start) {
            query.search = raw_search->substr(start, end - start);
        }
    }

    query.artist_id = JsonHelper::get_optional<std::string>(params, "artist_id");
    query.album_id = JsonHelper::get_optional<std::string>(params, "album_id");
    query.work_id = JsonHelper::get_optional<std::string>(params, "work_id");
    query.tag_id = JsonHelper::get_optional<std::string>(params, "tag_id");
    query.playlist_id = JsonHelper::get_optional<std::string>(params, "playlist_id");

    auto res = track_repo.query_tracks(query);
    if (!res) {
        return ApiResponse::error({ErrorType::DatabaseError, res.error()});
    }

    const auto &qr = res.value();
    json items_arr = json::array();
    for (const auto &proj : qr.items) {
        items_arr.push_back(serialize_track_projection(proj));
    }

    return ApiResponse::success(json{
        {"items", std::move(items_arr)},
        {"total_count", qr.total_count},
        {"offset", qr.offset},
        {"limit", qr.limit},
    });
}

} // namespace

void register_library_handlers(CommandRegistry &registry, ITrackRepository &track_repo) {
    register_command(registry, "library.query_tracks",
                     [&track_repo](const json &p) { return handle_library_query_tracks(track_repo, p); });
}

} // namespace lyra
