#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""AI provenance helpers: privacy scan, commit trailers and T3 Code session export.

Subcommands:
  scan FILE...            scan files; exit 1 on any finding
  scan --staged           scan lines added in the git index
  scan --message FILE     scan a commit message
  trailers FILE           add AI-Model/AI-Harness/AI-Session trailers (commit-msg hook)
  export THREAD_ID        write the full private session export and print its sha256
  record EXPORT.json      print a draft public session record (markdown)
  pending --repo R --records DIR   list directing sessions with commits but no record

Private inputs that never enter a repository:
  AI_PROVENANCE_DENYLIST  regex per line of setup-specific names
                          (default ~/.config/ai-provenance/denylist.txt)
  AI_PROVENANCE_STORE     where full exports are kept (default ~/provenance-private)
  T3CODE_STATE_DB         T3 Code state database (default ~/.t3/userdata/statev2.sqlite)
"""
import argparse
import hashlib
import json
import os
import re
import sqlite3
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path


class ProvenanceError(Exception):
    pass


# Generic findings. Matched text is never printed, only the rule name and place.
RULES = [
    ("private-key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("api-token", re.compile(r"\b(sk-ant-[\w-]{10,}|sk-[A-Za-z0-9]{20,}|gh[pousr]_[A-Za-z0-9]{30,}"
                             r"|github_pat_\w{20,}|AKIA[0-9A-Z]{16}|xox[abpr]-[\w-]{10,}|AIza[\w-]{30,})")),
    ("email", re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b")),
    ("lan-address", re.compile(r"\b(192\.168\.\d{1,3}\.\d{1,3}|172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}"
                               r"|10\.(?!13[789]\.)\d{1,3}\.\d{1,3}\.\d{1,3})\b")),
    ("mac-address", re.compile(r"\b([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}\b")),
]
# Always fine: Qubes-internal ranges are excluded above; these are public attribution.
DEFAULT_ALLOW = [re.compile(r"noreply@anthropic\.com"), re.compile(r"noreply@github\.com")]


def _lines(path):
    try:
        return [l.strip() for l in Path(path).read_text().splitlines()
                if l.strip() and not l.lstrip().startswith("#")]
    except FileNotFoundError:
        return []


def parse_deny(lines):
    """Denylist lines are 'regex' or 'regex => readable replacement'."""
    out = []
    for line in lines:
        rx, _, rep = line.partition(" => ")
        out.append((re.compile(rx.strip(), re.IGNORECASE), rep.strip() or "[private]"))
    return out


def deny_rules():
    return parse_deny(_lines(os.environ.get(
        "AI_PROVENANCE_DENYLIST", str(Path.home() / ".config/ai-provenance/denylist.txt"))))


def redact(text, rules):
    for rx, rep in rules:
        text = rx.sub(rep, text)
    return text


def load_patterns(repo=None):
    deny = [rx for rx, _ in deny_rules()]
    allow = []
    if repo:
        allow += [re.compile(p) for p in _lines(Path(repo) / ".provenance-allow")]
    return deny, allow


def scan_text(text, where, deny=(), allow=()):
    hits, allow = [], list(allow) + DEFAULT_ALLOW
    for n, line in enumerate(text.splitlines(), 1):
        rules = [("private-name", d) for d in deny] + RULES
        for name, rx in rules:
            for m in rx.finditer(line):
                if any(a.search(m.group(0)) for a in allow):
                    continue
                hits.append({"where": where, "line": n, "rule": name, "len": len(m.group(0))})
    return hits


def format_hit(hit):
    return f"{hit['where']}:{hit['line']}: {hit['rule']} ({hit['len']} chars, value not shown)"


def staged_added_lines(repo):
    out = subprocess.run(["git", "-C", repo, "diff", "--cached", "--unified=0", "--no-color",
                          "--diff-filter=ACMR"], capture_output=True, text=True, check=True).stdout
    files, cur, num = {}, None, 0
    for line in out.splitlines():
        if line.startswith("+++ "):
            cur = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("@@") and cur:
            num = int(re.search(r"\+(\d+)", line).group(1)) - 1
        elif line.startswith("+") and cur:
            num += 1
            files.setdefault(cur, []).append((num, line[1:]))
    return files


# ---- commit trailers -------------------------------------------------------

TRAILER_RX = re.compile(r"^[A-Za-z][\w-]*: .+$")


def add_trailers(message, info):
    """Return the message with AI trailers; refuse when the author is undeclared."""
    if re.search(r"(?m)^AI-Model: \S", message):
        return message
    if not info:
        raise ProvenanceError(
            "commit has no AI-Model trailer and no T3 Code session was found.\n"
            "Add a trailer line, e.g. 'AI-Model: none (human)' or 'AI-Model: <model id>'.")
    model = info["model"] + (f" ({info['options']})" if info.get("options") else "")
    block = [f"AI-Model: {model}", f"AI-Harness: {info['harness']}", f"AI-Session: {info['session']}"]
    body = message.rstrip("\n")
    last_para = body.split("\n\n")[-1].splitlines()
    joins = "\n\n" in body and last_para and all(TRAILER_RX.match(l) for l in last_para)
    return body + ("\n" if joins else "\n\n") + "\n".join(block) + "\n"


def _options(sel):
    return ", ".join(f"{o.get('id')}={str(o.get('value')).lower() if isinstance(o.get('value'), bool) else o.get('value')}"
                     for o in sel.get("options") or [])


HARNESS_CMDS = {"claudeAgent": ("Claude Code", ["claude", "--version"]),
                "codex": ("Codex", ["codex", "--version"])}


def harness_version(provider):
    name, cmd = HARNESS_CMDS.get(provider, (None, None))
    if provider == "antigravity":
        base = Path.home() / ".t3/tools/antigravity-acp"
        vers = sorted(p.name for p in base.iterdir()) if base.is_dir() else []
        return f"Antigravity ACP {vers[-1]}" if vers else None
    if not cmd:
        return None
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=5).stdout.strip()
        return f"{name} {out.split()[0]}" if out else None
    except (OSError, subprocess.SubprocessError):
        return None


UUID_RX = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")


def short_id(thread_id):
    """First 8 hex digits of the last UUID in a T3 thread id (delegated ids nest several)."""
    found = UUID_RX.findall(thread_id or "")
    return found[-1][:8] if found else (thread_id or "")[:8]


def default_db():
    return os.environ.get("T3CODE_STATE_DB", str(Path.home() / ".t3/userdata/statev2.sqlite"))


def _connect(db):
    return sqlite3.connect(f"file:{db}?mode=ro", uri=True)


def session_info(db, thread_id, harness_version=harness_version):
    with _connect(db) as c:
        row = c.execute("select provider, payload_json from orchestration_v2_projection_runs "
                        "where thread_id=? order by ordinal desc limit 1", (thread_id,)).fetchone()
    if not row:
        return None
    sel = json.loads(row[1]).get("modelSelection") or {}
    provider = sel.get("instanceId") or row[0]
    ver = harness_version(provider)
    return {"model": sel.get("model", "unknown"), "options": _options(sel),
            "harness": f"T3 Code / {provider}" + (f" ({ver})" if ver else ""),
            "session": short_id(thread_id)}


# ---- export ------------------------------------------------------------------

KEEP = {"user_message": ("text",), "assistant_message": ("text",), "reasoning": ("text",),
        "command_execution": ("input", "output", "exitCode"), "file_change": ("fileName", "diffStr"),
        "dynamic_tool": ("toolName", "input", "output"), "subagent": ("title", "driver", "childThreadId", "prompt", "result"),
        "todo_list": None, "handoff": None, "notification": None}
CHILD_RX = re.compile(r'"?childThreadId"?\s*:\s*"([^"]+)"')


def _thread(c, tid, seen, since=None, until=None):
    title = c.execute("select title from orchestration_v2_projection_threads where thread_id=?", (tid,)).fetchone()
    t = {"thread_id": tid, "title": title[0] if title else None, "runs": []}
    children = []
    for run_id, ordinal, provider, status, req, done, pj in c.execute(
            "select run_id, ordinal, provider, status, requested_at, completed_at, payload_json "
            "from orchestration_v2_projection_runs where thread_id=? order by ordinal", (tid,)).fetchall():
        if (since and (req or "") < since) or (until and (req or "") > until):
            continue
        sel = json.loads(pj).get("modelSelection") or {}
        run = {"ordinal": ordinal, "provider": sel.get("instanceId") or provider, "model": sel.get("model"),
               "options": _options(sel), "status": status, "requested_at": req, "completed_at": done, "items": []}
        for typ, ipj in c.execute("select type, payload_json from orchestration_v2_projection_turn_items "
                                  "where run_id=? order by updated_at, ordinal", (run_id,)).fetchall():
            if typ not in KEEP:
                continue
            p = json.loads(ipj)
            fields = KEEP[typ]
            item = {"type": typ, **({k: p.get(k) for k in fields if k in p} if fields else {})}
            run["items"].append(item)
            for m in CHILD_RX.finditer(ipj.replace('\\"', '"')):
                if m.group(1) not in seen:
                    seen.add(m.group(1))
                    children.append(m.group(1))
        t["runs"].append(run)
    return t, children


def export_thread(db, thread_id, since=None, until=None):
    """Export a session and the sessions it started; optionally only runs requested in [since, until]."""
    seen, out, queue = {thread_id}, [], [thread_id]
    with _connect(db) as c:
        while queue:
            t, kids = _thread(c, queue.pop(0), seen, since, until)
            out.append(t)
            queue.extend(kids)
    return {"format": "ai-provenance-export/1", "root_thread": thread_id, "since": since, "until": until,
            "exported_at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "threads": out}


def canonical(doc):
    return json.dumps(doc, sort_keys=True, ensure_ascii=False, indent=1).encode()


# ---- sessions that still need a record ------------------------------------

LOG_FORMAT = "%H%x1f%cI%x1f%(trailers:key=AI-Session)%x1e"


def sessions_in_log(log):
    """Map AI-Session short id -> commits, from `git log --format=LOG_FORMAT` output."""
    out = {}
    for rec in log.split("\x1e"):
        parts = rec.strip("\n").split("\x1f")
        if len(parts) < 3:
            continue
        m = re.search(r"AI-Session: (\S+)", parts[2])
        if m:
            out.setdefault(m.group(1), []).append({"sha": parts[0], "date": parts[1]})
    return out


def thread_for_short(db, short):
    with _connect(db) as c:
        for (tid,) in c.execute("select thread_id from orchestration_v2_projection_threads"):
            if short_id(tid) == short:
                return tid
    return None


def _parent(c, tid):
    try:
        row = c.execute("select thread_id from orchestration_v2_projection_subagents "
                        "where child_thread_id=? limit 1", (tid,)).fetchone()
        if row:
            return row[0]
    except sqlite3.OperationalError:
        pass
    # Only the call that created the session counts: a delegate_task output or a sub-agent item
    # naming it as childThreadId. A session merely mentioned in a prompt is not a child.
    for parent, typ, pj in c.execute(
            "select thread_id, type, payload_json from orchestration_v2_projection_turn_items "
            "where thread_id<>? and type in ('dynamic_tool','subagent') and instr(payload_json, ?) > 0",
            (tid, tid)):
        p = json.loads(pj)
        if typ == "subagent" and p.get("childThreadId") == tid:
            return parent
        if typ == "dynamic_tool" and str(p.get("toolName", "")).endswith("delegate_task"):
            out = p.get("output")
            text = out if isinstance(out, str) else json.dumps(out)
            if tid in CHILD_RX.findall(text.replace('\\"', '"')):
                return parent
    return None


def root_of(db, thread_id):
    """The directing session: follow delegated and sub-agent sessions up to the top."""
    seen = {thread_id}
    with _connect(db) as c:
        while True:
            parent = _parent(c, thread_id)
            if not parent or parent in seen:
                return thread_id
            seen.add(parent)
            thread_id = parent


def covered_sessions(records_dir):
    ids = set()
    for f in Path(records_dir).glob("*.md"):
        for line in f.read_text(errors="replace").splitlines():
            if line.startswith("Sessions covered:"):
                ids.update(re.findall(r"`([^`]+)`", line))
    return ids


def _records_only(repo, sha):
    """A commit that only adds or edits provenance records does not itself need a record."""
    files = subprocess.run(["git", "-C", repo, "show", "--name-only", "--format=", sha],
                           capture_output=True, text=True, check=True).stdout.split()
    return bool(files) and all(f.startswith("docs/provenance/") for f in files)


def pending(db, repos, records_dir, since):
    covered = covered_sessions(records_dir) if Path(records_dir).is_dir() else set()
    if re.fullmatch(r"\d{4}-\d{2}-\d{2}", since):
        since += "T00:00:00"  # git reads a bare date as that day at the current time of day
    roots = {}
    for repo in repos:
        log = subprocess.run(["git", "-C", repo, "log", "--all", f"--since={since}", f"--format={LOG_FORMAT}"],
                             capture_output=True, text=True, check=True).stdout
        for short, commits in sessions_in_log(log).items():
            commits = [c for c in commits if not _records_only(repo, c["sha"])]
            if short in covered or not commits:
                continue
            tid = thread_for_short(db, short)
            root = root_of(db, tid) if tid else None
            key = short_id(root) if root else short
            r = roots.setdefault(key, {"root_session": key, "root_thread": root, "sessions": set(), "commits": []})
            r["sessions"].add(short)
            r["commits"] += [dict(c, repo=Path(repo).name) for c in commits]
    out = []
    for r in roots.values():
        dates = sorted(c["date"] for c in r["commits"])
        out.append({**r, "sessions": sorted(r["sessions"]), "first": dates[0], "last": dates[-1]})
    return sorted(out, key=lambda r: r["first"])


# ---- public record draft ----------------------------------------------------------

def _clip(s, n=600):
    s = (s or "").strip()
    return s if len(s) <= n else s[:n].rstrip() + " [...]"


def draft_record(doc, sha, title="Session", deny=()):
    return redact(_draft(doc, sha, title), deny)


def _draft(doc, sha, title):
    models, lines = {}, []
    for t in doc["threads"]:
        for r in t["runs"]:
            key = (r["provider"], r["model"], r["options"])
            models.setdefault(key, set()).add(t["title"] or short_id(t["thread_id"]))
    lines += [f"# {title}", "",
              "Status: DRAFT. Generated from the T3 Code session export, then scrubbed and edited.",
              "", "## Models and tools", "", "| Provider | Model | Settings | Used in |", "|---|---|---|---|"]
    for (prov, model, opts), where in sorted(models.items(), key=lambda kv: str(kv[0])):
        lines.append(f"| {prov} | {model} | {opts or '-'} | {', '.join(sorted(where))} |")
    lines += ["", f"Full private export: sha256 `{sha}` (format {doc['format']}, root session "
              f"`{short_id(doc['root_thread'])}`). Available on request.", "",
              "Sessions covered: " + ", ".join(f"`{short_id(t['thread_id'])}`" for t in doc["threads"]), "",
              "## Prompts and outputs", ""]
    for t in doc["threads"]:
        lines.append(f"### {t['title'] or short_id(t['thread_id'])}")
        lines.append("")
        for r in t["runs"]:
            lines.append(f"**Run {r['ordinal']}** ({r['model']}, {r['requested_at'] or '?'})")
            lines.append("")
            cmds = [i for i in r["items"] if i["type"] == "command_execution"]
            failed = [i for i in cmds if i.get("exitCode") not in (0, None)]
            for i in r["items"]:
                if i["type"] == "user_message":
                    lines += ["Prompt:", "", "> " + _clip(i.get("text")).replace("\n", "\n> "), ""]
                elif i["type"] == "assistant_message" and i.get("text"):
                    lines += ["Output:", "", "> " + _clip(i.get("text")).replace("\n", "\n> "), ""]
                elif i["type"] == "file_change":
                    lines.append(f"- changed `{i.get('fileName')}`")
            if cmds:
                n = len(cmds)
                lines += ["", f"{n} command{'s' if n != 1 else ''} run, {len(failed)} failed"
                          + (":" if failed else ".")]
                for i in failed:
                    cmd = _clip((i.get("input") or "").splitlines()[0] if i.get("input") else "", 120)
                    lines.append(f"- `{cmd}` (exit {i.get('exitCode')})")
            lines.append("")
    lines += ["## Reviews", "", "TODO: reviewer model, verdict, findings and what was changed.", "",
              "## Tests actually run", "", "TODO: command and observed result for each check.", "",
              "## AI errors", "", "TODO: each mistake an AI made in this session, how it was caught, "
              "and the fixing commit. Also add it to AI-ERRORS.md. Write 'None found' only after checking.", "",
              "## Human edits", "", "TODO: what the owner changed, rejected or decided.", ""]
    return "\n".join(lines)


# ---- CLI ---------------------------------------------------------------------

def _repo_root():
    r = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    return r.stdout.strip() or None


def cmd_scan(a):
    repo = _repo_root()
    deny, allow = load_patterns(repo)
    hits = []
    if a.staged:
        for f, rows in staged_added_lines(repo or ".").items():
            for n, line in rows:
                hits += [dict(h, line=n) for h in scan_text(line, f, deny, allow)]
    if a.message:
        text = "\n".join(l for l in Path(a.message).read_text().splitlines() if not l.startswith("#"))
        hits += scan_text(text, "commit message", deny, allow)
    for f in a.files:
        hits += scan_text(Path(f).read_text(errors="replace"), f, deny, allow)
    for h in hits:
        print(format_hit(h), file=sys.stderr)
    if hits:
        print(f"privacy scan: {len(hits)} finding(s). Remove them, or add a reviewed pattern to "
              ".provenance-allow (public) if it is meant to be there.", file=sys.stderr)
    return 1 if hits else 0


def cmd_trailers(a):
    p = Path(a.file)
    tid = os.environ.get("T3CODE_THREAD_ID")
    info = session_info(default_db(), tid) if tid and Path(default_db()).exists() else None
    try:
        p.write_text(add_trailers(p.read_text(), info))
    except ProvenanceError as e:
        print(f"commit refused: {e}", file=sys.stderr)
        return 1
    return 0


def cmd_pending(a):
    rows = pending(default_db(), a.repo, a.records, a.since)
    for r in rows:
        r["commits"] = len(r["commits"])
        print(json.dumps(r))
    return 0


def cmd_export(a):
    doc = export_thread(default_db(), a.thread, since=a.since, until=a.until)
    data = canonical(doc)
    sha = hashlib.sha256(data).hexdigest()
    store = Path(os.environ.get("AI_PROVENANCE_STORE", str(Path.home() / "provenance-private"))) / a.project
    store.mkdir(parents=True, exist_ok=True, mode=0o700)
    out = store / f"{doc['exported_at'][:10]}-{short_id(a.thread)}.json"
    out.write_bytes(data)
    out.chmod(0o600)
    print(f"{sha}  {out}")
    return 0


def cmd_record(a):
    data = Path(a.export).read_bytes()
    print(draft_record(json.loads(data), hashlib.sha256(data).hexdigest(), title=a.title, deny=deny_rules()))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("scan"); s.add_argument("files", nargs="*")
    s.add_argument("--staged", action="store_true"); s.add_argument("--message")
    s.set_defaults(fn=cmd_scan)
    t = sub.add_parser("trailers"); t.add_argument("file"); t.set_defaults(fn=cmd_trailers)
    e = sub.add_parser("export"); e.add_argument("thread"); e.add_argument("--project", default="misc")
    e.add_argument("--since"); e.add_argument("--until")
    e.set_defaults(fn=cmd_export)
    pd = sub.add_parser("pending", help="list directing sessions with commits but no record")
    pd.add_argument("--repo", action="append", required=True); pd.add_argument("--records", required=True)
    pd.add_argument("--since", default="2026-12-18"); pd.set_defaults(fn=cmd_pending)
    r = sub.add_parser("record"); r.add_argument("export"); r.add_argument("--title", default="Session")
    r.set_defaults(fn=cmd_record)
    a = ap.parse_args(argv)
    return a.fn(a)


if __name__ == "__main__":
    sys.exit(main())
