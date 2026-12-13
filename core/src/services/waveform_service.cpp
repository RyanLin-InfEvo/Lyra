/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "services/waveform_service.h"
#include "services/audio_decoder.h"
#include "utils/uuid_generator.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <filesystem>
#include <fmt/core.h>
#include <fstream>
#include <limits>
#include <memory>
#include <mutex>
#include <optional>
#include <type_traits>
#include <unordered_map>
#include <vector>

namespace lyra {

namespace {

constexpr uint32_t kStreamChunkFrames = 16384;
constexpr size_t kMinCompactorHalfBins = 4096;
constexpr size_t kCompactorOversampleFactor = 8;
constexpr size_t kCompactorOversampleCap = 65536;
constexpr auto kCancelPollInterval = std::chrono::milliseconds(2);
constexpr const char *kUnexpectedAbortError = "Waveform extraction aborted unexpectedly";
constexpr const char *kInvalidPcmHashError = "Invalid pcm_hash: must be a single path-safe filename component";
constexpr const char *kPointsLimitError = "Requested waveform points exceed maximum limit";
constexpr const char *kInvalidWaveformShapeError = "Invalid waveform data points count or size mismatch";

struct StreamBucket {
    double sum_sq{0.0};
    uint64_t count{0};
    float min{0.0f};
    float max{0.0f};
};

bool is_cancelled(const std::atomic<bool> *cancel_flag) noexcept {
    return cancel_flag != nullptr && cancel_flag->load(std::memory_order_acquire);
}

tl::expected<void, std::string> validate_pcm_hash(const std::string &pcm_hash) {
    constexpr size_t kMaxPcmHashLength = 251; // Leaves room for ".bin" within 255-byte filenames
    if (pcm_hash.empty()) {
        return tl::make_unexpected("pcm_hash cannot be empty");
    }
    if (pcm_hash.size() > kMaxPcmHashLength || pcm_hash.front() == '.' || pcm_hash.back() == '.') {
        return tl::make_unexpected(kInvalidPcmHashError);
    }
    for (unsigned char ch : pcm_hash) {
        const bool allowed = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                             (ch >= '0' && ch <= '9') || ch == '.' || ch == '_' || ch == '-';
        if (!allowed) {
            return tl::make_unexpected(kInvalidPcmHashError);
        }
    }
    return {};
}

tl::expected<void, std::string> check_audio_file_accessible(const std::filesystem::path &filepath) {
    std::error_code ec;
    const auto st = std::filesystem::status(filepath, ec);
    if (ec == std::errc::no_such_file_or_directory || ec == std::errc::not_a_directory ||
        (!ec && !std::filesystem::exists(st))) {
        return tl::make_unexpected("Audio file not found: " + filepath.string());
    }
    if (ec) {
        return tl::make_unexpected("Failed to access audio file: " + filepath.string() + " (" + ec.message() + ")");
    }
    if (!std::filesystem::is_regular_file(st)) {
        return tl::make_unexpected("Failed to open audio file: " + filepath.string() + " (non-regular file)");
    }
    return {};
}

std::pair<uint64_t, uint64_t> mul_divmod_u64(uint64_t a, uint64_t b, uint64_t d) noexcept {
#ifdef __SIZEOF_INT128__
    const unsigned __int128 prod = static_cast<unsigned __int128>(a) * b;
    return {static_cast<uint64_t>(prod / d), static_cast<uint64_t>(prod % d)};
#else
    uint64_t q = a * (b / d);
    uint64_t r = 0;
    uint64_t x = a;
    uint64_t y = b % d;
    while (x > 0) {
        if ((x & 1U) != 0) {
            if (r >= d - y) {
                r -= (d - y);
                ++q;
            } else {
                r += y;
            }
        }
        x >>= 1U;
        if (x > 0) {
            if (y >= d - y) {
                y -= (d - y);
                q += x;
            } else {
                y += y;
            }
        }
    }
    return {q, r};
#endif
}

uint64_t bucket_frame_bound(uint32_t index, uint64_t total_frames, uint32_t points) noexcept {
    return mul_divmod_u64(index, total_frames, points).first;
}

StreamBucket summarize_frame(const float *frame_ptr, uint8_t channels) noexcept {
    StreamBucket bucket;
    for (uint8_t c = 0; c < channels; ++c) {
        float s = frame_ptr[c];
        if (std::isnan(s) || std::isinf(s)) {
            continue;
        }
        s = std::clamp(s, -1.0f, 1.0f);
        bucket.min = std::min(bucket.min, s);
        bucket.max = std::max(bucket.max, s);
        bucket.sum_sq += static_cast<double>(s) * s;
        ++bucket.count;
    }
    return bucket;
}

void merge_bucket(StreamBucket &dst, const StreamBucket &src) noexcept {
    if (src.count == 0) {
        return;
    }
    dst.min = std::min(dst.min, src.min);
    dst.max = std::max(dst.max, src.max);
    dst.sum_sq += src.sum_sq;
    dst.count += src.count;
}

WaveformData finalize_buckets(const std::vector<StreamBucket> &buckets, uint32_t points) {
    WaveformData result;
    result.points = points;
    result.peaks.resize(points);
    result.rms.resize(points);
    for (uint32_t i = 0; i < points; ++i) {
        const auto &b = buckets[i];
        if (b.count > 0) {
            float rms_val = static_cast<float>(std::sqrt(b.sum_sq / static_cast<double>(b.count)));
            result.peaks[i] = {std::clamp(b.min, -1.0f, 0.0f), std::clamp(b.max, 0.0f, 1.0f)};
            result.rms[i] = std::clamp(rms_val, 0.0f, 1.0f);
        } else {
            result.peaks[i] = {0.0f, 0.0f};
            result.rms[i] = 0.0f;
        }
    }
    return result;
}

size_t compute_compactor_half_cap(uint32_t points) noexcept {
    size_t half_cap = static_cast<size_t>(points);
    if (half_cap <= kCompactorOversampleCap / kCompactorOversampleFactor) {
        return std::max(kMinCompactorHalfBins, half_cap * kCompactorOversampleFactor);
    }
    if (half_cap < kCompactorOversampleCap) {
        return kCompactorOversampleCap;
    }
    return half_cap;
}

// Single-pass bounded-memory accumulator. Tracks exact target bucket boundaries when
// `estimated_total_frames` is supplied and matches the final frame count, while maintaining
// a fixed-capacity power-of-two halving compactor for unknown or inaccurate estimates.
class StreamingWaveformAccumulator {
  public:
    StreamingWaveformAccumulator(uint32_t points, uint64_t estimated_total_frames)
        : m_points(points),
          m_estimated_total_frames(estimated_total_frames),
          m_half_cap(compute_compactor_half_cap(points)),
          m_full_cap(m_half_cap * 2),
          m_use_exact(estimated_total_frames > m_full_cap) {
        m_bins.reserve(m_full_cap);
        if (m_use_exact) {
            m_exact_buckets.resize(m_points);
            m_exact_bucket_end = bucket_frame_bound(1, m_estimated_total_frames, m_points);
        }
    }

