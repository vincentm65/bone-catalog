# Dev Preview

Bone's standard TUI with the changes from the dev library, packaged so they
can be tried on another machine before a release build has them. Only the
changed files are here; every other file is bone's built-in one.

Use it with `/tui use dev-preview`; go back with `/tui use standard`.

## What changes

- **Nothing typed is lost.** Esc never clears the draft. ctrl+c clears it
  (images too) and says so; ctrl+z brings it back. A second ctrl+c on an empty
  prompt quits; ctrl+d quits on an empty prompt.
- **Esc backs out one layer at a time:** a selection, the / menu, a message,
  then a running turn.
- **Only you move the focus.** Nothing pops up at launch.
- **The sidebar (ctrl+o)** takes about 40% of the screen (28–48 columns,
  or the width you set or dragged to) and floats over the chat on narrow
  screens. ctrl+o selects an open sidebar; a second press closes it.
  Running chats stay under Active with a spinner and a clock.
- **The / menu** puts the best match on top and shows aliases dim on their
  command's row (`/help  ?`).
- **One message format** (`Saved · Model = X`); `/model` asks before adding
  a model it does not know.
- **Status line:** `model · ctx N · session N · cache N%`.
- Higher-contrast black and graphite colors, `/settings` and health fixes.

These are the same changes merged into bone3 `main`; a bone built from it
has them in the standard UI, and this package is then not needed.
