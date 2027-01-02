"""Tests for the tool contract's schemas and scripts/check-tool.sh.

Run: python3 -m unittest discover -s Tests/contract   (from orion-toolkit)

Every test works on fake tool folders in a temporary directory, with HOME pointed there too:
nothing here reads or runs a real tool, token store or configuration.
"""

from __future__ import annotations

import contextlib
import copy
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(APP / "scripts"))
import check_tool  # noqa: E402

CHECKER = APP / "scripts" / "check-tool.sh"
CONTRACT = APP / "docs" / "TOOL-CONTRACT.md"

GOOD_MANIFEST = {
    "contract": 1,
    "id": "fake",
    "name": "Fake",
    "summary": "A fake tool for tests.",
    "kind": "server",
    "repository": "https://example.invalid/fake-tool",
    "ctl": "fakectl",
    "install": {"script": "scripts/install.sh", "installed_when": ".venv/ok"},
    "features": ["status", "config", "tokens", "models", "service"],
    "mcp": {"path": "/mcp"},
}

HELP = ("usage: fakectl COMMAND\n  version  status  config  tokens  models  start  stop  restart\n")

GOOD_OUTPUTS = {
    "version": {"tool": "fake", "version": "0.1.0", "contract": 1},
    "status": {"installed": True, "running": False, "url": "http://127.0.0.1:9999",
               "service": "not_loaded", "message": "Not running."},
    "config": {"url": "http://127.0.0.1:9999", "mcp_url": "http://127.0.0.1:9999/mcp",
               "files": ["/tmp/fake/config.toml"], "settings": {"port": 9999, "api_key": "set"}},
    "tokens list": {"tokens": [{"name": "orion-toolkit", "created": "2026-12-20T15:00:00+01:00"}]},
    "models list": {"models": [{"name": "small", "kind": "llm", "default": True}]},
}


class TempHome(unittest.TestCase):
    """Each test gets its own temporary folder, used as HOME as well."""

    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="check-tool-test-"))
        self._old_home = os.environ.get("HOME")
        os.environ["HOME"] = str(self.tmp / "home")
        (self.tmp / "home").mkdir()
        # Guard: a test must never run with the real home folder.
        self.assertTrue(os.environ["HOME"].startswith(str(self.tmp)))

    def tearDown(self) -> None:
        if self._old_home is None:
            os.environ.pop("HOME", None)
        else:
            os.environ["HOME"] = self._old_home
        shutil.rmtree(self.tmp, ignore_errors=True)

    def make_tool(self, manifest=None, outputs=None, *, installed=True, raw_manifest=None,
                  ctl_script=None, executable=True, help_text=HELP) -> Path:
        """A fake tool folder whose ctl answers from `outputs` and logs every call."""
        folder = self.tmp / "tool"
        folder.mkdir()
        if raw_manifest is not None:
            (folder / "orion-tool.json").write_text(raw_manifest, encoding="utf-8")
        elif manifest is not False:
            m = manifest if manifest is not None else GOOD_MANIFEST
            (folder / "orion-tool.json").write_text(json.dumps(m), encoding="utf-8")
        (folder / "scripts").mkdir()
        install = folder / "scripts" / "install.sh"
        install.write_text("#!/bin/sh\necho installing >> \"$(dirname \"$0\")/../calls.log\"\n")
        install.chmod(0o755)
        if installed:
            (folder / ".venv").mkdir()
            (folder / ".venv" / "ok").write_text("")
        outs = GOOD_OUTPUTS if outputs is None else outputs
        if ctl_script is None:
            cases = []
            for key, value in outs.items():
                body = value if isinstance(value, str) else (
                    "cat <<'JSON'\n" + json.dumps(value) + "\nJSON")
                cases.append(f'  "{key} --json") {body}\n  ;;')
            ctl_script = textwrap.dedent("""\
                #!/bin/sh
                echo "$*" >> "$(dirname "$0")/calls.log"
                HELP_TEXT='{help}'
                case "$*" in
                {cases}
                  "--help") printf '%s' "$HELP_TEXT" ;;
                  *) echo "unknown: $*" >&2; exit 2 ;;
                esac
                """).replace("{cases}", "\n".join(cases)).replace("{help}", help_text)
        ctl = folder / "fakectl"
        ctl.write_text(ctl_script)
        if executable:
            ctl.chmod(0o755)
        return folder

    def run_checker(self, folder: Path, *extra: str, timeout: float = 60):
        proc = subprocess.run([str(CHECKER), *extra, str(folder)], capture_output=True,
                              text=True, timeout=timeout, env=dict(os.environ))
        return proc.returncode, proc.stdout, proc.stderr

    def calls(self, folder: Path) -> list[str]:
        log = folder / "calls.log"
        return log.read_text().splitlines() if log.exists() else []


