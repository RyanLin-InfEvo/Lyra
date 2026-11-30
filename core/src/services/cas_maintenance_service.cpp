// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
//
// SPDX-License-Identifier: AGPL-3.0-or-later

#include "services/cas_maintenance_service.h"

#include <SQLiteCpp/SQLiteCpp.h>
#include <algorithm>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <map>
#include <system_error>
#include <unordered_map>
#include <unordered_set>
#include <utility>

#include "services/audio_decoder.h"
#include "services/database_context.h"
#include "utils/audio_helper.h"
#include "utils/sha256.h"
#include "utils/sqlite_helper.h"
#include "utils/storage_helper.h"
#include "utils/utf8_helper.h"

namespace lyra {

namespace fs = std::filesystem;

namespace {

constexpr size_t kTextPreviewMaxBytes = 512;

std::string to_ascii_lower(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (char c : input) {
        out.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
    }
    return out;
}

bool is_valid_sha256_hex(std::string_view value) {
    if (value.size() != 64) {
        return false;
    }
    for (char c : value) {
        if (!std::isxdigit(static_cast<unsigned char>(c))) {
            return false;
        }
    }
    return true;
}

bool is_staging_temp_filename(std::string_view filename) {
    if (filename.rfind(".tmp_", 0) == 0) {
        return true;
    }
    constexpr std::string_view kTmpSuffix = ".tmp";
    if (filename.size() >= kTmpSuffix.size() &&
        filename.compare(filename.size() - kTmpSuffix.size(), kTmpSuffix.size(), kTmpSuffix) == 0) {
        return true;
    }
    return false;
}

std::optional<std::string> extract_exact_hash_from_filename(std::string_view filename) {
    if (filename.size() < 64) {
        return std::nullopt;
    }
    if (filename.size() > 64 && filename[64] != '.') {
        return std::nullopt;
    }
    const std::string_view prefix = filename.substr(0, 64);
    if (!is_valid_sha256_hex(prefix)) {
        return std::nullopt;
    }
    return std::string(prefix);
}

// Replaces invalid UTF-8 byte sequences (and embedded NUL) with U+FFFD so nlohmann::json::dump() never throws.
std::string sanitize_utf8_for_json(std::string_view input) {
    if (utils::is_valid_utf8(input)) {
        return std::string(input);
    }
    static constexpr std::string_view kReplacement = "\xEF\xBF\xBD";
    std::string out;
    out.reserve(input.size());

    size_t i = 0;
    const size_t n = input.size();
    while (i < n) {
        const auto c = static_cast<unsigned char>(input[i]);
        if (c >= 0x01 && c <= 0x7F) {
            out.push_back(static_cast<char>(c));
            ++i;
            continue;
        }
        size_t seq_len = 0;
        if ((c & 0xE0) == 0xC0) {
            seq_len = 2;
        } else if ((c & 0xF0) == 0xE0) {
            seq_len = 3;
        } else if ((c & 0xF8) == 0xF0) {
            seq_len = 4;
        }
        if (seq_len >= 2 && i + seq_len <= n && utils::is_valid_utf8(input.substr(i, seq_len))) {
            out.append(input.substr(i, seq_len));
            i += seq_len;
        } else {
            out.append(kReplacement);
            ++i;
        }
    }
    return out;
}

bool is_regular_non_symlink(const fs::path &path) {
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(path, ec);
    if (ec) {
        return false;
    }
    return fs::is_regular_file(st) && !fs::is_symlink(st);
}

int64_t safe_regular_file_size(const fs::path &path) {
    if (!is_regular_non_symlink(path)) {
        return 0;
    }
    std::error_code ec;
    const auto sz = fs::file_size(path, ec);
    if (ec) {
        return 0;
    }
    return static_cast<int64_t>(sz);
}

struct DiskObjectFile {
    fs::path path;
    std::string filename;
    std::optional<std::string> exact_hash;
    std::optional<std::string> lower_hash;
    bool in_canonical_shard = false;
    int64_t size_bytes = 0;
};

struct DiskScanResult {
    std::vector<DiskObjectFile> files;
    // Maps exact 64-hex hash -> indices of files located in their canonical shard objects/xx/yy/
    std::unordered_map<std::string, std::vector<size_t>> canonical_by_exact_hash;
    int64_t total_objects = 0;
    int64_t total_bytes = 0;
};

tl::expected<DiskScanResult, Error> scan_objects_directory(const std::string &storage_root) {
    DiskScanResult result;
    const fs::path objects_dir = fs::path(storage_root) / "objects";

    std::error_code ec;
    const fs::file_status root_st = fs::symlink_status(objects_dir, ec);
    if (ec == std::errc::no_such_file_or_directory || (!ec && !fs::exists(root_st))) {
        return result;
    }
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to inspect CAS objects directory: " + ec.message()});
    }
    if (fs::is_symlink(root_st) || !fs::is_directory(root_st)) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "CAS objects path is not a directory."});
    }

    fs::recursive_directory_iterator it(objects_dir, ec);
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to open CAS objects directory: " + ec.message()});
    }
    fs::recursive_directory_iterator end;

    while (it != end) {
        const fs::path entry_path = it->path();
        std::error_code status_ec;
        const fs::file_status st = fs::symlink_status(entry_path, status_ec);
        if (status_ec) {
            if (status_ec == std::errc::no_such_file_or_directory) {
                it.disable_recursion_pending();
                it.increment(ec);
                if (ec) {
                    return tl::unexpected(Error{
                        ErrorType::OperationFailed,
                        "Failed to traverse CAS objects directory: " + ec.message()});
                }
                continue;
            }
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to inspect CAS entry: " + status_ec.message()});
        }
        if (fs::is_symlink(st)) {
            std::error_code dir_ec;
            if (fs::is_directory(entry_path, dir_ec) && !dir_ec) {
                it.disable_recursion_pending();
            }
            it.increment(ec);
            if (ec) {
                return tl::unexpected(Error{
                    ErrorType::OperationFailed,
                    "Failed to traverse CAS objects directory: " + ec.message()});
            }
            continue;
        }
        if (fs::is_regular_file(st)) {
            const std::string fname = entry_path.filename().string();
            if (!is_staging_temp_filename(fname)) {
                std::error_code sz_ec;
                const auto fsz = fs::file_size(entry_path, sz_ec);
                if (sz_ec) {
                    if (sz_ec == std::errc::no_such_file_or_directory) {
                        it.increment(ec);
                        if (ec) {
                            return tl::unexpected(Error{
                                ErrorType::OperationFailed,
                                "Failed to traverse CAS objects directory: " + ec.message()});
                        }
                        continue;
                    }
                    return tl::unexpected(Error{
                        ErrorType::OperationFailed,
                        "Failed to read CAS file size: " + sz_ec.message()});
                }

                DiskObjectFile file_info;
                file_info.path = entry_path;
                file_info.filename = fname;
                file_info.exact_hash = extract_exact_hash_from_filename(fname);
                if (file_info.exact_hash.has_value()) {
                    file_info.lower_hash = to_ascii_lower(*file_info.exact_hash);
                    const fs::path expected_dir =
                        utils::StorageHelper::resolve_cas_dir(storage_root, *file_info.exact_hash).lexically_normal();
                    file_info.in_canonical_shard =
                        (entry_path.parent_path().lexically_normal() == expected_dir);
                }
                file_info.size_bytes = static_cast<int64_t>(fsz);

                result.total_objects++;
                result.total_bytes += file_info.size_bytes;
                result.files.push_back(std::move(file_info));
            }
        }
        it.increment(ec);
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to traverse CAS objects directory: " + ec.message()});
        }
    }

    std::sort(result.files.begin(), result.files.end(),
              [](const DiskObjectFile &a, const DiskObjectFile &b) {
                  return a.path.string() < b.path.string();
              });
    for (size_t i = 0; i < result.files.size(); ++i) {
        if (result.files[i].in_canonical_shard && result.files[i].exact_hash.has_value()) {
            result.canonical_by_exact_hash[*result.files[i].exact_hash].push_back(i);
        }
    }

    return result;
}

