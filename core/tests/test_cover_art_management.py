# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import subprocess
import uuid
from base_test_case import BaseLyraTestCase


class TestCoverArtManagement(BaseLyraTestCase):

    def _create_image(self, filename, color="red", size="128x128"):
        path = os.path.join(self.test_db_dir, filename)
        cmd = [
            "ffmpeg", "-y", "-v", "error",
            "-f", "lavfi", "-i", f"color=c={color}:s={size}",
            "-vframes", "1", path
        ]
        subprocess.run(cmd, check=True)
        return path

    def test_cpp_image_service_unit_tests(self):
        repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        binary_path = os.path.join(repo_root, "core", "build", "image_service_test")
        if not os.path.exists(binary_path):
            self.fail(f"image_service_test binary not found at {binary_path}")

        temp_dir = os.path.join(self.test_db_dir, "cpp_image_service")
        result = subprocess.run(
            [binary_path, temp_dir],
            capture_output=True,
            text=True,
        )
        self.assertEqual(
            result.returncode,
            0,
            f"image_service_test failed:\nSTDOUT:\n{result.stdout}\nSTDERR:\n{result.stderr}",
        )
        self.assertIn("ALL_IMAGE_SERVICE_TESTS_PASSED", result.stdout)

    def test_ingest_image_and_validation(self):
        # 1. Valid PNG ingest
        png_path = self._create_image("cover_red.png", color="red", size="200x150")
        res = self.dispatch("IngestImage", {
            "source_path": png_path,
            "source_type": "user_upload",
            "note": "Front artwork",
        })
        self.assertResponseCode(res, 200)
        self.assertEqual(res.get("status"), "success")
        data = res["data"]
        self.assertEqual(len(data["image_hash"]), 64)
        self.assertEqual(data["image_hash"], data["file_hash"])
        self.assertEqual(data["mime_type"], "image/png")
        self.assertEqual(data["width"], 200)
        self.assertEqual(data["height"], 150)
        self.assertGreater(data["file_size"], 0)
        self.assertTrue(os.path.exists(data["path"]))

        # Verify Source_Data was created
        sd_res = self.dispatch("source_data.get_by_asset", {"file_hash": data["file_hash"]})
        self.assertResponseCode(sd_res, 200)
        self.assertEqual(sd_res["data"]["source_type"], "user_upload")

        # 2. Deduplication on re-ingest
        res_dup = self.dispatch("IngestImage", {"source_path": png_path})
        self.assertResponseCode(res_dup, 200)
        self.assertEqual(res_dup["data"]["image_hash"], data["image_hash"])

        # 3. Non-image file rejected with 400 InvalidValue
        bad_path = os.path.join(self.test_db_dir, "bad.txt")
        with open(bad_path, "w", encoding="utf-8") as f:
            f.write("definitely not an image")
        res_bad = self.dispatch("IngestImage", {"source_path": bad_path})
        self.assertResponseCode(res_bad, 400)
        self.assertEqual(res_bad["error"]["type"], "InvalidValue")

        # 4. Missing file -> 404 NotFound
        res_missing = self.dispatch("IngestImage", {"source_path": os.path.join(self.test_db_dir, "missing.png")})
        self.assertResponseCode(res_missing, 404)
        self.assertEqual(res_missing["error"]["type"], "NotFound")

        # 5. "BM hello" plain text must NOT pass BMP magic-byte check -> 400 InvalidValue
        bm_txt = os.path.join(self.test_db_dir, "bm_fake.txt")
        with open(bm_txt, "wb") as f:
            f.write(b"BM hello world")
        res_bm = self.dispatch("IngestImage", {"source_path": bm_txt})
        self.assertResponseCode(res_bm, 400)
        self.assertEqual(res_bm["error"]["type"], "InvalidValue")

        # 6. 0-byte file -> 400 InvalidValue
        zero_path = os.path.join(self.test_db_dir, "empty.png")
        with open(zero_path, "wb") as f:
            pass
        res_zero = self.dispatch("IngestImage", {"source_path": zero_path})
        self.assertResponseCode(res_zero, 400)
        self.assertEqual(res_zero["error"]["type"], "InvalidValue")

        # 7. >25 MiB file -> 400 OutOfRange
        big_path = os.path.join(self.test_db_dir, "too_big.png")
        with open(big_path, "wb") as f:
            f.truncate(25 * 1024 * 1024 + 1)
        res_big = self.dispatch("IngestImage", {"source_path": big_path})
        self.assertResponseCode(res_big, 400)
        self.assertEqual(res_big["error"]["type"], "OutOfRange")
        os.remove(big_path)

        # 8. Directory path -> 400 InvalidValue
        res_dir = self.dispatch("IngestImage", {"source_path": self.test_db_dir})
        self.assertResponseCode(res_dir, 400)
        self.assertEqual(res_dir["error"]["type"], "InvalidValue")

        # 9. Missing/empty/null source_path -> 400
        res_empty_req = self.dispatch("IngestImage", {})
        self.assertResponseCode(res_empty_req, 400)
        self.assertEqual(res_empty_req["error"]["type"], "MissingParameter")
        res_null_src = self.dispatch("IngestImage", {"source_path": None})
        self.assertResponseCode(res_null_src, 400)
        self.assertEqual(res_null_src["error"]["type"], "MissingParameter")
        res_blank_src = self.dispatch("IngestImage", {"source_path": ""})
        self.assertResponseCode(res_blank_src, 400)
        self.assertEqual(res_blank_src["error"]["type"], "InvalidValue")

    def test_set_and_unlink_entity_image(self):
        img1 = self.dispatch("IngestImage", {"source_path": self._create_image("a.jpg", "blue", "120x120")})["data"]
        img2 = self.dispatch("IngestImage", {"source_path": self._create_image("b.png", "green", "140x140")})["data"]

        album_id = self.dispatch("CreateAlbum", {"title": "Cover Test Album"})["data"]["id"]

        # Non-existent entity -> 404 EntityNotFound
        res_no_ent = self.dispatch("SetEntityImage", {
            "entity_id": str(uuid.uuid4()),
            "image_hash": img1["image_hash"],
            "role": "front",
        })
        self.assertResponseCode(res_no_ent, 404)
        self.assertEqual(res_no_ent["error"]["type"], "EntityNotFound")

        # Non-existent image -> 404 NotFound
        res_no_img = self.dispatch("SetEntityImage", {
            "entity_id": album_id,
            "image_hash": "0" * 64,
            "role": "front",
        })
        self.assertResponseCode(res_no_img, 404)
        self.assertEqual(res_no_img["error"]["type"], "NotFound")

        # Invalid role -> 400 InvalidValue
        res_bad_role = self.dispatch("SetEntityImage", {
            "entity_id": album_id,
            "image_hash": img1["image_hash"],
            "role": "invalid_role",
        })
        self.assertResponseCode(res_bad_role, 400)
        self.assertEqual(res_bad_role["error"]["type"], "InvalidValue")

        # Set front (single-slot default replace_role=True)
        res_set1 = self.dispatch("SetEntityImage", {
            "entity_id": album_id,
            "image_hash": img1["image_hash"],
            "role": "front",
        })
        self.assertResponseCode(res_set1, 200)
        self.assertEqual(res_set1["data"]["role"], "front")
        self.assertEqual(res_set1["data"]["entity_id"], album_id)

        # Replace front with img2
        res_set2 = self.dispatch("SetEntityImage", {
            "entity_id": album_id,
            "image_hash": img2["image_hash"],
            "role": "front",
        })
        self.assertResponseCode(res_set2, 200)

        imgs_front = self.dispatch("GetEntityImages", {"entity_id": album_id, "role": "front"})["data"]
        self.assertEqual(len(imgs_front), 1)
        self.assertEqual(imgs_front[0]["image_hash"], img2["image_hash"])

        # Multi-image role 'leaflet' defaults to replace_role=False
        self.assertResponseCode(self.dispatch("SetEntityImage", {
            "entity_id": album_id,
            "image_hash": img1["image_hash"],
            "role": "leaflet",
        }), 200)
        # Also test UnlinkEntityImage validation (neither image_hash nor role -> 400 MissingParameter)
        res_unlink_empty = self.dispatch("UnlinkEntityImage", {"entity_id": album_id})
        self.assertResponseCode(res_unlink_empty, 400)
        self.assertEqual(res_unlink_empty["error"]["type"], "MissingParameter")

        # Invalid role on GetEntityImages and UnlinkEntityImage -> 400 InvalidValue
        res_get_bad_role = self.dispatch("GetEntityImages", {"entity_id": album_id, "role": "bogus"})
        self.assertResponseCode(res_get_bad_role, 400)
        self.assertEqual(res_get_bad_role["error"]["type"], "InvalidValue")

        res_unlink_bad_role = self.dispatch("UnlinkEntityImage", {"entity_id": album_id, "role": "bogus"})
        self.assertResponseCode(res_unlink_bad_role, 400)
        self.assertEqual(res_unlink_bad_role["error"]["type"], "InvalidValue")

        # Null required params -> 400 MissingParameter
        res_set_null = self.dispatch("SetEntityImage", {"entity_id": None, "image_hash": img1["image_hash"], "role": "front"})
        self.assertResponseCode(res_set_null, 400)
        self.assertEqual(res_set_null["error"]["type"], "MissingParameter")

        # Unlink by role
        res_unlink = self.dispatch("UnlinkEntityImage", {"entity_id": album_id, "role": "front"})
        self.assertResponseCode(res_unlink, 200)
        self.assertEqual(res_unlink["data"]["removed_count"], 1)

        # Unlink again -> 404 RelationNotFound
        res_unlink_miss = self.dispatch("UnlinkEntityImage", {"entity_id": album_id, "role": "front"})
        self.assertResponseCode(res_unlink_miss, 404)
        self.assertEqual(res_unlink_miss["error"]["type"], "RelationNotFound")

        # Unlink on non-existent entity -> 404 EntityNotFound
        res_unlink_no_ent = self.dispatch("UnlinkEntityImage", {
            "entity_id": str(uuid.uuid4()),
            "role": "front",
        })
        self.assertResponseCode(res_unlink_no_ent, 404)
        self.assertEqual(res_unlink_no_ent["error"]["type"], "EntityNotFound")

    def test_list_images_tag_cover_and_collection_tiles(self):
        img1 = self.dispatch("IngestImage", {"source_path": self._create_image("t1.png", "red", "100x100")})["data"]
        img2 = self.dispatch("IngestImage", {"source_path": self._create_image("t2.png", "blue", "100x100")})["data"]
        img3 = self.dispatch("IngestImage", {"source_path": self._create_image("t3.png", "green", "100x100")})["data"]

        # Create Artist, Album, Tracks, Playlist, Tag
        artist_id = self.dispatch("CreateArtist", {"name": "Mosaic Artist"})["data"]["id"]
        album_id = self.dispatch("CreateAlbum", {"title": "Mosaic Album"})["data"]["id"]
        pcm_m1 = self.valid_pcm_hash("pcm-m1")
        pcm_m2 = self.valid_pcm_hash("pcm-m2")
        self.ensure_audio(pcm_m1)
        self.ensure_audio(pcm_m2)
        t1_id = self.dispatch("CreateTrack", {"pcm_hash": pcm_m1, "title": "M1"})["data"]["id"]
        t2_id = self.dispatch("CreateTrack", {"pcm_hash": pcm_m2, "title": "M2"})["data"]["id"]
        playlist_id = self.dispatch("CreatePlaylist", {"title": "Mosaic Playlist"})["data"]["id"]
        tag_id = self.dispatch("tag.create", {"name": "Synthwave", "category": "genre"})["data"]["id"]

        self.assertResponseCode(self.dispatch("AddTrackAlbum", {"track_id": t1_id, "album_id": album_id, "position": 1}), 201)
        self.assertResponseCode(self.dispatch("AddTrackAlbum", {"track_id": t2_id, "album_id": album_id, "position": 2}), 201)
        self.assertResponseCode(self.dispatch("AddTrackArtist", {"track_id": t1_id, "artist_id": artist_id, "role": "main"}), 201)
        self.assertResponseCode(self.dispatch("AddPlaylistTrack", {"playlist_id": playlist_id, "track_id": t1_id, "position": 1}), 201)
        self.assertResponseCode(self.dispatch("AddPlaylistTrack", {"playlist_id": playlist_id, "track_id": t2_id, "position": 2}), 201)
        self.assertResponseCode(self.dispatch("tag.assign", {"entity_id": t1_id, "tag_id": tag_id}), 201)
        self.assertResponseCode(self.dispatch("tag.assign", {"entity_id": t2_id, "tag_id": tag_id}), 201)

        # Empty collection tiles before any covers
        res_empty = self.dispatch("GetCollectionCoverTiles", {"entity_id": playlist_id})
        self.assertResponseCode(res_empty, 200)
        self.assertEqual(res_empty["data"]["mode"], "empty")
        self.assertIsNone(res_empty["data"]["primary"])
        self.assertEqual(res_empty["data"]["tiles"], [])

        # Set covers on tracks
        self.assertResponseCode(self.dispatch("SetEntityImage", {"entity_id": t1_id, "image_hash": img1["image_hash"], "role": "front"}), 200)
        self.assertResponseCode(self.dispatch("SetEntityImage", {"entity_id": t2_id, "image_hash": img2["image_hash"], "role": "front"}), 200)

        # GetAlbumCover -> fallback to first track (t1) with is_custom=False
        res_alb_cov = self.dispatch("GetAlbumCover", {"album_id": album_id})
        self.assertResponseCode(res_alb_cov, 200)
        self.assertEqual(res_alb_cov["data"]["image_hash"], img1["image_hash"])
        self.assertEqual(res_alb_cov["data"]["is_custom"], False)
        self.assertIn("dominant_color", res_alb_cov["data"])
        self.assertEqual(res_alb_cov["data"]["role"], "front")

        # GetAlbumCover / GetTrackCover for non-existent IDs -> AlbumNotFound / TrackNotFound
        res_no_alb = self.dispatch("GetAlbumCover", {"album_id": str(uuid.uuid4())})
        self.assertResponseCode(res_no_alb, 404)
        self.assertEqual(res_no_alb["error"]["type"], "AlbumNotFound")

        res_no_trk = self.dispatch("GetTrackCover", {"track_id": str(uuid.uuid4())})
        self.assertResponseCode(res_no_trk, 404)
        self.assertEqual(res_no_trk["error"]["type"], "TrackNotFound")

        # GetTagCover -> fallback (is_custom=False)
        res_tag_fb = self.dispatch("GetTagCover", {"tag_id": tag_id})
        self.assertResponseCode(res_tag_fb, 200)
        self.assertEqual(res_tag_fb["data"]["is_custom"], False)

        # GetTagCover non-existent -> TagNotFound
        res_tag_404 = self.dispatch("GetTagCover", {"tag_id": str(uuid.uuid4())})
        self.assertResponseCode(res_tag_404, 404)
        self.assertEqual(res_tag_404["error"]["type"], "TagNotFound")

        # GetCollectionCoverTiles for playlist -> mosaic with 2 tiles
        res_pl_tiles = self.dispatch("GetCollectionCoverTiles", {"entity_id": playlist_id, "max_tiles": 4})
        self.assertResponseCode(res_pl_tiles, 200)
        self.assertEqual(res_pl_tiles["data"]["mode"], "mosaic")
        self.assertEqual(res_pl_tiles["data"]["entity_type"], "playlist")
        self.assertEqual(len(res_pl_tiles["data"]["tiles"]), 2)
        self.assertEqual(res_pl_tiles["data"]["tiles"][0]["image_hash"], img1["image_hash"])
        self.assertEqual(res_pl_tiles["data"]["tiles"][1]["image_hash"], img2["image_hash"])

        # Set custom cover on tag -> GetTagCover is_custom=True & GetCollectionCoverTiles mode="custom"
        self.assertResponseCode(self.dispatch("SetEntityImage", {"entity_id": tag_id, "image_hash": img3["image_hash"], "role": "front"}), 200)
        res_tag_custom = self.dispatch("GetTagCover", {"tag_id": tag_id})
        self.assertResponseCode(res_tag_custom, 200)
        self.assertEqual(res_tag_custom["data"]["image_hash"], img3["image_hash"])
        self.assertEqual(res_tag_custom["data"]["is_custom"], True)

        res_tag_tiles = self.dispatch("GetCollectionCoverTiles", {"entity_id": tag_id})
        self.assertResponseCode(res_tag_tiles, 200)
        self.assertEqual(res_tag_tiles["data"]["mode"], "custom")
        self.assertEqual(len(res_tag_tiles["data"]["tiles"]), 1)
        self.assertEqual(res_tag_tiles["data"]["primary"]["image_hash"], img3["image_hash"])

        # GetCollectionCoverTiles rejects non-collection entity (track) with 400 InvalidValue
        res_trk_tiles = self.dispatch("GetCollectionCoverTiles", {"entity_id": t1_id})
        self.assertResponseCode(res_trk_tiles, 400)
        self.assertEqual(res_trk_tiles["error"]["type"], "InvalidValue")

        # GetCollectionCoverTiles non-existent -> 404 EntityNotFound
        res_ent_404 = self.dispatch("GetCollectionCoverTiles", {"entity_id": str(uuid.uuid4())})
        self.assertResponseCode(res_ent_404, 404)
        self.assertEqual(res_ent_404["error"]["type"], "EntityNotFound")

        # ListImages global & entity-scoped
        res_list_all = self.dispatch("ListImages", {"offset": 0, "limit": 50})
        self.assertResponseCode(res_list_all, 200)
        self.assertGreaterEqual(res_list_all["data"]["total"], 3)
        by_hash = {item["image_hash"]: item for item in res_list_all["data"]["items"]}
        for h in (img1["image_hash"], img2["image_hash"], img3["image_hash"]):
            self.assertIn(h, by_hash)
            self.assertGreaterEqual(by_hash[h]["reference_count"], 1)

        res_list_pl = self.dispatch("ListImages", {"entity_id": playlist_id})
        self.assertResponseCode(res_list_pl, 200)
        self.assertEqual(res_list_pl["data"]["total"], 2)

        # ListImages(entity_id) includes direct entity image for tag & playlist
        res_list_tag = self.dispatch("ListImages", {"entity_id": tag_id})
        self.assertResponseCode(res_list_tag, 200)
        tag_hashes = {item["image_hash"] for item in res_list_tag["data"]["items"]}
        self.assertIn(img3["image_hash"], tag_hashes)

        # ListImages with non-existent entity_id -> 404 EntityNotFound
        res_list_no_ent = self.dispatch("ListImages", {"entity_id": str(uuid.uuid4())})
        self.assertResponseCode(res_list_no_ent, 404)
        self.assertEqual(res_list_no_ent["error"]["type"], "EntityNotFound")

        # Out-of-range bounds on GetCollectionCoverTiles & ListImages -> 400 OutOfRange
        for bad_max in (0, 17):
            r = self.dispatch("GetCollectionCoverTiles", {"entity_id": playlist_id, "max_tiles": bad_max})
            self.assertResponseCode(r, 400)
            self.assertEqual(r["error"]["type"], "OutOfRange")
        for bad_params in ({"offset": -1}, {"limit": 0}, {"limit": 201}):
            r = self.dispatch("ListImages", bad_params)
            self.assertResponseCode(r, 400)
            self.assertEqual(r["error"]["type"], "OutOfRange")

        # Non-primary role ('leaflet') on playlist must not override GetPlaylistCover fallback
        self.assertResponseCode(self.dispatch("SetEntityImage", {
            "entity_id": playlist_id,
            "image_hash": img3["image_hash"],
            "role": "leaflet",
        }), 200)
        res_pl_cov = self.dispatch("GetPlaylistCover", {"playlist_id": playlist_id})
        self.assertResponseCode(res_pl_cov, 200)
        self.assertEqual(res_pl_cov["data"]["image_hash"], img1["image_hash"])
        self.assertEqual(res_pl_cov["data"]["is_custom"], False)

    def test_work_cover_tiles_and_list_images_search_and_source_label(self):
        img_a = self.dispatch("IngestImage", {"source_path": self._create_image("w_a.png", "cyan", "110x110")})["data"]
        img_b = self.dispatch("IngestImage", {"source_path": self._create_image("w_b.png", "magenta", "110x110")})["data"]
        img_c = self.dispatch("IngestImage", {"source_path": self._create_image("w_c.png", "yellow", "110x110")})["data"]

        # Non-existent work -> 404 WorkNotFound
        res_no_work = self.dispatch("GetWorkCover", {"work_id": str(uuid.uuid4())})
        self.assertResponseCode(res_no_work, 404)
        self.assertEqual(res_no_work["error"]["type"], "WorkNotFound")

        # Create Work, Album, Artist, and 2 Tracks linked to the Work
        work_id = self.dispatch("CreateWork", {"title": "Moonlight Sonata"})["data"]["id"]
        album_id = self.dispatch("CreateAlbum", {"title": "Nocturnes Anthology"})["data"]["id"]
        artist_id = self.dispatch("CreateArtist", {"name": "Ludwig Searchable"})["data"]["id"]
        pcm_w1 = self.valid_pcm_hash("pcm-w1")
        pcm_w2 = self.valid_pcm_hash("pcm-w2")
        self.ensure_audio(pcm_w1)
        self.ensure_audio(pcm_w2)
        wt1_id = self.dispatch("CreateTrack", {"pcm_hash": pcm_w1, "title": "Movement I", "work_id": work_id})["data"]["id"]
        wt2_id = self.dispatch("CreateTrack", {"pcm_hash": pcm_w2, "title": "Movement II", "work_id": work_id})["data"]["id"]

        self.assertResponseCode(self.dispatch("AddTrackAlbum", {"track_id": wt2_id, "album_id": album_id, "position": 1}), 201)
        self.assertResponseCode(self.dispatch("AddTrackArtist", {"track_id": wt1_id, "artist_id": artist_id, "role": "main"}), 201)

        # Empty work -> GetWorkCover 404 NotFound, GetCollectionCoverTiles mode="empty"
        res_empty_cov = self.dispatch("GetWorkCover", {"work_id": work_id})
        self.assertResponseCode(res_empty_cov, 404)
        self.assertEqual(res_empty_cov["error"]["type"], "NotFound")

        res_empty_tiles = self.dispatch("GetCollectionCoverTiles", {"entity_id": work_id})
        self.assertResponseCode(res_empty_tiles, 200)
        self.assertEqual(res_empty_tiles["data"]["entity_type"], "work")
        self.assertEqual(res_empty_tiles["data"]["mode"], "empty")
        self.assertIsNone(res_empty_tiles["data"]["primary"])
        self.assertEqual(res_empty_tiles["data"]["tiles"], [])

        # Link img_a to wt1 directly, img_b to album (so wt2 falls back to album cover)
        self.assertResponseCode(self.dispatch("SetEntityImage", {"entity_id": wt1_id, "image_hash": img_a["image_hash"], "role": "front"}), 200)
        self.assertResponseCode(self.dispatch("SetEntityImage", {"entity_id": album_id, "image_hash": img_b["image_hash"], "role": "front"}), 200)

        # GetWorkCover falls back to linked track/album cover (is_custom=False)
        res_work_fb = self.dispatch("GetWorkCover", {"work_id": work_id})
        self.assertResponseCode(res_work_fb, 200)
        self.assertEqual(res_work_fb["data"]["is_custom"], False)
        self.assertIn(res_work_fb["data"]["image_hash"], {img_a["image_hash"], img_b["image_hash"]})

        # GetCollectionCoverTiles for work -> mosaic with 2 distinct tiles
        res_work_tiles = self.dispatch("GetCollectionCoverTiles", {"entity_id": work_id, "max_tiles": 4})
        self.assertResponseCode(res_work_tiles, 200)
        self.assertEqual(res_work_tiles["data"]["entity_type"], "work")
        self.assertEqual(res_work_tiles["data"]["mode"], "mosaic")
        tile_hashes = {t["image_hash"] for t in res_work_tiles["data"]["tiles"]}
        self.assertEqual(tile_hashes, {img_a["image_hash"], img_b["image_hash"]})

        # Custom cover on work -> GetWorkCover is_custom=True & GetCollectionCoverTiles mode="custom"
        self.assertResponseCode(self.dispatch("SetEntityImage", {"entity_id": work_id, "image_hash": img_c["image_hash"], "role": "front"}), 200)
        res_work_custom = self.dispatch("GetWorkCover", {"work_id": work_id})
        self.assertResponseCode(res_work_custom, 200)
        self.assertEqual(res_work_custom["data"]["image_hash"], img_c["image_hash"])
        self.assertEqual(res_work_custom["data"]["is_custom"], True)

        res_work_custom_tiles = self.dispatch("GetCollectionCoverTiles", {"entity_id": work_id})
        self.assertResponseCode(res_work_custom_tiles, 200)
        self.assertEqual(res_work_custom_tiles["data"]["mode"], "custom")
        self.assertEqual(len(res_work_custom_tiles["data"]["tiles"]), 1)
        self.assertEqual(res_work_custom_tiles["data"]["primary"]["image_hash"], img_c["image_hash"])

        # ListImages search: by album title (case-insensitive)
        res_search_album = self.dispatch("ListImages", {"search": "nocturnes"})
        self.assertResponseCode(res_search_album, 200)
        self.assertEqual(res_search_album["data"]["total"], 1)
        self.assertEqual(res_search_album["data"]["items"][0]["image_hash"], img_b["image_hash"])
        self.assertEqual(res_search_album["data"]["items"][0]["source_label"], "Nocturnes Anthology")

        # ListImages search: by artist name (via Track_Artist)
        res_search_artist = self.dispatch("ListImages", {"search": "ludwig searchable"})
        self.assertResponseCode(res_search_artist, 200)
        artist_match_hashes = {it["image_hash"] for it in res_search_artist["data"]["items"]}
        self.assertIn(img_a["image_hash"], artist_match_hashes)

        # ListImages search: by work title + scoped to work entity_id
        res_search_work = self.dispatch("ListImages", {"entity_id": work_id, "search": "moonlight"})
        self.assertResponseCode(res_search_work, 200)
        self.assertEqual(res_search_work["data"]["total"], 1)
        self.assertEqual(res_search_work["data"]["items"][0]["image_hash"], img_c["image_hash"])
        self.assertEqual(res_search_work["data"]["items"][0]["source_label"], "Moonlight Sonata")

        # ListImages search: by image_hash prefix
        res_search_hash = self.dispatch("ListImages", {"search": img_a["image_hash"][:12]})
        self.assertResponseCode(res_search_hash, 200)
        self.assertEqual(res_search_hash["data"]["total"], 1)
        self.assertEqual(res_search_hash["data"]["items"][0]["image_hash"], img_a["image_hash"])

        # ListImages search: empty string and null mean no filter
        res_search_empty = self.dispatch("ListImages", {"entity_id": work_id, "search": "   "})
        self.assertResponseCode(res_search_empty, 200)
        self.assertEqual(res_search_empty["data"]["total"], 3)

        res_search_null = self.dispatch("ListImages", {"entity_id": work_id, "search": None})
        self.assertResponseCode(res_search_null, 200)
        self.assertEqual(res_search_null["data"]["total"], 3)
