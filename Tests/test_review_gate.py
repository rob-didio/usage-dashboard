import argparse
import concurrent.futures
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
import uuid

from Tools.review_gate import run, STORE


class GateTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory(dir=Path.cwd())
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        (self.root / "environment-id").write_text(str(uuid.uuid4()))
        self.db = self.root / "test.sqlite"
        self.file = self.root / STORE / "owner.json"
        with sqlite3.connect(self.db) as db:
            db.executescript("""
                CREATE TABLE projection_projects(project_id,workspace_root,deleted_at,archived_at);
                CREATE TABLE orchestration_v2_projection_threads(thread_id,project_id,payload_json,deleted_at,archived_at,updated_at);
            """)
            db.execute("INSERT INTO projection_projects VALUES ('project',?,NULL,NULL)", (str(self.root.parent),))
            payload = dict(worktreePath=str(self.root), pullRequests=[
                dict(host="github.com",repository="org/app",number=7,url="https://github.com/org/app/pull/7",
                     snapshot=dict(state="open"))])
            db.execute("INSERT INTO orchestration_v2_projection_threads VALUES ('abc','project',?,NULL,NULL,1)",
                       (json.dumps(payload),))

    def command(self, action="register", key="gate", root=None, **kwargs):
        values = dict(thread="abc", action=action, key=key, pr=None, rule=None, decision=None)
        if action == "register":
            values.update(rule="Plan approval", decision="Start?")
        values.update(kwargs)
        return run(argparse.Namespace(**values), self.db, root or self.root)

    def test_concurrency_and_tombstones(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
            list(pool.map(lambda i: self.command(key=str(i % 6)), range(18)))
        self.assertEqual(len(json.loads(self.file.read_text())), 6)
        self.assertEqual(self.file.stat().st_mode & 0o777, 0o600)
        for action, key in [("resolve", "0"), ("withdraw", "1")]:
            self.command(action, key)
            self.command(action, key)
            with self.assertRaises(ValueError):
                self.command(key=key)

    def test_scope_and_links(self):
        for invalid in [dict(root=self.root.parent),dict(thread="other"),dict(rule="  "),dict(decision=""),
                        dict(pr="org/app#8"),dict(pr="org/app#7?prompt"),dict(key="../unsafe")]:
            with self.assertRaises(ValueError):
                self.command(**invalid)
        self.assertFalse(self.file.exists())
        self.command(pr="org/app#7")
        records = json.loads(self.file.read_text())
        records[0]["created"] = 1
        self.file.write_text(json.dumps(records))
        self.assertEqual(self.command(pr="org/app#7"), "Already registered")
        with self.assertRaises(ValueError):
            self.command(decision="Different?")
        self.command("resolve")

    def test_symlink(self):
        (self.root / STORE).symlink_to(self.root)
        with self.assertRaises(ValueError):
            self.command()
