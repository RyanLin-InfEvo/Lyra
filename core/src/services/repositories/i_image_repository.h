// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include "../../models/image.h"
#include "../../utils/paginated_result.h"
#include <cstdint>
#include <optional>
#include <string>
#include <tl/expected.hpp>
#include <vector>

namespace lyra {

struct ImageListEntry {
    Image image;
    std::string mime_type;
    uintmax_t file_size = 0;
    int reference_count = 0;
    std::string source_label;
};

struct CoverCandidate {
    Image image;
    std::string source_entity_type;
    std::string source_entity_id;
};

class IImageRepository {
  public:
    virtual ~IImageRepository() = default;

    virtual tl::expected<void, std::string> insert(const Image &image) = 0;
    virtual tl::expected<bool, std::string> insert_if_absent(const Image &image) = 0;
    virtual tl::expected<Image, std::string> get(const std::string &image_hash) = 0;
    virtual tl::expected<PaginatedResult<Image>, std::string> list(
        int offset, int limit, const std::optional<std::string> &search) = 0;
    virtual tl::expected<PaginatedResult<ImageListEntry>, std::string> list_with_stats(
        int offset,
        int limit,
        const std::optional<std::string> &entity_id = std::nullopt,
        const std::optional<std::string> &search = std::nullopt) = 0;

    virtual tl::expected<void, std::string> link_entity(
        const std::string &entity_id, const std::string &image_hash,
        const std::optional<std::string> &role = std::nullopt) = 0;
    virtual tl::expected<void, std::string> set_entity_image(
        const std::string &entity_id, const std::string &image_hash,
        const std::string &role, bool replace_role) = 0;
    virtual tl::expected<void, std::string> unlink_entity(
        const std::string &entity_id, const std::string &image_hash) = 0;
    virtual tl::expected<int, std::string> unlink_entity_images(
        const std::string &entity_id,
        const std::optional<std::string> &image_hash,
        const std::optional<std::string> &role) = 0;
    virtual tl::expected<std::vector<Image>, std::string> get_images_by_entity(
        const std::string &entity_id, const std::optional<std::string> &role = std::nullopt) = 0;
    virtual tl::expected<bool, std::string> entity_exists(const std::string &entity_id) = 0;
    virtual tl::expected<std::optional<std::string>, std::string> get_entity_type(
        const std::string &entity_id) = 0;

    virtual tl::expected<std::vector<CoverCandidate>, std::string> get_playlist_cover_candidates(
        const std::string &playlist_id, int max_tiles) = 0;
    virtual tl::expected<std::vector<CoverCandidate>, std::string> get_tag_cover_candidates(
        const std::string &tag_id, int max_tiles) = 0;
    virtual tl::expected<std::vector<CoverCandidate>, std::string> get_album_cover_candidates(
        const std::string &album_id, int max_tiles) = 0;
    virtual tl::expected<std::vector<CoverCandidate>, std::string> get_artist_cover_candidates(
        const std::string &artist_id, int max_tiles) = 0;
    virtual tl::expected<std::vector<CoverCandidate>, std::string> get_work_cover_candidates(
        const std::string &work_id, int max_tiles) = 0;
};

} // namespace lyra
