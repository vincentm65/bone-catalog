package.path = "plugins/term/lua/?.lua;" .. package.path

local S

local function copy(v)
  if type(v) ~= "table" then
    assert(type(v) ~= "function" and type(v) ~= "userdata", "only plain data crosses a reload")
    return v
  end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

local function start(opts)
  for _, name in ipairs({ "term.mux", "term.host", "term.screen", "term.vt", "bone.ui.terminal" }) do package.loaded[name] = nil end
  package.loaded["phone.remote"] = opts.remote and { machine = function() return {} end } or nil
  S = { panels = {}, events = {}, jobs = opts.jobs or {}, commands = {}, keys = {}, notices = {}, groups = {}, system = {},
    deferred = {}, handlers = 0, redraws = 0 }
  local s = S
  local panel = {}
  bone = {
    has_capability = function(name) return name == "gui.window_nodes" and opts.gui or false end,
    o = {}, now = function() return 0 end,
    text = { width = function(text)
      local n = 0
      for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + (ch == "界" and 2 or 1) end
      return n
    end },
    json = { decode = function(line)
      assert(line:sub(1, 1) == "{" and line:sub(-1) == "}", "a whole line")
      return { program = line:match('"program": "([^"]*)"'), cwd = line:match('"cwd": "([^"]*)"') }
    end },
    hl = {
      set = function(name, spec) if not (spec.default and s.groups[name]) then s.groups[name] = spec end end,
      get = function(name)
        local g = s.groups[name]
        while g and g.link do g = s.groups[g.link] end
        return g
      end,
    },
    chat = { session = function() return { cwd = "/project space" } end },
    notify = function(text) s.notices[#s.notices + 1] = text end,
    clipboard = { copy = function(text) s.copied = text end },
    defer = function(_, fn) s.deferred[#s.deferred + 1] = fn end,
    system = function(cmd, fn)
      assert(type(cmd) == "string", "bone.system takes a string")
      s.system[#s.system + 1] = { cmd = cmd, fn = fn }
    end,
    on = function(name, fn) s.handlers = s.handlers + 1 s.events[s.handlers] = { name = name, fn = fn } return s.handlers end,
    off = function(id) s.events[id] = nil end,
    cmd = { create = function(name, fn) s.commands[name] = fn end },
    keymap = { set = function(key, fn) s.keys[key] = fn end },
    plugin = {
      on_shutdown = function(fn) s.shutdown = fn end,
      carry = function(fn) s.carry = fn end,
      carried = function() return opts.carried end,
    },
    gui = { invalidate = function() s.redraws = s.redraws + 1 end, rect = function() end, window_info = function() return {} end },
    ui = { panel = panel, refresh_in = function() end },
    job = {},
  }
  bone.hl.set("Normal", { fg = "#eeeeee", bg = "#000000" })
  function bone.job.start(cmd, o)
    if s.fail then error("start failed") end
    local job = { id = #s.jobs + 1, cmd = cmd, opts = o, writes = {}, cancelled = 0 }
    function job:write(bytes) self.writes[#self.writes + 1] = bytes end
    function job:screen(size) self.size = size end
    function job:status() return { pid = self.pid } end
    function job:cancel()
      self.cancelled = self.cancelled + 1
      self.opts.on_exit({ code = 99 })
    end
    s.jobs[job.id] = job
    return job
  end
  function bone.job.adopt(id, o)
    local job = s.jobs[id]
    if job then job.opts = o end
    return job
  end
  function panel.get(id) return s.panels[id] end
  function panel.focus(id)
    s.focused = id
    for _, e in pairs(s.events) do if e.name == "focus/changed" then e.fn({ panel = id }) end end
  end
  function panel.focused() return s.focused end
  function panel.open(spec)
    local p = { spec = spec }
    function p:show() end
    function p:info() return { col = 1, hidden = p.hidden } end
    s.panels[spec.id] = p
    return p
  end
  function panel.close(id)
    local p = s.panels[id]
    s.panels[id] = nil
    if s.focused == id then s.focused = nil end
    p.spec.on_close(p)
  end
  dofile("plugins/term/ui.lua")
end

local function panel() return S.panels[S.focused or "term-1"] end
local function title() return package.loaded["term.mux"].title(S.focused or "term-1") end
local function key(name) return panel().spec.on_key(name) end
local function draw(w, h) return panel().spec.render({ width = w or 40, height = h or 10, focused = true }) end
local function open(args) S.commands.term({ args = args or "" }) draw() return S.jobs[#S.jobs] end
local function text(line)
  local out = {}
  for _, item in ipairs(line) do out[#out + 1] = item[1] end
  return (table.concat(out):gsub("%s+$", ""))
end
local function group_of(line, word)
  for _, item in ipairs(line) do if item[1] == word then return S.groups[item[2]] end end
  error("no " .. word .. " in " .. text(line))
end
local function mouse(action, col, line)
  for _, e in pairs(S.events) do
    if e.name == "mouse" then
      return e.fn({ panel = S.focused or "term-1", action = action, button = "left", panel_line = line, panel_col = col, x = col, y = line })
    end
  end
end
local function last(job) return job.writes[#job.writes] end

start({})
assert(#S.jobs == 0 and next(S.panels) == nil, "nothing starts by itself")
local j = open()
assert(S.focused == "term-1" and type(j.cmd) == "table" and j.opts.cwd == "/project space")
assert(j.opts.pty.width == 40 and j.opts.pty.height == 10, "the program starts at the size drawn")
assert(j.opts.env.COLORTERM == "truecolor")
j.opts.on_stdout("hi\r\n\27[31mred\27[0m \27[9mgone\27[0m\r\n")
local lines = draw()
assert(j.size == nil, "nothing to resize")
assert(title() == "project space" and text(lines[1]) == "hi")
assert(group_of(lines[2], "red").fg == 1 and group_of(lines[2], "gone").strikethrough)
assert(key("a") and last(j) == "a" and key("up") and last(j) == "\27[A")
local writes = #j.writes
j.opts.on_stdout("\27[6n\27[c")
assert(#j.writes == writes, "bone answers these itself for a pty")
j.opts.on_stdout("\27[18t")
assert(last(j) == "\27[8;10;40t")

j.pid = tonumber(io.open("/proc/self/stat"):read("*n"))
for _, fn in ipairs(S.deferred) do fn() end
assert(S.system[1].cmd == "readlink /proc/" .. j.pid .. "/cwd")
S.system[1].fn({ code = 0, stdout = "/project space/inner\n" })
key("alt+\\")
assert(#S.jobs == 1 and key("l") and key("s"), "typed before the split is drawn")
assert(text(draw()[1]):find("│", 1, true))
local k = S.jobs[2]
assert(k.opts.cwd == "/project space/inner" and last(k) == "ls")
assert(j.size.width == 20 and k.opts.pty.width == 19, "a split shares the width")
k.opts.on_exit({ code = 0 })
assert(k.cancelled == 1 and not text(draw()[1]):find("│", 1, true) and j.size.width == 40)

for i = 1, 30 do j.opts.on_stdout("n" .. i .. "\r\n") end
lines = draw()
local at
for i, line in ipairs(lines) do if text(line) == "n25" then at = i end end
assert(mouse("down", 1, at) and mouse("drag", 3, at))
j.opts.on_stdout("x\r\nx\r\nx\r\n")
assert(mouse("up", 3, at) and S.copied == "n25", "output that is not drawn yet does not move the copy")

S.fail = true
open()
S.fail = false
S.deferred[#S.deferred]()
assert(S.notices[1]:find("start failed", 1, true))
assert(next(S.panels) == "term-1" and next(S.panels, "term-1") == nil, "a failed start leaves nothing")
local spec = panel().spec
S.shutdown()
assert(j.cancelled == 1 and k.cancelled == 1 and next(S.panels) == nil and next(S.events) == nil)
j.opts.on_stdout("late")
assert(spec.on_key("x") == false and #spec.render({ width = 40, height = 10 }) == 0 and #S.notices == 1)
S.shutdown()

start({})
j = open("false now")
assert(j.cmd == "false now")
local function programs() return table.concat(package.loaded["term.mux"].programs(S.focused or "term-1"), " ") end
j.opts.on_stdout("output")
assert(programs() == "false", "a command of its own is running")
j.opts.on_exit({ code = 3 })
assert(programs() == "", "until it ends")
assert(S.notices[1] == "false exited with 3")
lines = draw()
assert(text(lines[1]) == "output" and text(lines[10]):find("exited 3", 1, true))
assert(key("enter") and next(S.panels) == nil and #j.writes == 0)
S.shutdown()

start({ remote = true })
j = open()
assert(j.cmd[1] == "python3" and j.cmd[4] == "10" and j.cmd[5] == "40" and j.opts.stdin and not j.opts.pty)
draw(30, 8)
assert(last(j) == "r 8 30\n")
key("a")
assert(last(j) == "d 1\na")
j.opts.on_stdout("\27[6n")
assert(last(j) == "d 6\n\27[1;1R", "nothing else answers for a program on the computer")
j.opts.on_stderr('{"program": null, "cw')
j.opts.on_stderr('d": "/home/me/work"}\n{"program": "vim", "cwd": "/home/me/work"}\n{"prog')
assert(title() == "vim")
j.opts.on_stderr('ram": null, "cwd": "/home/me/work"}\n')
assert(title() == "work")
assert(#S.system == 0, "the phone's own /proc says nothing about the computer")
local dead = open()
dead.opts.on_exit({ code = 127 })
assert(S.notices[1]:find("python3", 1, true))
S.shutdown()

start({ remote = true })
j = open()
assert(programs() == "", "a shell at its prompt runs nothing")
j.opts.on_stderr('{"program": "vim", "cwd": "/home/me/work"}\n')
key("alt+\\")
draw()
assert(title() ~= "vim" and programs() == "vim", "a program in a split without the keyboard counts")
S.jobs[2].opts.on_stderr('{"program": "cargo", "cwd": "/home/me/work"}\n')
assert(programs() == "vim cargo")
S.shutdown()

for _, remote in ipairs({ false, true }) do
  start({ remote = remote })
  j = open()
  draw()
  j.opts.on_stdout("before \27[1;32mgreen")
  local carried, jobs = copy(S.carry()), S.jobs
  start({ remote = remote, carried = carried, jobs = jobs })
  assert(#S.jobs == 1 and j.cancelled == 0 and S.focused == "term-1")
  j.opts.on_stdout("er\27[0m after")
  lines = draw()
  assert(text(lines[1]) == "before greener after", text(lines[1]))
  assert(group_of(lines[1], "greener").bold)
  key("b")
  assert(last(j) == (remote and "d 1\nb" or "b"))
  S.shutdown()
  assert(j.cancelled == 1)
end

local function span(node, word)
  for _, s in ipairs(node.spans or {}) do if s.text == word then return s, node end end
  for _, kid in ipairs(node) do
    local s, n = span(kid, word)
    if s then return s, n end
  end
end

local attached
package.loaded["bone.nodes.window"] = { attach_panel = function(id) attached = id end }
start({ gui = true })
open()
assert(attached == "term-1" and panel().spec.title == false, "its window has the name")
local moved, programs = copy(S.carry()), S.jobs
package.loaded["bone.nodes.window"] = nil
start({ gui = true, carried = moved, jobs = programs })
assert(panel().spec.title == false, "windows takes it back after a reload")
S.shutdown()

start({ gui = true })
j = open()
assert(panel().spec.title == "terminal", "docked, it names itself")
local function node() return panel().spec.node({ width = 408, height = 215, cell = { w = 8, h = 18 }, focused = true }) end
j.opts.on_stdout("\27[9mgone\27[0m \27[7mback\27[0m 界z\r\n")
local root = node()
assert(j.size.width == 50 and j.size.height == 11)
assert(span(root, "gone").strike, "the desktop takes strikethrough from the text, not the group")
local s, box = span(root, "back")
assert(S.groups[s.hl].fg == "#000000" and S.groups[box.bg].bg == "#eeeeee")
s, box = span(root, "界")
assert(box.width == 16 and span(root, "z"))
j.opts.on_stdout("\27[31mone\27[32mtwo\27[0m\r\n")
root = node()
local _, first = span(root, "one")
local _, second = span(root, "two")
assert(first == second and first.width == 48, "colors side by side share a node")
local redraws = S.redraws
j.opts.on_stdout("seen")
assert(S.redraws > redraws)
open("htop")
assert(S.focused == "term-1" and not S.panels["term-2"] and #S.jobs == 2, "docked, the next one is a split")
key("alt+x")
assert(S.jobs[2].cancelled == 1 and S.panels["term-1"] and j.cancelled == 0)
package.loaded["bone.nodes.window"] = { attach_panel = function(id) attached = id end }
open("htop")
assert(S.focused == "term-3" and attached == "term-3" and S.panels["term-1"], "with windows, each has a panel")
package.loaded["bone.nodes.window"] = nil
S.panels["term-1"].hidden = true
redraws = S.redraws
j.opts.on_stdout("unseen")
assert(S.redraws == redraws, "a terminal out of sight draws nothing")
S.panels["term-1"].hidden = nil
local toggle = S.keys["ctrl+]"]
toggle()
assert(S.focused == nil)
toggle()
assert(S.focused == "term-3", "the key goes back to the last one")
bone.ui.panel.focus("term-1")
toggle()
toggle()
assert(S.focused == "term-1")
bone.ui.panel.focus("term-3")
key("alt+x")
assert(S.jobs[3].cancelled == 1 and not S.panels["term-3"] and S.panels["term-1"] and j.cancelled == 0)
j.opts.on_stdout("\27[?1004h")
bone.ui.panel.focus("term-1")
node()
assert(last(j) == "\27[I")
toggle()
assert(last(j) == "\27[O", "the program hears it lost the keyboard, drawn or not")
key("alt+\\")
key("alt+z")
node()
assert(S.jobs[4].opts.pty.width == 50 and title():find("zoomed", 1, true), "a zoomed pane says so in the name")
key("alt+x")
S.shutdown()
assert(next(S.panels) == nil and next(S.events) == nil and j.cancelled == 1)

local function later()
  local list = S.deferred
  S.deferred = {}
  for _, fn in ipairs(list) do fn() end
end
local function back()
  key("esc")
  for _, e in pairs(S.events) do if e.name == "phone/back" then e.fn({}) end end
  later()
end
attached = nil
package.loaded["bone.nodes.window"] = { side_by_side = 560, attach_panel = function(id) attached = id end }
start({ gui = true })
j = open()
assert(attached == "term-1" and panel().spec.dock ~= "right", "a window on a phone too")
key("esc")
assert(last(j) == "\27")
key("ctrl+]")
assert(S.focused == nil and S.panels["term-1"], "the key leaves the window where it is")
S.shutdown()

package.loaded["bone.nodes.window"] = { side_by_side = 560 }
start({ gui = true })
j = open()
assert(panel().spec.dock == "right", "a side panel is the whole screen on a phone")
local function away(how)
  assert(next(S.panels) == nil and S.focused == nil and j.cancelled == 0, how .. " leaves the shell running")
end
key("ctrl+]")
away("the key")
redraws = S.redraws
j.opts.on_stdout("meanwhile\r\n")
assert(S.redraws == redraws, "a closed terminal draws nothing")
S.commands.term({ args = "" })
assert(#S.jobs == 1 and S.focused == "term-1" and text(draw()[1]) == "meanwhile", "the same shell comes back")
node()[1][1].on_click()
away("a tap")
S.keys["alt+`"]()
writes = #j.writes
back()
away("the back button")
assert(#j.writes == writes, "back is not a key for the program")
local kept, running = copy(S.carry()), S.jobs
start({ gui = true, carried = kept, jobs = running })
away("a reload")
S.commands.term({ args = "" })
assert(#S.jobs == 1 and text(draw()[1]) == "meanwhile")
key("esc")
later()
assert(last(j) == "\27" and S.panels["term-1"], "esc itself is the program's")
key("esc")
key("x")
assert(j.writes[#j.writes - 1] == "\27" and last(j) == "x", "in the order typed")
local function pane() return node()[3][1] end
j.opts.on_stdout("\27[2J\27[Hone two three")
assert(not pane().on_drag and not pane().on_press, "a swipe scrolls")
pane().on_secondary({ x = 5 * 8, y = 1 })
assert(S.copied == "two", "a long press takes the word")
bone.gui.rect = function() return { x = 0, y = 0, w = 400, h = 180 } end
pane().on_press({ x = 0, y = 1 })
pane().on_drag({ x = 9 * 8, y = 1 })
pane().on_release({ x = 9 * 8, y = 1 })
assert(S.copied == "two three", "then a drag goes on from it")
pane().on_press({ x = 0, y = 1 })
pane().on_release({ x = 0, y = 1 })
assert(not pane().on_drag and S.copied == "two three", "a tap lets it go")
j.opts.on_stdout("\27[?1000h\27[?1006h")
pane().on_click({ x = 0, y = 1 })
assert(j.writes[#j.writes - 1] == "\27[<0;1;1M" and last(j) == "\27[<0;1;1m", "a tap is a click for the program")
S.commands.term({ args = "close" })
assert(j.cancelled == 1 and next(S.panels) == nil, "/term close ends the shell")
S.shutdown()
package.loaded["bone.nodes.window"] = nil

print("term_mux_test: ok")
