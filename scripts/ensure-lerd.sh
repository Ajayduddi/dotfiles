#!/usr/bin/env bash
# Shared prerequisite for both restore entry points. Run as the desktop user.
set -euo pipefail
export PATH="$HOME/.local/bin:$PATH:/opt/homebrew/bin:/usr/local/bin"
dry=${DRY_RUN:-false}
config="${XDG_CONFIG_HOME:-$HOME/.config}/lerd/config.yaml"

fail() { printf '[ERROR] Lerd: %s\n' "$*" >&2; exit 1; }

install_lerd() {
  bash "$(dirname "$0")/verified-installer.sh" lerd
}

if ! command -v lerd >/dev/null; then
  if [[ $dry == true ]]; then
    echo "[DRY] Install Lerd from https://lerd.sh/install.sh and verify setup before package restoration"
    exit 0
  fi
  echo "[INFO] Installing Lerd using the official installer"
  install_lerd
  hash -r
  command -v lerd >/dev/null || fail "Installer completed without a usable CLI."
fi

# Some installers only place the executable. Finish setup in the same run.
if [[ ! -s $config ]]; then
  if [[ $dry == true ]]; then
    echo "[DRY] Run lerd install and verify setup before package restoration"
    exit 0
  fi
  echo "[INFO] Completing Lerd setup"
  lerd install
fi

lerd --version || fail "The installed CLI cannot run."
if [[ $dry == true ]]; then
  echo "[DRY] Check lerd doctor before package restoration"
  exit 0
fi
[[ -s $config ]] || fail "Setup incomplete. Run lerd install before retrying."
# Lerd reports optional updates as warnings. Only failed checks block restoration.
report=$(lerd doctor --json) || fail "Diagnostics failed. Run lerd doctor for details."
grep -Eq '"failures"[[:space:]]*:[[:space:]]*0[[:space:]]*([,}]|$)' <<< "$report" ||
  fail "Health checks did not pass. Run lerd doctor for details."
echo "[OK] Lerd is ready"
