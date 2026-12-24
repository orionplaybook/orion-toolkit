"""One check of memory and security before a release (spec 0044).

Usage: scripts/release-check.sh FOLDER [--live] [--config FILE]
       scripts/release-check.sh --app

Prints PASS, FAIL or NOT RUN per check, and exits 1 if one failed, 2 on wrong usage. It works on the
running server and never starts or stops it. It makes one token of its own and revokes it at the end.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import contextlib
import ctypes
import datetime
import http.client
import json
import os
import re
import select
import shutil
import signal

import ssl
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path
from urllib.parse import urlsplit

APP = Path(__file__).resolve().parent.parent
TOKEN_NAME = "release-check"
WARM_UP, REQUESTS, MAX_GROWTH_MB = 200, 1000, 50
JOBS, MAX_KEPT = 20, 0.10
PIP_AUDIT = "2.10.1"
ACCEPTED = "accepted-vulnerabilities.json"
MB = 2**20

# What --live sends, by tool id: a small real job, how to unload the model, and enough jobs at once to
# overfill its queue. A tool without an entry has "not run" there.
LIVE = {
    "voice": {"path": "/v1/audio/speech", "body": {"model": "kokoro", "input": "This is a short sentence for a test.",
                                                 "voice": "default", "response_format": "wav"},
              "unload": ["models", "unload", "kokoro"], "burst": 40},
    "image": {"path": "/v1/images/generations", "body": {"prompt": "A red apple on a white table.", "size": "512x512",
                                                       "response_format": "b64_json"},
              "unload": ["unload"], "burst": 16},
}


class NotRun(Exception):
    pass


class Failed(Exception):
    pass


# --- memory of a process ------------------------------------------------------------------------

def footprint(pid: int) -> int:
    """Bytes a process takes, as Activity Monitor counts them: with GPU memory, which ps leaves out."""
    buffer = (ctypes.c_uint64 * 64)()
    if ctypes.CDLL("/usr/lib/libproc.dylib").proc_pid_rusage(pid, 2, ctypes.byref(buffer)) != 0:
        return 0  # ended since it was listed
    return buffer[2 + 7]  # after a 16-byte id: the eighth figure, ri_phys_footprint


def family(pid: int) -> list[int]:
    out = subprocess.run(["/bin/ps", "-axo", "pid=,ppid="], capture_output=True, text=True).stdout
    children: dict[int, list[int]] = {}
    for line in out.splitlines():
        p, parent = map(int, line.split())
        children.setdefault(parent, []).append(p)
    found = [pid]
    for p in found:
        found += children.get(p, [])
    return found


def memory(pid: int, settle: bool = True) -> int:
    """Of the process and its children. Settled: the lowest of a few readings, without passing peaks."""
    readings = []
    for i in range(5 if settle else 1):
        if i:
            time.sleep(0.4)
        if not footprint(pid):
            raise NotRun("the memory of its process cannot be read, or it ended")
        readings.append(sum(footprint(p) for p in family(pid)))
    return min(readings)


class Highest:
    """The most a process and its children take while a block runs."""

    def __init__(self, pid: int):
        self.pid, self.value, self.done = pid, 0, threading.Event()
        self.thread = threading.Thread(target=self.watch, daemon=True)

    def watch(self) -> None:
        while not self.done.wait(0.2):
            with contextlib.suppress(NotRun):
                self.value = max(self.value, memory(self.pid, settle=False))

    def __enter__(self) -> Highest:
        self.thread.start()
        return self

    def __exit__(self, *_exc) -> None:
        self.done.set()
        self.thread.join()


def mb(n: float) -> str:
    return f"{n / MB:,.0f} MB"


# --- the server ---------------------------------------------------------------------------------

class Server:
    def __init__(self, folder: Path, config: str | None):
        self.folder = folder
        self.manifest = json.loads((folder / "orion-tool.json").read_text())
        self.config = ["--config", str(Path(config).resolve())] if config else []
        self.token = ""
        self.token_asked = False  # from here on there may be one to revoke
        if self.manifest["kind"] != "server":
            return
        self.settings = self.ctl_json("config")
        self.url = urlsplit(self.settings["url"])
        self.mcp = self.manifest.get("mcp", {}).get("path", "/mcp")
        self.port = self.url.port or (443 if self.url.scheme == "https" else 80)
        self.pid = self.listener()

    def ctl(self, *args: str, timeout: float = 60) -> str:
        r = subprocess.run([str(self.folder / self.manifest["ctl"]), *args, *self.config], capture_output=True,
                           text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        if r.returncode:
            raise Failed(f"{self.manifest['ctl']} {' '.join(args)}: {(r.stderr or r.stdout).strip()[:300]}")
        return r.stdout

    def ctl_json(self, *args: str) -> dict:
        return json.loads(self.ctl(*args, "--json"))

    def listener(self) -> int | None:
        out = subprocess.run(["/usr/sbin/lsof", "-nP", "-t", f"-iTCP:{self.port}", "-sTCP:LISTEN"],
                             capture_output=True, text=True).stdout.split()
        return int(out[0]) if out else None

    def connect(self, timeout: float = 30) -> http.client.HTTPConnection:
        if self.url.scheme == "https":  # this Mac, perhaps with a certificate of its own
            return http.client.HTTPSConnection(self.url.hostname, self.port, timeout=timeout,
                                               context=ssl._create_unverified_context())
        return http.client.HTTPConnection(self.url.hostname, self.port, timeout=timeout)

    def ask(self, method: str, path: str, body: bytes | None = None, token: str | None = "own", timeout: float = 30,
            connection: http.client.HTTPConnection | None = None, **headers: str) -> tuple[int, bytes]:
        h = {"Accept": "application/json, text/event-stream", "Content-Type": "application/json"}
        if token:
            h["Authorization"] = f"Bearer {self.token if token == 'own' else token}"
        c = connection or self.connect(timeout)
        try:
            c.request(method, path, body, h | headers)
            r = c.getresponse()
            return r.status, r.read()
        finally:
            if connection is None:
                c.close()

    def rpc(self, method: str, params: object = None, **kw) -> tuple[int, bytes]:
        message = {"jsonrpc": "2.0", "id": 1, "method": method} | ({} if params is None else {"params": params})
        return self.ask("POST", self.mcp, json.dumps(message).encode(), **kw)

    def make_token(self) -> None:
        self.revoke()  # one left by a run that was killed
        self.token_asked = True
        self.token = self.ctl_json("tokens", "add", TOKEN_NAME)["token"]

    def revoke(self) -> None:
        if any(t["name"] == TOKEN_NAME for t in self.ctl_json("tokens", "list")["tokens"]):
            self.ctl("tokens", "revoke", TOKEN_NAME)


# --- the checks ---------------------------------------------------------------------------------

def check_memory(s: Server) -> str:
    c = s.connect()

    def light(n: int) -> None:
        for i in range(n):
            if i % 2:
                status, body = s.ask("GET", "/health", connection=c)
            else:
                status, body = s.rpc("tools/list", connection=c)
            if status != 200:
                raise Failed(f"a light request got {status}: {body[:200]!r}")
    light(WARM_UP)
    before = memory(s.pid)
    light(REQUESTS)
    after = memory(s.pid)
    c.close()
    text = f"{mb(before)}, then {mb(after)} after {REQUESTS:,} light requests"
    if after - before > MAX_GROWTH_MB * MB:
        raise Failed(f"{text}: grew by more than {MAX_GROWTH_MB} MB")
    return text


def check_bad_input(s: Server) -> str:
    tries = 0

    def refused(what: str, answer: tuple[int, bytes], *statuses: int) -> None:
        nonlocal tries
        tries += 1
        status, body = answer
        if status not in statuses:
            raise Failed(f"{what}: got {status}, expected {' or '.join(map(str, statuses))}")
        if not body.strip() or b"Traceback" in body:
            raise Failed(f"{what}: refused without a clear message")

    refused("no token", s.rpc("tools/list", token=None), 401)
    refused("a wrong token", s.rpc("tools/list", token="wrong"), 401)
    for path in ("/health", s.mcp):
        refused(f"a foreign Host on {path}", s.ask("GET", path, Host="evil.example.com"), 421)
        refused(f"a foreign Origin on {path}", s.ask("GET", path, Origin="https://evil.example.com"), 403)
    broken = [("broken JSON", b'{"jsonrpc": "2.0", '), ("bytes that are no text", b"\xff\xfe\x00"), ("no message", b""),
              ("JSON nested too deep", b"[" * 100_000), ("a message of a wrong type", b'"hello"')]
    for what, body in broken:
        refused(what, s.ask("POST", s.mcp, body), 400, 422)
    if path := LIVE.get(s.manifest["id"], {}).get("path"):
        for what, body in broken:
            refused(f"{what} on {path}", s.ask("POST", path, body), 400, 422)
        wrong = {k: [{"wrong": [1]}] for k in LIVE[s.manifest["id"]]["body"]}
        refused(f"wrong types on {path}", s.ask("POST", path, json.dumps(wrong).encode()), 400, 422)

    for tool in json.loads(s.rpc("tools/list")[1])["result"]["tools"]:
        required = tool["inputSchema"].get("required")
        for args in ({}, {k: [{"wrong": [1]}] for k in required}) if required else ():
            status, body = s.rpc("tools/call", {"name": tool["name"], "arguments": args})
            answer = json.loads(body)
            if status >= 500 or not ("error" in answer or answer.get("result", {}).get("isError")):
                raise Failed(f"{tool['name']} with wrong arguments: got {status} and no error")
            tries += 1

    refused("a body said to be 10 GB", too_large(s, declared=True), 413)
    refused("a body that does not end", too_large(s, declared=False), 413)
    for _ in range(20):
        c = s.connect()
        c.putrequest("POST", s.mcp)
        c.putheader("Authorization", f"Bearer {s.token}")
        c.putheader("Content-Type", "application/json")
        c.putheader("Content-Length", "1000")
        c.endheaders(b'{"jsonrpc"')
        c.close()
    tries += 1
    at_once(s, 100, lambda: s.rpc("tools/list"), refusals=False)
    tries += 1
    same_process(s)
    return f"{tries} kinds refused or survived, same process afterwards"


def too_large(s: Server, declared: bool) -> tuple[int, bytes]:
    """Sends until the server answers, 300 MB at most."""
    c = s.connect()
    try:
        c.putrequest("POST", s.mcp)
        c.putheader("Authorization", f"Bearer {s.token}")
        c.putheader("Content-Type", "application/json")
        c.putheader(*(("Content-Length", str(10 * 2**30)) if declared else ("Transfer-Encoding", "chunked")))
        c.endheaders()
        chunk = b" " * MB
        try:
            for _ in range(300):
                if select.select([c.sock], [], [], 1 if declared else 0.01)[0]:
                    break
                c.sock.sendall(chunk if declared else b"%x\r\n%s\r\n" % (len(chunk), chunk))
        except OSError:
            pass  # closed on us: its answer may still be there to read
        try:
            r = c.getresponse()
            return r.status, r.read()
        except (OSError, http.client.HTTPException):
            return 0, b"no answer"
    finally:
        c.close()


def at_once(s: Server, n: int, ask, refusals: bool) -> str:
    """n requests together: each is answered or, where the queue is meant to be full, clearly refused."""
    with concurrent.futures.ThreadPoolExecutor(n) as pool:
        answers = [f.result() for f in [pool.submit(ask) for _ in range(n)]]
    statuses = sorted({a[0] for a in answers})
    done, full = sum(a[0] == 200 for a in answers), sum(a[0] in (429, 503) for a in answers)
    if done + full != n or not done or (full and not refusals):
        raise Failed(f"{n} requests at once: got {statuses}")
    if refusals and not full:
        raise Failed(f"{n} jobs at once: none was refused, so the queue has no limit")
    return f"{done} done and {full} refused of {n} at once"


def same_process(s: Server) -> None:
    if s.listener() != s.pid:
        raise Failed("the server is not the same process any more: it ended")
    if s.ask("GET", "/health")[0] != 200:
        raise Failed("the server does not answer any more")


def check_live(s: Server) -> str:
    live = LIVE.get(s.manifest["id"])
    if not live:
        raise NotRun("no jobs are known for this tool, or its models are another program's")
    folder = (s.settings.get("saves_to") or {}).get("folder")
    if folder and not in_temporary(folder):
        raise NotRun(f"its results would go to {folder}: check a second copy that saves to a temporary folder, with --config")
    body = json.dumps(live["body"]).encode()

    def job() -> tuple[int, bytes]:
        return s.ask("POST", live["path"], body, timeout=900)
    s.ctl(*live["unload"], timeout=120)
    before = memory(s.pid)
    with Highest(s.pid) as highest:
        for _ in range(JOBS):
            status, answer = job()
            if status != 200:
                raise Failed(f"a job got {status}: {answer[:200]!r}")
        queue = at_once(s, live["burst"], job, refusals=True)
    loaded = memory(s.pid)
    s.ctl(*live["unload"], timeout=120)
    time.sleep(2)
    after = memory(s.pid)
    same_process(s)
    text = f"{mb(before)} before, {mb(loaded)} with the model, {mb(highest.value)} at its highest, {mb(after)} after unloading; {queue}"
    if after - before > MAX_KEPT * (loaded - before):
        raise Failed(f"{text}: more than {MAX_KEPT:.0%} was not given back")
    return text


def in_temporary(folder: str) -> bool:
    path = Path(folder).expanduser().resolve()
    return any(Path(t).resolve() in path.parents for t in {tempfile.gettempdir(), "/tmp", "/private/tmp"})


# --- known vulnerabilities ----------------------------------------------------------------------

LIST_INSTALLED = """
import importlib.metadata as m
print("\\n".join(sorted({f"{d.metadata['Name']}=={d.version}" for d in m.distributions()
                        if not (d.read_text("direct_url.json") or "").count('"file:')})))
