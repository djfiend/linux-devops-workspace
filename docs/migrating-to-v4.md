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

Do these one at a time and check each result before moving on.

### 1. Check prerequisites

```bash
uv --version                     # any recent uv
python3 --version                # 3.10 or newer
ssh -T git@github.com            # "Hi djfiend! …" — the repo is private
```

If `ssh -T` fails, use HTTPS with a credential helper instead
(`gh auth setup-git`) and replace `git+ssh://git@github.com/` with
`git+https://github.com/` below.

### 2. Install the package

```bash
uv tool install git+ssh://git@github.com/djfiend/linux-devops-workspace@v4.0.0
uv tool update-shell             # adds ~/.local/bin to PATH if needed; open a new shell after
```

**Verify:**

```bash
command -v devops-init wt        # both under ~/.local/bin
wt --version                     # wt (devops-workspace 4.0.0)
```

### 3. Re-run init and the health check

```bash
devops-init
devops-test
```

`devops-init` lists any stale v3 copies it finds under `~/devops/`, for example:

```text
[WARN] Stale v3 toolkit copies found (no longer updated or used):
    /home/jjohnson/devops/init_workspace.py
    /home/jjohnson/devops/lib/workspace.py
    …
```

`devops-test` shows the same as warnings; it should report `PASSED`.

### 4. Retire the v3 copies

They are no longer read by anything. Remove exactly the files the warning listed:

```bash
cd ~/devops
rm -i init_workspace.py new_project.py test_workspace.py list_projects.py lib/workspace.py
rmdir lib 2>/dev/null; rm -rf lib/__pycache__ __pycache__ 2>/dev/null
devops-test                      # the stale-copy warnings are gone
```

### 5. Update shell aliases and scripts

Search your shell config for the old paths:

```bash
grep -nE 'devops/(init_workspace|new_project|test_workspace|list_projects)\.py|scripts/wt\.sh' \
  ~/.bashrc ~/.zshrc ~/.bash_aliases 2>/dev/null
```

Replace each hit with the new command (`devops-new`, `devops-list`, `devops-test`,
`wt`). The v3 README's suggested aliases (`newproj`, `projs`, `wscheck`) become
`alias newproj=devops-new` and so on — or drop them.

### 6. Check the repos you work in

```bash
cd ~/devops/dev/projects/linux-devops-workspace && wt doctor
cd ~/devops/dev/libraries/library && wt doctor
```

`wt doctor` exits 0 when every MUST in the multi-agent-ready contract holds.

## Upgrading later

```bash
uv tool install --force git+ssh://git@github.com/djfiend/linux-devops-workspace@vX.Y.Z
wt --version
```

## Rollback

v4 changes nothing in the workspace, so rolling back is only about the commands:

```bash
uv tool uninstall devops-workspace
cd ~/devops/dev/projects/linux-devops-workspace
git switch --detach v3.4.1
python3 init_workspace.py        # v3 behavior: copies the scripts back into ~/devops/
```

Return to `main` (`git switch main`) when done investigating.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `devops-init: command not found` | `~/.local/bin` not on `PATH` | `uv tool update-shell`, open a new shell; or `uv tool dir --bin` to see where the commands are |
| `uv tool install` asks for a username / `Permission denied (publickey)` | No access to the private repo | `ssh -T git@github.com`; add your key, or use HTTPS + `gh auth setup-git` |
| `wt --version` shows an old version | An older install shadows it | `uv tool list`; `command -v wt` — remove any old `wt` symlink in `~/.local/bin` or `~/bin` |
| `note: list_projects.py is deprecated` | Running a v3 root shim from the clone | Use `devops-list` |
