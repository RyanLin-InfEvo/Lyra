# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import concurrent.futures
import ctypes
import json
import os
import random
import sqlite3
import struct
import subprocess
import threading
import time
import wave
from base_test_case import BaseLyraTestCase

EVENT_CALLBACK_TYPE = ctypes.CFUNCTYPE(None, ctypes.c_char_p, ctypes.c_void_p)
OWNED_EVENT_CALLBACK_TYPE = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p)

class TestAudioEngine(BaseLyraTestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.lib.lyra_register_event_callback.argtypes = [EVENT_CALLBACK_TYPE, ctypes.c_void_p]
        cls.lib.lyra_register_event_callback.restype = None
        cls.lib.lyra_register_owned_event_callback.argtypes = [OWNED_EVENT_CALLBACK_TYPE, ctypes.c_void_p]
        cls.lib.lyra_register_owned_event_callback.restype = None

        cls.sample_wav_path = os.path.abspath(os.path.join(cls.test_db_dir, "sample.wav"))
        cls._create_sample_wav(cls.sample_wav_path, duration_sec=3)

        cls.short_wav_path = os.path.abspath(os.path.join(cls.test_db_dir, "short_sample.wav"))
        cls._create_sample_wav(cls.short_wav_path, duration_sec=0.2)

    @classmethod
    def _create_sample_wav(cls, filepath, duration_sec=3, sample_rate=44100):
        with wave.open(filepath, 'w') as wav_file:
            wav_file.setnchannels(1)
            wav_file.setsampwidth(2)
            wav_file.setframerate(sample_rate)
            num_samples = int(sample_rate * duration_sec)
            raw_data = bytearray()
            for i in range(num_samples):
                value = int(10000 * (i % 100) / 100)
                raw_data.extend(struct.pack('<h', value))
            wav_file.writeframes(raw_data)

    def test_audio_engine_commands(self):
        # 1. Get initial state
        res = self.dispatch("audio.get_state", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "STOPPED")

        # 2. Play audio file
        res = self.dispatch("audio.play", {"file_path": self.sample_wav_path})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PLAYING")

        # 3. Set volume
        res = self.dispatch("audio.set_volume", {"volume": 0.6})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["volume"], 0.6, places=2)

        # 4. Pause audio
        res = self.dispatch("audio.pause", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PAUSED")

        # 5. Resume audio
        res = self.dispatch("audio.resume", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PLAYING")

        # 6. Seek audio
        res = self.dispatch("audio.seek", {"position": 1.5})
        self.assertResponseCode(res, 200)
        self.assertGreaterEqual(res["data"]["position"], 1.4)

        # 7. Stop audio
        res = self.dispatch("audio.stop", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "STOPPED")

    def test_audio_seek_relative_and_absolute(self):
        # 1. Play 3s audio
        res = self.dispatch("audio.play", {"file_path": self.sample_wav_path})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PLAYING")

        # 2. Absolute seek: position = 1.0, relative = False
        res = self.dispatch("audio.seek", {"position": 1.0, "relative": False})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["position"], 1.0, delta=0.2)

        # 3. Parameter alias: position_seconds = 1.5
        res = self.dispatch("audio.seek", {"position_seconds": 1.5})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["position"], 1.5, delta=0.2)

        # 4. Relative seek forward: position = 0.5, relative = True
        res = self.dispatch("audio.seek", {"position": 0.5, "relative": True})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["position"], 2.0, delta=0.2)

        # 5. Relative seek backward: position = -0.8, relative = True
        res = self.dispatch("audio.seek", {"position": -0.8, "relative": True})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["position"], 1.2, delta=0.2)

        # 6. Boundary clamp (lower): position = -10.0, relative = True -> 0.0
        res = self.dispatch("audio.seek", {"position": -10.0, "relative": True})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["position"], 0.0, delta=0.2)

        # 7. Boundary clamp (upper): position = 100.0, relative = False -> duration (~3.0)
        res = self.dispatch("audio.seek", {"position": 100.0, "relative": False})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["position"], res["data"]["duration"], delta=0.2)

        # 8. Stop audio
        res = self.dispatch("audio.stop", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "STOPPED")

    def test_audio_play_with_start_position(self):
        # 1. Play with start_position = 1.5
        res = self.dispatch("audio.play", {"file_path": self.sample_wav_path, "start_position": 1.5})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PLAYING")
        self.assertGreaterEqual(res["data"]["position"], 1.4)

        # Stop
        res = self.dispatch("audio.stop", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "STOPPED")

        # 2. Play with start_position_seconds = 2.0
        res = self.dispatch("audio.play", {"file_path": self.sample_wav_path, "start_position_seconds": 2.0})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PLAYING")
        self.assertGreaterEqual(res["data"]["position"], 1.9)

        # Stop
        res = self.dispatch("audio.stop", {})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "STOPPED")

    def test_audio_play_with_track_id(self):
        # 1. Ingest asset
        res_ingest = self.dispatch("IngestAsset", {"source_path": self.sample_wav_path})
        self.assertResponseCode(res_ingest, 200)
        pcm_hash = res_ingest["data"]["audio"]["pcm_hash"]
        file_hash = res_ingest["data"]["asset"]["file_hash"]

        # 2. Create track
        res_track = self.dispatch("CreateTrack", {
            "title": "Track for Audio Engine Play",
            "pcm_hash": pcm_hash
        })
        self.assertResponseCode(res_track, 201)
        track_id = res_track["data"]["id"]

        # 3. Play via track_id
        res_play = self.dispatch("audio.play", {"track_id": track_id})
        self.assertResponseCode(res_play, 200)
        self.assertEqual(res_play["data"]["state"], "PLAYING")

        # 4. Stop
        res_stop = self.dispatch("audio.stop", {})
        self.assertResponseCode(res_stop, 200)

        # 5. Play via asset_id
        res_play_asset = self.dispatch("audio.play", {"asset_id": file_hash})
        self.assertResponseCode(res_play_asset, 200)
        self.assertEqual(res_play_asset["data"]["state"], "PLAYING")
        self.dispatch("audio.stop", {})

        # 6. Play via audio_id
        res_play_audio = self.dispatch("audio.play", {"audio_id": pcm_hash})
        self.assertResponseCode(res_play_audio, 200)
        self.assertEqual(res_play_audio["data"]["state"], "PLAYING")
        self.dispatch("audio.stop", {})

    def test_audio_event_callback(self):
        events_received = []

        def py_callback(json_event_ptr, user_data_ptr):
            if json_event_ptr:
                event_str = json_event_ptr.decode('utf-8')
                try:
                    events_received.append(json.loads(event_str))
                except Exception:
                    pass

        self._c_callback = EVENT_CALLBACK_TYPE(py_callback)
        self.lib.lyra_register_event_callback(self._c_callback, None)

        try:
            res = self.dispatch("audio.play", {"file_path": self.sample_wav_path})
            self.assertResponseCode(res, 200)
            time.sleep(0.1)

            res = self.dispatch("audio.stop", {})
            self.assertResponseCode(res, 200)

            self.assertGreater(len(events_received), 0, "Should receive audio events via C callback")
        finally:
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
            self._c_callback = None

    def test_owned_audio_event_callback_transfers_string_ownership(self):
        owned_events = []
        borrowed_events = []
        raw_pointers = []
        observed_user_data = []
        sentinel_ud = 0x1234

        def py_owned_callback(json_event_ptr, user_data_ptr):
            observed_user_data.append(user_data_ptr)
            if json_event_ptr:
                raw_pointers.append(json_event_ptr)

        def py_borrowed_callback(json_event_ptr, user_data_ptr):
            if json_event_ptr:
                borrowed_events.append(json.loads(json_event_ptr.decode("utf-8")))

        self._owned_c_callback = OWNED_EVENT_CALLBACK_TYPE(py_owned_callback)
        self._borrowed_c_callback = EVENT_CALLBACK_TYPE(py_borrowed_callback)
        self.lib.lyra_register_owned_event_callback(
            self._owned_c_callback, ctypes.c_void_p(sentinel_ud)
        )
        self.lib.lyra_register_event_callback(self._borrowed_c_callback, None)

        try:
            # 1. Both borrowed and owned callbacks coexist and receive events
            res = self.dispatch("audio.set_volume", {"volume": 0.42})
            self.assertResponseCode(res, 200)

            self.assertGreater(len(raw_pointers), 0, "Should receive owned event pointer")
            self.assertGreater(len(borrowed_events), 0, "Should receive borrowed event")
            self.assertTrue(
                all(ud == sentinel_ud for ud in observed_user_data),
                f"Expected user_data={sentinel_ud:#x}, got {observed_user_data}",
            )

            while raw_pointers:
                ptr = raw_pointers.pop(0)
                try:
                    event_str = ctypes.cast(ptr, ctypes.c_char_p).value.decode("utf-8")
                    owned_events.append(json.loads(event_str))
                finally:
                    self.lib.lyra_free_string(ptr)

            self.assertTrue(
                any(ev.get("event") == "audio_volume_changed" for ev in owned_events),
                f"Expected audio_volume_changed event, got: {owned_events}",
            )

            # 2. Unregistering borrowed callback leaves owned callback active
            borrowed_before = len(borrowed_events)
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
            res2 = self.dispatch("audio.set_volume", {"volume": 0.55})
            self.assertResponseCode(res2, 200)
            self.assertEqual(len(borrowed_events), borrowed_before)
            self.assertGreater(len(raw_pointers), 0, "Owned callback must remain active")

            while raw_pointers:
                ptr = raw_pointers.pop(0)
                self.lib.lyra_free_string(ptr)

            # 3. Unregistering owned callback stops subsequent delivery
            self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)
            res3 = self.dispatch("audio.set_volume", {"volume": 0.65})
            self.assertResponseCode(res3, 200)
            self.assertEqual(
                len(raw_pointers), 0, "Unregistered owned callback must not receive events"
            )
        finally:
            self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
            while raw_pointers:
                self.lib.lyra_free_string(raw_pointers.pop())
            self._owned_c_callback = None
            self._borrowed_c_callback = None

    def test_reinit_clears_stale_callbacks_before_destroying_router(self):
        """
        Simulate Flutter Hot Restart: lyra_init() is called again while an
        existing Router and registered callbacks are still active (without
        prior lyra_deinit()). Destroying the old Router/AudioEngine must NOT
        invoke the stale callbacks, nor should the new Router retain them.
        """
        borrowed_calls = []
        owned_calls = []

        def on_borrowed(json_bytes, _user_data):
            borrowed_calls.append(json_bytes.decode("utf-8") if json_bytes else "")

        def on_owned(json_ptr, _user_data):
            try:
                if json_ptr:
                    owned_calls.append(ctypes.string_at(json_ptr).decode("utf-8"))
            finally:
                if json_ptr:
                    self.lib.lyra_free_string(json_ptr)

        c_borrowed = EVENT_CALLBACK_TYPE(on_borrowed)
        c_owned = OWNED_EVENT_CALLBACK_TYPE(on_owned)
        try:
            self.lib.lyra_register_event_callback(c_borrowed, None)
            self.lib.lyra_register_owned_event_callback(c_owned, None)

            # Re-initialize without calling lyra_deinit() first (Hot Restart).
            ret = self.lib.lyra_init(self.test_db_dir.encode("utf-8"))
            self.assertEqual(ret, 0)

            self.assertEqual(
                borrowed_calls,
                [],
                f"Stale borrowed callback invoked during lyra_init: {borrowed_calls}",
            )
            self.assertEqual(
                owned_calls,
                [],
                f"Stale owned callback invoked during lyra_init: {owned_calls}",
            )

            # Subsequent events must not be delivered to stale callbacks either.
            res = self.dispatch("audio.set_volume", {"volume": 0.42})
            self.assertResponseCode(res, 200)
            self.assertEqual(borrowed_calls, [])
            self.assertEqual(owned_calls, [])
        finally:
            self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)

    def test_concurrent_owned_callback_unregister_barrier(self):
        """
        Verify unregistering owned_cb waits for in-flight dispatches so zero
        invocations occur after lyra_register_owned_event_callback(NULL, NULL) returns.
        """
        unregistered = threading.Event()
        post_unregister_calls = []

        def slow_owned_cb(json_event_ptr, user_data_ptr):
            try:
                if unregistered.is_set():
                    post_unregister_calls.append(1)
                time.sleep(0.015)
                if unregistered.is_set():
                    post_unregister_calls.append(2)
            finally:
                if json_event_ptr:
                    self.lib.lyra_free_string(json_event_ptr)

        c_cb = OWNED_EVENT_CALLBACK_TYPE(slow_owned_cb)
        stop_emit = threading.Event()

        def emitter():
            i = 0
            while not stop_emit.is_set():
                self.dispatch("audio.set_volume", {"volume": 0.1 + 0.05 * (i % 10)})
                i += 1

        emit_thread = threading.Thread(target=emitter)
        emit_thread.start()
        try:
            for _ in range(5):
                unregistered.clear()
                self.lib.lyra_register_owned_event_callback(c_cb, None)
                time.sleep(0.02)
                self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)
                unregistered.set()
                time.sleep(0.025)
            self.assertEqual(
                post_unregister_calls,
                [],
                f"Callback executed after unregister returned: {post_unregister_calls}",
            )
        finally:
            stop_emit.set()
            emit_thread.join()
            self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)

    def test_borrowed_callback_can_unregister_owned_callback_without_deadlock(self):
        """
        When both borrowed and owned callbacks are registered, unregistering
        owned_cb from inside borrowed_cb must not deadlock and must prevent
        owned_cb from firing for that event.
        """
        owned_fired = []
        borrowed_fired = []

        def owned_cb(json_event_ptr, user_data_ptr):
            owned_fired.append(1)
            if json_event_ptr:
                self.lib.lyra_free_string(json_event_ptr)

        def borrowed_cb(json_event_ptr, user_data_ptr):
            borrowed_fired.append(1)
            self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)

        c_owned = OWNED_EVENT_CALLBACK_TYPE(owned_cb)
        c_borrowed = EVENT_CALLBACK_TYPE(borrowed_cb)

        self.lib.lyra_register_owned_event_callback(c_owned, None)
        self.lib.lyra_register_event_callback(c_borrowed, None)

        result_holder = []

        def run_dispatch():
            result_holder.append(self.dispatch("audio.set_volume", {"volume": 0.33}))

        worker = threading.Thread(target=run_dispatch, daemon=True)
        worker.start()
        worker.join(timeout=2.0)

        try:
            self.assertFalse(
                worker.is_alive(),
                "Deadlock detected when borrowed_cb unregistered owned_cb",
            )
            self.assertEqual(len(result_holder), 1)
            self.assertResponseCode(result_holder[0], 200)
            self.assertGreater(len(borrowed_fired), 0)
            self.assertEqual(
                owned_fired,
                [],
                "owned_cb should not fire after borrowed_cb unregistered it",
            )
        finally:
            if not worker.is_alive():
                self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
                self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)

    def test_same_callback_different_user_data_drains_old_context(self):
        """
        Re-registering the same callback function pointer with a new user_data
        must drain in-flight invocations carrying the old user_data before returning.
        """
        old_ctx = 0x1111
        new_ctx = 0x2222
        swapped_to_new = threading.Event()
        stale_ud_after_swap = []

        def slow_cb(json_event_ptr, user_data_ptr):
            try:
                if swapped_to_new.is_set() and user_data_ptr == old_ctx:
                    stale_ud_after_swap.append(1)
                time.sleep(0.015)
                if swapped_to_new.is_set() and user_data_ptr == old_ctx:
                    stale_ud_after_swap.append(2)
            finally:
                if json_event_ptr:
                    self.lib.lyra_free_string(json_event_ptr)

        c_cb = OWNED_EVENT_CALLBACK_TYPE(slow_cb)
        stop_emit = threading.Event()

        def emitter():
            i = 0
            while not stop_emit.is_set():
                self.dispatch("audio.set_volume", {"volume": 0.1 + 0.05 * (i % 10)})
                i += 1

        emit_thread = threading.Thread(target=emitter)
        emit_thread.start()
        try:
            for _ in range(5):
                swapped_to_new.clear()
                self.lib.lyra_register_owned_event_callback(c_cb, ctypes.c_void_p(old_ctx))
                time.sleep(0.02)
                self.lib.lyra_register_owned_event_callback(c_cb, ctypes.c_void_p(new_ctx))
                swapped_to_new.set()
                time.sleep(0.025)
            self.assertEqual(
                stale_ud_after_swap,
                [],
                f"In-flight callback observed old user_data after swap returned: {stale_ud_after_swap}",
            )
        finally:
            stop_emit.set()
            emit_thread.join()
            self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)

    def test_replay_after_eof(self):
        """
        Verify playing a short audio stream to EOF, verifying transition to STOPPED,
        and replaying immediately without thread crashes or std::terminate.
        """
        res = self.dispatch("audio.play", {"file_path": self.short_wav_path})
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["state"], "PLAYING")

        # Wait until EOF is reached (max 2 seconds)
        start_time = time.time()
        is_stopped = False
        while time.time() - start_time < 2.0:
            state_res = self.dispatch("audio.get_state", {})
            if state_res["data"]["state"] == "STOPPED":
                is_stopped = True
                break
            time.sleep(0.02)

        self.assertTrue(is_stopped, "Audio should have reached EOF and transitioned to STOPPED")

        # Immediately replay after EOF
        replay_res = self.dispatch("audio.play", {"file_path": self.short_wav_path})
        self.assertResponseCode(replay_res, 200)
        self.assertEqual(replay_res["data"]["state"], "PLAYING")

        # Stop audio cleanly
        stop_res = self.dispatch("audio.stop", {})
        self.assertResponseCode(stop_res, 200)
        self.assertEqual(stop_res["data"]["state"], "STOPPED")

    def test_concurrent_event_callback_swapping(self):
        """
        Test registering / unregistering / swapping event callbacks concurrently
        while audio playback commands are active.
        """
        events_a = []
        events_b = []

        def cb_a(json_ptr, user_ptr):
            if json_ptr:
                events_a.append(1)

        def cb_b(json_ptr, user_ptr):
            if json_ptr:
                events_b.append(1)

        c_cb_a = EVENT_CALLBACK_TYPE(cb_a)
        c_cb_b = EVENT_CALLBACK_TYPE(cb_b)

        stop_threads = threading.Event()

        def swapper():
            toggle = False
            while not stop_threads.is_set():
                if toggle:
                    self.lib.lyra_register_event_callback(c_cb_a, None)
                else:
                    self.lib.lyra_register_event_callback(c_cb_b, None)
                toggle = not toggle
                time.sleep(0.005)

        res = self.dispatch("audio.play", {"file_path": self.sample_wav_path})
        self.assertResponseCode(res, 200)

        swap_thread = threading.Thread(target=swapper)
        swap_thread.start()

        try:
            # Emit multiple events via volume & seek operations
            for i in range(10):
                self.dispatch("audio.set_volume", {"volume": 0.1 * (i % 10)})
                self.dispatch("audio.seek", {"position": 0.1 * (i % 5)})
                time.sleep(0.01)
        finally:
            stop_threads.set()
            swap_thread.join()
            self.dispatch("audio.stop", {})
            self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)

    def test_concurrent_seek_and_control(self):
        """
        Test rapid concurrent seek and get_state operations while audio is playing.
        """
        res = self.dispatch("audio.play", {"file_path": self.sample_wav_path})
        self.assertResponseCode(res, 200)

        errors = []

        def worker_seek(tid):
            try:
                for _ in range(15):
                    target = round(random.uniform(0.1, 2.5), 2)
                    r = self.dispatch("audio.seek", {"position": target})
                    if r.get("code") != 200:
                        errors.append(f"Seek failed: {r}")
                    time.sleep(0.005)
            except Exception as e:
                errors.append(str(e))

        def worker_query(tid):
            try:
                for _ in range(25):
                    r = self.dispatch("audio.get_state", {})
                    if r.get("code") != 200:
                        errors.append(f"GetState failed: {r}")
                    time.sleep(0.003)
            except Exception as e:
                errors.append(str(e))

        threads = []
        for i in range(3):
            threads.append(threading.Thread(target=worker_seek, args=(i,)))
            threads.append(threading.Thread(target=worker_query, args=(i,)))

        for t in threads:
            t.start()
        for t in threads:
            t.join()

        self.assertEqual(len(errors), 0, f"Concurrent audio operations had errors: {errors}")
        self.dispatch("audio.stop", {})

    def test_play_opus_and_other_formats(self):
        """
        Verify that AudioEngine can decode and play .opus, .ogg, .flac, .mp3, .m4a files.
        """
        formats = [
            ("test.opus", "libopus"),
            ("test.ogg", "libvorbis"),
            ("test.flac", "flac"),
            ("test.mp3", "libmp3lame"),
            ("test.m4a", "aac"),
        ]

        for filename, codec in formats:
            filepath = os.path.abspath(os.path.join(self.test_db_dir, filename))
            subprocess.run([
                "ffmpeg", "-y", "-v", "error", "-f", "lavfi",
                "-i", "sine=frequency=440:duration=1.0",
                "-c:a", codec, filepath
            ], check=True)

            # Play file
            res = self.dispatch("audio.play", {"file_path": filepath})
            self.assertResponseCode(res, 200, f"Failed to play {filename}: {res}")
            self.assertEqual(res["data"]["state"], "PLAYING")

            # Pause & resume
            res_pause = self.dispatch("audio.pause", {})
            self.assertResponseCode(res_pause, 200)
            self.assertEqual(res_pause["data"]["state"], "PAUSED")

            res_resume = self.dispatch("audio.resume", {})
            self.assertResponseCode(res_resume, 200)
            self.assertEqual(res_resume["data"]["state"], "PLAYING")

            # Seek
            res_seek = self.dispatch("audio.seek", {"position": 0.4})
            self.assertResponseCode(res_seek, 200)

            # Stop
            res_stop = self.dispatch("audio.stop", {})
            self.assertResponseCode(res_stop, 200)
            self.assertEqual(res_stop["data"]["state"], "STOPPED")

    def test_audio_set_volume_persistence_and_boundary_defense(self):
        """
        Verify that audio.set_volume persists the volume to SQLite System_Config
        and strictly rejects out-of-range volumes with OutOfRange error.
        """
        # 1. Update volume via audio.set_volume
        res = self.dispatch("audio.set_volume", {"volume": 0.85})
        self.assertResponseCode(res, 200)
        self.assertAlmostEqual(res["data"]["volume"], 0.85, places=2)

        # 2. Verify SQLite System_Config persistence directly
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        cursor = conn.cursor()
        cursor.execute("SELECT value FROM System_Config WHERE key = 'audio.volume';")
        row = cursor.fetchone()
        conn.close()
        self.assertIsNotNone(row, "System_Config row for 'audio.volume' must exist")
        self.assertAlmostEqual(float(row[0]), 0.85, places=2)

        # 3. Verify system.get_config reflects the persisted value
        cfg_res = self.dispatch("system.get_config", {})
        self.assertResponseCode(cfg_res, 200)
        self.assertAlmostEqual(cfg_res["data"]["audio"]["volume"], 0.85, places=2)

        # 4. Negative boundary defense: volume < 0.0 and volume > 1.0 fail with 400 OutOfRange
        res_low = self.dispatch("audio.set_volume", {"volume": -0.5})
        self.assertValidationError(res_low, expected_type="OutOfRange")

        res_high = self.dispatch("audio.set_volume", {"volume": 1.5})
        self.assertValidationError(res_high, expected_type="OutOfRange")

    def test_custom_sink_device_id_persistence_across_restart(self):
        """
        Verify custom sink device IDs (e.g. 'alsa:hw:1,0') are not clobbered/healed
        back to 'default' in SQLite upon application restart / re-initialization.
        """
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        cursor = conn.cursor()
        cursor.execute(
            "UPDATE System_Config SET value = 'alsa:hw:1,0' WHERE key = 'audio.output_device_id';"
        )
        conn.commit()
        conn.close()

        # Re-initialize library using lyra_init
        init_res = self.lib.lyra_init(self.test_db_dir.encode('utf-8'))
        self.assertEqual(init_res, 0)

        try:
            # Query SQLite directly to ensure it was not overwritten with "default"
            conn = sqlite3.connect(db_path)
            cursor = conn.cursor()
            cursor.execute("SELECT value FROM System_Config WHERE key = 'audio.output_device_id';")
            row = cursor.fetchone()
            conn.close()
            self.assertIsNotNone(row)
            self.assertEqual(row[0], "alsa:hw:1,0")

            # Confirm via system.get_config API
            cfg_res = self.dispatch("system.get_config", {})
            self.assertResponseCode(cfg_res, 200)
            self.assertEqual(cfg_res["data"]["audio"]["output_device_id"], "alsa:hw:1,0")
        finally:
            # Clean up and restore default output device so subsequent tests run on default sink
            conn = sqlite3.connect(db_path)
            cursor = conn.cursor()
            cursor.execute(
                "UPDATE System_Config SET value = 'default' WHERE key = 'audio.output_device_id';"
            )
            conn.commit()
            conn.close()
            self.lib.lyra_init(self.test_db_dir.encode('utf-8'))

    def test_audio_resume_non_paused_fails(self):
        """
        Verify that audio.resume fails fast with HTTP 400 InvalidValue when
        audio is in STOPPED or PLAYING state, and succeeds when PAUSED.
        """
        # 1. When audio is in default STOPPED state, audio.resume must fail with 400 InvalidValue
        state_res = self.dispatch("audio.get_state", {})
        self.assertResponseCode(state_res, 200)
        self.assertEqual(state_res["data"]["state"], "STOPPED")

        res_stopped = self.dispatch("audio.resume", {})
        self.assertValidationError(
            res_stopped,
            expected_type="InvalidValue",
            expected_message_content="Cannot resume playback: audio is not paused"
        )

        # 2. When audio is PLAYING, audio.resume must also fail with 400 InvalidValue
        res_play = self.dispatch("audio.play", {"file_path": self.sample_wav_path})
        self.assertResponseCode(res_play, 200)
        self.assertEqual(res_play["data"]["state"], "PLAYING")

        res_playing = self.dispatch("audio.resume", {})
        self.assertValidationError(
            res_playing,
            expected_type="InvalidValue",
            expected_message_content="Cannot resume playback: audio is not paused"
        )

        # 3. When audio is PAUSED, audio.resume must succeed with HTTP 200 and transition to PLAYING
        res_pause = self.dispatch("audio.pause", {})
        self.assertResponseCode(res_pause, 200)
        self.assertEqual(res_pause["data"]["state"], "PAUSED")

        res_resume = self.dispatch("audio.resume", {})
        self.assertResponseCode(res_resume, 200)
        self.assertEqual(res_resume["data"]["state"], "PLAYING")

        # Clean up: stop playback
        res_stop = self.dispatch("audio.stop", {})
        self.assertResponseCode(res_stop, 200)
        self.assertEqual(res_stop["data"]["state"], "STOPPED")

    def test_audio_pause_and_seek_when_stopped_fail_fast(self):
        """
        Verify audio.pause and audio.seek fail fast when audio engine is STOPPED,
        verify non-boolean relative fails fast, and audio.set_volume validates inputs.
        """
        # Ensure stopped state
        self.dispatch("audio.stop", {})
        state_res = self.dispatch("audio.get_state", {})
        self.assertResponseCode(state_res, 200)
        self.assertEqual(state_res["data"]["state"], "STOPPED")

        # 1. audio.pause when STOPPED returns 400 InvalidValue
        res_pause = self.dispatch("audio.pause", {})
        self.assertValidationError(
            res_pause,
            expected_type="InvalidValue",
            expected_message_content="Cannot pause playback: audio is not playing"
        )

        # 2. audio.seek when STOPPED returns 400 InvalidValue
        res_seek = self.dispatch("audio.seek", {"position": 1.0})
        self.assertValidationError(
            res_seek,
            expected_type="InvalidValue",
            expected_message_content="Cannot seek playback: no active audio stream"
        )

        # 3. audio.seek with non-boolean "relative": "yes" returns 400 InvalidValue
        res_seek_rel = self.dispatch("audio.seek", {"position": 1.0, "relative": "yes"})
        self.assertValidationError(
            res_seek_rel,
            expected_type="InvalidValue",
            expected_message_content="'relative' parameter must be a boolean"
        )

        # 4. audio.set_volume with "volume": "invalid" returns 400 InvalidValue
        res_vol_invalid = self.dispatch("audio.set_volume", {"volume": "invalid"})
        self.assertValidationError(
            res_vol_invalid,
            expected_type="InvalidValue",
            expected_message_content="Invalid type for parameter 'volume': expected number"
        )

        # 5. audio.set_volume with missing "volume" returns 400 MissingParameter
        res_vol_missing = self.dispatch("audio.set_volume", {})
        self.assertValidationError(
            res_vol_missing,
            expected_type="MissingParameter",
            expected_message_content="Missing required parameter: volume"
        )


