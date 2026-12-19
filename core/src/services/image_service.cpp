/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "image_service.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <system_error>

#include "../models/asset.h"
#include "../models/image.h"
#include "../models/source_data.h"
#include "../utils/process_runner.h"
#include "../utils/sha256.h"
#include "../utils/storage_helper.h"
#include "../utils/utf8_helper.h"
#include "../utils/uuid_generator.h"
#include "database_context.h"
#include "repositories/i_asset_repository.h"
#include "repositories/i_image_repository.h"
#include "repositories/i_source_data_repository.h"

namespace lyra {

namespace {

uint16_t read_be16(const uint8_t *p) noexcept {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | static_cast<uint16_t>(p[1]));
}

uint32_t read_be32(const uint8_t *p) noexcept {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}

uint16_t read_le16(const uint8_t *p) noexcept {
    return static_cast<uint16_t>(static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8));
}

uint32_t read_le24(const uint8_t *p) noexcept {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16);
}

uint32_t read_le32(const uint8_t *p) noexcept {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

int32_t read_le_i32(const uint8_t *p) noexcept {
    return static_cast<int32_t>(read_le32(p));
}

bool bytes_eq(const uint8_t *p, const char *lit, size_t n) noexcept {
    return std::memcmp(p, lit, n) == 0;
}

std::optional<std::pair<int, int>> parse_jpeg_dimensions(const std::filesystem::path &file_path) {
    std::ifstream in(file_path, std::ios::binary);
    if (!in.is_open()) return std::nullopt;

    uint8_t soi[2] = {};
    if (!in.read(reinterpret_cast<char *>(soi), 2) || soi[0] != 0xFF || soi[1] != 0xD8) {
        return std::nullopt;
    }

    while (in.good()) {
        int byte = in.get();
        if (byte == EOF) break;
        if (byte != 0xFF) continue;

        int marker = in.get();
        while (marker == 0xFF) {
            marker = in.get();
        }
        if (marker == EOF) break;

        // EOI or SOS -> stop scanning
        if (marker == 0xD9 || marker == 0xDA) break;

        // Standalone markers without length
        if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
            continue;
        }

        uint8_t len_bytes[2] = {};
        if (!in.read(reinterpret_cast<char *>(len_bytes), 2)) break;
        uint16_t seg_len = read_be16(len_bytes);
        if (seg_len < 2) break;

        bool is_sof = (marker >= 0xC0 && marker <= 0xC3) ||
                      (marker >= 0xC5 && marker <= 0xC7) ||
                      (marker >= 0xC9 && marker <= 0xCB) ||
                      (marker >= 0xCD && marker <= 0xCF);
        if (is_sof) {
            if (seg_len < 7) break;
            uint8_t sof[5] = {};
            if (!in.read(reinterpret_cast<char *>(sof), 5)) break;
            int height = static_cast<int>(read_be16(sof + 1));
            int width = static_cast<int>(read_be16(sof + 3));
            return std::make_pair(width, height);
        }

        in.seekg(static_cast<std::streamoff>(seg_len - 2), std::ios::cur);
    }
    return std::nullopt;
}

std::pair<int, int> probe_dimensions_with_ffprobe(const std::filesystem::path &file_path) {
    const std::string path_str = file_path.string();
    if (path_str.empty() || path_str.find('\0') != std::string::npos) {
        return {0, 0};
    }

    std::string output;
    auto run_res = utils::ProcessRunner::run(
        {"ffprobe",
         "-v",
         "error",
         "-protocol_whitelist",
         "file",
         "-select_streams",
         "v:0",
         "-show_entries",
         "stream=width,height",
         "-of",
         "csv=s=x:p=0",
         "-i",
         "file:" + path_str},
        [&output](const uint8_t *data, size_t size) {
            output.append(reinterpret_cast<const char *>(data), size);
        },
        4096);

    if (!run_res.has_value() || run_res.value() != 0) {
        return {0, 0};
    }

    size_t x_pos = output.find('x');
    if (x_pos == std::string::npos) {
        return {0, 0};
    }

    try {
        long long w = std::stoll(output.substr(0, x_pos));
        long long h = std::stoll(output.substr(x_pos + 1));
        if (w <= 0 || h <= 0) {
            return {0, 0};
        }
        int clamped_w = (w > INT32_MAX) ? INT32_MAX : static_cast<int>(w);
        int clamped_h = (h > INT32_MAX) ? INT32_MAX : static_cast<int>(h);
        return {clamped_w, clamped_h};
    } catch (...) {
    }
    return {0, 0};
}

