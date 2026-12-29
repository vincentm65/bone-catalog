# Windows

Panes side by side, each with its own strip of tabs, as in an editor. A tab is
one chat or one terminal (or any other focusable node panel). Each chat streams
live with its own prompt and statusline. The active pane has the keyboard; the
last chat you were in is the one chat actions change. Other chats show their
drafts and are drawn by Rust from their own render cache, so a background chat
costs nothing until its session changes.

Needs a Bone with `chat:<id>`, `prompt:<id>` and `statusline:<id>` layout
leaves, `bone.chat.open` and `bone.ui.geometry`. The panes themselves
(tabs, splits, focus, the menu, keys, saving) are `lua/windows/tree.lua`; `tui.lua`
and `gui.lua` draw them.

## The tabs

Every pane has one line of tabs over it. A tab shows its chat's title, or its
terminal's program or folder; the shown tab of the focused pane is in the accent
color. A spinner before a name means that session is running; a `•` means a turn
finished there since you last looked. `✕` closes a tab, `+` opens one in that
pane, and `⋯` at the end opens the menu. One chat on its own has no line. A strip
too long for its pane keeps the shown tab in view; in the desktop app the wheel
scrolls it, on a phone a finger does.

A chat never takes a terminal's place. Opened while you are in a terminal, it
shows in the pane of the last chat, or in a tab of its own if there is none.

## The menu

`⋯`, a right click on a tab (hold the tab on a phone), `/win menu`, or `alt+w`
alone for a moment all open the same menu: a new tab or terminal, splits, fill the
window, arrange, undo, and closing the tab by name, each with its shortcut beside
it. Click a row, press its key, or use the arrows and enter. Esc, a click outside,
or back on a phone closes it.

A new tab or split asks what to show: a new chat, a terminal, or one of your
chats. Esc there opens nothing. A chat that is already open is focused instead.

Closing a terminal in which a program is running asks first, whichever of its
splits runs it: stop it and close the tab, or keep it. An idle shell closes at
once.

## Keys

`ctrl+alt+arrows` moves between panes, from inside a terminal too.

Everything else is the prefix (`alt+w` by default; `/config` → Windows), then:

| Key | Does |
|---|---|
| `c` | a new tab in this pane; asks what to show |
| `v` / `s` | a new pane on the right / below; asks what to show |
| `t` | open a terminal in a new pane, right of this one |
| `p` | pick the chat this tab shows; in a terminal, open one in a new tab |
| `1` … `9` · `n` `N` | that tab of the pane · the next one, the one before |
| `h` `j` `k` `l` (or arrows) | focus the pane in that direction |
| `w` | focus the next pane |
| `;` | focus the tab you were in before |
| `H` `J` `K` `L` | move the tab to the pane in that direction, or split it off that way at the edge |
| `m` | move the tab to a pane of its own |
| `a` | arrange the panes: side by side, stacked, one big, a grid |
| `<` `>` / `-` `+` | narrower / wider, shorter / taller; repeat without the prefix for a second |
| `=` | make every pane the same size |
| `z` | fill the window with this pane, and back |
| `r` | rotate: every pane moves one place along |
| `b` | broadcast: messages you send also go to every other chat on screen |
| `q` or `x` | close the tab (the session stays) |
| `u` | bring back the closed chat |
| `o` | close every other tab |

`/win term|menu|vsplit|split|pick|close|undo|only|next|equal|zoom|rotate|broadcast|side|stack|main|grid|tab|tabnext|tabprev|tabclose|pane`
does the same; `vsplit`, `split` and `tab` open a new chat without asking.

Inside a terminal every resize needs the prefix: a second `>` on its own goes to
the program. Dragging the line works there as anywhere.

**Arranging.** Side by side, stacked, one big pane with the rest beside it, or a
grid. They arrange the panes you have, tabs and all. When there are too few (two
for side by side and stacked, three for one big, four for a grid), tabs get panes
of their own, then new chats open.

**Undo.** `u` puts a closed chat back in its pane, at its old place and size, with
its draft. It also undoes `o`. If the layout has changed since, the chat opens in
its old pane, or beside the focused one if that is gone. The last 20 closes are
kept until bone quits or reloads. A closed terminal's program has stopped, so it
does not come back.

**Background tabs.** A terminal in a tab not shown is out of sight, its program
still running; focusing it (ctrl+] or a click on its tab) shows it. Closing a
pane's last tab closes the pane.

`/win only` closes every other tab but keeps the active terminal or panel.
Closing or leaving the last panel returns to the existing chat without
creating another buffer.

