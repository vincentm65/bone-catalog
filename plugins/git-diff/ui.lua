local model = require("git_diff")
local GUI = bone.has_capability("gui.nodes")
local draw = require(GUI and "git_diff_desktop" or "git_diff_terminal")

local ID = "git-diff"
local BRANCH = 4
local EMPTY = { "No changes since the last commit.", "Nothing unstaged.", "Nothing staged." }
local LOAD = [==[
top=$(git rev-parse --show-toplevel) || exit $?
cd "$top" || exit $?
printf 'root %s\n' "$top"
branch=$(git symbolic-ref --short -q HEAD) || branch="detached at $(git rev-parse --short HEAD)"
printf 'branch %s\n' "$branch"
if [ "$SCOPE" = 4 ]; then
  split= least=
  main=$(git symbolic-ref --short -q refs/remotes/origin/HEAD)
  for ref in "$main" "${main#origin/}" origin/main main origin/master master; do
    if [ -z "$ref" ] || [ "$ref" = "$branch" ]; then continue; fi
    case $ref in origin/*) full=refs/remotes/$ref ;; *) full=refs/heads/$ref ;; esac
    from=$(git merge-base HEAD "$full" 2>/dev/null) || continue
    count=$(git rev-list --count "$from..HEAD") || exit $?
    if [ -z "$split" ] || [ "$count" -lt "$least" ]; then split=$from least=$count base=$ref; fi
  done
  if [ -z "$split" ]; then exit 0; fi
  printf 'base %s\n' "$base"
fi
if [ "$NEW_FILES" = 1 ]; then
  tmp=$(mktemp -d) || exit $?
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 1' INT TERM
  index=$(git rev-parse --git-path index)
  objects=$(cd "$(git rev-parse --git-path objects)" && pwd) || exit $?
  if [ -f "$index" ]; then cp -p "$index" "$tmp/index" || exit $?; fi
  mkdir "$tmp/objects"
  export GIT_INDEX_FILE="$tmp/index" GIT_OBJECT_DIRECTORY="$tmp/objects"
  export GIT_ALTERNATE_OBJECT_DIRECTORIES="$objects${GIT_ALTERNATE_OBJECT_DIRECTORIES:+:$GIT_ALTERNATE_OBJECT_DIRECTORIES}"
  git ls-files -z -o --exclude-standard | while IFS= read -r -d '' file; do
    case $file in */) ;; *) printf '%s\0' "$file" ;; esac
  done > "$tmp/new"
  if [ -s "$tmp/new" ]; then
    git --literal-pathspecs add -N --pathspec-from-file="$tmp/new" --pathspec-file-nul 2>/dev/null || echo new-files-failed >&2
  fi
fi
set -- --no-color --no-ext-diff --no-textconv --find-renames --src-prefix=a/ --dst-prefix=b/
case $SCOPE in
  1) base=HEAD
     git rev-parse --verify HEAD >/dev/null 2>&1 || base=$(git hash-object -t tree /dev/null) || exit $?
     git --no-pager -c core.quotepath=off diff "$@" "$base" -- ;;
  2) git --no-pager -c core.quotepath=off diff "$@" -- ;;
  3) git --no-pager -c core.quotepath=off diff "$@" --cached -- ;;
  4) git --no-pager -c core.quotepath=off diff "$@" "$split" -- ;;
esac
]==]

local panel, job, again, wide, soon
local reviews, folds = {}, {}
local s = { scopes = { "All", "Unstaged", "Staged", "Branch" }, scope = 1, files = {}, rows = {}, stops = {}, at = 1, top = 1,
  added = 0, deleted = 0, act = {} }
local act = s.act

local function is_open() return panel and panel:is_open() end

local function marks()
  local key = tostring(s.cwd) .. "\n" .. s.scope
  reviews[key] = reviews[key] or {}
  return reviews[key]
end

function s.reviewed(file) return marks()[file.path] == file.signature end

local function folded(file)
  if folds[file.path] ~= nil then return folds[file.path] end
  return s.reviewed(file) or file.large
end

