"""
devops_workspace.workspace
--------------------------
Shared logic for the devops-* commands.

Covers:
  - ANSI color output
  - Workspace path resolution
  - Idempotent folder and file creation
  - Git availability checks
  - Project types and the devops-templates source (Copier) they scaffold from
"""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

# ---------------------------------------------------------------------------
# ANSI color helpers
# ---------------------------------------------------------------------------

_ANSI = {
    "cyan": "\033[36m",
    "green": "\033[32m",
    "yellow": "\033[33m",
    "red": "\033[31m",
    "gray": "\033[90m",
    "reset": "\033[0m",
    "bold": "\033[1m",
}

_USE_COLOR = sys.stdout.isatty()


def _c(color: str, text: str) -> str:
    """Wrap text in an ANSI color code, or return plain text if not a tty."""
    if not _USE_COLOR:
        return text
    return f"{_ANSI.get(color, '')}{text}{_ANSI['reset']}"


def info(msg: str) -> None:
    print(_c("cyan", msg))


def ok(msg: str) -> None:
    print(_c("green", msg))


def skip(msg: str) -> None:
    print(_c("gray", msg))


def warn(msg: str) -> None:
    print(_c("yellow", f"[WARN] {msg}"), file=sys.stderr)


def error(msg: str) -> None:
    print(_c("red", f"[ERR]  {msg}"), file=sys.stderr)


def header(msg: str) -> None:
    print(_c("bold", _c("cyan", f"\n=== {msg} ===")))


# ---------------------------------------------------------------------------
# Workspace path resolution
# ---------------------------------------------------------------------------

# Environment variable override
ENV_OVERRIDE = "DEVOPS_WORKSPACE"

# Default workspace location under $HOME
DEFAULT_WORKSPACE = "devops/dev"


def resolve_workspace_path(override: str | None = None) -> Path:
    """
    Determine the workspace root path using this priority order:

    1. --workspace CLI argument  (passed in as `override`)
    2. DEVOPS_WORKSPACE environment variable
    3. ~/devops/dev              (default)

    Returns a Path object. The path may not exist yet; callers create it.
    """
    if override:
        return Path(override).expanduser().resolve()

    env_val = os.environ.get(ENV_OVERRIDE)
    if env_val:
        return Path(env_val).expanduser().resolve()

    return Path.home() / DEFAULT_WORKSPACE


# ---------------------------------------------------------------------------
# Idempotent filesystem helpers
# ---------------------------------------------------------------------------


def ensure_dir(path: Path, dry_run: bool = False) -> bool:
    """
    Create a directory (and all parents) if it does not exist.
    Returns True if created, False if it already existed.
    """
    if path.exists():
        skip(f"  Exists:  {path}")
        return False

    if dry_run:
        ok(f"  DryRun:  {path}")
        return False

    path.mkdir(parents=True, exist_ok=True)
    ok(f"  Created: {path}")
    return True


def ensure_file(path: Path, content: str, dry_run: bool = False) -> bool:
    """
    Write a file only if it does not already exist.
    Never overwrites — idempotency is intentional.
    Returns True if created, False if it already existed.
    """
    if path.exists():
        skip(f"  Exists:  {path}")
        return False

    if dry_run:
        ok(f"  DryRun:  {path}")
        return False

    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    ok(f"  Created: {path}")
    return True


def sync_file(path: Path, content: str, dry_run: bool = False) -> bool:
    """
    Write content to path, overwriting only if the on-disk content differs.

    Unlike ensure_file(), this does NOT preserve user edits — it's for
    tool-generated/informational files (e.g. the workspace root README) that
    should stay in sync with the source of truth on every devops-init
    run.
    Returns True if the file was (or would be) written.
    """
    if path.exists():
        if path.read_text(encoding="utf-8") == content:
            skip(f"  Up-to-date: {path}")
            return False
        label = "Updated"
    else:
        label = "Created"

    if dry_run:
        ok(f"  DryRun:  {label.lower()} {path}")
        return False

    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    ok(f"  {label}: {path}")
    return True


# ---------------------------------------------------------------------------
# Git helpers
# ---------------------------------------------------------------------------


def git_available() -> bool:
    return shutil.which("git") is not None


def uv_available() -> bool:
    return shutil.which("uv") is not None