std::string classify_asset_category(std::string_view asset_type,
                                    std::string_view mime_type,
                                    std::string_view extension) {
    const std::string lower_type = to_ascii_lower(asset_type);
    const std::string lower_mime = to_ascii_lower(mime_type);
    const std::string lower_ext = to_ascii_lower(extension);

    if (lower_type == "audio" || lower_mime.rfind("audio/", 0) == 0) {
        return "audio";
    }
    if (lower_type == "image" || lower_type == "cover" ||
        lower_type.find("image") != std::string::npos ||
        lower_type.find("cover") != std::string::npos ||
        lower_mime.rfind("image/", 0) == 0) {
        return "image";
    }
    if (lower_type == "text" || lower_type == "lyrics" ||
        lower_mime.rfind("text/", 0) == 0) {
        return "text";
    }

    if (lower_ext == ".flac" || lower_ext == ".wav" || lower_ext == ".mp3" ||
        lower_ext == ".ogg" || lower_ext == ".opus" || lower_ext == ".m4a" ||
        lower_ext == ".aac" || lower_ext == ".alac" || lower_ext == ".aiff" ||
        lower_ext == ".aif" || lower_ext == ".wv" || lower_ext == ".ape" ||
        lower_ext == ".dsf" || lower_ext == ".dff" || lower_ext == ".webm") {
        return "audio";
    }
    if (lower_ext == ".jpg" || lower_ext == ".jpeg" || lower_ext == ".png" ||
        lower_ext == ".webp" || lower_ext == ".gif" || lower_ext == ".bmp" ||
        lower_ext == ".tiff" || lower_ext == ".tif") {
        return "image";
    }
    if (lower_ext == ".lrc" || lower_ext == ".txt" || lower_ext == ".srt" ||
        lower_ext == ".ttml" || lower_ext == ".vtt" || lower_ext == ".json" ||
        lower_ext == ".xml") {
        return "text";
    }
    return "other";
}

std::string infer_mime_from_extension(std::string_view extension) {
    const std::string ext = to_ascii_lower(extension);
    if (ext == ".flac") return "audio/flac";
    if (ext == ".wav") return "audio/wav";
    if (ext == ".mp3") return "audio/mpeg";
    if (ext == ".ogg") return "audio/ogg";
    if (ext == ".opus") return "audio/opus";
    if (ext == ".m4a" || ext == ".aac") return "audio/aac";
    if (ext == ".aiff" || ext == ".aif") return "audio/aiff";
    if (ext == ".jpg" || ext == ".jpeg") return "image/jpeg";
    if (ext == ".png") return "image/png";
    if (ext == ".webp") return "image/webp";
    if (ext == ".gif") return "image/gif";
    if (ext == ".bmp") return "image/bmp";
    if (ext == ".lrc" || ext == ".txt") return "text/plain";
    if (ext == ".srt") return "text/plain";
    if (ext == ".ttml") return "application/ttml+xml";
    return "";
}

std::string format_label_from_ext_or_mime(std::string_view mime_type, std::string_view extension) {
    if (auto fmt = utils::AudioHelper::format_from_mime_type(mime_type, extension)) {
        return *fmt;
    }
    if (!extension.empty() && extension.front() == '.') {
        std::string out;
        out.reserve(extension.size() - 1);
        for (size_t i = 1; i < extension.size(); ++i) {
            out.push_back(static_cast<char>(std::toupper(static_cast<unsigned char>(extension[i]))));
        }
        return out;
    }
    return "";
}

// Truncates a UTF-8 buffer at a valid codepoint boundary without exceeding max_bytes.
std::string truncate_utf8_prefix(const std::string &raw, size_t max_bytes) {
    if (raw.size() <= max_bytes) {
        return raw;
    }
    size_t cut = max_bytes;
    while (cut > 0 && (static_cast<unsigned char>(raw[cut]) & 0xC0) == 0x80) {
        --cut;
    }
    return raw.substr(0, cut);
}

