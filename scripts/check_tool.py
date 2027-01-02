"""Check a tool folder against the Orion Playbook tool contract (docs/TOOL-CONTRACT.md).

Usage: scripts/check-tool.sh [--static] [--timeout SECONDS] FOLDER

Prints one PASS, WARN, FAIL or INFO line per check and exits 1 if any check failed, 2 on
wrong usage. It only runs the tool's ctl, and only read-only commands: --help, version,
status, config, tokens list and models list. Never install, start, stop, a token change or a
download. --static runs no command at all. Needs nothing but the python3 that comes with macOS.
"""

from __future__ import annotations

import json
import math
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

SUPPORTED_CONTRACTS = (1, 1)  # lowest and highest contract version this checker knows
CONTRACT_DOC = "docs/TOOL-CONTRACT.md"
APP_DIR = Path(__file__).resolve().parent.parent
DOCS = APP_DIR / "docs"
QUICK_SECONDS = 10  # the contract's limit for quick commands

# Commands --help must name, per feature.
HELP_WORDS = {
    "tokens": ["tokens"],
    "models": ["models"],
    "service": ["start", "stop", "restart"],
    "selftest": ["selftest"],
    "update": ["update"],
    "autoupdate": ["autoupdate"],
    "update.back": ["update"],
    "logs": ["logs"],
    "setup": ["setup"],
    "folders": ["folders"],
    "accounts": ["accounts", "logins", "refresh"],
    "clients": ["clients"],
    "activity": ["activity"],
    "sites": ["sites"],
    "settings": ["settings"],
}


# ---------------------------------------------------------------------------------------------
# A small JSON Schema validator for the subset the contract's schemas use. The standard library
# has none. An unknown keyword is an error, so a schema edit cannot quietly stop being checked.

ANNOTATIONS = {"$schema", "$id", "title", "description", "$defs", "x-message"}
KEYWORDS = {"$ref", "type", "enum", "const", "required", "properties", "additionalProperties",
            "items", "minItems", "maxItems", "uniqueItems", "pattern", "minLength", "maxLength", "minimum",
            "contains", "not", "allOf", "if", "then", "else"}


def _type_ok(value, expected: str) -> bool:
    if expected == "object":
        return isinstance(value, dict)
    if expected == "array":
        return isinstance(value, list)
    if expected == "string":
        return isinstance(value, str)
    if expected == "boolean":
        return isinstance(value, bool)
    if expected == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if expected == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    if expected == "null":
        return value is None
    raise ValueError(f"schema uses unsupported type {expected!r}")


def _same(a, b) -> bool:
    """JSON equality: true is not 1, unlike in Python."""
    return json.dumps(a, sort_keys=True) == json.dumps(b, sort_keys=True)


