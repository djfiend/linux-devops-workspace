#!/usr/bin/env python3
"""
test_workspace.py
-----------------
Read-only validation of the DevOps workspace layout and tooling.
No changes are made. Exits 1 on failure — usable in CI. This is the
validation suite for the workspace layout, not a Python unit test file;
there is no separate test runner or build step in this repo.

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

from init_workspace import ROOT_README
from lib.workspace import (
    TOOLKIT_FILES,
    VALID_TYPES,
    _c,
    git_available,
    git_identity_configured,
    header,
    info,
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
    "templates",
]

TEMPLATE_SUBDIRS: dict[str, list[str]] = {
    "project-python": [".vscode", ".github", "src", "docs", "scripts", "tests"],
    "project-bash": [".github", "src", "docs", "scripts", "tests"],
    "project-generic": [".github", "src", "docs", "scripts", "tests"],
    "project-ansible": [
        ".github",
        "roles",
        "inventory",
        "group_vars",
        "host_vars",
        "playbooks",
        "docs",
    ],
    "project-docker": [".github", "src", "docs", "scripts", "tests", "config"],
    "project-terraform": [
        ".github",
        "modules",
        "environments",
        "environments/dev",
        "environments/staging",
        "environments/prod",
        "docs",
    ],
}

# Agent-instruction files: AGENTS.md is the canonical source, seeded per template
# type; the rest are identical redirect stubs seeded from AGENT_REDIRECT_FILES.
AGENT_FILES: list[str] = [
    "AGENTS.md",
    "CLAUDE.md",
    ".github/copilot-instructions.md",
    ".gemini/settings.json",
    ".clinerules",
]

TEMPLATE_FILES: dict[str, list[str]] = {
    "project-python": [
        ".gitignore",
        ".vscode/settings.json",
        "README.md",
        "pyproject.toml",
        "src/__init__.py",
        "tests/__init__.py",
    ]
    + AGENT_FILES,
    "project-bash": [".gitignore", "README.md", "scripts/main.sh", "scripts/lib.sh"]
    + AGENT_FILES,
    "project-generic": [".gitignore", "README.md"] + AGENT_FILES,
    "project-ansible": [
        ".gitignore",
        "README.md",
        "ansible.cfg",
        "requirements.yml",
        "inventory/hosts.yml",
        "group_vars/all.yml",
        "playbooks/site.yml",
    ]
    + AGENT_FILES,
    "project-docker": [
        ".gitignore",
        ".dockerignore",
        "README.md",
        "Dockerfile",
        "docker-compose.yml",
        ".env.example",
        "src/main.py",
    ]
    + AGENT_FILES,
    "project-terraform": [
        ".gitignore",
        "README.md",
        "main.tf",
        "variables.tf",
        "outputs.tf",
        "environments/dev/terraform.tfvars",
        "environments/staging/terraform.tfvars",
        "environments/prod/terraform.tfvars",
    ]
    + AGENT_FILES,
}

TOOL_CHECKS = [
    ("git", "Install with: sudo apt install git", False),
    ("python3", "Install with: sudo apt install python3", False),
    ("uv", "Install with: curl -LsSf https://astral.sh/uv/install.sh | sh", False),
    ("code", "Optional: VS Code — https://code.visualstudio.com/", True),
]


def check_toolkit_files(suite: TestSuite, devops_root: Path) -> None:
    for rel in TOOLKIT_FILES:
        path = devops_root / rel
        if path.is_file():
            suite.ok(f"Toolkit: {rel}")
        else:
            suite.fail(
                f"Toolkit: {rel}",
                f"Missing: {path} — run: python3 init_workspace.py",
            )


def check_workspace_root(suite: TestSuite, workspace: Path) -> None:
    if workspace.is_dir():
        suite.ok("Workspace root", str(workspace))
    else:
        suite.fail(
            "Workspace root",
            f"{workspace} does not exist — run: python3 init_workspace.py",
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
        suite.fail(
            "Workspace README", f"Missing: {path} — run: python3 init_workspace.py"
        )
        return

    if path.read_text(encoding="utf-8") == ROOT_README:
        suite.ok("Workspace README up to date")
    else:
        suite.warn(
            "Workspace README stale",
            "Content differs from the current template — run: python3 init_workspace.py",
        )


def check_templates(suite: TestSuite, workspace: Path) -> None:
    templates_root = workspace / "templates"
    for template_type in VALID_TYPES:
        template_name = f"project-{template_type}"
        template_dir = templates_root / template_name

        if not template_dir.is_dir():
            suite.fail(
                f"Template: {template_name}", f"Missing directory: {template_dir}"
            )
            continue

        suite.ok(f"Template: {template_name}")

        for sub in TEMPLATE_SUBDIRS.get(template_name, []):
            sub_path = template_dir / sub
            if sub_path.is_dir():
                suite.ok(f"  {template_name}/{sub}")
            else:
                suite.fail(f"  {template_name}/{sub}", f"Missing: {sub_path}")

        for f in TEMPLATE_FILES.get(template_name, []):
            file_path = template_dir / f
            if file_path.is_file():
                suite.ok(f"  {template_name}/{f}")
            else:
                suite.fail(f"  {template_name}/{f}", f"Missing: {file_path}")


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
    major, minor = sys.version_info[:2]
    version_str = f"{major}.{minor}.{sys.version_info[2]}"
    if major >= 3 and minor >= 9:
        suite.ok(f"Python version: {version_str}")
    elif major >= 3 and minor >= 8:
        suite.warn(
            f"Python version: {version_str}",
            "Python 3.8 is EOL. Upgrade to 3.9+ recommended.",
        )
    else:
        suite.fail(f"Python version: {version_str}", "Python 3.9 or newer required.")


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
        ("Toolkit files", lambda: check_toolkit_files(suite, devops_root)),
        ("Workspace root", lambda: check_workspace_root(suite, workspace)),
        ("Workspace directories", lambda: check_workspace_dirs(suite, workspace)),
        ("Workspace README", lambda: check_root_readme(suite, workspace)),
        ("Templates", lambda: check_templates(suite, workspace)),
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
        print(_c("yellow", "\n  To fix: run   python3 init_workspace.py"))

    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
