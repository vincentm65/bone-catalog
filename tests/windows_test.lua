-- Run from catalog root: luajit tests/windows_test.lua [plugins/windows]
local root = arg[1] or "plugins/windows"
package.path = "tests/?.lua;" .. package.path
local copy = require("deepcopy")
local buffers, current, opens = {}, 0, 0
local function reset()
  buffers, current, opens = { [0] = { chat = 0, new = true, items = 0, draft = "draft zero" } }, 0, 0
end
local function total()
  local n = 0
  for _ in pairs(buffers) do n = n + 1 end
  return n
end
local function load(saved, reloading, frontend, with_terminal, phone, carried)
  local vm = { state = copy(saved or {}), events = {}, timers = {}, commands = {}, shutdowns = {}, rects = {}, keys = {}, panels = {} }
  local window = { embedded = {}, side_by_side = phone, area = function() return { plain = true } end, column = function(ctx, opts) return { chat = opts.chat, width = ctx.width, height = ctx.height } end,
    panel = function(id, ctx)
      if vm.panels[id] and not vm.panels[id].hidden then return { panel = id, width = ctx.width, height = ctx.height } end
    end }
  function window.embed(id)
    local owner = {}
    window.embedded[id] = owner
    return function() if window.embedded[id] == owner then window.embedded[id] = nil end end
  end
  vm.window = window
  local modules = {
    ["bone.nodes.window"] = window,
    ["bone.nodes.style"] = { size = {}, radius = {}, space = { xs = 2, sm = 4, md = 8, lg = 12, xl = 16 }, alpha = function() return "#4488ff18" end, hover = function() end },
  }
  local bone = {
    settings = { get = function() end }, hl = { set = function() end, get = function() end },
    plugin = { state = function() return vm.state end, carry = function(fn) vm.carry = fn end, carried = function() return carried end, on_shutdown = function(fn) vm.shutdowns[#vm.shutdowns + 1] = fn end },
    on = function(name, fn)
      vm.events[name] = vm.events[name] or {}
      table.insert(vm.events[name], fn)
    end,
    defer = function(_, fn) vm.timers[#vm.timers + 1] = fn end,
    keymap = { set = function(key, fn, opts) vm.keys[(opts and opts.context or "main") .. ":" .. key] = fn end,
      context = function() end, focus = function(name) vm.keymap_focus = name end,
      clear = function() vm.cleared = (vm.cleared or 0) + 1 end, raw = function(fn) vm.raw = fn end },
    cmd = { create = function(name, fn) vm.commands[name] = fn end },
    ui = { layout = { "chat", "input_gap", "prompt", "statusline" }, regions = {}, panel = {
      focused = function() end, close = function() end,
    } },
    chat = {}, api = {},
    notify = function(text) vm.notice = text end,
    request = function(method, _, fn) if method == "session/list" then fn(vm.sessions or {}) end end,
    text = { width = function(s) return select(2, s:gsub("[^\128-\191]", "")) end, truncate = function(s) return s end },
    now = function() return 0 end,
    gui = { invalidate = function() end, rect = function(id) return vm.rects[id] end,
      window_info = function() return { columns = vm.columns } end,
      slots = { add = function(_, slot) vm.overlay = slot.node end, remove = function() vm.overlay = nil end },
      panel_node = function(id) return vm.panels[id] ~= nil end },
  }
  function bone.ui.select(items, opts)
    vm.picker = { items = items, opts = opts, set_items = function(self, all) self.items = all end }
    return vm.picker
  end
  function bone.ui.box(lines) return lines end
  function bone.ui.geometry() return vm.geometry or { leaves = {}, seps = {} } end
  function bone.ui.popup(spec) vm.popup = spec return "menu" end
  function bone.ui.update(_, spec) vm.popup.lines = spec.lines end
  function bone.ui.close() vm.popup = nil end
  local focused
  function bone.ui.panel.focused() return focused end
  function bone.ui.panel.focus(id)
    if id then
      local p = assert(vm.panels[id], "missing panel")
      assert(not p.hidden and p.focusable, "panel cannot take focus")
    end
    if focused == id then return end
    focused = id
    for _, fn in ipairs(vm.events["focus/changed"] or {}) do fn({ panel = id, context = id and "panel" or "main" }) end
  end
  function bone.ui.panel.get(id) return vm.panels[id] end
  function bone.ui.panel.list()
    local out = {}
    for _, p in pairs(vm.panels) do out[#out + 1] = p end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
  end
  function bone.ui.panel.open(p)
    local focus = p.focus == true
    p.focusable = p.focusable ~= false
    function p:info() return self end
    function p:show() self.hidden = false end
    function p:focus() bone.ui.panel.focus(self.id) end
    vm.panels[p.id] = p
    if focus then p:focus() end
    return p
  end
  function bone.ui.panel.update(id, spec)
    for k, v in pairs(spec) do vm.panels[id][k] = v end
    if vm.panels[id].hidden and focused == id then bone.ui.panel.focus(nil) end
  end
  function bone.ui.panel.close(id)
    if not vm.panels[id] then return false end
    vm.panels[id] = nil
    if focused == id then bone.ui.panel.focus(nil) end
    for _, fn in ipairs(vm.events["panel/closed"] or {}) do fn({ id = id }) end
    return true
  end
  local function make_terminal()
    local last
    local terminal = { passthrough = {} }
    terminal.open = function(spec, opts)
      if vm.fail_open then error("terminal failed to open") end
      local n = 1
      while vm.panels["term" .. n] do n = n + 1 end
      local id = spec and spec.id or "term" .. n
      local panel = bone.ui.panel.open({ id = id, cmd = opts and opts.cmd or "shell", hidden = false, focus = true })
      last = id
      if not spec and window.attach_panel then window.attach_panel(id) end
      return panel
    end
    terminal.toggle = function()
      local panel = vm.panels[last]
      if not panel then return terminal.open() end
      panel:show(); panel:focus()
      return panel
    end
    terminal.job = function(id)
      return vm.panels[id] and { status = function() return { cmd = vm.panels[id].cmd } end }
    end
    return terminal
  end
  vm.make_terminal, vm.modules = make_terminal, modules
  if with_terminal then
    local terminal = make_terminal()
    modules["bone.terminal"], modules["bone.ui.terminal"], vm.terminal = terminal, terminal, terminal
  end
  vm.view = function() return window.area({ width = 1000, height = 700 }) end
  function bone.chat.session(opts)
    return buffers[opts and tonumber(opts.session) or current]
  end
  function bone.chat.open(sid)
    opens = opens + 1
    if sid then
      for chat, s in pairs(buffers) do if s.session_id == sid then return chat end end
    end
    local chat = total()
    buffers[chat] = { chat = chat, session_id = sid, new = sid == nil, items = sid and 2 or 0, draft = "" }
    return chat
  end
  function bone.api.open_session(id)
    local chat = tonumber(id)
    if not chat then chat = bone.chat.open(id) end
    current = chat
    for _, fn in ipairs(vm.events["chat/shown"] or {}) do fn({chat = chat, session_id = buffers[chat].session_id}) end
  end
  vm.bone = bone
  -- The plugin's own modules (lua/), each loaded once; no terminal.
  local env, loaded = nil, {}
  env = setmetatable({ bone = bone, require = function(name)
    if modules[name] then return modules[name] end
    if loaded[name] == nil then
      local chunk = loadfile(root .. "/lua/" .. name:gsub("%.", "/") .. ".lua")
      if not chunk then error("no " .. name .. " in this test") end
      loaded[name] = setfenv(chunk, env)()
    end
    return loaded[name]
  end }, { __index = _G })
  setfenv(assert(loadfile(root .. "/" .. (frontend or "tui") .. ".lua")), env)()
  for _, fn in ipairs(vm.events.ready or {}) do fn({ reload = reloading or nil }) end
  return vm
end
local function settle(vm)
  while #vm.timers > 0 do table.remove(vm.timers, 1)() end
end
local function command(vm, args) vm.commands.win({args = args}) end
local function bars(node)
  if type(node) == "string" then return node:match("^wm_bar:") and 1 or 0 end
  local n = 0
  for _, child in ipairs(node.rows or node.cols or node) do n = n + bars(child) end
  return n
end
local function reload(vm)
  local next_vm = load(vm.state, true)
  -- Like Rust: validate the new state before retiring the old one, then
  -- run the new state's deferred callbacks only if the reload was accepted.
  for _, fn in ipairs(vm.shutdowns) do fn() end
  settle(next_vm)
  return next_vm
end

reset()
local vm = load()
settle(vm)
assert(total() == 1 and opens == 0, "initial chat zero must be reused")
command(vm, "vsplit")
buffers[current].draft = "draft one"
command(vm, "split")
buffers[current].draft = "draft two"
command(vm, "next")
assert(current == 0 and total() == 3)
command(vm, "zoom")
assert(bars(vm.bone.ui.layout) == 1, "zoom keeps the window's own line and hides the others")
local before = opens
for _ = 1, 3 do
  vm = reload(vm)
  assert(bars(vm.bone.ui.layout) == 1, "Lua reload must preserve zoom instead of reopening side windows")
  assert(total() == 3 and opens == before, "reload must reuse blank chat buffers, not allocate replacements")
  assert(current == 0 and buffers[0].draft == "draft zero" and buffers[1].draft == "draft one" and buffers[2].draft == "draft two")
end
command(vm, "zoom")
assert(bars(vm.bone.ui.layout) == 3, "unzoom restores all the original windows")
command(vm, "rotate")
local saved = copy(vm.state)
vm = reload(vm)
assert(bars(vm.bone.ui.layout) == 3 and total() == 3 and opens == before)
assert(vm.state.tree.dir == saved.tree.dir and vm.state.tree.kids[1].chat == saved.tree.kids[1].chat, "preserve window order")

-- Background blank chats can gain a session without becoming focused.
buffers[1].session_id, buffers[1].new = "background-session", false
vm = reload(vm)
local function find(node, chat)
  if node.chat == chat then return node end
  for _, kid in ipairs(node.kids or {}) do local found = find(kid, chat); if found then return found end end
end
assert(find(vm.state.tree, 1).sid == "background-session", "refresh session identity from the existing buffer")

-- A candidate that later fails ready must not allocate or switch chats.
local rejected = load(vm.state, true)
assert(opens == before and current == 0, "candidate loading must not change Rust-owned chats before acceptance")
rejected.timers = {}
assert(bars(vm.bone.ui.layout) == 3 and total() == 3)

-- Only closes the tree for good, including on subsequent reloads.
command(vm, "only")
assert(vm.state.tree == nil)
vm = reload(vm)
assert(vm.state.tree == nil and bars(vm.bone.ui.layout) == 0 and total() == 3)

-- On a fresh process, saved numeric buffer IDs must never be reused.
reset()
buffers[1] = {chat = 1, new = true, items = 0, draft = "unrelated process draft"}
local restart = load(saved, false)
settle(restart)
assert(total() == 4, "restart must create the two nonfocused blank chats rather than trust stale chat numbers")
assert(buffers[1].draft == "unrelated process draft" and not find(restart.state.tree, 1))

-- Legacy saved layouts still restore, preserving unequal split sizes.
reset()
local legacy = load({ tree = {dir = "cols", w = 1, kids = {
  {sid = "saved-session", w = 3}, {w = 1, focus = true},
}} })
settle(legacy)
assert(bars(legacy.bone.ui.layout) == 2 and legacy.state.tree.kids[1].w == 3 and legacy.state.tree.kids[2].w == 1)
vm = reload(legacy)
assert(vm.state.tree.kids[1].w == 3 and vm.state.tree.kids[2].w == 1 and current == 0)
print("windows: reload preserves zoom, blank buffers, drafts, focus, order and sizes; failed candidates and restarts are safe")

-- GUI event positions: drag is window-relative; release is title-relative.
local function node_with(node, id)
  if node.id == id then return node end
  for _, child in ipairs(node) do
    local found = node_with(child, id)
    if found then return found end
  end
end
local function gui_pair()
  reset()
  local g = load(nil, false, "gui")
  settle(g)
  command(g, "vsplit")
  local view = g.view()
  local a, b = view[1][1].id, view[1][3].id
  -- Deliberately offset from the window origin, as with an open sidebar.
  g.rects["wm:area"] = { x = 100, y = 40, w = 1000, h = 700 }
  g.rects[a] = { x = 100, y = 40, w = 496, h = 700 }
  g.rects[b] = { x = 603, y = 40, w = 497, h = 700 }
  g.rects[a:gsub("wm:", "wm:bar:")] = { x = 100, y = 40, w = 496, h = 22 }
  local title_id = a:gsub("wm:", "wm:bar:")
  local function title() return assert(node_with(g.view(), title_id)) end
  return g, title
end
local function leaves(node)
  if node.chat then return { node.chat } end
  local out = {}
  for _, k in ipairs(node.kids or {}) do
    for _, chat in ipairs(leaves(k)) do out[#out + 1] = chat end
  end
  return out
end

local g, title = gui_pair()
title().on_press()
assert(current == 0, "pressing an inactive title focuses it")
title().on_release({ x = 750, y = 300 })
assert(leaves(g.state.tree)[1] == 0, "clicking must not swap")
title().on_drag({ x = 850, y = 350 })
assert(not node_with(g.view(), "wm:drop"), "a stale drag after release is ignored")
title().on_press()
title().on_drag({ x = 850, y = 350 })
local preview = assert(node_with(g.view(), "wm:drop"))
assert(preview.left == 503 and preview.top == 0 and preview.width == 497 and preview.height == 700,
  "center preview uses painted geometry relative to the area")
assert(leaves(g.state.tree)[1] == 0, "preview must not mutate the tree")
-- Rebuild between callbacks, as real focus/invalidation does.
title().on_release({ x = 750, y = 310 })
assert(leaves(g.state.tree)[1] == 1 and leaves(g.state.tree)[2] == 0, "center swaps")
assert(current == 0 and buffers[0].draft == "draft zero", "moving keeps focus and drafts with the chat")
assert(not node_with(g.view(), "wm:drop"), "release removes preview")

for _, case in ipairs({
  { "left", 605, 350, "cols", 0 },
  { "right", 1098, 350, "cols", 1 },
  { "up", 850, 42, "rows", 0 },
  { "down", 850, 738, "rows", 1 },
}) do
  g, title = gui_pair()
  title().on_press()
  title().on_drag({ x = case[2], y = case[3] })
  preview = assert(node_with(g.view(), "wm:drop"))
  assert((case[4] == "cols" and preview.width == 245) or
    (case[4] == "rows" and preview.height == 350), case[1] .. " preview is half, less the handle between columns")
  title().on_release({ x = case[2] - 100, y = case[3] - 40 })
  assert(g.state.tree.dir == case[4] and leaves(g.state.tree)[1] == case[5], case[1] .. " edge moves into a split")
  assert(not node_with(g.view(), "wm:drop") and current == 0)
end

for _, pos in ipairs({ { x = 200, y = 300 }, { x = 600, y = 300 }, { x = -10, y = 300 } }) do
  g, title = gui_pair()
  title().on_press()
  title().on_drag({ x = 850, y = 350 })
  title().on_release({ x = pos.x - 100, y = pos.y - 40 })
  assert(leaves(g.state.tree)[1] == 0 and not node_with(g.view(), "wm:drop"),
    "release on source, divider or outside cancels, even after a valid preview")
end

g, title = gui_pair()
local target = g.rects[g.view()[1][3].id]
target.w = 360
title().on_press()
title().on_drag({ x = 605, y = 350 })
assert(node_with(g.view(), "wm:drop").width == 360, "too-small edge previews a swap")
title().on_release({ x = 505, y = 310 })
assert(leaves(g.state.tree)[1] == 1, "too-small edge swaps instead of splitting")

g, title = gui_pair()
title().on_press()
command(g, "zoom")
title().on_drag({ x = 850, y = 350 })
title().on_release({ x = 750, y = 310 })
assert(not node_with(g.view(), "wm:drop") and leaves(g.state.tree)[1] == 0, "zoom disables pane dragging")
-- Interrupting a drag must not leave a preview whose title no longer exists.
g, title = gui_pair()
command(g, "split")
title().on_press()
title().on_drag({ x = 850, y = 350 })
local stale = title()
command(g, "close")
assert(not node_with(g.view(), "wm:drop"), "closing the captured source removes its preview")
stale.on_drag({ x = 850, y = 350 })
assert(not node_with(g.view(), "wm:drop"), "a removed source cannot restart dragging")

-- Resizing uses painted subtree bounds, not the larger ctx estimate.
g, title = gui_pair()
local view = g.view()
local a, b = g.rects[view[1][1].id], g.rects[view[1][3].id]
a.w, b.x, b.w = 346.5, 453.5, 346.5
local divider = view[1][2]
divider.on_drag({ x = 450, y = 350 })
divider.on_release()
assert(math.abs(g.state.tree.kids[1].w - 1) < 0.001, "resizing at the measured midpoint must not jump")
divider.on_drag({ x = 500, y = 350 })
divider.on_release()
assert(g.state.tree.kids[1].w > 1 and g.state.tree.kids[2].w < 1, "divider drag resizes and persists weights")
print("windows GUI: title dragging previews and moves all edges, swaps centers, respects minimums, cancels safely and keeps focus/drafts; resize uses measured bounds")

-- The GUI adds the same terminal window key/command as the TUI. The runtime
-- owns ctrl+]/ctrl+5 and /term; all of them go through this open trampoline.
reset()
g = load(nil, false, "gui", true)
settle(g)
local tkey = assert(g.keys["main:alt+w t"])
assert(g.keys["panel:alt+w t"], "terminal prefix binding exists in panel context too")
tkey()
assert(g.panels.term1 and g.bone.ui.panel.focused() == "term1" and g.window.embedded.term1,
  "prefix then t opens and focuses an embedded terminal")
assert(total() == 1 and current == 0, "terminal panes do not allocate or switch chat buffers")
local term_view = g.view()[1][3]
assert(term_view[2].panel == "term1" and term_view[2].height == 678,
  "terminal content fills its pane below the line")
assert(g.terminal.passthrough["alt+w"], "window prefix is available inside the terminal")
command(g, "zoom")
assert(g.view()[1][2].panel == "term1", "zoomed terminal renders instead of the chat")
g.bone.ui.panel.focus(nil)
assert(g.view()[1][3], "terminal escape returns to a visible chat even from terminal zoom")
command(g, "zoom")
assert(g.panels.term1.hidden, "zooming another pane hides the terminal")
g.terminal.toggle()
assert(not g.panels.term1.hidden and g.bone.ui.panel.focused() == "term1" and g.view()[1][3],
  "shortcut refocus reveals the terminal even when zoomed away")
g.bone.ui.panel.focus(nil)
g.terminal.open(nil, { cmd = "cat" })
assert(g.panels.term2.cmd == "cat" and g.window.embedded.term2,
  "/term command opens a tiled terminal using the panel attachment hook")
command(g, "close")
assert(not g.panels.term2 and not g.window.embedded.term2, "closing the terminal removes its panel and placement")
g.keys["panel:alt+w t"]()
assert(g.panels.term2, "prefix then t works from inside another terminal")
command(g, "only")
assert(g.panels.term2 and not g.panels.term1 and g.window.embedded.term2,
  "only keeps the active terminal, not the last chat")
assert(g.view()[1][2].panel == "term2", "a terminal can be the sole pane")
g.bone.ui.panel.focus(nil)
assert(g.view()[1][3] and current == 0 and total() == 1,
  "escaping a sole terminal restores the existing chat without allocating a buffer")
command(g, "only")
assert(not next(g.panels) and not next(g.window.embedded), "only from chat closes the other content")
assert(buffers[0].draft == "draft zero", "terminal keys preserve the chat draft")
g.window.embedded.foreign = true
g.fail_open = true
local ok = pcall(tkey)
assert(not ok and not next(g.panels) and not g.window.embedded.term1 and g.view().plain,
  "failed terminal start rolls back its pane and placement")
for _, fn in ipairs(g.shutdowns) do fn() end
assert(not g.terminal.passthrough["alt+w"] and not g.window.embedded.term1, "shutdown restores the terminal prefix and placements")
assert(g.window.embedded.foreign, "cleanup leaves other plugins' embedded panels alone")
print("windows GUI: terminal key/command parity, embedded rendering, zoom/refocus, close and shutdown")

reset()
g = load(nil, false, "gui", true)
settle(g)
g.keys["main:alt+w t"]()
g.panels.term1.hidden = true
assert(g.view()[1][1][2].chat == 0 and g.view()[1][3][2] == nil, "a window whose panel is hidden never draws a chat instead")
print("windows GUI: a hidden panel's window stays its own")

reset()
local desk = load(nil, false, "gui")
settle(desk)
command(desk, "vsplit")
assert(desk.view()[1][1][2].height == 678, "a chat window's column is its window's height less the line")
reset()
local phone_gui = load(nil, false, "gui", false, true)
settle(phone_gui)
command(phone_gui, "vsplit")
assert(phone_gui.view()[1][1][2].height == 664, "a phone's line is 36 tall")
command(phone_gui, "menu")
assert(phone_gui.overlay({ width = 400, height = 800 }), "the menu opens on a phone")
assert(phone_gui.raw("esc") and not phone_gui.overlay({ width = 400, height = 800 }), "back presses esc, which closes the menu")
assert(not phone_gui.raw("esc"), "with no menu open the key goes on")
reset()
local mid, mid_title = gui_pair()
local closed = mid_title().id
mid_title().on_middle()
assert(node_with(mid.view(), closed) == nil, "a middle click on a title closes its window")
print("windows GUI: desktop line 22px, phone 36px, chat column gets its window's height, middle click closes")

-- Flattening preserves a subtree's share even when child weights are unequal.
reset()
local nested = load({ tree = { dir = "cols", w = 1, kids = {
  { sid = "a", w = 2, focus = true },
  { dir = "rows", w = 6, kids = {
    { dir = "cols", w = 1, kids = { { sid = "b", w = 3 }, { sid = "c", w = 1 } } },
    { sid = "d", w = 1 },
  } },
} } }, false, "gui")
settle(nested)
local title = node_with(nested.view(), "wm:bar:4")
title[#title][2].on_click()
local kids = nested.state.tree.kids
assert(kids[1].w == 2 and kids[2].w == 4.5 and kids[3].w == 1.5, "collapse preserves normalized shares")

-- Repeated keys before repaint accumulate instead of rereading stale widths.
local repeated = gui_pair()
repeated.keys["main:alt+w >"]()
repeated.keys["main:alt+w >"]()
assert(math.abs(repeated.state.tree.kids[2].w - (1 + 192 / 993)) < 1e-9)

-- Mouse and keyboard use the same measured pair, even below both minima.
local cramped = gui_pair()
cramped.rects["wm:1"].w, cramped.rects["wm:2"].w = 80, 40
for _, key in ipairs({ ">", "<", ">", "<" }) do
  cramped.keys["main:alt+w " .. key]()
  local k = cramped.state.tree.kids
  assert(k[1].w == 1 and k[2].w == 1, "cramped keyboard resize has positive, conserved weights")
end
local divider = cramped.view()[1][2]
divider.on_drag({ x = 2000, y = 40 })
assert(cramped.state.tree.kids[1].w == 1 and cramped.state.tree.kids[2].w == 1,
  "cramped mouse resize uses the same minimum")

-- Panel content is generic: no terminal module, job or extra chat required.
reset()
local generic = load(nil, false, "gui")
settle(generic)
local panel = generic.bone.ui.panel.open({ id = "browser", title = "Browser fixture" })
generic.window.attach_panel(panel.id)
assert(total() == 1 and generic.bone.ui.panel.focused() == panel.id and generic.window.embedded.browser)
assert(generic.view()[1][3][2].panel == panel.id, "generic panel uses the tiled frame")
generic.bone.ui.panel.focus(nil)
command(generic, "zoom")
assert(panel.hidden)
command(generic, "next")
assert(not panel.hidden and generic.bone.ui.panel.focused() == panel.id, "keyboard reveals a zoomed-away panel before focusing")
command(generic, "only")
assert(generic.view()[1][2].panel == panel.id and generic.state.tree == nil, "only keeps the active generic content")
generic.bone.ui.panel.close(panel.id)
assert(not generic.window.embedded.browser and generic.view().plain and total() == 1,
  "external sole-panel close returns to the existing chat")
local rejected = generic.bone.ui.panel.open({ id = "unfocusable", focusable = false })
assert(not pcall(generic.window.attach_panel, rejected.id) and not generic.window.embedded.unfocusable and generic.view().plain,
  "invalid attachment is rejected before mutating the tree")
local inherited = function() end
generic.window.attach_panel = inherited
for _, fn in ipairs(generic.shutdowns) do fn() end
assert(generic.window.attach_panel == inherited, "shutdown does not overwrite a newer manager")
print("windows: nested weights, cramped shared resize, generic panel lifecycle and hidden focus")

-- A sole panel still has a title and close button in the terminal frontend.
reset()
local tui = load(nil, false, "tui", true)
settle(tui)
tui.keys["main:alt+w t"]()
command(tui, "only")
assert(tui.panels.term1 and bars(tui.bone.ui.layout) == 1)
tui.events.mouse[1]({ region = "wm_bar:2", action = "down", button = "middle" })
assert(not tui.panels.term1 and bars(tui.bone.ui.layout) == 0 and total() == 1,
  "middle-click closes the sole panel and restores the existing chat")

-- Another plugin's swap of a row under the focused chat (ask_user's question
-- where the prompt was) lives through rebuilds and follows the focus; so
-- does putting the row back, down to one window.
local function focused_rows(node)
  if type(node) ~= "table" then return nil end
  if node.rows and node.rows[2] == "chat" then return node.rows end
  for _, c in ipairs(node.rows or node.cols or node) do
    local r = focused_rows(c)
    if r then return r end
  end
end
local function count(node, leaf)
  if type(node) ~= "table" then return node == leaf and 1 or 0 end
  local n = 0
  for _, c in ipairs(node.rows or node.cols or node) do n = n + count(c, leaf) end
  return n
end
local function swap(layout, from, to)
  local out = copy(layout)
  local rows = focused_rows(out)
  for i, e in ipairs(rows) do if e == from then rows[i] = to end end
  return out
end
local function has_leaf(rows, leaf)
  for _, e in ipairs(rows or {}) do if e == leaf then return true end end
  return false
end
reset()
local lay = load(nil, false, "tui")
settle(lay)
command(lay, "vsplit")
lay.bone.ui.layout = swap(lay.bone.ui.layout, "prompt", "ask_user")
command(lay, "equal")
assert(has_leaf(focused_rows(lay.bone.ui.layout), "ask_user") and count(lay.bone.ui.layout, "prompt") == 0,
  "a rebuild keeps the swapped row")
command(lay, "next")
assert(has_leaf(focused_rows(lay.bone.ui.layout), "ask_user") and count(lay.bone.ui.layout, "ask_user") == 1,
  "the swapped row follows the focused chat")
lay.bone.ui.layout = swap(lay.bone.ui.layout, "ask_user", "prompt")
command(lay, "equal")
assert(has_leaf(focused_rows(lay.bone.ui.layout), "prompt") and count(lay.bone.ui.layout, "ask_user") == 0,
  "putting the row back is kept")
command(lay, "only")
assert(count(lay.bone.ui.layout, "prompt") == 1 and count(lay.bone.ui.layout, "ask_user") == 0)
print("windows: another plugin's row swap under the focused chat survives rebuilds")

-- A chat in another window that asks you something gets the focus, unless
-- the chat you are in waits on you; then it is next.
local function fire(vm, name, ev)
  for _, fn in ipairs(vm.events[name] or {}) do fn(ev) end
end
reset()
local af = load(nil, false, "tui")
settle(af)
command(af, "vsplit")
local right_chat = current
buffers[right_chat].session_id = "s-right"
fire(af, "turn/started", { session_id = "s-right" })
command(af, "next")
local left_chat = current
assert(left_chat ~= right_chat)
buffers[left_chat].session_id = "s-left"
fire(af, "turn/started", { session_id = "s-left" })
fire(af, "ask/requested", { ask_id = 1, session_id = "s-right" })
assert(current == right_chat, "the asking window is focused")
fire(af, "ask/requested", { ask_id = 2, session_id = "s-left" })
assert(current == right_chat, "a waiting chat keeps the focus")
fire(af, "ask/resolved", { ask_id = 1 })
assert(current == left_chat, "answered: the next waiting window is focused")
fire(af, "ask/resolved", { ask_id = 2 })
fire(af, "ask/requested", { ask_id = 3, session_id = "s-nowhere" })
fire(af, "ask/requested", { ask_id = 4 })
assert(current == left_chat, "an ask from no window changes nothing")
print("windows: asks focus the asking window, one at a time")

reset()
local rw = load(nil, false, "tui", true)
settle(rw)
local fresh = rw.make_terminal()
local fresh_open = fresh.open
rw.modules["bone.ui.terminal"] = fresh
fire(rw, "plugin/unloaded", { name = "term" })
fire(rw, "plugin/loaded", { name = "term" })
fire(rw, "plugin/loaded", { name = "term" })
local marks = 0
for _ in pairs(fresh.passthrough) do marks = marks + 1 end
assert(marks == 5 and fresh.open ~= fresh_open and type(fresh.attach_panel) == "function", "the new table is wrapped once")
fresh.open(nil, { cmd = "x" })
assert(bars(rw.bone.ui.layout) == 2 and rw.panels.term1, "a terminal from the new table opens in a window")
for _, fn in ipairs(rw.shutdowns) do fn() end
assert(fresh.open == fresh_open and next(fresh.passthrough) == nil and fresh.attach_panel == nil, "shutdown unwraps the live table")
print("windows: term reloads wrap the new terminal table once and shutdown unwraps it")

reset()
local late = load(nil, false, "tui", false)
settle(late)
local t2 = late.make_terminal()
local t2_open = t2.open
late.modules["bone.ui.terminal"] = t2
fire(late, "plugin/loaded", { name = "term" })
assert(t2.open ~= t2_open and type(t2.attach_panel) == "function", "a terminal that loads after windows is wrapped")
print("windows: a terminal that loads after windows is wrapped")

local function order(node) return table.concat(leaves(node), " ") end

do
  reset()
  local vm = load(nil, false, "tui", false)
  settle(vm)
  local keys = { passthrough = { ["ctrl+q"] = true }, open = function() end }
  vm.modules["bone.ui.terminal"] = keys
  fire(vm, "plugin/loaded", { name = "term" })
  assert(keys.passthrough["alt+w"] and keys.passthrough["ctrl+alt+left"], "window keys pass through the terminal")
  vm.bone.ui.panel.open({ id = "pane" })
  assert(keys.attach_panel("pane") == true and bars(vm.bone.ui.layout) == 2 and vm.bone.ui.panel.focused() == "pane",
    "the terminal's panel becomes a window")
  fire(vm, "plugin/unloaded", { name = "files" })
  assert(keys.attach_panel, "another plugin unloading changes nothing")
  fire(vm, "plugin/unloaded", { name = "term" })
  assert(keys.attach_panel == nil and not keys.passthrough["alt+w"] and keys.passthrough["ctrl+q"],
    "unloading it takes back only what windows added")
  print("windows: the terminal's own panel joins the windows, and unloading undoes it")
end

do
  reset()
  local vm = load()
  settle(vm)
  command(vm, "vsplit")
  command(vm, "split")
  command(vm, "next")
  command(vm, "next")
  assert(current == 1 and order(vm.state.tree) == "0 1 2")
  local opened = opens
  command(vm, "close")
  assert(order(vm.state.tree) == "0 2")
  command(vm, "undo")
  assert(order(vm.state.tree) == "0 1 2" and vm.state.tree.kids[2].dir == "rows" and current == 1 and opens == opened,
    "undo puts the same chat back in its old place and focuses it")
  command(vm, "only")
  assert(vm.state.tree == nil)
  command(vm, "undo")
  assert(order(vm.state.tree) == "0 1 2" and vm.state.tree.kids[2].dir == "rows", "undo brings back every window only closed")
  assert(current == 0)
  command(vm, "close")
  command(vm, "rotate")
  command(vm, "undo")
  assert(order(vm.state.tree) == "2 1 0" and current == 0, "after the layout changed, the chat opens beside the focused window")
  buffers[0].session_id = "gone"
  command(vm, "close")
  fire(vm, "session/deleted", { session_id = "gone" })
  vm.notice = nil
  command(vm, "undo")
  assert(vm.notice and order(vm.state.tree) == "2 1", "a deleted chat is not brought back")
  command(vm, "tab")
  local tab_chat = current
  command(vm, "tabclose")
  assert(vm.state.tabs == nil)
  command(vm, "undo")
  assert(#vm.state.tabs == 2 and vm.state.tab == 2 and current == tab_chat, "undo brings back a closed tab")
  print("windows: undo restores closed windows, only and tabs")
end

do
  reset()
  local vm = load()
  settle(vm)
  command(vm, "grid")
  local t = vm.state.tree
  assert(t.dir == "cols" and #t.kids == 2 and t.kids[1].dir == "rows" and t.kids[2].dir == "rows" and #leaves(t) == 4,
    "a grid from one window is two by two")
  command(vm, "stack")
  assert(vm.state.tree.dir == "rows" and #vm.state.tree.kids == 4)
  command(vm, "side")
  assert(vm.state.tree.dir == "cols" and #vm.state.tree.kids == 4)
  command(vm, "next")
  command(vm, "main")
  t = vm.state.tree
  assert(t.kids[1].chat == current and t.kids[1].w == 1.5 and t.kids[2].dir == "rows" and #t.kids[2].kids == 3 and total() == 4,
    "main makes the focused window the big one and opens no more")
  print("windows: ready-made layouts")
end

do
  reset()
  local vm = load()
  settle(vm)
  command(vm, "vsplit")
  command(vm, "totab")
  assert(#vm.state.tabs == 2 and vm.state.tab == 2 and vm.state.tabs[1].chat == 0 and vm.state.tabs[2].chat == 1 and current == 1,
    "the focused window moves to a tab of its own")

  local g, title = gui_pair()
  command(g, "tab")
  command(g, "tabprev")
  g.rects["wm:tab:2"] = { x = 300, y = 10, w = 100, h = 26 }
  title().on_press()
  title().on_drag({ x = 320, y = 20 })
  assert(node_with(g.view(), "wm:tab:2").bg, "the tab under the pointer lights up")
  title().on_release({ x = 220, y = -20 })
  assert(g.state.tab == 2 and g.state.tabs[1].chat == 1 and order(g.state.tabs[2]) == "2 0" and current == 0,
    "dropping a name on a tab moves the window there and shows it")
  print("windows: a window moves to another tab")
end

do
  reset()
  local g = load(nil, false, "gui")
  settle(g)
  command(g, "split")
  g.rects["wm:1"], g.rects["wm:2"] = { x = 0, y = 0, w = 1000, h = 350 }, { x = 0, y = 350, w = 1000, h = 350 }
  g.rects["wm:bar:2"], g.rects["wm:name:2"] = { x = 0, y = 350, w = 1000, h = 22 }, { x = 12, y = 350, w = 100, h = 22 }
  local function line() return node_with(g.view(), "wm:bar:2") end
  line().on_press({ x = 500, y = 10 })
  line().on_drag({ x = 500, y = 460 })
  line().on_release({ x = 500, y = 110 })
  assert(math.abs(g.state.tree.kids[1].w - 2 * 450 / 700) < 1e-9 and order(g.state.tree) == "0 1",
    "dragging the line past the name resizes the windows it divides")
  print("windows GUI: the dividing line resizes")
end

do
  local g = gui_pair()
  assert(current == 1)
  g.keys["main:ctrl+alt+left"]()
  assert(current == 0)
  g.keys["panel:ctrl+alt+right"]()
  assert(current == 1, "ctrl+alt+arrows move between windows, inside a panel too")
end

do
  reset()
  local g = load(nil, false, "gui", true)
  settle(g)
  local function menu()
    local shade = g.overlay({ width = 1000, height = 700 })
    return shade and shade[1]
  end
  local function items()
    local out = {}
    for _, node in ipairs(menu()) do if node.role == "menuitem" then out[node.label] = node end end
    return out
  end
  local function prefix(context) fire(g, "key", { key = "alt+w", context = context }) end

  prefix("main")
  assert(not menu(), "the menu waits for a second key")
  settle(g)
  assert(menu() and g.cleared == 1, "the prefix alone opens the menu and ends the pending shortcut")
  local seen = items()
  assert(seen["New window on the right"] and seen["New terminal"], "the menu offers new windows")
  assert(not seen["Close this window"] and not seen["Fill the screen"] and not seen["Bring back the closed chat"],
    "the menu leaves out what one window cannot do")
  menu().on_key("esc")
  assert(not menu() and total() == 1)

  prefix("main")
  fire(g, "key", { key = "z", context = "main" })
  settle(g)
  assert(not menu(), "a full shortcut does not open the menu")
  prefix("popup")
  settle(g)
  assert(not menu(), "a popup keeps its keys")

  prefix("wm_resize")
  settle(g)
  assert(g.keymap_focus == "wm_resize" and g.cleared == 1, "another key mode stays active under the menu")
  menu().on_key("enter")
  assert(not menu() and g.picker.opts.prompt == "New window on the right" and total() == 1, "enter picks the marked row")
  command(g, "menu")
  items()["New window below"].on_click()
  assert(not menu() and g.picker.opts.prompt == "New window below", "a click picks a row")

  g.sessions = { { session_id = "s-9", title = "Nine" }, { session_id = "s-10", title = "Helper", owner = {} } }
  g.keys["main:alt+w v"]()
  local picker = g.picker
  assert(#picker.items == 3 and picker.items[3].title == "Nine", "new chat, terminal, then your chats without sub-agents")
  picker.opts.on_choice(nil)
  assert(total() == 1 and g.state.tree == nil, "backing out opens nothing")
  picker.opts.on_choice(picker.items[3])
  assert(g.state.tree.dir == "cols" and buffers[current].session_id == "s-9", "a picked chat opens on the right")
  local nine = current
  command(g, "next")
  assert(current == 0)
  g.keys["main:alt+w s"]()
  assert(g.picker.opts.format(g.picker.items[3]) == "Nine  · open")
  g.picker.opts.on_choice(g.picker.items[3])
  assert(current == nine and #leaves(g.state.tree) == 2, "a chat that is already open is focused, not opened twice")
  g.keys["main:alt+w s"]()
  g.picker.opts.on_choice(g.picker.items[2])
  local right = g.view()[1][3]
  assert(right.direction == "column" and right[2][2].panel == "term1", "a picked terminal opens below")

  command(g, "menu")
  seen = items()
  assert(seen["Fill the screen"] and seen["Close this window"] and seen["Move to a new tab"] and not seen["Show another chat here"])
  menu().on_key("a")
  assert(items()["Grid"], "arrange opens its own menu")
  menu().on_key("2")
  assert(not menu() and g.state.tree.dir == "rows", "a layout is one key away")
  print("windows: the menu and the new-window chooser")
end

do
  reset()
  local vm = load()
  settle(vm)
  command(vm, "vsplit")
  vm.geometry = { seps = {}, leaves = {
    { name = "wm_bar:1", x = 0, y = 0, width = 50, height = 1 }, { name = "chat:0", x = 0, y = 1, width = 50, height = 20 },
    { name = "wm_bar:2", x = 51, y = 0, width = 49, height = 1 }, { name = "chat", x = 51, y = 1, width = 49, height = 20 },
  } }
  local line = vm.bone.ui.regions["wm_bar:2"].render({ width = 49, spinner = "*" })[1]
  assert(line[2][2] == "WinBarActive" and line[#line][1] == " ⋯ ✕ ", "the focused window's name is in the accent, with its buttons")
  local mouse = vm.events.mouse[1]
  mouse({ region = "wm_bar:1", action = "down", button = "left", x = 46, y = 0, col = 47 })
  assert(vm.popup and current == 0, "⋯ focuses its window and opens the menu")
  mouse({ popup = "menu", popup_row = 3, action = "move" })
  assert(vm.popup.lines[2][1][2] == "Selection", "the row under the pointer is marked")
  mouse({ region = "chat", action = "down", button = "left", x = 60, y = 5 })
  assert(not vm.popup and current == 0, "a click outside only closes the menu")
  mouse({ region = "wm_bar:1", action = "down", button = "left", x = 48, y = 0, col = 49 })
  assert(bars(vm.bone.ui.layout) == 0 and current == 1, "✕ closes its window")
  print("windows TUI: ⋯ and ✕ on the line")
end

for _, case in ipairs({ { "tui" }, { "gui" }, { "gui", 560 } }) do
  reset()
  local front, phone = case[1], case[2]
  local vm = load(nil, false, front, true, phone)
  settle(vm)
  vm.modules["term.mux"] = { is_active = function() return true end, title = function() return "vim" end,
    open = function(...) return vm.terminal.open(...) end }
  local panel = vm.bone.ui.panel
  local function names()
    local out = {}
    if front == "tui" then
      for _, item in ipairs(vm.bone.ui.regions.wm_tabs.render({})[1]) do out[#out + 1] = item[1] end
    else
      for _, tab in ipairs(vm.view()[1][1]) do
        for _, item in pairs(tab[1] or {}) do if type(item) == "table" then out[#out + 1] = item.text end end
      end
    end
    return table.concat(out, "|")
  end
  local function one_chat()
    return total() == 1 and current == 0 and (front == "tui" and bars(vm.bone.ui.layout) == 0 or front == "gui" and vm.view().plain)
  end

  vm.keys["main:alt+w c"]()
  assert(vm.picker.opts.prompt == "New tab")
  vm.picker.opts.on_choice(nil)
  assert(one_chat(), "backing out opens no tab")
  vm.picker.opts.on_choice(vm.picker.items[2])
  assert(panel.focused() == "term1" and total() == 1, "a tab can hold only a terminal")
  assert(names():find("1%s+new chat") and names():find("2%s+vim"), "the terminal names its tab")
  panel.focus(nil)
  assert(vm.panels.term1.hidden and current == 0 and not names():find("·"), "leaving it goes to the chat's own tab")
  vm.terminal.toggle()
  assert(panel.focused() == "term1" and not vm.panels.term1.hidden, "and the key comes back to it")
  panel.close("term1")
  assert(one_chat(), "its tab ends with it")

  vm.columns = 60
  vm.geometry = { seps = {}, leaves = { { name = "chat", x = 0, y = 0, width = 60, height = 20 } } }
  vm.keys["main:alt+w t"]()
  assert(names():find("2%s+vim"), "too narrow for two side by side: a tab")
  panel.close("term1")
  command(vm, "tab")
  assert(total() == 2 and names():find("2%s+new chat"), "/win tab does not ask")
end
print("windows: terminals in tabs")

do
  reset()
  local vm = load(nil, false, "gui", true)
  settle(vm)
  local to
  vm.bone.gui.scroll_info = function() return { offset = 40, max = 100, viewport = 200 } end
  vm.bone.gui.scroll = function(id, at) to = id == "wm:tabs" and at end
  vm.rects["wm:tabs"] = { x = 10, y = 0, w = 200, h = 26 }
  vm.rects["wm:tab:1"] = { x = -20, y = 0, w = 90, h = 26 }
  vm.rects["wm:tab:2"] = { x = 180, y = 0, w = 90, h = 26 }
  command(vm, "tab")
  vm.view()
  settle(vm)
  assert(to == 100, "a tab past the right edge comes into view")
  to = nil
  vm.view()
  settle(vm)
  assert(to == nil, "a row scrolled by hand stays where it is")
  vm.keys["main:alt+w 1"]()
  vm.view()
  settle(vm)
  assert(to == 10, "and one past the left edge")
end

do
  reset()
  local vm = load(nil, false, "tui", true)
  settle(vm)
  for _ = 1, 4 do command(vm, "tab") end
  local function row()
    local out = {}
    for _, item in ipairs(vm.bone.ui.regions.wm_tabs.render({ width = 40 })[1]) do out[#out + 1] = item[1] end
    return table.concat(out)
  end
  assert(row() == " 4 new chat   5 new chat   + ", "a row too long starts later")
  vm.keys["main:alt+w 1"]()
  assert(row():find("^ 1 new chat "), "and goes back")
end
print("windows: the active tab stays in view")

for _, front in ipairs({ "tui", "gui" }) do
  reset()
  local vm = load(nil, false, front, true)
  settle(vm)
  vm.bone.api.open_session("one")
  command(vm, "tab")
  vm.bone.api.open_session("two")
  local function kept()
    for _, s in pairs(buffers) do s.title = s.session_id end
    local out = {}
    if front == "tui" then
      for _, item in ipairs(vm.bone.ui.regions.wm_tabs.render({})[1]) do out[#out + 1] = item[1] end
    else
      for _, tab in ipairs(vm.view()[1][1]) do
        for _, item in pairs(tab[1] or {}) do if type(item) == "table" then out[#out + 1] = item.text end end
      end
    end
    return table.concat(out, "|"):find("1%s+one.*2%s+two")
  end
  assert(kept())
  vm.bone.api.open_session("one")
  assert(kept(), "the tab left behind keeps its chat")
  vm.bone.api.open_session("two")
  assert(kept())
  if front == "gui" then
    command(vm, "menu")
    assert(vm.overlay({ width = 274, height = 600 })[1].width == 258, "the menu fits a narrow phone")
  end
end
print("windows: picking a chat open in another tab")

do
  reset()
  local g = load(nil, false, "gui")
  settle(g)
  command(g, "tab")
  assert(not node_with(g.view(), "wm:bar:2") and g.view()[2][1].height == 673,
    "a window alone in its tab has no line, and its chat takes the room")
  command(g, "vsplit")
  assert(node_with(g.view(), "wm:bar:2") and node_with(g.view(), "wm:bar:3"), "two windows in a tab each have their line")
  command(g, "close")
  assert(not node_with(g.view(), "wm:bar:2"), "and the one left loses it again")
  g.rects["wm:tab:1"] = { x = 10, y = 0, w = 90, h = 26 }
  node_with(g.view(), "wm:tab:1").on_secondary({ x = 5, y = 20 })
  local menu = g.overlay({ width = 1000, height = 700 })[1]
  assert(g.state.tab == 1 and menu.left == 15 and menu.top == 20, "a right click on a tab shows it and opens the menu there")

  reset()
  local vm = load()
  settle(vm)
  command(vm, "tab")
  local function line(id) return vm.bone.ui.regions["wm_bar:" .. id].render({ width = 49, spinner = "*" }) end
  assert(line(2) == nil, "a window alone in its tab has no line")
  command(vm, "vsplit")
  assert(line(2) and line(3), "two windows in a tab each have their line")
  command(vm, "close")
  assert(line(2) == nil, "and the one left loses it again")
  vm.geometry = { seps = {}, leaves = {
    { name = "wm_tabs", x = 0, y = 0, width = 80, height = 1 }, { name = "chat", x = 0, y = 1, width = 80, height = 20 },
  } }
  command(vm, "menu")
  assert(vm.popup.row == 2, "the menu still opens in its window's corner")
  vm.popup.on_key("esc")
  vm.bone.ui.regions.wm_tabs.render({ width = 80 })
  vm.events.mouse[1]({ region = "wm_tabs", action = "down", button = "right", x = 2, y = 0, col = 3 })
  assert(vm.state.tab == 1 and vm.popup, "a right click on a tab shows it and opens the menu")
end
print("windows: a window alone in its tab is named by the tab")

for _, front in ipairs({ "tui", "gui" }) do
  local mux = { is_active = function() return true end, title = function(id) return id:find("^term%-") and id or nil end }
  local function updated(saved, focus, carried)
    local vm = load(saved, true, front, true, nil, carried)
    vm.modules["term.mux"] = mux
    local open = vm.bone.ui.panel.open
    open({ id = "files" })
    open({ id = "term-1", title = "terminal" })
    open({ id = "term-2", focus = focus })
    open({ id = "term-3" })
    settle(vm)
    return vm
  end
  local function shown(vm)
    local out = {}
    for _, id in ipairs({ "files", "term-1", "term-2", "term-3" }) do
      if not vm.panels[id].hidden then out[#out + 1] = id end
    end
    return table.concat(out, " ")
  end

  reset()
  local vm = updated()
  assert(shown(vm) == "files term-1", "only terminals that were windows leave the dock")
  assert(current == 0 and total() == 1 and vm.bone.ui.panel.focused() == nil, "the chat stays where it was")
  vm.keys["main:alt+w 2"]()
  assert(vm.bone.ui.panel.focused() == "term-2" and shown(vm) == "files term-1 term-2", "each has a tab")
  vm.keys["main:alt+w 3"]()
  assert(vm.bone.ui.panel.focused() == "term-3" and shown(vm) == "files term-1 term-3")
  vm.keys["main:alt+w 4"]()
  assert(vm.bone.ui.panel.focused() == "term-3", "and only one")

  local again = updated(nil, false, vm.carry())
  again.keys["main:alt+w 4"]()
  assert(shown(again) == "files term-1 term-3", "a layout handed over is not added to")
  again.keys["main:alt+w 2"]()
  assert(again.bone.ui.panel.focused() == "term-2")

  reset()
  vm = updated(nil, true)
  assert(vm.bone.ui.panel.focused() == "term-2" and shown(vm) == "files term-1 term-2", "the one with the keyboard keeps it")
  vm.keys["main:alt+w 1"]()
  assert(current == 0 and total() == 1 and shown(vm) == "files term-1", "and the chat is a tab away")

  reset()
  vm = updated({ tree = { dir = "cols", w = 1, kids = { { sid = "one", w = 3 }, { w = 1, focus = true } } } })
  assert(#vm.state.tabs == 1 and #vm.state.tabs[1].kids == 2 and vm.state.tabs[1].kids[1].w == 3, "saved windows come back as they were")
  assert(shown(vm) == "files term-1")
end
print("windows: an update gives terminals their windows back")
