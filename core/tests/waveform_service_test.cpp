/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "services/audio_decoder.h"
#include "services/waveform_service.h"

#include <algorithm>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <future>
#include <iostream>
#include <limits>
#include <mutex>
#include <stdexcept>
#include <system_error>
#include <thread>
#include <vector>

#if defined(__GLIBC__) && (__GLIBC__ > 2 || (__GLIBC__ == 2 && __GLIBC_MINOR__ >= 33))
#define LYRA_HAS_MALLINFO2 1
#include <malloc.h>
#endif
#ifdef __unix__
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace lyra {
struct WaveformServiceTestAccess {
    static tl::expected<WaveformData, std::string> get_or_compute_with_extractor(
        const std::filesystem::path &storage_root,
        const std::string &pcm_hash,
        const std::filesystem::path &audio_file_path,
        uint32_t target_points,
        const std::atomic<bool> *cancel_flag,
        const WaveformService::BaseExtractor &extractor) {
        return WaveformService::get_or_compute_waveform_with_extractor(
            storage_root, pcm_hash, audio_file_path, target_points, cancel_flag, extractor);
    }

    static size_t inflight_waiter_count(
        const std::filesystem::path &storage_root,
        const std::string &pcm_hash,
        const std::filesystem::path &audio_file_path = {}) {
        return WaveformService::inflight_waiter_count_for_test(storage_root, pcm_hash, audio_file_path);
    }
};
} // namespace lyra

using namespace lyra;

static bool generate_test_audio(const std::string &path, double duration = 1.0) {
    std::string cmd = "ffmpeg -y -v error -f lavfi -i 'sine=frequency=440:duration=" +
                      std::to_string(duration) + "' -c:a pcm_s16le " + path;
    int ret = std::system(cmd.c_str());
    return (ret == 0 && std::filesystem::exists(path));
}

static WaveformData make_constant_waveform(float amplitude, uint32_t points = WaveformService::BASE_POINTS) {
    WaveformData wf;
    wf.points = points;
    wf.peaks.assign(points, {-amplitude, amplitude});
    wf.rms.assign(points, amplitude);
    return wf;
}

