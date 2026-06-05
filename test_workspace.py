#!/usr/bin/env python3
"""
test_workspace.py
-----------------
Read-only validation of the DevOps workspace layout and tooling.

Checks:
  - Workspace root and standard directories
  - Template integrity (folders, seed files, .gitignore)
  - Git availability and identity configuration
  - Python version

No changes are made. Safe to run at any time.

Usage:
    python3 test_workspace.py
    python3 test_workspace.py --workspace /custom/path
    python3 test_workspace.py --verbose
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))

from lib.workspace import (
    _c,
    git_available,
    git_identity_configured,
    header,
    info,
    resolve_workspace_path,
    VALID_TYPES,
)


# ---------------------------------------------------------------------------
# Result tracking
# ---------------------------------------------------------------------------

@dataclass
class CheckResult:
    label: str
    passed: bool
    detail: str = ""
    warning: bool = False   # True = issue but not a hard failure


@dataclass
class TestSuite:
    results: list[CheckResult] = field(default_factory=list)

    def ok(self, label: str, detail: str = "") -> None:
        self.results.append(CheckResult(label, passed=True, detail=detail))

    def fail(self, label: str, detail: str = "") -> None:
        self.results.append(CheckResult(label, passed=False, detail=detail))

    def warn(self, label: str, detail: str = "") -> None:
        self.results.append(CheckResult(label, passed=True, warning=True, detail=detail))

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


# ---------------------------------------------------------------------------
# Expected workspace structure
# ---------------------------------------------------------------------------

REQUIRED_DIRS = [
    "projects",
    "docs",
    "docs/runbooks",
    "docs/architecture",
    "docs/notes",
    "docs/learning",
    "experiments",
    "templates",
]

# Directories required inside each template
TEMPLATE_SUBDIRS: dict[str, list[str]] = {
    "project-python":    [".vscode", "src", "docs", "scripts", "tests"],
    "project-bash":      ["src", "docs", "scripts", "tests"],
    "project-generic":   ["src", "docs", "scripts", "tests"],
    "project-ansible":   ["roles", "inventory", "group_vars", "host_vars", "playbooks", "docs"],
    "project-docker":    ["src", "docs", "scripts", "tests", "config"],
    "project-terraform": ["modules", "environments", "environments/dev",
                          "environments/staging", "environments/prod", "docs"],
}

# Files required inside each template
TEMPLATE_FILES: dict[str, list[str]] = {
    "project-python":    [".gitignore", "README.md", "requirements.txt",
                          ".vscode/settings.json",
                          "src/__init__.py", "tests/__init__.py"],
    "project-bash":      [".gitignore", "README.md",
                          "scripts/main.sh", "scripts/lib.sh"],
    "project-generic":   [".gitignore", "README.md"],
    "project-ansible":   [".gitignore", "README.md", "ansible.cfg",
                          "requirements.yml", "inventory/hosts.yml",
                          "group_vars/all.yml", "playbooks/site.yml"],
    "project-docker":    [".gitignore", ".dockerignore", "README.md",
                          "Dockerfile", "docker-compose.yml",
                          ".env.example", "src/main.py"],
    "project-terraform": [".gitignore", "README.md", "main.tf",
                          "variables.tf", "outputs.tf",
                          "environments/dev/terraform.tfvars",
                          "environments/staging/terraform.tfvars",
                          "environments/prod/terraform.tfvars"],
}

# External tools to check (name, install hint)
TOOL_CHECKS: list[tuple[str, str]] = [
    ("git",      "Install with your package manager: sudo apt install git"),
    ("python3",  "Install with: sudo apt install python3"),
    ("code",     "Optional: VS Code — https://code.visualstudio.com/"),
]


# ---------------------------------------------------------------------------
# Check functions
# ---------------------------------------------------------------------------

def check_workspace_root(suite: TestSuite, workspace: Path) -> None:
    if workspace.is_dir():
        suite.ok("Workspace root", str(workspace))
    else:
        suite.fail(
            "Workspace root",
            f"{workspace} does not exist — run: python3 init_workspace.py"
        )


def check_workspace_dirs(suite: TestSuite, workspace: Path) -> None:
    for rel in REQUIRED_DIRS:
        path = workspace / rel
        if path.is_dir():
            suite.ok(f"Dir: {rel}")
        else:
            suite.fail(f"Dir: {rel}", f"Missing: {path}")


def check_templates(suite: TestSuite, workspace: Path) -> None:
    templates_root = workspace / "templates"

    for template_type in VALID_TYPES:
        template_name = f"project-{template_type}"
        template_dir  = templates_root / template_name

        if not template_dir.is_dir():
            suite.fail(
                f"Template: {template_name}",
                f"Missing directory: {template_dir}"
            )
            continue

        suite.ok(f"Template: {template_name}")

        # Check subdirectories
        for sub in TEMPLATE_SUBDIRS.get(template_name, []):
            sub_path = template_dir / sub
            if sub_path.is_dir():
                suite.ok(f"  {template_name}/{sub}")
            else:
                suite.fail(f"  {template_name}/{sub}", f"Missing: {sub_path}")

        # Check files
        for f in TEMPLATE_FILES.get(template_name, []):
            file_path = template_dir / f
            if file_path.is_file():
                suite.ok(f"  {template_name}/{f}")
            else:
                suite.fail(f"  {template_name}/{f}", f"Missing: {file_path}")


def check_git(suite: TestSuite) -> None:
    if not git_available():
        suite.fail(
            "git in PATH",
            "Install with: sudo apt install git   or   sudo dnf install git"
        )
        return

    suite.ok("git in PATH")

    # Check version
    result = subprocess.run(["git", "--version"], capture_output=True, text=True)
    version = result.stdout.strip()
    suite.ok("git version", version)

    # Check identity
    if git_identity_configured():
        suite.ok("git identity configured")
    else:
        suite.warn(
            "git identity not configured",
            "Run:\n"
            "         git config --global user.name  'Your Name'\n"
            "         git config --global user.email 'you@example.com'"
        )


def check_tools(suite: TestSuite) -> None:
    for tool, hint in TOOL_CHECKS:
        path = shutil.which(tool)
        if path:
            suite.ok(f"Tool: {tool}", path)
        else:
            if tool in ("git", "python3"):
                suite.fail(f"Tool: {tool}", hint)
            else:
                suite.warn(f"Tool: {tool} (optional)", hint)


def check_python_version(suite: TestSuite) -> None:
    major, minor = sys.version_info[:2]
    version_str  = f"{major}.{minor}.{sys.version_info[2]}"

    if major >= 3 and minor >= 9:
        suite.ok(f"Python version: {version_str}")
    elif major >= 3 and minor >= 8:
        suite.warn(
            f"Python version: {version_str}",
            "Python 3.8 is end-of-life. Upgrade to 3.9+ recommended."
        )
    else:
        suite.fail(
            f"Python version: {version_str}",
            "Python 3.9 or newer is required."
        )


# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Validate the DevOps workspace layout and tooling.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  python3 test_workspace.py
  python3 test_workspace.py --workspace ~/MyWorkspace
  python3 test_workspace.py --verbose
""",
    )
    parser.add_argument(
        "--workspace",
        metavar="PATH",
        help="Override workspace root path.",
    )
    parser.add_argument(
        "--verbose", "-v",
        action="store_true",
        help="Show detail lines for passing checks too.",
    )
    return parser.parse_args()


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main() -> int:
    args    = parse_args()
    suite   = TestSuite()
    workspace = resolve_workspace_path(args.workspace)

    header("DevOps Workspace Validation")
    info(f"  Workspace: {workspace}")

    header("Workspace root")
    check_workspace_root(suite, workspace)

    header("Workspace directories")
    check_workspace_dirs(suite, workspace)

    header("Templates")
    check_templates(suite, workspace)

    header("Git")
    check_git(suite)

    header("Tools")
    check_tools(suite)

    header("Python")
    check_python_version(suite)

    # ---------------------------------------------------------------------------
    # Summary
    # ---------------------------------------------------------------------------
    header("Results")
    suite.print_results(verbose=args.verbose)

    failures = suite.failures
    warnings = suite.warnings

    print()
    if not failures:
        print(_c("bold", _c("green", f"  PASSED  ({len(suite.results)} checks"
                             + (f", {len(warnings)} warning(s)" if warnings else "") + ")")))
    else:
        print(_c("bold", _c("red",
                             f"  FAILED  ({len(failures)} failure(s)"
                             + (f", {len(warnings)} warning(s)" if warnings else "")
                             + f" out of {len(suite.results)} checks)")))
        print(_c("yellow", "\n  To fix: run   python3 init_workspace.py"))

    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