"""


def audit(requirements: Path, work: Path) -> str:
    """The scanner's JSON. It is fetched into a temporary folder, at a fixed version, with parts at least a week old."""
    python = work / "scanner" / "bin" / "python"
    subprocess.run([sys.executable, "-m", "venv", str(work / "scanner")], check=True, capture_output=True)
    pip = [str(python), "-I", "-m", "pip", "--disable-pip-version-check", "--no-cache-dir", "install", "-q"]
    week = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=7)
    if "--uploaded-prior-to" in subprocess.run([*pip, "--help"], capture_output=True, text=True).stdout:
        pip.append(f"--uploaded-prior-to={week:%Y-%m-%dT%H:%M:%SZ}")
    r = subprocess.run([*pip, f"pip-audit=={PIP_AUDIT}"], capture_output=True, text=True)
    if r.returncode:
        raise NotRun("the scanner could not be fetched: " + last_line(r.stderr))
    r = subprocess.run([str(python), "-I", "-m", "pip_audit", "-r", str(requirements), "--no-deps", "--disable-pip",
                        "--format=json", "--progress-spinner=off", f"--cache-dir={work / 'cache'}"],
                       capture_output=True, text=True)
    if not r.stdout.strip():
        raise NotRun("the public database could not be asked: " + last_line(r.stderr))
    return r.stdout


