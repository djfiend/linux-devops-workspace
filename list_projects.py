#!/usr/bin/env python3
"""
list_projects.py
----------------
Lists all projects in the workspace with status information.

Shows for each project:
  - Project name and inferred type
  - Git status (initialized, clean/dirty, branch, remote)
  - Python venv presence (for python/docker projects)
  - Last commit date

Usage:
    python3 list_projects.py
    python3 list_projects.py --workspace /custom/path
    python3 list_projects.py --type python
    python3 list_projects.py --verbose
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from lib.workspace import (
    _c,
    header,
    info,
    resolve_workspace_path,
    warn,
    VALID_TYPES,
)


# ---------------------------------------------------------------------------
# Project type detection
# Inferred from files present in the project directory.
# ---------------------------------------------------------------------------

# Ordered by specificity — more specific signatures first
_TYPE_SIGNATURES: list[tuple[str, list[str]]] = [
    ("terraform", ["main.tf", "variables.tf"]),
    ("ansible",   ["ansible.cfg", "playbooks"]),
    ("docker",    ["Dockerfile", "docker-compose.yml"]),
    ("python",    ["requirements.txt", "src/__init__.py"]),
    ("bash",      ["scripts/main.sh"]),
]


def detect_project_type(project_path: Path) -> str:
    """
    Infer project type from files present in the directory.
    Returns the type string or 'unknown'.
    """
    for type_name, signatures in _TYPE_SIGNATURES:
        if all((project_path / sig).exists() for sig in signatures):
            return type_name
    return "generic"


# ---------------------------------------------------------------------------
# Git helpers (local to this script — richer than lib/workspace.py versions)
# ---------------------------------------------------------------------------

def _git(args: list[str], cwd: Path) -> tuple[int, str]:
    """Run a git command, return (returncode, stdout stripped)."""
    result = subprocess.run(
        ["git"] + args,
        cwd=cwd,
        capture_output=True,
        text=True,
    )
    return result.returncode, result.stdout.strip()


def get_git_info(project_path: Path) -> dict:
    """
    Collect git metadata for a project directory.

    Returns a dict with keys:
      initialized  bool
      branch       str | None
      remote       str | None
      is_dirty     bool
      last_commit  str | None   — human-readable relative date
      ahead_behind str | None   — e.g. "↑2 ↓1"
    """
    info: dict = {
        "initialized":  False,
        "branch":       None,
        "remote":       None,
        "is_dirty":     False,
        "last_commit":  None,
        "ahead_behind": None,
    }

    if not (project_path / ".git").is_dir():
        return info

    info["initialized"] = True

    # Branch
    rc, branch = _git(["rev-parse", "--abbrev-ref", "HEAD"], project_path)
    if rc == 0:
        info["branch"] = branch

    # Remote URL (origin)
    rc, remote = _git(["remote", "get-url", "origin"], project_path)
    if rc == 0:
        info["remote"] = remote

    # Dirty check — any staged, unstaged, or untracked files
    rc, status = _git(["status", "--porcelain"], project_path)
    if rc == 0:
        info["is_dirty"] = bool(status.strip())

    # Last commit — relative date
    rc, last = _git(
        ["log", "-1", "--format=%cr", "--", "."],
        project_path
    )
    if rc == 0 and last:
        info["last_commit"] = last

    # Ahead/behind remote (only if remote exists)
    if info["remote"] and info["branch"]:
        rc, ab = _git(
            ["rev-list", "--left-right", "--count",
             f"origin/{info['branch']}...HEAD"],
            project_path
        )
        if rc == 0 and ab:
            parts = ab.split()
            if len(parts) == 2:
                behind, ahead = parts
                parts_str = []
                if int(ahead)  > 0: parts_str.append(f"↑{ahead}")
                if int(behind) > 0: parts_str.append(f"↓{behind}")
                if parts_str:
                    info["ahead_behind"] = " ".join(parts_str)

    return info


# ---------------------------------------------------------------------------
# Project data model
# ---------------------------------------------------------------------------

@dataclass
class Project:
    name:        str
    path:        Path
    type:        str
    git:         dict        = field(default_factory=dict)
    has_venv:    bool        = False


def scan_projects(workspace: Path, filter_type: str | None = None) -> list[Project]:
    """
    Scan the projects directory and return a sorted list of Project objects.
    Optionally filter by project type.
    """
    projects_dir = workspace / "projects"

    if not projects_dir.is_dir():
        return []

    projects = []

    for entry in sorted(projects_dir.iterdir()):
        if not entry.is_dir():
            continue
        if entry.name.startswith("."):
            continue

        project_type = detect_project_type(entry)

        if filter_type and project_type != filter_type:
            continue

        has_venv = (entry / ".venv").is_dir()

        git_info = get_git_info(entry)

        projects.append(Project(
            name     = entry.name,
            path     = entry,
            type     = project_type,
            git      = git_info,
            has_venv = has_venv,
        ))

    return projects


# ---------------------------------------------------------------------------
# Display
# ---------------------------------------------------------------------------

# Fixed column widths for the summary table
_COL_NAME   = 30
_COL_TYPE   = 12
_COL_BRANCH = 16
_COL_COMMIT = 18

# Type label colors
_TYPE_COLORS: dict[str, str] = {
    "python":    "cyan",
    "bash":      "yellow",
    "generic":   "gray",
    "ansible":   "green",
    "docker":    "cyan",
    "terraform": "yellow",
    "unknown":   "gray",
}


def _type_label(project_type: str) -> str:
    color = _TYPE_COLORS.get(project_type, "gray")
    return _c(color, f"{project_type:<10}")


def _git_status_label(git: dict) -> str:
    if not git["initialized"]:
        return _c("gray", "no git")

    branch = git["branch"] or "?"
    dirty  = _c("yellow", " *") if git["is_dirty"] else ""
    ab     = f" {_c('yellow', git['ahead_behind'])}" if git["ahead_behind"] else ""

    return f"{_c('green', branch)}{dirty}{ab}"


def print_table(projects: list[Project], verbose: bool) -> None:
    """Print projects as an aligned table."""

    # Header row
    header_line = (
        f"  {'NAME':<{_COL_NAME}} "
        f"{'TYPE':<{_COL_TYPE}} "
        f"{'BRANCH / STATUS':<{_COL_BRANCH}} "
        f"{'LAST COMMIT':<{_COL_COMMIT}} "
        f"VENV"
    )
    print(_c("bold", header_line))
    print("  " + _c("gray", "─" * (len(header_line) - 2)))

    for p in projects:
        name_col   = f"{p.name:<{_COL_NAME}}"
        type_col   = _type_label(p.type)
        git_col    = _git_status_label(p.git)
        commit_col = _c("gray", (p.git.get("last_commit") or "no commits")[:_COL_COMMIT])
        venv_col   = _c("green", "venv ✓") if p.has_venv else _c("gray", "no venv")

        print(f"  {name_col} {type_col} {git_col:<{_COL_BRANCH + 20}} {commit_col:<{_COL_COMMIT + 10}} {venv_col}")

        if verbose:
            print(f"    {_c('gray', str(p.path))}")
            if p.git.get("remote"):
                print(f"    {_c('gray', 'remote: ' + p.git['remote'])}")


def print_summary(projects: list[Project]) -> None:
    """Print type breakdown counts."""
    if not projects:
        return

    type_counts: dict[str, int] = {}
    for p in projects:
        type_counts[p.type] = type_counts.get(p.type, 0) + 1

    parts = []
    for t in VALID_TYPES:
        if t in type_counts:
            parts.append(f"{type_counts[t]} {t}")
    if "unknown" in type_counts:
        parts.append(f"{type_counts['unknown']} unknown")

    git_count  = sum(1 for p in projects if p.git["initialized"])
    venv_count = sum(1 for p in projects if p.has_venv)
    dirty_count = sum(1 for p in projects if p.git.get("is_dirty"))

    print()
    print(f"  {_c('bold', str(len(projects)))} projects  —  {', '.join(parts)}")
    print(
        f"  {_c('green', str(git_count))} with git  "
        f"  {_c('green', str(venv_count))} with venv  "
        + (f"  {_c('yellow', str(dirty_count) + ' dirty')}" if dirty_count else "")
    )


# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="List all projects in the DevOps workspace.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=f"""
Filter by type: {', '.join(VALID_TYPES)}

