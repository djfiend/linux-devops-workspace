#!/usr/bin/env bash
# wt — git worktree helper: one worktree per unit of work, inside the repo.
#
# Shipped in the devops-workspace package (linux-devops-workspace repo) and run by the `wt`
# console script (devops_workspace/wt/__init__.py), which execs bash on this file. Tests:
# tests/wt/test_wt.sh. Library references below (agents/README.md, GOVERNANCE.md) are in
# djfiend/library, the owner's private rules repo. Everything a user needs is public: the
# multi-agent ready contract in djfiend/devops-templates (docs/multi-agent-ready-contract.md).
#
#   wt new <type>/<description> [--base <branch>]   create worktree + branch, print its path
#   wt status [--strict] [--json] [--all | <scan-root>]  what's in flight in THIS repo; --all: every repo under
#                                                    $WT_SCAN_ROOT (default ~/devops/dev); <scan-root>: every
#                                                    repo under that path. --strict exits 1 if anything is flagged.
#                                                    --json (status, doctor, land): one JSON document on stdout.
#                                                    Read-only: never prunes, locks, or removes anything
#   wt path <type>/<description>                     print a worktree's path
#   wt doctor [--json] [<repo-path>]                 check this repo against the multi-agent-ready
#                                                    contract; exit 1 if a MUST fails. Read-only
#   wt rm [--unlock] <type>/<description | slug>     remove a clean worktree and its merged branch; given a
#                                                    branch name with no worktree (any name, e.g. `dev`),
#                                                    removes just the merged branch. --unlock: also remove a
#                                                    locked worktree, re-linking it first if it is
#                                                    registered under another environment's path
#   wt land [--check] [--json] <branch>              integrate a topic branch: refuse it without a valid handoff
#                                                    block or with nothing to merge, else push it, open (or reuse)
#                                                    its pull request, wait for the required checks, merge with a
#                                                    merge commit (gh pr merge --merge) and verify the merge.
#                                                    --check: the local checks only (no network). Needs gh
#   wt locks [--clear] [--min-age <minutes>]         list git's own lock and temp files left behind (e.g. by a
#                                                    Cowork VM that lost its delete grant); --clear moves them to
#                                                    <git-dir>/stale-locks/<UTC time>/ — never deletes — when no
#                                                    git process runs and each is older than --min-age (default 10)
#
# Worktrees live in <repo>/.worktrees/<type>-<description>/ (must be git-ignored).
# Repo-agnostic: works in any git repo whose main checkout is a normal (non-bare) clone.
#
# Paths are recorded ABSOLUTE (git's default) — works on any git version, but means a worktree
# only resolves from the environment (host, container, VM) that created it. To continue the same
# task from a different environment, don't reuse the worktree: check out a fresh one there against
# the same branch (`git worktree add <path> <branch>`) — branches carry no path assumptions. See
# agents/README.md § Working across environments (including why this doesn't use --relative-paths).
#
# A registered worktree whose directory this environment cannot reach (created elsewhere, deleted,
# renamed, on an unmounted path, or unreadable) is reported as UNREACHABLE and counts toward
# --strict — its cleanliness cannot be verified from here. `status` never prunes it: `git worktree
# prune` from a non-originating environment would drop another environment's live worktree.
#
# Never forces anything: `rm` refuses on a dirty worktree or an unmerged branch — before touching
# either, so a refusal leaves the directory and the branch exactly as they were — and only ever uses
# `git branch -d`. Removal is human-initiated (GOVERNANCE.md Rule 13): run it yourself, or approve it
# at the agent harness prompt; an agent that is not approved lists the leftovers under "Pending cleanup".
set -euo pipefail

die() { echo "wt: $*" >&2; exit 1; }
gitq() { GIT_OPTIONAL_LOCKS=0 git "$@"; }   # never take .git/index.lock for read-only queries
ISSUES=0                                      # things `status` flagged; drives `status --strict`

