/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include "../models/artist.h"
#include "../services/repositories/i_artist_repository.h"
#include <memory>
#include <nlohmann/json.hpp>
#include <tl/expected.hpp>

namespace lyra {

using json = nlohmann::json;

class ArtistController {
  public:
    explicit ArtistController(IArtistRepository &repo);

    // Create Artist
    tl::expected<void, std::string> create(Artist &artist);

    // Get Artist
    tl::expected<Artist, std::string> get(const std::string &id);

    // Update Artist
    tl::expected<void, std::string> update(const ArtistUpdate &artist_update);

    tl::expected<PaginatedResult<Artist>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search);
    tl::expected<std::vector<Artist>, std::string> get_by_name(const std::string &name);
    tl::expected<void, std::string> delete_artist(const std::string &artist_id);

  private:
    IArtistRepository &m_repo;
};

} // namespace lyra
