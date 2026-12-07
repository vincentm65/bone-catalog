# Garden

The catalog is weeded the way bone3 is (`~/projects/bone3/docs/plans/garden.md`):
small, repeated passes that delete what nothing needs and merge what grew
twice, without changing anything a user sees or a model is told. Ask bone for
"a catalog garden pass" and it follows this file; its subagents read it as
their brief.

What is different here: a package reaches users as soon as it is pushed (a
plugin whose files differ from `catalog.json` is offered as an update), and a
plugin runs inside other people's bones. So no weed is pulled on a search
alone. Every pull is played through the real TUI and the real desktop app
before and after, the way a user would use them, and what each shows must
match.

## Weeds

| Kind | Looks like | Pulled by |
|---|---|---|
| dead | Lua functions, locals, exports, modules, settings and branches nothing uses; files a package ships that nothing loads | deleting it |
| double | the same helper twice within a package, or in two files of one package | keeping one |
| stale | READMEs, manifest descriptions, test comments and docs that describe what is gone or changed | fixing the text |
| leftover | debug output, markers, fixtures and assets nothing uses, junk files | deleting it |
| overgrown | wrappers used once, parameters always given the same value, options nothing sets | inlining or narrowing |
| copy | a TUI library file identical to bone's built-in of the same path (the library falls back to bone's own) | Ask |

Not weeds: bugs, features, wording, renames for taste, and anything a user, a
model or another package would see differently. Seen while weeding, they go
under **Found**.

## Rules

1. **Behavior stays.** A pull does not change what the TUI or the desktop
   shows, what the core stores, what a tool tells the model (its name,
   description, schema, results, any system-prompt text), commands, settings
   keys and defaults, events and hooks, or what another package or library
   can `require` or call. If it would, it is an Ask.
