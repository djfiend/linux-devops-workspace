# DevOps Workspace Bootstrap — Technical Reference

**Version:** 4.0 (Packaged Edition)  
**Replaces:** PowerShell scripts (`Initialize-DevWorkspace.ps1`, `New-DevProject.ps1`, `Test-DevWorkspace.ps1`)  
**Requirements:** Python 3.10+, Git, Bash, uv, Linux  
**Install:** `uv tool install git+ssh://git@github.com/djfiend/linux-devops-workspace@v4.0.1` (README § Install; upgrading from v3: `docs/migrating-to-v4.md`)

---

## Overview

This toolkit creates and maintains a portable, standardized DevOps development workspace, and ships `wt`, the git-worktree helper for multi-agent work. It is one Python package, `devops-workspace`, developed in the `linux-devops-workspace` repo and installed on each machine with `uv tool install` from a release tag. Re-running any command on an existing workspace is always safe — nothing is overwritten.

### Design principles

| Principle | Implementation |
| --- | --- |
| Idempotent | Every operation checks before acting — never overwrites |
| Zero runtime dependencies | Python stdlib only for the toolkit itself; installed as an isolated uv tool |
| Portable | `uv tool install` and run — any Linux box with Python 3.10+ and uv |
| Versioned | One package, released by annotated git tag; the gate checks the tag matches the package version |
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
linux-devops-workspace/              ← Git repo (source of truth)
├── pyproject.toml                   ← package metadata, console scripts, [tool.ruff]
├── src/devops_workspace/
│   ├── __init__.py                  ← __version__ (from installed metadata)
│   ├── workspace.py                 ← shared library
│   ├── cli/
│   │   ├── init_workspace.py        ← devops-init
│   │   ├── new_project.py           ← devops-new
│   │   ├── test_workspace.py        ← devops-test
│   │   └── list_projects.py         ← devops-list
│   └── wt/
│       ├── __init__.py              ← `wt` launcher (execs bash on wt.sh)
│       └── wt.sh                    ← the worktree tool
├── tests/wt/test_wt.sh              ← wt regression suite
├── scripts/check.sh                 ← the gate (also run in CI)
├── docs/
└── init_workspace.py, new_project.py, test_workspace.py, list_projects.py
                                     ← deprecated v3 shims (run the package from source; removed in v5)
```

Installed, the package lives in uv's tool directory (`uv tool dir`) and its five
console scripts are linked into `~/.local/bin` (`uv tool dir --bin`):
`devops-init`, `devops-new`, `devops-test`, `devops-list`, `wt`.

Up to v3.4 `init_workspace.py` copied the scripts into `~/devops/` (the parent of
`dev/`) on every run. v4 retires that: nothing is written to `~/devops/` itself, and
`devops-init` / `devops-test` report leftover copies (`LEGACY_TOOLKIT_FILES`)
without deleting them. See `docs/migrating-to-v4.md`.

```text
~/devops/dev/
├── projects/                  ← one folder per Git repo / project
├── docs/
│   ├── runbooks/
│   ├── architecture/
│   ├── notes/
│   └── learning/
├── experiments/
├── libraries/                  ← pulled-in documentation libraries, kept separate from projects/
└── templates/
    ├── project-python/
    ├── project-bash/
    ├── project-generic/
    ├── project-ansible/
    ├── project-docker/
    └── project-terraform/
```

---

## devops_workspace.workspace — shared library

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

copy_template(template_path, dest_path, dry_run=False)
# Copies all files from template dir to dest, skipping existing files.
# Preserves hidden files (.gitignore, .env.example, etc.)

sync_file(path, content, dry_run=False)
# Writes content to path, overwriting only if the on-disk content differs.
# Unlike ensure_file(), does NOT preserve user edits — for tool-generated,
# informational files (e.g. the workspace root README.md) that should track
# the source of truth on every devops-init run.
```

### Toolkit registry

```python
LEGACY_TOOLKIT_FILES        # the 5 files v3 copied into ~/devops/ ("init_workspace.py", …,
                            #  "lib/workspace.py") — v4 no longer writes them
legacy_toolkit_copies(root) # -> list of those still present under root (~/devops/);
                            # devops-init warns, devops-test reports them as warnings
```

### Tool availability helpers

```python
git_available()   # → bool: is git in PATH?
uv_available()    # → bool: is uv in PATH?
```

### Git helpers

