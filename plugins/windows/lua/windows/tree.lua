-- Tiled windows without a screen: the tree of windows, what each one shows,
-- focus, and what changes them. A frontend draws the tree (tui.lua as layout
-- leaves, gui.lua as nodes) and is passed in as `fe`:
--
--   fe.state         bone.plugin.state(), where the tree is saved
--   fe.apply()       the tree changed: draw it again
--   fe.rects()       { [id] = { x, y, width, height } } from the last frame
--   fe.min           the least a resize leaves a window, in rects() units
--   fe.step, fe.rows_step   a keyboard resize, across and down
--   fe.on_new(id), fe.on_forget(id, win)   mount / release frontend content
--
-- A window holds a chat buffer or a shared panel (terminal, browser, …).
-- active is the pane with the keyboard; chatwin is the last visible chat.
-- Tree nodes: { win = id, w } or { dir = "cols" | "rows", w, kids }.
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
  -- Tabs: each a whole layout. The shown tab lives in W (root, wins, chatwin,
  -- active, zoomed, last); the others keep theirs in their own table.
  local tabs, cur = { {} }, 1
  W.tabs = tabs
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

  function W.leaf(id)
    return locate(W.root, function(n) return n.win == id end)
  end

  local function each_win(node, f)
    if node.win then return f(node.win) end
    for _, k in ipairs(node.kids) do each_win(k, f) end
  end
  W.each_win = each_win

  local function first_win(node)
    local n = locate(node, function(n) return n.win end)
    return n and n.win
  end

  -- Terminals are not saved: their programs end with bone. A Lua reload
  -- hands them over in memory instead (with_panels), as the term plugin
  -- hands over its programs, and marks the window with the keyboard.
  local function encode(node, with_panels)
    if node.win then
      local win = wins[node.win]
      local active = with_panels and node.win == W.active or nil
      if win.panel then
        if not with_panels then return nil end
        return { panel = win.panel, w = node.w, active = active, zoom = node.win == W.zoomed or nil }
      end
      local chat = bone.chat.session({ session = tostring(win.chat) })
      return { sid = chat and chat.session_id or win.sid, chat = win.chat, w = node.w,
        focus = node.win == W.chatwin or nil, zoom = node.win == W.zoomed or nil, active = active }
    end
    local kids = {}
    for _, k in ipairs(node.kids) do kids[#kids + 1] = encode(k, with_panels) end
    if #kids <= 1 then
      if kids[1] then kids[1].w = node.w end
      return kids[1]
    end
    return { dir = node.dir, w = node.w, kids = kids }
  end

  local stash, load -- below: a tab's layout in and out of W

  function W.save()
    if not W.root then return end
    sync()
    if #tabs == 1 then
      st.tree, st.tabs, st.tab = W.count() > 1 and encode(W.root) or nil, nil, nil
      return
    end
    -- Every tab, each encoded while it is the one in W.
    local out, at = {}, nil
    local here = cur
    for i = 1, #tabs do
      if i ~= here then stash(tabs[here]) load(tabs[i]) end
      local e = encode(W.root)
      if e then out[#out + 1] = e if i == here then at = #out end end
      if i ~= here then stash(tabs[i]) load(tabs[here]) end
    end
    st.tree, st.tabs, st.tab = nil, out, at or 1
  end

  -- Every tab, for a Lua reload (bone.plugin.carry): terminal windows too.
  -- Before it started, what it was handed itself.
  function W.snapshot()
    if not W.root then return carried end
    sync()
    local out, at = {}, nil
    local here = cur
    for i = 1, #tabs do
      if i ~= here then stash(tabs[here]) load(tabs[i]) end
      local e = encode(W.root, true)
      if e then out[#out + 1] = e if i == here then at = #out end end
      if i ~= here then stash(tabs[i]) load(tabs[here]) end
    end
    return { tabs = out, tab = at or 1 }
  end

  local function apply()
    if not W.root then return end
    for id, w in pairs(wins) do
      local hidden = W.zoomed and W.zoomed ~= id or false
      if w.panel and bone.ui.panel.get(w.panel) and (w.hidden or false) ~= hidden then
        w.hidden = hidden
        bone.ui.panel.update(w.panel, { hidden = hidden })
      end
    end
    fe.apply()
    W.save()
  end
  W.apply = apply

  -- Take the shown layout out of W into tab `t`, and put tab `t`'s in.
  stash = function(t)
    t.root, t.chatwin, t.active, t.zoomed, t.last = W.root, W.chatwin, W.active, W.zoomed, W.last
    t.wins = {}
    for id, w in pairs(wins) do t.wins[id] = w end
    for id in pairs(t.wins) do wins[id] = nil end
  end
  load = function(t)
    W.root, W.chatwin, W.active, W.zoomed, W.last = t.root, t.chatwin, t.active, t.zoomed or false, t.last
    for id, w in pairs(t.wins or {}) do wins[id] = w end
    t.root, t.wins, t.chatwin, t.active, t.zoomed, t.last = nil, nil, nil, nil, nil, nil
  end

  -- ---- geometry ------------------------------------------------------------

  local function union(node, r)
    local x0, y0, x1, y1
    each_win(node, function(id)
      local o = r[id]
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
    wins[id] = { id = id, sid = sid, panel = panel, chat = chat or not panel and bone.chat.open(sid) or nil }
    if fe.on_new then fe.on_new(id) end
    return id
  end

  -- A forgotten terminal window's program stops (its panel closes).
  local function forget(id)
    local w = wins[id]
    wins[id] = nil
    if W.chatwin == id then W.chatwin = nil end
    if fe.on_forget then fe.on_forget(id, w) end
    if w.panel then bone.ui.panel.close(w.panel) end
  end

  function W.focus(id)
    local w = wins[id]
    if not w then return end
    sync()
    if id ~= W.here() then W.last = W.here() end
    W.active = id
    if W.zoomed and W.zoomed ~= id then W.zoomed = false end
    changing(function()
      if w.panel then
        local p = bone.ui.panel.get(w.panel)
        if p and p:info().hidden then bone.ui.panel.update(w.panel, { hidden = false }) end
        w.hidden = false
        bone.ui.panel.focus(w.panel)
      else
        W.chatwin = id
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

  -- Split window `at` (default: the one with the keyboard, and then the new
  -- window takes focus) along `dir` with a new one showing `sid` (nil: a new
  -- chat), or a shared panel. `chat` reuses an already-open chat buffer. A
  -- `dir` of "tab" opens it in a new tab.
  function W.split(dir, sid, at, panel, chat)
    sync()
    if sid and W.win_of(sid) then return at or focus(W.win_of(sid)) end
    if dir == "tab" then return W.tab_new(sid, panel, chat) end
    W.zoomed = false
    local new = { win = new_win(sid, panel, chat), w = 1 }
    graft(new, at or W.here(), dir == "cols" and "right" or "down")
    if not at then return focus(new.win) end
    apply()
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
    local out = { win = node.win, dir = node.dir, w = node.w }
    if node.kids then
      out.kids = {}
      for i, k in ipairs(node.kids) do out.kids[i] = clone(k) end
    end
    return out
  end

  local function shape(node)
    if node.win then return tostring(node.win) end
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
    local entry = { tab = tabs[cur], index = cur, tree = clone(W.root), gone = gone }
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

  function W.close(id)
    id = id or W.here()
    if not wins[id] then return end
    local _, parent, i = W.leaf(id)
    -- The last window of a tab closes the tab (when there is another).
    if not parent and #tabs > 1 then return W.tab_close() end
    if not parent and not wins[id].panel then return end
    sync()
    local was = id == W.here()
    local undo = remember({ id })
    if W.zoomed == id then W.zoomed = false end
    if parent then
      lift(parent, i)
    else
      W.root = { win = new_win(current_sid(), nil, bone.chat.session().chat), w = 1 }
    end
    if undo then undo.after = shape(W.root) end
    changing(function() forget(id) end)
    if was then focus(W.chatwin or first_win(W.root)) else apply() end
  end

  function W.only()
    sync()
    local keep, others = W.here(), {}
    for id in pairs(wins) do if id ~= keep then others[#others + 1] = id end end
    local undo = remember(others)
    changing(function() for _, id in ipairs(others) do forget(id) end end)
    W.root, W.zoomed = { win = keep, w = 1 }, false
    if undo then undo.after = shape(W.root) end
    apply()
  end

  -- Swap two windows; the focused id stays, so focus follows that chat.
  function W.exchange(a, b)
    if not a or not b or a == b then return end
    local na, nb = W.leaf(a), W.leaf(b)
    if not na or not nb then return end
    na.win, nb.win = nb.win, na.win
    apply()
  end

  -- Move `id` onto `target`: no side swaps them, a side splits `target` in half.
  function W.move_to(id, target, side)
    if not side then return W.exchange(id, target) end
    if id == target or not wins[id] or not wins[target] then return end
    local _, parent, i = W.leaf(id)
    if not parent then return end
    local node = lift(parent, i)
    graft(node, target, side)
    apply()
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

  -- Every window moves one place along; focus stays with its chat.
  function W.rotate()
    local nodes = {}
    locate(W.root, function(n) nodes[#nodes + 1] = n.win and n or nil end)
    local first = nodes[1].win
    for i = 1, #nodes - 1 do nodes[i].win = nodes[i + 1].win end
    nodes[#nodes].win = first
    apply()
  end

  W.layouts = { side = 2, stack = 2, main = 3, grid = 4 }

  function W.arrange(kind)
    local least = W.layouts[kind]
    if not W.root or not least then return end
    sync()
    W.zoomed = false
    local ids, here = {}, W.here()
    each_win(W.root, function(id) ids[#ids + 1] = id end)
    if kind == "main" then
      for i, id in ipairs(ids) do
        if id == here then table.insert(ids, 1, table.remove(ids, i)) break end
      end
    end
    while #ids < least do ids[#ids + 1] = new_win() end
    local function group(from, to, dir)
      local kids = {}
      for i = from, to do kids[#kids + 1] = { win = ids[i], w = 1 } end
      return #kids == 1 and kids[1] or { dir = dir, w = 1, kids = kids }
    end
    if kind == "side" then
      W.root = group(1, #ids, "cols")
    elseif kind == "stack" then
      W.root = group(1, #ids, "rows")
    elseif kind == "main" then
      W.root = { dir = "cols", w = 1, kids = { { win = ids[1], w = 1.5 }, group(2, #ids, "rows") } }
    else
      local columns = math.ceil(math.sqrt(#ids))
      local kids, from = {}, 1
      for c = 1, columns do
        local to = from + math.floor(#ids / columns) - 1 + (c <= #ids % columns and 1 or 0)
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

  -- ---- tabs ----------------------------------------------------------------

  function W.tab_index() return cur end

  function W.named_by_tab() return #tabs > 1 and W.count() == 1 end

  -- Hide the shown tab's panels (a terminal in a tab not shown is out of sight).
  local function hide_panels()
    changing(function()
      for _, w in pairs(wins) do
        if w.panel and bone.ui.panel.get(w.panel) and not w.hidden then
          w.hidden = true
          pcall(bone.ui.panel.update, w.panel, { hidden = true })
        end
      end
      if W.panel_win(bone.ui.panel.focused()) then bone.ui.panel.focus(nil) end
    end)
  end

  -- focus() first copies the chat on screen into W.chatwin's window: that is
  -- still the tab left behind's chat, so the tab's own mark waits until after.
  local function show_tab(i)
    local cw = W.chatwin
    local id = W.active and wins[W.active] and W.active or cw or first_win(W.root)
    W.active, W.chatwin = nil, nil
    if id then focus(id) else apply() end
    if not W.chatwin then W.chatwin = cw end
  end

  --- Show tab `i`.
  function W.tab_go(i, shown)
    if not W.root or not tabs[i] or i == cur then return end
    if not shown then sync() end
    hide_panels()
    stash(tabs[cur])
    cur = i
    load(tabs[cur])
    show_tab(i)
  end

  --- A new tab after the shown one, with session `sid` (nil: a new chat) or
  --- shared panel `panel`.
  function W.tab_new(sid, panel, chat)
    if not W.root then return end
    sync()
    hide_panels()
    stash(tabs[cur])
    table.insert(tabs, cur + 1, {})
    cur = cur + 1
    W.zoomed, W.last = false, nil
    local id = new_win(sid, panel, chat)
    W.root = { win = id, w = 1 }
    W.chatwin, W.active = nil, nil -- see show_tab
    focus(id)
  end

  --- Close the shown tab and every window in it (its terminals stop).
  function W.tab_close()
    if not W.root or #tabs < 2 then return end
    sync()
    local gone = {}
    for id in pairs(wins) do gone[#gone + 1] = id end
    remember(gone)
    W.root = nil -- closing content must not rebuild this tab
    changing(function() for _, id in ipairs(gone) do forget(id) end end)
    table.remove(tabs, cur)
    if cur > #tabs then cur = #tabs end
    load(tabs[cur])
    show_tab(cur)
  end

  function W.tab_next(by)
    if #tabs > 1 then W.tab_go((cur - 1 + (by or 1)) % #tabs + 1) end
  end

  --- The tab holding window-field `key` == `value` when it is not the shown
  --- one: its index and the window's id.
  local function elsewhere(key, value)
    if value == nil then return end
    for i, t in ipairs(tabs) do
      if i ~= cur then
        for id, w in pairs(t.wins or {}) do
          if w[key] == value then return i, id end
        end
      end
    end
  end

  --- Show the tab holding panel `pid` (when another one does); its window's id.
  function W.reveal_panel(pid)
    local i, id = elsewhere("panel", pid)
    if not i then return nil end
    W.tab_go(i)
    return id
  end

  -- Take window `id` out of a tab that is not shown (its panel closed, its
  -- session went). A tab left empty goes.
  local function prune_tab(i, id)
    local t = tabs[i]
    local function prune(node)
      if node.win then return node.win ~= id and node or nil end
      local kids = {}
      for _, k in ipairs(node.kids) do
        local kept = prune(k)
        if kept then kids[#kids + 1] = kept end
      end
      if #kids == 0 then return nil end
      if #kids == 1 then kids[1].w = node.w return kids[1] end
      node.kids = kids
      return node
    end
    local w = t.wins[id]
    t.wins[id] = nil
    t.root = t.root and prune(t.root)
    if w and fe.on_forget then fe.on_forget(id, w) end
    if not t.root then
      table.remove(tabs, i)
      if cur > i then cur = cur - 1 end
    else
      for _, f in ipairs({ "chatwin", "active", "last" }) do
        if t[f] == id then t[f] = nil end
      end
      if t.zoomed == id then t.zoomed = false end
      if not t.chatwin then
        local chat = locate(t.root, function(n) return n.win and t.wins[n.win] and not t.wins[n.win].panel end)
        t.chatwin = chat and chat.win
      end
    end
    apply()
  end

  --- What tab `i` shows: its focused window's name, and how many windows.
  function W.tab_label(i)
    local t = tabs[i]
    if not t then return nil end
    local function count(node) local n = 0 each_win(node, function() n = n + 1 end) return n end
    if i == cur then
      local l = W.label(W.here()) or { name = "" }
      return { name = l.name, count = W.root and count(W.root) or 0, running = l.running, here = true }
    end
    local id = t.active or t.chatwin or (t.root and first_win(t.root))
    local w = id and t.wins and t.wins[id]
    local name, running = "", false
    if w and w.panel then
      name = panel_name(w.panel)
    elseif w then
      local sess = w.chat and bone.chat.session({ session = tostring(w.chat) })
      name = sess and sess.session_id and (sess.title or "[untitled]") or "new chat"
      running = sess and sess.running
    end
    -- A turn that ended unseen in any of its windows.
    local unread_any = false
    for _, ww in pairs(t.wins or {}) do
      if ww.sid and unread[ww.sid] then unread_any = true end
    end
    return { name = name, count = t.root and count(t.root) or 0, running = running, unread = unread_any }
  end

  function W.to_tab(id, i)
    id, i = id or W.here(), i or #tabs + 1
    local w = wins[id]
    if not W.root or not w or i == cur or i < 1 or i > #tabs + 1 then return end
    local _, parent, at = W.leaf(id)
    if not parent and i > #tabs then return end
    sync()
    W.zoomed = false
    if parent then lift(parent, at) else W.root = nil end
    wins[id] = nil
    if W.last == id then W.last = nil end
    if W.active == id then W.active = nil end
    if W.chatwin == id then
      local chat = locate(W.root, function(n) return n.win and not wins[n.win].panel end)
      W.chatwin = chat and chat.win
    end
    hide_panels()
    local target = tabs[i] or {}
    if parent then
      stash(tabs[cur])
      tabs[i] = target
    else
      table.remove(tabs, cur)
    end
    for j, t in ipairs(tabs) do if t == target then cur = j end end
    load(target)
    W.zoomed = false
    wins[id] = w
    local node = { win = id, w = 1 }
    if W.root then
      graft(node, W.active or W.chatwin or first_win(W.root), "right")
    else
      W.root = node
    end
    W.active = id
    show_tab(cur)
  end

  function W.reopen()
    if not W.root then return end
    local entry = table.remove(closed)
    if not entry then return bone.notify("windows: no closed chat to bring back") end
    local gone, order = {}, {}
    for id, g in pairs(entry.gone) do
      local alive = bone.chat.session({ session = tostring(g.chat) })
      if (alive or g.sid) and not W.win_of(g.chat, "chat") and not elsewhere("chat", g.chat) then
        gone[id] = { sid = g.sid, chat = alive and g.chat or nil }
        order[#order + 1] = id
      end
    end
    if #order == 0 then return W.reopen() end
    table.sort(order)
    local first
    local function rebuild(node)
      if node.win then
        local g = gone[node.win]
        if not g then return wins[node.win] and { win = node.win, w = node.w } or nil end
        local id = new_win(g.sid, nil, g.chat)
        first = first or id
        return { win = id, w = node.w }
      end
      local kids = {}
      for _, k in ipairs(node.kids) do kids[#kids + 1] = rebuild(k) end
      if #kids <= 1 then
        if kids[1] then kids[1].w = node.w end
        return kids[1]
      end
      return { dir = node.dir, w = node.w, kids = kids }
    end
    local at
    for i, t in ipairs(tabs) do if t == entry.tab then at = i end end
    if not at then
      sync()
      hide_panels()
      stash(tabs[cur])
      cur = math.min(entry.index, #tabs + 1)
      table.insert(tabs, cur, entry.tab)
      W.zoomed, W.last = false, nil
      W.root = rebuild(entry.tree)
      W.chatwin, W.active = nil, nil
      return focus(first)
    end
    W.tab_go(at)
    if shape(W.root) == entry.after then
      sync()
      W.zoomed = false
      W.root = rebuild(entry.tree)
      return focus(first)
    end
    for _, id in ipairs(order) do split("cols", gone[id].sid, nil, nil, gone[id].chat) end
  end

  -- ---- startup and following the chat on screen ----------------------------

  local function restore(t, reloading, shown)
    if shown == nil then shown = true end
    local active
    local function walk(n)
      if n.kids then
        local kids = {}
        for _, k in ipairs(n.kids) do kids[#kids + 1] = walk(k) end
        -- A split left with one window (its terminal did not come back)
        -- gives way to it.
        if #kids == 0 then return nil end
        if #kids == 1 then kids[1].w = n.w or 1 return kids[1] end
        return { dir = n.dir, w = n.w or 1, kids = kids }
      end
      if n.panel then
        -- A terminal the reloaded configuration opened again; one that did
        -- not come back takes its window with it.
        if not bone.ui.panel.get(n.panel) then return nil end
        local id = new_win(nil, n.panel)
        if n.active then active = id end
        if n.zoom then W.zoomed = id end
        return { win = id, w = n.w or 1 }
      end
      -- Buffer numbers survive a Lua reload, including chats with no session
      -- yet. They are process-local, so never trust them on a fresh start.
      local existing = reloading and n.chat ~= nil and bone.chat.session({ session = tostring(n.chat) })
      local chat = existing and existing.chat or (shown and n.focus and bone.chat.session().chat) or nil
      local id = new_win(n.sid, nil, chat)
      if n.focus then W.chatwin = id end
      if n.zoom then W.zoomed = id end
      if n.active then active = id end
      return { win = id, w = n.w or 1 }
    end
    W.root = walk(t) or { win = new_win(current_sid(), nil, shown and bone.chat.session().chat or nil), w = 1 }
    if not W.chatwin then
      local n = locate(W.root, function(x) return x.win and not wins[x.win].panel end)
      W.chatwin = n and n.win
    end
    W.active = active or W.chatwin or first_win(W.root)
    if not shown then return end
    -- Show the focused window's session unless a chat was already chosen.
    local want, s = W.chatwin and wins[W.chatwin].sid, bone.chat.session()
    if not reloading and want and s and s.new and s.items == 0 then
      changing(function() bone.api.open_session(want) end)
    end
    sync()
  end

  local function adopt(saved)
    local mux, focused = terminals(), bone.ui.panel.focused()
    local out = { tab = saved.tab, tabs = {} }
    for i, t in ipairs(type(saved.tabs) == "table" and saved.tabs or {}) do out.tabs[i] = t end
    if #out.tabs == 0 then
      out.tabs[1] = type(saved.tree) == "table" and saved.tree
        or { sid = current_sid(), chat = bone.chat.session().chat, focus = true }
    end
    for _, p in ipairs(mux and mux.title and bone.ui.panel.list() or {}) do
      if mux.title(p.id) and not p.title then
        out.tabs[#out.tabs + 1] = { panel = p.id }
        if p.id == focused then out.tab = #out.tabs end
      end
    end
    return out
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
      local saved, reloading = carried, true
      if type(carried) ~= "table" then saved, reloading = adopt(st), ev and ev.reload end
      carried = nil
      if #saved.tabs > 1 then
        -- Each saved tab: built in W, then put away; the saved shown one last.
        local want = math.max(1, math.min(#saved.tabs, tonumber(saved.tab) or 1))
        tabs[1] = {}
        for i = 1, #saved.tabs do
          if i > 1 then tabs[i] = {} end
        end
        for i, t in ipairs(saved.tabs) do
          if i ~= want then
            W.chatwin, W.zoomed = nil, false
            restore(t, reloading, false)
            -- A terminal in a tab not shown is out of sight.
            for _, w in pairs(wins) do
              if w.panel and not w.hidden then
                w.hidden = true
                pcall(bone.ui.panel.update, w.panel, { hidden = true })
              end
            end
            stash(tabs[i])
          end
        end
        cur = want
        W.chatwin, W.zoomed = nil, false
        restore(saved.tabs[want], reloading, true)
      else
        restore(saved.tabs[1], reloading)
      end
      apply()
    end)
  end

  -- Another way of changing the chat (ctrl+o, a click on a sub-agent, ctrl+n)
  -- changes what the focused window shows, or focuses the window that has it.
  bone.on("chat/shown", function(ev)
    unread[ev.session_id or ""] = nil
    if switching or not W.root then return end
    if not W.win_of(ev.chat, "chat") then
      local i = elsewhere("chat", ev.chat)
      if i then
        changing(function() W.tab_go(i, true) end)
      end
    end
    W.chatwin = W.win_of(ev.chat, "chat") or W.chatwin
    if not W.chatwin then return W.split(W.where(), ev.session_id, nil, nil, ev.chat) end
    wins[W.chatwin].sid, wins[W.chatwin].chat = ev.session_id, ev.chat
    W.active = W.chatwin
    if W.zoomed then W.zoomed = W.active end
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
    if ev.panel and not id then
      local i = elsewhere("panel", ev.panel)
      if not i then return end
      W.tab_go(i)
      id = W.panel_win(ev.panel)
      if not id then return end
    end
    id = id or W.chatwin
    if not id then
      local chat = bone.chat.session().chat
      local i, other = elsewhere("chat", chat)
      if not i then return W.split(W.where(), current_sid(), nil, nil, chat) end
      tabs[i].active = other
      return W.tab_go(i)
    end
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
    if ev.session_id ~= current_sid() then unread[ev.session_id] = true end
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
  -- Focus the window showing session `sid`, in another tab too. False when
  -- no window shows it.
  local function show_chat(sid)
    if switching or not W.root or sid == nil then return false end
    local id = W.win_of(sid)
    if not id then
      local i = elsewhere("sid", sid)
      if not i then return false end
      W.tab_go(i)
      id = W.win_of(sid)
      if not id then return false end
    end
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
    if id then
      W.close(id)
    else
      local i, other = elsewhere("sid", ev.session_id)
      if i then prune_tab(i, other) end
    end
    drop_closed(ev.session_id)
  end)

  bone.on("panel/closed", function(ev)
    if not W.root then return end
    local id = W.panel_win(ev.id)
    if id then return W.close(id) end
    local i, other = elsewhere("panel", ev.id)
    if i then prune_tab(i, other) end
  end)

  -- Optionally watch each sub-agent in a window under its owner's.
  bone.on("session/created", function(ev)
    local o = ev.owner
    if W.root and o and bone.settings.get("windows.subagents") then
      split("rows", ev.session_id, W.win_of(o.session_id) or W.chatwin)
    end
  end)

  -- Broadcast: a message sent in the focused window also goes to every other.
  bone.on("submit", function(ev)
    if not broadcast or not W.root then return end
    for id, w in pairs(wins) do
      if id ~= W.chatwin and w.sid then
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
    for i, t in ipairs(tabs) do
      if i ~= cur then for id, w in pairs(t.wins or {}) do wins[id] = w end end
    end
    for id in pairs(wins) do forget(id) end
  end)

  -- ---- keys and the command ------------------------------------------------

  local function choose(prompt, first, pick)
    local picker = bone.ui.select(first, {
      prompt = prompt,
      width = 64,
      format = function(s)
        if s.label then return s.label end
        local open = W.win_of(s.session_id) or elsewhere("sid", s.session_id)
        return (s.title or "[untitled]") .. (open and "  · open" or "")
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
    choose("Show in this window", { { label = "+ new chat", new = true } }, function(s)
      if not s then return end
      if not s.new then return bone.api.open_session(s.session_id) end
      bone.action("new_session")
      if W.here() ~= W.chatwin then bone.api.open_session(tostring(bone.chat.session().chat)) end
    end)
  end

  local NEW = { cols = "New window on the right", rows = "New window below", tab = "New tab" }

  function W.new_window(dir)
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
    if W.count() > 1 then
      items[5] = { group = 2, key = "=", label = "Make them the same size", run = function() equalize() end }
    end
    return items
  end

  local function step(dir)
    return function() focus(W.neighbor(dir)) end
  end

  local function move(dir)
    return function() W.exchange(W.here(), W.neighbor(dir)) end
  end

  local function cycle()
    local ids = {}
    each_win(W.root, function(id) ids[#ids + 1] = id end)
    for i, id in ipairs(ids) do
      if id == W.here() then return focus(ids[i % #ids + 1]) end
    end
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
    q = function() W.close() end,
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
    n = function() W.tab_next(1) end,
    N = function() W.tab_next(-1) end,
    x = function() W.tab_close() end,
    u = W.reopen,
    m = function() W.to_tab() end,
    b = function()
      broadcast = not broadcast
      bone.notify(broadcast and "windows: sending to every window" or "windows: sending to the focused window")
    end,
  }
  W.keys = keys
  local DESC = {
    t = "open a terminal in a new window", v = "a new window on the right", s = "a new window below", a = "arrange the windows", p = "pick what this window shows", q = "close the window",
    o = "close every other window", w = "focus the next window", [";"] = "focus the previous window",
    h = "focus left", j = "focus down", k = "focus up", l = "focus right",
    left = "focus left", down = "focus down", up = "focus up", right = "focus right",
    H = "swap with the window left", J = "swap with the window below",
    K = "swap with the window above", L = "swap with the window right",
    ["<"] = "narrower (repeat without the prefix)", [">"] = "wider (repeat without the prefix)",
    ["-"] = "shorter (repeat without the prefix)", ["+"] = "taller (repeat without the prefix)",
    ["="] = "make every window the same size", z = "zoom the window, and back",
    r = "rotate the windows", b = "send messages to every window, or not",
    c = "a new tab", n = "the next tab", N = "the tab before", x = "close the tab and its windows",
    u = "bring back the closed chat", m = "move the window to a new tab",
  }
  for i = 1, 9 do
    keys[tostring(i)] = function() W.tab_go(i) end
    DESC[tostring(i)] = "tab " .. i
  end

  local menu, waiting_prefix

  local function menu_items()
    local here, many, items = wins[W.here()] or {}, W.count() > 1, {}
    for _, r in ipairs({
      { 1, "v", "New window on the right" },
      { 1, "s", "New window below" },
      { 1, "t", "New terminal", terminal_opener() ~= nil },
      { 1, "c", "New tab" },
      { 2, "p", "Show another chat here", not here.panel },
      { 2, "z", W.zoomed and "Show every window" or "Fill the screen", many },
      { 2, "a", "Arrange windows…" },
      { 2, "m", "Move to a new tab", many },
      { 3, "u", "Bring back the closed chat", W.can_reopen() },
      { 3, "q", "Close this window", many or #tabs > 1 or here.panel ~= nil },
    }) do
      if r[4] ~= false then
        items[#items + 1] = { group = r[1], key = r[2], label = r[3], hint = PREFIX .. " " .. r[2], run = keys[r[2]] }
      end
    end
    return items
  end

  function W.menu(at, items)
    if not W.root then return end
    menu = { at = at, items = items or menu_items(), sel = 1,
      note = not items and W.count() > 1 and "ctrl+alt+arrows switch window" or nil }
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
    tab = function() W.tab_new() end, tabnext = keys.n, tabprev = keys.N, tabclose = keys.x,
    undo = keys.u, totab = keys.m,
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
    end, { desc = "Tiled chat windows: split, close, focus, zoom" })
  end

  return W
end

return M
