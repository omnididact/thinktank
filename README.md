<p align="center"><img src="docs/media/icon.png" width="112" alt=""></p>
<h1 align="center">Thinktank</h1>
<p align="center">Turn a rough idea into clear decisions, then hand it to an AI to build.<br>A free, open source Mac app that runs on the AI you already have.</p>
<p align="center">
  <a href="https://github.com/omnididact/thinktank/releases/latest">Download</a> ·
  <a href="docs/guide.md">Guide</a> ·
  <a href="docs/development.md">Develop</a> ·
  <a href="SECURITY.md">Privacy and security</a>
</p>

![Typing an idea and answering questions while the map grows](docs/media/grow.avif)

Type an idea. Thinktank maps the questions, options, limits and risks around it, and asks you one plain question at a
time. You click answers, the map grows from each one, and a short brief sharpens beside it. When nothing is left open,
you get a build brief any AI can work from.

## What it does

### It shows what your choices cause

Picking one thing often forces another. Orange means a choice needs a decision; red means two choices can't both hold.

![A picked option that requires another decision](docs/media/dependency.avif)

### It argues with you

**Roundtable** picks the specialists your idea needs, and they debate it one at a time while you watch. One always argues
against it. Where they split, you get the question. If you have several AIs signed in, each seat can run on a different one.

![Four seats debating an idea, ending in a question for you](docs/media/table.avif)

### It ends in something you can use

**Hand off to AI** writes a folder with a build prompt, the full brief, a web page and the idea file. Decisions become
requirements, and anything still open is listed as a question to ask first.

![Finishing an idea and packing the handoff](docs/media/finish.avif)

### It shares only what you choose

See the exact page before it goes out, and leave out the mock, sources or anything you set aside.

![The Share window with a live preview](docs/media/share.avif)

### It finds what's between ideas

**Connections** looks for questions that join two of your ideas, then checks them for prior work and counterexamples.

![Two ideas joined by a question](docs/media/links.avif)

<sub>These were recorded in the app's offline demo mode with sample answers. Real answers take longer and vary by model.</sub>

## Install

You need macOS 14 or later and at least one of these:

| AI | Cost |
|---|---|
| [Claude Code](https://claude.com/claude-code) | your Claude plan; best supported, with web research and Deep mode |
| [Codex](https://developers.openai.com/codex/cli) | your ChatGPT plan |
| [Gemini CLI](https://geminicli.com) | your Google account |
| [opencode](https://opencode.ai) | includes free models |
| [Ollama](https://ollama.com) or [LM Studio](https://lmstudio.ai) | free, and runs entirely on your Mac |

Download the zip from [Releases](https://github.com/omnididact/thinktank/releases/latest), unzip it and move Thinktank to
Applications. The app isn't notarized by Apple, so macOS blocks the first launch: open it once, then go to
**System Settings ▸ Privacy & Security** and click **Open Anyway**. On first launch it finds the AIs you have and shows
how to set up the rest.

Or build it yourself with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
git clone https://github.com/omnididact/thinktank.git && cd thinktank
xcodegen generate
xcodebuild -project Thinktank.xcodeproj -scheme Thinktank -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Thinktank.app
```

If an AI you installed isn't found, start Thinktank once with its path, for example
`THINKTANK_CODEX="$(which codex)" /Applications/Thinktank.app/Contents/MacOS/Thinktank`.

## Privacy

- Ideas are files on your Mac, in `~/Library/Application Support/Thinktank`. No account, no server, no analytics.
- Each turn sends your idea, and any project you attach, to the AI you picked. With Ollama or LM Studio it stays on your Mac.
- Checking for updates contacts GitHub, and only if you agree. Turn it off any time in Settings.
- The AI can't run commands or change files. [SECURITY.md](SECURITY.md) has the details and the limits.

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first; it's short.

If Thinktank helped you, you can [buy me a coffee](https://buymeacoffee.com/mikeangelo).

## License

[MIT](LICENSE). Provider logos are from [Simple Icons](https://simpleicons.org) and belong to their owners. Thinktank
isn't affiliated with or endorsed by any of them.
