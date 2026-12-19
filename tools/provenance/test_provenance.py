# SPDX-License-Identifier: BSD-3-Clause
"""Tests for tools/provenance: privacy scan, commit trailers, session export."""
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
# Works next to provenance.py (infra/provenance, tools/provenance) or from a repo's tests/ folder,
# so the same file can be copied between repos.
TOOL = HERE if (HERE / "provenance.py").exists() else next(
    p / "tools/provenance" for p in HERE.parents if (p / "tools/provenance/provenance.py").exists())
sys.path.insert(0, str(TOOL))
import provenance as pv  # noqa: E402


class Scan(unittest.TestCase):
    def hits(self, text, deny=(), allow=()):
        return pv.scan_text(text, "f", deny=[pv.re.compile(d) for d in deny],
                            allow=[pv.re.compile(a) for a in allow])

    def test_secrets_and_personal_data_are_found(self):
        # Samples are assembled at run time so this file passes its own scan.
        for bad in ("-" * 5 + "BEGIN OPENSSH PRIVATE " + "KEY" + "-" * 5,
                    "token sk-" + "ant-api03-" + "abcdefghijklmnopqrstuv",
                    "gh" + "p_" + "a" * 36,
                    "mail someone" + "@" + "example.org now",
                    "lan " + ".".join(["192", "168", "1", "20"]) + " here",
                    "nic " + ":".join(["00", "1a", "2b", "3c", "4d", "5e"])):
            self.assertTrue(self.hits(bad), bad)

    def test_qubes_internal_addresses_and_attribution_are_allowed(self):
        for ok in ("vif 10.137.0.5", "dns 10.139.1.1",
                   "Co-Authored-By: Claude <noreply@anthropic.com>",
                   "plain code line"):
            self.assertEqual(self.hits(ok), [], ok)

    def test_private_denylist_and_repo_allowlist(self):
        self.assertTrue(self.hits("ran in vm-build-zz9", deny=[r"\bvm-[\w-]+-zz9\b"]))
        mail = "x" + "@" + "y.org"
        self.assertEqual(self.hits("upstream " + mail, allow=[r"x@y\.org"]), [])

    def test_hit_report_never_echoes_the_matched_value(self):
        (hit,) = self.hits("key sk-" + "ant-api03-SECRETSECRETSECRET99")
        self.assertNotIn("SECRET", pv.format_hit(hit))


class Redact(unittest.TestCase):
    def test_denylist_lines_carry_optional_replacements(self):
        rules = pv.parse_deny(["\\bvm-[\\w-]+-zz9\\b => the build VM", "\\brelay-zz9\\b"])
        out = pv.redact("ran on vm-uk-build-zz9 via relay-zz9", rules)
        self.assertEqual(out, "ran on the build VM via [private]")
        self.assertEqual(pv.scan_text(out, "f", deny=[r for r, _ in rules]), [])


class Trailers(unittest.TestCase):
    def test_existing_ai_model_trailer_is_kept(self):
        msg = "Fix x\n\nAI-Model: none (human)\n"
        self.assertEqual(pv.add_trailers(msg, None), msg)

    def test_missing_trailer_without_session_is_refused(self):
        with self.assertRaises(pv.ProvenanceError):
            pv.add_trailers("Fix x\n", None)

    def test_session_fills_model_harness_and_session(self):
        info = {"model": "claude-opus-5-5", "options": "fastMode=false",
                "harness": "T3 Code / claudeAgent (Claude Code 2.1.348)", "session": "bb4614ab"}
        out = pv.add_trailers("Fix x\n\nbody\n", info)
        self.assertIn("\n\nAI-Model: claude-opus-5-5 (fastMode=false)\n", out)
        self.assertIn("AI-Harness: T3 Code / claudeAgent (Claude Code 2.1.348)\n", out)
        self.assertTrue(out.endswith("AI-Session: bb4614ab\n"))

    def test_trailers_join_an_existing_trailer_block(self):
        info = {"model": "m", "options": "", "harness": "h", "session": "s"}
        out = pv.add_trailers("Fix\n\nCo-Authored-By: A <noreply@anthropic.com>\n", info)
        self.assertIn("noreply@anthropic.com>\nAI-Model: m\n", out)


