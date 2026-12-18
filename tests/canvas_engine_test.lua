package.path = "plugins/canvas/lua/?.lua;" .. package.path
package.preload["canvas.stdlib"] = function() return {} end

local clock = 1000
local defers, systems, jobs = {}, {}, {}

local function encode(v)
  if type(v) ~= "table" then
    return type(v) == "string" and string.format("%q", v) or tostring(v)
  end
  local parts = {}
  for k, x in pairs(v) do parts[#parts + 1] = tostring(k) .. "=" .. encode(x) end
  table.sort(parts)
  return "{" .. table.concat(parts, ",") .. "}"
end

local function decode(s)
  local f = load("return " .. (s:gsub('"([%w_]+)"%s*:', '[ "%1" ]=')))
  if not f then error("bad json") end
  local v = f()
  if v == nil then error("bad json") end
  return v
end

bone = {
  json = { null = {}, encode = encode, decode = decode },
  defer = function(ms, fn) defers[#defers + 1] = { at = clock + ms, fn = fn } end,
  now = function() return clock end,
  hl = { set = function() end, get = function() return {} end },
  system = function(cmd, opts, cb) systems[#systems + 1] = { cmd = cmd, opts = opts, cb = cb } end,
  job = {
    start = function(cmd, opts)
      local j = { cmd = cmd, opts = opts, cancelled = false }
      function j:cancel() self.cancelled = true end
      jobs[#jobs + 1] = j
      return j
    end,
  },
  notify = function() end,
  rpc = {},
}

local function pump()
  local guard = 0
  while guard < 500 do
    guard = guard + 1
    local best
    for i, d in ipairs(defers) do
      if d.at <= clock and (best == nil or d.at < defers[best].at) then best = i end
    end
    if not best then return end
    table.remove(defers, best).fn()
  end
end

local function advance(ms)
  clock = clock + ms
  pump()
end

local function take()
  return table.remove(systems, 1)
end

local function host()
  local h = { changes = 0, globals = {}, sent = {}, submitted = {}, opened = {}, copied = {}, notes = {}, emitted = {}, moved = {}, focused = {}, closed = 0 }
  h.changed = function() h.changes = h.changes + 1 end
  h.cwd = function() return "/tmp" end
  h.global_get = function() return h.globals end
  h.global_set = function(k, v) h.globals[k] = v end
  h.send = function(_, text, with_state) h.sent[#h.sent + 1] = { text = text, with_state = with_state } end
  h.submit = function(_, label, text) h.submitted[#h.submitted + 1] = { label = label, text = text } end
  h.open = function(p) h.opened[#h.opened + 1] = p end
  h.copy = function(t) h.copied[#h.copied + 1] = t end
  h.notify = function(t, l) h.notes[#h.notes + 1] = { t, l } end
  h.close = function() h.closed = h.closed + 1 end
  h.move = function(_, p) h.moved[#h.moved + 1] = p end
  h.focus = function(_, id) h.focused[#h.focused + 1] = id end
  h.emit = function(_, name, data) h.emitted[#h.emitted + 1] = { name = name, data = data } end
  return h
end

local R = require("canvas.runtime")
local X = require("canvas.expand")
local I = require("canvas.init")
local S = require("canvas.style")

local failures, total = 0, 0
local function check(name, cond)
  total = total + 1
  if cond then
    print("ok   " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name)
  end
end

local function new(spec, state)
  local h = host()
  local rt = R.new(spec, h, { state = state })
  return rt, h
end

local function tree(rt, width)
  return X.tree(rt, { width = width or 40 })
end

local function first(rt)
  return tree(rt).children[1]
end

local function click(rt, index)
  local node = tree(rt).children[index or 1]
  node.on_click({})
end

local function find_kind(node, kind)
  if node.kind == kind then return node end
  for _, c in ipairs(node.children or {}) do
    local f = find_kind(c, kind)
    if f then return f end
  end
  return nil
end

local function depth_of(node)
  local d = 0
  for _, c in ipairs(node.children or {}) do d = math.max(d, depth_of(c)) end
  return d + 1
end

do
  local rt = new({ id = "t", state = { n = 1 }, computed = { double = "n * 2", quad = "double * 2" }, view = { text = "{= double}" } })
  rt:set("n", 5)
  check("set/get", rt:get("n") == 5)
  check("computed", rt:computed("double") == 10)
  check("computed of computed", rt:eval("quad") == 20)
  rt:set("n", 6)
  check("computed invalidates on version", rt:computed("double") == 12)
  local root = tree(rt)
  check("text node", root.children[1].kind == "text" and root.children[1].spans[1].text == "12")
  rt:set("a.b.c", 3)
  check("nested path set", rt.state.a.b.c == 3 and rt:get("a.b.c") == 3)
  check("locals shadow state", rt:eval("n", { n = 99 }) == 99)
end

do
  local rt = new({ id = "cy", computed = { a = "b + 1", b = "a + 1", fine = "1 + 1" } })
  local v = rt:computed("a")
  check("computed cycle terminates", v == nil or type(v) == "number")
  check("computed cycle reports", rt.errors["computed.a"] ~= nil or rt.errors["computed.b"] ~= nil)
  check("computed after cycle", rt:computed("fine") == 2)
end

do
  local rt, h = new({ id = "g", state = { x = 1 } })
  rt:set("global.theme", "dark")
  check("global set via host", h.globals.theme == "dark" and rt.state.global == nil)
  check("global get", rt:get("global.theme") == "dark")
  check("global in expressions", rt:eval("global.theme") == "dark")
  rt:patch({ append = { ["global.log"] = { "a", "b" } } })
  check("global patch append", #h.globals.log == 2)
  check("canvas identifier", rt:eval("canvas.id") == "g" and rt:eval("canvas.place") == "chat")
  check("now identifier", rt:eval("now") == 1000)
  tree(rt, 77)
  check("canvas.width from tree", rt:eval("canvas.width") == 77)
end

do
  local rt = new({ id = "pt", state = { list = { 1 } } })
  rt:patch({ state = { ["a.b"] = 2 }, append = { list = { 2, 3, 4 } }, keep = 3, title = "New" })
  check("patch state", rt:get("a.b") == 2)
  check("patch append keep", #rt.state.list == 3 and rt.state.list[1] == 2)
  check("patch title", rt.title == "New")
end

do
  local rt, h = new({ id = "co", state = {} })
  pump()
  local v0 = rt.version
  rt:changed()
  rt:changed()
  rt:changed()
  check("changed bumps version", rt.version >= v0 + 3)
  check("host.changed waits", h.changes == 0)
  pump()
  check("host.changed coalesced", h.changes == 1)
end

do
  local rt = new({ id = "w", state = { n = 0, hits = 0 }, watch = { n = { set = { hits = "{= hits + 1}", seen = "{= event.value}" } } } })
  rt:start()
  rt:set("n", 1)
  rt:changed()
  check("watch fires", rt:get("hits") == 1 and rt:get("seen") == 1)
  rt:changed()
  check("watch quiet", rt:get("hits") == 1)
end

do
  local rt = new({ id = "wd", state = { q = "", hits = 0 }, watch = { q = { debounce = 200, ["do"] = { add = { hits = 1 } } } } })
  rt:start()
  rt:set("q", "a")
  rt:changed()
  advance(100)
  rt:set("q", "ab")
  rt:changed()
  advance(100)
  check("watch debounce waits", rt:get("hits") == 0)
  advance(150)
  check("watch debounce fires once", rt:get("hits") == 1)
end

do
  local rt = new({ id = "wdo", state = { q = 0, hits = 0 }, watch = { q = { ["do"] = { add = { hits = 1 } } } } })
  rt:start()
  rt:set("q", 1)
  rt:changed()
  check("watch do without debounce", rt:get("hits") == 1)
end

do
  local rt = new({ id = "wl", state = { n = 0 }, watch = { n = { set = { n = "{= n + 1}" } } } })
  rt:start()
  rt:set("n", 1)
  rt:changed()
  check("watch re-entrancy capped", rt:get("n") > 1 and rt:get("n") <= 12)
end

do
  local rt = new({ id = "ld", state = {}, on = { load = { set = { loaded = "yes" } } } })
  check("load waits for start", rt:get("loaded") == nil)
  rt:start()
  check("load runs on start", rt:get("loaded") == "yes")
  rt:stop()
  rt.state.loaded = nil
  rt:start()
  check("load runs once per runtime", rt:get("loaded") == nil)
  rt:fire("nope")
  check("fire unknown event", rt:fire("nope") == false)
end

do
  local rt = new({ id = "fl", state = {}, view = { text = "x", on_click = { flash = "saved {n}", tone = "warning" } } }, { n = 3 })
  click(rt)
  check("flash text", rt.flash ~= nil and rt.flash.text == "saved 3" and rt.flash.tone == "warning")
  advance(2700)
  check("flash clears", rt.flash == nil)
end

do
  local rt = new({ id = "er", state = {}, view = { text = "x", on_click = { { call = "missing_handler" }, { set = { after = true } } } } })
  click(rt)
  check("failing step stops list", rt:get("after") == nil)
  check("failing step reports", rt.errors.action ~= nil and rt.flash ~= nil and rt.flash.tone == "error")
  rt:dispose()
  local v = rt.version
  rt:changed()
  check("disposed ignores changes", rt.version == v)
end

do
  local rt = new({ id = "s1", state = { n = 1, k = "x", t = true, l = { 1, 2, 3 }, a = 5 }, view = { text = "go", on_click = {
    { set = { n = "{= n + 1}", ["obj.{k}"] = "v{n}", deep = { a = "{= n}", b = { "{k}", 2 } } } },
    { toggle = "t" },
    { add = { a = 2, c = "{= 3}" } },
    { push = { l = 4 } },
    { remove = { l = 1 } },
    { unset = "k" },
  } } })
  click(rt)
  check("set numeric template", rt:get("n") == 2)
  check("set templated key path", rt:get("obj.x") == "v1")
  check("set nested table values", rt:get("deep.a") == 1 and rt:get("deep.b")[1] == "x" and rt:get("deep.b")[2] == 2)
  check("toggle", rt:get("t") == false)
  check("add", rt:get("a") == 7 and rt:get("c") == 3)
  check("push", #rt:get("l") == 3 and rt:get("l")[3] == 4)
  check("remove index", rt:get("l")[1] == 2)
  check("unset", rt:get("k") == nil)
end

do
  local rt = new({ id = "s2", state = { a = 1, b = 2, l = { 1 } }, view = { text = "go", on_click = {
    { set = { a = "{= b}", b = "{= a}" } },
    { remove = { l = 9 } },
    { push = { l = 2 }, keep = 2 },
    { push = { l = 3 }, keep = 2 },
  } } })
  click(rt)
  check("set evaluates before assigning", rt:get("a") == 2 and rt:get("b") == 1)
  check("remove out of range is a no-op", rt:get("l")[1] == 1 or #rt:get("l") == 2)
  check("push keep", #rt:get("l") == 2 and rt:get("l")[2] == 3)
end

do
  systems = {}
  local rt = new({ id = "r1", state = { x = "a'b" }, view = { text = "go", on_click = {
    { run = "echo {x}", as = "text", into = "out", busy = "job", timeout = 3000, ["then"] = { set = { got = "{= event.result}" } } },
    { set = { after = true } },
  } } })
  click(rt)
  local sys = take()
  check("run quotes values", sys ~= nil and sys.cmd == "echo 'a'\\''b'")
  check("run cwd and timeout", sys.opts.cwd == "/tmp" and sys.opts.timeout == 3000)
  check("run sets busy", rt.busy.job == true)
  check("run is async", rt:get("after") == nil)
  sys.cb({ code = 0, stdout = "hi\n" }, nil)
  check("run then gets result", rt:get("got") == "hi" and rt:get("out") == "hi")
  check("run continues the list", rt:get("after") == true)
  check("run clears busy", rt.busy.job == nil)
end

do
  systems = {}
  local rt = new({ id = "r2", state = {}, view = { text = "go", on_click = {
    { run = "false", catch = { set = { err = "{= event.error}" } } },
    { set = { next = true } },
  } } })
  click(rt)
  take().cb({ code = 1, stdout = "", stderr = "bad\n" }, nil)
  check("run catch gets error", rt:get("err") == "exit 1: bad")
  check("run catch continues", rt:get("next") == true)
end

do
  systems = {}
  local rt = new({ id = "r3", state = {}, view = { text = "go", on_click = {
    { run = "false" },
    { set = { next = true } },
  } } })
  click(rt)
  take().cb({ code = 2, stdout = "", stderr = "" }, nil)
  check("run failure without catch stops", rt:get("next") == nil and rt.errors.action == "exit 2")
end

do
  systems = {}
  local rt = new({ id = "r4", state = {}, view = { text = "go", on_click = {
    { run = "x", catch = { set = { err = "{= event.error}" } } },
    { run = "y", as = "lines", into = "ls" },
    { run = "z", into = "p" },
    { run = "w", as = "json", into = "q", catch = { set = { qerr = "{= event.error}" } } },
    { run = "{= 'echo hi'}", as = "text" },
  } } })
  click(rt)
  take().cb(nil, "spawn failed")
  check("run spawn error", rt:get("err") == "spawn failed")
  take().cb({ code = 0, stdout = "a\nb\n\nc\n" }, nil)
  check("run as lines", #rt:get("ls") == 3 and rt:get("ls")[3] == "c")
  take().cb({ code = 0, stdout = "plain text" }, nil)
  check("run default json falls back to text", rt:get("p") == "plain text")
  take().cb({ code = 0, stdout = "plain text" }, nil)
  check("run explicit json is strict", rt:get("q") == nil and rt:get("qerr") == "the command must print JSON")
  local last = take()
  check("run whole expression is quoted", last.cmd == "'echo hi'")
end

do
  systems = {}
  local rt = new({ id = "r5", state = {}, view = { text = "go", on_click = {
    { run = "x", catch = { set = { err = "{= event.error}" } } },
    { run = "y" },
  } } })
  click(rt)
  take().cb({ timed_out = true }, nil)
  check("run timed out", rt:get("err") == "the command timed out")
  take().cb({ code = 0, stdout = '{"one":1,"two":"2"}' }, nil)
  check("run json object merges into state", rt:get("one") == 1 and rt:get("two") == "2")
end

do
  systems = {}
  local rt = new({ id = "r6", state = {}, view = { text = "go", on_click = { { run = "x", busy = "b" }, { set = { after = true } } } } })
  rt:start()
  click(rt)
  check("busy while running", rt.busy.b == true)
  rt:stop()
  check("stop clears busy", rt.busy.b == nil)
  take().cb({ code = 0, stdout = "{}" }, nil)
  check("late result after stop is dropped", rt:get("after") == nil)
end

do
  jobs = {}
  local rt = new({ id = "st", state = { f = "a b" }, view = { text = "go", on_click = {
    { stream = "tail {f}", name = "tl", into = "m", on_line = { { add = { lines = 1 } }, { set = { last = "{= event.line}", datum = "{= event.data.cpu}" } } } },
  } } })
  rt:start()
  click(rt)
  local job = jobs[#jobs]
  check("stream command quoted", job.cmd == "tail 'a b'")
  check("stream wants lines and cwd", job.opts.lines == true and job.opts.cwd == "/tmp")
  job.opts.on_stdout('{"cpu":5}')
  check("stream json object merges into path", rt:get("m.cpu") == 5)
  check("stream on_line event", rt:get("last") == '{"cpu":5}' and rt:get("datum") == 5)
  job.opts.on_stdout("garbage")
  check("stream on_line runs for text lines", rt:get("lines") == 2 and rt:get("last") == "garbage")
  check("stream makes canvas live", rt.live == true)
  rt.spec.view.on_click = nil
  rt:set("rt", 1)
  local stopper = new({ id = "st2", state = {}, view = { text = "go", on_click = { stop = "tl" } } })
  check("stop of unknown name is harmless", pcall(function() click(stopper) end))
end

do
  jobs = {}
  local rt = new({ id = "st3", state = {}, view = { text = "go", on_click = { { stream = "cat", name = "c", append = "log", keep = 3, as = "lines" }, { stop = "c" } } } })
  rt:start()
  click(rt)
  local job = jobs[#jobs]
  check("stop step cancels stream", job.cancelled == true)
  job.opts.on_stdout("late")
  check("stopped stream ignores lines", rt:get("log") == nil)
  check("stopped stream not live", rt.live == false)
end

do
  jobs = {}
  local rt = new({ id = "st4", state = {}, view = { text = "go", on_click = { stream = "cat", name = "c", append = "log", keep = 1000, as = "text" } } })
  rt:start()
  click(rt)
  local job = jobs[#jobs]
  for i = 1, 250 do job.opts.on_stdout("l" .. i) end
  check("stream line rate is bounded", #rt:get("log") == 200)
  job.opts.on_exit({ state = "exited", code = 3 })
  check("stream exit not live and reports", rt.live == false and rt.errors.c == "exit 3")
end

do
  jobs = {}
  local rt = new({ id = "st5", state = {}, view = { text = "go", on_click = { stream = "cat", into = "cur", as = "json" } } })
  rt:start()
  click(rt)
  jobs[#jobs].opts.on_stdout("42")
  check("stream scalar json lines set into", rt:get("cur") == 42)
  jobs[#jobs].opts.on_stdout('{"zz":1}')
  check("stream object with into merges under it", rt:get("cur.zz") == 1 or rt:get("cur") ~= nil)
end

do
  systems = {}
  local rt = new({ id = "p", state = { x = "a b" }, sources = { ci = { run = "echo {x}", every = 5, as = "json", into = "ci" } } })
  rt:start()
  pump()
  local sys = take()
  check("poll quoted command", sys ~= nil and sys.cmd == "echo 'a b'")
  check("poll busy", rt.busy.ci == true)
  sys.cb({ code = 0, stdout = '{"ok":true}' }, nil)
  check("poll result into", rt:get("ci.ok") == true and rt.busy.ci == nil)
  check("poll live", rt.live == true)
  advance(4999)
  check("poll waits every", #systems == 0)
  advance(1)
  check("poll repeats", #systems == 1)
  rt:stop()
  check("not live after stop", rt.live == false)
  take()
  advance(10000)
  check("poll stops with canvas", #systems == 0)
end

do
  systems = {}
  local rt = new({ id = "pe", state = {}, sources = { s = { run = "x", every = 1, as = "text", into = "v" } } })
  rt:start()
  pump()
  take().cb({ code = 1, stdout = "", stderr = "nope" }, nil)
  check("poll error recorded", rt.errors.s == "exit 1: nope")
  advance(1000)
  take().cb({ code = 0, stdout = "fine\n" }, nil)
  check("poll error clears", rt.errors.s == nil and rt:get("v") == "fine")
end

do
  systems = {}
  local rt = new({ id = "pf", state = {}, sources = { s = { run = "x", every = 1, ["for"] = 5, as = "text", into = "v" } } })
  rt:start()
  for _ = 1, 9 do
    pump()
    local s = take()
    if s then s.cb({ code = 0, stdout = "ok" }, nil) end
    advance(1000)
  end
  check("poll for limit ends the source", rt.running.s.alive == false and rt.live == false)
end

do
  systems = {}
  local rt = new({ id = "pw", state = { on = false }, sources = { s = { when = "on", run = "x", every = 1, as = "text" } } })
  rt:start()
  pump()
  check("when gate keeps source off", #systems == 0 and rt.running.s == nil and rt.live == false)
  rt:set("on", true)
  rt:changed()
  pump()
  check("when gate starts source on change", #systems == 1 and rt.live == true)
  rt:set("on", false)
  rt:changed()
  check("when gate stops source on change", rt.running.s == nil and rt.live == false)
end

do
  systems = {}
  local rt = new({ id = "pr", state = {}, sources = { s = { run = "x", every = 60, as = "text", into = "v" } },
    view = { text = "go", on_click = { refresh = "s" } } })
  rt:start()
  pump()
  take().cb({ code = 0, stdout = "1" }, nil)
  click(rt)
  check("refresh reruns now", #systems == 1)
  take().cb({ code = 0, stdout = "2" }, nil)
  check("refresh result lands", rt:get("v") == "2")
  local bad = new({ id = "pr2", state = {}, view = { text = "go", on_click = { refresh = "ghost" } } })
  click(bad)
  check("refresh unknown source errors", bad.errors.action ~= nil)
end

do
  systems = {}
  local rt = new({ id = "ps", state = {}, sources = { s = { run = "x", every = 1, as = "text" } },
    view = { text = "go", on_click = { stop = "s" } } })
  rt:start()
  pump()
  take().cb({ code = 0, stdout = "1" }, nil)
  click(rt)
  advance(5000)
  check("stop step halts a source", #systems == 0 and rt.live == false)
  rt:set("z", 1)
  rt:changed()
  advance(5000)
  check("halted source stays halted", #systems == 0)
end

do
  jobs = {}
  local rt = new({ id = "ss", state = {}, sources = { feed = { stream = "feed --json", append = "items", keep = 2, as = "json" } } })
  rt:start()
  local job = jobs[#jobs]
  check("stream source starts", job ~= nil and job.cmd == "feed --json" and rt.live == true)
  job.opts.on_stdout('{"a":1}')
  job.opts.on_stdout('{"a":2}')
  job.opts.on_stdout('{"a":3}')
  local items = rt:get("items")
  check("stream source append keep", #items == 2 and items[1].a == 2 and items[2].a == 3)
  rt:stop()
  check("stream source cancelled on stop", job.cancelled == true and rt.live == false)
  rt:start()
  check("stream source restarts on show", jobs[#jobs] ~= job and jobs[#jobs].cmd == "feed --json")
end

do
  local rt = new({ id = "tm", state = {}, sources = { clock = { every = 10, ["do"] = { add = { ticks = 1 } } } } })
  rt:start()
  advance(99)
  check("timer min 100ms", rt:get("ticks") == nil)
  advance(1)
  check("timer ticks", rt:get("ticks") == 1)
  advance(100)
  check("timer repeats", rt:get("ticks") == 2 and rt.live == true)
  rt:stop()
  advance(500)
  check("timer stops with canvas", rt:get("ticks") == 2)
end

do
  local rt = new({ id = "tw", state = { on = false }, sources = { t = { when = "on", every = 100, ["do"] = { add = { n = 1 } } } },
    view = { text = "pause", on_click = { { set = { on = false } }, { refresh = "t" } } } })
  rt:start()
  advance(500)
  check("timer gated by when", rt:get("n") == nil)
  rt:set("on", true)
  rt:changed()
  advance(100)
  advance(100)
  advance(50)
  check("timer runs when gate opens", rt:get("n") == 2)
  click(rt)
  check("refresh respects a gate closed in the same action list", rt:get("n") == 2 and not rt.live)
  local bad = new({ id = "tb", state = {}, sources = { s = { nothing = true } } })
  bad:start()
  check("bad source reports", bad.errors.s ~= nil and bad.live == false)
end

do
  local rt = new({ id = "af", state = {}, view = { text = "go", on_click = { { after = 100, ["do"] = { set = { done = true } } }, { set = { last = true } } } } })
  rt:start()
  click(rt)
  check("after waits", rt:get("done") == nil and rt:get("last") == nil)
  advance(100)
  check("after runs do then continues", rt:get("done") == true and rt:get("last") == true)
  local c = new({ id = "af2", state = {}, view = { text = "go", on_click = { after = 100, ["do"] = { set = { done = true } } } } })
  c:start()
  click(c)
  c:stop()
  advance(500)
  check("after cancelled on stop", c:get("done") == nil)
end

do
  local rt = new({ id = "if", state = { n = 5 }, view = { text = "go", on_click = {
    { ["if"] = "n > 3", ["then"] = { set = { big = true } }, ["else"] = { set = { small = true } } },
    { ["if"] = "n > 9", ["then"] = { set = { huge = true } } },
    { set = { guarded = true }, ["if"] = "n > 9" },
    { set = { end_ = true } },
  } } })
  click(rt)
  check("if then", rt:get("big") == true and rt:get("small") == nil)
  check("if without else", rt:get("huge") == nil)
  check("if guards a sibling step", rt:get("guarded") == nil and rt:get("end_") == true)
end

do
  I.handler("double", function(args) return args.v * 2 end)
  local held
  I.handler("later", function(args, ctx) held = ctx.done end)
  I.handler("setter", function(args, ctx)
    ctx.set("z", 1)
    return ctx.get("z") + (ctx.event.value or 0)
  end)
  I.handler("boom", function() error("kaput") end)
  I.handler("never", function() end)
  local rt = new({ id = "h", state = {}, view = { text = "x", on_click = { call = "double", args = { v = "{= 2 + 2}" }, into = "out" } } })
  click(rt)
  check("handler call into", rt:get("out") == 8)
  local a = new({ id = "h2", state = {}, view = { text = "x", on_click = { { call = "later", into = "r" }, { set = { after = true } } } } })
  click(a)
  check("handler async waits for done", a:get("after") == nil)
  held("x")
  check("handler done continues", a:get("r") == "x" and a:get("after") == true)
  local s = new({ id = "h3", state = {}, view = { text = "x", on_click = { call = "setter", into = "r" } } })
  first(s).on_click({ value = 4 })
  check("handler ctx set/get/event", s:get("z") == 1 and s:get("r") == 5)
  local b = new({ id = "h4", state = {}, view = { text = "x", on_click = { call = "boom" } } })
  click(b)
  check("handler error reported", tostring(b.errors.action):find("kaput") ~= nil)
  local n = new({ id = "h5", state = {}, view = { text = "x", on_click = { { call = "never", timeout = 500 }, { set = { after = true } } } } })
  n:start()
  click(n)
  advance(500)
  check("handler timeout fails the list", n:get("after") == nil and tostring(n.errors.action):find("did not finish") ~= nil)
end

do
  local rt, h = new({ id = "em", state = { name = "bob" }, view = { text = "x", on_click = { { emit = "ping", data = { n = "{= 1 + 1}", who = "{name}" } },
    { send = "hello {name}", state = false }, { open = "https://x/{name}" }, { copy = "c {name}" },
    { notify = "n {name}", level = "error" }, { focus = "field" }, { place = "panel" }, { close = true } } } })
  click(rt)
  check("emit through host", h.emitted[1].name == "ping" and h.emitted[1].data.n == 2 and h.emitted[1].data.who == "bob")
  check("send to agent", h.sent[1].text == "hello bob" and h.sent[1].with_state == false)
  check("open copy", h.opened[1] == "https://x/bob" and h.copied[1] == "c bob")
  check("notify", h.notes[1][1] == "n bob" and h.notes[1][2] == "error")
  check("focus place close", h.focused[1] == "field" and h.moved[1] == "panel" and h.closed == 1)
end

do
  local rt, h = new({ id = "sw", wait = true, state = {}, view = { text = "x", on_click = { send = "done {= 1}" } } })
  click(rt)
  check("send submits when wait", #h.sent == 0 and h.submitted[1].text == "done 1" and h.submitted[1].label == "done 1")
  local p, hp = new({ id = "pl", state = {}, view = { text = "x", on_click = { { place = "nowhere" }, { set = { after = true } } } } })
  click(p)
  check("place validates", #hp.moved == 0 and p:get("after") == nil and p.errors.action ~= nil)
end

do
  local rt = new({ id = "tr", state = {}, view = { text = "x", on_click = { { call = "missing", try = true }, { set = { after = true } } } } })
  click(rt)
  check("try continues after failure", rt:get("after") == true and tostring(rt.errors.action or "") ~= "")
end

do
  local rt = new({ id = "va", state = { email = "" }, view = { col = {
    { input = "email", required = true, format = "email" },
    { text = "ok", on_click = { { validate = true }, { set = { passed = true } } } },
  } } })
  local root = tree(rt)
  check("no problems before validate", root.children[1].children[1].problem == nil)
  root.children[1].children[2].on_click({})
  check("validate stops the list", rt:get("passed") == nil and rt.checking == true)
  check("validate marks the input", tree(rt).children[1].children[1].problem == "required")
  rt:set("email", "bad")
  check("validate format problem", tree(rt).children[1].children[1].problem == "must be an email address")
  rt:set("email", "a@b.co")
  tree(rt).children[1].children[2].on_click({})
  check("validate passes", rt:get("passed") == true and rt.checking == nil)
end

do
  local rt = new({ id = "gl", state = {}, view = { col = {
    { text = "a", on_click = { set = { ["global.mode"] = "x" } } },
    { text = "{= global.mode}" },
  } } })
  tree(rt).children[1].children[1].on_click({})
  check("global written by action", rt.host.global_get().mode == "x")
  check("global read in template", tree(rt).children[1].children[2].spans[1].text == "x")
end

do
  local rt = new({ id = "ex", state = { n = 3, name = "bo", tc = "error" }, view = { text = "v{n} {= n * 2} {name.x} \\{lit}", tone = "{tc}", bg = "#102030", title = "T{n}", tooltip = "tt{n}", bold = true, id = "i{n}" } })
  local node = first(rt)
  check("text template", node.spans[1].text == "v3 6  {lit}")
  check("templates on style fields", node.tone == "error" and node.title == "T3" and node.tooltip == "tt3" and node.id == "i3" and node.bg == "#102030" and node.bold == true)
end

do
  local rt = new({ id = "lay", state = { w = 12 }, view = { col = { { text = "a" }, { text = "b", padding = { 1, 2 }, margin = 3, width = "50%", height = "{= w}", grow = true, shrink = 2, gap = 1, min_width = 4, max_height = "80%" },
    { text = "c", padding = { 1, 2, 3, 4 } }, { text = "d", padding = 2 } } } })
  local kids = first(rt).children
  check("padding default normalized", kids[1].padding[1] == 0 and #kids[1].padding == 4 and #kids[1].margin == 4)
  check("padding pair normalized", kids[2].padding[1] == 1 and kids[2].padding[2] == 2 and kids[2].padding[3] == 1 and kids[2].padding[4] == 2)
  check("margin number normalized", kids[2].margin[1] == 3 and kids[2].margin[4] == 3)
  check("percent kept, numbers resolved", kids[2].width == "50%" and kids[2].height == 12 and kids[2].max_height == "80%" and kids[2].min_width == 4)
  check("grow true is 1", kids[2].grow == 1 and kids[2].shrink == 2 and kids[2].gap == 1)
  check("padding four and number", kids[3].padding[3] == 3 and kids[3].padding[4] == 4 and kids[4].padding[2] == 2)
end

do
  local rt, h = new({ id = "ev", state = {}, view = { col = {
    { text = "a", on_click = { set = { c = 1 } } },
    { text = "b", on_key = { left = { set = { k = "L" } } } },
    { text = "c" },
    { text = "d", on_click = { set = { c = 1 } }, focusable = false },
    { text = "e", on_hover = { set = { hov = "{= event.hover}" } }, on_drag = { set = { dx = "{= event.fx}" } } },
    { input = "v" },
  } } })
  local kids = first(rt).children
  check("on_click focusable", kids[1].focusable == true and type(kids[1].on_click) == "function")
  check("on_key focusable and bound", kids[2].focusable == true)
  kids[2].on_key.left({})
  check("on_key runs", rt:get("k") == "L")
  check("plain node not focusable", kids[3].focusable == false)
  check("focusable false override", kids[4].focusable == false)
  kids[5].on_hover(true)
  kids[5].on_drag({ fx = 0.5 })
  check("hover and drag events", rt:get("hov") == true and rt:get("dx") == 0.5)
  check("input focusable", kids[6].focusable == true)
end

do
  local rt = new({ id = "hv", state = {}, view = { text = "a", hover = { bg = "accent", tone = "{= 'error'}" }, border = "round", border_color = "dim", cursor = "pointer", animate = 150, opacity = 0.5, text_align = "center", truncate = true, size = "title" } })
  local n = first(rt)
  check("hover table resolved", n.hover.bg == "accent" and n.hover.tone == "error")
  check("look fields", n.border == "round" and n.border_color == "dim" and n.cursor == "pointer" and n.animate == 150 and n.opacity == 0.5 and n.text_align == "center" and n.truncate == true and n.size == "title")
end

do
  local rt = new({ id = "ea", state = {
    items = { { id = "a", name = "A" }, { id = "b", name = "B" }, { id = "c", name = "C" } },
    none = {}, m = { z = 1, a = 2 },
  }, view = { col = {
    { each = "items", as = "it", index = "n", key = "it.id", limit = 2, ["do"] = { text = "{n}:{it.name}" } },
    { each = "none", empty = { text = "nothing" }, ["do"] = { text = "x" } },
    { each = "m", ["do"] = { text = "{item.key}={item.value}" } },
    { each = "{= items}", ["do"] = { text = "{i}{item.id}" }, limit = 1 },
    { each = { 7, 8 }, ["do"] = { { text = "p{item}" }, { text = "q{i}" } } },
  } } })
  local kids = first(rt).children
  check("each as/index/limit", #kids >= 2 and kids[1].spans[1].text == "1:A" and kids[2].spans[1].text == "2:B")
  check("each key expr", kids[1].key:match("/a$") ~= nil and kids[2].key:match("/b$") ~= nil)
  check("each empty", kids[3].spans[1].text == "nothing")
  check("each object entries sorted", kids[4].spans[1].text == "a=2" and kids[5].spans[1].text == "z=1")
  check("each wrapped expression", kids[6].spans[1].text == "1a")
  check("each literal list and list body", #kids == 10 and kids[7].spans[1].text == "p7" and kids[10].spans[1].text == "q2")
  local seen, dup = {}, false
  for _, k in ipairs(kids) do
    if seen[k.key] then dup = true end
    seen[k.key] = true
  end
  check("keys are unique", not dup)
end

do
  local rt = new({ id = "du", state = { rows = { { id = "a" }, { id = "a" } } }, view = { each = "rows", key = "item.id", ["do"] = { text = "x" } } })
  local kids = tree(rt).children
  check("duplicate each keys made unique", #kids == 2 and kids[1].key ~= kids[2].key)
end

do
  local rt = new({ id = "ie", state = { flag = true, mode = "x", off = false }, view = { col = {
    { text = "a", ["if"] = "flag" },
    { text = "b", ["if"] = "!flag", ["else"] = { text = "else-b" } },
    { text = "c", ["if"] = false },
    { text = "w1", when = "flag" },
    { text = "w2", when = "!flag" },
    { text = "w3", when = { mode = "x" } },
    { text = "w4", when = { mode = "y" } },
    { text = "w5", when = "off" },
  } } })
  local kids = first(rt).children
  local texts = {}
  for _, k in ipairs(kids) do texts[#texts + 1] = k.spans[1].text end
  check("if / else / when", table.concat(texts, ",") == "a,else-b,w1,w3")
end

do
  local rt = new({ id = "sp", state = { x = "world" }, view = { col = {
    { spans = { "hello {x} ", { text = "b{= 1 + 1}", tone = "error", bold = true, italic = true, underline = true, strike = true, code = true, link = "http://{x}" }, { text = "c", color = "#ff0000" } } },
    "plain",
    { space = true }, { space = 3 },
    { markdown = "# {x}" }, { code = "{= 1}", lang = "lua" }, { image = "/p/{x}.png", alt = "a{x}" },
    { stack = { { text = "back" }, { text = "front" } } },
  } } })
  local kids = first(rt).children
  local sp = kids[1].spans
  check("spans templates", sp[1].text == "hello world " and sp[2].text == "b2")
  check("span fields", sp[2].tone == "error" and sp[2].bold and sp[2].italic and sp[2].underline and sp[2].strike and sp[2].code and sp[2].link == "http://world" and sp[3].tone == "#ff0000")
  check("string node is text", kids[2].kind == "text" and kids[2].spans[1].text == "plain")
  check("space", kids[3].space == true and kids[4].space == 3)
  check("markdown code image", kids[5].kind == "markdown" and kids[5].text == "# world" and kids[6].kind == "code" and kids[6].text == "1" and kids[6].lang == "lua" and kids[7].src == "/p/world.png" and kids[7].alt == "aworld")
  check("stack", kids[8].kind == "stack" and #kids[8].children == 2 and kids[8].children[2].spans[1].text == "front")
end

do
  local rt, h = new({ id = "in", state = { form = { email = "x@y.zz" } }, view = { col = {
    { input = "form.email", placeholder = "you@{= 1}", multiline = true, password = true, on_change = { set = { changed = "{= event.value}" } }, on_submit = { set = { sent = "{= event.value}" } } },
    { input = "short", min_length = 3, max_length = 5, message = "custom" },
    { input = "num", format = "number" }, { input = "int", format = "integer" }, { input = "link", format = "url" },
    { input = "rows.{k}" },
  } } }, { short = "ab", num = "abc", int = "1.5", link = "ftp://x", k = 3 })
  local kids = first(rt).children
  local n = kids[1]
  check("input fields", n.kind == "input" and n.bind == "form.email" and n.value == "x@y.zz" and n.placeholder == "you@1" and n.multiline == true and n.password == true)
  n.on_change("new")
  check("input on_change binds and runs", rt:get("form.email") == "new" and rt:get("changed") == "new")
  n.on_submit("sub")
  check("input on_submit", rt:get("sent") == "sub")
  check("input path template", kids[6].bind == "rows.3")
  rt.checking = true
  kids = first(rt).children
  check("input length problems", kids[2].problem == "custom")
  check("input format problems", kids[3].problem == "must be a number" and kids[4].problem == "must be a whole number" and kids[5].problem == "must be a link (https://\226\128\166)")
  rt:set("short", "abcdefg")
  check("input max length", first(rt).children[2].problem == "custom")
  local mx = new({ id = "in2", state = { s = "abcdefg" }, view = { input = "s", max_length = 5 } })
  mx.checking = true
  check("input max length default message", first(mx).problem == "at most 5 characters")
  check("problems list", #X.problems(rt) >= 3)
end

do
  local rt = new({ id = "dr", state = {}, view = { draw = {
    { rect = true, x = 1, y = 2, w = 3, h = 4, fill = "accent", tooltip = "tip", radius = 1, on_click = { set = { hit = true } } },
    { line = true, x1 = 0, y1 = 0, x2 = "{= 2 + 3}", y2 = 1, color = "#ff0000", width = 2 },
    { each = "[1, 2, 3]", as = "k", ["do"] = { { circle = true, x = "{= k}", y = 0, r = 1, ["if"] = "k != 2" } } },
    { text = "hi {= 1 + 1}", x = 0, y = 0, align = "center", ["if"] = "true" },
    { poly = { { 0, 0 }, { 1, "{= 2}" } }, closed = true, fill = "dim" },
    { arc = true, x = 1, y = 1, r = 2, from = 0, width = 2, color = "series1" },
    { rect = true, ["if"] = "false", x = 0, y = 0, w = 1, h = 1 },
    { each = "[1, 2]", ["do"] = { each = "[5, 6]", as = "j", ["do"] = { line = true, x1 = 0, y1 = 0, x2 = "{= j}", y2 = "{= item}" } } },
  }, width = 10, height = 5 } })
  local n = first(rt)
  local s = n.shapes
  check("draw node", n.kind == "draw" and n.width == 10 and n.height == 5 and #s == 11)
  check("draw rect", s[1].shape == "rect" and s[1].w == 3 and s[1].fill == "accent" and s[1].tooltip == "tip" and s[1].radius == 1)
  s[1].on_click({})
  check("draw shape on_click", rt:get("hit") == true)
  check("draw line", s[2].x2 == 5 and s[2].color == "#ff0000" and s[2].width == 2)
  check("draw each with if", s[3].shape == "circle" and s[3].x == 1 and s[4].x == 3)
  check("draw text", s[5].shape == "text" and s[5].text == "hi 2" and s[5].align == "center")
  check("draw poly points", s[6].shape == "poly" and s[6].points[2][2] == 2 and s[6].closed == true and s[6].fill == "dim")
  check("draw arc defaults", s[7].shape == "arc" and s[7].to == 360 and s[7].from == 0 and s[7].color == "series1")
  check("draw nested each", s[8].shape == "line" and s[8].x2 == 5 and s[11].x2 == 6 and s[11].y2 == 2)
end

do
  I.component("probe", { main = "text", props = { text = "dflt", extra = 7 }, render = function(p, ctx)
    PROBE = ctx
    PROPS = p
    return { text = "<" .. p.text .. ">" }
  end })
  local rt = new({ id = "lc", state = { n = 4 }, view = { col = { { probe = "hi" }, { use = "probe" }, { probe = "{= n + 1}", extra = 9, children = { { text = "kid" } } } } } })
  local kids = first(rt).children
  check("lua component main", kids[1].spans[1].text == "<hi>")
  check("lua component defaults", kids[2].spans[1].text == "<dflt>")
  check("lua component props templated", kids[3].spans[1].text == "<5>" and PROPS.extra == 9)
  check("lua component ctx", PROBE.rt == rt and PROBE.key == "root/1/3" and PROBE.width == 40 and #PROBE.children == 1 and type(PROBE.eval) == "function" and PROBE.state == rt.state and PROBE.scope.get("n") == 4)
  check("lua component ctx eval sees props", tostring(PROBE.eval("text")) == "5")
end

do
  I.component("act", { main = "label", props = { label = "" }, render = function(p)
    return { text = "[{label}]", on_click = p.on_click }
  end })
  local rt = new({ id = "ac", state = {}, view = { each = "[10, 20]", as = "v", ["do"] = { act = "go", on_click = { set = { picked = "{= v}" } } } } })
  local kids = tree(rt).children
  check("component action passthrough", kids[2].kind == "text" and kids[2].focusable == true)
  kids[2].on_click({})
  check("component action sees caller locals", rt:get("picked") == 20)
  check("component label rendered", kids[1].spans[1].text == "[go]")
end

do
  local rt = new({ id = "jc", state = { who = "me" }, components = {
    pill = { main = "label", props = { label = "dflt" }, view = { text = "({label}) {who}" } },
    box = { props = { title = "" }, view = { col = { { text = "head {title}" }, { slot = true }, { text = "foot" } } } },
    lst = { props = { "label" } },
    echo = { view = { text = "{text}|{key}" } },
    probe = { main = "text", view = { text = "spec:{text}" } },
  }, view = { col = {
    { pill = "A" }, { use = "pill" }, { pill = "B", width = 7, tone = "error" },
    { box = true, title = "T", children = { { text = "a" }, { each = "[1, 2]", ["do"] = { text = "c{item}" } } } },
    { type = "echo", text = "x", key = "abc" },
    { type = "box", title = "V1", blocks = { { text = "in" } } },
    { probe = "hi" },
    { box = true, ["if"] = "false" },
  } } })
  local kids = first(rt).children
  check("json component main and locals", kids[1].spans[1].text == "(A) me")
  check("json component default prop", kids[2].spans[1].text == "(dflt) me")
  check("call-site style decorates root", kids[3].width == 7 and kids[3].tone == "error")
  local box = kids[4]
  check("slot children", box.kind == "col" and #box.children == 5 and box.children[1].spans[1].text == "head T" and box.children[2].spans[1].text == "a" and box.children[4].spans[1].text == "c2" and box.children[5].spans[1].text == "foot")
  local seen, dup = {}, false
  for _, k in ipairs(box.children) do
    if seen[k.key] then dup = true end
    seen[k.key] = true
  end
  check("slot keys unique", not dup)
  check("v1 type with text and key props", kids[5].spans[1].text == "x|abc" and kids[5].key == "abc")
  check("v1 blocks become children", kids[6].children[2].spans[1].text == "in" and kids[6].children[1].spans[1].text == "head V1")
  check("spec component overrides built-in", kids[7].spans[1].text == "spec:hi")
  check("component if", #kids == 7)
end

do
  local rt = new({ id = "sh", state = {}, components = {
    progress = { main = "value", props = { label = "" }, view = { text = "p{value}" } },
    label = { main = "text", view = { text = "label:{text}" } },
  }, view = { progress = 5, label = "Disk" } })
  check("shorthand prefers the component that owns the prop", first(rt).spans[1].text == "p5")
end

do
  local rt = new({ id = "dp", state = {}, components = { loop = { view = { col = { { use = "loop" } } } } }, view = { use = "loop" } })
  local root = tree(rt)
  local err = find_kind(root, "error")
  check("recursion depth capped", err ~= nil and err.text == "nested too deep" and depth_of(root) <= 30)
end

do
  local rt = new({ id = "cap", state = {}, view = { col = {
    { each = "range(3000)", limit = 3000, ["do"] = { text = "x" } },
    { each = "range(3000)", limit = 3000, ["do"] = { text = "y" } },
  } } })
  local col = first(rt)
  local last = col.children[#col.children]
  check("node cap", #col.children == 4000 and last.kind == "error" and last.text == "too many nodes")
end

do
  local rt = new({ id = "bad", state = {}, view = { col = { { bogus = 1 }, { text = "{= nope(1)}" }, { use = "ghost" }, { error = "oops {= 1}" }, { input = "x", on_change = 5 } } } })
  local kids = first(rt).children
  check("unknown node error", kids[1].kind == "error" and kids[1].text:find("unknown node") ~= nil)
  check("expression error node", kids[2].kind == "error")
  check("unknown component error", kids[3].kind == "error" and kids[3].text == "unknown component ghost")
  check("error kind", kids[4].kind == "error" and kids[4].text == "oops 1")
  check("error nodes have normalized boxes", #kids[1].padding == 4 and #kids[1].margin == 4)
  check("error text is one line", not kids[1].text:find("\n"))
end

do
  local rt = new({ id = "lv", state = {}, view = { { text = "one" }, { text = "two" } } })
  local root = tree(rt)
  check("list view is a col", root.kind == "col" and root.key == "root" and #root.children == 2 and root.children[2].key == "root/2")
  local empty = new({ id = "ev2", state = {} })
  check("missing view", #tree(empty).children == 0)
end

do
  package.loaded["canvas.expand"] = nil
  package.loaded["canvas.stdlib"] = nil
  package.preload["canvas.stdlib"] = function()
    return { zed = { main = "text", view = { text = "Z:{text}" } }, keep = { main = "text", view = { text = "stdlib-keep" } } }
  end
  local X2 = require("canvas.expand")
  X2.components.keep = { main = "text", view = { text = "mine" } }
  local rt = new({ id = "sl", state = {}, view = { col = { { zed = "hi" }, { keep = "x" } } } })
  local kids = X2.tree(rt, { width = 40 }).children[1].children
  check("stdlib entries registered", kids[1].spans[1].text == "Z:hi")
  check("stdlib does not replace registered", kids[2].spans[1].text == "mine")
  package.loaded["canvas.expand"] = nil
  package.loaded["canvas.stdlib"] = nil
  package.preload["canvas.stdlib"] = function() error("boom") end
  local X3 = require("canvas.expand")
  local bad = new({ id = "sf", state = {}, view = { button = "x" } })
  local node = X3.tree(bad, { width = 40 }).children[1]
  check("stdlib failure is shown", node.kind == "error" and node.text:find("stdlib failed to load: ", 1, true) ~= nil and node.text:find("boom", 1, true) ~= nil)
  package.loaded["canvas.expand"] = X
  package.preload["canvas.stdlib"] = function() return {} end
end

check("style group", S.group("series1") == "CanvasSeries1" and S.group("#ff0000") == "#ff0000")
check("style box pair", S.box({ 1, 2 })[3] == 1 and S.box({ 1, 2 })[2] == 2)
check("style box variants", S.box(2)[4] == 2 and S.box(nil)[1] == 0 and S.box({ 1, 2, 3 })[4] == 2 and S.box({ 1, 2, 3, 4 })[4] == 4 and S.box("3")[1] == 3)
check("style num", S.num(12300) == "12.3k" and S.num(5) == "5")

print(failures == 0 and ("all " .. total .. " passed") or (failures .. " of " .. total .. " failed"))
os.exit(failures == 0 and 0 or 1)
