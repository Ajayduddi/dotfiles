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
# Stow everything (thanks to .stowignore)
stow -R -t "$HOME" .

# Or pick specific ones
stow -R -t "$HOME" zsh git tmux starship
```

4) Update later
```bash
cd ~/.dotfiles && git pull
stow -R -t "$HOME" .
```

Unstow a package
```bash
stow -D -t "$HOME" zsh
```

> One‑liner bootstrap (fresh machine):
```bash
bash -lc 'command -v dnf5 >/dev/null && sudo dnf5 -y install stow || command -v dnf >/dev/null && sudo dnf -y install stow || (sudo apt-get update && sudo apt-get -y install stow) || sudo pacman -Sy --noconfirm stow; git clone --branch linux_stow https://github.com/Ajayduddi/dotfiles.git ~/.dotfiles && cd ~/.dotfiles && stow -R -t "$HOME" .'
```

---

## 💾 **Backup and ♻️ Restore**


```bash
bash backup-dotfiles.sh --dry-run  # preview
bash backup-dotfiles.sh            # run
```


```bash
# Preview all actions
bash restore-dotfiles.sh --dry-run

# Apply, and adopt pre-existing files in $HOME into the repo if stow conflicts occur
STOW_ADOPT=true bash restore-dotfiles.sh

```

Only reinstall packages (Fedora example):
```bash
xargs -a ~/.dotfiles/non_stow/packages/fedora-packages.txt -r sudo dnf install -y
```

---

## 🧩 **Stow tips**

- One dir = one package; mirror target paths:
```text
~/.dotfiles/zsh/.zshrc        -> $HOME/.zshrc
~/.dotfiles/git/.gitconfig    -> $HOME/.gitconfig
~/.dotfiles/starship/.config/ -> $HOME/.config/
```
- Idempotent: `stow -R -t "$HOME" .` is safe any time.
- Ignore extras via `.stowignore` / `.stow-global-ignore`.
- Before deleting a package dir: `stow -D -t "$HOME" <pkg>`.
- If stow fails due to existing files, either:
  - Run with adoption to absorb files into the repo: `STOW_ADOPT=true bash restore-dotfiles.sh`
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
stow -R -t "$HOME" .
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

- Enable the repo-managed pre-push hook:
```bash
git config core.hooksPath .githooks
chmod +x .githooks/pre-push scripts/pre-push-safety-scan.sh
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