def validate(value, schema: dict, root: dict | None = None, path: str = "") -> list[str]:
    """Return a list of problems, each starting with the field it is about. Empty: valid."""
    root = root if root is not None else schema
    unknown = set(schema) - KEYWORDS - ANNOTATIONS
    if unknown:
        raise ValueError(f"schema keyword(s) this validator does not know: {sorted(unknown)}")
    where = path or "(top level)"
    if "$ref" in schema:
        ref = schema["$ref"]
        if not ref.startswith("#/$defs/"):
            raise ValueError(f"unsupported $ref {ref!r}")
        return validate(value, root["$defs"][ref[len("#/$defs/"):]], root, path)
    problems: list[str] = []
    if "type" in schema:
        types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        if not any(_type_ok(value, t) for t in types):
            return [f"{where}: should be {' or '.join(types)}, is {json.dumps(value)[:60]}"]
    if "enum" in schema and not any(_same(value, v) for v in schema["enum"]):
        allowed = ", ".join(json.dumps(v) for v in schema["enum"])
        return [f"{where}: {json.dumps(value)[:60]} is not one of {allowed}"]
    if "const" in schema and not _same(value, schema["const"]):
        return [f"{where}: should be {json.dumps(schema['const'])}"]
    if isinstance(value, str):
        if "minLength" in schema and len(value) < schema["minLength"]:
            problems.append(f"{where}: is empty or too short")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            problems.append(f"{where}: longer than {schema['maxLength']} characters")
        # "$" in a JSON Schema pattern means the very end; Python's also matches before a final
        # newline, so it is read as \Z here.
        pattern = schema.get("pattern")
        if pattern and pattern.endswith("$") and not pattern.endswith("\\$"):
            pattern = pattern[:-1] + r"\Z"
        if pattern and not re.search(pattern, value):
            problems.append(f"{where}: {value[:60]!r} has the wrong form")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            problems.append(f"{where}: below {schema['minimum']}")
    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            problems.append(f"{where}: needs at least {schema['minItems']} item(s)")
        if "maxItems" in schema and len(value) > schema["maxItems"]:
            problems.append(f"{where}: more than {schema['maxItems']} item(s)")
        if schema.get("uniqueItems"):
            seen = [json.dumps(v, sort_keys=True) for v in value]
            if len(seen) != len(set(seen)):
                problems.append(f"{where}: has the same item twice")
        if "items" in schema:
            for i, item in enumerate(value):
                problems += validate(item, schema["items"], root, f"{path}[{i}]")
        if "contains" in schema and not any(
                not validate(item, schema["contains"], root) for item in value):
            problems.append(f"{where}: has no item that fits")
    if isinstance(value, dict):
        for key in schema.get("required", []):
            if key not in value:
                problems.append(f"{(path + '.' if path else '') + key}: missing (required)")
        props = schema.get("properties", {})
        for key, item in value.items():
            sub = f"{path}.{key}" if path else key
            if key in props:
                problems += validate(item, props[key], root, sub)
            elif schema.get("additionalProperties") is False:
                problems.append(f"{sub}: unknown field")
            elif isinstance(schema.get("additionalProperties"), dict):
                problems += validate(value[key], schema["additionalProperties"], root, sub)
    if "not" in schema and not validate(value, schema["not"], root, path):
        problems.append(f"{where}: is not allowed here")
    if "if" in schema:
        branch = "then" if not validate(value, schema["if"], root, path) else "else"
        if branch in schema:
            problems += validate(value, schema[branch], root, path)
    for sub in schema.get("allOf", []):
        sub_problems = validate(value, sub, root, path)
        if sub_problems:
            problems += [sub["x-message"]] if "x-message" in sub else sub_problems
    return problems


def load_schema(name: str) -> dict:
    path = DOCS / name if name == "orion-tool.schema.json" else DOCS / "schemas" / name
    with open(path, encoding="utf-8") as f:
        return json.load(f)


# ---------------------------------------------------------------------------------------------


class Report:
    def __init__(self) -> None:
        self.failed = False
        self.incomplete = False

    def line(self, level: str, what: str, text: str) -> None:
        if level == "FAIL":
            self.failed = True
        print(f"{level:<4} {what}: {text}", flush=True)


def inside(folder: Path, relative: str) -> Path | None:
    """The file `relative` names, after following links, if it stays inside `folder`."""
    target = (folder / relative).resolve()
    try:
        target.relative_to(folder)
    except ValueError:
        return None
    return target


