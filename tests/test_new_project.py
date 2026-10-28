"""Installed devops-new safety regressions; all files and Git state are temporary.

The integration gate sets DEVOPS_NEW to the wheel-installed console script.
For a source run, set it to 'python3 -m devops_workspace.cli.new_project'
and set PYTHONPATH=src. Templates use the normal CLI/environment resolution.
"""

from __future__ import annotations

import os
import shlex
import subprocess
import tempfile
import unittest
from pathlib import Path


class InitialCommitSafety(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.workspace = Path(self.tmp.name)
        self.project = self.workspace / "projects" / "existing-app"
        self.command = shlex.split(os.environ.get("DEVOPS_NEW", "devops-new"))
        self.env = {
            **os.environ,
            "GIT_OPTIONAL_LOCKS": "0",
            "GIT_AUTHOR_NAME": "Gate Author",
            "GIT_AUTHOR_EMAIL": "author@example.invalid",
            "GIT_COMMITTER_NAME": "Gate Committer",
            "GIT_COMMITTER_EMAIL": "committer@example.invalid",
        }

    def git(self, *args):
        return subprocess.run(
            ["git", "-C", str(self.project), *args],
            env=self.env,
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()

    def scaffold(self, *args, initial_commit=True):
        return subprocess.run(
            [
                *self.command,
                "--name",
                "existing-app",
                "--type",
                "generic",
                "--workspace",
                str(self.workspace),
                "--force",
                *(["--initial-commit"] if initial_commit else []),
                *args,
            ],
            env=self.env,
            capture_output=True,
            text=True,
        )

    def snapshot(self):
        # Includes the exact index, HEAD, refs, tracked and untracked contents.
        return {
            p.relative_to(self.project).as_posix(): p.read_bytes()
            for p in self.project.rglob("*")
            if p.is_file()
        }

    def assert_refused_unchanged(self):
        before = self.snapshot()
        for args in ([], ["--dry-run"]):
            with self.subTest(args=args):
                result = self.scaffold(*args)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn("requires a new project directory", result.stderr)
                self.assertEqual(self.snapshot(), before)

    def init_repo(self):
        self.project.mkdir(parents=True)
        self.git("init", "-q", "--initial-branch=main")
        for name in ("staged.txt", "modified.txt", "deleted.txt"):
            (self.project / name).write_text("original\n")
        self.git("add", "staged.txt", "modified.txt", "deleted.txt")
        self.git("commit", "-qm", "fixture")

    def test_dirty_repository_and_index_are_preserved(self):
        self.init_repo()
        (self.project / "staged.txt").write_text("staged change\n")
        self.git("add", "staged.txt")
        (self.project / "staged.txt").write_text("unstaged change on staged file\n")
        (self.project / "modified.txt").write_text("unstaged change\n")
        (self.project / "deleted.txt").unlink()
        (self.project / "untracked.txt").write_text("unrelated draft\n")
        self.assert_refused_unchanged()

    def test_clean_repository_is_also_refused(self):
        self.init_repo()
        self.assert_refused_unchanged()

    def test_existing_directory_without_git_is_refused(self):
        self.project.mkdir(parents=True)
        (self.project / "notes.txt").write_text("existing notes\n")
        self.assert_refused_unchanged()

    def test_existing_empty_directory_is_refused(self):
        self.project.mkdir(parents=True)
        self.assert_refused_unchanged()

    def test_force_without_commit_preserves_existing_index(self):
        self.init_repo()
        (self.project / "staged.txt").write_text("staged change\n")
        self.git("add", "staged.txt")
        (self.project / "untracked.txt").write_text("unrelated draft\n")
        before = self.snapshot()
        result = self.scaffold(initial_commit=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        after = self.snapshot()
        for name, content in before.items():
            self.assertEqual(after[name], content, name)
        self.assertTrue((self.project / ".wtconfig").is_file())

    def test_no_git_still_ignores_initial_commit(self):
        self.project.mkdir(parents=True)
        (self.project / "notes.txt").write_text("existing notes\n")
        result = self.scaffold("--no-git")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((self.project / ".git").exists())
        self.assertEqual((self.project / "notes.txt").read_text(), "existing notes\n")
        self.assertTrue((self.project / ".wtconfig").is_file())

    def test_new_directory_with_force_can_still_commit(self):
        result = self.scaffold()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.project / ".wtconfig").is_file())
        self.assertTrue(self.git("rev-parse", "--verify", "HEAD"))
        self.assertEqual(self.git("status", "--porcelain"), "")


if __name__ == "__main__":
    unittest.main(verbosity=2)