def git_identity_configured(cwd: Path | None = None) -> bool:
    """Return True if git can resolve an author and committer identity.

    Asks git itself (``git var GIT_AUTHOR_IDENT`` / ``GIT_COMMITTER_IDENT``), which
    resolves identity exactly as ``git commit`` does: the ``GIT_AUTHOR_*`` /
    ``GIT_COMMITTER_*`` environment variables, then every config scope (system,
    global, repository) — and fails when ``git commit`` would. Pass ``cwd`` to
    include that repository's own config.
    """
    try:
        for var in ("GIT_AUTHOR_IDENT", "GIT_COMMITTER_IDENT"):
            result = subprocess.run(
                ["git", "var", var], cwd=cwd, capture_output=True, text=True
            )
            if result.returncode != 0:
                return False
        return True
    except OSError:
        return False


def git_run(args: list[str], cwd: Path) -> tuple[int, str, str]:
    result = subprocess.run(
        ["git"] + args,
        cwd=cwd,
        capture_output=True,
        text=True,
    )
    return result.returncode, result.stdout.strip(), result.stderr.strip()


def git_init(project_path: Path, branch: str = "main", dry_run: bool = False) -> bool:
    """git init with an explicit initial branch: the templates' wt.base and CI
    trigger expect it, whatever init.defaultBranch says (git >= 2.28)."""
    git_dir = project_path / ".git"

    if git_dir.exists():
        skip("  Git:     repository already initialized")
        return False

    if dry_run:
        ok(f"  DryRun:  git init --initial-branch={branch}")
        return False

    rc, _, stderr = git_run(["init", f"--initial-branch={branch}"], cwd=project_path)
    if rc != 0:
        error(f"git init failed: {stderr}")
        return False

    ok(f"  Git:     initialized repository (branch {branch})")
    return True


# Local git config every clone of a contract repo needs (multi-agent ready contract
# C10.3, C2.5). Git config is not versioned, so devops-new, devops-new --clone and
# devops-update set it; `wt doctor` checks it.
CONTRACT_GIT_CONFIG = (
    ("core.hooksPath", ".githooks"),  # the contract layer's commit guard, every tool
    ("merge.ff", "false"),  # a plain `git merge` never fast-forwards
    ("pull.ff", "only"),  # `git pull` never creates a merge commit
)


def git_contract_config(project_path: Path, dry_run: bool = False) -> bool:
    """Set CONTRACT_GIT_CONFIG in a repo that carries the contract layer's git hooks.

    Idempotent: keys already at their value are reported and left alone. A repo
    without `.githooks/pre-commit` (no contract layer, or one older than
    devops-templates v1.3.0) is skipped, so core.hooksPath never points at a missing
    directory (which would silently disable .git/hooks). Returns True if the repo is
    a contract repo (config set, or would be in a dry run).
    """
    if not (project_path / ".githooks" / "pre-commit").is_file():
        skip(
            "  Git:     no .githooks/pre-commit (contract layer v1.3.0 or later) — "
            "local contract config not set"
        )
        return False
    for key, value in CONTRACT_GIT_CONFIG:
        rc, current, _ = git_run(["config", "--local", "--get", key], cwd=project_path)
        if rc == 0 and current == value:
            skip(f"  Git:     {key} = {value} (already set)")
            continue
        if dry_run:
            ok(f"  DryRun:  git config {key} {value}")
            continue
        rc, _, stderr = git_run(["config", "--local", key, value], cwd=project_path)
        if rc != 0:
            warn(f"git config {key} {value} failed: {stderr}")
            continue
        ok(f"  Git:     {key} = {value}")
    return True


def git_set_remote(project_path: Path, remote_url: str, dry_run: bool = False) -> None:
    if dry_run:
        ok(f"  DryRun:  git remote set origin → {remote_url}")
        return

    rc, remotes, _ = git_run(["remote"], cwd=project_path)
    existing = remotes.splitlines()

    if "origin" in existing:
        git_run(["remote", "set-url", "origin", remote_url], cwd=project_path)
        ok(f"  Git:     updated remote origin → {remote_url}")
    else:
        git_run(["remote", "add", "origin", remote_url], cwd=project_path)
        ok(f"  Git:     added remote origin → {remote_url}")


def git_clone(remote_url: str, dest_path: Path, dry_run: bool = False) -> bool:
    """
    Clone an existing repo into dest_path. Returns True on success.

    Unlike git_run(), this does NOT capture stdout/stderr. Private repos may
    need an interactive credential prompt (HTTPS via a credential manager) or
    an SSH passphrase / host-key confirmation — capturing output would swallow
    that prompt, leaving the process apparently hung with no visible cause.
    Inheriting the parent's stdio lets Git's own prompt reach the terminal.
    """
    if dry_run:
        ok(f"  DryRun:  git clone {remote_url} {dest_path}")
        return False

    info(
        "  If this is a private repo, you may be prompted to authenticate "
        "(SSH passphrase, or an HTTPS credential manager/browser login)."
    )

    result = subprocess.run(
        ["git", "clone", remote_url, str(dest_path)], cwd=dest_path.parent
    )
    if result.returncode != 0:
        error(
            f"git clone failed (exit code {result.returncode}) — see Git's output above."
        )
        return False

    ok(f"  Git:     cloned {remote_url}")
    return True


