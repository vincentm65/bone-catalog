package.path = "plugins/canvas/lua/?.lua;" .. package.path

local deferred, notes, cmds, handlers, tool_views, shutdown, tools, rpc_calls = {}, {}, {}, {}, {}, {}, {}, {}
local items = {}
local popup
local hl = {}
local rpcs = {}

local function encode(v)
  if type(v) == "string" then return '"' .. v:gsub('["\\]', "\\%0") .. '"' end
  if type(v) ~= "table" then return tostring(v) end
  local parts = {}
  if v[1] ~= nil or next(v) == nil then
    for _, x in ipairs(v) do parts[#parts + 1] = encode(x) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  for k, x in pairs(v) do parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(x) end
  table.sort(parts)
  return "{" .. table.concat(parts, ",") .. "}"
end

local function flush()
  while #deferred > 0 do
    local fn = table.remove(deferred, 1)
    fn()
  end
end

local function texts(v, out)
  out = out or {}
  if type(v) ~= "table" then return out end
  if type(v[1]) == "string" then out[#out + 1] = v[1] end
  for _, x in ipairs(v) do
    if type(x) == "table" then texts(x, out) end
  end
  return out
end

local function joined(v)
  return table.concat(texts(v), "")
end

bone = {
  json = { encode = encode },
  now = function() return 1000 end,
  defer = function(_, fn) deferred[#deferred + 1] = fn end,
  sleep = function() return true end,
  notify = function(text, level) notes[#notes + 1] = { text = tostring(text), level = level } end,
  rpc = {
    call = function(name, args, cb) rpc_calls[#rpc_calls + 1] = { name = name, args = args, cb = cb } end,
    register = function(name, fn) rpcs[name] = fn end,
  },
  request = function() end,
  system = function() end,
  clipboard = { copy = function() end },
  api_info = function() return { os = "linux" } end,
  state = { load = function() return {} end, save = function() end },
  tool = { register = function(spec) tools[spec.name] = spec end },
  hl = { set = function(name, spec) hl[name] = spec end },
  cmd = { create = function(name, fn, opts) cmds[name] = { fn = fn, opts = opts } end },
  plugin = { on_shutdown = function(fn) shutdown[#shutdown + 1] = fn end },
  on = function(name, fn) handlers[name] = fn end,
  chat = {
    session = function() return { session_id = "s1", cwd = "/tmp" } end,
    items = function(opts)
      local matches = {}
      for _, item in ipairs(items) do
        if not opts.name or opts.name == item.name then matches[#matches + 1] = item end
      end
      return matches
    end,
    item = function() return nil end,
    redraw = function() end,
  },
  ui = {
    tool_views = {},
    box = function(lines) return lines end,
    popup = function(spec) popup = spec return "p1" end,
    is_open = function() return false end,
    close = function() end,
    geometry = function() return { leaves = {} } end,
    panel = {
      get = function() return nil end,
      open = function() end,
      focus = function() end,
    },
  },
  text = {
    truncate = function(s, w) return tostring(s):sub(1, w) end,
    width = function(s) return #tostring(s) end,
    wrap = function(spans) return { spans } end,
  },
  gui = { invalidate = function() end, rect = function() return nil end, focus = function() end },
}

local failures = 0

local function check(name, fn)
  local ok, err = pcall(fn)
  if ok then
    print("ok   " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name .. ": " .. tostring(err))
  end
end

local function expect(cond, msg)
  if not cond then error(msg, 2) end
end

local A = require("canvas.app")

check("start registers the tool view, command, events and shutdown", function()
  A.start("tui")
  expect(type(bone.ui.tool_views.canvas) == "function", "tool view missing")
  expect(cmds.canvas ~= nil, "/canvas command missing")
  expect(handlers.mouse ~= nil, "mouse handler missing")
  expect(handlers["tool/started"] ~= nil, "tool/started handler missing")
  expect(#shutdown == 1, "shutdown hook missing")
end)

check("/canvas list with no canvases says so", function()
  cmds.canvas.fn({ args = "list" })
  expect(notes[#notes].text == "no canvases in this chat", notes[#notes].text)
end)

check("a canvas card shows its title and its view", function()
  local item = { key = "k1", id = "t1", index = 1, kind = "tool", name = "canvas",
    arguments = { id = "dash", title = "Dash", view = { text = "hello there" } } }
  local card = bone.ui.tool_views.canvas(item, { width = 80 })
  expect(card ~= nil, "no card")
  expect(joined(card.title):find("Dash", 1, true), "title does not show Dash: " .. joined(card.title))
  expect(joined(card.lines):find("hello there", 1, true), "view not drawn: " .. joined(card.lines))
end)

check("old chat cards restore classic blocks and the preview tool's views", function()
  items = {
    { key = "old", id = "old1", index = 4, kind = "tool", name = "canvas",
      arguments = { id = "classic", state = { n = 1 }, blocks = { { type = "text", text = "Count {n}" } } } },
    { key = "preview", id = "old2", index = 5, kind = "tool", name = "canvas2",
      arguments = { id = "preview", view = { text = "Preview" } } },
  }
  handlers["chat/shown"]()
  local load = rpc_calls[#rpc_calls]
  expect(load.name == "canvas.load", "missing state request")
  load.cb({ canvases = { ["s1|classic"] = { calls = { "old1" }, state = { n = 7 } } } })
  cmds.canvas.fn({ args = "list" })
  expect(notes[#notes].text:find("preview (chat)", 1, true), notes[#notes].text)
  local classic = bone.ui.tool_views.canvas(items[1], { width = 80 })
  expect(classic and joined(classic.lines):find("Count 7", 1, true), "classic state missing")
  local preview = bone.ui.tool_views.canvas2(items[2], { width = 80 })
  expect(preview and joined(preview.lines):find("Preview", 1, true), "preview view missing")
  expect(cmds.canvas2 == nil, "preview command still registered")
  items = {}
end)

check("a runtime that fails to build shows a readable error line", function()
  local real = package.loaded["canvas.runtime"]
  package.loaded["canvas.runtime"] = { new = function() error("boom") end }
  local item = { key = "k1b", id = "t1b", index = 1, kind = "tool", name = "canvas",
    arguments = { id = "broken", title = "Broken", view = { text = "hi" } } }
  local card = bone.ui.tool_views.canvas(item, { width = 80 })
  package.loaded["canvas.runtime"] = real
  expect(card ~= nil, "no card")
  expect(joined(card.title):find("Broken", 1, true), "title does not show Broken")
  expect(joined(card.lines):find("canvas: ", 1, true), "no visible error line: " .. joined(card.lines))
end)

check("a patch for an unknown canvas is a note, not a crash", function()
  local item = { key = "k2", id = "t2", index = 2, kind = "tool", name = "canvas",
    arguments = { id = "nope", state = { a = 1 } } }
  local card = bone.ui.tool_views.canvas(item, { width = 80 })
  expect(card ~= nil, "no note")
  expect(joined(card.title):find("updated a", 1, true), "note does not name the state key")
end)

check("malformed arguments draw nothing and do not raise", function()
  local item = { key = "k3", id = "t3", index = 3, kind = "tool", name = "canvas", arguments = { id = 5 } }
  expect(bone.ui.tool_views.canvas(item, { width = 80 }) == nil, "expected no card")
end)

check("/canvas list names the canvases", function()
  cmds.canvas.fn({ args = "list" })
  expect(notes[#notes].text:find("dash (chat)", 1, true), notes[#notes].text)
end)

check("/canvas demo with an unknown name reports it", function()
  cmds.canvas.fn({ args = "demo nope" })
  expect(notes[#notes].text:find("no demo named nope", 1, true), notes[#notes].text)
  expect(notes[#notes].level == "error", "not an error level")
end)

check("/canvas demo with a known name raises no error", function()
  local before = #notes
  cmds.canvas.fn({ args = "demo dashboard panel" })
  for i = before + 1, #notes do
    expect(notes[i].level ~= "error", notes[i].text)
  end
end)

check("/canvas open of an unknown saved app asks the store", function()
  cmds.canvas.fn({ args = "open missing" })
  local last = rpc_calls[#rpc_calls]
  expect(last.name == "canvas.apps" and last.args.op == "get" and last.args.name == "missing", "no get rpc")
  last.cb(nil, "no saved app")
  expect(notes[#notes].text:find("no saved app named missing", 1, true), notes[#notes].text)
end)

check("keyboard focus follows a long form without fighting manual scrolling", function()
  local ctx = { width = 60, height = 10 }
  cmds.canvas.fn({ args = "demo form popup" })
  expect(joined(popup.lines(ctx)):find("Your name", 1, true), "first input missing")
  popup.on_key("tab")
  expect(joined(popup.lines(ctx)):find("you@example.com", 1, true), "next input hidden")
  popup.on_key("end")
  local tail = joined(popup.lines(ctx))
  expect(not tail:find("Your name", 1, true) and tail:find("[sidebar]", 1, true), "lost the toolbar")
  popup.on_key("shift+tab")
  expect(joined(popup.lines(ctx)):find("Your name", 1, true), "focus stayed off screen")
  A.close_popup()
end)

check("shutdown clears the tool view", function()
  for _, fn in ipairs(shutdown) do fn() end
  expect(bone.ui.tool_views.canvas == nil and bone.ui.tool_views.canvas2 == nil, "tool view still registered")
end)

dofile("plugins/canvas/core.lua")

local function run(args, call)
  return tools.canvas.run(args, { session_id = "s1", call_id = call or "c1" })
end

check("the tool description is dense and under 7 KB", function()
  local d = tools.canvas.description
  expect(#d > 3000 and #d < 7000, "description is " .. #d .. " bytes")
  for _, word in ipairs({ "sources", "computed", "each", "on_click", "validate", "slot", "wait", "global" }) do
    expect(d:find(word, 1, true), "description lacks " .. word)
  end
end)

check("the tool accepts a dashboard, a form and a component", function()
  local dash = { id = "ci", place = "panel", state = { runs = {} },
    computed = { bad = "count(runs, r => r.status != 'ok')" },
    sources = { poll = { run = "gh run list", every = 30, into = "runs", as = "json" } },
    view = { { text = "{= len(runs)} runs, {= bad} failing", tone = "{= bad > 0 ? 'error' : 'success'}" },
      { each = "runs", as = "r", ["do"] = { row = { { text = "{= r.name}", grow = 1 } } } } } }
  local r, err = run(dash, "c-dash")
  expect(r and r:find("in the sidebar", 1, true), tostring(err or r))
  local form = { id = "rel", place = "popup", wait = false, state = { tag = "" },
    view = { { input = "tag", required = true },
      { button = "Go", on_click = { { validate = true }, { send = "go {= tag}" } } } } }
  r, err = run(form, "c-form")
  expect(r and r:find("in a popup", 1, true), tostring(err or r))
  local comp = { id = "b", components = { step = { props = { title = "" }, main = "title",
    view = { col = { { text = "{= title}" }, { slot = true } }, border = true } } },
    view = { { step = "Build", children = { { text = "ok" } } } } }
  r, err = run(comp, "c-comp")
  expect(r and r:find("in the chat", 1, true), tostring(err or r))
end)

check("the tool names the path of a bad expression or template", function()
  local _, err = run({ id = "x", computed = { a = "1 +" }, view = { text = "hi" } })
  expect(err and err:find("computed.a", 1, true), tostring(err))
  _, err = run({ id = "x", view = { col = { { text = "{= 1 +}" } } } })
  expect(err and err:find("view.col[1].text", 1, true), tostring(err))
  _, err = run({ id = "x", view = { each = "a b", ["do"] = { text = "x" } } })
  expect(err and err:find("view.each", 1, true), tostring(err))
  _, err = run({ id = "x", view = { button = "b", on_click = { { nope = 1 } } } })
  expect(err and err:find("view.on_click", 1, true), tostring(err))
  _, err = run({ id = "x", view = { text = "hi", ["if"] = "==" } })
  expect(err and err:find("view.if", 1, true), tostring(err))
  _, err = run({ id = "bad id", view = { text = "hi" } })
  expect(err and err:find("id must", 1, true), tostring(err))
  _, err = run({ id = "x", place = "nowhere", view = { text = "hi" } })
  expect(err and err:find("place", 1, true), tostring(err))
end)

check("the tool bounds nesting depth", function()
  local node = { text = "leaf" }
  for _ = 1, 40 do node = { col = { node } } end
  local _, err = run({ id = "deep", view = node })
  expect(err and err:find("nested too deeply", 1, true), tostring(err))
end)

check("patch, read and emit of a shown canvas and of an unknown one", function()
  local r, err = run({ id = "p", state = { a = 1 }, view = { text = "{a}" } }, "p1")
  expect(r, tostring(err))
  r, err = run({ id = "p", state = { a = 2 } }, "p2")
  expect(r and r:find("Updated canvas", 1, true), tostring(err or r))
  r, err = run({ id = "p", read = true })
  expect(r and r:find("canvas", 1, true), tostring(err or r))
  r, err = run({ id = "p", emit = "go", data = {} })
  expect(r and r:find("Sent event", 1, true), tostring(err or r))
  r, err = run({ id = "ghost", state = { a = 1 } })
  expect(r == nil and err:find("no canvas named", 1, true), tostring(err))
  r, err = run({ id = "ghost", emit = "go" })
  expect(r == nil and err:find("no canvas named", 1, true), tostring(err))
end)

check("saved apps: save, list, get, open and delete through the RPCs", function()
  local spec = { id = "t", title = "Todo", state = { n = 1 }, view = { text = "{n}" } }
  rpcs["canvas.apps"]({ op = "save", name = "todo", spec = spec })
  local list = rpcs["canvas.apps"]({ op = "list" })
  expect(#list.apps == 1 and list.apps[1].name == "todo", "list")
  local r, err = run({ id = "mine", app = "todo", state = { n = 5 } }, "a1")
  expect(r and r:find("Showed canvas \"mine\"", 1, true), tostring(err or r))
  r, err = run({ id = "mine2", app = "missing" }, "a2")
  expect(r == nil and err:find("no saved app", 1, true), tostring(err))
  local ok = pcall(rpcs["canvas.apps"], { op = "save", name = "bad", spec = { view = { text = "{= 1 +}" } } })
  expect(not ok, "a bad spec was saved")
  rpcs["canvas.apps"]({ op = "delete", name = "todo" })
  expect(#rpcs["canvas.apps"]({ op = "list" }).apps == 0, "not deleted")
end)

check("sync, load and the global store", function()
  rpcs["canvas.sync"]({ key = "s1|p", call = "p2", state = { a = 9 } })
  local loaded = rpcs["canvas.load"]({ session = "s1" })
  expect(loaded.canvases["s1|p"], "canvas not loaded")
  rpcs["canvas.global"]({ op = "set", path = "global.theme", value = "dark" })
  expect(rpcs["canvas.global"]({ op = "get" }).theme == "dark", "global not stored")
  expect(not pcall(rpcs["canvas.global"], { op = "set" }), "set without a path should fail")
end)

check("submit wakes a waiting call", function()
  rpcs["canvas.submit"]({ call_id = "nobody", state = {} })
  local pending
  bone.sleep = function()
    if not pending then
      pending = true
      rpcs["canvas.submit"]({ call_id = "w1", action = "Go", message = "go", state = { x = 1 } })
    end
    return true
  end
  local r, err = run({ id = "w", wait = true, view = { text = "hi" } }, "w1")
  expect(r and r:find('"action":"Go"', 1, true), tostring(err or r))
end)

flush()

if failures > 0 then
  print(failures .. " failed")
  os.exit(1)
end
print("all canvas app tests passed")
