# Using Thinktank

Everything the app does, in one place. New here? Start with the [README](../README.md).

- **Composer** (docked at the bottom centre, with the open question just above it; your idea is the node at the
  centre of the map): pick model, effort and **Quick** or **Deep**, press Return. Deep applies to
  that one message and switches back to Quick; Think ▸ Keep Deep Mode On keeps it.
- **The map shows, the dock decides.** Each node on the map is one row: a mark whose shape says what it is
  (○ question, ◇ option, □ constraint, △ risk, ⬡ term) and whose color says its state (green decided, orange needed
  by a choice, red conflict), the title, your answer, and small marks for dependencies (⇄), folded children (+N)
  and, on top-level branches, how much is decided. Hover a row for its detail. Select one and its card replaces the
  question card at the bottom; Esc or ✕ brings the questions back.
- **One text box.** The composer is the only place you type. A chip says what Return does: *Answering* the question
  in the card, *About* the selected node, or (no chip) steering the whole idea. Esc or ⌫ on an empty box drops it.
- **⌘K** (or right-click a node) has everything that isn't the decision itself: Deeper, Alternatives, Simplify,
  What's missing?, Show me, Compare, Mitigate, Fold, Set aside; with nothing selected, idea-wide commands.
- **Status line** along the bottom: node and decision counts, what's left to resolve, and what the AI is doing
  (click it while a turn runs for the last steps).
- **Follow-up questions**: under the map, a card asks the next question with multiple-choice buttons (checkboxes when
  several answers can apply), a field to type your own answer, and Skip. Answer with a click or `1`–`4`; the map
  grows from each answer in the background, and the model adds new follow-ups every turn. A question stays until you answer or
  skip it, even if a more important one arrives. **Enough questions** pauses them (the AI keeps building from your
  answers); **Ask me more** brings them back. Questions are kept short and in plain words.
- **Click your way through.** Select a node and settle it in one click, in its card in the dock:
  - questions and terms: numbered answer chips (or **Other…** to type)
  - options: **Pick**, **Not this**, **Compare**
  - risks: **Accept**, **Mitigate**, **Ignore**
  - constraints: **Accept**, **Not this**
  
  Everything else for a node is in ⌘K or its right-click menu.
- **Next decision** (toolbar or `N`) jumps to the most useful thing to decide: conflicts first, then what your
  choices require, then the questions that shape the idea, then the option set that rules out the most combinations.
- **You always see what it's doing.** While a turn runs, the status line shows a running clock and the current step
  (searching, reading, writing); click it for the model's own words and the last few steps. New nodes appear on the
  map with a blue dot the moment each one is written, in the spot where they'll stay. If nothing arrives for 15
  seconds, the step turns orange.
- **It keeps up in the background.** Each answer or pick starts a quick update turn that adds what your decision
  opens up, while you keep clicking. Anything you ask for explicitly takes over. Turn it off in Think ▸ Think After
  Each Decision.
- **Move around**: two-finger scroll pans, pinch or ⌘-scroll zooms (toward the cursor), ⌘= / ⌘- / ⌘0 zoom in, out
  and show the whole map. The camera stays put while new nodes arrive. ⌘F (or `/`) finds a node.
- **Undo**: ⌘Z / ⌘⇧Z walks back any decision, set-aside, narrow or AI turn in the current idea.
- **Why is this here?** A selected node says what brought it in ("You decided: …", "You went deeper on …").
- **Keyboard** (`?` or ⌘/ lists everything): arrows move between nodes, `1`–`4` pick an answer, `K` pick/accept, `F` or Delete set aside, `E` deeper,
  `A` alternatives, `C` fold/open the branch, `N` next decision, `⌘K` commands, Return to type, Esc to deselect.
- **The map is a tree that can't overlap.** Branches alternate left and right of your idea, each depth is a column,
  and branches you aren't working in fold into a `+N` mark (click it or press `C`). The camera follows the node you're
  on, rows off its path step back, and the toolbar shows the trail back to the root. Zoom out (pinch) and cards turn into large labels; double-click
  empty canvas to see everything.
- **Dependencies**: nodes are linked by *requires*, *implies* or *excludes*. Keeping a node turns its consequences on:
  a required node that is still undecided gets an orange border, and two kept nodes that exclude each other turn red.
  Confirm or reject each suggested link; click what's left to resolve in the status line to see
  them all, and how often the model's links were right.
- **Deep mode** runs a scout per lens (Skeptic, User, Analogy, Builder, editable as chips). Ghost circles show
  what each scout is researching while it works.
- **Thought bubble**: the brief as it grows: summary, what you decided, claims you can mark wrong (fed back next
  turn), what's still open, glossary, and a render that goes from wireframe to mock once 3 or more things are
  decided. Think ▸ **Explain It Back** and **Pre-mortem** stress-test it.
- **Finishing**: a top-level branch with nothing left open (every question answered, every option set picked, every
  risk and constraint settled, no conflict) seals: it folds to one green **✓** row and takes no new nodes. Reopen it
  from the dock or right-click. **Finish with AI** has the AI settle everything still open, adding nothing; **Accept
  suggested answers** fills each open question with its first suggestion, instantly. Either way the choices are marked
  **AI** and count as open until you **Keep** them (or **Accept all**). When everything is settled the brief panel says
  **Complete** and offers **Make version N**: the decisions are frozen as a version, the map clears, and the AI maps
  what the next version should decide. Earlier versions are listed in the brief and exported with it.
