# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import ctypes
import json
import os
import random
import struct
import subprocess
import threading
import time
import unittest
import wave

from base_test_case import BaseLyraTestCase

EVENT_CALLBACK_TYPE = ctypes.CFUNCTYPE(None, ctypes.c_char_p, ctypes.c_void_p)


class TestAudioEngineHardening(BaseLyraTestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.lib.lyra_register_event_callback.argtypes = [
            EVENT_CALLBACK_TYPE,
            ctypes.c_void_p,
        ]
        cls.lib.lyra_register_event_callback.restype = None

        cls.wav_a = os.path.abspath(os.path.join(cls.test_db_dir, "hardening_a.wav"))
        cls.wav_b = os.path.abspath(os.path.join(cls.test_db_dir, "hardening_b.wav"))
        cls.gapless_t1 = os.path.abspath(
            os.path.join(cls.test_db_dir, "gapless_t1.wav")
        )
        cls.gapless_t2 = os.path.abspath(
            os.path.join(cls.test_db_dir, "gapless_t2.wav")
        )

        # Keep clips comfortably longer than max seek (2.1 s) + LocalAudioSink's
        # 2.0 s read-ahead ring buffer so M10 does not cross EOF mid-preload on
        # live audio backends and trigger an intentional stale-preload rejection.
        cls._create_wav(cls.wav_a, duration_sec=6.0, sample_rate=44100, channels=2)
        cls._create_wav(cls.wav_b, duration_sec=6.0, sample_rate=44100, channels=2)
        cls._create_wav(cls.gapless_t1, duration_sec=1.5, sample_rate=44100, channels=2)
        cls._create_wav(cls.gapless_t2, duration_sec=0.6, sample_rate=44100, channels=2)

    @classmethod
    def _create_wav(cls, filepath, duration_sec=2.0, sample_rate=44100, channels=2):
        with wave.open(filepath, "w") as wav_file:
            wav_file.setnchannels(channels)
            wav_file.setsampwidth(2)
            wav_file.setframerate(sample_rate)
            num_frames = int(sample_rate * duration_sec)
            frame = struct.pack("<h", 4000) * channels
            wav_file.writeframes(frame * num_frames)

    def tearDown(self):
        self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
        self.dispatch("audio.stop", {})

    # ------------------------------------------------------------------
    # [C6] Concurrent play() / stop() lifecycle serialization
    # ------------------------------------------------------------------

    def test_concurrent_play_and_stop_serialization(self):
        """
        [C6] Hammer audio.play() and audio.stop() concurrently from multiple
        threads. With m_lifecycle_mutex serializing play/stop/set_sink,
        concurrent play() calls must never overwrite a joinable m_pump_thread
        or crash with std::terminate().
        """
        errors = []
        missing_path = os.path.abspath(
            os.path.join(self.test_db_dir, "does_not_exist.wav")
        )
        paths = [self.wav_a, self.wav_b, missing_path]

        def worker(tid):
            rng = random.Random(1000 + tid)
            try:
                for i in range(25):
                    if i % 3 == 0:
                        res = self.dispatch("audio.stop", {})
                        if res.get("code") != 200:
                            errors.append(f"t{tid} stop failed: {res}")
                    else:
                        target = paths[rng.randrange(len(paths))]
                        res = self.dispatch("audio.play", {"file_path": target})
                        if target == missing_path:
                            if res.get("code") == 200:
                                errors.append(f"t{tid} missing path unexpectedly succeeded")
                        else:
                            if res.get("code") != 200:
                                errors.append(f"t{tid} play failed: {res}")
                    time.sleep(0.002)
            except Exception as exc:
                errors.append(f"t{tid} exception: {exc}")

        threads = [threading.Thread(target=worker, args=(i,)) for i in range(6)]
        for t in threads:
            t.start()
        for t in threads:
            t.join(timeout=20.0)
            self.assertFalse(t.is_alive(), "Concurrent play/stop worker deadlocked")

        self.assertEqual(errors, [], f"Concurrent play/stop errors: {errors}")

        res_stop = self.dispatch("audio.stop", {})
        self.assertResponseCode(res_stop, 200)
        self.assertEqual(res_stop["data"]["state"], "STOPPED")

    # ------------------------------------------------------------------
    # [M9] Decoder error propagation -> audio_error (NOT audio_ended)
    # ------------------------------------------------------------------

    def test_corrupted_m4a_stream_emits_audio_error_not_audio_ended(self):
        """
        [M9] Playing an audio file whose container header opens cleanly but
        whose mid-stream AAC payload is corrupted must detect the fatal
        avcodec_send_packet/avcodec_receive_frame error and emit 'audio_error'
        instead of silently treating it as normal 'audio_ended'.
        """
        corrupt_m4a = os.path.abspath(
            os.path.join(self.test_db_dir, "corrupt_midstream.m4a")
        )
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "sine=frequency=440:duration=3.0",
                "-c:a",
                "aac",
                "-b:a",
                "128k",
                "-movflags",
                "+faststart",
                corrupt_m4a,
            ],
            check=True,
        )

        with open(corrupt_m4a, "rb") as f:
            data = bytearray(f.read())

        mdat_idx = data.find(b"mdat")
        self.assertGreater(mdat_idx, 0, "Generated M4A must contain an mdat box")
        # Leave the initial ~8KB of mdat untouched so open() and stream probing
        # succeed cleanly, then corrupt the remainder so mid-stream AAC frames
        # deterministically fail in avcodec_send_packet / avcodec_receive_frame.
        corrupt_start = mdat_idx + 8 + 8192
        self.assertLess(
            corrupt_start + 4096,
            len(data),
            "Generated M4A mdat too small for mid-stream corruption test",
        )
        for i in range(corrupt_start, len(data)):
            data[i] = 0xFF

        with open(corrupt_m4a, "wb") as f:
            f.write(data)

        events = []
        events_lock = threading.Lock()
        terminal_event = threading.Event()

        def on_event(json_ptr, _ud):
            if not json_ptr:
                return
            try:
                ev = json.loads(json_ptr.decode("utf-8"))
            except Exception:
                return
            with events_lock:
                events.append(ev)
                if ev.get("event") in ("audio_error", "audio_ended"):
                    terminal_event.set()

        c_cb = EVENT_CALLBACK_TYPE(on_event)
        self.lib.lyra_register_event_callback(c_cb, None)
        try:
            res_play = self.dispatch("audio.play", {"file_path": corrupt_m4a})
            self.assertResponseCode(
                res_play,
                200,
                f"Corrupt M4A should open cleanly before failing mid-stream: {res_play}",
            )

            fired = terminal_event.wait(timeout=5.0)
            self.assertTrue(
                fired,
                f"Expected audio_error event before timeout; received: {events}",
            )

            with events_lock:
                event_names = [e.get("event") for e in events]
                error_events = [e for e in events if e.get("event") == "audio_error"]

            self.assertIn(
                "audio_error",
                event_names,
                f"Corrupted stream must emit audio_error, got events: {event_names}",
            )
            self.assertNotIn(
                "audio_ended",
                event_names,
                f"Corrupted stream must NOT emit audio_ended, got events: {event_names}",
            )
            self.assertEqual(error_events[0]["data"].get("error"), "DecoderFailure")
            self.assertTrue(
                error_events[0]["data"].get("message"),
                f"audio_error should include FFmpeg error detail: {error_events[0]}",
            )
        finally:
            # Unregister (and drain any in-flight pump_loop callbacks) BEFORE
            # c_cb goes out of scope and its ctypes trampoline is freed.
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
            del c_cb

    # ------------------------------------------------------------------
    # [M10] preload_next outside m_mutex & seek-epoch safety
    # ------------------------------------------------------------------

    def test_preload_next_and_rapid_seek_epoch_safety(self):
        """
        [M10] Exercise concurrent preload_next(), rapid seeks, and state
        queries to verify lock scoping and seek-epoch synchronization under
        m_sink_io_mutex.
        """
        res = self.dispatch("audio.play", {"file_path": self.wav_a})
        self.assertResponseCode(res, 200)

        errors = []
        stop_flag = threading.Event()

        def preload_worker():
            try:
                for i in range(12):
                    if stop_flag.is_set():
                        break
                    target = self.wav_b if (i % 2 == 0) else self.wav_a
                    r = self.dispatch("audio.preload_next", {"file_path": target})
                    if r.get("code") != 200:
                        errors.append(f"preload_next failed: {r}")
                    time.sleep(0.005)
            except Exception as exc:
                errors.append(f"preload_worker exception: {exc}")

        def seek_worker():
            try:
                for pos in [0.2, 1.8, 0.5, 2.0, 0.1, 1.5, 0.9, 2.1, 0.3, 1.2]:
                    r = self.dispatch("audio.seek", {"position": pos})
                    if r.get("code") != 200:
                        errors.append(f"seek({pos}) failed: {r}")
                    time.sleep(0.004)
            except Exception as exc:
                errors.append(f"seek_worker exception: {exc}")

        def state_worker():
            try:
                for _ in range(30):
                    r = self.dispatch("audio.get_state", {})
                    if r.get("code") != 200:
                        errors.append(f"get_state failed: {r}")
                    time.sleep(0.002)
            except Exception as exc:
                errors.append(f"state_worker exception: {exc}")

        t_preload = threading.Thread(target=preload_worker)
        t_seek = threading.Thread(target=seek_worker)
        t_state = threading.Thread(target=state_worker)
        for t in (t_preload, t_seek, t_state):
            t.start()
        for t in (t_preload, t_seek, t_state):
            t.join(timeout=10.0)
            self.assertFalse(t.is_alive(), "M10 concurrency worker deadlocked")

        self.assertEqual(errors, [], f"M10 concurrency errors: {errors}")

        # Final deterministic seek must report the new target position accurately
        res_final_seek = self.dispatch("audio.seek", {"position": 1.6})
        self.assertResponseCode(res_final_seek, 200)
        self.assertAlmostEqual(res_final_seek["data"]["position"], 1.6, delta=0.25)

    # ------------------------------------------------------------------
    # [M11-Core] Gapless audio_track_changed timing & payload accuracy
    # ------------------------------------------------------------------

    def test_gapless_track_changed_deferred_until_outgoing_plays_out(self):
        """
        [M11-Core] When playing a 1.5s track1 followed by same-spec 0.6s track2:
        - Even though track1 is shorter than LocalAudioSink's 2s ring buffer and
          its decoder finishes in < 20ms, audio_track_changed must NOT fire
          immediately while track1's PCM is still buffered in the sink.
        - When audio_track_changed does fire, its data.file_path must accurately
          identify track2, position must be near 0.0, and audio_ended must fire
          only after track2 finishes playing out.
        """
        events = []
        events_lock = threading.Lock()
        track_changed_evt = threading.Event()
        ended_evt = threading.Event()
        track_changed_time = [None]

        def on_event(json_ptr, _ud):
            if not json_ptr:
                return
            try:
                ev = json.loads(json_ptr.decode("utf-8"))
            except Exception:
                return
            now = time.monotonic()
            with events_lock:
                events.append((now, ev))
                if ev.get("event") == "audio_track_changed" and track_changed_time[0] is None:
                    track_changed_time[0] = now
                    track_changed_evt.set()
                elif ev.get("event") == "audio_ended":
                    ended_evt.set()

        c_cb = EVENT_CALLBACK_TYPE(on_event)
        self.lib.lyra_register_event_callback(c_cb, None)
        try:
            play_start = time.monotonic()
            res_play = self.dispatch("audio.play", {"file_path": self.gapless_t1})
            self.assertResponseCode(res_play, 200)

            res_preload = self.dispatch("audio.preload_next", {"file_path": self.gapless_t2})
            self.assertResponseCode(res_preload, 200)

            # After 50ms, track1's decoder has already hit EOF into LocalAudioSink's
            # 2s ring buffer, yet track1 is still actively playing out (~1.45s left).
            # Reported current file_path must still be track1 and audio_track_changed
            # must NOT have fired yet.
            time.sleep(0.05)
            self.assertFalse(
                track_changed_evt.is_set(),
                "audio_track_changed fired prematurely (~2s early) before outgoing track played out",
            )
            mid_state = self.dispatch("audio.get_state", {})
            self.assertResponseCode(mid_state, 200)
            self.assertEqual(mid_state["data"]["file_path"], self.gapless_t1)

            # Wait for the real audible transition to track2
            self.assertTrue(
                track_changed_evt.wait(timeout=4.0),
                f"audio_track_changed never fired; events={events}",
            )
            elapsed_to_change = track_changed_time[0] - play_start
            # NullAudioSink (10x speed) takes ~0.15s for 1.5s track; LocalAudioSink takes ~1.5s.
            # In both backends, firing at < 0.10s indicates the premature buffer-swap bug.
            self.assertGreaterEqual(
                elapsed_to_change,
                0.10,
                f"audio_track_changed fired too early ({elapsed_to_change:.3f}s for 1.5s track1)",
            )

            with events_lock:
                tc_events = [
                    ev for _, ev in events if ev.get("event") == "audio_track_changed"
                ]
            self.assertEqual(len(tc_events), 1)
            self.assertEqual(tc_events[0]["data"]["file_path"], self.gapless_t2)
            self.assertEqual(tc_events[0]["data"]["state"], "PLAYING")
            self.assertLess(
                tc_events[0]["data"]["position"],
                0.35,
                f"Position at audio_track_changed should be near start of track2: {tc_events[0]}",
            )

            # Wait for track2 to finish and verify audio_ended fires after audio_track_changed
            self.assertTrue(
                ended_evt.wait(timeout=3.0),
                f"audio_ended never fired after gapless track2; events={events}",
            )
            with events_lock:
                ended_events = [ev for _, ev in events if ev.get("event") == "audio_ended"]
                tc_idx = next(
                    i
                    for i, (_, ev) in enumerate(events)
                    if ev.get("event") == "audio_track_changed"
                )
                end_idx = next(
                    i for i, (_, ev) in enumerate(events) if ev.get("event") == "audio_ended"
                )

            self.assertGreater(end_idx, tc_idx)
            self.assertEqual(ended_events[-1]["data"]["file_path"], self.gapless_t2)
        finally:
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
            del c_cb


if __name__ == "__main__":
    unittest.main()
