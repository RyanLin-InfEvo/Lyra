/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <tl/expected.hpp>
#include <vector>

namespace lyra {

struct Audio;
struct Asset;

namespace utils {

struct EmbeddedLyricsTag {
    std::string content;
    std::string language;
};

struct MediaMetadata {
    double duration = 0.0;
    int sample_rate = 0;
    int channels = 0;
    int bit_depth = 0;
    std::optional<int64_t> bit_rate;
    std::optional<std::string> format_name;
    std::optional<int> audio_stream_index;
    std::optional<std::string> audio_codec;
    bool has_cover_art = false;
    std::optional<int> cover_stream_index;
    std::optional<int> cover_width;
    std::optional<int> cover_height;
    std::optional<std::string> cover_codec;
    std::optional<int> video_stream_index;
    std::optional<int> video_width;
    std::optional<int> video_height;
    std::optional<std::string> video_codec;
    std::optional<std::string> title;
    std::optional<std::string> artist;
    std::vector<std::string> raw_artists;
    std::optional<std::string> album_artist;
    std::optional<std::string> composer;
    std::optional<std::string> album;
    std::optional<std::string> date;
    std::optional<std::string> track;
    std::vector<EmbeddedLyricsTag> embedded_lyrics;
};

struct FlatTagExtractionResult {
    std::vector<std::string> raw_artists;
    std::optional<std::string> raw_artist;
    std::optional<std::string> album_artist;
    std::optional<std::string> composer;
    std::optional<std::string> title;
    std::optional<std::string> album;
    std::optional<std::string> track;
};

struct AudioQualityInfo {
    int quality_score = 0;
    bool is_lossless = false;
    std::string format;
    int64_t file_size = 0;
};

class AudioHelper {
  public:
    static tl::expected<std::string, std::string> calculate_pcm_hash(const std::string &filepath);
    static tl::expected<std::string, std::string> calculate_pcm_hash(
        const std::string &filepath,
        int audio_stream_index);
    static tl::expected<MediaMetadata, std::string> extract_metadata(const std::string &filepath);
    static FlatTagExtractionResult parse_ffprobe_flat_tags(std::string_view flat_output);
    static tl::expected<std::vector<uint8_t>, std::string> extract_cover_art(const std::string &filepath);
    static tl::expected<std::vector<uint8_t>, std::string> extract_cover_art(
        const std::string &filepath,
        const MediaMetadata &meta);
    static tl::expected<std::vector<uint8_t>, std::string> extract_cover_thumbnail(
        const std::string &filepath,
        const MediaMetadata &meta,
        int max_dimension = 128);
    static tl::expected<std::vector<uint8_t>, std::string> extract_cover_thumbnail(
        const std::string &filepath,
        int max_dimension = 128);
    static tl::expected<void, std::string> extract_cover_art_to_file(const std::string &filepath, const std::string &output_image_path);
    static AudioQualityInfo evaluate_quality(const Audio &audio);
    static AudioQualityInfo evaluate_quality(const Audio &audio, const Asset &asset);
    static AudioQualityInfo evaluate_quality(
        const Audio &audio,
        const Asset &asset,
        const MediaMetadata &meta);
    static AudioQualityInfo evaluate_quality(
        const Audio &audio,
        const Asset &asset,
        const std::string &filepath);
    static std::optional<std::string> detect_codec_from_metadata(const MediaMetadata &meta);
    static bool matches_format(const Asset &asset, const std::string &preferred_format);
    static std::optional<std::string> format_from_mime_type(
        std::string_view mime_type,
        std::string_view file_hash = "");
};

} // namespace utils

using utils::AudioQualityInfo;

} // namespace lyra
