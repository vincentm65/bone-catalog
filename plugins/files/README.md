# Files

A file manager, a file viewer, a text editor and a table for CSV files, in one sidebar docked at the
right of the chat — in the terminal and the desktop app alike. `/files` opens it:
the conversation's folder as a tree you expand in place, a search, and a list of what
changed. Three tabs (Files, Search, Changed) sit above the content. Opening a
text or code file puts you straight in the editor; a picture, a PDF or a binary
file opens in the preview. No windows: it all happens in the panel, which takes
half the window (the `width` setting says otherwise).

**In the desktop app** the panel draws its own look (`files.look`), on one flat
surface with hairlines between its parts: the folder's last two breadcrumbs (press one
to go there; `…` goes up and shows the whole path), a tree with drawn chevrons and file-type icons,
and Git's letters and this session's edits as small marks at the right. An open file
takes the room on the right, with line numbers, the current line lit, syntax colors
and a caret you can place with a click; the tree narrows to a column on its left, as
editors have it, showing the open file, and the panel widens by a tenth (the
`tree_side` setting set to `right` keeps the tree at the window's edge instead). `esc` in the file gives the
keys to the tree (the file stays open), `tab` gives them back, and `esc` in the tree
closes the file. The search groups its results under their file and marks the term.
The file bar keeps to the name: where the caret is shows once it has moved, *Edit ·
Changes* once there are changes (Markdown and HTML always have their *Preview* and
*Split*), and the keys are behind the `?` in the header rather than under every pane.
**In a terminal** the panel draws its own lines (`files.tlook`), in the
colorscheme's colors: breadcrumbs, the file beside the tree — the tree on the left —
when the panel is wide enough (90 columns and more; one of them when it is not), tabs
and the file bar,
syntax colors, the caret's line, a selection drawn as one, find's matches, the
bracket pair, Git's change bars in color, and quick open, a name to give and the
menus as cards over the panel. The mouse places the caret, drags a selection, takes a word
with a double press, presses rows, tabs and crumbs, opens a row's menu with the right
button, and closes a card with a press beside it; the wheel scrolls. Every color is a group linked to one of the scheme's (`FilesTSelect`,
`FilesTLine`, `FilesTMatch`, `FilesTAdded`…), so a scheme or `bone.hl.set` restyles
it. The `tui_look` setting set to `elements` draws it with the shared elements
instead — which a TUI library can restyle — one pane at a time,
and `esc` from the file goes back to the tree; the file stays open in its tab
(`tab` or `ctrl+tab` brings it back). Quick open, the filter, find, a name to give a
file and the open files are rows of their own there, and the change marks ride
beside the line numbers: `+` added, `~` changed, `_` lines taken out above.

