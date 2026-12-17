# Prompt Suggestions

Next-prompt predictions after a successful reply. The terminal and desktop app
show the prediction as placeholder or ghost text in the composer. Either way
this plugin makes one separate, tool-free model call, and the prediction never
enters the transcript or the actual draft until you accept it.

## Use

- **Tab** accepts the visible prediction into your draft; **Enter** then sends it.
- **Escape** dismisses a prediction or cancels one still being generated.
- Typing a matching prefix shows the remaining text in grey after the typed
  prefix. Diverging text, slash commands, selections, an unfocused prompt, and
  a cursor away from the end hide the prediction. Normal command completion is
  preserved.
- Each chat has its own prediction, shown only in that chat's prompt while it
  has the keyboard. Switching chats or windows (the Windows plugin's splits)
  keeps it: a chat that finishes a turn while another has the focus gets its
  prediction too, waiting there until you come back. Starting a turn in that
  chat, sending, Escape, changing settings, or unloading the plugin clears it
  and invalidates a pending result.

Open `/config prompt-suggestions` (or select **Prompt suggestions** in `/config`):

| Setting | Default | Meaning |
| --- | --- | --- |
| Enabled | On | Generate predictions after successful replies. |
| Provider | Blank | A configured provider's name. Blank uses the chat's own provider and model, as `/model` set them. |
| Model | Blank | A model ID accepted by that provider. Blank uses its default model. Changing Provider clears it. |

These persist in `settings.json` under `prompt-suggestions.enabled`,
`prompt-suggestions.provider`, and `prompt-suggestions.model`. Provider and model
apply only to predictions, not the main conversation. Credentials and endpoints
come from the existing provider configuration; a model ID is not a provider name.

For example, the relevant settings object could be:

```json
{
  "prompt-suggestions": {
    "enabled": true,
    "provider": "my-fast-provider",
    "model": "my-small-model"
  }
}
```

Use your actual configured provider and model IDs. Prefer a fast, cheap model.
Each prediction is an extra model call and may incur charges. The selected
provider receives the last eight nonempty user/assistant text messages, each
limited to its last 2,000 characters; no tool output, images, or reasoning is included.
The prediction is limited to 160 characters and one line; long display text is
clipped by the existing prompt renderer. No prediction is made for failed or
cancelled turns, or for sessions not open as a chat here (sub-agents, another
client's sessions). An unclear next step may produce nothing.
A provider that is busy, rate limited, out of quota, or unreachable, or a
prediction whose stream breaks off or hits the output limit, simply produces no
prediction for that turn, with no message; a mistake you can act on (an unknown
provider name, a rejected model) is reported once, with the provider's own text
shortened to a single line. Disable predictions if you do not want the extra
calls.

## Installation and tests

Install **prompt-suggestions** from bone's `/catalog` page, or copy this folder
to `~/.bone/plugins/prompt-suggestions/`. If it has not loaded automatically,
run `/plugins load prompt-suggestions` or restart bone. Use
`/plugins unload prompt-suggestions` to remove it from the current UI.

From the catalog checkout, run the mocked regression tests without making
model requests:

```sh
luajit tests/prompt_suggestions_test.lua
```
