package.path = "plugins/canvas/lua/?.lua;" .. package.path

local function chars(s)
  local out = {}
  for ch in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = ch end
  return out
end

local function width(s) return #chars(s) end

local function clip(spans, w)
  local out, used = {}, 0
  for _, s in ipairs(spans) do
    local cs = chars(s[1])
    local take = math.min(#cs, w - used)
    if take <= 0 then break end
    out[#out + 1] = { table.concat(cs, "", 1, take), s[2] }
    used = used + take
  end
  return out
end

local function wrap(spans, w)
  local lines, line, used = {}, {}, 0
  for _, s in ipairs(spans) do
    for _, ch in ipairs(chars(s[1])) do
      if used == w then
        lines[#lines + 1], line, used = line, {}, 0
      end
      line[#line + 1] = { ch, s[2] }
      used = used + 1
    end
  end
  lines[#lines + 1] = line
  return lines
end

local tools, rpcs, notes, queued = {}, {}, {}, {}
local session = { session_id = "s1" }
bone = {
  json = {
    null = setmetatable({}, { __tostring = function() return "null" end }),
    encode = function(v)
      if type(v) == "table" then
        local parts = {}
        for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(x) end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
      end
      return tostring(v)
    end,
  },
  hl = { set = function() end, get = function() return { fg = "#5577aa" } end },
  state = {
    store = {},
    load = function(name) return bone.state.store[name] or {} end,
    save = function(name, t) bone.state.store[name] = t end,
  },
  clipboard = { copy = function(text) bone.copied = text end },
  api_info = function() return { os = "linux" } end,
  system = function(cmd, _, cb) bone.ran = cmd if cb then cb({ code = 0 }) end end,
  text = {
    width = width,
    clip = clip,
    truncate = function(s, w) return table.concat(chars(s), "", 1, math.min(#chars(s), w)) end,
    wrap = wrap,
    edit = function(v, k)
      if k == "backspace" then return v:sub(1, -2) end
      if #k == 1 then return v .. k end
    end,
  },
  ui = { markdown = function(text) return { { { text, "Normal" } } } end },
  tool = { register = function(spec) tools[spec.name] = spec end },
  rpc = { register = function(name, fn) rpcs[name] = fn end, call = function() end },
  chat = { session = function() return session end },
  notify = function(msg) notes[#notes + 1] = msg end,
  request = function(method, params) queued[#queued + 1] = { method, params } end,
  now = function() return 0 end,
  sleep = function() return true end,
  defer = function() end,
}

dofile("plugins/canvas/core.lua")
local run = tools.canvas.run

local ok = run({ id = "t", blocks = { { type = "text", text = "hi" } } }, {})
assert(ok:find('Showed canvas "t" in the chat', 1, true), ok)
assert(run({ id = "t", place = "panel", blocks = { { type = "divider" } } }, {}):find("in the sidebar", 1, true))
local function refused(args, want)
  local res, err = run(args, {})
  assert(res == nil and err and err:find(want, 1, true), tostring(err) .. " / want " .. want)
end
refused({ id = "bad id!", blocks = { { type = "text" } } }, "id must be")
refused({ id = "t", blocks = {} }, "non-empty")
refused({ id = "t", place = "window", blocks = { { type = "text" } } }, "place must be")
refused({ id = "t", blocks = { { type = "widget" } } }, "blocks[1].type must be one of")
refused({ id = "t", blocks = { { type = "slider" } } }, "needs a key")
refused({ id = "t", blocks = { { type = "chart", chart = "radar" } } }, "bar, column, line, area, spark or pie")
refused({ id = "t", blocks = { { type = "row", blocks = { { type = "nope" } } } } }, "blocks[1].blocks[1].type")
refused({ id = "t", blocks = { { type = "text" } }, refresh = { every = 2 } }, "refresh needs a command")
assert(rpcs["canvas.submit"]({ call_id = "c1", state = { a = 1 } }).ok)

local model = require("canvas.model")
local st = { a = { b = 2 }, name = "Vince", list = { 10, 20 } }
assert(model.get(st, "a.b") == 2 and model.get(st, "list.2") == 20 and model.get(st, "x.y") == nil)
model.set(st, "p.q", 5)
assert(st.p.q == 5)
assert(model.text("Hello, {name}! {a.b} {missing}", st) == "Hello, Vince! 2 {missing}")
assert(model.num(48200) == "48.2k" and model.num(1284) == "1284" and model.num(3.5) == "3.5" and model.num(2e6) == "2M")
local lo, hi, ticks = model.ticks(0, 340, 4)
assert(lo == 0 and hi == 400 and #ticks == 5 and ticks[2] == 100, "axis ticks land on round numbers")
assert(model.visible({ when = "name" }, st) and not model.visible({ when = "!name" }, st))
assert(model.visible({ when = { name = "Vince" } }, st) and not model.visible({ when = { name = "x" } }, st))
assert(model.truthy(true) and not model.truthy(0) and not model.truthy("") and not model.truthy(bone.json.null))

local c = model.observe({ id = "call1", index = 3, done = true, arguments = {
  id = "card", title = "Card", state = { count = 0, on = false, size = "M", tags = {} },
  blocks = { { type = "text", text = "x" } },
} })
assert(c and c.key == "s1|card" and c.place == "chat" and c.index == 3)
model.press(c, { add = { count = 2 }, toggle = "on", set = { size = "L" } })
assert(c.state.count == 2 and c.state.on == true and c.state.size == "L")
model.choose(c, { key = "tags", multiple = true }, "fast")
model.choose(c, { key = "tags", multiple = true }, "cheap")
model.choose(c, { key = "tags", multiple = true }, "fast")
assert(#c.state.tags == 1 and c.state.tags[1] == "cheap")
model.slide(c, { key = "budget", min = 0, max = 100, step = 10 }, 47)
assert(c.state.budget == 50)
model.slide(c, { key = "budget", min = 0, max = 100, step = 10 }, 900)
assert(c.state.budget == 100)
model.press(c, { send = "go {size}" }, "Go")
assert(queued[1][1] == "queue/add" and queued[1][2].session_id == "s1")
assert(queued[1][2].text:find("^%[canvas card%] go L"), queued[1][2].text)

local again, latest = model.observe({ id = "call2", index = 9, done = true, arguments = {
  id = "card", title = "Card 2", place = "panel", blocks = { { type = "text", text = "y" } },
} })
assert(again == c and latest and c.title == "Card 2" and c.place == "panel" and c.state.count == 2)
local _, old_latest = model.observe({ id = "call1", index = 3, done = true, arguments = {
  id = "card", blocks = { { type = "text" } },
} })
assert(old_latest == false and c.call_id == "call2", "an older call does not take the canvas back")

local L = require("canvas.lines")
local demo = model.local_canvas(require("canvas.demo"))
local function plain(line)
  local t = {}
  for _, s in ipairs(line) do t[#t + 1] = s[1] end
  return table.concat(t)
end
for _, w in ipairs({ 30, 60, 96 }) do
  local lines, targets = L.render(demo, w, { container = "popup" })
  assert(#lines > 10 and #targets > 0)
  for i, line in ipairs(lines) do
    assert(width(plain(line)) <= w, ("width %d line %d is %d wide: %s"):format(w, i, width(plain(line)), plain(line)))
  end
end
local lines = L.render(demo, 96, { container = "popup" })
local text = {}
for i, l in ipairs(lines) do text[i] = plain(l) end
text = table.concat(text, "\n")
assert(text:find("▼ 3.5", 1, true) and not text:find("▼ -", 1, true), "a falling delta shows one sign")
assert(text:find(" Overview ", 1, true), "the tabs show")
assert(text:find("$48.2k", 1, true), "a prefix shows before the number")

assert(L.key(demo, "popup", "right"))
assert(demo.state.tab == 2, "right moves to the next tab")
for _ = 1, 3 do L.key(demo, "popup", "right") end
assert(demo.state.tab == 5)
local _, targets = L.render(demo, 96, { container = "popup" })
local toggle
for _, t in ipairs(targets) do
  if plain(L.render(demo, 96, { container = "popup" })[t.line]):find("Email me", 1, true) then toggle = t end
end
assert(toggle, "the form shows its toggle")
local before = demo.state.notify
assert(L.hit(demo, "popup", toggle.line, toggle.from))
assert(demo.state.notify == not before, "a click flips the toggle")
refused({ id = "t", blocks = { { type = "image" } } }, "needs a path")
refused({ id = "t", blocks = { { type = "input", key = "e", format = "phone" } } }, "format must be")
refused({ id = "t", blocks = { { type = "number" } } }, "needs a key")
refused({ id = "t", blocks = { { type = "table", select = 3 } } }, "select must be a state key")
refused({ id = "t", state = 5 }, "state must be an object")
for _, kind in ipairs({ "kv", "tags", "gauge", "timeline", "heatmap" }) do
  assert(run({ id = "k", blocks = { { type = kind } } }, {}), kind .. " is a block type")
end
assert(run({ id = "k", blocks = { { type = "chart", chart = "area", stacked = true } } }, {}))

assert(run({ id = "live", state = { n = 1, pts = { 1 } }, blocks = { { type = "text" } } }, { session_id = "s1", call_id = "k1" }))
local res = run({ id = "live", state = { n = 2, ["a.b"] = 3 }, append = { pts = { 2, 3 } } }, { session_id = "s1", call_id = "k2" })
assert(res:find("Updated canvas \"live\" in place: a.b, n, pts (appended)", 1, true), res)
local saved = bone.state.store.canvas.canvases["s1|live"]
assert(saved.state.n == 2 and saved.state.a.b == 3 and #saved.state.pts == 3 and saved.state.pts[3] == 3)
run({ id = "live", append = { pts = 4 }, keep = 2 }, { session_id = "s1", call_id = "k3" })
assert(#saved.state.pts == 2 and saved.state.pts[1] == 3 and saved.state.pts[2] == 4, "keep trims the front")
assert(rpcs["canvas.sync"]({ key = "s1|live", call = "k2", state = { n = 9, pts = { 7 } } }).ok)
saved = bone.state.store.canvas.canvases["s1|live"]
assert(saved.state.n == 9 and #saved.state.pts == 2 and saved.state.pts[2] == 4, "sync replays the updates after the call it saw")
local encode = bone.json.encode
bone.json.encode = function(v) return v end
local read = run({ id = "live", read = true }, { session_id = "s1" })
bone.json.encode = encode
assert(read.canvas == "live" and read.state.n == 9, "read returns the saved state")
assert(select(2, run({ id = "nope", read = true }, { session_id = "s1" })):find("no canvas named", 1, true))
local loaded = rpcs["canvas.load"]({ session = "s1" })
assert(loaded.canvases["s1|live"] and loaded.canvases["s1|live"].calls[1] == "k1")

local P = require("canvas.patch")
assert(P.is_patch({ id = "x", state = {} }) and not P.is_patch({ id = "x", blocks = {} }) and not P.is_patch({ id = "x", read = true }))

local tb = { columns = { "Name", "Score" }, rows = { { "b", 30 }, { "a", 4 }, { "c", 100 }, { "d", 7 } }, page = 2, select = "pick" }
local tc = model.local_canvas({ id = "tbl", blocks = { tb } })
local t = model.table(tb, tc.state, model.view(tc, tb))
assert(t.pages == 2 and #t.rows == 2 and t.numeric[2] and not t.numeric[1] and t.sortable)
model.sort_by(tc, tb, 2)
t = model.table(tb, tc.state, model.view(tc, tb))
assert(t.rows[1][1].text == "a" and t.rows[2][1].text == "d", "sorts numbers as numbers")
model.sort_by(tc, tb, 2)
t = model.table(tb, tc.state, model.view(tc, tb))
assert(t.desc and t.rows[1][1].text == "c")
model.turn_page(tc, tb, 2)
t = model.table(tb, tc.state, model.view(tc, tb))
assert(t.page == 2 and t.rows[1][1].text == "d")
model.select_row(tc, tb, t, t.rows[1])
assert(tc.state.pick.Name == "d" and tc.state.pick.Score == 7)
t = model.table(tb, tc.state, model.view(tc, tb))
assert(t.rows[1].selected and not t.rows[2].selected)

local nb = { type = "number", key = "n", min = 1, max = 3 }
model.step(tc, nb, -1)
assert(tc.state.n == 1)
for _ = 1, 5 do model.step(tc, nb, 1) end
assert(tc.state.n == 3, "the stepper stops at max")
assert(model.date_add("2026-01-31", 0, 1) == "2026-02-28" and model.date_add("2026-12-31", 1) == "2027-01-01")
local weeks, title = model.month("2026-12-10")
assert(title == "December 2026" and weeks[1][1] == false and weeks[1][2] == "2026-12-01", "weeks start on Monday")
local db = { type = "date", key = "d", min = "2026-12-05" }
model.set_date(tc, db, "2026-12-01")
assert(tc.state.d == nil, "a date before min is refused")
model.set_date(tc, db, "2026-12-24")
assert(tc.state.d == "2026-12-24")

assert(model.problem({ type = "input", key = "e", format = "email" }, { e = "nope" }) == "must be an email address")
assert(model.problem({ type = "input", key = "e", format = "email" }, { e = "a@b.co" }) == nil)
assert(model.problem({ type = "input", key = "e", required = true }, {}) == "required")
assert(model.problem({ type = "input", key = "e" }, {}) == nil)
assert(model.problem({ type = "input", key = "e", min_length = 3 }, { e = "ab" }):find("at least 3"))
assert(model.problem({ type = "toggle", key = "ok", required = true }, { ok = false }) == "must be on")

local sent = #queued
local fc = model.observe({ id = "callf", index = 20, done = true, arguments = {
  id = "form", blocks = { { type = "tabs", key = "tab", tabs = {
    { label = "A", blocks = { { type = "text" } } },
    { label = "B", blocks = { { type = "input", key = "mail", required = true, format = "email" } } } } } },
} })
model.press(fc, { send = "go" }, "Go")
assert(#queued == sent and fc.checking and fc.state.tab == 2, "a send with a bad field is held and its tab shown")
assert(model.flashing(fc):find("Fix the field", 1, true))
model.set(fc.state, "mail", "me@x.io")
model.press(fc, { send = "go" }, "Go")
assert(#queued == sent + 1 and not fc.checking, "a fixed form sends")

model.press(fc, { copy = "hi {mail}" }, "Copy")
assert(bone.copied == "hi me@x.io" and model.flashing(fc) == "✓ copied")
model.press(fc, { open = "~/notes it's.txt" }, "Open")
assert(bone.ran:find("xdg-open '", 1, true) and bone.ran:find("notes it'\\''s.txt", 1, true), bone.ran)

local sb = { chart = "column", stacked = true }
local series = { { values = { 3, -2 } }, { values = { 4, -1 } } }
local stk = model.spans(sb, series)
assert(stk[2].lo[1] == 3 and stk[2].hi[1] == 7 and stk[2].lo[2] == -3 and stk[2].hi[2] == -2)
local rlo, rhi = model.range(series, sb)
assert(rlo == -3 and rhi == 7)
local hm = model.heat({ values = { ["2026-12-07"] = 4, ["2026-12-09"] = 8 }, weeks = 2 }, {})
assert(hm.kind == "calendar" and #hm.weeks == 2 and hm.max == 8 and hm.weeks[2][3].value == 8 and hm.weeks[2][4] == false)
assert(model.level(8, 8) == 4 and model.level(1, 8) == 1 and model.level(0, 8) == 0)
local hg = model.heat({ values = { { 5, 20 }, { 60, 0 } }, max = 100 }, {})
assert(hg.kind == "matrix" and hg.max == 100 and model.level(hg.cells[2][1], hg.max) == 3)
assert(model.heat({ values = { { 5, 20 } } }, {}).max == 20)

for tab = 1, 5 do
  demo.state.tab = tab
  for _, w in ipairs({ 30, 60, 96 }) do
    local ls = L.render(demo, w, { container = "popup" })
    for i, line in ipairs(ls) do
      local p = plain(line)
      assert(width(p) <= w, ("tab %d width %d line %d is %d wide: %s"):format(tab, w, i, width(p), p))
      assert(not p:find("canvas: ", 1, true), ("tab %d width %d: %s"):format(tab, w, p))
    end
  end
end

local shapes = 0
local function shape(kind) return function(t) shapes = shapes + 1 t.kind = kind return t end end
bone.gui = { draw = { rect = shape("rect"), circle = shape("circle"), line = shape("line"), polyline = shape("polyline"),
  text = shape("text"), image = shape("image") }, rect = function() return nil end }
local Nn = require("canvas.nodes")
local problems_found = {}
local function walk(node, tab, w)
  if type(node) ~= "table" then return end
  if type(node.text) == "string" and node.text:find("^canvas: ") then problems_found[#problems_found + 1] = node.text end
  if node.canvas then
    local out = node.canvas.draw({ width = w, height = tonumber(node.height) or 120, time = 0 })
    for _, s in ipairs(out) do
      if s.kind == "text" and tostring(s.text):find("^canvas: ") then problems_found[#problems_found + 1] = s.text end
    end
  end
  for _, kid in ipairs(node) do walk(kid, tab, w) end
end
for tab = 1, 5 do
  demo.state.tab = tab
  for _, w in ipairs({ 260, 640 }) do
    local body = Nn.render(demo, w, { container = "popup" })
    walk(body, tab, w)
    assert(#problems_found == 0, ("gui tab %d width %d: %s"):format(tab, w, tostring(problems_found[1])))
  end
end
assert(shapes > 200, "the desktop charts draw shapes")
demo.state.tab = 5
for _, b in ipairs(demo.blocks[1].tabs[5].blocks) do
  if b.type == "date" then model.view(demo, b).open = true end
end
walk(Nn.render(demo, 400, { container = "popup" }), 5, 400)
assert(#problems_found == 0, tostring(problems_found[1]))

-- Regression tests for bug fixes
-- 1. Empty key rejected; patching non-existent canvas rejected
refused({ id = "t", blocks = { { type = "input", key = "" } } }, "needs a key")
local ghost_res, ghost_err = run({ id = "never_shown", state = { a = 1 } }, { session_id = "s1", call_id = "g1" })
assert(ghost_res == nil and ghost_err:find("no canvas named", 1, true), tostring(ghost_err))

-- 2. Bottom-up observe preserves patch title and last_call so sync doesn't replay old patches over user edits
assert(run({ id = "bu", title = "V1", state = { n = 1 }, blocks = { { type = "text", text = "{n}" } } }, { session_id = "s1", call_id = "buc1" }))
assert(run({ id = "bu", title = "V2", state = { n = 2 } }, { session_id = "s1", call_id = "buc2" }))
model.observe({ id = "buc2", key = "e60", index = 60, done = true, arguments = { id = "bu", title = "V2", state = { n = 2 } } }, "s1")
local buc = model.observe({ id = "buc1", key = "e50", index = 50, done = true, arguments = { id = "bu", title = "V1", state = { n = 1 }, blocks = { { type = "text", text = "{n}" } } } }, "s1")
assert(buc.title == "V2" and buc.last_call == "buc2" and buc.state.n == 2, "bottom-up observe keeps latest patch title and last_call")
assert(rpcs["canvas.sync"]({ key = "s1|bu", call = buc.last_call, state = { n = 99 } }).ok)
assert(bone.state.store.canvas.canvases["s1|bu"].state.n == 99, "sync with updated last_call keeps user edit")

-- 3. Number stepper with min not a multiple of step can step through all values and back to min
local oddb = { type = "number", key = "odd", min = 1, max = 9, step = 2 }
local oddc = model.local_canvas({ id = "odd", state = { odd = 1 }, blocks = { oddb } })
model.step(oddc, oddb, 1)
assert(oddc.state.odd == 3, "step from 1 by +2 lands on 3, got " .. tostring(oddc.state.odd))
model.step(oddc, oddb, -1)
assert(oddc.state.odd == 1, "step from 3 by -2 returns to min 1, got " .. tostring(oddc.state.odd))

-- 4. Slider cleans float noise and runs action
local slc = model.local_canvas({ id = "sl", state = { x = 0, hit = false }, blocks = {} })
model.slide(slc, { key = "x", min = 0, max = 1, step = 0.1, action = { set = { hit = true } } }, 0.3)
assert(slc.state.x == 0.3 and slc.state.hit == true, "slide avoids float noise and fires action")

-- 5. Strict date validation rejects impossible dates and trailing garbage
assert(model.problem({ type = "date", key = "d" }, { d = "2026-13-45" }) ~= nil)
assert(model.problem({ type = "date", key = "d" }, { d = "2026-02-30" }) ~= nil)
assert(model.problem({ type = "date", key = "d" }, { d = "0000-00-00" }) ~= nil)
assert(model.problem({ type = "date", key = "d" }, { d = "2026-12-10garbage" }) ~= nil)
assert(model.problem({ type = "date", key = "d" }, { d = "2026-12-10" }) == nil)
assert(model.problem({ type = "slider", key = "s", required = true }, {}) == "required")

-- 6. M.value keeps bound boolean false
assert(model.value({ bind = "ok" }, { ok = false }) == "false", "bound false is not dropped")

-- 7. Table sorting with "NaN" does not treat NaN as numeric or scramble order
local nanb = { columns = { "Val" }, rows = { { 10 }, { "NaN" }, { 2 }, { 5 }, { "NaN" }, { 1 } } }
local nanc = model.local_canvas({ id = "nan", blocks = { nanb } })
model.sort_by(nanc, nanb, 1)
local nant = model.table(nanb, nanc.state, model.view(nanc, nanb))
assert(not nant.numeric[1] and nant.rows[1][1].text == "1" and nant.rows[2][1].text == "2" and nant.rows[3][1].text == "5" and nant.rows[4][1].text == "10" and nant.rows[5][1].text == "NaN")

-- 8. M.press validates against state after action.set
local prc = model.local_canvas({ id = "pr", state = { name = "" }, blocks = { { type = "input", key = "name", required = true } } })
model.press(prc, { set = { name = "Default" }, send = "ok" }, "Skip")
assert(prc.state.name == "Default" and not prc.checking, "action.set satisfies required before send")

-- 9. start_live rejects JSON arrays
local old_sys, old_dec = bone.system, bone.json.decode
bone.system = function(_, _, cb) cb({ code = 0, stdout = "[1,2,3]" }) end
bone.json.decode = function() return { 1, 2, 3 } end
local arrc = model.local_canvas({ id = "arr", refresh = { command = "echo" }, state = { ok = 1 }, blocks = { { type = "text" } } })
model.start_live(arrc)
bone.system, bone.json.decode = old_sys, old_dec
assert(arrc.live_error and arrc.state[1] == nil, "start_live rejects JSON array output")

-- 10. Chart readout Enter toggles off; heatmap clicks toggle off; fractional line height doesn't crash
local chb = { type = "chart", chart = "column", height = 4.5, labels = { "Mon", "Tue" }, series = { { values = { 10, 20 } } } }
local chc = model.local_canvas({ id = "ch", blocks = { chb } })
L.render(chc, 40, { container = "popup", focused = true })
L.key(chc, "popup", "enter")
assert(model.view(chc, chb).point == 1, "first Enter selects point 1")
L.key(chc, "popup", "enter")
assert(model.view(chc, chb).point == nil, "second Enter toggles readout off")

local flb = { type = "chart", chart = "line", height = 6.5, labels = { "a", "b" }, series = { { values = { 0, 10 } } } }
local flc = model.local_canvas({ id = "fl", blocks = { flb } })
local fl_lines = L.render(flc, 40, { container = "popup" })
for _, line in ipairs(fl_lines) do assert(not plain(line):find("canvas: ", 1, true), plain(line)) end

local hmb = { type = "heatmap", rows = { "Mon" }, columns = { "6h" }, values = { { 5 } } }
local hmc = model.local_canvas({ id = "hm", blocks = { hmb } })
local _, hm_t = L.render(hmc, 40, { container = "popup" })
L.hit(hmc, "popup", hm_t[1].line, hm_t[1].from)
assert(model.view(hmc, hmb).cell ~= nil, "first heatmap click selects")
L.hit(hmc, "popup", hm_t[1].line, hm_t[1].from)
assert(model.view(hmc, hmb).cell == nil, "second heatmap click deselects")

-- 11. B.input scrolling with multi-byte UTF-8 keeps valid UTF-8 and fits width
local inb = { type = "input", key = "u", label = "Name" }
local inc = model.local_canvas({ id = "in", state = { u = string.rep("é", 36) .. "a" }, blocks = { inb } })
inc.ui.popup = { editing = "u" }
local in_lines = L.render(inc, 30, { container = "popup", focused = true })
local in_text = plain(in_lines[1])
assert(not in_text:find("canvas: ", 1, true) and width(in_text) <= 30, "UTF-8 input fits without error: " .. in_text)
assert(in_text:find("…", 1, true) and in_text:find("a▏", 1, true), "UTF-8 input tail keeps end and cursor: " .. in_text)

-- 12. Narrow B.date calendar aligns days with weekday header
local dtb = { type = "date", key = "d", label = "Ship on" }
local dtc = model.local_canvas({ id = "dt", state = { d = "2026-12-18" }, blocks = { dtb } })
model.view(dtc, dtb).open = true
local dt_lines = L.render(dtc, 25, { container = "popup" })
local wd_line, wk_line
for i, l in ipairs(dt_lines) do
  local p = plain(l)
  assert(width(p) <= 25, "narrow date line overflows: " .. p)
  if p:find("Mo Tu", 1, true) then wd_line, wk_line = p, plain(dt_lines[i + 2]) end
end
assert(wd_line and wk_line and wd_line:find("Mo") == 1 and wk_line:sub(1, 2) == " 7", "calendar days align under Mo: " .. tostring(wk_line))

-- 13. First-frame focus highlight when mouse targets precede focusable target
local arb = { type = "chart", chart = "area", height = 4, labels = { "W1", "W2" }, series = { { values = { 10, 20 } } } }
local arc = model.local_canvas({ id = "ar", blocks = { arb } })
local ar_lines = L.render(arc, 40, { container = "popup", focused = true })
local has_focus = false
for _, l in ipairs(ar_lines) do
  for _, sp in ipairs(l) do if sp[2] == "CanvasButtonFocus" then has_focus = true end end
end
assert(has_focus, "first focused render highlights the initial target")

-- 14. GUI trend_line tooltip with constant trend shows actual max
local flat_c = model.local_canvas({ id = "flat", blocks = { { type = "stats", items = { { label = "X", value = 5, trend = { 5, 5, 5 } } } } } })
local flat_body = Nn.render(flat_c, 400, { container = "popup" })
local found_tip
local function find_tip(node)
  if type(node) ~= "table" then return end
  if type(node.tooltip) == "string" and node.tooltip:find("^min ") then found_tip = node.tooltip end
  for k, v in pairs(node) do if type(k) == "number" then find_tip(v) end end
end
find_tip(flat_body)
assert(found_tip == "min 5 · max 5", "flat trend tooltip: " .. tostring(found_tip))

-- 15. A sidebar ends with a close button; other containers have none
local cl_c = model.local_canvas({ id = "cl", blocks = { { type = "text", text = "hi" } } })
local closed = false
local cl_lines, cl_t = L.render(cl_c, 40, { container = "panel", close = function() closed = true end })
local last = cl_t[#cl_t]
assert(last and plain(cl_lines[last.line]):find("close", 1, true), "panel close target")
last.press()
assert(closed, "close button calls close")
local no_lines = L.render(cl_c, 40, { container = "popup" })
for _, line in ipairs(no_lines) do assert(not plain(line):find("close", 1, true)) end

-- 16. Move buttons for the other places come before close, and press their move
local moved
local mv_places = {
  { label = "inline", press = function() moved = "chat" end },
  { label = "popup", press = function() moved = "popup" end },
}
local mv_lines, mv_t = L.render(cl_c, 60, { container = "panel", places = mv_places, close = function() closed = "x" end })
assert(#mv_t == 3, "two moves and close: " .. #mv_t)
local mv_text = plain(mv_lines[mv_t[1].line])
assert(mv_text:find("show", 1, true) and mv_text:find("inline", 1, true) and mv_text:find("close", 1, true), mv_text)
mv_t[2].press()
assert(moved == "popup")
mv_t[3].press()
assert(closed == "x")
local _, narrow_t = L.render(cl_c, 12, { container = "panel", places = mv_places, close = function() end })
assert(#narrow_t == 3 and narrow_t[1].line < narrow_t[3].line, "narrow wraps the buttons")
for _, t in ipairs(narrow_t) do assert(t.to <= 12) end

-- 17. Flow: layered layout, loops drawn back up, current node, clickable nodes, clipping
refused({ id = "t", blocks = { { type = "flow" } } }, "needs nodes")
refused({ id = "t", blocks = { { type = "flow", nodes = { { id = "a" } }, edges = 3 } } }, "edges must be a list")
local fb = { type = "flow", key = "step",
  nodes = {
    { id = "tests", label = "Tests pass?", tone = "{t1}", action = { set = { step = "tests" } } },
    { id = "fix", label = "Fix tests", action = { set = { step = "fix" } } },
    { id = "review", label = "Reviewed?" },
    { id = "ship", label = "Ship" },
  },
  edges = {
    { from = "tests", to = "review", label = "yes" },
    { from = "tests", to = "fix", label = "no" },
    { from = "fix", to = "tests" },
    { from = "review", to = "ship" },
    { from = "tests", to = "nowhere" },
  } }
local F = model.flow(fb, { step = "review", t1 = "success" }, width)
local at = {}
for _, bx in ipairs(F.boxes) do at[bx.id] = bx end
assert(#F.boxes == 4 and #F.wires == 4, "an edge to an unknown node is dropped")
assert(at.tests.y < at.review.y and at.review.y < at.ship.y and at.fix.y == at.review.y, "ranks run top down")
assert(at.review.x == at.tests.x and at.ship.x == at.tests.x, "the first edge keeps the main line in one column")
assert(at.review.current and at.review.tone == "accent" and at.tests.tone == "success", "current and templated tones")
for i = 1, #F.boxes do
  for j = i + 1, #F.boxes do
    local p, q = F.boxes[i], F.boxes[j]
    assert(p.x + p.w <= q.x or q.x + q.w <= p.x or p.y + p.h <= q.y or q.y + q.h <= p.y, "boxes never overlap")
  end
end
local ups = 0
for _, wr in ipairs(F.wires) do
  if wr.up then ups = ups + 1 end
  assert(wr.points[1][2] > 0 and wr.points[#wr.points][2] < F.h, "wires stay inside")
end
assert(ups == 1, "the loop back to tests is drawn upward")
assert(F.wires[3].side == "right" and F.wires[2].side == nil, "the loop enters tests from the side")
for _, wr in ipairs(F.wires) do assert(wr.tone == nil, "edges without a tone share one colour") end
local fc = model.local_canvas({ id = "flow", state = { step = "review", t1 = "success" }, blocks = { fb } })
local f_lines, f_t = L.render(fc, 80, { container = "popup", focused = true })
local f_text = {}
for i, l in ipairs(f_lines) do f_text[i] = plain(l) end
local joined = table.concat(f_text, "\n")
for _, want in ipairs({ "▶ Reviewed?", "Tests pass?", "Fix tests", " yes ", " no ", "◀", "▼", "┏", "╭" }) do
  assert(joined:find(want, 1, true), "flow shows " .. want .. "\n" .. joined)
end
assert(#f_t >= 6, "two clickable nodes give three rows of targets each")
for _, t in ipairs(f_t) do
  if not t.mouse and f_text[t.line]:find("Fix tests", 1, true) then t.press() end
end
assert(fc.state.step == "fix", "clicking a node runs its action")
for _, w in ipairs({ 20, 50 }) do
  for _, l in ipairs((L.render(fc, w, { container = "popup" }))) do assert(width(plain(l)) <= w, plain(l)) end
end
local loop = model.flow({ nodes = { { id = "a" }, { id = "b" } }, edges = { { from = "a", to = "b" }, { from = "b", to = "a" } } }, {}, width)
assert(#loop.boxes == 2 and #loop.wires == 2, "a pure cycle lays out")
assert(#model.flow({ nodes = {} }, {}, width).boxes == 0)

print("canvas: ok")