**Getting around.** `ctrl+p` (or `p` in the tree, or the header's *Go to file*)
finds any file under the folder by a few letters of its path, in order: a match in
the name, at the start of a word or in one run ranks higher, the files you opened
last come first (they are kept across restarts), and `name:42` opens it at line 42.
The list comes from ripgrep, so what `.gitignore` keeps out stays out. In a terminal the tree's own
filter (`f`) shows the files and folders anywhere under the
folder whose names hold the letters, under the folders that hold them (quick open's
list; the folders read so far while it is read); what `.gitignore` keeps out is still listed, dimmed. In the desktop
app the folder the top row sits in stays pinned over the list while you scroll, and
`f` opens Go to file: a name is found in one place there, and the contents in Search.

**Browsing.** With room for a file beside the tree, moving through the tree shows the file
under the cursor as you go, and the keys stay in the tree. It is one preview tab, its name
in italics, that the next file takes over; a single click, a search result, a path pressed
in the chat, the next file of a review and *Follow* use the same tab. The file stays in a
tab of its own once you mean to keep it: `enter`, an edit, a second click on its row, a
click on its tab or on the word *preview* over it, or `P`. `esc` closes the preview and
pauses previews until you open a file; `V` turns them off and on, and the `preview_on_move`
setting says how they start. A file over 1 MB shows its start (the file bar says so), and an
empty or a binary one is named, not opened. A file over 50 MB shows its start when you open it
too: *Open all of it* in the file bar, or `e`, reads the whole file. A file with unsaved work
always shows that work. A terminal needs a panel of 90 columns for it, and
while Neovim or another editor of yours is open beside the tree there are no previews.

**What can I press?** The panel's last line names the few keys that matter where you are.
`?` lists all of them for that pane, and enter or a press on one does it; where letters are
typed into the file or a search, the list is on `alt+h`. `m` opens the menu of everything
that can be done to the row the keys are on, the right click's menu.

**Where it opens.** In the conversation's folder; a chat with no message yet has no
session, so the panel opens where its session will start: the folder bone was started
in (or `/cd` moved to), not your home folder. `ctrl+k` names files from there too.

**After a reload.** The panel keeps what it holds as it changes (`bone.state`): the
folder, the folders open in it, the tabs with their carets, and the text of a tab with
unsaved work. When the plugin reloads (its files changed, `/plugins`) in the same bone
process, the panel opens again as it was, unsaved text and all; a file that moved
meanwhile says so. Each bone process keeps its own: with two terminals open (or a
terminal and the desktop app), a reload in one brings back its own tabs, never the
other's.

**After a restart.** A new start of bone opens the panel as you left it in that project: the
folder, the folders open in it, the sort, hidden files shown or not, and the tabs you kept with
their carets, for the thirty projects used last. The preview tab is not kept, nor is unsaved
text (another bone may hold it), and a text file over 1 MB is not opened again.

**Tabs.** Each file you open is a tab, and keeps its own unsaved work, caret and undo:
`ctrl+tab` and `ctrl+shift+tab` go through them, `ctrl+w` closes one (twice when it
holds unsaved work), a middle click too. Twenty at most; the oldest one with nothing
unsaved makes room. tmux and many terminals send a plain `tab` for `ctrl+tab` (which
the editor types into the file), so the same moves have keys every terminal sends:
`ctrl+pagedown` and `ctrl+pageup`, `alt+.` and `alt+,`, and `alt+1`…`alt+9` for that
file — its number leads its name in the strip. In a terminal too narrow for the file
beside the tree, the tree names the open files in a row over it (`open  1 app.lua ●
2 notes.md`), a dot on unsaved work, each a press away.

**Unsaved work is not thrown away by `esc`.** In a terminal `esc` in the tree closes
the open file only when it has nothing unsaved; with unsaved work it says so and hands
the keys to the prompt, the file still open. `ctrl+w` is how such a file is closed: it
shows the file, asks there, and the second `ctrl+w` leaves the changes.

**The editor.** Shift and the arrows (or a drag) select; `ctrl+shift+arrows` and
`ctrl+arrows` go by words (a drag past the top or the bottom keeps selecting as the
view follows), `home` goes to the line's first character and then its
start, a double click selects a word, `ctrl+a` all of it. Copy, cut and paste go
through the system clipboard (`wl-copy`, `xclip` or `xsel`): `ctrl+c` `ctrl+x`
`ctrl+v`. A shell that lost `WAYLAND_DISPLAY` (a tmux window opened after the variable
was dropped) still reaches the desktop's clipboard: the compositor's socket is looked
for beside it. With no desktop to reach — over ssh — the text goes to tmux's buffer
(`Copied to tmux`), else to the terminal itself (OSC 52). And whatever happens outside,
the last text copied is kept in the plugin, so copy and paste inside the editor work
everywhere; when it went no further the editor says `Copied in bone only`. The desktop app hands a focused panel its copy and cut as those keys from
bone's build of 6 November 2026 on; in an older one `ctrl+c` and `ctrl+x` never reach
the panel, and `ctrl+insert`, `shift+delete` and the right-click menu do the same
anywhere.
**Neovim, Vim or your own (in a terminal).** With the `editor` setting on `nvim`,
`vim` or `custom`, a text file opens in that program instead, in the term plugin's
terminal panel beside the tree — at the window's edge, the tree on its left (with
`tree_side` on `right`, between the chat and the tree) — at the line asked for, with
your own config. The
desktop app always uses its own editor. A second file goes to the same Neovim or Vim (`:hide e`, so
unsaved work stays in its buffer). `ctrl+]` gives the keys back to the prompt; a click
on the tree opens the next file there. When the program ends its panel closes, the tree
and Git's marks are read again, and the keys come back to the tree. `E` (or *Open in the
built-in editor* on the right-click menu) still opens the built-in one; it is also used
when the program is not on the PATH or there is no terminal to run it in.