json inspect_orphan_file(const fs::path &file_path,
                         std::string_view category,
                         std::string_view mime_type) {
    const std::string ext = file_path.extension().string();
    const std::string format_label =
        sanitize_utf8_for_json(format_label_from_ext_or_mime(mime_type, ext));

    if (category == "audio") {
        json info = {
            {"kind", "audio"},
            {"format", format_label},
        };
        auto meta_res = utils::AudioHelper::extract_metadata(file_path.string());
        if (meta_res.has_value()) {
            const auto &meta = meta_res.value();
            info["duration"] = meta.duration;
            info["sample_rate"] = meta.sample_rate;
            info["channels"] = meta.channels;
            info["has_cover_art"] = meta.has_cover_art;
            info["title"] = meta.title.has_value() ? json(sanitize_utf8_for_json(*meta.title)) : json(nullptr);
            info["artist"] = meta.artist.has_value() ? json(sanitize_utf8_for_json(*meta.artist)) : json(nullptr);
            info["album"] = meta.album.has_value() ? json(sanitize_utf8_for_json(*meta.album)) : json(nullptr);
        } else {
            AudioDecoder decoder;
            if (decoder.open(file_path.string())) {
                info["duration"] = decoder.get_duration();
                info["sample_rate"] = static_cast<int>(decoder.get_sample_rate());
                info["channels"] = static_cast<int>(decoder.get_channels());
                info["has_cover_art"] = false;
                info["title"] = nullptr;
                info["artist"] = nullptr;
                info["album"] = nullptr;
                decoder.close();
            } else {
                info["probe_error"] = sanitize_utf8_for_json(meta_res.error());
            }
        }
        return info;
    }

    if (category == "image") {
        json info = {
            {"kind", "image"},
            {"format", format_label},
        };
        auto meta_res = utils::AudioHelper::extract_metadata(file_path.string());
        if (meta_res.has_value()) {
            const auto &meta = meta_res.value();
            info["width"] = meta.video_width.has_value() ? json(*meta.video_width) : json(nullptr);
            info["height"] = meta.video_height.has_value() ? json(*meta.video_height) : json(nullptr);
            if (info["format"].get<std::string>().empty() && meta.video_codec.has_value()) {
                info["format"] = sanitize_utf8_for_json(*meta.video_codec);
            }
        } else {
            info["width"] = nullptr;
            info["height"] = nullptr;
            info["probe_error"] = sanitize_utf8_for_json(meta_res.error());
        }
        return info;
    }

    if (category == "text") {
        json info = {
            {"kind", "text"},
            {"format", format_label},
        };
        std::ifstream in(file_path, std::ios::binary);
        if (!in.is_open()) {
            info["preview"] = nullptr;
            info["truncated"] = false;
            info["probe_error"] = "Failed to open text file for preview";
            return info;
        }
        std::string buffer(kTextPreviewMaxBytes + 4, '\0');
        in.read(buffer.data(), static_cast<std::streamsize>(buffer.size()));
        const auto bytes_read = static_cast<size_t>(in.gcount());
        buffer.resize(bytes_read);

        const int64_t total_size = safe_regular_file_size(file_path);
        const bool truncated = total_size > static_cast<int64_t>(kTextPreviewMaxBytes) ||
                               bytes_read > kTextPreviewMaxBytes;
        const std::string preview = truncate_utf8_prefix(buffer, kTextPreviewMaxBytes);

        if (utils::is_valid_utf8(preview)) {
            info["preview"] = preview;
            info["truncated"] = truncated;
        } else {
            info["preview"] = nullptr;
            info["truncated"] = truncated;
            info["probe_error"] = "File content is not valid UTF-8";
        }
        return info;
    }

    return json{
        {"kind", "other"},
        {"format", format_label},
    };
}

std::vector<OrphanSourceDataInfo> fetch_source_data_for_asset(SQLite::Database &db,
                                                              const std::string &file_hash) {
    std::vector<OrphanSourceDataInfo> items;
    SQLite::Statement query(
        db,
        "SELECT id, source_type, original_path, created_at, note "
        "FROM Source_Data "
        "WHERE file_hash = ? "
        "ORDER BY created_at ASC, id ASC");
    query.bind(1, file_hash);
    while (query.executeStep()) {
        OrphanSourceDataInfo sd;
        sd.id = query.getColumn(0).getString();
        sd.source_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
        sd.original_path = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
        sd.created_at = query.getColumn(3).isNull() ? "" : query.getColumn(3).getString();
        sd.note = query.getColumn(4).isNull() ? "" : query.getColumn(4).getString();
        items.push_back(std::move(sd));
    }
    query.reset();
    return items;
}

tl::expected<int64_t, Error> calculate_waveform_cache_bytes(const fs::path &storage_root) {
    const fs::path cache_dir = storage_root / ".cache" / "waveforms";
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(cache_dir, ec);
    if (ec == std::errc::no_such_file_or_directory || (!ec && !fs::exists(st))) {
        return 0;
    }
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to inspect waveform cache directory: " + ec.message()});
    }
    if (fs::is_symlink(st) || !fs::is_directory(st)) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Waveform cache path is not a directory."});
    }

    fs::directory_iterator it(cache_dir, ec);
    if (ec) {
        return tl::unexpected(Error{
            ErrorType::OperationFailed,
            "Failed to open waveform cache directory: " + ec.message()});
    }
    fs::directory_iterator end;

    int64_t total = 0;
    while (it != end) {
        const fs::path p = it->path();
        if (is_regular_non_symlink(p) && p.extension() == ".bin") {
            total += safe_regular_file_size(p);
        }
        it.increment(ec);
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to traverse waveform cache directory: " + ec.message()});
        }
    }
    return total;
}

