"""
devops-update (devops_workspace.cli.update_project)
---------------------------------------------------
Bring a project's template layers up to a newer devops-templates release with
`copier update` — one answers file (.copier-answers.<template>.yml) per layer,
in order: project, then contract, then any others. Managed files take the
template's changes as a three-way merge; seeded files are never touched.

Copier only updates a clean tree, so each layer's changes must be committed
before the next layer can update:

    devops-update            update the first layer that has changes, then stop:
                             review, commit, and run devops-update again
    devops-update --commit   commit each layer's changes as its own commit
                             ("chore: update <template> layer to <ref>") and
                             carry on through every layer
    devops-update --dry-run  show what every layer would change; write nothing

In a contract repo (one with a .wtconfig) run it in a worktree, not the main
checkout: since contract v1.2 the main checkout takes no commits (C2.3, C10.3),
and the update reaches main through a pull request. The local git config the
contract needs (core.hooksPath, merge.ff, pull.ff) is set at the end.

    wt new chore/update-templates
    devops-update .worktrees/chore-update-templates --commit

The target is this toolkit's pinned templates release (the one its gate tests)
unless --vcs-ref (or DEVOPS_TEMPLATES_REF) says otherwise. A layer already at a
newer release is left alone; devops-update never downgrades.

Usage:
    devops-update [PATH] [--commit] [--dry-run] [--vcs-ref REF] [--only TEMPLATE]
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import Path

from devops_workspace.workspace import (
    TEMPLATES_REF,
    TEMPLATES_REF_ENV,
    TEMPLATES_URL,
    error,
    git_available,
    git_contract_config,
    git_identity_configured,
    header,
    info,
    ok,
    skip,
    warn,
)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Update a project's devops-templates layers (copier update).",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="Copier only updates a clean tree. Without --commit, devops-update "
        "stops after the first layer that changed (review, commit, run it again); "
        "with --commit it commits each layer and carries on.",
    )
    parser.add_argument(
        "path", nargs="?", default=".", help="Project directory (default: .)"
    )
    parser.add_argument(
        "--commit",
        action="store_true",
        help="Commit each layer's changes and continue with the next layer",
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="Show the changes; write nothing"
    )
    parser.add_argument(
        "--vcs-ref",
        metavar="REF",
        help=f"Target templates ref (default: ${TEMPLATES_REF_ENV} or {TEMPLATES_REF} "
        "for devops-templates layers; the latest tag for other templates)",
    )
    parser.add_argument(
        "--only",
        metavar="TEMPLATE",
        help="Update just this layer (e.g. contract)",
    )
    return parser.parse_args(argv)


def git(project: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args], cwd=project, capture_output=True, text=True, check=False
    )


def is_devops_templates(src: str) -> bool:
    return src.rstrip("/").removesuffix(".git").endswith("djfiend/devops-templates")


# The owner override shared with the contract's guard hooks (REPO_ALLOW_MAIN_EDIT=1;
# LIBRARY_ALLOW_MAIN_EDIT=1 is the legacy alias).
OVERRIDE_VARS = ("REPO_ALLOW_MAIN_EDIT", "LIBRARY_ALLOW_MAIN_EDIT")


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    project = Path(args.path).expanduser().resolve()

    from devops_workspace.scaffold import find_layers, update_layer, version_key

    header("Template update")
    info(f"  Project: {project}")
    if args.dry_run:
        info("  Mode:    DRY RUN")

    if not git_available():
        error("git not found in PATH — copier update needs a git repository.")
        return 1
    top = git(project, "rev-parse", "--show-toplevel")
    if top.returncode != 0 or Path(top.stdout.strip()).resolve() != project:
        error(f"{project} is not the top of a git repository.")
        return 1

    dirs = git(
        project,
        "rev-parse",
        "--path-format=absolute",
        "--absolute-git-dir",
        "--git-common-dir",
    ).stdout.splitlines()
    main_checkout = (
        len(dirs) == 2 and Path(dirs[0]).resolve() == Path(dirs[1]).resolve()
    )
    override = any(os.environ.get(v) == "1" for v in OVERRIDE_VARS)
    if (
        main_checkout
        and (project / ".wtconfig").is_file()
        and not args.dry_run
        and not override
    ):
        error(
            f"{project} is the main checkout of a contract repo, which takes no commits "
            "(contract C2.3). Update in a worktree and open a pull request:\n"
            "    wt new chore/update-templates\n"
            f"    devops-update {project}/.worktrees/chore-update-templates --commit\n"
            "  (--dry-run works here; owner-only override: REPO_ALLOW_MAIN_EDIT=1)"
        )
        return 1

    layers = find_layers(project)
    if args.only:
        layers = [la for la in layers if la.template == args.only]
    if not layers:
        error(
            "No Copier answers file (.copier-answers.<template>.yml) found"
            + (f" for '{args.only}'." if args.only else ".")
        )
        return 1
    for la in layers:
        info(f"  Layer:   {la.template:<9} at {la.commit or '?'}  ({la.answers_file})")

    if git(project, "status", "--porcelain").stdout.strip() and not args.dry_run:
        error(
            "The working tree has uncommitted changes. Copier only updates a clean "
            "tree:\n  commit or stash them, then run devops-update again."
        )
        return 1
    if args.commit and not args.dry_run and not git_identity_configured(cwd=project):
        error("--commit needs a git identity (user.name / user.email).")
        return 1

    env_ref = os.environ.get(TEMPLATES_REF_ENV)
    remaining = list(layers)
    while remaining:
        la = remaining.pop(0)
        header(f"Layer: {la.template}")
        if args.vcs_ref or env_ref:
            ref = args.vcs_ref or env_ref
        elif is_devops_templates(la.src) or la.src == TEMPLATES_URL:
            ref = TEMPLATES_REF
        else:
            ref = None  # Copier's default: the latest release tag
        have, want = version_key(la.commit), version_key(ref or "")
        if have and want and have > want:
            skip(f"  {la.template} is at {la.commit}, newer than {ref} — left as is")
            continue

        info(f"  copier update {la.answers_file} → {ref or 'latest tag'}")
        try:
            update_layer(project, la, ref, pretend=args.dry_run)
        except Exception as exc:  # Copier, git and network errors
            error(f"copier update failed for {la.template}: {exc}")
            return 1
        if args.dry_run:
            continue

        changed = git(project, "status", "--porcelain").stdout
        if not changed.strip():
            ok(f"  {la.template}: no changes")
            continue
        # Copier writes merge conflicts inline, as git-style markers.
        conflicts = git(
            project, "grep", "-l", "-e", "^<<<<<<< ", "--", "."
        ).stdout.split()
        if conflicts:
            warn("Merge conflicts (<<<<<<< markers) in: " + ", ".join(conflicts))
        if not args.commit:
            ok(f"  {la.template}: updated — review `git diff`, run the gate, commit")
            git_contract_config(project)
            if remaining:
                info(
                    "  Then run devops-update again for: "
                    + ", ".join(r.template for r in remaining)
                    + "  (or use --commit)"
                )
            return 0
        if conflicts:
            error(
                "Not committing with unresolved conflicts — resolve them, commit, re-run."
            )
            return 1
        new = next(
            (x.commit for x in find_layers(project) if x.template == la.template),
            ref or "latest",
        )
        # The tree was clean before this layer, so everything changed is the update.
        git(project, "add", "--all")
        r = git(
            project, "commit", "-q", "-m", f"chore: update {la.template} layer to {new}"
        )
        if r.returncode != 0:
            error(f"git commit failed: {r.stderr.strip()}")
            return 1
        ok(f"  {la.template}: updated to {new} and committed")

    header("Local git config")
    git_contract_config(project, dry_run=args.dry_run)

    header("Done")
    info("  Run the gate (scripts/check.sh) and `wt doctor` before you push.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
