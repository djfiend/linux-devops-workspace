#!/usr/bin/env bash
# wt — git worktree helper: one worktree per unit of work, inside the repo.
#
# Shipped in the devops-workspace package (linux-devops-workspace repo) and run by the `wt`
# console script (devops_workspace/wt/__init__.py), which execs bash on this file. Tests:
# tests/wt/test_wt.sh. Library references below (agents/README.md, GOVERNANCE.md) are in
# djfiend/library, which defines the multi-agent rules this tool implements.
#
#   wt new <type>/<description> [--base <branch>]   create worktree + branch, print its path
#   wt status [--strict] [--all | <scan-root>]       what's in flight in THIS repo; --all: every repo under
#                                                    $WT_SCAN_ROOT (default ~/devops/dev); <scan-root>: every
#                                                    repo under that path. --strict exits 1 if anything is flagged.
#                                                    Read-only: never prunes, locks, or removes anything
#   wt path <type>/<description>                     print a worktree's path
#   wt rm [--unlock] <type>/<description | slug>     remove a clean worktree and its merged branch; given a
#                                                    full <type>/<description> with no worktree, removes
#                                                    just the merged branch. --unlock: also remove a
#                                                    locked worktree, re-linking it first if it is
#                                                    registered under another environment's path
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
# Never forces anything: `rm` refuses on a dirty worktree or an unmerged branch, and only ever uses
# `git branch -d`. Removal is human-initiated (GOVERNANCE.md Rule 13): run it yourself, or approve it
# at the agent harness prompt; an agent that is not approved lists the leftovers under "Pending cleanup".
set -euo pipefail

die() { echo "wt: $*" >&2; exit 1; }
gitq() { GIT_OPTIONAL_LOCKS=0 git "$@"; }   # never take .git/index.lock for read-only queries
ISSUES=0                                      # things `status` flagged; drives `status --strict`

