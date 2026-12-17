#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
# Sync a source tree to destination with rsync first, then cp -a fallback.
sync_tree_with_fallback() { # src dst label
  local src="$1" dst="$2" label="$3"
  if [[ "$DRY_RUN" == true ]]; then
    log_dry "rsync -a '$src/' '$dst/'  # $label"
    log_dry "cp -a '$src/.' '$dst/'    # fallback if rsync missing"
    return 0
  fi
  mkdir -p "$dst"
  if command -v rsync >/dev/null 2>&1; then
    if ! rsync -a "$src/" "$dst/"; then
      warn "$label: rsync failed; trying cp -a fallback"
      cp -a "$src/." "$dst/" || warn "$label: cp fallback failed"
    fi
  else
    cp -a "$src/." "$dst/" || warn "$label: cp fallback failed"
  fi
}

# Restore saved state/artifacts back onto the current system.
restore_dconf() { # file label
  local file="$1" label="$2"
  if [[ -f "$file" ]]; then
    if command -v dconf >/dev/null 2>&1; then
      if [[ "$DRY_RUN" == true ]]; then
        log_dry "Restore selected $label settings from '$file'"
      else
        log_info "Restoring $label settings from $file"
        if ! python3 -I "$HELPERS/desktop-settings.py" filter "$DE_ID" "$file" | dconf load /; then
          warn "$label: some settings failed to import"
        fi
      fi
    else
      warn "$label: dconf not available; cannot restore"
    fi
  fi
}
# Restore saved state/artifacts back onto the current system.
restore_xfce() {
  local src="$NON_STOW_DIR/xfce/.config/xfce4"
  local dst="$HOME/.config/xfce4"
  if [[ -d "$src" ]]; then
    log_info "Restoring Xfce -> $dst"
    sync_tree_with_fallback "$src" "$dst" "Xfce"
  fi
}
# Restore saved state/artifacts back onto the current system.
restore_kde() {
  local src="$NON_STOW_DIR/kde/plasmoids"
  local dst="$HOME/.local/share/plasma/plasmoids"
  if [[ -d "$src" ]]; then
    log_info "Restoring KDE plasmoids -> $dst"
    sync_tree_with_fallback "$src" "$dst" "KDE plasmoids"
  fi
  local file
  for file in kglobalshortcutsrc khotkeysrc; do
    src="$NON_STOW_DIR/kde/config/$file"
    dst="$HOME/.config/$file"
    [[ -f $src ]] || continue
    if [[ $DRY_RUN == true ]]; then log_dry "Restore $dst"
    elif [[ -L $dst ]]; then warn "Refusing linked KDE file $dst"
    else
      mkdir -p "$HOME/.config"
      cp "$src" "$dst" || warn "Cannot restore $dst"
    fi
  done
}

restore_desktop() {
  local helper="$HELPERS/gnome-extensions.sh"
  [[ -d $NON_STOW_DIR/$DE_ID ]] || skip "No desktop backup for $DE_ID"
  case "$DE_ID" in
    gnome)
      # gext can enable newly installed extensions. Apply saved preferences and states afterwards.
      DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" bash "$helper" install ||
        warn "GNOME extension installation incomplete. Retry in a GNOME session."
      restore_dconf "$NON_STOW_DIR/gnome/gnome-settings.dconf" GNOME
      DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" bash "$helper" state ||
        warn "Could not reconcile GNOME extension states. Retry after login."
      ;;
    cinnamon) restore_dconf "$NON_STOW_DIR/cinnamon/cinnamon-settings.dconf" Cinnamon ;;
    mate)     restore_dconf "$NON_STOW_DIR/mate/mate-settings.dconf" MATE ;;
    cosmic)   restore_dconf "$NON_STOW_DIR/cosmic/cosmic-settings.dconf" COSMIC ;;
    xfce)     restore_xfce ;;
    kde)      restore_kde ;;
    *) skip "Unsupported desktop $DE_ID" ;;
  esac
}
