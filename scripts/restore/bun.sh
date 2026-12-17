#!/usr/bin/env bash
# Sourced by restore-dotfiles.sh.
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

# Restore saved state/artifacts back onto the current system.
restore_bun() {
  local base="$NON_STOW_DIR/dev/bun"
  local bun_ver_file="$base/bun-version.txt"
  local bun_pkgs_file="$base/bun-global-packages.txt"
  local bun_pkg_json="$base/package.json"
  local has_metadata=false

  [[ -f "$bun_ver_file" ]] && has_metadata=true
  [[ -f "$bun_pkgs_file" ]] && has_metadata=true
  [[ -f "$bun_pkg_json" ]] && has_metadata=true
  [[ "$has_metadata" == true ]] || skip "No Bun backup"
  local saved_ver="" tag=""
  if [[ -s $bun_ver_file ]]; then
    saved_ver=$(head -n 1 "$bun_ver_file")
    [[ $saved_ver =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] || { warn "Invalid Bun version"; return 1; }
    tag="bun-v$saved_ver"
  fi

  # Ensure required runtime/tooling is available; warn/continue when allowed.
  ensure_bun_path() {
    local bun_install="${BUN_INSTALL:-$HOME/.bun}"
    export BUN_INSTALL="$bun_install"
    case ":$PATH:" in
      *":$bun_install/bin:"*) ;;
      *) export PATH="$bun_install/bin:$PATH" ;;
    esac
  }

  # Install required packages or runtimes for this restore/workflow stage.
  install_bun_runtime() {
    verified_install bun ${tag:+"$tag"}
  }

  ensure_bun_path
  if ! command -v bun >/dev/null || [[ -n $saved_ver && $(bun --version) != "$saved_ver" ]]; then
    install_bun_runtime || return 1
    if [[ $DRY_RUN != true && -n $saved_ver && $(bun --version) != "$saved_ver" ]]; then
      warn "Bun $saved_ver is not active"; return 1
    fi
  fi
  local specs="" spec name current
  if [[ -s $base/bun.lock && -s $bun_pkg_json ]] && command -v bun >/dev/null; then
    specs=$(bun -e '
      const fs = require("fs");
      const lock = Bun.JSONC.parse(fs.readFileSync(process.argv[1], "utf8"));
      const deps = JSON.parse(fs.readFileSync(process.argv[2], "utf8")).dependencies || {};
      for (const [name,range] of Object.entries(deps)) {
        const entry = lock.packages?.[name]?.[0];
        console.log(entry?.startsWith(name+"@") ? entry : name+"@"+range);
      }' "$base/bun.lock" "$bun_pkg_json")
  elif [[ -s $bun_pkgs_file ]]; then specs=$(cat "$bun_pkgs_file")
  elif [[ -f $bun_pkg_json ]]; then specs=$(emit_package_json_dependencies "$bun_pkg_json"); fi
  while IFS= read -r spec || [[ -n $spec ]]; do
    [[ -z $spec || $spec == '#'* ]] && continue
    if [[ ! $spec =~ ^(@[a-zA-Z0-9_.-]+/)?[a-zA-Z0-9_][a-zA-Z0-9_.-]*(@[a-zA-Z0-9.^~+_-]+)?$ ]]; then
      warn "Invalid Bun entry $spec"; continue
    fi
    name=${spec%@*}
    current="$BUN_INSTALL/install/global/node_modules/$name/package.json"
    if [[ -f $current ]] && command -v bun >/dev/null &&
       [[ $spec == "$name@$(bun -e 'console.log(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).version)' "$current")" ]]; then
      log_info "Already installed: $spec"; continue
    fi
    if [[ $DRY_RUN == true ]]; then log_dry "bun add -g $spec"
    else bun add -g "$spec" </dev/null || warn "Cannot install $spec"; fi
  done <<< "$specs"
}
