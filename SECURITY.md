# Security Policy

## Reporting a vulnerability

If you find a security issue, please **do not open a public issue**. Instead, email
the maintainer at the address on the GitHub profile, or use GitHub's
[private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)
on this repository. You'll get an acknowledgement within a few days.

## Scope notes

DevCommand runs entirely on your machine. It shells out to local developer tools
(`lsof`, `xcrun`, `npm`/`npx`, `kill`) and has no analytics, no telemetry, and no
third-party dependencies.

Storage scans use local Git references by default. **Check GitHub** is a per-scan opt-in
that sends repository and branch names through GitHub CLI to check merged pull requests.
The optional public-IP lookup uses OpenDNS with an HTTPS fallback. Tools you launch,
including package managers, can contact external services and execute project code.

Project commands require permission for the specific checkout. A trusted directory can
change contents without changing identity. Only trust projects whose scripts and future
changes you control. Revoke trust in **Projects → Command permissions**. The optional
npm worktree helper has [separate approval and limitations](docs/STORAGE.md).

Storage checks are limited to accessible files, local references and processes visible to
the current account. Preflight checks cannot eliminate races with concurrent changes.
Review paths before confirming. Manual cache and install cleanup uses Trash. Git removals
and the separately enabled scheduled npm download purge bypass Trash.
