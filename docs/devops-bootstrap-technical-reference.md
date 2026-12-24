# DevOps Workspace Bootstrap — Technical Reference

**Version:** 5.0 (Copier templates)  
**Replaces:** PowerShell scripts (`Initialize-DevWorkspace.ps1`, `New-DevProject.ps1`, `Test-DevWorkspace.ps1`)  
**Requirements:** Python 3.10+, Git, Bash, uv, Linux  
**Install:** `uv tool install git+https://github.com/djfiend/linux-devops-workspace@v5.4.0` (README § Install; upgrading from v4: `docs/migrating-to-v5.md`; from v3: `docs/migrating-to-v4.md` first)

---

## Overview

This toolkit creates and maintains a portable, standardized DevOps development workspace, scaffolds projects from versioned [devops-templates](https://github.com/djfiend/devops-templates) releases with Copier, and ships `wt`, the git-worktree helper for multi-agent work. It is one Python package, `devops-workspace`, developed in the `linux-devops-workspace` repo and installed on each machine with `uv tool install` from a release tag. Re-running any command on an existing workspace is always safe — nothing is overwritten.

### Design principles

| Principle | Implementation |
| --- | --- |
| Idempotent | Every operation checks before acting — never overwrites |
| One template source | Projects are rendered from devops-templates (Copier), pinned per toolkit release and updatable with `devops-update`; Copier is the one runtime dependency, inside the isolated uv tool |
| Portable | `uv tool install` and run — any Linux box with Python 3.10+ and uv |
| Versioned | One package, released by annotated git tag; the gate checks the tag matches the package version |
| Deterministic | Same inputs always produce the same workspace |
| Modern Python | Python projects use `pyproject.toml` + `uv` (`uv.lock`, dependency groups) — no `requirements.txt`, no manual venv creation |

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
│   ├── workspace.py                 ← shared library (incl. the templates pin)
│   ├── scaffold.py                  ← Copier calls (lazy import)
│   ├── cli/
│   │   ├── init_workspace.py        ← devops-init
│   │   ├── new_project.py           ← devops-new
│   │   ├── update_project.py        ← devops-update
│   │   ├── test_workspace.py        ← devops-test
│   │   └── list_projects.py         ← devops-list
│   └── wt/
│       ├── __init__.py              ← `wt` launcher (execs bash on wt.sh)
│       └── wt.sh                    ← the worktree tool
├── tests/wt/test_wt.sh              ← wt regression suite
├── scripts/check.sh                 ← the gate (also run in CI)
├── docs/
└── CHANGELOG.md
```

Installed, the package lives in uv's tool directory (`uv tool dir`) and its six
console scripts are linked into `~/.local/bin` (`uv tool dir --bin`):
`devops-init`, `devops-new`, `devops-update`, `devops-test`, `devops-list`, `wt`.
The v3 root shims (`init_workspace.py` …) were removed in v5.0.0.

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
└── libraries/                  ← pulled-in documentation libraries, kept separate from projects/
```

Up to v4 the workspace also had `templates/project-<type>/`, seeded by
`devops-init`. Since v5 project files come from devops-templates; a leftover
`templates/` is unused and reported (never deleted) by `devops-init` and
`devops-test`.

---

## devops_workspace.workspace — shared library

Every `devops-*` command imports from this module.

### Workspace path resolution

`resolve_workspace_path(override=None)` resolves the workspace root using this priority chain:

1. `override` argument (from `--workspace` CLI flag)
2. `DEVOPS_WORKSPACE` environment variable
3. `~/devops/dev` — default

```python
from devops_workspace.workspace import resolve_workspace_path

workspace = resolve_workspace_path()
# → /home/<user>/devops/dev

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

### Project types and templates

```python
VALID_TYPES        # ("python", "bash", "generic", "ansible", "docker", "terraform") —
                   #  the project_type choices of devops-templates' `project` template
TEMPLATES_URL      # https://github.com/djfiend/devops-templates.git
TEMPLATES_REF      # "v1.5.0" — the templates release this toolkit release pins
                   #  (the gate scaffolds every type from exactly this one)
TEMPLATE_LAYERS    # ("project", "contract") — apply and update order
KEBAB_RE           # valid project names
resolve_templates(src=None, ref=None)
# -> (source, ref): argument, then DEVOPS_TEMPLATES_SRC / DEVOPS_TEMPLATES_REF, then the
#    pin. A local source with no ref resolves to "HEAD" (uncommitted changes included).
```

`devops_workspace.scaffold` wraps Copier (imported inside each function):

```python
copy_layers(dst, src, ref, project_type=..., data={...}, pretend=False)
# run_copy(project) then run_copy(contract): defaults=True, unsafe=False (no tasks),
# skip_if_exists=["*"] (never overwrite an existing file), quiet
find_layers(project)   # -> [Layer(template, answers_file, commit, src)] in update order
update_layer(project, layer, ref, pretend=False)   # run_update(..., overwrite=True)
copier_version(), copier_supported(v)   # the supported range: >=9.4,<10
```

### Git helpers

```python
git_identity_configured(cwd=None) # → bool: can git resolve author + committer identity? (git var; env vars + all config scopes, as git commit does)
git_init(path, branch="main")  # git init --initial-branch=main if .git doesn't exist
git_clone(url, dest)      # clones an existing repo into dest; inherits parent
                           # stdio (no output capture) so SSH/HTTPS auth prompts
                           # reach the terminal instead of hanging silently
git_set_remote(path, url) # adds or updates origin remote
git_initial_commit(path, message="Initial commit")  # git add -A && git commit -m <message>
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

## devops-init (`cli/init_workspace.py`)

Creates the workspace directory tree and the workspace README.

### What it does

1. Resolves the workspace path
2. Prints the toolkit version and location; warns about stale v3 copies in `~/devops/` (never deletes them)
3. Creates all workspace directories (idempotent)
4. Names the templates release `devops-new` renders; warns about an unused v4 `templates/` directory (never deletes it)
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

Scaffolds a new project with Copier from devops-templates: the `project` template
for the type, then the `contract` layer (multi-agent ready). For Python projects it
then runs `uv lock` and `uv sync`.

### What devops-new does

With `--clone URL`, none of this applies — see
[Cloning an existing repo](#cloning-an-existing-repo---clone) below instead.

1. Resolves the templates source and ref (`--templates-src`/`--templates-ref` →
   `DEVOPS_TEMPLATES_SRC`/`DEVOPS_TEMPLATES_REF` → GitHub @ `TEMPLATES_REF`; a local
   source defaults to its `HEAD`)
2. Validates the project name: **kebab-case or it stops** (the template derives the
   Python package and image names from it)
3. Checks the project directory doesn't already exist (unless `--force`).
   `--initial-commit` always requires a new directory when Git operations are
   enabled: an existing directory is refused before rendering, including with
   `--force` and in a dry run. This preserves existing files and the Git index.
4. Renders `project` (`project_type`, `repo_name`, `repo_description`, `owner`), then
   `contract`, with Copier — existing files are never overwritten, no Copier tasks
   run; `--dry-run` is Copier's pretend mode. The pinned template rejects hard
   Python keywords before rendering: `--type python --name class` exits 1 rather
   than generating invalid imports. Use `class-app` (import name `class_app`)
   instead. Soft keywords (`match`, `case`, `type`) and keyword names for other
   project types remain valid. Existing invalid Python projects need manual repair.
   `--owner NAME` answers the templates' `owner` question for both layers: who
   `AGENTS.md` says the agents answer to. For example, `--owner Dana` renders "Only
   Dana's messages … carry authority". Without it the templates' default (`Josh`)
   applies. A blank or multi-line name is refused before anything is written. If the
   contract layer's answers file does not end up holding the name (templates before
   v1.5.0 have no `owner` question; `--force` keeps an existing file), it warns.
5. Runs `git init --initial-branch=main`, optionally sets the remote
6. **Python projects only:** `uv lock` then `uv sync` (skipped with `--no-uv`)
7. Optionally creates the initial commit: `chore: scaffold <type> project from devops-templates <ref>`
   Staging or commit failures (including a rejecting hook) stop the command with
   exit code 1, without the `Done` / `Project ready` message. A staging failure
   prevents the commit attempt. Files and Git state, including the index, remain
   available for inspection. For example, after a hook rejects the commit, inspect
   `git status` and `git diff --cached` in the reported project directory, resolve
   the hook's reported issue, and retry `git commit` by hand. Re-running scaffolding
   with `--initial-commit` is refused because the project directory now exists.
   Missing Git identity still warns and skips the commit with exit code 0;
   `--dry-run` previews the operation and `--no-git` ignores `--initial-commit`.

Each layer writes its answers file (`.copier-answers.project.yml`,
`.copier-answers.contract.yml`); they are what `devops-update` reads, so commit them.

### Python project environment

When `--type python` is used, `devops-new` runs:

```bash
uv lock      # writes uv.lock — the project's gate runs `uv lock --check`
uv sync      # creates .venv/, installs the project (editable) and the dev group
```

VS Code finds the interpreter at `.venv/bin/python` (`.vscode/settings.json`). To skip
both (e.g. offline), use `--no-uv` and run them later; commit `uv.lock`.

### Templates source and offline use

Scaffolding reads devops-templates over the network. Offline — or to try an
unreleased template change — point at a local clone:

```bash
devops-new --name demo --type bash --templates-src ~/devops/dev/projects/devops-templates
```

With no `--templates-ref` a local clone renders its `HEAD`, uncommitted changes
included. If Copier fails (network, bad ref), `devops-new` prints the source and ref
and exits 1.

### Cloning an existing repo (`--clone`)

```bash
devops-new --clone git@github.com:org/repo.git
devops-new --clone git@github.com:org/repo.git --name custom-name
```

`--clone` is a separate mode from template scaffolding, not an addition to it:

- `git clone`s straight into `projects/<name>` — `<name>` defaults to the repo
  name parsed from the URL (`_name_from_clone_url()`), or the value of `--name`
  if given
- Skips templating entirely: no template layers, no `--type`, no
  `--initial-commit`, no `--remote`; no kebab-case restriction (for example,
  `Legacy_App.v2` is supported)
- Validates explicit and inferred names as single directory names: empty names,
  `.` / `..`, `/` / `\`, absolute paths, and control characters are refused before
  creating files. Standard URL and SCP-style Git sources are supported, including
  `git@host:repo.git`; use `--name` if a source does not yield a valid name
- Checks that the resolved destination is directly inside the resolved
  `projects/` directory, preventing a destination symlink from redirecting the
  clone outside it. Fails on existing destinations, including dangling symlinks
  (no `--force` equivalent for clone)
- `git_clone()` inherits the parent process's stdio instead of capturing it, so
  a private repo's SSH passphrase prompt or HTTPS credential-manager/browser
  login reaches the terminal instead of appearing to hang

Don't confuse this with `--remote URL`, which only sets `origin` on a
freshly-scaffolded, empty repo — running `--remote` against an existing repo's
history is not what it's for. `devops-list` picks up cloned projects
automatically via its file-signature type detection.

### Agent instruction files

Every scaffolded project (not `--clone`d ones) gets `AGENTS.md` — seeded by the
`project` template with the type's commands and every section `wt doctor` checks —
plus `.github/copilot-instructions.md` and `.clinerules` redirects; the `contract`
layer adds `CLAUDE.md` (`@AGENTS.md`), `.gemini/settings.json`, `.wtconfig`, and
the Claude Code rules and main-checkout guard hook. All of it is defined in
devops-templates.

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

# With a description (README, AGENTS.md, pyproject)
devops-new --name my-tool --type python --description "Rotates the backups."

# Name who the project's agents answer to (AGENTS.md); the default is Josh
devops-new --name my-tool --type python --owner Dana

# Skip uv lock / uv sync (Python projects only)
devops-new --name my-tool --type python --no-uv

# Add missing files to an existing project (never overwrites)
devops-new --name existing-project --type python --force

# Review the resulting diff and stage explicit paths yourself before committing.
# --force --initial-commit is refused when the directory already exists.

# Render from a local templates clone (its HEAD), or another release
devops-new --name demo --type bash --templates-src ~/devops/dev/projects/devops-templates
devops-new --name demo --type bash --templates-ref v1.5.0

# Preview without making changes
devops-new --name my-tool --type terraform --dry-run

# Bring an existing repo into the workspace instead of scaffolding
devops-new --clone git@github.com:org/repo.git
```

## devops-update (`cli/update_project.py`)

Runs `copier update` for each template layer of a project, in order `project`,
then `contract`, then any other `.copier-answers.*.yml`. Managed files take the
template's changes as a three-way merge (conflicts inline as `<<<<<<<` markers);
seeded files — README, `AGENTS.md`, the gate, CI, example code — are never touched.

- **Target:** `TEMPLATES_REF` for devops-templates layers (`--vcs-ref` or
  `DEVOPS_TEMPLATES_REF` to choose another), Copier's latest tag for other templates.
  A layer already at a newer release is skipped — never downgraded.
- **Clean tree:** Copier refuses to update a dirty tree, so `devops-update` refuses
  up front. Without `--commit` it stops after the first layer that changed (review,
  gate, commit, run again). With `--commit` it commits each layer as `chore: update
  <template> layer to <ref>` and continues; it won't commit over conflicts.
- `--dry-run` shows every layer's changes and writes nothing; `--only TEMPLATE`
  updates one layer.

```bash
devops-update                    # in the project
devops-update ~/devops/dev/projects/my-tool --commit
devops-update --dry-run --vcs-ref v1.5.0
```

---

## devops-test (`cli/test_workspace.py`)

Read-only workspace validator. Makes no changes.

### What it checks

- **Toolkit** — the installed `devops-workspace` version; stale v3 copies in `~/devops/` are warnings
- Workspace root exists
- All standard directories (`projects/`, `docs/runbooks/`, etc.)
- **Scaffolding** — Copier importable and in the supported range (`>=9.4,<10`); the
  templates source and ref reachable (`git ls-remote`; a warning when offline, with
  the `DEVOPS_TEMPLATES_SRC` hint); an unused v4 `templates/` directory is a warning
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
PASSED  (21 checks, 1 warning(s))
# or
FAILED  (2 failure(s), 1 warning(s) out of 21 checks)
```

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
| Type | From `.copier-answers.project.yml`, else detected from files |
| Branch / Status | Current git branch, `*` if dirty, `↑N ↓N` if ahead/behind remote |
| Last Commit | Relative time of most recent commit (e.g. `2 hours ago`) |
| Venv | Whether a `.venv/` directory exists in the project |

### Type detection

A scaffolded project records its type (`project_type`) in
`.copier-answers.project.yml`; that wins. Otherwise (cloned repos, pre-v5 projects)
the type is inferred from files present. Detection order (most specific first):

| Detected as | Requires |
| --- | --- |
| `terraform` | `main.tf` + `variables.tf` |
| `ansible` | `ansible.cfg` + `playbooks/` |
| `docker` | `Dockerfile` + `compose.yaml` or `docker-compose.yml` |
| `python` | `pyproject.toml` + `src/` |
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

## Project templates

Project contents are defined in [devops-templates](https://github.com/djfiend/devops-templates)
(`project/`, with shared partials in `includes/`); its README lists each type's
files, gate steps, and which files are seeded versus managed. In short:

| Type | What you get | Its gate (`scripts/check.sh`, plus shellcheck and actionlint) |
| --- | --- | --- |
| `python` | `pyproject.toml` (hatchling, dev group), `src/<package>/` with a console script, `tests/test_smoke.py`, `ruff.toml`, `.vscode/settings.json` | `uv lock --check`, ruff check + format, pytest, `uv build` |
| `bash` | `scripts/main.sh`, `scripts/lib.sh`, `tests/main.bats` | shfmt, bats |
| `generic` | the shared files only | — |
| `ansible` | `ansible.cfg`, `requirements.yml`, `inventory/hosts.yml` + `inventory/group_vars/all.yml`, `playbooks/site.yml`, `roles/`, `.ansible-lint`, `.yamllint` | yamllint, ansible-lint (production profile), `--syntax-check` |
| `docker` | `Dockerfile` (digest-pinned base, numeric non-root user), `compose.yaml`, `.dockerignore`, `.env.example`, `src/main.py`, `requirements.txt` | hadolint, `docker compose config`, ruff |
| `terraform` | `versions.tf`, `main.tf`, `variables.tf`, `outputs.tf`, `environments/<env>/terraform.tfvars.example`, `.tflint.hcl` | `terraform fmt`, `init -backend=false` + `validate`, tflint |

Every type also gets `README.md`, `CHANGELOG.md`, `AGENTS.md`, `.gitignore`,
`.editorconfig`, the agent redirects, `.github/dependabot.yml` and
`.github/workflows/check.yml` (runs `scripts/check.sh --strict`). A missing gate tool
is a SKIP locally and a failure under `--strict`.

---

## Common operations

### First-time setup on a new machine

```bash
# Install prerequisites
sudo apt install git python3
curl -LsSf https://astral.sh/uv/install.sh | sh
source ~/.local/bin/env

# Install the toolkit (public repo over HTTPS; no GitHub credentials needed)
uv tool install git+https://github.com/djfiend/linux-devops-workspace@v5.4.0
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
uv tool install --force git+https://github.com/djfiend/linux-devops-workspace@vX.Y.Z
wt --version
devops-init                       # refreshes the workspace README; never overwrites yours
```

Then bring existing projects up to the new toolkit's templates release, one at a
time, from each project with a clean tree:

```bash
devops-update --commit
```

### Create a Python project and push to GitHub

```bash
devops-new --name my-tool --type python \
  --remote https://github.com/djfiend/my-tool.git \
  --initial-commit

# uv lock and uv sync run automatically; uv.lock is in the initial commit
# Open in VS Code — interpreter is already configured
code ~/devops/dev/projects/my-tool
git -C ~/devops/dev/projects/my-tool push -u origin main
```

### Add a dependency to a Python project

```bash
cd ~/devops/dev/projects/my-tool

# Runtime dependency: added to [project] dependencies, uv.lock and .venv
uv add requests

# Dev dependency (test tools): added to [dependency-groups] dev
uv add --dev pytest-cov
```

Commit `pyproject.toml` and `uv.lock` together; the gate's `uv lock --check` fails
when they disagree.

### Bring an existing repo into the workspace

```bash
devops-new --clone git@github.com:org/repo.git
# or with a custom local name
devops-new --clone git@github.com:org/repo.git --name custom-name
```

No templating happens — the repo's own files (including any `AGENTS.md` it
already has) are left as-is. To give it the template layers later, apply them with
`copier copy` (devops-templates README § Apply it to a repo).

### Add a documentation project

```bash
devops-new --name exchange-runbooks --type generic --initial-commit
# Add .md files under projects/exchange-runbooks/docs/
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
| `Copier could not render the templates: …` | No network to GitHub, or a ref that doesn't exist | `--templates-src` / `DEVOPS_TEMPLATES_SRC` = a local devops-templates clone; check `--templates-ref` |
| `Project name '…' is not kebab-case` | Names become package and image names | Use e.g. `my-project` |
| `[WARN] Unused: …/templates` | v4 workspace templates, unused since v5 | Delete the directory when ready |
| `devops-update`: `uncommitted changes` | Copier only updates a clean tree | Commit or stash, then re-run |
| `<<<<<<<` markers after `devops-update` | Your edit and the template's change overlap in a managed file | Resolve, run the gate, commit |
| `Project directory already exists` | Folder exists from previous run | Use `--force` to add missing files (never overwrites) |
| `git add failed` / `git commit failed` (exit 1) | Git staging or commit error, such as an index lock or rejecting hook | Inspect Git's error, `git status` and `git diff --cached` in the preserved project; resolve the cause and stage/commit by hand |
| `[WARN] git identity not configured` | test_workspace warning | Configure git identity (non-fatal) |
| `[WARN] Git identity not configured — skipping the initial commit` | `--initial-commit` with no resolvable identity | Configure git identity (config or `GIT_AUTHOR_*`/`GIT_COMMITTER_*`), then commit by hand |
| `wt rm` refuses: `worktree is locked ("Cowork session …")` | A session claimed the worktree | If that session is finished: `wt rm --unlock <type>/<description>` |
| `base branch '<name>' does not exist locally` | Explicit `wt.base` names a missing local branch; tags or commit expressions do not satisfy it | Confirm the intended integration branch with the owner, then restore that local branch or correct the managed configuration through Copier. `doctor` and strict status fail; `new` / `rm` do not mutate state. `wt new --base <existing-local-branch>` is an explicit override for creation only |
| `wt status` shows `UNREACHABLE(missing …) found here at .worktrees/<slug>` | Worktree registered under another environment's path (e.g. a Cowork VM mount) | Never `git worktree prune`; once its session is finished, `wt rm --unlock …` re-links and removes it |
| `[FAIL] Tool: uv` | uv not installed | `curl -LsSf https://astral.sh/uv/install.sh \| sh` |
| `uv lock failed` / `uv sync failed` | uv not in PATH for this shell, or no network to PyPI | `source ~/.local/bin/env`; then `uv lock && uv sync` in the project |
| `No module named pip` in VS Code | Python 3.14 doesn't bundle pip in venv | Run `uv venv` — uv handles this automatically |
| `no venv` in list_projects output | `.venv/` not created yet | `cd` into the project and run `uv sync` |
| Wrong Python interpreter in VS Code | `.vscode/settings.json` missing | Re-run `devops-new --force` to restore missing template files |

---

## Extending the toolkit

### Adding a new project type

1. **devops-templates:** add the type to `project_type` in `copier.yml`, its files
   under `project/` (conditional path names), its commands and conventions under
   `includes/`, its gate steps in `project/scripts/check.sh.jinja` (and any binary in
   its CI workflow), and the render tests; release a new tag.
2. **Here:** add it to `VALID_TYPES` (`workspace.py`), `_TYPE_SIGNATURES`
   (`cli/list_projects.py`) and `PROJECT_TYPES` (`scripts/check.sh`); bump
   `TEMPLATES_REF`; install any binary its gate needs in `.github/workflows/check.yml`;
   run the gate — integration scaffolds it and the scaffold-gates step runs its own gate.

### Changing what projects contain

It is a devops-templates change: edit the template there, release a tag, then bump
`TEMPLATES_REF` here and run the gate. Existing projects take the change with
`devops-update` (managed files only).

### Migrating an existing Python project from requirements.txt to pyproject.toml

If you have a Python project created before v3.0 that still uses `requirements.txt`:

```bash
cd ~/devops/dev/projects/my-old-project

# Turn the requirements into a pyproject.toml (uv reads requirements files)
uv init --bare
uv add -r requirements.txt

# Create the venv and lock file
uv sync

# Optionally remove requirements.txt once migrated
git rm requirements.txt
```

For the full template (gate, CI, agent files), scaffold a fresh project with
`devops-new --type python` and move the code across, or apply the layers with
`copier copy` (devops-templates README).

---

Workspace model v5.4.0 — still pins devops-templates v1.5.0. New `devops-new
--owner NAME` answers its `owner` question for both layers, so projects can name
someone other than Josh in `AGENTS.md`. Release notes: `CHANGELOG.md`.

Workspace model v5.3.1 — pins devops-templates v1.5.0, which adds the `owner`
question (default `Josh`) that names who a repo's agents answer to in the seeded
`AGENTS.md`. No toolkit code changes besides the pin; `devops-new` renders with
the default. Release notes: `CHANGELOG.md`.

Workspace model v5.3.0 — pins devops-templates v1.4.0, whose contract layer adds
`Bash(wt land:*)` to the Claude Code ask rules. New `wt land` (handoff-block check,
fast-forward refusal, PR with a merge commit, merge verification) and `--json` for
`wt status`, `wt doctor` and `wt land`. Release notes: `CHANGELOG.md`.

Workspace model v5.2.0 — pins devops-templates v1.3.0 (contract v1.2): the
contract's git hooks refuse main-checkout commits for every tool, and scaffold CI
gains the `check` job a ruleset requires. `devops-new` and `devops-update` set
`core.hooksPath=.githooks`, `merge.ff=false` and `pull.ff=only`; `devops-update`
refuses the main checkout of a contract repo; `wt doctor` checks C10.3 and C2.5;
new `wt locks`. Release notes: `CHANGELOG.md`.

Workspace model v5.1.2 — pins devops-templates v1.2.2, whose scaffold CI pins
`astral-sh/setup-uv` v10.3.3 (the toolkit CI's pin) and whose gate now fails on
scaffold CI pin drift. No toolkit code changes besides the pin; rendered contract
files are unchanged. Release notes: `CHANGELOG.md`.

Workspace model v5.1.1 — pins devops-templates v1.2.1; includes the five audited
safety fixes for initial-commit scope and failure reporting, clone destination
containment, explicit `wt.base` validation and Python keyword project names.
Existing contract answers remain at v1.2.0 because rendered contract files did
not change in v1.2.1. Release notes: `CHANGELOG.md`.

Workspace model v5.1.0 — pins devops-templates v1.2.0 (contract v1.1: C5.2 allows
the network for pinned inputs only; new C5.4 offline mode), whose seeded gate has
`--offline`. The toolkit's gate gets `--offline` too (`UV_OFFLINE=1`, templates from
`DEVOPS_TEMPLATES_SRC` at the pin, the GitHub default-source check a SKIP).

Workspace model v5.0.1 — pins devops-templates v1.1.1, whose seeded `AGENTS.md`
states the guard-hook and CI boundaries accurately (library audit 2026-10-19);
the same wording fix in this repo's `AGENTS.md` and operations guide. No code change.

Workspace model v5.0 — projects are rendered with Copier from devops-templates
(`project` then `contract`, pinned `TEMPLATES_REF` v1.1.0); every type gets a real
gate and CI. New `devops-update`. Copier becomes the one runtime dependency. Removed:
the in-code templates, the workspace `templates/` tree, and the v3 root shims.
`git init` uses `--initial-branch=main`. See `docs/migrating-to-v5.md`.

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
