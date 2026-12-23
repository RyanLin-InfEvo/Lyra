# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

from pathlib import Path
import subprocess
import unittest


class TestArtistGovernanceCpp(unittest.TestCase):

    def test_artist_governance_cpp(self):
        """
        Verify the C++ ArtistGovernanceService, multi-artist repository,
        and golden normalization vector tests via the standalone unit test binary.
        """
        executable = Path(__file__).resolve().parent.parent / "build" / "artist_governance_test"

        self.assertTrue(
            executable.is_file(),
            f"Executable not found at {executable}. Make sure the project is built.",
        )

        res = subprocess.run(
            [str(executable)],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=120,
        )

        self.assertEqual(
            res.returncode,
            0,
            f"Expected exit code 0, got {res.returncode}.\nSTDOUT: {res.stdout}\nSTDERR: {res.stderr}",
        )
        self.assertIn("All ArtistGovernance tests passed!", res.stdout)


if __name__ == "__main__":
    unittest.main()