**From 1.12 and before**, where a tab was a whole layout of windows: the layout
that was shown stays as it was, and the chats of the other tabs become tabs of its
focused pane.

## Mouse

- Click a pane to focus it; the wheel scrolls the pane under it.
- Drag the line between two panes to resize them. Between panes one over the
  other, take the tab line anywhere past the tabs.
- Drag a tab along its strip to reorder it, or into another strip to put it there.
- Drag a tab over a pane: the middle adds it there as a tab, an edge (the outer
  quarter, the nearer one in a corner) splits that pane. An
  outline with a label ("Add as a tab here", "Split right") says which before you
  let go; a side too small to split adds a tab instead. Letting go outside the
  panes cancels.
- `✕` or a middle click closes a tab, a double click on the line past the tabs
  fills the window and goes back, and a right click opens the menu.

A pane that fills the window keeps its tabs, so `⋯` offers the way back.
Dragging tabs is off until then.

## In the desktop app

The same panes, menu, keys and `/win` commands, drawn beside the sessions
sidebar. The focused pane has the composer; the others show their unsent text,
and a click there focuses that pane.

**On a phone** one pane shows at a time, with every tab in one strip of 44 px
tabs, and the menu leaves out splitting. Only the shown tab has a `✕`. From
560 px wide (unfolded, or on its side) panes sit side by side and tabs drag as on
a desktop; in a strip too full to fit, a finger along it scrolls, and pulling a
tab out of it starts the drag. Folding puts every tab back in one strip, and
unfolding brings the panes back.

Needs a Bone whose GUI library has `bone.nodes.window.area` (3.0.3 and later).
Panel tabs also need `window.panel`, `window.embed`, and
`window.attach_panel`. The plugin installs that hook, so a terminal and any
other focusable node panel use the same tabs, resize, drag, zoom, and focus
behavior. With an older or custom library the plugin says so and leaves the
window alone.

## Terminals

Prefix then `t`, and the menu, open a terminal in a new pane: the `term` plugin's
when it is loaded, else Bone's own. `/term` and `ctrl+]` / `ctrl+5` open it in a
pane too, or refocus the last one; press again inside it to return to the chat
prompt. When the screen is narrower than 80 columns, and on a folded phone, a
terminal opens as a tab instead. It is a tab like the others: move to it, drag,
resize, zoom or close it. The prefix and `ctrl+alt+arrows` work inside it; every
other key goes to the program. When the program ends the tab closes, and closing
the tab stops the program, after asking if one is running (with the `term` plugin
2.2 or later). Terminals are not saved with the tabs.

## Notes

- Opening a session another way (`ctrl+o`, a sub-agent, `ctrl+n`) changes
  what the last chat tab shows, or focuses the tab that already has it.
- The tree replaces the `chat` leaf of whatever `bone.ui.layout` you have.
  Rows above the chat stay where they were; the rows under it (prompt,
  statusline…) go into every pane. Docked panels sit beside the focused
  pane; put a panel in the layout (`{ panel = "id" }`) to place it elsewhere.
- A tab whose session is deleted closes.
- A chat in another tab that asks you something (an `ask_user` question,
  an approval) gets the focus. While the chat you are in
  is waiting on you itself, the focus stays; the other tab gets it once
  yours is answered.
- Another plugin that swaps a row under the focused chat (`ask_user` puts its
  question where the prompt was) keeps that swap while panes change.
- With *Watch sub-agents* on (`/config` → Windows), each new sub-agent opens
  in a pane under its owner's.
- The panes, their tabs, sizes and zoom state are saved when bone quits, and come back at the next
  start, without their terminals. A Lua configuration reload keeps the current
  layout and reuses the existing chat buffers, including blank chats and their
  unsent drafts. A failed reload leaves the old layout alone. An update of this
  plugin keeps the chats and the running terminals, each terminal then in a tab
  of its own.
- Buffer numbers are reused only within a Lua reload, never across restarts.
- A session shows in one tab at a time.
- Going to another pane ends zoom, and shows them all again. Tabs of the zoomed
  pane switch without leaving it.
- Colors in the terminal app: `WinBarRule` (the focused pane's tab line),
  `WinSeparator`, `WinTab`, `WinTabActive`, `WinDrop`.

## Tests

```sh
luajit tests/windows_test.lua
BONE_BIN=/path/to/bone python3 tests/windows_tmux_test.py  # requires tmux; isolated config, no model calls
```
