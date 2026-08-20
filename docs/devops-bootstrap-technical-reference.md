# DevOps Workspace Bootstrap — Technical Reference

**Version:** 3.1 (toolkit self-sync Edition)  
**Replaces:** PowerShell scripts (`Initialize-DevWorkspace.ps1`, `New-DevProject.ps1`, `Test-DevWorkspace.ps1`)  
**Requirements:** Python 3.9+, Git, uv, Linux

---

## Overview

This toolkit creates and maintains a portable, standardized DevOps development workspace. It lives in a Git repository (`linux-devops-workspace`) cloned to any machine you work on. Re-running any script on an existing workspace is always safe — nothing is overwritten.

### Design principles

| Principle | Implementation |
| --- | --- |
| Idempotent | Every operation checks before acting — never overwrites |
| Zero runtime dependencies | Python stdlib only for the toolkit itself — no `pip install` required to run the scripts |
| Portable | Clone the repo and run — works on any Linux box with Python 3.9+ and uv |
| Deterministic | Same inputs always produce the same workspace |
| Modern Python | Python projects use `pyproject.toml` + `uv` — no `requirements.txt`, no manual venv creation |

---

## Prerequisites

### Git

```bash
sudo apt install git
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

### uv

`uv` is the Python package and environment manager used by all Python projects in this workspace. It replaces `pip`, `venv`, `pip-tools`, and `pyenv` in a single fast tool.

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
```

After install, restart your shell or run:

```bash
source ~/.local/bin/env
```

Verify:

```bash
uv --version
```

---

## File structure

```text
linux-devops-workspace/        ← Git repo root (clone this; source of truth)
├── README.md
├── init_workspace.py          ← workspace creator + toolkit sync
├── new_project.py             ← project scaffolder
├── test_workspace.py          ← read-only validator
├── list_projects.py           ← project listing and status
└── lib/
    ├── __init__.py
    └── workspace.py           ← shared library
```

The repo itself lives inside the workspace it manages, at
`~/devops/dev/projects/linux-devops-workspace/` — it's just another project
folder, git-cloned like any other. After `init_workspace.py` runs, the toolkit
scripts are additionally deployed to `~/devops/` (the parent of `dev/`):

```text
~/devops/                      ← toolkit deployed here by init_workspace.py
├── init_workspace.py
├── new_project.py
├── test_workspace.py
├── list_projects.py
└── lib/
    └── workspace.py
```

Scripts at `~/devops/` stay current automatically — each `init_workspace.py` run compares mtimes and overwrites stale copies. After a `git pull` in the repo, re-run `init_workspace.py` to propagate changes.

```text
~/devops/dev/
├── projects/                  ← one folder per Git repo / project
├── docs/
│   ├── runbooks/
│   ├── architecture/
│   ├── notes/
│   └── learning/
├── experiments/
└── templates/
    ├── project-python/
    ├── project-bash/
    ├── project-generic/
    ├── project-ansible/
    ├── project-docker/
    └── project-terraform/
```

---

## lib/workspace.py — shared library

All four scripts import from this module.

### Workspace path resolution

`resolve_workspace_path(override=None)` resolves the workspace root using this priority chain:

1. `override` argument (from `--workspace` CLI flag)
2. `DEVOPS_WORKSPACE` environment variable
3. `~/devops/dev` — default

```python
from lib.workspace import resolve_workspace_path

workspace = resolve_workspace_path()
# → /home/jjohnson/devops/dev

workspace = resolve_workspace_path("/custom/path")
# → /custom/path
```

### Idempotent filesystem helpers

```python
ensure_dir(path, dry_run=False)
# Creates directory (and parents) if it does not exist.
# Prints [Created] or [Exists] status. Never fails if already present.

ensure_file(path, content, dry_run=False)
# Writes file only if it does not exist.
# NEVER overwrites — idempotency is intentional.

copy_if_newer(src, dest, dry_run=False)
# Copies src → dest only if dest is missing or src has a newer mtime.
# Used by init_workspace.py to sync toolkit scripts to ~/devops/.
# Returns True if a copy was made.

copy_template(template_path, dest_path, dry_run=False)
# Copies all files from template dir to dest, skipping existing files.
# Preserves hidden files (.gitignore, .env.example, etc.)
```