    tl::expected<void, std::string> push_chunk(const float *samples, uint32_t frames, uint8_t channels) {
        if (m_total_frames > std::numeric_limits<uint64_t>::max() - frames) {
            return tl::make_unexpected("Audio stream exceeds maximum supported frame count");
        }

        for (uint32_t f = 0; f < frames; ++f) {
            const StreamBucket frame_summary =
                summarize_frame(samples + static_cast<size_t>(f) * channels, channels);

            if (m_use_exact) {
                if (m_total_frames >= m_estimated_total_frames) {
                    m_use_exact = false;
                } else {
                    while (m_exact_idx + 1 < m_points && m_total_frames >= m_exact_bucket_end) {
                        ++m_exact_idx;
                        m_exact_bucket_end =
                            bucket_frame_bound(m_exact_idx + 1, m_estimated_total_frames, m_points);
                    }
                    merge_bucket(m_exact_buckets[m_exact_idx], frame_summary);
                }
            }

            if (m_bins.empty() || m_frames_in_current_bin == m_bin_width) {
                if (m_bins.size() == m_full_cap) {
                    if (m_bin_width > std::numeric_limits<uint64_t>::max() / 2) {
                        return tl::make_unexpected("Audio stream exceeds maximum supported frame count");
                    }
                    for (size_t i = 0; i < m_half_cap; ++i) {
                        StreamBucket merged = m_bins[2 * i];
                        merge_bucket(merged, m_bins[2 * i + 1]);
                        m_bins[i] = merged;
                    }
                    m_bins.resize(m_half_cap);
                    m_bin_width *= 2;
                }
                m_bins.emplace_back();
                m_frames_in_current_bin = 0;
            }

            merge_bucket(m_bins.back(), frame_summary);
            ++m_frames_in_current_bin;
            ++m_total_frames;
        }
        return {};
    }

    WaveformData finalize() const {
        if (m_total_frames == 0) {
            WaveformData empty;
            empty.points = m_points;
            empty.peaks.assign(m_points, {0.0f, 0.0f});
            empty.rms.assign(m_points, 0.0f);
            return empty;
        }

        if (m_use_exact && m_total_frames == m_estimated_total_frames) {
            return finalize_buckets(m_exact_buckets, m_points);
        }

        std::vector<StreamBucket> output(m_points);
        if (m_bin_width == 1) {
            for (uint32_t i = 0; i < m_points; ++i) {
                uint64_t start_frame = bucket_frame_bound(i, m_total_frames, m_points);
                uint64_t end_frame = bucket_frame_bound(i + 1, m_total_frames, m_points);
                if (end_frame <= start_frame) {
                    end_frame = std::min(start_frame + 1, m_total_frames);
                }
                for (uint64_t f = start_frame; f < end_frame && f < m_total_frames; ++f) {
                    merge_bucket(output[i], m_bins[static_cast<size_t>(f)]);
                }
            }
            return finalize_buckets(output, m_points);
        }

        std::vector<uint8_t> has_bin(m_points, 0);
        for (size_t b = 0; b < m_bins.size(); ++b) {
            const uint64_t bin_start = static_cast<uint64_t>(b) * m_bin_width;
            const uint64_t bin_end = (b + 1 < m_bins.size()) ? (bin_start + m_bin_width) : m_total_frames;
            const uint64_t mid = bin_start + (bin_end - bin_start) / 2;
            const auto [q, r] = mul_divmod_u64(mid + 1, m_points, m_total_frames);
            uint64_t raw_idx = (r == 0 && q > 0) ? (q - 1) : q;
            uint32_t out_idx = (raw_idx >= m_points) ? (m_points - 1) : static_cast<uint32_t>(raw_idx);
            merge_bucket(output[out_idx], m_bins[b]);
            has_bin[out_idx] = 1;
        }

        for (uint32_t i = 0; i < m_points; ++i) {
            if (!has_bin[i]) {
                const uint64_t start_frame = bucket_frame_bound(i, m_total_frames, m_points);
                const size_t fallback_bin =
                    static_cast<size_t>(std::min<uint64_t>(start_frame / m_bin_width, m_bins.size() - 1));
                output[i] = m_bins[fallback_bin];
            }
        }
        return finalize_buckets(output, m_points);
    }

