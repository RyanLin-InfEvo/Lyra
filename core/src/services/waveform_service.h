/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <tl/expected.hpp>
#include <utility>
#include <vector>

namespace lyra {

struct WaveformData {
    std::string pcm_hash;
    uint32_t points{0};
    std::vector<std::pair<float, float>> peaks; // [min, max] Range (min <= 0.0, max >= 0.0)
    std::vector<float> rms;                     // RMS (0.0 ~ 1.0)
};

class WaveformService {
  public:
    static constexpr uint32_t BASE_POINTS = 1000;
    static constexpr uint32_t MAX_POINTS = 1000000;
    static constexpr const char *kCancelledError = "Waveform extraction cancelled";

    // Reads up to `max_frames` interleaved Float32 PCM frames into `out_buffer`.
    // Returns the number of frames read (0 indicates EOF).
    using PcmChunkReader = std::function<uint32_t(float *out_buffer, uint32_t max_frames)>;

    // Extract waveform points directly from raw interleaved Float32 PCM samples
    static WaveformData extract_from_pcm(
        const float *samples, uint64_t total_frames, uint8_t channels, uint32_t points);

    // Stream-extract waveform points in a single pass with bounded O(points) memory.
    // `estimated_total_frames` may be 0 (unknown) or approximate; when exact, output matches `extract_from_pcm`.
    // Aborts cleanly between chunks when `cancel_flag` is set to true.
    static tl::expected<WaveformData, std::string> extract_from_stream(
        const PcmChunkReader &reader,
        uint8_t channels,
        uint64_t estimated_total_frames,
        uint32_t points = BASE_POINTS,
        const std::atomic<bool> *cancel_flag = nullptr);

    // Decode audio file via AudioDecoder to Float32 PCM and stream-extract waveform
    static tl::expected<WaveformData, std::string> extract_from_file(
        const std::filesystem::path &filepath,
        uint32_t points = BASE_POINTS,
        const std::atomic<bool> *cancel_flag = nullptr);

    // Save waveform data to disk using Plan B binary cache specification (LWAV)
    static tl::expected<void, std::string> save_to_cache(
        const std::filesystem::path &storage_root, const std::string &pcm_hash, const WaveformData &data);

    // Load waveform data from disk cache and validate binary structure & values
    static tl::expected<WaveformData, std::string> load_from_cache(
        const std::filesystem::path &storage_root, const std::string &pcm_hash);

    // Resample waveform data to target points using bucket peak-preservation (downsampling) or interpolation
    static WaveformData resample_waveform(const WaveformData &source, uint32_t target_points);

    // Retrieve from cache or compute from audio file with single-flight deduplication and self-healing fallback
    static tl::expected<WaveformData, std::string> get_or_compute_waveform(
        const std::filesystem::path &storage_root,
        const std::string &pcm_hash,
        const std::filesystem::path &audio_file_path,
        uint32_t target_points = 300,
        const std::atomic<bool> *cancel_flag = nullptr);

    // Helper to resolve cache file path
    static std::filesystem::path get_cache_path(
        const std::filesystem::path &storage_root, const std::string &pcm_hash);

  private:
    using BaseExtractor = std::function<tl::expected<WaveformData, std::string>(
        const std::filesystem::path &audio_file_path,
        uint32_t points,
        const std::atomic<bool> *cancel_flag)>;

    friend struct WaveformServiceTestAccess;

    static tl::expected<WaveformData, std::string> get_or_compute_waveform_with_extractor(
        const std::filesystem::path &storage_root,
        const std::string &pcm_hash,
        const std::filesystem::path &audio_file_path,
        uint32_t target_points,
        const std::atomic<bool> *cancel_flag,
        const BaseExtractor &extractor);

    static size_t inflight_waiter_count_for_test(
        const std::filesystem::path &storage_root,
        const std::string &pcm_hash,
        const std::filesystem::path &audio_file_path = {});
};

} // namespace lyra
