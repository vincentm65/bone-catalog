-- Run from catalog root: luajit tests/term_tui_test.lua
-- The terminal's side of the multiplexer (term.mux's render and its mouse
-- handler), with a stand-in bone: selecting, copying, colors and the cursor.
package.path = "plugins/term/lua/?.lua;" .. package.path

local COLS, ROWS, LEFT, TOP = 40, 10, 5, 20
local writes, handlers, copied, time, feed = {}, {}, nil, 0, nil
local rows = {}
for i = 1, 30 do rows[i] = "line" .. i .. "\27[31m red\27[0m" end
local job = { id = 1 }
function job:write(bytes) writes[#writes + 1] = bytes end
function job:screen() end
function job:status() return {} end
function job:cancel() end

local groups = { Normal = {} }
local function hl_get(name)
  local g = groups[name] or groups.Normal
  local out = g.link and hl_get(g.link) or {}
  for k, v in pairs(g) do
    if k ~= "link" and k ~= "default" then out[k] = type(v) == "number" and tostring(v) or v end
  end
  return out
end
local function hl_set(name, g)
  if g.default and groups[name] then return end
  for _, c in ipairs({ g.fg or 0, g.bg or 0 }) do
    assert(tonumber(c) or c:match("^#%x%x%x%x%x%x$"), "unknown color " .. tostring(c))
  end
  groups[name] = g
end

local panel
bone = {
  hl = { set = hl_set, get = hl_get },
  text = { width = function(s) return #s end },
  job = { start = function(_, opts) feed = opts.on_stdout return job end },
  chat = { session = function() return { cwd = "/project" } end },
  clipboard = { copy = function(text) copied = text end },
  ui = {
    refresh = function() end, refresh_in = function() end,
    panel = {
      open = function(spec) panel = spec return spec end,
      get = function() return panel and { info = function() return {} end } end,
      focus = function() end, focused = function() return "terminal" end, close = function() panel = nil end,
    },
  },
  on = function(name, fn) handlers[name] = fn return name end, off = function(name) handlers[name] = nil end,
  defer = function() end, plugin = {}, o = {}, now = function() return time end, notify = function() end,
}

local mux = require("term.mux")
mux.setup()
mux.new()
local ctx = { width = COLS, height = ROWS, focused = true }
local function draw() return panel.render(ctx) end
local function text(row)
  local out = {}
  for _, item in ipairs(row) do out[#out + 1] = item[1] end
  return table.concat(out)
end
local function look(row, col)
  local x = 1
  for _, item in ipairs(row) do
    if col < x + #item[1] then return item[2] and hl_get(item[2]) or {}, item[2] end
    x = x + #item[1]
  end
end
local function mouse(action, col, row, button)
  local ev = { action = action, button = button or "left", x = LEFT + col - 1, y = TOP + row }
  if row >= 1 and row <= ROWS and col >= 1 and col <= COLS then
    ev.panel, ev.panel_line, ev.panel_col = panel.id, row, col
  end
  return handlers.mouse(ev)
end
local function sent()
  local out = table.concat(writes, "|")
  writes = {}
  return out
end

draw()
feed(table.concat(rows, "\r\n"))
local lines = draw()
assert(text(lines[1]):match("^line21 red +$") and #text(lines[1]) == COLS)
assert(lines[1][1][2] == "Normal" and lines[1][2][2] == "@termtext/1/-/", "with nothing set, bone's own colors")
local _, name = look(lines[ROWS], 11)
assert(name == "TermCursor" and hl_get(name).reverse)
ctx.focused = false
assert(look(draw()[ROWS], 11).underline, "the cursor is underlined without the keyboard")
ctx.focused = true

assert(mouse("down", 3, 1) and mouse("drag", 8, 1))
lines = draw()
assert(not look(lines[1], 2).reverse and look(lines[1], 3).reverse)
assert(look(lines[1], 8).reverse and look(lines[1], 8).fg == 1 or look(lines[1], 8).fg == "1")
assert(not look(lines[1], 9).reverse and not look(lines[2], 1).reverse)
assert(mouse("up", 8, 1) and copied == "ne21 r" and sent() == "")
copied = nil
panel.on_key("ctrl+c")
assert(copied == "ne21 r" and sent() == "", "ctrl+c copies a selection")
panel.on_key("ctrl+c")
assert(sent() == "\3", "and interrupts without one")

copied, time = nil, 1000
for _ = 1, 2 do mouse("down", 2, 3) mouse("up", 2, 3) end
assert(copied == "line23", "a double click is a word")
mouse("down", 2, 3) mouse("up", 2, 3)
assert(copied == "line23 red", "a triple click is a line")
time, copied = 2000, nil
mouse("down", 2, 3) mouse("up", 2, 3)
assert(copied == nil and not look(draw()[3], 2).reverse, "a click alone ends it")

mouse("down", 4, 2)
for _ = 1, 5 do assert(mouse("drag", 1, -3)) draw() end
assert(text(draw()[1]):match("^line16 "), "past the top scrolls back")
feed("\r\nline31")
draw()
assert(mouse("up", 1, -3), "a release outside the panel ends the selection")
assert(copied == "line16 red\nline17 red\nline18 red\nline19 red\nline20 red\nline21 red\nline")
assert(not mouse("drag", 5, 5) and not mouse("up", 5, 5), "a drag from elsewhere is not the terminal's")
panel.on_key("x") sent()

feed("\27[?1002h\27[?1006h"); draw()
mouse("down", 3, 2) mouse("drag", 6, 4) mouse("drag", 6, -5) mouse("up", 99, -5)
assert(sent() == "\27[<0;3;2M|\27[<32;6;4M|\27[<32;6;1M|\27[<0;6;1m", "the program gets its drag to the end")
mouse("down", 3, 2, "right") mouse("up", 3, 2, "right")
assert(sent() == "\27[<2;3;2M|\27[<2;3;2m")
feed("\27[?1002l"); draw()

hl_set("TermNormal", { fg = "#cccccc", bg = "#000000" })
hl_set("TermColor1", { fg = "#c50f1f" })
hl_set("TermSelection", { fg = "#111111", bg = "#eeeeee" })
lines = draw()
assert(look(lines[1], 1).fg == "#cccccc" and look(lines[1], 8).fg == "#c50f1f")
assert(look(lines[1], COLS).bg == "#000000", "the background fills the pane")
mouse("down", 8, 1) mouse("drag", 9, 1)
local sel = look(draw()[1], 8)
assert(sel.fg == "#111111" and sel.bg == "#eeeeee" and not sel.reverse)
print("term tui tests passed: selection, copy, clicks, drags past the panel, program mouse, colors, cursor")
