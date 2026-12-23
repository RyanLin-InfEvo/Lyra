/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "ingestion_service.h"
#include "artist_governance_service.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <limits>
#include <memory>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "../models/album.h"
#include "../models/artist.h"
#include "../models/asset.h"
#include "../models/audio.h"
#include "../models/relation_types.h"
#include "../models/source_data.h"
#include "../models/track.h"
#include "../services/configuration_service.h"
#include "../services/database_context.h"
#include "../services/image_service.h"
#include "../services/repositories/i_album_repository.h"
#include "../services/repositories/i_artist_repository.h"
#include "../services/repositories/i_asset_repository.h"
#include "../services/repositories/i_audio_repository.h"
#include "../services/repositories/i_image_repository.h"
#include "../services/repositories/i_source_data_repository.h"
#include "../services/repositories/i_track_repository.h"
#include "../services/text_service.h"
#include "../services/waveform_service.h"
#include "../utils/audio_helper.h"
#include "../utils/sha256.h"
#include "../utils/storage_helper.h"
#include "../utils/unicode_normalizer.h"
#include "../utils/utf8_helper.h"
#include "../utils/uuid_generator.h"

namespace lyra {

namespace {

/**
 * Detects the image format (MIME type and file extension) of raw binary image data
 * by inspecting magic byte signatures at specific offsets.
 */
ImageFormatInfo detect_image_format(const std::vector<uint8_t> &img_bytes) {
    // 1. PNG Signature: \x89PNG\r\n\x1a\n (0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)
    if (img_bytes.size() >= 8 &&
        img_bytes[0] == 0x89 && img_bytes[1] == 'P' && img_bytes[2] == 'N' && img_bytes[3] == 'G' &&
        img_bytes[4] == 0x0D && img_bytes[5] == 0x0A && img_bytes[6] == 0x1A && img_bytes[7] == 0x0A) {
        return {"image/png", ".png"};
    }

    // 2. JPEG Signature: \xFF\xD8\xFF
    if (img_bytes.size() >= 3 &&
        img_bytes[0] == 0xFF && img_bytes[1] == 0xD8 && img_bytes[2] == 0xFF) {
        return {"image/jpeg", ".jpg"};
    }

    // 3. GIF Signature: Starts with "GIF" (GIF87a or GIF89a)
    if (img_bytes.size() >= 6 &&
        img_bytes[0] == 'G' && img_bytes[1] == 'I' && img_bytes[2] == 'F') {
        return {"image/gif", ".gif"};
    }

    // 4. WebP Signature: "RIFF" at offset 0 and "WEBP" at offset 8
    if (img_bytes.size() >= 12 &&
        img_bytes[0] == 'R' && img_bytes[1] == 'I' && img_bytes[2] == 'F' && img_bytes[3] == 'F' &&
        img_bytes[8] == 'W' && img_bytes[9] == 'E' && img_bytes[10] == 'B' && img_bytes[11] == 'P') {
        return {"image/webp", ".webp"};
    }

    // 5. BMP Signature: Starts with "BM" (0x42, 0x4D)
    if (img_bytes.size() >= 2 &&
        img_bytes[0] == 'B' && img_bytes[1] == 'M') {
        return {"image/bmp", ".bmp"};
    }

    // 6. TIFF Signature: Little-endian "II*\0" (0x49 0x49 0x2A 0x00) or Big-endian "MM\0*" (0x4D 0x4D 0x00 0x2A)
    if (img_bytes.size() >= 4) {
        if ((img_bytes[0] == 'I' && img_bytes[1] == 'I' && img_bytes[2] == 0x2A && img_bytes[3] == 0x00) ||
            (img_bytes[0] == 'M' && img_bytes[1] == 'M' && img_bytes[2] == 0x00 && img_bytes[3] == 0x2A)) {
            return {"image/tiff", ".tiff"};
        }
    }

    // 7. ISOBMFF formats: HEIC/HEIF and AVIF
    // Checks for 'ftyp' box type starting at byte offset 4
    if (img_bytes.size() >= 12 &&
        img_bytes[4] == 'f' && img_bytes[5] == 't' && img_bytes[6] == 'y' && img_bytes[7] == 'p') {

        auto matches_brand = [&](size_t offset, const char brand[4]) {
            return offset + 4 <= img_bytes.size() &&
                   img_bytes[offset] == brand[0] &&
                   img_bytes[offset + 1] == brand[1] &&
                   img_bytes[offset + 2] == brand[2] &&
                   img_bytes[offset + 3] == brand[3];
        };

        // Total ftyp box size in big-endian bytes 0..3
        uint32_t box_size = (static_cast<uint32_t>(img_bytes[0]) << 24) |
                            (static_cast<uint32_t>(img_bytes[1]) << 16) |
                            (static_cast<uint32_t>(img_bytes[2]) << 8) |
                            static_cast<uint32_t>(img_bytes[3]);

        size_t max_offset = img_bytes.size();
        if (box_size > 0 && static_cast<size_t>(box_size) < max_offset) {
            max_offset = static_cast<size_t>(box_size);
        }

        bool is_avif = false;
        bool is_heic = false;

        static const char AVIF_BRANDS[][4] = {{'a', 'v', 'i', 'f'}, {'a', 'v', 'i', 's'}};
        static const char HEIC_BRANDS[][4] = {
            {'h', 'e', 'i', 'c'}, {'h', 'e', 'i', 'x'}, {'h', 'e', 'v', 'c'}, {'m', 'i', 'f', '1'}, {'m', 's', 'f', '1'}};

        for (size_t offset = 8; offset + 4 <= max_offset; offset += 4) {
            if (offset == 12) continue; // Skip 4-byte minor version field

            for (const auto &b : AVIF_BRANDS) {
                if (matches_brand(offset, b)) {
                    is_avif = true;
                    break;
                }
            }
            if (is_avif) break;

            for (const auto &b : HEIC_BRANDS) {
                if (matches_brand(offset, b)) {
                    is_heic = true;
                    break;
                }
            }
            if (is_heic) break;
        }

        if (is_avif) {
            return {"image/avif", ".avif"};
        }
        if (is_heic) {
            return {"image/heic", ".heic"};
        }
    }

    // Default fallback format: JPEG
    return {"image/jpeg", ".jpg"};
}

bool has_non_whitespace(const std::optional<std::string> &value) {
    return value.has_value() && !utils::trim_unicode_whitespace(*value).empty();
}

std::string sanitize_utf8_for_json(std::string_view input) {
    if (utils::is_valid_utf8(input)) {
        return std::string(input);
    }

    std::string out;
    out.reserve(input.size());
    size_t i = 0;
    while (i < input.size()) {
        const unsigned char c = static_cast<unsigned char>(input[i]);
        if (c == 0x00) {
            out += "\xEF\xBF\xBD";
            ++i;
            continue;
        }
        size_t len = 1;
        if (c < 0x80) {
            len = 1;
        } else if ((c & 0xE0) == 0xC0) {
            len = 2;
        } else if ((c & 0xF0) == 0xE0) {
            len = 3;
        } else if ((c & 0xF8) == 0xF0) {
            len = 4;
        } else {
            out += "\xEF\xBF\xBD";
            ++i;
            continue;
        }

        if (i + len <= input.size() && utils::is_valid_utf8(input.substr(i, len))) {
            out.append(input.data() + i, len);
            i += len;
        } else {
            out += "\xEF\xBF\xBD";
            ++i;
        }
    }
    return out;
}

std::optional<std::string> sanitize_optional_tag(const std::optional<std::string> &tag) {
    if (!has_non_whitespace(tag)) {
        return std::nullopt;
    }
    return sanitize_utf8_for_json(*tag);
}

constexpr size_t kMaxRawArtistBytes = 512;

std::string truncate_utf8_safe(std::string_view input, size_t max_bytes) {
    if (input.size() <= max_bytes) {
        return std::string(input);
    }
    size_t cut = max_bytes;
    while (cut > 0 && (static_cast<unsigned char>(input[cut]) & 0xC0u) == 0x80u) {
        --cut;
    }
    return std::string(input.substr(0, cut));
}

std::optional<std::string> sanitize_artist_tag(const std::optional<std::string> &tag) {
    if (!tag.has_value()) {
        return std::nullopt;
    }
    const std::string_view view(*tag);
    if (view.find('\0') == std::string_view::npos) {
        std::string clean = utils::trim_unicode_whitespace(sanitize_utf8_for_json(*tag));
        if (clean.empty()) {
            return std::nullopt;
        }
        if (clean.size() > kMaxRawArtistBytes) {
            clean = utils::trim_unicode_whitespace(truncate_utf8_safe(clean, kMaxRawArtistBytes));
        }
        if (clean.empty()) {
            return std::nullopt;
        }
        return clean;
    }
    std::string joined;
    joined.reserve(std::min(tag->size(), kMaxRawArtistBytes));
    size_t start = 0;
    while (start <= view.size()) {
        size_t end = view.find('\0', start);
        if (end == std::string_view::npos) {
            end = view.size();
        }
        std::string segment = utils::trim_unicode_whitespace(view.substr(start, end - start));
        if (!segment.empty()) {
            if (!joined.empty()) {
                joined += "; ";
            }
            joined += segment;
        }
        if (end >= view.size()) {
            break;
        }
        start = end + 1;
    }
    if (joined.empty()) {
        return std::nullopt;
    }
    std::string clean = sanitize_utf8_for_json(joined);
    if (clean.size() > kMaxRawArtistBytes) {
        clean = utils::trim_unicode_whitespace(truncate_utf8_safe(clean, kMaxRawArtistBytes));
    }
    if (clean.empty()) {
        return std::nullopt;
    }
    return clean;
}

int count_text_lines(std::string_view normalized) {
    if (normalized.empty()) {
        return 0;
    }
    int lines = 1;
    for (size_t i = 0; i < normalized.size(); ++i) {
        if (normalized[i] == '\n' && i + 1 < normalized.size()) {
            ++lines;
        }
    }
    return lines;
}

std::string build_lyrics_preview(std::string_view normalized, size_t max_bytes = 120) {
    // Pick the first non-empty line for a clean single-line table/tooltip preview.
    size_t pos = 0;
    std::string_view first_line;
    while (pos <= normalized.size()) {
        const size_t nl = normalized.find('\n', pos);
        const std::string_view raw_line = (nl == std::string_view::npos)
                                              ? normalized.substr(pos)
                                              : normalized.substr(pos, nl - pos);
        const size_t start = raw_line.find_first_not_of(" \t\r");
        if (start != std::string_view::npos) {
            const size_t end = raw_line.find_last_not_of(" \t\r");
            first_line = raw_line.substr(start, end - start + 1);
            break;
        }
        if (nl == std::string_view::npos) {
            break;
        }
        pos = nl + 1;
    }

    std::string clean = sanitize_utf8_for_json(first_line);
    if (clean.size() <= max_bytes) {
        return clean;
    }

    size_t cut = max_bytes;
    while (cut > 0 && (static_cast<unsigned char>(clean[cut]) & 0xC0) == 0x80) {
        --cut;
    }
    return clean.substr(0, cut) + "...";
}

struct ParsedRecordingDate {
    std::optional<uint16_t> year = std::nullopt;
    std::optional<uint8_t> month = std::nullopt;
    std::optional<uint8_t> day = std::nullopt;
};

std::string_view trim_ascii_view(std::string_view s) {
    const size_t start = s.find_first_not_of(" \t\r\n");
    if (start == std::string_view::npos) {
        return {};
    }
    const size_t end = s.find_last_not_of(" \t\r\n");
    return s.substr(start, end - start + 1);
}

ParsedRecordingDate parse_recording_date(const std::string &date_str) {
    ParsedRecordingDate parsed;
    const std::string_view trimmed = trim_ascii_view(date_str);
    if (trimmed.length() < 4) {
        return parsed;
    }

    auto parse_fixed_digits = [](std::string_view sv, size_t offset, size_t len) -> std::optional<int> {
        if (offset + len > sv.size()) {
            return std::nullopt;
        }
        int val = 0;
        for (size_t i = 0; i < len; ++i) {
            const unsigned char c = static_cast<unsigned char>(sv[offset + i]);
            if (!std::isdigit(c)) {
                return std::nullopt;
            }
            val = val * 10 + (c - '0');
        }
        return val;
    };

    const auto year_val = parse_fixed_digits(trimmed, 0, 4);
    if (!year_val || *year_val < 1 || *year_val > 3000) {
        return parsed;
    }
    parsed.year = static_cast<uint16_t>(*year_val);

    // Require valid year before parsing month (supports YYYY-MM and YYYY-MM-DD).
    if (trimmed.length() >= 7 && trimmed[4] == '-') {
        const auto month_val = parse_fixed_digits(trimmed, 5, 2);
        if (month_val && *month_val >= 1 && *month_val <= 12) {
            parsed.month = static_cast<uint8_t>(*month_val);
            // Require valid month before parsing day.
            if (trimmed.length() >= 10 && trimmed[7] == '-') {
                const auto day_val = parse_fixed_digits(trimmed, 8, 2);
                if (day_val && *day_val >= 1 && *day_val <= 31) {
                    parsed.day = static_cast<uint8_t>(*day_val);
                }
            }
        }
    }

    return parsed;
}

std::optional<int> parse_track_position(const std::string &track_str) {
    const std::string_view trimmed = trim_ascii_view(track_str);
    std::string pos_str;
    for (char c : trimmed) {
        if (std::isdigit(static_cast<unsigned char>(c))) {
            pos_str += c;
        } else {
            break;
        }
    }
    if (pos_str.empty()) {
        return std::nullopt;
    }
    try {
        const int pos = std::stoi(pos_str);
        if (pos > 0) {
            return pos;
        }
    } catch (...) {
        // ignore overflow
    }
    return std::nullopt;
}

std::string derive_format_from_probe_meta(const utils::MediaMetadata &meta) {
    auto normalize_tok = [](std::string_view sv) -> std::string {
        const size_t comma = sv.find(',');
        const std::string_view first = trim_ascii_view(comma == std::string_view::npos ? sv : sv.substr(0, comma));
        std::string lower(first);
        std::transform(lower.begin(), lower.end(), lower.begin(),
                       [](unsigned char c) { return std::tolower(c); });
        return lower;
    };

    if (meta.audio_codec.has_value() && !meta.audio_codec->empty()) {
        const std::string codec = normalize_tok(*meta.audio_codec);
        if (codec == "flac") return "FLAC";
        if (codec == "mp3") return "MP3";
        if (codec == "aac") return "AAC";
        if (codec == "alac") return "ALAC";
        if (codec == "opus") return "OPUS";
        if (codec == "vorbis") return "OGG";
        if (codec == "wavpack") return "WV";
        if (codec == "ape") return "APE";
        if (codec.rfind("dsd_", 0) == 0) {
            if (meta.format_name.has_value()) {
                const std::string fmt = normalize_tok(*meta.format_name);
                if (fmt == "dff" || fmt == "dsdiff") return "DFF";
            }
            return "DSF";
        }
        if (codec.rfind("pcm_", 0) == 0) {
            if (meta.format_name.has_value()) {
                const std::string fmt = normalize_tok(*meta.format_name);
                if (fmt == "aiff") return "AIFF";
            }
            return "WAV";
        }
    }

    if (meta.format_name.has_value() && !meta.format_name->empty()) {
        std::string fmt = normalize_tok(*meta.format_name);
        if (fmt == "mov" || fmt == "mp4" || fmt == "m4a") return "M4A";
        if (fmt == "matroska" || fmt == "webm") return "WEBM";
        std::transform(fmt.begin(), fmt.end(), fmt.begin(),
                       [](unsigned char c) { return std::toupper(c); });
        return fmt;
    }

    return "";
}

tl::expected<std::filesystem::path, Error> validate_regular_source_file(const std::string &source_path) {
    if (source_path.empty()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Source path must not be empty"});
    }
    std::error_code ec;
    const std::filesystem::path fs_path(source_path);
    const bool exists = std::filesystem::exists(fs_path, ec);
    if (ec || !exists || !std::filesystem::is_regular_file(fs_path, ec) || ec) {
        return tl::unexpected(
            Error{ErrorType::InvalidValue, "Source path does not exist or is not a regular file: " + source_path});
    }
    return fs_path;
}

class SingleCasRollbackGuard {
  public:
    bool active = false;
    std::filesystem::path path;

