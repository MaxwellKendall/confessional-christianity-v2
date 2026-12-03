"""Serialize real subscription writes for one bundle ID on this Mac, across worktrees (TKL-1215).

Usage: python3 subscriptions-lock.py <bundle-id> <script.mjs> [args...]
Takes ~/dev/factory/state/locks/<bundle-id>.subscriptions.lock without waiting, records the holder, then execs
node <script.mjs> args with the lock descriptor open. The kernel drops the lock when that process exits, even if it
is killed, so a crashed writer never leaves a stale lock. A second writer exits 1, naming the holder, before
anything contacts App Store Connect. Ported from barbrabell's scripts/release-lock.py.
"""

import fcntl
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def lock_holders(path):
    """Processes other than this one with the lock file open, as "PID command" lines; None if lsof fails."""
    lsof = shutil.which("lsof") or "/usr/sbin/lsof"
    try:
        result = subprocess.run([lsof, "-t", "--", str(path)], capture_output=True, text=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        return None
    tokens = result.stdout.split()
    if result.returncode != 0 and not tokens:
        return None
    try:
        pids = sorted({int(p) for p in tokens} - {os.getpid()})
    except ValueError:
        return None
    ps = shutil.which("ps") or "/bin/ps"
    holders = []
    for pid in pids:
        try:
            command = subprocess.run([ps, "-o", "command=", "-p", str(pid)],
                                     capture_output=True, text=True, timeout=10).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            command = ""
        holders.append(f"{pid} {command or '?'}")
    return holders


def held_message(bundle_id, path, recorded):
    lines = [f"A subscriptions write is already running for {bundle_id}: {recorded or '(unknown holder)'}",
             "Nothing was sent to App Store Connect. Retry once it finishes; --dry-run works meanwhile."]
    holders = lock_holders(path)
    if holders is None:
        lines.append(f"Could not list the lock's holders (lsof failed); try: lsof {path}")
    elif holders:
        lines.append("Processes holding the lock:")
        lines += [f"  {h}" for h in holders]
    match = re.search(r"\(PID (\d+)\)", recorded)
    if match and not pid_alive(int(match.group(1))):
        lines.append(f"Recorded PID {match.group(1)} is no longer running; a leftover child still holds the lock.")
    return "\n".join(lines)


def acquire_lock(bundle_id):
    locks = Path.home() / "dev/factory/state/locks"
    locks.mkdir(parents=True, exist_ok=True)
    # Keep these inodes in place. The startup lock serializes metadata changes,
    # so a contender always reads the holder that took the write lock.
    with (locks / f"{bundle_id}.subscriptions.startup.lock").open("a") as startup:
        fcntl.flock(startup, fcntl.LOCK_EX)
        with (locks / f"{bundle_id}.subscriptions.lock").open("a+") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                lock.seek(0)
                print(held_message(bundle_id, lock.name, lock.read().strip()), file=sys.stderr)
                sys.exit(1)
            run_id = os.environ.get("FACTORY_RUN_ID") or "manual"
            lock.truncate(0)
            lock.write(f"{run_id} (PID {os.getpid()})\n")
            lock.flush()
            return os.dup(lock.fileno())


def main():
    if len(sys.argv) < 3 or not re.fullmatch(r"[A-Za-z0-9.-]+", sys.argv[1]):
        print("Usage: subscriptions-lock.py <bundle-id> <script.mjs> [args...]", file=sys.stderr)
        sys.exit(1)
    bundle_id, script, args = sys.argv[1], sys.argv[2], sys.argv[3:]
    lock_fd = acquire_lock(bundle_id)
    os.set_inheritable(lock_fd, True)
    # exec keeps this PID, so the script can tell it already holds the lock.
    os.environ["SUBSCRIPTIONS_LOCK_PID"] = str(os.getpid())
    os.execvp("node", ["node", script, *args])


if __name__ == "__main__":
    main()