class ManifestSchema(unittest.TestCase):
    schema = check_tool.load_schema("orion-tool.schema.json")

    def problems(self, manifest) -> list[str]:
        return check_tool.validate(manifest, self.schema)

    def test_good_manifest_passes(self):
        self.assertEqual(self.problems(GOOD_MANIFEST), [])

    def test_broken_manifests_fail_naming_the_field(self):
        cases = {
            "id": lambda m: m.pop("id"),
            "id ": lambda m: m.update(id="Voice Server"),
            "kind": lambda m: m.update(kind="daemon"),
            "ctl": lambda m: m.update(ctl="../elsewhere/ctl"),
            "ctl  ": lambda m: m.update(ctl="/usr/local/bin/ctl"),
            "repository": lambda m: m.update(repository="http://example.com/x"),
            "features[5]": lambda m: m["features"].append("Teleport!"),
            "features": lambda m: m["features"].append("status"),
            "colour": lambda m: m.update(colour="green"),
            "install.installed_when": lambda m: m["install"].pop("installed_when"),
            "contract": lambda m: m.update(contract="1"),
            "mcp.path": lambda m: m.update(mcp={"path": "mcp"}),
        }
        for field, breaker in cases.items():
            with self.subTest(field=field.strip()):
                m = copy.deepcopy(GOOD_MANIFEST)
                breaker(m)
                problems = self.problems(m)
                self.assertTrue(problems, "should have failed")
                self.assertTrue(any(p.split(":")[0] == field.strip() for p in problems), problems)

    def test_rules_between_fields(self):
        cases = {
            "features: must include \"status\"": lambda m: m["features"].remove("status"),
            "features: a server must include \"config\"": lambda m: m["features"].remove("config"),
            "kind: a cli tool has no mcp": lambda m: m.update(kind="cli", features=["status"]),
            "kind: a cli tool has no service":
                lambda m: (m.update(kind="cli"), m.pop("mcp")),
            "features: models.discover, models.add, models.remove, models.load, models.unload, models.default and models.rename need \"models\" too":
                lambda m: (m["features"].remove("models"), m["features"].append("models.add")),
        }
        for message, breaker in cases.items():
            with self.subTest(message=message):
                m = copy.deepcopy(GOOD_MANIFEST)
                breaker(m)
                self.assertIn(message, self.problems(m))

    def test_unknown_feature_is_allowed_by_the_schema(self):
        m = copy.deepcopy(GOOD_MANIFEST)
        m["features"].append("voices")
        self.assertEqual(self.problems(m), [])

    def test_json_values_are_not_python_values(self):
        self.assertTrue(check_tool.validate(True, {"enum": [1]}))
        self.assertTrue(check_tool.validate(1, {"const": True}))

    def test_unknown_schema_keyword_is_an_error(self):
        with self.assertRaises(ValueError):
            check_tool.validate(3, {"maximum": 2})


FIXTURES = APP / "Tests" / "fixtures" / "manifests"


