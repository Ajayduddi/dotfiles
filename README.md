# ✨ **Dotfiles with GNU Stow**

![Managed with GNU Stow](https://img.shields.io/badge/Managed%20with-GNU%20Stow-4D7EA8?logo=gnu&logoColor=white)
![OS: Linux](https://img.shields.io/badge/OS-Linux-FCC624?logo=linux&logoColor=000)


Make your dev environment reproducible and tidy. This repo uses GNU Stow to symlink clean, modular “packages” of configs into your home directory. Handy scripts back up packages and desktop settings, and optionally manage system configs and firewall rules.

---

## 🧭 **Table of contents**

- [🧰 What is GNU Stow?](#-what-is-gnu-stow)
- [🚀 Quick start](#-quick-start)
- [💾 Backup and ♻️ Restore](#-backup-and-️-restore)
- [🧩 Stow tips](#-stow-tips)
- [🧭 Common workflows](#-common-workflows)
- [🛡️ Firewall blocklists](#firewall-blocklists)
- [🔐 Pre-push safety](#-pre-push-safety)
- [🧩 Customize](#-customize)

---

## 🧰 **What is GNU Stow?**

GNU Stow is a symlink manager. Keep each app’s config in its own folder (“package”) and Stow links them into `$HOME`.
- **Separation**: One folder per tool (e.g., `zsh/`, `git/`, `tmux/`).
- **Safety**: Symlinks = easy rollbacks with `stow -D`.
- **Portability**: Reuse the same repo on any machine; stow only what you need.

Docs: https://www.gnu.org/software/stow/

> Tip: Stow is idempotent. Re-run `stow -R` anytime to reconcile symlinks safely.


## 🚀 **Quick start**

1) Install Stow
```bash
# Fedora (dnf5 or dnf)
sudo dnf5 install -y stow || sudo dnf install -y stow

# Debian/Ubuntu/Kali
sudo apt-get update && sudo apt-get install -y stow

# Arch
sudo pacman -Sy --noconfirm stow
```

2) Clone
```bash
git clone --branch linux_stow https://github.com/Ajayduddi/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
```

3) Stow packages
```bash
# Apply the package list in restore-dotfiles.sh
bash restore-dotfiles.sh --only stow

# Or pick specific ones
stow -R -t "$HOME" zsh git tmux starship
```

4) Update later
```bash
cd ~/.dotfiles && git pull
bash restore-dotfiles.sh --only stow
```

Unstow a package
```bash
stow -D -t "$HOME" zsh
```

> One‑liner bootstrap (fresh machine):
```bash
bash -lc 'command -v dnf5 >/dev/null && sudo dnf5 -y install stow || command -v dnf >/dev/null && sudo dnf -y install stow || (sudo apt-get update && sudo apt-get -y install stow) || sudo pacman -Sy --noconfirm stow; git clone --branch linux_stow https://github.com/Ajayduddi/dotfiles.git ~/.dotfiles && cd ~/.dotfiles && bash restore-dotfiles.sh --only stow'
```

---

## 💾 **Backup and ♻️ Restore**


```bash
bash backup-dotfiles.sh --dry-run  # preview
bash backup-dotfiles.sh            # run
bash backup-dotfiles.sh --only flatpak,uv,pipx,node --dry-run
bash backup-dotfiles.sh --only desktop
```

Without `--only` the script runs every section. Select any combination of
`packages`, `flatpak`, `python`, `uv`, `pipx`, `node`, `bun`, `rust` and
`desktop`. Separate names with commas or repeat `--only`.

| Inventory under `non_stow/` | Contents |
| --- | --- |
| `packages/flatpak-apps.tsv` | Application ref, origin and installation, separated by tabs. Runtimes and app data are excluded. |
| `dev/python/uv-tools.txt` | Top-level uv tools as `name==version` |
| `dev/python/pipx-tools.txt` | Top-level pipx tools as `name==version` |
| `dev/node/npm-global-packages.txt` | Global npm packages including scopes and versions, e.g. `@angular/cli@19.0.1` |

Restore uses the recorded Flatpak scope and remote, plus pinned uv, pipx and
npm versions. Review custom origins and locally built tools first. A name
and version alone cannot identify a private package source.

Each export writes to a temporary file before replacing its destination.
Failed commands and missing tools leave prior files in place. A successful
empty inventory clears the old list. Check warnings after each run, since
other sections can succeed independently. Updating an existing KDE or Xfce
tree requires `rsync` for filtered copying and `mv --exchange` support for an atomic directory swap.

### Restore and resume

```bash
bash restore-dotfiles.sh --dry-run
bash restore-dotfiles.sh --only flatpak,uv,pipx --dry-run
bash restore-dotfiles.sh --only flatpak,uv,pipx
bash restore-dotfiles.sh --only flatpak,uv,pipx --resume
```

Without `--only`, the script runs every section in the order below. Repeat
`--only` or use commas to combine sections. Run `restore_packages.sh`
separately for the full system package inventory.

| Section | Actions |
| --- | --- |
| `lerd` | Install the CLI if missing, finish setup if needed and verify Lerd before proceeding |
| `tools` | Check Homebrew on macOS, Stow, Zsh and Starship |
| `docker` | Linux only. Verify Docker CLI, Compose and Buildx against rootless Podman |
| `stow` | Link the explicit `STOW_PACKAGES` list. Add new packages there to opt in. |
| `shell` | Change the login shell to Zsh if needed |
| `flatpak` | Install missing app refs in the recorded installation. Configure custom remotes first. |
| `python` | Restore user and virtual environment requirements, plus saved versions when pyenv is available |
| `uv`, `pipx` | Skip matching versions and replace mismatched tools with the saved versions |
| `node` | Restore Node versions, select the saved current version for this run and install missing npm globals |
| `bun` | Restore the saved runtime and prefer exact top-level versions from the text lockfile |
| `rust` | Restore toolchains, targets and Cargo tools. A saved stable compiler version applies to this restore session. |
| `desktop` | Apply the detected desktop's backup, including GNOME extension state |

The script reuses existing files, including local Git changes. It only clones
into a missing or empty directory. Use `--skip-reclone` to require a local
copy. Update the repo separately when ready. Missing managers can trigger
package installation via sudo or Homebrew. A full restore can change your
login shell, tool versions and desktop settings.

Both restore scripts check Lerd before installing backed-up software. To
run just this step, use `bash restore-dotfiles.sh --only lerd`. A missing
CLI triggers the [official installer](https://lerd.sh/getting-started/installation).
First setup may prompt for sudo, DNS and Podman configuration. An existing
configured CLI is checked with `lerd doctor --json`. Failed checks stop the
restore even with `--resume` or `--non-strict`. Run `lerd doctor` for details.
Warnings alone do not block installation. Stow, shell and desktop-only runs
skip this prerequisite. The Lerd Desktop Flatpak is a separate application.

Stow reports conflicts by default. To intentionally adopt existing files,
preview with `STOW_ADOPT=true bash restore-dotfiles.sh --only stow --dry-run`.
During adoption the script saves both copies under
`~/.dotfiles_backup/stow.*/{home,repo}/<package>/` before invoking Stow.
A failed backup stops adoption. Review the resulting Git diff.

The summary lists successful, skipped and incomplete sections. An incomplete
section returns a nonzero exit status after the other sections run. Repeat
the same selection with `--resume` to skip completed sections with unchanged
inputs. Checkpoints live under `${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/restore/`.
A normal run rechecks installed software, including changes outside the repo.
Dry runs leave checkpoints untouched.

Run `bash scripts/check-restore.sh` to test with a temporary home, local
Git remote, GNU Stow and simulated installers. The tests also require Node.

### Docker CLI on rootless Podman

Run as your normal Linux user with `~/.local/bin` on PATH.

```bash
bash restore-dotfiles.sh --only docker --dry-run
bash restore-dotfiles.sh --only docker
docker context show
docker version
docker compose ls
docker buildx inspect podman
```

The full restore and Linux package restore check the setup on each run.
The standalone Docker section works independently of Lerd. It keeps working
clients and uses Podman to copy missing binaries from a stopped container
based on [Docker's CLI image](https://github.com/docker-library/docker/blob/master/29/cli/Dockerfile).
The user CLI goes in `~/.local/bin` and plugins in `~/.docker/cli-plugins`.
The Linux inventories exclude Docker Engine, its CLI packages and the
`podman-docker` shim. Existing engines and containers are left alone.

The helper enables the [rootless Podman socket](https://docs.podman.io/en/latest/markdown/podman-system-service.1.html)
and creates a local `podman` context using the current user's runtime directory.
Without a user systemd manager the service is session-only. A host needs
rootless Podman support, user namespace mappings and a supported CLI image
architecture. Networking and registry access are needed for first installation.
Resolve conflicting Docker environment variables or existing contexts before retrying.

Stow links reviewed defaults at `~/.config/dotfiles/docker-config.json`.
Restore creates `~/.docker/config.json` with mode 0600 if missing and preserves
existing private files. Keep registry logins in a credential store. If you
previously linked the live config, replace the link with a private copy
before restoring. Never stage the live file.

### GNOME Shell extensions

Run backup and restore as your desktop user in a running GNOME session.
The backup saves sorted UUIDs in `non_stow/gnome/`. The files
`extensions.txt`, `extensions-system.txt` and `extensions-enabled.txt` record
user installs, system installs and enabled extensions respectively.
`gnome-settings.dconf` also contains desktop and extension preferences.
Keep the live directory at `~/.local/share/gnome-shell/extensions` outside Stow.

The restore script downloads missing user extensions with `gext`, installing
`gnome-extensions-cli` through uv or pipx if needed. It reports missing system
extensions for installation through your distribution. Downloads require
network access and a compatible release. Keep an offline copy for custom
extensions or exact versions. The full restore loads the saved desktop settings.

To work with the extension lists alone, run these commands from the repo root.
The helper leaves the running Shell alone, so a restart warning from `gext`
is expected. After new installs, log out and back in before applying states.

```bash
bash scripts/gnome-extensions.sh backup       # refresh lists only
DRY_RUN=true bash scripts/gnome-extensions.sh install
bash scripts/gnome-extensions.sh install      # install missing user extensions
bash scripts/gnome-extensions.sh state        # reconcile listed UUIDs after login
```

On another machine with the old Stow symlink, copy its contents to a real
directory outside the repo **before pulling** the change that removes
`gnome-extentions/`. Replace the link with that copy to keep local files.

Restore operating system packages after the Lerd check
```bash
bash restore_packages.sh --dry-run
bash restore_packages.sh
```

---

## 🧩 **Stow tips**

- One dir = one package; mirror target paths:
```text
~/.dotfiles/zsh/.zshrc        -> $HOME/.zshrc
~/.dotfiles/git/.gitconfig    -> $HOME/.gitconfig
~/.dotfiles/starship/.config/ -> $HOME/.config/
```
- Idempotent: `bash restore-dotfiles.sh --only stow` is safe any time.
- Ignore extras via `.stowignore` / `.stow-global-ignore`.
- Before deleting a package dir: `stow -D -t "$HOME" <pkg>`.
- If stow fails due to existing files, either:
  - Run with adoption to absorb files into the repo: `STOW_ADOPT=true bash restore-dotfiles.sh --only stow`
  - Or manually move/backup the conflicting files, then re-run `stow -R`.

---

## 🧭 **Common workflows**

- Fresh machine
```bash
git clone --branch linux_stow https://github.com/Ajayduddi/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
bash restore-dotfiles.sh
```

- Update configs
```bash
cd ~/.dotfiles && git pull
bash restore-dotfiles.sh --only stow
```

- Backup current machine
```bash
cd ~/.dotfiles
bash backup-dotfiles.sh
```

- Preview firewall updates
```bash
bash scripts/firewall.sh --dry-run --auto-update --verbose
```

---

<a id="firewall-blocklists"></a>

## 🛡️ **Firewall blocklists**

Use one command on Fedora, Ubuntu, Debian, and similar Linux systems:

```bash
sudo bash scripts/firewall.sh
```

It detects the distro, installs or repairs the native backend when needed, downloads threat feeds, stages clean source files, applies the nftables blocklist table, and restarts the blocklist service.

What the script manages:
- Normal firewall policy remains with the distro firewall: `firewalld` on Fedora/RHEL, usually `ufw` on Ubuntu/Debian, or plain `nftables` on minimal systems.
- Large malware/suspicious lists are stored as source files in `/var/lib/pi-nft-blocklists/src/`.
- `/usr/local/sbin/pi-nft-blocklists-build` converts those sources into efficient native nftables sets.
- The active blocklist table is `table inet pi_blocklists`.
- `pi-nft-blocklists.service` reapplies the blocklists at boot.

Why this design: huge firewalld XML ipsets caused high memory use, high CPU, and D-Bus timeouts. Native nftables sets handle large address lists much better. The same design also avoids slowing Ubuntu/UFW with thousands of individual deny rules.

Safe preview:
```bash
bash scripts/firewall.sh --dry-run --verbose
```

Check current state:
```bash
bash scripts/firewall.sh --status --verbose
```

Backend setup is automatic during a normal run. To install or repair only the backend without updating feeds:
```bash
sudo bash scripts/firewall.sh --setup-backend --verbose
```

By default, each update backs up `/var/lib/pi-nft-blocklists/src/`, then replaces existing files whose names contain `malware` or `suspicious` with the freshly generated managed lists:

```text
/var/lib/pi-nft-blocklists/src/malware-blocklist.txt
/var/lib/pi-nft-blocklists/src/suspicious-blocklist.txt
```

Use `--preserve-extra-sources` only if you intentionally keep additional local malware/suspicious source files in that directory.

Ubuntu/UFW safety: Ubuntu docs warn that active `ufw` and direct native nftables rules can interact unexpectedly. If UFW is active, the script refuses live updates by default. The cleaner setup is to keep UFW disabled and let this native nftables backend handle large blocklists. To opt in after reviewing the combined ruleset:

```bash
sudo bash scripts/firewall.sh --allow-ufw-nft-coexistence
```

Useful extras:
```bash
# Remove old firewalld malware/suspicious ipsets and rich rules.
sudo bash scripts/firewall.sh --cleanup-legacy-firewalld

# Include broader optional feeds.
sudo bash scripts/firewall.sh --enable-all-sources

# Skip automatic backend setup for strict/manual runs.
sudo bash scripts/firewall.sh --no-auto-setup
```


---

## 🔐 **Pre-push safety**

- Run the sensitive-data scan manually:
```bash
bash scripts/pre-push-safety-scan.sh
```

- Enable the repo-managed commit and push hooks:
```bash
git config core.hooksPath .githooks
chmod +x .githooks/pre-commit .githooks/pre-push
```

- What high-confidence findings block push:
  - Secret-like credentials such as API keys, tokens, bearer auth strings, and private key blocks.

- Pre-push routine:
  1. Run scan: `bash scripts/pre-push-safety-scan.sh`
  2. Review diffs: `git diff --staged` (and `git diff` if needed)
  3. Push: `git push`

---



## 🧩 **Customize**

- Add a package: create folder, mirror paths, commit, then `stow -R -t "$HOME" <folder>`.
- Keep secrets out of the repo; backups skip common credential paths.
- Update `.stowignore` if you add more non-stow assets.