def check_manifest(folder: Path, report: Report) -> dict | None:
    """Check orion-tool.json: present, JSON, valid, safe to run. Returns it when usable."""
    path = folder / "orion-tool.json"
    if not path.is_file():
        report.line("FAIL", "manifest", f"no orion-tool.json in {folder}: this folder is not "
                    f"an Orion Playbook tool (yet). See {CONTRACT_DOC} in the app's repository.")
        return None
    try:
        with open(path, encoding="utf-8") as f:
            manifest = json.load(f)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as e:
        report.line("FAIL", "manifest", f"orion-tool.json is not readable JSON: {e}")
        return None
    if not isinstance(manifest, dict):
        report.line("FAIL", "manifest", "orion-tool.json must hold one JSON object")
        return None

    contract = manifest.get("contract")
    low, high = SUPPORTED_CONTRACTS
    is_int = isinstance(contract, int) and not isinstance(contract, bool)
    if is_int and contract > high:
        report.line("FAIL", "manifest", f"contract {contract} is newer than this checker "
                    f"knows ({low} to {high}): update the app")
        return None

    problems = validate(manifest, load_schema("orion-tool.schema.json"))
    if is_int and contract < low:
        problems.append(f"contract: {contract} is older than {low}: update this tool")
    if problems:
        for p in problems:
            report.line("FAIL", "manifest", p)
        return None
    report.line("PASS", "manifest", f"valid, contract {contract}, id {manifest['id']}")

    known = load_schema("orion-tool.schema.json")["$defs"]["knownFeatures"]["enum"]
    for feature in manifest["features"]:
        if feature not in known:
            report.line("WARN", "manifest", f"feature {feature!r} is unknown to this checker; "
                        "the app ignores it")
    if manifest["kind"] == "server" and "mcp" not in manifest:
        report.line("WARN", "manifest", "a server without mcp gets no generated advanced mode")

    install = manifest.get("install")
    script = inside(folder, install["script"]) if install else None
    if install:
        if script is None:
            report.line("FAIL", "install", f"{install['script']} leads outside the tool's folder")
            return None
        if not script.is_file():
            report.line("FAIL", "install", f"{install['script']} not found")
        elif not os.access(script, os.X_OK):
            report.line("FAIL", "install", f"{install['script']} is not executable")
        else:
            report.line("PASS", "install", f"{install['script']} is there")

    ctl = inside(folder, manifest["ctl"])
    if ctl is None:
        report.line("FAIL", "ctl", f"{manifest['ctl']} leads outside the tool's folder")
        return None
    if script is not None and ctl == script:
        report.line("FAIL", "ctl", f"{manifest['ctl']} is the install script; ctl must be its "
                    "own command")
        return None
    if not ctl.is_file():
        report.line("FAIL", "ctl", f"{manifest['ctl']} not found in the tool's folder")
        return None
    if not os.access(ctl, os.X_OK):
        report.line("FAIL", "ctl", f"{manifest['ctl']} is not executable (chmod +x)")
        return None
    report.line("PASS", "ctl", f"{manifest['ctl']} is there and executable")
    return manifest


def run(folder: Path, ctl: str, args: list[str], timeout: float):
    """Run the ctl. Returns (exit code or None on timeout, stdout, stderr, seconds)."""
    env = dict(os.environ, NO_COLOR="1")
    start = time.monotonic()
    proc = subprocess.Popen(
        [str(folder / ctl), *args], cwd=folder, env=env, stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True,
    )
    try:
        out, err = proc.communicate(timeout=timeout)
        return proc.returncode, out, err, time.monotonic() - start
    except subprocess.TimeoutExpired:
        # Stop the whole process group, gently first, then close the pipes even if a
        # grandchild that left the group still holds them.
        for sig in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(proc.pid, sig)
            except ProcessLookupError:
                break
            try:
                proc.wait(timeout=3)
                break
            except subprocess.TimeoutExpired:
                continue
        for pipe in (proc.stdout, proc.stderr):
            if pipe:
                pipe.close()
        return None, b"", b"", time.monotonic() - start


def run_json(folder: Path, ctl: str, args: list[str], timeout: float):
    """Run one ctl command with --json. Returns (object or None, problem or None, seconds)."""
    try:
        code, out, err, seconds = run(folder, ctl, [*args, "--json"], timeout)
    except OSError as e:
        return None, f"could not run it: {e}", 0.0
    if code is None:
        return None, f"no answer within {timeout:g} s", seconds
    text = out.decode("utf-8", "replace").strip()
    first_err = err.decode("utf-8", "replace").strip().splitlines()[:1]
    if not text:
        hint = f" (stderr: {first_err[0][:120]})" if first_err else ""
        return None, f"printed nothing on stdout, exit {code}{hint}", seconds
    try:
        obj = json.loads(text)
    except json.JSONDecodeError as e:
        if e.msg == "Extra data":
            return None, "stdout has text after the JSON object; only the object may be printed", seconds
        return None, f"stdout is not one JSON object; first line: {text.splitlines()[0][:120]!r}", seconds
    if not isinstance(obj, dict):
        return None, "stdout holds JSON but not an object", seconds
    if code not in (0, 1):
        return None, f"exit code {code} (expected 0, or 1 with an error object)", seconds
    if code == 1 or "error" in obj:
        problems = validate(obj, load_schema("ctl-error.schema.json"))
        if problems or code != 1:
            return None, "failed without a valid error object and exit 1", seconds
        e = obj["error"]
        return None, f"answered error {e['code']} (exit 1): {e['message'][:160]}", seconds
    return obj, None, seconds