def make_db(path):
    db = sqlite3.connect(path)
    db.execute("create table orchestration_v2_projection_runs (run_id, thread_id, ordinal, provider, status, requested_at, completed_at, payload_json)")
    db.execute("create table orchestration_v2_projection_turn_items (turn_item_id, thread_id, run_id, ordinal, type, updated_at, payload_json)")
    db.execute("create table orchestration_v2_projection_threads (thread_id, project_id, title, payload_json)")
    sel = {"instanceId": "codex", "model": "gpt-x", "options": [{"id": "effort", "value": "high"}]}
    db.execute("insert into orchestration_v2_projection_threads values ('T1','P','Parent',?)", ("{}",))
    db.execute("insert into orchestration_v2_projection_runs values ('R1','T1',1,'codex','completed','2026-12-18T01:00:00Z','2026-12-18T01:05:00Z',?)",
               (json.dumps({"modelSelection": sel}),))
    items = [
        ("user_message", {"text": "Please fix the bug"}),
        ("command_execution", {"input": "make test", "output": "ok", "exitCode": 0}),
        ("assistant_message", {"text": "Fixed."}),
        ("dynamic_tool", {"toolName": "delegate_task", "input": {}, "output": json.dumps({"childThreadId": "T2"})}),
    ]
    for i, (t, p) in enumerate(items):
        db.execute("insert into orchestration_v2_projection_turn_items values (?,?,?,?,?,?,?)",
                   (f"I{i}", "T1", "R1", i, t, "2026-12-18T01:0%d:00Z" % i, json.dumps(p)))
    sel2 = {"instanceId": "antigravity", "model": "gemini-y", "options": []}
    db.execute("insert into orchestration_v2_projection_threads values ('T2','P','Child',?)", ("{}",))
    db.execute("insert into orchestration_v2_projection_runs values ('R2','T2',1,'antigravity','completed','2026-12-18T01:02:00Z','2026-12-18T01:03:00Z',?)",
               (json.dumps({"modelSelection": sel2}),))
    db.execute("insert into orchestration_v2_projection_turn_items values ('J0','T2','R2',0,'assistant_message','x',?)",
               (json.dumps({"text": "Child done"}),))
    db.commit()
    db.close()


class ShortId(unittest.TestCase):
    def test_short_id_uses_the_last_uuid_in_a_thread_id(self):
        tid = ("thread:delegated-task:command%3Amcp%3A42660107-07ee-4a0c-81a5-81ef35f2d2ad"
               "%3Adelegate-task%3A6abcdbc8-ef52-4c96-a5f1-cbd3d5588ffc")
        self.assertEqual(pv.short_id(tid), "6abcdbc8")
        self.assertEqual(pv.short_id("bb4614ab-96b9-40d3-b82a-c74fad23fa6b"), "bb4614ab")
        self.assertEqual(pv.short_id("T1"), "T1")


