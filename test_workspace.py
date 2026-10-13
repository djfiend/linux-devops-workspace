#!/usr/bin/env python3
"""Deprecated v3 entry point — use `devops-test` instead. Removed in v5.0.0.

Since v4.0.0 the toolkit is a Python package installed with
`uv tool install` (README § Install). This shim runs the same code from a
source checkout so existing habits and scripts keep working for one release.
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent / "src"))

from devops_workspace.cli.test_workspace import main  # noqa: E402

print(
    "note: test_workspace.py is deprecated — use `devops-test` (see docs/migrating-to-v4.md)",
    file=sys.stderr,
)
sys.exit(main())