### Toolkit registry

```python
TOOLKIT_FILES   # tuple of relative paths for the 5 scripts deployed to ~/devops/
                # ("init_workspace.py", "new_project.py", "test_workspace.py",
                #  "list_projects.py", "lib/workspace.py")
                # Imported by both init_workspace.py and test_workspace.py.
```

### Tool availability helpers

```python
git_available()   # → bool: is git in PATH?
uv_available()    # → bool: is uv in PATH?
```

### Git helpers

```python
git_identity_configured() # → bool: are user.name and user.email set?
git_init(path)            # runs git init if .git doesn't exist
git_set_remote(path, url) # adds or updates origin remote
git_initial_commit(path)  # git add -A && git commit -m "Initial commit"
```

### Color output

```python
info("message")   # cyan   — informational
ok("message")     # green  — success
skip("message")   # gray   — already exists, skipped
warn("message")   # yellow — non-fatal issue
error("message")  # red    — fatal error
header("text")    # bold cyan section header
```

Color is automatically disabled when stdout is not a terminal (redirected to a file or pipe).

---

## init_workspace.py

Creates the full workspace directory tree and seeds all template files.

### What it does

1. Resolves the workspace path
2. **Syncs toolkit scripts** from the repo to `workspace.parent/` (`~/devops/`) — installs missing files, overwrites stale copies (mtime-based)
3. Creates all workspace and template directories (idempotent)
4. Writes template seed files into `templates/project-*/`
5. Writes a root `README.md` into `dev/`
6. Reports git, uv, and Python availability

### Usage

```bash
python3 init_workspace.py
python3 init_workspace.py --workspace ~/custom/path
python3 init_workspace.py --dry-run
```

### Re-running safely

Running `init_workspace.py` on an existing workspace is safe. It will print `Exists:` for everything already in place and only create genuinely missing items.

---

## new_project.py

Scaffolds a new project from a template. For Python projects, automatically creates a `.venv` and installs the project in editable mode using `uv`.

### What new_project.py does

1. Validates the project name (warns if not kebab-case)
2. Checks the project directory doesn't already exist (unless `--force`)
3. Creates the project directory under `dev/projects/<name>/`
4. Copies the selected template (skipping existing files)
5. Replaces `<project-name>` placeholder in all text files
6. Runs `git init`, optionally sets remote, optionally creates initial commit
7. **Python projects only:** runs `uv venv` then `uv pip install -e .` automatically

### Python project venv behavior

When `--type python` is used, `new_project.py` automatically:

```bash
uv venv                  # creates .venv/ using uv
uv pip install -e .      # installs the project in editable mode from pyproject.toml
```

This means VS Code will find a fully working interpreter at `.venv/bin/python` immediately — no manual setup required.