def check_help(folder: Path, manifest: dict, report: Report, timeout: float) -> None:
    ctl = manifest["ctl"]
    try:
        code, out, err, _ = run(folder, ctl, ["--help"], timeout)
    except OSError as e:
        report.line("FAIL", f"{ctl} --help", f"could not run it: {e}")
        return
    if code is None:
        report.line("FAIL", f"{ctl} --help", f"no answer within {timeout:g} s")
        return
    if code != 0:
        report.line("FAIL", f"{ctl} --help", f"exit code {code} (expected 0)")
        return
    text = (out + err).decode("utf-8", "replace")
    words = ["version", "status"]
    if "config" in manifest["features"]:
        words.append("config")
    for feature in manifest["features"]:
        words += HELP_WORDS.get(feature, [])
    missing = [w for w in words if not re.search(rf"(?<![\w-]){re.escape(w)}(?![\w-])", text)]
    if missing:
        report.line("FAIL", f"{ctl} --help", "does not name: " + ", ".join(missing))
    else:
        report.line("PASS", f"{ctl} --help", "names every command the features promise")


def check_commands(folder: Path, manifest: dict, report: Report, timeout: float) -> None:
    install = manifest.get("install")
    if install and not (folder / install["installed_when"]).exists():
        report.incomplete = True
        report.line("WARN", "commands", f"not installed ({install['installed_when']} missing): "
                    "ctl checks skipped. Run the install script, then check again.")
        return
    check_help(folder, manifest, report, timeout)
    features = manifest["features"]
    ctl = manifest["ctl"]
    checks = [("version", ["version"], "ctl-version.schema.json")]
    checks.append(("status", ["status"], "ctl-status.schema.json"))
    if "config" in features:
        checks.append(("config", ["config"], "ctl-config.schema.json"))
    if "tokens" in features:
        checks.append(("tokens list", ["tokens", "list"], "ctl-tokens-list.schema.json"))
    if "models" in features:
        checks.append(("models list", ["models", "list"], "ctl-models-list.schema.json"))
    if "folders" in features:
        checks.append(("folders list", ["folders", "list"], "ctl-folders-list.schema.json"))
    if "accounts" in features:
        checks.append(("accounts list", ["accounts", "list"], "ctl-accounts-list.schema.json"))
    if "clients" in features:
        checks.append(("clients list", ["clients", "list"], "ctl-clients-list.schema.json"))
    if "activity" in features:
        checks.append(("activity", ["activity"], "ctl-activity.schema.json"))
    if "sites" in features:
        checks.append(("sites list", ["sites", "list"], "ctl-sites-list.schema.json"))
    if "settings" in features:
        checks.append(("settings list", ["settings", "list"], "ctl-settings-list.schema.json"))
    if "autoupdate" in features:
        checks.append(("autoupdate status", ["autoupdate", "status"], "ctl-autoupdate-status.schema.json"))

    listed = []  # mcp.files: each list command once
    for f in manifest.get("mcp", {}).get("files", {}).values():
        if f["list"] not in listed:
            listed.append(f["list"])
            checks.append(("files", [*f["list"], "--limit", "25"], "ctl-files-list.schema.json"))

    for name, args, schema in checks:
        what = f"{ctl} {' '.join(args)} --json"
        obj, problem, seconds = run_json(folder, ctl, args, timeout)
        if problem:
            report.line("FAIL", what, problem)
            continue
        problems = validate(obj, load_schema(schema))
        if name == "version" and not problems:
            if obj["tool"] != manifest["id"]:
                problems.append(f"tool: {obj['tool']!r} differs from the manifest's id {manifest['id']!r}")
            if obj["contract"] != manifest["contract"]:
                problems.append(f"contract: {obj['contract']} differs from the manifest's {manifest['contract']}")
        if name == "status" and not problems and manifest["kind"] == "server":
            for key in ("url", "service"):
                if key not in obj:
                    problems.append(f"{key}: missing (required for a server)")
        if name == "status" and not problems and "setup" in features and "setup_needed" not in obj:
            problems.append("setup_needed: missing (required with the feature setup)")
        if name == "status" and not problems:
            helping = {a["id"] for a in manifest.get("actions", []) if "for" in a}
            problems += [f"action_needed: {i!r} is not an action with \"for\" in the manifest" for i in obj.get("action_needed", {}) if i not in helping]
        if name == "config" and not problems and manifest["kind"] == "server":
            for key in ("url", "mcp_url") if "mcp" in manifest else ("url",):
                if key not in obj:
                    problems.append(f"{key}: missing (required for a server)")
        if name == "config" and not problems and "gallery" in features and "saves_to" not in obj:
            problems.append("saves_to: missing (required with the feature gallery)")
        if name == "models list" and not problems and "models.engine" in features and not any(e["chosen"] for e in obj.get("engines", [])):
            problems.append("engines: none is chosen (required with the feature models.engine)")
        if name == "autoupdate status" and not problems and "update.back" in features and "previous" not in obj:
            problems.append("previous: missing (required with the feature update.back)")
        if problems:
            for p in problems:
                report.line("FAIL", what, p)
            continue
        if seconds > QUICK_SECONDS:
            report.line("WARN", what, f"valid, but took {seconds:.1f} s (the contract asks for "
                        f"{QUICK_SECONDS} s at most)")
        else:
            report.line("PASS", what, f"valid ({seconds:.1f} s)")

    not_run = [f for f in features if f in ("models.discover", "models.add", "models.remove", "models.load", "models.unload", "models.default", "models.rename", "models.engine",
                                              "service", "selftest", "update", "update.back", "logs", "setup")]
    if "tokens" in features:
        not_run.insert(0, "tokens add/revoke")
    if "folders" in features:
        not_run.append("folders add/remove")
    if "accounts" in features:
        not_run.append("accounts add/rename/move/remove, logins, refresh")
    if "clients" in features:
        not_run.append("clients set")
    if "sites" in features:
        not_run.append("sites add/signin/set/signout/remove")
    if "settings" in features:
        not_run.append("settings set/reset")
    if not_run:
        report.line("INFO", "commands", "named in --help but not run here, they change things "
                    "or take long: " + ", ".join(not_run))