def last_line(text: str) -> str:
    return ([x for x in text.strip().splitlines() if x.strip()] or ["no reason given"])[-1][:200]


def accepted(folder: Path) -> dict[str, str]:
    """{"accepted": [{"id", "reason", "date"}]}: one without a reason or a date does not count."""
    path = folder / ACCEPTED
    entries = json.loads(path.read_text())["accepted"] if path.exists() else []
    return {e["id"]: f"{e['reason']} ({e['date']})" for e in entries
            if e.get("reason") and re.fullmatch(r"\d{4}-\d\d-\d\d", e.get("date", ""))}


def check_vulnerabilities(folder: Path) -> str:
    python = folder / ".venv" / "bin" / "python"
    if not python.exists():
        raise NotRun("it has no packages installed here")
    work = Path(tempfile.mkdtemp(prefix="release-check-"))
    try:
        listed = subprocess.run([str(python), "-I", "-c", LIST_INSTALLED], capture_output=True, text=True, check=True).stdout
        if not listed.strip():
            raise NotRun("its packages could not be listed")
        (work / "installed.txt").write_text(listed)
        result = json.loads(audit(work / "installed.txt", work))["dependencies"]
    finally:
        shutil.rmtree(work, ignore_errors=True)
    known, bad, fine = accepted(folder), [], []
    for package in result:
        for v in package.get("vulns", []):
            ids = [v["id"], *v.get("aliases", [])]
            reason = next((known[i] for i in ids if i in known), None)
            line = f"{package['name']} {package['version']}: {', '.join(ids)}, fixed in {', '.join(v['fix_versions']) or 'no version'}"
            (fine if reason else bad).append(line + (f"; accepted: {reason}" if reason else ""))
    skipped = [p["name"] for p in result if "skip_reason" in p]
    if bad:
        raise Failed(f"{len(bad)} known:\n    " + "\n    ".join(bad))
    return (f"none known in {len(result) - len(skipped)} packages" if not fine else
            f"{len(result) - len(skipped)} packages, only accepted ones:\n    " + "\n    ".join(fine)) + (
            f"; not in the database: {', '.join(skipped)}" if skipped else "")