To skip this (e.g. on a machine where you're only browsing the code):

```bash
python3 new_project.py --name my-tool --type python --no-uv
```

### Placeholder substitution

Every template file that contains the string `<project-name>` gets that string replaced with the real project name at creation time. This applies to `README.md`, `pyproject.toml`, `docker-compose.yml`, `variables.tf`, and any other text file in the template.

### Usage

```bash
# Minimal
python3 new_project.py --name my-tool --type python

# With git remote and initial commit
python3 new_project.py --name api-service --type docker \
  --remote https://github.com/djfiend/api-service.git \
  --initial-commit

# Skip git entirely
python3 new_project.py --name scratch --type generic --no-git

# Skip uv venv creation (Python projects only)
python3 new_project.py --name my-tool --type python --no-uv

# Add missing files to an existing project
python3 new_project.py --name existing-project --type python --force

# Preview without making changes
python3 new_project.py --name my-tool --type terraform --dry-run
```

### Project types

| Type | Template | Key files |
| --- | --- | --- |
| `python` | `project-python` | `.gitignore`, `pyproject.toml`, `src/__init__.py`, `tests/` |
| `bash` | `project-bash` | `scripts/main.sh`, `scripts/lib.sh` |
| `generic` | `project-generic` | `.gitignore`, `README.md` |
| `ansible` | `project-ansible` | `ansible.cfg`, `requirements.yml`, `inventory/hosts.yml`, `group_vars/all.yml`, `playbooks/site.yml` |
| `docker` | `project-docker` | `Dockerfile`, `docker-compose.yml`, `.env.example`, `.dockerignore` |
| `terraform` | `project-terraform` | `main.tf`, `variables.tf`, `outputs.tf`, `environments/{dev,staging,prod}/terraform.tfvars` |

---

## test_workspace.py

Read-only workspace validator. Makes no changes.

### What it checks

- **Toolkit files** at `~/devops/` — all 5 scripts from `TOOLKIT_FILES`; any missing file fails with `run: python3 init_workspace.py`
- Workspace root exists
- All standard directories (`projects/`, `docs/runbooks/`, etc.)
- All 6 template directories with their subdirectories
- All template seed files (`.gitignore`, `README.md`, `pyproject.toml` for Python, type-specific files)
- Git availability and identity configuration
- External tools: `git` (required), `python3` (required), `uv` (required), `code` (optional)
- Python version (warns below 3.9, fails below 3.8)

### Output

Each check prints one of:

```text
[OK]    Check passed
[WARN]  Non-fatal issue (workspace still usable)
[FAIL]  Missing item (run init_workspace.py to fix)
```

Final summary line:

```text
PASSED  (88 checks, 2 warning(s))
# or
FAILED  (3 failure(s), 1 warning(s) out of 88 checks)
```

### Usage

```bash
python3 test_workspace.py
python3 test_workspace.py --verbose      # show detail on passing checks too
python3 test_workspace.py --workspace /custom/path
```

Exit code is `0` on pass, `1` on any failure. Safe to use in CI or shell scripts:

```bash
python3 test_workspace.py && echo "Workspace OK"
```

---

## list_projects.py

Read-only project listing with status information. Makes no changes.

### What it shows

For each project in `dev/projects/`:

| Column | Description |
| --- | --- |
| Name | Project folder name |
| Type | Auto-detected from files present in the project |
| Branch / Status | Current git branch, `*` if dirty, `↑N ↓N` if ahead/behind remote |
| Last Commit | Relative time of most recent commit (e.g. `2 hours ago`) |
| Venv | Whether a `.venv/` directory exists in the project |

### Type detection

Project type is inferred from files present — no metadata file required. Detection order (most specific first):

| Detected as | Requires |
| --- | --- |
| `terraform` | `main.tf` + `variables.tf` |
| `ansible` | `ansible.cfg` + `playbooks/` |
| `docker` | `Dockerfile` + `docker-compose.yml` |
| `python` | `pyproject.toml` + `src/__init__.py` |
| `bash` | `scripts/main.sh` |
| `generic` | fallback if nothing above matches |

### Usage

```bash
# List all projects
python3 list_projects.py

# Filter by type
python3 list_projects.py --type python

# Show project path and remote URL
python3 list_projects.py --verbose

# Custom workspace
python3 list_projects.py --workspace /custom/path
```

### Summary line

```text
6 projects  —  2 python, 1 bash, 1 ansible, 1 docker, 1 terraform
6 with git    3 with venv    1 dirty
```

---

## Template reference

### project-python

```text
project-python/
├── .gitignore          Python + venv + editors (.vscode/ intentionally NOT excluded)
├── .vscode/
│   └── settings.json   VS Code interpreter path + format-on-save settings
├── README.md
├── pyproject.toml      PEP 517/518 project definition — replaces requirements.txt
├── src/
│   └── __init__.py
├── docs/
├── scripts/
└── tests/
    ├── __init__.py
    └── test_placeholder.py
```

**pyproject.toml structure:**

```toml
[project]
name = "my-project"
version = "0.1.0"
description = ""
requires-python = ">=3.9"
dependencies = []          # ← add runtime deps here

[build-system]
requires = ["hatchling"]
build-backend = "hatchling.build"

[project.optional-dependencies]
dev = [
    "pytest",              # ← add dev-only deps here
]

[tool.pytest.ini_options]
testpaths = ["tests"]
```

**Adding dependencies:**

```bash
# Runtime dependency
uv pip install requests
# Then add to pyproject.toml [project] dependencies = ["requests>=2.31"]

# Dev dependency (test tools, linters)
uv pip install pytest
# Add to [project.optional-dependencies] dev = ["pytest"]

# Install everything including dev deps
uv pip install -e ".[dev]"
```

**VS Code integration note:** `.vscode/settings.json` is committed to Git deliberately. It sets `python.defaultInterpreterPath` to `${workspaceFolder}/.venv/bin/python` so VS Code always picks the project-local virtual environment. The `.venv/` directory itself remains in `.gitignore` and is never committed.

### project-bash

```text
project-bash/
├── .gitignore
├── README.md
├── src/
├── docs/
├── scripts/
│   ├── main.sh         Entry point — set -euo pipefail, SCRIPT_DIR resolution
│   └── lib.sh          Shared logging functions (log_info, log_warn, etc.)
└── tests/
```

### project-generic

```text
project-generic/
├── .gitignore
├── README.md
├── src/
├── docs/
├── scripts/
└── tests/
```

### project-ansible

```text
project-ansible/
├── .gitignore          Excludes .vault_pass, *.retry
├── README.md
├── ansible.cfg         inventory path, stdout_callback=yaml, become=sudo
├── requirements.yml    ansible.posix + community.general pre-listed
├── roles/
├── inventory/
│   └── hosts.yml       Stub YAML inventory
├── group_vars/
│   └── all.yml
├── host_vars/
├── playbooks/
│   └── site.yml        Main entry point playbook
└── docs/
```

### project-docker

```text
project-docker/
├── .gitignore
├── .dockerignore       Excludes .git, docs, tests, __pycache__
├── README.md
├── Dockerfile          Multi-stage build (builder + runtime)
├── docker-compose.yml  App service, commented DB example
├── .env.example
├── requirements.txt    Docker images still use requirements.txt (pip inside container)
├── src/
│   └── main.py
├── docs/
├── scripts/
├── tests/
└── config/
```

> **Note:** Docker projects retain `requirements.txt` because the `pip install` runs *inside the container image build*, not in a local venv. `uv` is for local development environments.

### project-terraform

```text
project-terraform/
├── .gitignore          Excludes *.tfstate, .terraform/, *.tfvars (not examples)
├── README.md
├── main.tf             required_providers stubs for aws/azurerm/google
├── variables.tf        environment + project_name with validation
├── outputs.tf
├── modules/
├── environments/
│   ├── dev/
│   │   ├── terraform.tfvars
│   │   └── terraform.tfvars.example
│   ├── staging/
│   │   └── terraform.tfvars
│   └── prod/
│       └── terraform.tfvars
└── docs/
```

---

## Common operations

### First-time setup on a new machine

```bash
# Install prerequisites
sudo apt install git python3
curl -LsSf https://astral.sh/uv/install.sh | sh
source ~/.local/bin/env

# Clone the workspace toolkit into its home inside the workspace it manages
mkdir -p ~/devops/dev/projects
git clone https://github.com/djfiend/linux-devops-workspace.git ~/devops/dev/projects/linux-devops-workspace
cd ~/devops/dev/projects/linux-devops-workspace

# Initialize the workspace — also deploys scripts to ~/devops/
python3 init_workspace.py
python3 test_workspace.py

# After this point you can run scripts from ~/devops/ directly
# without needing to be in the repo directory
python3 ~/devops/init_workspace.py --dry-run
```

### Updating toolkit scripts after a git pull

```bash
cd ~/devops/dev/projects/linux-devops-workspace
git pull

# Propagate changes to ~/devops/
python3 init_workspace.py
```

### Create a Python project and push to GitHub

```bash
python3 new_project.py --name my-tool --type python \
  --remote https://github.com/djfiend/my-tool.git \
  --initial-commit

# uv venv and uv pip install -e . run automatically
# Open in VS Code — interpreter is already configured
code ~/devops/dev/projects/my-tool
git -C ~/devops/dev/projects/my-tool push -u origin main
```

### Add a dependency to a Python project

```bash
cd ~/devops/dev/projects/my-tool
source .venv/bin/activate

# Install and record in pyproject.toml manually
uv pip install requests

# Or install dev dependencies
uv pip install -e ".[dev]"
```

### Add a documentation project

```bash
python3 new_project.py --name exchange-runbooks --type generic --initial-commit
# Drop .md files into projects/exchange-runbooks/docs/
```

### Scaffold without git or uv

```bash
python3 new_project.py --name throwaway-test --type python --no-git --no-uv
```

### List all projects and their status

```bash
python3 list_projects.py
python3 list_projects.py --type python
python3 list_projects.py --verbose
```

### Override workspace path

```bash
# One-time
python3 new_project.py --name my-project --type python \
  --workspace /mnt/external/devops/dev

# Permanent (add to ~/.bashrc)
export DEVOPS_WORKSPACE=/mnt/external/devops/dev
```

---

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `[FAIL] Toolkit: <script>` in test output | Script not deployed to `~/devops/` | Run `python3 init_workspace.py` from the repo |
| `Template not found` | `init_workspace.py` hasn't been run | Run `python3 init_workspace.py` |
| `Project directory already exists` | Folder exists from previous run | Use `--force` to add missing files |
| `git commit failed` | git identity not configured | `git config --global user.name/email` |
| `[WARN] git identity not configured` | test_workspace warning | Configure git identity (non-fatal) |
| Scripts can't find `lib/workspace.py` | Running from wrong directory | `cd` to the repo root first |
| `[FAIL] Tool: uv` | uv not installed | `curl -LsSf https://astral.sh/uv/install.sh \| sh` |
| `uv venv failed` | uv installed but not in PATH for this shell | `source ~/.local/bin/env` or restart shell |
| `No module named pip` in VS Code | Python 3.14 doesn't bundle pip in venv | Run `uv venv` — uv handles this automatically |
| `no venv` in list_projects output | `.venv/` not created yet | `cd` into project and run `uv venv && uv pip install -e .` |
| Wrong Python interpreter in VS Code | `.vscode/settings.json` missing | Re-run `new_project.py --force` to restore template files |
| `[FAIL] project-python/pyproject.toml` | Old workspace seeded with requirements.txt | Delete old template file, re-run `init_workspace.py` |

---

## Extending the toolkit

### Adding a new template type

1. Add the type name to `VALID_TYPES` tuple in `lib/workspace.py`
2. Add directory list to `get_workspace_dirs()` in `init_workspace.py`
3. Add file content to `TEMPLATE_FILES` dict in `init_workspace.py`
4. Add subdirectory list to `TEMPLATE_SUBDIRS` in `test_workspace.py`
5. Add file list to `TEMPLATE_FILES` in `test_workspace.py`
6. Add README content to `README_TEMPLATES` in `new_project.py`
7. Add type detection signature to `_TYPE_SIGNATURES` in `list_projects.py`
8. Run `python3 init_workspace.py` to seed the new template
9. Run `python3 test_workspace.py` to verify

### Modifying an existing template

Template content lives in the `TEMPLATE_FILES` dictionary in `init_workspace.py`. Edit the string there, then run `init_workspace.py` — it only writes files that don't exist yet, so existing workspaces won't be affected unless you manually delete the template file first.

### Migrating an existing Python project from requirements.txt to pyproject.toml

If you have a Python project created before v3.0 that still uses `requirements.txt`:

```bash
cd ~/devops/dev/projects/my-old-project

# Create pyproject.toml (copy the template and edit)
cp ~/devops/dev/templates/project-python/pyproject.toml .
# Edit pyproject.toml: set name, add your dependencies

# Create the venv with uv
uv venv
source .venv/bin/activate
uv pip install -e .

# Optionally remove requirements.txt once migrated
rm requirements.txt
```

---

> **⚠️ Known gap:** This document does not yet cover `new_project.py --clone`,
> `list_projects.py --fetch`, the `git_clone()` helper, or the `AGENTS.md` /
> `AGENT_REDIRECT_FILES` agent-instruction system — all present in the current
> code and described in `CLAUDE.md`, but not yet written up here. Flagged
> 2026-08-19; needs a follow-up pass against current code before the version
> number above is trusted as fully current.
