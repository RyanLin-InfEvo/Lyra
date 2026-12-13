/*
 * SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
 *
 * SPDX-License-Identifier: AGPL-3.0-or-later
 */

#include "services/audio_engine.h"
#include "services/audio_sinks/audio_sink_factory.h"

#include <chrono>
#include <cmath>
#include <cstddef>
#include <iostream>
#include <vector>

/**
 * @brief Checks if a LyraAudioSink instance supports a specific capability/callback.
 *
 * Provides backward-compatible C-ABI versioning and capability detection:
 * 1. Verifies the sink pointer is not null.
 * 2. Bounds check: Verifies that the sink's allocated struct_size covers the
 *    requested member (preventing out-of-bounds reads on older struct versions).
 * 3. Null check: Ensures the function pointer itself is implemented and not null.
 */
#define LYRA_SINK_HAS_CAP(sink, member)                                                                        \
    ((sink) != nullptr &&                                                                                      \
     (sink)->struct_size >= static_cast<uint32_t>(offsetof(LyraAudioSink, member) + sizeof((sink)->member)) && \
     (sink)->member != nullptr)

namespace lyra {

void AudioEngine::apply_sink_config_unlocked() {
    std::vector<DowngradeItem> ignored;
    apply_sink_config_unlocked(ignored);
}

void AudioEngine::apply_sink_config_unlocked(std::vector<DowngradeItem> &downgrades) {
    if (!m_sink) return;
    if (LYRA_SINK_HAS_CAP(m_sink, set_output_device)) {
        if (m_sink->set_output_device(m_sink, m_current_device_id.c_str()) != 0) {
            if (m_current_device_id != "default") {
                m_current_device_id = "default";
                m_sink->set_output_device(m_sink, "default");
                downgrades.push_back({"audio", "output_device_id", "default"});
            }
        }
    }
    if (LYRA_SINK_HAS_CAP(m_sink, set_buffer_size_frames)) {
        if (m_sink->set_buffer_size_frames(m_sink, m_buffer_size_frames) != 0) {
            if (m_buffer_size_frames != DEFAULT_BUFFER_SIZE_FRAMES) {
                m_buffer_size_frames = DEFAULT_BUFFER_SIZE_FRAMES;
                m_sink->set_buffer_size_frames(m_sink, DEFAULT_BUFFER_SIZE_FRAMES);
                downgrades.push_back({"audio", "buffer_size_frames", static_cast<int>(DEFAULT_BUFFER_SIZE_FRAMES)});
            }
        }
    }
    if (LYRA_SINK_HAS_CAP(m_sink, set_exclusive_mode)) {
        if (m_sink->set_exclusive_mode(m_sink, m_exclusive_mode ? 1 : 0) != 0) {
            if (m_exclusive_mode) {
                m_exclusive_mode = false;
                m_sink->set_exclusive_mode(m_sink, 0);
                downgrades.push_back({"audio", "exclusive_mode", false});
            }
        }
    }
    if (LYRA_SINK_HAS_CAP(m_sink, set_volume)) {
        m_sink->set_volume(m_sink, m_volume);
    }
}

AudioEngine::AudioEngine(LyraAudioSink *sink, SinkDeleter deleter) {
    if (sink) {
        m_sink = sink;
        m_sink_deleter = deleter;
        m_custom_sink_set = true;
        m_sink_is_fallback = false;
    } else {
        // Default to LocalAudioSink for hardware audio output; fallback to NullAudioSink on open if unavailable
        m_sink = create_local_audio_sink();
        m_sink_deleter = destroy_local_audio_sink;
        m_custom_sink_set = false;
        m_sink_is_fallback = false;
    }
    apply_sink_config_unlocked();
}

std::unique_ptr<AudioEngine> AudioEngine::create_null_engine() {
    return std::make_unique<AudioEngine>(create_null_audio_sink(), destroy_null_audio_sink);
}

AudioEngine::~AudioEngine() {
    std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
    stop_locked();
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    cleanup_retired_sinks_unlocked();
    if (LYRA_SINK_HAS_CAP(m_sink, close)) {
        m_sink->close(m_sink);
    }
    if (m_sink && m_sink_deleter) {
        m_sink_deleter(m_sink);
        m_sink = nullptr;
    }
}

void AudioEngine::set_sink(LyraAudioSink *sink, SinkDeleter deleter) {
    std::vector<DowngradeItem> pending_downgrades;
    ConfigDowngradeCallback cb;
    bool was_active = false;
    {
        std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
        {
            std::lock_guard<std::recursive_mutex> lock(m_mutex);
            was_active = (m_state != AudioEngineState::STOPPED);
        }
        // Stop playback and join the background pump thread outside m_mutex
        // (while serialized by m_lifecycle_mutex) so concurrent play()/stop()/set_sink()
        // cannot race on m_pump_thread or m_sink.
        stop_locked();

        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        cleanup_retired_sinks_unlocked();
        // Close the existing audio device/backend if the C-ABI close callback is provided.
        if (LYRA_SINK_HAS_CAP(m_sink, close)) {
            m_sink->close(m_sink);
        }
        // Destroy and free the existing sink resource via its registered deleter,
        // then reset the pointer to null to avoid dangling references.
        if (m_sink && m_sink_deleter) {
            m_sink_deleter(m_sink);
            m_sink = nullptr;
        }

        m_sink = sink;
        m_sink_deleter = deleter;
        // Mark as custom sink to prevent play() from replacing it with the default local sink.
        m_custom_sink_set = (sink != nullptr);
        m_sink_is_fallback = false;
        apply_sink_config_unlocked(pending_downgrades);
        cb = m_config_downgrade_callback;
    }

    if (was_active) {
        emit_state_event("audio_state_changed");
    }

    if (cb) {
        // TODO(ui-event): Emit a dedicated event (e.g. "audio_config_downgraded" or include structured JSON payload) so that the UI layer / frontend can receive proactive notifications and inform the user when hardware negotiation triggers parameter fallback (e.g. exclusive mode or buffer size unsupported).
        for (const auto &item : pending_downgrades) {
            cb(item.category, item.key, item.value);
        }
    }
}

void AudioEngine::set_config_downgrade_callback(ConfigDowngradeCallback callback) {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    m_config_downgrade_callback = std::move(callback);
}

void AudioEngine::set_event_callback(EventCallbackFunc callback) {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    m_event_callback = std::move(callback);
}

void AudioEngine::cleanup_retired_sinks_unlocked() {
    for (auto &[old_sink, old_deleter] : m_retired_sinks) {
        if (old_sink) {
            if (LYRA_SINK_HAS_CAP(old_sink, close)) old_sink->close(old_sink);
            if (old_deleter) old_deleter(old_sink);
        }
    }
    m_retired_sinks.clear();
}

void AudioEngine::close_decoder_unlocked() {
    if (m_decoder) {
        m_decoder->close();
        m_decoder.reset();
    }
}

void AudioEngine::reset_stream_tracking_unlocked(uint64_t base_frame) {
    m_stream_written_frames = 0;
    m_reported_track_start_stream_frame = 0;
    m_reported_track_base_frame = base_frame;
    m_current_frame = base_frame;
    m_pending_transitions.clear();
}

void AudioEngine::stop_locked() {
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        m_state = AudioEngineState::STOPPED;
        m_pump_running = false;
        m_track_epoch.fetch_add(1, std::memory_order_release);
        m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
    }