  private:
    uint32_t m_points;
    uint64_t m_estimated_total_frames;
    size_t m_half_cap;
    size_t m_full_cap;
    bool m_use_exact;
    std::vector<StreamBucket> m_exact_buckets;
    uint32_t m_exact_idx{0};
    uint64_t m_exact_bucket_end{0};
    std::vector<StreamBucket> m_bins;
    uint64_t m_bin_width{1};
    uint64_t m_frames_in_current_bin{0};
    uint64_t m_total_frames{0};
};

// Primary flights set `is_retry = false`; distinct-path retries coalesce under `{cache_key, normalized_audio, true}`.
struct FlightKey {
    std::string cache_key;
    std::string audio_key;
    bool is_retry{false};
    bool operator==(const FlightKey &other) const noexcept = default;
};

struct FlightKeyHash {
    size_t operator()(const FlightKey &key) const noexcept {
        const size_t h1 = std::hash<std::string>{}(key.cache_key);
        const size_t h2 = std::hash<std::string>{}(key.audio_key);
        const size_t h3 = std::hash<bool>{}(key.is_retry);
        size_t seed = h1 ^ (h2 + 0x9e3779b97f4a7c15ULL + (h1 << 6U) + (h1 >> 2U));
        return seed ^ (h3 + 0x9e3779b97f4a7c15ULL + (seed << 6U) + (seed >> 2U));
    }
};

// Lock discipline: hold at most one mutex at any instant (InFlightRegistry::mutex,
// InFlightWaveform::mutex, and per-cache-key file mutexes are never nested).
struct InFlightWaveform {
    std::string audio_file_path;
    std::mutex mutex;
    std::condition_variable cv;
    bool done{false};
    bool leader_cancelled{false};
    size_t waiters{0};
    tl::expected<WaveformData, std::string> result{tl::make_unexpected(std::string(kUnexpectedAbortError))};
};

struct InFlightRegistry {
    std::mutex mutex;
    std::unordered_map<FlightKey, std::shared_ptr<InFlightWaveform>, FlightKeyHash> flights;
    std::unordered_map<std::string, std::weak_ptr<std::mutex>> cache_file_mutexes;
};

InFlightRegistry &inflight_registry() {
    static auto *registry = new InFlightRegistry();
    return *registry;
}

std::string normalize_path_key(const std::filesystem::path &path) {
    if (path.empty()) {
        return {};
    }
    std::error_code ec;
    auto canonical = std::filesystem::weakly_canonical(path, ec);
    if (!ec) {
        return canonical.lexically_normal().string();
    }
    ec.clear();
    auto abs_path = std::filesystem::absolute(path, ec);
    if (!ec) {
        return abs_path.lexically_normal().string();
    }
    return path.lexically_normal().string();
}

std::shared_ptr<std::mutex> acquire_cache_file_mutex(const std::string &cache_key) {
    auto &registry = inflight_registry();
    {
        std::lock_guard<std::mutex> lock(registry.mutex);
        if (auto it = registry.cache_file_mutexes.find(cache_key); it != registry.cache_file_mutexes.end()) {
            if (auto existing = it->second.lock()) {
                return existing;
            }
        }
    }
    // Copy key before allocation and construct outside registry.mutex to avoid unsequenced-arg leaks or self-deadlock.
    std::string key_copy = cache_key;
    auto candidate = std::shared_ptr<std::mutex>(new std::mutex(), [key = std::move(key_copy)](std::mutex *ptr) noexcept {
        delete ptr;
        try {
            auto &reg = inflight_registry();
            std::lock_guard<std::mutex> lk(reg.mutex);
            if (auto it = reg.cache_file_mutexes.find(key);
                it != reg.cache_file_mutexes.end() && it->second.expired()) {
                reg.cache_file_mutexes.erase(it);
            }
        } catch (...) {
        }
    });
    std::shared_ptr<std::mutex> winner;
    {
        std::lock_guard<std::mutex> lock(registry.mutex);
        auto [it, inserted] = registry.cache_file_mutexes.emplace(cache_key, std::weak_ptr<std::mutex>{});
        if (!inserted) {
            winner = it->second.lock();
        }
        if (!winner) {
            it->second = candidate;
            winner = candidate;
        }
    }
    return winner;
}

class FlightPublishGuard {
  public:
    FlightPublishGuard(
        InFlightRegistry &registry, const FlightKey &key, std::shared_ptr<InFlightWaveform> flight) noexcept
        : m_registry(registry), m_key(key), m_flight(std::move(flight)) {}

    FlightPublishGuard(const FlightPublishGuard &) = delete;
    FlightPublishGuard &operator=(const FlightPublishGuard &) = delete;

    void publish(tl::expected<WaveformData, std::string> result, bool leader_cancelled) {
        if (m_published) {
            return;
        }
        detach_from_registry();
        {
            std::lock_guard<std::mutex> flight_lock(m_flight->mutex);
            m_flight->result = std::move(result);
            m_flight->leader_cancelled = leader_cancelled;
            m_flight->done = true;
            m_published = true;
        }
        m_flight->cv.notify_all();
    }

