#!/usr/bin/env bash
set -euo pipefail
# shellcheck source=scripts/lib/logging.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/logging.sh"
name=$1
shift
while read -r -u 3 key interpreter digest url; do
  [[ $key == "$name" ]] || continue
  [[ $digest =~ ^[a-f0-9]{64}$ && $url == https://* ]] || exit 1
  if [[ ${DRY_RUN:-false} == true ]]; then log_dry "Verify and install $name"; exit 0; fi
  dir=$(mktemp -d)
  trap 'rm -rf -- "$dir"' EXIT
  file=$dir/install
  curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 120 "$url" -o "$file" </dev/null
  if command -v sha256sum >/dev/null; then hash=$(sha256sum < "$file")
  else hash=$(shasum -a 256 < "$file"); fi
  if [[ ${hash%% *} != "$digest" ]]; then
    echo "Refusing changed $name installer. Review the upstream script before updating its pin." >&2
    exit 1
  fi
  "$interpreter" "$file" "$@"
  exit 0
done 3<"$(dirname "$0")/installer-pins.txt"
echo "Unknown installer: $name" >&2
exit 1
