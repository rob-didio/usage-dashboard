"""Register an explicit mandatory owner decision from its local T3 checkout."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import sqlite3
import tempfile
import time

STORE = ".usage-dashboard-gates"
LIMIT = 512 * 1024


def scope(database, root, thread, pull):
    if not re.fullmatch(r"(?:[A-Za-z0-9_:-]|%3[Aa]){1,512}", thread):
        raise ValueError("Invalid T3 thread ID")
    with sqlite3.connect(database.as_uri() + "?mode=ro", uri=True) as db:
        row = db.execute("""
            SELECT t.project_id, coalesce(json_extract(t.payload_json,'$.worktreePath'),p.workspace_root)
            FROM orchestration_v2_projection_threads t JOIN projection_projects p USING(project_id)
            WHERE t.thread_id=? AND t.deleted_at IS NULL AND t.archived_at IS NULL
              AND p.deleted_at IS NULL AND p.archived_at IS NULL
        """, (thread,)).fetchone()
        if not row or not row[0] or row[1] != str(root) or not root.is_relative_to(Path.home()):
            raise ValueError("Run at the exact local T3 project or worktree root for this active thread")
        if pull:
            if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+#[1-9][0-9]*", pull):
                raise ValueError("Expected owner/repository#number")
            repo, number = pull.split("#")
            if repo.split("/")[1] in (".", ".."):
                raise ValueError("Invalid repository")
            matches = db.execute("""
                SELECT t.thread_id, j.value->>'$.snapshot.state', j.value->>'$.url'
                FROM orchestration_v2_projection_threads t JOIN json_each(t.payload_json,'$.pullRequests') j
                WHERE t.project_id=? AND t.deleted_at IS NULL AND t.archived_at IS NULL
                  AND j.value->>'$.host'='github.com' AND j.value->>'$.repository'=? AND j.value->>'$.number'=?
                  AND j.value->>'$.source' IS NOT 'stack-dismissed'
                ORDER BY j.value->>'$.snapshot.syncedAt' DESC, t.updated_at DESC, t.thread_id
            """, (row[0], repo, int(number))).fetchall()
            url = f"https://github.com/{repo}/pull/{number}"
            if not matches or matches[0][1] != "open" or not any(
                    item[0] == thread and item[2] == url for item in matches):
                raise ValueError("PR must be linked to this thread and cached open")
    return row[0]


def run(args, database, root):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,79}", args.key):
        raise ValueError("Use a stable gate key of 1–80 letters, digits, dots, underscores or dashes")
    project = scope(database, root, args.thread, args.pr)
    if args.action == "register":
        environment = (database.parent / "environment-id").read_text().strip()
        if not re.fullmatch(r"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}", environment):
            raise ValueError("Local T3 environment ID unavailable")
        for value in (args.rule, args.decision):
            if not value or not value.strip() or len(value) > 200 or not value.isprintable():
                raise ValueError("Supply --rule and --decision as single lines of 1–200 characters")
    elif args.rule or args.decision or args.pr:
        raise ValueError("Resolution takes only the original thread and key")
    folder = root / STORE
    folder.mkdir(mode=0o700, exist_ok=True)
    if folder.is_symlink() or not folder.is_dir():
        raise ValueError("Unsafe gate directory")
    path = folder / "owner.json"
    # Lock a stable inode across atomic replacements, including simultaneous first writes.
    with open(folder / "lock", "a", opener=lambda p, f: os.open(p, f | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)) as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if path.is_symlink() or (path.exists() and (not path.is_file() or path.stat().st_size > LIMIT)):
            raise ValueError("Unsafe or oversized gate file")
        records = json.loads(path.read_bytes()) if path.exists() else []
        if not isinstance(records, list) or not all(isinstance(r, dict) for r in records):
            raise ValueError("Invalid gate file")
        identity = dict(project=project, thread=args.thread, key=args.key)
        existing = next((r for r in records if all(r.get(k) == v for k, v in identity.items())), None)
        if args.action == "register":
            record = dict(identity, kind="mandatory-owner", rule=args.rule.strip(),
                          decision=args.decision.strip(), pr=args.pr, state="pending")
            if existing:
                if all(existing.get(k) == v for k, v in record.items()):
                    return "Already registered"
                raise ValueError("Key already used. Use a new key for a new decision")
            records.append(dict(record, created=int(time.time())))
        elif not existing:
            raise ValueError("Unknown gate key for this thread")
        elif existing["state"] != "pending":
            return "Already closed"
        else:
            existing["state"] = args.action
        data = json.dumps(records, ensure_ascii=False).encode()
        if len(data) > LIMIT:
            raise ValueError("Gate file exceeds 512 KiB")
        with tempfile.NamedTemporaryFile(dir=folder, delete=False) as temp:
            temp.write(data)
            temp.flush()
            os.fsync(temp.fileno())
        os.replace(temp.name, path)
        return "Gate recorded" if args.action == "register" else "Gate closed"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["register", "resolve", "withdraw"])
    parser.add_argument("--thread", required=True)
    parser.add_argument("--key", required=True)
    parser.add_argument("--rule")
    parser.add_argument("--decision")
    parser.add_argument("--pr")
    args = parser.parse_args()
    try:
        print(run(args, Path.home() / ".t3/userdata/statev2.sqlite", Path.cwd()))
    except (OSError, sqlite3.Error, ValueError, KeyError, TypeError, OverflowError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
