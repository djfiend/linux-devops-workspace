# devops-workspace — Operations Guide

**Applies to:** devops-workspace v5.3.1 (pins devops-templates `v1.5.0`)
**Audience:** the owner (Josh) and agents running day-to-day work with the toolkit
**Related:** [README](../README.md) (install, command reference) ·
[technical reference](devops-bootstrap-technical-reference.md) (module internals) ·
[system integration](system-integration.md) (how this repo, devops-templates and the
library fit together) · [CHANGELOG](../CHANGELOG.md)

This guide is about *running* the toolkit: what each workflow does step by step,
who does which step, how to tell it worked, and what to do when it doesn't. The
README tells you what the flags are; this tells you how the pieces move.

---

## 1. Components at a glance

```mermaid
flowchart LR
    subgraph pkg["devops-workspace package (uv tool, isolated venv)"]
        init["devops-init"]
        new["devops-new"]
        upd["devops-update"]
        test["devops-test"]
        list["devops-list"]
        wt["wt (bash: wt/wt.sh)"]
        ws["workspace.py<br/>paths, git helpers,<br/>TEMPLATES_REF pin"]
        sc["scaffold.py<br/>all Copier calls"]
    end
    copier[["Copier >=9.4,<10<br/>(runtime dependency)"]]
    tpl[("djfiend/devops-templates<br/>tag v1.5.0")]
    wsdir[("~/devops/dev<br/>projects/ docs/ experiments/ libraries/")]
    proj[("a project repo<br/>.copier-answers.*.yml<br/>.wtconfig")]

    init --> ws
    new --> ws
    new --> sc
    upd --> sc
    test --> ws
    list --> ws
    sc --> copier --> tpl
    init --> wsdir
    new --> proj
    upd --> proj
    wt --> proj
    test --> wsdir
    list --> wsdir
```

| Component | Role | Writes to |
|---|---|---|
| `devops-init` | Creates/refreshes the workspace skeleton; idempotent | `~/devops/dev` (or `$DEVOPS_WORKSPACE`) |
| `devops-new` | Renders a new project from devops-templates (`project` → `contract`), `git init`, uv lock/sync | `projects/<name>/` |
| `devops-update` | `copier update` per template layer to the pinned release | the project's tracked files |
| `devops-test` | Read-only workspace health check; exit 1 on failure | nothing |
| `devops-list` | Inventory of projects with git/venv status | nothing (`--fetch` updates remote refs) |
| `wt` | One worktree per task; status, doctor, cleanup | `<repo>/.worktrees/`, branches |
| `scaffold.py` | The only module that imports Copier (lazily) | — |
| `workspace.py` | Path resolution, idempotent fs helpers, `TEMPLATES_REF` | — |

