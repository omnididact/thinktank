# Developing Thinktank

You need a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). There are no
other dependencies.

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
3. Output streams back as `StreamEvent`s. `DraftParser` reads finished nodes out of the half-written JSON, so they appear live.
4. The final JSON decodes to a `TurnResult`, and `Idea.merge` adds it to the map. The model only ever adds nodes; what
   the person decided is never overwritten.
5. `IdeaStore` saves the idea as one JSON file.

| File | What it owns |
|---|---|
| `Models`, `Graph` | the idea, its nodes and links, merging, the text digest sent to the AI |
| `Consequences`, `Completion` | conflicts, what to decide next, when a branch or the idea is complete, versions |
| `Layout` | where every node sits; the same map always gives the same picture |
| `Prompt`, `Roundtable`, `Bridges` | what the AI is asked and the JSON schemas for its answers |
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
records one window. The pictures in `docs/media` come from mock mode.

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

Raise `MARKETING_VERSION` in `project.yml`, then push a tag such as `v0.1.0`. The release workflow runs the tests,
builds the app for Apple silicon and Intel, and attaches a zip.

## Experiments

The design has three bets to test with real use:

1. **Scouts vs one call.** Do parallel lens scouts produce more nodes you'd keep than one verbalized-sampling call?
2. **Link precision.** Are the model's requires/excludes links right at least 70% of the time? Measured in the app
   from your confirm and reject clicks (shown when you click what is left to resolve in the status line). Below 70%, links should become suggestions only.
3. **Bridges.** Do template bridges rate higher than free "connect these" prompting?
4. **Answer order.** Is the model's first-listed answer picked because it's right, or because it's first? Turn on
   Think ▸ Shuffle Answer Order (Test): choices show in a fixed random order and each pick notes where it sat. The
   Think menu then counts picks of the model's top choice against picks of whatever was shown first. If top-choice
   picks stay well above chance and first-position picks don't, assuming the model's defaults is safe.

```sh
THINKTANK_EXPERIMENT=1 swift test --filter ExperimentTests/testRunAll
# THINKTANK_EXP_MODEL, THINKTANK_EXP_EFFORT, THINKTANK_EXP_SEEDS="a|b|c", THINKTANK_OUT (default experiments-out/)
```

It writes `results.json` (timing, cost, lexical distinctness), two blind rating sheets (`sheet-scouts.html`,
`sheet-bridges.html`) and `key.json`. Rate before you open the key.