    if (m_pump_thread.joinable()) {
        if (m_pump_thread.get_id() != std::this_thread::get_id()) {
            m_pump_thread.join();
        }
    }

    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        cleanup_retired_sinks_unlocked();
        if (m_sink) {
            {
                std::lock_guard<std::mutex> io_lock(m_sink_io_mutex);
                if (LYRA_SINK_HAS_CAP(m_sink, flush)) m_sink->flush(m_sink);
            }
            if (LYRA_SINK_HAS_CAP(m_sink, stop)) m_sink->stop(m_sink);
        }
        close_decoder_unlocked();
        m_next_decoder.reset();
        m_next_file_path.clear();
        m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
        reset_stream_tracking_unlocked(0);
        m_current_file_path.clear();
    }
}

bool AudioEngine::play(const std::string &file_path, double start_position_seconds) {
    bool device_unavailable = false;
    bool play_failed = false;
    bool was_active = false;
    std::vector<DowngradeItem> pending_downgrades;
    ConfigDowngradeCallback cb;
    {
        std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
        {
            std::lock_guard<std::recursive_mutex> lock(m_mutex);
            was_active = (m_state != AudioEngineState::STOPPED);
        }
        stop_locked(); // Ensure clean state before starting new playback

        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        m_last_error = AudioEngineError::None;

        if (file_path.empty()) {
            m_last_error = AudioEngineError::InvalidArgument;
            play_failed = true;
        } else {
            auto decoder = std::make_unique<AudioDecoder>();
            if (!decoder->open(file_path)) {
                m_last_error = AudioEngineError::DecoderFailure;
                play_failed = true;
            } else {
                m_sample_rate = decoder->get_sample_rate();
                m_channels = decoder->get_channels();
                m_total_frames = decoder->get_total_frames();
                reset_stream_tracking_unlocked(0);
                m_current_file_path = file_path;
                m_decoder = std::move(decoder);
                m_track_epoch.fetch_add(1, std::memory_order_release);
                m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);

                if (start_position_seconds > 0.0) {
                    double target = start_position_seconds;
                    if (target < 0.0) target = 0.0;
                    double dur = get_duration();
                    if (dur > 0.0 && target > dur) {
                        target = dur;
                    }
                    if (m_decoder->seek_seconds(target)) {
                        reset_stream_tracking_unlocked(m_decoder->get_current_frame());
                    }
                }

                // If no sink or sink is a fallback NullAudioSink (and not explicitly set by set_sink),
                // try to create/use LocalAudioSink
                if (!m_custom_sink_set && (!m_sink || m_sink_is_fallback)) {
                    if (m_sink && m_sink_deleter) {
                        m_sink_deleter(m_sink);
                    }
                    m_sink = create_local_audio_sink();
                    m_sink_deleter = destroy_local_audio_sink;
                    m_sink_is_fallback = false;
                }

                if (m_sink) {
                    LyraAudioSpec spec{};
                    spec.sample_rate = m_sample_rate;
                    spec.channels = m_channels;
                    spec.format = LYRA_AUDIO_FORMAT_F32;

                    bool device_sync_ok = true;
                    if (LYRA_SINK_HAS_CAP(m_sink, set_buffer_size_frames)) {
                        if (m_sink->set_buffer_size_frames(m_sink, m_buffer_size_frames) != 0) {
                            if (m_buffer_size_frames != DEFAULT_BUFFER_SIZE_FRAMES) {
                                m_buffer_size_frames = DEFAULT_BUFFER_SIZE_FRAMES;
                                m_sink->set_buffer_size_frames(m_sink, DEFAULT_BUFFER_SIZE_FRAMES);
                                pending_downgrades.push_back(
                                    {"audio", "buffer_size_frames", static_cast<int>(DEFAULT_BUFFER_SIZE_FRAMES)});
                            }
                        }
                    }
                    if (LYRA_SINK_HAS_CAP(m_sink, set_exclusive_mode)) {
                        if (m_sink->set_exclusive_mode(m_sink, m_exclusive_mode ? 1 : 0) != 0) {
                            if (m_exclusive_mode) {
                                m_exclusive_mode = false;
                                m_sink->set_exclusive_mode(m_sink, 0);
                                pending_downgrades.push_back({"audio", "exclusive_mode", false});
                            }
                        }
                    }
                    if (LYRA_SINK_HAS_CAP(m_sink, set_output_device)) {
                        if (m_sink->set_output_device(m_sink, m_current_device_id.c_str()) != 0) {
                            if (!m_custom_sink_set && !is_valid_audio_device_id(m_current_device_id)) {
                                m_current_device_id = "default";
                                m_sink->set_output_device(m_sink, "default");
                                pending_downgrades.push_back({"audio", "output_device_id", "default"});
                            } else if (m_current_device_id != "default") {
                                device_sync_ok = false;
                            }
                        }
                    }

                    int open_res = -1;
                    if (device_sync_ok && LYRA_SINK_HAS_CAP(m_sink, open)) {
                        open_res = m_sink->open(m_sink, &spec);
                    }
                    if (open_res != 0) {
                        if (!m_custom_sink_set && m_current_device_id == "default") {
                            // If opening default sink fails (e.g. LocalAudioSink on headless environment), fallback to NullAudioSink
                            if (m_sink_deleter) m_sink_deleter(m_sink);
                            m_sink = create_null_audio_sink();
                            m_sink_deleter = destroy_null_audio_sink;
                            m_sink_is_fallback = true;
                            if (LYRA_SINK_HAS_CAP(m_sink, open)) open_res = m_sink->open(m_sink, &spec);
                        }
                        if (open_res != 0) {
                            close_decoder_unlocked();
                            m_current_file_path.clear();
                            m_total_frames = 0;
                            reset_stream_tracking_unlocked(0);
                            m_state = AudioEngineState::STOPPED;
                            m_last_error = AudioEngineError::DeviceUnavailable;
                            device_unavailable = true;
                        }
                    }

                    if (!device_unavailable && open_res == 0) {
                        if (LYRA_SINK_HAS_CAP(m_sink, set_volume)) {
                            m_sink->set_volume(m_sink, m_volume);
                        }
                        if (LYRA_SINK_HAS_CAP(m_sink, start)) {
                            int start_res = m_sink->start(m_sink);
                            if (start_res != 0 && !m_custom_sink_set && !m_sink_is_fallback &&
                                m_current_device_id == "default") {
                                // If start fails on default primary sink, attempt fallback to NullAudioSink
                                if (m_sink_deleter) m_sink_deleter(m_sink);
                                m_sink = create_null_audio_sink();
                                m_sink_deleter = destroy_null_audio_sink;
                                m_sink_is_fallback = true;
                                if (LYRA_SINK_HAS_CAP(m_sink, open)) m_sink->open(m_sink, &spec);
                                if (LYRA_SINK_HAS_CAP(m_sink, set_volume)) m_sink->set_volume(m_sink, m_volume);
                                if (LYRA_SINK_HAS_CAP(m_sink, start)) start_res = m_sink->start(m_sink);
                            }
                            if (start_res != 0) {
                                close_decoder_unlocked();
                                m_current_file_path.clear();
                                m_total_frames = 0;
                                reset_stream_tracking_unlocked(0);
                                m_state = AudioEngineState::STOPPED;
                                m_last_error = AudioEngineError::DeviceUnavailable;
                                device_unavailable = true;
                            }
                        }
                    }
                }

                if (m_last_error != AudioEngineError::None) {
                    play_failed = true;
                } else {
                    m_state = AudioEngineState::PLAYING;
                    m_pump_running = true;
                    m_pump_thread = std::thread(&AudioEngine::pump_loop, this);
                }
            }
        }
        cb = m_config_downgrade_callback;
    }

    if (cb) {
        // TODO(ui-event): Emit a dedicated event (e.g. "audio_config_downgraded" or include structured JSON payload) so that the UI layer / frontend can receive proactive notifications and inform the user when hardware negotiation triggers parameter fallback (e.g. exclusive mode or buffer size unsupported).
        for (const auto &item : pending_downgrades) {
            cb(item.category, item.key, item.value);
        }
    }

    if (device_unavailable) {
        emit_state_event("audio_device_unavailable");
        return false;
    }
    if (play_failed) {
        if (was_active) {
            emit_state_event("audio_state_changed");
        }
        return false;
    }

    emit_state_event("audio_state_changed");
    return true;
}

