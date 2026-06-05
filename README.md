# DevOps Workspace Bootstrap — Linux Edition

Bootstrap, scaffolding, and validation tooling for a portable DevOps development workspace on Linux.

Designed to live in your OneDrive sync folder and be re-run safely on any machine.

---

## Intended layout

```text
OneDrive_you@domain.com/
└── DevOps/
    ├── README.md                  ← this file
    ├── init_workspace.py          ← creates the workspace
    ├── new_project.py             ← scaffolds new projects
    ├── test_workspace.py          ← validates workspace health
    └── lib/
        └── workspace.py           ← shared library (internal)
```

After initialization, your working area lives under `DevOps/dev/`:

```text
DevOps/dev/
├── projects/       ← Git repositories and active work
├── docs/           ← Cross-project Markdown documentation
│   ├── runbooks/
│   ├── architecture/
│   ├── notes/
│   └── learning/
├── experiments/    ← Disposable or exploratory work
└── templates/      ← Project scaffolding templates (managed by init_workspace.py)
```

---

## Quick start (new machine)

### Prerequisites

- Linux (any modern distro)
- Python 3.9+  (`python3 --version`)
- Git  (`git --version`)
- [abraunegg/onedrive](https://github.com/abraunegg/onedrive) synced and running (optional but recommended)

### Step 1 — Place the DevOps folder

Copy or sync the `DevOps/` folder into your OneDrive directory. If using abraunegg/onedrive the path will look like:

```text
~/OneDrive_you@domain.com/DevOps/
```

The scripts auto-detect this path. No configuration required.

### Step 2 — Make scripts executable

```bash
chmod +x init_workspace.py new_project.py test_workspace.py
```

### Step 3 — Initialize the workspace

```bash
python3 init_workspace.py
```

Creates all directories and seeds all templates under `DevOps/dev/`.

### Step 4 — Validate the setup

```bash
python3 test_workspace.py
```

All checks should pass. Warnings about VS Code or git identity are non-fatal.

### Step 5 — Configure git identity (if not already done)

```bash
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"
```

### Step 6 — Create your first project

```bash
python3 new_project.py --name my-first-project --type python --initial-commit
```

---

## Script reference

### `init_workspace.py`

Creates the full workspace directory tree and seeds all templates.  
Safe to re-run — never overwrites existing files.

```text
python3 init_workspace.py [--workspace PATH] [--dry-run]
```

| Flag | Description |
| --- | --- |
| `--workspace PATH` | Override the workspace root (default: auto-detected) |
| `--dry-run` | Show what would be created without making changes |

---

### `new_project.py`

Scaffolds a new project from a template.

```text
python3 new_project.py --name NAME --type TYPE [options]
```

| Flag | Description |
| --- | --- |
| `--name NAME` | Project name, kebab-case recommended (e.g. `my-project`) |
| `--type TYPE` | Template type (see table below) |
| `--workspace PATH` | Override workspace root |
| `--no-git` | Skip all Git operations |
| `--remote URL` | Set the Git remote origin URL |
| `--initial-commit` | Stage everything and create an initial commit |
| `--force` | Allow running on an existing directory (adds missing files only) |
| `--dry-run` | Show what would happen without making changes |

**Project types:**

| Type | Description |
| --- | --- |
| `python` | Python project — venv-ready, pytest structure |
| `bash` | Shell scripting project |
| `generic` | Language-agnostic starter |
| `ansible` | Ansible automation (full best-practice layout) |
| `docker` | Containerized application — Dockerfile + Compose |
| `terraform` | Infrastructure as Code — multi-environment layout |

---

### `test_workspace.py`

Read-only validation. Checks all directories, all template files, git, and tools.

```text
python3 test_workspace.py [--workspace PATH] [--verbose]
```

| Flag | Description |
| --- | --- |
| `--workspace PATH` | Override workspace root |
| `--verbose` | Show detail lines for passing checks |

---

## Workspace path detection

Scripts resolve the workspace root in this priority order:

1. `--workspace` CLI argument
2. `DEVOPS_WORKSPACE` environment variable
3. `~/OneDrive_*/DevOps/dev` (abraunegg/onedrive account folder)
4. `~/OneDrive/DevOps/dev` (abraunegg/onedrive personal)
5. `~/DevOps/dev` (fallback, no cloud sync)

To hardcode a path permanently:

```bash
export DEVOPS_WORKSPACE=~/my-custom-path/dev
```

Add that line to your `~/.bashrc` or `~/.zshrc`.

---

## Design goals

- **Deterministic** — same inputs always produce the same workspace
- **Idempotent** — safe to re-run; never overwrites existing files
- **Portable** — works on any Linux machine with Python 3.9+
- **Zero dependencies** — stdlib only, no pip installs required
- **OneDrive-safe** — works with abraunegg/onedrive sync layout

---

## Workspace model version

v2.0 — Linux Edition
