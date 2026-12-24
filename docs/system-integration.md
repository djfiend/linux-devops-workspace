# System Integration — devops-workspace, devops-templates and the library

**As of:** 2026-12-24 — devops-templates v1.5.0 published; devops-workspace v5.4.0 (pins v1.5.0) in its release PR, v5.3.1 (pins v1.5.0) the latest tag; contract layer v1.5.0 in linux-devops-workspace, devops-templates and library, v1.4.0 in the other three repos when last checked (2026-12-20), each with a `main` ruleset
**Audience:** anyone changing either repo, or working out where a change belongs
**Related:** [operations guide](operations.md) (running the toolkit) ·
[devops-templates operations guide](https://github.com/djfiend/devops-templates/blob/main/docs/operations.md)
(maintaining the templates) ·
[multi-agent ready contract](https://github.com/djfiend/devops-templates/blob/main/docs/multi-agent-ready-contract.md)

Three repositories make up the system. Each owns one thing, and they depend on each
other only through **released tags**:

| Repo | Visibility | Owns | Ships as |
|---|---|---|---|
| `djfiend/library` | private (the owner's own rules repo; not needed to use the toolkit) | The rules (`GOVERNANCE.md` § Multi-Agent Operation), project plans, decision log, audit trail | Markdown in git |
| `djfiend/devops-templates` | public, MIT | **The standard** (multi-agent ready contract v1.2) and **what files a repo contains** (`contract` and `project` Copier templates) | git tags `vX.Y.Z` (PEP 440) |
| `djfiend/linux-devops-workspace` | public, MIT | **The tooling** that applies and checks the standard: `devops-*` commands and `wt` (incl. `wt doctor`) | Python package `devops-workspace`, git tags `vX.Y.Z` (SemVer), installed with `uv tool` |

Rule of thumb: *what a repo contains* → devops-templates; *how you create, update,
or check a repo* → linux-devops-workspace; *why, and the rules agents follow* → library.

---

## 1. System context

```mermaid
flowchart TB
    josh(["Josh (owner)<br/>merges, tags, pushes, releases"])
    agents(["Agents<br/>Claude Code, Cowork, Codex, Gemini CLI, …"])

    subgraph lib["djfiend/library (private)"]
        gov["GOVERNANCE.md Rules 1–13<br/>plans/multi-agent-workflows/"]
    end

    subgraph tpl["djfiend/devops-templates (public)"]
        contractdoc["docs/multi-agent-ready-contract.md<br/>(C1–C10)"]
        ctpl["contract/ template"]
        ptpl["project/ template<br/>6 project types"]
        inc["includes/ partials"]
    end

    subgraph tk["djfiend/linux-devops-workspace (public)"]
        cli["devops-new / devops-update<br/>(Copier Python API)"]
        wtt["wt + wt doctor"]
        pin["TEMPLATES_REF = v1.5.0"]
    end

    subgraph adopters["Adopting repos"]
        a1["library<br/>(contract layer)"]
        a2["linux-devops-workspace<br/>(contract layer)"]
        a3["devops-templates<br/>(contract layer, self-applied)"]
        a4["new projects in ~/devops/dev/projects<br/>(project + contract layers)"]
    end

    gov -- "rules generalised into" --> contractdoc
    contractdoc -- "files implemented by" --> ctpl
    contractdoc -- "machine checks implemented by" --> wtt
    pin -- "pins a release of" --> tpl
    cli -- "renders / updates" --> a4
    ctpl -. "copier copy / update" .-> a1
    ctpl -. "copier copy / update" .-> a2
    ctpl -. "copier copy / update" .-> a3
    wtt -- "checks" --> adopters
    agents -- "work in worktrees of" --> adopters
    josh -- "integrates" --> adopters
```

---

## 2. The layering model

A repo is built from stacked Copier layers. Each layer has its own answers file, so
each can be updated independently. `project` goes first; `contract` goes on top.

```mermaid
flowchart BT
    subgraph repo["A scaffolded project"]
        direction BT
        L1["project layer<br/>.copier-answers.project.yml<br/>README, CHANGELOG, AGENTS.md, gate, CI,<br/>type files and tool config"]
        L2["contract layer<br/>.copier-answers.contract.yml<br/>.wtconfig, .claude/, guard hook,<br/>.gemini/, CLAUDE.md"]
        L3["repo-owned content<br/>your code, docs, edits to seeded files"]
        L1 --> L2 --> L3
    end
```

Each rendered file is one of two kinds, decided in devops-templates `copier.yml`
(`_skip_if_exists`):

```mermaid
flowchart LR
    F["file rendered by a template"] --> Q{"listed in _skip_if_exists<br/>for this template?"}
    Q -- yes --> SEED["SEEDED<br/>written once if absent,<br/>then owned by the repo;<br/>copier update never touches it"]
    Q -- no --> MAN["MANAGED<br/>copier update applies template<br/>changes as a 3-way merge;<br/>never hand-edit in the adopter"]
    SEED --> D1["wt doctor keeps seeded<br/>contract files honest<br/>(C1.2, C1.3, C3.1, C8.3)"]
    MAN --> D2["local edit = drift →<br/>conflict markers on next update"]
```

| Kind | Examples | Change it where |
|---|---|---|
| Seeded | `AGENTS.md`, `CLAUDE.md`, `.gitignore`, README, CHANGELOG, `scripts/`, `.github/workflows/`, example code | in the adopting repo |
| Managed | `.wtconfig`, `.claude/settings.json`, guard hook + tests, `.gemini/settings.json`, `.editorconfig`, `ruff.toml`, `pyproject.toml`, Dependabot | in devops-templates, then release and update |
| Answers | `.copier-answers.<template>.yml` | never by hand; `copier update … --vcs-ref=:current: -d key=value` |

Note: devops-workspace's `devops-new` passes `skip_if_exists=["*"]` at **copy** time,
so a first render never overwrites anything that already exists. That is a property
of the copy, not of the file kind — managed files still update normally afterwards.

---

## 3. Version coupling

```mermaid
flowchart LR
    subgraph tplrel["devops-templates releases"]
        t100["v1.0.0<br/>2026-10-15<br/>contract"]
        t110["v1.1.0<br/>2026-10-17<br/>+ project"]
        t111["v1.1.1<br/>2026-10-23<br/>wording fix"]
        t120["v1.2.0<br/>2026-10-27<br/>contract v1.1, --offline"]
        t121["v1.2.1<br/>2026-10-29<br/>Python keyword validation"]
        t122["v1.2.2<br/>2026-11-12<br/>scaffold CI pins"]
        t123["v1.2.3<br/>2026-11-26<br/>python stub fix"]
        t130["v1.3.0<br/>2026-11-26<br/>contract v1.2, git hooks"]
        t140["v1.4.0<br/>2026-12-18<br/>wt land ask rule"]
        t150["v1.5.0<br/>2026-12-20<br/>owner question"]
        t100 --> t110 --> t111 --> t120 --> t121 --> t122 --> t123 --> t130 --> t140 --> t150
    end
    subgraph tkrel["devops-workspace releases"]
        k401["v4.0.1<br/>wt + doctor"]
        k500["v5.0.0<br/>2026-10-17<br/>Copier scaffolding"]
        k501["v5.0.1<br/>2026-10-23<br/>pin v1.1.1"]
        k510["v5.1.0<br/>2026-10-27<br/>pin v1.2.0, --offline"]
        k511["v5.1.1<br/>2026-10-29<br/>pin v1.2.1, audit fixes"]
        k512["v5.1.2<br/>2026-11-12<br/>pin v1.2.2"]
        k520["v5.2.0<br/>2026-11-26<br/>pin v1.3.0, git config, wt locks"]
        k530["v5.3.0<br/>2026-12-18<br/>pin v1.4.0, wt land, --json"]
        k531["v5.3.1<br/>2026-12-20<br/>pin v1.5.0"]
        k540["v5.4.0<br/>2026-12-24<br/>devops-new --owner"]
        k401 --> k500 --> k501 --> k510 --> k511 --> k512 --> k520 --> k530 --> k531 --> k540
    end
    k510 -- "TEMPLATES_REF pins" --> t120
    k511 -- "TEMPLATES_REF pins" --> t121
    k512 -- "TEMPLATES_REF pins" --> t122
    k520 -- "TEMPLATES_REF pins" --> t130
    k530 -- "TEMPLATES_REF pins" --> t140
    k531 -- "TEMPLATES_REF pins" --> t150
    k540 -- "TEMPLATES_REF pins" --> t150
    t110 -- "README: wt doctor needs<br/>devops-workspace ≥ v4.0.1" --> k401
```

The coupling runs **both ways**:

| Direction | Mechanism | Consequence |
|---|---|---|
| Toolkit → templates | `TEMPLATES_REF` in `src/devops_workspace/workspace.py` | `devops-new` / `devops-update` default to that tag; the toolkit gate scaffolds every type from exactly that tag |
| Templates → toolkit | `wt doctor` implements the contract's machine checks; the templates' gate runs `wt doctor` on renders when `wt` is installed | a new or changed machine-checkable contract rule needs a **toolkit** release too |
| Both → agents | `.claude/settings.json` allow rules match the installed `wt …` commands | renaming a `wt` subcommand is a breaking change for the contract layer |

### Version matrix (2026-12-20; devops-templates and library rows 2026-12-23)

| Repo | Contract layer `_commit` | Project layer | Notes |
|---|---|---|---|
| linux-devops-workspace | v1.5.0 (with v5.3.1) | — (predates the project template) | the toolkit itself; v1.4.0 added the `wt land` ask rule to its `.claude/settings.json`; v1.5.0 only records `owner: Josh` in the answers file |
| devops-templates | v1.5.0 | — | self-applied contract, kept at the latest release; v1.5.0 in PR #19, merge `3cb0670` (2026-12-22) |
| library | v1.5.0 | — | tracks the latest release by owner decision; contract v1.4.0 in PR #7, merge `bb4eef3` (2026-12-18, the first `wt land`); v1.5.0 in PR #13, merge `e9a9ac2` (2026-12-22) |
| plex-admin-scripts | v1.4.0 | v1.2.2 (python) | predates the templates; adopted with `copier copy` (library backlog item 16; merged 2026-11-15); contract v1.2 in PR #2, merge `aa9b12d`; v1.4.0 in PR #4 |
| terraform-incus-lab | v1.4.0 | v1.2.1 | scaffolded by v5.1.1; contract v1.2 in PR #4, merge `acd42e5`; v1.4.0 in PR #6, which also moves `_src_path` from a local path on mmisadmin02 to the GitHub URL |
| workstation-backup | v1.4.0 | v1.2.1 | scaffolded by v5.1.1; contract v1.2 in PR #2, merge `eb132fd`; v1.4.0 in PR #4, which also moves `_src_path` from a local path on mmisadmin02 to the GitHub URL |
| new scaffolds with v5.4.0 | v1.5.0 | v1.5.0 | via `devops-new`, which also sets `core.hooksPath`, `merge.ff` and `pull.ff`; their gate has `--offline` |

Re-check with `grep _commit .copier-answers.*.yml` in each repo. Each project
repo's contract v1.2 adoption added the `.githooks/` layer, the aggregate `check`
CI job (by hand: the workflow is seeded) and a gate step for the hook tests; the
project layers stay where they were, since v1.2.2–v1.5.0 change only seeded files
there. Every answers file names the template by its GitHub URL: a local
`_src_path` (a clone on one host) makes `copier update` fail anywhere else, and
`devops-update` then treats the layer as a foreign template and ignores the pin. Two parts of contract v1.2 are per clone or per host and not in any PR:
the local `core.hooksPath` / `merge.ff` / `pull.ff` config (C10.3, C2.5), and the
GitHub ruleset on `main` (C10.4). As of 2026-12-08 all six repos have a ruleset
named `main`, read back with `gh api repos/djfiend/<repo>/rulesets/<id>`: active,
no bypass, deletion and force pushes blocked, merge only through a pull request
with a merge commit (`allowed_merge_methods: [merge]`), and the `check` status
required. Squash and rebase merging are off in every repo's settings.
The scaffolding pin and a repo's own contract answers are independent. v1.2.1
changes name validation, not rendered contract files, so the toolkit kept its
v1.2.0 contract answers until v1.3.0 added the git hooks; devops-templates and the library moved to v1.2.1 and then
v1.2.2 with `copier update`s that changed only `_commit`, because both track the
latest release.
Do not hand-edit answers to align these version numbers.

---

## 4. Change propagation

### 4a. A change to what repos contain (template change)

The most common cross-repo flow. Example: tightening a Claude Code deny rule, or
adding a gate step to the python project type.

```mermaid
sequenceDiagram
    autonumber
    participant AT as Agent<br/>(devops-templates worktree)
    participant T as devops-templates main
    participant J as Josh
    participant AK as Agent<br/>(toolkit worktree)
    participant K as linux-devops-workspace main
    participant P as Adopting repos

    AT->>AT: edit contract/ or project/ (+ includes/),<br/>tests, CHANGELOG
    AT->>AT: scripts/check.sh (9 steps)
    Note over AT,AK: optional: prove it in the toolkit BEFORE release<br/>DEVOPS_TEMPLATES_SRC=<templates worktree> scripts/check.sh
    J->>T: merge the PR with a merge commit<br/>(ruleset: check green)
    T-->>J: CI --strict green on merge commit
    J->>T: tag vX.Y.Z on that commit, push tag
    AK->>AK: bump TEMPLATES_REF, CHANGELOG,<br/>version (+ VALID_TYPES etc. for a new type)
    AK->>AK: scripts/check.sh (11 steps:<br/>every type scaffolded from the new tag)
    J->>K: merge the PR with a merge commit, verify merge CI,<br/>pull, tag, verify version/gate, push tag
    Note over J,K: host installation is a separate owner action<br/>uv tool install --force from the released tag
    loop each adopting repo (own chore/ worktree)
        J->>P: devops-update (or copier update --answers-file …)
        P-->>J: review diff, gate, wt doctor, PR merged with a merge commit
    end
```

Semver of the templates release tells adopters how much work step 9 is: **patch**
(fix, no answer changes) · **minor** (something new with a default) · **major**
(adopting repos must act — renamed/removed question, file moving managed→seeded).

### 4b. A change to the tooling only

Bug fix in `wt`, a new `devops-list` column, etc. Stays in linux-devops-workspace:
worktree → gate → handoff → Josh merges, tags, pushes → `uv tool install --force` on
each machine. No template release, no `devops-update`.

### 4c. A change to the rules

A new governance rule starts in the library (`GOVERNANCE.md`, decision log). If it is
something every adopting repo must meet, it is generalised into the contract doc in
devops-templates (and its files into `contract/`); if it is machine-checkable, `wt
doctor` gets the check in the toolkit. Order: library decision → contract doc + template
→ toolkit check → releases → adopters update.

### 4d. Adding a project type

```mermaid
flowchart TD
    subgraph T["devops-templates"]
        T1["copier.yml: add to project_type choices"] --> T2["project/: files via conditional path names"]
        T2 --> T3["includes/commands + conventions partials"]
        T3 --> T4["project/scripts/check.sh.jinja gate steps<br/>+ CI binary pins if needed"]
        T4 --> T5["render tests + scaffold-gates ALL_TYPES"]
        T5 --> T6["gate → release (minor)"]
    end
    subgraph K["linux-devops-workspace"]
        K1["VALID_TYPES (workspace.py)"] --> K2["_TYPE_SIGNATURES (cli/list_projects.py)"]
        K2 --> K3["PROJECT_TYPES (scripts/check.sh)"]
        K3 --> K4["bump TEMPLATES_REF; CI installs any new binary"]
        K4 --> K5["gate → release (minor)"]
    end
    T6 --> K1
```

---

## 5. Developing across both repos at once

To test an unreleased template change through the real toolkit, point the toolkit at
a local templates checkout. With no ref, a local source renders its `HEAD` including
uncommitted changes.

```mermaid
flowchart LR
    W1["devops-templates worktree<br/>(edits in progress)"] -- "DEVOPS_TEMPLATES_SRC=path" --> C1["devops-new --name scratch-x --type python<br/>--workspace /tmp/ws"]
    W1 -- "DEVOPS_TEMPLATES_SRC=path" --> C2["toolkit scripts/check.sh<br/>(all 6 types, devops-update round trip)"]
    W1 --> C3["templates scripts/scaffold-gates.sh --keep python"]
```

| Goal | Run (from) |
|---|---|
| Quick render of one layer | `copier copy --vcs-ref HEAD -d template=contract . /tmp/scratch-repo` (templates worktree) |
| Full layered scaffold, kept for inspection | `scripts/scaffold-gates.sh --keep python` (templates worktree) |
| Through the toolkit, throwaway workspace | `DEVOPS_TEMPLATES_SRC=<templates worktree> devops-new --name scratch-x --type python --workspace /tmp/ws` |
| Prove every type end to end | `DEVOPS_TEMPLATES_SRC=<templates worktree> scripts/check.sh` (toolkit worktree) |

Release discipline still applies: the toolkit's `TEMPLATES_REF` only ever names a
**released** templates tag.

---

## 6. Where does my change go?

| I want to… | Repo | Then |
|---|---|---|
| Change a file every adopting repo gets (`.wtconfig` keys, Claude rules, guard hook) | devops-templates `contract/` | release → bump pin → `devops-update` adopters |
| Change what a new python/bash/… project starts with | devops-templates `project/`, `includes/` | release → bump pin |
| Change a scaffold's gate steps | devops-templates `project/scripts/check.sh.jinja` | seeded: existing projects don't get it automatically — patch them by hand |
| Change the contract wording / add a rule | devops-templates `docs/multi-agent-ready-contract.md` (decision recorded in library) | toolkit `wt doctor` if machine-checkable |
| Fix or extend `wt` / `devops-*` | linux-devops-workspace | release, reinstall |
| Change one repo's gate, base branch or allow list | that repo: answers via `copier update --vcs-ref=:current: -d …` | no release |
| Change the rules agents follow | library `GOVERNANCE.md` | propagate as in § 4c |

---

## 7. Known gaps (2026-10-17)

| Gap | Tracked as |
|---|---|
| Existing projects not yet on the templates (`--clone`d repos) | backlog item 16 |
| Enforcement for non-Claude tools is review + gate only | W5 (items 4, 10) |
| Worktrees don't move between environments; absolute paths | W6 (item 6) |
| `wt land`, `wt status --json` | item 11 |
| devops-templates CI doesn't run `wt doctor` on scaffolds (possible now the toolkit is public) | follow-up; until then run it locally |
