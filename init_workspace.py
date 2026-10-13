#!/usr/bin/env python3
"""
init_workspace.py
-----------------
Creates a standardized DevOps development workspace under ~/devops/dev.

Safe to re-run on an existing workspace — nothing is overwritten.

Usage:
    python3 init_workspace.py
    python3 init_workspace.py --workspace /custom/path
    python3 init_workspace.py --dry-run
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from lib.workspace import (
    AGENT_REDIRECT_FILES,
    TOOLKIT_FILES,
    copy_if_newer,
    ensure_dir,
    ensure_file,
    git_available,
    header,
    info,
    resolve_workspace_path,
    sync_file,
    uv_available,
    warn,
)


def sync_toolkit_files(
    repo_root: Path, devops_root: Path, dry_run: bool = False
) -> None:
    """Copy toolkit scripts from the repo to devops_root, updating stale copies."""
    for rel in TOOLKIT_FILES:
        src = repo_root / rel
        if not src.exists():
            warn(f"  Source not found, skipping: {rel}")
            continue
        copy_if_newer(src, devops_root / rel, dry_run=dry_run)


def get_workspace_dirs(base: Path) -> list[Path]:
    return [
        base,
        base / "projects",
        base / "docs",
        base / "docs" / "runbooks",
        base / "docs" / "architecture",
        base / "docs" / "notes",
        base / "docs" / "learning",
        base / "experiments",
        base / "libraries",
        base / "templates",
        base / "templates" / "project-python",
        base / "templates" / "project-python" / ".vscode",
        base / "templates" / "project-python" / ".github",
        base / "templates" / "project-python" / "src",
        base / "templates" / "project-python" / "docs",
        base / "templates" / "project-python" / "scripts",
        base / "templates" / "project-python" / "tests",
        base / "templates" / "project-bash",
        base / "templates" / "project-bash" / ".github",
        base / "templates" / "project-bash" / "src",
        base / "templates" / "project-bash" / "docs",
        base / "templates" / "project-bash" / "scripts",
        base / "templates" / "project-bash" / "tests",
        base / "templates" / "project-generic",
        base / "templates" / "project-generic" / ".github",
        base / "templates" / "project-generic" / "src",
        base / "templates" / "project-generic" / "docs",
        base / "templates" / "project-generic" / "scripts",
        base / "templates" / "project-generic" / "tests",
        base / "templates" / "project-ansible",
        base / "templates" / "project-ansible" / ".github",
        base / "templates" / "project-ansible" / "roles",
        base / "templates" / "project-ansible" / "inventory",
        base / "templates" / "project-ansible" / "group_vars",
        base / "templates" / "project-ansible" / "host_vars",
        base / "templates" / "project-ansible" / "playbooks",
        base / "templates" / "project-ansible" / "docs",
        base / "templates" / "project-docker",
        base / "templates" / "project-docker" / ".github",
        base / "templates" / "project-docker" / "src",
        base / "templates" / "project-docker" / "docs",
        base / "templates" / "project-docker" / "scripts",
        base / "templates" / "project-docker" / "tests",
        base / "templates" / "project-docker" / "config",
        base / "templates" / "project-terraform",
        base / "templates" / "project-terraform" / ".github",
        base / "templates" / "project-terraform" / "modules",
        base / "templates" / "project-terraform" / "environments",
        base / "templates" / "project-terraform" / "environments" / "dev",
        base / "templates" / "project-terraform" / "environments" / "staging",
        base / "templates" / "project-terraform" / "environments" / "prod",
        base / "templates" / "project-terraform" / "docs",
    ]


TEMPLATE_FILES: dict[str, list[tuple[str, str]]] = {
    "project-python": [
        (
            ".gitignore",
            """\
# OS
.DS_Store
Thumbs.db

# Python
__pycache__/
*.py[cod]
*.pyo
*.pyw
.venv/
venv/
env/
.env
*.egg-info/
dist/
build/
.pytest_cache/
.coverage
htmlcov/

# Editors
# .vscode/ is intentionally NOT excluded — settings.json is committed
.idea/
*.swp
*~

# Logs
*.log
""",
        ),
        (
            ".vscode/settings.json",
            """\
{
    // Tell VS Code to use the project-local .venv interpreter.
    "python.defaultInterpreterPath": "${workspaceFolder}/.venv/bin/python",
    "python.terminal.activateEnvironment": true,
    "[python]": {
        "editor.formatOnSave": true,
        "editor.defaultFormatter": "ms-python.python"
    }
}
""",
        ),
        (
            "README.md",
            """\
