# Privacy and security

## Reporting a problem

Use **Report a vulnerability** under this repository's Security tab. Please don't open a public issue for it.

## What leaves your Mac

Thinktank has no server, account or analytics. Its own network calls go only to Ollama and LM Studio on
your Mac, and to GitHub for updates: when you choose **Check for Updates…**, or once a day if you agreed to automatic checks.
GitHub sees your IP address and the app's version, never your ideas. An update installs only if it carries the project's
signature. Turn automatic checks off in Settings.

Each turn hands your idea to the AI tool you picked, which sends it to its provider under that provider's terms. If you attach a
project, its folder layout, README and manifest files go too, every turn.

## What the AI can do

The app isn't sandboxed, because it has to start the AI tools you installed. It limits them instead:

| AI | Limits |
|---|---|
| Claude | Web search and web pages. Your Claude skills and connected services (mail, calendars and so on) are left out. It can read files only in folders you attach. Shell commands and file edits are blocked. |
| Codex | Read-only sandbox: it can't change files, but it could read them. |
| opencode | All tools off. |
| Gemini | The Gemini CLI's own defaults for non-interactive use. Thinktank adds no limits of its own. |
| Ollama, LM Studio | No tools. |

Your own Claude Code settings and hooks still load.

Pages and mocks written by an AI are shown and exported with scripts and network loading blocked. Opening someone else's
idea file never attaches files from your Mac.

## Known limits

- Gemini and opencode take the prompt as a command-line argument, so other people logged in to the same Mac could see it
  while a turn runs.
- Ideas are saved as plain, unencrypted JSON.
- Exports other than **Share…** contain the whole idea, including set-aside nodes and the names of connected ideas. Use
  **Share…** when you want to choose.