static bool wait_for_waiters(
    const std::filesystem::path &storage_root,
    const std::string &pcm_hash,
    size_t expected,
    std::chrono::milliseconds timeout = std::chrono::milliseconds(2000)) {
    const auto deadline = std::chrono::steady_clock::now() + timeout;
    while (std::chrono::steady_clock::now() < deadline) {
        if (WaveformServiceTestAccess::inflight_waiter_count(storage_root, pcm_hash) >= expected) {
            return true;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
    return WaveformServiceTestAccess::inflight_waiter_count(storage_root, pcm_hash) >= expected;
}

static void assert_waveforms_match(const WaveformData &actual, const WaveformData &expected, float rms_eps = 1e-5f) {
    assert(actual.points == expected.points);
    assert(actual.peaks.size() == expected.peaks.size());
    assert(actual.rms.size() == expected.rms.size());
    for (uint32_t i = 0; i < expected.points; ++i) {
        assert(actual.peaks[i].first == expected.peaks[i].first);
        assert(actual.peaks[i].second == expected.peaks[i].second);
        assert(std::abs(actual.rms[i] - expected.rms[i]) <= rms_eps);
    }
}

#ifdef LYRA_HAS_MALLINFO2
static size_t current_allocated_heap_bytes() {
    const struct mallinfo2 mi = mallinfo2();
    return mi.uordblks + mi.hblkhd;
}
#endif

int main(int argc, char *argv[]) {
    std::cout << "[WaveformService Test] Starting comprehensive unit tests...\n";

    std::string base_dir = (argc > 1) ? argv[1] : ".";
    std::filesystem::path storage_root = std::filesystem::path(base_dir) / "test_waveform_storage";
    std::filesystem::create_directories(storage_root);

    std::string test_wav = (storage_root / "test_sine.wav").string();
    assert(generate_test_audio(test_wav, 1.0));

    // 1. Synthetic sine wave (440Hz, min ~ -1.0, max ~ 1.0, RMS ~ 0.707)
    {
        constexpr uint32_t sample_rate = 44100;
        constexpr uint64_t total_frames = 44100; // 1 second
        std::vector<float> sine_samples(total_frames);
        for (uint64_t t = 0; t < total_frames; ++t) {
            sine_samples[t] = static_cast<float>(std::sin(2.0 * M_PI * 440.0 * t / sample_rate));
        }

        auto wf = WaveformService::extract_from_pcm(sine_samples.data(), total_frames, 1, 100);
        assert(wf.points == 100);
        assert(wf.peaks.size() == 100);
        assert(wf.rms.size() == 100);

        for (uint32_t i = 0; i < 100; ++i) {
            assert(wf.peaks[i].first <= -0.90f);
            assert(wf.peaks[i].second >= 0.90f);
            assert(std::abs(wf.rms[i] - 0.7071f) < 0.05f);
        }
        std::cout << "  ✓ 1. Synthetic sine wave extraction passed.\n";
    }

    // 2. Silence (0.0) and DC offset
    {
        constexpr uint64_t total_frames = 1000;

        // Silence
        std::vector<float> silence(total_frames, 0.0f);
        auto wf_silence = WaveformService::extract_from_pcm(silence.data(), total_frames, 1, 10);
        for (uint32_t i = 0; i < 10; ++i) {
            assert(wf_silence.peaks[i].first == 0.0f);
            assert(wf_silence.peaks[i].second == 0.0f);
            assert(wf_silence.rms[i] == 0.0f);
        }

        // Positive DC offset (+0.5)
        std::vector<float> dc_pos(total_frames, 0.5f);
        auto wf_dc_pos = WaveformService::extract_from_pcm(dc_pos.data(), total_frames, 1, 10);
        for (uint32_t i = 0; i < 10; ++i) {
            assert(wf_dc_pos.peaks[i].first == 0.0f);
            assert(std::abs(wf_dc_pos.peaks[i].second - 0.5f) < 1e-5f);
            assert(std::abs(wf_dc_pos.rms[i] - 0.5f) < 1e-5f);
        }

        // Negative DC offset (-0.5)
        std::vector<float> dc_neg(total_frames, -0.5f);
        auto wf_dc_neg = WaveformService::extract_from_pcm(dc_neg.data(), total_frames, 1, 10);
        for (uint32_t i = 0; i < 10; ++i) {
            assert(std::abs(wf_dc_neg.peaks[i].first - (-0.5f)) < 1e-5f);
            assert(wf_dc_neg.peaks[i].second == 0.0f);
            assert(std::abs(wf_dc_neg.rms[i] - 0.5f) < 1e-5f);
        }
        std::cout << "  ✓ 2. Silence and DC offset tests passed.\n";
    }

    // 3. Left/right stereo channel peak preservation
    {
        constexpr uint64_t total_frames = 1000;
        std::vector<float> stereo(total_frames * 2);
        for (uint64_t f = 0; f < total_frames; ++f) {
            stereo[f * 2 + 0] = 0.8f;  // Left: +0.8
            stereo[f * 2 + 1] = -0.7f; // Right: -0.7
        }

        auto wf_stereo = WaveformService::extract_from_pcm(stereo.data(), total_frames, 2, 20);
        for (uint32_t i = 0; i < 20; ++i) {
            assert(std::abs(wf_stereo.peaks[i].first - (-0.7f)) < 1e-5f);
            assert(std::abs(wf_stereo.peaks[i].second - 0.8f) < 1e-5f);
            // RMS of {0.8, -0.7} = sqrt((0.64 + 0.49)/2) = sqrt(0.565) ≈ 0.75166
            assert(std::abs(wf_stereo.rms[i] - 0.75166f) < 1e-3f);
        }
        std::cout << "  ✓ 3. Stereo channel peak preservation passed.\n";
    }

    // 4. Downsampling peak preservation
    {
        WaveformData src;
        src.pcm_hash = "test-downsample";
        src.points = 1000;
        src.peaks.assign(1000, {-0.1f, 0.1f});
        src.rms.assign(1000, 0.05f);

        // Inject sharp spike at index 450
        src.peaks[450] = {-0.98f, 0.92f};
        src.rms[450] = 0.85f;

        // Downsample to 300 points
        auto res300 = WaveformService::resample_waveform(src, 300);
        assert(res300.points == 300);
        uint32_t spike_idx_300 = 450 * 300 / 1000; // 135
        assert(res300.peaks[spike_idx_300].first <= -0.98f);
        assert(res300.peaks[spike_idx_300].second >= 0.92f);

        // Downsample to 100 points
        auto res100 = WaveformService::resample_waveform(src, 100);
        assert(res100.points == 100);
        uint32_t spike_idx_100 = 450 * 100 / 1000; // 45
        assert(res100.peaks[spike_idx_100].first <= -0.98f);
        assert(res100.peaks[spike_idx_100].second >= 0.92f);

        std::cout << "  ✓ 4. Downsampling peak preservation passed.\n";
    }

    // 5. Cache save and binary header / size validation
    {
        WaveformData sample_data;
        sample_data.pcm_hash = "pcm-cache-test-1";
        sample_data.points = 1000;
        sample_data.peaks.resize(1000);
        sample_data.rms.resize(1000);
        for (uint32_t i = 0; i < 1000; ++i) {
            sample_data.peaks[i] = {-static_cast<float>(i) / 1000.0f, static_cast<float>(i) / 1000.0f};
            sample_data.rms[i] = static_cast<float>(i) / 1000.0f;
        }

        auto save_res = WaveformService::save_to_cache(storage_root, sample_data.pcm_hash, sample_data);
        assert(save_res.has_value());

        auto cache_path = WaveformService::get_cache_path(storage_root, sample_data.pcm_hash);
        assert(std::filesystem::exists(cache_path));

        uintmax_t expected_size = 16 + 1000 * 12; // 12016 bytes
        assert(std::filesystem::file_size(cache_path) == expected_size);

        std::ifstream in(cache_path, std::ios::binary);
        char magic[4];
        uint32_t version = 0, points = 0, reserved = 0;
        in.read(magic, 4);
        in.read(reinterpret_cast<char *>(&version), 4);
        in.read(reinterpret_cast<char *>(&points), 4);
        in.read(reinterpret_cast<char *>(&reserved), 4);

        assert(std::memcmp(magic, "LWAV", 4) == 0);
        assert(version == 1);
        assert(points == 1000);
        assert(reserved == 0);

        std::cout << "  ✓ 5. Binary cache format and size validation passed.\n";
    }

    // 6. Cache hit read consistency
    {
        auto load_res = WaveformService::load_from_cache(storage_root, "pcm-cache-test-1");
        assert(load_res.has_value());
        const auto &loaded = load_res.value();
        assert(loaded.pcm_hash == "pcm-cache-test-1");
        assert(loaded.points == 1000);
        assert(loaded.peaks.size() == 1000);
        assert(loaded.rms.size() == 1000);

        for (uint32_t i = 0; i < 1000; ++i) {
            float expected_val = static_cast<float>(i) / 1000.0f;
            assert(std::abs(loaded.peaks[i].first - (-expected_val)) < 1e-5f);
            assert(std::abs(loaded.peaks[i].second - expected_val) < 1e-5f);
            assert(std::abs(loaded.rms[i] - expected_val) < 1e-5f);
        }
        std::cout << "  ✓ 6. Cache read consistency passed.\n";
    }

    // 7. Corrupted cache self-healing tests
    {
        // 7a. Corrupt magic
        std::string pcm_corrupt_magic = "pcm-corrupt-magic";
        auto bad_magic_file = WaveformService::get_cache_path(storage_root, pcm_corrupt_magic);
        std::filesystem::create_directories(bad_magic_file.parent_path());
        {
            std::ofstream out(bad_magic_file, std::ios::binary);
            out.write("XXXX", 4);
            uint32_t v = 1, p = 1000, r = 0;
            out.write(reinterpret_cast<char *>(&v), 4);
            out.write(reinterpret_cast<char *>(&p), 4);
            out.write(reinterpret_cast<char *>(&r), 4);
            std::vector<float> dummy(3000, 0.0f);
            out.write(reinterpret_cast<char *>(dummy.data()), dummy.size() * sizeof(float));
        }

        auto healed_res_1 = WaveformService::get_or_compute_waveform(
            storage_root, pcm_corrupt_magic, test_wav, 300);
        assert(healed_res_1.has_value());
        assert(healed_res_1->points == 300);
        // Verify cache file was self-healed to valid LWAV format
        auto reload_1 = WaveformService::load_from_cache(storage_root, pcm_corrupt_magic);
        assert(reload_1.has_value());
        assert(reload_1->points == 1000);

        // 7b. Truncated file
        std::string pcm_corrupt_trunc = "pcm-corrupt-trunc";
        auto bad_trunc_file = WaveformService::get_cache_path(storage_root, pcm_corrupt_trunc);
        {
            std::ofstream out(bad_trunc_file, std::ios::binary);
            out.write("LWAV", 4);
            uint32_t v = 1, p = 1000, r = 0;
            out.write(reinterpret_cast<char *>(&v), 4);
            out.write(reinterpret_cast<char *>(&p), 4);
            out.write(reinterpret_cast<char *>(&r), 4);
            // Write only 10 floats instead of 3000
            std::vector<float> dummy(10, 0.0f);
            out.write(reinterpret_cast<char *>(dummy.data()), dummy.size() * sizeof(float));
        }

        auto healed_res_2 = WaveformService::get_or_compute_waveform(
            storage_root, pcm_corrupt_trunc, test_wav, 300);
        assert(healed_res_2.has_value());
        assert(healed_res_2->points == 300);
        auto reload_2 = WaveformService::load_from_cache(storage_root, pcm_corrupt_trunc);
        assert(reload_2.has_value());
        assert(reload_2->points == 1000);

        // 7c. NaN corruption
        std::string pcm_corrupt_nan = "pcm-corrupt-nan";
        auto bad_nan_file = WaveformService::get_cache_path(storage_root, pcm_corrupt_nan);
        {
            std::ofstream out(bad_nan_file, std::ios::binary);
            out.write("LWAV", 4);
            uint32_t v = 1, p = 1000, r = 0;
            out.write(reinterpret_cast<char *>(&v), 4);
            out.write(reinterpret_cast<char *>(&p), 4);
            out.write(reinterpret_cast<char *>(&r), 4);
            std::vector<float> dummy(3000, 0.0f);
            dummy[10] = std::nanf("");
            out.write(reinterpret_cast<char *>(dummy.data()), dummy.size() * sizeof(float));
        }

        auto healed_res_3 = WaveformService::get_or_compute_waveform(
            storage_root, pcm_corrupt_nan, test_wav, 300);
        assert(healed_res_3.has_value());
        assert(healed_res_3->points == 300);
        auto reload_3 = WaveformService::load_from_cache(storage_root, pcm_corrupt_nan);
        assert(reload_3.has_value());
        assert(reload_3->points == 1000);

        std::cout << "  ✓ 7. Self-healing on corrupted cache passed.\n";
    }

    // 8. Multi-threaded concurrent read/write test
    {
        constexpr int num_threads = 8;
        constexpr int iterations = 10;
        std::vector<std::thread> workers;
        std::string concurrent_hash = "pcm-concurrent-test";

        for (int t = 0; t < num_threads; ++t) {
            workers.emplace_back([&, t]() {
                for (int it = 0; it < iterations; ++it) {
                    auto wf = WaveformService::get_or_compute_waveform(
                        storage_root, concurrent_hash, test_wav, 300 + (t * 10));
                    assert(wf.has_value());
                    assert(wf->points == static_cast<uint32_t>(300 + (t * 10)));
                }
            });
        }

        for (auto &w : workers) {
            w.join();
        }
        std::cout << "  ✓ 8. Multi-threaded concurrency passed.\n";
    }

    // 9. save_to_cache rename failure preserves real rename error and cleans temp file
    {
        const std::string fail_hash = "pcm-rename-fail-dir";
        const auto target_dir = WaveformService::get_cache_path(storage_root, fail_hash);
        std::filesystem::create_directories(target_dir);
        {
            std::ofstream blocker(target_dir / "blocker", std::ios::binary);
            blocker << "block";
        }

        WaveformData sample_data;
        sample_data.pcm_hash = fail_hash;
        sample_data.points = 10;
        sample_data.peaks.assign(10, {-0.5f, 0.5f});
        sample_data.rms.assign(10, 0.25f);

        auto save_res = WaveformService::save_to_cache(storage_root, fail_hash, sample_data);
        assert(!save_res.has_value());
        assert(save_res.error().find("Failed to atomically rename cache file:") != std::string::npos);
        assert(save_res.error().find(": " + std::error_code().message()) == std::string::npos);

        const auto cache_dir = target_dir.parent_path();
        for (const auto &entry : std::filesystem::directory_iterator(cache_dir)) {
            assert(entry.path().extension() != ".tmp");
        }

        std::filesystem::remove_all(target_dir);
        std::cout << "  ✓ 9. save_to_cache rename error preservation passed.\n";
    }

    // 10. Streaming exact parity with extract_from_pcm (multi-chunk, non-uniform reads, NaN/Inf, clamping, short/empty streams)
    {
        constexpr uint8_t channels = 2;
        constexpr uint64_t total_frames = 50003; // Prime length across multiple chunks
        std::vector<float> pcm(total_frames * channels);
        for (uint64_t f = 0; f < total_frames; ++f) {
            pcm[f * 2 + 0] = static_cast<float>(0.6 * std::sin(2.0 * M_PI * 137.0 * f / 44100.0));
            pcm[f * 2 + 1] = static_cast<float>(0.4 * std::cos(2.0 * M_PI * 521.0 * f / 44100.0));
        }
        // Inject non-finite and out-of-range samples
        pcm[100 * 2 + 0] = std::numeric_limits<float>::quiet_NaN();
        pcm[100 * 2 + 1] = std::numeric_limits<float>::infinity();
        pcm[101 * 2 + 0] = -std::numeric_limits<float>::infinity();
        pcm[16383 * 2 + 0] = 1.85f;
        pcm[16384 * 2 + 1] = -2.40f;

        const std::vector<uint32_t> chunk_pattern = {777, 16384, 3001, 1, 9999};
        uint64_t cursor = 0;
        size_t pattern_idx = 0;
        auto reader = [&](float *out, uint32_t max_frames) -> uint32_t {
            if (cursor >= total_frames) return 0;
            uint32_t want = std::min(max_frames, chunk_pattern[pattern_idx++ % chunk_pattern.size()]);
            uint32_t count = static_cast<uint32_t>(std::min<uint64_t>(want, total_frames - cursor));
            std::memcpy(out, pcm.data() + cursor * channels, count * channels * sizeof(float));
            cursor += count;
            return count;
        };

        auto expected = WaveformService::extract_from_pcm(pcm.data(), total_frames, channels, 333);
        auto streamed = WaveformService::extract_from_stream(reader, channels, total_frames, 333);
        assert(streamed.has_value());
        assert_waveforms_match(*streamed, expected);

        // Short stream with total_frames < points (3 frames -> 10 points)
        const std::vector<float> tiny = {0.2f, -0.3f, 0.9f, -0.1f, -0.8f, 0.4f};
        uint64_t tiny_cursor = 0;
        auto tiny_reader = [&](float *out, uint32_t max_frames) -> uint32_t {
            uint64_t avail = 3 - tiny_cursor;
            if (avail == 0) return 0;
            uint32_t count = static_cast<uint32_t>(std::min<uint64_t>(max_frames, avail));
            std::memcpy(out, tiny.data() + tiny_cursor * 2, count * 2 * sizeof(float));
            tiny_cursor += count;
            return count;
        };
        auto tiny_expected = WaveformService::extract_from_pcm(tiny.data(), 3, 2, 10);
        auto tiny_streamed = WaveformService::extract_from_stream(tiny_reader, 2, 0, 10);
        assert(tiny_streamed.has_value());
        assert_waveforms_match(*tiny_streamed, tiny_expected);

        // Empty stream (0 frames) -> zero-filled output
        auto empty_streamed = WaveformService::extract_from_stream(
            [](float *, uint32_t) -> uint32_t { return 0; }, 2, 0, 16);
        assert(empty_streamed.has_value());
        assert(empty_streamed->points == 16);
        for (uint32_t i = 0; i < 16; ++i) {
            assert(empty_streamed->peaks[i].first == 0.0f);
            assert(empty_streamed->peaks[i].second == 0.0f);
            assert(empty_streamed->rms[i] == 0.0f);
        }

        // All non-finite stream -> zero-filled output
        bool emitted_nan = false;
        auto nan_streamed = WaveformService::extract_from_stream(
            [&](float *out, uint32_t max_frames) -> uint32_t {
                if (emitted_nan) return 0;
                emitted_nan = true;
                uint32_t n = std::min<uint32_t>(max_frames, 512);
                for (uint32_t i = 0; i < n; ++i) {
                    out[i] = (i % 2 == 0) ? std::numeric_limits<float>::quiet_NaN()
                                          : std::numeric_limits<float>::infinity();
                }
                return n;
            },
            1,
            512,
            12);
        assert(nan_streamed.has_value());
        for (uint32_t i = 0; i < 12; ++i) {
            assert(nan_streamed->peaks[i].first == 0.0f);
            assert(nan_streamed->peaks[i].second == 0.0f);
            assert(nan_streamed->rms[i] == 0.0f);
        }

        std::cout << "  ✓ 10. Streaming exact parity with extract_from_pcm passed.\n";
    }

    // 11. Streaming compactor handles unknown (0), under-estimated, and over-estimated total_frames without tail collapse or zeroing
    {
        constexpr uint64_t total_frames = 120000;
        constexpr uint64_t spike_frame = 90000; // 75% position -> bucket 150 of 200
        constexpr uint32_t points = 200;

        for (uint64_t estimate : {uint64_t{0}, total_frames / 4, total_frames * 4}) {
            uint64_t cursor = 0;
            auto reader = [&](float *out, uint32_t max_frames) -> uint32_t {
                if (cursor >= total_frames) return 0;
                uint32_t count = static_cast<uint32_t>(std::min<uint64_t>(max_frames, total_frames - cursor));
                for (uint32_t i = 0; i < count; ++i) {
                    uint64_t f = cursor + i;
                    if (f == spike_frame) {
                        out[i * 2 + 0] = 0.94f;
                        out[i * 2 + 1] = -0.97f;
                    } else {
                        out[i * 2 + 0] = 0.1f;
                        out[i * 2 + 1] = -0.1f;
                    }
                }
                cursor += count;
                return count;
            };

            auto res = WaveformService::extract_from_stream(reader, 2, estimate, points);
            assert(res.has_value());
            assert(res->points == points);

            float min_near_spike = 0.0f;
            float max_near_spike = 0.0f;
            for (uint32_t b = 149; b <= 151; ++b) {
                min_near_spike = std::min(min_near_spike, res->peaks[b].first);
                max_near_spike = std::max(max_near_spike, res->peaks[b].second);
            }
            assert(min_near_spike <= -0.97f + 1e-6f);
            assert(max_near_spike >= 0.94f - 1e-6f);

            // Spike must not be shoved into the final bucket
            assert(res->peaks[points - 1].second < 0.2f);
            assert(res->peaks[points - 1].first > -0.2f);
            // Tail region must remain populated near baseline 0.1f (no dead zeros on over-estimate)
            assert(std::abs(res->rms[points - 1] - 0.1f) < 0.01f);
            assert(std::abs(res->rms[180] - 0.1f) < 0.01f);
        }

        std::cout << "  ✓ 11. Streaming unknown/inaccurate frame estimate compaction passed.\n";
    }

    // 12. extract_from_file matches full-decoded extract_from_pcm on real WAV audio
    {
        AudioDecoder decoder;
        const bool opened = decoder.open(test_wav);
        assert(opened);
        uint8_t channels = decoder.get_channels();
        std::vector<float> full_pcm;
        std::vector<float> buf(4096 * channels);
        while (true) {
            uint32_t n = decoder.read_pcm_frames(buf.data(), 4096);
            if (n == 0) break;
            full_pcm.insert(full_pcm.end(), buf.begin(), buf.begin() + n * channels);
        }
        auto expected = WaveformService::extract_from_pcm(full_pcm.data(), full_pcm.size() / channels, channels, 300);
        auto streamed = WaveformService::extract_from_file(test_wav, 300);
        assert(streamed.has_value());
        assert_waveforms_match(*streamed, expected);

        std::cout << "  ✓ 12. extract_from_file WAV parity passed.\n";
    }

    // 13. Streaming maintains bounded constant heap memory over a 128 MiB stereo PCM stream
    {
        constexpr uint64_t total_frames = 16ULL * 1024ULL * 1024ULL; // 16M stereo float32 frames = 128 MiB raw PCM
        for (uint64_t estimate : {uint64_t{0}, total_frames}) {
            uint64_t cursor = 0;
            uint32_t chunks = 0;
#ifdef LYRA_HAS_MALLINFO2
            const size_t baseline_bytes = current_allocated_heap_bytes();
            size_t peak_delta_bytes = 0;
#endif
            auto reader = [&](float *out, uint32_t max_frames) -> uint32_t {
                if (cursor >= total_frames) return 0;
                uint32_t count = static_cast<uint32_t>(std::min<uint64_t>(max_frames, total_frames - cursor));
                std::fill_n(out, static_cast<size_t>(count) * 2, 0.25f);
                cursor += count;
#ifdef LYRA_HAS_MALLINFO2
                if ((chunks++ & 63U) == 0) {
                    const size_t now = current_allocated_heap_bytes();
                    if (now > baseline_bytes) {
                        peak_delta_bytes = std::max(peak_delta_bytes, now - baseline_bytes);
                    }
                }
#else
                (void)chunks;
#endif
                return count;
            };

            auto res = WaveformService::extract_from_stream(reader, 2, estimate, WaveformService::BASE_POINTS);
            assert(res.has_value());
            assert(res->points == WaveformService::BASE_POINTS);
            assert(std::abs(res->peaks[0].second - 0.25f) < 1e-5f);
            assert(std::abs(res->rms[WaveformService::BASE_POINTS - 1] - 0.25f) < 1e-5f);
#ifdef LYRA_HAS_MALLINFO2
            constexpr size_t kMaxAllowedDeltaBytes = 4ULL * 1024ULL * 1024ULL;
            assert(peak_delta_bytes < kMaxAllowedDeltaBytes);
#endif
        }

#ifdef LYRA_HAS_MALLINFO2
        std::cout << "  ✓ 13. Constant-memory streaming bound (128 MiB raw PCM) passed.\n";
#else
        std::cout << "  ✓ 13. Streaming 128 MiB raw PCM passed (heap delta check skipped: mallinfo2 unavailable).\n";
#endif
    }

    // 14. Streaming boundary defense checks
    {
        auto no_reader = WaveformService::extract_from_stream(WaveformService::PcmChunkReader{}, 2, 100, 10);
        assert(!no_reader.has_value());
        assert(no_reader.error() == "PCM chunk reader cannot be empty");

        auto zero_ch = WaveformService::extract_from_stream(
            [](float *, uint32_t) -> uint32_t { return 0; }, 0, 100, 10);
        assert(!zero_ch.has_value());
        assert(zero_ch.error() == "Audio stream has 0 channels");

        auto overflow_read = WaveformService::extract_from_stream(
            [](float *, uint32_t max_frames) -> uint32_t { return max_frames + 1; }, 2, 100, 10);
        assert(!overflow_read.has_value());
        assert(overflow_read.error() == "PCM chunk reader returned more frames than requested buffer capacity");

        auto too_many_pts = WaveformService::extract_from_stream(
            [](float *, uint32_t) -> uint32_t { return 0; }, 2, 100, WaveformService::MAX_POINTS + 1);
        assert(!too_many_pts.has_value());
        assert(too_many_pts.error() == "Requested waveform points exceed maximum limit");

        int calls_on_zero_points = 0;
        auto zero_pts = WaveformService::extract_from_stream(
            [&](float *, uint32_t) -> uint32_t {
                ++calls_on_zero_points;
                return 0;
            },
            2,
            1000,
            0);
        assert(zero_pts.has_value());
        assert(zero_pts->points == 0);
        assert(zero_pts->peaks.empty());
        assert(zero_pts->rms.empty());
        assert(calls_on_zero_points == 0);

        std::cout << "  ✓ 14. Streaming boundary defense checks passed.\n";
    }

    // 15. Cancellation flag for extract_from_stream and extract_from_file
    {
        std::atomic<bool> pre_cancel{true};
        int pre_calls = 0;
        auto pre_res = WaveformService::extract_from_stream(
            [&](float *, uint32_t) -> uint32_t {
                ++pre_calls;
                return 128;
            },
            2,
            10000,
            100,
            &pre_cancel);
        assert(!pre_res.has_value());
        assert(pre_res.error() == WaveformService::kCancelledError);
        assert(pre_calls == 0);

        std::atomic<bool> mid_cancel{false};
        int mid_calls = 0;
        auto mid_res = WaveformService::extract_from_stream(
            [&](float *out, uint32_t max_frames) -> uint32_t {
                ++mid_calls;
                std::fill_n(out, static_cast<size_t>(max_frames) * 2, 0.3f);
                if (mid_calls == 3) {
                    mid_cancel.store(true, std::memory_order_release);
                }
                return max_frames;
            },
            2,
            0,
            100,
            &mid_cancel);
        assert(!mid_res.has_value());
        assert(mid_res.error() == WaveformService::kCancelledError);
        assert(mid_calls == 3);

        auto file_pre_res = WaveformService::extract_from_file(test_wav, 100, &pre_cancel);
        assert(!file_pre_res.has_value());
        assert(file_pre_res.error() == WaveformService::kCancelledError);

        std::cout << "  ✓ 15. Stream and file cancellation flag tests passed.\n";
    }

    // 16. Single-flight deduplication (coalescing same key, path normalization, parallelism across distinct keys)
    {
        const std::string sf_hash = "pcm-singleflight-coalesce";
        std::atomic<int> extract_calls{0};
        std::mutex gate_mtx;
        std::condition_variable gate_cv;
        bool leader_started = false;
        bool release_leader = false;

        auto extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            ++extract_calls;
            {
                std::lock_guard<std::mutex> lk(gate_mtx);
                leader_started = true;
            }
            gate_cv.notify_all();
            {
                std::unique_lock<std::mutex> lk(gate_mtx);
                gate_cv.wait(lk, [&] { return release_leader; });
            }
            return make_constant_waveform(0.6f, pts);
        };

        constexpr size_t num_threads = 8;
        std::vector<std::future<tl::expected<WaveformData, std::string>>> futures;
        for (size_t t = 0; t < num_threads; ++t) {
            futures.push_back(std::async(std::launch::async, [&, t]() {
                std::filesystem::path root_variant = (t % 2 == 0) ? storage_root : (storage_root / "." / "sub" / "..");
                return WaveformServiceTestAccess::get_or_compute_with_extractor(
                    root_variant, sf_hash, test_wav, static_cast<uint32_t>(300 + t * 10), nullptr, extractor);
            }));
        }

        {
            std::unique_lock<std::mutex> lk(gate_mtx);
            const bool started_ok = gate_cv.wait_for(lk, std::chrono::seconds(2), [&] { return leader_started; });
            assert(started_ok);
        }
        const bool waiters_ok = wait_for_waiters(storage_root, sf_hash, num_threads - 1);
        assert(waiters_ok);
        {
            std::lock_guard<std::mutex> lk(gate_mtx);
            release_leader = true;
        }
        gate_cv.notify_all();

        for (size_t t = 0; t < num_threads; ++t) {
            auto res = futures[t].get();
            assert(res.has_value());
            assert(res->points == static_cast<uint32_t>(300 + t * 10));
            assert(std::abs(res->peaks[0].second - 0.6f) < 1e-5f);
        }
        assert(extract_calls.load() == 1);

        // Distinct keys (and distinct storage roots with the same hash) must run concurrently
        const auto second_root = std::filesystem::path(base_dir) / "test_waveform_storage_second";
        std::filesystem::create_directories(second_root);
        auto assert_parallel_pair = [&](const std::filesystem::path &root_a,
                                        const std::string &hash_a,
                                        const std::filesystem::path &root_b,
                                        const std::string &hash_b) {
            std::mutex mtx;
            std::condition_variable cv;
            int active = 0;
            int max_active = 0;
            bool timed_out = false;
            auto barrier_extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *)
                -> tl::expected<WaveformData, std::string> {
                std::unique_lock<std::mutex> lk(mtx);
                ++active;
                max_active = std::max(max_active, active);
                if (active == 2) {
                    cv.notify_all();
                } else if (!cv.wait_for(lk, std::chrono::seconds(2), [&] { return max_active == 2; })) {
                    timed_out = true;
                }
                --active;
                return make_constant_waveform(0.4f, pts);
            };
            auto fa = std::async(std::launch::async, [&]() {
                return WaveformServiceTestAccess::get_or_compute_with_extractor(
                    root_a, hash_a, test_wav, 300, nullptr, barrier_extractor);
            });
            auto fb = std::async(std::launch::async, [&]() {
                return WaveformServiceTestAccess::get_or_compute_with_extractor(
                    root_b, hash_b, test_wav, 300, nullptr, barrier_extractor);
            });
            const auto ra = fa.get();
            const auto rb = fb.get();
            assert(ra.has_value());
            assert(rb.has_value());
            assert(max_active == 2);
            assert(!timed_out);
        };
        assert_parallel_pair(storage_root, "pcm-parallel-a", storage_root, "pcm-parallel-b");
        assert_parallel_pair(storage_root, "pcm-same-hash-diff-root", second_root, "pcm-same-hash-diff-root");
        std::filesystem::remove_all(second_root);

        std::cout << "  ✓ 16. Single-flight deduplication and parallelism passed.\n";
    }

    // 17. Single-flight cancellation semantics (solo leader, follower-only, leader failover to follower)
    {
        // 17a. Solo leader cancellation writes no cache and allows subsequent retry
        const std::string solo_hash = "pcm-sf-cancel-solo";
        std::atomic<bool> cancel_solo{false};
        std::atomic<int> solo_calls{0};
        auto solo_extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *flag)
            -> tl::expected<WaveformData, std::string> {
            int call = ++solo_calls;
            if (call == 1) {
                cancel_solo.store(true, std::memory_order_release);
                if (flag && flag->load(std::memory_order_acquire)) {
                    return tl::make_unexpected(WaveformService::kCancelledError);
                }
            }
            return make_constant_waveform(0.55f, pts);
        };
        auto cancelled_res = WaveformServiceTestAccess::get_or_compute_with_extractor(
            storage_root, solo_hash, test_wav, 300, &cancel_solo, solo_extractor);
        assert(!cancelled_res.has_value());
        assert(cancelled_res.error() == WaveformService::kCancelledError);
        assert(!std::filesystem::exists(WaveformService::get_cache_path(storage_root, solo_hash)));

        auto retry_res = WaveformServiceTestAccess::get_or_compute_with_extractor(
            storage_root, solo_hash, test_wav, 300, nullptr, solo_extractor);
        assert(retry_res.has_value());
        assert(solo_calls.load() == 2);
        assert(std::filesystem::exists(WaveformService::get_cache_path(storage_root, solo_hash)));

        // 17b. Follower cancellation unblocks follower without aborting leader
        const std::string follower_hash = "pcm-sf-cancel-follower";
        std::atomic<int> follower_case_calls{0};
        std::mutex mtx;
        std::condition_variable cv;
        bool started = false;
        bool release = false;
        auto gated_extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            ++follower_case_calls;
            {
                std::lock_guard<std::mutex> lk(mtx);
                started = true;
            }
            cv.notify_all();
            std::unique_lock<std::mutex> lk(mtx);
            cv.wait(lk, [&] { return release; });
            return make_constant_waveform(0.72f, pts);
        };

        auto leader_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, follower_hash, test_wav, 300, nullptr, gated_extractor);
        });
        {
            std::unique_lock<std::mutex> lk(mtx);
            const bool started_ok = cv.wait_for(lk, std::chrono::seconds(2), [&] { return started; });
            assert(started_ok);
        }
        std::atomic<bool> follower_cancel{false};
        auto follower_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, follower_hash, test_wav, 300, &follower_cancel, gated_extractor);
        });
        const bool waiter_ok = wait_for_waiters(storage_root, follower_hash, 1);
        assert(waiter_ok);
        follower_cancel.store(true, std::memory_order_release);
        const auto follower_status = follower_fut.wait_for(std::chrono::seconds(2));
        assert(follower_status == std::future_status::ready);
        auto follower_res = follower_fut.get();
        assert(!follower_res.has_value());
        assert(follower_res.error() == WaveformService::kCancelledError);

        // Leader must still finish cleanly
        {
            std::lock_guard<std::mutex> lk(mtx);
            release = true;
        }
        cv.notify_all();
        auto leader_res = leader_fut.get();
        assert(leader_res.has_value());
        assert(std::abs(leader_res->peaks[0].second - 0.72f) < 1e-5f);
        assert(follower_case_calls.load() == 1);

        // 17c. Leader cancellation lets waiting uncancelled follower take over and succeed
        const std::string failover_hash = "pcm-sf-cancel-leader-failover";
        std::atomic<int> failover_calls{0};
        std::atomic<bool> leader_cancel{false};
        std::mutex fmtx;
        std::condition_variable fcv;
        bool first_started = false;
        auto failover_extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *flag)
            -> tl::expected<WaveformData, std::string> {
            int call = ++failover_calls;
            if (call == 1) {
                {
                    std::lock_guard<std::mutex> lk(fmtx);
                    first_started = true;
                }
                fcv.notify_all();
                while (!flag || !flag->load(std::memory_order_acquire)) {
                    std::this_thread::sleep_for(std::chrono::milliseconds(1));
                }
                return tl::make_unexpected(WaveformService::kCancelledError);
            }
            return make_constant_waveform(0.81f, pts);
        };

        auto l_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, failover_hash, test_wav, 300, &leader_cancel, failover_extractor);
        });
        {
            std::unique_lock<std::mutex> lk(fmtx);
            const bool first_ok = fcv.wait_for(lk, std::chrono::seconds(2), [&] { return first_started; });
            assert(first_ok);
        }
        auto f_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, failover_hash, test_wav, 400, nullptr, failover_extractor);
        });
        const bool failover_waiter_ok = wait_for_waiters(storage_root, failover_hash, 1);
        assert(failover_waiter_ok);
        leader_cancel.store(true, std::memory_order_release);

        auto l_res = l_fut.get();
        auto f_res = f_fut.get();
        assert(!l_res.has_value());
        assert(l_res.error() == WaveformService::kCancelledError);
        assert(f_res.has_value());
        assert(f_res->points == 400);
        assert(std::abs(f_res->peaks[0].second - 0.81f) < 1e-5f);
        assert(failover_calls.load() == 2);
        assert(WaveformService::load_from_cache(storage_root, failover_hash).has_value());

        std::cout << "  ✓ 17. Single-flight cancellation semantics passed.\n";
    }

    // 18. Single-flight exception safety releases waiting followers and cleans registry entry
    {
        const std::string ex_hash = "pcm-sf-exception";
        std::atomic<int> calls{0};
        std::mutex mtx;
        std::condition_variable cv;
        bool started = false;
        bool release = false;

        auto throwing_extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            int call = ++calls;
            if (call == 1) {
                {
                    std::lock_guard<std::mutex> lk(mtx);
                    started = true;
                }
                cv.notify_all();
                std::unique_lock<std::mutex> lk(mtx);
                cv.wait(lk, [&] { return release; });
                throw std::runtime_error("injected decoder failure");
            }
            return make_constant_waveform(0.45f, pts);
        };

        auto leader_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, ex_hash, test_wav, 300, nullptr, throwing_extractor);
        });
        {
            std::unique_lock<std::mutex> lk(mtx);
            const bool started_ok = cv.wait_for(lk, std::chrono::seconds(2), [&] { return started; });
            assert(started_ok);
        }
        auto follower_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, ex_hash, test_wav, 300, nullptr, throwing_extractor);
        });
        const bool ex_waiter_ok = wait_for_waiters(storage_root, ex_hash, 1);
        assert(ex_waiter_ok);
        {
            std::lock_guard<std::mutex> lk(mtx);
            release = true;
        }
        cv.notify_all();

        bool caught = false;
        try {
            (void)leader_fut.get();
        } catch (const std::runtime_error &e) {
            caught = (std::string(e.what()) == "injected decoder failure");
        }
        assert(caught);
        auto follower_res = follower_fut.get();
        assert(!follower_res.has_value());
        assert(follower_res.error() == "Waveform extraction aborted unexpectedly");

        // Registry entry must be cleared so subsequent request recovers cleanly
        auto recovery_res = WaveformServiceTestAccess::get_or_compute_with_extractor(
            storage_root, ex_hash, test_wav, 300, nullptr, throwing_extractor);
        assert(recovery_res.has_value());
        assert(calls.load() == 2);

        std::cout << "  ✓ 18. Single-flight exception safety passed.\n";
    }

    // 19. Distinct audio path failure isolation & deduplicated corrupt-cache self-healing
    {
        const std::string iso_hash = "pcm-sf-distinct-path";
        const auto bad_wav = storage_root / "bad_copy.wav";
        {
            std::ofstream out(bad_wav, std::ios::binary);
            out << "not-a-wav";
        }
        std::mutex mtx;
        std::condition_variable cv;
        bool bad_started = false;
        bool release_bad = false;

        auto path_extractor = [&](const std::filesystem::path &path, uint32_t pts, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            if (path == bad_wav) {
                {
                    std::lock_guard<std::mutex> lk(mtx);
                    bad_started = true;
                }
                cv.notify_all();
                std::unique_lock<std::mutex> lk(mtx);
                cv.wait(lk, [&] { return release_bad; });
                return tl::make_unexpected("Failed to open audio file: " + path.string());
            }
            return make_constant_waveform(0.65f, pts);
        };

        auto bad_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, iso_hash, bad_wav, 300, nullptr, path_extractor);
        });
        {
            std::unique_lock<std::mutex> lk(mtx);
            const bool bad_ok = cv.wait_for(lk, std::chrono::seconds(2), [&] { return bad_started; });
            assert(bad_ok);
        }
        auto good_fut = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(
                storage_root, iso_hash, test_wav, 300, nullptr, path_extractor);
        });
        const bool iso_waiter_ok = wait_for_waiters(storage_root, iso_hash, 1);
        assert(iso_waiter_ok);
        {
            std::lock_guard<std::mutex> lk(mtx);
            release_bad = true;
        }
        cv.notify_all();

        const auto bad_res = bad_fut.get();
        assert(!bad_res.has_value());
        assert(bad_res.error() == "Failed to open audio file: " + bad_wav.string());
        auto good_res = good_fut.get();
        assert(good_res.has_value());
        assert(std::abs(good_res->peaks[0].second - 0.65f) < 1e-5f);

        // Concurrent self-healing of a corrupted cache runs extractor only once
        const std::string heal_hash = "pcm-sf-corrupt-heal";
        const auto corrupt_path = WaveformService::get_cache_path(storage_root, heal_hash);
        {
            std::ofstream out(corrupt_path, std::ios::binary | std::ios::trunc);
            out << "CORRUPT";
        }
        std::atomic<int> heal_calls{0};
        std::mutex hmtx;
        std::condition_variable hcv;
        bool heal_started = false;
        bool heal_release = false;
        auto heal_extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            ++heal_calls;
            {
                std::lock_guard<std::mutex> lk(hmtx);
                heal_started = true;
            }
            hcv.notify_all();
            std::unique_lock<std::mutex> lk(hmtx);
            hcv.wait(lk, [&] { return heal_release; });
            return make_constant_waveform(0.5f, pts);
        };
        std::vector<std::future<tl::expected<WaveformData, std::string>>> heal_futs;
        for (int i = 0; i < 4; ++i) {
            heal_futs.push_back(std::async(std::launch::async, [&]() {
                return WaveformServiceTestAccess::get_or_compute_with_extractor(
                    storage_root, heal_hash, test_wav, 300, nullptr, heal_extractor);
            }));
        }
        {
            std::unique_lock<std::mutex> lk(hmtx);
            const bool heal_ok = hcv.wait_for(lk, std::chrono::seconds(2), [&] { return heal_started; });
            assert(heal_ok);
        }
        const bool heal_waiters_ok = wait_for_waiters(storage_root, heal_hash, 3);
        assert(heal_waiters_ok);
        {
            std::lock_guard<std::mutex> lk(hmtx);
            heal_release = true;
        }
        hcv.notify_all();
        for (auto &f : heal_futs) {
            const auto r = f.get();
            assert(r.has_value());
        }
        assert(heal_calls.load() == 1);
        assert(WaveformService::load_from_cache(storage_root, heal_hash).has_value());

        std::cout << "  ✓ 19. Distinct path failure isolation and concurrent self-healing passed.\n";
    }

    // 20. Reject empty, path-traversal, non-allowlisted, and over-long pcm_hash values without touching external files
    {
        const auto victim = storage_root / "victim_outside.bin";
        {
            std::ofstream out(victim, std::ios::binary | std::ios::trunc);
            out << "KEEP_ME";
        }
        const auto valid_wf = make_constant_waveform(0.4f, WaveformService::BASE_POINTS);
        auto empty_save = WaveformService::save_to_cache(storage_root, "", valid_wf);
        assert(!empty_save.has_value() && empty_save.error() == "pcm_hash cannot be empty");
        auto empty_load = WaveformService::load_from_cache(storage_root, "");
        assert(!empty_load.has_value() && empty_load.error() == "pcm_hash cannot be empty");
        auto empty_get = WaveformService::get_or_compute_waveform(storage_root, "", test_wav, 300);
        assert(!empty_get.has_value() && empty_get.error() == "pcm_hash cannot be empty");

        const std::vector<std::string> bad_hashes = {
            "../../victim_outside",
            "../victim_outside",
            "sub/hash",
            "sub\\hash",
            (storage_root / "victim_outside").string(),
            ".",
            "..",
            ".leadingdot",
            "trailingdot.",
            "bad:hash",
            "bad hash",
            std::string("bad\x01hash"),
            std::string("bad\0hash", 8),
            std::string(252, 'a'),
        };
        const std::string expected_err = "Invalid pcm_hash: must be a single path-safe filename component";
        for (const auto &bad_hash : bad_hashes) {
            auto s_res = WaveformService::save_to_cache(storage_root, bad_hash, valid_wf);
            assert(!s_res.has_value());
            assert(s_res.error() == expected_err);

            auto l_res = WaveformService::load_from_cache(storage_root, bad_hash);
            assert(!l_res.has_value());
            assert(l_res.error() == expected_err);

            auto g_res = WaveformService::get_or_compute_waveform(storage_root, bad_hash, test_wav, 300);
            assert(!g_res.has_value());
            assert(g_res.error() == expected_err);
        }
        // External sentinel file must remain intact
        assert(std::filesystem::exists(victim));
        std::ifstream in(victim, std::ios::binary);
        std::string contents;
        in >> contents;
        assert(contents == "KEEP_ME");
        std::filesystem::remove(victim);

        std::cout << "  ✓ 20. Path-traversal pcm_hash rejection passed.\n";
    }

    // 21. Unsearchable cache dir returns unexpected without throwing and still computes waveform from audio file
    {
#ifdef __unix__
        if (geteuid() != 0) {
            const auto locked_root = std::filesystem::path(base_dir) / "test_waveform_locked_cache";
            const auto locked_cache_dir = locked_root / ".cache" / "waveforms";
            std::filesystem::create_directories(locked_cache_dir);
            struct PermRestoreGuard {
                std::filesystem::path dir;
                std::filesystem::path root;
                ~PermRestoreGuard() {
                    std::error_code ec;
                    std::filesystem::permissions(dir, std::filesystem::perms::owner_all, std::filesystem::perm_options::replace, ec);
                    std::filesystem::remove_all(root, ec);
                }
            } restore_guard{locked_cache_dir, locked_root};

            std::filesystem::permissions(locked_cache_dir, std::filesystem::perms::none, std::filesystem::perm_options::replace);
            auto load_res = WaveformService::load_from_cache(locked_root, "pcm-locked-cache");
            auto compute_res = WaveformService::get_or_compute_waveform(locked_root, "pcm-locked-cache", test_wav, 300);
            std::error_code restore_ec;
            std::filesystem::permissions(locked_cache_dir, std::filesystem::perms::owner_all, std::filesystem::perm_options::replace, restore_ec);
            assert(!load_res.has_value());
            assert(load_res.error().rfind("Failed to inspect cache file: ", 0) == 0);
            assert(compute_res.has_value());
            assert(compute_res->points == 300);

            // Also verify unsearchable audio file parent reports access error instead of "not found"
            const auto locked_audio_dir = locked_root / "locked_audio";
            std::filesystem::create_directories(locked_audio_dir);
            const auto hidden_audio = locked_audio_dir / "track.wav";
            {
                std::ofstream out(hidden_audio, std::ios::binary);
                out << "x";
            }
            struct AudioPermGuard {
                std::filesystem::path dir;
                ~AudioPermGuard() {
                    std::error_code ec;
                    std::filesystem::permissions(dir, std::filesystem::perms::owner_all, std::filesystem::perm_options::replace, ec);
                }
            } audio_guard{locked_audio_dir};
            std::filesystem::permissions(locked_audio_dir, std::filesystem::perms::none, std::filesystem::perm_options::replace);
            auto file_err = WaveformService::extract_from_file(hidden_audio, 300);
            std::filesystem::permissions(locked_audio_dir, std::filesystem::perms::owner_all, std::filesystem::perm_options::replace, restore_ec);
            assert(!file_err.has_value());
            assert(file_err.error().rfind("Failed to access audio file: ", 0) == 0);

            std::cout << "  ✓ 21. Non-throwing EACCES handling on cache and audio paths passed.\n";
        } else {
            std::cout << "  ✓ 21. Non-throwing EACCES handling skipped (running as root).\n";
        }
#else
        std::cout << "  ✓ 21. Non-throwing EACCES handling skipped (non-Unix platform).\n";
#endif
    }

    // 22. Multi-path distinct retry coalesces waiting good-path callers under the composite retry slot
    {
        const auto bad1_wav = storage_root / "bad_retry_1.wav";
        const auto bad2_wav = storage_root / "bad_retry_2.wav";
        {
            std::ofstream(bad1_wav, std::ios::binary) << "bad1";
            std::ofstream(bad2_wav, std::ios::binary) << "bad2";
        }
        const std::string bad1_err = "Failed to open audio file: " + bad1_wav.string();
        const std::string bad2_err = "Failed to open audio file: " + bad2_wav.string();
        constexpr size_t kBad2Threads = 5;
        constexpr size_t kGoodThreads = 4;
        bool exercised_retry_slot = false;

        for (int attempt = 0; attempt < 32 && !exercised_retry_slot; ++attempt) {
            const std::string retry_hash = "pcm-sf-retry-coalesce-" + std::to_string(attempt);
            std::atomic<int> bad2_calls{0};
            std::atomic<int> good_calls{0};
            std::mutex mtx;
            std::condition_variable cv;
            bool bad1_started = false;
            bool bad2_started = false;
            bool release_bad1 = false;
            bool release_bad2 = false;
            bool good_started = false;
            bool release_good = false;

            auto extractor = [&](const std::filesystem::path &path, uint32_t pts, const std::atomic<bool> *)
                -> tl::expected<WaveformData, std::string> {
                if (path == bad1_wav) {
                    {
                        std::lock_guard<std::mutex> lk(mtx);
                        bad1_started = true;
                    }
                    cv.notify_all();
                    std::unique_lock<std::mutex> lk(mtx);
                    cv.wait(lk, [&] { return release_bad1; });
                    return tl::make_unexpected(bad1_err);
                }
                if (path == bad2_wav) {
                    ++bad2_calls;
                    {
                        std::lock_guard<std::mutex> lk(mtx);
                        bad2_started = true;
                    }
                    cv.notify_all();
                    std::unique_lock<std::mutex> lk(mtx);
                    cv.wait(lk, [&] { return release_bad2; });
                    return tl::make_unexpected(bad2_err);
                }
                ++good_calls;
                {
                    std::lock_guard<std::mutex> lk(mtx);
                    good_started = true;
                }
                cv.notify_all();
                std::unique_lock<std::mutex> lk(mtx);
                cv.wait(lk, [&] { return release_good; });
                return make_constant_waveform(0.66f, pts);
            };

            auto f_bad1 = std::async(std::launch::async, [&]() {
                return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, retry_hash, bad1_wav, 300, nullptr, extractor);
            });
            {
                std::unique_lock<std::mutex> lk(mtx);
                const bool ok = cv.wait_for(lk, std::chrono::seconds(2), [&] { return bad1_started; });
                assert(ok);
            }

            std::vector<std::future<tl::expected<WaveformData, std::string>>> bad2_futs;
            for (size_t i = 0; i < kBad2Threads; ++i) {
                bad2_futs.push_back(std::async(std::launch::async, [&]() {
                    return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, retry_hash, bad2_wav, 300, nullptr, extractor);
                }));
            }
            std::vector<std::future<tl::expected<WaveformData, std::string>>> good_futs;
            for (size_t i = 0; i < kGoodThreads; ++i) {
                good_futs.push_back(std::async(std::launch::async, [&]() {
                    return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, retry_hash, test_wav, 300, nullptr, extractor);
                }));
            }
            const bool initial_waiters = wait_for_waiters(storage_root, retry_hash, kBad2Threads + kGoodThreads);
            assert(initial_waiters);

            {
                std::lock_guard<std::mutex> lk(mtx);
                release_bad1 = true;
            }
            cv.notify_all();

            {
                std::unique_lock<std::mutex> lk(mtx);
                const bool both_started = cv.wait_for(lk, std::chrono::seconds(2), [&] { return bad2_started && good_started; });
                assert(both_started);
            }

            bool good_on_retry = false;
            bool settled = false;
            const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
            while (std::chrono::steady_clock::now() < deadline) {
                const size_t primary_w = WaveformServiceTestAccess::inflight_waiter_count(storage_root, retry_hash);
                const size_t retry_good_w = WaveformServiceTestAccess::inflight_waiter_count(storage_root, retry_hash, test_wav);
                const size_t retry_bad2_w = WaveformServiceTestAccess::inflight_waiter_count(storage_root, retry_hash, bad2_wav);
                if (primary_w == kBad2Threads - 1 && retry_good_w == kGoodThreads - 1) {
                    good_on_retry = true;
                    settled = true;
                    break;
                }
                if (primary_w == kGoodThreads - 1 && retry_bad2_w == kBad2Threads - 1) {
                    settled = true;
                    break;
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(1));
            }
            assert(settled);

            {
                std::lock_guard<std::mutex> lk(mtx);
                release_good = true;
                release_bad2 = true;
            }
            cv.notify_all();

            const auto r_bad1 = f_bad1.get();
            assert(!r_bad1.has_value());
            assert(r_bad1.error() == bad1_err);
            for (auto &f : bad2_futs) {
                const auto r = f.get();
                assert(!r.has_value());
                assert(r.error() == bad2_err);
            }
            for (auto &f : good_futs) {
                const auto r = f.get();
                assert(r.has_value());
                assert(std::abs(r->peaks[0].second - 0.66f) < 1e-5f);
            }
            assert(bad2_calls.load() == 1);
            assert(good_calls.load() == 1);
            const auto cached = WaveformService::load_from_cache(storage_root, retry_hash);
            assert(cached.has_value());
            if (good_on_retry) {
                exercised_retry_slot = true;
            }
        }
        assert(exercised_retry_slot);
        std::filesystem::remove(bad1_wav);
        std::filesystem::remove(bad2_wav);

        std::cout << "  ✓ 22. Composite retry-slot coalescing passed.\n";
    }

    // 23. MAX_POINTS upper bound enforced across all entry points and extractor output invariants checked
    {
        const uint32_t over_limit = WaveformService::MAX_POINTS + 1;
        const std::string limit_err = "Requested waveform points exceed maximum limit";

        // extract_from_file must reject over-limit points before probing filesystem existence
        auto file_over = WaveformService::extract_from_file(storage_root / "does_not_exist.wav", over_limit);
        assert(!file_over.has_value());
        assert(file_over.error() == limit_err);

        // get_or_compute_waveform must reject over-limit target_points up front
        auto goc_over = WaveformService::get_or_compute_waveform(storage_root, "pcm-over-limit", test_wav, over_limit);
        assert(!goc_over.has_value());
        assert(goc_over.error() == limit_err);

        // save_to_cache must reject data.points > MAX_POINTS without requiring gigabyte vector allocation
        WaveformData fake_over;
        fake_over.points = over_limit;
        auto save_over = WaveformService::save_to_cache(storage_root, "pcm-save-over-limit", fake_over);
        assert(!save_over.has_value());
        assert(save_over.error() == limit_err);

        // load_from_cache must reject header.points > MAX_POINTS as corrupted before allocating
        const std::string bad_hdr_hash = "pcm-hdr-over-limit";
        const auto bad_hdr_path = WaveformService::get_cache_path(storage_root, bad_hdr_hash);
        std::filesystem::create_directories(bad_hdr_path.parent_path());
        {
            std::ofstream out(bad_hdr_path, std::ios::binary | std::ios::trunc);
            out.write("LWAV", 4);
            uint32_t v = 1, p = over_limit, r = 0;
            out.write(reinterpret_cast<const char *>(&v), 4);
            out.write(reinterpret_cast<const char *>(&p), 4);
            out.write(reinterpret_cast<const char *>(&r), 4);
        }
        auto load_over = WaveformService::load_from_cache(storage_root, bad_hdr_hash);
        assert(!load_over.has_value());
        assert(load_over.error() == "Corrupted cache file (points count exceeds maximum limit)");

        // Extractor returning malformed WaveformData must fail instead of publishing/resampling OOB
        auto bad_shape_extractor = [](const std::filesystem::path &, uint32_t, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            WaveformData malformed;
            malformed.points = WaveformService::BASE_POINTS;
            // peaks and rms left empty intentionally
            return malformed;
        };
        auto shape_res = WaveformServiceTestAccess::get_or_compute_with_extractor(
            storage_root, "pcm-malformed-extractor", test_wav, 300, nullptr, bad_shape_extractor);
        assert(!shape_res.has_value());
        assert(shape_res.error() == "Invalid waveform data points count or size mismatch");

        std::cout << "  ✓ 23. MAX_POINTS and extractor output invariant enforcement passed.\n";
    }

    // 24. AudioDecoder read_error defaults to false across a valid streaming decode
    {
        AudioDecoder decoder;
        const bool opened = decoder.open(test_wav);
        assert(opened);
        std::vector<float> buf(4096 * decoder.get_channels());
        while (decoder.read_pcm_frames(buf.data(), 4096) > 0) {
        }
        assert(!decoder.has_read_error());
        assert(decoder.get_last_error().empty());

        auto dir_res = WaveformService::extract_from_file(storage_root, 100);
        assert(!dir_res.has_value());
        assert(dir_res.error() == "Failed to open audio file: " + storage_root.string() + " (non-regular file)");

        bool fifo_checked = false;
#ifdef __unix__
        const std::filesystem::path dev_null("/dev/null");
        auto dev_res = WaveformService::extract_from_file(dev_null, 100);
        assert(!dev_res.has_value());
        assert(dev_res.error() == "Failed to open audio file: " + dev_null.string() + " (non-regular file)");

        const auto fifo_path = storage_root / "blocking_input.fifo";
        std::filesystem::remove(fifo_path);
        if (mkfifo(fifo_path.c_str(), 0600) == 0) {
            auto fifo_res = WaveformService::extract_from_file(fifo_path, 100);
            std::filesystem::remove(fifo_path);
            assert(!fifo_res.has_value());
            assert(fifo_res.error() == "Failed to open audio file: " + fifo_path.string() + " (non-regular file)");
            fifo_checked = true;
        }
#endif
        if (fifo_checked) {
            std::cout << "  ✓ 24. AudioDecoder clean EOF read_error state and non-regular file guards (dir, /dev/null, FIFO) passed.\n";
        } else {
            std::cout << "  ✓ 24. AudioDecoder clean EOF read_error state and directory guard passed (FIFO check skipped).\n";
        }
    }

    // 25. Follower with stale/missing path coalesces onto an active healthy primary flight; empty path retry stays isolated from primary key
    {
        const std::string active_hash = "pcm-sf-stale-follower";
        const auto missing_path = storage_root / "stale_missing_follower.wav";
        std::filesystem::remove(missing_path);
        std::atomic<int> calls{0};
        std::mutex mtx;
        std::condition_variable cv;
        bool started = false;
        bool release = false;

        auto extractor = [&](const std::filesystem::path &, uint32_t pts, const std::atomic<bool> *)
            -> tl::expected<WaveformData, std::string> {
            ++calls;
            {
                std::lock_guard<std::mutex> lk(mtx);
                started = true;
            }
            cv.notify_all();
            std::unique_lock<std::mutex> lk(mtx);
            cv.wait(lk, [&] { return release; });
            return make_constant_waveform(0.77f, pts);
        };

        auto leader = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, active_hash, test_wav, 300, nullptr, extractor);
        });
        {
            std::unique_lock<std::mutex> lk(mtx);
            const bool ok = cv.wait_for(lk, std::chrono::seconds(2), [&] { return started; });
            assert(ok);
        }
        auto follower = std::async(std::launch::async, [&]() {
            return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, active_hash, missing_path, 300, nullptr, extractor);
        });
        const bool joined = wait_for_waiters(storage_root, active_hash, 1);
        assert(joined);
        {
            std::lock_guard<std::mutex> lk(mtx);
            release = true;
        }
        cv.notify_all();

        const auto lr = leader.get();
        const auto fr = follower.get();
        assert(lr.has_value());
        assert(fr.has_value());
        assert(std::abs(fr->peaks[0].second - 0.77f) < 1e-5f);
        assert(calls.load() == 1);

        // Empty path retry after failing primary must not collide with a replacement primary flight
        const std::string empty_retry_hash = "pcm-sf-empty-path-retry";
        const auto bad_a = storage_root / "empty_retry_bad_a.wav";
        const auto bad_b = storage_root / "empty_retry_bad_b.wav";
        {
            std::ofstream(bad_a, std::ios::binary) << "a";
            std::ofstream(bad_b, std::ios::binary) << "b";
        }
        const std::string err_a = "Failed to open audio file: " + bad_a.string();
        const std::string err_b = "Failed to open audio file: " + bad_b.string();
        for (int attempt = 0; attempt < 12; ++attempt) {
            const std::string h = empty_retry_hash + "-" + std::to_string(attempt);
            std::mutex emtx;
            std::condition_variable ecv;
            bool a_started = false;
            bool b_started = false;
            bool rel_a = false;
            bool rel_b = false;
            auto ex = [&](const std::filesystem::path &path, uint32_t, const std::atomic<bool> *)
                -> tl::expected<WaveformData, std::string> {
                if (path == bad_a) {
                    {
                        std::lock_guard<std::mutex> lk(emtx);
                        a_started = true;
                    }
                    ecv.notify_all();
                    std::unique_lock<std::mutex> lk(emtx);
                    ecv.wait(lk, [&] { return rel_a; });
                    return tl::make_unexpected(err_a);
                }
                {
                    std::lock_guard<std::mutex> lk(emtx);
                    b_started = true;
                }
                ecv.notify_all();
                std::unique_lock<std::mutex> lk(emtx);
                ecv.wait(lk, [&] { return rel_b; });
                return tl::make_unexpected(err_b);
            };
            auto fa = std::async(std::launch::async, [&]() {
                return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, h, bad_a, 300, nullptr, ex);
            });
            {
                std::unique_lock<std::mutex> lk(emtx);
                const bool ok = ecv.wait_for(lk, std::chrono::seconds(2), [&] { return a_started; });
                assert(ok);
            }
            std::vector<std::future<tl::expected<WaveformData, std::string>>> fbs;
            for (int i = 0; i < 4; ++i) {
                fbs.push_back(std::async(std::launch::async, [&]() {
                    return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, h, bad_b, 300, nullptr, ex);
                }));
            }
            auto f_empty = std::async(std::launch::async, [&]() {
                return WaveformServiceTestAccess::get_or_compute_with_extractor(storage_root, h, std::filesystem::path{}, 300, nullptr, ex);
            });
            const bool queued = wait_for_waiters(storage_root, h, 5);
            assert(queued);
            {
                std::lock_guard<std::mutex> lk(emtx);
                rel_a = true;
            }
            ecv.notify_all();
            {
                std::unique_lock<std::mutex> lk(emtx);
                const bool ok = ecv.wait_for(lk, std::chrono::seconds(2), [&] { return b_started; });
                assert(ok);
            }
            // f_empty must finish immediately without waiting on bad_b's primary slot
            const bool empty_ready = f_empty.wait_for(std::chrono::seconds(2)) == std::future_status::ready;
            {
                std::lock_guard<std::mutex> lk(emtx);
                rel_b = true;
            }
            ecv.notify_all();
            assert(empty_ready);
            const auto er = f_empty.get();
            assert(!er.has_value());
            assert(er.error() == "Audio file not found: ");
            const auto ra = fa.get();
            assert(!ra.has_value() && ra.error() == err_a);
            for (auto &fb : fbs) {
                const auto rb = fb.get();
                assert(!rb.has_value() && rb.error() == err_b);
            }
        }
        std::filesystem::remove(bad_a);
        std::filesystem::remove(bad_b);

        std::cout << "  ✓ 25. Active-flight coalescing with stale path and empty-path retry isolation passed.\n";
    }

    // Clean up
    std::filesystem::remove_all(storage_root);

    std::cout << "ALL_WAVEFORM_TESTS_PASSED\n";
    return 0;
}