# --- the app ------------------------------------------------------------------------------------

STAND_IN = """#!/bin/sh
case "$*" in
  *status*) echo '{"installed": true, "running": false, "service": "not_loaded", "message": "Stopped."}' ;;
  *config*) echo '{"files": [], "settings": {}}' ;;
  *) echo '{"tool": "ID", "version": "1.0.0", "contract": 1}' ;;
esac
"""


def check_app() -> str:
    """A development build in a temporary folder, next to stand-in tools: it neither finds the real
    ones nor asks the Keychain, which only the real app does (spec 0049), and has settings of its own."""
    build = ["swift", "build", "--package-path", str(APP), "--product", "OrionToolkit"]
    r = subprocess.run(build, capture_output=True, text=True)
    if r.returncode:
        raise Failed("the app does not build: " + last_line(r.stdout + r.stderr))
    built = subprocess.run([*build, "--show-bin-path"], capture_output=True, text=True, check=True).stdout.strip()
    work, app = Path(tempfile.mkdtemp(prefix="release-check-")).resolve(), None
    try:
        for n in ("a", "b"):
            tool = work / "tools" / f"leak-{n}"
            (tool / ".venv").mkdir(parents=True)
            (tool / ".venv/ok").touch()
            (tool / "orion-tool.json").write_text(json.dumps({
                "contract": 1, "id": f"leak-{n}", "name": f"Stand-in {n}", "summary": "For the release check.",
                "kind": "server", "repository": "https://example.invalid/x", "ctl": "ctl", "mcp": {"path": "/mcp"},
                "features": ["status", "config", "service"],
                "install": {"script": "ctl", "installed_when": ".venv/ok"},
                "actions": [{"id": "go", "title": "Go", "description": "Does nothing.", "args": ["go"], "params": [
                    {"name": "text", "title": "Text", "type": "string", "required": True, "positional": True}]}]}))
            (tool / "ctl").write_text(STAND_IN.replace("ID", f"leak-{n}"))
            (tool / "ctl").chmod(0o755)
        shutil.copy(Path(built) / "OrionToolkit", work / "tools" / "OrionToolkit")
        app = subprocess.Popen([str(work / "tools/OrionToolkit"), "-toolsFolder", str(work / "tools")], text=True,
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                               env=os.environ | {"ORION_PAGE_CHANGES": "200"})
        sizes = {}
        for line in app.stdout:
            if line.startswith("pages "):
                sizes[int(line.split()[1])] = memory(app.pid)
                if len(sizes) == 2:
                    break
        if len(sizes) != 2:
            raise Failed("the app ended before its 200 changes of page")
        (_, before), (_, after) = sorted(sizes.items())
        out = subprocess.run(["/usr/bin/leaks", str(app.pid)], capture_output=True, text=True).stdout
        leaks = next((x.split(": ", 1)[-1] for x in out.splitlines() if " leaks for " in x), None)
    finally:
        if app:
            app.kill()
            app.wait()
        shutil.rmtree(work, ignore_errors=True)
    text = f"{mb(before)} after 40 changes of page, {mb(after)} after 200 more; {leaks}"
    if after - before > MAX_GROWTH_MB * MB:
        raise Failed(f"{text}: grew by more than {MAX_GROWTH_MB} MB")
    if not leaks:
        raise NotRun(f"{text}; but macOS's leaks could not look at it")
    return text


