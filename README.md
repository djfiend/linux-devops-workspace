# DevOps Workspace Bootstrap

Bootstrap, scaffolding, and validation tooling for a portable DevOps development workspace on Linux.

## Intended layout

```text
devops/
├── init_workspace.py      ← creates the workspace; syncs toolkit scripts here on every run
├── new_project.py         ← scaffolds new projects
├── test_workspace.py      ← validates workspace health
├── list_projects.py       ← project listing and status
└── lib/
    └── workspace.py       ← shared library (internal)
```

The scripts above are deployed automatically from the Git repo each time `init_workspace.py` runs — missing files are installed and stale copies are updated. Run `python3 init_workspace.py` after any `git pull` to propagate updates to `~/devops/`.

After initialization, your working area lives under `devops/dev/`:

```text
devops/dev/
├── projects/       ← Git repositories and active work
├── docs/           ← Cross-project Markdown documentation
│   ├── runbooks/
│   ├── architecture/
│   ├── notes/
│   └── learning/
├── experiments/    ← Disposable or exploratory work
├── libraries/      ← Reference/documentation libraries, kept separate from projects/
└── templates/      ← Project scaffolding templates
```

---

## Quick start (new machine)

### Prerequisites

- Linux (any modern distro)
- Python 3.10+  (`python3 --version`)
- Git  (`git --version`)

### Step 1 — Place the DevOps folder

Copy the `devops/` folder anywhere on the machine. The default workspace will be created at `~/devops/dev`. To use a different location set the `DEVOPS_WORKSPACE` environment variable or use `--workspace`.

### Step 2 — Make scripts executable

```bash
chmod +x init_workspace.py new_project.py test_workspace.py list_projects.py
```

### Step 3 — Initialize the workspace

```bash
python3 init_workspace.py
```

### Step 4 — Validate the setup

```bash
python3 test_workspace.py
```

### Step 5 — Configure git identity (if not already done)

```bash
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

### Step 6 — Create your first project

```bash
python3 new_project.py --name my-first-project --type python --initial-commit
```

### Optional — skip typing `python3` every time

Add an alias to `~/.bashrc` or `~/.zshrc` (adjust the path if your toolkit lives elsewhere):

```bash
alias newproj="python3 ~/devops/new_project.py"
alias projs="python3 ~/devops/list_projects.py"
alias wscheck="python3 ~/devops/test_workspace.py"
```

---

## Bringing an existing repo into the workspace

To pull an existing project into `projects/` instead of scaffolding a new one:

```bash
python3 new_project.py --clone git@github.com:org/repo.git
python3 new_project.py --clone git@github.com:org/repo.git --name custom-name
```

This clones straight into `projects/<name>` (name defaults to the repo name from the URL) and skips templating entirely — no `--type`, `--initial-commit`, or `--remote` needed. `list_projects.py` will pick it up automatically via file-signature detection.

Don't use `--remote URL` for this — that flag only sets `origin` on a freshly-scaffolded, empty repo.

---

## Agent instructions

Every scaffolded project (not `--clone`d ones) gets [`AGENTS.md`](https://agents.md)
as the single source of truth for coding-agent instructions, plus small pointer
files so tool-specific readers find it automatically: `CLAUDE.md` (Claude Code's
`@AGENTS.md` import syntax), `.github/copilot-instructions.md`, `.clinerules`, and
`.gemini/settings.json` (Gemini CLI's `context.fileName` setting, so Gemini reads
`AGENTS.md` itself). Edit `AGENTS.md` only — the pointers never need to change.

Workspaces created before v3.3 still have a `GEMINI.md` stub in their local
templates (`init_workspace.py` never overwrites or deletes files). It's harmless —
Gemini CLI no longer reads it once `.gemini/settings.json` is present — and you can
delete it from `templates/project-*/` and existing projects at your convenience.

If a project's `AGENTS.md` looks unusually thin, its local template predates this
feature; run `python3 init_workspace.py` to seed the full version, then re-scaffold
or hand-edit the project's copy.

---

## Script reference

### `init_workspace.py`

```bash
python3 init_workspace.py [--workspace PATH] [--dry-run]
```

Syncs toolkit scripts from the repo to `~/devops/`, creates all workspace directories, and seeds template files. Safe to re-run — nothing is overwritten, stale toolkit copies are updated.

### `new_project.py`

```bash
python3 new_project.py --name NAME --type TYPE [options]
```

| Flag | Description |
| --- | --- |
| `--name NAME` | Project name, kebab-case recommended. Optional with `--clone` (defaults to the repo name from the URL) |
| `--type TYPE` | Template type (see below) |
| `--clone URL` | Clone an existing repo into `projects/<name>` instead of scaffolding a template |
| `--no-git` | Skip all Git operations |
| `--remote URL` | Set the Git remote origin URL (scaffolded projects only, not `--clone`) |
| `--initial-commit` | Stage everything and create an initial commit |
| `--force` | Allow running on an existing directory |
| `--dry-run` | Preview without making changes |

### `test_workspace.py`

```bash
python3 test_workspace.py [--workspace PATH] [--verbose]
```

Validates toolkit files at `~/devops/`, workspace directories, template files, git identity, and required tools. Exits `1` on any failure and prints `run: python3 init_workspace.py` next to each missing item.

### `list_projects.py`

```bash
python3 list_projects.py [--type TYPE] [--verbose] [--fetch]
```

`--fetch` runs `git fetch origin` in each project before computing ahead/behind counts — slower and requires network, but avoids stale status.

---

## Project types

| Type | Description |
| --- | --- |
| `python` | Python project — venv-ready, pytest structure, VS Code settings |
| `bash` | Shell scripting project |
| `generic` | Language-agnostic starter |
| `ansible` | Ansible automation (full best-practice layout) |
| `docker` | Containerized application — Dockerfile + Compose |
| `terraform` | Infrastructure as Code — multi-environment layout |

---

## Workspace path

Scripts resolve the workspace root in this priority order:

1. `--workspace` CLI argument
2. `DEVOPS_WORKSPACE` environment variable
3. `~/devops/dev` (default)

To set a permanent custom path, add to `~/.bashrc` or `~/.zshrc`:

```bash
export DEVOPS_WORKSPACE=/path/to/your/workspace/dev
```

---

## Developing the toolkit

Changes to this repo pass one gate before merge — the same script locally and in CI:

```bash
scripts/check.sh                          # lint, format, shellcheck, actionlint, compile, hook tests, integration
PYTHON=python3.14 scripts/check.sh        # same, under another interpreter
```

It needs `uv` (the lint tools are pinned and run through `uvx`). The integration step
bootstraps a throwaway workspace in a temp `HOME`, so your real `~/devops` is never touched.
Details: [AGENTS.md § Commands](AGENTS.md).

---

## Design goals

- **Deterministic** — same inputs always produce the same workspace
- **Idempotent** — safe to re-run; never overwrites existing files
- **Portable** — works on any Linux machine with Python 3.10+
- **Zero dependencies** — stdlib only, no pip installs required
- **Self-updating** — `init_workspace.py` deploys and refreshes toolkit scripts to `~/devops/` on every run; `test_workspace.py` flags missing or undeployed scripts

---

Workspace model v3.1 — adds toolkit self-sync and toolkit file validation