```python
git_identity_configured(cwd=None) # → bool: can git resolve author + committer identity? (git var; env vars + all config scopes, as git commit does)
git_init(path)            # runs git init if .git doesn't exist
git_clone(url, dest)      # clones an existing repo into dest; inherits parent
                           # stdio (no output capture) so SSH/HTTPS auth prompts
                           # reach the terminal instead of hanging silently
git_set_remote(path, url) # adds or updates origin remote
git_initial_commit(path)  # git add -A && git commit -m "Initial commit"
```

### Agent instruction files

```python
AGENT_REDIRECT_FILES   # tuple of (relative_path, content) pointer files:
                        # CLAUDE.md, .github/copilot-instructions.md, .clinerules
                        # (redirect stubs) and .gemini/settings.json
                        # (context.fileName = ["AGENTS.md"]) — all lead to AGENTS.md
```

`AGENTS.md` (https://agents.md) is the vendor-neutral, canonical source of truth for
coding-agent instructions in every scaffolded project. It's the only file with
type-specific content — seeded per template type via `TEMPLATE_FILES` in
`devops-init`. `AGENT_REDIRECT_FILES` holds the identical small stub files
that point other tools' readers at it, so the content is maintained in one place.
Both `devops-init` (seeding templates) and `devops-new` (scaffolding
projects, and backfilling into `--force`d or pre-existing projects) import this
tuple. See [Agent instruction files](#agent-instruction-files-1) under
`devops-new` for how backfilling works.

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

## devops-init (`cli/init_workspace.py`)

Creates the full workspace directory tree and seeds all template files.

### What it does

1. Resolves the workspace path
2. Prints the toolkit version and location; warns about stale v3 copies in `~/devops/` (never deletes them)
3. Creates all workspace and template directories (idempotent)
4. Writes template seed files into `templates/project-*/`, including each type's
   `AGENTS.md` and the shared `AGENT_REDIRECT_FILES` (`CLAUDE.md`,
   `.github/copilot-instructions.md`, `.clinerules`, `.gemini/settings.json`)
5. Syncs the root `README.md` into `dev/` — installs it if missing, overwrites it if its content has drifted from the current `ROOT_README` template (content-based, via `sync_file()`)
6. Reports git, uv, and Python availability

### Usage

```bash
devops-init
devops-init --workspace ~/custom/path
devops-init --dry-run
```

### Re-running safely

Running `devops-init` on an existing workspace is safe. It will print `Exists:` for everything already in place and only create genuinely missing items. The one exception is `dev/README.md`, which is regenerated (not user content — see step 5 above); don't hand-edit it, put workspace notes in `docs/` instead.

---

## devops-new (`cli/new_project.py`)

Scaffolds a new project from a template. For Python projects, automatically creates a `.venv` and installs the project in editable mode using `uv`.

### What devops-new does

With `--clone URL`, none of this applies — see
[Cloning an existing repo](#cloning-an-existing-repo---clone) below instead.

1. Validates the project name (warns if not kebab-case)
2. Checks the project directory doesn't already exist (unless `--force`)
3. Creates the project directory under `dev/projects/<name>/`
4. Copies the selected template (skipping existing files)
5. Ensures `AGENTS.md` and the `AGENT_REDIRECT_FILES` stubs are present — either
   copied from the template or, if the local template predates this file,
   synthesized from the in-script `AGENTS_TEMPLATES` fallback (see
   [Agent instruction files](#agent-instruction-files-1) below)
6. Replaces `<project-name>` placeholder in all text files
7. Runs `git init`, optionally sets remote, optionally creates initial commit
8. **Python projects only:** runs `uv venv` then `uv pip install -e .` automatically

### Python project venv behavior

When `--type python` is used, `devops-new` automatically:

```bash
uv venv                  # creates .venv/ using uv
uv pip install -e .      # installs the project in editable mode from pyproject.toml
```

This means VS Code will find a fully working interpreter at `.venv/bin/python` immediately — no manual setup required.

To skip this (e.g. on a machine where you're only browsing the code):

```bash
devops-new --name my-tool --type python --no-uv
```

### Placeholder substitution

Every template file that contains the string `<project-name>` gets that string replaced with the real project name at creation time. This applies to `README.md`, `pyproject.toml`, `docker-compose.yml`, `variables.tf`, and any other text file in the template.

### Cloning an existing repo (`--clone`)

```bash
devops-new --clone git@github.com:org/repo.git
devops-new --clone git@github.com:org/repo.git --name custom-name
```

`--clone` is a separate mode from template scaffolding, not an addition to it:

- `git clone`s straight into `projects/<name>` — `<name>` defaults to the repo
  name parsed from the URL (`_name_from_clone_url()`), or the value of `--name`
  if given
- Skips templating entirely: no `AGENTS.md`/redirect files, no `--type`, no
  `--initial-commit`, no `--remote`
- Fails if `projects/<name>` already exists (no `--force` equivalent for clone)
- `git_clone()` inherits the parent process's stdio instead of capturing it, so
  a private repo's SSH passphrase prompt or HTTPS credential-manager/browser
  login reaches the terminal instead of appearing to hang

Don't confuse this with `--remote URL`, which only sets `origin` on a
freshly-scaffolded, empty repo — running `--remote` against an existing repo's
history is not what it's for. `devops-list` picks up cloned projects
automatically via its normal file-signature type detection.

### Agent instruction files

Every scaffolded project (not `--clone`d ones) gets `AGENTS.md` as the
canonical source of truth for coding-agent instructions, plus the
`AGENT_REDIRECT_FILES` (`CLAUDE.md`, `.github/copilot-instructions.md`,
`.clinerules` redirect stubs, plus `.gemini/settings.json`, which sets Gemini
CLI's `context.fileName` to `AGENTS.md`) so tool-specific readers find it. Only `AGENTS.md`
carries type-specific content; the redirects are identical across all types.

`devops-new` ensures these files exist through two paths:

1. **Normal path:** `copy_template()` copies `AGENTS.md` and the redirect
   stubs straight from the local `templates/project-<type>/` directory, same
   as any other template file.
2. **Backfill path:** if the local template directory predates this feature
   (i.e. it's missing `AGENTS.md` because `devops-init` hasn't been
   re-run since upgrading), `devops-new` falls back to the in-script
   `AGENTS_TEMPLATES` dict to synthesize a minimal `AGENTS.md`, then writes the
   `AGENT_REDIRECT_FILES` stubs directly. This also applies when backfilling
   `--force`d runs against a project directory that pre-dates the feature.

The backfill `AGENTS_TEMPLATES` content is intentionally lighter than the
seeded template version (same relationship as `README_TEMPLATES` vs. the
`README.md` in `TEMPLATE_FILES`) — it exists to guarantee every project gets
*an* `AGENTS.md`, not to duplicate the full template content inline. Run
`devops-init` to update stale local templates so future
scaffolds get the richer, type-specific version instead of the fallback.

To support another agent tool, add one `(path, content)` tuple to
`AGENT_REDIRECT_FILES` in `workspace.py` — both scripts pick it up
automatically.

### Usage

```bash
# Minimal
devops-new --name my-tool --type python

# With git remote and initial commit
devops-new --name api-service --type docker \
  --remote https://github.com/djfiend/api-service.git \
  --initial-commit

# Skip git entirely
devops-new --name scratch --type generic --no-git

# Skip uv venv creation (Python projects only)
devops-new --name my-tool --type python --no-uv

# Add missing files to an existing project
devops-new --name existing-project --type python --force

# Preview without making changes
devops-new --name my-tool --type terraform --dry-run

# Bring an existing repo into the workspace instead of scaffolding
devops-new --clone git@github.com:org/repo.git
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

## devops-test (`cli/test_workspace.py`)

Read-only workspace validator. Makes no changes.

### What it checks

- **Toolkit** — the installed `devops-workspace` version; stale v3 copies in `~/devops/` are warnings
- Workspace root exists
- All standard directories (`projects/`, `docs/runbooks/`, etc.)
- All 6 template directories with their subdirectories (every type now includes
  `.github`, added for `.github/copilot-instructions.md`)
- All template seed files (`.gitignore`, `README.md`, `pyproject.toml` for Python, type-specific files) plus the agent instruction files from `AGENT_FILES` (`AGENTS.md`, `CLAUDE.md`, `.github/copilot-instructions.md`, `.gemini/settings.json`, `.clinerules`) for every template type
- Git availability and identity configuration
- External tools: `git` (required), `python3` (required), `uv` (required), `code` (optional)
- Python version (fails below 3.10)

### Output

Each check prints one of:

```text
[OK]    Check passed
[WARN]  Non-fatal issue (workspace still usable)
[FAIL]  Missing item (run devops-init to fix)
```

Final summary line:

```text
PASSED  (128 checks, 2 warning(s))
# or
FAILED  (3 failure(s), 1 warning(s) out of 128 checks)
```

(Exact count scales with the number of project types and files per template —
128 as of the six current types.)

### Usage

```bash
devops-test
devops-test --verbose      # show detail on passing checks too
devops-test --workspace /custom/path
```

Exit code is `0` on pass, `1` on any failure. Safe to use in CI or shell scripts:

```bash
devops-test && echo "Workspace OK"
```

---

## devops-list (`cli/list_projects.py`)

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
devops-list

# Filter by type
devops-list --type python

# Show project path and remote URL
devops-list --verbose

# Refresh ahead/behind counts from origin first (slower, needs network)
devops-list --fetch

# Custom workspace
devops-list --workspace /custom/path
```

`--fetch` runs `git fetch --quiet origin` in each project before computing the
`↑N ↓N` ahead/behind counts shown in the Branch/Status column. Without it,
ahead/behind status reflects whatever `origin/<branch>` was last fetched to
locally, which can be stale.

### Summary line

```text
6 projects  —  2 python, 1 bash, 1 ansible, 1 docker, 1 terraform
6 with git    3 with venv    1 dirty
```

---

## Template reference

Every template below also includes the same agent instruction file set, omitted
from the trees to avoid repeating it six times: a type-specific `AGENTS.md` plus
the identical `CLAUDE.md`, `.github/copilot-instructions.md` and `.clinerules`
redirect stubs and `.gemini/settings.json`. See [Agent instruction
files](#agent-instruction-files-1) under `devops-new` for how they're
seeded and backfilled.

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

# Install the toolkit (private repo: SSH key on GitHub, or HTTPS + gh auth setup-git)
uv tool install git+ssh://git@github.com/djfiend/linux-devops-workspace@v4.0.1
uv tool update-shell              # once, if ~/.local/bin is not on PATH

devops-init
devops-test
```

To work on the toolkit itself, clone it into the workspace and install it editable:

```bash
git clone git@github.com:djfiend/linux-devops-workspace.git ~/devops/dev/projects/linux-devops-workspace
uv tool install --force --editable ~/devops/dev/projects/linux-devops-workspace
```

### Upgrading the toolkit

```bash
uv tool install --force git+ssh://git@github.com/djfiend/linux-devops-workspace@vX.Y.Z
wt --version
devops-init                       # picks up new template files; never overwrites yours
```

### Create a Python project and push to GitHub

```bash
devops-new --name my-tool --type python \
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

### Bring an existing repo into the workspace

```bash
devops-new --clone git@github.com:org/repo.git
# or with a custom local name
devops-new --clone git@github.com:org/repo.git --name custom-name
```

No templating happens — the repo's own files (including any `AGENTS.md` it
already has) are left as-is.

### Add a documentation project

```bash
devops-new --name exchange-runbooks --type generic --initial-commit
# Drop .md files into projects/exchange-runbooks/docs/
```

### Scaffold without git or uv

```bash
devops-new --name throwaway-test --type python --no-git --no-uv
```

### List all projects and their status

```bash
devops-list
devops-list --type python
devops-list --verbose
```

### Override workspace path

```bash
# One-time
devops-new --name my-project --type python \
  --workspace /mnt/external/devops/dev

# Permanent (add to ~/.bashrc)
export DEVOPS_WORKSPACE=/mnt/external/devops/dev
```

---

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `[WARN] Stale v3 toolkit copy: …` | Files left in `~/devops/` by v3's self-sync | Remove them (`docs/migrating-to-v4.md` step 4) |
| `devops-init: command not found` | `~/.local/bin` not on `PATH`, or not installed | `uv tool update-shell` and open a new shell; `uv tool list` |
| `Template not found` | `devops-init` hasn't been run | Run `devops-init` |
| `Project directory already exists` | Folder exists from previous run | Use `--force` to add missing files |
| `git commit failed` | git identity not configured | `git config --global user.name/email` |
| `[WARN] git identity not configured` | test_workspace warning | Configure git identity (non-fatal) |
| `[WARN] Git identity not configured — skipping the initial commit` | `--initial-commit` with no resolvable identity | Configure git identity (config or `GIT_AUTHOR_*`/`GIT_COMMITTER_*`), then commit by hand |
| `note: <script>.py is deprecated` | Running a v3 root shim from the clone | Use the `devops-*` command |
| `wt rm` refuses: `worktree is locked ("Cowork session …")` | A session claimed the worktree | If that session is finished: `wt rm --unlock <type>/<description>` |
| `wt status` shows `UNREACHABLE(missing …) found here at .worktrees/<slug>` | Worktree registered under another environment's path (e.g. a Cowork VM mount) | Never `git worktree prune`; once its session is finished, `wt rm --unlock …` re-links and removes it |
| `[FAIL] Tool: uv` | uv not installed | `curl -LsSf https://astral.sh/uv/install.sh \| sh` |
| `uv venv failed` | uv installed but not in PATH for this shell | `source ~/.local/bin/env` or restart shell |
| `No module named pip` in VS Code | Python 3.14 doesn't bundle pip in venv | Run `uv venv` — uv handles this automatically |
| `no venv` in list_projects output | `.venv/` not created yet | `cd` into project and run `uv venv && uv pip install -e .` |
| Wrong Python interpreter in VS Code | `.vscode/settings.json` missing | Re-run `devops-new --force` to restore template files |
| `[FAIL] project-python/pyproject.toml` | Old workspace seeded with requirements.txt | Delete old template file, re-run `devops-init` |
| Scaffolded project's `AGENTS.md` looks thin/generic | Local template dir predates the agent-instructions feature, so `devops-new` used the `AGENTS_TEMPLATES` fallback instead of the seeded template | Run `devops-init` to seed the richer `AGENTS.md` into the template, then re-scaffold or hand-edit the project's copy |
| `[FAIL] project-<type>/AGENTS.md` or `.../CLAUDE.md` etc. | Template seeded before agent-instructions were added | Run `devops-init` — it only adds what's missing |

---

## Extending the toolkit

### Adding a new template type

Changes are required in 8 places across 5 files (paths under `src/devops_workspace/`):

1. `workspace.py` — add the type name to the `VALID_TYPES` tuple
2. `cli/init_workspace.py` — add the type's directories (including `.github`) to
   `get_workspace_dirs()`, and its files (including a type-specific
   `AGENTS.md`) to `TEMPLATE_FILES`
3. `cli/test_workspace.py` — add the type's subdirectories to `TEMPLATE_SUBDIRS`,
   and its files to `TEMPLATE_FILES` (the latter should include `AGENT_FILES`
   — done automatically if you append it the way the existing entries do)
4. `cli/new_project.py` — add README content to `README_TEMPLATES` and `AGENTS.md`
   fallback content to `AGENTS_TEMPLATES`
5. `cli/list_projects.py` — add a type-detection signature to `_TYPE_SIGNATURES`

Then:

6. Add the type to `PROJECT_TYPES` in `scripts/check.sh` and run the gate — its
   integration step seeds and scaffolds every type with the installed commands

Note that `AGENT_REDIRECT_FILES` (`CLAUDE.md`, `.github/copilot-instructions.md`,
`.clinerules`, `.gemini/settings.json`) needs no per-type change — it's identical across all
template types and both scripts already loop over it automatically.

### Modifying an existing template

Template content lives in the `TEMPLATE_FILES` dictionary in `cli/init_workspace.py`. Edit the string there, reinstall (or use an editable install), then run `devops-init` — it only writes files that don't exist yet, so existing workspaces won't be affected unless you manually delete the template file first.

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

Workspace model v4.0.1 — `wt rm` accepts any merged branch name with no worktree
(single-word ones such as `dev` too), so every `wt status` removal hint is a
command `rm` accepts; `wt doctor` checks the script of an interpreter-run gate
(`python3 scripts/x.py`); `wt rm` refuses an unmerged worktree *before* removing
anything (it used to remove the directory and keep the branch). Install/migration
docs use one command per block.

Workspace model v4.0 — the toolkit is a Python package (`devops-workspace`, src
layout, hatchling) installed with `uv tool install` from a release tag, with console
scripts `devops-init`, `devops-new`, `devops-test`, `devops-list` and `wt` (moved in
from the library, plus `wt doctor` and `wt rm --unlock`). The self-sync to
`~/devops/` is retired; root scripts remain as deprecated shims until v5. No change to
the workspace layout or templates.

Workspace model v3.4.1 — `--initial-commit` detects git identity the way `git
commit` does (`git var`), including `GIT_AUTHOR_*`/`GIT_COMMITTER_*`.

Workspace model v3.4 — the toolkit's minimum Python is 3.10 (3.9 reached end of
life in October 2025); `devops-test` fails below it. The repo gains its gate,
`scripts/check.sh`, also run in CI. No change to the workspace layout or templates.

Workspace model v3.3 — Gemini CLI is pointed at `AGENTS.md` with
`.gemini/settings.json` (`context.fileName`) instead of a `GEMINI.md` redirect stub.
Existing workspaces keep their old stub (never deleted; harmless) and gain the
settings file on the next `devops-init` run.

Workspace model v3.2 — adds `AGENTS.md` / `AGENT_REDIRECT_FILES` agent
instruction files (seeded by `devops-init`, backfilled by
`devops-new`), and documents `devops-new --clone`,
`devops-list --fetch`, and the `git_clone()` helper (all shipped in v3.1
but not previously written up here).
