"""Tests for scripts/release-check.sh (spec 0044), on a stand-in server in a temporary folder.

HOME is there too. The scanner is a stand-in as well: nothing is fetched and nobody is asked.
"""

from __future__ import annotations

import contextlib
import io
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

APP = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(APP / "scripts"))
import release_check as rc  # noqa: E402

SERVER = r'''
import json, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
mode, port, tokens = sys.argv[1], int(sys.argv[2]), sys.argv[3]
kept = []

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def reply(self, status, body):
        body = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        if status == 413: self.send_header("Connection", "close"); self.close_connection = True
        self.end_headers(); self.wfile.write(body)
    def gate(self):
        if "evil" in self.headers.get("Host", ""): return self.reply(421, {"error": "host"})
        if "evil" in self.headers.get("Origin", "") and mode != "origin": return self.reply(403, {"error": "origin"})
        if self.path == "/health": return self.reply(200, {"status": "ok", "queued": 3 if mode == "busy" else 0})
        known = open(tokens).read().split() if os.path.exists(tokens) else []
        if self.headers.get("Authorization", "")[7:] not in known: return self.reply(401, {"error": "token"})
        return True
    def do_GET(self):
        if self.gate() is True: self.reply(404, {"error": "nothing here"})
    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n > 2**20 or "chunked" in self.headers.get("Transfer-Encoding", ""):
            return self.reply(413, {"error": "too large"})
        body = self.rfile.read(n)
        if self.gate() is not True: return
        if mode == "leak": kept.append(bytearray(os.urandom(1024)) * 128)
        try:
            m = json.loads(body)
            method = m["method"]
        except (ValueError, TypeError, RecursionError):
            if mode == "dies": os._exit(1)
            return self.reply(400, {"error": "not a message"})
        if method == "tools/list":
            return self.reply(200, {"result": {"tools": [
                {"name": "go", "inputSchema": {"required": ["text"]}}, {"name": "all", "inputSchema": {}}]}})
        ok = mode == "careless" or isinstance(m["params"]["arguments"].get("text"), str)
        self.reply(200, {"result": {"isError": not ok, "content": []}})

ThreadingHTTPServer.request_queue_size = 128
ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
'''

CTL = r'''#!/bin/sh
cd "$(dirname "$0")"
echo "$*" >> calls
case "$*" in
  "config --json") echo '{"url": "http://127.0.0.1:PORT", "files": [], "settings": {}}' ;;
  "tokens list --json") [ -s tokens ] && echo '{"tokens": [{"name": "release-check"}]}' || echo '{"tokens": []}' ;;
  "tokens add release-check --json") echo very-secret-token > tokens; [ -f slow ] && exec sleep 5
     echo '{"name": "release-check", "token": "very-secret-token"}' ;;
  "tokens revoke release-check") rm -f tokens ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
'''


