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
  local vm = { state = copy(saved or {}), width = phone and 400, outline = {}, events = {}, timers = {}, commands = {}, shutdowns = {}, rects = {}, keys = {}, panels = {} }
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
    chat = {}, api = {}, action = function(name) vm.action = name end,
    notify = function(text) vm.notice = text end,
    request = function(method, _, fn) if method == "session/list" then fn(vm.sessions or {}) end end,
    text = { width = function(s) return select(2, s:gsub("[^\128-\191]", "")) end, truncate = function(s) return s end },
    now = function() return 0 end,
    gui = { invalidate = function() end, rect = function(id) return vm.rects[id] end,
      window_info = function() return { columns = vm.columns, width = vm.width } end,
      scroll_info = function() end, scroll = function() end,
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
  function bone.ui.close(id) if id == "menu" then vm.popup = nil else vm.outline[id] = nil end end
  function bone.ui.win(spec)
    local id = "win" .. #vm.outline + 1
    while vm.outline[id] do id = id .. "+" end
    vm.outline[id] = spec
    return id
  end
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
  vm.view = function(width) return window.area({ width = width or 1000, height = 700 }) end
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

local function node_with(node, id)
  if node.id == id then return node end
  for _, child in ipairs(node) do
    local found = node_with(child, id)
    if found then return found end
  end
end
local function leaves(node)
  if node.chat then return { node.chat } end
  local out = {}
  for _, k in ipairs(node.kids or node.stack or {}) do
    for _, chat in ipairs(leaves(k)) do out[#out + 1] = chat end
  end
  return out
end
local function shape(node, key)
  if not node then return "-" end
  local out = {}
  for i, k in ipairs(node.stack or node.kids or {}) do
    out[i] = shape(k, key) .. (node.stack and i == node.sel and "*" or "")
  end
  if node.stack then return "[" .. table.concat(out, " ") .. "]" end
  if node.kids then return node.dir .. "(" .. table.concat(out, " ") .. ")" end
  return tostring(node.panel or node[key or "chat"])
end
local function live(vm, key) return shape(vm.carry().tree, key) end
local function strips(vm, front)
  local out = {}
  local function walk(node)
    local bar = type(node) == "string" and node:match("^wm_bar:%d+$")
    if bar then
      local names, line = {}, vm.bone.ui.regions[bar].render({ width = 200 })[1]
      for i, item in ipairs(line) do
        if item[1] == "✕ " then
          names[#names + 1] = line[i - 1][1]:match("^%s*(.-)%s*$") .. (item[2] ~= "WinTab" and "*" or "")
        end
      end
      out[#out + 1] = table.concat(names, "|")
    elseif type(node) == "table" and (node.id or ""):find("^wm:strip:") then
      local names = {}
      for i, tab in ipairs(node) do names[i] = tab.label .. (tab.selected and "*" or "") end
      out[#out + 1] = table.concat(names, "|")
    elseif type(node) == "table" then
      for _, k in ipairs(node.rows or node.cols or node) do walk(k) end
    end
  end
  if front == "tui" then walk(vm.bone.ui.layout) else walk(vm.view()) end
  return table.concat(out, " / ")
end
local function with_mux(vm, running)
  vm.modules["term.mux"] = { is_active = function() return true end, title = function() return "vim" end,
    programs = function(id) return running and running[id] or {} end,
    open = function(...) return vm.terminal.open(...) end }
end

local function gui_pair()
  reset()
  local g = load(nil, false, "gui")
  settle(g)
  command(g, "vsplit")
  g.rects["wm:area"] = { x = 100, y = 40, w = 1000, h = 700 }
  g.rects["wm:pane:1"] = { x = 100, y = 40, w = 496, h = 700 }
  g.rects["wm:pane:2"] = { x = 603, y = 40, w = 497, h = 700 }
  g.rects["wm:tab:1"] = { x = 100, y = 40, w = 120, h = 30 }
  g.rects["wm:tab:2"] = { x = 603, y = 40, w = 120, h = 30 }
  return g, function(id) return assert(node_with(g.view(), "wm:tab:" .. (id or 1))) end
end
local function drop(g, tab, id, x, y)
  tab(id).on_press()
  tab(id).on_drag({ x = x, y = y })
  local preview, r = node_with(g.view(), "wm:drop"), g.rects["wm:tab:" .. id]
  tab(id).on_release({ x = x - r.x, y = y - r.y })
  assert(not node_with(g.view(), "wm:drop"), "release removes the preview")
  return preview
end

local g, tab = gui_pair()
tab().on_press()
assert(current == 0, "pressing a tab focuses it")
tab().on_release({ x = 750, y = 300 })
assert(live(g) == "cols(0 1)", "clicking must not move")
tab().on_drag({ x = 850, y = 350 })
assert(not node_with(g.view(), "wm:drop"), "a stale drag after release is ignored")
tab().on_press()
tab().on_drag({ x = 850, y = 350 })
local preview = assert(node_with(g.view(), "wm:drop"))
assert(preview.left == 503 and preview.top == 0 and preview.width == 497 and preview.height == 700,
  "the preview uses painted geometry relative to the area")
assert(preview[1].text == "Add as a tab here" and live(g) == "cols(0 1)", "the preview says what happens and changes nothing")
tab().on_release({ x = 750, y = 310 })
assert(live(g) == "[1 0*]" and strips(g, "gui") == "new chat|new chat*", "the centre stacks")
assert(current == 0 and buffers[0].draft == "draft zero", "moving keeps focus and drafts with the chat")

g.rects["wm:tab:1"] = { x = 723, y = 40, w = 120, h = 30 }
drop(g, tab, 1, 850, 400)
assert(live(g) == "[1 0*]", "the centre of its own pane changes nothing")
assert(drop(g, tab, 1, 610, 50).width == 3 and live(g) == "[0* 1]", "a drop on the strip puts the tab where the line is")
drop(g, tab, 1, 900, 50)
assert(live(g) == "[1 0*]", "past the last tab is the end")
assert(drop(g, tab, 1, 1098, 400)[1].text == "Split right" and live(g) == "cols(1 0)", "an edge of its own pane splits it")

for _, case in ipairs({
  { "Split left", 605, 350, "cols(0 1)" }, { "Split right", 1098, 350, "cols(1 0)" },
  { "Split above", 850, 75, "rows(0 1)" }, { "Split below", 850, 738, "rows(1 0)" },
}) do
  g, tab = gui_pair()
  local half = drop(g, tab, 1, case[2], case[3])
  assert(half[1].text == case[1] and (case[4]:find("^cols") and half.width == 245 or half.height == 350),
    case[1] .. " previews half, less the handle between columns")
  assert(live(g) == case[4] and current == 0, case[1])
end

for _, pos in ipairs({ { x = 200, y = 300 }, { x = 600, y = 300 }, { x = -10, y = 300 } }) do
  g, tab = gui_pair()
  tab().on_press()
  tab().on_drag({ x = 850, y = 350 })
  tab().on_release({ x = pos.x - 100, y = pos.y - 40 })
  assert(live(g) == "cols(0 1)" and not node_with(g.view(), "wm:drop"),
    "release on its own pane, a divider or outside cancels, even after a valid preview")
end

g, tab = gui_pair()
g.rects["wm:pane:2"].w = 360
local small = drop(g, tab, 1, 605, 350)
assert(small.width == 360 and small[1].text == "Add as a tab here" and live(g) == "[1 0*]", "a pane too small to split stacks")

g, tab = gui_pair()
tab().on_press()
command(g, "zoom")
tab().on_drag({ x = 850, y = 350 })
tab().on_release({ x = 750, y = 310 })
assert(not node_with(g.view(), "wm:drop") and live(g) == "cols(0 1)", "zoom disables dragging")

g, tab = gui_pair()
command(g, "split")
tab().on_press()
tab().on_drag({ x = 850, y = 350 })
local stale = tab()
command(g, "close")
assert(not node_with(g.view(), "wm:drop"), "closing the dragged tab removes its preview")
stale.on_drag({ x = 850, y = 350 })
assert(not node_with(g.view(), "wm:drop"), "a removed tab cannot restart dragging")

g, tab = gui_pair()
tab().on_middle()
assert(live(g) == "1", "a middle click closes the tab")
g, tab = gui_pair()
local name = tab()[1]
name[#name][1].on_click()
assert(live(g) == "1" and current == 1, "so does its ✕, and the focus stays where it was")

g, tab = gui_pair()
local a, b = g.rects["wm:pane:1"], g.rects["wm:pane:2"]
a.w, b.x, b.w = 346.5, 453.5, 346.5
local divider = g.view()[1][2]
divider.on_drag({ x = 450, y = 350 })
divider.on_release()
assert(math.abs(g.state.tree.kids[1].w - 1) < 0.001, "resizing at the measured midpoint must not jump")
divider.on_drag({ x = 500, y = 350 })
divider.on_release()
assert(g.state.tree.kids[1].w > 1 and g.state.tree.kids[2].w < 1, "divider drag resizes and persists weights")
print("windows GUI: dragging a tab stacks, splits and reorders with a labelled preview, cancels safely and keeps focus/drafts; ✕ and middle click close; resize uses measured bounds")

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
assert(term_view[2].panel == "term1" and term_view[2].height == 669,
  "terminal content fills its pane below the tabs")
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
assert(live(g) == "[term2 0*]" and current == 0 and total() == 1,
  "escaping a sole terminal puts the existing chat in a tab beside it without allocating a buffer")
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
assert(desk.view()[1][1][2].height == 669, "a chat's column is its pane's height less the tabs")

do
  reset()
  local vm = load(nil, false, "gui", true, 560)
  settle(vm)
  with_mux(vm)
  command(vm, "vsplit")
  assert(live(vm) == "[0 1*]" and vm.view()[1][2].height == 655, "on a phone a split is a tab, and one pane fills the screen")
  local function tab(id) return node_with(vm.view(), "wm:tab:" .. id) end
  assert(tab(2).height == 44 and #tab(2)[1] == 2 and #tab(1)[1] == 1, "44 px tabs, and only the active one has a ✕")
  assert(not tab(1).on_press and not tab(1).on_drag, "touches scroll the strip instead of dragging tabs")
  tab(1).on_click()
  assert(current == 0)
  command(vm, "menu")
  local shade = vm.overlay({ width = 400, height = 800 })
  for _, item in ipairs(shade[1]) do
    assert(not (item.label or ""):find("Split") and not (item.label or ""):find("Arrange"), "the menu leaves out splits")
  end
  assert(vm.overlay({ width = 274, height = 600 })[1].width == 258, "the menu fits a narrow phone")
  assert(vm.raw("esc") and not vm.overlay({ width = 400, height = 800 }), "back presses esc, which closes the menu")
  assert(not vm.raw("esc"), "with no menu open the key goes on")

  vm.width = 800
  vm.view()
  settle(vm)
  vm.keys["main:alt+w t"]()
  assert(live(vm) == "cols([0* 1] term1)" and strips(vm, "gui") == "new chat*|new chat / vim*", "unfolded, two fit")
  vm.keys["panel:alt+w w"]()
  vm.width = 400
  vm.view()
  settle(vm)
  assert(strips(vm, "gui") == "new chat*|new chat|vim" and vm.panels.term1.hidden, "folded, every tab is in one strip")
  vm.keys["main:alt+w 3"]()
  assert(strips(vm, "gui") == "new chat|new chat|vim*" and not vm.panels.term1.hidden)
  vm.keys["panel:alt+w 1"]()
  vm.width = 800
  vm.view()
  settle(vm)
  assert(live(vm) == "cols([0* 1] term1)" and not vm.panels.term1.hidden, "unfolded again, the panes are back")
end
print("windows GUI: one pane at a time on a phone, two when it unfolds")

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
local last = node_with(nested.view(), "wm:tab:4")[1]
last[#last][1].on_click()
local kids = nested.state.tree.kids
assert(kids[1].w == 2 and kids[2].w == 4.5 and kids[3].w == 1.5, "collapse preserves normalized shares")

-- Repeated keys before repaint accumulate instead of rereading stale widths.
local repeated = gui_pair()
repeated.keys["main:alt+w >"]()
repeated.keys["main:alt+w >"]()
assert(math.abs(repeated.state.tree.kids[2].w - (1 + 192 / 993)) < 1e-9)

-- Mouse and keyboard use the same measured pair, even below both minima.
local cramped = gui_pair()
cramped.rects["wm:pane:1"].w, cramped.rects["wm:pane:2"].w = 80, 40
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

-- A sole panel still has a tab and close button in the terminal frontend.
reset()
local tui = load(nil, false, "tui", true)
settle(tui)
tui.keys["main:alt+w t"]()
command(tui, "only")
assert(tui.panels.term1 and bars(tui.bone.ui.layout) == 1)
tui.bone.ui.regions["wm_bar:2"].render({ width = 80 })
tui.events.mouse[1]({ region = "wm_bar:2", action = "down", button = "middle", x = 4, y = 0, col = 5 })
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

  reset()
  vm = load()
  settle(vm)
  command(vm, "vsplit")
  command(vm, "tab")
  assert(live(vm) == "cols(0 [1 2*])")
  command(vm, "tabclose")
  assert(live(vm) == "cols(0 1)" and current == 1, "closing a tab shows the one beside it")
  command(vm, "undo")
  assert(live(vm) == "cols(0 [1 2*])" and current == 2, "undo brings back a closed tab")
  command(vm, "tabclose")
  command(vm, "rotate")
  command(vm, "undo")
  assert(live(vm) == "cols([1 2*] 0)" and current == 2, "in its pane, wherever that went")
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

  reset()
  vm = load()
  settle(vm)
  command(vm, "tab")
  command(vm, "tab")
  assert(live(vm) == "[0 1 2*]")
  command(vm, "side")
  assert(live(vm) == "cols(0 [1 2*])" and total() == 3, "a layout gives tabs panes before it opens new chats")
  print("windows: ready-made layouts")
end

do
  reset()
  local vm = load()
  settle(vm)
  command(vm, "tab")
  command(vm, "pane")
  assert(live(vm) == "cols(0 1)" and current == 1, "a tab moves to a pane of its own")

  local g = gui_pair()
  g.keys["main:alt+w H"]()
  assert(live(g) == "[0 1*]" and current == 1, "the keys stack a tab with the pane beside it")
  g.keys["main:alt+w K"]()
  assert(live(g) == "rows(1 0)" and current == 1, "and split where there is none")
  print("windows: a tab moves between panes")
end

do
  reset()
  local g = load(nil, false, "gui")
  settle(g)
  command(g, "split")
  g.rects["wm:pane:1"], g.rects["wm:pane:2"] = { x = 0, y = 0, w = 1000, h = 350 }, { x = 0, y = 350, w = 1000, h = 350 }
  local function line() return node_with(g.view(), "wm:bar:2") end
  line().on_press({ x = 500, y = 10 })
  line().on_drag({ x = 500, y = 460 })
  line().on_release({ x = 500, y = 110 })
  assert(math.abs(g.state.tree.kids[1].w - 2 * 450 / 700) < 1e-9 and order(g.state.tree) == "0 1",
    "dragging the empty part of a strip resizes the panes it divides")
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
  assert(seen["Split right…"] and seen["New tab…"] and seen["New terminal"], "the menu offers new tabs and panes")
  assert(not seen["Close “new chat”"] and not seen["Fill the window with this pane"] and not seen["Reopen the closed chat"],
    "the menu leaves out what one chat cannot do")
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
  assert(not menu() and g.picker.opts.prompt == "Open in a new tab" and total() == 1, "enter picks the marked row")
  command(g, "menu")
  items()["Split down…"].on_click()
  assert(not menu() and g.picker.opts.prompt == "Open below", "a click picks a row")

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
  assert(seen["Fill the window with this pane"] and seen["Close “term1”"] and not seen["Move this tab to its own pane"]
    and not seen["Show another chat in this tab…"])
  menu().on_key("a")
  assert(items()["Grid"], "arrange opens its own menu")
  menu().on_key("2")
  assert(not menu() and g.state.tree.dir == "rows", "a layout is one key away")
  print("windows: the menu and the new-window chooser")
end

local function placed(vm, width, height)
  local out = { leaves = {}, seps = {} }
  local function walk(node, x, y, w, h)
    local name = type(node) == "table" and node[1] or node
    if type(name) == "string" and not (type(node) == "table" and #node > 1) then
      out.leaves[#out.leaves + 1] = { name = name, x = x, y = y, width = w, height = h }
      return
    end
    if node.cols then
      local each = math.floor((w - #node.cols + 1) / #node.cols)
      for i, k in ipairs(node.cols) do walk(k, x + (i - 1) * (each + 1), y, i == #node.cols and w - (i - 1) * (each + 1) or each, h) end
      return
    end
    local rows = node.rows or node
    local function fixed(k)
      k = type(k) == "table" and k[1] or k
      return type(k) == "string" and not k:find("^chat") and not k:find("^panel:")
    end
    local free, many = h, 0
    for _, k in ipairs(rows) do if fixed(k) then free = free - 1 else many = many + 1 end end
    for _, k in ipairs(rows) do
      local tall = fixed(k) and 1 or math.floor(free / many)
      walk(k, x, y, w, tall)
      y = y + tall
    end
  end
  walk(vm.bone.ui.layout, 0, 0, width, height)
  return out
end
local function tui_mouse(vm, width, height)
  local clock = 0
  vm.bone.now = function() clock = clock + 1000 return clock end
  vm.bone.ui.geometry = function() return placed(vm, width, height) end
  return function(action, x, y, button)
    local ev = { action = action, button = button or "left", x = x, y = y }
    for _, l in ipairs(placed(vm, width, height).leaves) do
      if l.name:find("^wm_bar:") then vm.bone.ui.regions[l.name].render({ width = l.width }) end
      if x >= l.x and x < l.x + l.width and y >= l.y and y < l.y + l.height then ev.region, ev.col = l.name, x - l.x + 1 end
    end
    return vm.events.mouse[1](ev)
  end
end
local function outlined(vm)
  local text = ""
  for _, w in pairs(vm.outline) do for _, line in ipairs(w.lines) do text = text .. (line[1][1] or "") end end
  return text
end

do
  reset()
  local vm = load()
  settle(vm)
  local mouse = tui_mouse(vm, 100, 24)
  command(vm, "vsplit")
  local line = vm.bone.ui.regions["wm_bar:2"].render({ width = 50, spinner = "*" })[1]
  assert(line[2][2] == "WinTabActive" and line[#line][1] == " ⋯ ", "the focused tab stands out, with the menu at the end")
  mouse("down", 47, 0)
  assert(vm.popup and current == 0, "⋯ focuses its pane and opens the menu")
  vm.events.mouse[1]({ popup = "menu", popup_row = 3, action = "move" })
  assert(vm.popup.lines[2][1][2] == "Selection", "the row under the pointer is marked")
  mouse("down", 75, 5)
  assert(not vm.popup and current == 0, "a click outside only closes the menu")

  mouse("down", 4, 0)
  mouse("drag", 75, 12)
  assert(outlined(vm):find("Add as a tab here") and live(vm) == "cols(0 1)", "the preview says what happens and changes nothing")
  mouse("up", 75, 12)
  assert(live(vm) == "[1 0*]" and next(vm.outline) == nil and current == 0, "the centre stacks")
  mouse("down", 17, 0)
  mouse("drag", 3, 0)
  mouse("up", 3, 0)
  assert(live(vm) == "[0* 1]", "a drop on the strip reorders")
  mouse("down", 4, 0)
  mouse("drag", 98, 12)
  assert(outlined(vm):find("Split right"))
  mouse("up", 98, 12)
  assert(live(vm) == "cols(1 0)", "an edge splits")
  mouse("down", 4, 0)
  mouse("up", 4, 0)
  assert(live(vm) == "cols(1 0)" and current == 1, "a click only focuses")
  mouse("down", 61, 0)
  assert(live(vm) == "1" and current == 1 and bars(vm.bone.ui.layout) == 0, "✕ closes its tab")

  command(vm, "tab")
  mouse("down", 4, 0, "right")
  assert(current == 1 and vm.popup and vm.popup.row == 1, "a right click on a tab shows it and opens the menu under it")
  vm.popup.on_key("esc")
  mouse("down", 25, 0)
  assert(live(vm) == "1" and current == 1, "✕ on a tab in the background closes that one")
  command(vm, "tab")
  mouse("down", 24, 0, "middle")
  assert(live(vm) == "1", "a middle click closes the tab under the pointer")
  command(vm, "tab")
  mouse("down", 27, 0)
  assert(vm.picker and vm.picker.opts.prompt == "Open in a new tab", "+ asks what to open")
end
print("windows TUI: tabs stack, reorder, split and close with the mouse")

for _, case in ipairs({ { "tui" }, { "gui" }, { "gui", 560 } }) do
  local front, phone = case[1], case[2]
  local function fresh(running)
    reset()
    local vm = load(nil, false, front, true, phone)
    settle(vm)
    with_mux(vm, running)
    return vm, vm.bone.ui.panel
  end
  local vm, panel = fresh()
  local function one_chat()
    return total() == 1 and current == 0 and (front == "tui" and bars(vm.bone.ui.layout) == 0 or front == "gui" and vm.view().plain)
  end

  vm.keys["main:alt+w c"]()
  assert(vm.picker.opts.prompt == "Open in a new tab")
  vm.picker.opts.on_choice(nil)
  assert(one_chat(), "backing out opens no tab")
  vm.picker.opts.on_choice(vm.picker.items[2])
  assert(panel.focused() == "term1" and total() == 1 and live(vm) == "[0 term1*]", "a tab can hold a terminal")
  assert(strips(vm, front) == "new chat|vim*", "named after what it runs")
  panel.focus(nil)
  assert(vm.panels.term1.hidden and current == 0 and strips(vm, front) == "new chat*|vim", "leaving it shows the chat's tab")
  vm.terminal.toggle()
  assert(panel.focused() == "term1" and not vm.panels.term1.hidden, "and the key comes back to it")
  panel.close("term1")
  assert(one_chat(), "its tab ends with it")

  vm.columns = 60
  vm.geometry = { seps = {}, leaves = { { name = "chat", x = 0, y = 0, width = 60, height = 20 } } }
  vm.keys["main:alt+w t"]()
  assert(live(vm) == "[0 term1*]", "too narrow for two side by side: a tab")
  panel.close("term1")
  command(vm, "tab")
  assert(total() == 2 and live(vm) == "[0 1*]", "/win tab does not ask")

  vm, panel = fresh()
  vm.keys["main:alt+w t"]()
  command(vm, "zoom")
  vm.bone.api.open_session("one")
  assert(live(vm) == (phone and "[1* term1]" or "cols(1 term1)") and current == 1, "a chat picked over a zoomed terminal opens in the chat's pane")
  assert((vm.panels.term1.hidden or false) == (phone ~= nil), "and the terminal stays on screen when two fit")
  vm.terminal.toggle()
  vm.keys["panel:alt+w p"]()
  assert(vm.picker.opts.prompt == "Open in a new tab", "a terminal is never swapped for a chat")
  command(vm, "only")
  assert(live(vm) == "term1")
  vm.bone.api.open_session("two")
  assert(live(vm) == "[term1 2*]" and vm.panels.term1, "a chat picked over a lone terminal gets a tab")

  vm = fresh()
  vm.bone.api.open_session("one")
  command(vm, "tab")
  vm.bone.api.open_session("two")
  for _, s in pairs(buffers) do s.title = s.session_id end
  local kept = phone and "one|vim*|two" or "one*|two / vim*"
  vm.keys["main:alt+w 1"]()
  vm.keys["main:alt+w t"]()
  for _, key in ipairs({ "=", "z", "z" }) do
    vm.keys["panel:alt+w " .. key]()
  end
  assert(strips(vm, front) == kept, "window keys leave every tab its chat")
  assert(vm.state.tree.stack[1].sid == "one" and vm.state.tree.stack[2].sid == "two", "on disk too")
  vm.bone.api.open_session("two")
  vm.bone.api.open_session("one")
  assert(strips(vm, front) == (phone and "one*|vim|two" or "one*|two / vim*"), "picking an open chat goes to its tab")
  local disk = copy(vm.state)
  reset()
  local again = load(disk, false, front, true, phone)
  settle(again)
  assert(live(again, "sid") == "[one* two]" and buffers[current].session_id == "one", "a restart brings the tabs back")

  local running = { term1 = { "vim", "cargo" } }
  vm, panel = fresh(running)
  local function menu()
    if front == "tui" then return vm.popup end
    local shade = vm.overlay({ width = 400, height = 700 })
    return shade and shade[1]
  end
  local function question()
    local m = menu()
    return front == "tui" and m.lines[1][1][1] or front == "gui" and m[1].text
  end
  vm.keys["main:alt+w t"]()
  vm.keys["panel:alt+w q"]()
  assert(question():find("vim, cargo are still running") and vm.panels.term1, "closing names every program that would stop")
  menu().on_key("n")
  assert(not menu() and vm.panels.term1)
  panel.focus(nil)
  command(vm, "only")
  assert(question():find("still running") and vm.panels.term1, "so does closing the others")
  menu().on_key("esc")
  assert(vm.panels.term1)
  vm.terminal.toggle()
  running.term1 = { "vim" }
  command(vm, "close")
  assert(question():find("vim is still running"))
  menu().on_key("y")
  assert(not vm.panels.term1 and live(vm) == "0")
  vm.keys["main:alt+w t"]()
  running.term1 = nil
  command(vm, "close")
  assert(not menu() and not vm.panels.term1, "an idle shell closes at once")

  reset()
  local old = load({ tab = 2, tabs = {
    { sid = "a", w = 1, focus = true },
    { dir = "cols", w = 1, kids = { { sid = "b", w = 3 }, { sid = "c", w = 1, focus = true } } },
    { dir = "rows", w = 1, kids = { { sid = "d", w = 1, focus = true }, { sid = "e", w = 1 } } },
  } }, false, front, true, phone)
  settle(old)
  assert(live(old, "sid") == "cols(b [a c* d e])" and buffers[current].session_id == "c" and not old.state.tabs,
    "layout tabs from before become tabs of the focused pane")
  assert(old.state.tree.kids[1].w == 3)
end
print("windows: terminals keep their tabs, chats keep theirs, closing asks about running programs, old layouts convert")

do
  reset()
  local vm = load(nil, false, "gui", true)
  settle(vm)
  local to
  vm.bone.gui.scroll_info = function() return { offset = 40, max = 100, viewport = 200 } end
  vm.bone.gui.scroll = function(id, at) to = id == "wm:strip:1" and at end
  vm.rects["wm:strip:1"] = { x = 10, y = 0, w = 200, h = 26 }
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
  to = nil
  vm.view(500)
  settle(vm)
  assert(to == 10, "and when the pane changes width")
end

do
  reset()
  local vm = load(nil, false, "gui", true, 560)
  vm.width = 800
  settle(vm)
  command(vm, "tab")
  local to
  vm.bone.gui.scroll_info = function() return { offset = 40, max = 100, viewport = 200 } end
  vm.bone.gui.scroll = function(_, at) to = at end
  vm.rects["wm:area"] = { x = 0, y = 0, w = 800, h = 700 }
  vm.rects["wm:pane:1"] = { x = 0, y = 0, w = 800, h = 700 }
  vm.rects["wm:strip:1"] = { x = 0, y = 0, w = 200, h = 44 }
  vm.rects["wm:tab:1"] = { x = 0, y = 0, w = 130, h = 44 }
  vm.rects["wm:tab:2"] = { x = 130, y = 0, w = 130, h = 44 }
  local function tab() return node_with(vm.view(), "wm:tab:1") end
  vm.view()
  settle(vm)
  tab().on_press()
  tab().on_drag({ x = 60, y = 20 })
  tab().on_drag({ x = 30, y = 20 })
  assert(to == 70 and not node_with(vm.view(), "wm:drop"), "unfolded, a finger along a full strip scrolls it")
  tab().on_release({ x = 30, y = 20 })
  assert(current == 1 and live(vm) == "[0 1*]", "and neither shows nor moves the tab under it")
  tab().on_press()
  tab().on_release({ x = 30, y = 20 })
  assert(current == 0, "a tap shows it")
  tab().on_press()
  tab().on_drag({ x = 60, y = 20 })
  tab().on_drag({ x = 780, y = 350 })
  assert(node_with(vm.view(), "wm:drop")[1].text == "Split right", "pulled out of the strip it is dragged")
  tab().on_release({ x = 780, y = 350 })
  assert(live(vm) == "cols(1 0)")
end
print("windows: on an unfolded phone a full strip scrolls and its tabs still drag out")

do
  reset()
  local vm = load(nil, false, "tui", true)
  settle(vm)
  for _ = 1, 4 do command(vm, "tab") end
  local function row(id)
    local out = {}
    for _, item in ipairs(vm.bone.ui.regions["wm_bar:" .. id].render({ width = 40 })[1]) do out[#out + 1] = item[1] end
    return table.concat(out)
  end
  assert(row(5) == "‹ new chat ✕   new chat ✕  +  ⋯ ", "a strip too long starts later")
  vm.keys["main:alt+w 1"]()
  assert(row(1) == "─ new chat ✕   new chat ✕ ›+  ⋯ ", "and goes back")
end
print("windows: the active tab stays in view")

do
  local g, tab = gui_pair()
  tab(1).on_secondary({ x = 5, y = 20 })
  local menu = g.overlay({ width = 1000, height = 700 })[1]
  assert(current == 0 and menu.left == 105 and menu.top == 60, "a right click on a tab shows it and opens the menu there")
end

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
  assert(#vm.state.tree.kids == 2 and vm.state.tree.kids[1].w == 3, "saved windows come back as they were")
  assert(shown(vm) == "files term-1")
end
print("windows: an update gives terminals their tabs back")
