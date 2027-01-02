# The Orion Playbook tool contract, version 1

What a tool must provide so the Orion Playbook Toolkit app can find it, install it, operate it and use
it. The app knows nothing about a tool beyond this contract, except the hand-made easy mode of
the tools it ships a section for. A tool that follows the contract appears in the app with its
setup, status, models and advanced mode without any change to the app.

`scripts/check-tool.sh FOLDER` checks a tool folder against this document.

## Contents

- [The parts](#the-parts)
- [The manifest](#the-manifest-orion-tooljson)
- [The ctl command](#the-ctl-command)
- [JSON output](#json-output)
- [Commands](#commands)
- [Tokens](#tokens)
- [Advanced mode: MCP](#advanced-mode-mcp)
- [Actions: commands the app can run](#actions-commands-the-app-can-run)
- [Long MCP jobs](#long-mcp-jobs)
- [Versions](#versions)
- [Where the app finds a tool's address](#where-the-app-finds-a-tools-address)
- [Adding a new tool](#adding-a-new-tool)
- [Changing a tool](#changing-a-tool)

## The parts

| Part | Where | Used for |
|---|---|---|
| Manifest | `orion-tool.json` at the tool's root | Finding the tool, naming it, knowing what it supports |
| `ctl` | an executable at the tool's root (`voicectl`, `imagectl`, `bench`...) | Everything operational: status, configuration, tokens, models, start, stop, update |
| Install script | named in the manifest, usually `scripts/install.sh` | First setup, before `ctl` can run |
| MCP endpoint | servers only, `/mcp` on the server's address | Using the tool; advanced mode is built from its tool list |
| HTTP routes | servers only | Anything MCP does not offer (for example speech output) |

The app never edits a tool's configuration files and never reads its token store. If the app
needs something, the tool gets a command for it.

## The manifest, `orion-tool.json`

Checked by [`orion-tool.schema.json`](orion-tool.schema.json). Example:

```json
{
  "contract": 1,
  "id": "voice",
  "name": "Voice",
  "summary": "Speech to text and text to speech, on this Mac.",
  "kind": "server",
  "repository": "https://github.com/orionplaybook/tts-stt-voice-server",
  "ctl": "voicectl",
  "install": {
    "script": "scripts/install.sh",
    "installed_when": ".venv/bin/python"
  },
  "features": ["status", "config", "tokens", "models", "models.discover", "models.add",
               "models.remove", "service", "selftest", "update", "logs"],
  "mcp": { "path": "/mcp" },
  "requires": { "macos": "26.0", "arch": "arm64", "commands": ["uv", "git"] },
  "memory_gb": { "typical": 3, "max": 12 }
}
```

| Field | Required | Meaning |
|---|---|---|
| `contract` | yes | The contract version the tool follows (an integer, see [Versions](#versions)). |
| `id` | yes | Short, stable, lowercase: `[a-z][a-z0-9-]*`, at most 32 characters. The app keys settings and Keychain items by it, so it never changes. |
| `name` | yes | What the app shows, at most 40 characters. |
| `summary` | yes | One sentence, at most 80 characters: the app shows it on one line under the tool's title and on its Home card, never cut short. |
| `kind` | yes | `server`: a background service with an address. `cli`: commands only, no service. |
| `repository` | yes | The public repository's `https://` URL, shown when the tool is not found. |
| `ctl` | yes | The `ctl` executable, relative to the tool's root. It stays inside the tool's folder (also after following links) and is not the install script. |
| `install` | no | `script`: what to run first (relative path, inside the tool's folder); `installed_when`: a relative path that exists once installed. The app decides "installed" from this path alone, because `ctl` may not run before the install. While an install the app started is running, or after one that failed or was stopped, the app shows the tool as not installed even if the path exists. Leave the object out for a tool that needs no install. |
| `features` | yes | What the `ctl` supports, from the list below. The app only offers what is listed. |
| `mcp` | servers with MCP | Says the server has MCP, and its usual `path` (`/mcp`). The address the app connects to is `mcp_url` from `ctl config --json`. `help` (optional): what the app writes beside a field of an MCP tool's form, in place of the schema's description, which is meant for agents: `"create_image.seed": "The same seed and prompt give the same image."`, or `"*.seed"` for every tool. At most 160 characters; `""` when the label already says it. `hide` (optional): fields the app leaves out, written the same way (`"decide_choice.id"`), for what only a program needs; only optional fields, which then keep their default. `advanced` (optional): the names of the MCP tools shown in Advanced mode only. `last` (optional): the names of those shown after everything else, the actions included. `forms` (optional): fields the app shows as something better than their schema says, written the same way (`"decide_choice.criteria": "options"`): `options` (rows of a name and its meaning; an object of strings), `levels` (rows in order, lowest first; a list of strings), or `questions` (typed questions; an object of `{type, instructions, criteria}`). `choices` (optional): values the app offers as a menu for a text field, written the same way (`"create_image.size": ["square", "16:9"]`); any other value can still be typed. `files` (optional): text fields that take the text of a file, written the same way, see [Text from a file](#text-from-a-file). `short` (optional): what the switch at the top of the page calls an MCP tool, in one or two words of at most 20 characters (`"list_recordings": "Recordings"`); everywhere else it keeps its title. |
| `requires` | no | `macos` (lowest version, `"26.0"`), `arch` (`arm64` or `any`), `commands` (programs that must be on the `PATH`). The app checks them before installing. |
| `memory_gb` | no | `typical` and `max` memory in use, for the app's memory view. |
| `actions` | no | Commands the app offers next to the MCP tools, see [Actions](#actions-commands-the-app-can-run). |

Unknown fields are an error for the checker, so a typo does not pass unnoticed. The app leaves
them out, and says on the tool's page that a newer app has more. So an *optional* field can be
added here without a new contract version; a field that an app cannot do without needs one. App
1.2.3 and older refuse a tool with a field they do not know. Unknown *features* are not an error:
the app ignores a feature it does not know, so a new optional feature does not need a new
contract version.

### Features

| Feature | The `ctl` supports |
|---|---|
| `status` | `status --json` (required for every tool) |
| `config` | `config --json` (required for `server` tools) |
| `tokens` | `tokens add NAME --json`, `tokens list --json`, `tokens revoke NAME` |
| `models` | `models list --json` |
| `models.discover` | `models discover --json [--kind K] [--days N] [--search TEXT]` |
| `models.add` | `models add NAME REPO [options]` |
| `models.remove` | `models remove NAME --yes`, `models clean --yes` |
| `models.load` | `models load NAME` |
| `models.unload` | `models unload NAME` |
| `models.default` | `models default NAME [--for USE]` |
| `models.rename` | `models rename NAME NEW` |
| `models.engine` | `models engine ID`, and `engines` in `models list --json` |
| `service` | `start`, `stop`, `restart` |
| `selftest` | `selftest` |
| `update` | `update`, `update --check [--json]` |
| `update.back` | `update --back`, `update --cleanup`, and `previous` in `autoupdate status --json` |
| `autoupdate` | `autoupdate enable [--weekday D] [--time HH:MM]`, `autoupdate disable`, `autoupdate status --json` |
| `logs` | `logs` (follows until stopped) |
| `gallery` | `saves_to` in `config --json`: the images it saves, for the app's gallery |
| `folders` | `folders list --json`, `folders add PATH --json`, `folders remove PATH --json`, each with `[--client NAME]` |
| `setup` | `setup`, and `setup_needed` in `status --json` |
| `accounts` | `accounts list|add|rename|move|remove`, `logins rename|remove` and `refresh`, each with `--json`; in Terminal, `logins add --names-later` and `logins key NAME`; with `notices`, also `logins notice NAME ID --json` |
| `clients` | `clients list --json`, `clients set NAME [--level LEVEL] [--accounts LIST] --json`, and the same two options for `tokens add` (needs `tokens`); with `publishing`, also `clients pause|resume --json` |
| `activity` | `activity --json [--limit N] [--client NAME] [--account NAME] [--reads]`; with `publishes`, also `--published` |
| `sites` | `sites list --json`, `sites set NAME --account paid|free [--per-month N] --json`, `sites signout NAME --json`, `sites remove NAME --json`; with a window of their own, `sites add NAME URL --account paid|free [--per-month N]` and `sites signin NAME` |
| `settings` | `settings list --json`, `settings set ID --value VALUE --json`, `settings reset ID --json` |

Every tool also supports `version --json` and `--help`, which are not listed as features.
`--help` prints usage, names every command the listed features promise, exits `0` and changes
nothing.

## The ctl command

- **Runs without a terminal.** The app runs it with no TTY, `NO_COLOR=1`, the user's login
  `PATH`, and the tool's root as the working folder. It never waits for input: a command that
  would ask a question fails with a message saying which option answers it. Only `setup`, the
  `command` of a key (`keys`), and `logins add` and `logins key` (`accounts`) ask questions: the app opens those in a
  Terminal window.
- **Secrets on standard input, never as arguments.** Arguments are visible to every process on
  the Mac. A command that takes a secret (a backend key, say) reads it from standard input.
- **Exit codes:** `0` done, `1` failed, `2` wrong usage. Before the install, `ctl` may fail
  (exit `1`, saying the install is needed): the app does not call it then.
- **Status is not a failure.** Once installed, `version`, `status`, `config`, `tokens list` and
  `models list` exit `0` with their normal object also when the service is stopped:
  `status` then says `"running": false`. Only a broken tool (unreadable configuration, say)
  answers them with an error.
- **Line by line.** Long commands (`install`, `update`, `selftest`, `models add`) print progress
  as whole lines as they go, so the app can show them live.
  A line such as `43% of 9.1 GB` is shown as a progress bar, and replaces the one before it.
- **Stoppable.** On `SIGINT` or `SIGTERM` a command stops cleanly, leaves nothing half-written,
  and exits within 10 seconds. `logs` follows until it gets one of them. `update` may take longer,
  to put the previous versions back: the app waits for it and never kills it. An action
  (`actions`) gets 60 seconds.
- **One change at a time.** A second `update`, `models add` or `models remove` while one runs is
  refused with one sentence.
- **Quick answers.** `version`, `status`, `config`, `tokens list`, `models list`, `accounts list`, `clients list`, `sites list`, `settings list` and `activity` answer
  within 10 seconds, also when the service is not running.

## JSON output

`--json` is an option of each command that has a JSON form (not a global one), given after
the command's words (`tokens list --json`); a tool may accept other places too. With `--json`, a
command prints **one JSON object on standard output and nothing else**.
Messages for people go to standard error. On failure it still prints one object, and exits `1`:

```json
{ "error": { "code": "not_running", "message": "The service is not running. Start it with: voicectl start" } }
```

Wrong usage that the argument parser catches still exits `2` (it stops before reading `--json`);
once a command has started, every failure under `--json` exits `1` with this object (a refused
combination of options gets code `usage`).

`code` is short and stable (`not_installed`, `not_running`, `exists`, `not_found`,
`memory_short`, ...); `message` is a full sentence the app can show as is. Sizes are in
gigabytes, as numbers. Times are ISO 8601 with a time zone. Paths are absolute.

The objects below list required fields; a tool may add its own fields only inside `details`.
The schemas are in [`schemas/`](schemas/).

### `version --json`

```json
{ "tool": "voice", "version": "1.4.0", "contract": 1 }
```

### `status --json`

```json
{
  "installed": true,
  "running": true,
  "url": "http://127.0.0.1:8100",
  "service": "loaded",
  "version": "1.4.0",
  "memory_gb": 2.9,
  "loaded_models": [ { "name": "kokoro", "memory_gb": 0.5 } ],
  "processes": [ { "name": "voice server", "pid": 41234, "role": "tool" } ],
  "message": "Running, 1 model in memory.",
  "runs_on": [ { "name": "Python", "version": "3.14.11" }, { "name": "MLX", "version": "0.32.5" } ],
  "details": {}
}
```

`installed`, `running` and `message` are required. `message` fits on one line of a card, about
45 characters at most, like the example; the address, versions and the like go in their own fields. `memory_gb` is the memory in use as well as the
tool knows it (measured, or the stated figure of the models it has loaded); `null` when unknown or
stopped. A `server` tool also gives `url` (where it
answers, also when not running) and `service`: `loaded` (its background agent is registered),
`not_loaded`, or `unknown`. `running` means the service answers its health route; a `cli` tool
sets it to `false`, and puts
what it reports about other programs (engines, their loaded models) under `details`.

`version` is the one in the tool's folder. A server also gives the one its running process answers with, as
`details.running_version` (optional). When the two differ, the app offers to update the server: it runs the
tool's `scripts/upgrade.sh` without arguments when there is one, else `ctl restart`. The app runs the same script after
it got a new version of the tool with `git pull`, also when the server is stopped: the script then leaves it stopped.

`runs_on` (optional) names what the tool runs on, as installed, also while it is stopped: Python, and
what does its main work. Four at most, the most important first; the app shows them on one line.

`setup_needed` (with the feature `setup`) is one sentence saying what the tool still needs from its user
and `setup` would settle, such as "LM Studio needs an API token.", or `null`. The app shows it with a
button that runs `setup` in Terminal. Another program that is merely stopped is not a missing setup, and
neither is something optional. `setup` can be run again at any time, and does not ask for what it has.

`action_needed` (optional) names the [actions](#actions-commands-the-app-can-run) with `for` that are needed now, each with one or two
sentences that say why: `{"search-setup": "No search program answers at http://127.0.0.1:8888."}`. Empty or left out: none.

`processes` (optional) lists the running processes that make up the tool, so the app can show
their memory and CPU: `name` (short, for people), `pid`, and `role`, `tool` for the tool's own
process (its server) or `engine` for a program on this Mac that does the work for it (LM Studio
serving the decision model, an engine the benchmark measures). Take the process id from the
service manager (`launchctl print`), the server's own answer, or the process listening on a
known local port; never guess by name. List only running processes; leave out an engine on
another machine; never let finding one slow `status` by more than a second (leave it out
instead). The app measures; the tool does not report memory or CPU here. It adds up each listed process
and all the processes it started (LM Studio, for example, keeps its models in child processes),
using the memory footprint, which counts the memory a model holds on the GPU. So list the
parent; a listed process that is a child of another listed one is counted once. When several
processes listen on one port, list each under the same `name`: the app adds up entries that
share a name into one figure.

### `config --json`

```json
{
  "url": "http://127.0.0.1:8100",
  "mcp_url": "http://127.0.0.1:8100/mcp",
  "files": ["/path/to/config.toml", "/path/to/config.local.toml"],
  "settings": { }
}
```

`files` lists the configuration files in the order they apply. `settings` is the effective
configuration, shown read-only in advanced mode; it never contains a secret, only whether one is
set (`"api_key": "set"`).

Two optional fields:

```json
{
  "files": ["/path/to/config.toml"],
  "settings": { },
  "saves_to": { "folder": "/Users/you/Pictures/image-gen", "clients": { "notes-app": "/Users/you/Notes/Images" } },
  "keys": [ { "name": "Backend key", "set": true, "file": "/path/to/backend.key", "command": ["backend-key"] } ]
}
```

`saves_to` (required with the feature `gallery`) says where the tool saves what it makes: `folder` for
every client, and `clients` for those, by token name, with a folder of their own. The app looks only in
the folder of its own token.

`keys` lists the secrets the tool needs for another program: a `name` for people, whether it is `set`,
the `file` it is kept in, `problem` (one sentence, when it is there but cannot be used) and `command`,
the `ctl` words that store it, asking for it without showing it. Never the key, nor a part of it. The
app shows this, opens the command in Terminal, and never asks for a key itself.

### `tokens add NAME --json` and `tokens list --json`

```json
{ "name": "orion-toolkit", "token": "vs-EXAMPLE-not-a-real-token" }
```

```json
{ "tokens": [ { "name": "orion-toolkit", "created": "2026-12-20T15:00:00+01:00" } ] }
```

`tokens add` with a name that exists fails with code `exists`. `tokens list` never shows a token. `own` (optional): `true`
for a client that the tool made for itself, such as for its self-test; the app says so before it removes it.

The app shows the clients in a tab of every tool with `tokens`: who has a token, **Add client…** and **Remove…**. With the
feature `clients` it also shows what each one may do. A new token must work at once, without a restart.

### `models list --json`

```json
{
  "models": [
    {
      "name": "kokoro",
      "kind": "tts",
      "repo": "mlx-community/Kokoro-82M-bf16",
      "revision": "a71e4d38b2",
      "default": true,
      "loaded": false,
      "size_gb": 0.4,
      "memory_gb": 0.5,
      "aliases": ["tts-1", "tts-1-hd"],
      "description": "Fast, natural voices in English and French.",
      "licence": "Apache-2.0",
      "removable": false
    }
  ]
}
```

`name`, `kind` and `default` are required. `kind` is the tool's own word (`stt`, `tts`,
`image`, `upscale`, `decision`, `llm`...). `removable` is `true` for models `models remove` can
take out: never a default model, nor one the tool cannot do without. The app shows Remove only for
these, and `models remove` refuses the others anyway.

For a tool with `models.unload`, the app shows Unload for each model whose `loaded` is `true`, and with
`models.load` it shows Load for each one whose `loaded` is `false` and which has a `size_gb` (it is
downloaded). Neither is shown when `details.device` (optional) names another computer that has it.

For a tool with `models.default`, `can_default` (optional) lists what a model could become the default
for: `[ { "title": "transcription" } ]`, or, when the tool has more than one default,
`[ { "for": "create", "title": "new images" }, { "for": "edit", "title": "edits" } ]`. The app shows
Make Default, as a menu when there are several, and passes `for` as `--for`. `title` completes the
sentence "the default for ...". Empty or absent: no button, as for the model that is the default already.

`default_titles` (optional) lists what a model is the default for now, in the same words:
`["new images", "edits"]`. The app shows "Default for new images and edits" beside its name; without
the field, a model whose `default` is `true` shows "Default".

The app shows a model's `repo` below its name, with a link to its page on Hugging Face, and its `revision` in the help.

For a tool with `models.add`, an optional top-level `available` lists the models that come with the tool
but are not installed: `[ { "name": "upscaler", "repo": "org/Model", "kind": "upscale", "size_gb": 7.3,
"licence": "Apache-2.0", "note": "Enlarges an image." } ]`. The app offers to add each one, with
`models add NAME REPO`.

For a tool with `models.rename`, the app shows Rename for each model whose `renamable` is `true`: those
the user added, not those that came with the tool.

An optional top-level `unused` lists downloads of the tool that no model uses any more, for example
`[ { "repo": "mlx-community/Old-Model", "size_gb": 1.2 } ]`: exactly what `models clean` deletes. The
app offers to free that space.

For a tool that serves models through an LLM engine, an optional top-level `engines` lists those it can use:

```text
"engines": [ { "id": "lmstudio", "name": "LM Studio", "installed": true, "chosen": true, "problem": "LM Studio needs a token.", "command": ["model-key"] },
             { "id": "ollama", "name": "Ollama", "installed": true, "chosen": false } ]
```

The models are those of the engine that is chosen. When two or more are installed, or the chosen one is not, the app shows a
menu that runs `models engine ID` (feature `models.engine`); each engine keeps its own default. `problem` (optional): one sentence, when the chosen
engine cannot be used; `command` (optional): the `ctl` words that settle it by asking for a key, which the app opens in Terminal.
A model's `problem` (optional) is one sentence about it, such as a default that the engine no longer has. When the engine does not
answer, list the default alone, with `loaded` and `size_gb` as `null`.

The app shows the models in a tab of its own for a tool with `models` and at least one of
`models.discover`, `models.add`, `models.remove` and `models.default`; an MCP tool named `list_models` or `models` is
then left out of the page.

`used_by` (optional) names the MCP tools and the `actions` whose `model` this model can be, for
example `["transcribe_file"]`; `[]` when none can take it. Without the field the model fits them
all. The app shows a parameter named `model` as a menu of the models that fit; an
action's menu also offers "Other…", for an alias or part of a name. `default_for` (optional) names
those among them that use this model when none is given; the app then says which model the default
is. The `description` of the chosen model is shown under the menu.

A model's `details` may have `choices` (optional): by the name of a `string` param of the actions
that take this model, the values it accepts, for example
`{ "voice": { "named": ["bella"], "own": ["af_bella", "af_heart"] } }`: `named` for those the user set
up, `own` for those the model comes with. The app then shows that param as a menu that follows the
chosen model, with "Default" and "Other…".

An optional top-level `earlier` lists models that are no longer there but that some commands still
take, such as those tested before: `[ { "name": "...", "used_by": ["show"] } ]`, with `used_by` as
above. The menus show them in a group of their own, "Tested earlier", after the models there now.

For a model in memory, `memory_gb` is the memory it takes now, and three optional fields say how
it is loaded: `context_length` (the context it was loaded with), `busy` (answering a request now)
and `last_used` (ISO 8601 time). Each is `null` or absent when the tool cannot tell; a tool that
serves models through an LLM engine asks the engine (`lms ps --json` for LM Studio, `/api/ps`
for Ollama).

An optional top-level `figures` list holds at most two of the tool's own figures, which the app
shows on the tool's card and page, as they are:

```text
"figures": [ { "label": "Model", "value": "7.1 GB", "help": "clef-flash is in memory: context 4,096, idle, last used 12:30." } ]
```

`label` is at most 16 characters, `value` at most 14 and `help` (a tooltip) at most 200. The app
asks for `models list` every 5 minutes, so these figures should be about what changes slowly:
which model is loaded, how many have been benchmarked.

### `models discover --json`

```json
{
  "candidates": [
    {
      "repo": "mlx-community/New-Model-4bit",
      "kind": "tts",
      "updated": "2026-12-18T09:00:00+00:00",
      "licence": "apache-2.0",
      "size_gb": 1.2,
      "supported": true,
      "note": "Family supported by the installed engine."
    }
  ]
}
```

`repo` and `kind` are required. `supported` says whether the tool expects to run it; the app offers
no Add when it is `false`, and puts those last. When `--search` is given, include the matches the
tool cannot run, with `supported: false` and the reason in `note`: the user asked for them by name. `name` (optional) is the name the model will have when that is not for the
user to choose; without it the app asks for one. `details` may have `configured` (already one of the
tool's models) and `downloaded`.

### `update --check --json`

```json
{
  "changes": [ { "what": "package", "name": "uvicorn", "old": "0.40.0", "new": "0.41.0", "released": "2026-12-08" } ],
  "waiting": [ { "what": "package", "name": "numpy", "old": "2.5.0", "new": "2.5.1", "released": "2026-12-19" } ],
  "problems": [],
  "note": null,
  "held": [ { "what": "runtime", "name": "Python", "current": "3.14.11", "available": "3.15.3", "released": "2026-12-12" } ]
}
```

`changes` is what `update` would install now; `what` is `runtime`, `package` or `model`. `waiting` is what
is still too young, or tied to a package that is. `problems` says why an update would refuse to install. `held` (optional) is what is
newer and old enough, but `update` never installs by itself, because someone has to decide and test it:
a new minor version of Python (`runtime`), or a package's release beyond the limit the project sets
(`package`).

### `folders list --json`

For a tool that looks for files in folders its user chooses:

```json
{
  "folders": [ { "path": "/Users/you/Recordings", "removable": true, "note": null } ],
  "shared": true,
  "used_by": "list_recordings"
}
```

The folders the client `--client NAME` (a token name) may read. `shared`: every client without folders of its own
reads these too, which the app says before one is added. `used_by`: the MCP tool under whose form the app shows
them. `note`: one sentence about a folder, when it has gone or may not be readable. `removable`: false for one the
app only shows. `folders add PATH` and `folders remove PATH` answer the same object, with `changed`: true when the
tool must restart to use it. They write to the tool's own local settings and never delete a file. A folder as wide as
the home folder is refused.

### Text from a file

For a text field of an MCP tool that takes a whole document, `mcp.files` in the manifest names the command that lists the
files to offer:

```text
"files": { "translate_page.clipping": { "list": ["clippings"], "extensions": ["md", "txt"], "or": "url" } }
```

The app runs the command in `list` with `--limit 25 --json`, shows its files as a menu, "None" first and "Other…" last, reads the
one that is chosen and sends its text. So the MCP tool gets text, as from any client, and no client gets a right to read files.
`extensions` (optional) limits the window of "Other…". `or` (optional) names the text field that can be filled in instead, when
exactly one of the two is needed: the app then shows both in Default mode too. A file may have 4 MB, so the server must
accept a request of 5 MB. The command only reads, is quick, and answers, newest first:

```json
{
  "files": [
    { "path": "/Users/you/Clippings/A title.md", "title": "A title", "detail": "2026-12-31 · example.com",
      "saved": "2026-12-31T10:00:00-05:00" }
  ]
}
```

`title` and `detail` are one line each; `detail` (optional) tells files with the same title apart. With no files, the list is empty.

### `accounts list --json`

For a tool in front of several accounts of an online service. A *login* is one account there, with its key; an *account* is
one profile in it, under the name that clients use:

```json
{
  "login_title": "Example account",
  "logins": [
    { "name": "main", "state": "ok", "plan": "Basic", "used": 4, "limit": 10,
      "checked": "2026-12-25T15:00:00-05:00", "problem": null, "fix": null,
      "usage": { "windows": [ { "label": "1 hour", "left": 147, "resets": "2026-12-25T15:08:00-05:00" } ],
                 "low": false, "seen": "2026-12-25T15:00:00-05:00" } }
  ],
  "accounts": [
    { "id": "a1", "name": "alpha-alice", "login": "main", "platform": "Alpha", "profile": "alice",
      "state": "ok", "problem": null, "fix": null },
    { "id": "a2", "name": null, "proposed": "beta-alice", "login": "main", "platform": "Beta", "profile": "alice",
      "state": "new", "problem": null, "fix": null }
  ]
}
```

It never asks the service, so it answers at once. `login_title` words the button: "Add Example account…". `state` is `ok` or
`attention` for a login, and `ok`, `new`, `hidden`, `attention` or `gone` for an account. Clients see neither a new account,
which has a `proposed` name, nor a hidden one. `problem`: one sentence. `fix` says what settles it: `key` (the app opens
`logins key NAME` in Terminal), `open` (the app opens `url`, `https` only), or `null`. `usage` (optional): how many requests the
service still allows this login, for each of its time windows, as it last said; `low` when few are left.

`note` (optional) is what the owner tells the clients about an account: text, or `null` for none. The app offers **Note…** when
the field is there, and runs `accounts note NAME --text=TEXT`, where an empty text removes it. The tool passes the note on to
the clients that may use the account, and refuses one that is too long. A note never changes what a client may do.

`notices` (optional, beside `logins`): how far ahead clients must schedule, as choices from short to long, each `{"id": "3h", "title":
"3 hours", "minutes": 180}`. Each login then has `notice`, the ID of the one it has, or `null` when it cannot be read. The app runs `logins
notice NAME ID`; for a shorter one it first runs it with `--dry-run`, shows the message and asks, as for `remove` below.

- `accounts add ID --as NAME` shows an account that has no name yet, or a hidden one, to clients; `accounts rename OLD NEW` keeps what clients may do.
- `accounts move NAME --login LOGIN`, with the ID of an account there, gives the name to a new or hidden account without a name, of the same
  platform, in another login. It is for Terminal: the app does not offer it, because clients would go on using the name for
  whatever is behind it now. A different profile is refused with the code `other_profile`, unless `--other-profile` is given.
- `accounts remove NAME` hides an account, or forgets one that is `gone`.
- `logins rename OLD NEW`; `logins remove NAME` deletes the login's key and accounts from this Mac.
- `refresh [--login NAME]` asks the service again, within 2 minutes: `{"new": [], "changed": [], "gone": [], "failed": []}`,
  with names in the first three and `{"login", "message"}` in the last. It fails when no login could be asked.

The others answer `{"name": NAME}`. `move` and both `remove` take `--dry-run`, which changes nothing and answers
`{"dry_run": true, "message": TEXT}`: the app shows that text and asks, then runs the command with `--yes`. Nothing here is
changed in the service itself. In Terminal, `logins add --names-later` asks for a name and the key and leaves the accounts as
new. A key is stored only once it works, and is never shown.
No name and no ID starts with `-`: the app passes them on as they are.

### `clients list --json`

For a tool that lets each client do more or less, and with some accounts only:

```json
{
  "levels": [
    { "id": "read", "title": "Can only read", "description": "Reads what is there.", "publishes": false },
    { "id": "full", "title": "Can publish", "description": "Also publishes.", "publishes": true }
  ],
  "accounts": [ { "name": "alpha-alice", "state": "ok" } ],
  "clients": [
    { "name": "my-agent", "level": "read", "all_accounts": false, "accounts": ["alpha-alice"],
      "created": "2026-12-25T15:00:00-05:00", "last_used": null }
  ]
}
```

A client is a token of `tokens list`. `levels` go from the one that allows least to the one that allows most. `publishes`: the app asks,
with the level's `description`, before it raises a client to that level from a lower one. `level` is `null` for
a client that may do nothing. `all_accounts` includes those added later. `clients set` answers the same object and applies from
the client's next request; `--accounts` is `all`, names with commas, or empty for none. `tokens add` without these options
gives the lowest level.

`accounts_title` (optional, in the plural): the tool's own word for its accounts, such as `"sites"`; the menus then say "All sites".
A client's `own` is as in `tokens list`. With one level only, the app shows none.

`account_levels` (optional): the level of each account that has another one than `level`, by name, `null` for no access. `level`
is then the lowest one, which an account added later gets. With this field the app also runs `clients set NAME --account ACCOUNT
--level LEVEL`, for one account; `--level` without `--account` sets all of them.

`publishing` (optional): `{"allowed": true, "scheduled": 2}`, the owner's switch over all clients, and how many items that they
scheduled are still to go out (`null`: not known). `clients pause` sets `allowed` to `false`: from the next request on, and for requests
that wait, no client can do more than the highest level that does not publish. `clients resume` gives each what it had. Both answer the
same object as `clients list`. A switch that cannot be read counts as off.

### `sites list --json`

For a tool that reads websites with the sign-in of its owner:

```json
{
  "sites": [
    { "name": "example", "site": "example.com", "account": "free", "state": "ok", "problem": null,
      "today": 2, "per_day": 40, "this_month": 3, "per_month": 5, "clients": ["my-agent"] }
  ]
}
```

`name` is the short name clients are given the site under: no spaces or commas, and no `-` first. `account`: `paid`, or `free` for one with a number of
articles a month, which then has `this_month` and `per_month`. `state` is `ok`, `attention` (the sign-in seems to have ended),
`resting` (nothing more is read for now) or `signed_out`; `problem` is one sentence about it. `today` and `per_day`: pages read,
and the most a day. `clients`: who may use it.

`sites add` and `sites signin` open a window of the tool's own, where the owner signs in; they end when it is closed, and a stop
closes it: a site that was being added is then not kept. The app never sees a password or a session. `sites signout` deletes the
session and keeps the site; `sites remove` deletes both, and the clients' right to use it. The app asks before these two. They
and `sites set` answer the new list, and apply from the next request on.

### `settings list --json`

For a tool whose settings can be changed in the app:

```json
{
  "settings": [
    { "id": "clips.folder", "group": "Files", "title": "Folder", "help": "New files go here.", "type": "folder",
      "value": "/Users/you/Clippings", "default": "/Users/you/Documents/Clippings" },
    { "id": "pages.per_day", "group": "Pages", "title": "Pages a day", "help": "", "type": "integer",
      "value": 40, "default": 40, "min": 1, "advanced": true }
  ]
}
```

The app shows them by `group`, in this order. `title` has at most 40 characters and `help` 160. `type` is `text`, `boolean`, `integer`, `choice`
(one of `choices`), `folder` (a path) or `list` (texts). A `text` may have `choices` too: the app offers them, and any other
value can be typed. `min` is for an `integer`. `advanced: true` keeps a setting out of Default mode. `default` is what
`settings reset ID` goes back to. Never list a key, a token or a port.

`settings set ID --value VALUE` takes a text as it is, a `boolean` as `true` or `false`, and a `list` as JSON. It and `settings
reset` write only that setting, to the tool's own local file, and answer the new list. A value that is refused changes nothing, and
the message says why: the app shows it at the setting. When the server runs, the app then offers a restart.

### `activity --json`

What the clients did, newest first, for a tool that keeps a record of it:

```json
{
  "since": "2026-12-26T09:00:00-05:00",
  "entries": [
    { "at": "2026-12-26T21:03:00-05:00", "client": "my-agent", "action": "New entry", "account": "alpha-alice",
      "kind": "change", "result": "ok", "reason": null }
  ]
}
```

`since`: how far back the record goes, or `null`. `action` and `reason` are words for a person, a few each. `kind` is `change` or
`read`; `result` is `ok`, `refused`, `failed`, or `unknown` when nobody can tell whether it was done. A read that worked is listed
only with `--reads`. `times` (optional): how often the same refusal or failure came, when it is listed once. The command asks no service and never shows what was written.

`publishes` (optional): `true` when something became public through it, will, or may have. The app shows a Mac notification for each new
entry that has it, with the client, the action, the account and `due`; it reads them with `activity --published`, which lists only those. `due` (optional): when a scheduled item goes out. `page`
(optional, beside `entries`): `{"title": "Open Example", "url": "https://..."}`, the service's page where such an item can be stopped.

### `autoupdate status --json`

```json
{
  "enabled": true,
  "weekday": "sun",
  "time": "02:30",
  "last": { "finished": "2026-12-20T02:34:10+01:00", "result": "updated", "ok": true, "changed": 3, "error": null },
  "previous": { "saved": "2026-12-20T02:34:08+01:00", "newer": false, "changed": 3 },
  "held": []
}
```

`last` is the last `update`, whoever started it, or `null`. `result` is the tool's own word (`updated`,
`up-to-date`, `rolled-back`, `went-back`, `failed`...); the app goes by `ok`. `previous` (with the
feature `update.back`) is the version `update --back` returns to, or `null`: when it was saved, how many
versions differ from today's, and `newer` when it is the one that was left by going back. `held` (optional) is what that update found,
as in `update --check --json`, without what has been installed since; answer it without a network request.

## Commands

The app shows the plain output of these as they run:

| Command | Notes |
|---|---|
| `install` script | Runs from the tool's root. No `sudo`. Idempotent: a second run repairs, never breaks. |
| `start`, `stop`, `restart` | Return once the service has started or stopped, or after at most 60 seconds with exit `1`. |
| `selftest` | Exit `0` when every check passed. |
| `update [--check]` | `--check` changes nothing and says what would be updated. If anything fails, the previous versions come back. |
| `update --back` | Returns to the version before the last update without a download, restarts, and turns the weekly update off, or the same versions would come back. A second time returns to the newer one. If the self-test fails, nothing has changed. |
| `update --cleanup` | Deletes downloads that neither this version nor the previous one needs. Every successful `update` ends with it. |
| `models add NAME REPO` | Downloads and pins the model, then adds it to the tool's own local settings, so that a stop leaves nothing half done (never to a file the repository tracks); `--json` prints the added model as one object, shaped like one item of `models list`'s `models`. |
| `models remove NAME`, `models clean` | Never remove a default model. A model in memory leaves it first; while it works, the removal is refused with one sentence. `clean` only deletes what the tool itself downloaded. Without a terminal they need `--yes`. |
| `models load NAME` | Returns once the model is in memory. It then stays as long as after any use. Exit `0` when it was there already; when memory is short it fails with one sentence and loads nothing. |
| `models unload NAME` | Gives the model's memory back now, a default model's too, without a question: its next use loads it again. Exit `0` when it was not in memory; refused with one sentence while the model works. |
| `models default NAME [--for USE]` | Written to the tool's own local settings, and used after a restart. Other names that meant the old default (such as `tts-1`) follow, so that the old one can then be removed. Exit `0` when it was the default already. |
| `models rename NAME NEW` | Changes the name in the tool's own local settings, and everything there that refers to it; no download. Used after a restart. The old name is then unknown. |
| `logs` | Follows the service log until stopped. |

## Tokens

A tool with `tokens` refuses every request without a valid token except its health route. The
app sends it as `Authorization: Bearer <token>`, to the HTTP API and to MCP alike. `tokens add`
shows a token once, at creation; the tool keeps only a hash, so it can never show it again.

The app is one consumer, named `orion-toolkit`, on every tool that has `tokens`. It runs
`tokens add orion-toolkit --json` once, reads the token from that output, keeps it in the Keychain
under the tool's `id`, and never writes it to a file or a log. If the Keychain item is lost, the
app asks before running `tokens revoke orion-toolkit` and adding it again.

## Advanced mode: MCP

A `server` tool with `mcp` gets its advanced mode from MCP: the app calls `tools/list` and
builds one form per tool from its `inputSchema`. So:

- Every option a user should reach is a parameter of an MCP tool, with a `description` a person
  can read, and `enum`, `minimum`, `maximum` and `default` where they apply.
- A file input is a `string` whose description says it takes a path. If the server cannot read
  a path the app gives (it answers `path_not_allowed` or `file_unreadable`) and the tool has an
  MCP tool named `prepare_upload`, the app uploads the file through it and passes the value it
  returns instead.
- Results the app shows by their type: text, images (MCP image content or a `file` path), and
  JSON for the rest. Three shapes of JSON are shown to be read, with the JSON itself in Advanced mode only:
  - **A list:** `results`, each with a `title` and an `http` or `https` `url`, and optionally `site`, `published`, `authors` (a text or a
    list), `journal` and `excerpt`.
  - **A text:** `markdown`, or `summary` with a list `points`; optionally `title`, `source`, `author` and `published`.
  - Both may have a `note`, and a text `hidden_instructions: true`, which the app shows as a warning. Everything is shown as plain text.
- A `transcript` or a `markdown` may come in parts: with `job_id` and `next_offset`, the app asks the job tool for the next part, with
  `job_id` and `offset`, until there is no `next_offset`, and shows the whole.

## Actions: commands the app can run

A tool can list actions in its manifest; the app shows each one next to the MCP tools, with a form.
Default mode asks only for what is required and runs with the tool's defaults; Advanced mode shows
every option. `advanced: true` keeps an action out of Default mode. `title` is its name, so keep it to two or three words;
`short` (optional) is what the switch calls it, in one or two words of at most 20 characters;
`description` (optional, one sentence) is the heading of its form. A `cli` tool lists its main commands. A `server` lists only
what its `ctl` does that its MCP tools do not (speaking text aloud, unloading a model): MCP tools
are already shown, and an admin command listed here stays out of reach of the agents that use
MCP.

```json
"actions": [
  {
    "id": "run-next",
    "title": "Run next",
    "description": "Benchmark the next model that is not benchmarked yet.",
    "args": ["run", "--next"],
    "long": true
  },
  {
    "id": "show",
    "title": "Show results",
    "description": "Show the latest results of one model.",
    "args": ["show"],
    "params": [
      { "name": "model", "title": "Model", "type": "string", "required": true, "positional": true }
    ]
  }
]
```

`args` go to the `ctl` as given. Each param becomes `--name value` (or, with `positional`, the
value alone, after `args` and in the order listed); a `boolean` param becomes `--name` when true;
an empty optional param is left out. `type` is one of:

| Type | The app shows |
|---|---|
| `string` | A text field, or a menu when `choices` lists the allowed values. |
| `integer`, `number` | A number field. |
| `boolean` | A switch. |
| `file` | A path field with Choose…, for an existing file (`extensions` limits the panel). |
| `save` | A path field with Save As…, for a file the command writes (`extensions` offers the types). When the command ends, the app shows that file: a picture, a sound to play, Show in Finder. With `always: true` the app gives a temporary file when the field is left empty, plays the sound (or shows the picture) when the command ends, and offers to play it again and to save it. |

`for` (optional) is the name of an MCP tool that the action gets ready, such as by finding a program it needs. The action then has no place of its
own in the switch: its form is on that tool's page, with every option, and only while `action_needed` in `status --json` names it. After it
worked, the app reads the status again and offers to restart a running server.

The output is shown live, with a Stop button; `long: true` says the command usually takes more
than a few seconds. An action never waits for input: its `args` include the tool's own "don't
ask" option where it has one (`--no-input`, say), and a positional value the command would
otherwise read from its input is `required`.

## Long MCP jobs

An MCP tool that may take longer than a call should wait answers `{"job_id": ..., "status":
"running"}`, with an optional `next` (a sentence for the person) and `progress`. The server then
has one tool whose only required parameter is `job_id` (`get_image`, `get_transcript`): the app
calls it until `status` is `done` or the call fails, passing on the first call's arguments that
this tool also takes (`format`). A long `transcript` may come in pages: `next_offset` is the
`offset` to ask that tool for next, and the app reads them all. A server with `prepare_upload(path)`
(answering `upload_url` and `file`) lets the app send a file the server cannot read itself, after
`[path_not_allowed]` or `[file_unreadable]`.

## Versions

The contract's version is one integer, used in three places that move together: the table
below, the `contract` field of each tool's manifest and `version --json`, and the range the app
and the checker support (`SUPPORTED_CONTRACTS` in `scripts/check_tool.py`).

`contract` is an integer. It goes up when a required field, command or output changes or is
removed, or when a new one becomes required. Adding an optional feature, action, manifest
field or `details` field does not change it.

The app supports a range of contract versions. For a tool above that range it shows "This tool
needs a newer version of the app"; below it, "Update this tool"; in both cases only the tool's
setup card works. This document's history lists what each version changed:

| Version | Changes |
|---|---|
| 1 | First version. |

## Where the app finds a tool's address

From `ctl config --json`: `url` for the HTTP API, `mcp_url` for MCP. Never from a port the app
or the manifest assumes, because a tool's local settings can move it. `status --json` repeats
`url` so the status card can show it; the two always agree.

## Adding a new tool

1. Write `orion-tool.json` at the tool's root, with a new `id`.
2. Give its `ctl` `--help`, `version --json` and `status --json`, then each feature you list. Follow
   [The ctl command](#the-ctl-command) and [JSON output](#json-output).
3. If it is a server with MCP, check its tool descriptions read well as form labels.
4. List as `actions` its main commands if it has no MCP, or what its CLI does that MCP does not.
5. Run `orion-toolkit/scripts/check-tool.sh path/to/tool` until it shows no FAIL.
6. In the tool's README, add a short "Orion Playbook Toolkit app" section linking here and naming the
   contract version.
7. Add it to the app's list of known tools, `Sources/OrionKit/Catalog.swift`, with its folder's name (the app looks
   for it in `../<folder>`), its icon, its `kind` and the words people may search for. Without that, a tool next to
   the others is still found, with a plain icon; one elsewhere needs its folder chosen in the app's Settings.
   Its `kind` decides its group in the app: Servers or Utilities.
8. Optionally, write an easy-mode section in the app (a spec of its own).

## Changing a tool

Before changing a tool's `ctl`, outputs or MCP tools:

- **A new option or MCP parameter:** nothing to do; the app picks it up. Give it a description.
- **A new feature** (say, `models.discover`): implement it, add it to `features`, run the
  checker.
- **A changed or removed command, field or output:** that is a contract change. Change this
  document and its schemas first and add a row to the table under [Versions](#versions); then
  raise `contract` in the app's supported range, then in each tool's manifest and
  `version --json`. Run the checker on every tool.
- **A new optional field:** in an output, inside `details`. In the manifest, first in this document, the schema and the app, then in
  the tool; publish the app before the tool.
- **The tool's own version:** every change to a tool that its users get raises the last number of its
  version (`0.2.0` to `0.2.1`), once per commit that changes it, in every place the tool writes it. The
  app shows it in Details, so people can tell which version they have.
- **The tool's README:** keep its "Orion Playbook Toolkit app" section current: the contract version,
  and any command the app uses that the README documents.
- **Every change:** run `check-tool.sh` on the tool before committing it.
