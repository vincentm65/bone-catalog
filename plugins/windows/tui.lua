-- Tiled chat windows in the TUI: the tree (lua/windows/tree.lua) drawn as
-- layout leaves. A window can show a terminal instead (bone.ui.terminal): a
-- `panel:<id>` leaf in its place.
--
-- The layout's "chat" leaf becomes a tree of windows, each with its own copy
-- of the rows under the chat (prompt, statusline…). The focused window has
-- the bare leaves (the chat on screen); others have `prompt:<session id>` and
-- so on. Focusing a window shows its session, so only leaf names change.

local drop = require("windows.drop")
local MIN = 10 -- the fewest cells a resize leaves a window, either way
local DEFAULT = { "top", { cols = { "left", "chat", "right" }, sep = "│" }, "divider", "above_prompt", "prompt", "statusline" }

-- Under the colorscheme: a scheme or config that sets them wins. A drop
-- zone is blank cells in the accent's color.
-- A title is a rule with the name in it: the focused window's in the accent.
bone.hl.set("WinBarActive", { link = "Accent", default = true })
bone.hl.set("WinBarRule", { link = "WinSeparator", default = true })
bone.hl.set("WinDrop", { link = "Accent", reverse = true, default = true })
bone.hl.set("WinTab", { link = "Dim", default = true })
bone.hl.set("WinTabActive", { link = "Selection", default = true })

local connected

-- The layout without windows, the one last assigned, and each split by its
-- path in the assigned layout (for separators from bone.ui.geometry). The
-- rows under the base's chat start after its row `below_at`.
local base, applied, splits, below, below_at = nil, nil, {}, {}, 0
local name_width = {}
local drag -- { kind = "cols" | "rows" | "move", ... } while the mouse holds something
local drop_ids, drop_key = {}, nil -- the outline shown while a window is dragged
local clicked -- the last title click

local W, bar
local fe = { state = bone.plugin.state(), min = MIN, step = 4, rows_step = 2 }

