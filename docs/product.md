# What you get from Thinktank, and how sharing works

## The product of a session

A session should leave you with something you can use. When a map is done, Thinktank produces a **handoff**:

| You get | What it is for |
|---|---|
| **PROMPT.md** (also copied to your clipboard) | A build brief any AI can work from. Your decisions become **requirements**, accepted constraints become **constraints**, and risks become things to plan for. Choices an AI made that you haven't confirmed are listed separately, so they are never treated as requirements. Open questions are things to ask you first. Set-aside nodes are out of scope. It ends with how to start: restate the brief, ask the open questions, build the smallest version that meets every requirement, then check the result against each one. |
| **BRIEF.md** | The full reasoning: summary, claims, decisions, dependencies, glossary, sources, versions and a Mermaid map. It reads well in a repo. |
| **brief.html** | A self-contained page to share with people. |
| **render.html** | The visual mock of what you decided, when the idea is something that can be seen. |
| **idea.thinktank** | The map itself, so someone else can open it in Thinktank. Local file paths and session ids are removed. |

Where to find it: **Hand off to AI** (⌘⇧H). It's in the Export menu and ⌘K, and it's the main button in the brief panel once the idea is complete.

**Share…** (⌥⌘S) is for people rather than an AI. You pick a page or an idea file, see a live preview of exactly what goes out, and choose whether the visual mock, sources, set-aside nodes, the table conversation and connections to your other ideas are included (the last three are off to start). Attached project folders and session ids are never included. Every export, share or handoff ends the same way: the idea's decisions fly into a box, it seals, and it lands as a receipt listing the files with Open and Show in Finder.

You don't have to finish first. A handoff part-way through is honest about what is still open. **Make version N** is the other ending: it freezes the decisions and starts the next round.

## Private by default

- **Everything stays on your Mac.** Ideas live in `~/Library/Application Support/Thinktank/`. There is no account, server or telemetry.
- **The only part of your ideas that leaves is what a turn sends to the AI you picked.** That covers the map and any project folder or file you attach. Attached folders are read as text each turn: the layout, plus README and manifest files. Their paths are never put in a shared idea file. With Claude, the AI can also open other files inside a folder you attach, but nothing outside it.
- **Update checks are opt-in.** They fetch a small file from GitHub and never include your ideas.
- **Sharing is always something you do by hand.** You export a file and send it yourself. Nothing is published.

## Community: planned, off unless you turn it on

None of this is built yet. These are the rules it has to follow:

1. **One master switch, off by default.** With Community off, the app shows no community UI and makes no network calls for it. Settings ▸ Community. Turning it off later hides the features again. Your own published items stay where they are until you remove them.
2. **Per-idea visibility, chosen each time:** **Private** (the default for every idea, always), **Link** (anyone with the link can view a read-only snapshot), **Public** (listed in the gallery). Changing an idea back to Private removes it from every link and from the gallery.
3. **Publish a snapshot, never the live idea.** You see exactly what will go out before it does. Choices that need to be made:
   - Include the render?
   - Include sources?
   - Include the roundtable transcript?
   - Include set-aside nodes?

   Attached project context, local paths and AI session data are never published.
4. **No account until a feature needs one.** Viewing a link never needs an account. Publishing does, and so do remixing and commenting.
5. **You can always get your data out and delete it.** Export everything you published and delete it in one place.

Features, in the order they'd ship:

1. **Share link:** a read-only snapshot page, the same as brief.html but hosted.
2. **Remix:** open a shared idea as your own copy, with credit kept. This is how ideas get passed around.
3. **Roundtable casts:** share a set of seats (for example "Software: UI designer, UX researcher, Backend engineer, Skeptic") for others to use.
4. **Gallery:** public ideas by topic, opt in per idea.
5. **Comments** on public ideas, off per idea unless you turn them on.

What this needs before building: a small hosted service for snapshots and links, an account system, moderation for the public gallery, and a privacy policy. The app side is the master switch, the visibility picker, the pre-publish preview and the redaction step. The redaction step already exists (`Idea.redacted`).