# <project-name>

## Purpose
Describe what this project does and why it exists.

## Setup

```bash
uv venv
source .venv/bin/activate
uv pip install -e .
```

## Usage
How to run it.

## Notes
Gotchas, assumptions, caveats.
""",
        ),
        (
            "AGENTS.md",
            """\
# AGENTS.md

Agent-facing instructions for **<project-name>**. This is the canonical source of
truth for coding agents (Claude Code, Copilot, Gemini CLI, Cline, etc.) —
CLAUDE.md, .github/copilot-instructions.md, and .clinerules redirect here, and
.gemini/settings.json points Gemini CLI at this file, so instructions are
maintained in one place.

## Setup

```bash
uv venv
source .venv/bin/activate
uv pip install -e .
```

## Commands

- Test: `pytest`
- Install: `uv pip install -e .`

## Conventions

- Source lives in `src/`, tests in `tests/`.
- Dependencies are managed in `pyproject.toml`, not `requirements.txt`.

## Notes for agents

- Keep changes minimal and scoped to the request.
- Update tests in `tests/` alongside code changes.
""",
        ),
        (
            "pyproject.toml",
            """\
[project]
name = "<project-name>"
version = "0.1.0"
description = ""
requires-python = ">=3.9"
dependencies = []

[build-system]
requires = ["hatchling"]
build-backend = "hatchling.build"

[tool.hatch.build.targets.wheel]
packages = ["src"]

[project.optional-dependencies]
dev = [
    "pytest",
]

[tool.pytest.ini_options]
testpaths = ["tests"]
""",
        ),
        ("src/__init__.py", ""),
        ("tests/__init__.py", ""),
        (
            "tests/test_placeholder.py",
            """\
\"\"\"Placeholder test — replace with real tests.\"\"\"


def test_placeholder():
    assert True
""",
        ),
    ],
    "project-bash": [
        (
            ".gitignore",
            """\
# OS
.DS_Store
Thumbs.db

# Editors
.vscode/
.idea/

# Logs
*.log

# Temp / output
tmp/
out/
*.tmp
""",
        ),
        (
            "README.md",
            """\
# <project-name>

## Purpose
Describe what this project does and why it exists.

## Usage

```bash
bash scripts/main.sh
```

## Notes
Gotchas, assumptions, caveats.
""",
        ),
        (
            "AGENTS.md",
            """\
# AGENTS.md

Agent-facing instructions for **<project-name>**. This is the canonical source of
truth for coding agents (Claude Code, Copilot, Gemini CLI, Cline, etc.) —
CLAUDE.md, .github/copilot-instructions.md, and .clinerules redirect here, and
.gemini/settings.json points Gemini CLI at this file, so instructions are
maintained in one place.

## Commands

- Run: `bash scripts/main.sh`

## Conventions

- Scripts use `set -euo pipefail`.
- Shared functions live in `scripts/lib.sh`.

## Notes for agents

- Keep changes minimal and scoped to the request.
""",
        ),
        (
            "scripts/main.sh",
            """\
#!/usr/bin/env bash
# main.sh — entry point
# ---------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

echo "Project root: $PROJECT_ROOT"
""",
        ),
        (
            "scripts/lib.sh",
            """\
#!/usr/bin/env bash
# lib.sh — shared functions
# ---------------------------------------------------------------------------

log_info()  { echo "[INFO]  $*"; }
log_ok()    { echo "[OK]    $*"; }
log_warn()  { echo "[WARN]  $*" >&2; }
log_error() { echo "[ERROR] $*" >&2; }
""",
        ),
    ],
    "project-generic": [
        (
            ".gitignore",
            """\
# OS
.DS_Store
Thumbs.db

# Editors
.vscode/
.idea/

# Logs
*.log

# Temp
tmp/
out/
""",
        ),
        (
            "README.md",
            """\
# <project-name>

## Purpose
Describe what this project does and why it exists.

## Usage
How to run it.

## Notes
Gotchas, assumptions, caveats.
""",
        ),
        (
            "AGENTS.md",
            """\
# AGENTS.md

