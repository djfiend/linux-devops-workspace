"""
lib/workspace.py
----------------
Shared logic for all devops-bootstrap scripts.

Covers:
  - ANSI color output
  - OneDrive / workspace path resolution
  - Idempotent folder and file creation
  - Git availability checks
  - Template type registry
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path


# ---------------------------------------------------------------------------
# ANSI color helpers
# ---------------------------------------------------------------------------

_ANSI = {
    "cyan":    "\033[36m",
    "green":   "\033[32m",
    "yellow":  "\033[33m",
    "red":     "\033[31m",
    "gray":    "\033[90m",
    "reset":   "\033[0m",
    "bold":    "\033[1m",
}

# Disable color when not writing to a real terminal (e.g. redirected to a file)
_USE_COLOR = sys.stdout.isatty()


def _c(color: str, text: str) -> str:
    """Wrap text in an ANSI color code, or return plain text if not a tty."""
    if not _USE_COLOR:
        return text
    return f"{_ANSI.get(color, '')}{text}{_ANSI['reset']}"


def info(msg: str) -> None:
    """Cyan informational message."""
    print(_c("cyan", msg))


def ok(msg: str) -> None:
    """Green success/exists message."""
    print(_c("green", msg))


def skip(msg: str) -> None:
    """Gray 'already exists, skipping' message."""
    print(_c("gray", msg))


def warn(msg: str) -> None:
    """Yellow warning — non-fatal."""
    print(_c("yellow", f"[WARN] {msg}"), file=sys.stderr)


def error(msg: str) -> None:
    """Red error — caller decides whether to abort."""
    print(_c("red", f"[ERR]  {msg}"), file=sys.stderr)


def header(msg: str) -> None:
    """Bold cyan section header."""
    print(_c("bold", _c("cyan", f"\n=== {msg} ===")))


# ---------------------------------------------------------------------------
# Workspace path resolution
# ---------------------------------------------------------------------------

# Name of the env var users can set to fully override workspace location.
ENV_OVERRIDE = "DEVOPS_WORKSPACE"

# The sub-path appended to whatever OneDrive root is found.
WORKSPACE_SUBPATH = "DevOps/dev"


def find_onedrive_root() -> Path | None:
    """
    Locate the abraunegg onedrive sync root under $HOME.

    abraunegg/onedrive mirrors the account folder name, producing paths like:
        ~/OneDrive_user@domain.com/
        ~/OneDrive/               (personal accounts)

    We glob for both patterns and return the first match that actually exists.
    Returns None if no OneDrive folder is found.
    """
    home = Path.home()

    # Check the most common pattern first: account-specific folder name
    candidates = sorted(home.glob("OneDrive_*")) + [home / "OneDrive"]

    for candidate in candidates:
        if candidate.is_dir():
            return candidate

    return None


def resolve_workspace_path(override: str | None = None) -> Path:
    """
    Determine the workspace root path using this priority order:

    1. --workspace CLI argument (passed in as `override`)
    2. DEVOPS_WORKSPACE environment variable
    3. ~/OneDrive_*/DevOps/dev  (abraunegg onedrive, account folder)
    4. ~/OneDrive/DevOps/dev    (abraunegg onedrive, personal)
    5. ~/DevOps/dev             (fallback — no cloud sync)

    Returns a Path object. The path may not exist yet; callers create it.
    """
    # 1. Explicit CLI override
    if override:
        return Path(override).expanduser().resolve()

    # 2. Environment variable
    env_val = os.environ.get(ENV_OVERRIDE)
    if env_val:
        return Path(env_val).expanduser().resolve()

    # 3 & 4. OneDrive detection
    onedrive = find_onedrive_root()
    if onedrive:
        return onedrive / WORKSPACE_SUBPATH

    # 5. Plain home fallback
    return Path.home() / WORKSPACE_SUBPATH


# ---------------------------------------------------------------------------
# Idempotent filesystem helpers
# ---------------------------------------------------------------------------

def ensure_dir(path: Path, dry_run: bool = False) -> bool:
    """
    Create a directory (and all parents) if it does not exist.

    Returns True if created, False if it already existed.
    Prints status in either case.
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

    Returns True if created, False if it already existed.
    Never overwrites — idempotency is intentional.
    """
    if path.exists():
        skip(f"  Exists:  {path}")
        return False

    if dry_run:
        ok(f"  DryRun:  {path}")
        return False

    # Ensure parent directory exists
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    ok(f"  Created: {path}")
    return True


def copy_template(template_path: Path, dest_path: Path, dry_run: bool = False) -> None:
    """
    Copy all files from a template directory into dest_path.

    - Skips files that already exist in the destination (safe with --force).
    - Preserves hidden files (e.g. .gitignore).
    - Does not delete anything in the destination.
    """
    if not template_path.is_dir():
        raise FileNotFoundError(f"Template directory not found: {template_path}")

    for src in template_path.rglob("*"):
        if src.is_dir():
            continue  # ensure_dir handles directories

        relative = src.relative_to(template_path)
        dst = dest_path / relative

        if dst.exists():
            skip(f"  Skipped: {relative} (already exists)")
            continue

        if dry_run:
            ok(f"  DryRun:  {relative}")
            continue

        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        ok(f"  Copied:  {relative}")


# ---------------------------------------------------------------------------
# Git helpers
# ---------------------------------------------------------------------------

def git_available() -> bool:
    """Return True if git is found in PATH."""
    return shutil.which("git") is not None


def git_identity_configured() -> bool:
    """
    Return True if git user.name and user.email are set globally.

    An initial commit will fail without these. We check early so we can
    give a clear, actionable error instead of a confusing git message.
    """
    try:
        name = subprocess.run(
            ["git", "config", "--global", "user.name"],
            capture_output=True, text=True
        ).stdout.strip()

        email = subprocess.run(
            ["git", "config", "--global", "user.email"],
            capture_output=True, text=True
        ).stdout.strip()

        return bool(name and email)
    except Exception:
        return False


def git_run(args: list[str], cwd: Path) -> tuple[int, str, str]:
    """
    Run a git command in `cwd`. Returns (returncode, stdout, stderr).
    Does not raise on non-zero exit — callers decide how to handle it.
    """
    result = subprocess.run(
        ["git"] + args,
        cwd=cwd,
        capture_output=True,
        text=True,
    )
    return result.returncode, result.stdout.strip(), result.stderr.strip()


def git_init(project_path: Path, dry_run: bool = False) -> bool:
    """
    Initialize a git repository in project_path if one does not exist.
    Returns True if initialized, False if already initialized.
    """
    git_dir = project_path / ".git"

    if git_dir.exists():
        skip("  Git:     repository already initialized")
        return False

    if dry_run:
        ok("  DryRun:  git init")
        return False

    rc, _, stderr = git_run(["init"], cwd=project_path)
    if rc != 0:
        error(f"git init failed: {stderr}")
        return False

    ok("  Git:     initialized repository")
    return True


def git_set_remote(project_path: Path, remote_url: str, dry_run: bool = False) -> None:
    """
    Add or update the 'origin' remote.
    If origin already exists, uses set-url. Otherwise uses remote add.
    """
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


def git_initial_commit(project_path: Path, dry_run: bool = False) -> None:
    """
    Stage all files and create an initial commit.
    Checks for git identity first and gives a clear error if missing.
    """
    if dry_run:
        ok("  DryRun:  git add -A && git commit -m 'Initial commit'")
        return

    if not git_identity_configured():
        warn(
            "Git identity not configured. Run:\n"
            "    git config --global user.name  'Your Name'\n"
            "    git config --global user.email 'you@example.com'\n"
            "Then re-run with --initial-commit."
        )
        return

    git_run(["add", "-A"], cwd=project_path)
    rc, _, stderr = git_run(["commit", "-m", "Initial commit"], cwd=project_path)

    if rc != 0:
        error(f"git commit failed: {stderr}")
    else:
        ok("  Git:     created initial commit")


# ---------------------------------------------------------------------------
# Template registry
# ---------------------------------------------------------------------------

VALID_TYPES = ("python", "bash", "generic", "ansible", "docker", "terraform")


def get_template_name(project_type: str) -> str:
    """Map a project type string to its template folder name."""
    return f"project-{project_type}"


def get_templates_root(workspace_path: Path) -> Path:
    return workspace_path / "templates"


def get_template_path(workspace_path: Path, project_type: str) -> Path:
    return get_templates_root(workspace_path) / get_template_name(project_type)
