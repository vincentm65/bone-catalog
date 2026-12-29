-- Tiled windows without a screen: the tree of windows, what each one shows,
-- focus, and what changes them. A frontend draws the tree (tui.lua as layout
-- leaves, gui.lua as nodes) and is passed in as `fe`:
--
--   fe.state         bone.plugin.state(), where the tree is saved
--   fe.apply()       the tree changed: draw it again
--   fe.rects()       { [id] = { x, y, width, height } } from the last frame
--   fe.min           the least a resize leaves a window, in rects() units
--   fe.step, fe.rows_step   a keyboard resize, across and down
--   fe.can_split()   false when only one pane fits on the screen (a phone)
--   fe.on_new(id), fe.on_forget(id, win)   mount / release frontend content
--
-- A window holds a chat buffer or a shared panel (terminal, browser, …) and is
-- one tab of a pane. active is the window with the keyboard; chatwin is the
-- one with the chat on screen.
-- Tree nodes: a pane { win = shown id, tabs = { ids }, pane = number, w } or a
-- split { dir = "cols" | "rows", w, kids }.
-- `w` is a share of the parent split.
local M = {}

local PREFIX = bone.settings.get("windows.prefix")
if type(PREFIX) ~= "string" or PREFIX == "" then PREFIX = "alt+w" end
M.PREFIX = PREFIX

