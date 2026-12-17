#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# A warning means this stage must be retried, even if later commands succeed.
warn() { WARNED=true; log_warn "$@"; }
skip() { SKIPPED=true; log_info "Skipped: $*"; exit 20; }

checkpoint_key() {
  local stage=$1 file
  printf '%s\n' "$stage" "$OS_ID" "$DE_ID" "$STOW_ADOPT" "$DOTFILES_DIR"
  cksum "${RESTORE_FILES[@]}" "$HELPERS/lib/platform.sh" "$HELPERS/lib/logging.sh" \
    "$HELPERS/verified-installer.sh" "$HELPERS/installer-pins.txt" \
    "$HELPERS/verify-restore.py" "$HELPERS/python-inventory.py" "$HELPERS/desktop-settings.py" || return 1
  case $stage in
    flatpak) file="$NON_STOW_DIR/packages/flatpak-apps.tsv" ;;
    uv|pipx) file="$NON_STOW_DIR/dev/python/$stage-tools.txt" ;;
    python|node|bun|rust) file="$NON_STOW_DIR/dev/$stage" ;;
    desktop)
      file="$NON_STOW_DIR/$DE_ID"
      if [[ $DE_ID == gnome && -f $HELPERS/gnome-extensions.sh ]]; then
        cksum "$HELPERS/gnome-extensions.sh"
      fi ;;
    stow)
      for file in $STOW_PACKAGES; do
        [[ -d $DOTFILES_DIR/$file ]] || continue
        find "$DOTFILES_DIR/$file" -type l -exec ls -ld {} +
        find "$DOTFILES_DIR/$file" -type f -exec cksum {} +
      done
      return 0 ;;
    *) return 0 ;;
  esac
  if [[ -e $file ]]; then find "$file" -type f -exec cksum {} +; fi
}

verify_section() {
  case "$1" in
    tools) command -v stow >/dev/null && command -v zsh >/dev/null && command -v starship >/dev/null ;;
    shell) command -v zsh >/dev/null && [[ $(get_current_login_shell) -ef $(command -v zsh) ]] ;;
    lerd) bash "$HELPERS/ensure-lerd.sh" --verify ;;
    docker) DOTFILES_DIR="$DOTFILES_DIR" bash "$HELPERS/docker-podman.sh" --verify ;;
    *)
      local -a packages
      read -ra packages <<< "$STOW_PACKAGES"
      python3 -I "$HELPERS/verify-restore.py" "$1" "$DOTFILES_DIR" "$DE_ID" "${packages[@]}" ;;
  esac
}

run_section() {
  local stage=$1 state_dir=$2 mark="$2/$1" key="" rc tmp
  section "$stage"
  if [[ $VERIFY_ONLY == true ]]; then
    case $stage in
      flatpak) [[ -s $NON_STOW_DIR/packages/flatpak-apps.tsv ]] || { skipped+=" $stage"; return 0; } ;;
      uv|pipx) [[ -s $NON_STOW_DIR/dev/python/$stage-tools.txt ]] || { skipped+=" $stage"; return 0; } ;;
      desktop) [[ -d $NON_STOW_DIR/$DE_ID ]] || { skipped+=" $stage"; return 0; } ;;
      python|node|bun|rust) [[ -d $NON_STOW_DIR/dev/$stage ]] || { skipped+=" $stage"; return 0; } ;;
    esac
    if verify_section "$stage"; then success+=" $stage"
    else failed+=" $stage"; log_error "Verification failed for $stage"; fi
    return 0
  fi
  if [[ $stage != lerd && $stage != docker && ( $DRY_RUN != true || $RESUME == true ) ]]; then
    key=$(checkpoint_key "$stage" | LC_ALL=C sort | cksum)
    if [[ $RESUME == true && -f $mark && $(cat "$mark") == "$key" ]] && verify_section "$stage"; then
      log_info "Skipping completed section $stage"
      skipped+=" $stage"
      return 0
    fi
  fi
  if [[ $stage != lerd && $stage != docker && $DRY_RUN != true ]]; then
    mkdir -p "$state_dir"
    rm -f -- "$mark"
  fi
  # Isolate runtime PATH changes and capture failures without disabling errexit inside a stage.
  set +e
  (
    set -e
    WARNED=false
    SKIPPED=false
    trap 'rc=$?; if [[ $rc == 20 && $SKIPPED == false ]]; then exit 1; fi' EXIT
    "restore_$stage"
    if [[ $WARNED == true ]]; then exit 1; fi
    # Lerd and Docker already verify their own live services.
    if [[ $DRY_RUN != true && $stage != lerd && $stage != docker ]]; then
      verify_section "$stage" || { log_error "Verification failed for $stage"; exit 1; }
    fi
    exit 0
  )
  rc=$?
  set -e
  if (( rc == 130 || rc == 143 )); then
    log_error "Interrupted during $stage. Retry with --resume."
    exit "$rc"
  fi
  if [[ $stage == lerd && $rc != 0 ]]; then
    failed+=" lerd"
    log_error "Lerd is not ready. Package restoration stopped."
  elif (( rc == 20 )); then skipped+=" $stage"
  elif (( rc != 0 )); then failed+=" $stage"; log_error "$stage incomplete (exit $rc)"
  elif [[ $DRY_RUN == true ]]; then planned+=" $stage"
  elif [[ $stage == lerd || $stage == docker ]]; then success+=" $stage"
  else
    # Adoption changes the package contents, so checkpoint the adopted state.
    if [[ $stage == stow && $STOW_ADOPT == true ]]; then
      key=$(checkpoint_key "$stage" | LC_ALL=C sort | cksum)
    fi
    tmp=$(mktemp "$mark.XXXXXXXX")
    printf '%s\n' "$key" > "$tmp"
    mv -f "$tmp" "$mark"
    success+=" $stage"
  fi
}
