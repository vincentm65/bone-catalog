-- Run from catalog root: luajit tests/term_gui_test.lua
-- The desktop app's side of the multiplexer (term.mux's node and its mouse
-- handler), with a stand-in bone: what a wheel, a click and the right and
-- middle buttons send to the program in a pane.
package.path = "plugins/term/lua/?.lua;" .. package.path

local COLS, ROWS, CW, CH = 80, 24, 8, 18
local RECT = { x = 4, y = 33, w = COLS * CW, h = ROWS * CH } -- the pane in the window
local writes, handlers, feed = {}, {}, nil
local job = { id = 1 }
function job:write(bytes) writes[#writes + 1] = bytes end
function job:screen() end
function job:status() return {} end
function job:cancel() end

local groups = {
  Normal = { fg = "#cccccc", bg = "#101010" },
  TextSelection = { fg = "#cccccc", bg = "#1d3560" },
}
local hl_get
function hl_get(name)
  local g = groups[name]
  if not g then return hl_get("Normal") end
  local out = g.link and hl_get(g.link) or {}
  for k, v in pairs(g) do
    if k ~= "link" and k ~= "default" then out[k] = type(v) == "number" and tostring(v) or v end
  end
  return out
end
local function hl_set(name, g)
  if g.default and groups[name] then return end
  groups[name] = g
end

local panel
bone = {
  has_capability = function(name) return name == "gui.window_nodes" end,
  hl = { set = hl_set, get = hl_get },
  text = { width = function(s) return #s end },
  job = { start = function(_, opts) feed = opts.on_stdout return job end },
  chat = { session = function() return { cwd = "/project" } end },
  ui = { panel = {
    open = function(spec) panel = spec return spec end,
    get = function() return panel and { info = function() return {} end } end,
    focus = function() end, focused = function() return "terminal" end, close = function() panel = nil end,
  } },
  gui = {
    invalidate = function() end,
    rect = function(id) return id == "term:pane:1" and RECT or nil end,
    window_info = function() return { cell = { w = CW, h = CH } } end,
  },
  on = function(name, fn) handlers[name] = fn return name end, off = function(name) handlers[name] = nil end,
  defer = function() end, plugin = {}, o = { font_size = 14 }, now = function() return 0 end, notify = function() end,
}

local mux = require("term.mux")
mux.setup()
mux.new()
local ctx = { width = COLS * CW + 8, height = ROWS * CH + 4, cell = { w = CW, h = CH }, focused = true }
local function pane()
  local root = panel.node(ctx)
  for _, n in ipairs(root[#root]) do if n.id == "term:pane:1" then return n end end
end
local function sent()
  local out = table.concat(writes, "|")
  writes = {}
  return out
end
-- Window pixels inside cell (col, row) of the pane.
local function px(col, row) return RECT.x + (col - 1) * CW + 3, RECT.y + (row - 1) * CH + 3 end
local function mouse(action, button, col, row, extra)
  local ev = extra or {}
  ev.action, ev.button = action, button
  if col then ev.px, ev.py = px(col, row) end
  return handlers.mouse(ev)
end
pane()
feed("\27[?1002h\27[?1006h")
local box = pane()
assert(box and handlers.mouse, "the desktop app has a mouse handler too")

-- The wheel: a step for each 50 points of the frame's travel, at the cell
-- under the pointer (the wheel's mouse event comes before on_scroll).
local up, down = "\27[<64;10;5M", "\27[<65;10;5M"
assert(not mouse("wheel", "up", 10, 5), "the wheel is left to on_scroll")
box.on_scroll(50); assert(sent() == up)
mouse("wheel", "up", 10, 5); box.on_scroll(150); assert(sent() == up:rep(3), "three lines of travel are three steps")
mouse("wheel", "down", 10, 5); box.on_scroll(-100); assert(sent() == down:rep(2))
-- A trackpad's small travel adds up over frames; turning around starts over.
mouse("wheel", "up", 10, 5); box.on_scroll(20); assert(sent() == "")
mouse("wheel", "up", 10, 5); box.on_scroll(20); assert(sent() == "")
mouse("wheel", "up", 10, 5); box.on_scroll(20); assert(sent() == up)
mouse("wheel", "up", 10, 5); box.on_scroll(40); assert(sent() == up, "the 10 left over counted")
mouse("wheel", "down", 10, 5); box.on_scroll(-45); assert(sent() == "", "the other way: nothing carried")
mouse("wheel", "down", 10, 5); box.on_scroll(-5); assert(sent() == down)
-- A frame sends no more than ten, and travel sideways alone is not a step.
mouse("wheel", "up", 10, 5); box.on_scroll(5000); assert(sent() == up:rep(10))
box.on_scroll(0); assert(sent() == "")
-- With no pointer known it is the middle of the pane, not last frame's cell.
box.on_scroll(50); assert(sent() == "\27[<64;40;12M")
-- A program that does not take the mouse: the steps scroll back, a row each.
local rows = {}
for i = 1, 60 do rows[i] = "line" .. i end
local function top(box_) return box_[1][1].spans[1].text end
feed("\27[?1002l" .. table.concat(rows, "\r\n"))
box = pane()
assert(top(box) == "line37")
box.on_scroll(100); assert(sent() == "" and top(pane()) == "line35")
box.on_scroll(-50); assert(top(pane()) == "line36")
box.on_scroll(-50); assert(top(pane()) == "line37")
bone.o.wheel_speed = 1.6
box.on_scroll(240); assert(top(pane()) == "line34", "a notch is three rows at any wheel speed")
box.on_scroll(-240); assert(top(pane()) == "line37")
bone.o.wheel_speed = nil
feed("\27[?1049h")
box = pane()
box.on_scroll(150); assert(sent() == ("\27[A"):rep(3), "the wheel is arrow keys on the alternate screen")
box.on_scroll(-50); assert(sent() == "\27[B")
feed("\27[?1049l\27[?1002h")
box = pane()

-- The left button is the pane's own: a release names its button.
box.on_press({ x = 9 * CW + 2, y = 4 * CH + 2 }); assert(sent() == "\27[<0;10;5M")
box.on_release({ x = 9 * CW + 2, y = 4 * CH + 2 }); assert(sent() == "\27[<0;10;5m")
box.on_press({ x = 9 * CW + 2, y = 4 * CH + 2 })
box.on_drag({ x = RECT.x + 15 * CW + 2, y = RECT.y + 4 * CH + 2 })
box.on_release({ x = 15 * CW + 2, y = 4 * CH + 2 })
assert(sent() == "\27[<0;10;5M|\27[<32;16;5M|\27[<0;16;5m")
assert(not mouse("down", "left", 10, 5) and sent() == "", "the mouse handler leaves the left button to the nodes")

-- The right and middle buttons of a program that takes the mouse: press,
-- drag and release, the release where the pointer last was in the pane.
assert(mouse("down", "right", 10, 5) and sent() == "\27[<2;10;5M")
assert(mouse("drag", "right", 12, 7) and sent() == "\27[<34;12;7M")
assert(handlers.mouse({ action = "up", button = "right", px = 0, py = 0 }) and sent() == "\27[<2;12;7m")
assert(not mouse("up", "right", 12, 7) and sent() == "", "a release with nothing held is not the program's")
-- Another button's release while one is held is not that one's.
assert(mouse("down", "right", 10, 5) and not mouse("up", "left", 10, 5) and sent() == "\27[<2;10;5M")
assert(mouse("up", "right", 10, 5) and sent() == "\27[<2;10;5m")
assert(mouse("down", "middle", 3, 2) and mouse("up", "middle", 3, 2) and sent() == "\27[<1;3;2M|\27[<1;3;2m")
-- Not over a pane, under a popup, or a program that does not take the mouse: bone's own click.
assert(not handlers.mouse({ action = "down", button = "right", px = 1, py = 1 }) and sent() == "")
assert(not mouse("down", "right", 10, 5, { popup = 7 }) and sent() == "")
feed("\27[?1002l"); pane()
assert(not mouse("down", "right", 10, 5) and not mouse("down", "middle", 10, 5) and sent() == "")

local copied
bone.clipboard = { copy = function(text) copied = text end }
box = pane()
assert(top(box) == "line37")
box.on_scroll(500); box = pane()
assert(top(box) == "line27")
rows[61], rows[62] = "line61", "line62"
feed("\r\nline61\r\nline62")
box = pane()
assert(top(box) == "line27", "scrolled back, new output does not move the view")
box.on_press({ x = 1, y = 1 })
box.on_drag({ x = RECT.x + 6 * CW - 2, y = RECT.y + 1 })
rows[63] = "line63"
feed("\r\nline63")
box = pane()
box.on_release({ x = 1, y = 1 })
assert(copied == "line27", "a selection stays on its text")
box.on_scroll(-500); box.on_scroll(-500); box = pane()
assert(top(box) == "line40")
box.on_press({ x = 1, y = 23 * CH + 1 })
for _ = 1, 10 do box.on_drag({ x = RECT.x + 1, y = RECT.y - 5 }) box = pane() end
box.on_release({ x = 1, y = 1 })
assert(copied == table.concat(rows, "\n", 30, 62) .. "\nl", "a selection taller than the screen copies all of it")

feed("\27[2J\27[Hab\27[31mcd\27[0;1;42mef\27[0;7mgh\27[0m\27[2;1H")
panel.on_key("x")
local row = pane()[1]
assert(row[1].spans[1].hl == nil and row[1].bg == nil)
assert(#row[1].spans == 2 and row[1].spans[2].hl == "@termtext/1/-/", "with nothing set, bone's own colors")
assert(row[2].spans[1].hl == "@termtext/-/2/b" and row[2].bg == "@termtext/-/2/b")
assert(hl_get(row[3].bg).bg == "#cccccc" and hl_get(row[3].spans[1].hl).fg == "#101010")
assert(pane()[2][1].bg == "#cccccc" and panel.node(ctx).bg == nil)
ctx.focused = false
local outline = pane()[2][1][2]
assert(outline.border == 1 and outline.border_color == "#cccccc", "the cursor is an outline without the keyboard")
ctx.focused = true
hl_set("TermNormal", { fg = "#dddddd", bg = "#000000" })
hl_set("TermColor1", { fg = "#c50f1f" })
hl_set("TermCursor", { fg = "#0c0c0c", bg = "#ffffff" })
hl_set("TermSelection", { reverse = true })
row = pane()[1]
assert(hl_get(row[1].spans[1].hl).fg == "#dddddd" and row[1].bg == nil)
assert(hl_get(row[1].spans[2].hl).fg == "#c50f1f")
assert(hl_get(row[2].bg).bg == "2" and hl_get(row[2].bg).bold)
assert(pane()[2][1].bg == "#ffffff" and panel.node(ctx).bg == "#000000")
box = pane()
box.on_press({ x = 2 * CW + 1, y = 1 })
box.on_drag({ x = RECT.x + 4 * CW - 2, y = RECT.y + 1 })
row = pane()[1]
assert(hl_get(row[2].bg).bg == "#c50f1f" and hl_get(row[2].spans[1].hl).fg == "#000000", "a selection swaps the colors")
print("term gui tests passed: colors, wheel steps/position/carry/cap/scrollback/alternate screen, left release, right and middle buttons, view and selection under output")
