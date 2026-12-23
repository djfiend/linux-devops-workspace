"""
devops_workspace.scaffold
-------------------------
Copier calls behind devops-new and devops-update.

Copier is imported inside the functions, not at module level: it is a large
dependency, and `--help`, `--clone` and devops-test's import check must not pay
for it (or fail with a traceback when it is broken).
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from importlib.metadata import PackageNotFoundError, version
from pathlib import Path

from devops_workspace.workspace import TEMPLATE_LAYERS

# The Copier range this release supports (also in pyproject.toml dependencies).
COPIER_MIN = (9, 4)
COPIER_BELOW = (10,)

ANSWERS_GLOB = ".copier-answers.*.yml"
_ANSWERS_RE = re.compile(r"^\.copier-answers\.(?P<template>.+)\.yml$")


def copier_version() -> str | None:
    """Installed Copier version, or None if Copier is not importable."""
    try:
        return version("copier")
    except PackageNotFoundError:
        return None


def copier_supported(v: str) -> bool:
    parts = tuple(int(x) for x in re.findall(r"\d+", v)[:2])
    return parts >= COPIER_MIN and parts[:1] < COPIER_BELOW


def copy_layers(
    dst: Path,
    src: str,
    ref: str,
    *,
    project_type: str,
    data: dict[str, object],
    pretend: bool = False,
) -> None:
    """Render the `project` template, then the `contract` layer, into dst.

    Never overwrites an existing file (skip_if_exists matches everything), so
    re-running on an existing directory only adds what is missing. No Copier
    tasks run (unsafe=False; the templates define none).
    """
    from copier import run_copy

    common = {
        "vcs_ref": ref,
        "defaults": True,
        "overwrite": False,
        "skip_if_exists": ["*"],
        "unsafe": False,
        "pretend": pretend,
        "quiet": True,
    }
    run_copy(
        src,
        dst,
        data={**data, "template": "project", "project_type": project_type},
        **common,
    )
    run_copy(src, dst, data={**data, "template": "contract"}, **common)


def answer_recorded(project: Path, template: str, question: str, value: str) -> bool:
    """True if a layer's answers file holds value for question.

    Copier silently drops data for a question the template does not have (an older
    templates release), and copy_layers never overwrites an existing answers file.
    """
    import yaml  # PyYAML comes with Copier; lazy for the same reason

    path = project / f".copier-answers.{template}.yml"
    if not path.is_file():
        return False
    try:
        answers = yaml.safe_load(path.read_text(encoding="utf-8"))
    except yaml.YAMLError:  # an existing file kept by --force
        return False
    return isinstance(answers, dict) and answers.get(question) == value


@dataclass
class Layer:
    template: str
    answers_file: str
    commit: str  # template version the layer is at (_commit)
    src: str  # _src_path


def find_layers(project: Path) -> list[Layer]:
    """Every Copier answers file in project, in update order: project, contract, others."""
    layers = []
    for path in project.glob(ANSWERS_GLOB):
        m = _ANSWERS_RE.match(path.name)
        if not m:
            continue
        fields = {}
        for line in path.read_text(encoding="utf-8").splitlines():
            key, sep, value = line.partition(":")
            if sep and key in ("_commit", "_src_path"):
                fields[key] = value.strip().strip("'\"")
        layers.append(
            Layer(
                template=m["template"],
                answers_file=path.name,
                commit=fields.get("_commit", ""),
                src=fields.get("_src_path", ""),
            )
        )
    order = {t: i for i, t in enumerate(TEMPLATE_LAYERS)}
    return sorted(
        layers, key=lambda la: (order.get(la.template, len(order)), la.template)
    )


def update_layer(
    project: Path, layer: Layer, ref: str | None, *, pretend: bool = False
) -> None:
    """copier update for one layer, keeping its answers (no prompts)."""
    from copier import run_update

    run_update(
        project,
        answers_file=layer.answers_file,
        vcs_ref=ref,
        defaults=True,
        overwrite=True,
        unsafe=False,
        pretend=pretend,
        quiet=False,
    )


def version_key(tag: str) -> tuple[int, ...] | None:
    """(major, minor, patch) for a vX.Y.Z tag, else None (commits, describe output)."""
    m = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", tag)
    return tuple(int(x) for x in m.groups()) if m else None
