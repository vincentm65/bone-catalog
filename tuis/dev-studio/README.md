# Dev Studio

The standard UI with new settings, menus and colors, for the terminal and the
desktop app.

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

Most of the changed screens replace bone's own files whole, so a later bone
change to those screens shows up here only when Dev Studio is updated.