struct CasRollbackGuard {
    bool active = false;
    std::filesystem::path path;
    ~CasRollbackGuard() noexcept {
        if (active && !path.empty()) {
            std::error_code ec;
            std::filesystem::remove(path, ec);
        }
    }
};

} // namespace

bool ImageService::is_valid_role(std::string_view role) {
    static constexpr std::array<std::string_view, 16> ALLOWED = {
        "front",
        "back",
        "leaflet",
        "medium",
        "matrix",
        "spine",
        "tray",
        "sleeve",
        "artist_avatar",
        "artist_banner",
        "artist_logo",
        "live",
        "studio",
        "series_logo",
        "thumbnail",
        "other"};
    for (const auto &r : ALLOWED) {
        if (role == r) return true;
    }
    return false;
}

bool ImageService::is_single_slot_role(std::string_view role) {
    static constexpr std::array<std::string_view, 6> SINGLE_SLOT = {
        "front",
        "artist_avatar",
        "artist_banner",
        "artist_logo",
        "back",
        "thumbnail"};
    for (const auto &r : SINGLE_SLOT) {
        if (role == r) return true;
    }
    return false;
}

bool ImageService::is_valid_dimensions(int width, int height) {
    if (width <= 0 || height <= 0) {
        return false;
    }
    if (width > MAX_IMAGE_DIMENSION || height > MAX_IMAGE_DIMENSION) {
        return false;
    }
    const uint64_t pixels = static_cast<uint64_t>(width) * static_cast<uint64_t>(height);
    return pixels <= MAX_IMAGE_PIXELS;
}

std::string ImageService::extension_for_mime(std::string_view mime_type) {
    if (mime_type == "image/jpeg" || mime_type == "image/jpg") return ".jpg";
    if (mime_type == "image/png") return ".png";
    if (mime_type == "image/webp") return ".webp";
    if (mime_type == "image/gif") return ".gif";
    if (mime_type == "image/bmp") return ".bmp";
    if (mime_type == "image/tiff") return ".tiff";
    if (mime_type == "image/avif") return ".avif";
    if (mime_type == "image/heic") return ".heic";
    return ".img";
}

std::optional<ImageFormatInfo> ImageService::detect_format_from_bytes(const std::vector<uint8_t> &header) {
    const size_t n = header.size();
    const uint8_t *b = header.data();

    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (n >= 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 &&
        b[4] == 0x0D && b[5] == 0x0A && b[6] == 0x1A && b[7] == 0x0A) {
        return ImageFormatInfo{"image/png", ".png"};
    }

    // JPEG: FF D8 FF
    if (n >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
        return ImageFormatInfo{"image/jpeg", ".jpg"};
    }

    // WebP: RIFF....WEBP
    if (n >= 12 && bytes_eq(b, "RIFF", 4) && bytes_eq(b + 8, "WEBP", 4)) {
        return ImageFormatInfo{"image/webp", ".webp"};
    }

    // GIF: GIF87a or GIF89a
    if (n >= 6 && (bytes_eq(b, "GIF87a", 6) || bytes_eq(b, "GIF89a", 6))) {
        return ImageFormatInfo{"image/gif", ".gif"};
    }

    // BMP: BM + >= 26 bytes + reserved [6..9] == 0 + pixel offset >= 26 + valid DIB header size
    if (n >= 26 && b[0] == 0x42 && b[1] == 0x4D) {
        uint32_t reserved = read_le32(b + 6);
        uint32_t pixel_offset = read_le32(b + 10);
        uint32_t dib_size = read_le32(b + 14);
        bool valid_dib = (dib_size == 12 || dib_size == 40 || dib_size == 52 ||
                          dib_size == 56 || dib_size == 108 || dib_size == 124);
        if (reserved == 0 && pixel_offset >= 26 && valid_dib) {
            return ImageFormatInfo{"image/bmp", ".bmp"};
        }
    }

    // TIFF: II*\0 or MM\0*
    if (n >= 4 && ((b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0x00) ||
                   (b[0] == 0x4D && b[1] == 0x4D && b[2] == 0x00 && b[3] == 0x2A))) {
        return ImageFormatInfo{"image/tiff", ".tiff"};
    }

    // ISO BMFF: ....ftyp<brand>
    if (n >= 12 && bytes_eq(b + 4, "ftyp", 4)) {
        uint32_t box_size = read_be32(b);
        size_t limit = (box_size >= 12) ? std::min<size_t>(n, box_size) : n;

        auto match_brand = [](const uint8_t *brand) -> std::optional<ImageFormatInfo> {
            if (bytes_eq(brand, "avif", 4) || bytes_eq(brand, "avis", 4)) {
                return ImageFormatInfo{"image/avif", ".avif"};
            }
            if (bytes_eq(brand, "heic", 4) || bytes_eq(brand, "heix", 4) ||
                bytes_eq(brand, "hevc", 4) || bytes_eq(brand, "hevx", 4) ||
                bytes_eq(brand, "mif1", 4) || bytes_eq(brand, "msf1", 4)) {
                return ImageFormatInfo{"image/heic", ".heic"};
            }
            return std::nullopt;
        };

        if (auto res = match_brand(b + 8); res) {
            return res;
        }
        for (size_t offset = 16; offset + 4 <= limit; offset += 4) {
            if (auto res = match_brand(b + offset); res) {
                return res;
            }
        }
    }

    return std::nullopt;
}

