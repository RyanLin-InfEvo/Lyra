# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import sqlite3
import uuid
import json
from base_test_case import BaseLyraTestCase

class TestWorkController(BaseLyraTestCase):

    # -----------
    # Create Test
    # -----------

    def test_work_create_success(self):
        """Test successful Work creation with valid ID and title"""
        work_title = "Symphony No. 5"
        work_id = str(uuid.uuid4())
        res = self.dispatch("CreateWork", {
            "id": work_id, 
            "title": work_title,
            "composition_start_year": 1804,
            "composition_end_year": 1808,
            "iswc": "T-123.456.789-Z"
        })
        
        self.assertResponseCode(res, 201)
        self.assertEqual(res["data"]["title"], work_title)
        self.assertEqual(res["data"]["composition_start_year"], 1804)
        self.assertEqual(res["data"]["composition_end_year"], 1808)
        self.assertEqual(res["data"]["iswc"], "T-123.456.789-Z")
        self.assertTrue("id" in res["data"])

    def test_work_create_missing_required(self):
        """Test missing required parameters (title): JsonValidator should return 400"""
        res = self.dispatch("CreateWork", {"id": str(uuid.uuid4())})
        self.assertValidationError(res, expected_type="MissingParameter")

    def test_work_create_type_mismatch(self):
        """Test parameter type mismatch (e.g., title as integer): Should return 400"""
        res = self.dispatch("CreateWork", {"id": str(uuid.uuid4()), "title": 12345})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_work_create_unreasonable_composition_year(self):
        """Test composition year out of range: Should return 400"""
        work_title = "Symphony No. 5"
        work_id = str(uuid.uuid4())
        res = self.dispatch("CreateWork", {
            "id": work_id, 
            "title": work_title,
            "composition_start_year": 0,
            "composition_end_year": 6000
        })
        self.assertValidationError(res, expected_type="OutOfRange")

    def test_work_create_composition_year_end_earlier_than_start(self):
        """Test composition year end earlier than start: Should return 400"""
        work_title = "Symphony No. 5"
        work_id = str(uuid.uuid4())
        res = self.dispatch("CreateWork", {
            "id": work_id, 
            "title": work_title,
            "composition_start_year": 1900,
            "composition_end_year": 1800
        })
        self.assertValidationError(res, expected_type="OutOfRange")

    def test_work_create_composition_year_out_of_range(self):
        """Test composition year out of range: Should return 400"""
        work_title = "Symphony No. 5"
        work_id = str(uuid.uuid4())
        res = self.dispatch("CreateWork", {
            "id": work_id, 
            "title": work_title,
            "composition_start_year": -1,
            "composition_end_year": 65536
        })
        self.assertValidationError(res, expected_type="OutOfRange")

    # -----------
    # Get Test
    # -----------

    def test_work_get_success(self):
        """Test successful retrieval of an existing Work"""
        work_id = str(uuid.uuid4())
        work_title = "Get Work Test"
        res_create = self.dispatch("CreateWork", {"id": work_id, "title": work_title})
        self.assertResponseCode(res_create, 201)

        real_id = res_create["data"]["id"]
        res_get = self.dispatch("GetWork", {"id": real_id})
        self.assertResponseCode(res_get, 200)
        self.assertEqual(res_get["data"]["title"], work_title)

    def test_work_get_invalid_uuid(self):
        """Test fetching Work with invalid UUID format: Should trigger validation error"""
        res = self.dispatch("GetWork", {"id": "not-a-valid-uuid-format"})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_work_get_not_found(self):
        """Test fetching a non-existent Work: Should return 404"""
        res = self.dispatch("GetWork", {"id": str(uuid.uuid4())})
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "WorkNotFound")

    # -----------
    # Update Test
    # -----------

    def test_work_update_success(self):
        """Test successful update of an existing Work"""
        work_id = str(uuid.uuid4())
        res_create = self.dispatch("CreateWork", {"id": work_id, "title": "Initial Title"})
        self.assertResponseCode(res_create, 201)

        updated_title = "Updated Title"
        updated_year = 2026
        real_id = res_create["data"]["id"]
        res_update = self.dispatch("UpdateWork", {
            "id": real_id, 
            "title": updated_title,
            "composition_start_year": updated_year
        })
        self.assertResponseCode(res_update, 200)
        
        res_get = self.dispatch("GetWork", {"id": real_id})
        self.assertEqual(res_get["data"]["title"], updated_title)
        self.assertEqual(res_get["data"]["composition_start_year"], updated_year)

    def test_work_update_no_fields(self):
        """Test Work update with valid ID but no update fields: Should return 400"""
        work_id = str(uuid.uuid4())
        res = self.dispatch("UpdateWork", {"id": work_id})
        self.assertValidationError(res, expected_type="InvalidValue")

    def test_work_update_not_exist_uuid(self):
        """Test updating a non-existent Work"""
        updated_title = "Updated Title"
        unexist_id = str(uuid.uuid4())
        res_update = self.dispatch("UpdateWork", {"id": unexist_id, "title": updated_title})
        self.assertResponseCode(res_update, 404)
        self.assertEqual(res_update["error"]["type"], "WorkNotFound")

    def test_work_update_same_values(self):
        """Test updating a Work with the same values: Should still return 200 (matched rows)"""
        work_id = str(uuid.uuid4())
        title = "Same Value Test"
        res_create = self.dispatch("CreateWork", {"id": work_id, "title": title})
        self.assertResponseCode(res_create, 201)

        real_id = res_create["data"]["id"]
        # Update with identical title
        res_update = self.dispatch("UpdateWork", {"id": real_id, "title": title})
        
        # In SQLite, matched rows are returned even if values don't change.
        # This test verifies that DatabaseManager doesn't return 0 (and thus doesn't return error).
        self.assertResponseCode(res_update, 200)

    def test_work_create_duplicate_iswc(self):
        """Test creating a work with a duplicate ISWC: Should return 409 Conflict"""
        iswc = "T-999.999.999-A"
        res_create1 = self.dispatch("CreateWork", {
            "id": str(uuid.uuid4()),
            "title": "Work 1",
            "iswc": iswc
        })
        self.assertResponseCode(res_create1, 201)

        res_create2 = self.dispatch("CreateWork", {
            "id": str(uuid.uuid4()),
            "title": "Work 2",
            "iswc": iswc
        })
        self.assertResponseCode(res_create2, 409)
        self.assertEqual(res_create2["error"]["type"], "Conflict")

    def test_work_update_duplicate_iswc(self):
        """Test updating a work to an ISWC that is already used by another work: Should return 409 Conflict"""
        iswc1 = "T-999.999.999-B"
        iswc2 = "T-999.999.999-C"
        
        res_create1 = self.dispatch("CreateWork", {
            "id": str(uuid.uuid4()),
            "title": "Work A",
            "iswc": iswc1
        })
        self.assertResponseCode(res_create1, 201)

        res_create2 = self.dispatch("CreateWork", {
            "id": str(uuid.uuid4()),
            "title": "Work B",
            "iswc": iswc2
        })
        self.assertResponseCode(res_create2, 201)

        real_id_2 = res_create2["data"]["id"]
        # Update work B to use work A's ISWC (iswc1)
        res_update = self.dispatch("UpdateWork", {
            "id": real_id_2,
            "iswc": iswc1
        })
        self.assertResponseCode(res_update, 409)
        self.assertEqual(res_update["error"]["type"], "Conflict")

    def test_work_update_start_greater_than_existing_end(self):
        """Test updating start year to be greater than the existing end year: Should return 400 OutOfRange"""
        work_id = str(uuid.uuid4())
        res_create = self.dispatch("CreateWork", {
            "id": work_id, 
            "title": "Symphony No. 5",
            "composition_start_year": 1804,
            "composition_end_year": 1808
        })
        self.assertResponseCode(res_create, 201)

        # Update only start year to 1809 (which is > 1808)
        real_id = res_create["data"]["id"]
        res_update = self.dispatch("UpdateWork", {
            "id": real_id, 
            "composition_start_year": 1809
        })
        self.assertValidationError(res_update, expected_type="OutOfRange")

    def test_work_update_end_less_than_existing_start(self):
        """Test updating end year to be less than the existing start year: Should return 400 OutOfRange"""
        work_id = str(uuid.uuid4())
        res_create = self.dispatch("CreateWork", {
            "id": work_id, 
            "title": "Symphony No. 5",
            "composition_start_year": 1804,
            "composition_end_year": 1808
        })
        self.assertResponseCode(res_create, 201)

        # Update only end year to 1803 (which is < 1804)
        real_id = res_create["data"]["id"]
        res_update = self.dispatch("UpdateWork", {
            "id": real_id, 
            "composition_end_year": 1803
        })
        self.assertValidationError(res_update, expected_type="OutOfRange")

    def test_update_nonexistent_work_year(self):
        """Test updating composition year of a non-existent Work: Should return 404 (WorkNotFound)"""
        random_id = str(uuid.uuid4())
        res = self.dispatch("UpdateWork", {
            "id": random_id,
            "composition_start_year": 1800
        })
        self.assertResponseCode(res, 404)
        self.assertEqual(res["error"]["type"], "WorkNotFound")

    def test_delete_work_transactional(self):
        """Test DeleteWork removes Work/Entity/Entity_Tag, sets Track.work_id to NULL, and preserves Track and Audio."""
        res_work = self.dispatch("CreateWork", {"title": "Work To Delete"})
        self.assertResponseCode(res_work, 201)
        work_id = res_work["data"]["id"]

        pcm_hash = self.valid_pcm_hash("pcm-del-work-1")
        self.assertResponseCode(self.dispatch("CreateAudio", {"pcm_hash": pcm_hash, "sample_rate": 96000}), 201)
        res_t = self.dispatch("CreateTrack", {"pcm_hash": pcm_hash, "title": "Work Survivor Track", "work_id": work_id})
        self.assertResponseCode(res_t, 201)
        track_id = res_t["data"]["id"]

        res_tag = self.dispatch("tag.create", {"name": "WorkDeleteTag"})
        self.assertResponseCode(res_tag, 201)
        tag_id = res_tag["data"]["id"]
        self.assertResponseCode(
            self.dispatch("tag.assign", {"entity_id": work_id, "tag_id": tag_id, "entity_type": "work"}),
            201,
        )

        # Wrong-entity-type UUID (Track UUID) -> 404 WorkNotFound, Track intact
        res_wrong = self.dispatch("DeleteWork", {"id": track_id})
        self.assertResponseCode(res_wrong, 404)
        self.assertEqual(res_wrong["error"]["type"], "WorkNotFound")
        self.assertResponseCode(self.dispatch("GetTrack", {"id": track_id}), 200)

        # Validation errors
        self.assertValidationError(
            self.dispatch("DeleteWork", {"id": work_id, "work_id": str(uuid.uuid4())}),
            expected_type="InvalidValue",
        )
        self.assertValidationError(self.dispatch("DeleteWork", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("DeleteWork", {"id": None, "work_id": None}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("DeleteWork", {"id": "not-a-uuid"}), expected_type="InvalidValue")

        # Valid deletion via work_id alias
        res_del = self.dispatch("DeleteWork", {"work_id": work_id})
        self.assertResponseCode(res_del, 200)
        self.assertEqual(res_del["data"]["id"], work_id)

        # Work gone; Track and Audio preserved; Track.work_id is now None
        res_get_work = self.dispatch("GetWork", {"id": work_id})
        self.assertResponseCode(res_get_work, 404)
        self.assertEqual(res_get_work["error"]["type"], "WorkNotFound")

        res_get_track = self.dispatch("GetTrack", {"id": track_id})
        self.assertResponseCode(res_get_track, 200)
        self.assertIsNone(res_get_track["data"]["work_id"])
        self.assertIsNone(res_get_track["data"]["work_title"])
        self.assertResponseCode(self.dispatch("GetAudio", {"pcm_hash": pcm_hash}), 200)

        # Verify SQLite rows cleaned up and Track.work_id is NULL
        db_path = os.path.join(self.test_db_dir, "lyra.db")
        conn = sqlite3.connect(db_path)
        conn.execute("PRAGMA wal_checkpoint(PASSIVE);")
        cur = conn.cursor()
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Work WHERE id = ?", (work_id,)).fetchone()[0], 0)
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Entity WHERE id = ?", (work_id,)).fetchone()[0], 0)
        self.assertEqual(cur.execute("SELECT COUNT(*) FROM Entity_Tag WHERE entity_id = ?", (work_id,)).fetchone()[0], 0)
        self.assertIsNone(cur.execute("SELECT work_id FROM Track WHERE id = ?", (track_id,)).fetchone()[0])
        conn.close()

        # Matching pair {"id": w2, "work_id": w2} -> 200
        w2_id = self.dispatch("CreateWork", {"title": "Pair Delete Work"})["data"]["id"]
        res_del2 = self.dispatch("DeleteWork", {"id": w2_id, "work_id": w2_id})
        self.assertResponseCode(res_del2, 200)
        self.assertEqual(res_del2["data"]["id"], w2_id)

        # Idempotent re-delete -> 404 WorkNotFound
        res_again = self.dispatch("DeleteWork", {"id": work_id})
        self.assertResponseCode(res_again, 404)
        self.assertEqual(res_again["error"]["type"], "WorkNotFound")
