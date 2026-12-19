# Security policy

## Supported versions

Only the latest release (the newest `vX.Y.Z` tag) gets security fixes. Upgrade with
`uv tool install --force git+https://github.com/djfiend/linux-devops-workspace@vX.Y.Z`.

## Reporting a vulnerability

Please report vulnerabilities privately, not in a public issue or pull request:
use **Report a vulnerability** on this repository's
[Security tab](https://github.com/djfiend/linux-devops-workspace/security/advisories/new)
(GitHub private vulnerability reporting).

Include the version (`wt --version`), what you ran, what happened, and what you
expected. This is a single-maintainer project maintained in spare time, so there is
no response-time guarantee; you will get an acknowledgement when the report is read.

## Scope

The `devops-*` commands and `wt` run locally with your own permissions. They render
templates with Copier with `unsafe=False` (no template tasks run) and never send data
anywhere except the git remotes and package indexes you point them at. Issues in the
templates themselves belong to
[djfiend/devops-templates](https://github.com/djfiend/devops-templates).
