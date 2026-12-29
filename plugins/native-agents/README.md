# Native Agents

Run a Bone chat through Claude Code, Codex or any ACP agent the way T3 Code does: the agent runs its own loop, while Bone keeps the chat and, by default, runs the shell and file tools.

- **Bone's transcript.** Every native step is recorded in the Bone chat as a call to a `native` tool (tool name, a one-line summary, the input and the output), so history, search, compaction and recaps see it like any other turn. Summary lines name each step (`Bash: ls`), and several different steps read as `Took 3 steps`.
- **Bone's tools.** Bone's own tools (shell with background jobs, file reads and edits, subagents, canvas, web search, the tools of other plugins) are offered to the agent over MCP and run in Bone, with Bone's approvals and hooks. With the `tools` setting on `native`, the agent uses its own shell and file tools instead.
- **Subagents.** With the catalog `subagent` plugin installed, a native chat can start Bone subagents on any provider, including these, and a Bone chat can start subagents on `claude_native`, `codex_native` or any `acp` provider. The agents' own subagent tools are turned off.

It needs no changes to Bone itself: it is a provider, a tool, hooks and a tool view in Lua, plus a small Python runner.

## Providers

| Provider | Type | Runs |
|---|---|---|
| `claude_native` | `claude_native` | `claude -p` in stream-json mode (Claude Code CLI) |
| `codex_native` | `codex_native` | `codex app-server` (Codex CLI) |

Sign in with the CLIs first: `claude auth login`, `codex login`. The health check "Native agents" reports which are found. Each CLI uses the same sign-in as in your terminal: an API key, a proxy (`ANTHROPIC_BASE_URL`), Bedrock or Vertex set in the environment works too. The one exception: when Claude Code has its own claude.ai login and no proxy or cloud is set, a stray `ANTHROPIC_API_KEY` or `ANTHROPIC_AUTH_TOKEN` is left out, so the subscription is used rather than API billing; set it in the entry's `env` to use it anyway. Runs on Linux, macOS and Windows, with Python 3.8 or later (on Windows `python3`, `python` or `py`; the Microsoft Store alias alone is not enough). Any ACP agent works as a provider entry of type `acp`, for example Claude Code or Codex through their ACP adapters:

```lua
bone.config.providers.claude_acp = { type = "acp", model = "default", command = { "npx", "-y", "@zed-industries/claude-agent-acp" } }
bone.config.providers.codex_acp = { type = "acp", model = "default", command = { "npx", "-y", "@agentclientprotocol/codex-acp" } }
```

The `claude_native` and `codex_native` entries this plugin adds list the models the CLIs offer in `/model`, asked once a day in the background and used from the next start; a `models` list in your settings or `core.lua` replaces it.

Entry options: `model`, `reasoning_effort`, `command` (or `executable`), `env`, and for ACP `mode` (an agent mode; by default one is picked to match the `permissions` setting).

## Settings

- `tools`: `bone` (default) turns all the agent's own tools off and gives it every Bone tool, including `shell` (with background jobs), `read_file`, `write_file` and `edit_file`; `native` lets the agent use its own tools, recorded as `native` steps. With `bone`, the agent loop and the model calls stay in Claude Code/Codex; only the tools come from Bone, and Bone's system prompt replaces the agent's own.
- `permissions`: with `tools` on `native`, `full` (default) lets the agent run its own tools freely; `bone` sends every native tool use through Bone's approvals and `tool_call` hooks first, and a refusal reaches the agent as "The user refused".
- `bone_tools` (default on): offer Bone's other tools (subagents, canvas, web search, plugins) to the agent.
- `idle_minutes` (default 10): how long a chat's agent stays running after a turn, so the next message reaches it at once instead of restarting and resuming it; 0 stops it after each turn.
- `keep_runs` (default off): keep each run's `bone-native.*` folder (in `/tmp`, on Windows in `%TEMP%`).

## How it works

A chat's first model call starts a detached runner (`runner.py serve DIR`) that drives the CLI and writes events to `DIR/events.jsonl`. The provider follows them over a localhost event stream as they are written (or, on a Bone without `core.http_stream`, between waits): text and reasoning stream into the turn, native steps become `native` calls, and a Bone tool call is returned to Bone as the real call, whose result goes back to the agent through `DIR/answers/`. Messages sent while the agent works go in `DIR/inbox/` and reach the agent in the same run: Claude Code and Codex get them at once, ACP agents when their current prompt ends. After a turn the runner and the agent stay up for `idle_minutes`, so the chat's next message goes straight to the same agent process; then the runner exits by itself, and a reload of Bone, a settings change that alters the run, or more than 4 idle chats stop it sooner. The agent's session id is saved per chat and provider, so the next turn resumes it and sends only the new messages; a new session, or a history that was edited or compacted, gets the earlier transcript as text (messages in full, tool calls and results clipped) with its last 8 images. Bone's own model calls without tools (compaction summaries, recaps) run with the agent's tools turned off.

Cancelling interrupts the agent and stops the run and every process it started; the next turn resumes the session without repeating the cancelled message. A runner whose bone has gone stops by itself, and its folder is removed unless `keep_runs` is on.

## Limits

- On Windows, do not give an ACP `command` as a string or start it with `npx` in a folder you do not trust: `cmd.exe` looks for programs in the chat's folder first, so one planted there runs instead. Install the adapter with `npm install -g` and name its program as a list, for example `command = { "claude-agent-acp" }`.
- On Windows, the temp folder (`%TEMP%`, under your user folder) and bone's config folder must have ASCII paths: bone's Lua cannot open others, so a chat fails with `No such file or directory`. Chat folders may have any name.
- On a Bone without `core.http_stream`, text arrives in chunks per poll, not token by token.
- A native step shows in the chat once it has finished; cancelling while it runs stops it and records it as `Cancelled`.
- Of the images in earlier messages that the agent's session never saw (a new session or a switched provider), only the last 8 reach it. An ACP agent that does not take images is told how many were left out.
- Several Bone tool calls in one Claude Code message run one at a time: Claude Code sends them one after another, even for read-only tools.
- Codex shows only the reasoning summaries its model sends, often none.
- With `tools` on `bone`, Codex, natively or through codex-acp, still sees its code-mode `exec` tool and `apply_patch`, which no setting removes (Codex sets them per model); the read-only sandbox blocks writes and network for them. With `codex_native` a blocked attempt shows as a failed `exec` step; through codex-acp it leaves no record in the chat.
- After compaction the agent starts a new session with the compacted history.
- Bone's token estimates leave out what the agent still adds to each call with `tools` on `bone`: about 1.5k tokens for Claude Code and 3.5k for Codex. The `claude_native` and `codex_native` entries this plugin adds get a `compact_limit` that much below `compact.limit`, when one is set.
- ACP agents' calls to Bone's MCP tools are told apart by their titles.