std::pair<int, int> ImageService::parse_dimensions(
    const std::filesystem::path &file_path, const std::string &mime_type) {
    if (mime_type == "image/jpeg") {
        if (auto dims = parse_jpeg_dimensions(file_path); dims.has_value()) {
            return *dims;
        }
        return probe_dimensions_with_ffprobe(file_path);
    }

    std::ifstream in(file_path, std::ios::binary);
    if (in.is_open()) {
        std::array<uint8_t, 64> buf = {};
        in.read(reinterpret_cast<char *>(buf.data()), static_cast<std::streamsize>(buf.size()));
        const size_t n = static_cast<size_t>(in.gcount());

        if (mime_type == "image/png" && n >= 24 && bytes_eq(buf.data() + 12, "IHDR", 4)) {
            uint32_t raw_w = read_be32(buf.data() + 16);
            uint32_t raw_h = read_be32(buf.data() + 20);
            if (raw_w == 0 || raw_h == 0) return {0, 0};
            if (raw_w > static_cast<uint32_t>(INT32_MAX) || raw_h > static_cast<uint32_t>(INT32_MAX)) {
                return {INT32_MAX, INT32_MAX};
            }
            return {static_cast<int>(raw_w), static_cast<int>(raw_h)};
        } else if (mime_type == "image/gif" && n >= 10) {
            int w = static_cast<int>(read_le16(buf.data() + 6));
            int h = static_cast<int>(read_le16(buf.data() + 8));
            if (w == 0 || h == 0) return {0, 0};
            return {w, h};
        } else if (mime_type == "image/bmp" && n >= 26) {
            uint32_t dib_size = read_le32(buf.data() + 14);
            if (dib_size == 12) {
                int w = static_cast<int>(read_le16(buf.data() + 18));
                int h = static_cast<int>(read_le16(buf.data() + 20));
                if (w == 0 || h == 0) return {0, 0};
                return {w, h};
            } else if (dib_size >= 40) {
                int32_t w = read_le_i32(buf.data() + 18);
                int32_t h = read_le_i32(buf.data() + 22);
                if (w <= 0 || h == 0 || h == INT32_MIN) return {0, 0};
                return {static_cast<int>(w), static_cast<int>(std::abs(h))};
            }
        } else if (mime_type == "image/webp" && n >= 30) {
            if (bytes_eq(buf.data() + 12, "VP8 ", 4) &&
                buf[23] == 0x9D && buf[24] == 0x01 && buf[25] == 0x2A) {
                int w = static_cast<int>(read_le16(buf.data() + 26) & 0x3FFF);
                int h = static_cast<int>(read_le16(buf.data() + 28) & 0x3FFF);
                if (w == 0 || h == 0) return {0, 0};
                return {w, h};
            } else if (bytes_eq(buf.data() + 12, "VP8L", 4) && buf[20] == 0x2F) {
                uint32_t bits = read_le32(buf.data() + 21);
                int w = static_cast<int>((bits & 0x3FFF) + 1);
                int h = static_cast<int>(((bits >> 14) & 0x3FFF) + 1);
                return {w, h};
            } else if (bytes_eq(buf.data() + 12, "VP8X", 4)) {
                int w = static_cast<int>(read_le24(buf.data() + 24) + 1);
                int h = static_cast<int>(read_le24(buf.data() + 27) + 1);
                return {w, h};
            }
        }
    }

    return probe_dimensions_with_ffprobe(file_path);
}