    ~SingleCasRollbackGuard() {
        if (active && !path.empty()) {
            (void)utils::StorageHelper::remove_file(path);
        }
    }

    void arm(std::filesystem::path p) {
        path = std::move(p);
        active = true;
    }

    void dismiss() { active = false; }
};

class CasRollbackCleanup {
  public:
    explicit CasRollbackCleanup(std::vector<std::filesystem::path> &paths)
        : m_paths(paths) {}
    ~CasRollbackCleanup() {
        if (!m_active) return;
        for (const auto &p : m_paths) {
            (void)utils::StorageHelper::remove_file(p);
        }
    }
    void dismiss() { m_active = false; }

  private:
    std::vector<std::filesystem::path> &m_paths;
    bool m_active = true;
};

std::string base64_encode(const std::vector<uint8_t> &bytes) {
    static constexpr char kAlphabet[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    std::string out;
    out.reserve(((bytes.size() + 2) / 3) * 4);
    size_t i = 0;
    while (i + 2 < bytes.size()) {
        const uint32_t triple = (static_cast<uint32_t>(bytes[i]) << 16) |
                                (static_cast<uint32_t>(bytes[i + 1]) << 8) |
                                static_cast<uint32_t>(bytes[i + 2]);
        out.push_back(kAlphabet[(triple >> 18) & 0x3F]);
        out.push_back(kAlphabet[(triple >> 12) & 0x3F]);
        out.push_back(kAlphabet[(triple >> 6) & 0x3F]);
        out.push_back(kAlphabet[triple & 0x3F]);
        i += 3;
    }
    const size_t rem = bytes.size() - i;
    if (rem == 1) {
        const uint32_t triple = static_cast<uint32_t>(bytes[i]) << 16;
        out.push_back(kAlphabet[(triple >> 18) & 0x3F]);
        out.push_back(kAlphabet[(triple >> 12) & 0x3F]);
        out.push_back('=');
        out.push_back('=');
    } else if (rem == 2) {
        const uint32_t triple = (static_cast<uint32_t>(bytes[i]) << 16) |
                                (static_cast<uint32_t>(bytes[i + 1]) << 8);
        out.push_back(kAlphabet[(triple >> 18) & 0x3F]);
        out.push_back(kAlphabet[(triple >> 12) & 0x3F]);
        out.push_back(kAlphabet[(triple >> 6) & 0x3F]);
        out.push_back('=');
    }
    return out;
}

struct AudioExtensionInfo {
    std::string mime_type;
    std::string format_label;
};

AudioExtensionInfo resolve_audio_extension_info(const std::string &ext) {
    std::string lower_ext = ext;
    std::transform(lower_ext.begin(), lower_ext.end(), lower_ext.begin(),
                   [](unsigned char c) { return std::tolower(c); });

    static const std::unordered_map<std::string_view, std::pair<std::string_view, std::string_view>> EXT_MAP = {
        {".wav", {"audio/wav", "WAV"}},
        {".mp3", {"audio/mpeg", "MP3"}},
        {".flac", {"audio/flac", "FLAC"}},
        {".ogg", {"audio/ogg", "OGG"}},
        {".opus", {"audio/opus", "OPUS"}},
        {".m4a", {"audio/mp4", "M4A"}},
        {".aac", {"audio/aac", "AAC"}},
        {".alac", {"audio/alac", "ALAC"}},
        {".webm", {"audio/webm", "WEBM"}},
        {".aiff", {"audio/x-aiff", "AIFF"}},
        {".aif", {"audio/x-aiff", "AIFF"}},
        {".wv", {"audio/x-wavpack", "WV"}},
        {".ape", {"audio/x-ape", "APE"}},
        {".dsf", {"audio/x-dsf", "DSF"}},
        {".dff", {"audio/x-dff", "DFF"}}};

    if (auto it = EXT_MAP.find(lower_ext); it != EXT_MAP.end()) {
        return {std::string(it->second.first), std::string(it->second.second)};
    }

    std::string fallback_label = lower_ext;
    if (!fallback_label.empty() && fallback_label.front() == '.') {
        fallback_label.erase(0, 1);
    }
    std::transform(fallback_label.begin(), fallback_label.end(), fallback_label.begin(),
                   [](unsigned char c) { return std::toupper(c); });
    return {"audio/octet-stream", fallback_label};
}

std::string resolve_audio_mime_type(const std::string &ext, const utils::MediaMetadata &meta) {
    std::string lower_ext = ext;
    std::transform(lower_ext.begin(), lower_ext.end(), lower_ext.begin(),
                   [](unsigned char c) { return std::tolower(c); });

    if (meta.audio_codec.has_value() && !meta.audio_codec->empty()) {
        std::string codec = *meta.audio_codec;
        std::transform(codec.begin(), codec.end(), codec.begin(),
                       [](unsigned char c) { return std::tolower(c); });
        if (codec == "alac") return "audio/alac";
        if (codec == "flac") return "audio/flac";
        if (codec == "mp3") return "audio/mpeg";
        if (codec == "aac") return (lower_ext == ".m4a") ? "audio/mp4" : "audio/aac";
        if (codec == "opus") return (lower_ext == ".webm") ? "audio/webm; codecs=opus" : "audio/opus";
        if (codec == "vorbis") return (lower_ext == ".webm") ? "audio/webm; codecs=vorbis" : "audio/ogg";
        if (codec == "wavpack") return "audio/x-wavpack";
        if (codec == "ape") return "audio/x-ape";
        if (codec.rfind("dsd_", 0) == 0) return (lower_ext == ".dff") ? "audio/x-dff" : "audio/x-dsf";
        if (codec.rfind("pcm_", 0) == 0) {
            return (lower_ext == ".aiff" || lower_ext == ".aif") ? "audio/x-aiff" : "audio/wav";
        }
    }

    return resolve_audio_extension_info(ext).mime_type;
}

std::string derive_canonical_audio_extension(const std::string &mime_type) {
    if (mime_type == "audio/flac") return ".flac";
    if (mime_type == "audio/wav" || mime_type == "audio/x-wav") return ".wav";
    if (mime_type == "audio/mpeg") return ".mp3";
    if (mime_type == "audio/mp4") return ".m4a";
    if (mime_type == "audio/aac") return ".aac";
    if (mime_type == "audio/alac") return ".alac";
    if (mime_type == "audio/ogg") return ".ogg";
    if (mime_type == "audio/opus") return ".opus";
    if (mime_type == "audio/webm" || mime_type.rfind("audio/webm;", 0) == 0) return ".webm";
    if (mime_type == "audio/x-aiff") return ".aiff";
    if (mime_type == "audio/x-wavpack") return ".wv";
    if (mime_type == "audio/x-ape") return ".ape";
    if (mime_type == "audio/x-dsf") return ".dsf";
    if (mime_type == "audio/x-dff") return ".dff";
    return "";
}

} // namespace

struct IngestionService::StagedCoverArt {
    std::string image_hash;
    std::string mime_type;
    std::filesystem::path temp_path;
    std::filesystem::path target_path;
    int64_t file_size = 0;
    int width = 0;
    int height = 0;
    std::unique_ptr<utils::TempCleanup> cleanup;
};

struct IngestionService::StagedAudioIngest {
    bool already_existed = false;
    std::string source_path;
    std::string source_type;
    std::string note;
    Asset asset;
    Audio audio;
    std::filesystem::path temp_path;
    std::filesystem::path target_path;
    std::filesystem::path resolved_audio_path;
    std::unique_ptr<utils::TempCleanup> audio_cleanup;
    std::optional<StagedCoverArt> cover_art;
    std::optional<utils::MediaMetadata> extracted_meta;
};

IngestionService::IngestionService(
    IDatabaseContext &db_context,
    IAssetRepository &asset_repo,
    IAudioRepository &audio_repo,
    IArtistRepository &artist_repo,
    IAlbumRepository &album_repo,
    ITrackRepository &track_repo,
    const std::string &storage_root,
    IImageRepository *image_repo,
    ISourceDataRepository *source_data_repo,
    TextService *text_service,
    const ConfigurationService *config_service)
    : m_db_context(db_context),
      m_asset_repo(asset_repo),
      m_audio_repo(audio_repo),
      m_artist_repo(artist_repo),
      m_album_repo(album_repo),
      m_track_repo(track_repo),
      m_storage_root(storage_root),
      m_image_repo(image_repo),
      m_source_data_repo(source_data_repo),
      m_text_service(text_service),
      m_config_service(config_service) {}

void IngestionService::precompute_waveform_if_needed(
    const std::string &pcm_hash,
    const std::filesystem::path &audio_file_path) const {
    if (!m_config_service || m_config_service->get_ingestion_mode() != "full" ||
        pcm_hash.empty() || audio_file_path.empty()) {
        return;
    }

    try {
        auto wf_res = WaveformService::get_or_compute_waveform(
            m_storage_root, pcm_hash, audio_file_path, WaveformService::BASE_POINTS);
        if (!wf_res) {
            std::cerr << "[WARN] Waveform precomputation skipped for pcm_hash " << pcm_hash
                      << ": " << wf_res.error() << "\n";
        }
    } catch (const std::exception &e) {
        std::cerr << "[WARN] Waveform precomputation threw exception for pcm_hash " << pcm_hash
                  << ": " << e.what() << "\n";
    } catch (...) {
        std::cerr << "[WARN] Waveform precomputation threw unknown exception for pcm_hash "
                  << pcm_hash << "\n";
    }
}

tl::expected<TrackProbeResult, Error> IngestionService::probe_track_metadata(
    const TrackProbeRequest &request) {
    auto validated_path = validate_regular_source_file(request.source_path);
    if (!validated_path) {
        return tl::unexpected(validated_path.error());
    }
    const std::filesystem::path &fs_path = validated_path.value();

    std::error_code ec;
    const uintmax_t file_size_val = std::filesystem::file_size(fs_path, ec);
    if (ec) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to read file size: " + ec.message()});
    }

