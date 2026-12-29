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

- No messages of Codex on the page of a phone, no notices when it asks or is done, no list of its earlier conversations: all of these come from the hooks and files of Claude Code, which Codex does not have in that form.
- (Changed the same day, on the user's word: the buttons that put something in the chat, such as Ask Claude and Send to Claude, and the two menu items name what runs in the shown chat.)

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

## The usage of a plan, and the list as on the phone

Asked for the same day: usage on the Mac as on the phone, with the list of accounts in that look, refreshed after Claude has answered or every 10 seconds.

- The button of the shown chat's account has two small bars, for 5 hours and for 7 days, and the number of the one that is nearest to its end. The list is a card for each account: its letter, its name with the sign of the tool, who is logged in, In use or Switch, and every limit with its bar and when it begins again. The colors are those of the page.
- Every question is a Claude Code of its own for a moment (`claude -p /usage`), so not every 10 seconds: a window looks every 10 seconds at the two files that the hooks of a chat write, which costs nothing, and asks Claude Code only when a chat has answered since the last look, once a minute while one works, once when a chat begins, and for the open list.
- Codex tells its own, asked for the same day: `codex app-server` answers `account/read` with who is logged in and `account/rateLimits/read` with two windows, each with the percent that is used, its length in minutes and when it begins again. The app starts one for a moment, writes the requests as lines of JSON and ends it when the answers are there. The windows are named by their length, and from 75 percent on they are yellow, from 90 red, because Codex names no severity. Without hooks nothing says when Codex has answered, so its numbers are asked for once a minute while its chat is shown in the window in front, when a chat begins, and for the open list.

## Left to the builder

Whether Codex can say when it is done (`notify` in its `config.toml`, which the app would have to write, or its hooks).
