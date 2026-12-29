# Dev Studio

A library for the terminal and desktop app. Version 1.1.0 gives the catalog,
help, pickers and plugin dialogs a common layout in each app.

* Terminal menus group related choices, align descriptions and shortcuts,
  and trim hints to fit small windows. Catalog confirmations keep the list in view.
* Desktop dialogs center over the window. The model picker stays next to the
  composer and chat menus stay next to the chat you clicked.
* Desktop chats have an 800 px reading column by default. Click a tool card
  to expand it; the tool detail setting still controls grouping and previews.

* Settings fill the page in the desktop app, with the list of pages on the
  left and a search; in the terminal they are a card with a list of sections.
* A command menu that searches commands, settings and chats: `/menu`, or
  ctrl+shift+p.
* A new model picker in both apps.
* A menu for each chat in the desktop sidebar: rename, copy as Markdown,
  archive, fork (with the Fork plugin) and delete, which asks first.
* A light theme and a choice of accent colors.

Install from `/catalog`, then switch with `/tui use dev-studio` in the terminal or
`/gui use dev-studio` in the desktop app. The desktop app follows the terminal's
choice until it has one of its own. `standard` in place of `dev-studio` goes
back.

The library uses bone's catalog actions, popup and element renderers, and tool
views. Plugins that draw their own dashboards or use fixed coordinates keep
their own layouts. Native file dialogs belong to the operating system. Some
screens, including settings, replace bone's files and may need updates when
bone changes.