int64_t calculate_database_disk_bytes(const std::string &db_path) {
    if (db_path.empty()) {
        return 0;
    }
    return safe_regular_file_size(db_path) +
           safe_regular_file_size(db_path + "-wal") +
           safe_regular_file_size(db_path + "-shm");
}

void cleanup_empty_cas_parent_dirs(const fs::path &objects_dir, const fs::path &removed_file) {
    std::error_code ec;
    fs::path cur = removed_file.parent_path();
    const fs::path canonical_root = fs::weakly_canonical(objects_dir, ec);
    if (ec) {
        return;
    }

    for (int depth = 0; depth < 2; ++depth) {
        const fs::path canonical_cur = fs::weakly_canonical(cur, ec);
        if (ec || canonical_cur == canonical_root) {
            break;
        }
        if (!fs::is_directory(cur, ec) || ec) {
            break;
        }
        if (!fs::is_empty(cur, ec) || ec) {
            break;
        }
        fs::remove(cur, ec);
        if (ec) {
            break;
        }
        cur = cur.parent_path();
    }
}

struct DbAssetRow {
    std::string file_hash;
    std::string mime_type;
    std::string asset_type;
    int64_t file_size = 0;
    std::string created_at;
};

} // namespace

CasMaintenanceService::CasMaintenanceService(IDatabaseContext &db_context,
                                             std::string storage_root,
                                             std::string db_path)
    : m_db_context(db_context),
      m_storage_root(std::move(storage_root)),
      m_db_path(std::move(db_path)) {}

tl::expected<CasStatsResult, Error> CasMaintenanceService::get_stats() {
    try {
        auto &db = m_db_context.get_db();
        CasStatsResult stats;

        // 1. Aggregate DB Asset counts and type breakdown
        std::unordered_set<std::string> db_hashes_exact;
        std::unordered_map<std::string, int64_t> db_lower_counts;
        {
            SQLite::Statement query(
                db,
                "SELECT file_hash, mime_type, asset_type, COALESCE(file_size, 0) FROM Asset");
            while (query.executeStep()) {
                const std::string file_hash = query.getColumn(0).getString();
                const std::string mime_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
                const std::string asset_type = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
                const int64_t file_size = std::max<int64_t>(0, query.getColumn(3).getInt64());

                db_hashes_exact.insert(file_hash);
                db_lower_counts[to_ascii_lower(file_hash)]++;
                stats.total_objects++;
                stats.total_bytes += file_size;

                const std::string category = classify_asset_category(asset_type, mime_type, "");
                if (category == "audio") {
                    stats.audio_bytes += file_size;
                } else if (category == "image") {
                    stats.image_bytes += file_size;
                } else if (category == "text") {
                    stats.text_bytes += file_size;
                } else {
                    stats.other_bytes += file_size;
                }
            }
            query.reset();
        }

        // 2. Scan physical objects/ directory on disk (fail-fast on filesystem errors)
        auto disk_scan_res = scan_objects_directory(m_storage_root);
        if (!disk_scan_res) {
            return tl::unexpected(disk_scan_res.error());
        }
        const DiskScanResult &disk_scan = disk_scan_res.value();
        stats.disk_objects = disk_scan.total_objects;
        stats.disk_bytes = disk_scan.total_bytes;

        // Detect count/byte drift as well as symmetric missing-vs-untracked drift
        bool drift_detected =
            (stats.total_objects != stats.disk_objects) || (stats.total_bytes != stats.disk_bytes);
        if (!drift_detected) {
            for (const auto &raw_hash : db_hashes_exact) {
                if (disk_scan.canonical_by_exact_hash.find(raw_hash) == disk_scan.canonical_by_exact_hash.end()) {
                    drift_detected = true;
                    break;
                }
            }
        }
        if (!drift_detected) {
            for (const auto &disk_file : disk_scan.files) {
                if (!disk_file.in_canonical_shard || !disk_file.exact_hash.has_value() ||
                    db_hashes_exact.find(*disk_file.exact_hash) == db_hashes_exact.end()) {
                    drift_detected = true;
                    break;
                }
            }
        }
        stats.has_disk_mismatch = drift_detected;

        // 3. Measure waveform cache and SQLite database disk footprint
        auto wf_bytes_res = calculate_waveform_cache_bytes(fs::path(m_storage_root));
        if (!wf_bytes_res) {
            return tl::unexpected(wf_bytes_res.error());
        }
        stats.waveform_cache_bytes = wf_bytes_res.value();
        stats.database_bytes = calculate_database_disk_bytes(m_db_path);

        // 4. Count DB orphan Assets + disk-only untracked 64-hex CAS files (deduplicating physical files)
        std::unordered_map<std::string, int64_t> orphan_lower_counts;
        std::vector<std::string> db_orphan_hashes;
        {
            SQLite::Statement query(
                db,
                "SELECT a.file_hash "
                "FROM Asset a "
                "WHERE NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = a.file_hash)");
            while (query.executeStep()) {
                std::string raw_hash = query.getColumn(0).getString();
                orphan_lower_counts[to_ascii_lower(raw_hash)]++;
                db_orphan_hashes.push_back(std::move(raw_hash));
            }
            query.reset();
        }

        std::unordered_set<size_t> counted_disk_indices;
        for (const auto &raw_hash : db_orphan_hashes) {
            stats.orphaned_count++;
            const std::string lower_hash = to_ascii_lower(raw_hash);
            // Physical disk bytes are only reclaimable if no live sibling Asset shares the same case-folded hash
            const bool has_live_sibling = db_lower_counts[lower_hash] > orphan_lower_counts[lower_hash];
            if (!has_live_sibling) {
                if (auto it = disk_scan.canonical_by_exact_hash.find(raw_hash);
                    it != disk_scan.canonical_by_exact_hash.end()) {
                    for (size_t file_idx : it->second) {
                        if (counted_disk_indices.insert(file_idx).second) {
                            stats.orphaned_bytes += disk_scan.files[file_idx].size_bytes;
                        }
                    }
                }
            }
        }

        for (size_t i = 0; i < disk_scan.files.size(); ++i) {
            const auto &disk_file = disk_scan.files[i];
            if (!disk_file.exact_hash.has_value() || !disk_file.lower_hash.has_value()) {
                continue;
            }
            const bool tracked_in_canonical =
                disk_file.in_canonical_shard &&
                db_hashes_exact.find(*disk_file.exact_hash) != db_hashes_exact.end();
            // Do not count disk files that alias a live DB Asset (same case-folded hash)
            const bool aliases_db_asset = db_lower_counts.find(*disk_file.lower_hash) != db_lower_counts.end();
            if (!tracked_in_canonical && !aliases_db_asset) {
                stats.orphaned_count++;
                if (counted_disk_indices.insert(i).second) {
                    stats.orphaned_bytes += disk_file.size_bytes;
                }
            }
        }

        return stats;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to compute CAS stats: ") + e.what()});
    }
}

