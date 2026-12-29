# Terminal

Terminals with split panes, in the terminal UI, the desktop app and the phone
app. The screen is written in Lua: long lines re-wrap when a pane
changes size and no text is cut off. Nothing in it is sent to a model.

## Open it

| | |
|---|---|
| `/term` | a new terminal with your shell (`/terminal` does the same) |
| `/term htop` | a new terminal running a command; its last screen stays until you close it |
| `/term close` | close every terminal |
| `ctrl+]` or `` alt+` `` | go to the last terminal, or back to the prompt |

In the desktop app these replace Bone's own `/term` and `ctrl+]`, which come back
when you remove the plugin and restart Bone.

With the **windows** plugin each terminal is a tab, named after its program or
folder. It opens in a pane beside the chat, or as a tab in the same pane when the
screen is narrower than 80 columns. The keys are that plugin's: `alt+w t` opens
one, `alt+w 1`…`9` goes to a tab of the pane. Closing one in which a program is
running asks first.

Without it, one terminal docks at the bottom, and the next `/term` opens as a
split in it.

## Keys inside it

| Key | |
|---|---|
| `alt+\`, `alt+/` | split to the right, split below |
| `alt+arrows`, `alt+shift+arrows` | move between panes, move the divider |
| `alt+z`, `alt+x` | zoom the pane, close it |
| `shift+pageup`, `shift+pagedown`, the wheel | scroll back and forward |
| `ctrl+c` with a selection | copy it |
| `ctrl+]` | back to the prompt |

Every other key goes to the program. Drag to select: a double click takes a
word, a triple click a line, and releasing copies. A program that takes the
mouse gets the clicks and the wheel instead.

## On the phone

In the Android app, connected to a computer over SSH, a terminal opens your shell
on that computer. The computer needs `python3`. Without an SSH connection it opens
the phone's own shell.

With **windows** each terminal is a tab, and the back button opens the chats list.
Without it, the terminal takes the whole screen: `‹`, or the back button with the
phone upright, returns to the chat and the shells keep running; `/term` shows them
again.

Tap to open the keyboard and swipe to scroll. A long press copies a word; drag to select more, tap to let go.

## Colors

The screen follows the colorscheme until these groups say otherwise:
`TermNormal`, `TermCursor`, `TermSelection`, `TermColor0` to `TermColor15`,
`TermBorder`, `TermBorderActive`.

```lua
bone.hl.set("TermNormal", { fg = "#ffffff", bg = "#242424" })
bone.hl.set("TermColor1", { fg = "#f62b5a" })
```

## From Lua

```lua
local term = require("bone.ui.terminal")
term.defaults = { dock = "right", size = 0.5 }
term.passthrough["alt+w"] = true
```

`defaults` is the panel `/term` opens, `escape` the keys that go back to the
prompt, and `passthrough` the keys it leaves to your own keymaps.

In the terminal UI the module also runs one program in a panel of its own, drawn
by Bone's built-in screen. In the desktop app `require("bone.terminal")` does that.

```lua
term.open({ id = "logs" }, { cmd = "tail -f app.log", cwd = "/tmp" })
term.job("logs"):write("\3")
term.close("logs")
```

`open` takes every panel option. `close_all()` closes these panels and `toggle()`
shows the last one.

## Limits

- 5000 rows of history for each pane.
- Reloading bone's Lua keeps the programs, their screens and history, unless
  this plugin's own files changed. `/plugins reload term` closes them.
- Pictures (sixel, kitty graphics) are not drawn.
