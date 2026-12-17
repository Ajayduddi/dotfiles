#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# Restore saved state/artifacts back onto the current system.
restore_rust() {
  local base="$NON_STOW_DIR/dev/rust"
  local rustup_toolchains="$base/rustup-toolchains.txt"
  local rustup_targets="$base/rustup-targets.txt"
  local cargo_crates="$base/cargo-installed-crates.txt"
  local has_metadata=false

  [[ -f "$rustup_toolchains" ]] && has_metadata=true
  [[ -f "$rustup_targets" ]] && has_metadata=true
  [[ -f "$cargo_crates" ]] && has_metadata=true
  [[ "$has_metadata" == true || -s $base/rustc-version.txt ]] || skip "No Rust backup"
  # Ensure required runtime/tooling is available; warn/continue when allowed.
  ensure_cargo_path() {
    case ":$PATH:" in
      *":$HOME/.cargo/bin:"*) ;;
      *) export PATH="$HOME/.cargo/bin:$PATH" ;;
    esac
    if [[ -f "$HOME/.cargo/env" ]]; then
      # shellcheck disable=SC1090,SC1091
      . "$HOME/.cargo/env" 2>/dev/null || true
    fi
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_rustup_runtime() {
    if command -v rustup >/dev/null 2>&1; then
      return 0
    fi
    verified_install rustup -y --no-modify-path
  }

  ensure_cargo_path
  if ! command -v rustup >/dev/null 2>&1; then
    log_info "Rust metadata found; attempting to auto-install rustup"
    install_rustup_runtime || return 1
    ensure_cargo_path
  fi
  local installed="" targets="" crates="" toolchain target spec crate version pin=""
  if command -v rustup >/dev/null; then
    installed=$(rustup toolchain list | awk '{print $1}')
  fi
  if [[ -s $base/rustc-version.txt ]]; then
    pin=$(awk 'NR==1 && $1=="rustc" {print $2}' "$base/rustc-version.txt")
    if [[ $pin =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] && ! rustc --version 2>/dev/null | grep -Fq "rustc $pin "; then
      if ! grep -Eq "^${pin//./[.]}(-|$)" <<< "$installed"; then
        if [[ $DRY_RUN == true ]]; then log_dry "rustup toolchain install $pin"
        else rustup toolchain install "$pin"; fi
      fi
      # Scope the exact compiler to this restore, leaving the user's default alone.
      if [[ $DRY_RUN != true ]]; then export RUSTUP_TOOLCHAIN="$pin"; fi
    fi
  fi
  if [[ -s $rustup_toolchains ]]; then
    while IFS= read -r toolchain || [[ -n $toolchain ]]; do
      [[ -z $toolchain || $toolchain == '#'* ]] && continue
      grep -Fxq -- "$toolchain" <<< "$installed" && continue
      if [[ $DRY_RUN == true ]]; then log_dry "rustup toolchain install $toolchain"
      else rustup toolchain install "$toolchain" </dev/null || warn "Cannot install $toolchain"; fi
    done < "$rustup_toolchains"
  fi
  if [[ -s $rustup_targets ]]; then
    if command -v rustup >/dev/null; then targets=$(rustup target list --installed); fi
    while IFS= read -r target || [[ -n $target ]]; do
      [[ -z $target || $target == '#'* ]] && continue
      grep -Fxq -- "$target" <<< "$targets" && continue
      if [[ $DRY_RUN == true ]]; then log_dry "rustup target add $target"
      else rustup target add "$target" </dev/null || warn "Cannot install $target"; fi
    done < "$rustup_targets"
  fi
  if [[ -s $cargo_crates ]]; then
    if command -v cargo >/dev/null; then crates=$(cargo install --list | awk '/^[^ ]+ v/ {sub(/:$/, "", $2); print $1 "@" substr($2,2)}'); fi
    while IFS= read -r spec || [[ -n $spec ]]; do
      [[ -z $spec || $spec == '#'* ]] && continue
      grep -Fxq -- "$spec" <<< "$crates" && continue
      crate=${spec%@*}
      version=""
      if [[ $spec == *@* ]]; then version=${spec##*@}; fi
      if [[ $DRY_RUN == true ]]; then log_dry "cargo install $spec"
      else cargo install "$crate" ${version:+--version "$version"} </dev/null || warn "Cannot install $spec"; fi
    done < "$cargo_crates"
  fi
}