Agent-facing instructions for **<project-name>**. This is the canonical source of
truth for coding agents (Claude Code, Copilot, Gemini CLI, Cline, etc.) —
CLAUDE.md, .github/copilot-instructions.md, and .clinerules redirect here, and
.gemini/settings.json points Gemini CLI at this file, so instructions are
maintained in one place.

## Notes for agents

- Keep changes minimal and scoped to the request.
- Update README.md if usage changes.
""",
        ),
    ],
    "project-ansible": [
        (
            ".gitignore",
            """\
# OS
.DS_Store
Thumbs.db

# Editors
.vscode/
.idea/

# Ansible
*.retry
.vault_pass
vault_pass.txt

# Logs
*.log
""",
        ),
        (
            "README.md",
            """\
# <project-name>

## Purpose
Describe what this Ansible project automates and why.

## Requirements

```bash
pip install ansible
ansible-galaxy install -r requirements.yml
```

## Inventory
Edit `inventory/hosts.yml` with your target hosts.

## Usage

```bash
ansible-playbook playbooks/site.yml --syntax-check
ansible-playbook playbooks/site.yml --check
ansible-playbook playbooks/site.yml
```

## Vault

```bash
ansible-vault create group_vars/all/vault.yml
ansible-vault edit   group_vars/all/vault.yml
```

## Notes
Gotchas, assumptions, caveats.
""",
        ),
        (
            "ansible.cfg",
            """\
[defaults]
inventory          = inventory/hosts.yml
roles_path         = roles
collections_paths  = ~/.ansible/collections
host_key_checking  = False
retry_files_enabled = False
stdout_callback    = yaml

[privilege_escalation]
become       = True
become_method = sudo
""",
        ),
        (
            "requirements.yml",
            """\
---
roles: []

collections:
  - name: ansible.posix
  - name: community.general
""",
        ),
        (
            "inventory/hosts.yml",
            """\
---
all:
  children:
    ungrouped:
      hosts: {}
""",
        ),
        (
            "group_vars/all.yml",
            """\
---
# Variables applied to all hosts
""",
        ),
        (
            "playbooks/site.yml",
            """\
---
- name: All hosts baseline
  hosts: all
  gather_facts: true
  roles: []
""",
        ),
        (
            "AGENTS.md",
            """\
# AGENTS.md

Agent-facing instructions for **<project-name>**. This is the canonical source of
truth for coding agents (Claude Code, Copilot, Gemini CLI, Cline, etc.) —
CLAUDE.md, .github/copilot-instructions.md, and .clinerules redirect here, and
.gemini/settings.json points Gemini CLI at this file, so instructions are
maintained in one place.

## Commands

- Syntax check: `ansible-playbook playbooks/site.yml --syntax-check`
- Dry run: `ansible-playbook playbooks/site.yml --check`
- Apply: `ansible-playbook playbooks/site.yml`

## Conventions

- Roles live in `roles/`, playbooks in `playbooks/`.
- Secrets go in `ansible-vault`-encrypted files, never plaintext.

## Notes for agents

- Never commit `.vault_pass` or decrypted secrets.
""",
        ),
    ],
    "project-docker": [
        (
            ".gitignore",
            """\
# OS
.DS_Store
Thumbs.db

# Editors
.vscode/
.idea/

# Docker
.env
*.env

# Logs
*.log

# Build artifacts
dist/
build/
""",
        ),
        (
            ".dockerignore",
            """\
.git
.gitignore
docs/
*.md
tests/
.vscode/
.idea/
*.log
__pycache__/
.venv/
*.pyc
""",
        ),
        (
            "README.md",
            """\
# <project-name>

## Purpose
Describe what this containerized project does and why it exists.

## Requirements
- Docker >= 24.x
- Docker Compose >= 2.x

## Usage

```bash
docker compose up --build
docker compose up -d
docker compose logs -f
docker compose down
```

## Environment Variables

```bash
cp .env.example .env
```

## Notes
Gotchas, assumptions, caveats.
""",
        ),
        (
            "Dockerfile",
            """\
# syntax=docker/dockerfile:1
FROM python:3.12-slim AS builder
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12-slim AS runtime
WORKDIR /app
COPY --from=builder /install /usr/local
COPY src/ ./src/
ENV PYTHONUNBUFFERED=1
CMD ["python3", "src/main.py"]
""",
        ),
        (
            "docker-compose.yml",
            """\