bool AudioEngine::pause() {
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if (m_state != AudioEngineState::PLAYING) return false;

        m_state = AudioEngineState::PAUSED;
        if (LYRA_SINK_HAS_CAP(m_sink, stop)) {
            m_sink->stop(m_sink);
        }
    }
    emit_state_event("audio_state_changed");
    return true;
}

bool AudioEngine::resume() {
    bool device_unavailable = false;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if (m_state != AudioEngineState::PAUSED) {
            m_last_error = AudioEngineError::InvalidArgument;
            return false;
        }

        if (LYRA_SINK_HAS_CAP(m_sink, start) && m_sink->start(m_sink) != 0) { // If m_sink->start(m_sink) fails
            m_last_error = AudioEngineError::DeviceUnavailable;
            device_unavailable = true;
        } else {
            m_last_error = AudioEngineError::None;
            m_state = AudioEngineState::PLAYING;
        }
    }
    if (device_unavailable) {
        emit_state_event("audio_device_unavailable");
        return false;
    }
    emit_state_event("audio_state_changed");
    return true;
}

bool AudioEngine::stop() {
    {
        std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
        stop_locked();
    }

    emit_state_event("audio_state_changed");
    return true;
}

bool AudioEngine::preload_next(const std::string &file_path) {
    if (file_path.empty()) {
        std::unique_ptr<AudioDecoder> old_next;
        {
            std::lock_guard<std::recursive_mutex> lock(m_mutex);
            m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
            old_next = std::move(m_next_decoder);
            m_next_file_path.clear();
        }
        return true;
    }

    // Snapshot active state and preload epoch before unlocked I/O.
    // Preserves pre-play() staging when invoked while already STOPPED, while
    // rejecting stale writes if stop(), play(), a decoder gapless swap, an
    // error/EOF stop, or a newer preload_next() ran concurrently while opening.
    // Intentionally excludes m_track_epoch because delayed m_pending_transitions
    // flushes (seek/playout boundary commits) advance only the audible cursor
    // after m_decoder (and m_preload_epoch) already transitioned earlier.
    bool started_while_active = false;
    uint64_t expected_preload_epoch = 0;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        started_while_active = (m_state != AudioEngineState::STOPPED);
        expected_preload_epoch = m_preload_epoch.fetch_add(1, std::memory_order_acq_rel) + 1;
    }

    // Open and probe the next decoder OUTSIDE m_mutex so audio pumping and
    // transport controls are never blocked by filesystem/FFmpeg I/O.
    auto next_dec = std::make_unique<AudioDecoder>();
    if (!next_dec->open(file_path)) {
        return false;
    }

    std::unique_ptr<AudioDecoder> old_next;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if ((started_while_active && m_state == AudioEngineState::STOPPED) ||
            m_preload_epoch.load(std::memory_order_acquire) != expected_preload_epoch) {
            return false;
        }
        old_next = std::move(m_next_decoder);
        m_next_decoder = std::move(next_dec);
        m_next_file_path = file_path;
    }
    return true;
}

std::string AudioEngine::get_next_file_path() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    if (!m_next_file_path.empty()) {
        return m_next_file_path;
    }
    if (!m_pending_transitions.empty()) {
        return m_pending_transitions.back().incoming_file_path;
    }
    return "";
}

// TODO(hotplug): Subscribe to sink/backend device hotplug notifications and emit "audio_devices_changed" / "audio_device_disconnected" events so the UI can dynamically update its device list.
std::vector<AudioDeviceInfo> AudioEngine::list_devices() const {
    return list_local_audio_devices();
}