def main(argv: list[str]) -> int:
    args = list(argv)
    static = False
    timeout = 15.0
    folder = None
    while args:
        a = args.pop(0)
        if a == "--static":
            static = True
        elif a == "--timeout":
            try:
                timeout = float(args.pop(0))
                if not math.isfinite(timeout) or timeout <= 0 or timeout > 600:
                    raise ValueError
            except (IndexError, ValueError):
                print("check-tool: --timeout needs a number of seconds, above 0 and at most 600",
                      file=sys.stderr)
                return 2
        elif a in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        elif a.startswith("-"):
            print(f"check-tool: unknown option {a}", file=sys.stderr)
            return 2
        elif folder is None:
            folder = a
        else:
            print("check-tool: give one tool folder", file=sys.stderr)
            return 2
    if folder is None:
        print("usage: scripts/check-tool.sh [--static] [--timeout SECONDS] FOLDER", file=sys.stderr)
        return 2
    path = Path(folder).expanduser().resolve()
    if not path.is_dir():
        print(f"check-tool: {folder} is not a folder", file=sys.stderr)
        return 2

    report = Report()
    print(f"Checking {path} against the tool contract", flush=True)
    manifest = check_manifest(path, report)
    if manifest and not static:
        check_commands(path, manifest, report, timeout)
    if static and manifest:
        report.incomplete = True
    if report.failed:
        print("Result: FAIL")
    elif report.incomplete:
        print("Result: PASS, incomplete (commands not checked)")
    else:
        print("Result: PASS")
    return 1 if report.failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
