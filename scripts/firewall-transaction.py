"""Stage native blocklists and recover the managed table on update failure."""
import fcntl
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def run(*args):
    return subprocess.check_output(args, text=True)


def publish(source, target):
    # The rules file may be on a different filesystem from the state directory.
    with tempfile.TemporaryDirectory(dir=target.parent) as temp:
        new = Path(temp) / "new"
        shutil.copy2(source, new)
        new.replace(target)


def update(work, src, output, log, table, service, replace, restart):
    if not re.fullmatch(r"[a-zA-Z_][a-zA-Z_0-9]*", table):
        raise ValueError("Invalid nft table name")
    if src.is_symlink() or not src.is_dir():
        raise ValueError("Expected a regular backend source directory")
    with (src.parent / ".update.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        txn = Path(tempfile.mkdtemp(prefix=".update-", dir=src.parent))
        previous = txn / "previous"
        stage = txn / "stage"
        rules = txn / "candidate.nft"
        report = txn / "build.log"
        rollback = txn / "rollback.nft"
        keep = False
        try:
            shutil.copytree(src, stage, symlinks=True)
            for item in stage.iterdir():
                if item.is_symlink():
                    raise ValueError("Refusing linked sources")
                if replace == "true" and item.is_file() and re.search("malware|suspicious", item.name, re.I):
                    item.unlink()
            for category in ("malware", "suspicious"):
                name = category + "-blocklist.txt"
                source = work / name
                if source.is_symlink() or not source.is_file() or not source.stat().st_size:
                    raise ValueError("Missing blocklist")
                shutil.copyfile(source, stage / name)
                (stage / name).chmod(0o644)
            run(sys.executable, "-I", work / "pi-nft-blocklists-build", "--render", stage, rules, report)
            run("nft", "-c", "-f", rules)
            label = "table inet " + table
            old = ""
            if label in run("nft", "list", "tables").splitlines():
                old = run("nft", "list", "table", "inet", table)
                if not old.strip():
                    raise ValueError("Empty table snapshot")
            rollback.write_text("destroy " + label + "\n" + old)
            run("nft", "-c", "-f", rollback)
            backups = [(output, txn / "old.nft"), (log, txn / "old.log")]
            for target, backup in backups:
                if target.is_symlink():
                    raise ValueError("Refusing linked backend files")
                if target.exists():
                    shutil.copy2(target, backup)
            applied = False
            src.rename(previous)
            try:
                stage.rename(src)
                publish(rules, output)
                publish(report, log)
                applied = True
                run("nft", "-f", rules)
                if restart == "true":
                    run("systemctl", "restart", service)
                    run("systemctl", "is-active", "--quiet", service)
                live = run("nft", "list", "table", "inet", table)
                for name in ("malware_blocklist", "suspicious_blocklist"):
                    for family in ("v4", "v6"):
                        if f"set {name}_{family} " not in live:
                            raise RuntimeError("Managed set missing after update")
                # Retain one private recovery copy alongside the backend state.
                saved = src.parent / ".last-good"
                archive = txn / "archive"
                archive.mkdir(mode=0o700)
                for item in (previous, rollback, *(file for _, file in backups)):
                    if item.exists():
                        if item.is_dir():
                            shutil.copytree(item, archive / item.name, symlinks=True)
                        else:
                            shutil.copy2(item, archive)
                if saved.exists():
                    saved.rename(txn / "older")
                archive.rename(saved)
            except BaseException:
                keep = True
                try:
                    if src.exists():
                        src.rename(stage)
                    previous.rename(src)
                    for target, backup in backups:
                        if backup.exists():
                            publish(backup, target)
                        elif target.exists():
                            target.unlink()
                finally:
                    if applied:
                        run("nft", "-f", rollback)
                keep = False
                raise
        finally:
            if keep:
                print(f"Rollback incomplete. Inspect {txn}", file=sys.stderr)
            else:
                shutil.rmtree(txn)


if __name__ == "__main__":
    update(*map(Path, sys.argv[1:5]), *sys.argv[5:])
