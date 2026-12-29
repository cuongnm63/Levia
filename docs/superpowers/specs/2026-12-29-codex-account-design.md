# Codex as an account

## What was asked

On 29 December 2026 the user asked for the Codex CLI in the list of accounts, with a small sign of Claude or of Codex beside the name of each account, and said about handing a conversation over: Codex cannot do it, so no warning is needed, or it is off where the two differ.

## Why

Some projects are worked on with Codex and some with Claude Code. The window is the same for both: the changes at the left, the code in the middle, the tool in its own terminal at the right. Until now only Claude Code could run there.

## Goals

- An account says what it runs: Claude Code or Codex. A chat with an account of Codex runs `codex` where one of Claude Code runs `claude`.
- The list of accounts and the button beside the chats show a small sign of the tool.
- Choosing an account of the other tool asks nothing.

## Not goals

- No messages of Codex on the page of a phone, no notices when it asks or is done, no usage of its plan, no list of its earlier conversations: all of these come from the hooks and files of Claude Code, which Codex does not have in that form.
- The buttons that say "Claude", such as Ask Claude and Send to Claude, keep their names for now. They put their text into the chat that is shown, whichever tool runs there.

## Approaches

1. **An account has a tool** (chosen). `ClaudeAccount` gets `tool`, the launch gets it too, and the chat asks the launcher of its account's tool. Everything that is the same for both, such as the tabs, the terminal, the text put into the input and the environment of the terminals below the code, stays one piece of code.
2. A second pane, or a second kind of tab, for Codex. More to draw and to keep in step, and the user asked for it in the list of accounts.
3. Codex only as a command typed into a terminal below the code. That works today without any change, but the chat pane, ⌥⌘K and the phone would not know about it.

## How it works

- `ChatTool` is `claude` or `codex`: its name, its program, the variable of its config folder (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`) and the folder it uses by itself (`~/.claude`, `~/.codex`).
- Found at launch: `~/.codex` as "Codex" and `~/.codex-work` as "Codex Work", where a `config.toml` or an `auth.json` lies. The files are not read. An account that was removed is not found again.
- Add Account asks for the name and for the tool. A new account of Codex gets `~/.codex-<name>`.
- The program is the `codex` on the login shell's PATH, or `CodexPath` in the defaults. The one inside Codex.app is never used: macOS judged its signature when it was run from a shell and moved the app to the Trash.
- A new chat runs `codex`; Continue Last Conversation and Start Again run `codex resume --last`. Codex keeps its conversations by the folder and has its own `/resume`, so the app offers no list first.
- Who is logged in: `codex login status` ends with 0 when somebody is. Log in opens a terminal with `codex login`.
- Between the tools nothing is handed over, so nothing is asked: the chat stays with its tool, and a new one begins beside it, or takes the place of one in which nothing was said. Between two accounts of the same tool everything is as before.
- The sign of Claude is the one of Simple Icons (CC0), in Claude's color. Simple Icons has none of OpenAI any more, so Codex gets `>_`, the prompt that its terminal shows.
- On the page of a phone a chat of Codex is shown as its terminal, and the list of accounts names the tool.

## Left to the builder

The names on the buttons, and whether Codex can say when it is done (`notify` in its `config.toml`, which the app would have to write, or its hooks).
