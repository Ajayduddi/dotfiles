#!/usr/bin/env bash
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
python3 -I scripts/scan-git.py --staged
python3 -I scripts/scan-git.py --worktree