# Integration branch of the repo at $1: origin's default branch if known, else main; falls back to
# whatever the main checkout is on if that branch does not exist locally.
base_branch() {
  local repo=$1 base
  base=$(gitq -C "$repo" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##' || true)
  [[ -n $base ]] || base=main
  gitq -C "$repo" rev-parse --verify -q "$base" >/dev/null 2>&1 || base=$(gitq -C "$repo" branch --show-current)
  echo "$base"
}

# is_merged <repo> <base> <branch>: true when the branch's tip is already inside <base> *through a
# merge commit* — an ancestor of <base> that is not on <base>'s first-parent line. A branch parked at
# an old <base> commit with no work of its own sits ON that line, so it is not reported as merged.
# This relies on the library's --no-ff merge rule (GOVERNANCE.md Branching Strategy).
is_merged() {
  local repo=$1 base=$2 br=$3 tip fp
  tip=$(gitq -C "$repo" rev-parse --verify -q "refs/heads/$br") || return 1
  gitq -C "$repo" merge-base --is-ancestor "$tip" "$base" || return 1
  fp=$(gitq -C "$repo" rev-list --first-parent "$base")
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
  if ! gitq -C "$root" merge-base --is-ancestor "$tip" "$base"; then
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
  wt status [--strict] [--all | <scan-root>]       what's in flight in THIS repo; --all: every repo under
                                                   $WT_SCAN_ROOT (default ~/devops/dev); <scan-root>: every
                                                   repo under that path. --strict exits 1 if anything is flagged
  wt path <type>/<description>                     print a worktree's path
  wt rm [--unlock] <type>/<description | slug>     remove a clean worktree and its merged branch; given a
                                                   full <type>/<description> with no worktree, removes
                                                   just the merged branch. --unlock: also remove a
                                                   locked worktree, re-linking it first if it is
                                                   registered under another environment's path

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
  local name=${1:-} base=main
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
  slug=${name//\//-}
  path="$root/.worktrees/$slug"
  [[ ! -e $path ]] || die "already exists: $path"
  gitq -C "$root" rev-parse --verify -q "$base" >/dev/null || die "base branch '$base' not found"
  gitq -C "$root" check-ignore -q ".worktrees/$slug/" \
    || die ".worktrees/ is not git-ignored in $root — add it to .gitignore first"

  git -C "$root" worktree add -b "$name" "$path" "$base" >&2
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
        || echo "wt: the branch is still unmerged — that is information, not an error to work around" >&2
    fi
    return 0
  fi
  (( ! unlock )) || die "--unlock applies to a worktree, and there is none at $path"
  # No worktree: only a full <type>/<description> can name a branch (a slug is ambiguous).
  [[ $name == */* ]] || die "no worktree at $path — to remove a branch that has none, give its full <type>/<description> name"
  gitq -C "$root" rev-parse --verify -q "refs/heads/$name" >/dev/null \
    || die "no worktree at $path and no branch named '$name'"
  drop_branch "$root" "$base" "$name" || exit 1
}

report_repo() {
  local repo=$1 stale=$2 now=$3
  local base branch dirty flag=""
  base=$(base_branch "$repo")
  branch=$(gitq -C "$repo" branch --show-current)
  dirty=$(gitq -C "$repo" status --porcelain | wc -l)
  [[ $branch == "$base" ]] || flag+="  !! main checkout is on '$branch', not '$base'"
  (( dirty == 0 )) || flag+="  !! $dirty uncommitted change(s) in main checkout"
  [[ -z $flag ]] || ISSUES=$((ISSUES + 1))
  printf '%s  [%s]%s\n' "$repo" "$branch" "$flag"

  local line wpath="" wbranch="" whead="" gitnote="" n=0 d ahead ct age mark bad why rev unreach=0 here hint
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
            ahead=$(gitq -C "$repo" rev-list --count "$base..$rev" 2>/dev/null || echo "?")
            ct=$(gitq -C "$repo" log -1 --format=%ct "$rev" 2>/dev/null || echo "$now")
            age=$(( (now - ct) / 86400 )); mark=""; bad=0; why=""
            # Reachability: the directory must exist and be readable/searchable here, and git must
            # be able to run in it. Each check is guarded, so a failure is a finding, not an abort
            # (set -e / pipefail would otherwise kill the whole report — see agents/README.md).
            if [[ ! -e $wpath ]]; then
              why="missing"
            elif [[ ! -d $wpath || ! -r $wpath || ! -x $wpath ]]; then
              why="unreadable"
            elif ! d=$(gitq -C "$wpath" status --porcelain 2>/dev/null | wc -l); then
              why="git-error"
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
            (( age < stale )) || { mark+="  STALE(${age}d)"; bad=1; }
            if [[ $ahead == 0 && -n $wbranch ]] && is_merged "$repo" "$base" "$wbranch"; then
              if [[ -n $why && -z $here ]]; then
                hint="remove it from the environment that has its directory"
              else
                hint="wt rm"; [[ $gitnote != *locked* ]] || hint+=" --unlock"; hint+=" $wbranch"
              fi
              mark+="  MERGED -> $hint"; bad=1
            fi
            ISSUES=$((ISSUES + bad))
            printf '    worktree %-34s %-38s +%s vs %s%s\n' "${wpath#"$repo"/}" "${wbranch:-(detached)}" "$ahead" "$base" "$mark"
          fi
        fi
        wpath=""; wbranch=""; whead=""; gitnote="" ;;
    esac
  done < <(gitq -C "$repo" worktree list --porcelain; echo)
  if (( unreach > 0 )); then
    echo "    note: UNREACHABLE = registered here but not reachable at its registered path. Never" \
         "'git worktree prune' it from here (agents/README.md § Recovery). If it is 'found here', wt rm" \
         "re-links and removes it once its session is finished; otherwise handle it where it was created."
  fi

  local checked b
  checked=$(gitq -C "$repo" worktree list --porcelain | sed -n 's#^branch refs/heads/##p')
  while IFS= read -r b; do
    [[ $b != "$base" ]] || continue
    ! grep -qxF "$b" <<<"$checked" || continue
    ahead=$(gitq -C "$repo" rev-list --count "$base..$b" 2>/dev/null || echo 0)
    if (( ahead > 0 )); then
      printf '    parked   %-34s %-38s +%s vs %s  (no worktree)\n' "-" "$b" "$ahead" "$base"
      ISSUES=$((ISSUES + 1))
    elif is_merged "$repo" "$base" "$b"; then
      printf '    merged   %-34s %-38s +0 vs %s  (no worktree; remove: wt rm %s)\n' "-" "$b" "$base" "$b"
      ISSUES=$((ISSUES + 1))
    fi
  done < <(gitq -C "$repo" for-each-ref --format='%(refname:short)' refs/heads)
  return 0
}

cmd_status() {
  local target="" all=0 strict=0 a
  for a in "$@"; do
    case $a in
      --strict) strict=1 ;;
      --all)    all=1 ;;
      -*)       die "unknown option: $a" ;;
      *)        [[ -z $target ]] || die "only one scan-root allowed (got '$target' and '$a')"; target=$a ;;
    esac
  done
  (( all == 0 )) || [[ -z $target ]] || die "--all and an explicit scan-root are mutually exclusive"
  local now; now=$(date +%s); ISSUES=0
  if [[ -z $target ]] && (( all == 0 )); then
    # Default: only the repo containing $PWD (from the main checkout or any of its worktrees), so
    # --strict can never fail because of an unrelated repo.
    local common
    common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) \
      || die "not inside a git repository — run from a repo, pass a path, or use --all"
    report_repo "$(dirname "$common")" "${WT_STALE_DAYS:-7}" "$now"
  else
    local scan=${target:-${WT_SCAN_ROOT:-$HOME/devops/dev}} g
    [[ -d $scan ]] || die "scan root not found: $scan (pass a path or set WT_SCAN_ROOT)"
    while IFS= read -r g; do
      report_repo "$(dirname "$g")" "${WT_STALE_DAYS:-7}" "$now"
    done < <(find "$scan" -maxdepth 5 \( -name node_modules -o -name .worktrees \) -prune -o -type d -name .git -print 2>/dev/null | sort)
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

case ${1:-} in
  new)    shift; cmd_new "$@" ;;
  status) shift; cmd_status "$@" ;;
  path)   shift; cmd_path "$@" ;;
  rm)     shift; cmd_rm "$@" ;;
  ""|-h|--help|help) usage ;;
  *) usage >&2; exit 2 ;;
esac
