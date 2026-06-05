# DevOps Workspace Bootstrap — Technical Reference

**Version:** 2.1 (Linux Edition)  
**Replaces:** PowerShell scripts (`Initialize-DevWorkspace.ps1`, `New-DevProject.ps1`, `Test-DevWorkspace.ps1`)  
**Requirements:** Python 3.9+, Git, Linux

---

## Overview

This toolkit creates and maintains a portable, standardized DevOps development workspace designed to live in an OneDrive-synced folder (via [abraunegg/onedrive](https://github.com/abraunegg/onedrive)) and be re-run safely on any Linux machine.

### Design principles

| Principle | Implementation |
| --- | --- |
| Idempotent | Every operation checks before acting — never overwrites |
| Zero dependencies | Python stdlib only — no `pip install` required |
| Portable | Self-contained in a single folder; works on any Linux box with Python 3.9+ |
| Deterministic | Same inputs always produce the same workspace |
| OneDrive-safe | Auto-detects abraunegg/onedrive path layout |

---

## File structure

```text
DevOps/                            ← lives inside your OneDrive sync folder
├── README.md
├── init_workspace.py              ← workspace creator
├── new_project.py                 ← project scaffolder
├── test_workspace.py              ← read-only validator
├── list_projects.py               ← project listing and status
└── lib/
    ├── __init__.py
    └── workspace.py               ← shared library
```

After `init_workspace.py` runs, the working area is created:

```text
DevOps/dev/
├── projects/                      ← one folder per Git repo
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

All four scripts import from this module. Understanding it helps with future modifications.

### Workspace path resolution

`resolve_workspace_path(override=None)` resolves the workspace root using this priority chain:

1. `override` argument (from `--workspace` CLI flag)
2. `DEVOPS_WORKSPACE` environment variable
3. `~/OneDrive_*/DevOps/dev` — glob match for abraunegg account folders
4. `~/OneDrive/DevOps/dev` — abraunegg personal account
5. `~/DevOps/dev` — fallback

```python
from lib.workspace import resolve_workspace_path

workspace = resolve_workspace_path()
# → /home/jjohnson/OneDrive_djfiend@djfiend.com/DevOps/dev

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

copy_template(template_path, dest_path, dry_run=False)
# Copies all files from template dir to dest, skipping existing files.
# Preserves hidden files (.gitignore, .env.example, etc.)
```

### Git helpers

```python
git_available()           # → bool: is git in PATH?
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
2. Creates all workspace and template directories (idempotent)
3. Writes template seed files into `templates/project-*/` — `.gitignore`, `README.md`, starter source files, etc.
4. Writes a root `README.md` into `dev/`
5. Reports git and Python availability

### Template content

Template files are embedded directly in `init_workspace.py` as Python strings in the `TEMPLATE_FILES` dictionary. This keeps the bootstrap toolkit self-contained — no external files need to be distributed.

When `init_workspace.py` runs, it writes these strings to disk under `templates/`. From that point, `new_project.py` copies from those on-disk files.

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

Scaffolds a new project from a template.

### What new_project.py does

1. Validates the project name (warns if not kebab-case)
2. Checks the project directory doesn't already exist (unless `--force`)
3. Creates the project directory under `dev/projects/<name>/`
4. Copies the selected template (skipping existing files)
5. Replaces `<project-name>` placeholder in all text files
6. Runs `git init`, optionally sets remote, optionally creates initial commit

### Placeholder substitution

Every template file that contains the string `<project-name>` gets that string replaced with the real project name at creation time. This applies to `README.md`, `docker-compose.yml`, `variables.tf`, and any other text file in the template.

### new_project.py Usage

```bash
# Minimal
python3 new_project.py --name my-tool --type python

# With git remote and initial commit
python3 new_project.py --name api-service --type docker \
  --remote https://github.com/org/api-service.git \
  --initial-commit

# Skip git entirely
python3 new_project.py --name scratch --type generic --no-git

# Add missing files to an existing project
python3 new_project.py --name existing-project --type python --force

# Preview without making changes
python3 new_project.py --name my-tool --type terraform --dry-run
```

### Project types

| Type | Template | Key files |
| --- | --- | --- |
| `python` | `project-python` | `.gitignore`, `requirements.txt`, `src/__init__.py`, `tests/` |
| `bash` | `project-bash` | `scripts/main.sh`, `scripts/lib.sh` |
| `generic` | `project-generic` | `.gitignore`, `README.md` |
| `ansible` | `project-ansible` | `ansible.cfg`, `requirements.yml`, `inventory/hosts.yml`, `group_vars/all.yml`, `playbooks/site.yml` |
| `docker` | `project-docker` | `Dockerfile`, `docker-compose.yml`, `.env.example`, `.dockerignore` |
| `terraform` | `project-terraform` | `main.tf`, `variables.tf`, `outputs.tf`, `environments/{dev,staging,prod}/terraform.tfvars` |

---

## test_workspace.py

Read-only workspace validator. Makes no changes.

### What it checks

- Workspace root exists
- All standard directories (`projects/`, `docs/runbooks/`, etc.)
- All 6 template directories with their subdirectories
- All template seed files (`.gitignore`, `README.md`, type-specific files)
- Git availability and identity configuration
- External tools (git, python3, VS Code)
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
PASSED  (86 checks, 2 warning(s))
# or
FAILED  (3 failure(s), 1 warning(s) out of 86 checks)
```

### test_workspace.py Usage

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
| `python` | `requirements.txt` + `src/__init__.py` |
| `bash` | `scripts/main.sh` |
| `generic` | fallback if nothing above matches |

### list_projects.py Usage

```bash
# List all projects
python3 list_projects.py

# Filter by type
python3 list_projects.py --type python
python3 list_projects.py --type terraform

# Show project path and remote URL
python3 list_projects.py --verbose

# Custom workspace
python3 list_projects.py --workspace /custom/path
```

### Summary line

The output always ends with a count breakdown:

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
├── requirements.txt
├── src/
│   └── __init__.py
├── docs/
├── scripts/
└── tests/
    ├── __init__.py
    └── test_placeholder.py
```

**VS Code integration note:** `.vscode/settings.json` is committed to Git deliberately. It sets `python.defaultInterpreterPath` to `${workspaceFolder}/.venv/bin/python` so VS Code always picks the project-local virtual environment, regardless of what other Python versions are installed on the system. The `.venv/` directory itself remains in `.gitignore` and is never committed.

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
├── requirements.txt
├── src/
│   └── main.py
├── docs/
├── scripts/
├── tests/
└── config/
```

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
cd ~/OneDrive_you@domain.com/DevOps
chmod +x init_workspace.py new_project.py test_workspace.py list_projects.py
python3 init_workspace.py
python3 test_workspace.py
```

### Create a Python project and push to GitHub

```bash
python3 new_project.py --name my-tool --type python \
  --remote https://github.com/yourname/my-tool.git \
  --initial-commit

cd ~/OneDrive_you@domain.com/DevOps/dev/projects/my-tool
git push -u origin master
```

### Add a documentation project

```bash
python3 new_project.py --name exchange-runbooks --type generic --initial-commit
# Drop .md files into projects/exchange-runbooks/docs/
```

### Scaffold without git

```bash
python3 new_project.py --name throwaway-test --type python --no-git
```

### List all projects and their status

```bash
# Quick overview
python3 list_projects.py

# Show only Python projects
python3 list_projects.py --type python

# Show paths and remotes
python3 list_projects.py --verbose
```

### Override workspace path

```bash
# One-time
python3 new_project.py --name my-project --type python \
  --workspace /mnt/external/DevOps/dev

# Permanent (add to ~/.bashrc)
export DEVOPS_WORKSPACE=/mnt/external/DevOps/dev
```

---

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `Template not found` | `init_workspace.py` hasn't been run | Run `python3 init_workspace.py` |
| `Project directory already exists` | Folder exists from previous run | Use `--force` to add missing files |
| `git commit failed` | git identity not configured | `git config --global user.name/email` |
| `[WARN] git identity not configured` | test_workspace warning | Configure git identity (non-fatal) |
| Scripts can't find `lib/workspace.py` | Running from wrong directory | `cd` to the `DevOps/` folder first |
| OneDrive path not detected | Non-standard sync path | Set `DEVOPS_WORKSPACE` env var |
| `no venv` in list_projects output | `.venv/` not created yet | Open project in VS Code — it will prompt to create the venv |
| Wrong Python interpreter in VS Code | `.vscode/settings.json` missing | Re-run `new_project.py --force` to add missing template files |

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
