# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A bootstrapping toolkit (`linux-devops-workspace`) for creating and maintaining a portable DevOps development workspace on Linux. The repo itself is a Git-tracked collection of Python scripts; the workspace it creates lives separately under `~/devops/dev/` (or `$DEVOPS_WORKSPACE`).

## Commands

```bash
# Initialize (or re-initialize) the workspace — idempotent, safe to re-run
python3 init_workspace.py
python3 init_workspace.py --dry-run

# Validate the workspace (read-only, exits 1 on failure — usable in CI)
python3 test_workspace.py
python3 test_workspace.py --verbose

# Create a new project from a template
python3 new_project.py --name my-tool --type python
python3 new_project.py --name infra --type terraform --initial-commit
python3 new_project.py --name my-tool --type python --no-uv   # skip venv creation

# Bring an existing repo into the workspace (clones straight into projects/<name>)
python3 new_project.py --clone git@github.com:org/repo.git
python3 new_project.py --clone git@github.com:org/repo.git --name custom-name

# List projects with git/venv status
python3 list_projects.py
python3 list_projects.py --type python --verbose
python3 list_projects.py --fetch   # refresh ahead/behind counts from origin first
```

No build step and no test runner — `test_workspace.py` is the validation suite for the workspace layout, not a Python unit test file.

## Architecture

All four scripts (`init_workspace.py`, `new_project.py`, `test_workspace.py`, `list_projects.py`) import from `lib/workspace.py`. That module owns:

- **Path resolution**: `resolve_workspace_path()` — priority: `--workspace` arg → `$DEVOPS_WORKSPACE` → `~/devops/dev`
- **Idempotent filesystem helpers**: `ensure_dir()`, `ensure_file()`, `copy_template()` — never overwrite, always check first. `sync_file()` is the exception: it overwrites tool-generated/informational files (e.g. the workspace root `README.md`) whenever their content drifts from the source of truth, the same way `copy_if_newer()` keeps `TOOLKIT_FILES` current — both exist because those files aren't user content
- **Git helpers**: `git_init()`, `git_clone()`, `git_set_remote()`, `git_initial_commit()`, `git_identity_configured()`
- **Color output**: `info/ok/skip/warn/error/header()` — auto-disabled when stdout is not a tty
- **Template registry**: `VALID_TYPES` tuple — the single source of truth for which project types exist

### Template system

Templates live in `~/devops/dev/templates/project-<type>/` after `init_workspace.py` seeds them. Template file content is defined inline in `TEMPLATE_FILES` dict inside `init_workspace.py`. `new_project.py` calls `copy_template()` to copy from the template dir to `dev/projects/<name>/`, then replaces `<project-name>` placeholder strings in all copied text files.

**Python projects** get special treatment: `new_project.py` automatically runs `uv venv` and `uv pip install -e .` unless `--no-uv` is passed. Projects use `pyproject.toml` + `hatchling`, not `requirements.txt`. Docker projects retain `requirements.txt` because `pip` runs inside the container build, not in a local venv.

`new_project.py --clone URL` is a separate mode from template scaffolding: it `git clone`s an existing repo straight into `projects/<name>` and skips templating, `--type`, `--initial-commit`, and `--remote` entirely. Don't confuse it with `--remote URL`, which only sets `origin` on a freshly-scaffolded (empty) repo — running `--remote` against an existing repo's history is not what it's for.

### Agent instruction files

Every scaffolded project gets [AGENTS.md](https://agents.md) as the canonical source of truth for coding-agent instructions, plus redirect stubs so tool-specific readers find it: `CLAUDE.md` (uses Claude Code's `@AGENTS.md` import syntax), `.github/copilot-instructions.md`, `GEMINI.md`, and `.clinerules`. The redirect set lives in one place — `AGENT_REDIRECT_FILES` in `lib/workspace.py` — shared by both `init_workspace.py` (seeds them into templates) and `new_project.py` (backfills them into scaffolded/`--force`d projects even if the local template dir predates them). Only `AGENTS.md` itself carries type-specific content; the redirects are identical across all types. To support another tool, add one `(path, content)` tuple to `AGENT_REDIRECT_FILES`.

### Adding a new template type

Changes are required in 8 places across 4 files:
1. `lib/workspace.py` — add to `VALID_TYPES`
2. `init_workspace.py` — add dirs (including `.github`) to `get_workspace_dirs()` and files (including a type-specific `AGENTS.md`) to `TEMPLATE_FILES`
3. `test_workspace.py` — add to `TEMPLATE_SUBDIRS` and `TEMPLATE_FILES` (the latter should include `AGENT_FILES`)
4. `new_project.py` — add to `README_TEMPLATES`, `AGENTS_TEMPLATES`, and `_TYPE_SIGNATURES` in `list_projects.py`

Then run `init_workspace.py` to seed the new template and `test_workspace.py` to verify.

## Prerequisites

- Python 3.9+ (stdlib only — no pip installs needed to run these scripts)
- Git
- `uv` — used for Python project venvs: `curl -LsSf https://astral.sh/uv/install.sh | sh`

All scripts accept `--workspace PATH` to target a non-default workspace location.

## Docs live here, not in the personal library

`docs/devops-bootstrap-technical-reference.md` is this project's sole copy of
its own technical reference — it's the thing that ships when someone clones
the repo. The personal `library` repo (`library/docs/devops/`) only holds a
short pointer file linking back here; it is not a mirror. Don't recreate a
full copy in `library/` — edit this file only.