    // Read-only metadata extraction first so invalid / non-audio files fail fast.
    auto metadata_res = utils::AudioHelper::extract_metadata(request.source_path);
    if (!metadata_res.has_value()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Failed to extract audio metadata: " + metadata_res.error()});
    }
    const auto &tags = metadata_res.value();

    if (!std::isfinite(tags.duration) || tags.duration <= 0.0 || tags.channels <= 0 || tags.sample_rate <= 0) {
        return tl::unexpected(
            Error{ErrorType::InvalidValue,
                  "Invalid audio metadata: duration, channels, and sample rate must be finite and greater than zero."});
    }

    const std::string file_hash = utils::Sha256::hash_file(request.source_path);
    if (file_hash.empty()) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to calculate SHA-256 hash of file"});
    }

    auto exists_res = m_asset_repo.exists(file_hash);
    if (!exists_res.has_value()) {
        return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to check existing CAS asset: " + exists_res.error()});
    }

    const std::string ext = fs_path.extension().string();
    const AudioExtensionInfo ext_info = resolve_audio_extension_info(ext);

    TrackProbeResult result;
    result.source_path = request.source_path;
    result.file_name = sanitize_utf8_for_json(fs_path.filename().string());
    result.fallback_title = sanitize_utf8_for_json(fs_path.stem().string());
    result.file_size = static_cast<uint64_t>(file_size_val);
    result.file_hash = file_hash;
    result.already_in_cas = exists_res.value();

    result.duration = tags.duration;
    result.sample_rate = tags.sample_rate;
    result.channels = tags.channels;
    result.bit_depth = tags.bit_depth;
    const std::string probed_format = derive_format_from_probe_meta(tags);
    result.format = !probed_format.empty() ? probed_format : ext_info.format_label;

    result.title = sanitize_optional_tag(tags.title);
    result.artist = sanitize_artist_tag(tags.artist);
    result.raw_artists.reserve(tags.raw_artists.size());
    for (const auto &ra : tags.raw_artists) {
        std::string sanitized = utils::trim_unicode_whitespace(sanitize_utf8_for_json(ra));
        if (sanitized.size() > kMaxRawArtistBytes) {
            sanitized = utils::trim_unicode_whitespace(truncate_utf8_safe(sanitized, kMaxRawArtistBytes));
        }
        if (!sanitized.empty()) {
            result.raw_artists.push_back(std::move(sanitized));
        }
    }
    result.album_artist = sanitize_optional_tag(tags.album_artist);
    result.composer = sanitize_optional_tag(tags.composer);
    result.album = sanitize_optional_tag(tags.album);
    result.raw_artist = result.artist;
    result.raw_title = result.title;
    result.raw_album = result.album;
    result.date = sanitize_optional_tag(tags.date);
    if (result.date.has_value()) {
        const ParsedRecordingDate parsed_date = parse_recording_date(*result.date);
        result.recording_year = parsed_date.year;
        result.recording_month = parsed_date.month;
        result.recording_day = parsed_date.day;
    }

    result.track_number = sanitize_optional_tag(tags.track);
    if (result.track_number.has_value()) {
        result.parsed_track_position = parse_track_position(*result.track_number);
    }