class SharedFixtures(unittest.TestCase):
    """The same manifests the Swift tests read (ManifestShapeTests): both sides must agree."""

    schema = check_tool.load_schema("orion-tool.schema.json")

    def test_valid_fixtures_pass(self):
        files = sorted((FIXTURES / "valid").glob("*.json"))
        self.assertTrue(files)
        for f in files:
            with self.subTest(fixture=f.name):
                self.assertEqual(check_tool.validate(json.loads(f.read_text()), self.schema), [])

    def test_invalid_fixtures_fail_on_their_field(self):
        files = sorted((FIXTURES / "invalid").glob("*.json"))
        self.assertTrue(files)
        for f in files:
            case = json.loads(f.read_text())
            with self.subTest(fixture=f.name):
                problems = check_tool.validate(case["manifest"], self.schema)
                self.assertTrue(any(p.split(":")[0] == case["field"] for p in problems), problems)


class ContractExamples(unittest.TestCase):
    """The JSON examples in TOOL-CONTRACT.md pass the schemas they illustrate."""

    def blocks(self) -> list[tuple[str, str]]:
        """(nearest heading, json text) for every ```json block in the contract."""
        heading, out = "", []
        lines = CONTRACT.read_text(encoding="utf-8").splitlines()
        i = 0
        while i < len(lines):
            line = lines[i]
            if line.startswith("#"):
                heading = line.lstrip("#").strip()
            if line.strip() == "```json":
                j = i + 1
                while lines[j].strip() != "```":
                    j += 1
                out.append((heading, "\n".join(lines[i + 1:j])))
                i = j
            i += 1
        return out

    def test_examples_are_valid(self):
        schema_for = {
            "`version --json`": ["ctl-version.schema.json"],
            "`status --json`": ["ctl-status.schema.json"],
            "`config --json`": ["ctl-config.schema.json", "ctl-config.schema.json"],
            "`tokens add NAME --json` and `tokens list --json`":
                ["ctl-tokens-add.schema.json", "ctl-tokens-list.schema.json"],
            "`models list --json`": ["ctl-models-list.schema.json"],
            "`models discover --json`": ["ctl-models-discover.schema.json"],
            "`update --check --json`": ["ctl-update-check.schema.json"],
            "`folders list --json`": ["ctl-folders-list.schema.json"],
            "Text from a file": ["ctl-files-list.schema.json"],
            "`accounts list --json`": ["ctl-accounts-list.schema.json"],
            "`clients list --json`": ["ctl-clients-list.schema.json"],
            "`sites list --json`": ["ctl-sites-list.schema.json"],
            "`settings list --json`": ["ctl-settings-list.schema.json"],
            "`activity --json`": ["ctl-activity.schema.json"],
            "`autoupdate status --json`": ["ctl-autoupdate-status.schema.json"],
            "JSON output": ["ctl-error.schema.json"],
        }
        seen = {k: 0 for k in schema_for}
        manifest_example = None
        actions_example = None
        for heading, text in self.blocks():
            if heading.startswith("The manifest"):
                manifest_example = json.loads(text)
                continue
            if heading.startswith("Actions"):
                actions_example = json.loads("{" + text + "}")
                continue
            self.assertIn(heading, schema_for, f"a JSON example under an unexpected heading: {heading}")
            schema = check_tool.load_schema(schema_for[heading][seen[heading]])
            seen[heading] += 1
            with self.subTest(heading=heading, n=seen[heading]):
                self.assertEqual(check_tool.validate(json.loads(text), schema), [])
        self.assertIsNotNone(manifest_example)
        self.assertIsNotNone(actions_example)
        for heading, n in seen.items():
            self.assertEqual(n, len(schema_for[heading]), f"examples missing under {heading}")
        manifest_schema = check_tool.load_schema("orion-tool.schema.json")
        self.assertEqual(check_tool.validate(manifest_example, manifest_schema), [])
        bench = dict(manifest_example, kind="cli", features=["status"], **actions_example)
        bench.pop("mcp")
        self.assertEqual(check_tool.validate(bench, manifest_schema), [])


