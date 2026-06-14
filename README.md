# DevOps Workspace Bootstrap

Bootstrap, scaffolding, and validation tooling for a portable DevOps development workspace on Linux.

## Intended layout

```text
devops/
├── README.md
├── init_workspace.py      ← creates the workspace
├── new_project.py         ← scaffolds new projects
├── test_workspace.py      ← validates workspace health
├── list_projects.py       ← project listing and status
└── lib/
    └── workspace.py       ← shared library (internal)
```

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
└── templates/      ← Project scaffolding templates
```

---

## Quick start (new machine)

### Prerequisites

- Linux (any modern distro)
- Python 3.9+  (`python3 --version`)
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

---

## Script reference

### `init_workspace.py`

```bash
python3 init_workspace.py [--workspace PATH] [--dry-run]
```

### `new_project.py`

```bash
python3 new_project.py --name NAME --type TYPE [options]
```

| Flag | Description |
| --- | --- |
| `--name NAME` | Project name, kebab-case recommended |
| `--type TYPE` | Template type (see below) |
| `--no-git` | Skip all Git operations |
| `--remote URL` | Set the Git remote origin URL |
| `--initial-commit` | Stage everything and create an initial commit |
| `--force` | Allow running on an existing directory |
| `--dry-run` | Preview without making changes |

### `test_workspace.py`

```bash
python3 test_workspace.py [--workspace PATH] [--verbose]
```

### `list_projects.py`

```bash
python3 list_projects.py [--type TYPE] [--verbose]
```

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

## Design goals

- **Deterministic** — same inputs always produce the same workspace
- **Idempotent** — safe to re-run; never overwrites existing files
- **Portable** — works on any Linux machine with Python 3.9+
- **Zero dependencies** — stdlib only, no pip installs required

---

Workspace model v3.0 — Linux Edition (no cloud sync dependency)
