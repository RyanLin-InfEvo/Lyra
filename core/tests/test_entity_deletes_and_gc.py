# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import unittest

from base_test_case import BaseLyraTestCase


class TestEntityDeletesAndGc(BaseLyraTestCase):
    @property
    def _db_path(self) -> str:
        return os.path.join(self.test_db_dir, "lyra.db")

    def _create_asset_with_blob(self, file_hash: str, mime: str, asset_type: str, content: bytes = b"payload"):
        ext = {"audio/flac": ".flac", "audio/wav": ".wav", "image/png": ".png", "text/plain": ".txt"}[mime]
        shard = os.path.join(self.test_db_dir, "objects", file_hash[:2], file_hash[2:4])
        os.makedirs(shard, exist_ok=True)
        blob_path = os.path.join(shard, f"{file_hash}{ext}")
        with open(blob_path, "wb") as f:
            f.write(content)
        res = self.dispatch(
            "CreateAsset",
            {
                "file_hash": file_hash,
                "mime_type": mime,
                "asset_type": asset_type,
                "file_size": len(content),
            },
        )
        self.assertResponseCode(res, 201)
        return blob_path

    def _link_audio_asset(self, pcm_hash: str, file_hash: str):
        self.execute_raw_sqls(
            [
                ("PRAGMA foreign_keys = ON;", ()),
                ("INSERT INTO Audio_Asset (pcm_hash, file_hash) VALUES (?, ?)", (pcm_hash, file_hash)),
            ]
        )

    def test_track_delete_keeps_audio_and_assets_and_returns_404_when_missing(self):
        missing = self.dispatch("track.delete", {"id": "00000000-0000-4000-8000-000000000099"})
        self.assertResponseCode(missing, 404)
        self.assertEqual(missing["error"]["type"], "TrackNotFound")

        pcm_track_del = self.valid_pcm_hash("pcm_track_del")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_track_del}), 201)
        tr = self.dispatch("CreateTrack", {"title": "Disposable Track", "pcm_hash": pcm_track_del})
        self.assertResponseCode(tr, 201)
        track_id = tr["data"]["id"]

        deleted = self.dispatch("track.delete", {"id": track_id})
        self.assertResponseCode(deleted, 200)
        self.assertEqual(deleted["data"]["id"], track_id)

        self.assertResponseCode(self.dispatch("GetTrack", {"id": track_id}), 404)
        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_track_del}), 200)
        # Second delete is 404
        self.assertResponseCode(self.dispatch("track.delete", {"id": track_id}), 404)

        # Clean up so later GC test sees only its own fixtures
        self.assertResponseCode(self.dispatch("audio.delete", {"pcm_hash": pcm_track_del}), 200)

    def test_audio_delete_guards_track_and_child_references(self):
        self.assertResponseCode(
            self.dispatch("audio.delete", {"pcm_hash": self.valid_pcm_hash("nonexistent_pcm")}),
            404,
        )

        pcm_root = self.valid_pcm_hash("pcm_root")
        pcm_child = self.valid_pcm_hash("pcm_child")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_root}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": pcm_child, "parent_hash": pcm_root}),
            201,
        )
        tr = self.dispatch("CreateTrack", {"title": "Uses Child", "pcm_hash": pcm_child})
        self.assertResponseCode(tr, 201)
        track_id = tr["data"]["id"]

        # Child referenced by track -> 409 Conflict
        ref_err = self.dispatch("audio.delete", {"pcm_hash": pcm_child})
        self.assertResponseCode(ref_err, 409)
        self.assertEqual(ref_err["error"]["type"], "Conflict")

        # Root has child -> 409 Conflict even without direct track reference
        parent_err = self.dispatch("audio.delete", {"pcm_hash": pcm_root})
        self.assertResponseCode(parent_err, 409)
        self.assertEqual(parent_err["error"]["type"], "Conflict")

        # Delete track -> child can be deleted -> root can be deleted
        self.assertResponseCode(self.dispatch("track.delete", {"id": track_id}), 200)
        self.assertResponseCode(self.dispatch("audio.delete", {"pcm_hash": pcm_child}), 200)
        self.assertResponseCode(self.dispatch("audio.delete", {"pcm_hash": pcm_root}), 200)

    def test_asset_delete_guards_sole_audio_image_and_text_refs(self):
        self.assertResponseCode(self.dispatch("asset.delete", {"file_hash": "0" * 64}), 404)

        f1 = "1" * 64
        f2 = "2" * 64
        pcm_multi = self.valid_pcm_hash("pcm_multi")
        p1 = self._create_asset_with_blob(f1, "audio/flac", "audio")
        p2 = self._create_asset_with_blob(f2, "audio/wav", "audio")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_multi}), 201)
        self._link_audio_asset(pcm_multi, f1)

        # Sole container backing audio -> 409
        sole_err = self.dispatch("asset.delete", {"file_hash": f1})
        self.assertResponseCode(sole_err, 409)
        self.assertEqual(sole_err["error"]["type"], "Conflict")

        # Add redundant container -> f1 can now be deleted; f2 becomes sole and is blocked
        self._link_audio_asset(pcm_multi, f2)
        self.assertResponseCode(self.dispatch("asset.delete", {"file_hash": f1}), 200)
        self.assertResponseCode(self.dispatch("GetAsset", {"file_hash": f1}), 404)
        self.assertResponseCode(self.dispatch("asset.delete", {"file_hash": f2}), 409)

        # Asset referenced by Text / Image -> 409
        f_img = "3" * 64
        f_txt = "4" * 64
        p_img = self._create_asset_with_blob(f_img, "image/png", "image", b"png")
        p_txt = self._create_asset_with_blob(f_txt, "text/plain", "text", b"txt")
        self.execute_raw_sqls(
            [
                ("PRAGMA foreign_keys = ON;", ()),
                ("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", ("img_1", f_img)),
                ("INSERT INTO Text (text_hash, file_hash, format) VALUES (?, ?, 'txt')", ("txt_1", f_txt)),
            ]
        )
        self.assertResponseCode(self.dispatch("asset.delete", {"file_hash": f_img}), 409)
        self.assertResponseCode(self.dispatch("asset.delete", {"file_hash": f_txt}), 409)

        # Clean up rows created by this test for isolation within shared class DB
        self.execute_raw_sqls(
            [
                ("PRAGMA foreign_keys = ON;", ()),
                ("DELETE FROM Image WHERE image_hash = ?", ("img_1",)),
                ("DELETE FROM Text WHERE text_hash = ?", ("txt_1",)),
                ("DELETE FROM Audio WHERE pcm_hash = ?", (pcm_multi,)),
                ("DELETE FROM Asset WHERE file_hash IN (?, ?, ?)", (f2, f_img, f_txt)),
            ]
        )
        for p_file in (p1, p2, p_img, p_txt):
            if os.path.exists(p_file):
                os.remove(p_file)

    def test_cas_prune_orphans_opt_in_entity_gc_and_parent_protection(self):
        # Reject null / non-boolean values strictly
        for key in ("prune_unreferenced_audio", "prune_unreferenced_images", "prune_unreferenced_texts"):
            self.assertResponseCode(self.dispatch("cas.prune_orphans", {key: None}), 400)
            self.assertResponseCode(self.dispatch("cas.prune_orphans", {key: "true"}), 400)

        f_root_kept = "a" * 64
        f_child_kept = "b" * 64
        f_orphan_root = "c" * 64
        f_orphan_child = "d" * 64
        f_orphan_img = "e" * 64
        f_orphan_txt = "f" * 64

        pcm_kept_root = self.valid_pcm_hash("pcm_kept_root")
        pcm_kept_child = self.valid_pcm_hash("pcm_kept_child")
        pcm_dead_root = self.valid_pcm_hash("pcm_dead_root")
        pcm_dead_child = self.valid_pcm_hash("pcm_dead_child")

        p_root_kept = self._create_asset_with_blob(f_root_kept, "audio/flac", "audio", b"rk")
        p_child_kept = self._create_asset_with_blob(f_child_kept, "audio/flac", "audio", b"ck")
        p_orphan_root = self._create_asset_with_blob(f_orphan_root, "audio/flac", "audio", b"or")
        p_orphan_child = self._create_asset_with_blob(f_orphan_child, "audio/flac", "audio", b"oc")
        p_orphan_img = self._create_asset_with_blob(f_orphan_img, "image/png", "image", b"oi")
        p_orphan_txt = self._create_asset_with_blob(f_orphan_txt, "text/plain", "text", b"ot")

        # Kept family: track references child only -> unreferenced parent root MUST stay protected
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_kept_root}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": pcm_kept_child, "parent_hash": pcm_kept_root}),
            201,
        )
        self._link_audio_asset(pcm_kept_root, f_root_kept)
        self._link_audio_asset(pcm_kept_child, f_child_kept)
        self.assertResponseCode(self.dispatch("CreateTrack", {"title": "Live", "pcm_hash": pcm_kept_child}), 201)

        # Fully unreferenced family (root + child) -> both eligible
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_dead_root}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": pcm_dead_child, "parent_hash": pcm_dead_root}),
            201,
        )
        self._link_audio_asset(pcm_dead_root, f_orphan_root)
        self._link_audio_asset(pcm_dead_child, f_orphan_child)

        # Unreferenced Image & Text
        self.execute_raw_sqls(
            [
                ("PRAGMA foreign_keys = ON;", ()),
                ("INSERT INTO Image (image_hash, file_hash) VALUES (?, ?)", ("img_dead", f_orphan_img)),
                ("INSERT INTO Text (text_hash, file_hash, format) VALUES (?, ?, 'txt')", ("txt_dead", f_orphan_txt)),
            ]
        )

        # Default (all flags false) finds nothing
        default_dry = self.dispatch("cas.prune_orphans", {"dry_run": True})
        self.assertResponseCode(default_dry, 200)
        self.assertEqual(default_dry["data"]["deleted_count"], 0)
        self.assertEqual(default_dry["data"]["pruned_audio_count"], 0)
        self.assertEqual(default_dry["data"]["pruned_image_count"], 0)
        self.assertEqual(default_dry["data"]["pruned_text_count"], 0)

        # Dry-run with all flags enabled previews counts + downstream assets without mutating
        dry_all = self.dispatch(
            "cas.prune_orphans",
            {
                "dry_run": True,
                "prune_unreferenced_audio": True,
                "prune_unreferenced_images": True,
                "prune_unreferenced_texts": True,
            },
        )
        self.assertResponseCode(dry_all, 200)
        d = dry_all["data"]
        self.assertCountEqual(d["pruned_audio_hashes"], [pcm_dead_child, pcm_dead_root])
        self.assertEqual(d["pruned_image_hashes"], ["img_dead"])
        self.assertEqual(d["pruned_text_hashes"], ["txt_dead"])
        orphan_hashes = {o["file_hash"] for o in d["orphans"]}
        self.assertEqual(orphan_hashes, {f_orphan_root, f_orphan_child, f_orphan_img, f_orphan_txt})
        for p in (p_root_kept, p_child_kept, p_orphan_root, p_orphan_child, p_orphan_img, p_orphan_txt):
            self.assertTrue(os.path.exists(p))

        # Real execution prunes unreferenced entities + downstream assets and preserves kept family
        exec_all = self.dispatch(
            "cas.prune_orphans",
            {
                "dry_run": False,
                "prune_unreferenced_audio": True,
                "prune_unreferenced_images": True,
                "prune_unreferenced_texts": True,
            },
        )
        self.assertResponseCode(exec_all, 200)
        ed = exec_all["data"]
        self.assertEqual(ed["pruned_audio_count"], 2)
        self.assertEqual(ed["pruned_image_count"], 1)
        self.assertEqual(ed["pruned_text_count"], 1)
        self.assertEqual(ed["deleted_count"], 4)

        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_kept_root}), 200)
        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_kept_child}), 200)
        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_dead_root}), 404)
        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_dead_child}), 404)
        self.assertTrue(os.path.exists(p_root_kept))
        self.assertTrue(os.path.exists(p_child_kept))
        for p in (p_orphan_root, p_orphan_child, p_orphan_img, p_orphan_txt):
            self.assertFalse(os.path.exists(p))


    def test_cas_prune_empty_file_hashes_prunes_only_assetless_audio_and_handles_multihop(self):
        pcm_assetless = self.valid_pcm_hash("pcm_only_assetless")
        f_blob_orphan = "9" * 64
        p_blob_orphan = self._create_asset_with_blob(f_blob_orphan, "audio/flac", "audio", b"keepblob")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_assetless}), 201)

        # Explicit empty file_hashes must NOT sweep blob orphans, while pruning asset-less unreferenced audio
        res = self.dispatch(
            "cas.prune_orphans",
            {
                "dry_run": False,
                "file_hashes": [],
                "prune_unreferenced_audio": True,
            },
        )
        self.assertResponseCode(res, 200)
        self.assertEqual(res["data"]["pruned_audio_hashes"], [pcm_assetless])
        self.assertEqual(res["data"]["deleted_count"], 0)
        self.assertTrue(os.path.exists(p_blob_orphan))

        # Multi-hop unreferenced chain (created with triggers temporarily off) converges in one prune call
        self.execute_raw_sqls(
            [
                ("PRAGMA foreign_keys = OFF;", ()),
                ("DROP TRIGGER IF EXISTS trg_audio_star_insert;", ()),
                ("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('zzz_root', NULL)", ()),
                ("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('aaa_mid', 'zzz_root')", ()),
                ("INSERT INTO Audio (pcm_hash, parent_hash) VALUES ('mmm_leaf', 'aaa_mid')", ()),
                (
                    "CREATE TRIGGER trg_audio_star_insert BEFORE INSERT ON Audio "
                    "WHEN NEW.parent_hash IS NOT NULL BEGIN "
                    "SELECT CASE WHEN EXISTS (SELECT 1 FROM Audio WHERE pcm_hash = NEW.parent_hash AND parent_hash IS NOT NULL) "
                    "THEN RAISE(ABORT, 'Star topology violation: grandchild audio not allowed') END; END;",
                    (),
                ),
            ]
        )
        chain_res = self.dispatch(
            "cas.prune_orphans",
            {"dry_run": False, "file_hashes": [], "prune_unreferenced_audio": True},
        )
        self.assertResponseCode(chain_res, 200)
        self.assertEqual(chain_res["data"]["pruned_audio_hashes"], ["aaa_mid", "mmm_leaf", "zzz_root"])

        # Clean up blob orphan
        self.assertResponseCode(
            self.dispatch("cas.prune_orphans", {"dry_run": False, "file_hashes": [f_blob_orphan]}),
            200,
        )

    def test_cas_prune_restores_audio_and_ancestor_when_blob_staging_fails(self):
        if os.geteuid() == 0:
            self.skipTest("chmod 0555 does not block rename as root")
        f_root = "7" * 64
        f_child = "8" * 64
        pcm_root = self.valid_pcm_hash("pcm_stage_fail_root")
        pcm_child = self.valid_pcm_hash("pcm_stage_fail_child")
        p_root = self._create_asset_with_blob(f_root, "audio/flac", "audio", b"sfr")
        p_child = self._create_asset_with_blob(f_child, "audio/flac", "audio", b"sfc")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_root}), 201)
        self.assertResponseCode(
            self.dispatch("CreateAudio", {"pcm_hash": pcm_child, "parent_hash": pcm_root}),
            201,
        )
        self._link_audio_asset(pcm_root, f_root)
        self._link_audio_asset(pcm_child, f_child)

        child_dir = os.path.dirname(p_child)
        os.chmod(child_dir, 0o555)
        try:
            res = self.dispatch(
                "cas.prune_orphans",
                {
                    "dry_run": False,
                    "file_hashes": [f_root, f_child],
                    "prune_unreferenced_audio": True,
                },
            )
            self.assertResponseCode(res, 200)
            self.assertEqual(res["data"]["pruned_audio_count"], 0)
            self.assertGreaterEqual(len(res["data"]["failed_files"]), 1)
            self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_child}), 200)
            self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_root}), 200)
            self.assertTrue(os.path.exists(p_child))
            self.assertTrue(os.path.exists(p_root))
        finally:
            os.chmod(child_dir, 0o755)
            self.dispatch(
                "cas.prune_orphans",
                {
                    "dry_run": False,
                    "file_hashes": [f_root, f_child],
                    "prune_unreferenced_audio": True,
                },
            )

    def test_track_delete_trims_whitespace_around_id(self):
        pcm = self.valid_pcm_hash("pcm_track_del_trim")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm}), 201)
        tr = self.dispatch("CreateTrack", {"title": "Trimmed Track", "pcm_hash": pcm})
        self.assertResponseCode(tr, 201)
        track_id = tr["data"]["id"]
        try:
            self.assertResponseCode(self.dispatch("track.delete", {"id": "   "}), 400)
            deleted = self.dispatch("track.delete", {"id": f"  {track_id}  "})
            self.assertResponseCode(deleted, 200)
            self.assertEqual(deleted["data"]["id"], track_id)
            self.assertResponseCode(self.dispatch("GetTrack", {"id": track_id}), 404)
        finally:
            self.dispatch("track.delete", {"id": track_id})
            self.dispatch("audio.delete", {"pcm_hash": pcm})

    def test_cas_prune_subset_filter_dry_run_live_parity_includes_zero_blob(self):
        pcm_zero = self.valid_pcm_hash("pcm_subset_zero")
        pcm_sel = self.valid_pcm_hash("pcm_subset_sel")
        pcm_keep = self.valid_pcm_hash("pcm_subset_keep")
        f_sel = "5" * 64
        f_keep = "6" * 64
        p_sel = self._create_asset_with_blob(f_sel, "audio/flac", "audio", b"selblob")
        p_keep = self._create_asset_with_blob(f_keep, "audio/flac", "audio", b"keepblob2")
        for pcm in (pcm_zero, pcm_sel, pcm_keep):
            self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm}), 201)
        self._link_audio_asset(pcm_sel, f_sel)
        self._link_audio_asset(pcm_keep, f_keep)
        try:
            dry_empty = self.dispatch(
                "cas.prune_orphans",
                {"dry_run": True, "file_hashes": [], "prune_unreferenced_audio": True},
            )
            self.assertResponseCode(dry_empty, 200)
            self.assertEqual(dry_empty["data"]["deleted_count"], 0)
            self.assertEqual(dry_empty["data"]["pruned_audio_hashes"], [pcm_zero])

            dry_sub = self.dispatch(
                "cas.prune_orphans",
                {"dry_run": True, "file_hashes": [f_sel], "prune_unreferenced_audio": True},
            )
            self.assertResponseCode(dry_sub, 200)
            self.assertEqual(dry_sub["data"]["deleted_count"], 1)
            self.assertEqual(dry_sub["data"]["pruned_audio_hashes"], sorted([pcm_sel, pcm_zero]))

            live_sub = self.dispatch(
                "cas.prune_orphans",
                {"dry_run": False, "file_hashes": [f_sel], "prune_unreferenced_audio": True},
            )
            self.assertResponseCode(live_sub, 200)
            self.assertEqual(live_sub["data"]["deleted_count"], dry_sub["data"]["deleted_count"])
            self.assertEqual(live_sub["data"]["pruned_audio_hashes"], dry_sub["data"]["pruned_audio_hashes"])
            self.assertFalse(os.path.exists(p_sel))
            self.assertTrue(os.path.exists(p_keep))
            self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_keep}), 200)
        finally:
            self.dispatch(
                "cas.prune_orphans",
                {"dry_run": False, "file_hashes": [f_sel, f_keep], "prune_unreferenced_audio": True},
            )


if __name__ == "__main__":
    unittest.main()