tl::expected<CasVerifyAllResult, Error> CasMaintenanceService::verify_all() {
    try {
        auto &db = m_db_context.get_db();
        CasVerifyAllResult result;

        // 1. Load all DB Asset file_hashes
        std::vector<std::string> db_hashes;
        {
            SQLite::Statement query(db, "SELECT file_hash FROM Asset ORDER BY file_hash ASC");
            while (query.executeStep()) {
                db_hashes.push_back(query.getColumn(0).getString());
            }
            query.reset();
        }

        // 2. Scan physical objects/ directory (fail-fast on filesystem errors)
        auto disk_scan_res = scan_objects_directory(m_storage_root);
        if (!disk_scan_res) {
            return tl::unexpected(disk_scan_res.error());
        }
        const DiskScanResult &disk_scan = disk_scan_res.value();

        // Track which physical disk files were matched canonically by a DB Asset
        std::vector<bool> matched_disk_file(disk_scan.files.size(), false);

        // 3. Forward verification: DB Asset -> canonical shard objects/xx/yy/<exact_hash>[.ext]
        for (const auto &raw_hash : db_hashes) {
            result.checked++;

            if (!is_valid_sha256_hex(raw_hash)) {
                result.corrupted++;
                result.mismatches.push_back(CasVerifyMismatch{
                    .file_hash = raw_hash,
                    .reason = "invalid_hash",
                    .expected_hash = raw_hash,
                    .actual_hash = std::nullopt,
                    .path = std::nullopt,
                });
                continue;
            }

            const std::string expected_lower = to_ascii_lower(raw_hash);
            auto it = disk_scan.canonical_by_exact_hash.find(raw_hash);
            if (it == disk_scan.canonical_by_exact_hash.end() || it->second.empty()) {
                result.missing++;
                result.mismatches.push_back(CasVerifyMismatch{
                    .file_hash = raw_hash,
                    .reason = "missing",
                    .expected_hash = expected_lower,
                    .actual_hash = std::nullopt,
                    .path = std::nullopt,
                });
                continue;
            }

            bool all_ok = true;
            for (size_t file_idx : it->second) {
                matched_disk_file[file_idx] = true;
                const auto &disk_file = disk_scan.files[file_idx];
                const std::string actual_hash = utils::Sha256::hash_file(disk_file.path.string());
                if (actual_hash.empty()) {
                    all_ok = false;
                    result.mismatches.push_back(CasVerifyMismatch{
                        .file_hash = raw_hash,
                        .reason = "read_error",
                        .expected_hash = expected_lower,
                        .actual_hash = std::nullopt,
                        .path = disk_file.path.string(),
                    });
                } else if (to_ascii_lower(actual_hash) != expected_lower) {
                    all_ok = false;
                    result.mismatches.push_back(CasVerifyMismatch{
                        .file_hash = raw_hash,
                        .reason = "hash_mismatch",
                        .expected_hash = expected_lower,
                        .actual_hash = to_ascii_lower(actual_hash),
                        .path = disk_file.path.string(),
                    });
                }
            }

            if (all_ok) {
                result.valid++;
            } else {
                result.corrupted++;
            }
        }

        // 4. Reverse scan: any disk file not canonically owned by a DB Asset (including misplaced shards/wrong case)
        for (size_t i = 0; i < disk_scan.files.size(); ++i) {
            if (matched_disk_file[i]) {
                continue;
            }
            const auto &disk_file = disk_scan.files[i];
            result.untracked++;
            const std::string actual_hash = utils::Sha256::hash_file(disk_file.path.string());
            result.mismatches.push_back(CasVerifyMismatch{
                .file_hash = disk_file.exact_hash.value_or(disk_file.filename),
                .reason = "untracked",
                .expected_hash = std::nullopt,
                .actual_hash = actual_hash.empty() ? std::nullopt : std::optional<std::string>(to_ascii_lower(actual_hash)),
                .path = disk_file.path.string(),
            });
        }

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to verify CAS objects: ") + e.what()});
    }
}

