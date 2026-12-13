# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import hashlib
import math
import os
import struct
import subprocess
import unittest
import wave

from base_test_case import BaseLyraTestCase


def _write_test_wav(path: str, freq_hz: float = 440.0, duration_s: float = 0.5, sample_rate: int = 44100):
    num_samples = int(sample_rate * duration_s)
    with wave.open(path, "w") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        frames = bytearray()
        for i in range(num_samples):
            val = int(16000.0 * math.sin(2.0 * math.pi * freq_hz * i / sample_rate))
            frames.extend(struct.pack("<h", val))
        wf.writeframes(bytes(frames))


def _sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _cas_path(storage_root: str, file_hash: str, ext: str) -> str:
    return os.path.join(storage_root, "objects", file_hash[:2], file_hash[2:4], f"{file_hash}{ext}")


class TestCasMaintenanceCpp(unittest.TestCase):
    def test_cpp_cas_maintenance_service(self):
        res = subprocess.run(
            ["./core/build/cas_maintenance_service_test"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(
            res.returncode,
            0,
            f"cas_maintenance_service_test failed:\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )


class TestCasMaintenanceApi(BaseLyraTestCase):
    def setUp(self):
        super().setUp()
        # Reset DB tables and objects/.cache between test methods for isolation
        self.execute_raw_sqls([
            ("DELETE FROM Entity_Text", ()),
            ("DELETE FROM Text", ()),
            ("DELETE FROM Entity_Images", ()),
            ("DELETE FROM Image", ()),
            ("DELETE FROM Source_Data", ()),
            ("DELETE FROM Audio_Asset", ()),
            ("DELETE FROM Track_Artist", ()),
            ("DELETE FROM Track_Album", ()),
            ("DELETE FROM Playlist_Track", ()),
            ("DELETE FROM Track", ()),
            ("DELETE FROM Audio", ()),
            ("DELETE FROM Asset", ()),
            ("DELETE FROM Entity", ()),
        ])
        for sub in ("objects", ".cache"):
            target = os.path.join(self.test_db_dir, sub)
            if os.path.exists(target):
                import shutil
                shutil.rmtree(target)

    def _import_referenced_track(self, filename: str, freq_hz: float = 440.0):
        wav_path = os.path.join(self.test_db_dir, filename)
        _write_test_wav(wav_path, freq_hz=freq_hz)
        file_hash = _sha256_file(wav_path)
        res = self.dispatch("ImportTrack", {"source_path": wav_path, "source_type": "local_test"})
        self.assertResponseCode(res, 200)
        os.remove(wav_path)
        return res["data"]["track_id"], res["data"]["pcm_hash"], file_hash

    def test_cas_stats_and_disk_mismatch_detection(self):
        # Empty state
        res = self.dispatch("cas.stats", {})
        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["total_objects"], 0)
        self.assertEqual(data["total_bytes"], 0)
        self.assertEqual(data["disk_objects"], 0)
        self.assertEqual(data["disk_bytes"], 0)
        self.assertFalse(data["has_disk_mismatch"])
        self.assertGreater(data["database_bytes"], 0)
        self.assertEqual(data["orphaned_count"], 0)
        self.assertEqual(data["orphaned_bytes"], 0)

        # Import a track + attach lyrics text
        track_id, pcm_hash, audio_hash = self._import_referenced_track("stats_song.wav")
        txt_res = self.dispatch("text.save", {
            "entity_id": track_id,
            "role": "lyrics",
            "format": "lrc",
            "content": "[00:01.00]Hello Lyra\n",
        })
        self.assertResponseCode(txt_res, 201)

        stats_clean = self.dispatch("cas.stats", {})
        self.assertResponseCode(stats_clean, 200)
        d = stats_clean["data"]
        self.assertEqual(d["total_objects"], 2)
        self.assertEqual(d["disk_objects"], 2)
        self.assertEqual(d["total_bytes"], d["disk_bytes"])
        self.assertFalse(d["has_disk_mismatch"])
        self.assertGreater(d["audio_bytes"], 0)
        self.assertGreater(d["text_bytes"], 0)
        self.assertEqual(d["audio_bytes"] + d["image_bytes"] + d["text_bytes"] + d["other_bytes"], d["total_bytes"])
        self.assertEqual(d["orphaned_count"], 0)

        # Drop an untracked 64-hex blob on disk -> has_disk_mismatch must turn True
        untracked_payload = b"untracked-cas-object-content"
        untracked_hash = hashlib.sha256(untracked_payload).hexdigest()
        untracked_path = _cas_path(self.test_db_dir, untracked_hash, ".txt")
        os.makedirs(os.path.dirname(untracked_path), exist_ok=True)
        with open(untracked_path, "wb") as f:
            f.write(untracked_payload)

        stats_mismatch = self.dispatch("cas.stats", {})
        self.assertResponseCode(stats_mismatch, 200)
        dm = stats_mismatch["data"]
        self.assertEqual(dm["total_objects"], 2)
        self.assertEqual(dm["disk_objects"], 3)
        self.assertTrue(dm["has_disk_mismatch"])
        self.assertEqual(dm["orphaned_count"], 1)
        self.assertEqual(dm["orphaned_bytes"], len(untracked_payload))

    def test_cas_verify_all_detects_corruption_missing_and_untracked(self):
        track_id, _, audio_hash = self._import_referenced_track("verify_song.wav")
        txt_res = self.dispatch("text.save", {
            "entity_id": track_id,
            "role": "lyrics",
            "format": "txt",
            "content": "Clean lyrics text",
        })
        self.assertResponseCode(txt_res, 201)
        txt_file_hash = txt_res["data"]["file_hash"]

        # Healthy baseline
        v_ok = self.dispatch("cas.verify_all", {})
        self.assertResponseCode(v_ok, 200)
        self.assertEqual(v_ok["data"]["checked"], 2)
        self.assertEqual(v_ok["data"]["valid"], 2)
        self.assertEqual(v_ok["data"]["missing"], 0)
        self.assertEqual(v_ok["data"]["corrupted"], 0)
        self.assertEqual(v_ok["data"]["untracked"], 0)
        self.assertEqual(v_ok["data"]["mismatches"], [])

        # Corrupt the audio CAS file on disk (CAS blobs are sealed 0444 by StorageHelper)
        audio_cas_path = _cas_path(self.test_db_dir, audio_hash, ".wav")
        self.assertTrue(os.path.exists(audio_cas_path))
        os.chmod(audio_cas_path, 0o644)
        with open(audio_cas_path, "r+b") as f:
            f.seek(0)
            f.write(b"CORRUPTED_HEADER")

        # Delete the text CAS file on disk
        txt_cas_path = _cas_path(self.test_db_dir, txt_file_hash, ".txt")
        self.assertTrue(os.path.exists(txt_cas_path))
        os.remove(txt_cas_path)

        v_bad = self.dispatch("cas.verify_all", {})
        self.assertResponseCode(v_bad, 200)
        d = v_bad["data"]
        self.assertEqual(d["checked"], 2)
        self.assertEqual(d["valid"], 0)
        self.assertEqual(d["corrupted"], 1)
        self.assertEqual(d["missing"], 1)
        self.assertEqual(len(d["mismatches"]), 2)

        by_reason = {m["reason"]: m for m in d["mismatches"]}
        self.assertIn("hash_mismatch", by_reason)
        self.assertEqual(by_reason["hash_mismatch"]["file_hash"], audio_hash)
        self.assertEqual(by_reason["hash_mismatch"]["expected_hash"], audio_hash)
        self.assertNotEqual(by_reason["hash_mismatch"]["actual_hash"], audio_hash)
        self.assertIn("missing", by_reason)
        self.assertEqual(by_reason["missing"]["file_hash"], txt_file_hash)

    def test_cas_prune_orphans_preserves_referenced_and_supports_dry_run_inspection(self):
        # 1. Referenced audio, text, and image assets
        track_id, _, ref_audio_hash = self._import_referenced_track("keep_song.wav", freq_hz=523.25)
        txt_res = self.dispatch("text.save", {
            "entity_id": track_id,
            "role": "lyrics",
            "format": "lrc",
            "content": "[00:00.50]Keep these lyrics",
        })
        self.assertResponseCode(txt_res, 201)
        ref_txt_hash = txt_res["data"]["file_hash"]

        ref_img_bytes = b"\x89PNG\r\n\x1a\nreferenced-png-stub"
        ref_img_hash = hashlib.sha256(ref_img_bytes).hexdigest()
        ref_img_path = _cas_path(self.test_db_dir, ref_img_hash, ".png")
        os.makedirs(os.path.dirname(ref_img_path), exist_ok=True)
        with open(ref_img_path, "wb") as f:
            f.write(ref_img_bytes)
        self.execute_raw_sqls([
            ("INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, 'image/png', 'image', ?)",
             (ref_img_hash, len(ref_img_bytes))),
            ("INSERT INTO Image (image_hash, file_hash, width, height) VALUES ('img-keep-1', ?, 64, 64)",
             (ref_img_hash,)),
        ])

        # 2. Orphan DB audio asset (with Source_Data provenance)
        orphan_wav_tmp = os.path.join(self.test_db_dir, "orphan_src.wav")
        _write_test_wav(orphan_wav_tmp, freq_hz=330.0, duration_s=0.4)
        orphan_wav_hash = _sha256_file(orphan_wav_tmp)
        orphan_wav_path = _cas_path(self.test_db_dir, orphan_wav_hash, ".wav")
        os.makedirs(os.path.dirname(orphan_wav_path), exist_ok=True)
        os.replace(orphan_wav_tmp, orphan_wav_path)
        orphan_wav_size = os.path.getsize(orphan_wav_path)
        self.execute_raw_sqls([
            ("INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, 'audio/wav', 'audio', ?)",
             (orphan_wav_hash, orphan_wav_size)),
            ("INSERT INTO Source_Data (id, file_hash, source_type, original_path, note) VALUES ('sd-1', ?, 'cd_rip', '/rips/orphan.wav', 'test note')",
             (orphan_wav_hash,)),
        ])

        # 3. Disk-only untracked CAS file
        disk_orphan_bytes = b"disk-only-orphan-lyrics-text"
        disk_orphan_hash = hashlib.sha256(disk_orphan_bytes).hexdigest()
        disk_orphan_path = _cas_path(self.test_db_dir, disk_orphan_hash, ".txt")
        os.makedirs(os.path.dirname(disk_orphan_path), exist_ok=True)
        with open(disk_orphan_path, "wb") as f:
            f.write(disk_orphan_bytes)

        # Validation errors on bad params
        self.assertValidationError(self.dispatch("cas.prune_orphans", {"dry_run": "true"}))
        self.assertValidationError(self.dispatch("cas.prune_orphans", {"dry_run": None}))
        self.assertValidationError(self.dispatch("cas.prune_orphans", {"file_hashes": None}))
        self.assertValidationError(self.dispatch("cas.prune_orphans", {"file_hashes": "not-a-list"}))
        self.assertValidationError(self.dispatch("cas.prune_orphans", {"file_hashes": [""]}))
        self.assertValidationError(self.dispatch("cas.prune_orphans", {"file_hashes": [123]}))

        # Dry run: must inspect all orphans without deleting anything
        dry = self.dispatch("cas.prune_orphans", {"dry_run": True})
        self.assertResponseCode(dry, 200)
        dd = dry["data"]
        self.assertTrue(dd["dry_run"])
        self.assertEqual(dd["deleted_count"], 2)
        self.assertEqual(dd["freed_bytes"], orphan_wav_size + len(disk_orphan_bytes))
        self.assertEqual(len(dd["orphans"]), 2)
        self.assertEqual(dd["failed_files"], [])

        by_hash = {o["file_hash"]: o for o in dd["orphans"]}
        self.assertIn(orphan_wav_hash, by_hash)
        wav_entry = by_hash[orphan_wav_hash]
        self.assertEqual(wav_entry["source"], "db_orphan")
        self.assertEqual(len(wav_entry["source_data"]), 1)
        self.assertEqual(wav_entry["source_data"][0]["original_path"], "/rips/orphan.wav")
        self.assertEqual(wav_entry["inspection"]["kind"], "audio")
        self.assertEqual(wav_entry["inspection"]["sample_rate"], 44100)
        self.assertGreater(wav_entry["inspection"]["duration"], 0.3)

        self.assertIn(disk_orphan_hash, by_hash)
        disk_entry = by_hash[disk_orphan_hash]
        self.assertEqual(disk_entry["source"], "disk_untracked")
        self.assertEqual(disk_entry["inspection"]["kind"], "text")
        self.assertEqual(disk_entry["inspection"]["preview"], "disk-only-orphan-lyrics-text")

        # Verify nothing deleted during dry_run
        self.assertTrue(os.path.exists(orphan_wav_path))
        self.assertTrue(os.path.exists(disk_orphan_path))

        # Attempt selective prune with empty file_hashes -> MUST delete 0, not all!
        empty_sel = self.dispatch("cas.prune_orphans", {
            "dry_run": False,
            "file_hashes": [],
        })
        self.assertResponseCode(empty_sel, 200)
        self.assertEqual(empty_sel["data"]["deleted_count"], 0)
        self.assertEqual(empty_sel["data"]["freed_bytes"], 0)
        self.assertEqual(empty_sel["data"]["failed_files"], [])
        self.assertTrue(os.path.exists(orphan_wav_path))
        self.assertTrue(os.path.exists(disk_orphan_path))

        # Attempt selective prune passing referenced hashes -> MUST NOT delete referenced assets
        attempt_ref = self.dispatch("cas.prune_orphans", {
            "dry_run": False,
            "file_hashes": [ref_audio_hash, ref_txt_hash, ref_img_hash],
        })
        self.assertResponseCode(attempt_ref, 200)
        self.assertEqual(attempt_ref["data"]["deleted_count"], 0)
        self.assertEqual(attempt_ref["data"]["freed_bytes"], 0)

        # Real full prune
        pruned = self.dispatch("cas.prune_orphans", {"dry_run": False})
        self.assertResponseCode(pruned, 200)
        self.assertFalse(pruned["data"]["dry_run"])
        self.assertEqual(pruned["data"]["deleted_count"], 2)
        self.assertEqual(pruned["data"]["freed_bytes"], orphan_wav_size + len(disk_orphan_bytes))
        self.assertEqual(pruned["data"]["failed_files"], [])
        self.assertFalse(os.path.exists(orphan_wav_path))
        self.assertFalse(os.path.exists(disk_orphan_path))

        # All 3 referenced assets MUST remain intact on disk & in DB
        self.assertTrue(os.path.exists(_cas_path(self.test_db_dir, ref_audio_hash, ".wav")))
        self.assertTrue(os.path.exists(_cas_path(self.test_db_dir, ref_txt_hash, ".lrc")))
        self.assertTrue(os.path.exists(ref_img_path))
        self.assertResponseCode(self.dispatch("GetAsset", {"file_hash": ref_audio_hash}), 200)
        self.assertResponseCode(self.dispatch("GetAsset", {"file_hash": ref_txt_hash}), 200)
        self.assertResponseCode(self.dispatch("GetAsset", {"file_hash": ref_img_hash}), 200)
        missing_orphan_res = self.dispatch("GetAsset", {"file_hash": orphan_wav_hash})
        self.assertResponseCode(missing_orphan_res, 404)
        self.assertEqual(missing_orphan_res["error"]["type"], "AssetNotFound")

    def test_cas_prune_orphans_reports_failed_files_and_preserves_db_orphan(self):
        if os.name != "posix" or os.geteuid() == 0:
            self.skipTest("Requires non-root POSIX permissions enforcement")

        db_payload = b"ffi-readonly-db-orphan-payload"
        db_hash = hashlib.sha256(db_payload).hexdigest()
        db_orphan_path = _cas_path(self.test_db_dir, db_hash, ".txt")
        os.makedirs(os.path.dirname(db_orphan_path), exist_ok=True)
        with open(db_orphan_path, "wb") as f:
            f.write(db_payload)

        self.execute_raw_sqls([
            (
                "INSERT INTO Asset (file_hash, mime_type, asset_type, file_size) VALUES (?, 'text/plain', 'text', ?)",
                (db_hash, len(db_payload)),
            ),
            (
                "INSERT INTO Source_Data (id, file_hash, source_type, original_path) VALUES ('ffi-sd-ro', ?, 'file', '/notes/ro.txt')",
                (db_hash,),
            ),
        ])

        disk_payload = b"ffi-readonly-disk-orphan-payload"
        disk_hash = hashlib.sha256(disk_payload).hexdigest()
        disk_orphan_path = _cas_path(self.test_db_dir, disk_hash, ".txt")
        os.makedirs(os.path.dirname(disk_orphan_path), exist_ok=True)
        with open(disk_orphan_path, "wb") as f:
            f.write(disk_payload)

        db_shard = os.path.dirname(db_orphan_path)
        disk_shard = os.path.dirname(disk_orphan_path)
        os.chmod(db_shard, 0o555)
        os.chmod(disk_shard, 0o555)
        try:
            res = self.dispatch("cas.prune_orphans", {"dry_run": False})
        finally:
            os.chmod(db_shard, 0o755)
            os.chmod(disk_shard, 0o755)

        self.assertResponseCode(res, 200)
        data = res["data"]
        self.assertEqual(data["deleted_count"], 0)
        self.assertEqual(data["freed_bytes"], 0)
        self.assertEqual(data["orphans"], [])
        self.assertEqual(len(data["failed_files"]), 2)
        failed_by_hash = {f["file_hash"]: f for f in data["failed_files"]}
        self.assertEqual(failed_by_hash[db_hash]["source"], "db_orphan")
        self.assertEqual(failed_by_hash[db_hash]["path"], db_orphan_path)
        self.assertEqual(failed_by_hash[db_hash]["stage"], "stage_rename")
        self.assertTrue(len(failed_by_hash[db_hash]["reason"]) > 0)
        self.assertEqual(failed_by_hash[disk_hash]["source"], "disk_untracked")
        self.assertEqual(failed_by_hash[disk_hash]["path"], disk_orphan_path)
        self.assertEqual(failed_by_hash[disk_hash]["stage"], "stage_rename")
        self.assertTrue(len(failed_by_hash[disk_hash]["reason"]) > 0)

        self.assertResponseCode(self.dispatch("GetAsset", {"file_hash": db_hash}), 200)
        self.assertTrue(os.path.exists(db_orphan_path))
        self.assertTrue(os.path.exists(disk_orphan_path))

        retry = self.dispatch("cas.prune_orphans", {"dry_run": False})
        self.assertResponseCode(retry, 200)
        self.assertEqual(retry["data"]["deleted_count"], 2)
        self.assertEqual(retry["data"]["freed_bytes"], len(db_payload) + len(disk_payload))
        self.assertEqual(retry["data"]["failed_files"], [])
        retried_by_hash = {o["file_hash"]: o for o in retry["data"]["orphans"]}
        self.assertEqual(retried_by_hash[db_hash]["source"], "db_orphan")
        self.assertEqual(len(retried_by_hash[db_hash]["source_data"]), 1)
        self.assertEqual(retried_by_hash[disk_hash]["source"], "disk_untracked")
        self.assertFalse(os.path.exists(db_orphan_path))
        self.assertFalse(os.path.exists(disk_orphan_path))

    def test_cas_clear_waveforms(self):
        track_id, pcm_hash, _ = self._import_referenced_track("wf_song.wav")

        # Ensure waveform cache file is generated
        wf_res = self.dispatch("audio.get_waveform", {"pcm_hash": pcm_hash, "points": 100})
        self.assertResponseCode(wf_res, 200)

        stats_before = self.dispatch("cas.stats", {})
        self.assertResponseCode(stats_before, 200)
        wf_bytes_before = stats_before["data"]["waveform_cache_bytes"]
        self.assertGreater(wf_bytes_before, 0)

        cleared = self.dispatch("cas.clear_waveforms", {})
        self.assertResponseCode(cleared, 200)
        self.assertGreaterEqual(cleared["data"]["cleared_files"], 1)
        self.assertEqual(cleared["data"]["freed_bytes"], wf_bytes_before)

        stats_after = self.dispatch("cas.stats", {})
        self.assertResponseCode(stats_after, 200)
        self.assertEqual(stats_after["data"]["waveform_cache_bytes"], 0)

        # Idempotent when already empty
        cleared_again = self.dispatch("cas.clear_waveforms", {})
        self.assertResponseCode(cleared_again, 200)
        self.assertEqual(cleared_again["data"]["cleared_files"], 0)
        self.assertEqual(cleared_again["data"]["freed_bytes"], 0)


if __name__ == "__main__":
    unittest.main()