# --- the report ---------------------------------------------------------------------------------

class Report:
    failed = False

    def __init__(self):
        self.secret = ""

    def line(self, result: str, name: str, text: str) -> None:
        self.failed = self.failed or result == "FAIL"
        text = f"{result:<8} {name}: {text}"
        print(text.replace(self.secret, "[token]") if self.secret else text, flush=True)

    def run(self, name: str, check, *args) -> None:
        try:
            self.line("PASS", name, check(*args))
        except NotRun as e:
            self.line("NOT RUN", name, str(e))
        except Failed as e:
            self.line("FAIL", name, str(e))
        except (OSError, ValueError, KeyError, http.client.HTTPException, subprocess.SubprocessError) as e:
            self.line("FAIL", name, f"{type(e).__name__}: {e}")


def check_server(report: Report, s: Server, live: bool) -> None:
    names = ["Memory", "Bad input", *(["Memory with a model"] if live else [])]

    def none(why: str) -> None:
        for n in names:
            report.line("NOT RUN", n, why)
    if s.pid is None:
        return none("the server is stopped; start it first")
    health = json.loads(s.ask("GET", "/health", token=None)[1])
    if health.get("queued"):
        return none("the server is busy; try again later")
    try:
        s.make_token()
        report.secret = s.token
        report.run("Memory", check_memory, s)
        report.run("Bad input", check_bad_input, s)
        if live:
            report.run("Memory with a model", check_live, s)
    finally:
        if s.token_asked:
            for sig in STOPS:
                signal.signal(sig, signal.SIG_IGN)
            s.revoke()


