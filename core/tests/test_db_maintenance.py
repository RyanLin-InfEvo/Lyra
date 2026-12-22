# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import subprocess
import unittest

from base_test_case import BaseLyraTestCase


class TestDbMaintenanceCpp(unittest.TestCase):
    def test_cpp_database_maintenance_service(self):
        res = subprocess.run(
            ["./core/build/database_maintenance_service_test"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(
            res.returncode,
            0,
            f"database_maintenance_service_test failed:\nSTDOUT:\n{res.stdout}\nSTDERR:\n{res.stderr}",
        )


class TestDbMaintenanceApi(BaseLyraTestCase):
    def test_db_stats_schema_and_table_counts(self):
        res = self.dispatch("db.stats", {})
        self.assertResponseCode(res, 200)
        data = res["data"]

        required_keys = [
            "database_path",
            "database_size_bytes",
            "wal_size_bytes",
            "wal_uncommitted_pages",
            "reclaimable_size_bytes",
            "integrity_status",
            "page_size_bytes",
            "page_count",
            "schema_version",
            "sqlite_version",
            "journal_mode",
            "table_stats",
        ]
        for k in required_keys:
            self.assertIn(k, data)

        self.assertGreater(data["database_size_bytes"], 0)
        self.assertGreater(data["page_size_bytes"], 0)
        self.assertGreater(data["page_count"], 0)
        self.assertEqual(data["schema_version"], 3)
        self.assertEqual(data["journal_mode"], "WAL")
        self.assertTrue(len(data["sqlite_version"]) > 0)

        table_stats = data["table_stats"]
        self.assertEqual(len(table_stats), 21)
        names = {t["table_name"]: t for t in table_stats}
        self.assertIn("Entity", names)
        self.assertIn("Track", names)
        self.assertIn("System_Config", names)
        self.assertIn("Audio_Asset", names)
        self.assertIn("Artist_Alias", names)
        self.assertFalse(names["Track"]["is_junction"])
        self.assertFalse(names["Artist_Alias"]["is_junction"])
        self.assertTrue(names["Audio_Asset"]["is_junction"])
        self.assertTrue(names["Entity_Text"]["is_junction"])

    def test_db_browse_table_artist_alias(self):
        artist_res = self.dispatch("CreateArtist", {"name": "Browse Alias Canonical"})
        self.assertResponseCode(artist_res, 201)
        artist_id = artist_res["data"]["id"]

        al1 = self.dispatch("artist.add_alias", {
            "artist_id": artist_id,
            "alias_name": "Browse Alias Alpha",
            "source": "manual",
        })
        self.assertResponseCode(al1, 201)
        al2 = self.dispatch("artist.add_alias", {
            "artist_id": artist_id,
            "alias_name": "Browse Alias Beta",
            "source": "import",
        })
        self.assertResponseCode(al2, 201)

        browse = self.dispatch("db.browse_table", {
            "table": "Artist_Alias",
            "offset": 0,
            "limit": 10,
            "search": "Browse Alias",
        })
        self.assertResponseCode(browse, 200)
        bdata = browse["data"]
        self.assertEqual(bdata["table"], "Artist_Alias")
        for col in ("id", "artist_id", "alias_name", "alias_normalized", "source", "created_at"):
            self.assertIn(col, bdata["columns"])
        self.assertEqual(bdata["total"], 2)
        self.assertGreaterEqual(bdata["table_total"], 2)
        self.assertEqual(len(bdata["rows"]), 2)
        returned_names = {r["alias_name"] for r in bdata["rows"]}
        self.assertEqual(returned_names, {"Browse Alias Alpha", "Browse Alias Beta"})
        for r in bdata["rows"]:
            self.assertEqual(r["artist_id"], artist_id)

        # Verify db.stats reflects Artist_Alias row count
        stats = self.dispatch("db.stats", {})
        self.assertResponseCode(stats, 200)
        by_name = {t["table_name"]: t for t in stats["data"]["table_stats"]}
        self.assertGreaterEqual(by_name["Artist_Alias"]["record_count"], 2)


    def test_db_browse_table_rejects_sql_injection(self):
        # Create an artist first to verify tables are never modified/dropped
        a = self.dispatch("CreateArtist", {"name": "SQLi Guard Artist"})
        self.assertResponseCode(a, 201)

        sqli_payloads = [
            "Track; DROP TABLE Track--",
            "Artist; DROP TABLE Artist;--",
            "Track' OR '1'='1",
            "Asset UNION SELECT * FROM sqlite_master",
            "sqlite_master",
            "sqlite_temp_master",
            "track",
            "artist",
            "Entity\nDROP TABLE Entity",
            "",
        ]
        for payload in sqli_payloads:
            res = self.dispatch("db.browse_table", {"table": payload})
            self.assertValidationError(res, expected_type="InvalidValue")

        # Missing / null / non-string table parameter
        self.assertValidationError(self.dispatch("db.browse_table", {}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("db.browse_table", {"table": None}), expected_type="MissingParameter")
        self.assertValidationError(self.dispatch("db.browse_table", {"table": 123}), expected_type="InvalidValue")

        # Out-of-range and null pagination parameters
        self.assertValidationError(self.dispatch("db.browse_table", {"table": "Artist", "offset": -1}), expected_type="OutOfRange")
        self.assertValidationError(self.dispatch("db.browse_table", {"table": "Artist", "limit": 0}), expected_type="OutOfRange")
        self.assertValidationError(self.dispatch("db.browse_table", {"table": "Artist", "limit": 1001}), expected_type="OutOfRange")
        self.assertValidationError(self.dispatch("db.browse_table", {"table": "Artist", "offset": None}), expected_type="InvalidValue")
        self.assertValidationError(self.dispatch("db.browse_table", {"table": "Artist", "limit": None}), expected_type="InvalidValue")

        # Confirm Artist table is completely intact
        browse_ok = self.dispatch("db.browse_table", {"table": "Artist", "search": "SQLi Guard Artist"})
        self.assertResponseCode(browse_ok, 200)
        self.assertEqual(browse_ok["data"]["total"], 1)

    def test_db_browse_table_pagination_and_search(self):
        for i in range(5):
            r = self.dispatch("CreateArtist", {"name": f"BrowseArtist_{i:02d}"})
            self.assertResponseCode(r, 201)

        # Page 1
        p1 = self.dispatch("db.browse_table", {"table": "Artist", "offset": 0, "limit": 2, "search": "BrowseArtist_"})
        self.assertResponseCode(p1, 200)
        d1 = p1["data"]
        self.assertEqual(d1["table"], "Artist")
        self.assertIn("id", d1["columns"])
        self.assertIn("name", d1["columns"])
        self.assertEqual(d1["total"], 5)
        self.assertGreaterEqual(d1["table_total"], 5)
        self.assertEqual(len(d1["rows"]), 2)
        self.assertEqual(d1["rows"][0]["name"], "BrowseArtist_00")
        self.assertEqual(d1["rows"][1]["name"], "BrowseArtist_01")

        # Page 3 (partial)
        p3 = self.dispatch("db.browse_table", {"table": "Artist", "offset": 4, "limit": 2, "search": "BrowseArtist_"})
        self.assertResponseCode(p3, 200)
        self.assertEqual(len(p3["data"]["rows"]), 1)
        self.assertEqual(p3["data"]["rows"][0]["name"], "BrowseArtist_04")

        # Max allowed limit (1000) succeeds
        p_max = self.dispatch("db.browse_table", {"table": "System_Config", "limit": 1000})
        self.assertResponseCode(p_max, 200)
        self.assertGreater(p_max["data"]["total"], 0)

    def test_db_checkpoint_vacuum_and_integrity_check(self):
        # Checkpoint
        ckpt = self.dispatch("db.checkpoint", {})
        self.assertResponseCode(ckpt, 200)
        self.assertFalse(ckpt["data"]["busy"])
        self.assertEqual(ckpt["data"]["remaining_frames"], 0)
        self.assertEqual(ckpt["data"]["wal_size_bytes"], 0)

        # Vacuum
        vac = self.dispatch("db.vacuum", {})
        self.assertResponseCode(vac, 200)
        self.assertGreater(vac["data"]["size_before_bytes"], 0)
        self.assertGreater(vac["data"]["size_after_bytes"], 0)
        self.assertGreaterEqual(vac["data"]["reclaimed_bytes"], 0)
        self.assertFalse(vac["data"]["checkpoint_busy"])

        # Integrity check
        ic = self.dispatch("db.integrity_check", {})
        self.assertResponseCode(ic, 200)
        self.assertTrue(ic["data"]["ok"])
        self.assertEqual(ic["data"]["status"], "OK")
        self.assertEqual(ic["data"]["errors"], [])

        # Cached integrity_status in db.stats should now be "OK"
        stats = self.dispatch("db.stats", {})
        self.assertResponseCode(stats, 200)
        self.assertEqual(stats["data"]["integrity_status"], "OK")


if __name__ == "__main__":
    unittest.main()
