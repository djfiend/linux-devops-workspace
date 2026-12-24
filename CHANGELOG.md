# Changelog

Notable changes to devops-workspace, newest first. Versions are git tags
(`vX.Y.Z`) and follow [Semantic Versioning](https://semver.org/); the format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Releases before v5.0.0 are
summarised in `docs/devops-bootstrap-technical-reference.md` (version history).

## v5.4.0 — 2026-12-24

Lets anyone scaffold projects that name them, not Josh, as the person the agents
answer to. Still pins devops-templates **v1.5.0**. The tag goes on the merge of this
release's PR.

### Added

- `devops-new --owner NAME`: answers the templates' `owner` question (devops-templates
  v1.5.0+) for both layers, so the seeded `AGENTS.md` names that person as the one
  whose messages carry authority, who merges and who approves cleanup. Without the
  flag the templates' default (`Josh`) applies, as before. Blank and multi-line names
  are refused before anything is written; a name the contract layer did not record
  (older templates, or `--force` over an existing answers file) gets a warning.

## v5.3.1 — 2026-12-20

Pins devops-templates **v1.5.0** (a new `owner` question, default `Josh`, that
names who a repo's agents answer to in the seeded `AGENTS.md`). The repository
went public under the MIT license on 2026-12-19, with secret scanning, push
protection and private vulnerability reporting turned on. No toolkit code changes
besides the pin. The tag goes on the merge of this release's PR.

### Added

- `LICENSE` (MIT) and PEP 639 license metadata in `pyproject.toml`
  (`license = "MIT"`, `license-files = ["LICENSE"]`); the wheel ships the license
  under `dist-info/licenses/`.
- `SECURITY.md`: report vulnerabilities privately through GitHub's private
  vulnerability reporting; only the latest release gets fixes.

### Changed

- `TEMPLATES_REF` v1.4.0 → v1.5.0. `devops-new` renders with the default answer,
  so new scaffolds' `AGENTS.md` names `Josh` as before; only the merge and cleanup
  lines are reworded. This repository's own contract layer moves to v1.5.0, which
  only records `owner: Josh` in `.copier-answers.contract.yml`.
- Install over HTTPS: `uv tool install git+https://github.com/djfiend/linux-devops-workspace@vX.Y.Z`
  needs no SSH key or `gh auth`. The old `git+ssh://` URL still works with a key.
- Docs no longer describe the repo as private, and use `~/devops/dev` /
  `/home/<user>/…` and "the owner's workstation" instead of a real home path and
  hostname. References to `djfiend/library` now say it is the owner's private
  rules repo; the public contract lives in devops-templates.

## v5.3.0 — 2026-12-18

Pins devops-templates **v1.4.0** (the contract layer's Claude Code rules ask
before `wt land`). Phase 2 WS B, backlog items 9, 11 and 13; decisions B-D1..B-D5.
A `v5.3.0` tag first put on the merge of PR #15 (still version 5.2.0) was deleted
and re-created on this release's merge commit.

### Added

- `wt land [--check] [--json] <branch>`: integrates a topic branch through its pull
  request with a merge commit. Refuses a branch with nothing ahead of the base,
  without a valid handoff block (contract C4.3: all eight keys, no `<placeholder>`,
  `status: ready-for-integration`), with commits after the block other than
  `chore` commits or merges of the base, or with a dirty worktree. Then pushes
  (never forced), opens or reuses the PR, waits for the required checks, merges
  with `gh pr merge --merge --match-head-commit <tip>`, and verifies that the
  base's new merge commit has the tip as its second parent. Fast-forwards the
  local base when the main checkout is clean and on it; never removes anything.
- `--json` for `wt status`, `wt doctor` and `wt land`: one JSON document on stdout
  with a versioned `schema` (`wt.status/1`, `wt.doctor/1`, `wt.land/1`).

### Changed

- `TEMPLATES_REF` v1.3.0 → v1.4.0; this repository's own contract layer moves to
  v1.4.0 (`.claude/settings.json` gains the `wt land` ask rule).

## v5.2.0 — 2026-11-26

Pins devops-templates **v1.3.0** (contract v1.2: enforcement no longer depends on
the tool). Phase 2 WS C, backlog items 4, 10 and 19.

### Added

- `devops-new` (for a repo it creates, and `--clone`) and `devops-update` set
  `core.hooksPath=.githooks`, `merge.ff=false` and `pull.ff=only` in a repo that
  carries the contract's `.githooks/pre-commit`, so its git hooks refuse
  main-checkout commits for every tool. A repo without the hooks is left alone.
- `wt doctor`: C10.3 fails unless `core.hooksPath` is `.githooks` and both hooks
  exist and are executable; C2.5 warns unless `merge.ff=false` and `pull.ff=only`.
- `wt locks [--clear] [--min-age N]`: lists git's stale lock and temp files across
  every worktree; `--clear` moves them to `<git-dir>/stale-locks/<UTC>/`, only when
  no git process runs and each file is at least N minutes old (default 10).

### Changed

- `devops-update` refuses the main checkout of a contract repo (run it in a
  worktree and open a PR); `--dry-run` still works there, and
  `REPO_ALLOW_MAIN_EDIT=1` overrides.
- New scaffolds' CI has an aggregate `check` job, the status the `main` ruleset
  requires. Existing projects add it by hand (seeded workflow).
- This repository adopts contract layer v1.3.0 (`.githooks/`), runs the git-hook
  tests in its gate, has the `check` CI job, and integrates through pull requests
  with a merge commit (AGENTS.md).

## v5.1.2 — 2026-11-12

### Fixed

- Pins devops-templates **v1.2.2**: new scaffolds' CI (`.github/workflows/check.yml`,
  every project type) pins `astral-sh/setup-uv` v10.3.3 instead of v10.3.0, the
  same pin as this repository's CI. The templates gate now fails when a scaffold
  CI pin drifts from the templates repository's own Dependabot-maintained CI.
  Existing projects keep their seeded workflow; their own Dependabot proposes the
  same bump. No contract answers, permissions or rendered contract files change.

