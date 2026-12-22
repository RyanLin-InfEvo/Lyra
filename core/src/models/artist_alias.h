/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "../utils/unicode_normalizer.h"
#include "relation_types.h"

namespace lyra {

inline std::string normalize_artist_name(std::string_view raw) {
    return utils::normalize_unicode_name(raw);
}

inline bool is_valid_alias_source(std::string_view source) {
    return source == "manual" || source == "merge" ||
           source == "llm_confirmed" || source == "import";
}

struct ArtistAlias {
    std::string id;
    std::string artist_id;
    std::string artist_name;
    std::string alias_name;
    std::string alias_normalized;
    std::string source;
    std::string created_at;
};

struct ArtistNameMatch {
    std::string artist_id;
    std::string name;
    std::string matched_via; // "canonical" or "alias"
    std::optional<std::string> alias_name = std::nullopt;
};

struct ArtistNameResolution {
    std::string normalized;
    std::vector<ArtistNameMatch> matches;
};

struct AliasRecordInput {
    std::string alias_name;
    std::optional<std::string> canonical_artist_name = std::nullopt;
    std::optional<std::string> artist_id = std::nullopt;
    std::string source = "manual";
};

struct MergeRoleConflict {
    std::string track_id;
    std::string target_role;
    std::string source_artist_id;
    std::string source_role;
    std::string resolved_role;
    std::optional<int> target_position = std::nullopt;
    std::optional<int> source_position = std::nullopt;
    std::optional<int> resolved_position = std::nullopt;
};

struct MergeArtistPreviewResult {
    int64_t migrated_track_count = 0;
    std::vector<MergeRoleConflict> role_conflicts;
    int64_t merged_image_count = 0;
    int64_t merged_tag_count = 0;
    int64_t merged_text_count = 0;
    std::vector<std::string> aliases_to_add;
};

struct MergeArtistRequest {
    std::string target_artist_id;
    std::vector<std::string> source_artist_ids;
    bool record_source_names_as_aliases = true;
    bool prefer_target_role_on_conflict = true;
};

struct MergeArtistResult {
    std::string target_artist_id;
    std::vector<std::string> merged_source_artist_ids;
    int64_t migrated_track_count = 0;
    int64_t merged_image_count = 0;
    int64_t merged_tag_count = 0;
    int64_t merged_text_count = 0;
    std::vector<std::string> aliases_added;
};

struct SplitArtistTarget {
    std::optional<std::string> artist_id = std::nullopt;
    std::optional<std::string> name = std::nullopt;
    std::optional<ArtistRole> role = std::nullopt;
    std::optional<int> position = std::nullopt;
};

struct SplitArtistRequest {
    std::string source_artist_id;
    std::vector<SplitArtistTarget> targets;
    std::vector<AliasRecordInput> aliases_to_record;
    bool delete_source_if_empty = true;
    std::optional<std::vector<std::string>> track_ids = std::nullopt;
};

struct SplitArtistResult {
    std::string source_artist_id;
    bool source_deleted = false;
    int64_t affected_track_count = 0;
    std::vector<std::string> target_artist_ids;
    std::vector<std::string> aliases_added;
};

} // namespace lyra
