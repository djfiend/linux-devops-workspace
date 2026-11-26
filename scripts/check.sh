#!/usr/bin/env bash
# scripts/check.sh — the repo's one verification gate (wt.gate in .wtconfig; contract C5).
#
# Must exit 0 before any handoff or merge. CI (.github/workflows/check.yml) runs this
# same script, so a local pass and a CI pass mean the same thing (C5.2).
#
# Steps (all run; the summary lists every failure):
#   1. python >= 3.10        the running interpreter ($PYTHON) is at least Python 3.10
#   2. ruff check            lint, explicit rule set in pyproject.toml [tool.ruff]
#   3. ruff format --check   formatting
#   4. shellcheck            shell scripts: scripts/, wt (src/devops_workspace/wt/), tests/wt/,
#                            .githooks/pre-merge-commit
#   5. actionlint            GitHub Actions workflows (.github/workflows/)
#   6. compile               every .py compiles under the running Python (no byte-code written)
#   7. guard-hook tests      .claude/hooks/tests and .githooks/tests (unittest, temp repos only)
#   8. wt suite              tests/wt/test_wt.sh (throwaway repos, isolated HOME)
#   9. package               uv build (wheel + sdist) → uv tool install the wheel into a temp
#                            tool dir under $PYTHON; every console script answers --help;
#                            version agrees across pyproject.toml, `wt --version` and any v* tag
#                            on HEAD
#  10. integration           with the INSTALLED console scripts, in a throwaway HOME (the real
#                            ~/devops is never touched): devops-init → devops-new for every
#                            type from the pinned templates release (--initial-commit) →
#                            --dry-run / --force / bad-name / identity checks → devops-update
#                            (dirty tree refused; no-op at the pinned ref; a real update to a
#                            newer local template tag with --commit) → devops-list → devops-test
#  11. scaffold gates        every project scaffolded in step 10: `wt doctor` 0 failed, then the
#                            scaffold's OWN scripts/check.sh, and the tree stays clean. A tool it
#                            needs that is missing here (bats, docker, terraform, tflint) is a
#                            SKIP; --strict (CI) makes it a failure
#
# Requirements: bash, git, python3 (>= 3.10), uv, and network access to GitHub and PyPI.
# The network only fetches pinned, versioned inputs (contract C5.2): the lint tools pinned
# below (run through uvx), the build backend and dependencies from pyproject.toml, and
# djfiend/devops-templates at the toolkit's pinned release (TEMPLATES_REF in
# src/devops_workspace/workspace.py), which steps 10-11 render. Every check runs on local
# files. To test an unreleased template, set DEVOPS_TEMPLATES_SRC to a local clone (its
# HEAD is used unless DEVOPS_TEMPLATES_REF says otherwise).
#
# Offline (contract C5.4): after one online run has filled the uv cache, --offline runs the
# gate with no network. It sets UV_OFFLINE=1, needs DEVOPS_TEMPLATES_SRC (a local clone that
# has the pinned tag; DEVOPS_TEMPLATES_REF defaults to that tag, so the result matches an
# online run), skips the one check that needs GitHub (devops-new from the default source,
# reported as SKIP) and passes --offline to every scaffold gate. Never with --strict.
#
# Usage: scripts/check.sh                       run the gate
#        scripts/check.sh --strict              scaffold gates fail on a skipped tool (CI)
#        DEVOPS_TEMPLATES_SRC=~/devops/dev/projects/devops-templates scripts/check.sh --offline
#                                               no network (CI never runs offline)
#        PYTHON=python3.10 scripts/check.sh     run it under a specific interpreter

set -euo pipefail

RUFF_VERSION="0.17.0"            # keep in step with pyproject.toml [tool.ruff]
SHELLCHECK_PY_VERSION="0.11.0.1" # PyPI wheel of ShellCheck 0.11.0
ACTIONLINT_PY_VERSION="1.7.12.25" # PyPI wheel of actionlint 1.7.12
PROJECT_TYPES=(python bash generic ansible docker terraform)

