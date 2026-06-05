#!/usr/bin/env python3
"""
init_workspace.py
-----------------
Creates a standardized DevOps development workspace.

Safe to re-run on an existing workspace — nothing is overwritten.
Intended to live in ~/OneDrive_<account>/DevOps/ alongside the other
bootstrap scripts.

Usage:
    python3 init_workspace.py
    python3 init_workspace.py --workspace /custom/path
    python3 init_workspace.py --dry-run
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

# Allow running from the DevOps/ directory without installation
sys.path.insert(0, str(Path(__file__).parent))

from lib.workspace import (
    ensure_dir,
    ensure_file,
    error,
    header,
    info,
    resolve_workspace_path,
    warn,
    git_available,
)


# ---------------------------------------------------------------------------
# Workspace folder structure
# ---------------------------------------------------------------------------

def get_workspace_dirs(base: Path) -> list[Path]:
    """
    Return the full list of directories that make up the workspace.
    Order matters — parents before children.
    """
    return [
        base,
        base / "projects",
        base / "docs",
        base / "docs" / "runbooks",
        base / "docs" / "architecture",
        base / "docs" / "notes",
        base / "docs" / "learning",
        base / "experiments",
        base / "templates",
        # Templates are seeded here; new_project.py copies from these
        base / "templates" / "project-python",
        base / "templates" / "project-python" / ".vscode",
        base / "templates" / "project-python" / "src",
        base / "templates" / "project-python" / "docs",
        base / "templates" / "project-python" / "scripts",
        base / "templates" / "project-python" / "tests",
        base / "templates" / "project-bash",
        base / "templates" / "project-bash" / "src",
        base / "templates" / "project-bash" / "docs",
        base / "templates" / "project-bash" / "scripts",
        base / "templates" / "project-bash" / "tests",
        base / "templates" / "project-generic",
        base / "templates" / "project-generic" / "src",
        base / "templates" / "project-generic" / "docs",
        base / "templates" / "project-generic" / "scripts",
        base / "templates" / "project-generic" / "tests",
        base / "templates" / "project-ansible",
        base / "templates" / "project-ansible" / "roles",
        base / "templates" / "project-ansible" / "inventory",
        base / "templates" / "project-ansible" / "group_vars",
        base / "templates" / "project-ansible" / "host_vars",
        base / "templates" / "project-ansible" / "playbooks",
        base / "templates" / "project-ansible" / "docs",
        base / "templates" / "project-docker",
        base / "templates" / "project-docker" / "src",
        base / "templates" / "project-docker" / "docs",
        base / "templates" / "project-docker" / "scripts",
        base / "templates" / "project-docker" / "tests",
        base / "templates" / "project-docker" / "config",
        base / "templates" / "project-terraform",
        base / "templates" / "project-terraform" / "modules",
        base / "templates" / "project-terraform" / "environments",
        base / "templates" / "project-terraform" / "environments" / "dev",
        base / "templates" / "project-terraform" / "environments" / "staging",
        base / "templates" / "project-terraform" / "environments" / "prod",
        base / "templates" / "project-terraform" / "docs",
    ]


# ---------------------------------------------------------------------------
# Template seed files
# Each tuple is (relative_path_inside_template, file_content)
# ---------------------------------------------------------------------------

TEMPLATE_FILES: dict[str, list[tuple[str, str]]] = {

    "project-python": [
        (".gitignore", """\
# OS
.DS_Store
Thumbs.db

# Python
__pycache__/
*.py[cod]
*.pyo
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

# Logs
*.log
"""),
        (".vscode/settings.json", """\
{
    // Tell VS Code to use the project-local .venv interpreter.
    // This prevents VS Code from picking up a system or wrong Python
    // when multiple versions are installed.
    "python.defaultInterpreterPath": "${workspaceFolder}/.venv/bin/python",
    "python.terminal.activateEnvironment": true,
    "[python]": {
        "editor.formatOnSave": true,
        "editor.defaultFormatter": "ms-python.python"
    }
}
"""),
        ("README.md", """\
# <project-name>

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
"""),
        ("requirements.txt", """\
# Add project dependencies here
# Example:
# requests==2.31.0
"""),
        ("src/__init__.py", ""),
        ("tests/__init__.py", ""),
        ("tests/test_placeholder.py", """\
\"\"\"Placeholder test — replace with real tests.\"\"\"


def test_placeholder():
    assert True
"""),
    ],

    "project-bash": [
        (".gitignore", """\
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
"""),
        ("README.md", """\
# <project-name>

## Purpose
Describe what this project does and why it exists.

## Usage

```bash
bash scripts/main.sh
```

## Notes
Gotchas, assumptions, caveats.
"""),
        ("scripts/main.sh", """\
