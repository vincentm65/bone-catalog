# Windows

Tiled windows, like vim or tmux splits. A window holds a chat or any focusable
node panel, including a terminal. Each chat streams live with its own prompt
and statusline. The active window has the keyboard; the last chat window is the
one chat actions change. Other chats show their drafts and are drawn by Rust
from their own render cache, so a background chat costs nothing until its
session changes.

Needs a Bone with `chat:<id>`, `prompt:<id>` and `statusline:<id>` layout
leaves, `bone.chat.open` and `bone.ui.geometry`. The windows themselves
(splits, focus, the menu, keys, saving) are `lua/windows/tree.lua`; `tui.lua`
and `gui.lua` draw them.

## The line

Each window has one thin line with its name in it. Between stacked windows that
line is also the divider, so nothing else sits between them. The focused
window's name is in the accent color. A spinner before a name means
that session is running; a `•` means a turn finished there since you last
looked. At the end of the line, `⋯` opens the menu and `✕` closes the window.
A window alone in its tab has no line: the tab already shows its name.

## The menu

`⋯`, a right click on the line or on a tab (hold the tab on a phone),
`/win menu`, or `alt+w` alone for a moment all open the same menu: new windows,
tabs, layouts, fill the screen, close and undo, each with its shortcut beside
it. Click a row, press its key, or use the arrows and enter. Esc, a click
outside, or back on a phone closes it.

A new window or tab asks what to show: a new chat, a terminal, or one of your chats.
Esc there opens nothing. A chat that is already open is focused instead.

## Keys

`ctrl+alt+arrows` moves between windows, from inside a terminal too.

Everything else is the prefix (`alt+w` by default; `/config` → Windows), then:

| Key | Does |
|---|---|
| `v` / `s` | a new window on the right / below; asks what to show |
| `t` | open a terminal in a new window, right of this one |
| `p` | pick the chat this window shows |
| `h` `j` `k` `l` (or arrows) | focus the window in that direction |
| `w` | focus the next window |
| `;` | focus the window you were in before |
| `H` `J` `K` `L` | swap the window with its neighbor in that direction |
| `a` | arrange: side by side, stacked, one big, a grid |
| `<` `>` / `-` `+` | narrower / wider, shorter / taller; repeat without the prefix for a second |
| `=` | make every window the same size |
| `z` | fill the screen with the focused window, and back |
| `r` | rotate: every window moves one place along |
| `b` | broadcast: messages you send also go to every other window |
| `q` | close the window (the session stays) |
| `u` | bring back the closed chat |
| `o` | close every other window |
| `c` | a new tab; asks what to show |
| `m` | move the window to a new tab |
| `1` … `9` · `n` `N` | that tab · the next tab, the one before |
| `x` | close the tab and every window in it |

`/win term|menu|vsplit|split|pick|close|undo|only|next|equal|zoom|rotate|broadcast|side|stack|main|grid|tab|tabnext|tabprev|tabclose|totab`
does the same; `vsplit`, `split` and `tab` open a new chat without asking.

Inside a terminal every resize needs the prefix: a second `>` on its own goes to
the program. Dragging the line works there as anywhere.

**Layouts.** Side by side, stacked, one big window with the rest beside it, or
a grid. They arrange the windows you have, and open new chats when there are
too few: two for side by side and stacked, three for one big, four for a grid.

**Undo.** `u` puts a closed chat back where it was, at its old size, with its
draft. It also undoes `o` and a closed tab. If the layout has changed since, the
chat opens beside the focused window. The last 20 closes are kept until bone
quits or reloads. A closed terminal's program has stopped, so it does not come
back.

**Tabs.** Each tab is a whole layout of windows, as tmux's windows or Vim's
tab pages are. With two or more, a row of them sits over the windows: the
number, the focused window's name, `·3` for three windows, a spinner or `•`
for a running or unseen chat. A click shows a tab, a middle click closes it,
a right click opens the menu, `+` opens one. A row too long for the window
keeps the shown tab in view, and in the desktop app it scrolls sideways. A terminal in a tab not shown is out of
sight, its program still running; focusing it (ctrl+] or a click on its tab)
shows its tab. Closing a tab's last window closes the tab. The tabs are saved
and come back after a restart (their chats; terminals end with bone).

