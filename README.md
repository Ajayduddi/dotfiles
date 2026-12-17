# ✨ **Dotfiles with GNU Stow**

![Managed with GNU Stow](https://img.shields.io/badge/Managed%20with-GNU%20Stow-4D7EA8?logo=gnu&logoColor=white)
![OS: Linux](https://img.shields.io/badge/OS-Linux-FCC624?logo=linux&logoColor=000)

Make your dev environment reproducible and tidy. This repo uses GNU Stow to symlink clean, modular “packages” of configs into your home directory. Handy scripts back up packages and desktop settings, and optionally manage system configs and firewall rules.

## 🧰 **What is GNU Stow?**

GNU Stow is a symlink manager. Keep each app’s config in its own folder (“package”) and Stow links them into `$HOME`.
- **Separation**: One folder per tool (e.g., `zsh/`, `git/`, `tmux/`).
- **Safety**: Symlinks = easy rollbacks with `stow -D`.
- **Portability**: Reuse the same repo on any machine; stow only what you need.

Docs: https://www.gnu.org/software/stow/

> Tip: Stow is idempotent. Re-run `stow -R` anytime to reconcile symlinks safely.

## 🚀 Quick start

Install Git, Bash, GNU Stow and Python 3 first. Run the scripts as your
**regular user**. Individual installation steps may request sudo.

```bash
# Fedora (dnf5 or dnf)
sudo dnf5 install -y stow || sudo dnf install -y stow

# Debian/Ubuntu/Kali
sudo apt-get update && sudo apt-get install -y stow

# Arch
sudo pacman -Sy --noconfirm stow
```

Clone once. If you already have the repository, skip the clone command.

```bash
git clone --branch linux_stow https://github.com/Ajayduddi/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
```

Preview the links first. After reviewing the output, apply and verify them.

```bash
bash restore-dotfiles.sh --only stow --dry-run
bash restore-dotfiles.sh --only stow
bash restore-dotfiles.sh --only stow --verify

# Or pick specific ones
stow -R -t "$HOME" zsh git tmux starship
```

Unstow a package
```bash
stow -D -t "$HOME" zsh
```

**If Stow reports a conflict**, back up the existing file and resolve it before
retrying. `STOW_ADOPT=true` moves conflicting home files into the repository
and can replace repository copies. The script backs up both versions under
`~/.dotfiles_backup/`. Review the Git diff before committing.

## 🧭 Choose a workflow

| Goal | Preview | Apply |
| --- | --- | --- |
| Save inventories and desktop preferences | `bash backup-dotfiles.sh -n` | `bash backup-dotfiles.sh` |
| Restore dotfiles, tools and desktop preferences | `bash restore-dotfiles.sh -n` | `bash restore-dotfiles.sh` |
| Install OS packages from the saved list | `bash restore_packages.sh -n` | `bash restore_packages.sh` |

**On a new machine, restore before running backup.** A successful backup
replaces saved inventories, including when the new list is empty. Review
package lists and desktop settings before applying them. A full dotfiles
restore can change your login shell and desktop preferences. OS packages
are a separate step.

Use `--only` with either dotfiles script. Separate sections with commas or
repeat the flag. Sections run in script order.

```bash
bash backup-dotfiles.sh --only node,python
bash restore-dotfiles.sh --only node,python --dry-run
bash restore-dotfiles.sh --only node,python
```

| Available in | Sections |
| --- | --- |
| Backup and restore | `flatpak`, `python`, `uv`, `pipx`, `node`, `bun`, `rust`, `desktop` |
| Backup only | `packages` |
| Restore only | `lerd`, `tools`, `docker`, `stow`, `shell` |

Full restores, Flatpak and developer tool restores, and OS package installs
check Lerd first. If missing, the scripts try to install it. Failed health
checks stop installation. Run `lerd doctor` for details or retry setup with
`bash restore-dotfiles.sh --only lerd`.

## 🧩 Verify or resume

```bash
bash restore-dotfiles.sh --only node,python --verify
bash restore-dotfiles.sh --only node,python --resume
bash restore_packages.sh --verify
```

- `--verify` checks live state without installing software or writing checkpoints.
- `--resume` skips a completed section only if its inputs are unchanged and
  verification passes. Lerd and Docker are checked each time they are selected.
- Package restore retries failed batches individually by default. Use `--strict`
  to stop at the first failed batch. Both modes return a nonzero status for
  unresolved failures.
- Only one backup or restore can write at a time. Exit code `75` means the
  shared lock was unavailable. Wait for the active run to finish and retry.

## 💾 What gets backed up

Backups under `non_stow/` cover the items below. Check `git status --short`,
review `git diff` and inspect new files separately before committing.

| Location | Contents |
| --- | --- |
| `packages/` | OS package lists and Flatpak references, origins and installation scopes |
| `dev/python/` | User-site requirements, virtual environments, pyenv versions, uv and pipx tools |
| `dev/node/`, `dev/bun/`, `dev/rust/` | Runtime versions, global packages, Rust toolchains, targets and Cargo tools |
| Desktop-specific directories | Selected dconf preferences, GNOME extension UUIDs, KDE settings or Xfce configuration |

OS package restore needs a matching inventory. Fedora uses
`packages/fedora-packages.txt` and Ubuntu uses `packages/debian-packages.txt`.

Deactivate your Python virtual environment before backup. Direct URL and
editable requirements are omitted. Keep their sources separately.
`venvs.json` records paths relative to home so environments with the same
name in different directories stay distinct.

## 🐳 Docker CLI on Linux

```bash
bash restore-dotfiles.sh --only docker --dry-run
bash restore-dotfiles.sh --only docker
bash restore-dotfiles.sh --only docker --verify
```

The standalone Docker section works without Lerd. It uses the `podman`
context and checks that the API server identifies itself as Podman.
Missing CLI, Compose and Buildx binaries come from a digest-pinned image.
The script leaves existing Docker engines alone. Without a user systemd
manager, the Podman service lasts only for the session.

Stow links defaults at `~/.config/dotfiles/docker-config.json`. The live
`~/.docker/config.json` stays private. Restore preserves existing regular
files and creates a missing file with mode `0600`. Never commit registry logins.

## 🖥️ GNOME desktop

Run `bash backup-dotfiles.sh --only desktop` or
`bash restore-dotfiles.sh --only desktop` in a running GNOME session.
Restore uses `gext` for user extensions and reports missing system extensions.
If GNOME cannot see newly installed extensions, log out and back in, then run
`bash scripts/gnome-extensions.sh state`.


## 🛡️ Optional firewall blocklists

```bash
bash scripts/firewall.sh --status
bash scripts/firewall.sh --dry-run --verbose
```

The preview downloads and normalizes feeds without applying rules.
Running `bash scripts/firewall.sh` can install the backend and update the
`inet pi_blocklists` nftables table. Active UFW blocks live updates by default.
See `bash scripts/firewall.sh --help` and the [example configuration](scripts/firewall-update.conf.example).

## 🔐 Pre-push safety

Enable the repository hooks once per clone and scan before pushing.

```bash
git config --local core.hooksPath .githooks
bash scripts/pre-push-safety-scan.sh
```

Keep [restore modules](scripts/restore/) and [shared helpers](scripts/lib/)
with the entry scripts. Use `--help` on each script for its options.
Run `bash scripts/check-architecture.sh` and `bash scripts/check-restore.sh`
for isolated checks. See [SECURITY.md](SECURITY.md) for installer pins,
credential handling and firewall recovery.

[MIT license](LICENSE)
