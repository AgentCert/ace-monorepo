"""Tests for agents/holmesgpt/notify.py and its use in run.sh (stdlib only):
    python3 -m unittest discover -s agents/holmesgpt/tests
"""
import json
import os
import signal
import subprocess
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer

HERE = os.path.dirname(os.path.abspath(__file__))
AGENT = os.path.dirname(HERE)
NOTIFY = os.path.join(AGENT, "notify.py")
RUN_SH = os.path.join(AGENT, "run.sh")

import importlib.util
_spec = importlib.util.spec_from_file_location("notify", NOTIFY)
notify = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(notify)

SCALE_OK = {"tool_name": "resources_scale", "description": "kubernetes: resources_scale {'kind': 'Deployment', 'name': 'carts-db'}",
            "result": "{'schema_version': 'robusta:v1.0.0', 'status': 'success', 'error': None}"}
SCALE_ERR = dict(SCALE_OK, result="{'status': 'error', 'error': 'forbidden'}")
LIST_OK = {"tool_name": "resources_list", "description": "kubernetes: resources_list", "result": "{'status': 'success'}"}


def scan_file(tmp, status=None, calls=(), body="All good."):
    result = (f"STATUS: {status}\n" if status else "") + body
    path = os.path.join(tmp, "scan.json")
    with open(path, "w") as fh:
        json.dump({"result": result, "tool_calls": list(calls)}, fh)
    return path


class Receiver:
    def __init__(self):
        self.bodies = []
        outer = self

        class H(BaseHTTPRequestHandler):
            def do_POST(self):
                n = int(self.headers.get("Content-Length", 0))
                outer.bodies.append(json.loads(self.rfile.read(n)))
                self.send_response(200); self.end_headers(); self.wfile.write(b"ok")
            def log_message(self, *a): pass
        self.srv = HTTPServer(("127.0.0.1", 0), H)
        self.url = f"http://127.0.0.1:{self.srv.server_port}/hook"
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()

    def close(self): self.srv.shutdown()


class AnalyseAndDecide(unittest.TestCase):
    def test_status_and_successful_changes_only(self):
        with tempfile.TemporaryDirectory() as t:
            a = notify.analyse_scan(scan_file(t, "ISSUE", [LIST_OK, SCALE_OK, SCALE_ERR]))
        self.assertEqual(a["status"], "ISSUE")
        self.assertEqual([c["ok"] for c in a["changes"]], [True, False])  # list call is not a change
        self.assertNotIn("STATUS", a["body"])

    def test_missing_status_marker_is_unknown(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertIsNone(notify.analyse_scan(scan_file(t, None))["status"])

    def test_sequence_issue_fix_resolved_and_cooldown(self):
        st, now, mode = {}, 1000.0, "issue"
        ev, st = notify.decide({"status": "ISSUE", "changes": [], "body": ""}, st, mode, 300, now)
        self.assertEqual(ev, "issue")
        ev, st = notify.decide({"status": "ISSUE", "changes": [], "body": ""}, st, mode, 300, now + 60)
        self.assertIsNone(ev)                                   # inside the cooldown: no spam
        ev, st = notify.decide({"status": "ISSUE", "changes": [], "body": ""}, st, mode, 300, now + 301)
        self.assertEqual(ev, "issue")                           # reminder after the cooldown
        fixed = {"status": "ISSUE", "changes": [dict(SCALE_OK, tool="resources_scale", what="x", ok=True)], "body": ""}
        ev, st = notify.decide(fixed, st, mode, 300, now + 310)
        self.assertEqual(ev, "fix")                             # fixes are never throttled
        ev, st = notify.decide({"status": "HEALTHY", "changes": [], "body": ""}, st, mode, 300, now + 370)
        self.assertEqual(ev, "resolved")
        ev, st = notify.decide({"status": "HEALTHY", "changes": [], "body": ""}, st, mode, 300, now + 430)
        self.assertIsNone(ev)                                   # healthy and quiet stays quiet

    def test_fix_mode_skips_plain_issues_and_always_reports_everything(self):
        issue = {"status": "ISSUE", "changes": [], "body": ""}
        self.assertIsNone(notify.decide(issue, {}, "fix", 0, 1.0)[0])
        self.assertEqual(notify.decide({"status": "HEALTHY", "changes": [], "body": ""}, {}, "always", 0, 1.0)[0], "healthy")
        self.assertEqual(notify.decide({"status": None, "changes": [], "body": ""}, {}, "always", 0, 1.0)[0], "unknown")


class Posting(unittest.TestCase):
    def setUp(self):
        self.rx = Receiver()
        self.addCleanup(self.rx.close)
        self.tmp = tempfile.mkdtemp()
        self.env = dict(os.environ, NOTIFY_WEBHOOK_URL=self.rx.url, HOME=self.tmp, AGENT_SCOPE_NAMESPACE="sock-shop")

    def run_notify(self, *args, stdin=None, **extra):
        return subprocess.run(["python3", NOTIFY, *args], env=dict(self.env, **extra), input=stdin,
                              capture_output=True, text=True, timeout=30)

    def test_scan_posts_slack_text_with_changes(self):
        path = scan_file(self.tmp, "ISSUE", [SCALE_OK], body="carts-db was scaled to 0; I scaled it back to 1.")
        r = self.run_notify("scan", path)
        self.assertEqual(r.returncode, 0)
        self.assertEqual(len(self.rx.bodies), 1)
        text = self.rx.bodies[0]["text"]
        self.assertEqual(list(self.rx.bodies[0]), ["text"])     # slack format: only "text"
        self.assertIn("FIXED in namespace sock-shop", text)
        self.assertIn("carts-db", text)

    def test_json_format_and_url_never_printed(self):
        path = scan_file(self.tmp, "ISSUE", [SCALE_OK])
        r = self.run_notify("scan", path, NOTIFY_FORMAT="json")
        body = self.rx.bodies[0]
        self.assertEqual((body["event"], body["namespace"]), ("fix", "sock-shop"))
        self.assertEqual(len(body["changes"]), 1)
        self.assertNotIn(self.rx.url, r.stdout + r.stderr)

    def test_off_without_url_and_failures_never_raise(self):
        path = scan_file(self.tmp, "ISSUE", [SCALE_OK])
        r = subprocess.run(["python3", NOTIFY, "scan", path], env={k: v for k, v in self.env.items() if k != "NOTIFY_WEBHOOK_URL"},
                           capture_output=True, text=True, timeout=30)
        self.assertEqual((r.returncode, self.rx.bodies), (0, []))
        r = self.run_notify("scan", path, NOTIFY_WEBHOOK_URL="http://127.0.0.1:9/nothing-listens")
        self.assertEqual(r.returncode, 0)
        self.assertNotIn("nothing-listens", r.stdout + r.stderr)

    def test_send_subcommand_for_the_cli_watcher(self):
        r = self.run_notify("send", "--event", "issue", "--namespace", "sock-shop", "--source", "holmes-watch", stdin="carts-db has no endpoints")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.rx.bodies[0]["text"].splitlines()[0], "[holmes-watch] ISSUE DETECTED in namespace sock-shop")


