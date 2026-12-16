#!/usr/bin/env bash
# Dotfiles backup script for package lists, desktop settings, and dev environment metadata.
# Primary stages: detect OS/DE, export packages, back up Python/Node/Bun/Rust, back up desktop config.
# Safety model: supports --dry-run and keeps compatibility-first behavior with warning-only soft failures.

set -euo pipefail
SOFT_WARNINGS=0

# Minimal emoji output (set NO_EMOJI=true to strip icons)
NO_EMOJI=${NO_EMOJI:-true}
# Strip emoji characters from log text when NO_EMOJI mode is enabled.
strip_emojis() { sed -E 's/(✅|🔍|⚠️|❌|🟡|📝|🔧|💾|📦|🖥️|🚀|🌐|🗄️|🔒|🔗|🔄|➡️|🐱|☕|🛠️|📁|🔌|🛡️|🧪|🔎|📊|🧹|🟢|🟠|🔵)//g'; }
# Wrap builtin echo to support emoji filtering and -n/-e flag handling.
echo() {
  local newline=true; local enable_escape=false; local args=()
  while [[ $# -gt 0 ]]; do case "$1" in -n) newline=false;; -e) enable_escape=true;; *) args+=("$1");; esac; shift; done
  local msg="${args[*]}"
  if [[ "$NO_EMOJI" = "true" ]]; then msg=$(printf "%s" "$msg" | strip_emojis); fi
  if $enable_escape; then if $newline; then builtin echo -e "$msg"; else builtin echo -ne "$msg"; fi
  elif $newline; then builtin echo "$msg"; else builtin echo -n "$msg"; fi
}

# Render a shorter path form for readable logs (~ and repo-relative paths).
format_path() { # path
  local p="${1:-}"
  local df="${DOTFILES_DIR:-$HOME/.dotfiles}"
  # shellcheck disable=SC2088
  local home_prefix='~/'
  [[ -z "$p" ]] && { printf '%s\n' "$p"; return 0; }
  case "$p" in
    "$df"/*) p="${p#"$df"/}" ;;
    "$HOME"/*) p="${home_prefix}${p#"$HOME"/}" ;;
    "$HOME") p="~" ;;
  esac
  printf '%s\n' "$p"
}

# Normalize a log message and shorten embedded filesystem paths.
format_message() { # message
  local msg="$*"
  local df="${DOTFILES_DIR:-$HOME/.dotfiles}"
  # shellcheck disable=SC2088
  local home_token='~'
  # shellcheck disable=SC2088
  local home_slash_token='~/'
  msg="${msg//"$df/"/}"
  msg="${msg//"$HOME/"/$home_slash_token}"
  msg="${msg//"$HOME"/$home_token}"
  printf '%s\n' "$msg"
}

# Emit a structured log line for this severity level.
log_info()  { echo "[INFO] $(format_message "$*")"; }
# Emit a structured log line for this severity level.
log_ok()    { echo "[OK] $(format_message "$*")"; }
# Emit a structured log line for this severity level.
log_warn()  { echo "[WARN] $(format_message "$*")"; }
# Emit a structured log line for this severity level.
log_error() { echo "[ERROR] $(format_message "$*")"; }
# Emit a structured log line for this severity level.
log_dry()   { echo "[DRY] $(format_message "$*")"; }
# Print a section header to group output by execution stage.
section()   { echo "[INFO] ===== $* ====="; }

# Record a non-fatal warning and keep execution in compatibility mode.
soft_warn() {
  SOFT_WARNINGS=$((SOFT_WARNINGS + 1))
  log_warn "$*"
}

# Select one or more sections. Parse everything before creating any directories.
DRY_RUN=${DRY_RUN:-false}
sections="packages flatpak python uv pipx node bun rust desktop"
selected=""
while (($#)); do
  case "$1" in
  --dry-run|-n) DRY_RUN=true ;;
  --only|--only=*)
    if [[ $1 == --only ]]; then
      shift
      list=${1:-}
    else
      list=${1#*=}
    fi
    if [[ ! $list =~ ^[a-z]+(,[a-z]+)*$ ]]; then
      echo "Expected --only SECTION[,SECTION...]" >&2
      exit 2
    fi
    for name in ${list//,/ }; do
      if [[ " $sections " != *" $name "* ]]; then
        echo "Unknown section '$name'. Choose from $sections" >&2
        exit 2
      fi
      selected+=" $name"
    done
    ;;
  --help|-h)
    cat <<'USAGE'
🔧 DOTFILES BACKUP
Create a reproducible user backup under: $HOME/.dotfiles/non_stow

WHAT THIS BACKS UP:
  - Package inventory:
      non_stow/packages/<os>-packages.txt
      non_stow/packages/flatpak-apps.tsv (ref, origin, installation)
      non_stow/dev/python/{uv,pipx}-tools.txt (name==version)
      non_stow/packages/.generated/universal-candidate.txt
  - Desktop settings:
      GNOME/Cinnamon/MATE/COSMIC via dconf dump, plus GNOME extension UUIDs
      KDE plasmoids + selected KDE config files
      Xfce config tree
  - Developer environments:
      Python (global + venv requirements, pyenv versions)
      Node (current version, installed versions, global npm packages)
      Bun (version, global package.json/bun.lock, derived globals list)
      Rust (rustup/rustc/cargo versions, toolchains, targets, cargo installs)

BEHAVIOR:
  - Missing tools/paths are skipped with warnings.
  - Script stays permissive and finishes with a soft-warning summary.
  - Use --dry-run to preview without writing files.

USAGE:
  backup-dotfiles.sh [--dry-run|-n] [--only SECTION[,SECTION...]] [--help|-h]

OPTIONS:
  --only LIST    Select packages,flatpak,python,uv,pipx,node,bun,rust,desktop
                 Repeatable. Defaults to all sections.
  --dry-run, -n  Show what would be done without making changes
  --help,   -h   Show this help message and exit

ENVIRONMENT VARIABLES:
  DOTFILES_DIR  Target dotfiles directory (default: $HOME/.dotfiles)
  NO_EMOJI      true/false (true = hide emoji icons, default: true)
  DRY_RUN       true/false to force dry-run (default: false)

EXAMPLES:
  # Selected sections
  bash backup-dotfiles.sh --only flatpak,uv,pipx,node

  # Normal backup
  bash backup-dotfiles.sh

  # Preview only
  bash backup-dotfiles.sh --dry-run

USAGE
    exit 0
    ;;
  *) echo "Unknown option: $1. Use --help." >&2; exit 2 ;;
  esac
  shift
done

# --- Paths ---
DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.dotfiles}"
NON_STOW_DIR="$DOTFILES_DIR/non_stow"

if [[ ! -d "$DOTFILES_DIR" ]]; then
  log_error "'$DOTFILES_DIR' not found. Create it first (git clone or mkdir)."
  exit 1
fi

# Stage next to the destination so publication is a same-filesystem rename.
# Empty inventories are valid. Versions and settings must contain data.
write_snapshot() (
  local dest=$1 policy=$2 tmp
  shift 2
  mkdir -p "$(dirname "$dest")" || exit 1
  tmp=$(mktemp "$dest.XXXXXXXX") || exit 1
  trap 'rm -f -- "$tmp"' EXIT
  "$@" > "$tmp" || exit 1
  if [[ $policy == optional && ! -s $tmp ]]; then
    rm -f -- "$dest"
    exit $?
  fi
  [[ $policy != required || -s $tmp ]] || exit 1
  [[ ! -d $dest ]] && mv -f -- "$tmp" "$dest"
)

save() {
  local dest=$1
  if [[ $DRY_RUN == true ]]; then
    log_dry "save: $(format_path "$dest")"
  elif write_snapshot "$@"; then
    if [[ -f $dest ]]; then log_ok "saved: $(format_path "$dest")"
    else log_info "empty inventory: $(format_path "$dest")"; fi
  else
    soft_warn "Failed to export $(format_path "$dest"). Keeping previous backup."
  fi
}

copy_file() {
  if [[ -f $1 ]]; then
    save "$2" list cat "$1"
  else
    log_warn "skip missing source: $(format_path "$1")"
  fi
}

# Copy a complete tree before replacing the existing one.
publish_tree() (
  local src=$1 dest=$2 stage
  mkdir -p "$(dirname "$dest")" || exit 1
  stage=$(mktemp -d "$dest.XXXXXXXX") || exit 1
  trap 'rm -rf -- "$stage"' EXIT
  if command -v rsync >/dev/null 2>&1; then
    rsync -a --chmod=Du=rwx,Dg=rx,Do= --chmod=Fu=rw,Fg=r,Fo= \
      --exclude='*.pem' --exclude='*.key' --exclude='*.p12' \
      --exclude='*Login Data*' --exclude='*Cookies*' --exclude='*Web Data*' \
      --exclude='*History*' --exclude='*Bookmarks*' "$src/" "$stage/" || exit 1
  else
    echo "rsync required for filtered backup of $dest" >&2
    exit 1
  fi
  if [[ -e $dest ]]; then
    mv --exchange --no-copy -T "$stage" "$dest"
  else
    mv "$stage" "$dest"
  fi
)

copy_tree() {
  if [[ $DRY_RUN == true ]]; then
    log_dry "copy: $(format_path "$1") -> $(format_path "$2")"
  elif publish_tree "$1" "$2"; then
    log_ok "saved: $(format_path "$2")"
  else
    soft_warn "Cannot atomically replace $(format_path "$2"). Keeping previous tree."
  fi
}

# --- Detect OS / package manager ---
detect_os() {
  if command -v rpm >/dev/null 2>&1; then
    if command -v dnf >/dev/null 2>&1; then echo fedora; return; fi
    if command -v zypper >/dev/null 2>&1; then echo opensuse; return; fi
    echo rpm
  elif command -v apt-get >/dev/null 2>&1; then echo debian
  elif command -v pacman >/dev/null 2>&1; then echo arch
  elif command -v brew >/dev/null 2>&1; then echo mac
  else echo unknown
  fi
}

# --- Detect Desktop Environment ---
detect_de() {
  local de="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-${GDMSESSION:-unknown}}}"
  de=$(printf '%s' "$de" | tr '[:upper:]' '[:lower:]')
  case "$de" in
    *gnome*) echo gnome ;;
    *plasma*|*kde*) echo kde ;;
    *xfce*) echo xfce ;;
    *mate*) echo mate ;;
    *cinnamon*) echo cinnamon ;;
    *cosmic*) echo cosmic ;;
    *) echo unknown ;;
  esac
}

OS_ID=$(detect_os)
# Trim whitespace from OS_ID (some environments add unexpected spaces)
OS_ID=${OS_ID//[[:space:]]/}
DE_ID=$(detect_de)
section "Startup"
log_info "os: $OS_ID"
log_info "desktop: $DE_ID"
log_info "mode: $([[ "$DRY_RUN" == true ]] && echo dry-run || echo apply)"

# --- Export package list (user-installed only when possible) ---
export_packages() {
  # shellcheck source=scripts/docker-packages.sh
  source "$(dirname "${BASH_SOURCE[0]}")/scripts/docker-packages.sh"
  local outfile="$NON_STOW_DIR/packages/${OS_ID}-packages.txt"
  local universal="$NON_STOW_DIR/packages/universal-packages.txt"
  # Keep partial output from failed fallback attempts out of the inventory.
  rpm_inventory() {
    local result
    if result=$(dnf repoquery --userinstalled --qf '%{name}\n') ||
       result=$(repoquery --userinstalled -q --qf '%{name}\n'); then
      [[ -n $result ]] || return 1
      printf '%s\n' "$result"
    else
      rpm -qa --qf '%{NAME}\n'
    fi
  }
  run_export_for_os() {
    case "$OS_ID" in
      fedora)
        # Prefer dnf repoquery (userinstalled); fallback to rpm -qa
        rpm_inventory | sort -u
        ;;
      rpm)
        if command -v dnf >/dev/null 2>&1; then
          rpm_inventory | sort -u
        elif command -v zypper >/dev/null 2>&1; then
          zypper search -i --type package --details | awk -F'|' '/^i\+/{gsub(/^ +| +$/,"",$2); print $2}' | sort -u
        else
          rpm -qa --qf '%{NAME}\n' | sort -u
        fi
        ;;
      opensuse)
        zypper search -i --type package --details | awk -F'|' '/^i\+/{gsub(/^ +| +$/,"",$2); print $2}' | sort -u
        ;;
      debian)
        # Manual (user-requested) packages intersected with currently installed
        local manual installed
        manual=$(apt-mark showmanual | sort -u) || return 1
        installed=$(dpkg-query -W -f='${binary:Package}\n' | sort -u) || return 1
        comm -12 <(printf '%s\n' "$manual") <(printf '%s\n' "$installed")
        ;;
      arch)
        # Explicitly installed (includes both native and AUR)
        pacman -Qqe | sort -u
        ;;
      mac)
        # Prefer leaves (top-level), fallback to full list
        if brew help leaves >/dev/null 2>&1; then
          brew leaves
        else
          brew list --formula
        fi
        ;;
      *)
        return 1
        ;;
    esac
  }

  emit_system_inventory() {
    local pkg
    run_export_for_os | while IFS= read -r pkg; do
      if [[ $OS_ID != mac ]] && docker_managed_package "$pkg"; then continue; fi
      printf '%s\n' "$pkg"
    done
  }
  if [[ "$DRY_RUN" == true ]]; then
    case "$OS_ID" in
      fedora)
        log_dry "export packages: dnf/repoquery/rpm fallback -> $(format_path "$outfile")"
        ;;
      rpm)
        log_dry "export packages: rpm fallback chain -> $(format_path "$outfile")"
        ;;
      opensuse)
        log_dry "export packages: zypper installed list -> $(format_path "$outfile")"
        ;;
      debian)
        log_dry "export packages: apt-mark/dpkg intersect -> $(format_path "$outfile")"
        ;;
      arch)
        log_dry "export packages: pacman explicit list -> $(format_path "$outfile")"
        ;;
      mac)
        log_dry "export packages: brew leaves/list -> $(format_path "$outfile")"
        ;;
      *)
        log_warn "skip package export: unknown OS '$OS_ID'"
        return 0
        ;;
    esac
    log_dry "ensure excludes template: $(format_path "$NON_STOW_DIR/packages/universal-excludes.txt")"
    log_dry "build universal candidate: $(format_path "$NON_STOW_DIR/packages/.generated/universal-candidate.txt")"
  else
    if ! write_snapshot "$outfile" required emit_system_inventory; then
      soft_warn "Package export failed for $OS_ID. Keeping previous inventories."
      return 0
    fi
    log_ok "saved: $(format_path "$outfile")"

    # Prepare paths
    local excludes="$NON_STOW_DIR/packages/universal-excludes.txt"
    local canddir="$NON_STOW_DIR/packages/.generated"
    local candidate="$canddir/universal-candidate.txt"
    mkdir -p "$canddir"

    # Create excludes template if missing (one-time)
    if [[ ! -f "$excludes" ]]; then
      save "$excludes" required cat <<'EXCL'
# Regex patterns (one per line) to EXCLUDE from universal candidates
# Tweak to your preference. Examples below aim to drop OS/base/system bits.
^(kernel|grub2|systemd|glibc|linux-firmware|microcode_ctl|dracut.*|anaconda.*)$
^(NetworkManager(.*)?|firewalld|selinux-.*)$
^(filesystem|setup|shadow-utils)$
^(dnf5?|rpm|rpmfusion-.*-release|fedora-.*)$
^(mesa-.*|xorg-.*)$
^(gnome-.*|kde-.*|plasma-.*)$
^(cups.*|plymouth.*)$
.*firmware$
# Add more lines to exclude additional packages
EXCL
      [[ -f $excludes ]] || return 0
    fi

    emit_candidate() {
      {
        grep -Ev -f "$excludes" "$outfile" || [[ $? == 1 ]] || return 1
        if [[ -s $universal ]]; then cat "$universal"; fi
      } | sort -u
    }
    save "$candidate" list emit_candidate
  fi
}

# --- dconf generic backup helper ---
backup_dconf() { # out_file
  local out_file="$1"
  if ! command -v dconf >/dev/null 2>&1; then log_warn "skip dconf backup: tool not found"; return 0; fi
  save "$out_file" required dconf dump /
}

# --- Backup per DE ---
backup_gnome() {
  local helper
  helper="$(dirname "${BASH_SOURCE[0]}")/scripts/gnome-extensions.sh"
  if DOTFILES_DIR="$DOTFILES_DIR" DRY_RUN="$DRY_RUN" bash "$helper" backup; then
    backup_dconf "$NON_STOW_DIR/gnome/gnome-settings.dconf"
  else
    soft_warn "GNOME inventory unavailable. Keeping previous GNOME backup."
  fi
}
# Back up current system or configuration state into snapshot files.
backup_cinnamon(){ backup_dconf "$NON_STOW_DIR/cinnamon/cinnamon-settings.dconf"; }
# Back up current system or configuration state into snapshot files.
backup_mate()    { backup_dconf "$NON_STOW_DIR/mate/mate-settings.dconf"; }
# Back up current system or configuration state into snapshot files.
backup_cosmic()  { backup_dconf "$NON_STOW_DIR/cosmic/cosmic-settings.dconf"; }
# Back up current system or configuration state into snapshot files.
backup_xfce() {
  local src="$HOME/.config/xfce4"
  local outdir="$NON_STOW_DIR/xfce/.config/xfce4"
  if [[ ! -d "$src" ]]; then log_warn "skip Xfce backup: source not found"; return 0; fi
  copy_tree "$src" "$outdir"
}
# Back up current system or configuration state into snapshot files.
backup_kde() {
  local plasmoids_src="$HOME/.local/share/plasma/plasmoids"
  local plasmoids_out="$NON_STOW_DIR/kde/plasmoids"
  if [[ -d "$plasmoids_src" ]]; then
    copy_tree "$plasmoids_src" "$plasmoids_out"
  else
    log_warn "skip KDE plasmoids backup: source not found"
  fi
  copy_file "$HOME/.config/kglobalshortcutsrc" "$NON_STOW_DIR/kde/config/kglobalshortcutsrc"
  copy_file "$HOME/.config/khotkeysrc" "$NON_STOW_DIR/kde/config/khotkeysrc"
}

# --- Dev backups: Python ---
backup_python() {
  local base="$NON_STOW_DIR/dev/python" root vdir
  if command -v python3 >/dev/null && python3 -m pip --version >/dev/null 2>&1; then
    save "$base/global-requirements-python3.txt" list python3 -m pip freeze
  else
    log_warn "skip python global backup: python3/pip not found"
  fi
  if command -v pyenv >/dev/null; then
    save "$base/pyenv-versions.txt" list pyenv versions --bare
  fi
  for root in "$HOME/.virtualenvs" "$HOME/.venvs" "$HOME/venvs"; do
    for vdir in "$root"/*; do
      [[ -x "$vdir/bin/pip" ]] || continue
      save "$base/venvs/${vdir##*/}-requirements.txt" list "$vdir/bin/pip" freeze
    done
  done
  for vdir in "$HOME/.venv" "$HOME/venv"; do
    [[ -x "$vdir/bin/pip" ]] || continue
    save "$base/venvs/${vdir##*/}-requirements.txt" list "$vdir/bin/pip" freeze
  done
}

emit_flatpak() {
  flatpak list --app --columns=ref,origin,installation |
    awk -F '\t' 'NF != 3 || !$1 || !$3 {exit 1} {print}' | LC_ALL=C sort -u
}

emit_uv() {
  uv tool list --color never | awk '
    /^- / || /^  / || /^$/ {next}
    $2 ~ /^v[0-9]/ {print $1 "==" substr($2,2); next}
    {exit 1}' | LC_ALL=C sort -u
}

emit_pipx() {
  pipx list --json | python3 -c '
import json, sys
tools = json.load(sys.stdin)["venvs"]
for key in sorted(tools):
    pkg = tools[key]["metadata"]["main_package"]
    name, version = pkg["package"], pkg["package_version"]
    if not name or not version:
        raise ValueError("Missing pipx package or version")
    print(f"{name}=={version}")'
}

backup_inventory() {
  local tool=$1 file=$2
  if command -v "$tool" >/dev/null; then
    save "$NON_STOW_DIR/$file" list "emit_$tool"
  else
    log_warn "skip $tool inventory: tool not found"
  fi
}

emit_npm() {
  npm ls -g --depth=0 --json | node -e '
    const data = JSON.parse(require("fs").readFileSync(0, "utf8"));
    const deps = data.dependencies || {};
    if (data.error || Array.isArray(deps) || typeof deps !== "object")
      throw Error("Invalid npm inventory");
    for (const name of Object.keys(deps).sort()) {
      const version = deps[name].version;
      if (!version || !/^(@[\w.-]+\/)?[\w.-]+$/.test(name) || !/^[\w.+-]+$/.test(version))
        throw Error("Invalid npm package or version: " + name);
      console.log(name + "@" + version);
    }'
}

emit_node_versions() {
  local root
  for root in "$HOME/.nvm/versions/node" "$HOME/.fnm/node-versions" "$HOME/.asdf/installs/nodejs"; do
    [[ -d $root ]] || continue
    find "$root" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; || return 1
  done | sort -u
}

backup_node() {
  local base="$NON_STOW_DIR/dev/node"
  if command -v node >/dev/null; then
    save "$base/node-current-version.txt" required node -v
  fi
  save "$base/node-installed-versions.txt" optional emit_node_versions
  if command -v npm >/dev/null; then
    save "$base/npm-global-packages.txt" list emit_npm
  else
    log_warn "skip npm globals backup: npm not found"
  fi
}

# Emit "name@version" for top-level dependencies in a package.json.
emit_package_json_dependencies() { # package_json
  local package_json="$1"
  local js_parser
  js_parser='const fs=require("fs"); const p=process.argv[1]; const j=JSON.parse(fs.readFileSync(p,"utf8")); const d=(j&&j.dependencies&&typeof j.dependencies==="object")?j.dependencies:{}; for (const [k,v] of Object.entries(d)) { console.log(k+"@"+v); }'
  [[ -f "$package_json" ]] || return 1

  if command -v jq >/dev/null 2>&1; then
    jq -r '.dependencies // {} | to_entries[]? | "\(.key)@\(.value)"' "$package_json" 2>/dev/null && return 0
  fi
  if command -v bun >/dev/null 2>&1; then
    bun -e "$js_parser" "$package_json" 2>/dev/null && return 0
  fi
  if command -v node >/dev/null 2>&1; then
    node -e "$js_parser" "$package_json" 2>/dev/null && return 0
  fi
  return 1
}

# Parse `cargo install --list` output into "crate@version" lines.
emit_cargo_installed_crates() {
  cargo install --list 2>/dev/null | awk '/^[^[:space:]][^:]* v[^[:space:]]+:$/ {name=$1; ver=$2; sub(/^v/,"",ver); sub(/:$/,"",ver); print name "@" ver}'
}

emit_bun_globals() { emit_package_json_dependencies "$1" | sort -u; }

# --- Dev backups: Bun ---
backup_bun() {
  local base="$NON_STOW_DIR/dev/bun" src="$HOME/.bun/install/global"
  if command -v bun >/dev/null; then
    save "$base/bun-version.txt" required bun --version
  else
    log_warn "skip Bun version: bun not found"
  fi
  if [[ -f $src/package.json ]]; then
    local before=$SOFT_WARNINGS
    save "$base/bun-global-packages.txt" list emit_bun_globals "$src/package.json"
    if (( SOFT_WARNINGS == before )); then
      copy_file "$src/package.json" "$base/package.json"
      copy_file "$src/bun.lock" "$base/bun.lock"
    fi
  else
    log_warn "skip Bun globals: package.json not found"
  fi
}

emit_toolchains() { rustup toolchain list | awk '{print $1}' | sort -u; }
emit_targets() { rustup target list --installed | sort -u; }

backup_rust() {
  local base="$NON_STOW_DIR/dev/rust" tool
  for tool in rustup rustc cargo; do
    if command -v "$tool" >/dev/null; then
      save "$base/$tool-version.txt" required "$tool" --version
    else
      log_warn "skip $tool: tool not found"
    fi
  done
  if command -v rustup >/dev/null; then
    save "$base/rustup-toolchains.txt" list emit_toolchains
    save "$base/rustup-targets.txt" list emit_targets
  fi
  if command -v cargo >/dev/null; then
    save "$base/cargo-installed-crates.txt" list emit_cargo_installed_crates
  fi
}

# --- Run tasks ---
backup_desktop() {
  case "$DE_ID" in
    gnome)    backup_gnome ;;
    cinnamon) backup_cinnamon ;;
    mate)     backup_mate ;;
    cosmic)   backup_cosmic ;;
    xfce)     backup_xfce ;;
    kde)      backup_kde ;;
    *)        log_warn "skip desktop backup: '$DE_ID' not specifically supported" ;;
  esac
}

for name in $sections; do
  [[ -z $selected || " $selected " == *" $name "* ]] || continue
  section "$name"
  case "$name" in
    packages) export_packages ;;
    flatpak) backup_inventory flatpak packages/flatpak-apps.tsv ;;
    uv|pipx) backup_inventory "$name" "dev/python/$name-tools.txt" ;;
    *) "backup_$name" ;;
  esac
done

section "Summary"
if [[ "$SOFT_WARNINGS" -gt 0 ]]; then
  log_warn "backup completed with $SOFT_WARNINGS warning(s)"
  log_ok "output: $(format_path "$NON_STOW_DIR")"
else
  log_ok "backup completed successfully"
  log_ok "output: $(format_path "$NON_STOW_DIR")"
fi
