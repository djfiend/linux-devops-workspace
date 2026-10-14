#!/usr/bin/env bash
# scripts/check.sh — the repo's one verification gate (wt.gate in .wtconfig; contract C5).
#
# Must exit 0 before any handoff or merge. CI (.github/workflows/check.yml) runs this
# same script, so a local pass and a CI pass mean the same thing (C5.2).
#
# Steps (all run; the summary lists every failure):
#   1. ruff check            lint, explicit rule set in pyproject.toml [tool.ruff]
#   2. ruff format --check   formatting
#   3. shellcheck            shell scripts: scripts/, wt (src/devops_workspace/wt/), tests/wt/
#   4. actionlint            GitHub Actions workflows (.github/workflows/)
#   5. compile               every .py compiles under the running Python (no byte-code written)
#   6. guard-hook tests      .claude/hooks/tests (unittest, temp repos only)
#   7. wt suite              tests/wt/test_wt.sh (throwaway repos, isolated HOME)
#   8. package               uv build (wheel + sdist) → uv tool install the wheel into a temp
#                            tool dir under $PYTHON; every console script answers --help;
#                            version agrees across pyproject.toml, `wt --version` and any v* tag
#                            on HEAD
#   9. integration           with the INSTALLED console scripts: devops-init → devops-new (every
#                            type, plus --initial-commit identity checks) → devops-test; plus one
#                            run of a deprecated root shim,
#                            in a throwaway HOME; the real ~/devops is never touched
#
# Requirements: bash, git, python3 (>= 3.10), uv. Lint tools are pinned below and run
# through uvx; the build backend (hatchling) comes from pyproject.toml. The first run
# downloads them into the uv cache; after that the gate needs no network (set
# UV_OFFLINE=1 to enforce that).
#
# Usage: scripts/check.sh            run the gate
#        PYTHON=python3.10 scripts/check.sh   run it under a specific interpreter

set -euo pipefail

RUFF_VERSION="0.17.0"            # keep in step with pyproject.toml [tool.ruff]
SHELLCHECK_PY_VERSION="0.11.0.1" # PyPI wheel of ShellCheck 0.11.0
ACTIONLINT_PY_VERSION="1.7.12.25" # PyPI wheel of actionlint 1.7.12
PROJECT_TYPES=(python bash generic ansible docker terraform)

PYTHON="${PYTHON:-python3}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

# Scratch for the package and integration steps; the installed console scripts land in
# $BIN and integration runs them from there. Removed on exit.
WORK="$(mktemp -d)"
BIN="$WORK/bin"
trap 'rm -rf "$WORK"' EXIT
CONSOLE_SCRIPTS=(devops-init devops-new devops-test devops-list wt)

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
    PYTHONDONTWRITEBYTECODE=1 "$PYTHON" -m unittest discover -s .claude/hooks/tests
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

integration() {
    # Full bootstrap in a sandbox with the installed console scripts: HOME and the
    # workspace both live in a temp dir; the real ~/devops is never touched.
    local sandbox ws rc=0
    [[ -x $BIN/devops-init ]] || { echo "  package step did not install the console scripts" >&2; return 1; }
    sandbox="$WORK/sandbox"
    ws="$sandbox/devops/dev"
    mkdir -p "$sandbox"
    (
        # Each command below handles its own failure: `set -e` is ignored in a
        # subshell that sits on the left of `||`.
        export HOME="$sandbox" PYTHONDONTWRITEBYTECODE=1
        "$BIN/devops-init" --workspace "$ws" >"$sandbox/init.log" 2>&1 ||
            { cat "$sandbox/init.log"; exit 1; }
        echo "  devops-init: ok"
        for t in "${PROJECT_TYPES[@]}"; do
            "$BIN/devops-new" --name "gate-$t" --type "$t" --workspace "$ws" \
                --no-uv --no-git >"$sandbox/new-$t.log" 2>&1 ||
                { cat "$sandbox/new-$t.log"; exit 1; }
            echo "  devops-new --type $t: ok"
        done
        identity_checks "$ws" "$sandbox" || exit 1
        # The deprecated root shims still work from a source checkout (removed in v5).
        "$PYTHON" "$REPO_ROOT/list_projects.py" --workspace "$ws" >"$sandbox/shim.log" 2>&1 &&
            grep -q "deprecated" "$sandbox/shim.log" ||
            { cat "$sandbox/shim.log"; exit 1; }
        echo "  root shim (list_projects.py): runs, prints the deprecation note"
        "$BIN/devops-test" --workspace "$ws" >"$sandbox/test.log" 2>&1 ||
            { cat "$sandbox/test.log"; exit 1; }
        tail -n 1 "$sandbox/test.log" | sed 's/^/  devops-test:/'
    ) || rc=$?
    return $rc
}

require git
require uv
require "$PYTHON"

printf '%scheck.sh%s — %s @ %s\n' "$BOLD" "$RESET" "$(basename "$REPO_ROOT")" "$(git rev-parse --short HEAD 2>/dev/null || echo '?')"

step "python >= 3.10"     python_floor
step "ruff check"         ruff check --no-cache .
step "ruff format"        ruff format --no-cache --check .
step "shellcheck"         shellcheck scripts/*.sh src/devops_workspace/wt/wt.sh tests/wt/*.sh
step "actionlint"         actionlint
step "compile"            compile_all
step "guard-hook tests"   guard_hook_tests
step "wt suite"           wt_suite
step "package"            package
step "integration"        integration

total=$((passed + ${#failed[@]}))
if ((${#failed[@]})); then
    printf '\n%sGATE FAILED%s — %d of %d steps failed: %s\n' "$RED$BOLD" "$RESET" "${#failed[@]}" "$total" "${failed[*]}"
    exit 1
fi
printf '\n%sGATE PASSED%s — %d/%d steps\n' "$GREEN$BOLD" "$RESET" "$passed" "$total"
