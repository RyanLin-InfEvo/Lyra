// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "../../database_context.h"
#include "../i_image_repository.h"

namespace lyra {

class SqliteImageRepository : public IImageRepository {
  public:
    explicit SqliteImageRepository(IDatabaseContext &context);

    tl::expected<void, std::string> insert(const Image &image) override;
    tl::expected<bool, std::string> insert_if_absent(const Image &image) override;
    tl::expected<Image, std::string> get(const std::string &image_hash) override;
    tl::expected<PaginatedResult<Image>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search) override;
    tl::expected<PaginatedResult<ImageListEntry>, std::string> list_with_stats(
        int offset,
        int limit,
        const std::optional<std::string> &entity_id = std::nullopt,
        const std::optional<std::string> &search = std::nullopt) override;

    tl::expected<void, std::string> link_entity(
        const std::string &entity_id, const std::string &image_hash,
        const std::optional<std::string> &role = std::nullopt) override;
    tl::expected<void, std::string> set_entity_image(
        const std::string &entity_id, const std::string &image_hash,
        const std::string &role, bool replace_role) override;
    tl::expected<void, std::string> unlink_entity(
        const std::string &entity_id, const std::string &image_hash) override;
    tl::expected<int, std::string> unlink_entity_images(
        const std::string &entity_id,
        const std::optional<std::string> &image_hash,
        const std::optional<std::string> &role) override;
    tl::expected<std::vector<Image>, std::string> get_images_by_entity(
        const std::string &entity_id, const std::optional<std::string> &role = std::nullopt) override;
    tl::expected<bool, std::string> entity_exists(const std::string &entity_id) override;
    tl::expected<std::optional<std::string>, std::string> get_entity_type(
        const std::string &entity_id) override;

    tl::expected<std::vector<CoverCandidate>, std::string> get_playlist_cover_candidates(
        const std::string &playlist_id, int max_tiles) override;
    tl::expected<std::vector<CoverCandidate>, std::string> get_tag_cover_candidates(
        const std::string &tag_id, int max_tiles) override;
    tl::expected<std::vector<CoverCandidate>, std::string> get_album_cover_candidates(
        const std::string &album_id, int max_tiles) override;
    tl::expected<std::vector<CoverCandidate>, std::string> get_artist_cover_candidates(
        const std::string &artist_id, int max_tiles) override;
    tl::expected<std::vector<CoverCandidate>, std::string> get_work_cover_candidates(
        const std::string &work_id, int max_tiles) override;

  private:
    IDatabaseContext &m_context;
};

} // namespace lyra
