"""Scan Git blobs, without exposing matching lines or dereferencing worktree links."""
import os
import re
import runpy
import subprocess
import sys
from pathlib import Path

validate = runpy.run_path(str(Path(__file__).with_name("check-docker-config.py")))["valid"]
secret = re.compile(
    rb"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?-----|(?:AKIA|ASIA)[0-9A-Z]{16}"
    rb"|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|AIza[0-9A-Za-z_-]{35}"
    rb"|(?<![A-Za-z0-9])sk-[A-Za-z0-9_-]{20,}|dckr_pat_[A-Za-z0-9_-]{20,}"
    rb"|xox[baprs]-(?!your-bot-token(?![A-Za-z0-9-]))[A-Za-z0-9-]{10,}"
    rb"|(?i:authorization:\s*bearer\s+[\w.=-]{16,}"
    rb"|\b(?:_authToken|aws_secret_access_key|aws_access_key_id|api[_-]?key|token|secret|password)"
    rb"""["']?\s*[:=]\s*["']?[\w+=/.-]{20,})"""
)
blocked = re.compile(r"(^|/)(\.docker/config\.json|\.netrc|\.pgpass|\.npmrc|\.pypirc|\.env|"
                     r"id_rsa|id_ed25519|\.[a-z]+_history|\.aws/credentials)$|\.(key|p12|pfx|kdbx)$", re.I)
risky = re.compile(r"(^|/)(\.ssh/|\.gnupg/|\.aws/|\.kube/|\.env\.|settings\.xml$|my\.cnf$)|\.(pem|ovpn)$")
# Only exempt the matched expression. Other credentials on the line still block.
js_reference = re.compile(rb"password\s*=\s*this\.[a-zA-Z_$][\w$]*(?:\.[a-zA-Z_$][\w$]*)*")
yaml_reference = re.compile(rb"secret: [a-z0-9_-]+\.personal_access_token")
failed = False


def has_secret(path, data):
    for match in secret.finditer(data):
        value = match.group()
        if path.endswith(".js") and js_reference.fullmatch(value):
            continue
        if path.endswith((".yaml", ".yml")) and yaml_reference.fullmatch(value):
            continue
        return True
    return False


def git(*args):
    return subprocess.check_output(["git", *args])


def scan(path, data):
    global failed
    unsafe = (path.startswith("infra-backup/") or blocked.search(path)
              or re.search(r"(^|/)desktop/login-info\.json$", path))
    if path == "docker/.config/dotfiles/docker-config.json":
        unsafe = not validate(data)
    if unsafe or (b"\0" not in data[:8000] and has_secret(path, data)):
        print(f"Blocked sensitive path or potential credential in {path!r}", file=sys.stderr)
        failed = True
    elif risky.search(path):
        print(f"Review sensitive path {path!r}", file=sys.stderr)


def changes(*args):
    fields = iter(git(*args, "--no-renames", "--raw", "--no-abbrev", "-z",
                      "--diff-filter=ACMT", "--").split(b"\0"))
    for header in fields:
        if not header:
            break
        path = os.fsdecode(next(fields))
        _, mode, _, oid, _ = header.split()
        if mode != b"160000":
            yield path, oid


def tree(index=False):
    listing = git("ls-files", "--stage", "-z") if index else git("ls-tree", "-rz", "HEAD")
    for entry in listing.split(b"\0"):
        if entry:
            meta, name = entry.split(b"\t", 1)
            if index:
                mode, oid, stage = meta.split()
                if stage != b"0":
                    raise ValueError("Cannot scan an unmerged index")
            else:
                mode, _, oid = meta.split()
            if mode != b"160000":
                yield os.fsdecode(name), oid


def outgoing():
    seen = set()
    for line in sys.stdin:
        _, local, _, remote = line.split()
        for oid in (local, remote):
            if not re.fullmatch("[0-9a-f]{40}|[0-9a-f]{64}", oid):
                raise ValueError("Invalid ref update")
        if not int(local, 16):
            continue
        exclude = ["^" + remote] if int(remote, 16) else []
        for commit in git("rev-list", local, *exclude).splitlines():
            if commit in seen:
                continue
            seen.add(commit)
            scan("commit message", git("show", "-s", "--format=%B", commit))
            yield from changes("diff-tree", "--root", "-m", "-r", "--no-commit-id", commit)


def blobs(entries):
    proc = subprocess.Popen(["git", "cat-file", "--batch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        for path, oid in entries:
            proc.stdin.write(oid + b"\n")
            proc.stdin.flush()
            actual, kind, length = proc.stdout.readline().split()
            data = proc.stdout.read(int(length))
            if actual != oid or kind != b"blob" or len(data) != int(length) or proc.stdout.read(1) != b"\n":
                raise ValueError("Invalid Git object")
            scan(path, data)
    finally:
        proc.stdin.close()
        proc.stdout.close()
        if proc.wait():
            raise RuntimeError("Git object scan failed")


mode = sys.argv[1]
if mode == "--staged":
    blobs(changes("diff", "--cached"))
elif mode == "--tree":
    blobs(tree())
elif mode == "--index":
    blobs(tree(index=True))
elif mode == "--push":
    blobs(outgoing())
elif mode == "--worktree":
    for name in git("ls-files", "-co", "--exclude-standard", "-z").split(b"\0"):
        path = Path(os.fsdecode(name))
        if not path.is_symlink() and path.is_file():
            scan(str(path), path.read_bytes())
else:
    raise ValueError("Unknown scan mode")
sys.exit(int(failed))