local function lay(files)
  local before = #s.rows > 0 and draw.top(s) or 1
  local top, stop = s.rows[before], s.stops[s.at]
  s.files, s.lines, s.shown = files, nil, nil
  s.rows, s.stops = model.layout(files, folded)
  s.added, s.deleted = 0, 0
  for _, file in ipairs(files) do s.added, s.deleted = s.added + file.added, s.deleted + file.deleted end
  local function find(path, line)
    local at = model.locate(s.rows, path, line)
    if at then return at end
    for i, row in ipairs(s.rows) do if row.file.path > path then return i end end
    return math.max(1, #s.rows)
  end
  local at = 1
  if top then
    at = find(top.file.path, top.new or top.old or 0)
    if top.kind == "file" then at = s.rows[at] and s.rows[at].file.row or 1 end
  end
  draw.keep(s, at, before)
  s.at = 1
  if stop then
    s.at = model.nearest(s.stops, stop.file.path, stop.line) or 1
    if s.stops[s.at] and s.stops[s.at].file.path ~= stop.file.path then
      for i, other in ipairs(s.stops) do
        s.at = i
        if other.last >= at then break end
      end
    end
  end
end

local function say(text, failed)
  s.message, s.failed, s.notice, s.patch = text, failed, nil, nil
  lay({})
end

local function stop_job()
  local running = job
  job, again = nil, nil
  if running then running:cancel() end
end

local function load(without_new)
  local chat = bone.chat.session()
  local cwd = chat and chat.cwd or bone.api.cwd()
  if cwd ~= s.cwd then
    s.cwd, s.where, folds = cwd, nil, {}
    s.rows = {}
  end
  if #s.rows == 0 then say("Reading changes…") end
  local mine
  mine = bone.job.start(LOAD, { name = "git-diff", cwd = cwd, timeout = 15000, buffer = true,
    env = { SCOPE = tostring(s.scope), NEW_FILES = (s.scope == 3 or without_new) and "0" or "1", GIT_OPTIONAL_LOCKS = "0" },
    on_exit = function(r)
      if job ~= mine or not is_open() then return end
      job = nil
      local err = r.stderr or ""
      if (r.truncated or r.timed_out) and not without_new and s.scope ~= 3 then return load(true) end
      if r.timed_out then
        say("Git took too long. Press r to try again.", true)
      elseif r.state ~= "exited" or r.code ~= 0 then
        say(err:find("not a git repository", 1, true) and "This folder is not in a Git repository."
          or "Git could not read the changes: " .. (err:match("[^\n]+") or r.error or "no reason given"), true)
      elseif r.truncated then
        say("The changes are over 4 MB, too much to show here. Pick Unstaged or Staged, or look in a terminal.")
      else
        s.notice = without_new and "New files are left out: too much to show"
          or err:find("new-files-failed", 1, true) and "Git could not read the new files" or nil
        local patch, info = r.stdout or "", {}
        for _, name in ipairs({ "root", "branch", "base" }) do
          local value, rest = patch:match("^" .. name .. " ([^\n]*)\n(.*)$")
          if value then info[name], patch = value, rest end
        end
        s.root = info.root
        s.where = info.branch and info.branch .. (info.base and " vs " .. info.base or "")
        if patch == "" then
          say(s.scope ~= BRANCH and EMPTY[s.scope] or info.base and "Nothing changed since " .. info.base .. "."
            or "No main branch to compare with.")
        elseif patch ~= s.patch then
          lay(model.parse(patch))
          s.patch = patch
        end
      end
      draw.redraw()
      if again then
        again = nil
        load()
      end
    end })
  job = mine
end

local function refresh()
  if not is_open() then return end
  if job then again = true else load() end
end

local function refresh_soon()
  if soon or not is_open() then return end
  soon = true
  bone.defer(300, function()
    soon = nil
    refresh()
  end)
end

local function go(at)
  if not s.stops[at] then return end
  s.at, s.want = at, true
  draw.redraw()
end

local function go_file(file)
  for i, stop in ipairs(s.stops) do
    if stop.file == file then return go(i) end
  end
end

function act.pick(at)
  s.at = at
  draw.redraw()
end

function act.step(by)
  if draw.follow then draw.follow(s) end
  local at = s.at + by
  while s.stops[at] and s.stops[at].header and s.reviewed(s.stops[at].file) do at = at + by end
  if s.stops[at] then return go(at) end
  if #s.stops > 0 then bone.notify(by > 0 and "That was the last change" or "That was the first change") end
end

function act.step_file(by)
  if draw.follow then draw.follow(s) end
  local stop, before = s.stops[s.at], s.stops[s.at - 1]
  if not stop then return end
  if by < 0 and before and before.file == stop.file then return go_file(stop.file) end
  for i, file in ipairs(s.files) do
    if file == stop.file and s.files[i + by] then return go_file(s.files[i + by]) end
  end
end

function act.fold(file)
  folds[file.path] = not folded(file)
  lay(s.files)
  go_file(file)
end

function act.fold_all()
  local open = false
  for _, file in ipairs(s.files) do open = open or not folded(file) end
  local stop = s.stops[s.at]
  for _, file in ipairs(s.files) do folds[file.path] = open end
  lay(s.files)
  if stop then go_file(stop.file) end
end

function act.review(file)
  local seen, list = s.reviewed(file), marks()
  list[file.path], folds[file.path] = not seen and file.signature or nil, nil
  lay(s.files)
  if seen then return go_file(file) end
  local from = 1
  for i, other in ipairs(s.files) do if other == file then from = i end end
  for i = 1, #s.files do
    local other = s.files[(from + i - 1) % #s.files + 1]
    if not s.reviewed(other) then return go_file(other) end
  end
  go_file(file)
  bone.notify("Every file is reviewed")
end

function act.scope(at)
  if at == s.scope then return end
  stop_job()
  s.scope, s.rows, s.stops, folds = at, {}, {}, {}
  load()
  draw.redraw()
end

function act.files()
  if #s.files == 0 then return end
  bone.ui.select(s.files, { prompt = "Go to file",
    format = function(file)
      return (s.reviewed(file) and "✓ " or "  ") .. file.path .. "  +" .. file.added .. " −" .. file.deleted
    end,
    on_choice = function(file)
      if not is_open() then return end
      panel:focus()
      if file then go_file(file) end
    end })
end

function act.ask()
  if draw.follow then draw.follow(s) end
  local stop = s.stops[s.at]
  if not stop then return end
  local from, to, gone, line = nil, nil, 0, nil
  if not stop.header then
    for i = stop.first, stop.last do
      local row = s.rows[i]
      if row.new then from, to = from or row.new, row.new else gone, line = gone + 1, line or row.old end
    end
  end
  local ref = s.root == s.cwd and stop.file.path or tostring(s.root) .. "/" .. stop.file.path
  if from then
    ref = ref .. ":" .. from .. (to > from and "-" .. to or "")
  elseif gone > 0 then
    ref = ref .. " (" .. gone .. (gone == 1 and " line" or " lines") .. " removed at old line " .. line .. ")"
  end
  local text = bone.prompt.get()
  bone.prompt.insert(((text == "" or text:find("%s$")) and "" or " ") .. ref .. " ")
  bone.ui.panel.focus(nil)
end

function act.close() if panel then panel:close() end end

local function scroll(how, by)
  return function()
    draw.scroll(s, how, by)
    draw.redraw()
  end
end

local function current(run)
  return function()
    if draw.follow then draw.follow(s) end
    local stop = s.stops[s.at]
    if stop then run(stop.file) end
  end
end

local KEYS = {
  n = function() act.step(1) end, p = function() act.step(-1) end, N = function() act.step(-1) end,
  ["]"] = function() act.step_file(1) end, ["["] = function() act.step_file(-1) end,
  up = scroll("line", -1), k = scroll("line", -1), down = scroll("line", 1), j = scroll("line", 1),
  pageup = scroll("page", -1), pagedown = scroll("page", 1), space = scroll("page", 1),
  home = scroll("top"), g = scroll("top"), ["end"] = scroll("end"), G = scroll("end"),
  enter = current(act.fold), z = act.fold_all, v = current(act.review), a = act.ask, f = act.files,
  s = function() act.scope(s.scope % #s.scopes + 1) end,
  r = refresh, q = act.close, ["ctrl+d"] = act.close,
}
if not GUI then KEYS.wheelup, KEYS.wheeldown = scroll("line", -3), scroll("line", 3) end

local function size()
  if wide then return 0.85 end
  local cols
  if GUI then
    cols = (bone.gui.window_info() or {}).columns
  else
    for _, leaf in ipairs(bone.ui.geometry().leaves or {}) do cols = math.max(cols or 0, leaf.x + leaf.width) end
  end
  return cols and cols > 0 and math.max(0.35, math.min(0.5, 120 / cols)) or 0.5
end

function KEYS.w()
  wide = not wide
  panel:update({ size = size() })
end

local function open()
  local spec = { id = ID, dock = "right", size = size(), full_height = true, focus = true, keys = KEYS,
    on_close = function()
      stop_job()
      panel = nil
    end }
  if GUI then
    spec.node = function() return draw.node(s) end
  else
    spec.render = function(ctx) return draw.render(s, ctx) end
  end
  panel = bone.ui.panel.open(spec)
  load()
end

local function toggle()
  if is_open() then panel:close() else open() end
end

bone.cmd.create("diff", function(args)
  local arg = (args.args or ""):match("^%s*(.-)%s*$")
  if arg ~= "" and arg ~= "refresh" then return bone.notify("Usage: /diff [refresh]", "error") end
  if arg == "refresh" and is_open() then refresh() else toggle() end
end, { desc = "review the changes in this folder (/diff refresh reads them again)" })
bone.keymap.set("ctrl+d", "/diff")
bone.ui.show_changes = toggle

if not GUI then
  bone.on("mouse", function(ev)
    if ev.panel ~= ID or ev.action ~= "down" or ev.button ~= "left" or not is_open() then return end
    local what, at = draw.press(s, ev, panel:info() or {})
    if what == "scope" then
      panel:focus()
      act.scope(at)
      return true
    end
    local row = what == "row" and s.rows[at]
    if row and row.kind == "file" then
      panel:focus()
      act.fold(row.file)
      return true
    end
    if row and row.stop then act.pick(row.stop) end
  end)
end

bone.on("resize", function()
  if is_open() then panel:update({ size = size() }) end
end)
bone.on("chat/shown", function()
  if not is_open() then return end
  stop_job()
  load()
end)
for _, name in ipairs({ "tool/finished", "turn/finished" }) do
  bone.on(name, function(ev)
    local chat = bone.chat.session()
    if not ev.session_id or (chat and ev.session_id == chat.session_id) then refresh_soon() end
  end)
end

bone.plugin.on_shutdown(function()
  stop_job()
  if bone.ui.show_changes == toggle then bone.ui.show_changes = nil end
end)