# --json (status, doctor, land): one JSON document on stdout, a versioned "schema" field
# ("wt.<command>/<n>"; a new key is not a version change, a renamed or removed one is). Human
# messages keep going to stderr. Built here in bash, so wt needs no JSON tool.
JSON=0
J_REPOS=""
# say <printf args>: human-readable stdout, suppressed under --json.
# shellcheck disable=SC2059  # the caller's format string is the point
say() { (( JSON )) && return 0; printf "$@"; }
# json_str <s>: <s> as a JSON string literal (RFC 8259 escapes; other control characters as \u00XX).
json_str() {
  local s=$1 out="" c i
  s=${s//\\/\\\\}; s=${s//\"/\\\"}; s=${s//$'\n'/\\n}; s=${s//$'\r'/\\r}; s=${s//$'\t'/\\t}
  if [[ $s =~ [[:cntrl:]] ]]; then
    local LC_ALL=C
    for (( i = 0; i < ${#s}; i++ )); do
      c=${s:i:1}
      if [[ $c =~ [[:cntrl:]] ]]; then printf -v c '\\u%04x' "'$c"; fi
      out+=$c
    done
    s=$out
  fi
  printf '"%s"' "$s"
}
json_opt() { if [[ -n ${1:-} ]]; then json_str "$1"; else printf null; fi; }          # "" -> null
json_int() { if [[ ${1:-} =~ ^[0-9]+$ ]]; then printf '%s' "$1"; else printf null; fi; } # non-number -> null
json_bool() { if (( $1 )); then printf true; else printf false; fi; }

# Days without a commit before a worktree is STALE: $WT_STALE_DAYS, else wt.staleDays, else 7.
stale_days() { local d; d=$(wtconfig "$1" wt.staleDays); echo "${WT_STALE_DAYS:-${d:-7}}"; }

# foreign_refs <repo>: one line per ref namespace outside git's standard ones (contract C9.3), e.g.
# "refs/codex/ (3 refs)". Written by other tools; reported for information, never counted by --strict.
foreign_refs() {
  gitq -C "$1" for-each-ref --format='%(refname)' \
    | grep -vE '^refs/(heads|remotes|tags|stash|notes|replace|bisect|worktree|rewritten|prefetch)(/|$)' \
    | awk -F/ '{ n[$1 "/" $2 "/"]++ } END { for (k in n) printf "%s (%d ref%s)\n", k, n[k], (n[k] == 1 ? "" : "s") }' \
    | sort || true
}

# wtconfig <repo> <key>: a value from the repo's tracked .wtconfig (git-config syntax), or empty.
wtconfig() { [[ -f $1/.wtconfig ]] && git config -f "$1/.wtconfig" --get "$2" 2>/dev/null || true; }

# Integration branch of the repo at $1 (contract C2.1): wt.base from .wtconfig; else origin's default
# branch if known; else main. Only unconfigured repos retain the legacy fallback to the main
# checkout's current branch when the inferred default is absent. Never substitute for wt.base.
base_branch() {
  local repo=$1 base
  base=$(wtconfig "$repo" wt.base)
  if [[ -n $base ]]; then printf '%s\n' "$base"; return 0; fi
  [[ -n $base ]] || base=$(gitq -C "$repo" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)
  [[ -n $base ]] || base=main
  local_branch_exists "$repo" "$base" || base=$(gitq -C "$repo" branch --show-current)
  printf '%s\n' "$base"
}

# A tag, remote-tracking ref or commit expression cannot stand in for a local integration branch.
local_branch_exists() { gitq -C "$1" show-ref --verify --quiet "refs/heads/$2"; }

# is_merged <repo> <base> <branch>: true when the branch's tip is already inside <base> *through a
# merge commit* — an ancestor of <base> that is not on <base>'s first-parent line. A branch parked at
# an old <base> commit with no work of its own sits ON that line, so it is not reported as merged.
# This relies on the library's --no-ff merge rule (GOVERNANCE.md Branching Strategy).
is_merged() {
  local repo=$1 base=$2 br=$3 tip fp
  tip=$(gitq -C "$repo" rev-parse --verify -q "refs/heads/$br") || return 1
  gitq -C "$repo" merge-base --is-ancestor "$tip" "refs/heads/$base" || return 1
  fp=$(gitq -C "$repo" rev-list --first-parent "refs/heads/$base")
  [[ $'\n'"$fp"$'\n' != *$'\n'"$tip"$'\n'* ]]
}

# drop_branch <root> <base> <branch>: delete a local branch only if it is fully merged into <base>.
# Returns 0 if deleted, 1 if kept. Never forces (`git branch -d`, never -D).
drop_branch() {
  local root=$1 base=$2 br=$3 tip
  [[ $br != "$base" ]] || die "refusing to delete the base branch '$base'"
  tip=$(gitq -C "$root" rev-parse --verify -q "refs/heads/$br") || die "no such branch: $br"
  # Checked against <base> explicitly: plain `git branch -d` compares with the HEAD of the main
  # checkout, which is the wrong yardstick if that checkout is sitting on some other branch.
  if ! gitq -C "$root" merge-base --is-ancestor "$tip" "refs/heads/$base"; then
    echo "wt: branch '$br' kept — it is not merged into '$base' (merge it, or ask the owner)" >&2
    return 1
  fi
  if ! git -C "$root" branch -d "$br" >&2; then
    echo "wt: branch '$br' kept — git refused (is the main checkout on '$base'? is it checked out elsewhere?)" >&2
    return 1
  fi
  echo "wt: removed branch $br (was ${tip:0:7}); merged tips stay reachable from $base via the merge commit" >&2
  if gitq -C "$root" rev-parse --verify -q "refs/remotes/origin/$br" >/dev/null; then
    echo "wt: note: origin/$br still exists — remote branches are the owner's to delete" >&2
  fi
  return 0
}

usage() {
  cat <<'USAGE'
wt — git worktree helper: one worktree per unit of work, inside the repo.

  wt new <type>/<description> [--base <branch>]   create worktree + branch, print its path
  wt status [--strict] [--json] [--all | <scan-root>]  what's in flight in THIS repo; --all: every repo under
                                                   $WT_SCAN_ROOT (default ~/devops/dev); <scan-root>: every
                                                   repo under that path. --strict exits 1 if anything is flagged
  wt path <type>/<description>                     print a worktree's path
  wt doctor [--json] [<repo-path>]                 check this repo against the multi-agent-ready
                                                   contract; exit 1 if a MUST fails. Read-only
  wt rm [--unlock] <type>/<description | slug>     remove a clean worktree and its merged branch; given a
                                                   branch name with no worktree (any name, e.g. `dev`),
                                                   removes just the merged branch. --unlock: also remove a
                                                   locked worktree, re-linking it first if it is
                                                   registered under another environment's path
  wt land [--check] [--json] <branch>              integrate a topic branch: refuse it without a valid handoff
                                                   block or with nothing to merge, else push it, open (or reuse)
                                                   its pull request, wait for the required checks, merge with a
                                                   merge commit (gh pr merge --merge) and verify the merge.
                                                   --check: the local checks only (no network). Needs gh
  wt locks [--clear] [--min-age <minutes>]         list git's own lock and temp files left behind (e.g. by a
                                                   Cowork VM that lost its delete grant); --clear moves them to
                                                   <git-dir>/stale-locks/<UTC time>/ — never deletes — when no
                                                   git process runs and each is older than --min-age (default 10)

Worktrees live in <repo>/.worktrees/<type>-<description>/ (must be git-ignored) and use absolute
paths, so a worktree only resolves from the environment that created it. See agents/README.md.
USAGE
}

# Absolute path of the MAIN checkout for the repo containing $PWD, even when run from a worktree.
main_root() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
    || die "not inside a git repository"
  dirname "$common"
}

cmd_new() {
  local name=${1:-} base=""
  [[ -n $name ]] || die "usage: wt new <type>/<description> [--base <branch>]"
  shift
  while [[ $# -gt 0 ]]; do
    case $1 in
      --base) base=${2:?--base needs a branch}; shift 2 ;;
      *) die "unknown option: $1" ;;
    esac
  done
  [[ $name =~ ^[a-z]+/[a-z0-9][a-z0-9-]*$ ]] \
    || die "branch must look like <type>/<lowercase-description> (got '$name')"

  local root slug path
  root=$(main_root)
  [[ -n $base ]] || base=$(base_branch "$root")
  slug=${name//\//-}
  path="$root/.worktrees/$slug"
  [[ ! -e $path ]] || die "already exists: $path"
  local_branch_exists "$root" "$base" || die "base branch '$base' does not exist locally"
  gitq -C "$root" check-ignore -q ".worktrees/$slug/" \
    || die ".worktrees/ is not git-ignored in $root — add it to .gitignore first"

  git -C "$root" worktree add -b "$name" "$path" "refs/heads/$base" >&2
  echo "wt: created $name from $base" >&2
  echo "wt: this worktree's path is absolute — it belongs to THIS environment" >&2
  echo "wt: cd \"$path\" and start your session there" >&2
  echo "$path"
}

cmd_path() {
  local name=${1:?usage: wt path <type>/<description>}
  local p; p="$(main_root)/.worktrees/${name//\//-}"
  [[ -d $p ]] || die "no such worktree: $p"
  echo "$p"
}

# admin_dir <root> <worktree-path>: the worktree's admin directory in <root>'s .git/worktrees/, found
# from the id at the end of the worktree's own `.git` file. Works even when that file points at another
# environment's path (/sessions/<old>/…/.git/worktrees/<id>): only the <id> is used. Empty if unknown.
admin_dir() {
  local root=$1 wpath=$2 link id common
  [[ -f $wpath/.git ]] || return 0
  link=$(sed -n 's/^gitdir: //p' "$wpath/.git")
  id=${link##*/}
  common=$(gitq -C "$root" rev-parse --path-format=absolute --git-common-dir)
  if [[ -n $id && -d $common/worktrees/$id ]]; then echo "$common/worktrees/$id"; fi
  return 0
}

cmd_rm() {
  local unlock=0 name="" a
  for a in "$@"; do
    case $a in
      --unlock) unlock=1 ;;
      -*) die "unknown option: $a" ;;
      *)  [[ -z $name ]] || die "usage: wt rm [--unlock] <type>/<description | slug>"; name=$a ;;
    esac
  done
  [[ -n $name ]] || die "usage: wt rm [--unlock] <type>/<description | slug>"
  local root path branch base admin registered reason="" was_locked=0
  root=$(main_root)
  base=$(base_branch "$root")
  local_branch_exists "$root" "$base" || die "base branch '$base' does not exist locally"
  path="$root/.worktrees/${name//\//-}"
  if [[ -d $path ]]; then
    admin=$(admin_dir "$root" "$path")
    [[ -n $admin ]] || die "$path is not a registered worktree of $root (no admin entry under .git/worktrees/)"
    registered=$(sed 's#/\.git$##' "$admin/gitdir")
    branch=$(sed -n 's#^ref: refs/heads/##p' "$admin/HEAD")
    # 1. Clean? Asked through the admin entry directly, so it works before any re-link and changes nothing.
    if [[ -n $(GIT_OPTIONAL_LOCKS=0 git --git-dir="$admin" --work-tree="$path" status --porcelain) ]]; then
      die "worktree not removed: uncommitted changes in $path — commit or discard them yourself (wt never forces)"
    fi
    # 1b. Merged? Checked before anything is removed: a refusal must leave both the directory and the
    #     branch in place (library audit 2026-10-14, finding 5). Same yardstick as drop_branch.
    local tip what
    if [[ -n $branch ]]; then
      [[ $branch != "$base" ]] || die "worktree not removed: it has the base branch '$base' checked out"
      tip=$(gitq -C "$root" rev-parse --verify -q "refs/heads/$branch") \
        || die "worktree not removed: its branch '$branch' does not exist"
      what="branch '$branch'"
    else
      tip=$(cat "$admin/HEAD")   # detached: its commit must already be on the base branch
      what="its detached HEAD (${tip:0:7})"
    fi
    gitq -C "$root" merge-base --is-ancestor "$tip" "refs/heads/$base" \
      || die "worktree not removed: $what is not merged into '$base' — merge it first, or ask the owner (wt never forces)"
    # 2. Locked? A lock means some session claimed it; removing it is a deliberate, owner-approved step.
    if [[ -f $admin/locked ]]; then
      was_locked=1
      reason=$(cat "$admin/locked")
      (( unlock )) \
        || die "worktree is locked${reason:+ (\"$reason\")}. If that session is finished, re-run: wt rm --unlock $name"
    fi
    # 3. Registered under another environment's path (e.g. a Cowork VM mount)? Re-link it to the path
    #    this environment sees. Only reached when the removal will go ahead, so a refused rm never
    #    re-homes a worktree that is live elsewhere.
    if [[ $registered != "$path" ]]; then
      git -C "$root" worktree repair "$path" >&2 \
        || die "could not re-link $path (registered as $registered) — git worktree repair failed"
      echo "wt: re-linked worktree registered as $registered to $path" >&2
    fi
    if (( was_locked )); then
      git -C "$root" worktree unlock "$path"
      echo "wt: unlocked${reason:+ (was: $reason)}" >&2
    fi
    if ! git -C "$root" worktree remove "$path"; then
      if (( was_locked )); then git -C "$root" worktree lock --reason "$reason" "$path" 2>/dev/null || true; fi
      die "worktree not removed (git refused; lock restored if there was one) — wt never forces"
    fi
    echo "wt: removed worktree $path" >&2
    if [[ -n $branch ]]; then
      drop_branch "$root" "$base" "$branch" \
        || echo "wt: the branch was kept — that is information, not an error to work around" >&2
    fi
    return 0
  fi
  (( ! unlock )) || die "--unlock applies to a worktree, and there is none at $path"
  # No worktree: treat the name as a branch name. Any existing local branch qualifies — including
  # single-word ones such as `dev`, which `status` lists as "remove: wt rm dev" (backlog item 14).
  # drop_branch still refuses the base branch and anything not merged into it.
  gitq -C "$root" check-ref-format --branch "$name" >/dev/null 2>&1 \
    || die "no worktree at $path, and '$name' is not a valid branch name"
  gitq -C "$root" rev-parse --verify -q "refs/heads/$name" >/dev/null \
    || die "no worktree at $path and no branch named '$name'"
  drop_branch "$root" "$base" "$name" || exit 1
}

# report_repo <repo> <stale-days> <now>: one repo's status. Text goes to stdout; with JSON=1 the text is
# suppressed and the repo's record is appended to J_REPOS instead (schema wt.status/1, see cmd_status).
report_repo() {
  local repo=$1 stale=$2 now=$3
  local base branch dirty flag="" jflags=""
  base=$(base_branch "$repo")
  branch=$(gitq -C "$repo" branch --show-current)
  if ! local_branch_exists "$repo" "$base"; then
    say '%s  [%s]  !! base branch '\''%s'\'' does not exist locally; check wt.base\n' "$repo" "$branch" "$base"
    ISSUES=$((ISSUES + 1))
    J_REPOS+="${J_REPOS:+,}{\"path\":$(json_str "$repo"),\"branch\":$(json_str "$branch"),\"base\":$(json_str "$base"),\"base_exists\":false,\"main_dirty\":null,\"flags\":[\"base-missing\"],\"worktrees\":[],\"branches\":[],\"foreign_refs\":[]}"
    return 0 # keep multi-repo scans running, without inventing ancestry or cleanup hints
  fi
  dirty=$(gitq -C "$repo" status --porcelain | wc -l)
  [[ $branch == "$base" ]] || { flag+="  !! main checkout is on '$branch', not '$base'"; jflags+="${jflags:+,}\"main-off-base\""; }
  (( dirty == 0 )) || { flag+="  !! $dirty uncommitted change(s) in main checkout"; jflags+="${jflags:+,}\"main-dirty\""; }
  [[ -z $flag ]] || ISSUES=$((ISSUES + 1))
  say '%s  [%s]%s\n' "$repo" "$branch" "$flag"

  local line wpath="" wbranch="" whead="" gitnote="" n=0 d ahead ct age mark bad why rev unreach=0 here hint wslug
  local jw="" jb="" jr="" isstale merged
  while IFS= read -r line; do
    case $line in
      "worktree "*) wpath=${line#worktree } ;;
      "HEAD "*)     whead=${line#HEAD } ;;
      "branch "*)   wbranch=${line#branch refs/heads/} ;;
      locked|"locked "*)     gitnote+="${gitnote:+, }locked" ;;
      prunable|"prunable "*) gitnote+="${gitnote:+, }prunable" ;;
      "")
        if [[ -n $wpath ]]; then
          n=$((n + 1))
          if (( n > 1 )); then   # record 1 is the main checkout
            # Ref-based facts come from the main repo, so they work even when the worktree's
            # directory is out of reach. A detached worktree is measured at its own HEAD commit.
            rev=${wbranch:-$whead}
            ahead=$(gitq -C "$repo" rev-list --count "refs/heads/$base..$rev" 2>/dev/null || echo "?")
            ct=$(gitq -C "$repo" log -1 --format=%ct "$rev" 2>/dev/null || echo "$now")
            age=$(( (now - ct) / 86400 )); mark=""; bad=0; why=""; d=""; isstale=false; merged=false; hint=""
            # Reachability: the directory must exist and be readable/searchable here, and git must
            # be able to run in it. Each check is guarded, so a failure is a finding, not an abort
            # (set -e / pipefail would otherwise kill the whole report — see agents/README.md).
            if [[ ! -e $wpath ]]; then
              why="missing"
            elif [[ ! -d $wpath || ! -r $wpath || ! -x $wpath ]]; then
              why="unreadable"
            elif ! d=$(gitq -C "$wpath" status --porcelain 2>/dev/null | wc -l); then
              why="git-error"; d=""
            fi
            # Registered under another environment's path, but the directory is here under .worktrees/
            # (same disk, different mount path)? Then `wt rm` can re-link and remove it from here.
            here=""
            if [[ -n $why && -d $repo/.worktrees/${wpath##*/} && $repo/.worktrees/${wpath##*/} != "$wpath" ]]; then
              here=".worktrees/${wpath##*/}"
            fi
            if [[ -n $why ]]; then
              mark+="  UNREACHABLE($why${gitnote:+; git: $gitnote})"; bad=1; unreach=$((unreach + 1))
              [[ -z $here ]] || mark+="  found here at $here"
            else
              (( d == 0 )) || { mark+="  DIRTY($d)"; bad=1; }
              [[ -z $gitnote ]] || mark+="  ($gitnote)"
            fi
            (( age < stale )) || { mark+="  STALE(${age}d)"; bad=1; isstale=true; }
            if [[ $ahead == 0 && -n $wbranch ]] && is_merged "$repo" "$base" "$wbranch"; then
              merged=true
              if [[ -n $why && -z $here ]]; then
                hint="remove it from the environment that has its directory"
              elif [[ ${wpath%/*} != */.worktrees ]]; then
                # Not under .worktrees/ (created by hand): wt rm cannot address it. Say so plainly.
                hint="outside .worktrees/ — remove with: git worktree remove ${wpath}"
              else
                # wt rm maps <type>/<description> to its slug; for any other branch/dir pairing,
                # name the directory (slug) so the hint always resolves.
                wslug=${wpath##*/}
                [[ $wslug != "${wbranch//\//-}" ]] || wslug=$wbranch
                hint="wt rm"; [[ $gitnote != *locked* ]] || hint+=" --unlock"; hint+=" $wslug"
              fi
              mark+="  MERGED -> $hint"; bad=1
            fi
            ISSUES=$((ISSUES + bad))
            say '    worktree %-34s %-38s +%s vs %s%s\n' "${wpath#"$repo"/}" "${wbranch:-(detached)}" "$ahead" "$base" "$mark"
            if (( JSON )); then
              local jnotes="" note
              if [[ -n $gitnote ]]; then
                while IFS= read -r note; do jnotes+="${jnotes:+,}$(json_str "$note")"; done <<<"${gitnote//, /$'\n'}"
              fi
              jw+="${jw:+,}{\"path\":$(json_str "$wpath"),\"branch\":$(json_opt "$wbranch"),\"head\":$(json_opt "$whead")"
              jw+=",\"ahead\":$(json_int "$ahead"),\"age_days\":$age,\"reachable\":$([[ -z $why ]] && echo true || echo false)"
              jw+=",\"unreachable\":$(json_opt "$why"),\"found_here\":$(json_opt "$here"),\"dirty\":$(json_int "$d")"
              jw+=",\"git_notes\":[$jnotes],\"stale\":$isstale,\"merged\":$merged,\"hint\":$(json_opt "$hint")"
              jw+=",\"flagged\":$([[ $bad == 1 ]] && echo true || echo false)}"
            fi
          fi
        fi
        wpath=""; wbranch=""; whead=""; gitnote="" ;;
    esac
  done < <(gitq -C "$repo" worktree list --porcelain; echo)
  if (( unreach > 0 )); then
    say '%s %s %s\n' "    note: UNREACHABLE = registered here but not reachable at its registered path. Never" \
         "'git worktree prune' it from here (agents/README.md § Recovery). If it is 'found here', wt rm" \
         "re-links and removes it once its session is finished; otherwise handle it where it was created."
  fi

  local checked b
  checked=$(gitq -C "$repo" worktree list --porcelain | sed -n 's#^branch refs/heads/##p')
  while IFS= read -r b; do
    [[ $b != "$base" ]] || continue
    ! grep -qxF "$b" <<<"$checked" || continue
    ahead=$(gitq -C "$repo" rev-list --count "refs/heads/$base..$b" 2>/dev/null || echo 0)
    if (( ahead > 0 )); then
      say '    parked   %-34s %-38s +%s vs %s  (no worktree)\n' "-" "$b" "$ahead" "$base"
      jb+="${jb:+,}{\"name\":$(json_str "$b"),\"state\":\"parked\",\"ahead\":$ahead,\"hint\":null}"
      ISSUES=$((ISSUES + 1))
    elif is_merged "$repo" "$base" "$b"; then
      say '    merged   %-34s %-38s +0 vs %s  (no worktree; remove: wt rm %s)\n' "-" "$b" "$base" "$b"
      jb+="${jb:+,}{\"name\":$(json_str "$b"),\"state\":\"merged\",\"ahead\":0,\"hint\":$(json_str "wt rm $b")}"
      ISSUES=$((ISSUES + 1))
    fi
  done < <(gitq -C "$repo" for-each-ref --format='%(refname:short)' refs/heads)
  local ns
  while IFS= read -r ns; do
    [[ -n $ns ]] || continue
    say '    refs     %s  — written by another tool; information only (not counted by --strict)\n' "$ns"
    local cnt=${ns##*(}; cnt=${cnt%% *}
    jr+="${jr:+,}{\"namespace\":$(json_str "${ns%% (*}"),\"count\":$(json_int "$cnt")}"
  done < <(foreign_refs "$repo")
  J_REPOS+="${J_REPOS:+,}{\"path\":$(json_str "$repo"),\"branch\":$(json_opt "$branch"),\"base\":$(json_str "$base"),\"base_exists\":true"
  J_REPOS+=",\"main_dirty\":$dirty,\"flags\":[$jflags],\"worktrees\":[$jw],\"branches\":[$jb],\"foreign_refs\":[$jr]}"
  return 0
}

cmd_status() {
  local target="" all=0 strict=0 a
  for a in "$@"; do
    case $a in
      --strict) strict=1 ;;
      --all)    all=1 ;;
      --json)   JSON=1 ;;
      -*)       die "unknown option: $a" ;;
      *)        [[ -z $target ]] || die "only one scan-root allowed (got '$target' and '$a')"; target=$a ;;
    esac
  done
  (( all == 0 )) || [[ -z $target ]] || die "--all and an explicit scan-root are mutually exclusive"
  local now; now=$(date +%s); ISSUES=0; J_REPOS=""
  if [[ -z $target ]] && (( all == 0 )); then
    # Default: only the repo containing $PWD (from the main checkout or any of its worktrees), so
    # --strict can never fail because of an unrelated repo.
    local common
    common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
      || die "not inside a git repository — run from a repo, pass a path, or use --all"
    report_repo "$(dirname "$common")" "$(stale_days "$(dirname "$common")")" "$now"
  else
    local scan=${target:-${WT_SCAN_ROOT:-$HOME/devops/dev}} g
    [[ -d $scan ]] || die "scan root not found: $scan (pass a path or set WT_SCAN_ROOT)"
    while IFS= read -r g; do
      report_repo "$(dirname "$g")" "$(stale_days "$(dirname "$g")")" "$now"
    done < <(find "$scan" -maxdepth 5 \( -name node_modules -o -name .worktrees \) -prune -o -type d -name .git -print 2>/dev/null | sort)
  fi
  if (( JSON )); then
    printf '{"schema":"wt.status/1","strict":%s,"issues":%d,"clean":%s,"repos":[%s]}\n' \
      "$( (( strict )) && echo true || echo false)" "$ISSUES" "$( (( ISSUES == 0 )) && echo true || echo false)" "$J_REPOS"
  fi
  if (( strict )); then
    if (( ISSUES > 0 )); then
      echo "wt: --strict: $ISSUES item(s) need attention" >&2
      return 1
    fi
    echo "wt: --strict: clean" >&2
  fi
  return 0
}

# ---------------------------------------------------------------------------------------------
# locks: git's own lock files (*.lock) and temporary object files (tmp_obj_*, tmp_pack_*,
# tmp_idx_*) under the repo's common git dir, which covers every worktree's index.lock too.
# A git process that cannot delete them (a Cowork VM whose delete grant reset) leaves them
# behind and every later git command fails. Listing is read-only. --clear moves them aside
# instead of deleting them (backlog item 10), and only when:
#   - no git process is running here (pgrep -x git; a VM's processes are invisible to the
#     host, which is what --min-age is for), and
#   - each file is at least --min-age minutes old ($WT_LOCK_MIN_AGE, default 10).
# A worktree's `locked` marker is not a lock file: `wt rm --unlock` handles that.
cmd_locks() {
  local clear=0 min_age=${WT_LOCK_MIN_AGE:-10}
  while [[ $# -gt 0 ]]; do
    case $1 in
      --clear)   clear=1; shift ;;
      --min-age) [[ ${2:-} =~ ^[0-9]+$ ]] || die "--min-age needs a whole number of minutes"
                 min_age=$2; shift 2 ;;
      *)         die "usage: wt locks [--clear] [--min-age <minutes>]" ;;
    esac
  done
  local repo common now f rel age
  repo=$(main_root)
  common=$(gitq -C "$repo" rev-parse --path-format=absolute --git-common-dir)
  now=$(date +%s)
  local -a files=() young=()
  while IFS= read -r f; do files+=("$f"); done < <(
    find "$common" -path "$common/stale-locks" -prune -o -type f \
      \( -name '*.lock' -o -name 'tmp_obj_*' -o -name 'tmp_pack_*' -o -name 'tmp_idx_*' \) -print | sort)
  if (( ${#files[@]} == 0 )); then
    printf 'wt locks: no git lock or temporary files in %s\n' "$common"
    return 0
  fi
  printf 'wt locks: %d file(s) in %s\n' "${#files[@]}" "$common"
  for f in "${files[@]}"; do
    rel=${f#"$common"/}
    age=$(( (now - $(stat -c %Y "$f")) / 60 ))
    if (( age < min_age )); then
      young+=("$rel"); printf '  %5dm  %s  (younger than %d min: may be in use)\n' "$age" "$rel" "$min_age"
    else
      printf '  %5dm  %s\n' "$age" "$rel"
    fi
  done
  if (( ! clear )); then
    printf 'wt locks: listed only. --clear moves them aside when no git process runs and each is older than %d min\n' "$min_age"
    return 0
  fi
  local pids
  if ! command -v pgrep >/dev/null 2>&1; then
    die "--clear refused: pgrep not found, so running git processes cannot be ruled out"
  fi
  pids=$(pgrep -x git | tr '\n' ' ' || true)
  [[ -z ${pids// /} ]] || die "--clear refused: git is running (pid ${pids% }) — wait for it to finish"
  (( ${#young[@]} == 0 )) || die "--clear refused: ${#young[@]} file(s) younger than $min_age min (--min-age to change)"
  local dest
  dest="$common/stale-locks/$(date -u +%Y%m%dT%H%M%SZ)"
  for f in "${files[@]}"; do
    rel=${f#"$common"/}
    mkdir -p "$dest/$(dirname "$rel")"
    mv -n -- "$f" "$dest/$rel" || die "could not move $rel (permissions? in a Cowork VM, run wt locks from the host)"
  done
  printf 'wt locks: moved %d file(s) to %s — nothing was deleted; remove that directory once git works again\n' "${#files[@]}" "$dest"
}

# ---------------------------------------------------------------------------------------------
# land: integrate a topic branch the one way `main` accepts (contract v1.2: pull request, merge
# commit, `check` required) and verify the result (backlog items 9, 11, 13). Before anything leaves
# this machine it refuses a branch that:
#   - has nothing to land, or whose tip is already in the base (a fast-forward or no-op), or
#   - has no valid handoff block (contract C4.3), or unreviewed commits after it, or
#   - is checked out in a worktree with uncommitted changes.
# Then: push the branch (never forced), open its PR or reuse the open one, wait for the required
# checks, `gh pr merge --merge --match-head-commit <tip>` (GitHub merges only that exact commit),
# fetch, and verify that the base's new first-parent merge commit has the tip as its second parent.
# Finally fast-forwards the local base when the main checkout is clean and on it. Never removes the
# branch or its worktree: cleanup is the owner's (GOVERNANCE.md Rule 13).
#
# Handoff rules: the newest commit on the branch (non-merge, not in the base) whose message has a
# "Handoff:" line carries the block. It needs every key of HANDOFF_KEYS, each non-empty and with no
# unfilled <placeholder>, and `status: ready-for-integration`. Commits after it may only be merges
# of the base into the branch, or `chore` commits (an integrator's index entries).
HANDOFF_KEYS=(role scope status index-entries governance-changes verified not-verified open-questions)
L_PROBLEMS=() L_NOTES=()
l_problem() { L_PROBLEMS+=("$1"); echo "wt land: !! $1" >&2; }
l_note()    { L_NOTES+=("$1"); echo "wt land: $1" >&2; }

# handoff_block <message>: print the key/value lines of the LAST "Handoff:" block in <message>, one
# "key<TAB>value" per key; continuation lines (deeper indent, e.g. "    - INDEX.md …") are appended to
# the previous key's value with "; ". The block ends at a blank or unindented line (e.g. a trailer).
handoff_block() {
  awk '
    /^Handoff:[[:space:]]*$/ { inblk = 1; n = 0; delete k; delete v; ind = -1; next }
    inblk {
      if ($0 ~ /^[[:space:]]*$/ || $0 !~ /^[[:space:]]/) { inblk = 0; done = 1; next }
      match($0, /^[[:space:]]+/); d = RLENGTH
      line = substr($0, d + 1)
      if ((ind < 0 || d <= ind) && line ~ /^[a-z][a-z-]*:/) {
        ind = d; key = line; sub(/:.*/, "", key); val = line; sub(/^[a-z][a-z-]*:[[:space:]]*/, "", val)
        k[++n] = key; v[n] = val
      } else if (n > 0) {
        v[n] = (v[n] == "" ? line : v[n] "; " line)
      }
    }
    END { for (i = 1; i <= n; i++) printf "%s\t%s\n", k[i], v[i] }
  ' <<<"$1"
}

cmd_land() {
  local check_only=0 name="" a
  for a in "$@"; do
    case $a in
      --check)   check_only=1 ;;
      --json)    JSON=1 ;;
      -*)        die "unknown option: $a (usage: wt land [--check] [--json] <branch>)" ;;
      *)         [[ -z $name ]] || die "usage: wt land [--check] [--json] <branch>"; name=$a ;;
    esac
  done
  [[ -n $name ]] || die "usage: wt land [--check] [--json] <branch>"
  local root base yard tip="" ahead=0 hcommit="" hstatus="" later=0 pr_num="" pr_url="" merge="" synced=0 result
  root=$(main_root)
  base=$(base_branch "$root")
  local_branch_exists "$root" "$base" || die "base branch '$base' does not exist locally"
  L_PROBLEMS=() L_NOTES=()

  # Which branch: <type>/<description>, or the name of any local branch.
  if [[ $name == "$base" ]]; then
    l_problem "'$name' is the base branch"
  elif ! tip=$(gitq -C "$root" rev-parse --verify -q "refs/heads/$name^{commit}"); then
    l_problem "no local branch named '$name'"; tip=""
  fi

  if [[ -n $tip ]]; then
    # The yardstick is the newer of the local base and origin/<base>: when landing for real,
    # origin/<base> is fetched first, so it is the server's view; --check uses no network.
    if (( ! check_only )); then
      git -C "$root" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" \
        || die "could not fetch origin/$base"
    fi
    yard="refs/heads/$base"
    if gitq -C "$root" rev-parse --verify -q "refs/remotes/origin/$base" >/dev/null \
       && gitq -C "$root" merge-base --is-ancestor "$yard" "refs/remotes/origin/$base"; then
      yard="refs/remotes/origin/$base"
    fi

    # 1. Something to land, as a merge commit (items 9 and 13: a fast-forward leaves no trace).
    ahead=$(gitq -C "$root" rev-list --count "$yard..$tip")
    if gitq -C "$root" merge-base --is-ancestor "$tip" "$yard"; then
      l_problem "'$name' (${tip:0:7}) is already in $base — nothing to land; a fast-forward would leave no merge commit"
    elif (( ahead == 0 )); then
      l_problem "'$name' has no commits ahead of $base"
    fi

    # 2. Its worktree, if any reachable one, is clean.
    local wl wp="" wb=""
    while IFS= read -r wl; do
      case $wl in
        "worktree "*) wp=${wl#worktree } ;;
        "branch "*)   wb=${wl#branch refs/heads/} ;;
        "")
          if [[ $wb == "$name" && -n $wp ]]; then
            if [[ -d $wp ]]; then
              [[ -z $(gitq -C "$wp" status --porcelain 2>/dev/null) ]] \
                || l_problem "uncommitted changes in its worktree $wp — commit them (handoff included) first"
            else
              l_note "its worktree $wp is not reachable from here; landing the committed branch only"
            fi
          fi
          wp=""; wb="" ;;
      esac
    done < <(gitq -C "$root" worktree list --porcelain; echo)

    # 3. The handoff block (contract C4.3).
    local c msg
    while IFS= read -r c; do
      msg=$(gitq -C "$root" log -1 --format=%B "$c")
      if grep -qE '^Handoff:[[:space:]]*$' <<<"$msg"; then hcommit=$c; break; fi
    done < <(gitq -C "$root" rev-list --no-merges "$yard..$tip")
    if [[ -z $hcommit ]]; then
      (( ahead == 0 )) || l_problem "no handoff block in the branch's commits (contract C4.3: the final commit body ends with it)"
    else
      local blk key val k seen ph='<[^>]+>'
      blk=$(handoff_block "$msg")
      for k in "${HANDOFF_KEYS[@]}"; do
        seen=0
        while IFS=$'\t' read -r key val; do
          [[ $key == "$k" ]] || continue
          seen=1
          if [[ -z ${val//[[:space:]]/} ]]; then
            l_problem "handoff ${hcommit:0:7}: '$k' is empty"
          elif [[ $val =~ $ph ]]; then
            l_problem "handoff ${hcommit:0:7}: '$k' still has a placeholder ($val)"
          fi
          [[ $k != status ]] || hstatus=$val
          break
        done <<<"$blk"
        (( seen )) || l_problem "handoff ${hcommit:0:7}: '$k' is missing"
      done
      if [[ -n $hstatus && $hstatus != ready-for-integration && $hstatus != *"<"* ]]; then
        l_problem "handoff ${hcommit:0:7}: status is '$hstatus', not ready-for-integration"
      fi
      # Commits after the handoff: merges of the base into the branch, or chore commits only.
      local p subj chore='^chore(\([^)]*\))?!?: '
      while IFS= read -r c; do
        later=$((later + 1))
        read -ra p <<<"$(gitq -C "$root" rev-list --parents -n1 "$c")"
        if (( ${#p[@]} > 2 )); then
          local q
          for q in "${p[@]:2}"; do
            gitq -C "$root" merge-base --is-ancestor "$q" "$yard" \
              || l_problem "commit ${c:0:7} after the handoff merges something other than $base"
          done
        else
          subj=$(gitq -C "$root" log -1 --format=%s "$c")
          [[ $subj =~ $chore ]] \
            || l_problem "commit ${c:0:7} after the handoff is not a chore commit or a merge of $base: $subj"
        fi
      done < <(gitq -C "$root" rev-list "$yard..$tip" "^$hcommit")
    fi
  fi

  if (( ${#L_PROBLEMS[@]} > 0 )); then
    result=refused
  elif (( check_only )); then
    result=landable
    echo "wt land: '$name' (${tip:0:7}, +$ahead vs $base) is landable: handoff ${hcommit:0:7}, $later later commit(s)" >&2
  else
    result=failed
    land_remote "$root" "$base" "$name" "$tip" "$hcommit" && result=landed
  fi

  if (( JSON )); then
    local jp="" jn="" x
    for x in "${L_PROBLEMS[@]}"; do jp+="${jp:+,}$(json_str "$x")"; done
    for x in "${L_NOTES[@]}"; do jn+="${jn:+,}$(json_str "$x")"; done
    printf '{"schema":"wt.land/1","result":"%s","check_only":%s,"branch":%s,"base":%s,"tip":%s,"ahead":%s,' \
      "$result" "$(json_bool "$check_only")" "$(json_str "$name")" "$(json_str "$base")" "$(json_opt "$tip")" "$(json_int "$ahead")"
    printf '"handoff":{"commit":%s,"status":%s,"later_commits":%d},"pr":%s,"merge_commit":%s,"local_base_synced":%s,"problems":[%s],"notes":[%s]}\n' \
      "$(json_opt "$hcommit")" "$(json_opt "$hstatus")" "$later" \
      "$(if [[ -n $pr_num ]]; then printf '{"number":%s,"url":%s}' "$pr_num" "$(json_str "$pr_url")"; else printf null; fi)" \
      "$(json_opt "$merge")" "$(json_bool "$synced")" "$jp" "$jn"
  fi
  [[ $result == landed || $result == landable ]]
}

# land_remote <root> <base> <branch> <tip> <handoff-commit>: push, PR, wait, merge, verify, sync.
# Sets pr_num, pr_url, merge and synced in cmd_land's scope. Returns 1 (after l_problem) on failure.
# Timing: $WT_LAND_INTERVAL seconds between check polls (default 15), $WT_LAND_TIMEOUT overall
# (default 3600), $WT_LAND_APPEAR seconds for the first check to be reported (default 180).
land_remote() {
  local root=$1 base=$2 br=$3 tip=$4 hc=$5
  command -v gh >/dev/null 2>&1 || { l_problem "gh (GitHub CLI) not found — wt land opens and merges the pull request with it"; return 1; }
  gitq -C "$root" remote get-url origin >/dev/null 2>&1 || { l_problem "no 'origin' remote"; return 1; }

  # Push (never forced: a rejected push means the remote branch has commits this one lacks).
  if ! git -C "$root" push -q origin "refs/heads/$br:refs/heads/$br" >&2; then
    l_problem "git push of '$br' was rejected — fetch and merge origin/$br into it, then land again (wt never forces)"
    return 1
  fi
  l_note "pushed $br (${tip:0:7})"

  # Reuse the open PR for this branch, or open one.
  local line
  line=$(cd "$root" && gh pr list --head "$br" --base "$base" --state open --json number,url \
           --jq '.[0] | select(. != null) | "\(.number) \(.url)"') || { l_problem "gh pr list failed"; return 1; }
  if [[ -n $line ]]; then
    pr_num=${line%% *}; pr_url=${line#* }
    l_note "using open pull request #$pr_num ($pr_url)"
  else
    local title body
    title=$(gitq -C "$root" log -1 --format=%s "$hc")
    # shellcheck disable=SC2016  # the backticks are Markdown
    body=$(printf 'Opened by `wt land`. Handoff (commit %s):\n\n```text\n%s\n```\n' "${hc:0:7}" \
      "$(gitq -C "$root" log -1 --format=%B "$hc" | awk '
          /^Handoff:[[:space:]]*$/ { p = 1; out = "" }
          p { if ($0 ~ /^[[:space:]]*$/ || ($0 !~ /^[[:space:]]/ && $0 !~ /^Handoff:/)) p = 0; else out = out $0 "\n" }
          END { printf "%s", out }')")
    pr_url=$(cd "$root" && gh pr create --base "$base" --head "$br" --title "$title" --body "$body" | tail -n1) \
      || { l_problem "gh pr create failed"; return 1; }
    pr_num=${pr_url##*/}
    [[ $pr_num =~ ^[0-9]+$ ]] || { l_problem "could not read the new pull request's number from: $pr_url"; return 1; }
    l_note "opened pull request #$pr_num ($pr_url)"
  fi

  # Wait for the required checks. gh pr checks: exit 0 = all passed, 8 = pending, other = failed
  # or none reported yet (right after a push, until CI registers its runs).
  local interval=${WT_LAND_INTERVAL:-15} timeout=${WT_LAND_TIMEOUT:-3600} appear=${WT_LAND_APPEAR:-180}
  local start out rc
  start=$(date +%s)
  while :; do
    rc=0; out=$(cd "$root" && gh pr checks "$pr_num" --required 2>&1) || rc=$?
    if (( rc == 0 )); then l_note "required checks passed on #$pr_num"; break; fi
    local el=$(( $(date +%s) - start ))
    if (( rc != 8 )) && ! { grep -qiE 'no .*checks reported' <<<"$out" && (( el < appear )); }; then
      l_problem "required checks did not pass on #$pr_num — not merged. gh pr checks said: $(tail -n3 <<<"$out" | tr '\n' ' ')"
      return 1
    fi
    (( el < timeout )) || { l_problem "timed out after ${timeout}s waiting for checks on #$pr_num — not merged; run wt land again"; return 1; }
    sleep "$interval"
  done

  # Merge exactly the commit that was validated, with a merge commit.
  if ! (cd "$root" && gh pr merge "$pr_num" --merge --match-head-commit "$tip" >&2); then
    l_problem "gh pr merge --merge failed on #$pr_num"
    return 1
  fi

  # Verify (item 13): the base's first-parent line has a merge commit whose second parent is the tip.
  git -C "$root" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" \
    || { l_problem "merged on GitHub, but fetching origin/$base to verify failed — run wt status --strict"; return 1; }
  merge=$(gitq -C "$root" rev-list --first-parent --parents "refs/remotes/origin/$base" \
            | awk -v t="$tip" 'NF > 2 { for (i = 3; i <= NF; i++) if ($i == t) { print $1; exit } }')
  if [[ -z $merge ]]; then
    l_problem "#$pr_num reports merged, but origin/$base has no merge commit with ${tip:0:7} as a merged parent"
    return 1
  fi
  l_note "verified: merge commit ${merge:0:7} on origin/$base has ${tip:0:7} as its second parent"

  # Bring the local base up to date (fast-forward only), when that is safe.
  local cur
  cur=$(gitq -C "$root" branch --show-current)
  if [[ $cur == "$base" && -z $(gitq -C "$root" status --porcelain) ]]; then
    if git -C "$root" merge -q --ff-only "refs/remotes/origin/$base" >&2; then
      synced=1
      is_merged "$root" "$base" "$br" && l_note "local $base fast-forwarded; wt status now lists $br as merged"
    else
      l_note "local $base could not be fast-forwarded to origin/$base — check it with wt status"
    fi
  else
    l_note "main checkout is not clean on $base, so its $base was left alone; update it there: git pull --ff-only"
  fi
  l_note "cleanup is the owner's (Rule 13): wt rm $br removes the worktree and branch once you approve"
  return 0
}

# doctor: the machine-checkable part of the multi-agent-ready contract
# (https://github.com/djfiend/devops-templates/blob/main/docs/multi-agent-ready-contract.md § Machine checks). Read-only.
# FAIL = a MUST is not met (exit 1); warn = a SHOULD, or something to look at; info = never counts.
# --json: schema wt.doctor/1, every check as {level, id, message} plus the totals.
D_FAIL=0 D_WARN=0 J_CHECKS=""
d_rec()  { J_CHECKS+="${J_CHECKS:+,}{\"level\":\"$1\",\"id\":$(json_str "$2"),\"message\":$(json_str "$3")}"; }
d_ok()   { d_rec ok "$1" "$2";   say '  ok    %-6s %s\n' "$1" "$2"; }
d_fail() { d_rec fail "$1" "$2"; say '  FAIL  %-6s %s\n' "$1" "$2"; D_FAIL=$((D_FAIL + 1)); }
d_warn() { d_rec warn "$1" "$2"; say '  warn  %-6s %s\n' "$1" "$2"; D_WARN=$((D_WARN + 1)); }
d_info() { d_rec info "$1" "$2"; say '  info  %-6s %s\n' "$1" "$2"; }

cmd_doctor() {
  local repo="" a target=""
  for a in "$@"; do
    case $a in
      --json) JSON=1 ;;
      -*)     die "usage: wt doctor [--json] [<repo-path>]" ;;
      *)      [[ -z $target ]] || die "usage: wt doctor [--json] [<repo-path>]"; target=$a ;;
    esac
  done
  if [[ -n $target ]]; then
    [[ -d $target ]] || die "not a directory: $target"
    repo=$(cd "$target" && main_root)
  else
    repo=$(main_root)
  fi
  D_FAIL=0 D_WARN=0 J_CHECKS=""
  say 'wt doctor — %s\n' "$repo"

  # C1.1 / C1.2 — AGENTS.md and its required sections (heading text contains the section name).
  local agents=$repo/AGENTS.md sec headings
  if [[ -f $agents ]]; then
    d_ok C1.1 "AGENTS.md present"
    headings=$(grep -E '^#{2,} ' "$agents" | tr '[:upper:]' '[:lower:]')
    for sec in "What this repo is" "Commands" "Conventions" "Multi-agent operation" "Approval boundaries" "When you finish"; do
      if grep -qF -- "$(tr '[:upper:]' '[:lower:]' <<<"$sec")" <<<"$headings"; then
        d_ok C1.2 "AGENTS.md section: $sec"
      else
        d_fail C1.2 "AGENTS.md has no '## $sec' section"
      fi
    done
  else
    d_fail C1.1 "AGENTS.md missing at the repo root"
  fi

  # C1.3 — tool-specific instruction files, where present, point at AGENTS.md.
  local f found=0
  for f in CLAUDE.md GEMINI.md .github/copilot-instructions.md .clinerules .gemini/settings.json; do
    [[ -e $repo/$f ]] || continue
    found=1
    if grep -qF AGENTS.md "$repo/$f"; then d_ok C1.3 "$f points at AGENTS.md"
    else d_fail C1.3 "$f does not point at AGENTS.md"; fi
  done
  (( found )) || d_info C1.3 "no tool-specific instruction files (CLAUDE.md, .clinerules, …)"

  # C2.1 / C5.1 — .wtconfig declares the base branch and the gate.
  local cfg=$repo/.wtconfig base gate cur
  if [[ -f $cfg ]]; then
    d_ok C2.1 ".wtconfig present"
    base=$(git config -f "$cfg" --get wt.base || true)
    if [[ -n $base ]]; then
      d_ok C2.1 "wt.base = $base"
    else
      d_fail C2.1 "wt.base not set in .wtconfig"
    fi
    gate=$(git config -f "$cfg" --get wt.gate || true)
    if [[ -z $gate ]]; then
      d_fail C5.1 "wt.gate not set in .wtconfig"
    else
      # The gate is either a path run directly (`scripts/check.sh` — must exist and be executable) or
      # an interpreter running a script (`python3 scripts/lint.py --changed` — the script must exist;
      # it need not be executable). `python3 -m mod` / `-c code` name no script file to check.
      local -a gw; read -ra gw <<<"$gate"
      local exe=${gw[0]} script="" runner="" w
      case ${exe##*/} in
        python|python[0-9]*|bash|sh|dash|zsh|perl|ruby|node)
          runner=$exe
          for w in "${gw[@]:1}"; do
            case $w in
              -m|-c) break ;;
              -*)    continue ;;
              *)     script=$w; break ;;
            esac
          done ;;
        *) [[ $exe != */* ]] || script=$exe ;;
      esac
      if [[ -n $script && ! -e $repo/$script ]]; then
        d_warn C5.1 "wt.gate = $gate — but $script does not exist (declared ahead of the gate?)"
      elif [[ -n $script && -z $runner && ! -x $repo/$script ]]; then
        d_fail C5.1 "wt.gate = $gate — $script is not executable"
      elif [[ -n $runner ]]; then
        d_ok C5.1 "wt.gate = $gate (${script:-module/inline code} run by ${runner##*/})"
      else
        d_ok C5.1 "wt.gate = $gate"
      fi
      if [[ -f $agents ]] && ! grep -qF -- "${script:-$exe}" "$agents"; then
        d_warn C5.1 "AGENTS.md does not mention the gate (${script:-$exe})"
      fi
    fi
  else
    d_fail C2.1 ".wtconfig missing (declares wt.base and wt.gate)"
    d_fail C5.1 "no gate declared (wt.gate in .wtconfig)"
  fi
  base=$(base_branch "$repo")
  if local_branch_exists "$repo" "$base"; then
    d_ok C2.1 "base branch '$base' exists"
  else
    d_fail C2.1 "base branch '$base' does not exist locally"
  fi
  cur=$(gitq -C "$repo" branch --show-current)
  if [[ $cur == "$base" ]]; then d_ok C2.1 "main checkout is on '$base'"
  else d_fail C2.1 "main checkout is on '${cur:-(detached)}', not '$base'"; fi

  # C2.3 — --no-ff merges. A fast-forward leaves no trace, so this can only be a hint.
  local direct
  if ! local_branch_exists "$repo" "$base"; then
    d_info C2.3 "merge history not checked: no local base branch '$base'"
  else
    direct=$(gitq -C "$repo" rev-list --count --first-parent --no-merges --since=30.days "refs/heads/$base" 2>/dev/null || echo 0)
    if (( direct > 0 )); then
      d_info C2.3 "$direct non-merge commit(s) on '$base' in 30 days — direct commits or fast-forwarded topic branches; since contract v1.2 every change arrives through a pull request with a merge commit"
    else
      d_ok C2.3 "no non-merge commits on '$base' in 30 days"
    fi
  fi

  # C3.1 / C8.3 — ignore rules.
  if gitq -C "$repo" check-ignore -q .worktrees/x; then d_ok C3.1 ".worktrees/ is git-ignored"
  else d_fail C3.1 ".worktrees/ is not git-ignored"; fi
  if gitq -C "$repo" check-ignore -q .claude/settings.local.json; then d_ok C8.3 ".claude/settings.local.json is git-ignored"
  else d_fail C8.3 ".claude/settings.local.json is not git-ignored"; fi

  # C10.1 — enforcement where the tool supports it (Claude Code).
  if [[ -f $repo/.claude/settings.json ]]; then d_ok C10.1 ".claude/settings.json present"
  else d_warn C10.1 ".claude/settings.json missing (Claude Code deny/ask rules)"; fi

  # C10.3 — the commit guard for every tool: the contract's git hooks, active through
  # core.hooksPath (local config, not versioned: devops-new / devops-update set it).
  local hp
  hp=$(gitq -C "$repo" config --get core.hooksPath || true)
  if [[ ! -e $repo/.githooks/pre-commit ]]; then
    d_fail C10.3 ".githooks/pre-commit missing — update the contract layer (devops-templates v1.3.0 or later): devops-update"
  elif [[ $hp != .githooks ]]; then
    d_fail C10.3 "core.hooksPath is '${hp:-unset}', not .githooks — run: git config core.hooksPath .githooks"
  elif [[ ! -x $repo/.githooks/pre-commit || ! -x $repo/.githooks/pre-merge-commit ]]; then
    d_fail C10.3 ".githooks/pre-commit or pre-merge-commit is not executable"
  else
    d_ok C10.3 "commit guard active (core.hooksPath = .githooks)"
  fi

  # C2.5 — no fast-forward merges and no merge pulls in this clone (local config).
  local mff pff
  mff=$(gitq -C "$repo" config --get merge.ff || true)
  pff=$(gitq -C "$repo" config --get pull.ff || true)
  if [[ $mff == false && $pff == only ]]; then
    d_ok C2.5 "merge.ff = false, pull.ff = only"
  else
    d_warn C2.5 "merge.ff = ${mff:-unset}, pull.ff = ${pff:-unset} — run: git config merge.ff false && git config pull.ff only"
  fi

  # C9.3 — refs written by other tools: information only.
  local ns
  while IFS= read -r ns; do
    [[ -n $ns ]] && d_info C9.3 "foreign refs: $ns"
  done < <(foreign_refs "$repo")

  # C6 — leftovers (in-flight work is normal mid-task, so this warns rather than fails).
  ISSUES=0
  local json_was=$JSON
  report_repo "$repo" "$(stale_days "$repo")" "$(date +%s)" >/dev/null
  JSON=$json_was J_REPOS=""
  if (( ISSUES == 0 )); then d_ok C6 "wt status --strict is clean"
  else d_warn C6 "wt status flags $ISSUES item(s) — run: wt status"; fi

  say 'wt doctor: %d failed, %d warning(s)\n' "$D_FAIL" "$D_WARN"
  if (( JSON )); then
    printf '{"schema":"wt.doctor/1","repo":%s,"failed":%d,"warnings":%d,"ok":%s,"checks":[%s]}\n' \
      "$(json_str "$repo")" "$D_FAIL" "$D_WARN" "$( (( D_FAIL == 0 )) && echo true || echo false)" "$J_CHECKS"
  fi
  (( D_FAIL == 0 ))
}

case ${1:-} in
  doctor) shift; cmd_doctor "$@" ;;
  locks)  shift; cmd_locks "$@" ;;
  new)    shift; cmd_new "$@" ;;
  status) shift; cmd_status "$@" ;;
  path)   shift; cmd_path "$@" ;;
  rm)     shift; cmd_rm "$@" ;;
  land)   shift; cmd_land "$@" ;;
  ""|-h|--help|help) usage ;;
  *) usage >&2; exit 2 ;;
esac
