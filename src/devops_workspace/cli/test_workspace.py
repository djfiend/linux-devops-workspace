"""
devops-test (devops_workspace.cli.test_workspace)
-------------------------------------------------
Read-only validation of the DevOps workspace layout and tooling.
No changes are made. Exits 1 on failure — usable in CI. This is the
validation suite for the workspace layout, not a Python unit test file;
there is no separate test runner or build step in this repo.

Usage:
    devops-test
    devops-test --workspace /custom/path
    devops-test --verbose
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

from devops_workspace import __version__
from devops_workspace.cli.init_workspace import ROOT_README
from devops_workspace.workspace import (
    MIN_PYTHON,
    TEMPLATES_REF,
    _c,
    git_available,
    git_identity_configured,
    header,
    info,
    legacy_toolkit_copies,
    resolve_templates,
    resolve_workspace_path,
)


@dataclass
class CheckResult:
    label: str
    passed: bool
    detail: str = ""
    warning: bool = False


@dataclass
class TestSuite:
    results: list[CheckResult] = field(default_factory=list)

    def ok(self, label: str, detail: str = "") -> None:
        self.results.append(CheckResult(label, passed=True, detail=detail))

    def fail(self, label: str, detail: str = "") -> None:
        self.results.append(CheckResult(label, passed=False, detail=detail))

    def warn(self, label: str, detail: str = "") -> None:
        self.results.append(
            CheckResult(label, passed=True, warning=True, detail=detail)
        )

    @property
    def failures(self) -> list[CheckResult]:
        return [r for r in self.results if not r.passed]

    @property
    def warnings(self) -> list[CheckResult]:
        return [r for r in self.results if r.passed and r.warning]

    def print_results(self, verbose: bool = False) -> None:
        for r in self.results:
            if r.passed and not r.warning:
                status = _c("green", "[OK]  ")
            elif r.warning:
                status = _c("yellow", "[WARN]")
            else:
                status = _c("red", "[FAIL]")

            line = f"  {status}  {r.label}"
            if r.detail and (verbose or not r.passed or r.warning):
                line += f"\n         {_c('gray', r.detail)}"
            print(line)


REQUIRED_DIRS = [
    "projects",
    "docs",
    "docs/runbooks",
    "docs/architecture",
    "docs/notes",
    "docs/learning",
    "experiments",
    "libraries",
]

TOOL_CHECKS = [
    ("git", "Install with: sudo apt install git", False),
    ("python3", "Install with: sudo apt install python3", False),
    ("uv", "Install with: curl -LsSf https://astral.sh/uv/install.sh | sh", False),
    ("code", "Optional: VS Code — https://code.visualstudio.com/", True),
]


def check_toolkit(suite: TestSuite, devops_root: Path) -> None:
    suite.ok("Toolkit: devops-workspace", __version__)
    for path in legacy_toolkit_copies(devops_root):
        suite.warn(
            f"Stale v3 toolkit copy: {path}",
            "No longer used — remove it (docs/migrating-to-v4.md)",
        )


def check_workspace_root(suite: TestSuite, workspace: Path) -> None:
    if workspace.is_dir():
        suite.ok("Workspace root", str(workspace))
    else:
        suite.fail(
            "Workspace root",
            f"{workspace} does not exist — run: devops-init",
        )


def check_workspace_dirs(suite: TestSuite, workspace: Path) -> None:
    for rel in REQUIRED_DIRS:
        path = workspace / rel
        if path.is_dir():
            suite.ok(f"Dir: {rel}")
        else:
            suite.fail(f"Dir: {rel}", f"Missing: {path}")


def check_root_readme(suite: TestSuite, workspace: Path) -> None:
    path = workspace / "README.md"
    if not path.is_file():
        suite.fail("Workspace README", f"Missing: {path} — run: devops-init")
        return

    if path.read_text(encoding="utf-8") == ROOT_README:
        suite.ok("Workspace README up to date")
    else:
        suite.warn(
            "Workspace README stale",
            "Content differs from the current template — run: devops-init",
        )


def check_scaffolding(suite: TestSuite, workspace: Path) -> None:
    """devops-new's prerequisites: a supported Copier and a reachable template source."""
    from devops_workspace.scaffold import COPIER_BELOW, COPIER_MIN, copier_supported
    from devops_workspace.scaffold import copier_version as _copier_version

    want = ">={}.{},<{}".format(*COPIER_MIN, *COPIER_BELOW)
    v = _copier_version()
    if v is None:
        suite.fail(
            "Copier importable",
            "Not installed with the toolkit — reinstall devops-workspace (uv tool install --reinstall …)",
        )
    elif copier_supported(v):
        suite.ok(f"Copier {v}", f"supported range {want}")
    else:
        suite.fail(f"Copier {v}", f"devops-workspace {__version__} supports {want}")

    src, ref = resolve_templates()
    label = f"Templates: {src} @ {ref}"
    if ref != TEMPLATES_REF:
        label += f" (pinned: {TEMPLATES_REF})"
    probe = (
        subprocess.run(
            ["git", "ls-remote", "--exit-code", src, ref, f"refs/tags/{ref}"],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
        if git_available() and ref != "HEAD"
        else None
    )
    if probe is None:
        suite.ok(label, "local source, HEAD")
    elif probe.returncode == 0:
        suite.ok(label, "reachable")
    else:
        suite.warn(
            label,
            "Not reachable (offline?) — devops-new needs it. Work offline with "
            "DEVOPS_TEMPLATES_SRC=<a local clone of devops-templates>.",
        )

    legacy = workspace / "templates"
    if legacy.is_dir():
        suite.warn(
            f"Unused: {legacy}",
            "Workspace templates are unused since v5.0.0 — remove the directory when ready",
        )


def check_git(suite: TestSuite) -> None:
    if not git_available():
        suite.fail("git in PATH", "Install with: sudo apt install git")
        return

    suite.ok("git in PATH")
    result = subprocess.run(["git", "--version"], capture_output=True, text=True)
    suite.ok("git version", result.stdout.strip())

    if git_identity_configured():
        suite.ok("git identity configured")
    else:
        suite.warn(
            "git identity not configured",
            "Run:\n"
            "         git config --global user.name  'Your Name'\n"
            "         git config --global user.email 'you@example.com'",
        )


def check_tools(suite: TestSuite) -> None:
    for tool, hint, optional in TOOL_CHECKS:
        path = shutil.which(tool)
        if path:
            suite.ok(f"Tool: {tool}", path)
        else:
            if optional:
                suite.warn(f"Tool: {tool} (optional)", hint)
            else:
                suite.fail(f"Tool: {tool}", hint)


def check_python_version(suite: TestSuite) -> None:
    version_str = "{}.{}.{}".format(*sys.version_info[:3])
    if sys.version_info >= MIN_PYTHON:
        suite.ok(f"Python version: {version_str}")
    else:
        suite.fail(
            f"Python version: {version_str}",
            "Python {}.{} or newer required.".format(*MIN_PYTHON),
        )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Validate the DevOps workspace layout and tooling."
    )
    parser.add_argument("--workspace", metavar="PATH", help="Override workspace root")
    parser.add_argument(
        "--verbose",
        "-v",
        action="store_true",
        help="Show detail lines for passing checks too",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    suite = TestSuite()
    workspace = resolve_workspace_path(args.workspace)

    header("DevOps Workspace Validation")
    info(f"  Workspace: {workspace}")

    devops_root = workspace.parent

    sections = [
        ("Toolkit", lambda: check_toolkit(suite, devops_root)),
        ("Workspace root", lambda: check_workspace_root(suite, workspace)),
        ("Workspace directories", lambda: check_workspace_dirs(suite, workspace)),
        ("Workspace README", lambda: check_root_readme(suite, workspace)),
        ("Scaffolding", lambda: check_scaffolding(suite, workspace)),
        ("Git", lambda: check_git(suite)),
        ("Tools", lambda: check_tools(suite)),
        ("Python", lambda: check_python_version(suite)),
    ]
    for title, run_checks in sections:
        header(title)
        run_checks()

    header("Results")
    suite.print_results(verbose=args.verbose)

    failures = suite.failures
    warnings = suite.warnings
    print()
    if not failures:
        print(
            _c(
                "bold",
                _c(
                    "green",
                    f"  PASSED  ({len(suite.results)} checks"
                    + (f", {len(warnings)} warning(s)" if warnings else "")
                    + ")",
                ),
            )
        )
    else:
        print(
            _c(
                "bold",
                _c(
                    "red",
                    f"  FAILED  ({len(failures)} failure(s)"
                    + (f", {len(warnings)} warning(s)" if warnings else "")
                    + f" out of {len(suite.results)} checks)",
                ),
            )
        )
        print(_c("yellow", "\n  To fix: run   devops-init"))

    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
