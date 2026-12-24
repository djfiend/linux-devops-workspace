# DevOps Workspace Bootstrap

Bootstrap, scaffolding, and validation tooling for a portable DevOps development
workspace on Linux, plus `wt`, the git-worktree helper for multi-agent work.

Ships as one Python package, **`devops-workspace`**, installed with
[`uv tool`](https://docs.astral.sh/uv/concepts/tools/) from a tagged release. It
puts six commands on your `PATH`:

| Command | What it does |
| --- | --- |
| `devops-init` | Create or refresh the workspace under `~/devops/dev` (idempotent) |
| `devops-new` | Scaffold a project from [devops-templates](https://github.com/djfiend/devops-templates) (Copier), or `--clone` an existing repo in |
| `devops-update` | Bring a project's template layers up to a newer templates release (`copier update`) |
| `devops-test` | Read-only health check of the workspace (exit 1 on failure) |
| `devops-list` | List projects with git and venv status |
| `wt` | One worktree per task: `wt new`, `wt status`, `wt rm`, `wt doctor` |

Upgrading from v4? Follow [docs/migrating-to-v5.md](docs/migrating-to-v5.md).
From v3 (scripts copied into `~/devops/`)? Start with
[docs/migrating-to-v4.md](docs/migrating-to-v4.md). Release notes: [CHANGELOG.md](CHANGELOG.md).

Running it day to day — workflows, the gate, releases, troubleshooting:
[docs/operations.md](docs/operations.md). How this repo, devops-templates and the
library fit together: [docs/system-integration.md](docs/system-integration.md).

---

## Install

### Prerequisites

- Linux, Python 3.10+, Git, Bash
- [uv](https://docs.astral.sh/uv/): `curl -LsSf https://astral.sh/uv/install.sh | sh`
  (then restart the shell, or `source ~/.local/bin/env`)
- Network access to `github.com/djfiend/linux-devops-workspace` (public; no GitHub
  account or key needed)
- Network access to `github.com/djfiend/devops-templates` (public) when scaffolding,
  or a local clone of it (see [Templates](#templates))

### Install a release

```bash
uv tool install git+https://github.com/djfiend/linux-devops-workspace@v5.4.0
```

Once per machine, put `~/.local/bin` on `PATH` if it isn't already, then open a new
terminal:

```bash
uv tool update-shell
```

```bash
wt --version
```

Expected: `wt (devops-workspace 5.4.0)`.

uv builds the package in its own isolated environment; nothing is installed into
your system Python. Its one runtime dependency, [Copier](https://copier.readthedocs.io/)
(`>=9.4,<10`), is installed into that environment with it.

### Upgrade, pin, uninstall

Move to any tag — newer or older — with `--force` (replace `vX.Y.Z`):

```bash
uv tool install --force git+https://github.com/djfiend/linux-devops-workspace@vX.Y.Z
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
└── libraries/      ← Reference/documentation libraries, kept separate from projects/
```

Since v4 nothing is copied into `~/devops/` itself — the commands come from the
installed package. Since v5 there is no `templates/` directory either: projects are
rendered from devops-templates. A `templates/` left by v4 is unused; `devops-init`
and `devops-test` point it out, and you can delete it.

## Quick start (new machine)

```bash
# 1. Install (above), then:
devops-init                       # create the workspace
devops-test                       # validate it

# 2. Git identity, if not set yet (devops-new --initial-commit needs it)
git config --global user.name  "Your Name"
git config --global user.email "you@example.com"

# 3. First project
devops-new --name my-first-project --type python --owner "Your Name" --initial-commit
devops-list
cd ~/devops/dev/projects/my-first-project && scripts/check.sh && wt doctor
```

## Bringing an existing repo into the workspace

```bash
devops-new --clone git@github.com:org/repo.git
devops-new --clone git@github.com:org/repo.git --name custom-name
```

This clones straight into `projects/<name>` (name defaults to the repo name) and
skips templating — no `--type`, `--owner`, `--initial-commit`, or `--remote`. `devops-list`
picks it up via file-signature detection (scaffolded projects record their type in
`.copier-answers.project.yml`). Don't use `--remote URL` for this; that
flag only sets `origin` on a freshly scaffolded, empty repo.

Clone names must be a single directory name: absolute paths, separators, `.` and
`..`, empty names, and control characters are refused before any files are
created. Names such as `Legacy_App.v2` are supported without the scaffolding
kebab-case restriction. The resolved destination must stay directly inside
`projects/`; existing destinations, including dangling symlinks, are refused.

---

## Command reference

### `devops-init`

```bash
devops-init [--workspace PATH] [--dry-run]
```

Creates all workspace directories and refreshes the workspace `README.md`. Safe to
re-run — existing files are never overwritten. Reports stale v3 copies in
`~/devops/` and an unused v4 `templates/` directory (never deletes either).

### `devops-new`

```bash
devops-new --name NAME --type TYPE [options]
```

| Flag | Description |
| --- | --- |
| `--name NAME` | Project name, **kebab-case** (required; it becomes the package / image name). Optional with `--clone` |
| `--type TYPE` | Project type (see [Project types](#project-types)); default `generic` |
| `--description TEXT` | One sentence: what the project is (README, `AGENTS.md`, `pyproject.toml`) |
| `--owner NAME` | Who the project's agents answer to, named in the seeded `AGENTS.md`: whose messages carry authority, who merges, who approves cleanup. Default: the templates' own (`Josh`), so **set it if you are not Josh**. Needs templates v1.5.0+; warns if it was not recorded |
| `--clone URL` | Clone an existing repo into `projects/<name>` instead of scaffolding |
| `--templates-src URL\|PATH` | devops-templates source; default `$DEVOPS_TEMPLATES_SRC`, else GitHub |
| `--templates-ref REF` | Templates tag or ref; default `$DEVOPS_TEMPLATES_REF`, else this release's pin (`v1.5.0`); `HEAD` for a local source |
| `--no-git` | Skip all Git operations |
| `--no-uv` | Python projects: skip `uv lock` and `uv sync` |
| `--remote URL` | Set the Git remote `origin` (scaffolded projects only) |
| `--initial-commit` | Stage everything and create the initial commit in a new directory only (`chore: scaffold <type> project from devops-templates <ref>`). Existing directories are refused before rendering, even with `--force`. Uses the identity `git commit` would (config at any level, or `GIT_AUTHOR_*`/`GIT_COMMITTER_*`); skipped with a warning if there is none |
| `--force` | Allow an existing directory: add missing files only, never overwrite |
| `--dry-run` | Preview without making changes (Copier's pretend mode) |

What it does: render the `project` template for the type, then the `contract` layer,
with Copier (no Copier tasks run); `git init --initial-branch=main`; for python,
`uv lock` and `uv sync` (the project's gate needs a committed `uv.lock`); then the
optional initial commit.

### `devops-update`

```bash
devops-update [PATH] [--commit] [--dry-run] [--vcs-ref REF] [--only TEMPLATE]
```

Runs `copier update` for each template layer of a project — `project`, then
`contract` — to this toolkit's pinned templates release (`--vcs-ref` or
`DEVOPS_TEMPLATES_REF` to choose another; a layer already newer is left alone).
Managed files take the template's changes as a three-way merge; seeded files
(README, `AGENTS.md`, the gate, CI, example code) are never touched. Conflicts are
written inline as `<<<<<<<` markers.

Copier only updates a clean tree, so the layers go one at a time:

- `devops-update` — updates the first layer that has changes and stops. Review
  `git diff`, run the gate, commit, and run it again for the next layer.
- `devops-update --commit` — commits each layer as `chore: update <template> layer
  to <ref>` and continues through all layers (stops on conflicts).
- `devops-update --dry-run` — shows what each layer would change; writes nothing.

In a contract repo, run it on a worktree, not the main checkout, which takes no
commits since contract v1.2: `wt new chore/update-templates`, then
`devops-update .worktrees/chore-update-templates --commit`, and open a pull request.
On the main checkout it refuses (except `--dry-run`; owner override
`REPO_ALLOW_MAIN_EDIT=1`). At the end it sets the local git config the contract
needs — `core.hooksPath=.githooks`, `merge.ff=false`, `pull.ff=only` — once the repo
has the contract's git hooks (devops-templates v1.3.0 or later). `devops-new` sets
the same config in a repo it creates, and `devops-new --clone` in a contract repo it clones.

### `devops-test`

```bash
devops-test [--workspace PATH] [--verbose]
```

Validates workspace directories, scaffolding (Copier importable and in the
supported range; the templates source and pinned ref reachable — a warning, not a
failure, when offline), git identity, the Python floor and required tools. Exits
`1` on any failure. Warns about stale v3 toolkit copies and an unused `templates/`.

### `devops-list`

```bash
devops-list [--type TYPE] [--verbose] [--fetch]
```

`--fetch` runs `git fetch origin` in each project first — slower and needs network,
but ahead/behind counts are current.

### `wt`

```bash
wt new <type>/<description> [--base <branch>]   # worktree + topic branch under .worktrees/
wt status [--strict] [--json] [--all | <scan-root>]  # what's in flight; --strict exits 1 if anything is flagged
wt path <type>/<description>                     # print a worktree's path
wt rm [--unlock] <type>/<description | slug>     # remove a clean worktree + its merged branch (or a merged branch by name)
wt doctor [--json] [<repo-path>]                 # check a repo against the multi-agent-ready contract
wt land [--check] [--json] <branch>              # integrate: handoff + ff checks, push, PR, wait for checks, merge commit, verify
wt locks [--clear] [--min-age <minutes>]         # git lock/temp files left behind; --clear moves them aside
wt --version
```

`wt` reads the repo's tracked `.wtconfig` (git-config syntax): `wt.base` (the
integration branch), `wt.gate` (the one verification command), `wt.staleDays`, and
`wt.mainEditAllow`. It never forces anything — `rm` uses `git branch -d` only, and a
locked worktree needs an explicit `--unlock`. A worktree registered under another
environment's path (a Cowork VM mount, say) is re-linked with `git worktree repair`
before removal. Rules: the [multi-agent ready contract](https://github.com/djfiend/devops-templates/blob/main/docs/multi-agent-ready-contract.md)
(djfiend/devops-templates); a repo adopts its files with the `contract` Copier template.

`wt land <branch>` is how a topic branch reaches the base (owner or integrator only;
it pushes and merges). It refuses, before anything leaves the machine, a branch
with nothing ahead of the base, without a valid handoff block in its commits
(all eight keys, no `<placeholder>`, `status: ready-for-integration`), with
commits after that block other than `chore` commits or merges of the base, or with
uncommitted changes in its worktree. Then it pushes (never forced), opens the pull
request or reuses the open one, waits for the required checks (`gh pr checks
--required`; `WT_LAND_INTERVAL`, `WT_LAND_TIMEOUT`, `WT_LAND_APPEAR` tune the
polling), merges with `gh pr merge --merge --match-head-commit <tip>`, fetches,
and verifies that the base's new merge commit has the tip as its second parent.
It fast-forwards the local base when the main checkout is clean and on it, and
never removes the branch or worktree (`wt rm` stays the owner's). `--check` runs
the local checks only, with no network. Needs `gh`, signed in.

`--json` (`status`, `doctor`, `land`) prints one JSON document on stdout, with a
`schema` field (`wt.status/1`, `wt.doctor/1`, `wt.land/1`); human messages stay on
stderr and exit codes don't change. A new key keeps the schema version; a renamed or
removed key bumps it.

An explicit `wt.base` must name an existing **local branch**. If it is missing,
`doctor` fails, `status` reports the configuration issue (`--strict` fails), and
`new` / `rm` refuse before creating, unlocking or removing anything. Tags and
commit expressions do not count as local branches; a same-named tag cannot
override the base branch's tip. `wt new --base <existing-local-branch>` remains
an explicit override. Unconfigured repositories retain the defaults:
`origin/HEAD`, then `main`, with the current branch as the legacy fallback if
the inferred local branch is absent. Multi-repository status scans continue
past invalid configurations and report the other repositories.

---

## Project types

Rendered from the devops-templates `project` template. Every type gets a README,
CHANGELOG, `.editorconfig`, `.gitignore`, a seeded `AGENTS.md` with the type's
commands, a real gate (`scripts/check.sh`, pinned tools; `--strict` in CI) and a
SHA-pinned CI workflow with Dependabot. Details: the
[templates README](https://github.com/djfiend/devops-templates#the-project-template).

| Type | What you get | Its gate (plus shellcheck, actionlint) |
| --- | --- | --- |
| `python` | uv + hatchling `src/<package>/` layout, console script, pytest, ruff | `uv lock --check`, ruff, pytest, `uv build` |
| `bash` | `scripts/main.sh` + `lib.sh`, bats tests | shfmt, bats |
| `generic` | Language-agnostic starter | — |
| `ansible` | `ansible.cfg`, inventory with `group_vars`, `playbooks/site.yml`, roles | yamllint, ansible-lint (production), syntax check |
| `docker` | Digest-pinned, non-root `Dockerfile`, `compose.yaml`, `src/main.py` | hadolint, `docker compose config`, ruff |
| `terraform` | `versions.tf`, root module, `environments/<env>/*.tfvars.example`, tflint | `terraform fmt`, `validate`, tflint |

## Templates

`devops-new` renders [djfiend/devops-templates](https://github.com/djfiend/devops-templates)
with Copier: the `project` template, then the `contract` layer (the
[multi-agent ready contract](https://github.com/djfiend/devops-templates/blob/main/docs/multi-agent-ready-contract.md):
`AGENTS.md`, `.wtconfig`, Claude Code rules and guard hook, Gemini redirect). Each
layer records its answers in `.copier-answers.<template>.yml` — commit them; that
is what `devops-update` reads.

Each toolkit release pins one templates release (`TEMPLATES_REF`, `v1.5.0` in
v5.4.0), and the toolkit's gate scaffolds every type from exactly that one.

Python names must also produce a valid import: hard keywords such as `class`
are refused before rendering (including previews). Use `class-app` instead;
soft keywords such as `match`, `case` and `type` remain valid. Other project
types keep their existing naming rules. Existing invalid Python projects need
manual repair; upgrading the toolkit does not rename their packages.

Override the templates source or ref per run (`--templates-src`, `--templates-ref`)
or per shell:

```bash
export DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates
```

A local clone works offline, and with no ref given it renders the clone's `HEAD`,
uncommitted changes included — that is how to try an unreleased template change.

## Agent instructions

Every scaffolded project (not `--clone`d ones) gets [`AGENTS.md`](https://agents.md)
as the single source of truth for coding-agent instructions, with every section
`wt doctor` checks, plus pointer files so tool-specific readers find it: `CLAUDE.md`
(`@AGENTS.md` import), `.github/copilot-instructions.md`, `.clinerules`, and
`.gemini/settings.json` (Gemini CLI's `context.fileName`). Edit `AGENTS.md` only.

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
├── workspace.py                shared library (paths, fs and git helpers, templates pin)
├── scaffold.py                 Copier calls (copy the layers, find and update them)
├── cli/                        init_workspace, new_project, update_project, test_workspace, list_projects
└── wt/                         wt.sh (the tool) + the `wt` launcher
tests/wt/test_wt.sh             wt regression suite
scripts/check.sh                the gate
```

Changes pass one gate before merge — the same script locally and in CI:

```bash
scripts/check.sh                          # 11 steps; see AGENTS.md § Commands
scripts/check.sh --strict                 # a scaffold check skipped for a missing tool fails (CI)
PYTHON=python3.14 scripts/check.sh        # same, under another interpreter
```

With no network, after one online run has filled the uv cache (contract C5.4):

```bash
DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates scripts/check.sh --offline
```

Online, it needs `uv` and network access to GitHub and PyPI, used only to fetch
pinned inputs (contract C5.2). `--offline` sets `UV_OFFLINE=1`, renders the
templates from the `DEVOPS_TEMPLATES_SRC` clone at the pinned tag, reports the
GitHub default-source check as a SKIP, and can't be combined with `--strict`. It builds the wheel, installs it into a temp tool
directory, and runs the installed commands against a throwaway workspace in a temp
`HOME`, so your real `~/devops` is never touched: every project type is scaffolded,
checked with `wt doctor`, and must pass its own gate. Locally, scaffold checks whose
tool is missing (bats, docker, terraform, tflint) are skipped; CI installs them and
runs `--strict`. To move to a new templates release, bump `TEMPLATES_REF` in
`src/devops_workspace/workspace.py` — the gate then proves every type against it. Releases: bump `version` in `pyproject.toml`,
merge, tag `vX.Y.Z` on the merge commit (the gate fails if they disagree), push.

## Design goals

- **Deterministic** — same inputs always produce the same workspace
- **Idempotent** — safe to re-run; never overwrites existing files
- **Portable** — any Linux machine with Python 3.10+ and uv
- **One source of templates** — projects come from versioned devops-templates
  releases and stay updatable (`devops-update`); one runtime dependency (Copier),
  installed in the tool's isolated environment
- **Versioned** — one package, released by git tag, installed and upgraded with `uv tool`

## License and security

[MIT](LICENSE). To report a vulnerability, see [SECURITY.md](SECURITY.md).

---

Workspace model v5.0 — the toolkit is an installed package (`devops-workspace`) with
console scripts and `wt`; projects are rendered from devops-templates with Copier.
