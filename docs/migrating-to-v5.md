# Migrating to v5 — projects from devops-templates (Copier)

**Applies to:** any machine running devops-workspace v4.x.
**Time:** ~10 minutes per machine. **Risk:** low — existing projects are not
touched; only how *new* projects are made changes.

## What changes

| | v4.x | v5.0 |
| --- | --- | --- |
| Where project files come from | `~/devops/dev/templates/project-<type>/`, seeded by `devops-init` from strings in the toolkit | [devops-templates](https://github.com/djfiend/devops-templates) releases, rendered with Copier (`project`, then `contract`) |
| What a new project gets | starter files + agent redirects | the same, brought up to standard, plus a real gate (`scripts/check.sh`), SHA-pinned CI, Dependabot, and the multi-agent contract layer (`.wtconfig`, Claude Code rules + guard hook) |
| Keeping projects current | not possible | `devops-update` (`copier update` per layer) |
| Runtime dependencies | none (stdlib only) | Copier (`>=9.4,<10`), installed with the tool |
| Network when scaffolding | none | GitHub (devops-templates), or a local clone via `DEVOPS_TEMPLATES_SRC` |
| Project names | non-kebab-case warned | non-kebab-case refused |
| New repo branch | `init.defaultBranch` (often `master`) | always `main` |
| Root `init_workspace.py`, `new_project.py`, `test_workspace.py`, `list_projects.py` | deprecated shims | removed — use the `devops-*` commands |

New flags on `devops-new`: `--description`, `--templates-src`, `--templates-ref`.
`--no-uv` now skips `uv lock` / `uv sync` (v4 ran `uv venv` + `uv pip install -e .`).

## Steps

Do these one at a time and check each result before moving on. Every code block
holds exactly one command.

### 1. Install v5 (current: v5.3.0)

```bash
uv tool install --reinstall git+ssh://git@github.com/djfiend/linux-devops-workspace@v5.3.0
```

```bash
wt --version
```

Expected: `wt (devops-workspace 5.3.0)`. `--reinstall` makes uv resolve the new
dependency (Copier) instead of reusing the v4 environment.

### 2. Validate the workspace

```bash
devops-init
```

```bash
devops-test
```

Expected: `PASSED`, with a **Scaffolding** section (`Copier 9.x`, `Templates: …
@ v1.4.0  reachable`) and one warning, `Unused: ~/devops/dev/templates`.

### 3. Remove the unused v4 templates

Nothing reads `~/devops/dev/templates/` any more, and the toolkit never deletes
it. Once you have checked you made no edits there that you want to keep:

```bash
rm -r ~/devops/dev/templates
```

### 4. Try a scaffold

```bash
devops-new --name v5-check --type python --initial-commit
```

```bash
cd ~/devops/dev/projects/v5-check
```

```bash
scripts/check.sh
```

```bash
wt doctor
```

Expected: `GATE PASSED — 7/7 steps` and `wt doctor: 0 failed`. Then remove the
scratch project (`rm -r ~/devops/dev/projects/v5-check`) or keep it.

## Existing projects

Projects scaffolded before v5 keep working exactly as they are. They have no
`.copier-answers.*.yml`, so `devops-update` has nothing to update. To bring one
onto the templates, adopt it on a topic branch in a worktree
(`wt new chore/adopt-devops-templates`), one layer per commit, each layer from a
clean tree, and review every change (devops-templates README § Apply it to a
repo). Run Copier from the worktree, with the repository's own name as
`repo_name`:

```bash
copier copy --vcs-ref v1.4.0 -d template=project -d project_type=<type> -d repo_name=<repo> https://github.com/djfiend/devops-templates.git .
```

```bash
copier copy --vcs-ref v1.4.0 -d template=contract -d repo_name=<repo> https://github.com/djfiend/devops-templates.git .
```

`repo_name` defaults to the destination folder's name. In a worktree that is the
branch slug (`chore-adopt-devops-templates`), which would end up in
`pyproject.toml`, `AGENTS.md`, `README.md` and the answers file.

Copier skips files the template seeds (README, AGENTS.md, the gate, CI, `src/`,
`tests/`, …) when they already exist, and asks about each existing file it
manages:

- **`pyproject.toml`** (python): answer **no** and merge it by hand. The
  template's version would replace your project metadata, dependencies and
  console scripts. Take what the gate needs from the rendered file: the
  `requires-python` floor (3.10), the `dev` dependency group with pytest, and
  the pytest settings. Then run `uv lock`; the gate requires a committed
  `uv.lock`.
- **`.vscode/settings.json`** (python): taking the template's version is
  usually right (ruff as formatter, pytest enabled). Answer no to keep yours.
- For everything else, keep your own code and docs and take the template's
  tooling (gate, CI, config) where it fits.

Instead of answering each prompt, you can run Copier with `--overwrite` from the
clean tree and review the result with `git diff`, restoring what you keep with
`git restore <path>`. Either way, check `pyproject.toml` before you commit.

In devops-templates v1.2.2 and earlier, the python layer adds `src/<package>/__main__.py`
and `tests/test_smoke.py` stubs that import `__version__` from the package's
`__init__.py`. An existing `__init__.py` is kept, so if it has no `__version__`,
pytest fails: add one, or delete both stubs.

Then run the project's `scripts/check.sh` in the worktree. `wt doctor` always
checks the main checkout, even when run from a worktree or given its path, and
requires that checkout to be on `main`. To check the adoption branch before it
merges, clone it and point the clone's `main` at the branch tip:

```bash
git clone --branch chore/adopt-devops-templates <repo-path> /tmp/adopt-check
```

```bash
git -C /tmp/adopt-check checkout -B main && wt doctor /tmp/adopt-check
```

Open a pull request; after it merges, run `wt doctor` in the main checkout.

## Offline

Point devops-new at a local clone of devops-templates:

```bash
git clone https://github.com/djfiend/devops-templates.git ~/devops/dev/projects/devops-templates
```

```bash
export DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates
```

Pin a release with `DEVOPS_TEMPLATES_REF=v1.4.0`; without it a local clone renders
its `HEAD`.
