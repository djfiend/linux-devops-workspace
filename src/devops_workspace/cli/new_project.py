"""
devops-new (devops_workspace.cli.new_project)
---------------------------------------------
Scaffold a new project with Copier from djfiend/devops-templates: the `project`
template for the chosen type, then the `contract` layer (multi-agent ready) on
top. Each layer keeps its own answers file, so `devops-update` can bring the
project up to a newer templates release later.

Usage:
    devops-new --name my-tool --type python
    devops-new --name infra --type terraform --initial-commit
    devops-new --name my-tool --type python --description "Rotates the backups."
    devops-new --name my-tool --type python --owner Dana      # who AGENTS.md answers to
    devops-new --name scratch --type generic --no-git
    devops-new --name my-tool --type python --no-uv           # skip uv lock / sync

    # Test an unreleased template from a local clone (its HEAD, uncommitted
    # changes included), or pin another release
    devops-new --name demo --type bash --templates-src ~/devops/dev/projects/devops-templates
    devops-new --name demo --type bash --templates-ref v1.5.0

    # Bring an existing repo into the workspace (clones straight into projects/<name>)
    devops-new --clone git@github.com:org/repo.git
    devops-new --clone git@github.com:org/repo.git --name custom-name

    devops-new --help
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

from devops_workspace.workspace import (
    KEBAB_RE,
    TEMPLATES_REF,
    TEMPLATES_REF_ENV,
    TEMPLATES_SRC_ENV,
    TEMPLATES_URL,
    VALID_TYPES,
    ensure_dir,
    error,
    git_available,
    git_clone,
    git_contract_config,
    git_init,
    git_initial_commit,
    git_set_remote,
    header,
    info,
    ok,
    resolve_templates,
    resolve_workspace_path,
    skip,
    uv_available,
    warn,
)


def validate_name(name: str) -> bool:
    """Project names must be kebab-case: the template derives package and image names."""
    if KEBAB_RE.match(name):
        return True
    error(
        f"Project name '{name}' is not kebab-case.\n"
        "  Use lowercase letters and digits in words separated by single hyphens,\n"
        "  starting with a letter (e.g. my-project)."
    )
    return False


def validate_owner(owner: str) -> bool:
    """The owner lands mid-sentence in AGENTS.md, so it must be one non-blank line."""
    if owner.strip() and owner.isprintable():
        return True
    error(
        "--owner must be a name on one line, not blank and without control characters\n"
        "  (e.g. --owner Dana). Omit it to use the templates' default."
    )
    return False


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Scaffold a new project from devops-templates (Copier), "
        "or clone an existing repo into the workspace.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=f"Project types: {', '.join(VALID_TYPES)}\n"
        f"Templates: {TEMPLATES_URL} @ {TEMPLATES_REF} "
        f"(override: --templates-src/--templates-ref or "
        f"{TEMPLATES_SRC_ENV}/{TEMPLATES_REF_ENV})",
    )
    parser.add_argument(
        "--name",
        "-n",
        metavar="NAME",
        help="Project name (scaffolding: kebab-case; cloning: a single directory name). "
        "Required unless --clone is given, in "
        "which case it defaults to the repo name from the URL.",
    )
    parser.add_argument(
        "--type",
        "-t",
        choices=VALID_TYPES,
        default="generic",
        metavar="TYPE",
        help=f"Project type. One of: {', '.join(VALID_TYPES)} (default: generic)",
    )
    parser.add_argument(
        "--description",
        "-d",
        metavar="TEXT",
        default="",
        help="One sentence: what the project is (README, AGENTS.md, pyproject)",
    )
    parser.add_argument(
        "--owner",
        metavar="NAME",
        help="Who the project's agents answer to, named in AGENTS.md: whose messages "
        "carry authority, who merges, who approves cleanup "
        "(default: the templates' own default)",
    )
    parser.add_argument(
        "--clone",
        metavar="URL",
        help="Clone an existing repo into projects/<name> instead of "
        "scaffolding. --type/--description/--owner/--initial-commit/--remote and the "
        "template options are ignored in this mode.",
    )
    parser.add_argument("--workspace", metavar="PATH", help="Override workspace root")
    parser.add_argument(
        "--templates-src",
        metavar="URL|PATH",
        help=f"devops-templates source (default: ${TEMPLATES_SRC_ENV} or "
        f"{TEMPLATES_URL}). A local clone works offline.",
    )
    parser.add_argument(
        "--templates-ref",
        metavar="REF",
        help=f"Templates release tag or git ref (default: ${TEMPLATES_REF_ENV} or "
        f"{TEMPLATES_REF}; HEAD for a local --templates-src)",
    )
    parser.add_argument("--no-git", action="store_true", help="Skip all Git operations")
    parser.add_argument(
        "--no-uv",
        action="store_true",
        help="Python projects: skip `uv lock` and `uv sync`",
    )
    parser.add_argument("--remote", metavar="URL", help="Set the Git remote origin URL")
    parser.add_argument(
        "--initial-commit",
        action="store_true",
        help="Stage all files and create the initial commit (new directories only)",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Allow an existing directory: add missing files only, never overwrite",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would happen without making changes",
    )
    return parser.parse_args()


def _name_from_clone_url(url: str) -> str:
    if "://" in url:
        path = urlsplit(url).path
    else:
        path = url
        # Git's SCP-style host:path syntax, including a repository at host:repo.git.
        host, colon, remote_path = path.partition(":")
        if colon and "/" not in host:
            path = remote_path
    return path.rstrip("/").rsplit("/", 1)[-1].removesuffix(".git")


def clone(args: argparse.Namespace, projects: Path, workspace: Path) -> int:
    try:
        name = args.name if args.name is not None else _name_from_clone_url(args.clone)
    except ValueError as exc:
        error(
            f"Cannot infer clone name: {exc}. Use --name with a single directory name."
        )
        return 1
    if (
        not name
        or name in (".", "..")
        or "/" in name
        or "\\" in name
        or any(ord(c) < 32 or ord(c) == 127 for c in name)
    ):
        error(
            "Clone name must be a single directory name, without path separators, "
            "control characters, or '.' / '..'. Use --name to override the inferred name."
        )
        return 1
    project_dir = projects / name
    try:
        if project_dir.resolve().parent != projects.resolve():
            error(
                f"Clone destination must be directly inside {projects}: {project_dir}"
            )
            return 1
    except (OSError, RuntimeError) as exc:
        error(f"Cannot resolve clone destination: {exc}")
        return 1

    header("Clone Existing Project")
    info(f"  Name:      {name}")
    info(f"  Source:    {args.clone}")
    info(f"  Workspace: {workspace}")
    info(f"  Path:      {project_dir}")
    if args.dry_run:
        info("  Mode:      DRY RUN")

    if project_dir.exists() or project_dir.is_symlink():
        error(f"Project directory already exists: {project_dir}")
        return 1

    if not git_available():
        error("git not found in PATH — cannot clone.")
        return 1

    header("Cloning repository")
    ensure_dir(projects, dry_run=args.dry_run)
    if (
        not git_clone(args.clone, project_dir, dry_run=args.dry_run)
        and not args.dry_run
    ):
        return 1
    if not args.dry_run:
        git_contract_config(project_dir)

    header("Done")
    info(f"  Project ready: {project_dir}")
    info(f"  Open with:     code {project_dir}")
    return 0


def python_env(project_dir: Path, args: argparse.Namespace) -> None:
    """uv lock (the gate needs a committed uv.lock) and uv sync (.venv + dev tools)."""
    header("Python environment")
    hint = "  Then, in the project: uv lock && uv sync — and commit uv.lock."
    if args.no_uv:
        skip("  uv:      skipped (--no-uv)")
        info(hint)
        return
    if not uv_available():
        warn(
            "uv not found in PATH — skipping uv lock / uv sync.\n"
            "  Install: curl -LsSf https://astral.sh/uv/install.sh | sh\n" + hint
        )
        return
    for cmd, done in (
        (["uv", "lock"], "uv.lock written"),
        (["uv", "sync"], ".venv created, project and dev dependencies installed"),
    ):
        if args.dry_run:
            info(f"  DryRun:  {' '.join(cmd)}")
            continue
        info(f"  Running: {' '.join(cmd)}")
        r = subprocess.run(cmd, cwd=project_dir, capture_output=True, text=True)
        if r.returncode != 0:
            warn(f"{' '.join(cmd)} failed: {r.stderr.strip()}\n{hint}")
            return
        ok(f"  uv:      {done}")


def main() -> int:
    args = parse_args()
    workspace = resolve_workspace_path(args.workspace)
    projects = workspace / "projects"

    if args.clone:
        return clone(args, projects, workspace)

    if not args.name:
        error("--name is required unless --clone is given.")
        return 1

    project_dir = projects / args.name
    src, ref = resolve_templates(args.templates_src, args.templates_ref)

    if args.owner is not None:
        args.owner = args.owner.strip(" ")

    header("New Project")
    info(f"  Name:      {args.name}")
    info(f"  Type:      {args.type}")
    if args.owner is not None:
        info(f"  Owner:     {args.owner}")
    info(f"  Workspace: {workspace}")
    info(f"  Path:      {project_dir}")
    info(f"  Templates: {src} @ {ref}")
    if args.dry_run:
        info("  Mode:      DRY RUN")

    if not validate_name(args.name):
        return 1
    if args.owner is not None and not validate_owner(args.owner):
        return 1

    exists = project_dir.exists()
    if exists and args.initial_commit and not args.no_git:
        error(
            "--initial-commit requires a new project directory.\n"
            f"  Existing directory: {project_dir}\n"
            "  To preserve existing work and the Git index, nothing was changed.\n"
            "  Use --force without --initial-commit to add missing files, then "
            "review and commit explicit paths yourself."
        )
        return 1

    if exists and not args.force:
        error(
            f"Project directory already exists: {project_dir}\n"
            "  Use --force to add missing files (existing files are never overwritten)."
        )
        return 1

    header("Rendering templates (project, then contract)")
    ensure_dir(projects, dry_run=args.dry_run)
    ensure_dir(project_dir, dry_run=args.dry_run)
    data = {"repo_name": args.name, "repo_description": args.description}
    if args.owner is not None:
        data["owner"] = args.owner
    try:
        from devops_workspace.scaffold import answer_recorded, copy_layers

        copy_layers(
            project_dir,
            src,
            ref,
            project_type=args.type,
            data=data,
            pretend=args.dry_run,
        )
    except Exception as exc:  # Copier, git and network errors all end up here
        error(
            f"Copier could not render the templates: {exc}\n"
            f"  Source: {src} @ {ref}\n"
            "  Offline? Point --templates-src (or "
            f"{TEMPLATES_SRC_ENV}) at a local clone of devops-templates."
        )
        return 1
    if args.dry_run:
        ok("  DryRun:  project + contract layers (nothing written)")
    else:
        ok(f"  Rendered: {args.type} project + contract layer")
        if args.owner is not None and not answer_recorded(
            project_dir, "contract", "owner", args.owner
        ):
            warn(
                f"--owner {args.owner} was not recorded in .copier-answers.contract.yml: "
                "the templates\n"
                "  have no owner question (added in v1.5.0), or --force kept an existing "
                "file.\n"
                "  Check who AGENTS.md names."
            )

    if args.no_git:
        skip("  Git:     skipped (--no-git)")
    elif not git_available():
        warn("git not found in PATH — skipping Git operations.")
    else:
        header("Git setup")
        # Only a repo created here gets the local contract config; an existing repo
        # (--force) is left as it was — devops-update sets it, wt doctor reports it.
        if git_init(project_dir, dry_run=args.dry_run):
            git_contract_config(project_dir)
        if args.remote:
            git_set_remote(project_dir, args.remote, dry_run=args.dry_run)

    if args.type == "python":
        python_env(project_dir, args)

    if args.initial_commit and not args.no_git and git_available():
        header("Initial commit")
        if not git_initial_commit(
            project_dir,
            message=f"chore: scaffold {args.type} project from devops-templates {ref}",
            dry_run=args.dry_run,
        ):
            error(
                f"Initial commit failed. Project files and Git state were left at: {project_dir}\n"
                "  Inspect the failure and Git status, then retry the commit by hand."
            )
            return 1

    header("Done")
    info(f"  Project ready: {project_dir}")
    info("  Next:          fill in the TODOs in README.md and AGENTS.md, then")
    info(f"                 cd {project_dir} && scripts/check.sh && wt doctor")
    info(f"  Open with:     code {project_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