tl::expected<CasPruneOrphansResult, Error> CasMaintenanceService::prune_orphans(
    bool dry_run,
    const std::optional<std::vector<std::string>> &file_hashes) {
    try {
        auto &db = m_db_context.get_db();
        CasPruneOrphansResult result;
        result.dry_run = dry_run;

        std::optional<std::unordered_set<std::string>> filter_set_exact;
        std::optional<std::unordered_set<std::string>> filter_set_lower;
        if (file_hashes.has_value()) {
            filter_set_exact.emplace();
            filter_set_lower.emplace();
            for (const auto &h : *file_hashes) {
                filter_set_exact->insert(h);
                filter_set_lower->insert(to_ascii_lower(h));
            }
        }

        // 1. Collect all DB Asset hashes (exact + case-folded counts)
        std::unordered_set<std::string> all_db_hashes_exact;
        std::unordered_map<std::string, int64_t> all_db_lower_counts;
        {
            SQLite::Statement query(db, "SELECT file_hash FROM Asset");
            while (query.executeStep()) {
                std::string h = query.getColumn(0).getString();
                all_db_lower_counts[to_ascii_lower(h)]++;
                all_db_hashes_exact.insert(std::move(h));
            }
            query.reset();
        }

        // 2. Scan disk objects/ (fail-fast on filesystem errors)
        auto disk_scan_res = scan_objects_directory(m_storage_root);
        if (!disk_scan_res) {
            return tl::unexpected(disk_scan_res.error());
        }
        const DiskScanResult &disk_scan = disk_scan_res.value();
        const fs::path objects_dir = fs::path(m_storage_root) / "objects";

        // 3. Query DB orphan Assets (unreferenced by Audio_Asset, Image, Text)
        std::vector<DbAssetRow> db_orphans;
        std::unordered_map<std::string, int64_t> selected_orphan_lower_counts;
        {
            SQLite::Statement query(
                db,
                "SELECT a.file_hash, a.mime_type, a.asset_type, COALESCE(a.file_size, 0), a.created_at "
                "FROM Asset a "
                "WHERE NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = a.file_hash) "
                "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = a.file_hash) "
                "ORDER BY a.file_hash ASC");
            while (query.executeStep()) {
                DbAssetRow row;
                row.file_hash = query.getColumn(0).getString();
                row.mime_type = query.getColumn(1).isNull() ? "" : query.getColumn(1).getString();
                row.asset_type = query.getColumn(2).isNull() ? "" : query.getColumn(2).getString();
                row.file_size = std::max<int64_t>(0, query.getColumn(3).getInt64());
                row.created_at = query.getColumn(4).isNull() ? "" : query.getColumn(4).getString();
                if (!filter_set_exact.has_value() ||
                    filter_set_exact->count(row.file_hash) > 0 ||
                    filter_set_lower->count(to_ascii_lower(row.file_hash)) > 0) {
                    selected_orphan_lower_counts[to_ascii_lower(row.file_hash)]++;
                    db_orphans.push_back(std::move(row));
                }
            }
            query.reset();
        }

        // 4. Identify disk-only 64-hex untracked files (excluding .tmp_* and any file aliasing a DB Asset)
        struct UntrackedCandidate {
            std::string file_hash;
            std::string lower_hash;
            fs::path path;
            size_t disk_index = 0;
            int64_t size_bytes = 0;
        };
        std::vector<UntrackedCandidate> disk_orphans;
        for (size_t i = 0; i < disk_scan.files.size(); ++i) {
            const auto &disk_file = disk_scan.files[i];
            if (!disk_file.exact_hash.has_value() || !disk_file.lower_hash.has_value()) {
                continue;
            }
            if (all_db_lower_counts.find(*disk_file.lower_hash) != all_db_lower_counts.end()) {
                continue;
            }
            if (filter_set_lower.has_value() &&
                filter_set_lower->count(*disk_file.lower_hash) == 0) {
                continue;
            }
            disk_orphans.push_back(UntrackedCandidate{
                .file_hash = *disk_file.exact_hash,
                .lower_hash = *disk_file.lower_hash,
                .path = disk_file.path,
                .disk_index = i,
                .size_bytes = disk_file.size_bytes,
            });
        }

        // 5. Build rich inspection metadata OUTSIDE write transaction (avoids holding DB lock during ffprobe)
        struct PreparedDbOrphan {
            OrphanItem item;
            std::string lower_hash;
            std::vector<std::pair<size_t, fs::path>> disk_files;
            int64_t reclaimable_disk_bytes = 0;
        };
        std::vector<PreparedDbOrphan> prepared_db_orphans;
        prepared_db_orphans.reserve(db_orphans.size());
        std::unordered_set<size_t> counted_disk_indices;

        for (const auto &row : db_orphans) {
            PreparedDbOrphan prep;
            prep.item.file_hash = row.file_hash;
            prep.item.source = "db_orphan";
            prep.item.mime_type = row.mime_type;
            prep.item.asset_type = row.asset_type;
            prep.lower_hash = to_ascii_lower(row.file_hash);
            if (!row.created_at.empty()) {
                prep.item.created_at = row.created_at;
            }
            prep.item.source_data = fetch_source_data_for_asset(db, row.file_hash);

            const bool has_live_sibling =
                all_db_lower_counts[prep.lower_hash] > selected_orphan_lower_counts[prep.lower_hash];

            // Match strictly by exact hash in canonical shard (prevents cross-case data loss)
            if (auto it = disk_scan.canonical_by_exact_hash.find(row.file_hash);
                it != disk_scan.canonical_by_exact_hash.end() && !it->second.empty()) {
                prep.item.file_exists = true;
                prep.item.path = disk_scan.files[it->second.front()].path.string();
                int64_t total_file_sz = 0;
                for (size_t idx : it->second) {
                    prep.disk_files.emplace_back(idx, disk_scan.files[idx].path);
                    total_file_sz += disk_scan.files[idx].size_bytes;
                    if (!has_live_sibling && counted_disk_indices.insert(idx).second) {
                        prep.reclaimable_disk_bytes += disk_scan.files[idx].size_bytes;
                    }
                }
                prep.item.file_size = total_file_sz;

                const fs::path &primary_path = prep.disk_files.front().second;
                const std::string ext = primary_path.extension().string();
                if (prep.item.mime_type.empty()) {
                    prep.item.mime_type = infer_mime_from_extension(ext);
                }
                const std::string category = classify_asset_category(
                    prep.item.asset_type, prep.item.mime_type, ext);
                if (prep.item.asset_type.empty()) {
                    prep.item.asset_type = category;
                }
                prep.item.inspection = inspect_orphan_file(primary_path, category, prep.item.mime_type);
            } else {
                prep.item.file_exists = false;
                prep.item.path = std::nullopt;
                prep.item.file_size = row.file_size;
                prep.item.inspection = nullptr;
            }

            prepared_db_orphans.push_back(std::move(prep));
        }

        struct PreparedDiskOrphan {
            OrphanItem item;
            std::string lower_hash;
            fs::path path;
            size_t disk_index = 0;
        };
        std::vector<PreparedDiskOrphan> prepared_disk_orphans;
        prepared_disk_orphans.reserve(disk_orphans.size());

        for (const auto &cand : disk_orphans) {
            PreparedDiskOrphan prep;
            prep.path = cand.path;
            prep.lower_hash = cand.lower_hash;
            prep.disk_index = cand.disk_index;
            prep.item.file_hash = cand.file_hash;
            prep.item.source = "disk_untracked";
            prep.item.path = cand.path.string();
            prep.item.file_exists = true;
            prep.item.file_size = cand.size_bytes;
            const std::string ext = cand.path.extension().string();
            prep.item.mime_type = infer_mime_from_extension(ext);
            const std::string category = classify_asset_category("", prep.item.mime_type, ext);
            prep.item.asset_type = category;
            prep.item.created_at = std::nullopt;
            prep.item.inspection = inspect_orphan_file(cand.path, category, prep.item.mime_type);
            prepared_disk_orphans.push_back(std::move(prep));
        }

        // 6. Dry-run path: return complete preview without mutating DB or disk
        if (dry_run) {
            for (auto &prep : prepared_db_orphans) {
                result.deleted_count++;
                result.freed_bytes += prep.reclaimable_disk_bytes;
                result.orphans.push_back(std::move(prep.item));
            }
            for (auto &prep : prepared_disk_orphans) {
                result.deleted_count++;
                if (counted_disk_indices.insert(prep.disk_index).second) {
                    result.freed_bytes += prep.item.file_size;
                }
                result.orphans.push_back(std::move(prep.item));
            }
            return result;
        }

        // 7. Real deletion path: serialize BOTH DB deletes and physical file unlinks inside a single
        //    BEGIN IMMEDIATE transaction (matches TextService::save_text / IngestionService contract
        //    to eliminate post-commit and WAL-snapshot TOCTOU windows).
        if (!prepared_db_orphans.empty() || !prepared_disk_orphans.empty()) {
            auto tx = m_db_context.begin_transaction();

            // Load authoritative in-transaction case-folded Asset reference counts once (O(N), no per-row LOWER() scan)
            std::unordered_map<std::string, int64_t> tx_lower_counts;
            {
                SQLite::Statement snap_stmt(db, "SELECT file_hash FROM Asset");
                while (snap_stmt.executeStep()) {
                    tx_lower_counts[to_ascii_lower(snap_stmt.getColumn(0).getString())]++;
                }
                snap_stmt.reset();
            }

            // Phase 7a: Execute all atomic DB orphan DELETEs first so cross-case orphan pairs both drop counts to 0
            std::vector<PreparedDbOrphan> deleted_db_orphans;
            if (!prepared_db_orphans.empty()) {
                SQLite::Statement del_stmt(
                    db,
                    "DELETE FROM Asset "
                    "WHERE file_hash = ? "
                    "  AND NOT EXISTS (SELECT 1 FROM Audio_Asset aa WHERE aa.file_hash = Asset.file_hash) "
                    "  AND NOT EXISTS (SELECT 1 FROM Image i WHERE i.file_hash = Asset.file_hash) "
                    "  AND NOT EXISTS (SELECT 1 FROM Text t WHERE t.file_hash = Asset.file_hash)");

                for (auto &prep : prepared_db_orphans) {
                    del_stmt.bind(1, prep.item.file_hash);
                    const int affected = del_stmt.exec();
                    del_stmt.reset();
                    del_stmt.clearBindings();
                    if (affected > 0) {
                        if (auto it = tx_lower_counts.find(prep.lower_hash);
                            it != tx_lower_counts.end() && it->second > 0) {
                            it->second--;
                        }
                        deleted_db_orphans.push_back(std::move(prep));
                    }
                }
            }

            // Phase 7b: Unlink physical files for deleted DB orphans ONLY when no remaining Asset shares the hash
            std::unordered_set<std::string> unlinked_paths;
            for (auto &prep : deleted_db_orphans) {
                result.deleted_count++;
                const bool still_owned_by_other_row =
                    (tx_lower_counts.find(prep.lower_hash) != tx_lower_counts.end() &&
                     tx_lower_counts[prep.lower_hash] > 0);
                if (!still_owned_by_other_row) {
                    for (const auto &[idx, p] : prep.disk_files) {
                        (void)idx;
                        const std::string key = p.lexically_normal().string();
                        if (!unlinked_paths.insert(key).second) {
                            continue;
                        }
                        if (!is_regular_non_symlink(p)) {
                            continue;
                        }
                        const int64_t fsize = safe_regular_file_size(p);
                        std::error_code rm_ec;
                        if (fs::remove(p, rm_ec) && !rm_ec) {
                            result.freed_bytes += fsize;
                            cleanup_empty_cas_parent_dirs(objects_dir, p);
                        }
                    }
                }
                result.orphans.push_back(std::move(prep.item));
            }

            // Phase 7c: Unlink disk-only untracked files ONLY if still completely absent from Asset inside BEGIN IMMEDIATE
            for (auto &prep : prepared_disk_orphans) {
                const bool now_tracked =
                    (tx_lower_counts.find(prep.lower_hash) != tx_lower_counts.end() &&
                     tx_lower_counts[prep.lower_hash] > 0);
                if (now_tracked) {
                    continue;
                }
                const std::string key = prep.path.lexically_normal().string();
                if (!unlinked_paths.insert(key).second) {
                    continue;
                }
                if (!is_regular_non_symlink(prep.path)) {
                    continue;
                }
                const int64_t fsize = safe_regular_file_size(prep.path);
                std::error_code rm_ec;
                if (fs::remove(prep.path, rm_ec) && !rm_ec) {
                    result.deleted_count++;
                    result.freed_bytes += fsize;
                    cleanup_empty_cas_parent_dirs(objects_dir, prep.path);
                    result.orphans.push_back(std::move(prep.item));
                }
            }

            tx->commit();
        }

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::DatabaseError, std::string("Failed to prune CAS orphans: ") + e.what()});
    }
}

