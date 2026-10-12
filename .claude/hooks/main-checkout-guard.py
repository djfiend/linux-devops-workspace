#!/usr/bin/env python3
"""PreToolUse hook: keep the MAIN checkout an integration point, not a workspace.

Repo-neutral version of the library's guard (multi-agent ready contract C10.1).
Blocks Edit/Write/MultiEdit/NotebookEdit on files in the repository's MAIN checkout,
so every unit of work happens in its own worktree on its own topic branch
(`wt new <type>/<description>`; see AGENTS.md § Multi-agent operation).

Always allowed:
  - any session running inside a linked worktree (that is where work belongs)
  - files under .worktrees/ (another worktree) and files outside the repo
  - paths listed in the repo's .wtconfig as wt.mainEditAllow (multi-valued),
    matched gitignore-style against the repo-relative path:
        README.md        no slash   -> that file name anywhere in the repo
        claude-outputs/  trailing / -> everything under that top-level directory
        docs/*.md        otherwise  -> fnmatch on the full relative path
Owner override: REPO_ALLOW_MAIN_EDIT=1 (LIBRARY_ALLOW_MAIN_EDIT=1 is honoured as a legacy alias).

Limits: only Claude Code's file-edit tools are checked — shell writes (sed -i, heredocs)
are not. Fails open on malformed input so a bug here can never brick a session.
Exit 2 = block (stderr is shown to the model); exit 0 = allow. Stdlib only.
"""
import fnmatch
import json
import os
import subprocess
import sys
from pathlib import Path, PurePosixPath

OVERRIDE_VARS = ("REPO_ALLOW_MAIN_EDIT", "LIBRARY_ALLOW_MAIN_EDIT")
ALWAYS_ALLOWED_TOP_DIRS = {".worktrees"}


def git(cwd: Path, *args: str) -> str:
    env = {**os.environ, "GIT_OPTIONAL_LOCKS": "0"}
    r = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, text=True, env=env)
    return r.stdout.strip() if r.returncode == 0 else ""


def allow_patterns(top: Path) -> list[str]:
    cfg = top / ".wtconfig"
    if not cfg.is_file():
        return []
    out = git(top, "config", "-f", str(cfg), "--get-all", "wt.mainEditAllow")
    return [line.strip() for line in out.splitlines() if line.strip()]


def is_allowed(rel: PurePosixPath, patterns: list[str]) -> bool:
    if rel.parts and rel.parts[0] in ALWAYS_ALLOWED_TOP_DIRS:
        return True
    posix = rel.as_posix()
    for pat in patterns:
        if pat.endswith("/"):
            if posix.startswith(pat.lstrip("/")):
                return True
        elif "/" not in pat:
            if fnmatch.fnmatchcase(rel.name, pat):
                return True
        elif fnmatch.fnmatchcase(posix, pat.lstrip("/")):
            return True
    return False


def main() -> int:
    if any(os.environ.get(v) == "1" for v in OVERRIDE_VARS):
        return 0
    try:
        payload = json.load(sys.stdin)
        tool_input = payload.get("tool_input") or {}
        target = tool_input.get("file_path") or tool_input.get("notebook_path")
    except Exception:
        return 0
    if not target:
        return 0

    project = Path(os.environ.get("CLAUDE_PROJECT_DIR") or payload.get("cwd") or ".").resolve()
    git_dir = git(project, "rev-parse", "--absolute-git-dir")
    common_dir = git(project, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if not git_dir or not common_dir:
        return 0                                   # not a git repo
    if Path(git_dir).resolve() != Path(common_dir).resolve():
        return 0                                   # linked worktree: this is where work belongs

    top = Path(git(project, "rev-parse", "--show-toplevel")).resolve()
    path = Path(target)
    path = (path if path.is_absolute() else project / path).resolve()
    try:
        rel = PurePosixPath(path.relative_to(top).as_posix())
    except ValueError:
        return 0                                   # outside this repo
    if is_allowed(rel, allow_patterns(top)):
        return 0

    sys.stderr.write(
        f"BLOCKED: '{rel}' is in the MAIN checkout, which is an integration point, not a workspace.\n"
        "Do your work in a worktree on its own topic branch:\n"
        "    wt new <type>/<description>     # prints the worktree path\n"
        "then start (or cd) your session inside that path. See AGENTS.md § Multi-agent operation.\n"
        "Owner-only override: REPO_ALLOW_MAIN_EDIT=1\n"
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