bool AudioEngine::set_output_device(const std::string &device_id) {
    bool state_changed_to_stopped = false;
    bool should_fail = false;
    {
        std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
        {
            std::lock_guard<std::recursive_mutex> lock(m_mutex);
            if (!m_pump_running) {
                cleanup_retired_sinks_unlocked();
            }
            if (!m_custom_sink_set && !is_valid_audio_device_id(device_id)) {
                return false;
            }
            if (m_custom_sink_set && device_id.empty()) {
                return false;
            }
            const std::string normalized_id = device_id.empty() ? "default" : device_id;
            if (!m_custom_sink_set && normalized_id != "default" &&
                (m_sink_is_fallback || !LYRA_SINK_HAS_CAP(m_sink, set_output_device)) &&
                !is_audio_device_available(normalized_id)) {
                return false;
            }
            if (m_sink_is_fallback && !m_custom_sink_set &&
                (m_state == AudioEngineState::PLAYING || m_state == AudioEngineState::PAUSED)) {
                LyraAudioSink *candidate = create_local_audio_sink();
                if (!candidate) {
                    if (normalized_id == "default") {
                        m_current_device_id = "default";
                        return true;
                    }
                    return false;
                }
                if (LYRA_SINK_HAS_CAP(candidate, set_output_device)) {
                    if (candidate->set_output_device(candidate, normalized_id.c_str()) != 0) {
                        destroy_local_audio_sink(candidate);
                        if (normalized_id == "default") {
                            m_current_device_id = "default";
                            return true;
                        }
                        return false;
                    }
                }
                if (LYRA_SINK_HAS_CAP(candidate, set_buffer_size_frames)) {
                    candidate->set_buffer_size_frames(candidate, m_buffer_size_frames);
                }
                if (LYRA_SINK_HAS_CAP(candidate, set_exclusive_mode)) {
                    candidate->set_exclusive_mode(candidate, m_exclusive_mode ? 1 : 0);
                }
                LyraAudioSpec spec{};
                spec.sample_rate = m_sample_rate;
                spec.channels = m_channels;
                spec.format = LYRA_AUDIO_FORMAT_F32;
                if (!LYRA_SINK_HAS_CAP(candidate, open) || candidate->open(candidate, &spec) != 0) {
                    destroy_local_audio_sink(candidate);
                    if (normalized_id == "default") {
                        m_current_device_id = "default";
                        return true;
                    }
                    return false;
                }
                if (LYRA_SINK_HAS_CAP(candidate, set_volume)) {
                    candidate->set_volume(candidate, m_volume);
                }
                if (m_state == AudioEngineState::PLAYING) {
                    if (LYRA_SINK_HAS_CAP(candidate, start) && candidate->start(candidate) != 0) {
                        if (LYRA_SINK_HAS_CAP(candidate, close)) candidate->close(candidate);
                        destroy_local_audio_sink(candidate);
                        if (normalized_id == "default") {
                            m_current_device_id = "default";
                            return true;
                        }
                        return false;
                    }
                }
                if (m_sink) {
                    if (LYRA_SINK_HAS_CAP(m_sink, stop)) m_sink->stop(m_sink);
                    m_retired_sinks.emplace_back(m_sink, m_sink_deleter);
                }
                m_sink = candidate;
                m_sink_deleter = destroy_local_audio_sink;
                m_sink_is_fallback = false;
                m_current_device_id = normalized_id;
                return true;
            }
            if (LYRA_SINK_HAS_CAP(m_sink, set_output_device)) {
                if (int res = m_sink->set_output_device(m_sink, normalized_id.c_str());
                    res != 0) {
                    if (res == -2 && m_state == AudioEngineState::PLAYING) {
                        m_state = AudioEngineState::STOPPED;
                        m_pump_running = false;
                        m_last_error = AudioEngineError::DeviceUnavailable;
                        close_decoder_unlocked();
                        m_track_epoch.fetch_add(1, std::memory_order_release);
                        m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                        m_next_decoder.reset();
                        m_next_file_path.clear();
                        reset_stream_tracking_unlocked(0);
                        m_current_file_path.clear();
                        state_changed_to_stopped = true;
                    }
                    should_fail = true;
                }
            }
            if (!should_fail) {
                m_current_device_id = normalized_id;
            }
        }
        if (state_changed_to_stopped && m_pump_thread.joinable()) {
            if (m_pump_thread.get_id() != std::this_thread::get_id()) {
                m_pump_thread.join();
            }
        }
    }
    if (state_changed_to_stopped) {
        emit_state_event("audio_state_changed");
    }
    if (should_fail) {
        return false;
    }
    return true;
}

bool AudioEngine::restore_output_device(const std::string &device_id) {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    if (device_id.empty() || device_id.size() >= 512) {
        return false;
    }
    const std::string normalized_id = device_id;
    m_current_device_id = normalized_id;
    if (m_sink && LYRA_SINK_HAS_CAP(m_sink, set_output_device)) {
        m_sink->set_output_device(m_sink, normalized_id.c_str());
    }
    return true;
}

std::string AudioEngine::get_output_device() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_current_device_id;
}

bool AudioEngine::set_buffer_size_frames(uint32_t frames) {
    if (frames < MIN_BUFFER_SIZE_FRAMES || frames > MAX_BUFFER_SIZE_FRAMES) {
        return false;
    }
    bool state_changed_to_stopped = false;
    bool should_fail = false;
    {
        std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
        {
            std::lock_guard<std::recursive_mutex> lock(m_mutex);
            if (LYRA_SINK_HAS_CAP(m_sink, set_buffer_size_frames)) {
                if (int res = m_sink->set_buffer_size_frames(m_sink, frames);
                    res != 0) {
                    if (res == -2 && m_state == AudioEngineState::PLAYING) {
                        m_state = AudioEngineState::STOPPED;
                        m_pump_running = false;
                        m_last_error = AudioEngineError::DeviceUnavailable;
                        close_decoder_unlocked();
                        m_track_epoch.fetch_add(1, std::memory_order_release);
                        m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                        m_next_decoder.reset();
                        m_next_file_path.clear();
                        reset_stream_tracking_unlocked(0);
                        m_current_file_path.clear();
                        state_changed_to_stopped = true;
                    }
                    should_fail = true;
                }
            }
            if (!should_fail) {
                m_buffer_size_frames = frames;
            }
        }
        if (state_changed_to_stopped && m_pump_thread.joinable()) {
            if (m_pump_thread.get_id() != std::this_thread::get_id()) {
                m_pump_thread.join();
            }
        }
    }
    if (state_changed_to_stopped) {
        emit_state_event("audio_state_changed");
    }
    if (should_fail) {
        return false;
    }
    return true;
}

uint32_t AudioEngine::get_buffer_size_frames() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_buffer_size_frames;
}

