# wt tests

Regression suite for `wt` (`src/devops_workspace/wt/wt.sh`, run by the `wt`
console script). It builds throwaway git repos under a fresh `mktemp`
directory with an isolated `HOME` and git config, and never touches this
checkout. The gate (`scripts/check.sh`, step **wt suite**) runs it.

Imported from djfiend/library (the owner's private rules repo) `scripts/tests/` at
`ac14a3b` (2026-10-10); this
repo is the source from v4.0.0 on.

## Contents

- [`test_wt.sh`](test_wt.sh) — `new` / `path` / `rm`, every `status` state
  (`DIRTY`, `STALE`, `MERGED`, `parked`, `merged`, `UNREACHABLE`), `--strict`
  exit codes and counts, `--all` / scan-root modes, argument errors, the
  documented fast-forward blind spot, detached HEAD, nested branch names, and
  paths with spaces

## Running

```bash
tests/wt/test_wt.sh                          # test the wt.sh in this source tree
WT=/tmp/wt-old.sh tests/wt/test_wt.sh        # test another copy (before/after comparison)
KEEP=1 tests/wt/test_wt.sh                   # keep the scratch directory for inspection
```

Exit code 0 means every check passed. Record new environments below. The
permission-denied check is skipped when running as root, because root ignores
directory permissions.

## Tested environments

| Date | Environment | bash | git | Result |
| --- | --- | --- | --- | --- |
| 2026-10-10 | Cowork VM (Ubuntu, x86_64) — library copy | 5.1.16 | 2.34.1 | 92 passed, 0 failed |
| 2026-10-10 | Claude cloud container (Ubuntu, x86_64), non-root — library copy | 5.2.21 | 2.43.0 | 92 passed, 0 failed |
| 2026-10-10 | Claude cloud container, root — library copy | 5.2.21 | 2.43.0 | 89 passed, 1 skipped (permission check) |