tl::expected<CasClearWaveformsResult, Error> CasMaintenanceService::clear_waveforms() {
    try {
        CasClearWaveformsResult result;
        const fs::path cache_dir = fs::path(m_storage_root) / ".cache" / "waveforms";

        std::error_code ec;
        const fs::file_status st = fs::symlink_status(cache_dir, ec);
        if (ec == std::errc::no_such_file_or_directory || (!ec && !fs::exists(st))) {
            return result;
        }
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to inspect waveform cache directory: " + ec.message()});
        }
        if (fs::is_symlink(st) || !fs::is_directory(st)) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Waveform cache path is not a directory."});
        }

        fs::directory_iterator it(cache_dir, ec);
        if (ec) {
            return tl::unexpected(Error{
                ErrorType::OperationFailed,
                "Failed to open waveform cache directory: " + ec.message()});
        }
        fs::directory_iterator end;

        std::vector<fs::path> targets;
        while (it != end) {
            const fs::path p = it->path();
            if (is_regular_non_symlink(p) && p.extension() == ".bin") {
                targets.push_back(p);
            }
            it.increment(ec);
            if (ec) {
                return tl::unexpected(Error{
                    ErrorType::OperationFailed,
                    "Failed to traverse waveform cache directory: " + ec.message()});
            }
        }

        for (const auto &target : targets) {
            const int64_t fsize = safe_regular_file_size(target);
            std::error_code rm_ec;
            const bool removed = fs::remove(target, rm_ec);
            if (rm_ec && rm_ec != std::errc::no_such_file_or_directory) {
                return tl::unexpected(Error{
                    ErrorType::OperationFailed,
                    "Failed to remove waveform cache file: " + rm_ec.message()});
            }
            if (removed) {
                result.cleared_files++;
                result.freed_bytes += fsize;
            }
        }

        return result;
    } catch (const std::exception &e) {
        return tl::unexpected(Error{ErrorType::OperationFailed, std::string("Failed to clear waveform cache: ") + e.what()});
    }
}