ImageService::ImageService(
    IDatabaseContext &db_context,
    IAssetRepository &asset_repo,
    IImageRepository &image_repo,
    ISourceDataRepository *source_data_repo,
    const std::string &storage_root)
    : m_db_context(db_context),
      m_asset_repo(asset_repo),
      m_image_repo(image_repo),
      m_source_data_repo(source_data_repo),
      m_storage_root(storage_root) {}

std::string ImageService::resolve_cas_file_path(
    const std::string &file_hash, const std::string &mime_type) const {
    if (!utils::StorageHelper::is_valid_sha256_hex(file_hash)) {
        return "";
    }
    const std::string ext = extension_for_mime(mime_type);
    if (!ext.empty() && utils::StorageHelper::is_valid_extension(ext)) {
        std::error_code ec;
        auto cas_path = utils::StorageHelper::resolve_cas_path(m_storage_root, file_hash, ext);
        if (std::filesystem::exists(cas_path, ec) && !ec) {
            return cas_path.string();
        }
    }
    std::error_code dir_ec;
    if (auto cas_dir = utils::StorageHelper::resolve_cas_dir(m_storage_root, file_hash);
        std::filesystem::exists(cas_dir, dir_ec) && !dir_ec) {
        if (auto found = utils::StorageHelper::find_file_by_prefix(cas_dir, file_hash);
            found.has_value()) {
            std::error_code found_ec;
            if (std::filesystem::exists(found.value(), found_ec) && !found_ec) {
                return found.value();
            }
        }
    }
    if (!utils::StorageHelper::is_valid_extension(ext)) {
        return "";
    }
    return utils::StorageHelper::resolve_cas_path(m_storage_root, file_hash, ext).string();
}

