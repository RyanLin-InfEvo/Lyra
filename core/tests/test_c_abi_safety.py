# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import ctypes
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest

from base_test_case import BaseLyraTestCase

EVENT_CALLBACK_TYPE = ctypes.CFUNCTYPE(None, ctypes.c_char_p, ctypes.c_void_p)
OWNED_EVENT_CALLBACK_TYPE = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p)


class TestCAbiSafety(BaseLyraTestCase):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.lib.lyra_register_event_callback.argtypes = [
            EVENT_CALLBACK_TYPE,
            ctypes.c_void_p,
        ]
        cls.lib.lyra_register_event_callback.restype = None
        cls.lib.lyra_register_owned_event_callback.argtypes = [
            OWNED_EVENT_CALLBACK_TYPE,
            ctypes.c_void_p,
        ]
        cls.lib.lyra_register_owned_event_callback.restype = None

    def _raw_dispatch_bytes(self, payload: bytes) -> dict:
        res_ptr = self.lib.lyra_dispatch(payload)
        self.assertIsNotNone(res_ptr, "lyra_dispatch must never return NULL")
        try:
            res_bytes = ctypes.cast(res_ptr, ctypes.c_char_p).value
            self.assertIsNotNone(res_bytes)
            return json.loads(res_bytes.decode("utf-8"))
        finally:
            self.lib.lyra_free_string(res_ptr)

    # ------------------------------------------------------------------
    # [C4] Re-entrancy & Drain Barrier Tests
    # ------------------------------------------------------------------

    def test_callback_reentrant_dispatch_no_deadlock(self):
        """
        Calling lyra_dispatch() synchronously from inside a borrowed event
        callback must not deadlock and must return a valid JSON response.
        """
        nested_responses = []
        entered = threading.Event()

        def borrowed_cb(json_event_ptr, _ud):
            if not entered.is_set():
                entered.set()
                res = self.dispatch("audio.get_state", {})
                nested_responses.append(res)

        c_cb = EVENT_CALLBACK_TYPE(borrowed_cb)
        self.lib.lyra_register_event_callback(c_cb, None)

        outer_result = []

        def run_outer():
            outer_result.append(self.dispatch("audio.set_volume", {"volume": 0.42}))

        worker = threading.Thread(target=run_outer, daemon=True)
        worker.start()
        worker.join(timeout=3.0)

        try:
            self.assertFalse(
                worker.is_alive(),
                "Deadlock detected when borrowed callback re-entered lyra_dispatch",
            )
            self.assertEqual(len(outer_result), 1)
            self.assertResponseCode(outer_result[0], 200)
            self.assertEqual(len(nested_responses), 1)
            self.assertResponseCode(nested_responses[0], 200)
        finally:
            if not worker.is_alive():
                self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)

    def test_reentrant_borrowed_unregister_still_drains_other_threads(self):
        """
        [C4] When Thread A and Thread B are BOTH inside borrowed_cb, calling
        lyra_register_event_callback(NULL, NULL) from Thread A must NOT bypass
        the drain wait just because tl_in_borrowed_dispatch > 0: it must wait
        until Thread B finishes (g_active_borrowed_dispatches == tl_in_borrowed_dispatch)
        without deadlocking on Thread A itself.
        """
        both_inside = threading.Barrier(2)
        thread_b_done = threading.Event()
        thread_a_unregistered_while_b_active = []
        errors = []

        tid_lock = threading.Lock()
        first_tid = [None]

        def borrowed_cb(_json_event_ptr, _ud):
            my_tid = threading.get_ident()
            with tid_lock:
                if first_tid[0] is None:
                    first_tid[0] = my_tid
                    role = "A"
                elif first_tid[0] == my_tid:
                    return
                else:
                    role = "B"

            try:
                both_inside.wait(timeout=3.0)
            except threading.BrokenBarrierError as exc:
                errors.append(f"Barrier broken for {role}: {exc}")
                return

            if role == "B":
                time.sleep(0.15)
                thread_b_done.set()
            else:
                # Thread A unregisters while tl_in_borrowed_dispatch == 1 and
                # Thread B is still executing borrowed_cb.
                self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
                if not thread_b_done.is_set():
                    thread_a_unregistered_while_b_active.append(True)

        c_cb = EVENT_CALLBACK_TYPE(borrowed_cb)
        self.lib.lyra_register_event_callback(c_cb, None)

        def trigger():
            self.dispatch("audio.stop", {})

        t1 = threading.Thread(target=trigger, daemon=True)
        t2 = threading.Thread(target=trigger, daemon=True)
        t1.start()
        t2.start()
        t1.join(timeout=4.0)
        t2.join(timeout=4.0)

        try:
            self.assertFalse(
                t1.is_alive() or t2.is_alive(),
                "Deadlock detected during concurrent re-entrant borrowed unregister",
            )
            self.assertEqual(errors, [], f"Synchronization errors: {errors}")
            self.assertTrue(thread_b_done.is_set(), "Thread B never finished callback")
            self.assertEqual(
                thread_a_unregistered_while_b_active,
                [],
                "Drain bypass: lyra_register_event_callback returned while Thread B was still active",
            )
        finally:
            if not (t1.is_alive() or t2.is_alive()):
                self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
            # Keep c_cb alive until after unregister barrier returns
            del c_cb

    def test_reentrant_owned_unregister_still_drains_other_threads(self):
        """
        [C4] Same drain-bypass regression test for lyra_register_owned_event_callback().
        """
        both_inside = threading.Barrier(2)
        thread_b_done = threading.Event()
        thread_a_unregistered_while_b_active = []
        errors = []

        tid_lock = threading.Lock()
        first_tid = [None]

        def owned_cb(json_event_ptr, _ud):
            try:
                my_tid = threading.get_ident()
                with tid_lock:
                    if first_tid[0] is None:
                        first_tid[0] = my_tid
                        role = "A"
                    elif first_tid[0] == my_tid:
                        return
                    else:
                        role = "B"

                try:
                    both_inside.wait(timeout=3.0)
                except threading.BrokenBarrierError as exc:
                    errors.append(f"Barrier broken for {role}: {exc}")
                    return

                if role == "B":
                    time.sleep(0.15)
                    thread_b_done.set()
                else:
                    self.lib.lyra_register_owned_event_callback(
                        OWNED_EVENT_CALLBACK_TYPE(), None
                    )
                    if not thread_b_done.is_set():
                        thread_a_unregistered_while_b_active.append(True)
            finally:
                if json_event_ptr:
                    self.lib.lyra_free_string(json_event_ptr)

        c_cb = OWNED_EVENT_CALLBACK_TYPE(owned_cb)
        self.lib.lyra_register_owned_event_callback(c_cb, None)

        def trigger():
            self.dispatch("audio.stop", {})

        t1 = threading.Thread(target=trigger, daemon=True)
        t2 = threading.Thread(target=trigger, daemon=True)
        t1.start()
        t2.start()
        t1.join(timeout=4.0)
        t2.join(timeout=4.0)

        try:
            self.assertFalse(
                t1.is_alive() or t2.is_alive(),
                "Deadlock detected during concurrent re-entrant owned unregister",
            )
            self.assertEqual(errors, [], f"Synchronization errors: {errors}")
            self.assertTrue(thread_b_done.is_set(), "Thread B never finished callback")
            self.assertEqual(
                thread_a_unregistered_while_b_active,
                [],
                "Drain bypass: lyra_register_owned_event_callback returned while Thread B was still active",
            )
        finally:
            if not (t1.is_alive() or t2.is_alive()):
                self.lib.lyra_register_owned_event_callback(
                    OWNED_EVENT_CALLBACK_TYPE(), None
                )
            # Keep c_cb alive until after unregister barrier returns
            del c_cb

    def test_callback_reentrant_deinit_and_init_in_isolated_subprocess(self):
        """
        [C4] Calling lyra_deinit() or lyra_init() synchronously from inside a
        callback triggered by lyra_dispatch() must not deadlock on g_router_mutex.
        """
        tmp_dir = tempfile.mkdtemp(prefix="lyra_c_abi_reentrant_")
        try:
            script = r"""
import ctypes, json, os, sys

db_dir = sys.argv[1]
lib = ctypes.CDLL('./core/build/liblyra_core.so')
lib.lyra_init.argtypes = [ctypes.c_char_p]
lib.lyra_init.restype = ctypes.c_int
lib.lyra_deinit.argtypes = []
lib.lyra_deinit.restype = ctypes.c_int
lib.lyra_dispatch.argtypes = [ctypes.c_char_p]
lib.lyra_dispatch.restype = ctypes.c_void_p
lib.lyra_free_string.argtypes = [ctypes.c_void_p]
lib.lyra_free_string.restype = None

EVENT_CB = ctypes.CFUNCTYPE(None, ctypes.c_char_p, ctypes.c_void_p)
lib.lyra_register_event_callback.argtypes = [EVENT_CB, ctypes.c_void_p]
lib.lyra_register_event_callback.restype = None

def dispatch(cmd, params):
    raw = json.dumps({"command": cmd, "params": params}).encode("utf-8")
    ptr = lib.lyra_dispatch(raw)
    assert ptr, "NULL response"
    try:
        return json.loads(ctypes.cast(ptr, ctypes.c_char_p).value.decode("utf-8"))
    finally:
        lib.lyra_free_string(ptr)

assert lib.lyra_init(db_dir.encode("utf-8")) == 0

# 1. Re-entrant lyra_deinit() inside synchronous callback
deinit_rc = []
def on_event_deinit(_evt, _ud):
    deinit_rc.append(lib.lyra_deinit())

cb1 = EVENT_CB(on_event_deinit)
lib.lyra_register_event_callback(cb1, None)
res1 = dispatch("audio.set_volume", {"volume": 0.45})
assert res1["code"] == 200, res1
assert deinit_rc == [0], deinit_rc

# Router must now be deinitialized
res_after_deinit = dispatch("audio.get_state", {})
assert res_after_deinit["code"] == 400, res_after_deinit

# 2. Re-entrant lyra_init() inside synchronous callback
assert lib.lyra_init(db_dir.encode("utf-8")) == 0
reinit_rc = []
def on_event_reinit(_evt, _ud):
    reinit_rc.append(lib.lyra_init(db_dir.encode("utf-8")))

cb2 = EVENT_CB(on_event_reinit)
lib.lyra_register_event_callback(cb2, None)
res2 = dispatch("audio.set_volume", {"volume": 0.55})
assert res2["code"] == 200, res2
assert reinit_rc == [0], reinit_rc

# Router must remain functional after re-entrant lyra_init
res_after_reinit = dispatch("audio.get_state", {})
assert res_after_reinit["code"] == 200, res_after_reinit
assert lib.lyra_deinit() == 0
print("OK")
"""
            proc = subprocess.run(
                [sys.executable, "-c", script, tmp_dir],
                capture_output=True,
                text=True,
                timeout=10.0,
            )
            self.assertEqual(
                proc.returncode,
                0,
                f"Subprocess failed (rc={proc.returncode}):\nstdout={proc.stdout}\nstderr={proc.stderr}",
            )
            self.assertEqual(proc.stdout.strip(), "OK")
        finally:
            shutil.rmtree(tmp_dir, ignore_errors=True)

    # ------------------------------------------------------------------
    # [C5] C-ABI Exception Boundary & Serialization Hardening Tests
    # ------------------------------------------------------------------

    def test_dispatch_invalid_utf8_never_aborts_and_returns_valid_json(self):
        """
        [C5] Passing invalid UTF-8 bytes to lyra_dispatch() causes nlohmann::json
        to throw a parse error whose e.what() may embed raw invalid UTF-8 bytes.
        The catch block must use error_handler_t::replace so dumping the error
        JSON never throws a secondary exception across extern "C".
        """
        invalid_payloads = [
            b"\xff\xfe\xfd\x80",
            b'{"command": "\xff\xfe\xfd", "params": {}}',
            b'{"command": "GetAlbum", "params": {"id": "\xc3\x28"}}',
        ]
        for payload in invalid_payloads:
            res = self._raw_dispatch_bytes(payload)
            self.assertEqual(
                res.get("code"),
                400,
                f"Expected 400 for invalid UTF-8 payload {payload!r}, got {res}",
            )
            self.assertIn("error", res)
            self.assertEqual(res["error"].get("type"), "InvalidCommandFormat")
            self.assertIsInstance(res["error"].get("message"), str)

    def test_c_abi_null_and_boundary_inputs_safe(self):
        """
        [C5] Verify all C-ABI entry points handle NULL / invalid / extreme inputs
        cleanly without crashing or unwinding exceptions.
        """
        # lyra_init(NULL) and overly long path
        self.assertEqual(self.lib.lyra_init(None), -1)
        self.assertEqual(self.lib.lyra_init(b"a" * 5000), -1)

        # lyra_dispatch(NULL)
        res_null = self._raw_dispatch_bytes(None)
        self.assertEqual(res_null.get("code"), 400)
        self.assertEqual(res_null["error"].get("type"), "InvalidCommandFormat")

        # lyra_free_string(NULL) must be a safe no-op
        self.lib.lyra_free_string(None)

        # Unregistering NULL callbacks repeatedly must be safe
        self.lib.lyra_register_event_callback(EVENT_CALLBACK_TYPE(), None)
        self.lib.lyra_register_owned_event_callback(OWNED_EVENT_CALLBACK_TYPE(), None)

    def test_deinit_invalidates_sqlite_connections_and_reinit_works(self):
        """
        [C5] Verify lyra_deinit() calls SqliteDatabaseContext::invalidate_all_connections()
        so thread-local connections do not linger after teardown and recreating
        the database directory at the same path works cleanly.
        """
        tmp_dir = tempfile.mkdtemp(prefix="lyra_c_abi_deinit_conn_")
        try:
            script = r"""
import ctypes, json, os, shutil, sys

db_dir = sys.argv[1]
lib = ctypes.CDLL('./core/build/liblyra_core.so')
lib.lyra_init.argtypes = [ctypes.c_char_p]
lib.lyra_init.restype = ctypes.c_int
lib.lyra_deinit.argtypes = []
lib.lyra_deinit.restype = ctypes.c_int
lib.lyra_dispatch.argtypes = [ctypes.c_char_p]
lib.lyra_dispatch.restype = ctypes.c_void_p
lib.lyra_free_string.argtypes = [ctypes.c_void_p]
lib.lyra_free_string.restype = None

def dispatch(cmd, params):
    raw = json.dumps({"command": cmd, "params": params}).encode("utf-8")
    ptr = lib.lyra_dispatch(raw)
    assert ptr, "NULL response"
    try:
        return json.loads(ctypes.cast(ptr, ctypes.c_char_p).value.decode("utf-8"))
    finally:
        lib.lyra_free_string(ptr)

# Cycle 1: init, write an album, deinit
assert lib.lyra_init(db_dir.encode("utf-8")) == 0
res_create1 = dispatch("CreateAlbum", {"title": "Cycle 1 Album"})
assert res_create1["code"] == 201, res_create1
album1_id = res_create1["data"]["id"]
assert lib.lyra_deinit() == 0

# Wipe and recreate db_dir at the exact same filesystem path.
# If tl_conns kept a stale SQLite handle to the deleted inode, Cycle 2 would
# still see album1_id or fail with SQLITE_READONLY_DBMOVED!
shutil.rmtree(db_dir)
os.makedirs(db_dir, exist_ok=True)

# Cycle 2: init at the same path; old album MUST NOT exist and writes MUST succeed
assert lib.lyra_init(db_dir.encode("utf-8")) == 0
res_get_old = dispatch("GetAlbum", {"id": album1_id})
assert res_get_old["code"] == 404, f"Stale thread-local SQLite connection leaked old DB! Got: {res_get_old}"
res_create2 = dispatch("CreateAlbum", {"title": "Cycle 2 Album"})
assert res_create2["code"] == 201, res_create2
assert lib.lyra_deinit() == 0
print("OK")
"""
            proc = subprocess.run(
                [sys.executable, "-c", script, tmp_dir],
                capture_output=True,
                text=True,
                timeout=10.0,
            )
            self.assertEqual(
                proc.returncode,
                0,
                f"Subprocess failed (rc={proc.returncode}):\nstdout={proc.stdout}\nstderr={proc.stderr}",
            )
            self.assertEqual(proc.stdout.strip(), "OK")
        finally:
            shutil.rmtree(tmp_dir, ignore_errors=True)


    def test_concurrent_callback_registration_serializes_drain_barrier(self):
        """
        Concurrent callback registration/unregistration while a callback is in flight
        must wait for the active drain barrier instead of observing the temporarily
        nulled slot and returning (or installing a new callback) early.
        """
        for mode in ("borrowed", "owned"):
            with self.subTest(mode=mode):
                cb1_entered = threading.Event()
                release_cb1 = threading.Event()
                cb1_exiting = threading.Event()
                cb3_ran_during_cb1 = []
                r2_returned_early = []

                def make_cb1():
                    if mode == "borrowed":
                        def cb(_ptr, _ud):
                            if not cb1_entered.is_set():
                                cb1_entered.set()
                                release_cb1.wait(timeout=4.0)
                                cb1_exiting.set()
                        return EVENT_CALLBACK_TYPE(cb)
                    def cb_owned(ptr, _ud):
                        try:
                            if not cb1_entered.is_set():
                                cb1_entered.set()
                                release_cb1.wait(timeout=4.0)
                                cb1_exiting.set()
                        finally:
                            if ptr:
                                self.lib.lyra_free_string(ptr)
                    return OWNED_EVENT_CALLBACK_TYPE(cb_owned)

                def make_noop(record_overlap=False):
                    if mode == "borrowed":
                        def cb(_ptr, _ud):
                            if record_overlap and not cb1_exiting.is_set():
                                cb3_ran_during_cb1.append(True)
                        return EVENT_CALLBACK_TYPE(cb)
                    def cb_owned(ptr, _ud):
                        try:
                            if record_overlap and not cb1_exiting.is_set():
                                cb3_ran_during_cb1.append(True)
                        finally:
                            if ptr:
                                self.lib.lyra_free_string(ptr)
                    return OWNED_EVENT_CALLBACK_TYPE(cb_owned)

                reg = (
                    self.lib.lyra_register_event_callback
                    if mode == "borrowed"
                    else self.lib.lyra_register_owned_event_callback
                )
                empty_cb = (
                    EVENT_CALLBACK_TYPE()
                    if mode == "borrowed"
                    else OWNED_EVENT_CALLBACK_TYPE()
                )
                cb1 = make_cb1()
                cb2 = make_noop()
                cb3 = make_noop(record_overlap=True)
                reg(cb1, None)

                dispatcher = threading.Thread(
                    target=lambda: self.dispatch("audio.stop", {}),
                    daemon=True,
                )
                dispatcher.start()
                self.assertTrue(cb1_entered.wait(timeout=3.0), "cb1 never entered")

                r1 = threading.Thread(target=lambda: reg(cb2, None), daemon=True)
                r1.start()
                time.sleep(0.05)

                r2_done = threading.Event()

                def run_r2():
                    reg(empty_cb, None)
                    if not cb1_exiting.is_set():
                        r2_returned_early.append("unregister")
                    r2_done.set()

                r2 = threading.Thread(target=run_r2, daemon=True)
                r2.start()
                r3 = threading.Thread(target=lambda: reg(cb3, None), daemon=True)
                r3.start()
                time.sleep(0.05)
                self.dispatch("audio.set_volume", {"volume": 0.5})

                self.assertFalse(
                    r2_done.is_set(),
                    f"{mode} unregister bypassed active drain barrier while cb1 was executing",
                )

                release_cb1.set()
                for t in (dispatcher, r1, r2, r3):
                    t.join(timeout=4.0)
                    self.assertFalse(t.is_alive(), f"{mode} thread deadlocked during drain")

                reg(empty_cb, None)
                self.assertEqual(r2_returned_early, [])
                self.assertEqual(cb3_ran_during_cb1, [])
                del cb1, cb2, cb3

    def test_oom_strdup_returns_static_fallback_json_and_free_is_safe(self):
        """
        When strdup() returns NULL under OOM in lyra_dispatch() or
        serialize_error_response(), the C-ABI must return the static fallback
        error JSON pointer instead of NULL, and lyra_free_string() must safely
        skip free() on that static pointer.
        """
        if sys.platform != "linux":
            self.skipTest("LD_PRELOAD strdup fault injection test requires Linux")
        cc = shutil.which("gcc") or shutil.which("cc") or shutil.which("clang")
        if not cc:
            self.skipTest("No C compiler available to build strdup interposer")

        tmp_dir = tempfile.mkdtemp(prefix="lyra_oom_fallback_")
        try:
            src_path = os.path.join(tmp_dir, "fail_strdup.c")
            so_path = os.path.join(tmp_dir, "libfail_strdup.so")
            with open(src_path, "w", encoding="utf-8") as f:
                f.write(
                    """
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stddef.h>
#include <string.h>

static int g_fail_strdup = 0;

void lyra_test_set_fail_strdup(int enable) {
    g_fail_strdup = enable;
}

char *strdup(const char *s) {
    if (g_fail_strdup) {
        errno = ENOMEM;
        return NULL;
    }
    char *(*real_strdup)(const char *) = dlsym(RTLD_NEXT, "strdup");
    return real_strdup(s);
}
"""
                )
            subprocess.run(
                [cc, "-shared", "-fPIC", src_path, "-o", so_path, "-ldl"],
                check=True,
                capture_output=True,
                text=True,
            )
            script = f"""
import ctypes, json, os, sys
tmp_dir = sys.argv[1]
db_dir = os.path.join(tmp_dir, "db")
os.makedirs(db_dir, exist_ok=True)
interposer = ctypes.CDLL(None)
interposer.lyra_test_set_fail_strdup.argtypes = [ctypes.c_int]
lib = ctypes.CDLL('./core/build/liblyra_core.so')
lib.lyra_init.argtypes = [ctypes.c_char_p]
lib.lyra_init.restype = ctypes.c_int
lib.lyra_deinit.restype = ctypes.c_int
lib.lyra_dispatch.argtypes = [ctypes.c_char_p]
lib.lyra_dispatch.restype = ctypes.c_void_p
lib.lyra_free_string.argtypes = [ctypes.c_void_p]
lib.lyra_free_string.restype = None

assert lib.lyra_init(db_dir.encode("utf-8")) == 0
interposer.lyra_test_set_fail_strdup(1)
try:
    ptr_normal = lib.lyra_dispatch(b'{{"command":"audio.get_state","params":{{}}}}')
    ptr_error = lib.lyra_dispatch(b'{{invalid json')
finally:
    interposer.lyra_test_set_fail_strdup(0)

assert ptr_normal, "Expected non-NULL static fallback pointer on dispatch OOM"
assert ptr_error, "Expected non-NULL static fallback pointer on serialize_error_response OOM"
assert ptr_normal == ptr_error, f"Expected shared static pointer, got {{ptr_normal:#x}} vs {{ptr_error:#x}}"
payload = json.loads(ctypes.cast(ptr_normal, ctypes.c_char_p).value.decode("utf-8"))
assert payload["code"] == 500, payload
assert payload["error"]["type"] == "InternalError", payload
# Must not crash or double-free static buffer
lib.lyra_free_string(ptr_normal)
lib.lyra_free_string(ptr_error)
assert lib.lyra_deinit() == 0
print("OK")
"""
            env = os.environ.copy()
            env["LD_PRELOAD"] = so_path
            proc = subprocess.run(
                [sys.executable, "-c", script, tmp_dir],
                capture_output=True,
                text=True,
                env=env,
                timeout=10.0,
            )
            self.assertEqual(
                proc.returncode,
                0,
                f"OOM fallback subprocess failed (rc={proc.returncode}):\nstdout={proc.stdout}\nstderr={proc.stderr}",
            )
            self.assertEqual(proc.stdout.strip(), "OK")
        finally:
            shutil.rmtree(tmp_dir, ignore_errors=True)


    def test_cross_slot_reentrant_register_and_deinit_during_teardown_no_deadlock(self):
        """
        While thread T2 is draining both callback slots inside lyra_deinit(),
        thread T1 executing inside borrowed or owned callback must be able to
        invoke the sibling registration API or lyra_deinit() without deadlocking.
        """
        script = r"""
import ctypes, os, shutil, sys, tempfile, threading, time

lib = ctypes.CDLL('./core/build/liblyra_core.so')
EVENT_CB = ctypes.CFUNCTYPE(None, ctypes.c_char_p, ctypes.c_void_p)
OWNED_CB = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p)
lib.lyra_init.argtypes = [ctypes.c_char_p]
lib.lyra_init.restype = ctypes.c_int
lib.lyra_deinit.restype = ctypes.c_int
lib.lyra_dispatch.argtypes = [ctypes.c_char_p]
lib.lyra_dispatch.restype = ctypes.c_void_p
lib.lyra_free_string.argtypes = [ctypes.c_void_p]
lib.lyra_free_string.restype = None
lib.lyra_register_event_callback.argtypes = [EVENT_CB, ctypes.c_void_p]
lib.lyra_register_owned_event_callback.argtypes = [OWNED_CB, ctypes.c_void_p]

def dispatch(cmd):
    ptr = lib.lyra_dispatch(cmd.encode('utf-8'))
    if ptr:
        lib.lyra_free_string(ptr)

base = tempfile.mkdtemp(prefix='lyra_h1_')
try:
    noop_b = EVENT_CB(lambda _p, _u: None)
    noop_o = OWNED_CB(lambda p, _u: lib.lyra_free_string(p) if p else None)
    for mode in ('borrowed', 'owned'):
        for action in ('sibling_register', 'sibling_unregister', 'deinit'):
            db = os.path.join(base, f'{mode}_{action}')
            os.makedirs(db, exist_ok=True)
            assert lib.lyra_init(db.encode('utf-8')) == 0
            entered = threading.Event()
            proceed = threading.Event()
            inner_done = threading.Event()

            def do_inner():
                if action == 'sibling_register':
                    if mode == 'borrowed':
                        lib.lyra_register_owned_event_callback(noop_o, None)
                    else:
                        lib.lyra_register_event_callback(noop_b, None)
                elif action == 'sibling_unregister':
                    if mode == 'borrowed':
                        lib.lyra_register_owned_event_callback(OWNED_CB(), None)
                    else:
                        lib.lyra_register_event_callback(EVENT_CB(), None)
                else:
                    lib.lyra_deinit()
                inner_done.set()

            if mode == 'borrowed':
                def cb(_p, _u):
                    if not entered.is_set():
                        entered.set()
                        proceed.wait(timeout=3.0)
                        do_inner()
                c_cb = EVENT_CB(cb)
                lib.lyra_register_event_callback(c_cb, None)
            else:
                def cb_o(p, _u):
                    try:
                        if not entered.is_set():
                            entered.set()
                            proceed.wait(timeout=3.0)
                            do_inner()
                    finally:
                        if p:
                            lib.lyra_free_string(p)
                c_cb = OWNED_CB(cb_o)
                lib.lyra_register_owned_event_callback(c_cb, None)

            t_disp = threading.Thread(target=dispatch, args=('{"command":"audio.stop","params":{}}',), daemon=True)
            t_disp.start()
            assert entered.wait(timeout=3.0), f'{mode}/{action}: cb never entered'

            t_deinit = threading.Thread(target=lib.lyra_deinit, daemon=True)
            t_deinit.start()
            time.sleep(0.05)
            assert t_deinit.is_alive(), f'{mode}/{action}: deinit returned while cb active'

            proceed.set()
            t_disp.join(timeout=3.0)
            t_deinit.join(timeout=3.0)
            assert not t_disp.is_alive(), f'{mode}/{action}: dispatcher deadlocked'
            assert not t_deinit.is_alive(), f'{mode}/{action}: deinit deadlocked'
            assert inner_done.is_set(), f'{mode}/{action}: inner call did not finish'
            lib.lyra_register_event_callback(EVENT_CB(), None)
            lib.lyra_register_owned_event_callback(OWNED_CB(), None)
            del c_cb
    print('OK')
finally:
    shutil.rmtree(base, ignore_errors=True)
"""
        proc = subprocess.run(
            [sys.executable, "-c", script],
            capture_output=True,
            text=True,
            timeout=25.0,
        )
        self.assertEqual(
            proc.returncode,
            0,
            f"Cross-slot re-entrancy subprocess failed (rc={proc.returncode}):\nstdout={proc.stdout}\nstderr={proc.stderr}",
        )
        self.assertEqual(proc.stdout.strip(), "OK")

    def test_waiting_registration_does_not_resurrect_callback_after_reentrant_deinit(self):
        """
        If thread T2 is waiting to drain cb1 so it can install cb2, and cb1
        re-entrantly runs lyra_deinit(), T2 must not write cb2 into the cleared
        slot after teardown completes.
        """
        script = r"""
import ctypes, os, shutil, sys, tempfile, threading, time

lib = ctypes.CDLL('./core/build/liblyra_core.so')
EVENT_CB = ctypes.CFUNCTYPE(None, ctypes.c_char_p, ctypes.c_void_p)
OWNED_CB = ctypes.CFUNCTYPE(None, ctypes.c_void_p, ctypes.c_void_p)
lib.lyra_init.argtypes = [ctypes.c_char_p]
lib.lyra_init.restype = ctypes.c_int
lib.lyra_deinit.restype = ctypes.c_int
lib.lyra_dispatch.argtypes = [ctypes.c_char_p]
lib.lyra_dispatch.restype = ctypes.c_void_p
lib.lyra_free_string.argtypes = [ctypes.c_void_p]
lib.lyra_free_string.restype = None
lib.lyra_register_event_callback.argtypes = [EVENT_CB, ctypes.c_void_p]
lib.lyra_register_owned_event_callback.argtypes = [OWNED_CB, ctypes.c_void_p]

def dispatch(cmd):
    ptr = lib.lyra_dispatch(cmd.encode('utf-8'))
    if ptr:
        lib.lyra_free_string(ptr)

base = tempfile.mkdtemp(prefix='lyra_m1_')
try:
    for mode in ('borrowed', 'owned'):
        db = os.path.join(base, mode)
        os.makedirs(db, exist_ok=True)
        assert lib.lyra_init(db.encode('utf-8')) == 0
        entered = threading.Event()
        proceed = threading.Event()
        cb2_hits = []

        if mode == 'borrowed':
            def cb1(_p, _u):
                if not entered.is_set():
                    entered.set()
                    proceed.wait(timeout=3.0)
                    lib.lyra_deinit()
            c_cb1 = EVENT_CB(cb1)
            c_cb2 = EVENT_CB(lambda _p, _u: cb2_hits.append(1))
            reg = lib.lyra_register_event_callback
            empty = EVENT_CB()
        else:
            def cb1_o(p, _u):
                try:
                    if not entered.is_set():
                        entered.set()
                        proceed.wait(timeout=3.0)
                        lib.lyra_deinit()
                finally:
                    if p:
                        lib.lyra_free_string(p)
            def cb2_o(p, _u):
                try:
                    cb2_hits.append(1)
                finally:
                    if p:
                        lib.lyra_free_string(p)
            c_cb1 = OWNED_CB(cb1_o)
            c_cb2 = OWNED_CB(cb2_o)
            reg = lib.lyra_register_owned_event_callback
            empty = OWNED_CB()

        reg(c_cb1, None)
        t_disp = threading.Thread(target=dispatch, args=('{"command":"audio.stop","params":{}}',), daemon=True)
        t_disp.start()
        assert entered.wait(timeout=3.0), f'{mode}: cb1 never entered'

        t_reg = threading.Thread(target=reg, args=(c_cb2, None), daemon=True)
        t_reg.start()
        time.sleep(0.05)
        assert t_reg.is_alive(), f'{mode}: reg(cb2) bypassed active drain'

        proceed.set()
        t_disp.join(timeout=3.0)
        t_reg.join(timeout=3.0)
        assert not t_disp.is_alive() and not t_reg.is_alive(), f'{mode}: deadlock'

        # Re-initialize and confirm cb2 was NOT resurrected across lyra_deinit()
        assert lib.lyra_init(db.encode('utf-8')) == 0
        dispatch('{"command":"audio.stop","params":{}}')
        assert cb2_hits == [], f'{mode}: cb2 resurrected after re-entrant lyra_deinit ({cb2_hits})'
        assert lib.lyra_deinit() == 0
        reg(empty, None)
        del c_cb1, c_cb2
    print('OK')
finally:
    shutil.rmtree(base, ignore_errors=True)
"""
        proc = subprocess.run(
            [sys.executable, "-c", script],
            capture_output=True,
            text=True,
            timeout=20.0,
        )
        self.assertEqual(
            proc.returncode,
            0,
            f"Callback resurrection subprocess failed (rc={proc.returncode}):\nstdout={proc.stdout}\nstderr={proc.stderr}",
        )
        self.assertEqual(proc.stdout.strip(), "OK")

if __name__ == "__main__":
    unittest.main()
