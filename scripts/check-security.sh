#!/usr/bin/env bash
# Run entirely in an isolated repo with fake firewall commands.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
mkdir bin scripts src
export HOME="$work" PATH="$work/bin:$PATH"
cp -r "$root/.githooks" .
cp "$root/scripts/"{scan-git,check-docker-config}.py scripts/
git init -q
git config user.name Test
git config user.email test@example.org
echo safe > example
git add example
git commit -qm base
base=$(git rev-parse HEAD)
printf 'ghp_%040d\n' 0 > example
git add example
echo clean > example
if .githooks/pre-commit 2>result; then exit 1; fi
grep -q Blocked result
if grep -q ghp_ result; then exit 1; fi
git commit -qm intermediate
git add example
.githooks/pre-commit
git commit -qm clean
if .githooks/pre-push <<<"refs/heads/test $(git rev-parse HEAD) refs/heads/test $base" 2>result; then exit 1; fi
grep -q Blocked result
# Full scans must read Git objects even when the worktree is clean or modified.
scan() { python3 -I scripts/scan-git.py "$1"; }
scan --tree
printf 'password = %s\n' 'this._passEntry.get_text()' > options.js
reference=example.personal_access_token
printf 'secret: %s\nxoxb-your-bot-token\n' "$reference" > catalog.yaml
printf 'disk-01234567890123456789\n' > icon.svg
git add options.js catalog.yaml icon.svg
scan --index
printf 'secret: %s ghp_%040d\n' "$reference" 0 > catalog.yaml
git add catalog.yaml
echo safe > catalog.yaml
if scan --index 2>result; then exit 1; fi
grep -q Blocked result
git commit -qm fixture
if scan --tree 2>result; then exit 1; fi
grep -q Blocked result
git add catalog.yaml
scan --index
mkdir infra-backup
echo harmless > infra-backup/data
git add -f infra-backup/data
if scan --index 2>result; then exit 1; fi
grep -q infra-backup result
git restore --staged infra-backup/data
slack_example=xoxb-your-bot-token
for prefix in sk- dckr_pat_ "$slack_example-"; do
  printf '%s%032d\n' "$prefix" 0 > icon.svg
  git add icon.svg
  if scan --index 2>result; then exit 1; fi
  grep -q icon.svg result
done
git restore --staged icon.svg
mkdir .docker
echo '{}' > .docker/config.json
git add -f .docker/config.json
if .githooks/pre-commit 2>result; then exit 1; fi
grep -q Blocked result
mkdir -p limited old
echo retained > old/file
for bin in dirname mkdir mktemp rm cp; do ln -s "$(command -v "$bin")" "limited/$bin"; done
# shellcheck disable=SC1090
source <(sed -n '/^publish_tree() (/,/^)/p' "$root/backup-dotfiles.sh")
if PATH="$work/limited" publish_tree .docker old; then exit 1; fi
grep -qx retained old/file
# shellcheck disable=SC1090
source <(sed -n '/^write_backend_builder() {/,/^}/p; /^sed_escape_replacement() {/,/^}/p' "$root/scripts/firewall.sh")
# shellcheck disable=SC2034
TMP_DIR=$work SRC_DIR=$work/src NFT_OUTPUT=$work/rules LOG_FILE=$work/log NFT_TABLE=managed BUILDER=$work/builder
write_backend_builder render
echo 192.0.2.2 > malware-blocklist.txt
echo 192.0.2.3 > suspicious-blocklist.txt
echo old > src/malware-blocklist.txt
echo old > rules
echo old > log
echo 'table inet managed { }' > live
cat > bin/nft <<'MOCK'
#!/bin/bash
case "$1 $2" in
  'list tables') echo 'table inet managed' ;;
  'list table') cat live ;;
  '-c -f') [[ $FAIL != validate ]] ;;
  '-f '*)
    if [[ $2 == */rollback.nft ]]; then tail -n+2 "$2" > live
    elif [[ $FAIL == apply ]]; then exit 1
    elif [[ $FAIL == verify ]]; then echo incomplete > live
    else cp "$2" live; fi ;;
  *) exit 2 ;;
esac
MOCK
printf '#!/bin/bash\n[[ $FAIL != restart ]]\n' > bin/systemctl
chmod +x bin/*
update() {
  python3 -I "$root/scripts/firewall-transaction.py" "$work" "$SRC_DIR" "$NFT_OUTPUT" "$LOG_FILE" managed fixture true true
}
for failure in validate apply restart verify; do
  if FAIL=$failure update 2>result; then exit 1; fi
  for path in src/malware-blocklist.txt rules log; do grep -qx old "$path"; done
  grep -Fxq 'table inet managed { }' live
  [[ ! -e src/suspicious-blocklist.txt ]]
done
FAIL=none update
cmp malware-blocklist.txt src/malware-blocklist.txt
cmp rules live
grep -qx old .last-good/previous/malware-blocklist.txt
FAIL=none update
echo "Git, backup exclusions and firewall transaction checks passed."
