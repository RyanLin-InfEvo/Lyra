// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <nlohmann/json.hpp>
#include <optional>
#include <string>
#include <tl/expected.hpp>
#include <vector>

#include "../models/artist_alias.h"
#include "../utils/make_error.h"

namespace SQLite {
class Database;
}

namespace lyra {

class IDatabaseContext;

using json = nlohmann::json;

class ArtistGovernanceService {
  public:
    explicit ArtistGovernanceService(IDatabaseContext &db_context);

    tl::expected<std::vector<ArtistAlias>, Error> list_aliases(
        const std::optional<std::string> &artist_id = std::nullopt);

    tl::expected<ArtistAlias, Error> add_alias(
        const std::string &artist_id,
        const std::string &alias_name,
        const std::string &source = "manual");

    tl::expected<void, Error> remove_alias(const std::string &alias_id);

    tl::expected<ArtistNameResolution, Error> resolve_name(const std::string &name);

    tl::expected<MergeArtistPreviewResult, Error> get_merge_preview(
        const std::string &target_artist_id,
        const std::vector<std::string> &source_artist_ids,
        bool prefer_target_role_on_conflict = true,
        bool record_source_names_as_aliases = true);

    tl::expected<MergeArtistResult, Error> merge_artist(const MergeArtistRequest &request);

    tl::expected<SplitArtistResult, Error> split_artist(const SplitArtistRequest &request);

    // Shared artist lookup/resolution helpers (exact canonical -> normalized canonical -> unique alias -> create).
    // Callers must pass an active SQLite::Database connection (typically inside an open transaction).
    static tl::expected<std::optional<std::string>, Error> find_unique_artist_id_by_name(
        SQLite::Database &db,
        const std::string &trimmed_name);

    static tl::expected<std::optional<std::string>, Error> resolve_existing_artist_id(
        SQLite::Database &db,
        const std::optional<std::string> &artist_id_opt,
        const std::optional<std::string> &name_opt);

    static tl::expected<std::string, Error> resolve_or_create_artist(
        SQLite::Database &db,
        const std::optional<std::string> &artist_id_opt,
        const std::optional<std::string> &name_opt);

    static json to_json(const ArtistAlias &alias);
    static json to_json(const ArtistNameResolution &res);
    static json to_json(const MergeArtistPreviewResult &res);
    static json to_json(const MergeArtistResult &res);
    static json to_json(const SplitArtistResult &res);

  private:
    IDatabaseContext &m_db_context;
};

} // namespace lyra
