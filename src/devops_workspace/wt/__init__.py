"""`wt` console script: run the packaged wt.sh with bash.

wt itself stays a bash script (tested by tests/wt/test_wt.sh); this launcher only
locates it inside the installed package and replaces the Python process with bash,
so exit codes, stdin/stdout and signals behave exactly as if wt.sh were run directly.
"""

from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path

from devops_workspace import __version__

SCRIPT = Path(__file__).with_name("wt.sh")


def main() -> int:
    args = sys.argv[1:]
    if args in (["--version"], ["-V"]):
        print(f"wt (devops-workspace {__version__})")
        return 0
    bash = shutil.which("bash")
    if bash is None:
        print("wt: bash not found on PATH", file=sys.stderr)
        return 127
    os.execv(bash, [bash, str(SCRIPT), *args])
