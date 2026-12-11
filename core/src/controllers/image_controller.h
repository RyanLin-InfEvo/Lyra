// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#pragma once

#include <optional>
#include <string>
#include <tl/expected.hpp>

#include "../services/image_service.h"

namespace lyra {

class ImageController {
  public:
    explicit ImageController(ImageService &service);

    tl::expected<IngestImageResult, Error> ingest(const IngestImageRequest &req);
    tl::expected<SetEntityImageResult, Error> set_entity_image(const SetEntityImageRequest &req);
    tl::expected<UnlinkEntityImageResult, Error> unlink_entity_image(const UnlinkEntityImageRequest &req);
    tl::expected<ListImagesResult, Error> list(
        int offset,
        int limit,
        const std::optional<std::string> &entity_id = std::nullopt,
        const std::optional<std::string> &search = std::nullopt);

  private:
    ImageService &m_service;
};

} // namespace lyra
