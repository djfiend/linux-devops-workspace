#!/usr/bin/env python3
"""Tests for .claude/hooks/main-checkout-guard.py (stdlib unittest, no network).

Run:  python3 -m unittest discover -s .claude/hooks/tests -v
Builds throwaway repos in a temp dir; never touches this repository.
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parents[1] / "main-checkout-guard.py"


def sh(*args, cwd):
    subprocess.run(args, cwd=cwd, check=True, capture_output=True)


class GuardTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name, "repo").resolve()
        self.repo.mkdir()
        sh("git", "init", "-q", "-b", "main", cwd=self.repo)
        sh(
            "git",
            "-c",
            "user.name=t",
            "-c",
            "user.email=t@t",
            "commit",
            "-q",
            "--allow-empty",
            "-m",
            "init",
            cwd=self.repo,
        )

    def tearDown(self):
        self.tmp.cleanup()

    def run_hook(self, file_path, project=None, env_extra=None, raw=None):
        env = {
            k: v
            for k, v in os.environ.items()
            if k not in ("REPO_ALLOW_MAIN_EDIT", "LIBRARY_ALLOW_MAIN_EDIT")
        }
        env["CLAUDE_PROJECT_DIR"] = str(project or self.repo)
        env.update(env_extra or {})
        stdin = (
            raw
            if raw is not None
            else json.dumps({"tool_input": {"file_path": str(file_path)}})
        )
        r = subprocess.run(
            [sys.executable, str(HOOK)],
            input=stdin,
            text=True,
            capture_output=True,
            env=env,
        )
        return r.returncode, r.stderr

    def write_cfg(self, *allow):
        lines = ["[wt]", "\tbase = main"] + [f"\tmainEditAllow = {a}" for a in allow]
        (self.repo / ".wtconfig").write_text("\n".join(lines) + "\n")

    def test_blocks_main_checkout_edit(self):
        code, err = self.run_hook(self.repo / "lib" / "x.py")
        self.assertEqual(code, 2)
        self.assertIn("BLOCKED: 'lib/x.py'", err)

    def test_relative_path_resolved_against_project(self):
        self.assertEqual(self.run_hook("AGENTS.md")[0], 2)

    def test_allows_worktrees_dir(self):
        self.assertEqual(self.run_hook(self.repo / ".worktrees" / "a" / "f")[0], 0)

    def test_allows_inside_linked_worktree(self):
        wt = self.repo / ".worktrees" / "chore-x"
        sh("git", "worktree", "add", "-q", "-b", "chore/x", str(wt), cwd=self.repo)
        self.assertEqual(self.run_hook(wt / "lib" / "x.py", project=wt)[0], 0)

    def test_allows_outside_repo(self):
        self.assertEqual(self.run_hook(Path(self.tmp.name, "elsewhere.txt"))[0], 0)

    def test_allows_non_git_project(self):
        plain = Path(self.tmp.name, "plain")
        plain.mkdir()
        self.assertEqual(self.run_hook(plain / "f", project=plain)[0], 0)

    def test_override_env(self):
        for var in ("REPO_ALLOW_MAIN_EDIT", "LIBRARY_ALLOW_MAIN_EDIT"):
            with self.subTest(var=var):
                self.assertEqual(
                    self.run_hook(self.repo / "f", env_extra={var: "1"})[0], 0
                )

    def test_fails_open_on_bad_input(self):
        self.assertEqual(self.run_hook("", raw="not json")[0], 0)
        self.assertEqual(self.run_hook("", raw=json.dumps({"tool_input": {}}))[0], 0)

    def test_no_allowlist_without_wtconfig_key(self):
        self.write_cfg()
        self.assertEqual(self.run_hook(self.repo / "README.md")[0], 2)

    def test_allow_name_anywhere(self):
        self.write_cfg("README.md")
        self.assertEqual(self.run_hook(self.repo / "README.md")[0], 0)
        self.assertEqual(self.run_hook(self.repo / "docs" / "README.md")[0], 0)
        self.assertEqual(self.run_hook(self.repo / "docs" / "other.md")[0], 2)

    def test_allow_directory_prefix(self):
        self.write_cfg("claude-outputs/")
        self.assertEqual(
            self.run_hook(self.repo / "claude-outputs" / "a" / "b.md")[0], 0
        )
        self.assertEqual(
            self.run_hook(self.repo / "x" / "claude-outputs" / "b.md")[0], 2
        )

    def test_allow_path_glob(self):
        self.write_cfg("docs/*.md")
        self.assertEqual(self.run_hook(self.repo / "docs" / "a.md")[0], 0)
        self.assertEqual(self.run_hook(self.repo / "docs" / "a.txt")[0], 2)

    def test_library_equivalent_config(self):
        self.write_cfg("INDEX.md", "GOVERNANCE.md", "README.md", "claude-outputs/")
        for ok in (
            "INDEX.md",
            "GOVERNANCE.md",
            "plans/README.md",
            "claude-outputs/q.md",
        ):
            with self.subTest(path=ok):
                self.assertEqual(self.run_hook(self.repo / ok)[0], 0)
        self.assertEqual(self.run_hook(self.repo / "AGENTS.md")[0], 2)


if __name__ == "__main__":
    unittest.main()
