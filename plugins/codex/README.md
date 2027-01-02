# Codex

A model provider for OpenAI's Responses API. By default it uses your Codex
CLI login (`~/.codex/auth.json`, or `$CODEX_HOME/auth.json`) and the ChatGPT
Codex backend, so turns count against your ChatGPT plan. Give it an
`api_key` and it uses `https://api.openai.com/v1` instead.

- core half: yes
- TUI and GUI: yes (`/fast`, `/codex-usage`)

Install with `python3 install.py codex` from the repository root. If you are
logged in to the Codex CLI, a `codex` provider (`gpt-6.1-sol`) appears in
your provider list; pick it in `/config` → Providers. To change it, define
your own in `~/.bone/core.lua` (or edit it in `/config`):

```lua
bone.config.providers.codex = {
  type = "codex",
  model = "gpt-6.1-sol",
  -- reasoning_effort = "medium",  -- low | medium | high | xhigh | max
  -- fast = true,                  -- priority service tier
  -- api_key = os.getenv("OPENAI_API_KEY"),  -- OpenAI API instead of ChatGPT
}
bone.config.provider = "codex"
```

Use `/fast` to toggle fast mode, `/fast on` to enable it, or `/fast off` to
disable it. This saves `codex.fast` in Bone's settings and applies to the next
request from any Codex provider, including after restarting Bone. It requests
the `priority` service tier; availability and billing depend on your plan.
The saved setting overrides the provider's `fast` option; without a saved
setting, the provider option still applies.

Use `/codex-usage` to view your ChatGPT Codex plan, quota windows (used and remaining
percentages), reset times, code-review limits and credits when available.
This requires your Codex CLI login, not an OpenAI API key. It fetches the
account quotas, not the token totals for the current Bone conversation.
The endpoint is undocumented and its availability may change.

Turn on **Show limits in the status bar** in `/config` → Plugins → Codex to
always see what is left of the 5-hour and weekly limits, such as
`Codex 5h 75% wk 20%`. It is off by default. While on, it fetches
the quotas every 5 minutes and after a turn, at most once a minute for turns.
In the terminal it is left out when the window is too narrow, and the phone
apps never show it.

Run `codex login` once first. The token is read on every request, and the
Codex CLI refreshes it in place; if a turn fails with HTTP 401, run `codex`
once to refresh it.

The plugin only decides where requests go and how they sign in; bone's
built-in Responses provider (`api = "responses"`) builds and sends them, so
it needs a bone with Lua `prepare` providers. Requests carry the Codex CLI's
routing headers (`session-id`, `thread-id`) and `prompt_cache_key`, keyed by
the bone session, so a session's turns hit the prompt cache. Reasoning
summaries stream as reasoning, and the model's encrypted reasoning goes back
on later calls, so it keeps its thinking between tool calls.

The ChatGPT Codex backend is not a documented API, and it accepts only the
models your plan offers in Codex.
