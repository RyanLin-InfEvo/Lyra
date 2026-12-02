# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import unittest
from base_test_case import BaseLyraTestCase


class TestTrackAlbumRelations(BaseLyraTestCase):
    def _create_track(self, title="Test Track", pcm_hash="a" * 64):
        audio_resp = self.dispatch(
            "CreateAudio",
            {
                "pcm_hash": pcm_hash,
                "duration": 180000,
                "sample_rate": 44100,
                "bit_depth": 16,
                "channels": 2,
            },
        )
        self.assertIn(audio_resp["code"], (200, 201), audio_resp)
        resp = self.dispatch("CreateTrack", {"title": title, "pcm_hash": pcm_hash})
        self.assertEqual(resp["code"], 201, resp)
        return resp["data"]["id"]

    def _create_album(self, title="Test Album"):
        resp = self.dispatch("CreateAlbum", {"title": title})
        self.assertEqual(resp["code"], 201, resp)
        return resp["data"]["id"]

    def test_add_update_remove_track_album_and_clear_all(self):
        track_id = self._create_track("Track A")
        album_id_1 = self._create_album("Album One")
        album_id_2 = self._create_album("Album Two")

        # 1. Add track to album 1
        add_resp = self.dispatch(
            "AddTrackAlbum",
            {"track_id": track_id, "album_id": album_id_1, "position": 3},
        )
        self.assertEqual(add_resp["code"], 201, add_resp)
        self.assertEqual(add_resp["data"]["track_id"], track_id)
        self.assertEqual(add_resp["data"]["album_id"], album_id_1)
        self.assertEqual(add_resp["data"]["position"], 3)

        # Verify hydrated GetTrack returns album_title and track_number
        get_resp = self.dispatch("GetTrack", {"id": track_id})
        self.assertEqual(get_resp["code"], 200, get_resp)
        self.assertEqual(get_resp["data"]["album_title"], "Album One")
        self.assertEqual(get_resp["data"]["track_number"], 3)

        # 2. Update position
        upd_resp = self.dispatch(
            "UpdateTrackAlbum",
            {"track_id": track_id, "album_id": album_id_1, "position": 7},
        )
        self.assertEqual(upd_resp["code"], 200, upd_resp)
        get_resp = self.dispatch("GetTrack", {"id": track_id})
        self.assertEqual(get_resp["data"]["track_number"], 7)

        # 3. Link second album and remove specific album_id
        add_resp_2 = self.dispatch(
            "AddTrackAlbum",
            {"track_id": track_id, "album_id": album_id_2, "position": 1},
        )
        self.assertEqual(add_resp_2["code"], 201, add_resp_2)

        rem_specific = self.dispatch(
            "RemoveTrackAlbum",
            {"track_id": track_id, "album_id": album_id_2},
        )
        self.assertEqual(rem_specific["code"], 200, rem_specific)

        # Removing again returns RelationNotFound (404)
        rem_again = self.dispatch(
            "RemoveTrackAlbum",
            {"track_id": track_id, "album_id": album_id_2},
        )
        self.assertEqual(rem_again["code"], 404, rem_again)
        self.assertEqual(rem_again["error"]["type"], "RelationNotFound")

        # 4. Remove all albums by omitting album_id (clears album on track)
        rem_all = self.dispatch(
            "RemoveTrackAlbum",
            {"track_id": track_id},
        )
        self.assertEqual(rem_all["code"], 200, rem_all)

        # Verify hydrated GetTrack now has null/absent album_title
        get_after_clear = self.dispatch("GetTrack", {"id": track_id})
        self.assertEqual(get_after_clear["code"], 200, get_after_clear)
        self.assertIsNone(get_after_clear["data"].get("album_title"))

        # Idempotent clear when track has no album links
        rem_all_again = self.dispatch(
            "RemoveTrackAlbum",
            {"track_id": track_id},
        )
        self.assertEqual(rem_all_again["code"], 200, rem_all_again)

    def test_track_album_error_cases(self):
        missing_uuid = "00000000-0000-4000-8000-000000000000"
        track_id = self._create_track("Track B", pcm_hash="b" * 64)
        album_id = self._create_album("Album B")

        # Add with missing track
        r1 = self.dispatch(
            "AddTrackAlbum", {"track_id": missing_uuid, "album_id": album_id}
        )
        self.assertEqual(r1["code"], 404, r1)
        self.assertEqual(r1["error"]["type"], "TrackNotFound")

        # Add with missing album
        r2 = self.dispatch(
            "AddTrackAlbum", {"track_id": track_id, "album_id": missing_uuid}
        )
        self.assertEqual(r2["code"], 404, r2)
        self.assertEqual(r2["error"]["type"], "AlbumNotFound")

        # Remove all albums for missing track
        r3 = self.dispatch(
            "RemoveTrackAlbum", {"track_id": missing_uuid}
        )
        self.assertEqual(r3["code"], 404, r3)
        self.assertEqual(r3["error"]["type"], "TrackNotFound")

        # Update non-existent relation -> 404 RelationNotFound
        r4 = self.dispatch(
            "UpdateTrackAlbum",
            {"track_id": track_id, "album_id": album_id, "position": 2},
        )
        self.assertEqual(r4["code"], 404, r4)
        self.assertEqual(r4["error"]["type"], "RelationNotFound")

        # Validation errors -> 400
        r5 = self.dispatch(
            "AddTrackAlbum",
            {"track_id": "not-a-uuid", "album_id": album_id},
        )
        self.assertEqual(r5["code"], 400, r5)
        self.assertEqual(r5["error"]["type"], "InvalidValue", r5)

        r6 = self.dispatch(
            "UpdateTrackAlbum",
            {"track_id": track_id, "album_id": album_id, "position": "bad"},
        )
        self.assertEqual(r6["code"], 400, r6)
        self.assertEqual(r6["error"]["type"], "InvalidValue", r6)

        # Explicit null or empty album_id must fail fast, NOT clear all albums
        r7 = self.dispatch(
            "RemoveTrackAlbum",
            {"track_id": track_id, "album_id": None},
        )
        self.assertEqual(r7["code"], 400, r7)
        self.assertEqual(r7["error"]["type"], "InvalidValue", r7)

        r8 = self.dispatch(
            "RemoveTrackAlbum",
            {"track_id": track_id, "album_id": ""},
        )
        self.assertEqual(r8["code"], 400, r8)
        self.assertEqual(r8["error"]["type"], "InvalidValue", r8)

        # Missing required fields -> 400 MissingParameter
        r9 = self.dispatch("RemoveTrackAlbum", {})
        self.assertEqual(r9["code"], 400, r9)
        self.assertEqual(r9["error"]["type"], "MissingParameter", r9)

        r10 = self.dispatch(
            "UpdateTrackAlbum",
            {"track_id": track_id, "album_id": album_id},
        )
        self.assertEqual(r10["code"], 400, r10)
        self.assertEqual(r10["error"]["type"], "MissingParameter", r10)


if __name__ == "__main__":
    unittest.main()