tl::expected<IngestImageResult, Error> ImageService::ingest_image(const IngestImageRequest &req) {
    // 1. Validate source_path
    if (req.source_path.empty() ||
        !utils::is_valid_utf8(req.source_path) ||
        utils::contains_control_chars(req.source_path, false)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid source_path."});
    }

    const std::filesystem::path src_path(req.source_path);
    std::error_code ec;
    if (!std::filesystem::exists(src_path, ec) || ec) {
        return tl::unexpected(Error{ErrorType::NotFound, "Source image file not found: " + req.source_path});
    }
    if (!std::filesystem::is_regular_file(src_path, ec) || ec) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Source path is not a regular file: " + req.source_path});
    }

    const uintmax_t src_size = std::filesystem::file_size(src_path, ec);
    if (ec) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to inspect source image file size: " + ec.message()});
    }
    if (src_size == 0) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Source image file is empty."});
    }
    if (src_size > MAX_IMAGE_FILE_BYTES) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "Source image file exceeds maximum allowed size of 25 MiB."});
    }

    // 2. Stage file into temp directory FIRST so size check, magic-byte detection,
    //    dimension parsing, and SHA-256 hashing all operate on the same immutable snapshot (no TOCTOU).
    std::filesystem::path temp_path;
    try {
        temp_path = utils::StorageHelper::generate_temp_path(m_storage_root, ".tmp");
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to allocate temporary file path: " + std::string(e.what())});
    }
    utils::TempCleanup temp_cleanup(temp_path);

    if (auto copy_res = utils::StorageHelper::copy_to_temp(req.source_path, temp_path); !copy_res) {
        return tl::unexpected(Error{ErrorType::OperationFailed, copy_res.error()});
    }

    auto staged_size_res = utils::StorageHelper::get_file_size(temp_path);
    if (!staged_size_res) {
        return tl::unexpected(Error{ErrorType::OperationFailed, staged_size_res.error()});
    }
    const uintmax_t file_size = staged_size_res.value();
    if (file_size == 0) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Source image file is empty."});
    }
    if (file_size > MAX_IMAGE_FILE_BYTES) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "Source image file exceeds maximum allowed size of 25 MiB."});
    }

    // 3. Read magic bytes from staged temp file and detect image format
    std::vector<uint8_t> header(64, 0);
    {
        std::ifstream in(temp_path, std::ios::binary);
        if (!in.is_open()) {
            return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to open staged image file."});
        }
        in.read(reinterpret_cast<char *>(header.data()), static_cast<std::streamsize>(header.size()));
        header.resize(static_cast<size_t>(in.gcount()));
    }

    auto format_opt = detect_format_from_bytes(header);
    if (!format_opt.has_value()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Unsupported or non-image file format."});
    }
    const ImageFormatInfo &fmt = *format_opt;

    // 4. Parse & validate dimensions (anti-decompression-bomb & 0x0 guard) BEFORE hashing/CAS/DB writes
    auto [width, height] = parse_dimensions(temp_path, fmt.mime_type);
    if (width <= 0 || height <= 0) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Image has invalid or unreadable dimensions (must be greater than 0x0)."});
    }
    if (!is_valid_dimensions(width, height)) {
        return tl::unexpected(Error{
            ErrorType::InvalidValue,
            "Image dimensions (" + std::to_string(width) + "x" + std::to_string(height) +
                ") exceed maximum allowed limits (16384x16384, 100 MP)."});
    }

    const std::string file_hash = utils::Sha256::hash_file(temp_path.string());
    if (file_hash.empty()) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to compute SHA-256 hash of image file."});
    }
    const std::string image_hash = file_hash;

    std::filesystem::path cas_dir;
    std::filesystem::path target_path;
    try {
        cas_dir = utils::StorageHelper::resolve_cas_dir(m_storage_root, file_hash);
        target_path = utils::StorageHelper::resolve_cas_path(m_storage_root, file_hash, fmt.extension);
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to resolve CAS path: " + std::string(e.what())});
    }

    std::string final_mime = fmt.mime_type;
    int final_width = width;
    int final_height = height;
    uintmax_t final_size = file_size;
    std::string final_dominant_color;

    // 5. Atomic CAS publication + DB writes inside BEGIN IMMEDIATE transaction
    try {
        auto tx = m_db_context.begin_transaction();
        CasRollbackGuard cas_guard;

        auto asset_existed_res = m_asset_repo.exists(file_hash);
        if (!asset_existed_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to check Asset existence: " + asset_existed_res.error()});
        }
        const bool asset_existed_in_db = asset_existed_res.value();

        auto disk_match = utils::StorageHelper::find_file_by_prefix(cas_dir, file_hash);
        bool disk_exists = false;
        if (disk_match.has_value()) {
            std::error_code exist_ec;
            bool exists = std::filesystem::exists(disk_match.value(), exist_ec);
            if (exist_ec) {
                return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to inspect CAS file: " + exist_ec.message()});
            }
            disk_exists = exists;
        } else if (disk_match.error().find("Failed to ") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::OperationFailed, disk_match.error()});
        }

        if (!disk_exists) {
            auto move_res = utils::StorageHelper::move_to_cas_if_absent(temp_path, target_path);
            if (!move_res.has_value()) {
                return tl::unexpected(Error{ErrorType::OperationFailed, move_res.error()});
            }
            temp_cleanup.dismiss();
            if (move_res.value() && !asset_existed_in_db) {
                cas_guard.active = true;
                cas_guard.path = target_path;
            }
        } else {
            if (auto seal_res = utils::StorageHelper::ensure_readonly(disk_match.value()); !seal_res) {
                return tl::unexpected(Error{ErrorType::OperationFailed, seal_res.error()});
            }
        }

        Asset asset;
        asset.file_hash = file_hash;
        asset.mime_type = fmt.mime_type;
        asset.asset_type = "image";
        asset.file_size = static_cast<int64_t>(file_size);

        if (auto asset_res = m_asset_repo.insert_if_absent(asset); !asset_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to insert Asset: " + asset_res.error()});
        }

        Image img;
        img.image_hash = image_hash;
        img.file_hash = file_hash;
        img.width = width;
        img.height = height;
        img.dominant_color = "";

        auto img_ins_res = m_image_repo.insert_if_absent(img);
        if (!img_ins_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to insert Image: " + img_ins_res.error()});
        }

        if (!img_ins_res.value()) {
            // Preserve existing metadata if image already existed
            if (auto existing_img = m_image_repo.get(image_hash); existing_img) {
                final_width = existing_img->width;
                final_height = existing_img->height;
                final_dominant_color = existing_img->dominant_color;
            }
            if (auto existing_asset = m_asset_repo.get(file_hash); existing_asset) {
                if (!existing_asset->mime_type.empty()) final_mime = existing_asset->mime_type;
                if (existing_asset->file_size > 0) final_size = static_cast<uintmax_t>(existing_asset->file_size);
            }
        }

        if (!asset_existed_in_db && m_source_data_repo != nullptr) {
            SourceData sd;
            sd.id = UuidGenerator::generate_v4();
            sd.file_hash = file_hash;
            sd.source_type = req.source_type.empty() ? "local_import" : req.source_type;
            sd.original_path = req.source_path;
            if (req.note.has_value()) {
                sd.note = *req.note;
            }
            if (auto sd_res = m_source_data_repo->insert(sd); !sd_res) {
                return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to insert Source_Data: " + sd_res.error()});
            }
        }

        // Disarm CAS rollback guard BEFORE commit()
        cas_guard.active = false;
        tx->commit();
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, e.what()});
    }

    IngestImageResult result;
    result.image_hash = image_hash;
    result.file_hash = file_hash;
    result.path = resolve_cas_file_path(file_hash, final_mime);
    result.mime_type = final_mime;
    result.width = final_width;
    result.height = final_height;
    result.file_size = final_size;
    result.dominant_color = final_dominant_color;
    return result;
}