PYTHON="${PYTHON:-python3}"
STRICT=()
OFFLINE=()
for arg in "$@"; do
    case "$arg" in
        --strict) STRICT=(--strict) ;;
        --offline) OFFLINE=(--offline) ;;
        *)
            echo "usage: scripts/check.sh [--strict | --offline]" >&2
            exit 2
            ;;
    esac
done
if ((${#STRICT[@]} && ${#OFFLINE[@]})); then
    echo "check.sh: --offline cannot be combined with --strict (CI never runs offline; contract C5.4)" >&2
    exit 2
fi
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Scratch for the package and integration steps; the installed console scripts land in
# $BIN and integration runs them from there. Removed on exit.
WORK="$(mktemp -d)"
BIN="$WORK/bin"
trap 'rm -rf "$WORK"' EXIT
CONSOLE_SCRIPTS=(devops-init devops-new devops-update devops-test devops-list wt)

if [[ -t 1 ]]; then
    BOLD=$'\e[1m' GREEN=$'\e[32m' RED=$'\e[31m' RESET=$'\e[0m'
else
    BOLD="" GREEN="" RED="" RESET=""
fi

failed=()
passed=0

step() { # step <name> <command...>: run one gate step, record pass/fail, never abort
    local name="$1"
    shift
    printf '\n%s==> %s%s\n' "$BOLD" "$name" "$RESET"
    if "$@"; then
        printf '%sPASS%s  %s\n' "$GREEN" "$RESET" "$name"
        passed=$((passed + 1))
    else
        printf '%sFAIL%s  %s\n' "$RED" "$RESET" "$name"
        failed+=("$name")
    fi
}

require() { # require <command>: fail early with a clear message if a prerequisite is missing
    command -v "$1" >/dev/null 2>&1 || {
        printf '%scheck.sh: %s not found on PATH — see README § Prerequisites%s\n' "$RED" "$1" "$RESET" >&2
        exit 2
    }
}

ruff() { uvx --quiet "ruff@${RUFF_VERSION}" "$@"; }
shellcheck() { uvx --quiet --from "shellcheck-py==${SHELLCHECK_PY_VERSION}" shellcheck "$@"; }
actionlint() { uvx --quiet --from "actionlint-py==${ACTIONLINT_PY_VERSION}" actionlint "$@"; }

python_floor() {
    "$PYTHON" -c 'import sys; v = sys.version_info; print(f"Python {v.major}.{v.minor}.{v.micro}"); sys.exit(0 if v >= (3, 10) else 1)'
}

compile_all() {
    # Equivalent to `python -m compileall`, but compiles in memory: no __pycache__ in the tree.
    "$PYTHON" - <<'PY'
import pathlib, sys
skip = {".git", ".worktrees", "__pycache__"}
bad = 0
for f in sorted(pathlib.Path(".").rglob("*.py")):
    if skip & set(f.parts):
        continue
    try:
        compile(f.read_bytes(), str(f), "exec")
    except SyntaxError as e:
        print(f"  {f}:{e.lineno}: {e.msg}")
        bad += 1
sys.exit(1 if bad else 0)
PY
}

guard_hook_tests() {
    PYTHONDONTWRITEBYTECODE=1 "$PYTHON" -m unittest discover -s .claude/hooks/tests &&
        PYTHONDONTWRITEBYTECODE=1 "$PYTHON" -m unittest discover -s .githooks/tests
}

identity_checks() {
    # --initial-commit must resolve git identity the way `git commit` does
    # (devops_workspace.workspace.git_identity_configured). Runs inside integration's sandbox:
    # HOME is a temp dir and system config is off, so only what is set here counts.
    local ws="$1" sandbox="$2" proj
    local -a clean_env=(env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME
        -u GIT_COMMITTER_EMAIL -u EMAIL GIT_CONFIG_NOSYSTEM=1)

    # 1. Identity from environment variables only -> the initial commit is made.
    proj="$ws/projects/gate-ident-env"
    "${clean_env[@]}" GIT_AUTHOR_NAME="Gate Author" GIT_AUTHOR_EMAIL=author@example.invalid \
        GIT_COMMITTER_NAME="Gate Committer" GIT_COMMITTER_EMAIL=committer@example.invalid \
        "$BIN/devops-new" --name gate-ident-env --type generic --workspace "$ws" \
        --no-uv --initial-commit >"$sandbox/ident-env.log" 2>&1 ||
        { cat "$sandbox/ident-env.log"; return 1; }
    if ! git -C "$proj" rev-parse --verify -q HEAD >/dev/null; then
        cat "$sandbox/ident-env.log"
        echo "  identity (env only): no initial commit in $proj" >&2
        return 1
    fi
    echo "  devops-new --initial-commit, env-only identity: committed"

    # 2. No identity resolvable (user.useConfigOnly, nothing set) -> skipped with a
    #    warning, exit 0, no commit.
    proj="$ws/projects/gate-ident-none"
    "${clean_env[@]}" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=user.useConfigOnly \
        GIT_CONFIG_VALUE_0=true \
        "$BIN/devops-new" --name gate-ident-none --type generic --workspace "$ws" \
        --no-uv --initial-commit >"$sandbox/ident-none.log" 2>&1 ||
        { cat "$sandbox/ident-none.log"; return 1; }
    if git -C "$proj" rev-parse --verify -q HEAD >/dev/null ||
        ! grep -q "skipping the initial commit" "$sandbox/ident-none.log"; then
        cat "$sandbox/ident-none.log"
        echo "  identity (none): expected a skipped commit and a warning" >&2
        return 1
    fi
    echo "  devops-new --initial-commit, no identity: skipped with warning"
}

wt_suite() {
    # Prints every check; keep the gate output short: failures plus the summary line.
    local out rc=0
    out="$(bash tests/wt/test_wt.sh 2>&1)" || rc=$?
    grep -E "^  FAIL|^        " <<<"$out" || true
    tail -n 1 <<<"$out" | sed "s/^/  /"
    return $rc
}

package() {
    # Build exactly what a release ships, install it like a user would, and prove it runs.
    local version wheel cmd tag got tagged=""
    version="$(sed -n 's/^version = "\(.*\)".*/\1/p' pyproject.toml | head -n 1)"
    [[ -n $version ]] || { echo "  no version in pyproject.toml" >&2; return 1; }
    uv build --quiet --out-dir "$WORK/dist" >"$WORK/build.log" 2>&1 ||
        { cat "$WORK/build.log"; return 1; }
    wheel="$(ls "$WORK"/dist/*.whl)"
    echo "  built: $(basename "$wheel") + sdist"
    UV_TOOL_DIR="$WORK/tools" UV_TOOL_BIN_DIR="$BIN" \
        uv tool install --quiet --python "$PYTHON" "$wheel" >"$WORK/install.log" 2>&1 ||
        { cat "$WORK/install.log"; return 1; }
    for cmd in "${CONSOLE_SCRIPTS[@]}"; do
        "$BIN/$cmd" --help >/dev/null 2>&1 || { echo "  $cmd --help failed" >&2; return 1; }
    done
    echo "  installed (uv tool, $("$PYTHON" -c 'import platform; print("Python", platform.python_version())')): ${CONSOLE_SCRIPTS[*]} — all answer --help"
    got="$("$BIN/wt" --version)"
    [[ $got == "wt (devops-workspace $version)" ]] ||
        { echo "  wt --version says '$got', pyproject.toml says $version" >&2; return 1; }
    # A release tag must name the version it ships (decision 2026-10-13: static version + this check).
    while IFS= read -r tag; do
        [[ -n $tag ]] || continue
        [[ $tag == "v$version" ]] ||
            { echo "  HEAD is tagged $tag but pyproject.toml says $version" >&2; return 1; }
        tagged=" = tag $tag"
    done < <(git tag --points-at HEAD --list 'v*')
    echo "  version $version: pyproject.toml = wt --version$tagged"
}

retry() { # retry <tries> <command...>: for the few network operations (GitHub clones)
    local tries="$1" n=1
    shift
    until "$@"; do
        ((n >= tries)) && return 1
        echo "  (attempt $n failed — retrying)" >&2
        n=$((n + 1))
        sleep 3
    done
}

templates_ref() { # the toolkit's pinned devops-templates release
    sed -n 's/^TEMPLATES_REF = "\(.*\)"$/\1/p' src/devops_workspace/workspace.py
}

offline_setup() { # --offline: no network, so the templates come from a local clone at the pin
    local ref
    ref="$(templates_ref)"
    if [[ -z ${DEVOPS_TEMPLATES_SRC:-} || ! -d ${DEVOPS_TEMPLATES_SRC} ]]; then
        printf '%scheck.sh --offline: set DEVOPS_TEMPLATES_SRC to a local devops-templates clone (contract C5.4)%s\n' \
            "$RED" "$RESET" >&2
        exit 2
    fi
    export DEVOPS_TEMPLATES_REF="${DEVOPS_TEMPLATES_REF:-$ref}"
    if ! git -C "$DEVOPS_TEMPLATES_SRC" rev-parse -q --verify "${DEVOPS_TEMPLATES_REF}^{commit}" >/dev/null; then
        printf '%scheck.sh --offline: %s has no %s; fetch its tags while online (git fetch --tags)%s\n' \
            "$RED" "$DEVOPS_TEMPLATES_SRC" "$DEVOPS_TEMPLATES_REF" "$RESET" >&2
        exit 2
    fi
    # uv and uvx use only their cache; a missing tool or dependency fails instead of downloading.
    export UV_OFFLINE=1
    echo "offline: templates from $DEVOPS_TEMPLATES_SRC @ $DEVOPS_TEMPLATES_REF, UV_OFFLINE=1"
}

update_checks() {
    # devops-update against a scaffold: refuses the main checkout (contract C2.3) and a dirty
    # tree, is a no-op at the pinned ref, and with --commit brings both layers to a newer
    # template tag, one commit per layer — in a worktree, as AGENTS.md says.
    local ws="$1" sandbox="$2" ref proj wt tpl log
    ref="$(templates_ref)"
    proj="$ws/projects/gate-python"

    if "$BIN/devops-update" "$proj" >"$sandbox/update-main.log" 2>&1 ||
        ! grep -q "main checkout of a contract repo" "$sandbox/update-main.log"; then
        cat "$sandbox/update-main.log"
        echo "  devops-update: expected a refusal in the main checkout" >&2
        return 1
    fi
    echo "  devops-update in the main checkout: refused"

    wt="$proj/.worktrees/chore-update-check"
    git -C "$proj" worktree add -q -b chore/update-check "$wt" || return 1
    echo "dirty" >>"$wt/README.md"
    if "$BIN/devops-update" "$wt" >"$sandbox/update-dirty.log" 2>&1 ||
        ! grep -q "uncommitted changes" "$sandbox/update-dirty.log"; then
        cat "$sandbox/update-dirty.log"
        echo "  devops-update: expected a refusal on a dirty tree" >&2
        return 1
    fi
    git -C "$wt" checkout -q -- README.md
    echo "  devops-update, dirty tree: refused"

    "$BIN/devops-update" "$wt" >"$sandbox/update-noop.log" 2>&1 ||
        { cat "$sandbox/update-noop.log"; return 1; }
    if [[ -n "$(git -C "$wt" status --porcelain)" ]] ||
        [[ "$(grep -c ": no changes" "$sandbox/update-noop.log")" != 2 ]]; then
        cat "$sandbox/update-noop.log"
        echo "  devops-update at the pinned ref: expected no changes" >&2
        return 1
    fi
    # Nothing changed, so the branch is merged: leave the scaffold as it was.
    git -C "$proj" worktree remove "$wt" && git -C "$proj" branch -q -d chore/update-check || return 1
    echo "  devops-update at $ref (in a worktree): no changes, tree clean"

    # A newer release: a local templates clone at the pinned ref plus one managed-file change,
    # tagged v99.0.0. A scaffold from that clone, then devops-update --commit to v99.0.0.
    tpl="$sandbox/templates-update"
    git clone -q "$DEVOPS_TEMPLATES_SRC" "$tpl" || { echo "  could not clone the templates" >&2; return 1; }
    git -C "$tpl" checkout -q "${DEVOPS_TEMPLATES_REF:-HEAD}" || return 1
    proj="$ws/projects/gate-update"
    "$BIN/devops-new" --name gate-update --type bash --workspace "$ws" --templates-src "$tpl" \
        --templates-ref "${DEVOPS_TEMPLATES_REF:-HEAD}" --initial-commit >"$sandbox/new-update.log" 2>&1 ||
        { cat "$sandbox/new-update.log"; return 1; }
    printf '# gate: v99.0.0\n' >>"$tpl/project/.editorconfig"
    git -C "$tpl" commit -q -am "gate: managed-file change" && git -C "$tpl" tag v99.0.0
    wt="$proj/.worktrees/chore-update-templates"
    git -C "$proj" worktree add -q -b chore/update-templates "$wt" || return 1
    "$BIN/devops-update" "$wt" --commit --vcs-ref v99.0.0 >"$sandbox/update-commit.log" 2>&1 ||
        { cat "$sandbox/update-commit.log"; return 1; }
    log="$(git -C "$wt" log --format=%s)"
    if ! grep -q "# gate: v99.0.0" "$wt/.editorconfig" ||
        ! grep -q "^_commit: v99.0.0" "$wt/.copier-answers.project.yml" ||
        ! grep -q "^_commit: v99.0.0" "$wt/.copier-answers.contract.yml" ||
        ! grep -q "chore: update project layer to v99.0.0" <<<"$log" ||
        ! grep -q "chore: update contract layer to v99.0.0" <<<"$log" ||
        [[ -n "$(git -C "$wt" status --porcelain)" ]]; then
        cat "$sandbox/update-commit.log"
        git -C "$wt" log --oneline
        echo "  devops-update --commit: expected both layers at v99.0.0, one commit each" >&2
        return 1
    fi
    echo "  devops-update --commit to a newer tag: both layers updated, one commit each"
}

integration() {
    # Full bootstrap in a sandbox with the installed console scripts: HOME and the
    # workspace both live in a temp dir; the real ~/devops is never touched.
    local sandbox ws rc=0 ref t
    [[ -x $BIN/devops-init ]] || { echo "  package step did not install the console scripts" >&2; return 1; }
    sandbox="$WORK/sandbox"
    ws="$sandbox/devops/dev"
    ref="$(templates_ref)"
    mkdir -p "$sandbox"
    (
        # Each command below handles its own failure: `set -e` is ignored in a
        # subshell that sits on the left of `||`.
        # Keep uv's cache and managed Pythons across the HOME switch (no re-downloads).
        UV_CACHE_DIR="$(uv cache dir)" UV_PYTHON_INSTALL_DIR="$(uv python dir)"
        export UV_CACHE_DIR UV_PYTHON_INSTALL_DIR HOME="$sandbox" PYTHONDONTWRITEBYTECODE=1
        # A commit identity for the scaffolds and the templates clone (identity_checks
        # clears it for its own runs).
        export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=gate GIT_AUTHOR_EMAIL=gate@example.invalid
        export GIT_COMMITTER_NAME=gate GIT_COMMITTER_EMAIL=gate@example.invalid
        "$BIN/devops-init" --workspace "$ws" >"$sandbox/init.log" 2>&1 ||
            { cat "$sandbox/init.log"; exit 1; }
        echo "  devops-init: ok"
        # The default source (GitHub @ the pinned ref) is exercised once, below; every other
        # scaffold renders from one local clone of it, so the step makes one network clone
        # instead of a dozen. DEVOPS_TEMPLATES_SRC set by the caller (an unreleased template,
        # or offline) replaces both.
        if ((${#OFFLINE[@]})); then
            echo "  SKIP  devops-new from the default source (GitHub @ $ref): --offline"
        elif [[ -z ${DEVOPS_TEMPLATES_SRC:-} ]]; then
            retry 3 git clone -q --branch "$ref" https://github.com/djfiend/devops-templates.git \
                "$sandbox/templates-pinned" || { echo "  could not clone devops-templates @ $ref" >&2; exit 1; }
            export DEVOPS_TEMPLATES_SRC="$sandbox/templates-pinned" DEVOPS_TEMPLATES_REF="$ref"
            retry 3 env -u DEVOPS_TEMPLATES_SRC -u DEVOPS_TEMPLATES_REF \
                "$BIN/devops-new" --name gate-url --type generic --workspace "$ws" --no-git --force \
                >"$sandbox/new-url.log" 2>&1 || { cat "$sandbox/new-url.log"; exit 1; }
            grep -q "^_commit: $ref$" "$ws/projects/gate-url/.copier-answers.project.yml" ||
                { cat "$sandbox/new-url.log"; echo "  gate-url: not rendered from $ref" >&2; exit 1; }
            echo "  devops-new from the default source (GitHub @ $ref): ok"
        else
            echo "  note: devops-new from the default source not exercised (DEVOPS_TEMPLATES_SRC is set)"
        fi
        echo "  templates for the rest: $DEVOPS_TEMPLATES_SRC @ ${DEVOPS_TEMPLATES_REF:-HEAD}"
        for t in "${PROJECT_TYPES[@]}"; do
            "$BIN/devops-new" --name "gate-$t" --type "$t" --workspace "$ws" \
                --description "Gate scaffold ($t)." --initial-commit \
                >"$sandbox/new-$t.log" 2>&1 || { cat "$sandbox/new-$t.log"; exit 1; }
            [[ "$(git -C "$ws/projects/gate-$t" symbolic-ref --short HEAD)" == main ]] &&
                git -C "$ws/projects/gate-$t" rev-parse -q --verify HEAD >/dev/null ||
                { cat "$sandbox/new-$t.log"; echo "  gate-$t: no initial commit on main" >&2; exit 1; }
            # Contract C10.3 / C2.5: the local config devops-new sets (not versioned).
            [[ "$(git -C "$ws/projects/gate-$t" config --get core.hooksPath)" == .githooks &&
                "$(git -C "$ws/projects/gate-$t" config --get merge.ff)" == false &&
                "$(git -C "$ws/projects/gate-$t" config --get pull.ff)" == only ]] ||
                { cat "$sandbox/new-$t.log"; echo "  gate-$t: local contract config not set" >&2; exit 1; }
            echo "  devops-new --type $t: rendered, committed, contract config set"
        done

        "$BIN/devops-new" --name gate-dry --type python --workspace "$ws" --dry-run \
            >"$sandbox/new-dry.log" 2>&1 || { cat "$sandbox/new-dry.log"; exit 1; }
        [[ ! -e $ws/projects/gate-dry ]] ||
            { cat "$sandbox/new-dry.log"; echo "  --dry-run created files" >&2; exit 1; }
        echo "  devops-new --dry-run: nothing written"

        mkdir -p "$ws/projects/gate-force"
        echo "# mine" >"$ws/projects/gate-force/README.md"
        "$BIN/devops-new" --name gate-force --type generic --workspace "$ws" --no-git \
            >"$sandbox/new-noforce.log" 2>&1 &&
            { cat "$sandbox/new-noforce.log"; echo "  existing dir without --force: accepted" >&2; exit 1; }
        "$BIN/devops-new" --name gate-force --type generic --workspace "$ws" --no-git --force \
            >"$sandbox/new-force.log" 2>&1 || { cat "$sandbox/new-force.log"; exit 1; }
        [[ "$(cat "$ws/projects/gate-force/README.md")" == "# mine" && -f $ws/projects/gate-force/.wtconfig ]] ||
            { cat "$sandbox/new-force.log"; echo "  --force: expected README kept, missing files added" >&2; exit 1; }
        echo "  devops-new on an existing dir: refused; --force adds missing files, keeps README"

        "$BIN/devops-new" --name Bad_Name --type generic --workspace "$ws" --no-git \
            >"$sandbox/new-bad.log" 2>&1 &&
            { cat "$sandbox/new-bad.log"; echo "  non-kebab name: accepted" >&2; exit 1; }
        echo "  devops-new --name Bad_Name: refused (kebab-case)"

        identity_checks "$ws" "$sandbox" || exit 1
        DEVOPS_NEW="$BIN/devops-new" "$PYTHON" tests/test_new_project.py || exit 1
        update_checks "$ws" "$sandbox" || exit 1

        "$BIN/devops-list" --workspace "$ws" >"$sandbox/list.log" 2>&1 ||
            { cat "$sandbox/list.log"; exit 1; }
        for t in "${PROJECT_TYPES[@]}"; do
            grep -Eq "gate-$t +$t" "$sandbox/list.log" ||
                { cat "$sandbox/list.log"; echo "  devops-list: gate-$t not listed as $t" >&2; exit 1; }
        done
        echo "  devops-list: every scaffold listed with its type"
        "$BIN/devops-test" --workspace "$ws" >"$sandbox/test.log" 2>&1 ||
            { cat "$sandbox/test.log"; exit 1; }
        tail -n 1 "$sandbox/test.log" | sed 's/^/  devops-test:/'
    ) || rc=$?
    return $rc
}

scaffold_gates() {
    # Every scaffold from integration: contract check, its own gate, clean tree afterwards.
    local ws="$WORK/sandbox/devops/dev" t proj rc=0 out uv_cache uv_python
    # Resolve uv's cache and managed-Python dirs under the REAL HOME, before the HOME switch
    # below (an assignment prefix is visible to the expansions after it), so the scaffold
    # gates reuse them instead of filling a throwaway cache (and --offline finds the tools).
    uv_cache="$(uv cache dir)"
    uv_python="$(uv python dir)"
    [[ -d $ws/projects/gate-python ]] || { echo "  integration did not create the scaffolds" >&2; return 1; }
    for t in "${PROJECT_TYPES[@]}"; do
        proj="$ws/projects/gate-$t"
        printf '  %-10s' "$t"
        if ! out="$(cd "$proj" && "$BIN/wt" doctor 2>&1)"; then
            printf 'wt doctor FAILED\n%s\n' "$out"
            rc=1
            continue
        fi
        printf '%s · ' "$(tail -n 1 <<<"$out")"
        if ! out="$(cd "$proj" && HOME="$WORK/sandbox" UV_CACHE_DIR="$uv_cache" \
            UV_PYTHON_INSTALL_DIR="$uv_python" scripts/check.sh "${STRICT[@]}" "${OFFLINE[@]}" 2>&1)"; then
            printf 'gate FAILED\n%s\n' "$out"
            rc=1
            continue
        fi
        printf '%s' "$(tail -n 1 <<<"$out")"
        if [[ -n "$(git -C "$proj" status --porcelain)" ]]; then
            printf ' · tree DIRTY:\n%s\n' "$(git -C "$proj" status --porcelain)"
            rc=1
            continue
        fi
        printf ' · clean\n'
    done
    return $rc
}

require git
require uv
require "$PYTHON"

printf '%scheck.sh%s — %s @ %s%s\n' "$BOLD" "$RESET" "$(basename "$REPO_ROOT")" \
    "$(git rev-parse --short HEAD 2>/dev/null || echo '?')" "${STRICT[*]:+ (strict)}${OFFLINE[*]:+ (offline)}"
if ((${#OFFLINE[@]})); then
    offline_setup
fi

step "python >= 3.10"     python_floor
step "ruff check"         ruff check --no-cache .
step "ruff format"        ruff format --no-cache --check .
step "shellcheck"         shellcheck scripts/*.sh src/devops_workspace/wt/wt.sh tests/wt/*.sh .githooks/pre-merge-commit
step "actionlint"         actionlint
step "compile"            compile_all
step "guard-hook tests"   guard_hook_tests
step "wt suite"           wt_suite
step "package"            package
step "integration"        integration
step "scaffold gates"     scaffold_gates

total=$((passed + ${#failed[@]}))
if ((${#failed[@]})); then
    printf '\n%sGATE FAILED%s — %d of %d steps failed: %s\n' "$RED$BOLD" "$RESET" "${#failed[@]}" "$total" "${failed[*]}"
    exit 1
fi
printf '\n%sGATE PASSED%s — %d/%d steps\n' "$GREEN$BOLD" "$RESET" "$passed" "$total"
