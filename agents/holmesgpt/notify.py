#!/usr/bin/env python3
"""Webhook notifications for the ACE HolmesGPT agent and the CLI watcher.

Standard library only. Never raises into the caller's loop and never prints the
webhook URL (it is read from the environment, not argv, so it also stays out of
`ps`).

Environment
  NOTIFY_WEBHOOK_URL         where to POST; empty = notifications off
  NOTIFY_FORMAT              "slack" (default, {"text": ...}: Slack/Mattermost
                             incoming webhooks) or "json" (structured event)
  NOTIFY_ON                  scan mode only: "issue" (default: issues, fixes and
                             recovery), "fix" (fixes and recovery only) or
                             "always" (every scan)
  NOTIFY_COOLDOWN_SECONDS    scan mode: minimum gap between repeated "issue"
                             messages (default 300). Fixes are never throttled.
  AGENT_SCOPE_NAMESPACE / TARGET_NAMESPACE   namespace shown in the message

Usage
  notify.py scan <scan.json>        decide from one HolmesGPT scan result
  notify.py send --event E --namespace NS --source S [--text-file F]
                                    send one explicit event (text from file or stdin)
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

MUTATING = re.compile(r"scale|create_or_update|delete|patch|rollout|rollback|undo|update|apply|restart|replace", re.I)
READ_PREFIXES = ("list", "get", "describe", "show", "read", "top")
TITLES = {
    "fix": "FIXED",
    "issue": "ISSUE DETECTED",
    "resolved": "RESOLVED",
    "healthy": "HEALTHY",
    "unknown": "SCAN COMPLETE",
}
MAX_TEXT = 3000


def _state_path() -> str:
    return os.path.join(os.environ.get("HOME", "/tmp"), "results", ".notify_state.json")


def _load_state() -> dict:
    try:
        with open(_state_path(), encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, ValueError):
        return {}


def _save_state(state: dict) -> None:
    try:
        os.makedirs(os.path.dirname(_state_path()), exist_ok=True)
        with open(_state_path(), "w", encoding="utf-8") as fh:
            json.dump(state, fh)
    except OSError:
        pass


def analyse_scan(path: str) -> dict:
    """Status (HEALTHY/ISSUE/None), successful changes, and the report text of one scan."""
    with open(path, encoding="utf-8") as fh:
        data = json.load(fh)
    result = data.get("result") or ""
    m = re.search(r"^\s*STATUS:\s*(HEALTHY|ISSUE)\b", result, re.I | re.M)
    status = m.group(1).upper() if m else None
    body = re.sub(r"^\s*STATUS:\s*(HEALTHY|ISSUE)\b[^\n]*\n?", "", result, count=1, flags=re.I | re.M).strip()
    changes = []
    for call in data.get("tool_calls") or []:
        name = str(call.get("tool_name") or "")
        if not MUTATING.search(name) or name.lower().startswith(READ_PREFIXES):
            continue
        res = str(call.get("result") or "")
        ok = bool(re.search(r"""['"]status['"]\s*:\s*['"]success['"]""", res))
        changes.append({"tool": name, "what": str(call.get("description") or "")[:240], "ok": ok})
    return {"status": status, "body": body, "changes": changes}


def decide(analysis: dict, state: dict, mode: str, cooldown: float, now: float):
    """-> (event or None to stay quiet, new_state)."""
    fixed = [c for c in analysis["changes"] if c["ok"]]
    if fixed:
        event = "fix"
    elif analysis["status"] == "ISSUE":
        event = "issue"
    elif analysis["status"] == "HEALTHY":
        event = "healthy"
    else:
        event = "unknown"

    prev = state.get("last_event")
    new_state = dict(state, last_event="healthy" if event in ("healthy", "resolved") else event)
    send: str | None = None
    if event == "fix":
        send = "fix"
    elif event == "issue":
        if mode in ("issue", "always") and now - float(state.get("last_issue_sent", 0)) >= cooldown:
            send = "issue"
            new_state["last_issue_sent"] = now
    elif event == "healthy":
        if prev in ("issue", "fix") and mode in ("issue", "fix", "always"):
            send = "resolved"
        elif mode == "always":
            send = "healthy"
    elif mode == "always":
        send = "unknown"
    return send, new_state


def build_text(event: str, source: str, namespace: str, body: str, changes: list) -> str:
    head = f"[{source}] {TITLES.get(event, event.upper())}" + (f" in namespace {namespace}" if namespace else "")
    lines = [head]
    done = [c for c in changes if c.get("ok")]
    if done:
        lines.append("Changes made:")
        lines += [f"  - {c['what'] or c['tool']}" for c in done[:6]]
    if body:
        lines.append(re.sub(r"\n{3,}", "\n\n", body)[:1500].rstrip())
    return "\n".join(lines)[:MAX_TEXT]


def post(text: str, event: str, source: str, namespace: str, changes: list) -> bool:
    url = os.environ.get("NOTIFY_WEBHOOK_URL", "").strip()
    if not url:
        return False
    if os.environ.get("NOTIFY_FORMAT", "slack").lower() == "json":
        payload = {
            "event": event, "source": source, "namespace": namespace, "text": text,
            "changes": [c for c in changes if c.get("ok")],
            "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        }
    else:
        payload = {"text": text}
    req = urllib.request.Request(
        url, data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"}, method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:  # noqa: S310 - operator-supplied URL
            print(f"[notify] {event}: sent (HTTP {resp.status})", flush=True)
        return True
    except urllib.error.HTTPError as exc:
        print(f"[notify] {event}: webhook returned HTTP {exc.code}", file=sys.stderr, flush=True)
    except Exception as exc:  # noqa: BLE001 - never leak the URL via the message
        print(f"[notify] {event}: failed ({type(exc).__name__})", file=sys.stderr, flush=True)
    return False


def cmd_scan(args: argparse.Namespace) -> int:
    if not os.environ.get("NOTIFY_WEBHOOK_URL", "").strip():
        return 0
    ns = os.environ.get("AGENT_SCOPE_NAMESPACE") or os.environ.get("TARGET_NAMESPACE") or ""
    mode = os.environ.get("NOTIFY_ON", "issue").lower()
    try:
        cooldown = float(os.environ.get("NOTIFY_COOLDOWN_SECONDS", "300") or "300")
    except ValueError:
        cooldown = 300.0
    try:
        analysis = analyse_scan(args.scan_json)
    except (OSError, ValueError) as exc:
        print(f"[notify] cannot read scan result ({type(exc).__name__})", file=sys.stderr, flush=True)
        return 0
    event, new_state = decide(analysis, _load_state(), mode, cooldown, time.time())
    if event:
        text = build_text(event, "HolmesGPT", ns, analysis["body"], analysis["changes"])
        post(text, event, "HolmesGPT", ns, analysis["changes"])
    _save_state(new_state)
    return 0


def cmd_send(args: argparse.Namespace) -> int:
    text = open(args.text_file, encoding="utf-8").read() if args.text_file else sys.stdin.read()
    post(build_text(args.event, args.source, args.namespace, text.strip(), []), args.event,
         args.source, args.namespace, [])
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sc = sub.add_parser("scan")
    sc.add_argument("scan_json")
    sc.set_defaults(fn=cmd_scan)
    sd = sub.add_parser("send")
    sd.add_argument("--event", required=True, choices=sorted(TITLES))
    sd.add_argument("--namespace", default="")
    sd.add_argument("--source", default="HolmesGPT")
    sd.add_argument("--text-file")
    sd.set_defaults(fn=cmd_send)
    args = ap.parse_args(argv)
    return args.fn(args)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as exc:  # noqa: BLE001 - a notification problem must never stop the agent
        print(f"[notify] error ({type(exc).__name__})", file=sys.stderr)
        sys.exit(0)