    result.has_cover_art = tags.has_cover_art;
    if (tags.has_cover_art) {
        result.cover_width = tags.cover_width;
        result.cover_height = tags.cover_height;
        if (tags.cover_codec.has_value()) {
            result.cover_codec = sanitize_utf8_for_json(*tags.cover_codec);
        }

        if (request.include_cover_thumbnail) {
            auto thumb_res = utils::AudioHelper::extract_cover_thumbnail(
                request.source_path, tags, request.cover_thumbnail_max_dim);
            if (thumb_res.has_value() && !thumb_res.value().empty()) {
                const ImageFormatInfo fmt_info = detect_image_format(thumb_res.value());
                result.cover_thumbnail_base64 = base64_encode(thumb_res.value());
                result.cover_thumbnail_mime = fmt_info.mime_type;
            } else if (!thumb_res.has_value()) {
                std::cerr << "[WARN] Cover thumbnail extraction skipped during probe for '"
                          << request.source_path << "': " << thumb_res.error() << "\n";
            }
        }
    }

    result.embedded_lyrics.reserve(tags.embedded_lyrics.size());
    for (const auto &lyr : tags.embedded_lyrics) {
        const std::string_view stripped = TextService::strip_utf8_bom(lyr.content);
        if (trim_ascii_view(stripped).empty()) {
            continue;
        }
        const std::string normalized = TextService::normalize_line_endings(stripped);
        ProbedLyricsSummary summary;
        summary.language = sanitize_utf8_for_json(lyr.language);
        summary.format = TextService::detect_lyrics_format(normalized);
        summary.line_count = count_text_lines(normalized);
        summary.preview = build_lyrics_preview(normalized);
        result.embedded_lyrics.push_back(std::move(summary));
    }

    return result;
}

std::optional<IngestionService::StagedCoverArt> IngestionService::stage_cover_art(
    const std::filesystem::path &audio_path,
    const std::string &fallback_source_path,
    const utils::MediaMetadata &meta) {
    if (!meta.has_cover_art || !m_image_repo) {
        return std::nullopt;
    }

    if (meta.cover_width.has_value() && meta.cover_height.has_value() &&
        !ImageService::is_valid_dimensions(*meta.cover_width, *meta.cover_height)) {
        std::cerr << "[WARN] Skipping embedded cover art with invalid or oversized probed dimensions ("
                  << *meta.cover_width << "x" << *meta.cover_height << ")\n";
        return std::nullopt;
    }

    // Extract raw binary image data from the staged/CAS audio file, falling back to source path.
    auto cover_bytes_res = utils::AudioHelper::extract_cover_art(audio_path.string(), meta);
    if (!cover_bytes_res.has_value() && audio_path.string() != fallback_source_path) {
        cover_bytes_res = utils::AudioHelper::extract_cover_art(fallback_source_path, meta);
    }

    if (!cover_bytes_res.has_value() || cover_bytes_res.value().empty()) {
        return std::nullopt;
    }

    const auto &img_bytes = cover_bytes_res.value();
    const std::string img_hash = utils::Sha256::hash_bytes(img_bytes);
    if (img_hash.empty()) {
        return std::nullopt;
    }

    const ImageFormatInfo fmt_info = detect_image_format(img_bytes);
    const std::string &img_mime = fmt_info.mime_type;
    const std::string &img_ext = fmt_info.extension;

    std::filesystem::path img_temp_path;
    try {
        img_temp_path = utils::StorageHelper::generate_temp_path(m_storage_root, img_ext);
    } catch (const std::exception &e) {
        std::cerr << "[WARN] Failed to allocate temp path for cover art: " << e.what() << "\n";
        return std::nullopt;
    }
    auto img_cleanup = std::make_unique<utils::TempCleanup>(img_temp_path);

    std::error_code dir_ec;
    std::filesystem::create_directories(img_temp_path.parent_path(), dir_ec);
    if (dir_ec) {
        std::cerr << "[WARN] Failed to create temp directory for cover art: " << dir_ec.message() << "\n";
        return std::nullopt;
    }

    std::ofstream img_out(img_temp_path, std::ios::binary);
    if (!img_out.is_open()) {
        return std::nullopt;
    }
    img_out.write(reinterpret_cast<const char *>(img_bytes.data()), static_cast<std::streamsize>(img_bytes.size()));
    img_out.close();
    if (!img_out) {
        return std::nullopt;
    }

    // Enforce anti-decompression-bomb & 0x0 dimension guard on extracted cover art
    auto [parsed_w, parsed_h] = ImageService::parse_dimensions(img_temp_path, img_mime);
    int final_w = parsed_w;
    int final_h = parsed_h;
    if (final_w <= 0 || final_h <= 0) {
        final_w = meta.cover_width.value_or(0);
        final_h = meta.cover_height.value_or(0);
    }
    if (!ImageService::is_valid_dimensions(final_w, final_h)) {
        std::cerr << "[WARN] Skipping embedded cover art with invalid or oversized dimensions ("
                  << final_w << "x" << final_h << ")\n";
        return std::nullopt;
    }

    std::filesystem::path img_target_path;
    try {
        img_target_path = utils::StorageHelper::resolve_cas_path(m_storage_root, img_hash, img_ext);
    } catch (const std::exception &e) {
        std::cerr << "[WARN] Failed to resolve CAS path for cover art: " << e.what() << "\n";
        return std::nullopt;
    }

    StagedCoverArt staged;
    staged.image_hash = img_hash;
    staged.mime_type = img_mime;
    staged.temp_path = img_temp_path;
    staged.target_path = std::move(img_target_path);
    staged.file_size = static_cast<int64_t>(img_bytes.size());
    staged.width = final_w;
    staged.height = final_h;
    staged.cleanup = std::move(img_cleanup);
    return staged;
}

std::optional<std::string> IngestionService::commit_staged_cover_art(
    StagedCoverArt &staged_cover,
    std::vector<std::filesystem::path> *out_created_cas_files) {
    if (!m_image_repo || staged_cover.image_hash.empty()) {
        return std::nullopt;
    }

    try {
        // Acquire BEGIN IMMEDIATE (or nested SAVEPOINT) before CAS publication and DB writes
        // to serialize existence check, publication, DB persistence, and orphan cleanup (no TOCTOU).
        auto cover_tx = m_db_context.begin_transaction();
        SingleCasRollbackGuard local_cas_guard;

        auto asset_existed_res = m_asset_repo.exists(staged_cover.image_hash);
        if (!asset_existed_res.has_value()) {
            std::cerr << "[WARN] Failed to check cover image asset existence " << staged_cover.image_hash
                      << ": " << asset_existed_res.error() << "\n";
            return std::nullopt;
        }
        const bool asset_existed_in_db = asset_existed_res.value();

        auto img_move_res = utils::StorageHelper::move_to_cas_if_absent(staged_cover.temp_path, staged_cover.target_path);
        if (!img_move_res.has_value()) {
            return std::nullopt;
        }
        const bool created_in_cas = img_move_res.value();
        if (staged_cover.cleanup) {
            staged_cover.cleanup->dismiss();
        }

        if (created_in_cas && !asset_existed_in_db) {
            local_cas_guard.arm(staged_cover.target_path);
        }

        Asset img_asset;
        img_asset.file_hash = staged_cover.image_hash;
        img_asset.mime_type = staged_cover.mime_type;
        img_asset.asset_type = "image";
        img_asset.file_size = staged_cover.file_size;
        if (auto asset_ins = m_asset_repo.insert_if_absent(img_asset); !asset_ins.has_value()) {
            std::cerr << "[WARN] Failed to persist cover image asset " << staged_cover.image_hash
                      << ": " << asset_ins.error() << "\n";
            return std::nullopt;
        }

        if (auto existing_img_rec = m_image_repo->get(staged_cover.image_hash); !existing_img_rec.has_value()) {
            Image img_rec;
            img_rec.image_hash = staged_cover.image_hash;
            img_rec.file_hash = staged_cover.image_hash;
            img_rec.width = staged_cover.width;
            img_rec.height = staged_cover.height;
            if (auto img_ins = m_image_repo->insert(img_rec); !img_ins.has_value()) {
                std::cerr << "[WARN] Failed to persist cover image record " << staged_cover.image_hash
                          << ": " << img_ins.error() << "\n";
                return std::nullopt;
            }
        }

        const bool transfer_cas = local_cas_guard.active && out_created_cas_files != nullptr;
        if (transfer_cas) {
            out_created_cas_files->reserve(out_created_cas_files->size() + 1);
        }
        cover_tx->commit();
        local_cas_guard.dismiss();
        if (transfer_cas) {
            out_created_cas_files->push_back(std::move(local_cas_guard.path));
        }
    } catch (const std::exception &e) {
        std::cerr << "[WARN] Exception persisting cover image " << staged_cover.image_hash << ": " << e.what() << "\n";
        return std::nullopt;
    }

    return staged_cover.image_hash;
}