local ARROWS = { left = "h", down = "j", up = "k", right = "l" }
local THROUGH = { PREFIX }
for name in pairs(ARROWS) do THROUGH[#THROUGH + 1] = "ctrl+alt+" .. name end

function M.let_through(terminal)
  local before = {}
  for _, key in ipairs(THROUGH) do
    before[key] = terminal.passthrough[key] or false
    terminal.passthrough[key] = true
  end
  return function()
    for key, old in pairs(before) do terminal.passthrough[key] = old or nil end
  end
end

function M.new(fe)
  local W = { wins = {}, root = nil, chatwin = nil, active = nil, zoomed = false, unread = {} }
  local st = fe.state
  -- The layout the configuration before a Lua reload handed over (terminal
  -- windows too), else nil: kept in memory, never on disk.
  local carried = bone.plugin.carried and bone.plugin.carried() or nil
  local wins, unread = W.wins, W.unread
  local seq, switching, started = 0, false, false
  local broadcast, resizing = false, nil

  -- Shared callbacks can reenter us or fail; never leave event following disabled.
  local function changing(fn)
    local before = switching
    switching = true
    local ok, result = pcall(fn)
    switching = before
    if not ok then error(result, 0) end
    return result
  end

  local function current_sid()
    local s = bone.chat.session()
    return s and s.session_id
  end

  function W.count()
    local n = 0
    for _ in pairs(wins) do n = n + 1 end
    return n
  end

  -- The window showing session `sid` (or with `key` = sid).
  function W.win_of(sid, key)
    for id, w in pairs(wins) do
      if sid and w[key or "sid"] == sid then return id end
    end
  end

  function W.panel_win(pid) return W.win_of(pid, "panel") end

  -- The active pane, independently of the chat targeted by chat actions.
  function W.here()
    return W.active or W.chatwin
  end

  -- The focused window shows whatever chat is on screen.
  local function sync()
    local w, s = W.chatwin and wins[W.chatwin], bone.chat.session()
    if w and s then w.sid, w.chat = s.session_id, s.chat end
  end
  W.sync = sync

  -- ---- tree ----------------------------------------------------------------

  -- The node matching `pred`, its parent and its index there.
  local function locate(node, pred, parent, i)
    if not node then return end
    if pred(node) then return node, parent, i end
    for j, k in ipairs(node.kids or {}) do
      local a, b, c = locate(k, pred, node, j)
      if a then return a, b, c end
    end
  end
  W.locate = locate

  local function index(list, value)
    for i, v in ipairs(list) do if v == value then return i end end
  end

  function W.leaf(id)
    return locate(W.root, function(n) return n.tabs and index(n.tabs, id) end)
  end

  local function each_pane(node, f)
    if node.tabs then return f(node) end
    for _, k in ipairs(node.kids) do each_pane(k, f) end
  end

  function W.panes()
    local n = 0
    each_pane(W.root, function() n = n + 1 end)
    return n
  end

  local panes = 0
  local function new_pane(tabs, win, w)
    panes = panes + 1
    return { win = win or tabs[1], tabs = tabs, pane = panes, w = w or 1 }
  end

  W.can_split = fe.can_split or function() return true end

  function W.strip(id)
    if W.can_split() then return W.leaf(id).tabs end
    local out = {}
    each_pane(W.root, function(n)
      for _, v in ipairs(n.tabs) do out[#out + 1] = v end
    end)
    return out
  end

  function W.visible(id)
    local pane = W.leaf(id)
    if not pane or pane.win ~= id then return false end
    if W.zoomed then return W.zoomed == id end
    return W.can_split() or id == W.here()
  end

  local function first_win(node)
    local n = locate(node, function(n) return n.win end)
    return n and n.win
  end

  local function some_chat()
    local any
    each_pane(W.root, function(n)
      for _, id in ipairs(n.tabs) do
        if not wins[id].panel and (not any or W.visible(id) and not W.visible(any)) then any = id end
      end
    end)
    return any
  end

  -- Terminals are not saved: their programs end with bone. A Lua reload
  -- hands them over in memory instead (with_panels), as the term plugin
  -- hands over its programs, and marks the window with the keyboard.
  local function encode(node, with_panels)
    if node.tabs then
      local stack, sel = {}, nil
      for _, id in ipairs(node.tabs) do
        local win = wins[id]
        if with_panels or not win.panel then
          local chat = not win.panel and bone.chat.session({ session = tostring(win.chat) })
          stack[#stack + 1] = { panel = win.panel, sid = chat and chat.session_id or win.sid, chat = win.chat, w = 1,
            focus = id == W.chatwin or nil, zoom = id == W.zoomed or nil, active = with_panels and id == W.active or nil }
          if id == node.win then sel = #stack end
        end
      end
      if #stack > 1 then return { stack = stack, sel = sel, w = node.w } end
      if stack[1] then stack[1].w = node.w end
      return stack[1]
    end
    local kids = {}
    for _, k in ipairs(node.kids) do kids[#kids + 1] = encode(k, with_panels) end
    if #kids <= 1 then
      if kids[1] then kids[1].w = node.w end
      return kids[1]
    end
    return { dir = node.dir, w = node.w, kids = kids }
  end

  function W.save()
    if not W.root then return end
    sync()
    st.tree, st.tabs, st.tab = W.count() > 1 and encode(W.root) or nil, nil, nil
  end

  -- The layout for a Lua reload (bone.plugin.carry): terminal windows too.
  -- Before it started, what it was handed itself.
  function W.snapshot()
    if not W.root then return carried end
    sync()
    return { tree = encode(W.root, true) }
  end

  local function keep_chat()
    if W.chatwin then return end
    W.chatwin = some_chat()
    if W.chatwin then changing(function() bone.api.open_session(tostring(wins[W.chatwin].chat)) end) end
  end

  local function apply()
    if not W.root then return end
    keep_chat()
    for id, w in pairs(wins) do
      local hidden = not W.visible(id)
      if w.panel and bone.ui.panel.get(w.panel) and w.hidden ~= hidden then
        w.hidden = hidden
        bone.ui.panel.update(w.panel, { hidden = hidden })
      end
    end
    fe.apply()
    W.save()
  end
  W.apply = apply

  -- ---- geometry ------------------------------------------------------------

  local function union(node, r)
    local x0, y0, x1, y1
    each_pane(node, function(n)
      local o = r[n.win]
      if o then
        x0, y0 = math.min(x0 or o.x, o.x), math.min(y0 or o.y, o.y)
        x1, y1 = math.max(x1 or 0, o.x + o.width), math.max(y1 or 0, o.y + o.height)
      end
    end)
    if x0 then return { x = x0, y = y0, width = x1 - x0, height = y1 - y0 } end
  end

  -- The window at a point, in rects() units.
  function W.win_at(x, y)
    for id, o in pairs(fe.rects()) do
      if x >= o.x and x < o.x + o.width and y >= o.y and y < o.y + o.height then return id end
    end
  end

  -- The nearest window in direction h/j/k/l from the one with the keyboard.
  function W.neighbor(dir)
    local r = fe.rects()
    local me = r[W.here()]
    if not me then return end
    local best, score
    for id, o in pairs(r) do
      local gap, off
      if dir == "h" or dir == "l" then
        gap = dir == "h" and me.x - (o.x + o.width) or o.x - (me.x + me.width)
        off = o.y < me.y + me.height and o.y + o.height > me.y and math.abs(o.y - me.y)
      else
        gap = dir == "k" and me.y - (o.y + o.height) or o.y - (me.y + me.height)
        off = o.x < me.x + me.width and o.x + o.width > me.x and math.abs(o.x - me.x)
      end
      if id ~= W.here() and gap >= 0 and off then
        local s = gap * 10000 + off
        if not score or s < score then best, score = id, s end
      end
    end
    return best
  end

  W.bounds = function(node) return union(node, fe.rects()) end

  function W.weight(node)
    local total = 0
    for _, k in ipairs(node.kids) do total = total + k.w end
    return total
  end

  -- Both input paths resize the same measured pair, excluding separators.
  -- In a cramped area the effective minimum shrinks to half the pair.
  function W.resize(split, i, j, along, relative)
    local a, b = split.kids[i], split.kids[j]
    local ra, rb = W.bounds(a), W.bounds(b)
    if not (ra and rb) then return end
    local axis = split.dir == "cols" and "width" or "height"
    local room = ra[axis] + rb[axis]
    if room <= 0 then return end
    local min, share = math.min(fe.min, room / 2), a.w + b.w
    if relative then along = room * a.w / share + along end
    a.w = share * math.max(min, math.min(room - min, along)) / room
    b.w = share - a.w
    apply()
  end

  -- ---- windows -------------------------------------------------------------

  -- A window for session `sid` (nil: a new chat) or shared panel `panel`;
  -- `chat` if its chat is already open.
  local function new_win(sid, panel, chat)
    seq = seq + 1
    local id = seq
    wins[id] = { id = id, sid = sid, panel = panel, chat = chat or not panel and bone.chat.open(sid) or nil,
      hidden = panel and (bone.ui.panel.get(panel):info().hidden or false) or nil }
    if fe.on_new then fe.on_new(id) end
    return id
  end

  -- A forgotten terminal window's program stops (its panel closes).
  local function forget(id)
    local w = wins[id]
    wins[id] = nil
    if W.chatwin == id then W.chatwin = nil end
    if W.active == id then W.active = nil end
    if fe.on_forget then fe.on_forget(id, w) end
    if w.panel then bone.ui.panel.close(w.panel) end
  end

  local function bring(id)
    local pane = W.leaf(id)
    if W.zoomed then W.zoomed = W.leaf(W.zoomed) == pane and id end
    pane.win = id
  end

  function W.focus(id)
    local w = wins[id]
    if not w then return end
    sync()
    if id ~= W.here() then W.last = W.here() end
    W.active = id
    bring(id)
    changing(function()
      if w.panel then
        keep_chat()
        local p = bone.ui.panel.get(w.panel)
        if p and p:info().hidden then bone.ui.panel.update(w.panel, { hidden = false }) end
        w.hidden = false
        bone.ui.panel.focus(w.panel)
      else
        W.chatwin = id
        unread[w.sid or ""] = nil
        if W.panel_win(bone.ui.panel.focused()) then bone.ui.panel.focus(nil) end
        bone.api.open_session(tostring(w.chat))
      end
    end)
    apply()
  end
  local focus = W.focus

  -- Put `node` on `side` of `target` ("left"|"right"|"up"|"down"), taking half
  -- of the target. Left and up insert before it; right and down, after.
  local function graft(node, target, side)
    local dir = (side == "left" or side == "right") and "cols" or "rows"
    local before = side == "left" or side == "up"
    local at, parent, i = W.leaf(target)
    if not at then return end
    if parent and parent.dir == dir then
      at.w = at.w / 2
      node.w = at.w
      table.insert(parent.kids, before and i or i + 1, node)
    else
      node.w = 1
      local s = { dir = dir, w = at.w, kids = before and { node, at } or { at, node } }
      at.w = 1
      if parent then parent.kids[i] = s else W.root = s end
    end
  end

  local function put(id, pane, at)
    table.insert(pane.tabs, math.min(at or math.huge, #pane.tabs + 1), id)
  end

  -- A new window showing `sid` (nil: a new chat) or a shared panel, beside
  -- ("cols"), under ("rows") or as a tab with ("tab") window `at`. Without `at`
  -- that is the one with the keyboard, and the new window takes focus. `chat`
  -- reuses an already-open chat buffer.
  function W.split(dir, sid, at, panel, chat)
    sync()
    if sid and W.win_of(sid) then
      if not at then focus(W.win_of(sid)) end
      return W.win_of(sid)
    end
    local id, by = new_win(sid, panel, chat), at or W.here()
    if dir == "tab" or not W.can_split() then
      local pane = W.leaf(by)
      put(id, pane, index(pane.tabs, by) + 1)
    else
      W.zoomed = false
      graft(new_pane({ id }), by, dir == "cols" and "right" or "down")
    end
    if at then apply() else focus(id) end
    return id
  end
  local split = W.split

  function W.where()
    return W.place or (fe.columns() < 80 and "tab" or "cols")
  end

  -- Lift node `node` (at `i` in `parent`) out of the tree. A split left with
  -- one kid gives way to it; one inside a split of its direction joins it.
  local function lift(parent, i)
    local node = table.remove(parent.kids, i)
    if #parent.kids == 1 then
      local only = parent.kids[1]
      only.w = parent.w
      local _, gp, gi = locate(W.root, function(n) return n == parent end)
      if gp then gp.kids[gi] = only else W.root = only end
      if gp and only.dir == gp.dir then
        table.remove(gp.kids, gi)
        local scale = only.w / W.weight(only)
        for k = #only.kids, 1, -1 do
          only.kids[k].w = only.kids[k].w * scale
          table.insert(gp.kids, gi, only.kids[k])
        end
      end
    end
    return node
  end

  local closed = {}

  local function clone(node)
    local out = { win = node.win, dir = node.dir, w = node.w, pane = node.pane, tabs = node.tabs and { unpack(node.tabs) } }
    if node.kids then
      out.kids = {}
      for i, k in ipairs(node.kids) do out.kids[i] = clone(k) end
    end
    return out
  end

  local function shape(node)
    if node.tabs then return "[" .. table.concat(node.tabs, ",") .. "]" end
    local kids = {}
    for i, k in ipairs(node.kids) do kids[i] = shape(k) end
    return node.dir .. "(" .. table.concat(kids, ",") .. ")"
  end

  local function remember(ids)
    local gone = {}
    for _, id in ipairs(ids) do
      local w = wins[id]
      if not w.panel then
        local s = bone.chat.session({ session = tostring(w.chat) })
        gone[id] = { sid = s and s.session_id or w.sid, chat = w.chat }
      end
    end
    if not next(gone) then return end
    local entry = { tree = clone(W.root), gone = gone }
    closed[#closed + 1] = entry
    if #closed > 20 then table.remove(closed, 1) end
    return entry
  end

  local function drop_closed(sid)
    for _, entry in ipairs(closed) do
      for id, g in pairs(entry.gone) do
        if g.sid == sid then entry.gone[id] = nil end
      end
    end
  end

  function W.can_reopen()
    for _, entry in ipairs(closed) do
      if next(entry.gone) then return true end
    end
    return false
  end

  -- Take window `id` out of its pane; what the pane shows then, unless it went.
  local function take(id)
    local pane, parent, i = W.leaf(id)
    if #pane.tabs == 1 then
      if W.zoomed == id then W.zoomed = false end
      lift(parent, i)
      return nil
    end
    local j = index(pane.tabs, id)
    table.remove(pane.tabs, j)
    if pane.win == id then
      pane.win = index(pane.tabs, W.last) and W.last or pane.tabs[math.min(j, #pane.tabs)]
      if W.zoomed == id then W.zoomed = pane.win end
    end
    return pane.win
  end

  function W.close(id)
    id = id or W.here()
    local w, alone = wins[id], W.count() == 1
    if not w or alone and not w.panel then return end
    sync()
    local was, undo, beside = id == W.here(), remember({ id }), nil
    if alone then
      W.root, W.zoomed = new_pane({ new_win(current_sid(), nil, bone.chat.session().chat) }), false
    else
      beside = take(id)
    end
    if undo then undo.after = shape(W.root) end
    changing(function() forget(id) end)
    if not was then return apply() end
    focus(beside or W.chatwin or wins[W.last] and W.last or first_win(W.root))
  end

  local function only()
    sync()
    local keep, others = W.here(), {}
    for id in pairs(wins) do if id ~= keep then others[#others + 1] = id end end
    local undo = remember(others)
    changing(function() for _, id in ipairs(others) do forget(id) end end)
    W.root, W.zoomed = new_pane({ keep }), false
    if undo then undo.after = shape(W.root) end
    apply()
  end

  -- Move window `id` to the pane of `target`: onto a `side` of it as a pane of
  -- its own, or into its tabs (before the one at `at`, default last).
  function W.move_to(id, target, side, at)
    local from, to = W.leaf(id), W.leaf(target)
    if not from or not to or from == to and #from.tabs == 1 or side and not W.can_split() then return end
    sync()
    if at and from == to and index(from.tabs, id) < at then at = at - 1 end
    take(id)
    W.zoomed = false
    if side then graft(new_pane({ id }), to.win, side) else put(id, to, at) end
    focus(id)
  end

  local function equalize(node)
    node = node or W.root
    node.w = 1
    for _, k in ipairs(node.kids or {}) do equalize(k) end
    if node == W.root then apply() end
  end
  W.equalize = equalize

  function W.zoom()
    W.zoomed = not W.zoomed and W.here()
    apply()
  end

  -- Every pane moves one place along; focus stays with its window.
  function W.rotate()
    local nodes = {}
    each_pane(W.root, function(n) nodes[#nodes + 1] = n end)
    local first = clone(nodes[1])
    for i, n in ipairs(nodes) do
      local from = nodes[i + 1] or first
      n.win, n.tabs, n.pane = from.win, from.tabs, from.pane
    end
    apply()
  end

  W.layouts = { side = 2, stack = 2, main = 3, grid = 4 }

  function W.arrange(kind)
    local least = W.layouts[kind]
    if not W.root or not least then return end
    if not W.can_split() then return bone.notify("windows: this screen has room for one pane") end
    sync()
    W.zoomed = false
    local list, here = {}, W.leaf(W.here())
    each_pane(W.root, function(n) list[#list + 1] = n end)
    for _, n in ipairs({ unpack(list) }) do
      while #n.tabs > 1 and #list < least do
        local before = n.tabs[#n.tabs] == n.win
        local id = table.remove(n.tabs, before and 1 or #n.tabs)
        table.insert(list, index(list, n) + (before and 0 or 1), new_pane({ id }))
      end
    end
    if kind == "main" then table.insert(list, 1, table.remove(list, index(list, here))) end
    while #list < least do list[#list + 1] = new_pane({ new_win() }) end
    for _, n in ipairs(list) do n.w = 1 end
    local function group(from, to, dir)
      if from == to then return list[from] end
      return { dir = dir, w = 1, kids = { unpack(list, from, to) } }
    end
    if kind == "side" then
      W.root = group(1, #list, "cols")
    elseif kind == "stack" then
      W.root = group(1, #list, "rows")
    elseif kind == "main" then
      list[1].w = 1.5
      W.root = { dir = "cols", w = 1, kids = { list[1], group(2, #list, "rows") } }
    else
      local columns = math.ceil(math.sqrt(#list))
      local kids, from = {}, 1
      for c = 1, columns do
        local to = from + math.floor(#list / columns) - 1 + (c <= #list % columns and 1 or 0)
        kids[c] = group(from, to, "rows")
        from = to + 1
      end
      W.root = { dir = "cols", w = 1, kids = kids }
    end
    apply()
  end

  function W.above(id)
    if W.zoomed then return end
    local node, parent, i = W.leaf(id)
    while parent do
      if parent.dir == "rows" and i > 1 then return parent, i end
      node = parent
      local _
      _, parent, i = locate(W.root, function(n) return n == node end)
    end
  end

  -- Grow the window with the keyboard by `units` along "cols" or "rows".
  function W.grow(dir, units)
    local child, parent, i = W.leaf(W.here())
    while parent do
      if parent.dir == dir and #parent.kids > 1 then
        local j = i < #parent.kids and i + 1 or i - 1
        return W.resize(parent, i, j, units, true)
      end
      child = parent
      _, parent, i = locate(W.root, function(n) return n == child end)
    end
  end

  local function terminals()
    local ok, mux = pcall(require, "term.mux")
    return ok and type(mux) == "table" and mux.is_active and mux.is_active() and mux or nil
  end

  local function panel_name(pid)
    local p = bone.ui.panel.get(pid)
    local title = p and p:info().title
    if title then return title end
    local mux = terminals()
    return mux and mux.title and mux.title(pid) or pid
  end

  -- What a window shows: its session's title, whether it runs, and whether
  -- a turn ended there unseen.
  function W.label(id)
    local w = wins[id]
    if not w then return end
    if w.panel then return { name = panel_name(w.panel) } end
    local s = w.chat and bone.chat.session({ session = tostring(w.chat) })
    local sid = s and s.session_id
    return { name = sid and (s.title or "[untitled]") or "new chat", running = s and s.running,
      unread = sid and unread[sid] or false }
  end

  -- ---- closing with programs running, and undo -----------------------------

  local function ask(ids, at, what, close)
    local mux, names = terminals(), {}
    for _, id in ipairs(ids) do
      local panel = wins[id].panel
      for _, name in ipairs(panel and mux and mux.programs and mux.programs(panel) or {}) do names[#names + 1] = name end
    end
    if #names == 0 then return close() end
    local it = #names == 1 and "it" or "them"
    W.menu(at, {
      { group = 1, key = "y", label = "Stop " .. it .. " and close " .. what, run = close },
      { group = 1, key = "n", label = "Keep " .. it, run = function() end },
    }, table.concat(names, ", ") .. (#names == 1 and " is" or " are") .. " still running")
  end

  function W.ask_close(id, at)
    id = id or W.here()
    ask({ id }, at, "the tab", function() W.close(id) end)
  end

  function W.only(at)
    local others = {}
    for id in pairs(wins) do if id ~= W.here() then others[#others + 1] = id end end
    ask(others, at, "every other tab", only)
  end

  function W.reopen()
    if not W.root then return end
    local entry = table.remove(closed)
    if not entry then return bone.notify("windows: no closed chat to bring back") end
    local gone, order = {}, {}
    for id, g in pairs(entry.gone) do
      local alive = bone.chat.session({ session = tostring(g.chat) })
      if (alive or g.sid) and not W.win_of(g.chat, "chat") then
        gone[id] = { sid = g.sid, chat = alive and g.chat or nil }
        order[#order + 1] = id
      end
    end
    if #order == 0 then return W.reopen() end
    table.sort(order)
    local first
    local function rebuild(node)
      if node.tabs then
        local ids, win = {}, nil
        for _, old in ipairs(node.tabs) do
          local g, id = gone[old], wins[old] and old
          if g then
            id = new_win(g.sid, nil, g.chat)
            first = first or id
          end
          ids[#ids + 1] = id or nil
          if old == node.win then win = id or nil end
        end
        return #ids > 0 and { win = win or ids[1], tabs = ids, pane = node.pane, w = node.w } or nil
      end
      local kids = {}
      for _, k in ipairs(node.kids) do kids[#kids + 1] = rebuild(k) end
      if #kids <= 1 then
        if kids[1] then kids[1].w = node.w end
        return kids[1]
      end
      return { dir = node.dir, w = node.w, kids = kids }
    end
    if shape(W.root) == entry.after then
      sync()
      W.zoomed = false
      W.root = rebuild(entry.tree)
      return focus(first)
    end
    for _, id in ipairs(order) do
      local was = locate(entry.tree, function(n) return n.tabs and index(n.tabs, id) end)
      local pane = locate(W.root, function(n) return n.pane == was.pane end)
      focus(split(pane and "tab" or "cols", gone[id].sid, pane and pane.win or W.here(), nil, gone[id].chat))
    end
  end

  -- ---- startup and following the chat on screen ----------------------------

  local function restore(t, reloading)
    local active
    local function window(n)
      local id
      if n.panel then
        -- A terminal the reloaded configuration opened again; one that did
        -- not come back takes its window with it.
        if not bone.ui.panel.get(n.panel) then return nil end
        id = new_win(nil, n.panel)
      else
        -- Buffer numbers survive a Lua reload, including chats with no session
        -- yet. They are process-local, so never trust them on a fresh start.
        local existing = reloading and n.chat ~= nil and bone.chat.session({ session = tostring(n.chat) })
        id = new_win(n.sid, nil, existing and existing.chat or n.focus and bone.chat.session().chat or nil)
        if n.focus then W.chatwin = id end
      end
      if n.active then active = id end
      if n.zoom then W.zoomed = id end
      return id
    end
    local function walk(n)
      if n.kids then
        local kids = {}
        for _, k in ipairs(n.kids) do kids[#kids + 1] = walk(k) end
        -- A split left with one pane (its terminal did not come back)
        -- gives way to it.
        if #kids == 0 then return nil end
        if #kids == 1 then kids[1].w = n.w or 1 return kids[1] end
        return { dir = n.dir, w = n.w or 1, kids = kids }
      end
      local ids, win = {}, nil
      for i, k in ipairs(n.stack or { n }) do
        local id = window(k)
        ids[#ids + 1] = id
        if i == n.sel then win = id end
      end
      return #ids > 0 and new_pane(ids, win, n.w) or nil
    end
    W.root = walk(t) or new_pane({ new_win(current_sid(), nil, bone.chat.session().chat) })
    W.chatwin = W.chatwin or some_chat()
    W.active = active or W.chatwin or first_win(W.root)
    W.leaf(W.active).win = W.active
    -- Show the focused window's session unless a chat was already chosen.
    local want, s = W.chatwin and wins[W.chatwin].sid, bone.chat.session()
    if not reloading and want and s and s.new and s.items == 0 then
      changing(function() bone.api.open_session(want) end)
    end
    sync()
  end

  local function docked()
    local mux, out = terminals(), {}
    for _, p in ipairs(mux and mux.title and bone.ui.panel.list() or {}) do
      if mux.title(p.id) and not p.title then out[#out + 1] = { panel = p.id, active = p.id == bone.ui.panel.focused() or nil } end
    end
    return out
  end

  -- One tree from what was saved. Up to 1.12 a tab was a whole layout: the one
  -- shown stays, and the windows of the others (and `extra` ones) become tabs of
  -- its focused pane.
  local function one_tree(saved, extra)
    local trees = type(saved.tabs) == "table" and #saved.tabs > 0 and saved.tabs
      or { type(saved.tree) == "table" and saved.tree or { sid = current_sid(), chat = bone.chat.session().chat, focus = true } }
    local at = math.max(1, math.min(#trees, tonumber(saved.tab) or 1))
    local root = trees[at]
    if #trees == 1 and #extra == 0 then return root end
    local function pane_with(flag)
      return (locate(root, function(n)
        if n.kids then return false end
        for _, leaf in ipairs(n.stack or { n }) do if not flag or leaf[flag] then return true end end
      end))
    end
    local pane = pane_with("active") or pane_with("focus") or pane_with()
    local stack, sel = {}, nil
    local function add(n, flags)
      for _, k in ipairs(n.stack or n.kids or {}) do add(k, flags) end
      if n.stack or n.kids then return end
      stack[#stack + 1] = { sid = n.sid, chat = n.chat, panel = n.panel, w = 1, focus = flags and n.focus,
        zoom = flags and n.zoom, active = flags and n.active }
    end
    for i, t in ipairs(trees) do
      if i == at then sel = #stack + (pane.sel or 1) end
      add(i == at and pane or t, i == at)
    end
    for _, n in ipairs(extra) do
      add(n, true)
      if n.active then sel = #stack end
    end
    for _, key in ipairs({ "sid", "chat", "panel", "focus", "zoom", "active" }) do pane[key] = nil end
    pane.stack, pane.sel = stack, sel
    return root
  end

  local function start(ev)
    if started then return end
    started = true
    -- A reload validates ready handlers before accepting the new Lua state.
    -- Defer activation so a rejected candidate cannot create/switch chats.
    bone.defer(0, function()
      if fe.start then fe.start() end
      -- After a Lua reload, the layout handed over in memory (terminals
      -- included); else the one saved on disk.
      local handed = type(carried) == "table" and carried or nil
      carried = nil
      restore(one_tree(handed or st, handed and {} or docked()), handed ~= nil or ev and ev.reload)
      apply()
    end)
  end

  -- Another way of changing the chat (ctrl+o, a click on a sub-agent, ctrl+n)
  -- changes what the focused window shows, or focuses the window that has it.
  bone.on("chat/shown", function(ev)
    unread[ev.session_id or ""] = nil
    if switching or not W.root then return end
    local id = W.win_of(ev.chat, "chat") or W.chatwin
    if not id then return split("tab", ev.session_id, nil, nil, ev.chat) end
    wins[id].sid, wins[id].chat = ev.session_id, ev.chat
    if id ~= W.here() then W.last = W.here() end
    W.active, W.chatwin = id, id
    bring(id)
    changing(function()
      if W.panel_win(bone.ui.panel.focused()) then bone.ui.panel.focus(nil) end
    end)
    -- A chat change can be triggered by /new while the old pane's native
    -- editor still owns egui's keyboard. The new pane is the active chat,
    -- so explicitly return focus to its prompt in the desktop UI. Only a
    -- chat's editor gives it up: the sidebar's search, arrowing through
    -- chats, keeps the keys.
    local held = bone.gui and bone.gui.focused and bone.gui.focused()
    if bone.gui and bone.gui.focus
      and (not held or held:match("^composer%-input") or held:match("^prompt:")) then
      bone.gui.focus(nil)
    end
    apply()
  end)

  -- Shared panel focus changes (including terminal escape/toggle) select panes.
  bone.on("focus/changed", function(ev)
    if switching or not W.root or ev.popup then return end
    local id = W.panel_win(ev.panel)
    if ev.panel and not id then return end
    id = id or W.chatwin
    if not id then return split("tab", current_sid(), nil, nil, bone.chat.session().chat) end
    focus(id)
  end)

  -- A new chat gets its session id with its first turn.
  bone.on("turn/started", function(ev)
    if W.chatwin and wins[W.chatwin] and ev.session_id == current_sid() then
      wins[W.chatwin].sid = ev.session_id
      W.save()
    end
  end)

  bone.on("turn/finished", function(ev)
    if ev.session_id ~= current_sid() or W.chatwin and W.root and not W.visible(W.chatwin) then unread[ev.session_id] = true end
  end)

  -- A chat in a window you are not in asks you something (any bone.ask: a
  -- question, an approval): focus its window, so it is asked where you
  -- look. Not while the chat you are in waits on you itself; the other
  -- window is focused once that is answered.
  local asks = {} -- { ask_id, sid }, oldest first
  local function waiting(sid)
    for _, a in ipairs(asks) do
      if a.sid == sid then return true end
    end
    return false
  end
  -- Focus the window showing session `sid`. False when no window shows it.
  local function show_chat(sid)
    local id = sid and W.win_of(sid)
    if switching or not W.root or not id then return false end
    if id ~= W.here() then focus(id) end
    return true
  end
  bone.on("ask/requested", function(ev)
    if ev.ask_id == nil then return end
    for _, a in ipairs(asks) do
      if a.ask_id == ev.ask_id then return end
    end
    asks[#asks + 1] = { ask_id = ev.ask_id, sid = ev.session_id }
    local here = current_sid()
    if here ~= nil and here ~= ev.session_id and waiting(here) then return end
    show_chat(ev.session_id)
  end)
  bone.on("ask/resolved", function(ev)
    local sid
    for i = #asks, 1, -1 do
      if asks[i].ask_id == ev.ask_id then sid = table.remove(asks, i).sid end
    end
    -- Yours is answered: on to the next window that waits.
    if sid == nil or sid ~= current_sid() or waiting(sid) then return end
    for _, a in ipairs(asks) do
      if show_chat(a.sid) then return end
    end
  end)

  bone.on("session/deleted", function(ev)
    if not W.root then return end
    local id = W.win_of(ev.session_id)
    if id then W.close(id) end
    drop_closed(ev.session_id)
  end)

  bone.on("panel/closed", function(ev)
    if not W.root then return end
    local id = W.panel_win(ev.id)
    if id then W.close(id) end
  end)

  -- Optionally watch each sub-agent in a window under its owner's.
  bone.on("session/created", function(ev)
    local o = ev.owner
    if W.root and o and bone.settings.get("windows.subagents") then
      split("rows", ev.session_id, W.win_of(o.session_id) or W.chatwin)
    end
  end)

  -- Broadcast: a message sent in the focused window also goes to every other
  -- chat on screen.
  bone.on("submit", function(ev)
    if not broadcast or not W.root then return end
    for id, w in pairs(wins) do
      if id ~= W.chatwin and w.sid and W.visible(id) then
        bone.request("queue/add", { session_id = w.sid, text = ev.text, mode = "next" }, function() end)
      end
    end
  end)

  bone.on("ready", start)
  bone.defer(0, start) -- loaded after startup (/plugins load windows)

  if bone.plugin.carry then bone.plugin.carry(function() return W.snapshot() end) end

  bone.plugin.on_shutdown(function()
    W.menu_close()
    W.save()
    if fe.shutdown then fe.shutdown() end
    W.root = nil -- Closing content must not recreate panes during teardown.
    for id in pairs(wins) do forget(id) end
  end)

  -- ---- keys and the command ------------------------------------------------

  local function choose(prompt, first, pick)
    local picker = bone.ui.select(first, {
      prompt = prompt,
      width = 64,
      format = function(s)
        if s.label then return s.label end
        return (s.title or "[untitled]") .. (W.win_of(s.session_id) and "  · open" or "")
      end,
      on_choice = pick,
    })
    bone.request("session/list", {}, function(list, err)
      if err then return bone.notify(tostring(err), "error") end
      local items = { unpack(first) }
      for _, s in ipairs(list or {}) do
        if not s.owner then items[#items + 1] = s end
      end
      picker:set_items(items)
    end)
  end

  local function terminal_opener()
    local mux = terminals()
    return mux and mux.open or fe.terminal and fe.terminal() or nil
  end

  function W.pick()
    if wins[W.here()].panel then return W.new_window("tab") end
    choose("Show in this tab", { { label = "+ new chat", new = true } }, function(s)
      if not s then return end
      if not s.new then return bone.api.open_session(s.session_id) end
      bone.action("new_session")
    end)
  end

  local NEW = { cols = "Open on the right", rows = "Open below", tab = "Open in a new tab" }

  function W.new_window(dir)
    if not W.can_split() then dir = "tab" end
    local first, open = { { label = "+ new chat", run = function() split(dir) end } }, terminal_opener()
    if open then
      first[2] = { label = "+ terminal", run = function()
        W.place = dir
        local ok, err = pcall(open)
        W.place = nil
        if not ok then error(err, 0) end
      end }
    end
    choose(NEW[dir], first, function(s)
      if not s then return end
      if s.run then return s.run() end
      if not show_chat(s.session_id) then split(dir, s.session_id) end
    end)
  end

  local function arrange_items()
    local function arrange(kind) return function() W.arrange(kind) end end
    local items = {
      { group = 1, key = "1", label = "Side by side", run = arrange("side") },
      { group = 1, key = "2", label = "Stacked", run = arrange("stack") },
      { group = 1, key = "3", label = "One big, the rest beside it", run = arrange("main") },
      { group = 1, key = "4", label = "Grid", run = arrange("grid") },
    }
    if W.panes() > 1 then
      items[5] = { group = 2, key = "=", label = "Make them the same size", run = function() equalize() end }
    end
    return items
  end

  local function step(dir)
    return function() focus(W.neighbor(dir)) end
  end

  local function move(dir)
    local side = ({ h = "left", j = "down", k = "up", l = "right" })[dir]
    return function()
      local to = W.neighbor(dir)
      W.move_to(W.here(), to or W.here(), not to and side or nil)
    end
  end

  local function next_in(list, by)
    focus(list[(index(list, W.here()) - 1 + by) % #list + 1])
  end

  local function next_tab(by)
    return function() next_in(W.strip(W.here()), by) end
  end

  local function cycle()
    local ids = {}
    each_pane(W.root, function(n) ids[#ids + 1] = n.win end)
    if #ids == 1 or not W.can_split() then ids = W.strip(W.here()) end
    next_in(ids, 1)
  end

  local keys = {
    v = function() W.new_window("cols") end,
    s = function() W.new_window("rows") end,
    t = function()
      local open = terminal_opener()
      if not open then return bone.notify("windows: no terminal plugin is loaded") end
      return open()
    end,
    a = function(at) W.menu(at, arrange_items()) end,
    p = W.pick,
    q = function(at) W.ask_close(nil, at) end,
    o = W.only,
    w = cycle,
    h = step("h"), j = step("j"), k = step("k"), l = step("l"),
    left = step(ARROWS.left), down = step(ARROWS.down), up = step(ARROWS.up), right = step(ARROWS.right),
    H = move("h"), J = move("j"), K = move("k"), L = move("l"),
    [">"] = function() W.grow("cols", fe.step) end,
    ["<"] = function() W.grow("cols", -fe.step) end,
    ["+"] = function() W.grow("rows", fe.rows_step) end,
    ["-"] = function() W.grow("rows", -fe.rows_step) end,
    ["="] = function() equalize() end,
    z = W.zoom,
    r = W.rotate,
    [";"] = function() focus(W.last) end,
    c = function() W.new_window("tab") end,
    n = next_tab(1),
    N = next_tab(-1),
    x = function(at) W.ask_close(nil, at) end,
    u = W.reopen,
    m = function() W.move_to(W.here(), W.here(), "right") end,
    b = function()
      broadcast = not broadcast
      bone.notify(broadcast and "windows: sending to every chat on screen" or "windows: sending to this chat only")
    end,
  }
  W.keys = keys
  local DESC = {
    t = "open a terminal", v = "split right", s = "split down", a = "arrange the panes", p = "pick the chat this tab shows",
    q = "close the tab", x = "close the tab", o = "close every other tab", w = "focus the next pane",
    [";"] = "focus the tab you were in before",
    h = "focus left", j = "focus down", k = "focus up", l = "focus right",
    left = "focus left", down = "focus down", up = "focus up", right = "focus right",
    H = "move the tab left", J = "move the tab down", K = "move the tab up", L = "move the tab right",
    ["<"] = "narrower (repeat without the prefix)", [">"] = "wider (repeat without the prefix)",
    ["-"] = "shorter (repeat without the prefix)", ["+"] = "taller (repeat without the prefix)",
    ["="] = "make every pane the same size", z = "fill the window with this pane, and back",
    r = "rotate the panes", b = "send messages to every chat on screen, or not",
    c = "a new tab", n = "the next tab", N = "the tab before",
    u = "reopen the closed chat", m = "move the tab to its own pane",
  }
  for i = 1, 9 do
    keys[tostring(i)] = function() focus(W.strip(W.here())[i]) end
    DESC[tostring(i)] = "tab " .. i .. " of the pane"
  end

  local menu, waiting_prefix

  local function menu_items()
    local here, items = wins[W.here()], {}
    local splits, many = W.can_split(), W.count() > 1
    for _, r in ipairs({
      { 1, "c", "New tab…" },
      { 1, "t", "New terminal", terminal_opener() ~= nil },
      { 1, "v", "Split right…", splits },
      { 1, "s", "Split down…", splits },
      { 2, "p", "Show another chat in this tab…", not here.panel },
      { 2, "m", "Move this tab to its own pane", splits and #W.leaf(here.id).tabs > 1 },
      { 2, "z", W.zoomed and "Show every pane" or "Fill the window with this pane", splits and W.panes() > 1 },
      { 2, "a", "Arrange panes…", splits },
      { 3, "u", "Reopen the closed chat", W.can_reopen() },
      { 3, "q", "Close “" .. bone.text.truncate(W.label(here.id).name, 22) .. "”", many or here.panel ~= nil },
    }) do
      if r[4] ~= false then
        items[#items + 1] = { group = r[1], key = r[2], label = r[3], hint = PREFIX .. " " .. r[2], run = keys[r[2]] }
      end
    end
    return items
  end

  function W.menu(at, items, question)
    if not W.root then return end
    menu = { at = at, items = items or menu_items(), sel = 1, question = question,
      note = not items and W.can_split() and W.panes() > 1 and "ctrl+alt+arrows switch pane" or nil }
    fe.show_menu(menu)
  end

  function W.menu_close()
    if not menu then return end
    menu = nil
    fe.hide_menu()
  end

  function W.menu_pick(i)
    local item = menu and menu.items[i]
    if not item then return end
    local at = menu.at
    W.menu_close()
    item.run(at)
  end

  function W.menu_key(name)
    if not menu then return false end
    if name == "up" or name == "down" then
      menu.sel = (menu.sel - 1 + (name == "down" and 1 or -1)) % #menu.items + 1
      fe.show_menu(menu)
    elseif name == "enter" then
      W.menu_pick(menu.sel)
    elseif name == "esc" or name == "ctrl+c" or name == PREFIX then
      W.menu_close()
    else
      for i, item in ipairs(menu.items) do
        if item.key == name then W.menu_pick(i) return true end
      end
      if keys[name] then
        W.menu_close()
        keys[name]()
      end
    end
    return true
  end

  bone.on("key", function(ev)
    waiting_prefix = nil
    if ev.key ~= PREFIX or ev.context == "popup" or menu or not W.root then return end
    local mine = {}
    waiting_prefix = mine
    bone.defer(250, function()
      if waiting_prefix ~= mine then return end
      waiting_prefix = nil
      changing(function()
        if ev.context == "main" or ev.context == "panel" then bone.keymap.clear() else bone.keymap.focus(ev.context) end
      end)
      W.menu()
    end)
  end)

  local SUB = {
    vsplit = function() split("cols") end, split = function() split("rows") end, term = keys.t,
    menu = function() W.menu() end, pick = W.pick, close = keys.q, only = W.only,
    next = cycle, equal = keys["="], zoom = W.zoom, rotate = W.rotate, broadcast = keys.b,
    tab = function() split("tab") end, tabnext = keys.n, tabprev = keys.N, tabclose = keys.x,
    undo = keys.u, pane = keys.m,
  }
  for kind in pairs(W.layouts) do SUB[kind] = function() W.arrange(kind) end end
  W.sub = SUB

  -- Map the keys (after a frontend added its own to W.keys and W.sub). Also
  -- while a panel has the keyboard.
  function W.bind()
    local function map(key)
      local f = function() if W.root then keys[key]() end end
      bone.keymap.set(PREFIX .. " " .. key, f, { desc = DESC[key] })
      bone.keymap.set(PREFIX .. " " .. key, f, { context = "panel" })
    end
    -- After a resize, < > + - keep resizing for a second without the prefix.
    bone.keymap.context("wm_resize", { fallback = { "main" } })
    for _, key in ipairs({ "<", ">", "+", "-" }) do
      local f = keys[key]
      keys[key] = function()
        f()
        local at = bone.now()
        resizing = at
        bone.keymap.focus("wm_resize")
        bone.defer(1000, function() if resizing == at then bone.keymap.clear() end end)
      end
      bone.keymap.set(key, keys[key], { context = "wm_resize" })
    end
    for key in pairs(keys) do map(key) end
    for name in pairs(ARROWS) do
      local f = function() if W.root then keys[name]() end end
      bone.keymap.set("ctrl+alt+" .. name, f, { desc = DESC[name] })
      bone.keymap.set("ctrl+alt+" .. name, f, { context = "panel" })
    end

    local names, letters = {}, {}
    for name in pairs(SUB) do names[#names + 1] = name end
    table.sort(names)
    for _, k in ipairs({ "t", "v", "s", "p", "q", "o", "w", ";", "h j k l", "H J K L", "< > + -", "=", "z", "r", "b", "c", "n N", "1-9", "x", "u", "m", "a" }) do
      if keys[k] or k:find(" ") then letters[#letters + 1] = k end
    end
    bone.cmd.create("win", function(c)
      local f = SUB[(c.args or ""):match("^%s*(%S*)")]
      if not f then
        return bone.notify("/win " .. table.concat(names, "|") .. "  (keys: " .. PREFIX .. " then "
          .. table.concat(letters, " ") .. ")")
      end
      if W.root then f() end
    end, { desc = "Panes and tabs of chats and terminals: split, move, close, focus" })
  end

  return W
end

return M