class Checker(TempHome):
    def test_good_tool_passes_and_only_reads(self):
        folder = self.make_tool()
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 0, out)
        self.assertNotIn("FAIL", out)
        self.assertEqual(out.count("PASS fakectl"), 6, out)
        allowed = {"--help", "version --json", "status --json", "config --json", "tokens list --json",
                   "models list --json"}
        calls = self.calls(folder)
        self.assertTrue(calls)
        self.assertTrue(set(calls) <= allowed, calls)
        self.assertNotIn("installing", calls)

    def test_no_manifest(self):
        folder = self.make_tool(manifest=False)
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 1)
        self.assertIn("not an Orion Playbook tool", out)
        self.assertIn("TOOL-CONTRACT.md", out)

    def test_manifest_not_json(self):
        folder = self.make_tool(raw_manifest="{ not json")
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 1)
        self.assertIn("not readable JSON", out)

    def test_newer_contract_says_update_the_app(self):
        folder = self.make_tool(dict(GOOD_MANIFEST, contract=99))
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 1)
        self.assertIn("update the app", out)
        self.assertEqual(self.calls(folder), [])

    def test_server_without_config_feature(self):
        m = dict(GOOD_MANIFEST, features=["status"])
        code, out, _ = self.run_checker(self.make_tool(m))
        self.assertEqual(code, 1)
        self.assertIn('a server must include "config"', out)

    def test_ctl_not_executable(self):
        code, out, _ = self.run_checker(self.make_tool(executable=False))
        self.assertEqual(code, 1)
        self.assertIn("not executable", out)

    def test_not_installed_skips_commands(self):
        folder = self.make_tool(installed=False)
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 0, out)
        self.assertIn("WARN commands: not installed", out)
        self.assertEqual(self.calls(folder), [])

    def test_static_runs_nothing(self):
        folder = self.make_tool()
        code, out, _ = self.run_checker(folder, "--static")
        self.assertEqual(code, 0, out)
        self.assertEqual(self.calls(folder), [])

    def test_text_before_json(self):
        outs = dict(GOOD_OUTPUTS)
        outs["status"] = "echo 'Service is running'; echo '{}'"
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertIn("first line: 'Service is running'", out)

    def test_hanging_command_is_stopped(self):
        outs = dict(GOOD_OUTPUTS)
        outs["status"] = "sleep 30"
        start = time.monotonic()
        code, out, _ = self.run_checker(self.make_tool(outputs=outs), "--timeout", "1")
        self.assertLess(time.monotonic() - start, 15)
        self.assertEqual(code, 1)
        self.assertIn("no answer within 1 s", out)

    def test_error_object_is_a_failure(self):
        outs = dict(GOOD_OUTPUTS)
        outs["models list"] = ("echo '{\"error\": {\"code\": \"not_running\", \"message\": "
                               "\"Start it first.\"}}'; exit 1")
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertIn("answered error not_running (exit 1): Start it first.", out)

    def test_models_list_figures_and_engine_fields(self):
        good = {"models": [{"name": "small", "kind": "llm", "default": True, "loaded": True,
                            "memory_gb": 7.1, "context_length": 4096, "busy": False,
                            "last_used": "2026-12-21T12:30:00+01:00"}],
                "figures": [{"label": "Model", "value": "7.1 GB", "help": "small is in memory."}]}
        code, out, _ = self.run_checker(self.make_tool(outputs=dict(GOOD_OUTPUTS, **{"models list": good})))
        self.assertEqual(code, 0, out)
        for bad, why in (
                (dict(good, figures=good["figures"] * 3), "figures: more than 2 item(s)"),
                (dict(good, figures=[{"label": "A label far too long", "value": "1"}]),
                 "figures[0].label: longer than 16 characters"),
                (dict(good, figures=[{"label": "Model", "value": "a value too long"}]),
                 "figures[0].value: longer than 14 characters")):
            shutil.rmtree(self.tmp / "tool")
            code, out, _ = self.run_checker(self.make_tool(outputs=dict(GOOD_OUTPUTS, **{"models list": bad})))
            self.assertEqual(code, 1)
            self.assertIn(why, out)

    def test_version_must_match_manifest(self):
        outs = dict(GOOD_OUTPUTS, version={"tool": "other", "version": "1", "contract": 1})
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertIn("differs from the manifest's id", out)

    def test_invalid_output_names_the_field(self):
        outs = dict(GOOD_OUTPUTS)
        outs["status"] = {"installed": "yes", "running": False, "message": "x",
                          "url": "http://127.0.0.1:1", "service": "loaded"}
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertRegex(out, r"FAIL fakectl status --json: installed: should be boolean")

    def test_server_status_needs_url(self):
        outs = dict(GOOD_OUTPUTS, status={"installed": True, "running": False, "message": "x"})
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertIn("url: missing (required for a server)", out)

    def test_ctl_may_not_be_the_install_script(self):
        folder = self.make_tool(dict(GOOD_MANIFEST, ctl="scripts/install.sh"))
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 1)
        self.assertIn("is the install script", out)
        self.assertNotIn("installing", self.calls(folder))

    def test_ctl_link_leading_outside_is_refused(self):
        folder = self.make_tool(dict(GOOD_MANIFEST, ctl="outside"))
        (folder / "outside").symlink_to("/bin/echo")
        code, out, _ = self.run_checker(folder)
        self.assertEqual(code, 1)
        self.assertIn("leads outside the tool's folder", out)

    def test_older_contract_says_update_this_tool(self):
        code, out, _ = self.run_checker(self.make_tool(dict(GOOD_MANIFEST, contract=0)))
        self.assertEqual(code, 1)
        self.assertIn("update this tool", out)

    def test_unknown_feature_warns(self):
        m = copy.deepcopy(GOOD_MANIFEST)
        m["features"].append("voices")
        code, out, _ = self.run_checker(self.make_tool(m))
        self.assertEqual(code, 0, out)
        self.assertIn("WARN manifest: feature 'voices' is unknown", out)

    def test_help_must_name_promised_commands(self):
        code, out, _ = self.run_checker(self.make_tool(help_text="usage: fakectl version status\n"))
        self.assertEqual(code, 1)
        self.assertIn("does not name: config, tokens, models, start, stop, restart", out)

    def test_exit_code_other_than_0_or_1(self):
        outs = dict(GOOD_OUTPUTS)
        outs["status"] = "echo '{\"installed\": true}'; exit 3"
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertIn("exit code 3", out)

    def test_action_needed_names_an_action_that_helps(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["actions"] = [{"id": "find", "title": "Find it", "args": ["find"], "for": "say"}, {"id": "other", "title": "Other", "args": ["other"]}]
        for needed, code in (({}, 0), ({"find": "Nothing answers."}, 0), ({"find": ""}, 1), ({"other": "Nothing answers."}, 1)):
            outs = dict(GOOD_OUTPUTS)
            outs["status"] = GOOD_OUTPUTS["status"] | {"action_needed": needed}
            got, out, _ = self.run_checker(self.make_tool(manifest, outputs=outs, help_text=HELP + " find other"))
            self.assertEqual(got, code, out)
            shutil.rmtree(self.tmp / "tool")

    def test_setup_needs_setup_needed(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["features"].append("setup")
        for extra, code in (({}, 1), ({"setup_needed": None}, 0), ({"setup_needed": "It needs a key."}, 0), ({"setup_needed": ""}, 1)):
            outs = dict(GOOD_OUTPUTS)
            outs["status"] = GOOD_OUTPUTS["status"] | extra
            got, out, _ = self.run_checker(self.make_tool(manifest, outputs=outs, help_text=HELP + " setup"))
            self.assertEqual(got, code, out)
            self.assertNotIn("setup", self.calls(self.tmp / "tool"))  # it asks questions: never run here
            shutil.rmtree(self.tmp / "tool")

    def test_update_back_needs_previous(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["features"] = sorted({*manifest["features"], "update", "update.back", "autoupdate"})
        words = "version status config tokens models start stop restart selftest update autoupdate logs"
        for previous, code in ((None, 1), ({"previous": None}, 0), ({"previous": {"saved": "2026-12-22T12:00:00", "newer": False, "changed": 3}}, 0),
                               ({"previous": {"newer": True}}, 1)):
            outs = dict(GOOD_OUTPUTS)
            outs["autoupdate status"] = {"enabled": False, **(previous or {})}
            got, out, _ = self.run_checker(self.make_tool(manifest, outputs=outs, help_text=words))
            self.assertEqual(got, code, out)
            shutil.rmtree(self.tmp / "tool")

    def test_accounts_and_clients(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["features"] += ["accounts", "clients"]
        words = HELP + " accounts logins refresh clients"
        login = {"name": "main", "state": "ok", "problem": None, "fix": None}
        new = {"id": "a", "name": None, "proposed": "alpha-a", "login": "main", "platform": "Alpha", "profile": "a", "state": "new",
               "problem": None, "fix": None}
        accounts = {"login_title": "Example account", "logins": [login], "accounts": [new]}
        clients = {"levels": [{"id": "full", "title": "Can publish", "publishes": True}], "accounts": [],
                   "clients": [{"name": "c", "level": None, "all_accounts": False, "accounts": [], "last_used": None}]}
        unnamed = {k: v for k, v in new.items() if k != "proposed"}
        for a, c, text, code in (
                (accounts, clients, words, 0),
                (accounts, clients, HELP, 1),
                (accounts | {"accounts": [new | {"note": "Mine."}, new | {"note": None}]}, clients, words, 0),
                (accounts, clients | {"clients": [clients["clients"][0] | {"account_levels": {"alpha-a": "full", "alpha-b": None}}]}, words, 0),
                (accounts, clients | {"clients": [clients["clients"][0] | {"account_levels": ["alpha-a"]}]}, words, 1),
                (accounts | {"accounts": [unnamed]}, clients, words, 1),
                (accounts | {"accounts": [new | {"fix": "open", "url": "http://example.invalid"}]}, clients, words, 1),
                (accounts | {"logins": [login | {"key": "secret"}]}, clients, words, 1),
                (accounts | {"notices": [{"id": "3h", "title": "3 hours", "minutes": 180}], "logins": [login | {"notice": "3h"}]}, clients, words, 0),
                (accounts | {"notices": [{"id": "3h", "title": "3 hours"}]}, clients, words, 1),
                (accounts, clients | {"publishing": {"allowed": False, "scheduled": None}}, words, 0),
                (accounts, clients | {"publishing": {"allowed": "no", "scheduled": 1}}, words, 1),
                (accounts, clients | {"levels": []}, words, 1)):
            outs = GOOD_OUTPUTS | {"accounts list": a, "clients list": c}
            got, out, _ = self.run_checker(self.make_tool(manifest, outputs=outs, help_text=text))
            self.assertEqual(got, code, out)
            shutil.rmtree(self.tmp / "tool")

    def test_sites_settings_and_engines(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["features"] += ["sites", "settings", "models.default", "models.engine"]
        words = HELP + " sites settings"
        site = {"name": "example", "site": "example.com", "account": "free", "state": "ok", "problem": None, "today": 0, "per_day": 40,
                "this_month": 1, "per_month": 5, "clients": []}
        setting = {"id": "clips.tags", "group": "Files", "title": "Tags", "help": "", "type": "list", "value": ["a"], "default": []}
        engine = {"id": "lmstudio", "name": "LM Studio", "installed": True, "chosen": True, "command": ["model-key"]}
        for s, t, e, text, expected in (
                (site, setting, engine, words, 0),
                (site, setting, engine, HELP, 1),
                (site | {"name": "-x"}, setting, engine, words, 1),
                (site | {"account": "trial"}, setting, engine, words, 1),
                (site | {"session": "secret"}, setting, engine, words, 1),
                (site, setting | {"value": "a"}, engine, words, 1),
                (site, setting | {"type": "choice", "value": "a", "default": "a"}, engine, words, 1),
                (site, setting | {"type": "integer", "value": True, "default": 1}, engine, words, 1),
                (site, setting | {"type": "text", "value": "a", "default": "", "choices": ["a"]}, engine, words, 0),
                (site, setting, engine | {"chosen": False}, words, 1)):
            outs = GOOD_OUTPUTS | {"sites list": {"sites": [s]}, "settings list": {"settings": [t]}, "models list": GOOD_OUTPUTS["models list"] | {"engines": [e]}}
            with self.subTest(site=s, setting=t, engine=e):
                code, out, _ = self.run_checker(self.make_tool(manifest, outs, help_text=text))
                self.assertEqual(code, expected, out)
                shutil.rmtree(self.tmp / "tool")

    def test_activity(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["features"].append("activity")
        entry = {"at": "2026-12-26T21:03:00-05:00", "client": "c", "action": "New entry", "account": None, "kind": "change",
                 "result": "ok", "reason": None}
        for entries, text, code in (([entry], HELP + " activity", 0), ([], HELP + " activity", 0), ([entry], HELP, 1),
                                    ([entry | {"due": "2026-12-30T17:00:00+00:00", "publishes": True}], HELP + " activity", 0),
                                    ([entry | {"text": "what was written"}], HELP + " activity", 1),
                                    ([entry | {"result": "maybe"}], HELP + " activity", 1)):
            outs = GOOD_OUTPUTS | {"activity": {"since": None, "entries": entries}}
            got, out, _ = self.run_checker(self.make_tool(manifest, outputs=outs, help_text=text))
            self.assertEqual(got, code, out)
            shutil.rmtree(self.tmp / "tool")

    def test_gallery_needs_saves_to(self):
        manifest = json.loads(json.dumps(GOOD_MANIFEST))
        manifest["features"].append("gallery")
        code, out, _ = self.run_checker(self.make_tool(manifest))
        self.assertEqual(code, 1)
        self.assertIn("saves_to: missing", out)
        shutil.rmtree(self.tmp / "tool")
        outs = dict(GOOD_OUTPUTS)
        outs["config"] = GOOD_OUTPUTS["config"] | {
            "saves_to": {"folder": "/tmp/fake/images", "clients": {"notes": "/tmp/notes"}},
            "keys": [{"name": "Backend key", "set": False, "command": ["backend-key"]}]}
        self.assertEqual(self.run_checker(self.make_tool(manifest, outputs=outs))[0], 0)
        shutil.rmtree(self.tmp / "tool")
        outs["config"]["keys"][0]["value"] = "secret"  # nothing but the listed fields
        self.assertEqual(self.run_checker(self.make_tool(manifest, outputs=outs))[0], 1)

    def test_text_after_json(self):
        outs = dict(GOOD_OUTPUTS)
        outs["config"] = "echo '{\"files\": [], \"settings\": {}}'; echo done"
        code, out, _ = self.run_checker(self.make_tool(outputs=outs))
        self.assertEqual(code, 1)
        self.assertIn("text after the JSON object", out)

    def test_slow_command_warns(self):
        folder = self.make_tool()
        old = check_tool.QUICK_SECONDS
        check_tool.QUICK_SECONDS = -1
        try:
            report = check_tool.Report()
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                check_tool.check_commands(folder, GOOD_MANIFEST, report, 15)
        finally:
            check_tool.QUICK_SECONDS = old
        self.assertFalse(report.failed, buf.getvalue())
        self.assertIn("WARN fakectl status --json: valid, but took", buf.getvalue())

    def test_not_installed_result_says_incomplete(self):
        code, out, _ = self.run_checker(self.make_tool(installed=False))
        self.assertEqual(code, 0)
        self.assertIn("Result: PASS, incomplete", out)

    def test_bad_timeouts_are_usage_errors(self):
        folder = self.make_tool()
        for value in ("0", "-1", "nan", "inf", "abc"):
            with self.subTest(value=value):
                code, _, err = self.run_checker(folder, "--timeout", value)
                self.assertEqual(code, 2)
                self.assertIn("--timeout needs", err)
        self.assertEqual(self.calls(folder), [])

    def test_usage_errors(self):
        code, _, err = self.run_checker(self.tmp / "nowhere")
        self.assertEqual(code, 2)
        self.assertIn("is not a folder", err)
        proc = subprocess.run([str(CHECKER)], capture_output=True, text=True)
        self.assertEqual(proc.returncode, 2)


if __name__ == "__main__":
    unittest.main()