-- A window's rows: its title bar, then a terminal, or a chat with the rows
-- from under the base layout's chat (another keeps the built-ins and gap).
local function rows_of(id)
  local w, name = W.wins[id], "wm_bar:" .. id
  if w.panel then return { name, "panel:" .. w.panel } end
  local at = id == W.chatwin and "" or ":" .. w.chat
  local out = { name, "chat" .. at }
  for _, e in ipairs(below) do
    local leaf = type(e) == "table" and e[1] or e
    if at == "" or leaf == "divider" or leaf == "prompt" or leaf == "statusline" then
      out[#out + 1] = at == "" and e or leaf .. at
    elseif leaf == "input_gap" then -- blank: its [↓ End] is the focused chat's
      out[#out + 1] = { "wm_gap:" .. id, size = 1 }
    end
  end
  return out
end

-- ---- layout --------------------------------------------------------------

local function size_of(parent, i)
  if i == #parent.kids then return "fill" end
  return math.max(1, math.floor(100 * parent.kids[i].w / W.weight(parent) + 0.5)) .. "%"
end

local function build(node, size, path)
  if node.win then return { rows = rows_of(node.win), size = size } end
  local key = table.concat(path, ".")
  splits[key] = node
  local kids = {}
  for i, k in ipairs(node.kids) do
    local p = { unpack(path) }
    p[#p + 1] = i
    kids[i] = build(k, size_of(node, i), p)
  end
  return { [node.dir] = kids, sep = node.dir == "cols" and "│" or nil, size = size }
end

-- A copy of `node` with the tree in place of its "chat" leaf.
local shown -- the tree drawn: the root, or a zoomed window alone
local function subst(node, path)
  local name = type(node) == "table" and node[1] or node
  if name == "chat" then
    local size = type(node) == "table" and node.size or nil
    if #W.tabs < 2 then return build(shown, size, path) end
    -- The tabs over the windows: a row of them, then the tree.
    local p = { unpack(path) }
    p[#p + 1] = 2
    return { rows = { "wm_tabs", build(shown, "fill", p) }, size = size }
  end
  if type(node) ~= "table" then return node end
  local copy = {}
  for k, v in pairs(node) do copy[k] = v end
  for _, key in ipairs({ "rows", "cols" }) do
    if node[key] then
      copy[key] = {}
      for i, c in ipairs(node[key]) do
        local p = { unpack(path) }
        p[#p + 1] = i
        copy[key][i] = subst(c, p)
      end
    end
  end
  return copy
end

local function has(n, pat)
  if type(n) ~= "table" then return n:find(pat) ~= nil end
  for _, c in ipairs(n.rows or n.cols or n) do
    if has(c, pat) then return true end
  end
end

local function leaf_name(e)
  if type(e) == "table" then return e[1] end
  return e
end

-- The focused chat's window in a layout we built: its title, the bare
-- "chat", then the rows from under the base's chat.
local function focused_rows(n)
  if type(n) ~= "table" then return nil end
  local rows = n.rows
  if rows and type(rows[1]) == "string" and rows[1]:find("^wm_bar:") and leaf_name(rows[2]) == "chat" then
    return rows
  end
  for _, c in ipairs(n.rows or n.cols or n) do
    local found = focused_rows(c)
    if found then return found end
  end
end

-- Someone else swapped a row under the focused chat in a layout we built
-- (ask_user puts its question where the prompt was). Keep the swap in the
-- base, so the windows drawn next have it too; putting the row back is
-- kept the same way. Any other change to our layout is not kept.
local function fold(layout)
  local rows = focused_rows(layout)
  if not rows or #rows ~= #below + 2 then return end
  local out
  for k, e in ipairs(below) do
    local now = rows[k + 2]
    if leaf_name(now) ~= leaf_name(e) then
      if not out then
        out = {}
        for key, v in pairs(base or DEFAULT) do out[key] = v end
      end
      out[below_at + k] = now
    end
  end
  if out then base = out end
end

function fe.apply()
  -- Someone else changed the layout: put windows in it, unless it was built
  -- on ours (nesting them); then keep only a swapped row under the chat.
  if bone.ui.layout ~= applied then
    if not has(bone.ui.layout or {}, "^wm_bar:") then base = bone.ui.layout else fold(bone.ui.layout) end
  end
  splits = {}
  if #W.tabs == 1 and W.count() == 1 and not W.wins[W.root.win].panel then
    applied = base
  else
    shown = W.zoomed and W.leaf(W.zoomed) or W.root
    local rows, at = base or DEFAULT, 0
    repeat at = at + 1 until at >= #rows or has(rows[at], "^chat$")
    below, below_at = { unpack(rows, at + 1) }, at
    applied = {}
    for i = 1, at do applied[i] = subst(rows[i], { i }) end
  end
  bone.ui.layout = applied
end

function fe.start()
  base = bone.ui.layout
  applied = base
end

function fe.on_new(id)
  bone.ui.regions["wm_bar:" .. id] = { size = 1, render = function(ctx) return bar(id, ctx) end }
end

function fe.on_forget(id)
  bone.ui.regions["wm_bar:" .. id] = nil
  name_width[id] = nil
end

-- Each window's rectangle from the last frame, by id, in cells.
function fe.rects()
  local by = {}
  for _, l in ipairs(bone.ui.geometry().leaves) do by[l.name] = l end
  local out = {}
  for id in pairs(W.wins) do
    local top, bottom = nil, 0
    for _, e in ipairs(rows_of(id)) do
      local l = by[leaf_name(e)]
      if l then top, bottom = top or l, math.max(bottom, l.y + l.height) end
    end
    if top then out[id] = { x = top.x, y = top.y, width = top.width, height = bottom - top.y } end
  end
  return out
end

-- Open content before inserting it: failed jobs leave the tree untouched.
local function open_term(opts)
  local panel = connected.open({ title = "terminal" }, opts)
  if panel then W.split(W.where(), nil, nil, panel.id) end
  return panel
end

local function disconnect()
  local c = connected
  if not c then return end
  connected = nil
  c.restore_keys()
  c.module.open = c.open
  if c.module.attach_panel == fe.attach_panel then c.module.attach_panel = nil end
end

-- /term and ctrl+] open a terminal window rather than a docked one. An
-- explicit panel spec is left alone.
local function connect()
  local ok, m = pcall(require, "bone.ui.terminal")
  if not ok or type(m) ~= "table" or (connected or {}).module == m then return end
  local open = m.open
  connected = { module = m, open = open, restore_keys = require("windows.tree").let_through(m) }
  m.attach_panel = fe.attach_panel
  m.open = function(spec, opts)
    if spec ~= nil or not W.root then return open(spec, opts) end
    return open_term(opts)
  end
end

function fe.shutdown()
  bone.ui.regions["wm_tabs"] = nil
  disconnect()
  if W.root then
    local now = bone.ui.layout
    if now ~= applied and has(now or {}, "^wm_bar:") then
      fold(now)
      now = applied
    end
    if now == applied then bone.ui.layout = base end
  end
end

W = require("windows.tree").new(fe)

-- Any panel can ask to be a window (the term plugin's tabs and splits do).
function fe.attach_panel(id)
  if not W.root or not bone.ui.panel.get(id) then return false end
  local existing = W.panel_win(id)
  if existing then W.focus(existing) return true end
  W.split(W.where(), nil, nil, id)
  return true
end
function fe.terminal() return connected and open_term end
W.bind()

bone.on("plugin/loaded", function(ev)
  if ev.name == "term" then connect() end
end)
bone.on("plugin/unloaded", function(ev) if ev.name == "term" then disconnect() end end)
connect()

-- ---- the bar on each window ----------------------------------------------

bar = function(id, ctx)
  if W.named_by_tab() then return nil end
  local l = W.label(id)
  if not l then return {} end
  local mine = id == W.here()
  local hl = mine and "WinBarActive" or "Dim"
  local rule = mine and "WinBarRule" or "WinSeparator"
  local mark = l.running and ctx.spinner .. " " or l.unread and "• " or ""
  local title = bone.text.truncate(mark .. l.name, math.max(ctx.width - 12, 1))
  name_width[id] = bone.text.width(title)
  return { {
    { "─ ", rule }, { title, hl }, { " ", hl },
    { fill = "─", hl = rule }, { " ⋯ ✕ ", mine and "Normal" or "Dim" },
  } }
end

-- ---- the tabs --------------------------------------------------------------

local tab_spans = {} -- { from, to, tab } cells of the last drawn tab row, and the +
bone.ui.regions["wm_tabs"] = { size = 1, render = function(ctx)
  local labels, here = {}, W.tab_index()
  local first, wide = 1, here == #W.tabs and 3 or 0
  for i = 1, #W.tabs do
    local l = W.tab_label(i) or { name = "" }
    local mark = l.running and (ctx.spinner or "•") .. " " or l.unread and "• " or ""
    labels[i] = " " .. i .. " " .. mark .. bone.text.truncate(l.name ~= "" and l.name or "new chat", 24)
      .. (l.count > 1 and (" ·" .. l.count) or "") .. " "
    if i <= here then wide = wide + bone.text.width(labels[i]) + 1 end
  end
  while first < here and wide > (ctx.width or math.huge) do
    wide = wide - bone.text.width(labels[first]) - 1
    first = first + 1
  end
  local line, x = {}, 0
  tab_spans = {}
  for i = first, #labels do
    local w = bone.text.width(labels[i])
    line[#line + 1] = { labels[i], drag and drag.tab == i and "WinDrop" or i == here and "WinTabActive" or "WinTab" }
    tab_spans[#tab_spans + 1] = { from = x, to = x + w - 1, tab = i }
    x = x + w
    line[#line + 1] = { " " }
    x = x + 1
  end
  line[#line + 1] = { " + ", drag and drag.tab == #W.tabs + 1 and "WinDrop" or "WinTab" }
  tab_spans[#tab_spans + 1] = { from = x, to = x + 2, plus = true, tab = #W.tabs + 1 }
  return { line }
end }

local function tab_at(ev)
  if ev.region ~= "wm_tabs" or not ev.col then return end
  for _, r in ipairs(tab_spans) do
    if ev.col > r.from and ev.col <= r.to + 1 then return r end
  end
end

local function tab_target(ev)
  local r = tab_at(ev)
  return r and r.tab ~= W.tab_index() and r.tab or nil
end

local function tab_click(ev)
  if ev.region ~= "wm_tabs" or ev.action ~= "down" then return false end
  local r = tab_at(ev)
  if not r then return true end
  if r.plus then W.new_window("tab")
  elseif ev.button == "middle" then W.tab_go(r.tab) W.tab_close()
  else
    W.tab_go(r.tab)
    if ev.button == "right" then W.menu({ x = ev.x, y = ev.y + 1 }) end
  end
  return true
end

local menu_id, menu_shown, menu_rows

local function screen_size()
  local width, height = 0, 0
  for _, l in ipairs(bone.ui.geometry().leaves) do
    width, height = math.max(width, l.x + l.width), math.max(height, l.y + l.height)
  end
  return width, height
end

function fe.columns()
  local width = screen_size()
  return width > 0 and width or 80
end

local function menu_place(m, width, height)
  local x, y = m.at and m.at.x, m.at and m.at.y
  if not x then
    local r = fe.rects()[W.here()]
    if not r then return end
    x, y = r.x + r.width - width, r.y + 1
  end
  local across, down = screen_size()
  return math.max(0, math.min(x, across - width)), math.max(0, math.min(y, down - height))
end

function fe.show_menu(m)
  menu_shown, menu_rows = m, {}
  local names, hints = 0, 0
  for _, item in ipairs(m.items) do
    names = math.max(names, bone.text.width(item.label))
    hints = math.max(hints, bone.text.width(item.hint or item.key))
  end
  names = math.max(names, bone.text.width(m.note or "") - hints - 2)
  local inner, lines, group = names + hints + 4, {}, nil
  local function between() lines[#lines + 1] = { { ("─"):rep(inner), "PopupBorder" } } end
  for i, item in ipairs(m.items) do
    if group and item.group ~= group then between() end
    group = item.group
    local on, hint = i == m.sel, item.hint or item.key
    lines[#lines + 1] = {
      { " " .. item.label .. (" "):rep(names - bone.text.width(item.label) + 2), on and "Selection" or "Normal" },
      { (" "):rep(hints - bone.text.width(hint)) .. hint .. " ", on and "Selection" or "Dim" },
    }
    menu_rows[#lines + 1] = i
  end
  if m.note then
    between()
    lines[#lines + 1] = { { " " .. m.note .. (" "):rep(inner - bone.text.width(m.note) - 1), "Dim" } }
  end
  local boxed = bone.ui.box(lines, { width = inner + 2, pad = 0 })
  if menu_id then return bone.ui.update(menu_id, { lines = boxed }) end
  local x, y = menu_place(m, inner + 2, #boxed)
  menu_id = bone.ui.popup({ lines = boxed, anchor = "screen", col = x, row = y, z = 40, on_key = W.menu_key })
end

function fe.hide_menu()
  if menu_id then bone.ui.close(menu_id) end
  menu_id = nil
end

local function menu_mouse(ev)
  if not menu_id then return false end
  if ev.popup == menu_id then
    local i = menu_rows[ev.popup_row]
    if ev.action == "down" then
      W.menu_pick(i)
    elseif ev.action == "move" and i and i ~= menu_shown.sel then
      menu_shown.sel = i
      fe.show_menu(menu_shown)
    end
    return true
  end
  if ev.action ~= "down" then return false end
  W.menu_close()
  return true
end

-- ---- drop preview ---------------------------------------------------------

local function drop_zone(id, x, y)
  return drop.zone(id, fe.rects()[id], x, y, MIN)
end

local function drop_hide()
  drop_key = nil
  for _, id in ipairs(drop_ids) do bone.ui.close(id) end
  drop_ids = {}
end

-- A 1-cell outline. A filled window would clear the transcript under it.
local function drop_show(z)
  local key = z and (z.id .. ":" .. (z.side or "swap"))
  if key == drop_key then return end
  drop_hide()
  drop_key = key
  if not z then return end
  local r = z.rect
  local function strip(x, y, w, h)
    if w < 1 or h < 1 then return end
    local lines = {}
    for i = 1, h do lines[i] = { { fill = " ", hl = "WinDrop" } } end
    drop_ids[#drop_ids + 1] = bone.ui.win({
      anchor = "screen", row = y, col = x, width = w, height = h, z = 30, lines = lines,
    })
  end
  strip(r.x, r.y, r.width, 1)
  if r.height > 1 then strip(r.x, r.y + r.height - 1, r.width, 1) end
  if r.height > 2 then
    strip(r.x, r.y + 1, 1, r.height - 2)
    if r.width > 1 then strip(r.x + r.width - 1, r.y + 1, 1, r.height - 2) end
  end
end

-- ---- mouse ---------------------------------------------------------------

local function on_mouse(ev)
  if menu_mouse(ev) then return true end
  if not drag and tab_click(ev) then return true end
  if drag and ev.action == "drag" then
    if drag.kind == "move" then
      local id = W.win_at(ev.x, ev.y)
      drag.tab = tab_target(ev)
      drag.zone = id and id ~= drag.id and drop_zone(id, ev.x, ev.y) or nil
      drop_show(drag.zone)
    else
      local at = drag.kind == "cols" and ev.x or ev.y
      if at ~= drag.last then
        W.resize(drag.split, drag.i - 1, drag.i, at - drag.last, true)
        drag.last = at
      end
    end
    return true
  end
  if drag and ev.action == "up" then
    local kind, id = drag.kind, drag.id
    -- Release is the landing spot. A drag event usually already outlined it.
    local zone, tab = drag.zone, drag.tab
    if kind == "move" and ev.x then
      local over = W.win_at(ev.x, ev.y)
      tab = tab_target(ev)
      zone = over and over ~= id and drop_zone(over, ev.x, ev.y) or nil
    end
    drag = nil
    drop_hide()
    if kind == "move" then
      if tab then
        W.to_tab(id, tab)
      elseif zone and zone.side then
        W.move_to(id, zone.id, zone.side)
      elseif zone then
        W.exchange(id, zone.id)
      end
    end
    return true
  end
  if ev.popup then return end
  local id = tonumber((ev.region or ""):match("^wm_bar:(%d+)$"))
  if id and ev.action == "down" and ev.button == "middle" then
    W.close(id)
    return true
  end
  if id and ev.action == "down" and ev.button == "right" then
    W.focus(id)
    W.menu({ x = ev.x, y = ev.y + 1 })
    return true
  end
  if ev.action ~= "down" or ev.button ~= "left" then return end
  -- A column separator.
  for _, s in ipairs(bone.ui.geometry().seps) do
    if ev.x == s.x and ev.y >= s.y and ev.y < s.y + s.height then
      local key = table.concat(s.path, ".", 1, #s.path - 1)
      local node = splits[key]
      if node then
        drag = { kind = "cols", split = node, i = s.path[#s.path], last = ev.x }
        return true
      end
    end
  end
  if id then
    local r = fe.rects()[id]
    local from_right = r and r.width - ev.col or math.huge
    if from_right < 2 then
      W.close(id)
      return true
    end
    if from_right < 5 then
      W.focus(id)
      W.menu({ x = ev.x, y = ev.y + 1 })
      return true
    end
    local now = bone.now()
    if clicked and clicked.id == id and now - clicked.at < 350 then
      clicked = nil
      W.zoom()
      return true
    end
    clicked = { id = id, at = now }
    local split, i = W.above(id)
    if split and ev.col > (name_width[id] or 0) + 3 then
      drag = { kind = "rows", split = split, i = i, last = ev.y }
    elseif not W.zoomed and (W.count() > 1 or #W.tabs > 1) then
      drag = { kind = "move", id = id }
    end
    W.focus(id)
    return true
  end
  -- A click anywhere in another window focuses it: its chat, prompt,
  -- status line or the blank rows between. A terminal's window still gets
  -- the click (the program may want it).
  id = W.win_at(ev.x, ev.y)
  if id and id ~= W.here() then
    W.focus(id)
    if not W.wins[id].panel then return true end
  end
end

bone.on("mouse", on_mouse)
