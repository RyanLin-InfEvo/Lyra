// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <cstdint>
#include <initializer_list>
#include <limits>
#include <nlohmann/json.hpp>
#include <optional>
#include <string>
#include <string_view>
#include <tl/expected.hpp>
#include <utility>


namespace lyra::handlers {

using json = nlohmann::json;

inline constexpr int64_t kIntMin = std::numeric_limits<int>::min();
inline constexpr int64_t kIntMax = std::numeric_limits<int>::max();
inline constexpr int64_t kUint32Max = std::numeric_limits<uint32_t>::max();
inline constexpr size_t kMaxTrackArtists = 128;
inline constexpr size_t kMaxAliasesPerRequest = 128;
inline constexpr size_t kMaxSingleLineFieldLength = 512;
inline constexpr size_t kMaxMergeSources = 128;
inline constexpr size_t kMaxSplitTrackIds = 1000;

struct PaginationParams {
    int offset = 0;
    int limit = 20;
    std::optional<std::string> search = std::nullopt;
};

tl::expected<PaginationParams, json> parse_pagination(const json &params);
tl::expected<std::string, json> parse_delete_entity_id(const json &params, const std::string &alias_key);
tl::expected<std::string, json> trim_required_string(std::string_view raw, std::string_view key);
std::string truncate_for_error(std::string_view value, size_t max_bytes = 64);
std::optional<json> reject_empty_string_keys(
    const json &p,
    std::initializer_list<std::pair<std::string_view, std::string_view>> key_error_labels);

} // namespace lyra::handlers