tl::expected<SetEntityImageResult, Error> ImageService::set_entity_image(const SetEntityImageRequest &req) {
    if (!is_valid_role(req.role)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid image role: " + req.role});
    }

    const bool replace_role = req.replace_role.value_or(is_single_slot_role(req.role));

    auto set_res = m_image_repo.set_entity_image(req.entity_id, req.image_hash, req.role, replace_role);
    if (!set_res) {
        const std::string &err = set_res.error();
        if (err.find("Target Entity not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::EntityNotFound, "Entity not found: " + req.entity_id});
        }
        if (err.find("Target Image not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::NotFound, "Image not found: " + req.image_hash});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, err});
    }

    auto img_res = m_image_repo.get(req.image_hash);
    if (!img_res) {
        return tl::unexpected(Error{ErrorType::NotFound, "Image not found: " + req.image_hash});
    }
    const Image &img = img_res.value();

    std::string mime_type;
    if (auto asset_res = m_asset_repo.get(img.file_hash); asset_res) {
        mime_type = asset_res->mime_type;
    }

    SetEntityImageResult result;
    result.entity_id = req.entity_id;
    result.image_hash = img.image_hash;
    result.file_hash = img.file_hash;
    result.path = resolve_cas_file_path(img.file_hash, mime_type);
    result.mime_type = mime_type;
    result.width = img.width;
    result.height = img.height;
    result.dominant_color = img.dominant_color;
    result.role = req.role;
    return result;
}

tl::expected<UnlinkEntityImageResult, Error> ImageService::unlink_entity_image(const UnlinkEntityImageRequest &req) {
    if (!req.image_hash.has_value() && !req.role.has_value()) {
        return tl::unexpected(Error{ErrorType::MissingParameter, "At least one of 'image_hash' or 'role' must be provided."});
    }
    if (req.role.has_value() && !is_valid_role(*req.role)) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid image role: " + *req.role});
    }

    auto unlink_res = m_image_repo.unlink_entity_images(req.entity_id, req.image_hash, req.role);
    if (!unlink_res) {
        const std::string &err = unlink_res.error();
        if (err.find("Target Entity not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::EntityNotFound, "Entity not found: " + req.entity_id});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, err});
    }

    if (unlink_res.value() == 0) {
        return tl::unexpected(Error{ErrorType::RelationNotFound, "No matching entity image relation found."});
    }

    return UnlinkEntityImageResult{
        .entity_id = req.entity_id,
        .removed_count = unlink_res.value()};
}

tl::expected<ListImagesResult, Error> ImageService::list_images(
    int offset,
    int limit,
    const std::optional<std::string> &entity_id,
    const std::optional<std::string> &search) {
    auto page_res = m_image_repo.list_with_stats(offset, limit, entity_id, search);
    if (!page_res) {
        if (page_res.error().find("Entity not found") != std::string::npos) {
            return tl::unexpected(Error{ErrorType::EntityNotFound, "Entity not found: " + entity_id.value_or("")});
        }
        return tl::unexpected(Error{ErrorType::DatabaseError, page_res.error()});
    }

    const auto &page = page_res.value();
    ListImagesResult res;
    res.total = page.total;
    res.offset = page.offset;
    res.limit = page.limit;
    res.items.reserve(page.items.size());

    for (const auto &entry : page.items) {
        ListImagesItem item;
        item.image_hash = entry.image.image_hash;
        item.file_hash = entry.image.file_hash;
        item.path = resolve_cas_file_path(entry.image.file_hash, entry.mime_type);
        item.mime_type = entry.mime_type;
        item.width = entry.image.width;
        item.height = entry.image.height;
        item.file_size = entry.file_size;
        item.dominant_color = entry.image.dominant_color;
        item.reference_count = entry.reference_count;
        item.source_label = entry.source_label;
        res.items.push_back(std::move(item));
    }

    return res;
}

} // namespace lyra
