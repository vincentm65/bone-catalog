# Subagents

Delegate tasks to sub-agents that run in sessions of their own.

The `subagent` tool starts a session owned by the calling tool call and runs
the task there with the same tools. Sub-agents may start sub-agents two
levels deep by default. Bone lists running sub-agents under the prompt; click
one (or select it and press enter) to open its transcript.

## Background work, names and messages

- **Always in the background:** a call from a chat returns at once and the
  agent works on its own; the chat stays free for you. Several run at the
  same time.
- **One answer per turn:** the agents a chat starts in one turn answer
  together, in one message, once the last of them is done. It starts a turn
  for an idle chat, or joins the running one. Bone draws no row for it: each
  agent's own row in the chat shows how it went, and opens its report.
- **Names:** the model names each agent (`name`, e.g. `auth-audit`); a name
  already used on the task gets `-2`, `-3`. There are no built-in names.
  The chat the task started in is `main`.
- **Message:** pass a name as `to`. A busy agent reads the message before its
  next step; an idle one takes it as more work and answers again (with the
  chat's other answers that turn). Agents can message each other and `main`
  the same way; messages read `From <name>:`. An agent too deep to start new
  agents can still message.
- **Only main asks you:** agents never get `ask_user`, whatever their tools
  allow. An agent puts a question for you to `main`, which can ask you and
  message the answer back, or says in its answer what needs deciding.
- **List:** `list = true` shows who the caller can message, one line each:
  the agents on its task (all of them, however many), plus `main` for an
  agent. A busy one shows how long its turn has run, its current step (the
  tool it is running, or `thinking`) and how long since its last tool
  started or ended:
  `auth-audit  busy 7m12s, running shell, last activity 2m05s ago`.
  An idle one shows how long ago it finished. It is asked for, not put in the
  tool description, so the provider's prompt cache is not broken each time
  an agent starts.
- **Stop:** `stop = true` with `to` cancels that agent's running turn (no
  `prompt` needed) and answers `Stopped <name> after 7m12s`, or
  `<name> is not running`. Its transcript keeps what it did, and whoever
  waits on it hears `<name> was stopped` with its work so far; message it by
  name to resume it. A turn that is already ending counts as not running.
  Only agents on the caller's own task can be stopped: not `main`, other
  chats, the caller itself or an agent waiting on it.
  Needs a bone with `bone.session.cancel` (capability `core.session_cancel`);
  an older one says it is too old.
- **Folder:** `cwd` starts a new agent in another folder (absolute, `~/`, or
  relative to the caller's), so its tools run there: give each agent its own
  `git worktree` and they can edit in parallel without touching each other's
  files. The folder must exist; without `cwd` an agent works in the caller's.
- **A team lasts:** an agent's start answer names its session, and the
  chat's transcript keeps it even after compacting (the model gets a summary
  instead; the old messages stay). After a reload or restart the plugin reads
  the names back from there, so `list` and messaging by name keep working.
  Nothing is saved anywhere else. Agents started before 3.3.0 have no session
  in their start answer and are not found after a restart.
- **Other chats:** with **Message other chats** on (`subagent.cross_session`,
  off by default), a chat's agent can also list and message your other chats
  on the same core, by the handle the list shows. The list shows busy chats
  and idle ones with a turn in the last 30 minutes, at most 10 (both
  settings). Sub-agents never reach other chats.
- **Agents' own agents wait:** an agent has no user to answer, so agents it
  starts, and idle agents it messages, answer in the call itself.
- **Failures** say what the agent wrote before it stopped; message it by name
  to resume it.

## Choosing the provider and model