def git_initial_commit(
    project_path: Path, message: str = "Initial commit", dry_run: bool = False
) -> bool:
    """Commit a fresh repo; False on failure, True on success or intentional skip.

    Dry runs and missing identity are non-fatal skips. On staging/commit failure,
    preserve the files and index so the caller can report failure without cleanup.
    """
    if dry_run:
        ok(f"  DryRun:  git add -A && git commit -m '{message}'")
        return True

    if not git_identity_configured(cwd=project_path):
        warn(
            "Git identity not configured — skipping the initial commit. Run:\n"
            "    git config --global user.name  'Your Name'\n"
            "    git config --global user.email 'you@example.com'\n"
            "(or set GIT_AUTHOR_NAME/EMAIL and GIT_COMMITTER_NAME/EMAIL), "
            "then commit by hand."
        )
        return True

    rc, _, stderr = git_run(["add", "-A"], cwd=project_path)
    if rc != 0:
        error(f"git add failed: {stderr}")
        return False
    rc, _, stderr = git_run(["commit", "-m", message], cwd=project_path)

    if rc != 0:
        error(f"git commit failed: {stderr}")
        return False
    ok("  Git:     created initial commit")
    return True


# ---------------------------------------------------------------------------
# Project types and templates
# ---------------------------------------------------------------------------

# The `project_type` choices of the devops-templates `project` template.
VALID_TYPES = ("python", "bash", "generic", "ansible", "docker", "terraform")

# Since v5.0.0 devops-new scaffolds with Copier from djfiend/devops-templates: the
# `project` template, then the `contract` layer on top. Each toolkit release pins
# one templates release, and the gate (scripts/check.sh) tests exactly that one.
# Override per run with --templates-src/--templates-ref, or for a shell with
# DEVOPS_TEMPLATES_SRC/DEVOPS_TEMPLATES_REF (a local clone works offline).
TEMPLATES_URL = "https://github.com/djfiend/devops-templates.git"
TEMPLATES_REF = "v1.4.0"
TEMPLATES_SRC_ENV = "DEVOPS_TEMPLATES_SRC"
TEMPLATES_REF_ENV = "DEVOPS_TEMPLATES_REF"

# Layers, in the order they are applied and updated (answers file per template).
TEMPLATE_LAYERS = ("project", "contract")

# Project names: kebab-case, starting with a letter (the template validates the same).
KEBAB_RE = re.compile(r"^[a-z][a-z0-9]*(-[a-z0-9]+)*$")


def is_local_source(src: str) -> bool:
    """True when a template source is a directory on this machine, not a git URL."""
    return (
        "://" not in src
        and not src.startswith("git@")
        and Path(src).expanduser().is_dir()
    )


def resolve_templates(
    src: str | None = None, ref: str | None = None
) -> tuple[str, str]:
    """Return (source, ref) for devops-templates.

    Precedence: argument, then environment variable, then the pinned default.
    A local source with no ref given uses its HEAD, uncommitted changes included,
    which is how an unreleased template is tested.
    """
    src = src or os.environ.get(TEMPLATES_SRC_ENV) or TEMPLATES_URL
    ref = ref or os.environ.get(TEMPLATES_REF_ENV)
    local = is_local_source(src)
    if local:
        src = str(Path(src).expanduser().resolve())
    if not ref:
        ref = "HEAD" if local else TEMPLATES_REF
    return src, ref


# Oldest Python the toolkit supports. Also in pyproject.toml (requires-python and
# [tool.ruff] target-version), scripts/check.sh and the CI matrix — change them together.
MIN_PYTHON = (3, 10)

# Files the v3 "self-sync" copied from the repo into the devops root (~/devops/).
# Since v4 the toolkit is an installed package (uv tool install); these copies are
# stale leftovers. devops-init and devops-test report them but never delete them.
# See docs/migrating-to-v4.md.
LEGACY_TOOLKIT_FILES = (
    "init_workspace.py",
    "new_project.py",
    "test_workspace.py",
    "list_projects.py",
    "lib/workspace.py",
)


def legacy_toolkit_copies(devops_root: Path) -> list[Path]:
    """Return the v3 self-synced toolkit copies still present under devops_root."""
    return [
        devops_root / rel
        for rel in LEGACY_TOOLKIT_FILES
        if (devops_root / rel).is_file()
    ]
