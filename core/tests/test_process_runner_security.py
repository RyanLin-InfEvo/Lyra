# SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
#
# SPDX-License-Identifier: AGPL-3.0-or-later

import os
import subprocess
import unittest
from base_test_case import BaseLyraTestCase


class TestProcessRunnerSecurity(BaseLyraTestCase):
    """[H1 + P2-8] Regression tests for ProcessRunner async-signal safety, env allowlist stripping, and timeout enforcement."""

    def test_process_runner_env_stripping_and_timeout(self):
        """Run C++ process_runner_test with sensitive secrets in environment and verify stripping + timeout."""
        executable = "./core/build/process_runner_test"
        self.assertTrue(
            os.path.exists(executable),
            f"Executable not found at {executable}. Make sure the project is built.",
        )

        test_env = os.environ.copy()
        test_env["LYRA_LLM_API_KEY"] = "sk-lyra-top-secret-do-not-leak"
        test_env["OPENAI_API_KEY"] = "sk-openai-top-secret"
        test_env["AWS_SECRET_ACCESS_KEY"] = "aws-secret-key-do-not-leak"
        test_env["GITHUB_TOKEN"] = "ghp_secret_token_value"

        res = subprocess.run(
            [executable],
            capture_output=True,
            text=True,
            env=test_env,
            timeout=30,
        )
        self.assertEqual(
            res.returncode,
            0,
            f"process_runner_test failed with code {res.returncode}.\nSTDOUT: {res.stdout}\nSTDERR: {res.stderr}",
        )
        self.assertIn("ALL_TESTS_PASSED", res.stdout)


if __name__ == "__main__":
    unittest.main()
