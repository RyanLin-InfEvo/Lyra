// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "image_controller.h"

namespace lyra {

ImageController::ImageController(ImageService &service)
    : m_service(service) {}

tl::expected<IngestImageResult, Error> ImageController::ingest(const IngestImageRequest &req) {
    return m_service.ingest_image(req);
}

tl::expected<SetEntityImageResult, Error> ImageController::set_entity_image(const SetEntityImageRequest &req) {
    return m_service.set_entity_image(req);
}

tl::expected<UnlinkEntityImageResult, Error> ImageController::unlink_entity_image(const UnlinkEntityImageRequest &req) {
    return m_service.unlink_entity_image(req);
}

tl::expected<ListImagesResult, Error> ImageController::list(
    int offset,
    int limit,
    const std::optional<std::string> &entity_id,
    const std::optional<std::string> &search) {
    return m_service.list_images(offset, limit, entity_id, search);
}

} // namespace lyra
