# Agent Hub

English | [한국어](README.ko.md)

A [Tern](https://github.com/stencil-hq/tern) plugin that gathers the agents from all your sessions in one side panel or pane

<img src="docs/panel-en.png" width="324" alt="Side panel listing five agents grouped as Needs you, Working, Done and Idle, with task progress">

(Sample data)

## Features

- Groups agents by state: Needs you, Working, Done · unseen, Idle, Exited, each with its own shape and color
- A finished agent stays in `Done · unseen` until you look at its pane, then moves to `Idle`
- Shows each agent's title, last message, model, elapsed time and tab
- Click an agent to jump to its pane
- Hover an agent to preview more of its last message
- While an agent works, shows the tool in use, such as a shell command, in place of the last message
- As a pane, each state shows what matters: several lines of the reply for agents that need you or are done, your request and the tool in use for working ones, a single line for the rest. Hover a card for the model and more of the reply, with its formatting
- A hub opened as a pane is listed at the top of the side panel
- Highlights the card of the focused pane
- Cards keep their places while the pointer is over the side panel, and regroup once it leaves
- Also lists `claude`, `codex`, `agy`, `omp`, `gemini` and `opencode` started directly in a plain shell
- Lists running and failed subagents; finished ones drop off. Five or more collapse under a heading with the finished count
- When an agent keeps a task list, shows `3/7 · current item` with a progress bar
- Rename an agent with the pencil button, in the side panel or the pane. For Claude Code and omp the session is renamed too, by sending `/rename` once the agent is idle and its input is empty; for other agents only the name in the list changes
- Lists the most recently finished agents first under `Idle`
- Drag cards to reorder them within a state
- Hover the summary bar or a state label to highlight the agents in that state
- English and Korean, following Tern's language setting

## Install

```sh
tern plugin install github.com/R00neyj/tern-agent-hub
```

## Usage

Toggle the side panel with the star button next to the notification bell, or use the command palette (`Ctrl+Shift+P`):

| Command | What it does |
|---|---|
| `Agent Hub: Toggle Side Panel` | A panel that stays put while you switch tabs. Shortcut: `Ctrl+Alt+A` |
| `Agent Hub: Move Side Panel Left/Right` | Moves the panel to the other side |
| `Agent Hub: Open as Pane` | Opens the list in a pane, or jumps to the one already open. Also at the bottom of the side panel |

From a shell inside Tern, such as PowerShell:

```sh
tern ctl plugins run plugin.agent-hub.open   # pane
tern ctl plugins run plugin.agent-hub.side   # side panel
```

## Files it reads

To show Claude Code details, the plugin reads these files under `~/.claude` (or `CLAUDE_CONFIG_DIR`). It never changes them or sends them anywhere.

- `sessions/*.json`: session names and IDs
- `tasks/<session>/*.json`: task lists
- `projects/<project>/<session>/subagents/*.meta.json`: subagent names and whether they finished

## Notes

- Built on Tern 1.0.5 and Windows 11; not tested elsewhere
- The `Ctrl+Alt+A` shortcut and the left-side panel are untested
- The title bar button, terminal resizing and notification offset rely on Tern's internal CSS names, so a Tern update may break them
- Subagents of Tern chats are read from the cards above the composer; tested with agy
- For CLIs started in a plain shell, only Claude Code shows subagents
- Progress counts finished items; it is not an estimate of time left. Tested with Claude Code, omp and agy, not with Codex
- Task lists of agy started in a plain shell are untested
- Claude Code sessions are matched by the session name in the pane title; if several share a name, the most recent one is used
- CLIs started in a plain shell show no model or last message, except Claude Code and Codex, whose visible screen text is read for them

## Development

```sh
tern plugin link .
tern plugin types .
tern plugin test .
```
