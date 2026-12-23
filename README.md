# Orion Playbook Toolkit

> **Vibe-coded by [Gérard Métrailler](https://www.orionplaybook.com) with Claude (Anthropic)** · [www.orionplaybook.com](https://www.orionplaybook.com)

> **⚠️ Disclaimer:** this software is provided **as is**, without warranty of any kind: no guarantee that it is useful, correct or fit for any purpose, and **no support** is offered. Use it at your own risk. See [LICENSE](LICENSE).

A native macOS app for four local AI tools. It gets them, installs them, starts and stops them, keeps
them up to date, manages their models, and gives each a page to use it from:

| Page | What it does | Tool |
|---|---|---|
| Voice | Speech to text, with who said what; text to speech | [tts-stt-voice-server](https://github.com/orionplaybook/tts-stt-voice-server) |
| Images | Make, edit and enlarge images | [image-gen-server](https://github.com/orionplaybook/image-gen-server) |
| Decisions | Yes/no, choice and score judgements about a text | [decision-mcp-server](https://github.com/orionplaybook/decision-mcp-server) |
| Benchmark | How fast your local LLMs run on this computer | [benchmark-local-llms](https://github.com/orionplaybook/benchmark-local-llms) |

The models run on your Mac. The internet is used to download tools, models and updates, and by
Benchmark to collect public scores. Take only the tools you want: each also works without the app,
for your own programs and AI agents.

## Requirements

- A Mac with Apple silicon and macOS 26 or later.
- Apple's Command Line Tools, a free download, to install the tools. The app offers to install them.
- For Voice: `ffmpeg` (`brew install ffmpeg`, with [Homebrew](https://brew.sh)).
- For Decisions: [LM Studio](https://lmstudio.ai), or another server for decision models. For
  Benchmark: LM Studio, Ollama or oMLX.
- Free disk space: about 9 GB for Voice and 35 GB for Images, models included. How much memory each model takes
  is in the tools' own READMEs.

## Install

1. Download the app from the [latest release](https://github.com/orionplaybook/orion-toolkit/releases/latest),
   open the disk image and drag **Orion Playbook Toolkit** to Applications. It is signed and notarized.
2. Open it, choose a tool in the sidebar and click **Get**. The first time, it asks which folder the
   tools go in.
3. The page then lists what the tool needs. Click **Install**; downloading its models can take a while.
4. Click **Give the app access**, so that the app can use the tool. It gets a token of its own, kept in your Keychain.

Tools you have already cloned are found when they are next to the app's own source folder. For one
anywhere else, choose its folder on its page.

**Default** shows only what is needed to use a tool. **Advanced**, at the top right, shows every option.

### Update

The app updates the tools, not itself: for a new version of the app, download it again.

### Uninstall

Voice, Images and Decisions each have a `scripts/uninstall.sh` (`--purge` also removes models, tokens
and logs); Benchmark needs none. Then delete the tools' folder and the app. In Keychain Access, the app's tokens are named
`com.orionplaybook.toolkit.token`.

## Build it yourself

This needs Xcode 26 or later (free; the Command Line Tools alone are not enough), and no developer account.

```bash
git clone https://github.com/orionplaybook/orion-toolkit.git
cd orion-toolkit
scripts/build-app.sh --open
```

The app is in `build/`. It is signed with your own certificate if you have one, else to run on this
Mac only; macOS then asks again for access to the Keychain after each build.

```bash
scripts/check.sh            # tests and build
scripts/check.sh --tools    # also checks each tool next to this folder against the contract
```

The code is Swift and SwiftUI: `Sources/OrionKit` has everything that is not user interface, and
`Sources/OrionToolkit` is the app. "Spec 0013" and the like in comments are the author's working notes,
which are not published.

## Add a tool of your own

A tool appears in the app when it follows the [tool contract](docs/TOOL-CONTRACT.md): a file named
`orion-tool.json` and a few commands that answer in JSON. `scripts/check-tool.sh FOLDER` checks one.

## Licence

MIT, see [LICENSE](LICENSE). The tools and the models have their own licences.