---
services:
  app:
    build:
      context: .
      dockerfile: Dockerfile
    image: <project-name>:latest
    container_name: <project-name>
    restart: unless-stopped
    env_file:
      - .env
    ports:
      - "8080:8080"
    volumes:
      - ./config:/app/config:ro
""",
        ),
        (
            ".env.example",
            """\
# Copy to .env and fill in real values
# NEVER commit .env to version control

APP_ENV=development
APP_PORT=8080
""",
        ),
        (
            "src/main.py",
            """\
\"\"\"Application entry point.\"\"\"


def main() -> None:
    print("Hello from <project-name>")


if __name__ == "__main__":
    main()
""",
        ),
        (
            "requirements.txt",
            """\
# Add project dependencies here
""",
        ),
        (
            "AGENTS.md",
            """\
# AGENTS.md

Agent-facing instructions for **<project-name>**. This is the canonical source of
truth for coding agents (Claude Code, Copilot, Gemini CLI, Cline, etc.) —
CLAUDE.md, .github/copilot-instructions.md, and .clinerules redirect here, and
.gemini/settings.json points Gemini CLI at this file, so instructions are
maintained in one place.

## Commands

- Build & run: `docker compose up --build`
- Logs: `docker compose logs -f`

## Conventions

- App code lives in `src/`; dependencies in `requirements.txt` (installed inside
  the container build, not a local venv).
- Real secrets go in `.env` (gitignored); `.env.example` documents the shape.

## Notes for agents

- Never commit `.env`.
""",
        ),
    ],
    "project-terraform": [
        (
            ".gitignore",
            """\
# Terraform state — never commit
*.tfstate
*.tfstate.*
*.tfstate.backup

# Terraform working directory
.terraform/
.terraform.lock.hcl

# Secrets
*.tfvars
!*.tfvars.example
override.tf
override.tf.json
*_override.tf
*_override.tf.json

# Crash logs
crash.log
crash.*.log

# OS
.DS_Store
Thumbs.db

# Editors
.vscode/
.idea/
""",
        ),
        (
            "README.md",
            """\
# <project-name>

## Purpose
Describe what infrastructure this Terraform project manages.

## Requirements
- Terraform >= 1.6

## Usage

```bash
terraform init
terraform plan  -var-file=environments/dev/terraform.tfvars
terraform apply -var-file=environments/dev/terraform.tfvars
```

## Notes
Gotchas, assumptions, caveats.
""",
        ),
        (
            "main.tf",
            """\
terraform {
  required_version = ">= 1.6"

  required_providers {
    # aws = {
    #   source  = "hashicorp/aws"
    #   version = "~> 5.0"
    # }
  }
}
""",
        ),
        (
            "variables.tf",
            """\
variable "environment" {
  description = "Deployment environment (dev, staging, prod)"
  type        = string
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of: dev, staging, prod"
  }
}

variable "project_name" {
  description = "Project name used for resource naming and tagging"
  type        = string
  default     = "<project-name>"
}
""",
        ),
        (
            "outputs.tf",
            """\
# output "example" {
#   description = "Example output"
#   value       = ""
# }
""",
        ),
        (
            "environments/dev/terraform.tfvars",
            'environment  = "dev"\nproject_name = "<project-name>"\n',
        ),
        (
            "environments/staging/terraform.tfvars",
            'environment  = "staging"\nproject_name = "<project-name>"\n',
        ),
        (
            "environments/prod/terraform.tfvars",
            'environment  = "prod"\nproject_name = "<project-name>"\n',
        ),
        (
            "environments/dev/terraform.tfvars.example",
            '# Copy to terraform.tfvars\nenvironment  = "dev"\nproject_name = "<project-name>"\n',
        ),
        (
            "AGENTS.md",
            """\
# AGENTS.md

Agent-facing instructions for **<project-name>**. This is the canonical source of
truth for coding agents (Claude Code, Copilot, Gemini CLI, Cline, etc.) —
CLAUDE.md, .github/copilot-instructions.md, and .clinerules redirect here, and
.gemini/settings.json points Gemini CLI at this file, so instructions are
maintained in one place.

## Commands

- Init: `terraform init`
- Plan: `terraform plan -var-file=environments/dev/terraform.tfvars`
- Apply: `terraform apply -var-file=environments/dev/terraform.tfvars`

## Conventions

- Reusable modules go in `modules/`; environment-specific vars in
  `environments/<env>/`.
