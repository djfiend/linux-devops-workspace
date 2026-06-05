#!/usr/bin/env python3
"""
new_project.py
--------------
Scaffold a new project from a workspace template.

Creates the project directory, copies the selected template, ensures
.gitignore and README.md exist, and optionally initializes Git.

Usage:
    python3 new_project.py --name my-project --type python
    python3 new_project.py --name infra-baseline --type terraform --initial-commit
    python3 new_project.py --name api-service --type docker --remote https://github.com/org/api-service.git --initial-commit
    python3 new_project.py --name scratch --type generic --no-git
    python3 new_project.py --help
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from lib.workspace import (
    copy_template,
    ensure_dir,
    ensure_file,
    error,
    get_template_path,
    git_available,
    git_init,
    git_initial_commit,
    git_set_remote,
    header,
    info,
    resolve_workspace_path,
    skip,
    VALID_TYPES,
    warn,
)


# ---------------------------------------------------------------------------
# Kebab-case validation
# ---------------------------------------------------------------------------

_KEBAB_RE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")


def validate_name(name: str) -> None:
    """
    Warn (not fail) if project name is not kebab-case.

    Kebab-case keeps project names consistent and shell-friendly:
    no spaces, no uppercase, words separated by hyphens.

    Examples of valid names:   my-project, api-client-v2, infra-baseline
    Examples of invalid names: MyProject, my_project, my project
    """
    if not _KEBAB_RE.match(name):
        warn(
            f"Project name '{name}' is not kebab-case.\n"
            "  Recommended: lowercase words separated by hyphens (e.g. my-project).\n"
            "  Continuing anyway — rename the folder if needed."
        )


# ---------------------------------------------------------------------------
# Per-type README content
# Replaces <project-name> placeholder at creation time.
# ---------------------------------------------------------------------------

README_TEMPLATES: dict[str, str] = {
    "python": """\
# {name}

## Purpose
Describe what this project does and why it exists.

## Setup

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

## Usage
How to run it.

## Notes
Gotchas, assumptions, caveats.
""",
    "bash": """\
# {name}

## Purpose
Describe what this project does and why it exists.

## Usage

```bash
bash scripts/main.sh
```

## Notes
Gotchas, assumptions, caveats.
""",
    "generic": """\
# {name}

## Purpose
Describe what this project does and why it exists.

## Usage
How to run it.

## Notes
Gotchas, assumptions, caveats.
""",
    "ansible": """\
# {name}

## Purpose
Describe what this Ansible project automates.

## Requirements

```bash
pip install ansible
ansible-galaxy install -r requirements.yml
```

## Usage

```bash
ansible-playbook playbooks/site.yml --check
ansible-playbook playbooks/site.yml
```

## Notes
Gotchas, assumptions, caveats.
""",
    "docker": """\
# {name}

## Purpose
Describe what this containerized project does.

## Usage

```bash
docker compose up --build
docker compose up -d
docker compose logs -f
docker compose down
```

## Notes
Gotchas, assumptions, caveats.
""",
    "terraform": """\
# {name}

## Purpose
Describe what infrastructure this Terraform project manages.

## Usage

```bash
terraform init
terraform plan  -var-file=environments/dev/terraform.tfvars
terraform apply -var-file=environments/dev/terraform.tfvars
```

## Notes
Gotchas, assumptions, caveats.
""",
}

FALLBACK_README = """\
# {name}

## Purpose
Describe what this project does and why it exists.

## Usage
How to run it.

## Notes
Gotchas, assumptions, caveats.
"""


def get_readme(project_type: str, name: str) -> str:
    template = README_TEMPLATES.get(project_type, FALLBACK_README)
    return template.format(name=name)


# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Scaffold a new project from a workspace template.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=f"""
Project types: {', '.join(VALID_TYPES)}

Examples:
  python3 new_project.py --name my-tool --type python
  python3 new_project.py --name infra --type terraform --initial-commit
  python3 new_project.py --name deploy --type ansible --remote https://github.com/org/deploy.git --initial-commit
  python3 new_project.py --name scratch --type generic --no-git
  python3 new_project.py --name existing --type python --force
