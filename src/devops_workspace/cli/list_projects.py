"""
devops-list (devops_workspace.cli.list_projects)
------------------------------------------------
Lists all projects in the workspace with status information.

Usage:
    devops-list
    devops-list --type python --verbose
    devops-list --fetch   # refresh ahead/behind counts from origin first
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

from devops_workspace.workspace import (
    VALID_TYPES,
    _c,
    header,
    info,
    resolve_workspace_path,
    warn,
)

# Fallback for projects not scaffolded from devops-templates. Each entry: the type,
# then groups of paths — every group must have at least one path that exists.
_TYPE_SIGNATURES: list[tuple[str, list[tuple[str, ...]]]] = [
    ("terraform", [("main.tf",), ("variables.tf",)]),
    ("ansible", [("ansible.cfg",), ("playbooks",)]),
    ("docker", [("Dockerfile",), ("compose.yaml", "docker-compose.yml")]),
    ("python", [("pyproject.toml",), ("src",)]),
    ("bash", [("scripts/main.sh",)]),
]

PROJECT_ANSWERS = ".copier-answers.project.yml"


def detect_project_type(project_path: Path) -> str:
    """The type recorded by the devops-templates `project` template, else a guess."""
    answers = project_path / PROJECT_ANSWERS
    if answers.is_file():
        for line in answers.read_text(encoding="utf-8").splitlines():
            key, sep, value = line.partition(":")
            if sep and key == "project_type" and value.strip() in VALID_TYPES:
                return value.strip()
    for type_name, groups in _TYPE_SIGNATURES:
        if all(any((project_path / p).exists() for p in group) for group in groups):
            return type_name
    return "generic"


def _git(args: list[str], cwd: Path) -> tuple[int, str]:
    result = subprocess.run(["git"] + args, cwd=cwd, capture_output=True, text=True)
    return result.returncode, result.stdout.strip()


def get_git_info(project_path: Path, fetch: bool = False) -> dict:
    info_dict: dict = {
        "initialized": False,
        "branch": None,
        "remote": None,
        "is_dirty": False,
        "last_commit": None,
        "ahead_behind": None,
    }
    if not (project_path / ".git").is_dir():
        return info_dict

    info_dict["initialized"] = True

    rc, branch = _git(["rev-parse", "--abbrev-ref", "HEAD"], project_path)
    if rc == 0:
        info_dict["branch"] = branch

    rc, remote = _git(["remote", "get-url", "origin"], project_path)
    if rc == 0:
        info_dict["remote"] = remote

    if fetch and info_dict["remote"]:
        rc, _ = _git(["fetch", "--quiet", "origin"], project_path)
        if rc != 0:
            warn(f"  fetch failed for {project_path.name}")

    rc, status = _git(["status", "--porcelain"], project_path)
    if rc == 0:
        info_dict["is_dirty"] = bool(status.strip())

    rc, last = _git(["log", "-1", "--format=%cr", "--", "."], project_path)
    if rc == 0 and last:
        info_dict["last_commit"] = last

    if info_dict["remote"] and info_dict["branch"]:
        rc, ab = _git(
            [
                "rev-list",
                "--left-right",
                "--count",
                f"origin/{info_dict['branch']}...HEAD",
            ],
            project_path,
        )
        if rc == 0 and ab:
            parts = ab.split()
            if len(parts) == 2:
                behind, ahead = parts
                parts_str = []
                if int(ahead) > 0:
                    parts_str.append(f"↑{ahead}")
                if int(behind) > 0:
                    parts_str.append(f"↓{behind}")
                if parts_str:
                    info_dict["ahead_behind"] = " ".join(parts_str)

    return info_dict


@dataclass
class Project:
    name: str
    path: Path
    type: str
    git: dict = field(default_factory=dict)
    has_venv: bool = False


def scan_projects(
    workspace: Path, filter_type: str | None = None, fetch: bool = False
) -> list[Project]:
    projects_dir = workspace / "projects"
    if not projects_dir.is_dir():
        return []

    projects = []
    for entry in sorted(projects_dir.iterdir()):
        if not entry.is_dir() or entry.name.startswith("."):
            continue

        project_type = detect_project_type(entry)
        if filter_type and project_type != filter_type:
            continue

        projects.append(
            Project(
                name=entry.name,
                path=entry,
                type=project_type,
                git=get_git_info(entry, fetch=fetch),
                has_venv=(entry / ".venv").is_dir(),
            )
        )
    return projects


_COL_NAME = 30
_COL_TYPE = 12
_COL_BRANCH = 16
_COL_COMMIT = 18

_TYPE_COLORS: dict[str, str] = {
    "python": "cyan",
    "bash": "yellow",
    "generic": "gray",
    "ansible": "green",
    "docker": "cyan",
    "terraform": "yellow",
    "unknown": "gray",
}


def _type_label(t: str) -> str:
    return _c(_TYPE_COLORS.get(t, "gray"), f"{t:<10}")


def _git_status_label(git: dict) -> str:
    if not git["initialized"]:
        return _c("gray", "no git")
    branch = git["branch"] or "?"
    dirty = _c("yellow", " *") if git["is_dirty"] else ""
    ab = f" {_c('yellow', git['ahead_behind'])}" if git["ahead_behind"] else ""
    return f"{_c('green', branch)}{dirty}{ab}"


def print_table(projects: list[Project], verbose: bool) -> None:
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
        name_col = f"{p.name:<{_COL_NAME}}"
        type_col = _type_label(p.type)
        git_col = _git_status_label(p.git)
        commit_col = _c(
            "gray", (p.git.get("last_commit") or "no commits")[:_COL_COMMIT]
        )
        venv_col = _c("green", "venv ✓") if p.has_venv else _c("gray", "no venv")
        print(
            f"  {name_col} {type_col} {git_col:<{_COL_BRANCH + 20}} {commit_col:<{_COL_COMMIT + 10}} {venv_col}"
        )

        if verbose:
            print(f"    {_c('gray', str(p.path))}")
            if p.git.get("remote"):
                print(f"    {_c('gray', 'remote: ' + p.git['remote'])}")


def print_summary(projects: list[Project]) -> None:
    if not projects:
        return
    type_counts: dict[str, int] = {}
    for p in projects:
        type_counts[p.type] = type_counts.get(p.type, 0) + 1

    parts = [f"{type_counts[t]} {t}" for t in VALID_TYPES if t in type_counts]
    if "unknown" in type_counts:
        parts.append(f"{type_counts['unknown']} unknown")

    git_count = sum(1 for p in projects if p.git["initialized"])
    venv_count = sum(1 for p in projects if p.has_venv)
    dirty_count = sum(1 for p in projects if p.git.get("is_dirty"))

    print()
    print(f"  {_c('bold', str(len(projects)))} projects  —  {', '.join(parts)}")
    print(
        f"  {_c('green', str(git_count))} with git    {_c('green', str(venv_count))} with venv"
        + (f"    {_c('yellow', str(dirty_count) + ' dirty')}" if dirty_count else "")
    )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="List all projects in the DevOps workspace."
    )
    parser.add_argument("--workspace", metavar="PATH", help="Override workspace root")
    parser.add_argument(
        "--type",
        "-t",
        choices=list(VALID_TYPES) + ["unknown"],
        metavar="TYPE",
        help="Filter by project type",
    )
    parser.add_argument(
        "--verbose", "-v", action="store_true", help="Show project path and remote URL"
    )
    parser.add_argument(
        "--fetch",
        action="store_true",
        help="Fetch from origin before computing ahead/behind status (slower, network required)",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    workspace = resolve_workspace_path(args.workspace)

    header("DevOps Projects")
    info(f"  Workspace: {workspace}")
    if args.type:
        info(f"  Filter:    type={args.type}")

    projects_dir = workspace / "projects"
    if not projects_dir.is_dir():
        warn("Projects directory not found. Run: devops-init")
        return 1

    projects = scan_projects(workspace, filter_type=args.type, fetch=args.fetch)
    print()

    if not projects:
        print(_c("gray", f"  No {args.type + ' ' if args.type else ''}projects found."))
        if not args.type:
            print(
                _c(
                    "gray",
                    "  Create one: devops-new --name my-project --type python",
                )
            )
        return 0

    print_table(projects, verbose=args.verbose)
    print_summary(projects)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
