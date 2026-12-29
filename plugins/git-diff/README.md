# Git Diff

Review what changed in the session's folder, beside the chat, in the terminal and
the desktop app. Every changed file is in one scrolling view, new files included,
so you can step from change to change without opening files one by one.

Install `git-diff` through `/catalog`. Requires Git. It only reads: nothing here
stages, reverts or edits a file, and Git's index is left as it was.

`/diff` or `ctrl+d` opens and closes the view. `/diff refresh` reads the changes
again. Where bone shows a count of changed lines, a click on it opens the view too.

## Keys

| Key | |
|---|---|
| `n` / `p` | next / previous change |
| `]` / `[` | next / previous file |
| `f` | pick a file from a list |
| `v` | mark the file reviewed, fold it and go to the next one; again to undo |
| `a` | put the change's file and lines in the prompt, to ask about it |
| `enter` | fold or open the file |
| `z` | fold or open every file |
| `s` | switch between All, Unstaged, Staged and Branch |
| `w` | wide view, and back |
| `up` / `down`, `k` / `j`, page keys, `space`, wheel | scroll |
| `g` / `G`, `home` / `end` | top / end |
| `r` | read the changes again |
| `esc` | back to the prompt, leaving the view open |
| `q`, `ctrl+d` | close |

Click a file's header to fold it, a change to make it the current one, or a scope
to switch to it. The desktop app also has buttons for the changes, the file list,
asking and marking a file reviewed.

## What it shows

- **All** compares the folder with the last commit, new files included; before the
  first commit, with nothing. **Unstaged** compares it with what is staged, new
  files included. **Staged** is what the next commit would hold.
- **Branch** is everything since your branch left the main one: its commits, what
  is not committed yet, and new files. The main branch is `origin`'s default, `main`
  or `master`, local or on `origin`, whichever is closest. On the main branch
  itself, that is what you have not pushed. It uses what Git last fetched.
- The branch you are on is named at the top, or at the bottom of a narrow terminal.
- The words that changed inside a line stand out when a block of lines is replaced
  by as many lines.
- A reviewed file opens again once it changes. Reviews last until bone closes or
  reloads.
- Files with more than 800 changed lines start folded.
- The view follows the agent: it reads the changes again after each tool call and
  turn, and keeps your place. For edits made elsewhere, press `r`.
- Over 4 MB of changes, or 15 seconds in Git, new files are left out first, and the
  view says so. If that is still too much, it asks for a smaller scope.