#!/usr/bin/env bash
# main.sh — entry point
# ---------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

echo "Project root: $PROJECT_ROOT"
"""),
        ("scripts/lib.sh", """\
#!/usr/bin/env bash
# lib.sh — shared functions
# ---------------------------------------------------------------------------

log_info()  { echo "[INFO]  $*"; }
log_ok()    { echo "[OK]    $*"; }
log_warn()  { echo "[WARN]  $*" >&2; }
log_error() { echo "[ERROR] $*" >&2; }
"""),
    ],

    "project-generic": [
        (".gitignore", """\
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
"""),
        ("README.md", """\
# <project-name>

## Purpose
Describe what this project does and why it exists.

## Usage
How to run it.

## Notes
Gotchas, assumptions, caveats.
"""),
    ],

    "project-ansible": [
        (".gitignore", """\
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
"""),
        ("README.md", """\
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
# Check syntax
ansible-playbook playbooks/site.yml --syntax-check

# Dry run
ansible-playbook playbooks/site.yml --check

# Apply
ansible-playbook playbooks/site.yml
```

## Vault
Secrets are stored in `group_vars/all/vault.yml`.

```bash
ansible-vault create group_vars/all/vault.yml
ansible-vault edit   group_vars/all/vault.yml
```

## Notes
Gotchas, assumptions, caveats.
"""),
        ("ansible.cfg", """\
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
"""),
        ("requirements.yml", """\
---
# Ansible Galaxy roles and collections
# Install with: ansible-galaxy install -r requirements.yml
roles: []

collections:
  - name: ansible.posix
  - name: community.general
"""),
        ("inventory/hosts.yml", """\
---
all:
  children:
    ungrouped:
      hosts:
        # Add your hosts here
        # example-host:
        #   ansible_host: 192.168.1.10
        #   ansible_user: ubuntu
"""),
        ("group_vars/all.yml", """\
---
# Variables applied to all hosts
# Sensitive values should go in group_vars/all/vault.yml (ansible-vault)
"""),
        ("playbooks/site.yml", """\
---
# site.yml — main entry point
# Run with: ansible-playbook playbooks/site.yml
- name: All hosts baseline
  hosts: all
  gather_facts: true
  roles: []
"""),
    ],

    "project-docker": [
        (".gitignore", """\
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
"""),
        (".dockerignore", """\
# Git
.git
.gitignore

# Docs
docs/
*.md

# Tests
tests/

# Editors
.vscode/
.idea/

# Logs
*.log

# Python (if applicable)
__pycache__/
.venv/
*.pyc
"""),
        ("README.md", """\
# <project-name>

## Purpose
Describe what this containerized project does and why it exists.

## Requirements
- Docker >= 24.x
- Docker Compose >= 2.x

## Usage

```bash
# Build and start
docker compose up --build

# Start in background
docker compose up -d

# View logs
docker compose logs -f

# Stop
docker compose down
```

## Environment Variables
Copy `.env.example` to `.env` and fill in values.

```bash
cp .env.example .env
```

## Notes
Gotchas, assumptions, caveats.
"""),
        ("Dockerfile", """\
# syntax=docker/dockerfile:1
# ---------------------------------------------------------------------------
# Stage 1: builder
# ---------------------------------------------------------------------------
FROM python:3.12-slim AS builder

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

# ---------------------------------------------------------------------------
# Stage 2: runtime
# ---------------------------------------------------------------------------
FROM python:3.12-slim AS runtime

WORKDIR /app

COPY --from=builder /install /usr/local
COPY src/ ./src/

ENV PYTHONUNBUFFERED=1

CMD ["python3", "src/main.py"]
"""),
        ("docker-compose.yml", """\
---
# docker-compose.yml
# https://docs.docker.com/compose/compose-file/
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

# Optional: add a database service below
# db:
#   image: postgres:16-alpine
#   environment:
#     POSTGRES_DB: appdb
#     POSTGRES_USER: appuser
#     POSTGRES_PASSWORD: ${DB_PASSWORD}
#   volumes:
#     - pgdata:/var/lib/postgresql/data
#
# volumes:
#   pgdata:
"""),
        (".env.example", """\
# Copy to .env and fill in real values
# NEVER commit .env to version control

APP_ENV=development
APP_PORT=8080
# DB_PASSWORD=changeme
"""),
        ("src/main.py", """\
\"\"\"Application entry point.\"\"\"


def main() -> None:
    print("Hello from <project-name>")


if __name__ == "__main__":
    main()
"""),
        ("requirements.txt", """\
# Add project dependencies here
"""),
    ],

    "project-terraform": [
        (".gitignore", """\
# Terraform state — never commit real state files
*.tfstate
*.tfstate.*
*.tfstate.backup

# Terraform working directory
.terraform/
.terraform.lock.hcl

# Secrets — never commit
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
"""),
        ("README.md", """\
# <project-name>

## Purpose
Describe what infrastructure this Terraform project manages.

## Requirements
- Terraform >= 1.6
- Appropriate cloud provider credentials configured

## Usage

```bash
# Initialize
terraform init