json CasMaintenanceService::to_json(const CasStatsResult &res) {
    return json{
        {"total_objects", res.total_objects},
        {"total_bytes", res.total_bytes},
        {"audio_bytes", res.audio_bytes},
        {"image_bytes", res.image_bytes},
        {"text_bytes", res.text_bytes},
        {"other_bytes", res.other_bytes},
        {"disk_objects", res.disk_objects},
        {"disk_bytes", res.disk_bytes},
        {"has_disk_mismatch", res.has_disk_mismatch},
        {"waveform_cache_bytes", res.waveform_cache_bytes},
        {"database_bytes", res.database_bytes},
        {"orphaned_count", res.orphaned_count},
        {"orphaned_bytes", res.orphaned_bytes},
    };
}

json CasMaintenanceService::to_json(const CasVerifyAllResult &res) {
    json mismatches_arr = json::array();
    for (const auto &m : res.mismatches) {
        mismatches_arr.push_back(json{
            {"file_hash", sanitize_utf8_for_json(m.file_hash)},
            {"reason", m.reason},
            {"expected_hash", m.expected_hash.has_value() ? json(sanitize_utf8_for_json(*m.expected_hash)) : json(nullptr)},
            {"actual_hash", m.actual_hash.has_value() ? json(sanitize_utf8_for_json(*m.actual_hash)) : json(nullptr)},
            {"path", m.path.has_value() ? json(sanitize_utf8_for_json(*m.path)) : json(nullptr)},
        });
    }
    return json{
        {"checked", res.checked},
        {"valid", res.valid},
        {"missing", res.missing},
        {"corrupted", res.corrupted},
        {"untracked", res.untracked},
        {"mismatches", std::move(mismatches_arr)},
    };
}

json CasMaintenanceService::to_json(const CasPruneOrphansResult &res) {
    json orphans_arr = json::array();
    for (const auto &item : res.orphans) {
        json sd_arr = json::array();
        for (const auto &sd : item.source_data) {
            sd_arr.push_back(json{
                {"id", sanitize_utf8_for_json(sd.id)},
                {"source_type", sanitize_utf8_for_json(sd.source_type)},
                {"original_path", sanitize_utf8_for_json(sd.original_path)},
                {"created_at", sanitize_utf8_for_json(sd.created_at)},
                {"note", sanitize_utf8_for_json(sd.note)},
            });
        }
        orphans_arr.push_back(json{
            {"file_hash", sanitize_utf8_for_json(item.file_hash)},
            {"source", item.source},
            {"path", item.path.has_value() ? json(sanitize_utf8_for_json(*item.path)) : json(nullptr)},
            {"file_exists", item.file_exists},
            {"file_size", item.file_size},
            {"mime_type", sanitize_utf8_for_json(item.mime_type)},
            {"asset_type", sanitize_utf8_for_json(item.asset_type)},
            {"created_at", item.created_at.has_value() ? json(sanitize_utf8_for_json(*item.created_at)) : json(nullptr)},
            {"source_data", std::move(sd_arr)},
            {"inspection", item.inspection},
        });
    }
    return json{
        {"dry_run", res.dry_run},
        {"deleted_count", res.deleted_count},
        {"freed_bytes", res.freed_bytes},
        {"orphans", std::move(orphans_arr)},
    };
}

json CasMaintenanceService::to_json(const CasClearWaveformsResult &res) {
    return json{
        {"cleared_files", res.cleared_files},
        {"freed_bytes", res.freed_bytes},
    };
}

} // namespace lyra
