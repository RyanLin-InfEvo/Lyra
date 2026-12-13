/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <tl/expected.hpp>
#include <utility>
#include <vector>

#include "../utils/make_error.h"

namespace lyra {

class IDatabaseContext;
class IAssetRepository;
class IImageRepository;
class ISourceDataRepository;

struct ImageFormatInfo {
    std::string mime_type;
    std::string extension;
};

struct IngestImageRequest {
    std::string source_path;
    std::string source_type = "local_import";
    std::optional<std::string> note = std::nullopt;
};

struct IngestImageResult {
    std::string image_hash;
    std::string file_hash;
    std::string path;
    std::string mime_type;
    int width = 0;
    int height = 0;
    uintmax_t file_size = 0;
    std::string dominant_color;
};

struct SetEntityImageRequest {
    std::string entity_id;
    std::string image_hash;
    std::string role;
    std::optional<bool> replace_role = std::nullopt;
};

struct SetEntityImageResult {
    std::string entity_id;
    std::string image_hash;
    std::string file_hash;
    std::string path;
    std::string mime_type;
    int width = 0;
    int height = 0;
    std::string dominant_color;
    std::string role;
};

struct UnlinkEntityImageRequest {
    std::string entity_id;
    std::optional<std::string> image_hash = std::nullopt;
    std::optional<std::string> role = std::nullopt;
};

struct UnlinkEntityImageResult {
    std::string entity_id;
    int removed_count = 0;
};

struct ListImagesItem {
    std::string image_hash;
    std::string file_hash;
    std::string path;
    std::string mime_type;
    int width = 0;
    int height = 0;
    uintmax_t file_size = 0;
    std::string dominant_color;
    int reference_count = 0;
    std::string source_label;
};

struct ListImagesResult {
    std::vector<ListImagesItem> items;
    int total = 0;
    int offset = 0;
    int limit = 50;
};

class ImageService {
  public:
    static constexpr uintmax_t MAX_IMAGE_FILE_BYTES = 25ULL * 1024ULL * 1024ULL; // 25 MiB
    static constexpr int MAX_IMAGE_DIMENSION = 16384;
    static constexpr uint64_t MAX_IMAGE_PIXELS = 100000000ULL; // 100 MP

    static bool is_valid_role(std::string_view role);
    static bool is_single_slot_role(std::string_view role);
    static bool is_valid_dimensions(int width, int height);
    static std::string extension_for_mime(std::string_view mime_type);
    static std::optional<ImageFormatInfo> detect_format_from_bytes(const std::vector<uint8_t> &header);
    static std::pair<int, int> parse_dimensions(const std::filesystem::path &file_path, const std::string &mime_type);

    ImageService(
        IDatabaseContext &db_context,
        IAssetRepository &asset_repo,
        IImageRepository &image_repo,
        ISourceDataRepository *source_data_repo,
        const std::string &storage_root);

    tl::expected<IngestImageResult, Error> ingest_image(const IngestImageRequest &req);
    tl::expected<SetEntityImageResult, Error> set_entity_image(const SetEntityImageRequest &req);
    tl::expected<UnlinkEntityImageResult, Error> unlink_entity_image(const UnlinkEntityImageRequest &req);
    tl::expected<ListImagesResult, Error> list_images(
        int offset,
        int limit,
        const std::optional<std::string> &entity_id = std::nullopt,
        const std::optional<std::string> &search = std::nullopt);

  private:
    std::string resolve_cas_file_path(const std::string &file_hash, const std::string &mime_type) const;

    IDatabaseContext &m_db_context;
    IAssetRepository &m_asset_repo;
    IImageRepository &m_image_repo;
    ISourceDataRepository *m_source_data_repo;
    std::string m_storage_root;
};

} // namespace lyra
