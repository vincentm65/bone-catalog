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
  hl = { set = function() end },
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
refused({ id = "t", blocks = { { type = "chart", chart = "radar" } } }, "bar, column, line, spark or pie")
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
assert(text:find("● Overview", 1, true))

assert(L.key(demo, "popup", "right"))
assert(demo.state.tab == 2, "right moves to the next tab")
for _ = 1, 2 do L.key(demo, "popup", "right") end
assert(demo.state.tab == 4)
local _, targets = L.render(demo, 96, { container = "popup" })
local toggle
for _, t in ipairs(targets) do
  if plain(L.render(demo, 96, { container = "popup" })[t.line]):find("Email me", 1, true) then toggle = t end
end
assert(toggle, "the form shows its toggle")
local before = demo.state.notify
assert(L.hit(demo, "popup", toggle.line, toggle.from))
assert(demo.state.notify == not before, "a click flips the toggle")
print("canvas: ok")
