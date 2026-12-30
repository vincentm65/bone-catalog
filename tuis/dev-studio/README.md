# Dev Studio

A library for the terminal and desktop app. Settings, the catalog, help and the
screens of the Subagents, MCP, Usage and Context plugins are pages of one
settings window.

* Terminal menus group related choices, align descriptions and shortcuts,
  and trim hints to fit small windows.
* Desktop dialogs center over the window. The model picker stays next to the
  composer and chat menus stay next to the chat you clicked.
* The desktop chat, its header and the message box are bone's own.
* The desktop's chat sidebar has Config after Processes. Settings keep that
  sidebar, at the same width, with the list of pages in place of the chats;
  Chats and Processes go back. Details open in a panel on the right, and a button
  at the bottom shrinks settings to a window over the chat. The terminal has the
  same pages in the same groups.
* In the terminal the panes are the list of pages, the page, and its detail.
  Up and down (or `j`/`k`) move in the focused one, right or Enter goes in,
  left goes back. Models and providers, Tools, Hooks, Installed, the Catalog
  and the option pages are a list beside its detail.
* In the terminal's Catalog, "Update all" is the first row while there are updates
  (or press `u`). Space ticks packages; Enter then updates or installs the ticked
  ones, `x` removes them, `a` ticks everything new or outdated and `n` clears.
* The terminal's chat sidebar (ctrl+o) has a Config tab after Processes. Click
  it, or press Tab or shift+Tab to reach it, and settings open with their list of
  pages in the sidebar's place. Esc goes back to the sidebar. A window too narrow
  for both shows settings alone.
* The message box has the chat sidebar's background. Menus and the `/` list have
  a different one, so they stand out from the chat.
* In the terminal, Usage and Context are the full dashboards with the keys of
  their popups, except that left returns to the list of pages and right does
  nothing: change the period or the view with the numbers (Tab too in Context).
  On the desktop, left and right change them.
* `/subagents`, `/mcp`, `/usage`, `/context`, `/catalog` and `/help` open settings
  on their page. The first four show only while their plugin is on; the library
  needs none of them. Other plugins are under Installed.
* A command menu that searches commands, settings and chats: `/menu`, or
  ctrl+shift+p.
* A new model picker in both apps. Left and right (or a click on the desktop) set
  the thinking level, which is saved for the selected model's provider.
* A menu for each chat in the desktop sidebar: rename, copy as Markdown,
  archive, fork (with the Fork plugin) and delete, which asks first.
* A light theme and a choice of accent colors.

Install from `/catalog`, then switch with `/tui use dev-studio` in the terminal or
`/gui use dev-studio` in the desktop app. The desktop app follows the terminal's
choice until it has one of its own. `standard` in place of `dev-studio` goes
back.

The library uses bone's catalog actions, popup and element renderers, and tool
views. A plugin that opens a `bone.ui.popup` of its own keeps its own layout. Native file dialogs belong to the operating system. Some
screens, including settings, replace bone's files and may need updates when
bone changes.

## A settings page for a plugin

The library adds `bone.ui.page`. Test for it, so the plugin still works in other
libraries:

```lua
local page = bone.ui.page and bone.ui.page({
  name = "notes", title = "Notes", group = "Activity", icon = "chat",
  desc = "What you wrote down.",
  view = function(query)
    return { sections = { { title = "Notes", rows = {
      { id = "first", title = "First note", desc = "Buy milk", press = function() end },
    } } } }
  end,
})
bone.cmd.create("notes", function(arg)
  if page then page:open(arg) else open_popup() end
end, { desc = "Your notes" })
```

* `name` is the plugin's folder name, so the page can hold the options of its
  `manifest.json`: a section lists them by key in `options`.
* `group` is `Agent`, `Plugins`, `Activity` or `""` (the bottom); `order` places it
  in the group and `badge` returns a count.
* `view` returns `sections`, and if it wants them `detail` (the panel on the
  right), `tabs`, `action`, `search`, `chip` and `hints`. A section has `rows`,
  `options`, a `chart` or `text`.
* `screen(arg)`, terminal only, replaces the rows with your own drawing: return
  `lines(ctx)`, `on_key(key)`, `hints()` and optionally `click(row, col)` and
  `editing()`.
* `enter(arg)` runs when the page opens, `leave()` when it closes and
  `on_key(key, row)` before the page's own keys.
* `page:update()` draws it again, `page:active()` tells whether it is showing.
