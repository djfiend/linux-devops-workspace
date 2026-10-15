# DevOps Workspace Bootstrap

Bootstrap, scaffolding, and validation tooling for a portable DevOps development
workspace on Linux, plus `wt`, the git-worktree helper for multi-agent work.

Ships as one Python package, **`devops-workspace`**, installed with
[`uv tool`](https://docs.astral.sh/uv/concepts/tools/) from a tagged release. It
puts five commands on your `PATH`:

| Command | What it does |
| --- | --- |
| `devops-init` | Create or refresh the workspace under `~/devops/dev` (idempotent) |
| `devops-new` | Scaffold a project from a template, or `--clone` an existing repo in |
| `devops-test` | Read-only health check of the workspace (exit 1 on failure) |
| `devops-list` | List projects with git and venv status |
| `wt` | One worktree per task: `wt new`, `wt status`, `wt rm`, `wt doctor` |

Upgrading from v3 (scripts copied into `~/devops/`)? Follow
[docs/migrating-to-v4.md](docs/migrating-to-v4.md).

---

## Install

### Prerequisites

- Linux, Python 3.10+, Git, Bash
- [uv](https://docs.astral.sh/uv/): `curl -LsSf https://astral.sh/uv/install.sh | sh`
  (then restart the shell, or `source ~/.local/bin/env`)
- Read access to `github.com/djfiend/linux-devops-workspace` (private): an SSH key
  on GitHub, or HTTPS with a credential helper such as `gh auth setup-git`

### Install a release

```bash
uv tool install git+ssh://git@github.com/djfiend/linux-devops-workspace@v4.0.1
```

Once per machine, put `~/.local/bin` on `PATH` if it isn't already, then open a new
terminal:

```bash
uv tool update-shell
```

```bash
wt --version
```

Expected: `wt (devops-workspace 4.0.1)`.

uv builds the package in its own isolated environment; nothing is installed into
your system Python. The toolkit has no runtime dependencies.

### Upgrade, pin, uninstall

Move to any tag — newer or older — with `--force` (replace `vX.Y.Z`):

```bash
uv tool install --force git+ssh://git@github.com/djfiend/linux-devops-workspace@vX.Y.Z
```

See what's installed:

```bash
uv tool list
```

Remove it:

```bash
uv tool uninstall devops-workspace
```

Install by tag, not by branch: a tag is a release the gate has passed on
(`scripts/check.sh` checks that the tag matches the package version).

### Working on the toolkit itself

From a clone, install it editable so the commands run your working tree:

```bash
uv tool install --force --editable ~/devops/dev/projects/linux-devops-workspace
```

---

## Workspace layout

`devops-init` creates (default root `~/devops/dev`; see [Workspace path](#workspace-path)):

```text
~/devops/dev/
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

Since v4 nothing is copied into `~/devops/` itself — the commands come from the
installed package.

## Quick start (new machine)

```bash
# 1. Install (above), then:
devops-init                       # create the workspace
devops-test                       # validate it

# 2. Git identity, if not set yet (devops-new --initial-commit needs it)
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"

# 3. First project
devops-new --name my-first-project --type python --initial-commit
devops-list
```

## Bringing an existing repo into the workspace

```bash
devops-new --clone git@github.com:org/repo.git
devops-new --clone git@github.com:org/repo.git --name custom-name
```

This clones straight into `projects/<name>` (name defaults to the repo name) and
skips templating — no `--type`, `--initial-commit`, or `--remote`. `devops-list`
picks it up via file-signature detection. Don't use `--remote URL` for this; that
flag only sets `origin` on a freshly scaffolded, empty repo.

---

## Command reference

### `devops-init`

```bash
devops-init [--workspace PATH] [--dry-run]
```

Creates all workspace directories, seeds template files, and refreshes the
workspace `README.md`. Safe to re-run — existing files are never overwritten.
Reports stale v3 copies in `~/devops/` (never deletes them).

### `devops-new`

```bash
devops-new --name NAME --type TYPE [options]
```

| Flag | Description |
| --- | --- |
| `--name NAME` | Project name, kebab-case recommended. Optional with `--clone` |
| `--type TYPE` | Template type (see [Project types](#project-types)) |
| `--clone URL` | Clone an existing repo into `projects/<name>` instead of scaffolding |
| `--no-git` | Skip all Git operations |
| `--remote URL` | Set the Git remote `origin` (scaffolded projects only) |
| `--initial-commit` | Stage everything and create an initial commit. Uses the identity `git commit` would (config at any level, or `GIT_AUTHOR_*`/`GIT_COMMITTER_*`); skipped with a warning if there is none |
| `--force` | Allow running on an existing directory (adds missing files only) |
| `--dry-run` | Preview without making changes |

### `devops-test`

```bash
devops-test [--workspace PATH] [--verbose]
```

Validates workspace directories, template files, git identity, the Python floor
and required tools. Exits `1` on any failure. Warns about stale v3 toolkit copies.

### `devops-list`

```bash
devops-list [--type TYPE] [--verbose] [--fetch]
```

`--fetch` runs `git fetch origin` in each project first — slower and needs network,
but ahead/behind counts are current.

### `wt`

```bash
wt new <type>/<description> [--base <branch>]   # worktree + topic branch under .worktrees/
wt status [--strict] [--all | <scan-root>]       # what's in flight; --strict exits 1 if anything is flagged
wt path <type>/<description>                     # print a worktree's path
wt rm [--unlock] <type>/<description | slug>     # remove a clean worktree + its merged branch (or a merged branch by name)
wt doctor [<repo-path>]                          # check a repo against the multi-agent-ready contract
wt --version
```

`wt` reads the repo's tracked `.wtconfig` (git-config syntax): `wt.base` (the
integration branch), `wt.gate` (the one verification command), `wt.staleDays`, and
`wt.mainEditAllow`. It never forces anything — `rm` uses `git branch -d` only, and a
locked worktree needs an explicit `--unlock`. A worktree registered under another
environment's path (a Cowork VM mount, say) is re-linked with `git worktree repair`
before removal. Rules: the [multi-agent ready contract](https://github.com/djfiend/devops-templates/blob/main/docs/multi-agent-ready-contract.md)
(djfiend/devops-templates); a repo adopts its files with the `contract` Copier template.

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

## Agent instructions

Every scaffolded project (not `--clone`d ones) gets [`AGENTS.md`](https://agents.md)
as the single source of truth for coding-agent instructions, plus pointer files so
tool-specific readers find it: `CLAUDE.md` (`@AGENTS.md` import),
`.github/copilot-instructions.md`, `.clinerules`, and `.gemini/settings.json`
(Gemini CLI's `context.fileName`). Edit `AGENTS.md` only.

Workspaces created before v3.3 still have a `GEMINI.md` stub in their local
templates (`devops-init` never deletes files). It's harmless; delete it from
`templates/project-*/` and existing projects when convenient. If a project's
`AGENTS.md` looks thin, its local template predates the feature: run `devops-init`,
then re-scaffold or hand-edit.

## Workspace path

Resolved in this order:

1. `--workspace` CLI argument
2. `DEVOPS_WORKSPACE` environment variable
3. `~/devops/dev` (default)

```bash
export DEVOPS_WORKSPACE=/path/to/your/workspace/dev   # in ~/.bashrc or ~/.zshrc
```

---

## Developing the toolkit

```text
pyproject.toml                  package metadata, console scripts, [tool.ruff]
src/devops_workspace/
├── workspace.py                shared library (paths, idempotent fs helpers, git helpers)
├── cli/                        init_workspace, new_project, test_workspace, list_projects
└── wt/                         wt.sh (the tool) + the `wt` launcher
tests/wt/test_wt.sh             wt regression suite
scripts/check.sh                the gate
init_workspace.py …             deprecated v3 entry points (shims) — removed in v5
```

Changes pass one gate before merge — the same script locally and in CI:

```bash
scripts/check.sh                          # 10 steps; see AGENTS.md § Commands
PYTHON=python3.14 scripts/check.sh        # same, under another interpreter
```

It needs `uv`. It builds the wheel, installs it into a temp tool directory, and
runs the installed commands against a throwaway workspace in a temp `HOME`, so your
real `~/devops` is never touched. Releases: bump `version` in `pyproject.toml`,
merge, tag `vX.Y.Z` on the merge commit (the gate fails if they disagree), push.

## Design goals

- **Deterministic** — same inputs always produce the same workspace
- **Idempotent** — safe to re-run; never overwrites existing files
- **Portable** — any Linux machine with Python 3.10+ and uv
- **Zero runtime dependencies** — stdlib only; installed as an isolated uv tool
- **Versioned** — one package, released by git tag, installed and upgraded with `uv tool`

---

Workspace model v4.0 — the toolkit is an installed package (`devops-workspace`) with
console scripts and `wt`; the v3 self-sync to `~/devops/` is retired.
