#!/usr/bin/env bash
# test_wt.sh — regression suite for wt (src/devops_workspace/wt/wt.sh).
#
#   tests/wt/test_wt.sh                      test the wt.sh in this source tree
#   WT=/path/to/wt.sh tests/wt/test_wt.sh    test another copy (e.g. an older version, for before/after)
#   KEEP=1 tests/wt/test_wt.sh               keep the scratch directory for inspection
#
# Everything runs in throwaway repos under a fresh mktemp directory with an isolated HOME and git
# config. It never touches the repo it lives in. Exit 0 = all checks passed, 1 = at least one failed.
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WT=$(realpath "${WT:-$HERE/../../src/devops_workspace/wt/wt.sh}")
[[ -f $WT ]] || { echo "wt.sh not found: $WT" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/wt-test.XXXXXX")
cleanup() { chmod -R u+rwx "$T" 2>/dev/null; if [[ ${KEEP:-0} == 1 ]]; then echo "kept: $T"; else rm -rf "$T"; fi; }
trap cleanup EXIT

# Isolated git identity/config: no user or system config leaks in, nothing leaks out.
export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=wt-test GIT_AUTHOR_EMAIL=wt-test@example.invalid
export GIT_COMMITTER_NAME=wt-test GIT_COMMITTER_EMAIL=wt-test@example.invalid
unset WT_SCAN_ROOT WT_STALE_DAYS GIT_DIR GIT_WORK_TREE
mkdir -p "$HOME"
git config --global init.defaultBranch main
git config --global advice.detachedHead false

PASS=0 FAIL=0 SKIP=0 OUT="" RC=0
run()   { OUT=$("$@" 2>&1); RC=$?; }                         # run a command, capture output + rc
wt()    { local d=$1; shift; (cd "$d" && bash "$WT" "$@"); }  # run wt.sh from inside directory $1
pass()  { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
fail()  { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; printf '        rc=%s output:\n' "$RC"
          local l; while IFS= read -r l; do printf '        | %s\n' "$l"; done <<<"$OUT"; }
skip()  { SKIP=$((SKIP + 1)); printf '  skip  %s\n' "$1"; }
rc_is() { if [[ $RC == "$2" ]]; then pass "$1"; else fail "$1 (expected rc=$2)"; fi; }
rc_not0() { if [[ $RC != 0 ]]; then pass "$1"; else fail "$1 (expected non-zero rc)"; fi; }
has()   { if grep -qF -- "$2" <<<"$OUT"; then pass "$1"; else fail "$1 (missing: $2)"; fi; }
hasnt() { if ! grep -qF -- "$2" <<<"$OUT"; then pass "$1"; else fail "$1 (unexpected: $2)"; fi; }
check() { local d=$1; shift; if "$@"; then pass "$d"; else fail "$d"; fi; }
section() { printf '\n== %s\n' "$1"; }

# mkrepo <dir>: a repo on main with one commit and .worktrees/ ignored.
mkrepo() {
  mkdir -p "$1" && git -C "$1" init -q &&
  printf '.worktrees/\n' > "$1/.gitignore" && echo init > "$1/README.md" &&
  git -C "$1" add .gitignore README.md && git -C "$1" commit -qm init
}
commit_in() { echo "$2" >> "$1/f-$2" && git -C "$1" add "f-$2" && git -C "$1" commit -qm "c $2"; }
merge_noff() { git -C "$1" merge -q --no-ff -m "merge $2" "$2"; }
wtcount() { git -C "$1" worktree list --porcelain | grep -c '^worktree '; }

printf 'wt.sh under test: %s\n' "$WT"
printf 'bash %s | %s | %s\n' "${BASH_VERSION}" "$(git --version)" "$(uname -sr)"

# ---------------------------------------------------------------------------------------------
section "new / path"
R=$T/r-basic; mkrepo "$R"
run wt "$R" new add/alpha;           rc_is "new creates a worktree" 0
check "new prints the worktree path" [ "$(tail -n1 <<<"$OUT")" = "$R/.worktrees/add-alpha" ]
check "worktree directory exists" [ -d "$R/.worktrees/add-alpha" ]
run wt "$R" path add/alpha;          check "path prints the same path" [ "$OUT" = "$R/.worktrees/add-alpha" ]
run wt "$R" new Bad_Name;            rc_not0 "new rejects a malformed branch name"
run wt "$R" new add/alpha;           rc_not0 "new refuses an existing worktree"
run wt "$R/.worktrees/add-alpha" new add/beta; rc_is "new works from inside a worktree" 0
check "...and creates it under the MAIN checkout" [ -d "$R/.worktrees/add-beta" ]
R2=$T/r-noignore; mkdir -p "$R2"; git -C "$R2" init -q; echo x > "$R2/x"; git -C "$R2" add x; git -C "$R2" commit -qm x
run wt "$R2" new add/x;              rc_not0 "new refuses when .worktrees/ is not git-ignored"

# ---------------------------------------------------------------------------------------------
section "status: basic states"
R=$T/r-states; mkrepo "$R"
run wt "$R" status --strict;         rc_is "clean repo: --strict exits 0" 0; has "clean repo: says clean" "--strict: clean"
wt "$R" new add/fresh >/dev/null 2>&1
run wt "$R" status --strict;         rc_is "fresh +0 worktree is not flagged" 0
echo dirt > "$R/.worktrees/add-fresh/dirt"
run wt "$R" status;                  rc_is "dirty worktree: plain status exits 0" 0; has "dirty worktree flagged" "DIRTY(1)"
run wt "$R" status --strict;         rc_is "dirty worktree: --strict exits 1" 1
rm "$R/.worktrees/add-fresh/dirt"
echo dirt > "$R/dirt"
run wt "$R" status --strict;         rc_is "dirty main checkout: --strict exits 1" 1; has "dirty main checkout flagged" "uncommitted change(s) in main checkout"
rm "$R/dirt"
git -C "$R" switch -q -c side
run wt "$R" status;                  has "main checkout on wrong branch flagged" "main checkout is on 'side'"
git -C "$R" switch -q main
wt "$R" new add/old >/dev/null 2>&1
( cd "$R/.worktrees/add-old" && echo o > o && git add o &&
  GIT_COMMITTER_DATE="@$(( $(date +%s) - 10*86400 ))" GIT_AUTHOR_DATE="@$(( $(date +%s) - 10*86400 ))" git commit -qm old )
run wt "$R" status;                  has "old tip flagged STALE" "STALE(10d)"
run env WT_STALE_DAYS=30 bash -c "cd '$R' && bash '$WT' status"; hasnt "WT_STALE_DAYS raises the threshold" "STALE("
git -C "$R" branch parked-x; commit_in "$R" base1; git -C "$R" switch -q parked-x; commit_in "$R" p1; git -C "$R" switch -q main
git -C "$R" branch -m parked-x park/x
run wt "$R" status --strict;         rc_is "parked branch: --strict exits 1" 1; has "parked branch reported" "park/x"

# ---------------------------------------------------------------------------------------------
section "status: merged detection (--no-ff) and the fast-forward blind spot"
R=$T/r-merge; mkrepo "$R"
wt "$R" new add/done >/dev/null 2>&1; commit_in "$R/.worktrees/add-done" d1; merge_noff "$R" add/done
run wt "$R" status --strict;         rc_is "merged worktree: --strict exits 1" 1; has "merged worktree flagged" "MERGED -> wt rm add/done"
git -C "$R" branch add/nowt; git -C "$R" switch -q add/nowt; commit_in "$R" n1; git -C "$R" switch -q main; merge_noff "$R" add/nowt
run wt "$R" status;                  has "merged branch without worktree reported" "remove: wt rm add/nowt"
R=$T/r-ff; mkrepo "$R"
git -C "$R" branch add/ff; git -C "$R" switch -q add/ff; commit_in "$R" ff1; git -C "$R" switch -q main; git -C "$R" merge -q --ff-only add/ff
run wt "$R" status --strict;         rc_is "ff-merged branch is invisible (documented limit, unchanged)" 0
hasnt "...and not reported as merged" "add/ff"

# ---------------------------------------------------------------------------------------------
section "rm"
R=$T/r-rm; mkrepo "$R"
wt "$R" new add/m >/dev/null 2>&1; commit_in "$R/.worktrees/add-m" m1; merge_noff "$R" add/m
run wt "$R" rm add/m;                rc_is "rm merged worktree succeeds" 0
check "...worktree removed" [ ! -d "$R/.worktrees/add-m" ]
check "...branch removed" bash -c "! git -C '$R' rev-parse -q --verify refs/heads/add/m >/dev/null"
wt "$R" new add/d >/dev/null 2>&1; echo x > "$R/.worktrees/add-d/x"
run wt "$R" rm add/d;                rc_not0 "rm refuses a dirty worktree"; check "...dirty worktree kept" [ -d "$R/.worktrees/add-d" ]
rm "$R/.worktrees/add-d/x"
wt "$R" new add/u >/dev/null 2>&1; commit_in "$R/.worktrees/add-u" u1
run wt "$R" rm add/u;                rc_not0 "rm refuses an unmerged worktree (audit finding 5)"; has "...says why" "is not merged into 'main'"
check "...unmerged worktree kept" [ -d "$R/.worktrees/add-u" ]
check "...unmerged branch still exists" git -C "$R" rev-parse -q --verify refs/heads/add/u
check "...still registered" bash -c "git -C '$R' worktree list --porcelain | grep -q 'add-u'"
git -C "$R" worktree add -q --detach "$R/.worktrees/det" add/u
run wt "$R" rm det;                  rc_not0 "rm refuses a detached worktree whose commit is not on main"; check "...kept" [ -d "$R/.worktrees/det" ]
git -C "$R" worktree add -q --detach "$R/.worktrees/det-ok" main
run wt "$R" rm det-ok;               rc_is "rm removes a detached worktree whose commit is on main" 0
git -C "$R" branch add/nwu; git -C "$R" switch -q add/nwu; commit_in "$R" nwu; git -C "$R" switch -q main
run wt "$R" rm add/nwu;              rc_not0 "rm of an unmerged branch with no worktree refuses (never -D)"
check "...unmerged branch kept" git -C "$R" rev-parse -q --verify refs/heads/add/nwu
git -C "$R" branch add/bo; git -C "$R" switch -q add/bo; commit_in "$R" bo; git -C "$R" switch -q main; merge_noff "$R" add/bo
run wt "$R" rm add/bo;               rc_is "rm merged branch with no worktree by full name" 0
run wt "$R" rm nosuchslug;           rc_not0 "rm of a bare slug with no worktree errors"

# Backlog item 14: status's "remove:" hint must be a command rm accepts — also for single-word branches.
R=$T/r-rm14; mkrepo "$R"
git -C "$R" branch dev; git -C "$R" switch -q dev; commit_in "$R" dv; git -C "$R" switch -q main; merge_noff "$R" dev
run wt "$R" status;                  has "merged single-word branch reported" "remove: wt rm dev"
run wt "$R" rm dev;                  rc_is "rm accepts a single-word branch name (item 14)" 0
check "...single-word branch removed" bash -c "! git -C '$R' rev-parse -q --verify refs/heads/dev >/dev/null"
run wt "$R" rm main;                 rc_not0 "rm refuses the base branch by name"
check "...base branch still exists" git -C "$R" rev-parse -q --verify refs/heads/main
git -C "$R" branch hotfix; git -C "$R" switch -q hotfix; commit_in "$R" hf; git -C "$R" switch -q main
run wt "$R" rm hotfix;               rc_not0 "rm of an unmerged single-word branch refuses (never -D)"
check "...unmerged single-word branch kept" git -C "$R" rev-parse -q --verify refs/heads/hotfix
run wt "$R" rm 'bad..name';          rc_not0 "rm rejects an invalid branch name"
# Worktree rows: the hint names what rm resolves.
git -C "$R" worktree add -q -b add/zz "$R/.worktrees/odd" main; commit_in "$R/.worktrees/odd" zz; merge_noff "$R" add/zz
run wt "$R" status;                  has "dir name != branch slug: hint names the dir" "MERGED -> wt rm odd"
run wt "$R" rm odd;                  rc_is "...and that hint works" 0
check "...its branch removed" bash -c "! git -C '$R' rev-parse -q --verify refs/heads/add/zz >/dev/null"
git -C "$R" worktree add -q -b add/out "$T/r-rm14-outside" main; commit_in "$T/r-rm14-outside" ot; merge_noff "$R" add/out
run wt "$R" status;                  has "worktree outside .worktrees/: no wt rm hint" "outside .worktrees/ — remove with: git worktree remove $T/r-rm14-outside"
hasnt "...and no unusable wt rm hint" "MERGED -> wt rm add/out"

# ---------------------------------------------------------------------------------------------
section "rm: locked worktrees and worktrees registered under another environment's path"
# Locked, same environment.
R=$T/r-rmlock; mkrepo "$R"
wt "$R" new add/lk >/dev/null 2>&1; commit_in "$R/.worktrees/add-lk" l1; merge_noff "$R" add/lk
git -C "$R" worktree lock --reason "Cowork session S1" "$R/.worktrees/add-lk"
run wt "$R" status;                  has "locked merged worktree: hint includes --unlock" "MERGED -> wt rm --unlock add/lk"
run wt "$R" rm add/lk;               rc_not0 "rm refuses a locked worktree without --unlock"
has "...names the lock reason" "Cowork session S1"; has "...and the exact retry" "wt rm --unlock add/lk"
check "...worktree kept" [ -d "$R/.worktrees/add-lk" ]
check "...still locked" bash -c "git -C '$R' worktree list --porcelain | grep -q '^locked'"
run wt "$R" rm --unlock add/lk;      rc_is "rm --unlock removes a clean locked worktree" 0
check "...worktree removed" [ ! -d "$R/.worktrees/add-lk" ]
check "...merged branch removed" bash -c "! git -C '$R' rev-parse -q --verify refs/heads/add/lk >/dev/null"
run wt "$R" rm --unlock add/none;    rc_not0 "--unlock with no worktree errors"
run wt "$R" rm --bogus add/lk;       rc_not0 "rm: unknown option errors"

# Registered under another environment's path: the whole repo is reached through a different mount
# path than the one the worktree was created under (the Cowork VM / host situation).
R=$T/env-a/repo; mkdir -p "$T/env-a"; mkrepo "$R"
for b in mv dirty keep; do wt "$R" new "add/$b" >/dev/null 2>&1; commit_in "$R/.worktrees/add-$b" "$b"; done
merge_noff "$R" add/mv; merge_noff "$R" add/dirty
git -C "$R" worktree lock --reason "Cowork session S2" "$R/.worktrees/add-mv"
mv "$T/env-a" "$T/env-b"; R=$T/env-b/repo
run wt "$R" status;                  rc_is "moved repo: status does not abort" 0
has "...rows are UNREACHABLE" "UNREACHABLE(missing"
has "...and found here" "found here at .worktrees/add-mv"
has "...merged locked row hints rm --unlock" "MERGED -> wt rm --unlock add/mv"
has "...note explains found-here" "re-links and removes it"
echo dirt > "$R/.worktrees/add-dirty/dirt"
run wt "$R" rm add/dirty;            rc_not0 "moved + dirty: rm refuses"; has "...says why" "uncommitted changes"
check "...registration not re-linked by a refused rm" bash -c "git -C '$R' worktree list --porcelain | grep -q '$T/env-a/repo/.worktrees/add-dirty'"
run wt "$R" rm add/mv;               rc_not0 "moved + locked: rm without --unlock refuses"
check "...registration not re-linked" bash -c "git -C '$R' worktree list --porcelain | grep -q '$T/env-a/repo/.worktrees/add-mv'"
run wt "$R" rm --unlock add/mv;      rc_is "moved + locked: rm --unlock re-links and removes" 0
has "...reports the re-link" "re-linked worktree registered as $T/env-a/repo/.worktrees/add-mv"
check "...worktree removed" [ ! -d "$R/.worktrees/add-mv" ]
check "...registration gone" bash -c "! git -C '$R' worktree list --porcelain | grep -q 'add-mv'"
check "...merged branch removed" bash -c "! git -C '$R' rev-parse -q --verify refs/heads/add/mv >/dev/null"
run wt "$R" rm add/keep;             rc_not0 "moved + unmerged: rm refuses"; has "...says why" "is not merged into 'main'"
check "...worktree directory kept" [ -d "$R/.worktrees/add-keep" ]
check "...unmerged branch still exists" git -C "$R" rev-parse -q --verify refs/heads/add/keep
check "...registration not re-linked by a refused rm" bash -c "git -C '$R' worktree list --porcelain | grep -q '$T/env-a/repo/.worktrees/add-keep'"
rm "$R/.worktrees/add-dirty/dirt"
R=$T/env-c/repo; mkdir -p "$T/env-c"; mkrepo "$R"
wt "$R" new add/far >/dev/null 2>&1; commit_in "$R/.worktrees/add-far" f; merge_noff "$R" add/far
rm -rf "$R/.worktrees/add-far"
run wt "$R" status;                  has "missing everywhere: hint says remove where it lives" "MERGED -> remove it from the environment that has its directory"

# ---------------------------------------------------------------------------------------------
section ".wtconfig: wt.base and wt.staleDays (contract C2.1)"
R=$T/r-cfg; mkrepo "$R"; git -C "$R" branch trunk; git -C "$R" switch -q trunk
printf '[wt]\n\tbase = trunk\n\tstaleDays = 3\n' > "$R/.wtconfig"
git -C "$R" add .wtconfig; git -C "$R" commit -qm cfg
run wt "$R" new add/cfg;             rc_is "new without --base succeeds" 0
check "new branches from wt.base, not main" bash -c "[ \"\$(git -C '$R' rev-parse add/cfg)\" = \"\$(git -C '$R' rev-parse trunk)\" ]"
run wt "$R" status;                  has "status measures against wt.base" "vs trunk"
GIT_COMMITTER_DATE="$(date -d '5 days ago' -R)" git -C "$R/.worktrees/add-cfg" commit -q --allow-empty -m old
run wt "$R" status;                  has "wt.staleDays = 3 flags a 5-day-old worktree" "STALE(5d)"
WT_STALE_DAYS=9 run wt "$R" status;  hasnt "WT_STALE_DAYS overrides wt.staleDays" "STALE("

# ---------------------------------------------------------------------------------------------
section "foreign refs (contract C9.3): reported, never counted"
R=$T/r-refs; mkrepo "$R"
git -C "$R" update-ref refs/codex/turn-diffs/a HEAD; git -C "$R" update-ref refs/codex/turn-diffs/b HEAD
git -C "$R" update-ref refs/notes/commits HEAD
run wt "$R" status --strict;         rc_is "foreign refs do not fail --strict" 0
has "namespace reported with a count" "refs/codex/ (2 refs)"
hasnt "git-standard namespaces not reported" "refs/notes/"

# ---------------------------------------------------------------------------------------------
section "doctor"
# mkcompliant <dir>: a repo that meets every MUST the doctor checks.
mkcompliant() {
  mkrepo "$1"
  printf '.worktrees/\n.claude/settings.local.json\n' > "$1/.gitignore"
  # shellcheck disable=SC2016  # literal backticks: Markdown inline code, not a substitution
  printf '# AGENTS.md\n## What this repo is\n## Commands\nGate: `scripts/check.sh`\n## Conventions\n## Multi-agent operation\n## Approval boundaries\n## When you finish\n' > "$1/AGENTS.md"
  printf '@AGENTS.md\n' > "$1/CLAUDE.md"
  mkdir -p "$1/scripts" "$1/.claude"; printf '#!/bin/sh\nexit 0\n' > "$1/scripts/check.sh"; chmod +x "$1/scripts/check.sh"
  printf '{}\n' > "$1/.claude/settings.json"
  printf '[wt]\n\tbase = main\n\tgate = scripts/check.sh\n' > "$1/.wtconfig"
  # C10.3: the contract's git hooks (stubs here; their logic is tested in devops-templates).
  mkdir -p "$1/.githooks"; printf '#!/bin/sh\nexit 0\n' > "$1/.githooks/pre-commit"
  cp "$1/.githooks/pre-commit" "$1/.githooks/pre-merge-commit"; chmod +x "$1/.githooks/"pre-*
  git -C "$1" add -A && git -C "$1" commit -qm compliant
  git -C "$1" config core.hooksPath .githooks; git -C "$1" config merge.ff false; git -C "$1" config pull.ff only
}
R=$T/r-doc; mkcompliant "$R"
run wt "$R" doctor;                  rc_is "compliant repo: exit 0" 0; has "...summary" "0 failed, 0 warning(s)"
hasnt "...no FAIL lines" "FAIL"
run wt "$R/.claude" doctor;          rc_is "runs from a subdirectory" 0
run wt "$T" doctor "$R";             rc_is "takes a repo path" 0
git -C "$R" update-ref refs/codex/x HEAD
run wt "$R" doctor;                  rc_is "foreign refs: still exit 0" 0; has "...reported as info" "info  C9.3   foreign refs: refs/codex/"
wt "$R" new add/inflight >/dev/null 2>&1; echo d > "$R/.worktrees/add-inflight/d"
run wt "$R" doctor;                  rc_is "in-flight work: warn, not fail" 0; has "...C6 warning" "warn  C6"
R=$T/r-doc2; mkcompliant "$R"
git -C "$R" switch -q -c topic
run wt "$R" doctor;                  rc_is "main checkout off base: exit 1" 1; has "...says so" "main checkout is on 'topic', not 'main'"
git -C "$R" switch -q main
sed -i '/Approval boundaries/d' "$R/AGENTS.md"; printf 'see the docs\n' > "$R/CLAUDE.md"
run wt "$R" doctor;                  rc_is "missing section + bad redirect: exit 1" 1
has "...missing section named" "no '## Approval boundaries' section"; has "...bad redirect named" "CLAUDE.md does not point at AGENTS.md"
R=$T/r-doc3; mkcompliant "$R"
printf '[wt]\n\tbase = main\n\tgate = scripts/later.sh\n' > "$R/.wtconfig"
run wt "$R" doctor;                  rc_is "gate declared ahead of its script: warn only" 0; has "...warns" "does not exist"
chmod -x "$R/scripts/check.sh"; printf '[wt]\n\tbase = main\n\tgate = scripts/check.sh\n' > "$R/.wtconfig"
run wt "$R" doctor;                  rc_is "gate not executable: exit 1" 1; has "...says so" "is not executable"
# Gates run through an interpreter (e.g. the library's `python3 scripts/library-lint.py --changed`).
R=$T/r-doc5; mkcompliant "$R"
printf 'print()\n' > "$R/scripts/lint.py"   # deliberately not executable
printf '[wt]\n\tbase = main\n\tgate = python3 scripts/lint.py --changed\n' > "$R/.wtconfig"
sed -i 's#scripts/check.sh#scripts/lint.py#' "$R/AGENTS.md"
git -C "$R" add -A && git -C "$R" commit -qm "interpreter gate"
run wt "$R" doctor;                  rc_is "interpreter gate, script present: exit 0" 0; has "...0 warnings" "0 failed, 0 warning(s)"
has "...names the script and runner" "(scripts/lint.py run by python3)"
printf '[wt]\n\tbase = main\n\tgate = python3 -u scripts/nope.py\n' > "$R/.wtconfig"
run wt "$R" doctor;                  rc_is "interpreter gate, script missing: warn only" 0; has "...warns about the script" "scripts/nope.py does not exist"
hasnt "...not the interpreter" "python3 does not exist"
printf '[wt]\n\tbase = main\n\tgate = python3 -m unittest\n' > "$R/.wtconfig"
run wt "$R" doctor;                  rc_is "python3 -m gate: no script to check, exit 0" 0; has "...says so" "module/inline code run by python3"
R=$T/r-doc6; mkcompliant "$R"
has "...C10.3 ok on the compliant repo" "commit guard active (core.hooksPath = .githooks)"
git -C "$R" config --unset core.hooksPath
run wt "$R" doctor;                  rc_is "core.hooksPath unset: exit 1" 1; has "...says how to fix" "core.hooksPath is 'unset', not .githooks — run: git config core.hooksPath .githooks"
git -C "$R" config core.hooksPath .githooks; chmod -x "$R/.githooks/pre-merge-commit"
run wt "$R" doctor;                  rc_is "a hook not executable: exit 1" 1; has "...says so" "pre-merge-commit is not executable"
chmod +x "$R/.githooks/pre-merge-commit"; git -C "$R" config --unset merge.ff
run wt "$R" doctor;                  rc_is "merge.ff unset: warn only" 0; has "...C2.5 warning" "merge.ff = unset, pull.ff = only"
R=$T/r-doc4; mkrepo "$R"
run wt "$R" doctor;                  rc_is "bare repo (no contract files): exit 1" 1
for want in "AGENTS.md missing" ".wtconfig missing" "no gate declared" ".claude/settings.local.json is not git-ignored" "warn  C10.1" ".githooks/pre-commit missing" "warn  C2.5"; do
  has "...reports: $want" "$want"
done

# ---------------------------------------------------------------------------------------------
section "argument handling"
run wt "$T" status;                  rc_not0 "status outside a repo errors"; has "...with a helpful message" "not inside a git repository"
run wt "$R" status --all "$T";       rc_not0 "--all with a scan-root errors"
run wt "$R" status "$T" "$T";        rc_not0 "two scan-roots error"
run wt "$R" status --bogus;          rc_not0 "unknown option errors"
run wt "$R" status "$T/nope";        rc_not0 "missing scan-root errors"

# ---------------------------------------------------------------------------------------------
section "UNREACHABLE: worktree directory removed (rm -rf)"
R=$T/r-gone; mkrepo "$R"
wt "$R" new add/gone >/dev/null 2>&1; wt "$R" new add/after >/dev/null 2>&1
git -C "$R" branch add/parked; git -C "$R" switch -q add/parked; commit_in "$R" pk; git -C "$R" switch -q main
rm -rf "$R/.worktrees/add-gone"
before=$(wtcount "$R")
run wt "$R" status;                  rc_is "plain status does not abort (exit 0)" 0
has "row reported as UNREACHABLE(missing)" "UNREACHABLE(missing"
has "git's prunable label is shown" "git: prunable"
has "branch still shown for the unreachable row" "add/gone"
has "later worktree rows still reported" "add/after"
has "parked-branch section still reported" "add/parked"
has "explanatory note printed" "Never 'git worktree prune' it from here"
run wt "$R" status --strict;         rc_is "--strict exits 1" 1
check "status did not prune the registration" [ "$(wtcount "$R")" = "$before" ]
check "status left no index.lock behind" [ ! -e "$R/.git/index.lock" ]

section "UNREACHABLE: worktree directory renamed"
R=$T/r-ren; mkrepo "$R"; wt "$R" new add/ren >/dev/null 2>&1
mv "$R/.worktrees/add-ren" "$R/.worktrees/add-ren-moved"
run wt "$R" status;                  rc_is "no abort" 0; has "renamed dir reported missing" "UNREACHABLE(missing"

section "UNREACHABLE: worktree on an unmounted path (outside the repo)"
R=$T/r-mnt; mkrepo "$R"; mkdir -p "$T/mnt/vol"
git -C "$R" worktree add -q -b add/ext "$T/mnt/vol/ext" 2>/dev/null
mv "$T/mnt/vol" "$T/mnt/vol-unmounted"
run wt "$R" status --strict;         rc_is "--strict exits 1" 1; has "external path reported missing" "UNREACHABLE(missing"
has "absolute external path shown" "$T/mnt/vol/ext"

section "UNREACHABLE: permission denied"
R=$T/r-perm; mkrepo "$R"; wt "$R" new add/perm >/dev/null 2>&1
chmod 000 "$R/.worktrees/add-perm"
if [[ -r "$R/.worktrees/add-perm" ]]; then
  skip "permission-denied directory (running as root: permissions not enforced)"
else
  run wt "$R" status;                rc_is "no abort" 0; has "unreadable dir reported" "UNREACHABLE(unreadable"
  run wt "$R" status --strict;       rc_is "--strict exits 1" 1
fi
chmod 755 "$R/.worktrees/add-perm"

section "UNREACHABLE: directory present but git link broken (cross-environment path)"
R=$T/r-xenv; mkrepo "$R"; wt "$R" new add/xenv >/dev/null 2>&1
printf 'gitdir: /sessions/elsewhere/repo/.git/worktrees/add-xenv\n' > "$R/.worktrees/add-xenv/.git"
run wt "$R" status;                  rc_is "no abort" 0; has "broken link reported as git-error" "UNREACHABLE(git-error"

section "UNREACHABLE: locked worktree whose directory is gone"
R=$T/r-lock; mkrepo "$R"; wt "$R" new add/lk >/dev/null 2>&1
git -C "$R" worktree lock --reason "other environment" "$R/.worktrees/add-lk"
rm -rf "$R/.worktrees/add-lk"
run wt "$R" status --strict;         rc_is "--strict exits 1" 1
has "reported with git's locked label" "UNREACHABLE(missing; git: locked)"
check "locked entry still registered after status" bash -c "git -C '$R' worktree list --porcelain | grep -q 'add-lk'"
wt "$R" new add/ok >/dev/null 2>&1
run wt "$R" status;                  has "reachable locked worktree shows (locked) without UNREACHABLE" "add/ok"
git -C "$R" worktree lock "$R/.worktrees/add-ok"
run wt "$R" status;                  check "reachable locked row is not UNREACHABLE" bash -c "grep 'add/ok' <<<\"\$0\" | grep -q '(locked)' && ! grep 'add/ok' <<<\"\$0\" | grep -q UNREACHABLE" "$OUT"

# ---------------------------------------------------------------------------------------------
section "mixed repo: one of every state"
R=$T/r-mixed; mkrepo "$R"
wt "$R" new add/clean >/dev/null 2>&1
wt "$R" new add/dirty >/dev/null 2>&1; echo d > "$R/.worktrees/add-dirty/d"
wt "$R" new add/stale >/dev/null 2>&1
( cd "$R/.worktrees/add-stale" && echo s > s && git add s &&
  GIT_COMMITTER_DATE="@$(( $(date +%s) - 9*86400 ))" GIT_AUTHOR_DATE="@$(( $(date +%s) - 9*86400 ))" git commit -qm s )
wt "$R" new add/merged >/dev/null 2>&1; commit_in "$R/.worktrees/add-merged" mg; merge_noff "$R" add/merged
wt "$R" new add/unreach >/dev/null 2>&1; rm -rf "$R/.worktrees/add-unreach"
git -C "$R" branch park/one; git -C "$R" switch -q park/one; commit_in "$R" p1; git -C "$R" switch -q main
run wt "$R" status;                  rc_is "plain status exits 0" 0
for want in "add/clean" "DIRTY(1)" "STALE(9d)" "MERGED -> wt rm add/merged" "UNREACHABLE(missing" "park/one"; do
  has "row present: $want" "$want"
done
check "clean row carries no flag" bash -c "grep 'add/clean' <<<\"\$0\" | grep -qv -e DIRTY -e STALE -e MERGED -e UNREACHABLE" "$OUT"
run wt "$R" status --strict;         rc_is "--strict exits 1" 1; has "--strict counts exactly 5 items" "5 item(s) need attention"

# ---------------------------------------------------------------------------------------------
section "scan modes: an unreachable worktree must not stop the scan"
S=$T/scan; mkrepo "$S/a-repo"; mkrepo "$S/b-repo"
wt "$S/a-repo" new add/x >/dev/null 2>&1; rm -rf "$S/a-repo/.worktrees/add-x"
run wt "$T" status "$S";             rc_is "scan-root: exits 0" 0
has "scan-root: first repo reported" "$S/a-repo"; has "scan-root: second repo still reported" "$S/b-repo"
run wt "$T" status --strict "$S";    rc_is "scan-root --strict exits 1" 1
run env WT_SCAN_ROOT="$S" bash "$WT" status --all; rc_is "--all: exits 0" 0
has "--all: second repo still reported" "$S/b-repo"
run wt "$S/b-repo" status --strict;  rc_is "current-repo default ignores the other repo" 0

# ---------------------------------------------------------------------------------------------
section "detached HEAD, nested branch names, spaces in paths"
R=$T/r-misc; mkrepo "$R"
git -C "$R" branch feat/a/b; git -C "$R" switch -q feat/a/b; commit_in "$R" ab; git -C "$R" switch -q main
git -C "$R" worktree add -q --detach "$R/.worktrees/det" feat/a/b
run wt "$R" status;                  has "detached worktree shown as (detached)" "(detached)"
check "detached worktree measured at its own HEAD (+1)" bash -c "grep '(detached)' <<<\"\$0\" | grep -q '+1 vs main'" "$OUT"
git -C "$R" worktree add -q "$R/.worktrees/nested" feat/a/b 2>/dev/null || git -C "$R" worktree add -q -b feat/c/d "$R/.worktrees/nested" main
run wt "$R" status;                  has "branch with several slashes reported" "feat/"
SP="$T/dir with space/repo"; mkrepo "$SP"
run wt "$SP" new add/sp;             rc_is "new works in a path with spaces" 0
echo z > "$SP/.worktrees/add-sp/z"
run wt "$SP" status;                 has "dirty worktree in spaced path flagged" "DIRTY(1)"
rm -rf "$SP/.worktrees/add-sp"
run wt "$SP" status;                 rc_is "unreachable worktree in spaced path: no abort" 0; has "...reported" "UNREACHABLE(missing"

# ---------------------------------------------------------------------------------------------
section "declared base must exist: no current-branch substitution"
for checkout in main topic; do
  R=$T/r-missing-base-$checkout; mkcompliant "$R"
  wt "$R" new add/saved >/dev/null 2>&1
  commit_in "$R/.worktrees/add-saved" saved; merge_noff "$R" add/saved
  git -C "$R" worktree lock --reason "keep this fixture" "$R/.worktrees/add-saved"
  git -C "$R" branch park/saved
  git -C "$R" config -f "$R/.wtconfig" wt.base nonexistent-base
  git -C "$R" add .wtconfig; git -C "$R" commit -qm "missing base fixture"
  [[ $checkout == main ]] || git -C "$R" switch -q -c topic
  refs_before=$(git -C "$R" for-each-ref --format='%(refname) %(objectname)')
  trees_before=$(git -C "$R" worktree list --porcelain)
  index_before=$(git -C "$R" hash-object .git/index)

  run wt "$R" doctor
  rc_is "$checkout: doctor rejects the missing declared base" 1
  has "...names the missing branch" "base branch 'nonexistent-base' does not exist locally"
  hasnt "...does not validate the current branch as base" "base branch '$checkout' exists"
  has "...doctor still prints its summary" "wt doctor:"
  run wt "$R" status
  rc_is "$checkout: plain status reports configuration issues without aborting" 0
  has "...reports missing base" "base branch 'nonexistent-base' does not exist locally"
  hasnt "...no misleading cleanup hint" "MERGED ->"
  run wt "$R" status --strict; rc_is "$checkout: strict status fails" 1
  run wt "$R" new add/unexpected; rc_is "$checkout: new refuses missing base" 1
  has "...new explains refusal" "base branch 'nonexistent-base' does not exist locally"
  run wt "$R" rm --unlock add/saved; rc_is "$checkout: rm refuses before unlock/removal" 1
  has "...rm explains refusal" "base branch 'nonexistent-base' does not exist locally"
  check "...worktree still exists" [ -d "$R/.worktrees/add-saved" ]
  check "...worktree lock still exists" [ -f "$R/.git/worktrees/add-saved/locked" ]
  run wt "$R" rm park/saved; rc_is "$checkout: branch-only rm refuses missing base" 1
  check "$checkout: refs unchanged by refusals" [ "$(git -C "$R" for-each-ref --format='%(refname) %(objectname)')" = "$refs_before" ]
  check "$checkout: worktree registrations unchanged" [ "$(git -C "$R" worktree list --porcelain)" = "$trees_before" ]
  check "$checkout: index unchanged" [ "$(git -C "$R" hash-object .git/index)" = "$index_before" ]

  run wt "$R" new add/override --base main
  rc_is "$checkout: an explicit existing --base override still works" 0
  check "...override starts from main" [ "$(git -C "$R" rev-parse add/override)" = "$(git -C "$R" rev-parse main)" ]
done

R=$T/r-tag-base; mkcompliant "$R"; git -C "$R" tag release-base
git -C "$R" config -f "$R/.wtconfig" wt.base release-base
run wt "$R" doctor; rc_is "a same-named tag does not satisfy wt.base" 1
run wt "$R" new add/tag-base; rc_is "new refuses a tag-only declared base" 1
run wt "$R" new add/tag-override --base release-base; rc_is "--base requires a local branch, not a tag" 1
run wt "$R" status --strict; rc_is "tag-only base fails strict status" 1

R=$T/r-shadowed-base; mkcompliant "$R"
wt "$R" new add/unmerged >/dev/null 2>&1; commit_in "$R/.worktrees/add-unmerged" unmerged
git -C "$R" tag main add/unmerged
run wt "$R" new add/from-branch --base main; rc_is "base branch can coexist with a same-named tag" 0
check "new uses the branch tip, not the tag" [ "$(git -C "$R" rev-parse refs/heads/add/from-branch)" = "$(git -C "$R" rev-parse refs/heads/main)" ]
run wt "$R" status
check "status measures against the branch, not its shadowing tag" bash -c "grep 'add/unmerged' <<<\"\$0\" | grep -q '+1 vs main'" "$OUT"
run wt "$R" rm add/unmerged; rc_is "rm refuses work only contained in a same-named tag" 1
check "...unmerged worktree still exists" [ -d "$R/.worktrees/add-unmerged" ]
check "...unmerged branch still exists" git -C "$R" show-ref --verify --quiet refs/heads/add/unmerged

S=$T/scan-base; mkrepo "$S/a-broken"; mkrepo "$S/b-healthy"
printf '[wt]\nbase = missing\n' > "$S/a-broken/.wtconfig"
run wt "$T" status "$S"
has "scan reports invalid base" "base branch 'missing' does not exist locally"
has "scan continues to healthy repo" "$S/b-healthy"
run wt "$T" status --strict "$S"; rc_is "invalid base fails strict scan" 1

R=$T/r-default-base; mkrepo "$R"
git -C "$R" branch trunk; git -C "$R" switch -q trunk; commit_in "$R" trunk
git -C "$R" switch -q main
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
run wt "$R" new add/default; rc_is "unconfigured base still uses origin/HEAD" 0
check "...origin default resolves to local trunk" [ "$(git -C "$R" rev-parse add/default)" = "$(git -C "$R" rev-parse trunk)" ]
R=$T/r-legacy-base; mkrepo "$R"; git -C "$R" branch -m main legacy
run wt "$R" new add/legacy; rc_is "unconfigured repo without main retains current-branch fallback" 0

section "locks"
# A stub pgrep (first on PATH) decides whether "git is running", so the result does not
# depend on git processes elsewhere on this machine.
STUB=$T/stub-bin; mkdir -p "$STUB"
printf '#!/bin/sh\nexit 1\n' > "$STUB/pgrep"; chmod +x "$STUB/pgrep"   # no git running
R=$T/r-locks; mkrepo "$R"
run wt "$R" locks;                   rc_is "no locks: exit 0" 0; has "...says so" "no git lock or temporary files"
wt "$R" new add/lk >/dev/null 2>&1; git -C "$R" worktree lock --reason "test session" .worktrees/add-lk
G=$R/.git; old=$(date -d '-1 hour' +%Y%m%d%H%M)
touch -t "$old" "$G/index.lock" "$G/worktrees/add-lk/index.lock" "$G/objects/tmp_obj_abc"
mkdir -p "$G/refs/heads/feat"; touch -t "$old" "$G/refs/heads/feat/x.lock"
run wt "$R/.worktrees/add-lk" locks; rc_is "lists from a worktree: exit 0" 0
has "...main index.lock" "index.lock"; has "...a worktree's index.lock" "worktrees/add-lk/index.lock"
has "...ref lock" "refs/heads/feat/x.lock"; has "...temp object" "objects/tmp_obj_abc"; has "...count" "4 file(s)"
hasnt "...not the worktree's locked marker" "worktrees/add-lk/locked"
check "...listing changes nothing" [ -e "$G/index.lock" ]
touch "$G/packed-refs.lock"   # fresh: may be in use
run env PATH="$STUB:$PATH" bash -c "cd '$R' && bash '$WT' locks --clear"
rc_is "--clear with a fresh lock: refused" 1; has "...says why" "younger than 10 min"
check "...nothing moved" [ -e "$G/index.lock" ]
printf '#!/bin/sh\necho 4242\n' > "$STUB/pgrep"   # git is running
run env PATH="$STUB:$PATH" bash -c "cd '$R' && bash '$WT' locks --clear --min-age 0"
rc_is "--clear while git runs: refused" 1; has "...names the pid" "git is running (pid 4242)"
printf '#!/bin/sh\nexit 1\n' > "$STUB/pgrep"
run env PATH="$STUB:$PATH" bash -c "cd '$R' && bash '$WT' locks --clear --min-age 0"
rc_is "--clear: exit 0" 0; has "...nothing deleted" "nothing was deleted"
check "...locks gone from their place" [ ! -e "$G/index.lock" ] && [ ! -e "$G/worktrees/add-lk/index.lock" ] && [ ! -e "$G/refs/heads/feat/x.lock" ]
check "...moved aside, paths kept" bash -c "ls '$G'/stale-locks/*/worktrees/add-lk/index.lock '$G'/stale-locks/*/objects/tmp_obj_abc"
check "...worktree's locked marker untouched" [ -e "$G/worktrees/add-lk/locked" ]
run wt "$R" locks;                   rc_is "after --clear: clean, stale-locks/ ignored" 0; has "...says so" "no git lock or temporary files"
run git -C "$R" status --porcelain;  rc_is "git works again" 0
run wt "$R" locks --min-age x;       rc_is "bad --min-age: exit 1" 1

# ---------------------------------------------------------------------------------------------
# --json and land. JSON is checked by parsing it with Python (the toolkit's own runtime).
# jget <python expression over d>: evaluate against the JSON document in $OUT; prints the result.
jget() { python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(eval(sys.argv[1]))' "$1" <<<"$OUT"; }
jis()  { local got; got=$(jget "$2" 2>&1); if [[ $got == "$3" ]]; then pass "$1"; else fail "$1 (expected $3, got $got)"; fi; }
# run_out: like run, but keeps stdout only (stderr is the human-readable side of --json).
run_out() { OUT=$("$@" 2>/dev/null); RC=$?; }
wtj() { local d=$1; shift; (cd "$d" && bash "$WT" "$@"); }

section "status --json (schema wt.status/1)"
R=$T/r-json; mkrepo "$R"
wt "$R" new add/merged >/dev/null 2>&1; commit_in "$R/.worktrees/add-merged" m1; merge_noff "$R" add/merged
wt "$R" new add/inflight >/dev/null 2>&1; commit_in "$R/.worktrees/add-inflight" i1; echo dirt > "$R/.worktrees/add-inflight/dirt"
git -C "$R" branch fix/parked add/inflight
git -C "$R" update-ref refs/codex/turn/1 HEAD
run_out wtj "$R" status --json;      rc_is "--json: exit 0" 0
jis "...schema" 'd["schema"]' "wt.status/1"
jis "...one repo, two worktrees" 'len(d["repos"][0]["worktrees"])' 2
jis "...issue count matches the text report" 'd["issues"]' "3"
jis "...merged worktree flagged with its hint" '[w["hint"] for w in d["repos"][0]["worktrees"] if w["merged"]]' "['wt rm add/merged']"
jis "...dirty count" '[w["dirty"] for w in d["repos"][0]["worktrees"] if w["branch"] == "add/inflight"]' "[1]"
jis "...parked branch" 'd["repos"][0]["branches"]' "[{'name': 'fix/parked', 'state': 'parked', 'ahead': 1, 'hint': None}]"
jis "...foreign refs" 'd["repos"][0]["foreign_refs"]' "[{'namespace': 'refs/codex/', 'count': 1}]"
hasnt "...no human text on stdout" "worktree .worktrees"
run_out wtj "$R" status --json --strict; rc_is "--json --strict: still exits 1 when flagged" 1
jis "...and says so" 'd["clean"]' "False"
R=$T/'r-"json" \ odd'; mkrepo "$R"; wt "$R" new add/x >/dev/null 2>&1
run_out wtj "$R" status --json;      rc_is "--json: quote and backslash in a path" 0
jis "...escaped correctly" 'd["repos"][0]["path"]' "$R"
rm -rf "$R/.worktrees/add-x"
run_out wtj "$R" status --json;      jis "...unreachable worktree reported" 'd["repos"][0]["worktrees"][0]["unreachable"]' "missing"
run_out wtj "$T" status --json "$T/r-json"; jis "--json with a scan root" 'len(d["repos"])' 1

section "doctor --json (schema wt.doctor/1)"
R=$T/r-json-doc; mkrepo "$R"
run_out wtj "$R" doctor --json;      rc_is "doctor --json on a bare repo: exit 1" 1
jis "...schema" 'd["schema"]' "wt.doctor/1"
jis "...failed count matches the checks" 'd["failed"] == sum(c["level"] == "fail" for c in d["checks"]) > 0' "True"
jis "...a known check" '[c["level"] for c in d["checks"] if c["id"] == "C1.1"]' "['fail']"
run_out wtj "$T" doctor --json "$R"; jis "...with a repo path" 'd["repo"]' "$R"
run wt "$R" doctor --bogus;          rc_is "doctor: unknown option" 1

# mkland <name>: a clone of a fresh bare origin, main pushed, merge.ff=false like a contract repo.
mkland() {
  local o=$T/$1-origin.git c=$T/$1
  git init -q --bare "$o" && git -C "$o" symbolic-ref HEAD refs/heads/main
  mkrepo "$c" && git -C "$c" remote add origin "$o" && git -C "$c" push -q -u origin main 2>/dev/null
  git -C "$c" config merge.ff false
}
# handoff <dir> <subject> [status] [extra-line]: commit a change whose body ends with a handoff block.
HANDOFF_OK='Handoff:
  role: test agent
  scope: f-*
  status: ready-for-integration
  index-entries:
    - INDEX.md: one entry
  governance-changes: none
  verified: tests/wt/test_wt.sh
  not-verified: none
  open-questions: none

Co-Authored-By: Test Agent <noreply@example.invalid>'
handoff_commit() {   # <dir> <file> <message>
  echo "$2" >> "$1/f-$2" && git -C "$1" add "f-$2" && git -C "$1" commit -qm "$3"
}

section "land --check: the handoff block and the fast-forward refusal"
R=$T/r-land-chk; mkland r-land-chk
wt "$R" new feat/good >/dev/null 2>&1; W=$R/.worktrees/feat-good
commit_in "$W" g0; handoff_commit "$W" g1 "feat(x): good change

Body text.

$HANDOFF_OK"
run wt "$R" land --check feat/good;  rc_is "valid handoff: landable" 0; has "...says so" "is landable"
run_out wtj "$R" land --check --json feat/good; rc_is "--json: exit 0" 0
jis "...schema" 'd["schema"]' "wt.land/1"
jis "...result" 'd["result"]' "landable"
jis "...handoff commit is the tip" 'd["handoff"]["commit"]' "$(git -C "$R" rev-parse feat/good)"
jis "...nothing pushed or merged" '(d["pr"], d["merge_commit"])' "(None, None)"
echo dirt > "$W/dirt"
run wt "$R" land --check feat/good;  rc_is "dirty worktree: refused" 1; has "...says why" "uncommitted changes in its worktree"
rm "$W/dirt"
handoff_commit "$W" g2 "chore(root): update INDEX.md"
run wt "$R" land --check feat/good;  rc_is "a chore commit after the handoff: allowed" 0
commit_in "$R" mainmove; git -C "$W" merge -q --no-edit main
run wt "$R" land --check feat/good;  rc_is "a merge of main after the handoff: allowed" 0
git -C "$R" branch other/x main; git -C "$R" checkout -q other/x; commit_in "$R" ox; git -C "$R" checkout -q main
git -C "$W" merge -q --no-edit other/x
run wt "$R" land --check feat/good;  rc_is "a merge of another branch after the handoff: refused" 1; has "...says why" "merges something other than main"
git -C "$W" reset -q --hard HEAD~1
commit_in "$W" late
run wt "$R" land --check feat/good;  rc_is "unreviewed work after the handoff: refused" 1; has "...names it" "is not a chore commit"
git -C "$W" reset -q --hard HEAD~1

wt "$R" new feat/nohandoff >/dev/null 2>&1; commit_in "$R/.worktrees/feat-nohandoff" n1
run wt "$R" land --check feat/nohandoff; rc_is "no handoff block: refused" 1; has "...says why" "no handoff block"
run_out wtj "$R" land --check --json feat/nohandoff; rc_is "...--json: exit 1" 1
jis "...result refused, problem listed" '(d["result"], len(d["problems"]))' "('refused', 1)"

wt "$R" new feat/josh >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-josh" j1 "feat(x): needs a decision

${HANDOFF_OK/ready-for-integration/needs-josh}"
run wt "$R" land --check feat/josh;  rc_is "status needs-josh: refused" 1; has "...says why" "status is 'needs-josh', not ready-for-integration"

wt "$R" new feat/placeholder >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-placeholder" p1 "feat(x): unfilled

${HANDOFF_OK/verified: tests\/wt\/test_wt.sh/verified: <gate result; what was actually run, and where>}"
run wt "$R" land --check feat/placeholder; rc_is "a <placeholder>: refused" 1; has "...names the key" "'verified' still has a placeholder"

wt "$R" new feat/unpicked >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-unpicked" u1 "feat(x): status not chosen

${HANDOFF_OK/status: ready-for-integration/status: ready-for-integration | needs-josh | blocked}"
run wt "$R" land --check feat/unpicked; rc_is "the template's status line left as is: refused" 1

wt "$R" new feat/missing >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-missing" m1 "feat(x): short block

${HANDOFF_OK/  open-questions: none
/}"
run wt "$R" land --check feat/missing; rc_is "a missing key: refused" 1; has "...names it" "'open-questions' is missing"

wt "$R" new feat/empty >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-empty" e1 "feat(x): empty value

${HANDOFF_OK/scope: f-\*/scope:}"
run wt "$R" land --check feat/empty; rc_is "an empty value: refused" 1; has "...names it" "'scope' is empty"

wt "$R" new feat/twoblocks >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-twoblocks" t1 "feat(x): two blocks, the last one counts

${HANDOFF_OK/ready-for-integration/blocked}

$HANDOFF_OK"
run wt "$R" land --check feat/twoblocks; rc_is "the last block in a message counts" 0

git -C "$R" branch feat/empty-branch main
run wt "$R" land --check feat/empty-branch; rc_is "nothing ahead of main: refused" 1; has "...as a no-op" "nothing to land"
run wt "$R" land --check main;       rc_is "the base branch itself: refused" 1
run wt "$R" land --check feat/nope;  rc_is "no such branch: refused" 1
run wt "$R" land;                    rc_is "no branch: usage error" 1
run wt "$R" land --frobnicate x;     rc_is "unknown option: refused" 1

section "land: push, pull request, checks, merge commit, verification (stub gh)"
# A stub gh on PATH plays GitHub: PRs live in $GHS, `pr merge` makes a real --no-ff merge commit
# on the bare origin (as GitHub's "Create a merge commit" does), `pr checks` replays $GHS/checks.
GHB=$T/gh-bin; GHS=$T/gh-state; mkdir -p "$GHB" "$GHS"; export GHS
cat > "$GHB/gh" <<'STUB'
#!/usr/bin/env bash
set -u
echo "gh $*" >> "$GHS/log"
origin=$(git remote get-url origin)
arg() { local want=$1; shift; while [[ $# -gt 0 ]]; do [[ $1 == "$want" ]] && { echo "$2"; return; }; shift; done; }
case "$1 $2" in
  "pr list")   b=$(arg --head "$@"); [[ -f $GHS/pr-${b//\//-} ]] && cat "$GHS/pr-${b//\//-}"; exit 0 ;;
  "pr create") b=$(arg --head "$@"); n=$(( $(cat "$GHS/n" 2>/dev/null || echo 0) + 1 )); echo $n > "$GHS/n"
               echo "$n https://github.com/o/r/pull/$n" > "$GHS/pr-${b//\//-}"; echo "$b" > "$GHS/branch-$n"
               arg --body "$@" > "$GHS/body-$n"; echo "https://github.com/o/r/pull/$n"; exit 0 ;;
  "pr checks") st=pass
               if [[ -s $GHS/checks ]]; then st=$(head -n1 "$GHS/checks"); sed -i 1d "$GHS/checks"; fi
               case $st in
                 pass)    echo "check	pass	1m	https://x"; exit 0 ;;
                 pending) echo "check	pending	0	https://x"; exit 8 ;;
                 none)    echo "no required checks reported on the 'x' branch" >&2; exit 1 ;;
                 *)       echo "check	fail	1m	https://x"; exit 1 ;;
               esac ;;
  "pr merge")  n=$3; b=$(cat "$GHS/branch-$n"); sha=$(arg --match-head-commit "$@")
               [[ $* == *--merge* ]] || { echo "only merge commits allowed" >&2; exit 1; }
               c=$(mktemp -d); git clone -q "$origin" "$c" || exit 1
               [[ $(git -C "$c" rev-parse "origin/$b") == "$sha" ]] || { echo "head commit mismatch" >&2; exit 1; }
               git -C "$c" merge -q --no-ff -m "Merge pull request #$n from o/$b" "origin/$b" && git -C "$c" push -q origin main || exit 1
               rm -f "$GHS/pr-${b//\//-}"; rm -rf "$c"; exit 0 ;;
esac
echo "stub gh: unhandled: $*" >&2; exit 2
STUB
chmod +x "$GHB/gh"
land() { local d=$1; shift; (cd "$d" && env PATH="$GHB:$PATH" WT_LAND_INTERVAL=0 WT_LAND_APPEAR=5 bash "$WT" land "$@"); }

R=$T/r-land; mkland r-land
wt "$R" new feat/one >/dev/null 2>&1; W=$R/.worktrees/feat-one
commit_in "$W" o0; handoff_commit "$W" o1 "feat(x): land me

$HANDOFF_OK"
tip=$(git -C "$R" rev-parse feat/one)
printf 'none\npending\npass\n' > "$GHS/checks"
OUT=$(land "$R" --json feat/one 2>"$T/land.err"); RC=$?
rc_is "land: exit 0" 0
jis "...result landed" 'd["result"]' "landed"
jis "...opened PR #1" 'd["pr"]["number"]' 1
mc=$(git -C "$T/r-land-origin.git" rev-parse main)
jis "...reports the merge commit" 'd["merge_commit"]' "$mc"
check "...origin/main is a merge commit with the tip as second parent" [ "$(git -C "$T/r-land-origin.git" rev-parse main^2)" = "$tip" ]
jis "...local main fast-forwarded" 'd["local_base_synced"]' "True"
check "...local main = origin/main" [ "$(git -C "$R" rev-parse main)" = "$mc" ]
check "...waited through 'none' and 'pending'" [ "$(grep -c 'pr checks' "$GHS/log")" = 3 ]
check "...merged the validated commit only" grep -q -- "--merge --match-head-commit $tip" "$GHS/log"
check "...PR body carries the handoff" grep -q "status: ready-for-integration" "$GHS/body-1"
check "...branch and worktree left for the owner" [ -d "$W" ] && git -C "$R" rev-parse -q --verify feat/one >/dev/null
run wt "$R" status;                  has "...status now shows it merged" "MERGED -> wt rm feat/one"
OUT=$(cat "$T/land.err");            has "...names Rule 13 cleanup" "cleanup is the owner's"
run land "$R" feat/one;              rc_is "landing it again: refused" 1; has "...nothing to land" "nothing to land"

wt "$R" new feat/red >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-red" r1 "feat(x): red ci

$HANDOFF_OK"
before=$(git -C "$T/r-land-origin.git" rev-parse main)
printf 'fail\n' > "$GHS/checks"
run land "$R" feat/red;              rc_is "failing checks: exit 1" 1; has "...says so" "required checks did not pass"
check "...nothing merged" [ "$(git -C "$T/r-land-origin.git" rev-parse main)" = "$before" ]
: > "$GHS/checks"
run land "$R" feat/red;              rc_is "re-run once green: reuses the open PR and lands" 0; has "...reuses it" "using open pull request #2"
check "...no second PR" [ ! -e "$GHS/branch-3" ]

wt "$R" new feat/diverged >/dev/null 2>&1; W=$R/.worktrees/feat-diverged
handoff_commit "$W" d1 "feat(x): diverged

$HANDOFF_OK"
git -C "$W" push -q origin feat/diverged 2>/dev/null
git -C "$W" commit -q --amend -m "feat(x): diverged, amended

$HANDOFF_OK"
run land "$R" feat/diverged;         rc_is "remote branch diverged: refused, never forced" 1; has "...says so" "push of 'feat/diverged' was rejected"

wt "$R" new feat/dirtymain >/dev/null 2>&1
handoff_commit "$R/.worktrees/feat-dirtymain" dm "feat(x): main checkout dirty

$HANDOFF_OK"
echo dirt > "$R/dirt"
run land "$R" feat/dirtymain;        rc_is "dirty main checkout: still lands" 0; has "...but leaves local main alone" "was left alone"
rm "$R/dirt"

printf '\n%d passed, %d failed, %d skipped\n' "$PASS" "$FAIL" "$SKIP"
(( FAIL == 0 ))