bool AudioEngine::set_exclusive_mode(bool exclusive) {
    bool state_changed_to_stopped = false;
    bool should_fail = false;
    {
        std::lock_guard<std::mutex> lifecycle_lock(m_lifecycle_mutex);
        {
            std::lock_guard<std::recursive_mutex> lock(m_mutex);
            if (LYRA_SINK_HAS_CAP(m_sink, set_exclusive_mode)) {
                if (int res = m_sink->set_exclusive_mode(m_sink, exclusive ? 1 : 0);
                    res != 0) {
                    if (res == -2 && m_state == AudioEngineState::PLAYING) {
                        m_state = AudioEngineState::STOPPED;
                        m_pump_running = false;
                        m_last_error = AudioEngineError::DeviceUnavailable;
                        close_decoder_unlocked();
                        m_track_epoch.fetch_add(1, std::memory_order_release);
                        m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                        m_next_decoder.reset();
                        m_next_file_path.clear();
                        reset_stream_tracking_unlocked(0);
                        m_current_file_path.clear();
                        state_changed_to_stopped = true;
                    }
                    should_fail = true;
                }
            }
            if (!should_fail) {
                m_exclusive_mode = exclusive;
            }
        }
        if (state_changed_to_stopped && m_pump_thread.joinable()) {
            if (m_pump_thread.get_id() != std::this_thread::get_id()) {
                m_pump_thread.join();
            }
        }
    }
    if (state_changed_to_stopped) {
        emit_state_event("audio_state_changed");
    }
    if (should_fail) {
        return false;
    }
    return true;
}

bool AudioEngine::get_exclusive_mode() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_exclusive_mode;
}

bool AudioEngine::seek(double position_seconds, bool relative) {
    std::optional<nlohmann::json> track_changed_snap;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if (m_state == AudioEngineState::STOPPED || !m_decoder || !m_decoder->is_open()) return false;

        double target_pos = relative ? (get_position() + position_seconds) : position_seconds;
        if (target_pos < 0.0) target_pos = 0.0;
        double dur = m_pending_transitions.empty() ? get_duration() : m_decoder->get_duration();
        if (dur > 0.0 && target_pos > dur) {
            target_pos = dur;
        }

        if (!m_decoder->seek_seconds(target_pos)) {
            return false;
        }

        bool committed_pending = false;
        if (!m_pending_transitions.empty()) {
            PendingGaplessTransition latest = std::move(m_pending_transitions.back());
            m_pending_transitions.clear();
            m_current_file_path = std::move(latest.incoming_file_path);
            m_total_frames = latest.incoming_total_frames;
            m_track_epoch.fetch_add(1, std::memory_order_release);
            committed_pending = true;
        }

        reset_stream_tracking_unlocked(m_decoder->get_current_frame());
        {
            // Serialize epoch bump + sink flush against pump_loop's write_pcm so
            // pre-seek PCM chunks cannot land in a freshly flushed sink.
            std::lock_guard<std::mutex> io_lock(m_sink_io_mutex);
            m_seek_epoch.fetch_add(1, std::memory_order_acq_rel);
            if (LYRA_SINK_HAS_CAP(m_sink, flush)) {
                m_sink->flush(m_sink);
            }
        }
        if (committed_pending) {
            track_changed_snap = get_state_json_unlocked(0);
        }
    }
    if (track_changed_snap.has_value()) {
        emit_event_with_data("audio_track_changed", *track_changed_snap);
    }
    emit_state_event("audio_seek");
    return true;
}

bool AudioEngine::set_volume(float volume) {
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if (volume < 0.0f) volume = 0.0f;
        if (volume > 1.0f) volume = 1.0f;
        m_volume = volume;
        if (LYRA_SINK_HAS_CAP(m_sink, set_volume)) {
            m_sink->set_volume(m_sink, volume);
        }
    }
    emit_state_event("audio_volume_changed");
    return true;
}

bool AudioEngine::is_custom_sink_set() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_custom_sink_set;
}

AudioEngineState AudioEngine::get_state_enum() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_state;
}

AudioEngineError AudioEngine::get_last_error() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_last_error;
}

std::string AudioEngine::get_state_string() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    switch (m_state) {
        case AudioEngineState::PLAYING:
            return "PLAYING";
        case AudioEngineState::PAUSED:
            return "PAUSED";
        case AudioEngineState::STOPPED:
        default:
            return "STOPPED";
    }
}

double AudioEngine::compute_position_unlocked(uint32_t buffered) const {
    if (m_sample_rate == 0) return 0.0;
    uint64_t played_stream =
        (m_stream_written_frames > buffered) ? (m_stream_written_frames - buffered) : 0;
    uint64_t played_in_track =
        (played_stream > m_reported_track_start_stream_frame)
            ? (played_stream - m_reported_track_start_stream_frame)
            : 0;
    uint64_t audible_frame = m_reported_track_base_frame + played_in_track;
    if (!m_pending_transitions.empty() && m_total_frames > 0 && audible_frame > m_total_frames) {
        audible_frame = m_total_frames;
    }
    return static_cast<double>(audible_frame) / static_cast<double>(m_sample_rate);
}

double AudioEngine::get_position() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    if (m_sample_rate == 0) return 0.0;
    uint32_t buffered = LYRA_SINK_HAS_CAP(m_sink, get_buffered_frames) ? m_sink->get_buffered_frames(m_sink) : 0;
    return compute_position_unlocked(buffered);
}

double AudioEngine::get_duration() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    if (m_sample_rate == 0) return 0.0;
    return static_cast<double>(m_total_frames) / static_cast<double>(m_sample_rate);
}

float AudioEngine::get_volume() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_volume;
}

std::string AudioEngine::get_current_file_path() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_current_file_path;
}

bool AudioEngine::is_decoder_open() const { // basically build for testing
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return m_decoder != nullptr && m_decoder->is_open();
}

nlohmann::json AudioEngine::get_state_json_unlocked(std::optional<uint32_t> buffered_override) const {
    nlohmann::json j;
    switch (m_state) {
        case AudioEngineState::PLAYING:
            j["state"] = "PLAYING";
            break;
        case AudioEngineState::PAUSED:
            j["state"] = "PAUSED";
            break;
        case AudioEngineState::STOPPED:
        default:
            j["state"] = "STOPPED";
            break;
    }
    j["file_path"] = m_current_file_path;
    j["next_file_path"] = get_next_file_path();
    j["device_id"] = m_current_device_id;
    uint32_t buffered = buffered_override.has_value()
                            ? *buffered_override
                            : (LYRA_SINK_HAS_CAP(m_sink, get_buffered_frames)
                                   ? m_sink->get_buffered_frames(m_sink)
                                   : 0);
    j["position"] = compute_position_unlocked(buffered);
    j["duration"] = get_duration();
    j["volume"] = m_volume;
    j["buffer_size_frames"] = m_buffer_size_frames;
    j["exclusive_mode"] = m_exclusive_mode;
    bool exclusive_active = false;
    if (LYRA_SINK_HAS_CAP(m_sink, is_exclusive_mode_active)) {
        exclusive_active = (m_sink->is_exclusive_mode_active(m_sink) != 0);
    }
    j["exclusive_mode_active"] = exclusive_active;
    return j;
}