## v5.1.1 — 2026-10-29

### Fixed

- Pins devops-templates **v1.2.1**: Python project names that are hard keywords
  (such as `class`, `async`, `await`) are refused before rendering invalid imports,
  including in a dry run. Hyphenated names and soft keywords (`match`, `case`,
  `type`) remain valid, as do keyword names for non-Python project types. Adds
  installed-CLI regressions against the selected templates release. Existing
  invalid Python projects are not automatically repaired.
- `devops-new --initial-commit` returns exit code 1 when staging or committing
  fails, stops before committing after a staging failure, and does not announce
  project success. Generated files and Git state remain available for inspection;
  missing Git identity still warns and skips the commit with exit code 0.
- `wt` no longer substitutes the current checkout branch for a missing explicit
  `wt.base`. Doctor and strict status fail, creation/removal refuse before
  mutations, and multi-repository scans continue with a configuration finding.
  Base operations use the exact local branch ref, preventing tags from being
  accepted as the base or overriding a same-named branch. Unconfigured defaults
  and explicit `wt new --base` overrides remain supported.
- `devops-new --clone` validates explicit and inferred names as single directory
  names and checks resolved destination containment before creating files.
  Traversal, absolute paths, invalid names and existing destinations (including
  dangling symlinks) are refused. Non-kebab repository names remain supported;
  URL and SCP-style source parsing also handles `git@host:repo.git`.
- `devops-new --initial-commit` refuses existing project directories before
  rendering or staging, including with `--force`, so unrelated files and an
  existing Git index cannot be swept into a scaffold commit. Use `--force`
  without `--initial-commit`, review the changes, and commit explicit paths.

## v5.1.0 — 2026-10-27

### Added

- `scripts/check.sh --offline` (multi-agent ready contract v1.1, C5.4): runs the gate
  with no network once an online run has filled the uv cache. It sets
  `UV_OFFLINE=1`, requires `DEVOPS_TEMPLATES_SRC` (a local devops-templates clone that
  has the pinned tag; `DEVOPS_TEMPLATES_REF` defaults to that tag, so the scaffolds
  match an online run), reports the GitHub default-source check as a SKIP, and passes
  `--offline` to every scaffold gate. `--offline --strict` exits 2; CI never runs
  offline. Online with `DEVOPS_TEMPLATES_SRC` set, the gate now says the
  default-source check was not exercised instead of skipping it silently.

### Changed

- Pins devops-templates `v1.2.0` (`TEMPLATES_REF`): contract v1.1 (C5.2 allows the
  network only for pinned inputs; new C5.4) and a seeded project gate with
  `--offline`. Existing projects keep their seeded gate; `devops-update` moves only
  `_commit` (copy the argument handling from the template by hand if you want it).
- This repo's contract layer updated to `v1.2.0` (`_commit` only). Docs name the new
  pin; `AGENTS.md` § Gate and the operations guide describe `--offline`.

### Fixed

- Gate step 11 (scaffold gates) resolved `uv cache dir` and `uv python dir` after
  switching `HOME` to the sandbox, so every scaffold gate filled a throwaway uv cache
  and re-downloaded its tools (and the ansible Python) on each run. Both are now
  resolved under the real `HOME` first. Found because `--offline` could not see the
  tools.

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
