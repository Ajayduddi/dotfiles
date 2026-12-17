# Security Policy

This document describes how to report security vulnerabilities for this dotfiles and automation scripts repository, and what response/disclosure process to expect.

## Supported Versions / Branches

Security fixes are supported on all active branches in this repository.

| Branch | Supported |
|---|---|
| `main` | Yes |
| `linux_stow` | Yes |
| `linux` | Yes |
| `cloud` | Yes |

Notes:
- Fixes may land on the main working branch first and then be backported to other supported branches.
- Backport timing is best effort based on severity and maintainer availability.

## Reporting a Vulnerability

Please report vulnerabilities privately through **GitHub Security Advisories**:

1. Go to the repository on GitHub.
2. Open the **Security** tab.
3. Click **Report a vulnerability**.
4. Submit a private advisory with details.

Please include:
- Clear reproduction steps
- Impacted file(s)/script(s)
- Expected vs actual behavior
- Potential blast radius (local user, system-wide, credential exposure, network exposure)
- Suggested mitigation (if known)

Please **do not open a public GitHub issue** for unpatched security vulnerabilities.

## Response Expectations

Best-effort response targets:
- **Acknowledgement:** within **72 hours**
- **Status updates:** approximately every **7 days** until closure
- **Severity handling targets:**
  - Critical: initial mitigation/fix target within 7 days
  - High: initial mitigation/fix target within 14 days
  - Medium/Low: scheduled based on risk and maintenance capacity

These targets are goals, not guarantees.

## Coordinated Disclosure

This project follows a coordinated disclosure model:
- Keep reports private until a fix or mitigation is ready.
- Validate and patch the issue first.
- Publish disclosure details (advisory/changelog note) after patch availability.

## Scope Notes

### In Scope
- Script logic that can cause unsafe or destructive behavior
- Credential leakage paths in tracked files or generated backup artifacts
- Unsafe defaults in backup/restore/firewall flows
- Permission/privilege escalation mistakes caused by repository scripts

### Out of Scope
- Local machine compromise not caused by this repository
- User/environment misconfiguration without a repository defect
- Third-party service outages or vulnerabilities outside this repository

## Secrets Handling Reminder

This repo includes a preventive pre-push scan for high-confidence secret patterns.
Use it before pushing:

```bash
bash scripts/pre-push-safety-scan.sh
```

You can also enable the repo-managed commit and push hooks:

```bash
git config core.hooksPath .githooks
chmod +x .githooks/pre-commit .githooks/pre-push
```

This reminder is preventive guidance and does not replace private vulnerability reporting.

## Local safeguards

Enable the hooks in each clone. They require Python 3 and check the staged
blobs and outgoing commits, including intermediate revisions. Missing tools
or failed scans stop the operation. The manual scan also checks unignored
working files. Pattern checks can miss secrets, especially in binary files.
If a real key has been published, revoke or rotate it immediately.

The Homebrew, Starship, nvm, Bun, rustup and Lerd bootstrap scripts require
curl and sha256sum or shasum. Their initial hashes came from HTTPS downloads.
If an installer changes, review its source and upstream release provenance
before updating its SHA-256 in `scripts/installer-pins.txt`. These hashes cover
only the installer scripts. Later downloads depend on each upstream tool.

Firewall updates check the staged rules and recovery snapshot before applying
changes. The updater retains the previous sources, table snapshot and files in
`.last-good` beside the backend source directory. If rollback fails, inspect
the reported private transaction directory before retrying. A failed service
restart may leave the unit failed even if the rules were restored.

Run `bash scripts/check-security.sh` for isolated regression checks.

## Reviewing complete snapshots

Run `python3 -I scripts/scan-git.py --tree` to check every file in the
current commit. Use `--index` to check the complete proposed commit, including
unchanged files. The manual safety scan checks the index and working files.
The commit hook checks staged changes and the push hook checks each outgoing
commit. A clean working directory alone cannot establish that Git is clean.

Keep infrastructure snapshots outside this checkout. The scanner rejects
`infra-backup/` even when staged with force. Removing files from a branch
does not erase earlier commits, clones or forks. Review exposed account data
privately before deciding whether to coordinate a history rewrite.