nlohmann::json AudioEngine::get_state_json() const {
    std::lock_guard<std::recursive_mutex> lock(m_mutex);
    return get_state_json_unlocked();
}

void AudioEngine::advance_pending_transitions_unlocked(
    std::vector<nlohmann::json> &track_changed_snapshots,
    std::optional<uint32_t> buffered_override) {
    if (m_pending_transitions.empty()) {
        return;
    }
    uint32_t buffered = buffered_override.has_value()
                            ? *buffered_override
                            : (LYRA_SINK_HAS_CAP(m_sink, get_buffered_frames)
                                   ? m_sink->get_buffered_frames(m_sink)
                                   : 0);
    uint64_t played_stream =
        (m_stream_written_frames > buffered) ? (m_stream_written_frames - buffered) : 0;
    while (!m_pending_transitions.empty() &&
           played_stream >= m_pending_transitions.front().boundary_stream_frame) {
        PendingGaplessTransition tr = std::move(m_pending_transitions.front());
        m_pending_transitions.pop_front();
        m_current_file_path = std::move(tr.incoming_file_path);
        m_total_frames = tr.incoming_total_frames;
        m_reported_track_start_stream_frame = tr.boundary_stream_frame;
        m_reported_track_base_frame = 0;
        m_current_frame = (played_stream > tr.boundary_stream_frame)
                              ? (played_stream - tr.boundary_stream_frame)
                              : 0;
        m_track_epoch.fetch_add(1, std::memory_order_release);
        track_changed_snapshots.push_back(get_state_json_unlocked(buffered));
    }
}

void AudioEngine::emit_event_with_data(const std::string &event_name,
                                       const nlohmann::json &state_data,
                                       const std::string &error_detail) {
    EventCallbackFunc cb;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if (!m_event_callback) return;
        cb = m_event_callback;
    }

    nlohmann::json event;
    event["event"] = event_name;
    event["data"] = state_data;
    if (event_name == "audio_device_unavailable") {
        event["data"]["error"] = "DeviceUnavailable";
    } else if (event_name == "audio_error") {
        event["data"]["error"] = "DecoderFailure";
        if (!error_detail.empty()) {
            event["data"]["message"] = error_detail;
        }
    }

    cb(event.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace));
}

// TODO(hotplug): Subscribe to sink/backend device hotplug notifications and emit "audio_devices_changed" / "audio_device_disconnected" events so the UI can dynamically update its device list.
void AudioEngine::emit_state_event(const std::string &event_name, const std::string &error_detail) {
    EventCallbackFunc cb;
    nlohmann::json state_data;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        if (!m_event_callback) return;
        cb = m_event_callback;
        state_data = get_state_json_unlocked();
    }

    nlohmann::json event;
    event["event"] = event_name;
    event["data"] = std::move(state_data);
    if (event_name == "audio_device_unavailable") {
        event["data"]["error"] = "DeviceUnavailable";
    } else if (event_name == "audio_error") {
        event["data"]["error"] = "DecoderFailure";
        if (!error_detail.empty()) {
            event["data"]["message"] = error_detail;
        }
    }

    cb(event.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace));
}

