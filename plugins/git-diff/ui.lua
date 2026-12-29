local model = require("git_diff")
local LOAD = require("git_diff_load")
local GUI = bone.has_capability("gui.nodes")
local draw = require(GUI and "git_diff_desktop" or "git_diff_terminal")

local ID = "git-diff"
local SCOPES = { "all", "unstaged", "staged" }
local EMPTY = { all = "No changes since the last commit. Press 2 to look through the commits.", unstaged = "Nothing unstaged.",
  staged = "Nothing staged.", commit = "This commit changes no files.", log = "No commits yet.", branches = "No branches yet." }

local panel, job, again, soon
local reviews = {}
local s = { tabs = { "Uncommitted", "Commits", "Branches" }, scopes = { "All", "Unstaged", "Staged" }, scope = 1, roots = {}, act = {} }
s.keys = {
  { "1  2  3", "Uncommitted, Commits, Branches" },
  { "enter", "open the commit, branch or file; in the diff, collapse or expand the file" },
  { "esc", "go back; from the first page, return to the prompt" },
  { "up  down", "scroll or move (also k and j, page keys, space, the wheel)" },
  { "g  G", "top, end" },
  { "n  p", "next, previous change" },
  { "]  [", "next, previous file" },
  { "c", "collapse or expand every file" },
  { "f", "show or hide the file tree" },
  { "tab", "move between the file tree and the diff" },
  { "/", "find a file, commit or branch by name" },
  { "s", "switch between all, unstaged and staged changes" },
  { "v", "mark the file reviewed and go to the next one" },
  { "a", "put this change, commit or branch in the prompt, to ask about it" },
  { "r", "read from Git again" },
  { "w", "wide view, and back" },
  { "q", "close" },
  { "ctrl+d", "from the prompt, come back here; in here, close" },
}
local act = s.act

local function is_open() return panel and panel:is_open() end

local function clamp(n, low, high) return math.max(low, math.min(n, high)) end

local function view(kind, tab, more)
  local v = more or {}
  v.kind, v.tab, v.id = kind, tab, kind .. " " .. (v.ref or "")
  v.listed = kind == "log" or kind == "branches"
  v.files, v.rows, v.stops, v.items, v.folds, v.closed = {}, {}, {}, {}, {}, {}
  v.at, v.top, v.added, v.deleted, v.side, v.tree_top = 1, 1, 0, 0, "diff", 1
  return v
end

local function root(tab)
  local kind = tab == 1 and SCOPES[s.scope] or tab == 2 and "log" or "branches"
  s.roots[kind] = s.roots[kind] or view(kind, tab)
  return s.roots[kind]
end

local function marks()
  local key = tostring(s.cwd) .. "\n" .. s.view.id
  reviews[key] = reviews[key] or {}
  return reviews[key]
end

function s.reviewed(file) return marks()[file.path] == file.signature end

local function folded(file)
  local set = s.view.folds[file.path]
  if set ~= nil then return set end
  return s.reviewed(file) or file.large
end

local function only_tree() return s.narrow and s.view.side == "tree" end

function s.any_open()
  if only_tree() then
    for _, row in ipairs(model.tree(s.view.files, s.view.closed)) do if row.dir and not row.closed then return true end end
    return false
  end
  local open = 0
  for _, file in ipairs(s.view.files) do if not folded(file) then open = open + 1 end end
  return open > 0 and open * 2 >= #s.view.files
end

function s.together(item)
  return "≡ Whole branch in one diff: " .. item.count .. (item.count == 1 and " commit" or " commits")
    .. (item.edits > 0 and " and " .. item.edits .. (item.edits == 1 and " uncommitted file" or " uncommitted files") or "")
end

function s.counter(v)
  if v.listed then
    local item, at, all = v.items[v.at], 0, 0
    if item.kind == "since" then return "whole branch" end
    for i, other in ipairs(v.items) do
      if other.kind == item.kind then all, at = all + 1, i <= v.at and at + 1 or at end
    end
    return item.kind == "branch" and "branch " .. at .. " of " .. all or "commit " .. at
  end
  local unit = "file "
  for _, stop in ipairs(v.stops) do if not stop.header then unit = "change " end end
  return unit .. v.at .. " of " .. #v.stops
end

function s.scope_label(i)
  return s.scopes[i] .. (i == 3 and (s.staged or 0) > 0 and " (" .. s.staged .. ")" or "")
end