class Export(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db = os.path.join(self.tmp.name, "state.sqlite")
        make_db(self.db)

    def tearDown(self):
        self.tmp.cleanup()

    def test_export_follows_children_and_records_models(self):
        doc = pv.export_thread(self.db, "T1")
        self.assertEqual(doc["threads"][0]["runs"][0]["model"], "gpt-x")
        self.assertEqual(doc["threads"][0]["runs"][0]["options"], "effort=high")
        self.assertEqual([t["thread_id"] for t in doc["threads"]], ["T1", "T2"])
        self.assertEqual(doc["threads"][1]["runs"][0]["model"], "gemini-y")
        kinds = [i["type"] for i in doc["threads"][0]["runs"][0]["items"]]
        self.assertEqual(kinds[:3], ["user_message", "command_execution", "assistant_message"])

    def test_session_info_reads_latest_run(self):
        info = pv.session_info(self.db, "T1", harness_version=lambda p: "9.9")
        self.assertEqual(info["model"], "gpt-x")
        self.assertEqual(info["harness"], "T3 Code / codex (9.9)")
        self.assertEqual(info["session"], "T1"[:8])

    def test_record_lists_every_model_and_the_export_hash(self):
        doc = pv.export_thread(self.db, "T1")
        md = pv.draft_record(doc, "abc123", title="Pilot", deny=pv.parse_deny(["fix => mend"]))
        self.assertIn("Please mend the bug", md)
        md = pv.draft_record(doc, "abc123", title="Pilot")
        for want in ("gpt-x", "gemini-y", "effort=high", "abc123", "Please fix the bug",
                     "1 command run, 0 failed", "## AI errors", "## Human edits"):
            self.assertIn(want, md)


class RecordCommands(unittest.TestCase):
    def test_only_failed_commands_are_listed(self):
        doc = {"format": "f", "root_thread": "T", "threads": [{"thread_id": "T", "title": "x", "runs": [
            {"ordinal": 1, "provider": "p", "model": "m", "options": "", "requested_at": "t", "items": [
                {"type": "command_execution", "input": "ok-cmd", "exitCode": 0},
                {"type": "command_execution", "input": "bad-cmd --flag", "exitCode": 2}]}]}]}
        md = pv.draft_record(doc, "h")
        self.assertIn("2 commands run, 1 failed", md)
        self.assertIn("`bad-cmd --flag` (exit 2)", md)
        self.assertNotIn("ok-cmd", md)


class Pending(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db = os.path.join(self.tmp.name, "state.sqlite")
        make_db(self.db)

    def tearDown(self):
        self.tmp.cleanup()

    def test_sessions_are_read_from_commit_trailers(self):
        log = ("c1\x1f2026-12-18T01:01:00+00:00\x1fAI-Session: T2\n\x1e"
               "c2\x1f2026-12-18T01:04:00+00:00\x1fAI-Model: none (human)\n\x1e"
               "c3\x1f2026-12-18T01:06:00+00:00\x1fAI-Session: T2\n\x1e")
        got = pv.sessions_in_log(log)
        self.assertEqual(list(got), ["T2"])
        self.assertEqual([c["sha"] for c in got["T2"]], ["c1", "c3"])

    def test_a_child_session_resolves_to_its_directing_session(self):
        self.assertEqual(pv.root_of(self.db, "T2"), "T1")
        self.assertEqual(pv.root_of(self.db, "T1"), "T1")
        self.assertEqual(pv.thread_for_short(self.db, "T2"), "T2")

    def test_a_mere_mention_of_a_session_is_not_parenthood(self):
        db = sqlite3.connect(self.db)
        db.execute("insert into orchestration_v2_projection_turn_items values ('M0','T9','R9',0,'dynamic_tool','z',?)",
                   (json.dumps({"toolName": "mcp__t3-code__delegate_task",
                                "input": {"task": "see what T2 did"}, "output": json.dumps({"childThreadId": "T8"})}),))
        # Put the real parent's delegate call after the mention, as in the live database.
        row = db.execute("select * from orchestration_v2_projection_turn_items where turn_item_id='I3'").fetchone()
        db.execute("delete from orchestration_v2_projection_turn_items where turn_item_id='I3'")
        db.execute("insert into orchestration_v2_projection_turn_items values (?,?,?,?,?,?,?)", row)
        db.commit()
        db.close()
        self.assertEqual(pv.root_of(self.db, "T2"), "T1")

    def test_records_list_every_session_they_cover(self):
        md = pv.draft_record(pv.export_thread(self.db, "T1"), "h")
        self.assertIn("Sessions covered: `T1`, `T2`", md)
        rec = Path(self.tmp.name, "sessions")
        rec.mkdir()
        Path(rec, "r.md").write_text(md)
        self.assertEqual(pv.covered_sessions(rec), {"T1", "T2"})

    def test_commits_that_only_add_records_need_no_record(self):
        repo = Path(self.tmp.name, "repo")
        repo.mkdir()
        git = ["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t" + "@" + "t.invalid"]
        subprocess.run(git + ["init", "-q"], check=True)
        for path, sid in (("src.c", "T2"), ("docs/provenance/sessions/r.md", "T1")):
            f = repo / path
            f.parent.mkdir(parents=True, exist_ok=True)
            f.write_text("x\n")
            subprocess.run(git + ["add", path], check=True)
            subprocess.run(git + ["commit", "-q", "-m", f"c\n\nAI-Model: m\nAI-Session: {sid}"], check=True)
        rows = pv.pending(self.db, [str(repo)], os.path.join(self.tmp.name, "none"), "2000-01-01")
        self.assertEqual([r["sessions"] for r in rows], [["T2"]])

    def test_export_can_keep_only_runs_in_a_time_window(self):
        doc = pv.export_thread(self.db, "T1", since="2026-12-18T02:00:00Z")
        self.assertEqual(doc["threads"][0]["runs"], [])
        self.assertEqual(len(doc["threads"]), 1)


class Hook(unittest.TestCase):
    def test_commit_msg_hook_refuses_undeclared_commit(self):
        with tempfile.TemporaryDirectory() as d:
            msg = Path(d, "MSG")
            msg.write_text("Fix x\n")
            env = {k: v for k, v in os.environ.items() if k != "T3CODE_THREAD_ID"}
            env["AI_PROVENANCE_DENYLIST"] = os.path.join(d, "none")
            r = subprocess.run([str(TOOL / "hooks/commit-msg"), str(msg)],
                               env=env, capture_output=True, text=True)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("AI-Model", r.stderr)


if __name__ == "__main__":
    unittest.main()
