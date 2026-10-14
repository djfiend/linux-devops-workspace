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
#   8. integration           init_workspace → new_project (every type, plus --initial-commit
#                            identity checks) → test_workspace,
#                            in a throwaway HOME; the real ~/devops is never touched
#
# Requirements: bash, git, python3 (>= 3.10), uv. Lint tools are pinned below and run
# through uvx. The first run downloads them into the uv cache; after that the gate
# needs no network (set UV_OFFLINE=1 to enforce that).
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
    # (lib/workspace.py git_identity_configured). Runs inside integration's sandbox:
    # HOME is a temp dir and system config is off, so only what is set here counts.
    local ws="$1" sandbox="$2" proj
    local -a clean_env=(env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME
        -u GIT_COMMITTER_EMAIL -u EMAIL GIT_CONFIG_NOSYSTEM=1)

    # 1. Identity from environment variables only -> the initial commit is made.
    proj="$ws/projects/gate-ident-env"
    "${clean_env[@]}" GIT_AUTHOR_NAME="Gate Author" GIT_AUTHOR_EMAIL=author@example.invalid \
        GIT_COMMITTER_NAME="Gate Committer" GIT_COMMITTER_EMAIL=committer@example.invalid \
        "$PYTHON" new_project.py --name gate-ident-env --type generic --workspace "$ws" \
        --no-uv --initial-commit >"$sandbox/ident-env.log" 2>&1 ||
        { cat "$sandbox/ident-env.log"; return 1; }
    if ! git -C "$proj" rev-parse --verify -q HEAD >/dev/null; then
        cat "$sandbox/ident-env.log"
        echo "  identity (env only): no initial commit in $proj" >&2
        return 1
    fi
    echo "  new_project.py --initial-commit, env-only identity: committed"

    # 2. No identity resolvable (user.useConfigOnly, nothing set) -> skipped with a
    #    warning, exit 0, no commit.
    proj="$ws/projects/gate-ident-none"
    "${clean_env[@]}" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=user.useConfigOnly \
        GIT_CONFIG_VALUE_0=true \
        "$PYTHON" new_project.py --name gate-ident-none --type generic --workspace "$ws" \
        --no-uv --initial-commit >"$sandbox/ident-none.log" 2>&1 ||
        { cat "$sandbox/ident-none.log"; return 1; }
    if git -C "$proj" rev-parse --verify -q HEAD >/dev/null ||
        ! grep -q "skipping the initial commit" "$sandbox/ident-none.log"; then
        cat "$sandbox/ident-none.log"
        echo "  identity (none): expected a skipped commit and a warning" >&2
        return 1
    fi
    echo "  new_project.py --initial-commit, no identity: skipped with warning"
}

wt_suite() {
    # Prints every check; keep the gate output short: failures plus the summary line.
    local out rc=0
    out="$(bash tests/wt/test_wt.sh 2>&1)" || rc=$?
    grep -E "^  FAIL|^        " <<<"$out" || true
    tail -n 1 <<<"$out" | sed "s/^/  /"
    return $rc
}

integration() {
    # Full bootstrap in a sandbox: HOME and the workspace both live in a temp dir.
    local sandbox ws rc=0
    sandbox="$(mktemp -d)"
    ws="$sandbox/devops/dev"
    (
        # Each command below handles its own failure: `set -e` is ignored in a
        # subshell that sits on the left of `||`.
        export HOME="$sandbox" PYTHONDONTWRITEBYTECODE=1
        echo "  sandbox: $sandbox"
        "$PYTHON" init_workspace.py --workspace "$ws" >"$sandbox/init.log" 2>&1 ||
            { cat "$sandbox/init.log"; exit 1; }
        echo "  init_workspace.py: ok"
        for t in "${PROJECT_TYPES[@]}"; do
            "$PYTHON" new_project.py --name "gate-$t" --type "$t" --workspace "$ws" \
                --no-uv --no-git >"$sandbox/new-$t.log" 2>&1 ||
                { cat "$sandbox/new-$t.log"; exit 1; }
            echo "  new_project.py --type $t: ok"
        done
        identity_checks "$ws" "$sandbox" || exit 1
        "$PYTHON" test_workspace.py --workspace "$ws" >"$sandbox/test.log" 2>&1 ||
            { cat "$sandbox/test.log"; exit 1; }
        tail -n 1 "$sandbox/test.log" | sed 's/^/  test_workspace.py:/'
    ) || rc=$?
    rm -rf "$sandbox"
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
step "integration"        integration

total=$((passed + ${#failed[@]}))
if ((${#failed[@]})); then
    printf '\n%sGATE FAILED%s — %d of %d steps failed: %s\n' "$RED$BOLD" "$RESET" "${#failed[@]}" "$total" "${failed[*]}"
    exit 1
fi
printf '\n%sGATE PASSED%s — %d/%d steps\n' "$GREEN$BOLD" "$RESET" "$passed" "$total"