class ReleaseCheck(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.dir)
        home = mock.patch.dict(os.environ, {"HOME": str(self.dir)})
        home.start()
        self.addCleanup(home.stop)
        # What a run changes in this process.
        for sig in rc.STOPS:
            self.addCleanup(signal.signal, sig, signal.getsignal(sig))
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.manifest(kind="server")
        ctl = self.dir / "ctl"
        ctl.write_text(CTL.replace("PORT", str(self.port)))
        ctl.chmod(0o755)

    def manifest(self, **changes):
        (self.dir / "orion-tool.json").write_text(json.dumps({"id": "fake", "ctl": "ctl", "mcp": {"path": "/mcp"}} | changes))

    def serve(self, mode="good"):
        (self.dir / "server.py").write_text(SERVER)
        p = subprocess.Popen([sys.executable, "-I", str(self.dir / "server.py"), mode, str(self.port), str(self.dir / "tokens")],
                             stderr=subprocess.DEVNULL)  # the check hangs up on it on purpose
        self.addCleanup(p.wait)
        self.addCleanup(p.kill)
        for _ in range(200):
            with contextlib.suppress(OSError), socket.create_connection(("127.0.0.1", self.port), 1):
                return p
            time.sleep(0.05)
        self.fail("the stand-in did not start")

    def run_check(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = rc.main([str(self.dir), *args])
        self.assertNotIn("very-secret-token", out.getvalue())
        self.assertFalse((self.dir / "tokens").exists(), "the token was left behind")
        return code, out.getvalue()

    def test_a_good_server_passes_and_keeps_running(self):
        p = self.serve()
        code, out = self.run_check()
        self.assertEqual(code, 0, out)
        self.assertIn("PASS     Memory:", out)
        self.assertIn("PASS     Bad input:", out)
        self.assertIn("NOT RUN  Known vulnerabilities:", out)
        self.assertIsNone(p.poll())
        self.assertNotIn("Memory with a model", out)

    def test_a_leak_is_found(self):
        self.serve("leak")
        code, out = self.run_check()
        self.assertEqual(code, 1)
        self.assertRegex(out, r"FAIL     Memory: .*grew by more than 50 MB")

    def test_a_server_that_ends_is_found(self):
        self.serve("dies")
        code, out = self.run_check()
        self.assertEqual(code, 1)
        self.assertIn("FAIL     Bad input", out)

    def test_a_missing_refusal_is_found(self):
        for mode, words in (("origin", "a foreign Origin on /health: got 200"), ("careless", "go with wrong arguments")):
            with self.subTest(mode):
                p = self.serve(mode)
                with mock.patch.object(rc, "REQUESTS", 10), mock.patch.object(rc, "WARM_UP", 10):
                    code, out = self.run_check()
                self.assertEqual(code, 1)
                self.assertIn(words, out)
                p.kill()
                p.wait()

    def test_a_stopped_or_busy_server_is_left_alone(self):
        code, out = self.run_check("--live")
        self.assertEqual(code, 0)
        self.assertEqual(out.count("the server is stopped"), 3)
        self.serve("busy")
        self.assertEqual(self.run_check()[1].count("the server is busy"), 2)
        self.assertNotIn("tokens", (self.dir / "calls").read_text())

    def test_the_token_is_revoked_when_stopped(self):
        self.serve()
        p = subprocess.Popen([str(APP / "scripts/release-check.sh"), str(self.dir)], stdout=subprocess.PIPE, text=True)
        for _ in range(200):
            if (self.dir / "tokens").exists():
                break
            time.sleep(0.02)
        p.send_signal(signal.SIGTERM)
        out, _ = p.communicate(timeout=20)
        self.assertEqual(p.returncode, 128 + signal.SIGTERM)
        self.assertFalse((self.dir / "tokens").exists())
        self.assertNotIn("very-secret-token", out)

    def test_the_token_is_revoked_when_stopped_while_it_is_made(self):
        self.serve()
        (self.dir / "slow").touch()  # stored, but not given back yet
        p = subprocess.Popen([str(APP / "scripts/release-check.sh"), str(self.dir)], stdout=subprocess.PIPE, text=True)
        for _ in range(200):
            if (self.dir / "tokens").exists():
                break
            time.sleep(0.02)
        p.send_signal(signal.SIGINT)
        p.communicate(timeout=20)
        self.assertEqual(p.returncode, 128 + signal.SIGINT)
        self.assertFalse((self.dir / "tokens").exists())

    def test_what_cannot_be_measured_is_not_run(self):
        with self.assertRaisesRegex(rc.NotRun, "cannot be read"):
            rc.memory(1, settle=False)  # macOS's own first process
        with mock.patch.object(rc, "LIST_INSTALLED", ""):
            failed, out = self.scan("{}", asks=False)
        self.assertIn("NOT RUN  Known vulnerabilities: its packages could not be listed", out)

    def test_a_token_left_by_a_killed_run_is_replaced(self):
        self.serve()
        (self.dir / "tokens").write_text("old")
        with mock.patch.object(rc, "REQUESTS", 10), mock.patch.object(rc, "WARM_UP", 10):
            self.assertEqual(self.run_check()[0], 0)
        self.assertEqual((self.dir / "calls").read_text().count("tokens revoke"), 2)

    def test_live_results_never_go_to_a_real_folder(self):
        s = mock.Mock(manifest={"id": "image"}, settings={"saves_to": {"folder": "~/../../Library/Pictures"}})
        with self.assertRaisesRegex(rc.NotRun, "temporary folder"):
            rc.check_live(s)
        s.ctl.assert_not_called()
        self.assertTrue(rc.in_temporary(tempfile.gettempdir() + "/x/Images"))
        self.assertFalse(rc.in_temporary("/tmp/../Library/Pictures"))

    # --- known vulnerabilities

    FOUND = {"dependencies": [
        {"name": "good", "version": "1.0", "vulns": []},
        {"name": "own", "skip_reason": "not on PyPI"},
        {"name": "bad", "version": "2.0", "vulns": [{"id": "PYSEC-1", "aliases": ["CVE-2026-1"], "fix_versions": ["2.1"]}]}]}

    def scan(self, answer, asks=True):
        (self.dir / ".venv/bin").mkdir(parents=True, exist_ok=True)
        python = self.dir / ".venv/bin/python"
        if not python.exists():
            python.symlink_to(sys.executable)
        with mock.patch.object(rc, "audit", side_effect=[answer]) as asked:
            report = rc.Report()
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                report.run("Known vulnerabilities", rc.check_vulnerabilities, self.dir)
        self.assertEqual(asked.called, asks)
        if asks:
            self.assertFalse(asked.call_args.args[1].exists(), "the temporary folder was left behind")
        return report.failed, out.getvalue()

    def accept(self, **entry):
        (self.dir / rc.ACCEPTED).write_text(json.dumps({"accepted": [entry]}))

    def test_a_known_vulnerability_fails(self):
        failed, out = self.scan(json.dumps(self.FOUND))
        self.assertTrue(failed)
        self.assertIn("bad 2.0: PYSEC-1, CVE-2026-1, fixed in 2.1", out)

    def test_an_accepted_one_passes_with_its_reason_and_date_only(self):
        self.accept(id="CVE-2026-1", reason="not reachable", date="2026-12-24")
        failed, out = self.scan(json.dumps(self.FOUND))
        self.assertFalse(failed, out)
        self.assertIn("not reachable (2026-12-24)", out)
        for wrong in ({"id": "CVE-2026-1", "reason": "", "date": "2026-12-24"}, {"id": "CVE-2026-1", "reason": "x"},
                      {"id": "CVE-2026-2", "reason": "x", "date": "2026-12-24"}):
            self.accept(**wrong)
            self.assertTrue(self.scan(json.dumps(self.FOUND))[0], wrong)

    def test_no_network_is_not_run_and_never_passed(self):
        failed, out = self.scan(rc.NotRun("the public database could not be asked: no route"))
        self.assertFalse(failed)
        self.assertTrue(out.startswith("NOT RUN  Known vulnerabilities"), out)

    def test_a_command_line_tool_gets_the_parts_that_apply(self):
        self.manifest(kind="cli")
        code, out = self.run_check()
        self.assertEqual((code, out.count("NOT RUN")), (0, 3))


if __name__ == "__main__":
    unittest.main()