function s.title(v)
  local name = v.name or s.branch or "this branch"
  if v.kind == "log" then return "Commits on " .. name end
  if v.kind == "branches" then return "Branches" .. (v.base and ", compared with " .. v.base or "") end
  if v.kind == "since" then return "Everything on " .. name .. (v.base and " since " .. v.base or "") .. (v.ref and "" or ", uncommitted files included") end
  return v.short .. "  " .. v.subject .. " · " .. v.author .. ", " .. model.age(v.when, os.time())
end

local function lay(files)
  local v = s.view
  local before = #v.rows > 0 and draw.top(s) or 1
  local top, stop = v.rows[before], v.stops[v.at]
  v.files, v.lines, v.shown = files, nil, nil
  v.rows, v.stops = model.layout(files, folded)
  v.added, v.deleted = 0, 0
  for _, file in ipairs(files) do v.added, v.deleted = v.added + file.added, v.deleted + file.deleted end
  local function find(path, line)
    local at = model.locate(v.rows, path, line)
    if at then return at end
    for i, row in ipairs(v.rows) do if model.before(path, row.file.path) then return i end end
    return math.max(1, #v.rows)
  end
  local at = 1
  if top then
    at = find(top.file.path, top.new or top.old or 0)
    if top.kind == "file" then at = v.rows[at] and v.rows[at].file.row or 1 end
  end
  draw.keep(s, at, before)
  v.at = 1
  if stop then
    v.at = model.nearest(v.stops, stop.file.path, stop.line) or 1
    if v.stops[v.at] and v.stops[v.at].file.path ~= stop.file.path then
      for i, other in ipairs(v.stops) do
        v.at = i
        if other.last >= at then break end
      end
    end
  end
end

local function say(text, failed)
  local v = s.view
  v.message, v.failed, v.notice, v.text, v.items = text, failed, nil, nil, {}
  lay({})
end

local function list(items)
  local v = s.view
  local old = v.items[v.at]
  v.items, v.at = items, nil
  for i, item in ipairs(items) do
    if item.key and (not v.at or old and item.key == old.key) then v.at = i end
  end
  v.at, v.want = v.at or 1, true
end

local function take(text, info)
  local v = s.view
  s.root, s.branch = info.root, info.branch
  v.base = info.base
  s.staged = tonumber(info.staged) or s.staged
  if text == "" then
    return say(EMPTY[v.kind] or info.base and "Nothing changed since " .. info.base .. "." or "No main branch to compare with.")
  end
  local same = text == v.text and info.edits == v.edits
  v.text, v.edits = text, info.edits
  if v.kind == "log" then
    list(model.commits(text, info, v.name or info.branch))
  elseif v.kind == "branches" then
    list(model.branches(text))
  elseif not same then
    lay(model.parse(text))
  end
end

local function stop_job()
  local running = job
  job, again = nil, nil
  if running then running:cancel() end
end

local function load(without_new)
  local chat = bone.chat.session()
  local cwd = chat and chat.cwd or bone.api.cwd()
  if cwd ~= s.cwd then s.cwd, s.branch, s.staged, s.roots, s.view = cwd, nil, nil, {}, nil end
  s.view = s.view or root(1)
  local v = s.view
  local new = (v.kind == "all" or v.kind == "unstaged" or v.kind == "since" and not v.ref) and not without_new
  if #v.rows == 0 and #v.items == 0 then say("Reading from Git…") end
  local mine
  local parts, size, err, full = {}, 0, "", false
  mine = bone.job.start(LOAD, { name = "git-diff", cwd = cwd, timeout = 15000,
    env = { KIND = v.kind, REF = v.ref or "", NAME = v.name or "", NEW_FILES = new and "1" or "0", GIT_OPTIONAL_LOCKS = "0" },
    on_stdout = function(data)
      if full or job ~= mine then return end
      parts[#parts + 1], size = data, size + #data
      if size > model.MOST then
        full = true
        mine:cancel()
      end
    end,
    on_stderr = function(data) if #err < 10000 then err = err .. data end end,
    on_exit = function(r)
      if job ~= mine or not is_open() then return end
      job = nil
      if r.timed_out and new and not full then return load(true) end
      if r.timed_out and not full then
        say("Git took too long. Press r to try again.", true)
      elseif not full and (r.state ~= "exited" or r.code ~= 0) then
        say(err:find("not a git repository", 1, true) and "This folder is not in a Git repository."
          or "Git could not read this: " .. (err:match("[^\n]+") or r.error or "no reason given"), true)
      else
        local text, info = table.concat(parts), {}
        if full then text = model.cut(text) end
        for _, name in ipairs({ "root", "branch", "base", "count", "edits", "staged" }) do
          local value, rest = text:match("^" .. name .. " ([^\n]*)\n(.*)$")
          if value then info[name], text = value, rest end
        end
        take(text, info)
        v.notice = full and "Over " .. model.MOST / 1048576 .. " MB of changes: only the files that fit are shown, the rest are left out"
          or without_new and "New files are left out: Git took too long with them"
          or err:find("new-files-failed", 1, true) and "Git could not read the new files" or nil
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

act.refresh = refresh

local function refresh_soon()
  if soon or not is_open() or s.view.kind == "commit" then return end
  soon = true
  bone.defer(300, function()
    soon = nil
    refresh()
  end)
end

local function show(v)
  s.help = nil
  if v ~= s.view then
    stop_job()
    s.view = v
    load()
  end
  draw.redraw()
end

local function follow()
  if draw.follow and #s.view.stops > 0 then draw.follow(s) end
  return s.view.stops[s.view.at]
end

local function go(at, how)
  if not s.view.stops[at] then return end
  s.view.at, s.view.want = at, how or true
  draw.redraw()
end

local function go_file(file, how)
  for i, stop in ipairs(s.view.stops) do
    if stop.file == file then return go(i, how) end
  end
end

function act.tab(at) show(root(at)) end

function act.scope(at)
  s.scope = at
  show(root(1))
end

function act.open(item)
  local v = s.view
  if item.kind == "commit" then
    show(view("commit", v.tab, { ref = item.ref, short = item.short, subject = item.subject, author = item.author,
      when = item.at, parent = v }))
  elseif item.kind == "since" then
    show(view("since", v.tab, { ref = v.ref, name = v.name, parent = v }))
  elseif item.kind == "branch" then
    show(view("log", v.tab, { ref = not item.current and item.ref or nil, name = item.name, parent = v }))
  end
end

function act.back()
  local v = s.view
  if v.side == "tree" then
    v.side = "diff"
    draw.redraw()
  elseif v.parent then
    show(v.parent)
  else
    bone.ui.panel.focus(nil)
  end
end

function act.help()
  s.help = not s.help or nil
  draw.redraw()
end

function act.pick(at)
  s.view.at, s.view.side = at, "diff"
  draw.redraw()
end

function act.step(by)
  follow()
  local v = s.view
  v.side = "diff"
  local at = v.at + by
  while v.stops[at] and v.stops[at].header and s.reviewed(v.stops[at].file) do at = at + by end
  if v.stops[at] then return go(at) end
  if #v.stops > 0 then bone.notify(by > 0 and "That was the last change" or "That was the first change") end
end

function act.step_file(by)
  local stop, v = follow(), s.view
  if not stop then return end
  local before = v.stops[v.at - 1]
  if by < 0 and before and before.file == stop.file then return go_file(stop.file, "top") end
  for i, file in ipairs(v.files) do
    if file == stop.file and v.files[i + by] then return go_file(v.files[i + by], "top") end
  end
end

function act.fold(file)
  s.view.folds[file.path] = not folded(file)
  lay(s.view.files)
  go_file(file)
end

function act.fold_all()
  local open, stop, v = s.any_open(), follow(), s.view
  if only_tree() then
    local rows = open and model.tree(v.files, {}) or {}
    v.closed = {}
    for _, row in ipairs(rows) do if row.dir then v.closed[row.dir] = true end end
    v.pick, v.tree_want = stop.file.path, true
    return draw.redraw()
  end
  for _, file in ipairs(v.files) do v.folds[file.path] = open end
  lay(v.files)
  if stop then go_file(stop.file) end
end

function act.review(file)
  local v, seen, seen_list = s.view, s.reviewed(file), marks()
  seen_list[file.path], v.folds[file.path] = not seen and file.signature or nil, nil
  lay(v.files)
  if seen then return go_file(file) end
  local from = 1
  for i, other in ipairs(v.files) do if other == file then from = i end end
  for i = 1, #v.files do
    local other = v.files[(from + i - 1) % #v.files + 1]
    if not s.reviewed(other) then return go_file(other) end
  end
  go_file(file)
  bone.notify("Every file is reviewed")
end

function act.open_file(file)
  local v = s.view
  if folded(file) then
    v.folds[file.path] = false
    lay(v.files)
  end
  v.side = "diff"
  go_file(file, "top")
end

function act.tree()
  local v, stop = s.view, follow()
  if not stop then return end
  if s.narrow then
    v.side = v.side == "tree" and "diff" or "tree"
  else
    s.tree_hidden = not s.tree_hidden
    v.side = s.tree_hidden and "diff" or "tree"
  end
  v.pick, v.tree_want = stop.file.path, true
  draw.redraw()
end

function act.side()
  local v, stop = s.view, follow()
  if not stop then return end
  if v.side == "diff" and not s.narrow then s.tree_hidden = nil end
  v.side = v.side == "tree" and "diff" or "tree"
  v.pick, v.tree_want = stop.file.path, true
  draw.redraw()
end

function act.dir(path)
  local v = s.view
  v.closed[path] = not v.closed[path] or nil
  v.pick, v.side, v.tree_want = path, "tree", true
  draw.redraw()
end

local function in_tree()
  local v = s.view
  local rows = model.tree(v.files, v.closed)
  return rows, model.tree_at(rows, v.pick or "") or 1
end

local function tree_go(row)
  local v = s.view
  v.pick, v.tree_want = row.dir or row.file.path, true
  if row.file then go_file(row.file, "top") end
  draw.redraw()
end

local function list_go(by)
  local v = s.view
  local to = clamp(v.at + by, 1, #v.items)
  for _, way in ipairs(by < 0 and { -1, 1 } or { 1, -1 }) do
    local at = to
    while v.items[at] and not v.items[at].key do at = at + way end
    if v.items[at] then
      v.at = at
      break
    end
  end
  v.want = true
  draw.redraw()
end

function act.find()
  local v = s.view
  local from = v.listed and {} or v.files
  for _, item in ipairs(v.listed and v.items or {}) do if item.key then from[#from + 1] = item end end
  if #from == 0 then return end
  bone.ui.select(from, { prompt = v.kind == "log" and "Find a commit" or v.kind == "branches" and "Find a branch" or "Find a file",
    format = function(item)
      if item.path then
        return (s.reviewed(item) and "✓ " or "  ") .. item.path .. "  +" .. item.added .. " −" .. item.deleted
      end
      return item.name or item.short and item.short .. "  " .. item.subject or "All of this branch's changes together"
    end,
    on_choice = function(item)
      if not is_open() then return end
      panel:focus()
      if not item or s.view ~= v then return end
      if item.path then return act.open_file(item) end
      for i, other in ipairs(v.items) do if other.key == item.key then v.at, v.want = i, true end end
      act.open(item)
    end })
end

local function asked()
  local v = s.view
  if v.listed then
    local item = v.items[v.at]
    if not item or not item.key then return end
    return item.kind == "commit" and "commit " .. item.short or item.kind == "branch" and "branch " .. item.name
      or "the changes on " .. (v.name or s.branch) .. " since " .. item.base
  end
  local stop = follow()
  if not stop then return end
  local from, to, gone, line = nil, nil, 0, nil
  if not stop.header then
    for i = stop.first, stop.last do
      local row = v.rows[i]
      if row.new then from, to = from or row.new, row.new else gone, line = gone + 1, line or row.old end
    end
  end
  local ref = s.root == s.cwd and stop.file.path or tostring(s.root) .. "/" .. stop.file.path
  if from then
    ref = ref .. ":" .. from .. (to > from and "-" .. to or "")
  elseif gone > 0 then
    ref = ref .. " (" .. gone .. (gone == 1 and " line" or " lines") .. " removed at old line " .. line .. ")"
  end
  return ref .. (v.kind == "commit" and " in commit " .. v.short or v.ref and " on branch " .. v.name or "")
end

function act.ask()
  local ref = asked()
  if not ref then return end
  local text = bone.prompt.get()
  bone.prompt.insert(((text == "" or text:find("%s$")) and "" or " ") .. ref .. " ")
  bone.ui.panel.focus(nil)
end

function act.close() if panel then panel:close() end end

function act.enter()
  local v = s.view
  if v.listed then
    if v.items[v.at] then act.open(v.items[v.at]) end
  elseif v.side == "tree" then
    local rows, at = in_tree()
    if not rows[at] then return end
    if rows[at].dir then act.dir(rows[at].dir) else act.open_file(rows[at].file) end
  else
    local stop = follow()
    if stop then act.fold(stop.file) end
  end
end

local function move(how, by)
  return function()
    local v = s.view
    local steps = how == "top" and -100000 or how == "end" and 100000 or by * (how == "page" and (s.page or 10) or 1)
    if v.listed then return list_go(steps) end
    if v.side == "tree" then
      local rows, at = in_tree()
      if rows[at] then tree_go(rows[clamp(at + steps, 1, #rows)]) end
      return
    end
    draw.scroll(s, how, by)
    if how == "top" then v.at = 1 elseif how == "end" then v.at = math.max(1, #v.stops) end
    draw.redraw()
  end
end

local function sideways(right)
  return function()
    local v = s.view
    if v.listed then
      if right then act.enter() elseif v.parent then act.back() end
    elseif v.side == "tree" then
      local rows, at = in_tree()
      local row = rows[at]
      if not row then return end
      if right then
        if row.file or row.closed then act.enter() end
      elseif row.dir and not row.closed then
        act.dir(row.dir)
      else
        for i = at - 1, 1, -1 do
          if rows[i].depth < row.depth then return tree_go(rows[i]) end
        end
      end
    elseif not right then
      act.side()
    end
  end
end

local function size()
  if s.wide then return 0.85 end
  local cols
  if GUI then
    cols = (bone.gui.window_info() or {}).columns
  else
    for _, leaf in ipairs(bone.ui.geometry().leaves or {}) do cols = math.max(cols or 0, leaf.x + leaf.width) end
  end
  return cols and cols > 0 and clamp(120 / cols, 0.4, 0.6) or 0.5
end

function act.wide()
  s.wide = not s.wide
  panel:update({ size = size() })
end

local RUN = {
  ["1"] = function() act.tab(1) end, ["2"] = function() act.tab(2) end, ["3"] = function() act.tab(3) end,
  n = function() act.step(1) end, p = function() act.step(-1) end, N = function() act.step(-1) end,
  ["]"] = function() act.step_file(1) end, ["["] = function() act.step_file(-1) end,
  up = move("line", -1), k = move("line", -1), down = move("line", 1), j = move("line", 1),
  pageup = move("page", -1), pagedown = move("page", 1), space = move("page", 1),
  home = move("top"), g = move("top"), ["end"] = move("end"), G = move("end"),
  left = sideways(false), right = sideways(true), tab = act.side, f = act.tree,
  enter = act.enter, esc = act.back, backspace = act.back, c = act.fold_all, z = act.fold_all, a = act.ask, ["/"] = act.find,
  v = function()
    local stop = follow()
    if stop then act.review(stop.file) end
  end,
  s = function() act.scope(s.view.tab == 1 and s.scope % #SCOPES + 1 or s.scope) end,
  r = refresh, w = act.wide, ["?"] = act.help, q = act.close, ["ctrl+d"] = act.close,
}
local KEYS = {}
for name, run in pairs(RUN) do
  KEYS[name] = function()
    if s.help and name ~= "ctrl+d" then
      act.help()
      if name == "?" or name == "esc" or name == "q" then return end
    end
    run()
  end
end

local function open()
  local spec = { id = ID, dock = "right", size = size(), full_height = true, focus = true, keys = KEYS,
    on_close = function()
      stop_job()
      panel = nil
    end }
  if GUI then
    spec.node = function(ctx) return draw.node(s, ctx) end
  else
    spec.render = function(ctx) return draw.render(s, ctx) end
  end
  s.help, s.view = nil, root(1)
  panel = bone.ui.panel.open(spec)
  load()
end

local function toggle()
  if not is_open() then return open() end
  if bone.ui.panel.focused() == ID then panel:close() else panel:focus() end
end

bone.cmd.create("diff", function(args)
  local arg = (args.args or ""):match("^%s*(.-)%s*$")
  if arg ~= "" and arg ~= "refresh" then return bone.notify("Usage: /diff [refresh]", "error") end
  if arg == "refresh" and is_open() then refresh() else toggle() end
end, { desc = "look through changes, commits and branches (/diff refresh reads them again)" })
bone.keymap.set("ctrl+d", "/diff")
bone.ui.show_changes = toggle

if not GUI then
  bone.on("mouse", function(ev)
    if ev.panel ~= ID or ev.popup or not is_open() then return end
    local info = panel:info() or {}
    local line, col = tonumber(ev.panel_line) or 0, ev.x and info.col and ev.x - info.col + 1 or ev.col or 0
    if ev.action == "wheel" then
      draw.wheel(s, col, ev.button == "up" and -3 or 3)
      draw.redraw()
      return true
    end
    if ev.action ~= "down" or ev.button ~= "left" then return end
    local spot = draw.spot(s, line, col)
    if not spot then return end
    if not spot.text then panel:focus() end
    spot.run()
    return not spot.text or nil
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