""",
    )

    parser.add_argument(
        "--name", "-n",
        required=True,
        metavar="NAME",
        help="Project name. Use kebab-case (e.g. my-project).",
    )
    parser.add_argument(
        "--type", "-t",
        choices=VALID_TYPES,
        default="generic",
        metavar="TYPE",
        help=f"Project type. One of: {', '.join(VALID_TYPES)}. Default: generic",
    )
    parser.add_argument(
        "--workspace",
        metavar="PATH",
        help="Override workspace root path.",
    )
    parser.add_argument(
        "--no-git",
        action="store_true",
        help="Skip all Git operations.",
    )
    parser.add_argument(
        "--remote",
        metavar="URL",
        help="Set the Git remote origin URL.",
    )
    parser.add_argument(
        "--initial-commit",
        action="store_true",
        help="Stage all files and create an initial Git commit.",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help=(
            "Allow scaffolding into an existing directory. "
            "Adds missing files only — never overwrites existing files."
        ),
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would be created without making any changes.",
    )

    return parser.parse_args()


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main() -> int:
    args = parse_args()

    workspace   = resolve_workspace_path(args.workspace)
    projects    = workspace / "projects"
    project_dir = projects / args.name

    header("New Project")
    info(f"  Name:      {args.name}")
    info(f"  Type:      {args.type}")
    info(f"  Workspace: {workspace}")
    info(f"  Path:      {project_dir}")

    if args.dry_run:
        info("  Mode:      DRY RUN — no changes will be made")

    # Validate name (warn only, not fatal)
    validate_name(args.name)

    # Guard against overwriting an existing project without --force
    if project_dir.exists() and not args.force:
        error(
            f"Project directory already exists: {project_dir}\n"
            "  Use --force to add missing files without overwriting existing ones."
        )
        return 1

    # ---------------------------------------------------------------------------
    # 1. Create project directory
    # ---------------------------------------------------------------------------
    header("Creating project structure")
    ensure_dir(projects, dry_run=args.dry_run)
    ensure_dir(project_dir, dry_run=args.dry_run)

    # ---------------------------------------------------------------------------
    # 2. Copy template
    # ---------------------------------------------------------------------------
    template_path = get_template_path(workspace, args.type)

    if not template_path.is_dir():
        error(
            f"Template not found: {template_path}\n"
            "  Has init_workspace.py been run yet?\n"
            "  Run: python3 init_workspace.py"
        )
        return 1

    header(f"Applying template: {args.type}")
    copy_template(template_path, project_dir, dry_run=args.dry_run)

    # ---------------------------------------------------------------------------
    # 3. Ensure README.md exists with the real project name
    # ---------------------------------------------------------------------------
    header("Ensuring project files")
    readme_path = project_dir / "README.md"
    if readme_path.exists():
        # Template README uses <project-name> placeholder — replace it in place
        # only if the placeholder is still there (idempotent)
        if not args.dry_run:
            content = readme_path.read_text(encoding="utf-8")
            if "<project-name>" in content:
                readme_path.write_text(
                    content.replace("<project-name>", args.name),
                    encoding="utf-8",
                )
                info(f"  Updated: README.md (replaced placeholder with '{args.name}')")
            else:
                skip("  Exists:  README.md (placeholder already resolved)")
        else:
            info("  DryRun:  README.md placeholder substitution")
    else:
        ensure_file(readme_path, get_readme(args.type, args.name), dry_run=args.dry_run)

    # Also replace <project-name> in other template files (e.g. docker-compose.yml)
    if not args.dry_run:
        _replace_placeholders(project_dir, args.name)

    # ---------------------------------------------------------------------------
    # 4. Git
    # ---------------------------------------------------------------------------
    if args.no_git:
        skip("  Git:     skipped (--no-git)")
    else:
        header("Git setup")

        if not git_available():
            warn("git not found in PATH — skipping all Git operations.")
        else:
            git_init(project_dir, dry_run=args.dry_run)

            if args.remote:
                git_set_remote(project_dir, args.remote, dry_run=args.dry_run)

            if args.initial_commit:
                git_initial_commit(project_dir, dry_run=args.dry_run)

    # ---------------------------------------------------------------------------
    # Done
    # ---------------------------------------------------------------------------
    header("Done")
    info(f"  Project ready: {project_dir}")
    info(f"  Open with:     code {project_dir}")

    return 0


def _replace_placeholders(project_dir: Path, name: str) -> None:
    """
    Walk all text files in the new project and replace <project-name>
    with the real project name.

    Skips binary files and .git directory.
    """
    text_extensions = {
        ".md", ".txt", ".yml", ".yaml", ".toml", ".cfg", ".ini",
        ".tf", ".sh", ".py", ".json", ".env", ".example", ".gitignore",
        ".dockerignore", "Dockerfile",
    }

    for path in project_dir.rglob("*"):
        if ".git" in path.parts:
            continue
        if not path.is_file():
            continue
        if path.suffix not in text_extensions and path.name not in text_extensions:
            continue

        try:
            content = path.read_text(encoding="utf-8")
            if "<project-name>" in content:
                path.write_text(content.replace("<project-name>", name), encoding="utf-8")
        except (UnicodeDecodeError, PermissionError):
            pass  # skip files that can't be decoded as text


if __name__ == "__main__":
    sys.exit(main())