STOPS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(prog="release-check.sh", description="Memory and security of one tool, or of the app.")
    ap.add_argument("folder", nargs="?", help="the tool's folder; its server must be running")
    ap.add_argument("--app", action="store_true", help="check the app instead")
    ap.add_argument("--live", action="store_true", help="also 20 small real jobs, a full queue and unloading the model")
    ap.add_argument("--config", help="settings of a second copy of the server, to check that one")
    args = ap.parse_args(argv)
    if bool(args.folder) == args.app:
        ap.error("name a tool's folder, or --app")

    def stop(sig, _frame):
        raise SystemExit(128 + sig)  # through every `finally`, which revokes the token
    for sig in STOPS:
        signal.signal(sig, stop)
    report = Report()
    if args.app:
        report.run("The app", check_app)
        return int(report.failed)
    folder = Path(args.folder).resolve()
    if not (folder / "orion-tool.json").exists():
        ap.error(f"{folder} has no orion-tool.json")
    s = Server(folder, args.config)
    if s.manifest["kind"] == "server":
        check_server(report, s, args.live)
    else:
        report.line("NOT RUN", "Memory", "it is not a server")
        report.line("NOT RUN", "Bad input", "it is not a server")
    report.run("Known vulnerabilities", check_vulnerabilities, folder)
    return int(report.failed)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