tl::expected<IngestionService::StagedAudioIngest, Error> IngestionService::stage_audio_ingest(
    const std::string &source_path,
    const std::string &source_type,
    const std::string &note,
    bool extract_cover_art,
    bool require_extracted_meta) {
    const std::string raw_ext = std::filesystem::path(source_path).extension().string();
    const bool raw_ext_valid = utils::StorageHelper::is_valid_extension(raw_ext);
    const std::string safe_temp_ext = raw_ext_valid ? raw_ext : "";
    auto try_build_dedup_staged =
        [&](const std::string &candidate_hash)
        -> tl::expected<std::optional<StagedAudioIngest>, Error> {
        auto existing_asset_res = m_asset_repo.get(candidate_hash);
        if (!existing_asset_res.has_value()) {
            if (existing_asset_res.error().find("Asset not found") != std::string::npos) {
                return std::optional<StagedAudioIngest>{std::nullopt};
            }
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to query existing asset: " + existing_asset_res.error()});
        }
        if (existing_asset_res->asset_type != "audio") {
            return tl::unexpected(Error{
                ErrorType::InvalidValue,
                "Source file matches an existing non-audio asset (type: " + existing_asset_res->asset_type + ")."});
        }
        auto pcm_hashes_res = m_asset_repo.get_audio_by_asset(candidate_hash);
        if (!pcm_hashes_res.has_value()) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to query audio relations: " + pcm_hashes_res.error()});
        }
        if (pcm_hashes_res.value().empty()) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Asset exists but has no associated audio"});
        }
        auto audio_res = m_audio_repo.get(pcm_hashes_res.value()[0]);
        if (!audio_res.has_value()) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to retrieve audio metadata for existing asset: " + audio_res.error()});
        }

        StagedAudioIngest dedup;
        dedup.source_path = source_path;
        dedup.source_type = source_type;
        dedup.note = note;
        dedup.already_existed = true;
        dedup.asset = existing_asset_res.value();
        dedup.audio = audio_res.value();

        // Resolve the audio file path: prefer an existing CAS entry (by hash prefix,
        // then exact extension), falling back to source_path if not stored in CAS.
        std::filesystem::path resolved_audio_path;
        std::filesystem::path cas_dir;
        try {
            cas_dir = utils::StorageHelper::resolve_cas_dir(m_storage_root, candidate_hash);
        } catch (const std::exception &e) {
            return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to resolve CAS directory: " + std::string(e.what())});
        }
        if (auto found_res = utils::StorageHelper::find_file_by_prefix(cas_dir, candidate_hash);
            found_res.has_value()) {
            resolved_audio_path = found_res.value();
        } else {
            std::string dedup_ext = raw_ext_valid ? raw_ext : derive_canonical_audio_extension(existing_asset_res->mime_type);
            if (!utils::StorageHelper::is_valid_extension(dedup_ext)) {
                dedup_ext.clear();
            }
            std::filesystem::path candidate;
            try {
                candidate = utils::StorageHelper::resolve_cas_path(m_storage_root, candidate_hash, dedup_ext);
            } catch (const std::exception &e) {
                return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to resolve CAS path: " + std::string(e.what())});
            }
            std::error_code ec;
            if (std::filesystem::is_regular_file(candidate, ec) && !ec) {
                resolved_audio_path = std::move(candidate);
            } else {
                resolved_audio_path = source_path;
            }
        }
        dedup.resolved_audio_path = resolved_audio_path;

        if (require_extracted_meta || (extract_cover_art && m_image_repo)) {
            auto meta_res = utils::AudioHelper::extract_metadata(resolved_audio_path.string());
            if (!meta_res.has_value() && resolved_audio_path.string() != source_path) {
                meta_res = utils::AudioHelper::extract_metadata(source_path);
            }
            if (meta_res.has_value()) {
                dedup.extracted_meta = std::move(meta_res.value());
            } else if (require_extracted_meta) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "Failed to extract metadata: " + meta_res.error()});
            }
            if (extract_cover_art && m_image_repo && dedup.extracted_meta.has_value() &&
                dedup.extracted_meta->has_cover_art) {
                dedup.cover_art = stage_cover_art(resolved_audio_path, source_path, *dedup.extracted_meta);
            }
        }
        return std::optional<StagedAudioIngest>{std::move(dedup)};
    };

    // Fast path: hash source_path before allocating a temp copy so re-ingesting
    // an existing CAS asset avoids copying its bytes. New files still copy to
    // temp and re-hash temp_path below to preserve anti-TOCTOU safety.
    {
        std::error_code pre_ec;
        if (std::filesystem::is_regular_file(source_path, pre_ec) && !pre_ec) {
            const std::string source_hash = utils::Sha256::hash_file(source_path);
            if (!source_hash.empty()) {
                auto dedup_res = try_build_dedup_staged(source_hash);
                if (!dedup_res.has_value()) {
                    return tl::unexpected(dedup_res.error());
                }
                if (dedup_res->has_value()) {
                    return std::move(**dedup_res);
                }
            }
        }
    }

    std::filesystem::path temp_path;
    try {
        temp_path = utils::StorageHelper::generate_temp_path(m_storage_root, safe_temp_ext);
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to allocate temporary file path: " + std::string(e.what())});
    }

    auto cleanup = std::make_unique<utils::TempCleanup>(temp_path);

    if (auto copy_res = utils::StorageHelper::copy_to_temp(source_path, temp_path);
        !copy_res.has_value()) {
        return tl::unexpected(Error{ErrorType::OperationFailed, copy_res.error()});
    }

    // Re-hash the isolated temp copy (outside SQLite write lock) to guard against TOCTOU mutation.
    std::string file_hash = utils::Sha256::hash_file(temp_path.string());
    if (file_hash.empty()) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to calculate SHA-256 hash of file"});
    }

    // Re-probe CAS dedup in case source_path changed into or raced with an existing asset during copy.
    {
        auto dedup_res = try_build_dedup_staged(file_hash);
        if (!dedup_res.has_value()) {
            return tl::unexpected(dedup_res.error());
        }
        if (dedup_res->has_value()) {
            cleanup->force_cleanup();
            return std::move(**dedup_res);
        }
    }

    StagedAudioIngest staged;
    staged.source_path = source_path;
    staged.source_type = source_type;
    staged.note = note;

    // Always extract audio metadata from the isolated temp_path copy to eliminate TOCTOU races.
    auto metadata_res = utils::AudioHelper::extract_metadata(temp_path.string());
    if (!metadata_res.has_value()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Failed to extract audio metadata: " + metadata_res.error()});
    }
    utils::MediaMetadata extracted_meta = std::move(metadata_res.value());

    // Validate metadata (including uint32_t millisecond duration upper bound to avoid UB on Track.duration conversion)
    constexpr double kMaxTrackDurationSec =
        static_cast<double>(std::numeric_limits<uint32_t>::max()) / 1000.0;
    if (!std::isfinite(extracted_meta.duration) || extracted_meta.duration <= 0.0 ||
        extracted_meta.channels <= 0 || extracted_meta.sample_rate <= 0) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid audio metadata: duration, channels, and sample rate must be finite and greater than zero."});
    }
    if (extracted_meta.duration > kMaxTrackDurationSec ||
        std::llround(extracted_meta.duration * 1000.0) >
            static_cast<long long>(std::numeric_limits<uint32_t>::max())) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "Audio duration exceeds maximum supported 32-bit millisecond range."});
    }

    // Calculate PCM hash via ffmpeg (outside SQLite write lock), reusing probed stream index when available.
    auto pcm_hash_res =
        (extracted_meta.audio_stream_index.has_value() && *extracted_meta.audio_stream_index >= 0)
            ? utils::AudioHelper::calculate_pcm_hash(temp_path.string(), *extracted_meta.audio_stream_index)
            : utils::AudioHelper::calculate_pcm_hash(temp_path.string());
    if (!pcm_hash_res.has_value()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Failed to calculate PCM hash: " + pcm_hash_res.error()});
    }
    std::string pcm_hash = pcm_hash_res.value();

    // Determine MIME type using real ffprobe codec_name (falling back to extension)
    const std::string mime_type = resolve_audio_mime_type(raw_ext, extracted_meta);

    std::string cas_ext = raw_ext_valid ? raw_ext : derive_canonical_audio_extension(mime_type);
    if (!utils::StorageHelper::is_valid_extension(cas_ext)) {
        cas_ext.clear();
    }
    std::filesystem::path target_path;
    try {
        target_path = utils::StorageHelper::resolve_cas_path(m_storage_root, file_hash, cas_ext);
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::OperationFailed, "Failed to resolve CAS path: " + std::string(e.what())});
    }

    // Get file size from temp path before moving
    auto size_res = utils::StorageHelper::get_file_size(temp_path);
    if (!size_res.has_value()) {
        return tl::unexpected(Error{ErrorType::OperationFailed, size_res.error()});
    }
    const uintmax_t file_size = size_res.value();
    if (file_size > static_cast<uintmax_t>(std::numeric_limits<int64_t>::max())) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "File size exceeds maximum 64-bit signed integer range"});
    }

    Asset asset;
    asset.file_hash = file_hash;
    asset.mime_type = mime_type;
    asset.asset_type = "audio";
    asset.file_size = static_cast<int64_t>(file_size);

    Audio audio;
    audio.pcm_hash = pcm_hash;
    audio.parent_hash = "";
    audio.bit_depth = extracted_meta.bit_depth > 0 ? extracted_meta.bit_depth : 16;
    audio.sample_rate = extracted_meta.sample_rate;
    audio.channels = extracted_meta.channels;
    audio.duration = extracted_meta.duration;
    audio.integrated_loudness = 0.0;
    audio.true_peak = 0.0;
    audio.quality_score = utils::AudioHelper::evaluate_quality(audio, asset, extracted_meta).quality_score;

    // Extract embedded cover art into tmp/ BEFORE acquiring BEGIN IMMEDIATE
    if (extract_cover_art && m_image_repo && extracted_meta.has_cover_art) {
        staged.cover_art = stage_cover_art(temp_path, source_path, extracted_meta);
    }

    staged.asset = std::move(asset);
    staged.audio = std::move(audio);
    staged.temp_path = temp_path;
    staged.target_path = std::move(target_path);
    staged.audio_cleanup = std::move(cleanup);
    staged.extracted_meta = std::move(extracted_meta);
    return staged;
}

