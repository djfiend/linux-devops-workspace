# Changelog

Notable changes to devops-workspace, newest first. Versions are git tags
(`vX.Y.Z`) and follow [Semantic Versioning](https://semver.org/); the format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Releases before v5.0.0 are
summarised in `docs/devops-bootstrap-technical-reference.md` (version history).

## v5.0.1 — 2026-10-23

### Changed

- Pins devops-templates `v1.1.1` (`TEMPLATES_REF`). New projects get a seeded
  `AGENTS.md` that describes the guard hook and CI accurately: the hook blocks
  main-checkout edits and edits from one linked worktree into another, while a
  main-checkout session may edit linked worktrees; CI checks the gate, not scope,
  ownership, attribution, handoffs or approvals (library audit 2026-10-19).
  Existing projects keep their seeded `AGENTS.md`; `devops-update` moves only
  `_commit`.
- This repo's contract layer updated to `v1.1.1` (`_commit` only); its
  `AGENTS.md` and `docs/operations.md` carry the same wording fix.

## v5.0.0 — 2026-10-17

Adoption phase 6: project types become Copier templates in
[devops-templates](https://github.com/djfiend/devops-templates). **Upgrade:**
[docs/migrating-to-v5.md](docs/migrating-to-v5.md).

### Added

- `devops-new` renders the devops-templates `project` template for the chosen type,
  then the `contract` layer, with Copier's Python API, from the pinned templates
  release (`TEMPLATES_REF` = `v1.1.0`). New flags `--description`,
  `--templates-src`, `--templates-ref`; environment `DEVOPS_TEMPLATES_SRC` /
  `DEVOPS_TEMPLATES_REF`. A local clone renders its `HEAD` by default.
- Every new project gets a real gate (`scripts/check.sh`, pinned tools, `--strict`
  for CI), a SHA-pinned CI workflow, Dependabot, and the multi-agent contract layer.
- `devops-update`: `copier update` per layer (`project`, then `contract`) to the
  pinned release; never downgrades; `--commit` (one commit per layer), `--dry-run`,
  `--vcs-ref`, `--only`.
- `devops-test` **Scaffolding** section: Copier version in the supported range,
  templates source and ref reachable (warning when offline), unused `templates/`.
- Gate: step 10 scaffolds every type with the installed commands (plus
  `--dry-run`, `--force`, bad-name, identity and `devops-update` checks); new step 11
  runs each scaffold's `wt doctor` and its own gate. CI installs bats, terraform and
  tflint and runs `scripts/check.sh --strict`.
- This changelog.

### Changed

- Copier (`>=9.4,<10`) is a runtime dependency; the toolkit is no longer stdlib-only.
- Project names must be kebab-case (was a warning).
- `git init` always uses `--initial-branch=main` (v4 used `init.defaultBranch`, so
  scaffolds could start on `master` while their CI and `wt.base` expect `main`).
- Python projects: `uv lock` + `uv sync` instead of `uv venv` + `uv pip install -e .`;
  `uv.lock` goes into the initial commit.
- Initial commit message: `chore: scaffold <type> project from devops-templates <ref>`.
- `devops-new --force` never overwrites an existing file (unchanged intent, now
  enforced by Copier's `skip_if_exists`).
- `devops-list` reads the type from `.copier-answers.project.yml`; file detection
  knows `compose.yaml` and the `src/<package>/` layout.
- This repo's contract layer answers move to devops-templates v1.1.0 (no file change).

### Removed

- The in-code templates (`TEMPLATE_FILES`, `README_TEMPLATES`, `AGENTS_TEMPLATES`,
  `AGENT_REDIRECT_FILES`, `copy_template()`, the `<project-name>` substitution) and
  the workspace `templates/` tree. `devops-init` and `devops-test` point out a
  leftover `templates/` and never delete it.
- The deprecated v3 root shims `init_workspace.py`, `new_project.py`,
  `test_workspace.py`, `list_projects.py` (announced for v5.0.0).
