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

### 1. Install v5 (current: v5.0.1)

```bash
uv tool install --reinstall git+ssh://git@github.com/djfiend/linux-devops-workspace@v5.0.1
```

```bash
wt --version
```

Expected: `wt (devops-workspace 5.0.1)`. `--reinstall` makes uv resolve the new
dependency (Copier) instead of reusing the v4 environment.

### 2. Validate the workspace

```bash
devops-init
```

```bash
devops-test
```

Expected: `PASSED`, with a **Scaffolding** section (`Copier 9.x`, `Templates: …
@ v1.1.1  reachable`) and one warning, `Unused: ~/devops/dev/templates`.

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
onto the templates, apply the layers with Copier from its main checkout, one at a
time, with a clean tree, and review every change (devops-templates README § Apply
it to a repo):

```bash
copier copy --vcs-ref v1.1.1 -d template=project -d project_type=<type> https://github.com/djfiend/devops-templates.git .
```

```bash
copier copy --vcs-ref v1.1.1 -d template=contract https://github.com/djfiend/devops-templates.git .
```

Existing files show as conflicts; Copier asks per file. Keep your own code and
docs; take the template's tooling (gate, CI, config) where it fits. Then run the
project's `scripts/check.sh` and `wt doctor`.

## Offline

Point devops-new at a local clone of devops-templates:

```bash
git clone https://github.com/djfiend/devops-templates.git ~/devops/dev/projects/devops-templates
```

```bash
export DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates
```

Pin a release with `DEVOPS_TEMPLATES_REF=v1.1.1`; without it a local clone renders
its `HEAD`.