Examples:
  python3 list_projects.py
  python3 list_projects.py --type python
  python3 list_projects.py --verbose
  python3 list_projects.py --workspace /custom/path
""",
    )
    parser.add_argument(
        "--workspace",
        metavar="PATH",
        help="Override workspace root path.",
    )
    parser.add_argument(
        "--type", "-t",
        choices=list(VALID_TYPES) + ["unknown"],
        metavar="TYPE",
        help=f"Filter by project type. One of: {', '.join(VALID_TYPES)}",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Show project path and remote URL for each project.",
    )
    return parser.parse_args()


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main() -> int:
    args      = parse_args()
    workspace = resolve_workspace_path(args.workspace)

    header("DevOps Projects")
    info(f"  Workspace: {workspace}")

    if args.type:
        info(f"  Filter:    type={args.type}")

    projects_dir = workspace / "projects"
    if not projects_dir.is_dir():
        warn(
            "Projects directory not found. "
            "Run: python3 init_workspace.py"
        )
        return 1

    projects = scan_projects(workspace, filter_type=args.type)

    print()

    if not projects:
        if args.type:
            print(_c("gray", f"  No {args.type} projects found."))
        else:
            print(_c("gray", "  No projects found."))
            print(_c("gray", "  Create one with: python3 new_project.py --name my-project --type python"))
        return 0

    print_table(projects, verbose=args.verbose)
    print_summary(projects)
    print()

    return 0


if __name__ == "__main__":
    sys.exit(main())