Key coupling: **one toolkit release pins exactly one templates release**
(`TEMPLATES_REF` in `src/devops_workspace/workspace.py`), and the toolkit's gate
proves every project type against that pin. See
[system integration § Version coupling](system-integration.md#3-version-coupling).

---

## 2. Install and upgrade (per machine)

```mermaid
flowchart TD
    A["Prerequisites:<br/>Python 3.10+, git, bash, uv,<br/>network access to GitHub"] --> B{"Already installed?"}
    B -- no --> C["uv tool install<br/>git+https://…/linux-devops-workspace@vX.Y.Z"]
    B -- yes --> D["uv tool install --force<br/>git+https://…/linux-devops-workspace@vX.Y.Z"]
    C --> E["uv tool update-shell<br/>(once per machine)"]
    D --> F["wt --version<br/>→ wt (devops-workspace X.Y.Z)"]
    E --> F
    F --> G["devops-init"]
    G --> H["devops-test"]
    H --> I{"exit 0?"}
    I -- yes --> J["Ready"]
    I -- no --> K["Fix what it reports<br/>(see § 9 Troubleshooting)"]
    K --> H
```

Rules of thumb:

- **Install by tag, never by branch.** A tag is a commit the gate passed on, and the
  gate checks the tag matches `version` in `pyproject.toml`.
- Rolling back is the same command with an older tag and `--force`.
- Upgrading across a major version: read the migration doc first
  ([v4→v5](migrating-to-v5.md), [v3→v4](migrating-to-v4.md)).
- Working on the toolkit itself: `uv tool install --force --editable <clone>` so the
  commands run your working tree.

Verify: `uv tool list` shows `devops-workspace vX.Y.Z` with six commands, and
`devops-test` exits 0.

---

## 3. Create a project — `devops-new`

```mermaid
flowchart TD
    S["devops-new --name NAME --type TYPE"] --> R["resolve workspace<br/>--workspace → $DEVOPS_WORKSPACE → ~/devops/dev"]
    R --> T["resolve templates<br/>--templates-src/-ref → DEVOPS_TEMPLATES_SRC/_REF → pin<br/>(local clone with no ref → HEAD)"]
    T --> V{"name kebab-case?"}
    V -- no --> X1["exit 1"]
    V -- yes --> E{"projects/NAME exists?"}
    E -- yes --> EC{"--initial-commit<br/>and Git enabled?"}
    EC -- yes --> XI["exit 1 before rendering<br/>preserve existing files/index"]
    EC -- no --> F{"--force?"}
    F -- no --> X2["exit 1"]
    F -- yes --> P["Copier run_copy: template=project<br/>project_type, repo_name, repo_description, owner"]
    E -- no --> P
    P --> C["Copier run_copy: template=contract"]
    C --> G{"--no-git?"}
    G -- no --> GI["git init --initial-branch=main<br/>(+ origin if --remote)"]
    G -- yes --> PY
    GI --> PY{"type == python?"}
    PY -- "yes, uv present, no --no-uv" --> UV["uv lock → uv sync"]
    PY -- no --> IC
    UV --> IC{"--initial-commit<br/>and git identity?"}
    IC -- yes --> CM{"stage and commit succeed?"}
    IC -- no --> D
    CM -- yes --> D["Done: fill TODOs in README.md / AGENTS.md,<br/>then scripts/check.sh && wt doctor"]
    CM -- no --> XF["exit 1<br/>preserve files/index for inspection"]
```

The pinned template rejects hard Python keyword names (for example `class`)
before rendering imports. `class-app` and soft keywords (`match`, `case`, `type`)
remain valid; other project types retain their naming behavior. With Git enabled,
`--initial-commit` refuses any existing destination before rendering, even with
`--force`. If staging or committing fails for a new project, the command exits 1,
preserves files/index for inspection, and suppresses the success footer. Missing
identity remains a warning/skip with exit 0.

Both Copier calls run with `defaults=True`, `unsafe=False` (no Copier tasks) and
`skip_if_exists=["*"]` — nothing that already exists is ever overwritten, which is
what makes `--force` safe (it only adds missing files).

What lands in the project, and who owns it afterwards:

| Layer | Answers file | Typical files | After the first copy |
|---|---|---|---|
| `project` | `.copier-answers.project.yml` | README, CHANGELOG, `AGENTS.md`, `scripts/check.sh`, CI workflow, example code, tool config (`ruff.toml`, `.editorconfig`, …) | docs, gate, CI and example code are **seeded** (yours); tool config is **managed** |
| `contract` | `.copier-answers.contract.yml` | `.wtconfig`, `.claude/settings.json`, guard hook + tests, `.gemini/settings.json`, `CLAUDE.md` | contract files are **managed**; `AGENTS.md`/`CLAUDE.md`/`.gitignore` seeds are skipped if present |

Post-checks (all must pass before the first push):

1. `scripts/check.sh` — the scaffold's own gate (a python scaffold needs `uv.lock` committed).
2. `wt doctor` — `0 failed`.
3. Commit both `.copier-answers.*.yml` files; `devops-update` depends on them.

`devops-new --clone URL` is a different mode entirely: a plain `git clone` into
`projects/<name>`, no templates, no `--type`/`--remote`/`--initial-commit`.
To bring a cloned repo onto the templates later, apply the layers by hand
(see the devops-templates README) — tracked as backlog item 16.

---

## 4. Keep a project current — `devops-update`

Copier only updates a clean tree, so layers are updated one at a time.

```mermaid
flowchart TD
    S["devops-update [PATH]"] --> TOP{"PATH is a git top-level?"}
    TOP -- no --> X1["exit 1"]
    TOP -- yes --> L["find layers: .copier-answers.*.yml<br/>order: project, contract, others"]
    L --> CL{"tree clean?<br/>(skipped for --dry-run)"}
    CL -- no --> X2["exit 1: commit or stash first"]
    CL -- yes --> N["next layer"]
    N --> REF["target ref: --vcs-ref → DEVOPS_TEMPLATES_REF<br/>→ TEMPLATES_REF (devops-templates)<br/>→ latest tag (other templates)"]
    REF --> NEW{"layer already newer<br/>than target?"}
    NEW -- yes --> SKIP["skip — never downgrades"] --> MORE
    NEW -- no --> CU["copier update (3-way merge on managed files;<br/>seeded files untouched)"]
    CU --> CH{"anything changed?"}
    CH -- no --> MORE{"more layers?"}
    CH -- yes --> CF["scan for <<<<<<< conflict markers"]
    CF --> CM{"--commit?"}
    CM -- no --> STOP["stop: review git diff, run gate,<br/>commit, run devops-update again"]
    CM -- yes --> CC{"conflicts?"}
    CC -- yes --> X3["exit 1: resolve, commit, re-run"]
    CC -- no --> COMMIT["commit: chore: update LAYER layer to REF"] --> MORE
    MORE -- yes --> N
    MORE -- no --> DONE["Done: run the gate and wt doctor before push"]
```

Operating procedure (inside a `chore/…` worktree, never the main checkout):

```bash
wt new chore/templates-v1-2-1
```

```bash
cd "$(wt path chore/templates-v1-2-1)"
```

```bash
devops-update --dry-run
```

```bash
devops-update
```

Review `git diff`, run `scripts/check.sh` and `wt doctor`, commit, and repeat
`devops-update` until it reports no changes for every layer. `--commit` does the
loop for you but you still review the resulting commits before handoff.

Note the toolkit only moves a project to **its own pinned release**. To take a newer
templates release than the toolkit pins, either upgrade the toolkit or pass
`--vcs-ref` explicitly — and know that combination has not been through the
toolkit's gate.

---

## 5. Day-to-day agent work — `wt`

Every unit of work is one worktree on one topic branch (`<type>/<description>`).
The main checkout is an integration point only.

```mermaid
stateDiagram-v2
    [*] --> Created: wt new type/desc
    Created --> Locked: git worktree lock<br/>(ephemeral env only)
    Created --> Working
    Locked --> Working
    note right of Working
        edit, checkpoint commits,
        git merge main to stay current
    end note
    Working --> GatePassed: scripts/check.sh exits 0
    GatePassed --> HandedOff: final commit carries<br/>the Handoff block
    HandedOff --> Merged: Josh or integrator: wt land type/desc<br/>(PR, checks, merge commit, verify)
    Merged --> Removed: Josh: wt rm [--unlock] type/desc
    Removed --> [*]

    Working --> Stale: no commit for wt.staleDays
    Stale --> Working: new commit
```

What `wt status` flags (each counts toward `--strict`):

| Flag | Meaning | Usual fix |
|---|---|---|
| `DIRTY(n)` | uncommitted changes in the worktree | commit or discard (wt never does) |
| `STALE(nd)` | no commit for `wt.staleDays` (default 7) | merge, park explicitly, or remove |
| `MERGED -> …` | branch is merged but the worktree still exists | Josh runs `wt rm` |
| `UNREACHABLE(…)` | registered here but its path isn't reachable from this environment (e.g. a Cowork VM worktree) | remove from the environment that can reach it, or `wt rm --unlock` from the host (re-links first). **Never** `git worktree prune` |
| foreign refs | `refs/<tool>/…` written by other tools | information only, never fails `--strict` |

Guard rails that are enforced, not just written down:

| Control | Where | Effect |
|---|---|---|
| Main-checkout guard hook | `.claude/hooks/main-checkout-guard.py` | Judges each Claude Code file edit by the target file's checkout: blocks the main checkout (except `wt.mainEditAllow`) and edits from one linked worktree into another. A main-checkout session may edit linked worktrees (deliberate, no ownership); shell writes are not seen |
| Permission rules | `.claude/settings.json` | `git push`, `merge`, `tag`, `wt rm` ask; force-push, `reset --hard`, `clean`, `branch -D`, `worktree prune`, `add -A/.` denied |
| `wt rm` | `wt.sh` | Refuses on a dirty worktree or unmerged branch *before* touching either; only `git branch -d` |
| `wt land` | `wt.sh` | Refuses a branch with nothing to merge, an invalid or missing handoff block, unreviewed commits after it, or a dirty worktree; merges only through the PR with a merge commit, pinned to the validated tip, and verifies the merge commit afterwards |
| Gate | `scripts/check.sh` | Same script locally and in CI, for every tool's changes. It checks code and contract structure, not scope, ownership, attribution, handoffs or approvals — those are review |

Other agents (Copilot, Gemini CLI, Cline, Codex) are bound by `AGENTS.md`, the gate
and review only — see the enforcement table in `AGENTS.md`.

---

## 6. The gate — `scripts/check.sh`

Eleven steps, all run (no early abort), summary at the end. CI runs the same script
with `--strict` on Python 3.10 and 3.14.

```mermaid
flowchart LR
    subgraph static["Static checks"]
        s1["1 python ≥ 3.10"] --> s2["2 ruff check"] --> s3["3 ruff format"] --> s4["4 shellcheck"] --> s5["5 actionlint"] --> s6["6 compile"]
    end
    subgraph unit["Unit suites"]
        s7["7 guard-hook tests"] --> s8["8 wt suite"]
    end
    subgraph pkgs["Package"]
        s9["9 uv build → install wheel<br/>to temp tool dir → --help ×6<br/>→ version = pyproject = tag"]
    end
    subgraph integ["Integration (temp HOME)"]
        s10["10 devops-init → devops-new ×6 types<br/>(GitHub, then local clone) → edge cases<br/>→ devops-update → devops-list → devops-test"]
        s11["11 per scaffold: wt doctor,<br/>its own scripts/check.sh, tree clean"]
        s10 --> s11
    end
    static --> unit --> pkgs --> integ
```

| Run | Command | Notes |
|---|---|---|
| Local | `scripts/check.sh` | Needs uv and network to GitHub + PyPI; ~8 min (approximate, owner's workstation) |
| Local, specific Python | `PYTHON=python3.14 scripts/check.sh` | |
| Unreleased template | `DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates scripts/check.sh` | renders the clone's `HEAD`, uncommitted changes included |
| Offline (contract C5.4) | `DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates scripts/check.sh --offline` | after one online run; `UV_OFFLINE=1`; renders the clone at the pinned tag (`DEVOPS_TEMPLATES_REF` overrides); the GitHub default-source check is a SKIP; scaffold gates get `--offline`; refused with `--strict` |
| CI | `scripts/check.sh --strict` | bats, terraform, tflint installed; a SKIP becomes a failure; tree must stay clean |

A local SKIP (missing bats/docker/terraform/tflint) is acceptable for handoff; the
handoff block's `not-verified:` must name it, and CI is the backstop.

---

## 7. Release the toolkit

```mermaid
sequenceDiagram
    autonumber
    participant A as Agent (worktree)
    participant G as Gate
    participant J as Josh
    participant M as main
    participant GH as GitHub (origin + CI)
    participant H as Each machine

    A->>A: bump version in pyproject.toml,<br/>CHANGELOG entry (+ TEMPLATES_REF if moving)
    A->>G: scripts/check.sh
    G-->>A: GATE PASSED 11/11
    A->>A: final commit with Handoff block
    J->>GH: PR merged with a merge commit (ruleset: check green)
    J->>M: git pull (pull.ff=only)
    GH-->>J: CI check.yml --strict, Python 3.10 + 3.14
    J->>M: git tag -a vX.Y.Z (on the reviewed merge commit)
    J->>G: scripts/check.sh (tag on HEAD must match version)
    J->>GH: git push origin refs/tags/vX.Y.Z
    J->>H: uv tool install --force …@vX.Y.Z
    J->>J: wt rm topic branch
```

Versioning is SemVer: a removed command, flag or behaviour an existing user relies on
is a major (with a `docs/migrating-to-vN.md`); new features are minor; fixes patch.

For a release `vX.Y.Z`, require green PR checks and then green Python 3.10/3.14
checks on the reviewed main merge commit. `check.yml` does not run on tag pushes:
those merge-commit checks are the strict CI evidence. Confirm the main checkout is
clean, local and remote main match the reviewed commit, `pyproject.toml` says
`X.Y.Z`, and, if `TEMPLATES_REF` moved, the remote templates tag still identifies
the release reviewed for this adoption. Check for an existing `vX.Y.Z` tag before
creating one; never replace a published tag.

After owner approval, from that main checkout:

```bash
git tag -a vX.Y.Z -m "vX.Y.Z: <one-line summary>" HEAD
scripts/check.sh
git show --no-patch vX.Y.Z
git push origin refs/tags/vX.Y.Z
git ls-remote --tags origin refs/tags/vX.Y.Z 'refs/tags/vX.Y.Z^{}'
```

Proceed to the push only after the gate passes; its package step checks the tag
against the installed wheel's version. Verify the remote peeled tag commit equals
the reviewed merge commit. If any step fails, inspect the failed state before
recovery. Publication does not install the toolkit on a machine; any real upgrade
uses the tagged install command in the README with separate owner authorization.

Example: v5.1.2 (2026-11-12: pin devops-templates v1.2.2) was published this way;
its annotated tag peels to merge `27bb909`. Before it, v5.1.1 (2026-10-29: audit
safety fixes, pin v1.2.1) peeled to merge `5bba55c`.

---

## 8. Routine operations

| When | What | Command / check | Who |
|---|---|---|---|
| Start of any session | What's in flight across repos | `wt status --all --strict` | agent or Josh |
| New project | Scaffold + verify | `devops-new … --initial-commit`, then `scripts/check.sh`, `wt doctor` | Josh / agent in Josh's session |
| After a templates release | Bump the pin in the toolkit (§ 4 of the integration doc) | `TEMPLATES_REF` + gate | agent, Josh releases |
| After a toolkit release | Upgrade each machine; update projects | `uv tool install --force …@vX.Y.Z`; `devops-update` per project | Josh |
| Weekly-ish | Workspace health | `devops-test`, `devops-list --fetch` | Josh |
| After each merge | Cleanup | `wt rm [--unlock] <branch>` | Josh only |
| Dependabot PR | Action SHA bumps | review, gate passes in CI, merge | Josh |

Responsibility split (RACI-lite):

| Activity | Agent | Josh |
|---|---|---|
| Edit on a topic branch, run gate, commit | Does it | — |
| Push, merge to `main`, tag, release | Proposes (Todoist task with commands) | Does it |
| Edit agent instruction/permission files | Asks first | Approves |
| `wt rm` / any deletion | Lists under *Pending cleanup* | Does it or approves |
| Contract file changes | Change in devops-templates, never here | Releases templates |

---

## 9. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `devops-new`: "Copier could not render the templates" | offline, GitHub unreachable, or bad `--templates-ref` | `--templates-src ~/devops/dev/projects/devops-templates` (local clone), check the tag exists |
| `devops-new`: "Project directory already exists" | re-run on an existing project | `--force` (adds missing files only) or choose a new name |
| Scaffold's gate fails on `uv lock --check` | `--no-uv` or uv missing at scaffold time | `uv lock && uv sync`, commit `uv.lock` |
| Scaffold is on `master` | scaffolded with v4 | v5 always uses `--initial-branch=main`; rename the branch (see migrating-to-v5) |
| `devops-update`: "uncommitted changes" | Copier needs a clean tree | commit or stash, re-run |
| `devops-update` stopped after one layer | by design without `--commit` | review, gate, commit, run again |
| `devops-update`: "main checkout of a contract repo" | the main checkout takes no commits (contract C2.3) | `wt new chore/update-templates`, run it on that worktree, open a PR |
| `pre-commit: refusing a commit in the main checkout` | the contract's git hook (C10.3) | make the change in a worktree; owner-only override `REPO_ALLOW_MAIN_EDIT=1` |
| git fails with `index.lock` / `*.lock` exists, no git running | a process (often a Cowork VM without its delete grant) could not remove its lock | `wt locks` to list, `wt locks --clear` to move them aside (from the host for a VM's files) |
| `<<<<<<<` markers after an update | a managed file was edited locally (drift) | resolve, then move that change into devops-templates |
| `check.sh --offline` exits 2 at once | `DEVOPS_TEMPLATES_SRC` unset, or the clone lacks the pinned tag | point it at your devops-templates clone; `git fetch --tags` there while online |
| `check.sh --offline`: uv "not found in the cache" | cold uv cache (new pin, new machine, cache pruned) | run the gate online once, then `--offline` again |
| Scaffold gates re-download tools on every run | a `$(uv cache dir)` evaluated after the `HOME` switch (fixed in v5.1.0) | resolve real-`HOME` paths before switching; library `docs/linux/bash-assignment-prefix-expansion.md` |
| `wt new`: ".worktrees/ is not git-ignored" | repo hasn't adopted the contract | apply the `contract` layer (it seeds `.gitignore`) |
| `wt rm` refuses | dirty worktree or branch not merged into `wt.base` | commit/merge first — `wt` never forces |
| `UNREACHABLE` in `wt status` | worktree created in another environment | `wt rm --unlock <branch>` from the host after merge; never prune |
| `devops-test` warns about `templates/` or `~/devops/*.py` | v4/v3 leftovers | delete them yourself after reading the warning |
| Gate step 9 fails "version mismatch" | tag on `HEAD` ≠ `pyproject.toml` version | fix the version or move the tag before pushing it |
| Gate step 11 SKIP | bats/docker/terraform/tflint not installed locally | acceptable locally; CI runs `--strict` |
