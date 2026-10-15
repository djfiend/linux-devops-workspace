# Migrating to v4 — installed package instead of `~/devops/` copies

**Applies to:** any machine that ran the toolkit at v3.x (`python3 init_workspace.py`
from a clone, which copied the scripts into `~/devops/`).
**Time:** ~10 minutes per machine. **Risk:** low — nothing in `~/devops/dev/` (your
workspace, projects, templates) changes.

## What changes

| | v3.x | v4.0 |
| --- | --- | --- |
| How you get it | `git clone`, then `python3 init_workspace.py` | `uv tool install git+ssh://…@v4.0.0` |
| Commands | `python3 ~/devops/new_project.py …` | `devops-new …` (on `PATH`) |
| Updates | `git pull` + re-run init (mtime copy to `~/devops/`) | `uv tool install --force …@<new tag>` |
| `wt` | `~/devops/dev/libraries/library/scripts/wt.sh` | `wt` (on `PATH`) |
| `~/devops/*.py`, `~/devops/lib/` | refreshed by every init | no longer used; reported as stale |

Command mapping: `init_workspace.py` → `devops-init`, `new_project.py` → `devops-new`,
`test_workspace.py` → `devops-test`, `list_projects.py` → `devops-list`. Flags are
unchanged.

The root `*.py` scripts still work from a clone for one release (they print a
deprecation note) and are removed in v5.0.0.

## Steps

Do these one at a time and check each result before moving on. Every code block
holds exactly one command, so each pastes cleanly into a terminal.

### 1. Check prerequisites

```bash
uv --version
```

```bash
python3 --version
```

```bash
ssh -T git@github.com
```

Any recent uv; Python 3.10 or newer. The repo is private, so `ssh -T` must greet
you (`Hi djfiend! You've successfully authenticated…`). Its "does not provide
shell access" line and exit code 1 are normal.

If `ssh -T` fails, use HTTPS with a credential helper instead
(`gh auth setup-git`) and replace `git+ssh://git@github.com/` with
`git+https://github.com/` below.

### 2. Install the package

```bash
uv tool install git+ssh://git@github.com/djfiend/linux-devops-workspace@v4.0.1
```

```bash
uv tool update-shell
```

`update-shell` adds `~/.local/bin` to `PATH` if needed. Open a new terminal, then
**verify**:

```bash
command -v devops-init wt
```

```bash
wt --version
```

Expected: both commands under `~/.local/bin`, and `wt (devops-workspace 4.0.1)`.

### 3. Re-run init and the health check

```bash
devops-init
```

```bash
devops-test
```

`devops-init` lists any stale v3 copies it finds under `~/devops/`, for example:

```text
[WARN] Stale v3 toolkit copies found (no longer updated or used):
    /home/jjohnson/devops/init_workspace.py
    /home/jjohnson/devops/lib/workspace.py
    …
```

`devops-test` shows the same as warnings and ends with
`PASSED  (<n> checks, <w> warning(s))`.

### 4. Retire the v3 copies

They are no longer read by anything. Archive them, prove they are unmodified
toolkit files, then remove exactly the files the warning listed. The commands
below name all five v3 files; drop any the warning did not list.

**4a. Archive** (a dated tarball in your home directory — your rollback copy):

```bash
cd ~/devops
```

```bash
tar -czf ~/devops-v3-toolkit-copies-$(date +%F).tar.gz init_workspace.py new_project.py test_workspace.py list_projects.py lib/workspace.py
```

```bash
tar -tzf ~/devops-v3-toolkit-copies-$(date +%F).tar.gz
```

**4b. Provenance check.** `git hash-object` computes the blob id of each copy's
exact content; `git log --find-object=<blob>` lists the toolkit commits that
contain that exact content. A commit hash next to every file means the copy is
a stock toolkit file with no local edits:

```bash
for f in init_workspace.py new_project.py test_workspace.py list_projects.py lib/workspace.py; do printf '%-22s %s\n' "$f" "$(git -C ~/devops/dev/projects/linux-devops-workspace log --all --format=%h --find-object="$(git hash-object "$f")" | head -1)"; done
```

Example (from mmisadmin02, 2026-10-14):

```text
init_workspace.py      6fb7407
new_project.py         6fb7407
…
lib/workspace.py       9ddaa04
```

A file with **no** hash was edited locally after it was copied: stop, diff it
against the clone, and move anything worth keeping into the repo before going on.

**4c. Remove** — plain `rm`, no prompts (the archive is the safety net):

```bash
rm init_workspace.py new_project.py test_workspace.py list_projects.py lib/workspace.py
```

```bash
rm -rf lib/__pycache__ __pycache__
```

```bash
rmdir lib
```

`rmdir` refuses if `lib/` still holds something you put there yourself — that is
deliberate; leave it. **Verify:**

```bash
devops-test
```

Expected: no stale-copy warnings, and a clean `PASSED  (<n> checks)` — with zero
warnings the warning count is left out.

### 5. Update shell aliases and scripts

Search your shell config for the old paths:

```bash
grep -nE 'devops/(init_workspace|new_project|test_workspace|list_projects)\.py|scripts/wt\.sh' ~/.bashrc ~/.zshrc ~/.bash_aliases 2>/dev/null
```

Replace each hit with the new command (`devops-new`, `devops-list`, `devops-test`,
`wt`). The v3 README's suggested aliases (`newproj`, `projs`, `wscheck`) become
`alias newproj=devops-new` and so on — or drop them.

### 6. Check the repos you work in

```bash
cd ~/devops/dev/projects/linux-devops-workspace
```

```bash
wt doctor
```

```bash
cd ~/devops/dev/libraries/library
```

```bash
wt doctor
```

`wt doctor` exits 0 (`0 failed`) when every MUST in the multi-agent-ready
contract holds.

## Upgrading later

```bash
uv tool install --force git+ssh://git@github.com/djfiend/linux-devops-workspace@vX.Y.Z
```

```bash
wt --version
```

## Rollback

v4 changes nothing in the workspace, so rolling back is only about the commands:

```bash
uv tool uninstall devops-workspace
```

```bash
cd ~/devops/dev/projects/linux-devops-workspace
```

```bash
git switch --detach v3.4.1
```

```bash
python3 init_workspace.py
```

That is v3 behavior: it copies the scripts back into `~/devops/`. (Or restore them
from the step 4a archive.) Return to `main` (`git switch main`) when done
investigating.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `devops-init: command not found` | `~/.local/bin` not on `PATH` | `uv tool update-shell`, open a new shell; or `uv tool dir --bin` to see where the commands are |
| `uv tool install` asks for a username / `Permission denied (publickey)` | No access to the private repo | `ssh -T git@github.com`; add your key, or use HTTPS + `gh auth setup-git` |
| `wt --version` shows an old version | An older install shadows it | `uv tool list`; `command -v wt` — remove any old `wt` symlink in `~/.local/bin` or `~/bin` |
| `note: list_projects.py is deprecated` | Running a v3 root shim from the clone | Use `devops-list` |