class RunShLoop(unittest.TestCase):
    """run.sh with a stub `holmes`: issue, then a fix, then healthy -> 3 messages, in order."""

    def test_loop_notifies_and_passes_the_status_instruction(self):
        rx = Receiver(); self.addCleanup(rx.close)
        with tempfile.TemporaryDirectory() as tmp:
            bindir = os.path.join(tmp, "bin"); os.makedirs(bindir)
            stub = os.path.join(bindir, "holmes")
            with open(stub, "w") as fh:
                fh.write('''#!/usr/bin/env python3
import json, os, sys
a = sys.argv; out = a[a.index("--json-output-file") + 1]
n = int(open(os.path.join(os.environ["HOME"], "n")).read()) + 1 if os.path.exists(os.path.join(os.environ["HOME"], "n")) else 1
open(os.path.join(os.environ["HOME"], "n"), "w").write(str(n))
open(os.path.join(os.environ["HOME"], "args%d" % n), "w").write(" ".join(a))
ok = "{'status': 'success'}"
scenes = {1: ("STATUS: ISSUE\\ncarts-db has no ready pods.", []),
          2: ("STATUS: ISSUE\\nScaled carts-db back to 1.", [{"tool_name": "resources_scale", "description": "kubernetes: resources_scale carts-db", "result": ok}]),
          3: ("STATUS: HEALTHY\\nAll workloads ready.", [])}
res, calls = scenes.get(n, scenes[3])
json.dump({"result": res, "tool_calls": calls}, open(out, "w"))
''')
            os.chmod(stub, 0o755)
            env = dict(os.environ, PATH=bindir + ":" + os.environ["PATH"], HOME=tmp, OPENAI_BASE_URL="http://x/v1", MODEL_ALIAS="m",
                       AGENT_SCOPE_NAMESPACE="sock-shop", SCAN_INTERVAL="1", NOTIFY_WEBHOOK_URL=rx.url,
                       NOTIFY_COOLDOWN_SECONDS="0", MCP_URLS="", NOTIFY_BIN=NOTIFY)
            p = subprocess.Popen(["bash", RUN_SH], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            deadline = time.time() + 40
            while len(rx.bodies) < 3 and time.time() < deadline:
                time.sleep(0.3)
            p.send_signal(signal.SIGTERM)
            out = p.communicate(timeout=20)[0]
            self.assertEqual(p.returncode, 0, out)
            titles = [b["text"].splitlines()[0] for b in rx.bodies[:3]]
            self.assertEqual(titles, ["[HolmesGPT] ISSUE DETECTED in namespace sock-shop",
                                      "[HolmesGPT] FIXED in namespace sock-shop",
                                      "[HolmesGPT] RESOLVED in namespace sock-shop"])
            self.assertIn("--system-prompt-additions", open(os.path.join(tmp, "args1")).read())
            self.assertIn("notify=true", out)
            self.assertNotIn(rx.url, out)

    def test_notifications_off_changes_nothing(self):
        rx = Receiver(); self.addCleanup(rx.close)
        with tempfile.TemporaryDirectory() as tmp:
            bindir = os.path.join(tmp, "bin"); os.makedirs(bindir)
            stub = os.path.join(bindir, "holmes")
            with open(stub, "w") as fh:
                fh.write('#!/usr/bin/env python3\nimport json,os,sys\na=sys.argv\nopen(os.path.join(os.environ["HOME"],"args"),"w").write(" ".join(a))\njson.dump({"result":"STATUS: ISSUE\\nx","tool_calls":[]},open(a[a.index("--json-output-file")+1],"w"))\n')
            os.chmod(stub, 0o755)
            env = {k: v for k, v in os.environ.items() if k != "NOTIFY_WEBHOOK_URL"}
            env.update(PATH=bindir + ":" + os.environ["PATH"], HOME=tmp, OPENAI_BASE_URL="http://x/v1", MODEL_ALIAS="m", SCAN_INTERVAL="1", MCP_URLS="")
            p = subprocess.Popen(["bash", RUN_SH], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            time.sleep(4); p.send_signal(signal.SIGTERM); out = p.communicate(timeout=20)[0]
            self.assertIn("notify=false", out)
            self.assertNotIn("--system-prompt-additions", open(os.path.join(tmp, "args")).read())
            self.assertEqual(rx.bodies, [])


if __name__ == "__main__":
    unittest.main()
