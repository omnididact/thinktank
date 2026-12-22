# Developing Thinktank

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). The one
other dependency, Sparkle (app updates), is fetched by Xcode.

```sh
swift test          # core logic: no app, no network, no AI usage
xcodegen generate   # writes Thinktank.xcodeproj and App/Info.plist from project.yml (neither is in git)
xcodebuild -project Thinktank.xcodeproj -scheme Thinktank -configuration Debug -derivedDataPath build build
```

## How it fits together

`Sources/ThinktankCore` is plain Swift with no UI. `App/` is SwiftUI. The Xcode target compiles both; `Package.swift`
exists so `swift test` can run the core alone.

One turn goes like this:

1. **`Thinker`** (the view model) takes what the person did and builds a `ThinkRequest`: the whole map as text
   (`Idea.digest`), the action (`Prompt.user`), and any attached project files (`ProjectContext`).
2. **`RoutingRunner`** sends it to the provider named in the model id. Each provider is one type conforming to
   `Thinking`: `ClaudeCLI`, `CodexRunner`, `GeminiRunner`, `OpenCodeRunner` and `LocalRunner`. `MockThinker` is the offline one.
   Each request carries its `purpose` (turn, cast, seat, reply, chair or connections), which the mock answers by, so
   rewording a prompt can't break it. An `Ask` pairs a request with how its answer is read.
3. Output streams back as `StreamEvent`s. `DraftParser` reads finished nodes out of the half-written JSON, so they appear live.
4. The final JSON decodes to a `TurnResult`, and `Idea.merge` adds it to the map. The model only ever adds nodes; what
   the person decided is never overwritten.
5. `IdeaStore` saves the idea as one JSON file.

| File | What it owns |
|---|---|
| `Models`, `Graph` | the idea, its nodes and links, merging, the text digest sent to the AI |
| `Consequences`, `Completion` | conflicts, what to decide next, when a branch or the idea is complete, versions |
| `Layout` | where every node sits; the same map always gives the same picture |
| `Prompt`, `Bridges` | what the AI is asked and the JSON schemas for its answers |
| `Roundtable` | the whole meeting: its prompts and schemas, seating, casting, who has the floor, the transcript and the verdict |
| `Runner`, `Providers`, `Local` | finding and running each AI |
| `Brief`, `Handoff` | everything that leaves the app, and what sharing strips out |

**Adding a provider:** add a case to `Provider`, a `Thinking` type, a line in `RoutingRunner` and a check in
`Providers.scanCLI`. Give it no tools unless a turn needs them (see [SECURITY.md](../SECURITY.md)).

## Running it offline

`THINKTANK_MOCK=1` swaps the AI for sample answers and keeps its own preferences. Set `THINKTANK_HOME` too, so mock ideas
stay out of your real ones.

```sh
THINKTANK_MOCK=1 THINKTANK_HOME=/tmp/tt THINKTANK_SEED="a chat composer" \
  build/Build/Products/Debug/Thinktank.app/Contents/MacOS/Thinktank
```

With a seed, these set to `1` play a scene: `THINKTANK_DEMO_NEXT`, `_CHOOSE` (with `_NEXT`), `_EXPAND`, `_DEEP`, `_TABLE`, `_FINISH`
(add `_ACCEPT` or `_VERSION`), `_SHARE`, `_DELIVER`, `_SUPPORT`. Two take text: `_ONBOARD=welcome|mind|ready` and
`_TERRITORY="a second idea"`. `THINKTANK_MOCK_SLOW=20` makes each turn that many seconds slower.

`scripts/shots.sh OUT_DIR` takes a screenshot of each main screen, and `swift scripts/record.swift PID SECONDS OUT.mov`
records one window. The pictures in `docs/media` come from mock mode. They are 10-bit AVIF with
a little film grain, because 8-bit formats such as WebP and GIF show bands in the soft background. To export a clip:

```sh
ffmpeg -i OUT.mov -vf "fps=15,scale=1600:-2:out_color_matrix=bt709:out_range=tv,format=yuv420p10le" -c:v libsvtav1 -preset 4 -crf 22 \
  -svtav1-params film-grain=8:film-grain-denoise=0 -color_primaries bt709 -color_trc iec61966-2-1 -colorspace bt709 -color_range tv clip.avif
```

The app icon is drawn in `assets/icon.svg`, with a bolder `icon-small.svg` for 16 and 32 pixels. After changing one, export
the PNGs in `App/Assets.xcassets/AppIcon.appiconset` and `docs/media/icon.png` again.

## Tests that use a real AI

These are skipped unless you ask, because they spend your usage:

```sh
THINKTANK_LIVE=1 swift test --filter LiveTests
THINKTANK_LOCAL=opencode:opencode/big-pickle swift test --filter LocalLiveTests   # any "provider:model"
```

Point at a specific tool with `THINKTANK_CLAUDE=/path/to/claude` (also `_CODEX`, `_GEMINI`, `_OPENCODE`).

## Releasing

Releases are built on a Mac; the project uses no GitHub Actions. Installed copies update through
[Sparkle](https://sparkle-project.org), which reads `docs/appcast.xml` from GitHub Pages.

Raise both `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` (updates compare the second one), run
`swift test`, then, with Sparkle's tools from its
[release page](https://github.com/sparkle-project/Sparkle/releases) in `$SPARKLE`:

```sh
V=0.1.1
xcodegen generate
xcodebuild -project Thinktank.xcodeproj -scheme Thinktank -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build build
mkdir -p build/release && rm -f build/release/*
ditto -c -k --keepParent build/Build/Products/Release/Thinktank.app build/release/Thinktank.zip
"$SPARKLE/bin/generate_appcast" --account thinktank --download-url-prefix "https://github.com/omnididact/thinktank/releases/download/v$V/" build/release
git tag v$V && git push origin v$V
gh release create v$V build/release/Thinktank.zip --generate-notes
```

Last, copy `build/release/appcast.xml` to `docs/`, commit and push. Do it after the release exists: the push is what offers
the update to everyone.

The signing key lives in the maintainer's login Keychain. Keep a backup somewhere safe, never in the repo
(`generate_keys --account thinktank -x <file>` exports it). Without it, installed copies can't be updated.