2. **Prove it is dead.** Search this catalog (every package and `tests/`),
   bone3 (`runtime/`, `crates/`, `docs/`), `~/.bone/` (plugins, libraries,
   `core.lua`, `tui.lua`, `gui.lua`) and `~/projects/bone-android-2/` (the
   phone's library). Names reached by a string count: commands, events,
   settings, hooks, `require` paths. A file under `tuis/*/lua/bone/` replaces
   bone's module of the same path, so bone's own modules call its exports:
   search bone3's `runtime/` for each one.
3. **Played like a user.** Every pull has a journey (`tests/journeys/`) that
   drives the real TUI and desktop app to the code it touches, a probe that
   proves the journey reaches it, and an A/B run that says `same` in both
   (see Testing). Code only one app runs (`tui.lua`, `gui.lua`, a branch on
   `bone.gui`) must be probed as reached in that app. The package's own tests
   pass too.
4. **Old bones still run it.** A pull adds no call to a bone API the package
   did not already call: its `min_bone_version` must still be enough.
5. **Net lines go down** in the packages (journeys and harness aside). A
   shared helper that saves a handful of lines is not worth it.
6. **Small commits.** One weed per commit: `Garden: <package>: <what>`.
7. **Hands off** packages with uncommitted work in `~/projects/bone-catalog`
   and files changed on an unmerged branch with commits in the last two
   weeks. The scan lists both.
8. **Versions.** A touched plugin gets one patch bump per pass: its files
   change, so users are offered it as an update anyway, and the version says
   so. A TUI is not bumped: a user's copy is theirs to edit, and an update
   would replace it for nothing they can see. `catalog.json` is regenerated
   once, at the end.
9. **The user's things:** branches, tags, uncommitted work, and removing a
   whole package are Asks.
10. **About 20 pulls per pass**, so a pass stays one reviewable merge.

## Beds

The catalog is about a third of bone3's size, so every pass weeds all four
beds. The scan covers everything.

| Bed | Scope |
|---|---|
| agents | `plugins/`: subagent, claude-code, codex, grok, mcp, skill, behavior, goal, todo, review, fork, recap, ask_user, context, usage, chat-titler, prompt-suggestions, idle_compact |
| tools | `plugins/`: files, md, git-diff, term, shell, ssh, windows, web_search, themes |
| tuis | `tuis/` |
| infra | `tests/`, the root scripts, `README.md`, every package's `README.md` and `manifest.json` |

## Testing

**The gate** is `BONE_BIN=<bone> tests/run.sh`: the syntax check, the index
check, every Lua test, the runtime check, and every runtime and tmux test.
It prints one line per test and fails if any fails. Run it on `main` first:
a test that already fails there is noted, not blamed on a pull.

**A/B journeys.** `tests/ab.py` plays a journey in both apps, each twice on
the old code and once on the new, each time in a fresh config with the same
path, on a headless bone with a scripted model and a home of its own
(nothing of `~/.bone` is read):

- **TUI:** `bone --connect` in a private tmux server. It compares the
  screens with their colors and attributes.
- **Desktop app:** bone's own desktop UI without a window
  (`tests/gui_driver`), on the same core. Keys arrive as a real window sends
  them (key down, the text typed, key up), and `click` presses where a text
  is drawn. It compares every frame item the journey's screens paint, in
  paint order: each text run with its font, size and color, every box,
  border, shadow, gradient, image (by hash), circle and path, where each one
  is and its clip. It leaves out the text caret, which blinks.

It reports per app `same`, `differs` (with a diff, also for color-only or
position-only changes) or `unstable` (the old code differed from itself, so
the journey needs a firmer wait or a mask). A Lua error on any screen, in the
core's stderr or in the desktop app's Lua fails the run.

```sh
BONE_BIN=<bone> python3 tests/ab.py OLD_CATALOG NEW_CATALOG JOURNEY...
BONE_BIN=<bone> python3 tests/ab.py --probe plugins/x/ui.lua:120 OLD NEW JOURNEY
BONE_BIN=<bone> python3 tests/ab.py --front gui OLD NEW JOURNEY   # one app only
```

The desktop driver is built on first use (`tests/gui_driver/build.sh`, about
a minute) from bone3 at the commit `$BONE_BIN --version` names, so it always
matches the core. It is kept in `~/.cache/catalog-gui-driver/` per commit.

A journey (`tests/journeys/<name>.py`) names the packages it installs, an
optional library, the model's script, and steps: type, keys, wait for text,
click (desktop only; `u.front` says which app is playing), and capture the
screen. It goes as far as a user would to reach the code a pull touches, in
each app, and captures every screen that code draws. A journey for one app
only sets `FRONTS`.

**The probe** proves a journey reaches a line: `--probe FILE:LINE` puts
`error("garden-probe")` before that line in a copy of the new code and
expects the journey to fail or differ, and says in which apps it did. A pull
that changes live code probes each changed place. A pull that only deletes
dead code probes the live code around it (the callers of its neighbours) and
its module's load.

## A pass

Worktrees live in `~/.cache/catalog-worktrees/` only while a pass runs:
`garden` (branch `garden-MMDD`) integrates, `base` (detached at `main`) is
the old side of every A/B run, and `garden-a` and `garden-b` are gardener
slots. The bone binary is pinned for the whole pass: copy bone3's
`target/release/bone` to `~/.cache/catalog-worktrees/bone` and use it as
`BONE_BIN`. Some tests read bone3 at `../bone3`, and the desktop driver is
built from it, so link it there too
(`ln -s ~/projects/bone3 ~/.cache/catalog-worktrees/bone3`).

1. **Prepare.** If an earlier `garden-MMDD` branch is unmerged, ask the user
   whether to build on it or drop it. Add `garden` and `base`, pin the
   binary, link bone3, and run `./garden.sh > /tmp/catalog-garden-MMDD.txt` in
   `garden`.
2. **Scout** (parallel, read-only): one subagent per bed with the scout brief.
   Meanwhile run the gate in `garden` for a baseline.
3. **Triage** (main agent): re-check every finding's evidence and drop what
   breaks a rule. Split the rest into Do and Ask, put all Asks to the user in
   one question, and add the answers to Do.
4. **Pull** (parallel): two gardeners in `garden-a` and `garden-b` (branches
   `garden-MMDD-a` and `-b` from `garden-MMDD`), following the gardener
   brief.
5. **Integrate.** In `garden`, merge both slots, bump the touched plugins'
   versions, run `python3 gen-index.py`, and commit. Run the gate and every
   journey of the pass against `base`. Fix or revert until both are clean.
   Remove the slots (after checking `git status` there is clean) and delete
   their branches.
6. **Log.** Add a row below and keep **Ask** and **Found** current; commit it
   as `Garden: log pass MMDD`. Remove `garden` and `base` (the branch stays)
   and stop. Nothing is merged into `main` or pushed by the pass: the user
   reviews `garden-MMDD` and merges it, and a push ships it to every user.

### Scout brief

> You are scouting the **BED** bed of the bone catalog (Lua plugins and TUI
> libraries for bone 3) for a garden pass. Read `GARDEN.md` in
> `~/.cache/catalog-worktrees/garden`; the bed is `SCOPE`. The scan is
> `/tmp/catalog-garden-MMDD.txt`. Hands off: FILES. Read the bed's code and
> find weeds of every kind. Prove each: run the searches rule 2 requires.
> Say how a user reaches the code around it (the command, key or model
> reply that runs it), since every pull must be played. Don't edit, run
> bone or touch git. Report at most 12 findings, best first (most lines gone
> for the least risk), one line each:
> `- [kind] path:line: what. Evidence: <the searches and their result>. Reached by: <what a user does>. Pull: <the change>. Net: -N. Risk: low|medium. Do|Ask (why)`
> Then up to 5 **Found** lines for bugs or larger ideas you noticed. Nothing
> else.

### Gardener brief

> You are pulling weeds in the bone catalog for a garden pass. Read
> `GARDEN.md` (all of it, Testing especially). Work in SLOT on branch
> BRANCH (already created); don't touch other worktrees or branches. Give
> file tools absolute paths under SLOT: a relative path lands in the main
> checkout. `BONE_BIN` is `~/.cache/catalog-worktrees/bone`; the old side
> of every A/B run is `~/.cache/catalog-worktrees/base`. Pull these, one
> commit each (`Garden: <package>: ...`): LIST. For each: re-check that it is
> still dead or double; write or extend a journey in `tests/journeys/` that
> reaches it as a user would; make the change; run the probes the Testing
> section asks for (each must fail or differ, in the app that runs that
> code) and the A/B run (it must say `same` in the TUI and the desktop app);
> run the package's own tests. Commit the journey with the pull.
> Don't bump versions or touch `catalog.json`. If a pull fails, or turns out
> bigger or riskier than described, revert it and report why; don't widen
> it. Report each pull as done (commit, net lines, journey, probes, A/B
> result) or dropped (reason).

## Log

| Pass | Pulled | Net lines | Branch |
|---|---|---|---|
| 1206 | First pass; also brings the garden itself (this file, garden.sh, the gate, ab.py journeys in the TUI and the desktop app). **Housekeeping**, each A/B `same` in both apps with its probes reached: files (tlook.lua unused require, ffmpeg.fetch unused local, mesh.lua unused `bit` and `M.EXTENSIONS`, text.lua `for_preview` and `PREVIEW_LIMIT`), fork (browse takes its valid check), mcp (inline `plural`), prompt-suggestions (`M.allows`, gui's second `install()`, inline `suggestion_for`, one shared `lua/prompt_decorate.lua`), notebook (unused `unpack`), the session_data.lua header, READMEs (root, review, term, todo, notebook), gen-index.sh, dead test helpers, tests/tmuxlib.py and tests/deepcopy.lua. **Fixes** asked for by the user, each failing on OLD and passing on NEW: subagent 3.4.1 (agents never get ask_user), files (live refresh shows a change made in the first seconds after a folder is read). Versions: files 3.9.1, fork 1.2.2, mcp 1.6.1, prompt-suggestions 1.1.6, review 2.0.2, term 1.5.2, todo 1.5.1; themes not bumped. | −74 in packages (housekeeping alone about −91), gen-index.sh −5; tests +1730 | garden-1206 |

## Ask

Waiting on the user. Answered items move to Do in the next pass or are struck.

- **dev-preview** (1206): drop the package? Branch `dev-preview-removal` (eec59da, on 0c2f392) removes it and its catalog entry. Installed copies stay: the updater only offers listed entries. bone3 `docs/plans/garden.md:184` still names it.
- **capabilities manifest field** (1206): nothing reads it (bone3, Android), but dropping it touches 27 manifests, each needing a bump. Commit 61d40c2 in garden-1206's history (reverted there by 48379b2). Do it when those packages are bumped anyway?
- **mcp brief cut** (1206): `9039d33` on `garden-1206-b` makes ui's brief keep a whole character that ends exactly at the cut ("ab…" for "abé" at 4 bytes), as core's does. Tested (A/B differs only there, in both apps); left out as a change users see.
- **Not pulled** (1206, garden-a's items 5-10): buffer/ui dead code, the look.lua funnel, the `exists()` and `quoted()` (Windows) copies, windows `reveal_panel` and exports, term's mux CSI.

## Found

Bugs and larger ideas seen while weeding. Not garden work.

- web_search: a cancelled search still starts instant_answer (`plugins/web_search/core.lua`: `run()` falls through after `ddgs_search` returns "web search cancelled"); bone aborts the request, so the user sees "cancelled" either way. User: leave it (1206).
- recap: a reply with no result and no error adds an empty "Recap: " line (`plugins/recap/ui.lua:36-38`). User: leave it (1206).
- `/archive` in the code, notebook, prism and zen TUIs (`lua/bone/ui/session_data.lua:39-45`) and codex-app (`lua/bone/ui/sessions.lua:55`) only sets local state, so the chat isn't archived in the core (predicted from the code, not played). User: leave it (1206).
- mcp: core and ui cut the brief by different rules (fix in Ask).
- files live refresh: with hidden files off, a dotfile change re-reads the folder (the raw list includes it), as it already did after the first poll before the 1206 fix.
- bone3 `crates/bone/tests/views.rs:168-202` tests a TodoDone element the todo plugin no longer uses (it draws ElementDone and ElementStrong).
- bone3 `docs/plans/codebase-review.md` plans to use files' `text.lua` `for_preview`, removed in 1206 as dead (5218965); restore it from there if that plan goes ahead.
- `tests/journeys/term.py` and `windows.py` were written in 1206 but didn't pass twice; kept on branch `garden-1206-journeys`.