`/win only` closes every other window but keeps the active terminal or panel.
Closing or leaving the last panel returns to the existing chat without
creating another buffer.

## Mouse

- Click a window to focus it; the wheel scrolls the window under it.
- Drag the line between two windows to resize them. Between stacked windows,
  take the line anywhere past the name.
- Drag a name onto another window to move it there. The center swaps the two;
  an edge (the outer fifth of the shorter side, the nearer one in a corner)
  splits that window. An outline shows which, and a side too small to split
  swaps instead. Letting go over the same window or outside the windows cancels.
- Drag a name onto a tab to move the window there, or onto `+` for a new tab.
- `✕` or a middle click on the line closes a window, a double click fills the
  screen and goes back, and a right click opens the menu.

A window that fills the screen keeps its line, so `⋯` offers the way back.
Moving windows is off until then.

## In the desktop app

The same windows, menu, keys and `/win` commands, drawn beside the sessions
sidebar. The focused window has the composer; the others show their unsent
text, and a click there focuses that window. On a phone the line is taller and
the menu's rows are larger.

Needs a Bone whose GUI library has `bone.nodes.window.area` (3.0.3 and later).
Panel windows also need `window.panel`, `window.embed`, and
`window.attach_panel`. The plugin installs that hook, so a terminal and any
other focusable node panel use the same line, resize, drag, zoom, and focus
behavior. With an older or custom library the plugin says so and leaves the
window alone.

## Terminals

Prefix then `t`, and the menu, open a terminal in a new window: the `term`
plugin's when it is loaded, else Bone's own. `/term` and `ctrl+]` / `ctrl+5`
open it in a window too, or refocus the last one; press again inside it to
return to the chat prompt, in the chat's own tab if the terminal has a tab to
itself. When the screen is narrower than 80 columns, and always on the phone, a
terminal opens in a new tab. The line and the tab show its program or folder.
It is a window like the others: move to it, swap,
resize, zoom or close it. The prefix and `ctrl+alt+arrows` work inside it; every other key goes
to the program. When the program ends the window closes, and closing the window
stops the program. Terminals are not saved with the windows.

## Notes

- Opening a session another way (`ctrl+o`, a sub-agent, `ctrl+n`) changes
  what the focused window shows, or focuses the window that already has it.
- The tree replaces the `chat` leaf of whatever `bone.ui.layout` you have.
  Rows above the chat stay where they were; the rows under it (prompt,
  statusline…) go into every window. Docked panels sit beside the focused
  window; put a panel in the layout (`{ panel = "id" }`) to place it elsewhere.
- A window whose session is deleted closes.
- A chat in another window that asks you something (an `ask_user` question,
  an approval) gets the focus, in another tab too. While the chat you are in
  is waiting on you itself, the focus stays; the other window gets it once
  yours is answered.
- Another plugin that swaps a row under the focused chat (`ask_user` puts its
  question where the prompt was) keeps that swap while windows change.
- With *Watch sub-agents* on (`/config` → Windows), each new sub-agent opens
  in a window under its owner's.
- The windows, their sizes and zoom state are saved, and come back at the next
  start, without their terminals. A Lua configuration reload keeps the current
  layout and reuses the existing chat buffers, including blank chats and their
  unsent drafts. A failed reload leaves the old layout alone. An update of this
  plugin keeps the chat windows and the running terminals, each terminal then in
  a tab of its own.
- Buffer numbers are reused only within a Lua reload, never across restarts.
- A session shows in one window at a time.
- Zoom follows whichever window has the keyboard, including a panel revealed
  from beneath it. A hidden panel is shown before it is focused.
- Colors in the terminal app: `WinBarActive` and `WinBarRule` (the focused
  window's name and line), `WinSeparator`, `WinTab`, `WinTabActive`, `WinDrop`.

## Tests

```sh
luajit tests/windows_test.lua
BONE_BIN=/path/to/bone python3 tests/windows_tmux_test.py  # requires tmux; isolated config, no model calls
```
