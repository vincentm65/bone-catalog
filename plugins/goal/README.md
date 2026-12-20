# Goal

Keeps a chat working on an objective, turn after turn, until it is done.
You can leave while it runs.

```
/goal make the parser tests pass --check "cargo test -q"
```

| | |
|---|---|
| `/goal <objective> [--check "cmd"]` | start (a new chat gets a session) |
| `/goal` | its status |
| `/goal stop` | stop; a turn already running finishes (`esc` stops at once) |

To steer a running goal, send a message: it is answered, then the goal
carries on.

## How it works

The chat shows one short line, `◎ Goal: <objective>`; the model reads the
objective and the rules in its place: work without asking (no `ask_user`
or other tools that wait for you), and end the final reply with
`<goal>done</goal>`, or `<goal>blocked: why</goal>` when only you can
unblock it. Each time the model stops, it is told `◎ Continue: <objective>`
(it reads about 20 tokens plus the objective). On a bone with the core
`settle` hook, that message joins the running turn and the model carries
on in the same turn; on an older bone, or when you have queued a message
of your own, it starts the next turn instead (yours goes first).

It ends when:

- the model writes `<goal>done</goal>` and the `--check` command passes
  (if it fails, the next turn gets its output);
- the model writes `<goal>blocked: …</goal>`;
- the model makes no tool calls after a continuation (no progress);
- you stop it, or a turn fails.

There is no limit on rounds. In the terminal and the desktop app, a band
under the chat shows the running goal and its round:
`◎ make the parser tests pass  turn 7  12m`.
It redraws every 30 seconds while the goal is running. The band has a Stop
button, which runs `/goal stop`.

## Isolation

Three core hooks: `settle` and `turn_end`, which return at once for
sessions without a goal, and `context`, which gives the model the full text of the short
goal lines in a chat (the saved chat keeps the short lines). No tools and
no system prompt changes, so other sessions are untouched and the prompt
cache is never invalidated: a goal only appends messages to its own chat,
and each one is sent the same way every time. The terminal and the desktop app ask about sessions with a goal only and
override nothing.

Running goals are kept in `~/.bone/state/core/goal.json`, which is removed
when the last one ends. A goal survives a reload (`/plugins reload`,
installing a plugin) but not a restart of the core, after which no turn is
left to continue it.