tl::expected<AssetIngestResult, Error> IngestionService::commit_staged_audio_ingest(
    StagedAudioIngest &staged,
    std::filesystem::path *out_audio_path,
    std::vector<std::filesystem::path> *out_created_cas_files) {
    if (staged.already_existed) {
        AssetIngestResult res;
        res.asset = staged.asset;
        res.metadata = staged.audio;
        res.already_existed = true;

        if (staged.cover_art.has_value()) {
            if (auto cover_hash = commit_staged_cover_art(*staged.cover_art, out_created_cas_files);
                cover_hash.has_value()) {
                res.cover_image_hash = *cover_hash;
                res.cover_file_hash = *cover_hash;
            }
        }
        if (out_audio_path) {
            *out_audio_path = staged.resolved_audio_path;
        }
        return res;
    }

    Asset asset = staged.asset;
    const Audio &audio = staged.audio;
    std::filesystem::path target_path = staged.target_path;
    bool audio_existed_in_db = false;

    try {
        // Acquire BEGIN IMMEDIATE (or nested SAVEPOINT) only for short CAS publication & DB metadata writes.
        auto tx = m_db_context.begin_transaction();
        SingleCasRollbackGuard audio_cas_guard;

        auto audio_existed_res = m_asset_repo.exists(asset.file_hash);
        if (!audio_existed_res.has_value()) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to check existing asset: " + audio_existed_res.error()});
        }
        audio_existed_in_db = audio_existed_res.value();

        // If a concurrent writer already committed this asset, reuse its CAS file (even across extension case differences).
        bool reused_existing_cas = false;
        if (audio_existed_in_db) {
            auto cas_dir = utils::StorageHelper::resolve_cas_dir(m_storage_root, asset.file_hash);
            if (auto found_res = utils::StorageHelper::find_file_by_prefix(cas_dir, asset.file_hash);
                found_res.has_value()) {
                std::error_code exist_ec;
                if (std::filesystem::is_regular_file(found_res.value(), exist_ec) && !exist_ec) {
                    target_path = found_res.value();
                    reused_existing_cas = true;
                }
            }
        }

        if (!reused_existing_cas) {
            // Atomically publish file to deterministic CAS location without overwriting existing objects.
            auto move_res = utils::StorageHelper::move_to_cas_if_absent(staged.temp_path, target_path);
            if (!move_res.has_value()) {
                return tl::unexpected(Error{ErrorType::OperationFailed, move_res.error()});
            }
            const bool created_audio_cas = move_res.value();
            if (staged.audio_cleanup) {
                staged.audio_cleanup->dismiss();
            }

            if (created_audio_cas && !audio_existed_in_db) {
                audio_cas_guard.arm(target_path);
            }
        } else {
            if (auto seal_res = utils::StorageHelper::ensure_readonly(target_path); !seal_res) {
                return tl::unexpected(Error{ErrorType::OperationFailed, seal_res.error()});
            }
        }

        if (!audio_existed_in_db) {
            if (auto insert_res = m_asset_repo.insert_asset_with_audio(asset, audio);
                !insert_res.has_value()) {
                return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to insert asset and audio: " + insert_res.error()});
            }

            if (m_source_data_repo) {
                std::string resolved_source_type = staged.source_type;
                if (size_t st_start = resolved_source_type.find_first_not_of(" \t\r\n");
                    st_start == std::string::npos) {
                    resolved_source_type = "";
                } else {
                    size_t st_end = resolved_source_type.find_last_not_of(" \t\r\n");
                    resolved_source_type = resolved_source_type.substr(st_start, st_end - st_start + 1);
                }

                SourceData source_data;
                source_data.id = UuidGenerator::generate_v4();
                source_data.file_hash = asset.file_hash;
                source_data.source_type = resolved_source_type;
                source_data.original_path = staged.source_path;
                source_data.note = staged.note;
                if (auto sd_res = m_source_data_repo->insert(source_data);
                    !sd_res.has_value()) {
                    return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to insert source data: " + sd_res.error()});
                }
            }
        }

        const bool transfer_cas = audio_cas_guard.active && out_created_cas_files != nullptr;
        if (transfer_cas) {
            out_created_cas_files->reserve(out_created_cas_files->size() + 1);
        }
        tx->commit();
        audio_cas_guard.dismiss();
        if (transfer_cas) {
            out_created_cas_files->push_back(std::move(audio_cas_guard.path));
        }
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Database error during asset ingestion: ") + e.what()});
    }

    if (auto persisted_asset = m_asset_repo.get(asset.file_hash); persisted_asset.has_value()) {
        asset = std::move(persisted_asset.value());
    } else {
        asset.reference_count = 1;
    }

    std::optional<std::string> cover_image_hash = std::nullopt;
    std::optional<std::string> cover_file_hash = std::nullopt;
    if (staged.cover_art.has_value()) {
        if (auto cover_hash = commit_staged_cover_art(*staged.cover_art, out_created_cas_files);
            cover_hash.has_value()) {
            cover_image_hash = *cover_hash;
            cover_file_hash = *cover_hash;
        }
    }

    if (out_audio_path) {
        *out_audio_path = target_path;
    }

    AssetIngestResult res;
    res.asset = asset;
    res.metadata = audio;
    res.already_existed = audio_existed_in_db;
    res.cover_image_hash = cover_image_hash;
    res.cover_file_hash = cover_file_hash;
    return res;
}

tl::expected<AssetIngestResult, Error> IngestionService::ingest_asset(
    const std::string &source_path,
    const std::string &source_type,
    const std::string &note) {
    if (auto validated_path = validate_regular_source_file(source_path); !validated_path) {
        return tl::unexpected(validated_path.error());
    }

    auto staged_res = stage_audio_ingest(source_path, source_type, note, true, false);
    if (!staged_res.has_value()) {
        return tl::unexpected(staged_res.error());
    }

    std::filesystem::path audio_path;
    auto commit_res = commit_staged_audio_ingest(staged_res.value(), &audio_path, nullptr);
    if (!commit_res.has_value()) {
        return tl::unexpected(commit_res.error());
    }

    precompute_waveform_if_needed(staged_res->audio.pcm_hash, audio_path);
    return commit_res.value();
}