The model may pass `provider` and `model` when you ask for them ("use sonnet
for this"). The tool lists each configured provider with its saved models
(`providers.<name>.model`, the default, then `providers.<name>.models`), so the
model passes your own words and the plugin matches them:

- an exact saved model ID (`claude-sonnet-5-5`);
- a provider's name (`grok`): that provider's own model;
- one of your shorthands, `subagent.aliases` in settings.json, e.g.
  `{ "fast": "claude_code/claude-haiku-5-5", "smart": "codex" }`;
- `provider/model` (`codex/gpt-6.1-sol`);
- words that one saved model holds all of (`sonnet`, `haiku 5.5`).

The provider follows from the model, so it can be left out. Words that match
several saved models are an error listing them, so the model picks one or asks
you; words that match none go as-is to the provider asked for (or the default),
with a note. An unknown provider is an error. The call wins over the agent
setup's settings, which win over the defaults below. A provider or model that
fails while the agent runs falls back to those defaults, and the answer says
so. The agent's session is made on that model, so its row in the chat and its
own status line name it, and its answer is headed with it
(`reviewer (claude_code/claude-sonnet-5-5) finished:`).

## Defaults

Configure defaults in `/config` → **Subagents**. Settings are saved under
`subagent.*` and are read live:

| Setting | Default | Behavior |
| --- | --- | --- |
| Maximum nesting depth | 2 | 0 disables delegation; 1 direct children only; 2 permits grandchildren. |
| Allow nested delegation | on | Turning off clamps depth to 1; it never overrides depth 0. |
| Maximum concurrent subagents | 0 (unlimited) | Global across sessions, including nested children. 0 means unlimited. An extra call from the main agent waits for a free slot before it returns; extra nested calls fail immediately, since waiting there could deadlock. |
| Default provider | blank | Configured provider entry name; blank uses the child session's provider. |
| Default model | blank | Model ID supported by that provider; blank uses its configured model. |
| Default instructions | blank | Prepended to the normal system prompt; blank uses the built-in subagent role. |
| Prefer reuse | off | The tool tells the agent to message an existing agent for follow-ups on its work (it keeps what it read and found) and start new agents only for separate work. |
| Message other chats | off | A chat's agent can list and message your other running chats. |
| Recent chats window | 30 | Minutes: idle chats older than this are left out of the list. |
| List size | 10 | At most this many other chats in a list. Agents on the task are all listed. |
| Allowed tools | blank | Comma-separated names; blank or `*` allows all, `none` or `[]` allows none. Include `subagent` to allow nested delegation. |

Defaults only affect child sessions, not the main agent. Tool restrictions are
both hidden from the model and enforced on tool calls. Bone's limit of eight parallel tool calls per model reply does not apply to
`subagent` calls.
Lowering the cap does not cancel existing children, but blocks new launches.
Cancelled children retain their slots until their turns finish.

## Agent setups

Optional, and yours: a setup is a description, system prompt, provider,
model and tool list the model can pick with `agent` when a task fits it.
None ship with the plugin. An agent started from a setup is named after it
unless the model names it.

**`/subagents`** opens a popup: setups on the left, the selected one's settings
on the right. Every change is saved at once.

In the Dev Studio library it is the Subagents page of settings.

- `n` creates an agent (a name, then its fields); `r` renames, `d` deletes.
- Up/down move through the agents and then the selected one's fields:
  description (advertised to the model), system prompt, provider, model and
  allowed tools. Enter (or a click) edits a field; `x` clears it so it inherits
  the default.
- The system prompt takes multiple lines (enter adds one, ctrl+s saves).
- Provider is picked from your configured providers.
- Tools: comma-separated names, `*` for all, `none` for no tools.
- `/subagents name` opens an agent, or starts creating it.

Agents are stored as an object in `subagent.agents`. Saved agents override Lua
agents with the same name. Changes are advertised on the next model request and
used for future launches; each running child retains its named-agent spec.
Global defaults remain live. The editor manages saved agents only, not Lua entries.

Optional named agents still work in `~/.bone/core.lua`:

```lua
bone.config.subagents.reviewer = {
  description = "reviews a diff for bugs", -- shown to the model
  system = "You review code ...",          -- put before the system prompt
  provider = "fast",                       -- a bone.config.providers entry
  model = "model-id",                     -- optional model override
  tools = { "read_file", "shell" },        -- allowed tools (default: all)
}
```

- core half: yes
- UI: yes, one view for the terminal and the desktop app (`/subagents` editor; click an agent or a field, or New / Rename / Delete; owned sessions shown by Bone itself)
- Chat: drawn by Bone. Each agent's row is live (running, its model, tokens
  and time) until it finishes. The answers message is sent with source
  `"result"`, which Bone does not draw; messages from agents and chats use
  source `"agent"`, which Bone draws as one line, not as something you typed.
- needs a Bone 3 core with `bone.session.create` / `bone.session.run`
- Per-agent/default model overrides and reliable cancellation cleanup require
  a core with request-hook `model` support and cancellation-safe `turn_end` hooks.
- A child's role, whitelist and depth survive a core restart on a core with
  `bone.session.info` (the owner is read back from the session header).

Install with `python3 install.py subagent` from the repository root.
