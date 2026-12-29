# Git Diff

Review what changed in the session's folder, beside the chat, in the terminal and
the desktop app. Every changed file is in one scrolling view, new files included,
so you can step from change to change without opening files one by one.

Install `git-diff` through `/catalog`. Requires Git. It only reads: nothing here
stages, reverts or edits a file, and Git's index is left as it was.

`/diff` or `ctrl+d` opens the view, comes back to it from the prompt, and closes it
when it has the keyboard. `/diff refresh` reads from Git again. Where bone shows a
count of changed lines, a click on it does what `/diff` does.

## Pages

- **1 Uncommitted**: your edits since the last commit, new files included. `s`
  narrows it to **Unstaged** or **Staged**, which shows how many files are staged.
- **2 Commits**: the commits on your branch, first those the main branch lacks. Open
  one to see its diff. The first row, "Whole branch in one diff", is everything since
  the branch left the main one, uncommitted edits included.
- **3 Branches**: every branch, with how far it is ahead of or behind the main one.
  Open one to see its commits.

The main branch is `origin`'s default, `main` or `master`, local or on `origin`. It
uses what Git last fetched.

A diff has a file tree on its left; a narrow window shows one or the other. In the
terminal's tree, `+` is a new file, `−` a deleted one, `→` a moved one, `!` a conflict
and `•` any other change.

## Keys

| Key | |
|---|---|
| `1` `2` `3` | Uncommitted, Commits, Branches |
| `enter` | open the commit, branch or file; in the diff, collapse or expand the file |
| `esc` | go back; from the first page, return to the prompt |
| `up` / `down`, `k` / `j`, page keys, `space`, wheel | scroll, or move in a list |
| `g` / `G`, `home` / `end` | top / end |
| `n` / `p` | next / previous change |
| `]` / `[` | next / previous file |
| `c` | collapse or expand every file |
| `f` | show or hide the file tree |
| `tab` | move between the file tree and the diff |
| `/` | find a file, commit or branch by name |
| `s` | switch between All, Unstaged and Staged |
| `v` | mark the file reviewed, fold it and go to the next one; again to undo |
| `a` | put the change, commit or branch in the prompt, to ask about it |
| `r` | read from Git again |
| `w` | wide view, and back |
| `?` | every key |
| `q`, `ctrl+d` | close |

Everything named on screen can be clicked too.

## Good to know

- The words that changed inside a line stand out when a block of lines is replaced
  by as many lines.
- A reviewed file opens again once it changes. Reviews last until bone closes or
  reloads.
- Files with more than 800 changed lines start folded.
- The view follows the agent: it reads the changes again after each tool call and
  turn, and keeps your place. For edits made elsewhere, press `r`.
- Up to 32 MB of changes are shown. Beyond that the view shows the files that fit and
  says the rest is left out. If Git needs over 15 seconds, new files are left out.
