"""devops-workspace — DevOps workspace bootstrap toolkit and the `wt` worktree helper."""

from __future__ import annotations

from importlib.metadata import PackageNotFoundError, version

try:
    __version__ = version("devops-workspace")
except PackageNotFoundError:  # running from a source checkout via the root shims
    __version__ = "0+source"
