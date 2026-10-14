# Script Tests

Regression tests for scripts in [`scripts/`](../README.md). Each suite builds
throwaway git repos under a fresh `mktemp` directory with an isolated `HOME`
and git config, and never touches the library checkout it lives in.

## Contents

- [`test_wt.sh`](test_wt.sh) — `wt.sh` regression suite: `new` / `path` / `rm`,
  every `status` state (`DIRTY`, `STALE`, `MERGED`, `parked`, `merged`,
  `UNREACHABLE`), `--strict` exit codes and counts, `--all` / scan-root modes,
  argument errors, the documented fast-forward blind spot, detached HEAD,
  nested branch names, and paths with spaces

## Running

```bash
scripts/tests/test_wt.sh                      # test the wt.sh next to this folder
WT=/tmp/wt-old.sh scripts/tests/test_wt.sh    # test another copy (before/after comparison)
KEEP=1 scripts/tests/test_wt.sh               # keep the scratch directory for inspection
```

Exit code 0 means every check passed. Run it whenever `wt.sh` changes, and
record new environments below. The permission-denied check is skipped when
running as root, because root ignores directory permissions.

## Tested environments

| Date | Environment | bash | git | Result |
| --- | --- | --- | --- | --- |
| 2026-10-10 | Cowork VM (Ubuntu, x86_64) | 5.1.16 | 2.34.1 | 92 passed, 0 failed |
| 2026-10-10 | Claude cloud container (Ubuntu, x86_64), non-root user | 5.2.21 | 2.43.0 | 92 passed, 0 failed |
| 2026-10-10 | Claude cloud container, root | 5.2.21 | 2.43.0 | 89 passed, 1 skipped (permission check) |
