#!/usr/bin/env python3
"""
new_project.py
--------------
Scaffold a new project from a workspace template.

Usage:
    python3 new_project.py --name my-project --type python
    python3 new_project.py --name infra --type terraform --initial-commit
    python3 new_project.py --name my-tool --type python --no-uv     # skip venv creation
    python3 new_project.py --name scratch --type generic --no-git

    # Bring an existing repo into the workspace (clones straight into projects/<name>)
    python3 new_project.py --clone git@github.com:org/repo.git
    python3 new_project.py --clone git@github.com:org/repo.git --name custom-name

    python3 new_project.py --help
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from lib.workspace import (
    AGENT_REDIRECT_FILES,
    VALID_TYPES,
    copy_template,
    ensure_dir,
    ensure_file,
    error,
    get_template_path,
    git_available,
    git_clone,
    git_init,
    git_initial_commit,
    git_set_remote,
    header,
    info,
    ok,
    resolve_workspace_path,
    skip,
    uv_available,
    warn,
)

_KEBAB_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")


def validate_name(name: str) -> None:
    if not _KEBAB_RE.match(name):
        warn(
            f"Project name '{name}' is not kebab-case.\n"
            "  Recommended: lowercase words separated by hyphens (e.g. my-project).\n"
            "  Continuing anyway."
        )


README_TEMPLATES: dict[str, str] = {
    "python": "# {name}\n\n## Purpose\nDescribe what this project does.\n\n## Setup\n\n```bash\nuv venv\nsource .venv/bin/activate\nuv pip install -e .\n```\n\n## Usage\nHow to run it.\n",
    "bash": "# {name}\n\n## Purpose\nDescribe what this project does.\n\n## Usage\n\n```bash\nbash scripts/main.sh\n```\n",
    "generic": "# {name}\n\n## Purpose\nDescribe what this project does.\n\n## Usage\nHow to run it.\n",
    "ansible": "# {name}\n\n## Purpose\nDescribe what this Ansible project automates.\n\n## Usage\n\n```bash\nansible-playbook playbooks/site.yml\n```\n",
    "docker": "# {name}\n\n## Purpose\nDescribe what this containerized project does.\n\n## Usage\n\n```bash\ndocker compose up --build\n```\n",
    "terraform": "# {name}\n\n## Purpose\nDescribe what infrastructure this manages.\n\n## Usage\n\n```bash\nterraform init\nterraform plan -var-file=environments/dev/terraform.tfvars\n```\n",
}


def get_readme(project_type: str, name: str) -> str:
    return README_TEMPLATES.get(project_type, "# {name}\n").format(name=name)


AGENTS_TEMPLATES: dict[str, str] = {
    "python": "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n\n## Commands\n\n- Test: `pytest`\n- Install: `uv pip install -e .`\n\n## Notes for agents\n- Keep changes minimal and scoped to the request.\n",
    "bash": "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n\n## Commands\n\n- Run: `bash scripts/main.sh`\n\n## Notes for agents\n- Keep changes minimal and scoped to the request.\n",
    "generic": "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n\n## Notes for agents\n- Keep changes minimal and scoped to the request.\n",
    "ansible": "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n\n## Commands\n\n- Syntax check: `ansible-playbook playbooks/site.yml --syntax-check`\n- Apply: `ansible-playbook playbooks/site.yml`\n\n## Notes for agents\n- Never commit `.vault_pass` or decrypted secrets.\n",
    "docker": "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n\n## Commands\n\n- Build & run: `docker compose up --build`\n\n## Notes for agents\n- Never commit `.env`.\n",
    "terraform": "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n\n## Commands\n\n- Plan: `terraform plan -var-file=environments/dev/terraform.tfvars`\n- Apply: `terraform apply -var-file=environments/dev/terraform.tfvars`\n\n## Notes for agents\n- Always run `terraform plan` before `apply` and share the diff.\n",
}


def get_agents_doc(project_type: str, name: str) -> str:
    return AGENTS_TEMPLATES.get(
        project_type, "# AGENTS.md\n\nAgent-facing instructions for **{name}**.\n"
    ).format(name=name)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Scaffold a new project from a workspace template.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=f"Project types: {', '.join(VALID_TYPES)}",
    )
    parser.add_argument(
        "--name",
        "-n",
        metavar="NAME",
        help="Project name (kebab-case recommended). "
        "Required unless --clone is given, in which case it defaults "
        "to the repo name from the URL.",
    )
    parser.add_argument(
        "--type",
        "-t",
        choices=VALID_TYPES,
        default="generic",
        metavar="TYPE",
        help=f"Template type. One of: {', '.join(VALID_TYPES)}",
    )
    parser.add_argument(
        "--clone",
        metavar="URL",
        help="Clone an existing repo into projects/<name> instead of "
        "scaffolding from a template. --type/--initial-commit/--remote "
        "are ignored in this mode.",
    )
    parser.add_argument("--workspace", metavar="PATH", help="Override workspace root")
    parser.add_argument("--no-git", action="store_true", help="Skip all Git operations")
    parser.add_argument(
        "--no-uv", action="store_true", help="Skip uv venv creation for Python projects"
    )
    parser.add_argument("--remote", metavar="URL", help="Set the Git remote origin URL")
    parser.add_argument(
        "--initial-commit",
        action="store_true",
        help="Stage all files and create initial commit",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Allow running on existing directory (adds missing files only)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would happen without making changes",
    )
    return parser.parse_args()


def _replace_placeholders(project_dir: Path, name: str) -> None:
    text_extensions = {
        ".md",
        ".txt",
        ".yml",
        ".yaml",
        ".toml",
        ".cfg",
        ".ini",
        ".tf",
        ".sh",
        ".py",
        ".json",
        ".env",
        ".example",
        ".gitignore",
        ".dockerignore",
        "Dockerfile",
        ".clinerules",
    }
    for path in project_dir.rglob("*"):
        if ".git" in path.parts or not path.is_file():
            continue
        if path.suffix not in text_extensions and path.name not in text_extensions:
            continue
        try:
            content = path.read_text(encoding="utf-8")
            if "<project-name>" in content:
                path.write_text(
                    content.replace("<project-name>", name), encoding="utf-8"
                )
        except (UnicodeDecodeError, PermissionError):
            pass


def _name_from_clone_url(url: str) -> str:
    return url.rstrip("/").rsplit("/", 1)[-1].removesuffix(".git")


def main() -> int:
    args = parse_args()
    workspace = resolve_workspace_path(args.workspace)
    projects = workspace / "projects"

    if args.clone:
        name = args.name or _name_from_clone_url(args.clone)
        project_dir = projects / name

        header("Clone Existing Project")
        info(f"  Name:      {name}")
        info(f"  Source:    {args.clone}")
        info(f"  Workspace: {workspace}")
        info(f"  Path:      {project_dir}")
        if args.dry_run:
            info("  Mode:      DRY RUN")

        validate_name(name)

        if project_dir.exists():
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

        header("Done")
        info(f"  Project ready: {project_dir}")
        info(f"  Open with:     code {project_dir}")
        return 0

    if not args.name:
        error("--name is required unless --clone is given.")
        return 1

    project_dir = projects / args.name

    header("New Project")
    info(f"  Name:      {args.name}")
    info(f"  Type:      {args.type}")
    info(f"  Workspace: {workspace}")
    info(f"  Path:      {project_dir}")
    if args.dry_run:
        info("  Mode:      DRY RUN")

    validate_name(args.name)

    if project_dir.exists() and not args.force:
        error(
            f"Project directory already exists: {project_dir}\n  Use --force to add missing files."
        )
        return 1

    header("Creating project structure")
    ensure_dir(projects, dry_run=args.dry_run)
    ensure_dir(project_dir, dry_run=args.dry_run)

    template_path = get_template_path(workspace, args.type)
    if not template_path.is_dir():
        error(f"Template not found: {template_path}\n  Run: python3 init_workspace.py")
        return 1

    header(f"Applying template: {args.type}")
    copy_template(template_path, project_dir, dry_run=args.dry_run)

    header("Ensuring project files")
    readme_path = project_dir / "README.md"
    if readme_path.exists():
        if not args.dry_run:
            content = readme_path.read_text(encoding="utf-8")
            if "<project-name>" in content:
                readme_path.write_text(
                    content.replace("<project-name>", args.name), encoding="utf-8"
                )
                info("  Updated: README.md")
            else:
                skip("  Exists:  README.md")
    else:
        ensure_file(readme_path, get_readme(args.type, args.name), dry_run=args.dry_run)

    agents_path = project_dir / "AGENTS.md"
    if agents_path.exists():
        if not args.dry_run:
            content = agents_path.read_text(encoding="utf-8")
            if "<project-name>" in content:
                agents_path.write_text(
                    content.replace("<project-name>", args.name), encoding="utf-8"
                )
                info("  Updated: AGENTS.md")
            else:
                skip("  Exists:  AGENTS.md")
    else:
        ensure_file(
            agents_path, get_agents_doc(args.type, args.name), dry_run=args.dry_run
        )

    for rel_path, content in AGENT_REDIRECT_FILES:
        ensure_file(project_dir / rel_path, content, dry_run=args.dry_run)

    if not args.dry_run:
        _replace_placeholders(project_dir, args.name)

    if args.no_git:
        skip("  Git:     skipped (--no-git)")
    else:
        header("Git setup")
        if not git_available():
            warn("git not found in PATH — skipping Git operations.")
        else:
            git_init(project_dir, dry_run=args.dry_run)
            if args.remote:
                git_set_remote(project_dir, args.remote, dry_run=args.dry_run)
            if args.initial_commit:
                git_initial_commit(project_dir, dry_run=args.dry_run)

    if args.type == "python":
        header("Python environment")
        if args.no_uv:
            skip("  uv:      skipped (--no-uv)")
        elif not uv_available():
            warn(
                "uv not found in PATH — skipping venv creation.\n"
                "  Install: curl -LsSf https://astral.sh/uv/install.sh | sh\n"
                "  Then run: uv venv && uv pip install -e . inside the project directory."
            )
        elif args.dry_run:
            info("  DryRun:  uv venv")
            info("  DryRun:  uv pip install -e .")
        else:
            import subprocess as _sp

            info("  Running: uv venv")
            r = _sp.run(["uv", "venv"], cwd=project_dir, capture_output=True, text=True)
            if r.returncode != 0:
                warn(f"uv venv failed: {r.stderr.strip()}")
            else:
                ok("  uv:      .venv created")
                info("  Running: uv pip install -e .")
                r2 = _sp.run(
                    ["uv", "pip", "install", "-e", "."],
                    cwd=project_dir,
                    capture_output=True,
                    text=True,
                )
                if r2.returncode != 0:
                    warn(f"uv pip install failed: {r2.stderr.strip()}")
                else:
                    ok("  uv:      project installed in editable mode")

    header("Done")
    info(f"  Project ready: {project_dir}")
    info(f"  Open with:     code {project_dir}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