    ~FlightPublishGuard() {
        if (!m_published) {
            try {
                detach_from_registry();
                {
                    std::lock_guard<std::mutex> flight_lock(m_flight->mutex);
                    // Preserve pre-initialized kUnexpectedAbortError without heap allocation.
                    m_flight->leader_cancelled = false;
                    m_flight->done = true;
                    m_published = true;
                }
                m_flight->cv.notify_all();
            } catch (...) {
            }
        }
    }

  private:
    void detach_from_registry() {
        if (m_detached) {
            return;
        }
        std::lock_guard<std::mutex> reg_lock(m_registry.mutex);
        if (auto it = m_registry.flights.find(m_key); it != m_registry.flights.end() && it->second == m_flight) {
            m_registry.flights.erase(it);
        }
        m_detached = true;
    }

    InFlightRegistry &m_registry;
    const FlightKey &m_key;
    std::shared_ptr<InFlightWaveform> m_flight;
    bool m_detached{false};
    bool m_published{false};
};

static_assert(std::is_nothrow_constructible_v<
              FlightPublishGuard,
              InFlightRegistry &,
              const FlightKey &,
              std::shared_ptr<InFlightWaveform>>);

struct WaiterCountGuard {
    size_t &count;
    explicit WaiterCountGuard(size_t &c) noexcept : count(c) { ++count; }
    ~WaiterCountGuard() { --count; }
};

WaveformData resample_if_needed(WaveformData base_data, uint32_t target_points) {
    if (target_points == WaveformService::BASE_POINTS) {
        return base_data;
    }
    return WaveformService::resample_waveform(base_data, target_points);
}

void persist_base_cache_best_effort(
    const std::filesystem::path &storage_root, const std::string &pcm_hash, const WaveformData &base_data) {
    if (auto save_res = WaveformService::save_to_cache(storage_root, pcm_hash, base_data);
        !save_res.has_value()) {
        fmt::print(
            stderr,
            "[Warning] Failed to save waveform cache for '{}': {}\n",
            pcm_hash,
            save_res.error());
    }
}

} // namespace

// ============================================================================
// Binary Cache File Format (LWAV Specification)
// ============================================================================
// Binary layout:
//   [WaveformHeader (16 bytes)]
//   [WaveformPointRecord (12 bytes) * points]
//
// Strict 1-byte packing guarantees consistent memory layout across platforms
// and compilers without unexpected structure padding.
#pragma pack(push, 1)
struct WaveformHeader {
    char magic[4];     // Magic identifier: "LWAV"
    uint32_t version;  // Format version (currently 1)
    uint32_t points;   // Number of waveform points stored (e.g., 1000)
    uint32_t reserved; // Reserved for future extensions / alignment (set to 0)
};

struct WaveformPointRecord {
    float min; // Peak negative amplitude: [-1.0f, 0.0f]
    float max; // Peak positive amplitude: [0.0f, 1.0f]
    float rms; // Root-mean-square energy: [0.0f, 1.0f]
};
#pragma pack(pop)

// Compile-time verification of binary structure sizes
static_assert(sizeof(WaveformHeader) == 16, "WaveformHeader must be 16 bytes");
static_assert(sizeof(WaveformPointRecord) == 12, "WaveformPointRecord must be 12 bytes");

std::filesystem::path WaveformService::get_cache_path(
    const std::filesystem::path &storage_root, const std::string &pcm_hash) {
    return storage_root / ".cache" / "waveforms" / (pcm_hash + ".bin");
}

WaveformData WaveformService::extract_from_pcm(
    const float *samples, uint64_t total_frames, uint8_t channels, uint32_t points) {
    WaveformData result;
    result.points = points;

    if (points == 0) {
        return result;
    }

    // Fast-path for empty or invalid input: return zero-filled data
    if (samples == nullptr || total_frames == 0 || channels == 0) {
        result.peaks.assign(points, {0.0f, 0.0f});
        result.rms.assign(points, 0.0f);
        return result;
    }

    result.peaks.resize(points);
    result.rms.resize(points);

    // Partition the total audio frames into N equal-sized buckets (time slices)
    for (uint32_t i = 0; i < points; ++i) {
        uint64_t start_frame = (static_cast<uint64_t>(i) * total_frames) / points;
        uint64_t end_frame = (static_cast<uint64_t>(i + 1) * total_frames) / points;
        if (end_frame <= start_frame) {
            end_frame = std::min(start_frame + 1, total_frames);
        }

        float min_val = 0.0f;
        float max_val = 0.0f;
        double sum_sq = 0.0;
        uint64_t count = 0;

        for (uint64_t f = start_frame; f < end_frame && f < total_frames; ++f) { // frames
            for (uint8_t c = 0; c < channels; ++c) {                             // channels
                float s = samples[f * static_cast<uint64_t>(channels) + c];
                // Filter out non-finite samples (NaN / Inf) caused by decoding errors
                if (std::isnan(s) || std::isinf(s)) {
                    continue;
                }
                s = std::clamp(s, -1.0f, 1.0f);
                min_val = std::min(min_val, s);
                max_val = std::max(max_val, s);
                sum_sq += static_cast<double>(s) * s;
                count++;
            }
        }

        // Compute RMS energy and store normalized peak range
        if (count > 0) {
            float rms_val = static_cast<float>(std::sqrt(sum_sq / count));
            result.peaks[i] = {std::clamp(min_val, -1.0f, 0.0f), std::clamp(max_val, 0.0f, 1.0f)};
            result.rms[i] = std::clamp(rms_val, 0.0f, 1.0f);
        } else {
            result.peaks[i] = {0.0f, 0.0f};
            result.rms[i] = 0.0f;
        }
    }

    return result;
}

tl::expected<WaveformData, std::string> WaveformService::extract_from_stream(
    const PcmChunkReader &reader,
    uint8_t channels,
    uint64_t estimated_total_frames,
    uint32_t points,
    const std::atomic<bool> *cancel_flag) {
    if (is_cancelled(cancel_flag)) {
        return tl::make_unexpected(kCancelledError);
    }
    if (!reader) {
        return tl::make_unexpected("PCM chunk reader cannot be empty");
    }
    if (channels == 0) {
        return tl::make_unexpected("Audio stream has 0 channels");
    }
    if (points > MAX_POINTS) {
        return tl::make_unexpected(kPointsLimitError);
    }
    if (points == 0) {
        return WaveformData{};
    }

    std::vector<float> chunk(kStreamChunkFrames * static_cast<size_t>(channels));
    StreamingWaveformAccumulator accumulator(points, estimated_total_frames);

    while (true) {
        if (is_cancelled(cancel_flag)) {
            return tl::make_unexpected(kCancelledError);
        }
        const uint32_t frames_read = reader(chunk.data(), kStreamChunkFrames);
        if (is_cancelled(cancel_flag)) {
            return tl::make_unexpected(kCancelledError);
        }
        if (frames_read == 0) {
            break;
        }
        if (frames_read > kStreamChunkFrames) {
            return tl::make_unexpected("PCM chunk reader returned more frames than requested buffer capacity");
        }
        if (auto push_res = accumulator.push_chunk(chunk.data(), frames_read, channels); !push_res.has_value()) {
            return tl::make_unexpected(push_res.error());
        }
    }

    return accumulator.finalize();
}

tl::expected<WaveformData, std::string> WaveformService::extract_from_file(
    const std::filesystem::path &filepath, uint32_t points, const std::atomic<bool> *cancel_flag) {
    if (is_cancelled(cancel_flag)) {
        return tl::make_unexpected(kCancelledError);
    }
    if (points > MAX_POINTS) {
        return tl::make_unexpected(kPointsLimitError);
    }
    if (auto access_res = check_audio_file_accessible(filepath); !access_res.has_value()) {
        return tl::make_unexpected(access_res.error());
    }

    AudioDecoder decoder;
    if (!decoder.open(filepath.string())) {
        return tl::make_unexpected("Failed to open audio file: " + filepath.string());
    }

    uint8_t channels = decoder.get_channels();
    if (channels == 0) {
        return tl::make_unexpected("Audio file has 0 channels: " + filepath.string());
    }

    auto reader = [&decoder](float *out_buffer, uint32_t max_frames) -> uint32_t {
        return decoder.read_pcm_frames(out_buffer, max_frames);
    };
    auto result = extract_from_stream(reader, channels, decoder.get_total_frames(), points, cancel_flag);
    if (!result.has_value()) {
        return result;
    }
    if (decoder.has_read_error()) {
        return tl::make_unexpected("Failed while decoding audio file: " + decoder.get_last_error());
    }
    return result;
}

tl::expected<void, std::string> WaveformService::save_to_cache(
    const std::filesystem::path &storage_root, const std::string &pcm_hash, const WaveformData &data) {
    if (auto hash_res = validate_pcm_hash(pcm_hash); !hash_res.has_value()) {
        return tl::make_unexpected(hash_res.error());
    }
    if (data.points > MAX_POINTS) {
        return tl::make_unexpected(kPointsLimitError);
    }
    if (data.points == 0 || data.peaks.size() != data.points || data.rms.size() != data.points) {
        return tl::make_unexpected(kInvalidWaveformShapeError);
    }

    auto cache_dir = storage_root / ".cache" / "waveforms";
    std::error_code ec;
    std::filesystem::create_directories(cache_dir, ec);
    if (ec) {
        return tl::make_unexpected("Failed to create waveform cache directory: " + ec.message());
    }

    auto target_file = get_cache_path(storage_root, pcm_hash);
    // Write to a temporary file first, then atomically rename to avoid partial/corrupt writes
    auto tmp_file = cache_dir / (pcm_hash + "." + UuidGenerator::generate_v4() + ".tmp");
    struct TempFileCleanupGuard {
        const std::filesystem::path &path;
        bool active{false};
        ~TempFileCleanupGuard() noexcept {
            if (active) {
                std::error_code rm_ec;
                std::filesystem::remove(path, rm_ec);
            }
        }
    } tmp_guard{tmp_file};

    {
        std::ofstream out(tmp_file, std::ios::binary | std::ios::trunc);
        if (!out.is_open()) {
            return tl::make_unexpected("Failed to open temp cache file for writing: " + tmp_file.string());
        }
        tmp_guard.active = true;

        // 1. Serialize 16-byte header
        WaveformHeader header;
        std::memcpy(header.magic, "LWAV", 4);
        header.version = 1;
        header.points = data.points;
        header.reserved = 0;

        out.write(reinterpret_cast<const char *>(&header), sizeof(header));

        // 2. Serialize continuous array of point records
        std::vector<WaveformPointRecord> records(data.points);
        for (uint32_t i = 0; i < data.points; ++i) {
            records[i].min = data.peaks[i].first;
            records[i].max = data.peaks[i].second;
            records[i].rms = data.rms[i];
        }

        out.write(
            reinterpret_cast<const char *>(records.data()),
            static_cast<std::streamsize>(records.size() * sizeof(WaveformPointRecord)));
        out.flush();

        if (!out.good()) {
            out.close();
            std::filesystem::remove(tmp_file, ec);
            return tl::make_unexpected("Failed to write waveform data to temp file: " + tmp_file.string());
        }
    }

    // Atomically move temporary cache file to final destination (serialized against corrupt-cache unlink)
    {
        auto file_mtx = acquire_cache_file_mutex(normalize_path_key(target_file));
        std::lock_guard<std::mutex> file_lock(*file_mtx);
        std::filesystem::rename(tmp_file, target_file, ec);
    }
    if (ec) {
        return tl::make_unexpected("Failed to atomically rename cache file: " + ec.message());
    }
    tmp_guard.active = false;

    return {};
}

tl::expected<WaveformData, std::string> WaveformService::load_from_cache(
    const std::filesystem::path &storage_root, const std::string &pcm_hash) {
    if (auto hash_res = validate_pcm_hash(pcm_hash); !hash_res.has_value()) {
        return tl::make_unexpected(hash_res.error());
    }

    auto cache_file = get_cache_path(storage_root, pcm_hash);
    std::error_code exists_ec;
    const bool cache_exists = std::filesystem::exists(cache_file, exists_ec);
    if (exists_ec) {
        return tl::make_unexpected("Failed to inspect cache file: " + exists_ec.message());
    }
    if (!cache_exists) {
        return tl::make_unexpected("Cache file not found: " + cache_file.string());
    }

    std::error_code ec;
    auto file_size = std::filesystem::file_size(cache_file, ec);
    if (ec) {
        return tl::make_unexpected("Failed to get cache file size: " + ec.message());
    }

    // Defensive check: ensure file is at least large enough to contain the header
    if (file_size < sizeof(WaveformHeader)) {
        return tl::make_unexpected("Corrupted cache file (file too small for header)");
    }

    std::ifstream in(cache_file, std::ios::binary);
    if (!in.is_open()) {
        return tl::make_unexpected("Failed to open cache file: " + cache_file.string());
    }

    // 1. Read and validate 16-byte header
    WaveformHeader header;
    in.read(reinterpret_cast<char *>(&header), sizeof(header));
    if (!in.good()) {
        return tl::make_unexpected("Failed to read cache header");
    }

    if (std::memcmp(header.magic, "LWAV", 4) != 0) {
        return tl::make_unexpected("Corrupted cache file (invalid magic header)");
    }

    if (header.version != 1) {
        return tl::make_unexpected(
            "Corrupted cache file (unsupported version: " + std::to_string(header.version) + ")");
    }

    if (header.points == 0) {
        return tl::make_unexpected("Corrupted cache file (zero points count)");
    }

    if (header.points > MAX_POINTS) {
        return tl::make_unexpected("Corrupted cache file (points count exceeds maximum limit)");
    }

    // Verify exact file size matches: sizeof(Header) + points * sizeof(Record)
    uintmax_t expected_size =
        sizeof(WaveformHeader) + static_cast<uintmax_t>(header.points) * sizeof(WaveformPointRecord);
    if (file_size != expected_size) {
        return tl::make_unexpected(
            "Corrupted cache file (size mismatch: expected " + std::to_string(expected_size) +
            " bytes, got " + std::to_string(file_size) + " bytes)");
    }

    // 2. Read point records payload
    std::vector<WaveformPointRecord> records(header.points);
    in.read(
        reinterpret_cast<char *>(records.data()),
        static_cast<std::streamsize>(records.size() * sizeof(WaveformPointRecord)));
    if (!in.good()) {
        return tl::make_unexpected("Failed to read waveform points data");
    }

    WaveformData data;
    data.pcm_hash = pcm_hash;
    data.points = header.points;
    data.peaks.resize(header.points);
    data.rms.resize(header.points);

    // 3. Validate numerical integrity and clamp values within safe display ranges
    for (uint32_t i = 0; i < header.points; ++i) {
        float min_val = records[i].min;
        float max_val = records[i].max;
        float rms_val = records[i].rms;

        if (std::isnan(min_val) || std::isinf(min_val) || std::isnan(max_val) || std::isinf(max_val) ||
            std::isnan(rms_val) || std::isinf(rms_val)) {
            return tl::make_unexpected(
                "Corrupted cache file (NaN/Inf values detected at point " + std::to_string(i) + ")");
        }

        if (min_val > 0.001f || max_val < -0.001f || min_val > max_val || rms_val < -0.001f ||
            rms_val > 1.001f) {
            return tl::make_unexpected(
                "Corrupted cache file (abnormal out-of-range values detected at point " +
                std::to_string(i) + ")");
        }

        data.peaks[i] = {std::clamp(min_val, -1.0f, 0.0f), std::clamp(max_val, 0.0f, 1.0f)};
        data.rms[i] = std::clamp(rms_val, 0.0f, 1.0f);
    }

    return data;
}

WaveformData WaveformService::resample_waveform(const WaveformData &source, uint32_t target_points) {
    // Return early if no resampling is needed or source/target has zero points
    if (source.points == target_points || target_points == 0 || source.points == 0) {
        WaveformData copy = source;
        copy.points = target_points;
        if (target_points == 0) {
            copy.peaks.clear();
            copy.rms.clear();
        } else if (source.points == 0) {
            copy.peaks.assign(target_points, {0.0f, 0.0f});
            copy.rms.assign(target_points, 0.0f);
        }
        return copy;
    }

    WaveformData result;
    result.pcm_hash = source.pcm_hash;
    result.points = target_points;
    result.peaks.resize(target_points);
    result.rms.resize(target_points);

    if (target_points < source.points) {
        // Downsampling: Preserve peaks (extremums) and RMS energy across source buckets
        for (uint32_t j = 0; j < target_points; ++j) {
            size_t start_idx = (static_cast<size_t>(j) * source.points) / target_points;
            size_t end_idx = (static_cast<size_t>(j + 1) * source.points) / target_points;
            if (end_idx <= start_idx) {
                end_idx = std::min(start_idx + 1, static_cast<size_t>(source.points));
            }

            float min_val = 0.0f;
            float max_val = 0.0f;
            double sum_rms_sq = 0.0;
            size_t count = 0;

            for (size_t k = start_idx; k < end_idx; ++k) {
                min_val = std::min(min_val, source.peaks[k].first);
                max_val = std::max(max_val, source.peaks[k].second);
                sum_rms_sq += static_cast<double>(source.rms[k]) * source.rms[k];
                count++;
            }

            float rms_val = (count > 0) ? static_cast<float>(std::sqrt(sum_rms_sq / count)) : 0.0f;
            result.peaks[j] = {std::clamp(min_val, -1.0f, 0.0f), std::clamp(max_val, 0.0f, 1.0f)};
            result.rms[j] = std::clamp(rms_val, 0.0f, 1.0f);
        }
    } else {
        // Upsampling: Linear interpolation between adjacent points
        for (uint32_t j = 0; j < target_points; ++j) {
            double src_pos = static_cast<double>(j) * (source.points - 1) /
                             (target_points > 1 ? target_points - 1 : 1);
            size_t idx0 = static_cast<size_t>(std::floor(src_pos));
            size_t idx1 = std::min(idx0 + 1, static_cast<size_t>(source.points - 1));
            double frac = src_pos - idx0;

            float min_val = static_cast<float>(
                (1.0 - frac) * source.peaks[idx0].first + frac * source.peaks[idx1].first);
            float max_val = static_cast<float>(
                (1.0 - frac) * source.peaks[idx0].second + frac * source.peaks[idx1].second);
            float rms_val =
                static_cast<float>((1.0 - frac) * source.rms[idx0] + frac * source.rms[idx1]);

            result.peaks[j] = {std::clamp(min_val, -1.0f, 0.0f), std::clamp(max_val, 0.0f, 1.0f)};
            result.rms[j] = std::clamp(rms_val, 0.0f, 1.0f);
        }
    }

    return result;
}

tl::expected<WaveformData, std::string> WaveformService::get_or_compute_waveform(
    const std::filesystem::path &storage_root,
    const std::string &pcm_hash,
    const std::filesystem::path &audio_file_path,
    uint32_t target_points,
    const std::atomic<bool> *cancel_flag) {
    return get_or_compute_waveform_with_extractor(
        storage_root, pcm_hash, audio_file_path, target_points, cancel_flag, &WaveformService::extract_from_file);
}

tl::expected<WaveformData, std::string> WaveformService::get_or_compute_waveform_with_extractor(
    const std::filesystem::path &storage_root,
    const std::string &pcm_hash,
    const std::filesystem::path &audio_file_path,
    uint32_t target_points,
    const std::atomic<bool> *cancel_flag,
    const BaseExtractor &extractor) {
    if (auto hash_res = validate_pcm_hash(pcm_hash); !hash_res.has_value()) {
        return tl::make_unexpected(hash_res.error());
    }
    if (!extractor) {
        return tl::make_unexpected("Waveform extractor cannot be empty");
    }
    if (target_points > MAX_POINTS) {
        return tl::make_unexpected(kPointsLimitError);
    }
    if (is_cancelled(cancel_flag)) {
        return tl::make_unexpected(kCancelledError);
    }

    const auto cache_file = get_cache_path(storage_root, pcm_hash);

    // Step 1: Lock-free fast path for valid base cache hits.
    // Self-healing deletion of corrupt files is serialized with save_to_cache renames via the per-cache mutex.
    if (auto load_res = load_from_cache(storage_root, pcm_hash);
        load_res.has_value() && load_res->points == BASE_POINTS) {
        return resample_if_needed(std::move(*load_res), target_points);
    }

    const std::string cache_key = normalize_path_key(cache_file);
    const std::string normalized_audio = normalize_path_key(audio_file_path);
    const FlightKey primary_key{cache_key, {}, false};
    auto &registry = inflight_registry();
    bool retried_distinct_path = false;

    while (true) {
        if (is_cancelled(cancel_flag)) {
            return tl::make_unexpected(kCancelledError);
        }

        FlightKey active_key;
        std::shared_ptr<InFlightWaveform> flight;
        bool is_leader = false;
        {
            std::lock_guard<std::mutex> reg_lock(registry.mutex);
            if (auto it = registry.flights.find(primary_key); it != registry.flights.end()) {
                if (retried_distinct_path && it->second->audio_file_path != normalized_audio) {
                    active_key = FlightKey{cache_key, normalized_audio, true};
                    if (auto retry_it = registry.flights.find(active_key); retry_it != registry.flights.end()) {
                        flight = retry_it->second;
                    } else {
                        flight = std::make_shared<InFlightWaveform>();
                        flight->audio_file_path = normalized_audio;
                        registry.flights.emplace(active_key, flight);
                        is_leader = true;
                    }
                } else {
                    flight = it->second;
                }
            } else {
                active_key = primary_key;
                flight = std::make_shared<InFlightWaveform>();
                flight->audio_file_path = normalized_audio;
                registry.flights.emplace(active_key, flight);
                is_leader = true;
            }
        }

        if (!is_leader) {
            tl::expected<WaveformData, std::string> shared_result =
                tl::make_unexpected(std::string(kUnexpectedAbortError));
            bool leader_cancelled = false;
            {
                std::unique_lock<std::mutex> flight_lock(flight->mutex);
                WaiterCountGuard waiter_guard(flight->waiters);
                if (cancel_flag == nullptr) {
                    flight->cv.wait(flight_lock, [&] { return flight->done; });
                } else {
                    while (!flight->done) {
                        if (is_cancelled(cancel_flag)) {
                            return tl::make_unexpected(kCancelledError);
                        }
                        flight->cv.wait_for(flight_lock, kCancelPollInterval, [&] {
                            return flight->done || is_cancelled(cancel_flag);
                        });
                    }
                    if (is_cancelled(cancel_flag)) {
                        return tl::make_unexpected(kCancelledError);
                    }
                }
                shared_result = flight->result;
                leader_cancelled = flight->leader_cancelled;
            }

            if (shared_result.has_value()) {
                return resample_if_needed(std::move(*shared_result), target_points);
            }
            if (leader_cancelled) {
                continue;
            }
            if (!retried_distinct_path && flight->audio_file_path != normalized_audio) {
                retried_distinct_path = true;
                continue;
            }
            return tl::make_unexpected(shared_result.error());
        }

        FlightPublishGuard guard(registry, active_key, std::move(flight));

        // Step 2: Double-check disk cache under per-cache-file lock and self-heal corruption without unlinking concurrent saves.
        std::optional<WaveformData> cached_base;
        {
            auto file_mtx = acquire_cache_file_mutex(cache_key);
            std::lock_guard<std::mutex> file_lock(*file_mtx);
            std::error_code exists_ec;
            if (std::filesystem::exists(cache_file, exists_ec) && !exists_ec) {
                if (auto load_res = load_from_cache(storage_root, pcm_hash);
                    load_res.has_value() && load_res->points == BASE_POINTS) {
                    cached_base = std::move(*load_res);
                } else {
                    std::string reason = load_res.has_value() ? "Mismatched points" : load_res.error();
                    fmt::print(
                        stderr,
                        "[Warning] Corrupted or invalid waveform cache detected for '{}': {}. Self-healing...\n",
                        pcm_hash,
                        reason);
                    std::error_code rm_ec;
                    std::filesystem::remove(cache_file, rm_ec);
                }
            }
        }

        if (cached_base.has_value()) {
            guard.publish(*cached_base, false);
            return resample_if_needed(std::move(*cached_base), target_points);
        }

        if (is_cancelled(cancel_flag)) {
            guard.publish(tl::make_unexpected(std::string(kCancelledError)), true);
            return tl::make_unexpected(kCancelledError);
        }

        if (auto access_res = check_audio_file_accessible(audio_file_path); !access_res.has_value()) {
            guard.publish(tl::make_unexpected(access_res.error()), false);
            return tl::make_unexpected(access_res.error());
        }

        // Step 3: Compute base waveform (1000 points) from raw audio file on cache miss.
        auto extract_res = extractor(audio_file_path, BASE_POINTS, cancel_flag);
        if (is_cancelled(cancel_flag)) {
            guard.publish(tl::make_unexpected(std::string(kCancelledError)), true);
            return tl::make_unexpected(kCancelledError);
        }
        if (!extract_res.has_value()) {
            guard.publish(tl::make_unexpected(extract_res.error()), false);
            return tl::make_unexpected(extract_res.error());
        }
        if (extract_res->points != BASE_POINTS || extract_res->peaks.size() != BASE_POINTS ||
            extract_res->rms.size() != BASE_POINTS) {
            guard.publish(tl::make_unexpected(std::string(kInvalidWaveformShapeError)), false);
            return tl::make_unexpected(kInvalidWaveformShapeError);
        }

        WaveformData base_data = std::move(*extract_res);
        base_data.pcm_hash = pcm_hash;

        persist_base_cache_best_effort(storage_root, pcm_hash, base_data);
        guard.publish(base_data, false);
        return resample_if_needed(std::move(base_data), target_points);
    }
}

size_t WaveformService::inflight_waiter_count_for_test(
    const std::filesystem::path &storage_root,
    const std::string &pcm_hash,
    const std::filesystem::path &audio_file_path) {
    const FlightKey key{
        normalize_path_key(get_cache_path(storage_root, pcm_hash)),
        normalize_path_key(audio_file_path),
        !audio_file_path.empty()};
    auto &registry = inflight_registry();
    std::shared_ptr<InFlightWaveform> flight;
    {
        std::lock_guard<std::mutex> reg_lock(registry.mutex);
        auto it = registry.flights.find(key);
        if (it == registry.flights.end()) {
            return 0;
        }
        flight = it->second;
    }
    std::lock_guard<std::mutex> flight_lock(flight->mutex);
    return flight->waiters;
}

} // namespace lyra