void AudioEngine::pump_loop() {
    const uint32_t chunk_frames = 512;
    uint8_t current_channels = 2;
    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        current_channels = m_channels > 0 ? m_channels : 2;
    }
    std::vector<float> buffer(chunk_frames * current_channels);

    while (m_pump_running) {

        uint32_t frames_read = 0;
        bool is_paused = false;
        uint64_t chunk_epoch = 0;
        { // LOCK
            std::lock_guard<std::recursive_mutex> lock(m_mutex);

            if (m_state == AudioEngineState::PAUSED) {
                // PAUSED, sleep outside the lock for 20ms then continue
                is_paused = true;
            } else if (m_state != AudioEngineState::PLAYING || !m_decoder || !m_pump_running) {
                // STOPPED or encountered error
                break;
            } else {
                current_channels = m_channels > 0 ? m_channels : 2;
                if (buffer.size() < chunk_frames * current_channels) {
                    buffer.resize(chunk_frames * current_channels);
                }
                frames_read = m_decoder->read_pcm_frames(buffer.data(), chunk_frames); // Amount of frames reads in this pump
                chunk_epoch = m_seek_epoch.load(std::memory_order_acquire);            // Record the seek epoch when this chunk decoded
            }
        } // LOCK END

        if (is_paused) {
            std::this_thread::sleep_for(std::chrono::milliseconds(20)); // There will be a MAX delay of 20ms for resuming
            continue;
        }

        if (frames_read == 0) {
            // Check if we've reached the end of the track
            // <- OR ->
            // DUE TO some error that caused decoder reads 0 frame in this pump
            bool decoder_error = false;
            std::string decoder_error_msg;
            bool has_next = false;
            bool should_fail = false;
            bool spec_changed = false;
            bool seek_interrupted = false;
            uint32_t next_sample_rate = 0;
            uint8_t next_channels = 0;
            std::vector<nlohmann::json> track_changed_snapshots;

            {
                std::lock_guard<std::recursive_mutex> lock(m_mutex);
                if (m_seek_epoch.load(std::memory_order_acquire) != chunk_epoch) {
                    seek_interrupted = true;
                } else if (m_decoder && m_decoder->has_read_error()) {
                    decoder_error = true;
                    decoder_error_msg = m_decoder->get_last_error();
                    m_state = AudioEngineState::STOPPED;
                    m_pump_running = false;
                    m_last_error = AudioEngineError::DecoderFailure;
                    if (LYRA_SINK_HAS_CAP(m_sink, stop)) m_sink->stop(m_sink);
                    m_track_epoch.fetch_add(1, std::memory_order_release);
                    m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                    close_decoder_unlocked();
                    m_next_decoder.reset();
                    m_next_file_path.clear();
                    reset_stream_tracking_unlocked(0);
                    cleanup_retired_sinks_unlocked();
                } else if (m_next_decoder && m_next_decoder->is_open()) { // If next decoder is ready
                    next_sample_rate = m_next_decoder->get_sample_rate();
                    next_channels = m_next_decoder->get_channels();
                    if (next_sample_rate != m_sample_rate || next_channels != m_channels) {
                        spec_changed = true;
                    } else {
                        // Same spec: seamless gapless decoder swap without drain or reopen.
                        // Defer audio_track_changed and reported metadata swap until the
                        // outgoing track's frames buffered in the sink have actually played out.
                        m_decoder = std::move(m_next_decoder);
                        std::string incoming_path = std::move(m_next_file_path);
                        m_next_file_path.clear();
                        m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                        uint64_t incoming_total_frames = m_decoder->get_total_frames();
                        m_seek_epoch.fetch_add(1, std::memory_order_acq_rel);
                        has_next = true;
                        if (buffer.size() < chunk_frames * m_channels) {
                            buffer.resize(chunk_frames * m_channels);
                        }
                        m_pending_transitions.push_back(PendingGaplessTransition{
                            m_stream_written_frames,
                            std::move(incoming_path),
                            incoming_total_frames});
                        advance_pending_transitions_unlocked(track_changed_snapshots);
                    }
                }
            }

            if (seek_interrupted) {
                continue;
            }

            if (decoder_error) {
                emit_state_event("audio_error", decoder_error_msg);
                emit_state_event("audio_state_changed");
                break;
            }

            if (has_next) {
                for (const auto &snap : track_changed_snapshots) {
                    emit_event_with_data("audio_track_changed", snap);
                }
                continue;
            }

            // Either no next track yet, OR next track has a different audio spec.
            // In both cases, we must drain the current sink buffer to hardware output.
            uint32_t last_remaining = 0;
            int stall_count = 0;
            while (m_pump_running) {
                bool is_drain_paused = false;
                bool drain_done = false;
                std::vector<nlohmann::json> drain_track_events;
                {
                    std::lock_guard<std::recursive_mutex> lock(m_mutex);
                    if (m_seek_epoch.load(std::memory_order_acquire) != chunk_epoch) {
                        seek_interrupted = true;
                        drain_done = true;
                    } else if (m_state == AudioEngineState::PAUSED) {
                        is_drain_paused = true;
                    } else if (m_state != AudioEngineState::PLAYING || !m_pump_running) {
                        drain_done = true;
                    } else {
                        // If a next track was preloaded during draining, check if spec changed
                        if (!spec_changed && m_next_decoder && m_next_decoder->is_open()) {
                            next_sample_rate = m_next_decoder->get_sample_rate();
                            next_channels = m_next_decoder->get_channels();
                            if (next_sample_rate == m_sample_rate && next_channels == m_channels) {
                                // Same spec arrived late: swap decoder immediately and defer event
                                // until remaining outgoing frames finish playing out.
                                m_decoder = std::move(m_next_decoder);
                                std::string incoming_path = std::move(m_next_file_path);
                                m_next_file_path.clear();
                                m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                                uint64_t incoming_total_frames = m_decoder->get_total_frames();
                                m_seek_epoch.fetch_add(1, std::memory_order_acq_rel);
                                has_next = true;
                                drain_done = true;
                                if (buffer.size() < chunk_frames * m_channels) {
                                    buffer.resize(chunk_frames * m_channels);
                                }
                                m_pending_transitions.push_back(PendingGaplessTransition{
                                    m_stream_written_frames,
                                    std::move(incoming_path),
                                    incoming_total_frames});
                                advance_pending_transitions_unlocked(drain_track_events);
                            } else {
                                spec_changed = true;
                            }
                        }

                        if (!drain_done) {
                            if (!LYRA_SINK_HAS_CAP(m_sink, get_buffered_frames)) {
                                advance_pending_transitions_unlocked(drain_track_events, 0);
                                drain_done = true;
                            } else {
                                uint32_t remaining = m_sink->get_buffered_frames(m_sink);
                                advance_pending_transitions_unlocked(drain_track_events, remaining);
                                if (remaining == 0) {
                                    drain_done = true;
                                } else if (remaining == last_remaining) {
                                    stall_count++;
                                    if (stall_count > 100) { // 500ms without progress, hardware stopped consuming
                                        drain_done = true;
                                    }
                                } else {
                                    stall_count = 0;
                                    last_remaining = remaining;
                                }
                            }
                        }
                    }
                }

                for (const auto &snap : drain_track_events) {
                    emit_event_with_data("audio_track_changed", snap);
                }

                if (drain_done || seek_interrupted || has_next) {
                    break;
                }

                if (is_drain_paused) {
                    stall_count = 0;
                    std::this_thread::sleep_for(std::chrono::milliseconds(20));
                    continue;
                }

                std::this_thread::sleep_for(std::chrono::milliseconds(5));
            }

            if (seek_interrupted) {
                continue;
            }

            if (has_next) {
                continue;
            }

            // If we drained for a cross-spec next track (or one arrived during drain):
            std::optional<nlohmann::json> cross_spec_snap;
            {
                std::lock_guard<std::recursive_mutex> lock(m_mutex);
                if (m_seek_epoch.load(std::memory_order_acquire) != chunk_epoch) {
                    seek_interrupted = true;
                } else if (m_pump_running && m_state == AudioEngineState::PLAYING && m_next_decoder &&
                           m_next_decoder->is_open()) {
                    m_decoder = std::move(m_next_decoder);
                    m_track_epoch.fetch_add(1, std::memory_order_release);
                    m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                    m_current_file_path = m_next_file_path;
                    m_next_file_path.clear();
                    m_sample_rate = m_decoder->get_sample_rate();
                    m_channels = m_decoder->get_channels();
                    m_total_frames = m_decoder->get_total_frames();
                    reset_stream_tracking_unlocked(0);
                    m_seek_epoch.fetch_add(1, std::memory_order_acq_rel);
                    if (buffer.size() < chunk_frames * m_channels) {
                        buffer.resize(chunk_frames * m_channels);
                    }

                    LyraAudioSpec new_spec{};
                    new_spec.sample_rate = m_sample_rate;
                    new_spec.channels = m_channels;
                    new_spec.format = LYRA_AUDIO_FORMAT_F32;

                    if (int open_res = (LYRA_SINK_HAS_CAP(m_sink, open)) ? m_sink->open(m_sink, &new_spec) : -1;
                        open_res != 0) {
                        m_pump_running = false;
                        m_state = AudioEngineState::STOPPED;
                        m_last_error = AudioEngineError::DeviceUnavailable;
                        close_decoder_unlocked();
                        if (LYRA_SINK_HAS_CAP(m_sink, stop)) m_sink->stop(m_sink);
                        cleanup_retired_sinks_unlocked();
                        should_fail = true;
                    } else {
                        if (LYRA_SINK_HAS_CAP(m_sink, set_volume)) {
                            m_sink->set_volume(m_sink, m_volume);
                        }
                        if (int start_res = (LYRA_SINK_HAS_CAP(m_sink, start)) ? m_sink->start(m_sink) : 0;
                            start_res != 0) {
                            m_pump_running = false;
                            m_state = AudioEngineState::STOPPED;
                            m_last_error = AudioEngineError::DeviceUnavailable;
                            close_decoder_unlocked();
                            if (LYRA_SINK_HAS_CAP(m_sink, stop)) m_sink->stop(m_sink);
                            cleanup_retired_sinks_unlocked();
                            should_fail = true;
                        } else {
                            has_next = true;
                            cross_spec_snap = get_state_json_unlocked(0);
                        }
                    }
                }
            }

            if (seek_interrupted) {
                continue;
            }

            if (should_fail) {
                emit_state_event("audio_device_unavailable");
                emit_state_event("audio_state_changed");
                break;
            }

            if (has_next) {
                if (cross_spec_snap.has_value()) {
                    emit_event_with_data("audio_track_changed", *cross_spec_snap);
                } else {
                    emit_state_event("audio_track_changed");
                }
                continue;
            }

            bool should_emit_ended = false;
            {
                std::lock_guard<std::recursive_mutex> lock(m_mutex);
                if (m_seek_epoch.load(std::memory_order_acquire) != chunk_epoch) {
                    seek_interrupted = true;
                } else if (m_pump_running && m_state == AudioEngineState::PLAYING) {
                    m_state = AudioEngineState::STOPPED;
                    m_pump_running = false;
                    m_track_epoch.fetch_add(1, std::memory_order_release);
                    m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                    if (LYRA_SINK_HAS_CAP(m_sink, stop)) m_sink->stop(m_sink);
                    close_decoder_unlocked();
                    m_next_decoder.reset();
                    m_next_file_path.clear();
                    m_pending_transitions.clear();
                    cleanup_retired_sinks_unlocked();
                    should_emit_ended = true;
                }
            }

            if (seek_interrupted) {
                continue;
            }

            if (should_emit_ended) {
                emit_state_event("audio_ended");
            }
            break;
        } // END OF <-` if (frames_read == 0){} `->

        // Natural Backpressure !
        uint32_t frames_written_total = 0; // The frames successfully written into the sink
        while (frames_written_total < frames_read && m_pump_running) {
            LyraAudioSink *sink = nullptr;
            { // LOCK
                std::lock_guard<std::recursive_mutex> lock(m_mutex);
                if (m_state != AudioEngineState::PLAYING ||
                    m_seek_epoch.load(std::memory_order_acquire) != chunk_epoch) {
                    // A New seek happened or status changed, abandon this chunk
                    break;
                }
                sink = m_sink;
            } // LOCK END

            const float *src = buffer.data() + (frames_written_total * current_channels);
            uint32_t to_write = frames_read - frames_written_total;

            if (!LYRA_SINK_HAS_CAP(sink, write_pcm)) { // `sink` or `sink->write_pcm` broken
                bool should_emit_events = false;
                {
                    std::lock_guard<std::recursive_mutex> lock(m_mutex);
                    m_pump_running = false;
                    m_state = AudioEngineState::STOPPED;
                    m_track_epoch.fetch_add(1, std::memory_order_release);
                    m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                    m_last_error = AudioEngineError::DeviceUnavailable;
                    close_decoder_unlocked();
                    m_next_decoder.reset();
                    m_next_file_path.clear();
                    reset_stream_tracking_unlocked(0);
                    cleanup_retired_sinks_unlocked();
                    if (LYRA_SINK_HAS_CAP(m_sink, stop)) {
                        m_sink->stop(m_sink);
                    }
                    should_emit_events = true;
                }
                if (should_emit_events) {
                    emit_state_event("audio_device_unavailable");
                    emit_state_event("audio_state_changed");
                }
                break;
            }

            int written = 0;
            bool abandoned = false;
            {
                // Guard write_pcm with m_sink_io_mutex and re-verify seek epoch right before
                // writing so pre-seek PCM can never be injected into a freshly flushed sink.
                std::lock_guard<std::mutex> io_lock(m_sink_io_mutex);
                if (!m_pump_running.load(std::memory_order_acquire) ||
                    m_seek_epoch.load(std::memory_order_acquire) != chunk_epoch) {
                    abandoned = true;
                } else {
                    written = sink->write_pcm(sink, src, to_write);
                }
            }
            if (abandoned) {
                break;
            }

            if (written > 0) {
                frames_written_total += static_cast<uint32_t>(written);
                std::vector<nlohmann::json> track_changed_snapshots;
                {
                    std::lock_guard<std::recursive_mutex> lock(m_mutex);
                    if (m_seek_epoch.load(std::memory_order_acquire) == chunk_epoch) {
                        m_stream_written_frames += static_cast<uint32_t>(written);
                        m_current_frame += static_cast<uint32_t>(written);
                        if (!m_pending_transitions.empty()) {
                            advance_pending_transitions_unlocked(track_changed_snapshots);
                        }
                    }
                }
                for (const auto &snap : track_changed_snapshots) {
                    emit_event_with_data("audio_track_changed", snap);
                }
            } else if (written < 0) {
                // Sink error, or the device disconnected
                bool should_emit_events = false;
                {
                    std::lock_guard<std::recursive_mutex> lock(m_mutex);
                    m_pump_running = false;
                    m_state = AudioEngineState::STOPPED;
                    m_track_epoch.fetch_add(1, std::memory_order_release);
                    m_preload_epoch.fetch_add(1, std::memory_order_acq_rel);
                    m_last_error = AudioEngineError::DeviceUnavailable;
                    close_decoder_unlocked();
                    m_next_decoder.reset();
                    m_next_file_path.clear();
                    reset_stream_tracking_unlocked(0);
                    cleanup_retired_sinks_unlocked();
                    if (LYRA_SINK_HAS_CAP(m_sink, stop)) {
                        m_sink->stop(m_sink);
                    }
                    should_emit_events = true;
                }
                if (should_emit_events) {
                    emit_state_event("audio_device_unavailable");
                    emit_state_event("audio_state_changed");
                }
                break;
            } else {
                // written == 0, Buffer IS Full. Still check if outgoing gapless frames drained.
                std::vector<nlohmann::json> track_changed_snapshots;
                {
                    std::lock_guard<std::recursive_mutex> lock(m_mutex);
                    if (!m_pending_transitions.empty() &&
                        m_seek_epoch.load(std::memory_order_acquire) == chunk_epoch) {
                        advance_pending_transitions_unlocked(track_changed_snapshots);
                    }
                }
                for (const auto &snap : track_changed_snapshots) {
                    emit_event_with_data("audio_track_changed", snap);
                }
                std::this_thread::sleep_for(std::chrono::milliseconds(2));
            }
        }

        if (!m_pump_running) {
            break;
        }
    }

    {
        std::lock_guard<std::recursive_mutex> lock(m_mutex);
        cleanup_retired_sinks_unlocked();
    }
}

} // namespace lyra
