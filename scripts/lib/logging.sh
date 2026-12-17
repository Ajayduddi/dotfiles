#!/usr/bin/env bash
# Format only messages. Command output and exported data must stay byte-for-byte intact.
strip_emojis() { sed -E 's/(✅|🔍|⚠️|❌|🟡|📝|🔧|💾|📦|🖥️|🚀|🌐|🗄️|🔒|🔗|🔄|➡️|🐱|☕|🛠️|📁|🔌|🛡️|🧪|🔎|📊|🧹|🟢|🟠|🔵)//g'; }

format_message() {
  local msg="$*" repo="${DOTFILES_DIR:-$HOME/.dotfiles}"
  local inventory="${NON_STOW_DIR:-$repo/non_stow}"
  # shellcheck disable=SC2088
  local home_token='~'
  msg=${msg//"$inventory/"/non_stow/}
  msg=${msg//"$repo/"/}
  msg=${msg//"$HOME/"/"$home_token/"}
  if [[ $msg == "$HOME" ]]; then msg=$home_token; fi
  local LC_ALL=C
  if [[ ${NO_EMOJI:-true} == true && $msg == *[![:print:]]* ]]; then
    printf '%s\n' "$msg" | LC_ALL=C strip_emojis
  else
    printf '%s\n' "$msg"
  fi
}

format_path() { format_message "$1"; }
log_line() {
  local level=$1
  shift
  printf '[%s] %s\n' "$level" "$(format_message "$*")"
}
log_info()  { log_line INFO "$@"; }
log_ok()    { log_line OK "$@"; }
log_warn()  { log_line WARN "$@" >&2; }
log_error() { log_line ERROR "$@" >&2; }
log_dry()   { log_line DRY "$@"; }
log_debug() { if [[ ${DEBUG_MODE:-false} == true ]]; then log_line DEBUG "$@" >&2; fi; }
section()   { log_info "===== $* ====="; }

report_mode() {
  if [[ ${VERIFY_ONLY:-false} == true ]]; then log_info "mode: verify"
  elif [[ ${DRY_RUN:-false} == true ]]; then
    log_info "mode: dry-run"
    log_dry "Preview only. No backup, installation or checkpoint changes."
  else log_info "mode: apply"; fi
}
# Render a human-readable representation for logs or shell output.
render_cmd() {
  local out="" part
  for part in "$@"; do
    out+="${out:+ }$(printf '%q' "$part")"
  done
  printf '%s\n' "$out"
}

# Run the exact argument vector shown in the preview. Never evaluate a string.
run_or_preview() {
  if [[ ${DRY_RUN:-false} == true ]]; then log_dry "$(render_cmd "$@")"
  else "$@"; fi
}