- **Narrow to kept** sets aside everything not kept, then sharpens what's left. The bottom shelf brings nodes back.
- **Connections** (⌘T, appears once you have two ideas): the idea you're on in the middle, your others around it. Pick the ones to bring in and **Find what's between**; switch the middle from the bar or by right-clicking an idea. Bridges are
  questions built from named nodes in at least two ideas, checked for prior art and a counterexample.
  "Explore as new idea" spins one out.
- **What you get: Hand off to AI** (⌘⇧H, and the main button once the idea is complete). A folder with **PROMPT.md**
  (your decisions as requirements, open questions to ask first, AI assumptions to confirm, what's out of scope, and how
  to start; also copied to the clipboard), **BRIEF.md**, a shareable **brief.html**, the **render** and the idea file.
  Also: Copy Brief for AI (⌘⇧C) and Export HTML (⌘⇧E). **Share…** (⌥⌘S) previews exactly what goes out and lets you
  choose the visual mock, sources, set-aside nodes, the table conversation and links to your other ideas. Every export ends with the idea being
  packed, sealed and delivered as a receipt with Open and Show in Finder. See [product.md](product.md).
- **Roundtable** (third option beside Quick and Deep): a table of characters argues the idea out while you watch,
  then hands back where they split. Before it first meets, one short call picks the specialists this idea needs (a
  bakery gets a baker, not a developer). One seat is a generalist in the field; each extra seat makes them all narrower.
  The first always argues against the idea. Rename any of them. Each has a name and a way of talking that stay the same
  every round. With several providers signed in each seat runs on its own model (a mixed table); otherwise one model
  plays them all. They speak one at a time, and each hears everything said before it: it pushes back, builds on it or
  gives in, by name. After one lap they go around again (turn off **Second lap** in Settings to stop there). The
  **Table** tab shows it live as it's typed (Codex seats arrive whole, since Codex doesn't stream). What you say with Roundtable picked joins the
  conversation, and the seats answer you. Splits become questions whose choices are the seats' positions; agreed
  answers arrive for you to review. A mixed table costs two calls per seat plus the chair each round, and one more the first time to pick who sits.
- **Point it at existing work**: the paperclip attaches a project folder or file. Its layout and key files (README,
  manifests) are sent to your AI as text each turn, so nodes fit what already exists. Attached paths never leave in
  a shared idea file.
- **While you wait**: a slow turn (free models can take a minute) shows how long that model usually takes, learned from
  your past turns, and a quick question about the idea. Answers go into the next step as your own words.
- **Settings** (⌘, or the gear): Free models only (every call through opencode's and OpenRouter's free models; not
  local ones), the roundtable's second lap, seats and rounds, and automatic update checks. The app asks about those once,
  on its second launch. **Thinktank ▸ Check for Updates…** checks right away.
- **Private by default**: ideas stay on your Mac; the only part of them that leaves is what a turn sends to the AI you
  picked; sharing is always a file you send yourself. Community features are planned and off unless you turn them
  on: [product.md](product.md).
- **Ideas**: `+` or ⌘N starts a new one; the idea's name in the toolbar is a menu that switches between them. ⌘S confirms the save,
  ⌘⇧S exports an idea file (`.thinktank`, plain JSON) and ⌘O opens one (an idea already here comes in as a copy).
- **Combine ideas**: Ideas ▸ Combine With, or pick ideas in Connections and **Combine**. You get a new
  map holding both ideas' branches, and the AI links where they meet. The originals stay unchanged.
- Ideas autosave to `~/Library/Application Support/Thinktank/ideas/` (`THINKTANK_HOME` overrides it).

## AI providers

On first launch (and Help ▸ Set Up AI…) Thinktank looks for every AI tool already on your Mac and shows each as a
pill: **Ready**, **Install**, **Sign in** or **Start**. Tap one that isn't ready for the exact command to run; the
pill flips to Ready as soon as it's there. Thinktank only runs status and list commands to look; it installs nothing.

| Provider | How it runs | Models and effort | Deep mode |
|---|---|---|---|
| Claude | your `claude` CLI, held to the map's JSON schema | Opus, Fable, Sonnet, Haiku; low → max | yes |
| Codex | `codex exec --output-schema`, read-only sandbox | whatever `codex debug models` lists, with each model's own effort levels | no |
| Gemini | `gemini -p --output-format stream-json` (schema asked for in the prompt) | Auto, Pro, Flash, Flash-Lite | no |
| opencode | `opencode run --format json` (schema asked for in the prompt) | whatever `opencode models` lists, including its free models | no |
| Ollama | local server, held to the schema, 16K context | models you've pulled; offers Qwen 3.5 4B (about 3.4 GB) if there are none | no |
| LM Studio | local server, held to the schema | the models you've loaded | no |

The text box's model menu lists every ready provider's models; the effort menu shows only the levels the picked model
accepts, and hides when it has none. Try any of them for real:
`THINKTANK_LOCAL=opencode:opencode/deepseek-v4.1-flash-free swift test --filter LocalLiveTests`.