tl::expected<TrackImportResult, Error> IngestionService::import_track(const TrackImportRequest &request) {
    // 0. Validate source_path is an existing regular local file before spawning ffprobe/ffmpeg.
    if (auto validated_path = validate_regular_source_file(request.source_path); !validated_path) {
        return tl::unexpected(validated_path.error());
    }

    // 0b. Fail-fast static validation of request overrides and alias entries BEFORE heavy
    //     stage_audio_ingest (file copy, SHA-256 hashing, ffmpeg PCM decode, ffprobe).
    auto validate_utf8_no_nul = [](std::string_view value, const char *field_name) -> tl::expected<void, Error> {
        if (value.find('\0') != std::string_view::npos) {
            return tl::unexpected(Error{ErrorType::InvalidValue,
                                        std::string(field_name) + " must not contain NUL bytes."});
        }
        if (!utils::is_valid_utf8(value)) {
            return tl::unexpected(Error{ErrorType::InvalidValue,
                                        std::string(field_name) + " must be valid UTF-8."});
        }
        return {};
    };

    if (request.title_override.has_value()) {
        if (auto res = validate_utf8_no_nul(*request.title_override, "title_override"); !res) {
            return tl::unexpected(res.error());
        }
        if (utils::trim_unicode_whitespace(*request.title_override).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "title_override must not be empty or whitespace-only."});
        }
    }
    if (request.album_override.has_value()) {
        if (auto res = validate_utf8_no_nul(*request.album_override, "album_override"); !res) {
            return tl::unexpected(res.error());
        }
        if (utils::trim_unicode_whitespace(*request.album_override).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "album_override must not be empty or whitespace-only."});
        }
    }
    if (request.work_override.has_value()) {
        if (auto res = validate_utf8_no_nul(*request.work_override, "work_override"); !res) {
            return tl::unexpected(res.error());
        }
        if (utils::trim_unicode_whitespace(*request.work_override).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "work_override must not be empty or whitespace-only."});
        }
    }
    if (request.track_number_override.has_value() && *request.track_number_override < 1) {
        return tl::unexpected(Error{ErrorType::OutOfRange, "track_number_override must be >= 1."});
    }
    if (request.artists_override.has_value()) {
        for (const auto &entry : *request.artists_override) {
            if (entry.artist_id.has_value() && entry.name.has_value()) {
                return tl::unexpected(Error{ErrorType::InvalidValue,
                                            "artists_override entry must not specify both artist_id and name."});
            }
            if (entry.artist_id.has_value()) {
                if (auto res = validate_utf8_no_nul(*entry.artist_id, "artists_override.artist_id"); !res) {
                    return tl::unexpected(res.error());
                }
                if (!entry.artist_id->empty() &&
                    utils::trim_unicode_whitespace(*entry.artist_id).empty()) {
                    return tl::unexpected(Error{ErrorType::InvalidValue,
                                                "artists_override entry artist_id must not be whitespace-only."});
                }
            }
            if (entry.name.has_value()) {
                if (auto res = validate_utf8_no_nul(*entry.name, "artists_override.name"); !res) {
                    return tl::unexpected(res.error());
                }
            }
            if (!entry.artist_id.has_value() && !entry.name.has_value()) {
                return tl::unexpected(Error{ErrorType::MissingParameter, "Either artist_id or name must be provided for artists_override entry."});
            }
            const bool has_id = entry.artist_id.has_value() && !entry.artist_id->empty();
            bool has_name = false;
            if (entry.name.has_value()) {
                const std::string trimmed_name = utils::trim_unicode_whitespace(*entry.name);
                has_name = !trimmed_name.empty() && !normalize_artist_name(trimmed_name).empty();
            }
            if (!has_id && !has_name) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "Either artist_id or name must be provided for artists_override entry."});
            }
            if (entry.position.has_value() && *entry.position < 0) {
                return tl::unexpected(Error{ErrorType::OutOfRange,
                                            "artists_override entry position must be >= 0."});
            }
        }
    }
    for (const auto &alias_input : request.aliases_to_record) {
        if (auto res = validate_utf8_no_nul(alias_input.alias_name, "aliases_to_record.alias_name"); !res) {
            return tl::unexpected(res.error());
        }
        const std::string trimmed_alias = utils::trim_unicode_whitespace(alias_input.alias_name);
        if (trimmed_alias.empty() || normalize_artist_name(trimmed_alias).empty()) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "alias_name must not be empty."});
        }
        if (!is_valid_alias_source(alias_input.source)) {
            std::string preview = sanitize_utf8_for_json(alias_input.source);
            if (preview.size() > 64) {
                size_t cut = 64;
                while (cut > 0 && (static_cast<unsigned char>(preview[cut]) & 0xC0) == 0x80) {
                    --cut;
                }
                preview = preview.substr(0, cut) + "...";
            }
            return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid alias source: " + preview});
        }
        if (alias_input.artist_id.has_value()) {
            if (auto res = validate_utf8_no_nul(*alias_input.artist_id, "aliases_to_record.artist_id"); !res) {
                return tl::unexpected(res.error());
            }
        }
        if (alias_input.canonical_artist_name.has_value()) {
            if (auto res = validate_utf8_no_nul(*alias_input.canonical_artist_name, "aliases_to_record.canonical_artist_name"); !res) {
                return tl::unexpected(res.error());
            }
        }
        if (alias_input.artist_id.has_value() && alias_input.canonical_artist_name.has_value()) {
            return tl::unexpected(Error{ErrorType::InvalidValue,
                                        "Alias entry must not specify both artist_id and canonical_artist_name."});
        }
        if (!alias_input.artist_id.has_value() && !alias_input.canonical_artist_name.has_value()) {
            return tl::unexpected(Error{ErrorType::MissingParameter,
                                        "Alias entry requires artist_id or canonical_artist_name."});
        }
        const bool has_id = alias_input.artist_id.has_value() &&
                            !utils::trim_unicode_whitespace(*alias_input.artist_id).empty();
        bool has_canonical = false;
        if (alias_input.canonical_artist_name.has_value()) {
            const std::string trimmed_canon = utils::trim_unicode_whitespace(*alias_input.canonical_artist_name);
            has_canonical = !trimmed_canon.empty() && !normalize_artist_name(trimmed_canon).empty();
        }
        if (!has_id && !has_canonical) {
            if (alias_input.canonical_artist_name.has_value()) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "canonical_artist_name must not be empty."});
            }
            return tl::unexpected(Error{ErrorType::InvalidValue,
                                        "Alias entry requires artist_id or canonical_artist_name."});
        }
    }

    // 1. Stage audio copy, SHA-256 hash, CAS dedup probe, ffmpeg PCM decode, metadata extraction
    //    (from the isolated temp copy or immutable CAS file to avoid TOCTOU races), and cover art
    //    extraction OUTSIDE BEGIN IMMEDIATE so SQLite is never write-locked during heavy I/O.
    auto staged_res = stage_audio_ingest(
        request.source_path,
        request.source_type,
        request.note,
        request.import_embedded_cover,
        /*require_extracted_meta=*/true);
    if (!staged_res) {
        return tl::unexpected(Error{staged_res.error().type, "Asset ingestion failed: " + staged_res.error().message});
    }
    if (!staged_res->extracted_meta.has_value()) {
        return tl::unexpected(Error{ErrorType::InvalidValue, "Failed to extract metadata from staged audio."});
    }
    const utils::MediaMetadata tags = *staged_res->extracted_meta;

    // 2. Open BEGIN IMMEDIATE ONLY for the final short CAS publication + DB metadata writes,
    //    while preserving CasRollbackCleanup on any DB failure.
    std::filesystem::path ingested_audio_path;
    std::optional<std::string> cover_image_hash;
    Track track;
    std::string artist_id;
    std::vector<std::string> linked_artist_ids;
    std::string album_id;
    std::optional<std::string> work_id;

    try {
        auto tx = m_db_context.begin_transaction();
        std::vector<std::filesystem::path> newly_created_cas_files;
        CasRollbackCleanup cas_cleanup(newly_created_cas_files);

        auto ingest_res = commit_staged_audio_ingest(
            staged_res.value(),
            &ingested_audio_path,
            &newly_created_cas_files);
        if (!ingest_res) {
            const auto &err = ingest_res.error();
            if (err.type == ErrorType::DatabaseError) {
                return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Asset ingestion failed: " + err.message});
            }
            return tl::unexpected(Error{err.type, "Asset ingestion failed: " + err.message});
        }
        cover_image_hash = ingest_res.value().cover_image_hash;
        const auto &audio_json = ingest_res.value().metadata;
        std::string pcm_hash = audio_json["pcm_hash"].get<std::string>();
        double duration_sec = audio_json["duration"].get<double>();
        constexpr double kMaxTrackDurationSec =
            static_cast<double>(std::numeric_limits<uint32_t>::max()) / 1000.0;
        if (!std::isfinite(duration_sec) || duration_sec <= 0.0) {
            return tl::unexpected(Error{ErrorType::InvalidValue, "Invalid audio duration in persisted audio metadata."});
        }
        if (duration_sec > kMaxTrackDurationSec ||
            std::llround(duration_sec * 1000.0) >
                static_cast<long long>(std::numeric_limits<uint32_t>::max())) {
            return tl::unexpected(Error{ErrorType::OutOfRange, "Audio duration exceeds maximum supported 32-bit millisecond range."});
        }

        auto &db = m_db_context.get_db();

        // 4. Extract metadata fields (honoring title_override)
        std::string title;
        if (request.title_override.has_value() && !utils::trim_unicode_whitespace(*request.title_override).empty()) {
            title = sanitize_utf8_for_json(utils::trim_unicode_whitespace(*request.title_override));
        } else if (request.import_embedded_title && has_non_whitespace(tags.title)) {
            title = sanitize_utf8_for_json(*tags.title);
        } else {
            title = sanitize_utf8_for_json(std::filesystem::path(request.source_path).stem().string());
        }

        // 5. Artist deduplication & creation (honoring artists_override + multi-value raw_artists
        //    and unified canonical-exact -> canonical-normalized -> unique-alias -> create order)
        std::vector<std::string> default_artist_ids;
        if (!request.artists_override.has_value() && request.import_embedded_artist) {
            std::unordered_set<std::string> seen_default_artist_ids;
            constexpr size_t kMaxRawArtists = 128;
            constexpr size_t kMaxExtractedArtistTagBytes = 512;
            auto truncate_utf8_bytes = [](std::string_view s, size_t max_bytes) -> std::string_view {
                if (s.size() <= max_bytes) {
                    return s;
                }
                size_t end = max_bytes;
                while (end > 0 && (static_cast<unsigned char>(s[end]) & 0xC0u) == 0x80u) {
                    --end;
                }
                return s.substr(0, end);
            };
            auto resolve_and_append_artist = [&](const std::string &raw_name) -> tl::expected<void, Error> {
                if (default_artist_ids.size() >= kMaxRawArtists) {
                    return {};
                }
                std::string trimmed = utils::trim_unicode_whitespace(sanitize_utf8_for_json(raw_name));
                if (trimmed.size() > kMaxExtractedArtistTagBytes) {
                    trimmed = utils::trim_unicode_whitespace(truncate_utf8_bytes(trimmed, kMaxExtractedArtistTagBytes));
                }
                if (trimmed.empty()) {
                    return {};
                }
                auto resolved = ArtistGovernanceService::resolve_or_create_artist(
                    db, std::nullopt, trimmed);
                if (!resolved) {
                    if (resolved.error().type == ErrorType::DatabaseError) {
                        return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to resolve artist: " + resolved.error().message});
                    }
                    return tl::unexpected(resolved.error());
                }
                if (seen_default_artist_ids.insert(*resolved).second) {
                    default_artist_ids.push_back(*resolved);
                }
                return {};
            };

            if (!tags.raw_artists.empty()) {
                for (const auto &raw_entry : tags.raw_artists) {
                    if (auto r = resolve_and_append_artist(raw_entry); !r) {
                        return tl::unexpected(r.error());
                    }
                }
            } else if (auto sanitized_artist = sanitize_artist_tag(tags.artist); sanitized_artist.has_value()) {
                if (auto r = resolve_and_append_artist(*sanitized_artist); !r) {
                    return tl::unexpected(r.error());
                }
            }
        }

        // 6. Album deduplication & creation (honoring album_override)
        std::optional<std::string> effective_album_title;
        if (request.album_override.has_value() && !utils::trim_unicode_whitespace(*request.album_override).empty()) {
            effective_album_title = sanitize_utf8_for_json(utils::trim_unicode_whitespace(*request.album_override));
        } else if (request.import_embedded_album && has_non_whitespace(tags.album)) {
            effective_album_title = sanitize_utf8_for_json(*tags.album);
        }
        if (effective_album_title.has_value()) {
            auto album_lookup = m_album_repo.get_by_title(*effective_album_title);
            if (!album_lookup) {
                return tl::unexpected(Error{ErrorType::DatabaseError, "Database error retrieving album: " + album_lookup.error()});
            }
            if (!album_lookup.value().empty()) {
                album_id = album_lookup.value()[0].id;
            } else {
                Album album;
                album.id = UuidGenerator::generate_v4();
                album.title = *effective_album_title;
                if (auto res = m_album_repo.insert(album); !res) {
                    return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to create album: " + res.error()});
                }
                album_id = album.id;
            }
        }

        // 6b. Optional Work resolution/creation (honoring work_override)
        if (request.work_override.has_value() && !utils::trim_unicode_whitespace(*request.work_override).empty()) {
            const std::string work_title = sanitize_utf8_for_json(utils::trim_unicode_whitespace(*request.work_override));
            SQLite::Statement find_work(db, "SELECT id FROM Work WHERE title = ? ORDER BY id ASC LIMIT 1");
            find_work.bind(1, work_title);
            if (find_work.executeStep()) {
                work_id = find_work.getColumn(0).getString();
                find_work.reset();
            } else {
                find_work.reset();
                const std::string new_work_id = UuidGenerator::generate_v4();
                {
                    SQLite::Statement ins_ent(db, "INSERT INTO Entity (id, entity_type) VALUES (?, 'work')");
                    ins_ent.bind(1, new_work_id);
                    const int affected = ins_ent.exec();
                    ins_ent.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to insert Entity row for work: " + new_work_id});
                    }
                }
                {
                    SQLite::Statement ins_work(db, "INSERT INTO Work (id, title) VALUES (?, ?)");
                    ins_work.bind(1, new_work_id);
                    ins_work.bind(2, work_title);
                    const int affected = ins_work.exec();
                    ins_work.reset();
                    if (affected == 0) {
                        return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to insert Work row: " + new_work_id});
                    }
                }
                work_id = new_work_id;
            }
        }

        // 7. Track creation
        std::optional<uint16_t> recording_year = std::nullopt;
        std::optional<uint8_t> recording_month = std::nullopt;
        std::optional<uint8_t> recording_day = std::nullopt;
        if (request.import_embedded_date && has_non_whitespace(tags.date)) {
            const ParsedRecordingDate parsed_date = parse_recording_date(*tags.date);
            recording_year = parsed_date.year;
            recording_month = parsed_date.month;
            recording_day = parsed_date.day;
        }

        track.id = UuidGenerator::generate_v4();
        track.pcm_hash = pcm_hash;
        track.title = title;
        track.work_id = work_id;
        track.recording_year = recording_year;
        track.recording_month = recording_month;
        track.recording_day = recording_day;
        track.duration = static_cast<uint32_t>(std::llround(duration_sec * 1000.0));

        if (auto create_track_res = m_track_repo.insert(track); !create_track_res) {
            return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to create track: " + create_track_res.error()});
        }

        // 8. Link Artist(s)
        if (request.artists_override.has_value()) {
            std::vector<SetTrackArtistInput> sanitized_artists = *request.artists_override;
            for (auto &entry : sanitized_artists) {
                if (entry.name.has_value()) {
                    entry.name = utils::trim_unicode_whitespace(sanitize_utf8_for_json(*entry.name));
                }
            }
            auto set_res = m_track_repo.set_artists(track.id, sanitized_artists);
            if (!set_res) {
                const auto &err = set_res.error();
                if (err.type == ErrorType::DatabaseError) {
                    return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to set track artists: " + err.message});
                }
                return tl::unexpected(err);
            }
            for (const auto &credit : set_res.value()) {
                linked_artist_ids.push_back(credit.artist_id);
            }
            if (!linked_artist_ids.empty()) {
                artist_id = linked_artist_ids[0];
            }
        } else if (!default_artist_ids.empty()) {
            for (size_t i = 0; i < default_artist_ids.size(); ++i) {
                TrackArtistParams artist_params;
                artist_params.track_id = track.id;
                artist_params.artist_id = default_artist_ids[i];
                artist_params.role = ArtistRole::Main;
                artist_params.position = static_cast<int>(i);
                if (auto link_artist_res = m_track_repo.add_artist(artist_params);
                    !link_artist_res) {
                    return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to link artist to track: " + link_artist_res.error()});
                }
                linked_artist_ids.push_back(default_artist_ids[i]);
            }
            artist_id = linked_artist_ids[0];
        }

        // 8b. Record aliases_to_record (INSERT OR IGNORE on (artist_id, alias_normalized))
        //     Static format checks already succeeded in step 0b before staging.
        for (const auto &alias_input : request.aliases_to_record) {
            const std::string trimmed_alias =
                utils::trim_unicode_whitespace(sanitize_utf8_for_json(alias_input.alias_name));
            if (trimmed_alias.empty()) {
                return tl::unexpected(Error{ErrorType::InvalidValue, "alias_name must not be empty."});
            }
            std::string target_aid;
            std::string target_canonical_name;
            const bool has_id = alias_input.artist_id.has_value() &&
                                !utils::trim_unicode_whitespace(*alias_input.artist_id).empty();
            if (has_id) {
                SQLite::Statement chk(db, "SELECT name FROM Artist WHERE id = ?");
                chk.bind(1, *alias_input.artist_id);
                if (!chk.executeStep()) {
                    chk.reset();
                    return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found: " + *alias_input.artist_id});
                }
                target_aid = *alias_input.artist_id;
                target_canonical_name = chk.getColumn(0).getString();
                chk.reset();
            } else if (alias_input.canonical_artist_name.has_value()) {
                const std::string canonical =
                    utils::trim_unicode_whitespace(sanitize_utf8_for_json(*alias_input.canonical_artist_name));
                if (canonical.empty()) {
                    return tl::unexpected(Error{ErrorType::InvalidValue, "canonical_artist_name must not be empty."});
                }
                auto found_res = ArtistGovernanceService::find_unique_artist_id_by_name(db, canonical);
                if (!found_res) {
                    return tl::unexpected(found_res.error());
                }
                if (!found_res->has_value()) {
                    return tl::unexpected(Error{ErrorType::ArtistNotFound, "Artist not found for canonical name: " + canonical});
                }
                target_aid = **found_res;
                SQLite::Statement get_name_stmt(db, "SELECT name FROM Artist WHERE id = ?");
                get_name_stmt.bind(1, target_aid);
                if (get_name_stmt.executeStep()) {
                    target_canonical_name = get_name_stmt.getColumn(0).getString();
                }
                get_name_stmt.reset();
            } else {
                return tl::unexpected(Error{ErrorType::InvalidValue, "Alias entry requires artist_id or canonical_artist_name."});
            }

            const std::string norm = normalize_artist_name(trimmed_alias);
            const std::string target_norm = normalize_artist_name(target_canonical_name);
            if (!norm.empty() && norm != target_norm) {
                SQLite::Statement ins(
                    db,
                    "INSERT OR IGNORE INTO Artist_Alias "
                    "(id, artist_id, alias_name, alias_normalized, source) "
                    "VALUES (?, ?, ?, ?, ?)");
                ins.bind(1, UuidGenerator::generate_v4());
                ins.bind(2, target_aid);
                ins.bind(3, trimmed_alias);
                ins.bind(4, norm);
                ins.bind(5, alias_input.source);
                const int inserted = ins.exec();
                ins.reset();
                if (inserted > 0) {
                    SQLite::Statement touch_ent(db, "UPDATE Entity SET updated_at = CURRENT_TIMESTAMP WHERE id = ?");
                    touch_ent.bind(1, target_aid);
                    const int touched = touch_ent.exec();
                    touch_ent.reset();
                    if (touched == 0) {
                        return tl::unexpected(Error{ErrorType::DatabaseError, "Failed to update Entity.updated_at for artist: " + target_aid});
                    }
                }
            }
        }

        // 9. Link Album (honoring track_number_override)
        if (!album_id.empty()) {
            std::optional<int> position = std::nullopt;
            if (request.track_number_override.has_value()) {
                position = *request.track_number_override;
            } else if (request.import_embedded_track_number && has_non_whitespace(tags.track)) {
                position = parse_track_position(*tags.track);
            }

            TrackAlbumParams album_params;
            album_params.track_id = track.id;
            album_params.album_id = album_id;
            album_params.position = position;
            if (auto link_album_res = m_track_repo.add_album(album_params);
                !link_album_res) {
                return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to link album to track: " + link_album_res.error()});
            }
        }

        // 10. Link Cover Image if requested and present
        if (request.import_embedded_cover && ingest_res.value().cover_image_hash.has_value() && m_image_repo) {
            const std::string &cover_hash = *ingest_res.value().cover_image_hash;
            if (auto link_track_img = m_image_repo->link_entity(track.id, cover_hash, "front");
                !link_track_img) {
                return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to link cover image to track: " + link_track_img.error()});
            }
            if (!album_id.empty()) {
                auto existing_images = m_image_repo->get_images_by_entity(album_id);
                if (!existing_images) {
                    return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to query album images: " + existing_images.error()});
                }
                if (existing_images.value().empty()) {
                    if (auto link_album_img = m_image_repo->link_entity(album_id, cover_hash, "front");
                        !link_album_img) {
                        return tl::unexpected(Error{ErrorType::DatabaseError, "Database error: Failed to link cover image to album: " + link_album_img.error()});
                    }
                }
            }
        }

        // 11. Commit DB transaction before disarming CAS rollback guard so any commit failure
        //     (e.g., SQLITE_FULL / SQLITE_IOERR) rolls back and cleans up newly staged CAS files.
        tx->commit();
        cas_cleanup.dismiss();
        tx.reset();
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Database error: ") + e.what()});
    }

    // 11b. Post-commit waveform precomputation (when ingestion.mode == "full")
    precompute_waveform_if_needed(track.pcm_hash, ingested_audio_path);

    // 12. Post-commit non-blocking embedded lyrics extraction (never reads sibling .lrc files)
    std::vector<Text> imported_texts;
    if (request.import_embedded_lyrics && m_text_service && !tags.embedded_lyrics.empty()) {
        std::unordered_set<std::string> seen_text_hashes;
        for (const auto &lyr : tags.embedded_lyrics) {
            try {
                const std::string_view stripped = TextService::strip_utf8_bom(lyr.content);
                if (trim_ascii_view(stripped).empty()) {
                    continue;
                }
                const std::string normalized = TextService::normalize_line_endings(stripped);
                SaveTextRequest text_req;
                text_req.entity_id = track.id;
                text_req.role = "lyrics";
                text_req.content = normalized;
                text_req.format = TextService::detect_lyrics_format(normalized);
                if (!lyr.language.empty()) {
                    text_req.language = lyr.language;
                }
                auto save_res = m_text_service->save_text(text_req);
                if (save_res.has_value()) {
                    if (seen_text_hashes.insert(save_res->text.text_hash).second) {
                        imported_texts.push_back(save_res->text);
                    }
                } else {
                    std::cerr << "[WARN] Embedded lyrics save skipped for track " << track.id
                              << ": " << save_res.error().message << "\n";
                }
            } catch (const std::exception &e) {
                std::cerr << "[WARN] Embedded lyrics save threw exception for track " << track.id
                          << ": " << e.what() << "\n";
            } catch (...) {
                std::cerr << "[WARN] Embedded lyrics save threw unknown exception for track " << track.id << "\n";
            }
        }
    }

    TrackImportResult res;
    res.track_id = track.id;
    res.pcm_hash = track.pcm_hash;
    res.title = track.title.value_or("");
    if (!artist_id.empty()) res.artist_id = artist_id;
    res.artist_ids = std::move(linked_artist_ids);
    if (!album_id.empty()) res.album_id = album_id;
    if (work_id.has_value()) res.work_id = work_id;
    if (request.import_embedded_cover && m_image_repo != nullptr) {
        res.cover_image_hash = cover_image_hash;
    }
    res.imported_texts = std::move(imported_texts);

    return res;
}

} // namespace lyra