- Never commit `*.tfstate` or `*.tfvars` (only `*.tfvars.example`).

## Notes for agents

- Always run `terraform plan` before `apply` and share the diff.
""",
        ),
    ],
}


ROOT_README = """\
# DevOps Workspace

> Regenerated by `init_workspace.py` on every run — edits here will be
> overwritten. Put workspace notes in `docs/` instead.

Primary development and documentation workspace.

## Structure

```
dev/
├── projects/       Git repositories and active work
├── docs/           Cross-project Markdown documentation
│   ├── runbooks/
│   ├── architecture/
│   ├── notes/
│   └── learning/
├── experiments/    Disposable or exploratory work
├── libraries/      Reference/documentation libraries, kept separate from projects/
└── templates/      Project scaffolding templates
```

## Creating a new project

```bash
python3 new_project.py --name my-project --type python
python3 new_project.py --name infra --type terraform --initial-commit
```

## Bringing an existing repo in

```bash
python3 new_project.py --clone git@github.com:org/repo.git
```

Clones straight into `projects/<name>` (name defaults to the URL's repo name), skipping templating. Don't use `--remote` for this — that's for setting `origin` on a freshly-scaffolded, empty repo.

## Agent instructions

Every scaffolded project ships with `AGENTS.md` (https://agents.md) as the single
source of truth for coding-agent instructions, plus small pointer files so
tool-specific readers find it automatically: `CLAUDE.md`,
`.github/copilot-instructions.md` and `.clinerules` (redirect stubs), and
`.gemini/settings.json` (tells Gemini CLI to read `AGENTS.md`). Edit `AGENTS.md`
only — the pointers never need to change.

## Available project types

| Type      | Description                                        |
| --------- | -------------------------------------------------- |
| python    | Python project with uv venv + pyproject.toml       |
| bash      | Shell scripting project                            |
| generic   | Language-agnostic starter                          |
| ansible   | Ansible automation (best-practice layout)          |
| docker    | Containerized application                          |
| terraform | Infrastructure as Code                             |

## Validating the workspace

```bash
python3 test_workspace.py
```
"""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Initialize a standardized DevOps development workspace.",
        epilog="Examples:\n  python3 init_workspace.py\n  python3 init_workspace.py --dry-run",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--workspace",
        metavar="PATH",
        help="Override workspace root (default: ~/devops/dev)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Show what would be created without making any changes",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    workspace = resolve_workspace_path(args.workspace)

    header("DevOps Workspace Initialization")
    info(f"  Workspace: {workspace}")
    if args.dry_run:
        info("  Mode:      DRY RUN — no changes will be made")

    repo_root = Path(__file__).parent.resolve()
    devops_root = workspace.parent

    header("Syncing toolkit files")
    info(f"  Source:  {repo_root}")
    info(f"  Target:  {devops_root}")
    sync_toolkit_files(repo_root, devops_root, dry_run=args.dry_run)

    header("Creating workspace directories")
    for d in get_workspace_dirs(workspace):
        ensure_dir(d, dry_run=args.dry_run)

    header("Seeding template files")
    for template_name, files in TEMPLATE_FILES.items():
        template_dir = workspace / "templates" / template_name
        info(f"  Template: {template_name}")
        for rel_path, content in files:
            dest = template_dir / rel_path
            ensure_file(dest, content, dry_run=args.dry_run)
        for rel_path, content in AGENT_REDIRECT_FILES:
            dest = template_dir / rel_path
            ensure_file(dest, content, dry_run=args.dry_run)

    header("Workspace README")
    sync_file(workspace / "README.md", ROOT_README, dry_run=args.dry_run)

    header("Environment check")
    if git_available():
        info("  [OK]  git found in PATH")
    else:
        warn("git not found in PATH. Install git before using new_project.py.")

    if uv_available():
        info("  [OK]  uv found in PATH")
    else:
        warn(
            "uv not found in PATH. Install uv: curl -LsSf https://astral.sh/uv/install.sh | sh"
        )

    import sys as _sys

    info(f"  [OK]  Python {_sys.version.split()[0]}")

    header("Done")
    info("  Workspace is ready.")
    info("  Run: python3 test_workspace.py   to validate")
    info("  Run: python3 new_project.py --help   to create a project")
    return 0


if __name__ == "__main__":
    sys.exit(main())