# Plan against dev
terraform plan -var-file=environments/dev/terraform.tfvars

# Apply to dev
terraform apply -var-file=environments/dev/terraform.tfvars

# Destroy dev
terraform destroy -var-file=environments/dev/terraform.tfvars
```

## State
State is stored remotely. See `backend.tf` for configuration.

## Notes
Gotchas, assumptions, caveats.
"""),
        ("main.tf", """\
# main.tf — root module entry point
# ---------------------------------------------------------------------------
terraform {
  required_version = ">= 1.6"

  required_providers {
    # Uncomment the provider you need:

    # aws = {
    #   source  = "hashicorp/aws"
    #   version = "~> 5.0"
    # }

    # azurerm = {
    #   source  = "hashicorp/azurerm"
    #   version = "~> 3.0"
    # }

    # google = {
    #   source  = "hashicorp/google"
    #   version = "~> 5.0"
    # }
  }

  # Uncomment and configure remote state backend:
  # backend "s3" {
  #   bucket = "your-tfstate-bucket"
  #   key    = "<project-name>/terraform.tfstate"
  #   region = "us-east-1"
  # }
}
"""),
        ("variables.tf", """\
# variables.tf — input variable declarations
# ---------------------------------------------------------------------------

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
"""),
        ("outputs.tf", """\
# outputs.tf — output value declarations
# ---------------------------------------------------------------------------
# Example:
# output "instance_ip" {
#   description = "Public IP of the instance"
#   value       = aws_instance.main.public_ip
# }
"""),
        ("environments/dev/terraform.tfvars", """\
environment  = "dev"
project_name = "<project-name>"
"""),
        ("environments/staging/terraform.tfvars", """\
environment  = "staging"
project_name = "<project-name>"
"""),
        ("environments/prod/terraform.tfvars", """\
environment  = "prod"
project_name = "<project-name>"
"""),
        ("environments/dev/terraform.tfvars.example", """\
# Copy to terraform.tfvars and fill in values
environment  = "dev"
project_name = "<project-name>"
"""),
    ],
}


# ---------------------------------------------------------------------------
# Root workspace README
# ---------------------------------------------------------------------------

ROOT_README = """\
# DevOps Workspace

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
└── templates/      Project scaffolding templates
```

## Creating a new project

```bash
python3 new_project.py --name my-project --type python
python3 new_project.py --name infra-baseline --type terraform --initial-commit
```

## Available project types

| Type        | Description                        |
| ----------- | ---------------------------------- |
| python      | Python project with venv layout    |
| bash        | Shell scripting project            |
| generic     | Language-agnostic starter          |
| ansible     | Ansible automation (best-practice layout) |
| docker      | Containerized application          |
| terraform   | Infrastructure as Code             |

## Validating the workspace

```bash
python3 test_workspace.py
```

## Notes

- One project per Git repository
- Markdown-first documentation
- Experiments are not production
"""


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Initialize a standardized DevOps development workspace.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  python3 init_workspace.py
  python3 init_workspace.py --workspace ~/MyWorkspace
  python3 init_workspace.py --dry-run
""",
    )
    parser.add_argument(
        "--workspace",
        metavar="PATH",
        help="Override workspace root path (default: auto-detected OneDrive or ~/DevOps/dev)",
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

    # 1. Create all directories
    header("Creating workspace directories")
    for d in get_workspace_dirs(workspace):
        ensure_dir(d, dry_run=args.dry_run)

    # 2. Seed template files
    header("Seeding template files")
    for template_name, files in TEMPLATE_FILES.items():
        template_dir = workspace / "templates" / template_name
        info(f"  Template: {template_name}")
        for rel_path, content in files:
            dest = template_dir / rel_path
            ensure_file(dest, content, dry_run=args.dry_run)

    # 3. Root README
    header("Workspace README")
    ensure_file(workspace / "README.md", ROOT_README, dry_run=args.dry_run)

    # 4. Git check (informational only — init_workspace doesn't init git)
    header("Environment check")
    if git_available():
        info("  [OK]  git found in PATH")
    else:
        warn("git not found in PATH. Install git before using new_project.py.")

    python_ver = sys.version.split()[0]
    info(f"  [OK]  Python {python_ver}")

    header("Done")
    info("  Workspace is ready.")
    info(f"  Run: python3 test_workspace.py   to validate")
    info(f"  Run: python3 new_project.py --help   to create a project")

    return 0


if __name__ == "__main__":
    sys.exit(main())