Enter keeps the line's indentation, one step more after a line that opens a block,
and puts a closing bracket on a line of its own; a closing bracket typed on a line of
only indentation steps it back. The indentation is the file's own (a tab, two or four
spaces). `tab` and `shift+tab` indent the selected lines. The bracket at the caret and
its partner are marked. `ctrl+f` finds in the file (lower case matches any case),
`enter` the next, `shift+enter` the one before; `ctrl+l` goes to a line (`line:col`
too). At the edge of the line numbers a bar marks what changed since the last commit
— added, changed, or (a small wedge) lines taken out — from `git show HEAD:file`, kept
up to date as you type; a file Git does not track yet is all added. In the desktop
app long lines wrap (the file bar's *Wrap*, or `alt+z`): prose files wrap unless
you say otherwise, code does not, and a click or a drag lands on the row it is over.
In a terminal a selection is its lines in the accent color, with `⟨` `⟩` where it
starts and stops.

**With the agent.** When the agent writes the file you have open and you have not
changed it, the editor takes the new text and lights the lines that changed; with
unsaved work of yours it does not touch it and says the file moved. *Follow* (the
header's button, or `F`) opens each file the agent writes as it writes it. `ctrl+k`
names the file in the message you are writing — `src/app.lua`, or with lines selected
`src/app.lua:12-40` — for the agent to read.

**Several files at once.** `space` marks the row the keys are on (a dot at its left
edge; a press on that edge does the same), `shift` and an arrow mark a run, `ctrl+a`
all of them, `esc` clears the marks. What comes next is for the marked rows, or for
the one row when none is marked: `ctrl+c` copies and `ctrl+x` cuts (a cut row is
dimmed until it is pasted), `ctrl+v` puts them into the folder the keys are in —
copied, or moved — `delete` sends them to the Trash, `D` duplicates, `z` makes a
`.zip` of them. Nothing that is already there is written over: a name that is taken
gets “copy” after it and both are kept, and the note says so. A batch says how far it
is (*Copying 3 of 12 · name*). While the agent is working `ctrl+c` still stops it; an
idle chat leaves the key to the files.

**Taking it back.** `ctrl+z` in the tree takes back the last thing done to files: a
move goes back where it came from, a copy (or a duplicate, an extracted folder, an
archive just made) goes to the Trash, and what went to the Trash is put back where it
was (through `gio`). Thirty steps are kept, until the plugin is loaded again.

**Dragging.** Hold a row and take it to a folder (or to a file in it): the folder
lights up, and letting go moves the row there — or every marked row, when the one
held is marked. In a terminal and the desktop app alike; `ctrl+z` takes it back.
Files dropped on the desktop app's window from another program are copied into the
folder the keys are in when the tree has the keys, and go to the message otherwise
(the window does not say where they fell).

**Kept up to date.** Every two seconds the folders the tree has read are listed again
and set against what they held: a file made, removed, renamed or written by anything
— the agent, a build, another program — shows without `r`, with Git's markers asked
again a moment after the last change. Up to forty folders are looked at, none with
more than 3000 entries, and the looks grow further apart by themselves when one
takes long.

**In what order.** `S` orders the tree by name, by when a file last changed (the
newest first), by size or by kind; choosing the same again turns it round. Folders
stay first. With room for it each row says when it last changed — the time today,
the day this year, the month before that — beside its size.

**Places.** `g` lists the folders a file manager keeps a press away: home, this
chat's folder, the desktop's own (Desktop, Documents, Downloads, Pictures, Videos,
Music, as `user-dirs.dirs` names them), what is mounted (disks, sticks, shares),
and the Trash. In the Trash `u` (or the right-click menu) puts a file back where it
came from, and *Empty the Trash…* asks before it deletes.

**What a file is, and what opens it.** `i` shows a row's properties — kind, size (a
folder's is counted), when it changed, who may do what, where a link points, a
picture's size — each a press away from the clipboard. `O` lists the applications
registered for the file's kind, the desktop's default first, and opens it with the
one you choose (`o` is still the default one). `x` extracts an archive (zip, tar and
its squeezed forms, 7z, rar, through `bsdtar`) into a folder of its own name beside
it, so an archive of loose files makes one folder.

**Files.** `a` makes a file in the selected folder (a name with slashes makes the
folders on the way), `A` a folder, `R` (or `f2`) renames — the caret starts before the
extension, which `→` or `end` takes it into — `D` duplicates ("name
copy.ext"), `delete` moves to the desktop's Trash (`gio trash`, else trash-cli); where there
is no Trash (a system folder such as `/tmp`) it asks whether to delete for good —
only `y` (or the red button) does, any other key leaves it — `y`
copies the path and `Y` the full one. A right click on a row of the tree opens a menu
of the same (and *Show changes*, *Add to chat*, *Open with the desktop's app*); a right
click in the editor opens its own: cut, copy, paste, select all, add to chat, find, go
to a line, show changes. In the desktop app and in a terminal alike.

**CSV files, as a table.** A `.csv` or `.tsv` file opens as *Table* (beside *Edit*,
its text, and *Changes*; `alt+t` goes between the two): the columns' names over the
rows, each column as wide as what it holds, numbers on the right, the cell under the
keys lit. What separates the values (a comma, a semicolon, a tab, a bar) is found
from the file. Over the table stands where the keys are, how many rows there are,
and — when the column holds numbers — its sum, average, smallest and largest.
Arrows, `tab`, `home`, `end`, the page keys and a press move; `enter` (or `i`)
edits the cell, `c` clears it and edits, a digit starts a new value, `enter` keeps it
and goes down, `tab` keeps it and goes right, `esc` leaves it as it was; `x` empties
a cell. `o` and `O` add a row under and over, `A` a column after this one, `D` and
`X` take the row and the column out. `s` orders the rows by this column (numbers by
size, then words; again turns it round), `f` shows only the rows that hold a word,
`H` says whether the first row is the columns' names. `y` copies the cell, `Y` its
row, `p` pastes — a block copied from a sheet (tabs and lines) fills the cells from
here on. The table is the editor's own text seen another way: every change is
written back as CSV, a value that was in quotes staying in quotes, so `u` (or
`ctrl+z`) takes a step back, `ctrl+s` saves after the same check as any file, and
*Changes* shows exactly the cells that differ. A file over 4 MB is left as text.

**Pictures and PDFs.** A picture can be zoomed (`+` `−`, `0` fits it, `1` is its own
pixels, ctrl and the wheel, a double click) and, once larger than the pane, dragged
around; one that can be see-through sits on a checkerboard. A PDF's pages zoom the
same way (`w` the column's width), wider than the column too — then a drag, or shift
and the wheel, moves them sideways — and the page field over them (`g`) goes to a
page. Its pages are drawn twenty at a time, the next twenty as the list nears its end.

**HTML pages, as a browser draws them.** In the desktop app, with Firefox (or a
Chromium) installed, an `.html` file opens as *Page*: the browser, run without a
window, draws the file — its styles, its layout, what its scripts make — and the panel
shows that picture, as wide as the pane, scrolling. It is the text as it stands in the
editor (a stylesheet or a picture beside the file is found from where the file is),
drawn again a moment after you type; a page taller than 8000 points is drawn to
there. The browser runs in a profile of its own in the plugin's cache
(`~/.cache/bone/files/page`): none of your history, cookies or sign-ins, and it loads
what the page asks for, as a browser does. It is a picture: its links are not pressed
here (*Open in browser* is the page itself). *Reader*, beside it, is the plugin's own
reading of the page, described next, which loads nothing from the web until you say
so; the `html_view` setting set to `reader` opens pages that way, and so does a
machine with no browser.

**HTML pages, read.** *Reader* (called *Preview* where there is no browser) is the
page's content — beside *Edit* and *Changes* — drawn by the plugin in a column the
width of a page:
headings, paragraphs with their bold, italics, code, strike-through and highlights,
lists (nested and numbered), quotes, code blocks, tables (a header row, stripes, the
caption), rules, and pictures — beside the page, absolute, or `data:` URLs; one on
the web is named, not fetched. Links work: `#somewhere` goes there on the page, a
file beside it opens in the panel, a web or mail link goes to the browser or the mail
program. Small pictures (an icon, a badge) sit in the line; a
code block is colored by its `language-…` class, with a *Copy* button; a table's
columns of numbers line up on the right (or as its `align` says); `<kbd>` is a key,
a figure's caption sits under it, and `<video>`, `<audio>` and `<iframe>` are cards
that open what they hold (a clip beside the page, in the panel). A page of three
headings or more has *Contents*, to go to one. Pictures on the web are not fetched
until you press *Show them*, for that page. *Split* shows the text and the page side
by side, the page following as you type (Markdown too). It is the page's content,
not its CSS or its scripts: **Open in browser** in the file bar shows it as a
browser does. `e` or enter edits it, `alt+m` goes back to
the page, and it is drawn again as you type. A terminal shows it as Markdown.

**Files named in the chat.** In the desktop app each reply of the agent's ends with
the files it names, as chips — `app.lua :4-6`, `util.py`, a folder — and pressing one
opens it in the panel (the panel too, when it is closed) at its line, the lines it
names lit. A path counts when it is there: in the chat's folder, else in the one the
panel shows, written `path`, `path:42`, `path:12-40`, `path#L42` or as a Markdown
link. In a terminal the paths a reply names are drawn as links
(`FilesTLink`, the scheme's path color underlined) and a press on one does the
same. `/files links` (or `L` in the tree) lists the files the last reply named, to
open one, in either. So that the agent writes them that way, the core half adds a
line to its system prompt. A file that changed since the last commit opens at its change.
All of this is off by default: the `link_files` setting (*Open files named in the chat*)
turns it on.

**GIFs, videos and 3D models.** A GIF plays in the panel, at its own frame times,
with the picture's zoom and checkerboard (`space` stops and starts it): the plugin
reads the GIF itself, in Lua, and keeps its frames as PNGs in its cache, so nothing
has to be installed for it. A video shows its poster, a row of twelve pictures along
it (press one to play from there) and what it is — codec, size, length, frame rate,
whether it has sound — and plays a silent preview in the panel, twelve frames a
second, made twenty seconds at a time (each frame is read a few frames before it is
due and the one before stays under it, so the picture never goes black between
frames); a press on the bar along the bottom of the picture goes to that moment; **Open in player** (or `o`) hands it to mpv
(else Celluloid or VLC, else the desktop's own app) to watch with sound. A 3D model
(STL, OBJ, PLY, glTF or GLB, read in Lua) is drawn lit, and turns as you drag it (or
with the arrow keys); the wheel zooms, `w` shows its wires, a double click or `0`
puts it back. A model of more triangles than the panel draws is thinned by merging
the corners that lie close together, so its surface stays whole.

**ffmpeg, for videos.** A video needs ffmpeg (an APNG uses it too, when it is
there). When it is missing, the video says so and offers three things: **Install**
runs the system's package manager in a terminal (`sudo pacman -S --needed ffmpeg`,
`brew install ffmpeg`, `winget install --id Gyan.FFmpeg -e`, apt, dnf, zypper, apk
and others), **Download it for the panel** fetches a build into the plugin's own
folder (`~/.cache/bone/files/ffmpeg/bin`), and **Open in player** plays it outside.
The download says first how big it is and where it comes from, and is checked before
it is used: on macOS against a SHA-256 pinned here (evermeet.cx's ffmpeg 9.0.2), on
Linux (BtbN's builds) and Windows (Gyan's) against the SHA-256 GitHub publishes for
the file. The plugin's own copy is used before the one on the PATH.
`BONE_FILES_NO_FFMPEG=1` makes the panel act as if there were none, to see the offer.

The syntax colors are the plugin's own groups (`FilesKeyword`, `FilesString`,
`FilesNumber`, `FilesComment`, `FilesType`, `FilesHeading`, `FilesCode`,
`FilesQuote`), linked under the colorscheme's, so a scheme or `bone.hl.set` can
restyle them.

## What it does

| File | What the preview shows |
|---|---|
| Markdown · HTML | the document rendered, or a page's text without its markup |
| PDF | in the desktop app, its pages drawn (Ghostscript); its text, read by the plugin itself, behind the Pages · Text switch and in a terminal |
| Pictures | the picture itself, in the pane — or, in a terminal, what it is: `PNG · 1920×1200` |
| Anything else | its text, as it is |

**A picture, in the panel.** The preview reads the file's first few kilobytes and
takes its size from the header (PNG, JPEG and WebP), so the desktop app draws it in
the sidebar — as large as the panel allows, never larger than the file's own pixels,
centred, never taller than most of the pane. A terminal cannot draw it and says what
it is instead: `□ photo.png  PNG · 1920×1200`. Press the picture, or `o`, for the
desktop's own viewer, which shows it large.

**A PDF, in the panel.** The desktop app draws its pages as pictures, twenty at a
time, one under another, each as wide as the column allows (up to 760 pixels)
— `gs` does the drawing, as a bone job, into `~/.cache/bone/files-pdf/`, a folder
per file named by its SHA-256, so a file is drawn once and a changed file again;
the forty folders used last are kept. The Pages · Text switch over it (or `t`)
shows the text the plugin reads out of the file instead. Without Ghostscript the
text is what you get, as in a terminal.

**How deep the tree goes.** Only the folders you open are read, and each one is read
once — `r` reads them again. No folder is too deep to reach. 1500 rows is as far as
the list goes, and an expansion that runs into that says so instead of doing nothing.
A folder's children are indented under it; its chevron (`▸`, `▾` while open) leads
its name, and a file's name starts two cells in, so every name at a depth begins in
the same column. A file's size sits at the other end of its row (`4.1 KB`), asked of the file
when its folder is read, and it is the same word the preview carries.

**What the agent changed.** The core half keeps every `edit_file` and `write_file`
the session makes, and when each of its shell commands ran: a changed file whose time
falls within one is the session's too. The tree badges those files (`edited`, or
`edited ×3`), and so does the preview. The marks live in the plugin's state, so they
survive a reload. Times are whole seconds, so a file someone else saves while a command
runs is taken for the session's.

**Reviewing it.** The Changed tab lists *This session* first and Git's *Other changes*
under it, each file with the lines added and removed and whether it is staged. `enter` (or
a press) opens the file on its changes, `n` and `N` go from change to change and on into the
next file, and the bar over them says which one you are on (*Change 2 of 5*). `s` stages
that change alone, or unstages it; `x` puts it back as it was, and `ctrl+z` undoes that;
`ctrl+k` writes a comment on it into your message, with the file and its lines; `e` edits
the file there. The same
keys in the list are for the whole file: there `x` puts it back to the last commit, and a
file Git does not track goes to the Trash.

**What Git thinks.** `git status --porcelain -z` runs in the folder, from the
repository's own root so its paths match (a name with a space or an accent included),
and its markers ride along in the tree and the Changed tab — also for a project that
itself lives under a dot-folder (`~/.config/…`): only what is hidden *inside* the
folder shown is kept out until `ctrl+h`: `M` changed, `?` not tracked, `A` added, `D` deleted — the files
themselves, and where they sit in this folder, which the Git sidebar cannot show you.

**Searching the folder.** Press `s` or `/` and type; the hits become the list — the
line that matched, with `path:line` at its end — and `enter` opens the file at that
line. ripgrep
does the work when it is installed (`--hidden`, no `.git`, `--smart-case`, 400 hits
at most), `grep -rn -i` when it is not. A term in lower case matches either case —
`button` finds `Button` too — and a term with a capital in it is matched exactly.
Typing starts a search a quarter of a second after the last letter, so a whole word
costs one.

**When the file moved under you.** After every tool call the sidebar asks the core
what the shown file hashes to now; when it is not what it was when it was read, the
preview says *changed on disk since this was read* and `v` reads it again. A preview
is kept once read: choosing it again costs nothing.

The editor holds the file's lines with a caret in them. Opening another file keeps this one's unsaved work in its tab. In a terminal each line is a row you can press to put the caret there,
two hundred shown at a time. A line longer than the panel is drawn in part, around the
caret, with `…` at the ends where text was dropped. `home` is the line's real
beginning, indentation and all, and `pageup` `pagedown` move the caret a page (fifty
lines) so the lines shown follow it instead of the pane scrolling away from it.
`ctrl+g` stands the changes in place of the text: the buffer against the file as
Git's last commit has it (*Since the last commit · 6 added, 3 removed*), so a file
Git marks `M` shows what changed in it, your unsaved edits included. `b` compares
with the file as it was opened instead (what a save would write), and back; a file
outside a repository, or one being settled after it changed on disk, is compared
that way from the start. The lines taken out come before the ones put in, three
unchanged lines stand on each side of a change, longer stretches are folded with
their count, and where a line was changed rather than replaced, the part of it that
differs is bold and underlined. `d` in the tree (or *Show changes* on the right-click
menu) opens a file straight on its changes, in the panel's own editor whatever the
`editor` setting says; so does `enter` on a row of Changed, and `esc`
comes back to the list. `alt+m` shows a Markdown or HTML file as it reads. In the
desktop app the Edit · Changes · Preview switch over the file does the same.

**It will not write over someone else's work.** `ctrl+s` first asks the core what the
file hashes to. If it is not the file the editor read, the agent or another editor got
there first: the save is refused, the panel says so, and you choose — `ctrl+o` writes
your version over theirs, `ctrl+r` reads theirs instead.

## The keys

| Pane | Its keys |
|---|---|
| Everywhere | `?` (`alt+h` while typing) that pane's keys · `ctrl+p` go to a file · `ctrl+tab` `ctrl+shift+tab` the open files (in tmux: `ctrl+pagedown` `ctrl+pageup`, `alt+.` `alt+,`, `alt+1`…`9`) · `ctrl+w` close the one shown · `ctrl+k` add it to the message |
| Files | `↑` `↓` through the tabs and the tree (past the end, scroll) · `enter` open or close a folder, or open a file in a tab of its own (text in the editor; `space` marks) · `P` keep the previewed file · `V` previews on or off · `m` the row's menu · `e` edit (in a terminal, in the `editor` setting's program) · `E` the built-in editor · `o` open with the desktop's app · `v` the preview, read fresh |
| Files | `space` mark · `shift+↑` `shift+↓` mark a run · `ctrl+a` all · `ctrl+c` copy · `ctrl+x` cut · `ctrl+v` paste here · `ctrl+z` take the last file operation back · `z` zip · `x` extract · `g` places · `S` sort · `i` properties · `O` open with… · `u` put back (in the Trash) |
| Files | `d` what changed in the file · `p` go to a file · `f` filter (in the desktop app, go to a file) · `a` new file · `A` new folder · `R` `f2` rename · `D` duplicate · `delete` to the Trash · `y` `Y` copy the path · `F` follow the agent |
| Files (desktop) | `→` opens a folder or steps into it, `←` closes it or steps out to the one above · `home` `end` `pageup` `pagedown` · `tab` the open file · `esc` closes the open file (twice if unsaved; in a terminal a file with unsaved work stays open) · `ctrl+s` saves it |
| Files | `s` or `/` search · `c` the Changed tab · `r` read the folder, the marks and Git again · `backspace` `←` close the deepest open folder, or go to the folder above · `ctrl+h` hidden · `q` close the sidebar · `esc` hand the keyboard to the prompt — a bone that lights the focused panel's edge then leaves that edge grey (its hints say `F6`), an older one puts a dim `keys: prompt` badge on the panel's top row; a click, `F6`, `tab` or `focus_next` give them back |
| Search | typing edits the term · `backspace` a letter (and leaves it when empty) · `↑` `↓` the hits · `enter` opens a hit at its line · `alt+r` a regular expression, or plain text · `esc` back |
| Changed | `↑` `↓` · `enter` what changed in that file · `s` stage or unstage it · `x` revert it · `ctrl+z` take that back · `ctrl+k` comment on it · `e` edit · `g` show it in the tree · `y` `Y` copy the path · `m` its menu · `r` read it all again · `esc` or `←` back |
| Changes | `n` `N` the next change, the one before (then the next file) · `s` stage or unstage it · `x` revert it · `ctrl+z` take that back · `ctrl+k` comment on it · `e` edit · `b` since the last commit, or since it was opened · `esc` back |
| Table | arrows `tab` `home` `end` `pageup` `pagedown` move · `enter` `i` edit · `c` clear and edit · `x` empty · `o` `O` row under, over · `A` column · `D` `X` remove the row, the column · `s` sort · `f` filter · `H` header · `y` `Y` `p` copy, copy the row, paste · `u` undo · `ctrl+s` save · `e` or `alt+t` its text |
| Preview | `+` `−` `0` `1` zoom, fit, actual size · `g` a PDF's page · `w` its width · `t` a PDF's pages or its text (desktop) · `e` edit · `o` open outside · `v` (or `r`) read it again · `esc` or `←` back. 600 lines shown, the rest named |
| Editor | `ctrl+s` save (after checking the file on disk) · `ctrl+o` save over a file someone else changed · `ctrl+r` read it as it is on disk now · `ctrl+z` undo · `ctrl+y` (or `ctrl+shift+z`) redo · `ctrl+g` the changes (`b` there: since the last commit, or since it was opened) · `ctrl+shift+v` or `alt+m` read a Markdown or HTML file as it reads |
| Editor | `shift`+arrows, `home` `end` `pageup` `pagedown` select · `ctrl+←` `ctrl+→` by word · `ctrl+home` `ctrl+end` the ends · `ctrl+a` all · `ctrl+d` the word · `ctrl+c` `ctrl+x` `ctrl+v` (desktop: `ctrl+insert` `shift+delete` `ctrl+v`) · `ctrl+f` find · `f3` `shift+f3` again · `ctrl+l` go to line · `ctrl+backspace` a word back |
| Editor | `enter` newline (indented) · `backspace` (a step of indentation at a time) `delete` · `tab` `shift+tab` indent · `esc` closes find, then the selection, then goes back to the folder with the file still open in its tab |

A click selects, opens and gives the panel the keyboard.

## The commands

| Command | What it does |
|---|---|
| `/files [path]` | open the sidebar (at `path`, or in the conversation's folder); again with no path, it closes |
| `/files search <term>` | open the sidebar with the folder searched |
| `/editor <path> [line]` | open the sidebar on that file, at a line if you give one; a picture, a PDF or a video opens in the preview |
| `/explorer` · `/edit` | the same as `/files` · the same as `/editor` |

**`tab` finishes a path.** On these commands the first word is completed from the
folder it points into: `~` is the home folder too, hidden names are offered, a folder
keeps its `/` so the next `tab` goes deeper, and at most 30 names are offered. Only
the first word is completed — `/files`' second word is a search term (`tab` there
offers `search`) and `/editor`'s is a line number. A name matches in its own case.

## The settings

| Setting | Default | What it changes |
|---|---|---|
| `width` | 50 | the sidebar's share of the window, in percent (20–80); the editor takes a little more |
| `tree_side` | left | with a file open beside it, the side the tree takes: `left`, or `right` (the window's edge) |
| `html_view` | page | how an HTML file opens in the desktop app: `page`, drawn by the installed browser, or `reader`, its content read by the plugin |
| `preview_limit` | 256 | how much of a file the preview reads (KB); the rest is not shown |
| `mark_changes` | on | the badges, and the Changed tab |
| `show_git` | on | Git's markers in the tree and the Changed tab |
| `autorefresh` | on | asking the core, after each tool call, what changed |
| `follow_agent` | off | open each file the agent writes as it writes it (`F` switches it for now) |
| `preview_on_move` | on | with room beside the tree, show the file under the cursor as you move (`V` switches it for now) |
| `link_files` | off | the files a reply names open in the panel with a press, and the agent is asked to write paths as `path:line` |
| `editor` | built-in | the text editor in a terminal: `built-in`, `nvim`, `vim`, or `custom` (the desktop app keeps its own) |
| `editor_command` | — | the `custom` editor's line, `{file}` and `{line}` filled in (e.g. `hx {file}:{line}`, `micro +{line} {file}`) |

They are on the Files page of `/config`; the plugin reads them at load.

## What the core half does

`core.lua` registers what a frontend cannot do — `files.pdftext` (a PDF's text),
`files.open` (`xdg-open`), `files.hash` (a file's SHA-256 and size: how the panel
tells one read of a file from the next), `files.touched` (this session's writes,
newest first, and when its shell commands ran) — and hooks `tool_call`, `tool_result` and `turn_end` to build that
list: paths made absolute while a call starts, failed calls dropped, the last twelve
sessions kept. `/health` checks `xdg-open`.

`ui.lua` is the whole UI — one view of elements, drawn as lines by the terminal and
as widgets by the desktop app. It reacts to `tool/finished` (the marks, and the files
it shows) and `turn/finished` (that, plus a fresh `git status`), re-sizes on
`resize`, and puts its panel back after a runtime reload when it was open. A search,
a `git status` and a PDF read run as bone jobs; the editor writes through
`bone.fs.write`, which renames a temporary file over the file, so a save is never
half-written.

## The PDF reader

`files.pdf` reads a PDF as it is, in Lua: the objects (a page tree, the fonts), the
streams (inflated in the plugin, with a DEFLATE decoder of its own) and the text
operators in them — the text of the first twenty pages, with the pages' own fonts (a
simple font's codes, or a `ToUnicode` map). What it cannot read: a scanned page (a
picture of a page, with no text in it) — the preview says so — and a font whose codes
are mapped nowhere.

## What it needs

- `xdg-open` for opening a file with the desktop's app
- ripgrep for searching the folder (`grep` is used when it is missing)
- `find` for the size at the end of a file's row (`find -printf`; without it the
  rows simply say nothing about size)
- Git, for the markers and the editor's change bars
- `wl-copy`/`wl-paste` (or `xclip`, `xsel`) for the system clipboard; without them tmux's
  buffer, the terminal (OSC 52), and the plugin's own copy
- `gio` (or trash-cli) for moving to the Trash; `gio` for putting back from it, emptying it, and
  the list of applications that open a kind of file (with `xdg-mime` and `gtk-launch`)
- `bsdtar`, for extracting an archive and making a `.zip`
- Ghostscript (`gs`), for a PDF's pages in the desktop app (its text is shown without it)
- Firefox (tried here) or a Chromium, for an HTML file drawn as a page in the desktop app
  (without one, the plugin's own reader)
- ffmpeg and ffprobe, for videos (offered when missing: installed, or fetched for the panel)
- mpv, Celluloid or VLC to open a video with sound (else the desktop's own app)
- Neovim or Vim, for the `editor` setting in a terminal, and the term plugin for it
  to run in

**Where it runs.** Linux is where it is used and tried. macOS takes its own tools —
`open`, `pbcopy`, the Trash through `trash` or the Finder, BSD `stat` and `shasum` —
but has not been tried here; the reload that puts the panel back as it was reads
`/proc`, so on macOS a reload opens the panel fresh. Windows runs a plugin's jobs in
PowerShell, and most of this plugin's jobs are shell lines: only the ffmpeg fetch is
written for Windows so far.

The PDF, the editor's diff (`files.diff`) and the sizes of pictures
(`files.image`) are read by the plugin itself.
