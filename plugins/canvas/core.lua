local P = require("canvas.patch")
local C = require("canvas.spec")

local MAX_SAVED = 300
local MAX_APPS = 100
local MAX_GLOBAL = 64 * 1024
local MAX_IDS = 2000
local MAX_OPS = 100

local DESCRIPTION = [==[
Show a canvas in the chat, the sidebar or a popup: a small live app (stats, tables, charts, forms, controls) written as JSON, with expressions, live sources and events. Same in the terminal and the desktop app.

Args: id (stable; the same id replaces that canvas), title, place (chat|panel|popup), state, computed {name: expr} (read as plain names), sources {name: source}, watch {expr: actions | {debounce: ms, do: actions}}, on {load: actions, <event>: actions}, components {name: {props: {p: default}, main: "p", view: node}}, view (a node, or a list = column), wait (true: the call returns the state when a send action runs), timeout (seconds).
Without view: update in place {id, state: {"a.b": v}, append: {k: v|[v]}, keep: n, title}; read {id, read: true}; run on[event] {id, emit: "event", data: {...}}; open a saved app {app: "name", state: {...}}.

NODES: one kind key whose value is the content; other keys are props.
col|row|stack: [nodes] (stack overlays). text: template. spans: ["str", {text, tone, bold, italic, underline, strike, code, link}]. input: state path to edit (placeholder, multiline, password, format email|url|number|integer, required, min_length, max_length, on_change, on_submit). draw: [shapes] with width+height in cells; shapes {rect:true,x,y,w,h,fill,stroke,radius} {line:true,x1,y1,x2,y2,color,width} {circle:true,x,y,r,fill,stroke} {poly:[[x,y]],color,fill,closed} {text:"s",x,y,color,align} {arc:true,x,y,r,from,to,width,color} (degrees, 0 = up); a shape may be {each,as,do} or have if. image: path (alt). markdown: template. code: template (lang). space: n | true (grow).
each: list expression (an object gives {key,value} entries) with as (item), index (i, 1-based), do: node|[nodes], key: expr, empty: node, limit.
use: component name, other fields are props, children: [nodes] fill the view's {slot: true}. Or put the component name as the kind key with its main value: {button: "Save", primary: true}. error: message.
Any node: if: expr, else: node. Layout in cells (1 cell = one terminal character): width height min_width max_width min_height max_height (n | "50%") grow shrink gap padding margin (n | [v,h] | [t,r,b,l]) align (start|center|end|stretch) justify (start|center|end|between) wrap scroll. For responsive equal columns set min_item_width on row or stats; they wrap to fit.
Look: tone (normal|dim|accent|success|warning|error|series1..series6|#hex) bg border (true|round|single|heavy|double|dashed) border_color title bold italic underline strike size (small|body|lead|title) text_align truncate hover {bg,tone,border_color} tooltip animate.
Events (actions): on_click on_change on_submit on_hover on_drag on_key {"left": actions, "ctrl+s": actions}. on_click/on_key make a node focusable. key: stable identity; id: target of focus.

TEMPLATES: every string field. "{= expr}" as the whole string is the raw value (number, list); inside text it interpolates; {a.b} is a plain path; \{ is a literal brace.
EXPRESSIONS (JS-like): 1, 'str', true, false, null, [a, b], {k: v}; a.b, a[1] (1-based); + - * / % (+ joins strings), == != < <= > >=, && || ! ??, c ? a : b, x in list, lambdas x => e and (x, i) => e. Names: each vars, props, event, computed, state, global (shared stores), canvas {id,title,place,width}, now (ms).
Functions (pure): len count sum avg min max round(x,n) floor ceil abs clamp(x,lo,hi) pct(a,b) num str json parse upper lower trim contains starts ends replace(s,a,b) split join(list,sep) pad slice(x,from,to) first last keys values entries map(list,f|key) filter find findi some every sort(list,key?) sortdesc reverse unique group(list,key) pluck range(n|a,b,step) concat push remove(list,i) set(obj,k,v) merge fmt (12.3k) fixed(x,n) bytes dur(ms) ago(ms) date(ms,'YYYY-MM-DD HH:mm') if(c,a,b) lerp scale(v,lo,hi,a,b) ticks type match(s,lua_pattern) sin(deg) cos(deg) atan2(y,x) sqrt pow random(a?,b?).

ACTIONS: one step object or a list, run in order; strings are templates evaluated when run ("{= x + 1}" gives a number). One step key per object; a failing step stops the list unless try: true.
set {"path": v} (global.x = shared store), toggle "path", add {"path": n}, push {"path": v}, remove {"path": i}, unset "path"; run "cmd" (shell in the chat folder, interpolations are shell-quoted; into, as json|text|lines, busy, then, catch; event.result / event.error); stream "cmd" (into|append, keep, as, on_line); stop "name"; refresh "source"; after ms + do; if expr + then/else; call "handler" + args, into; emit "event" + data (runs on[event] in every open canvas); send "message" (+ state: false to omit state; reaches you as "[canvas id] message", or returns from a waiting call); open "path|url"; copy "text"; notify "text" + level; close true; place "chat|panel|popup"; focus "id"; flash "text" + tone; validate true (marks bad required/format inputs and stops).
SOURCES (run while shown): {run: "cmd", every: s (5), for: s, into, as} polls (a JSON object printed merges into state); {stream: "cmd", into|append, keep, as}; {every: ms, do: actions} a timer. when: expr limits it.

BUILT-IN COMPONENTS {name: main, props}: heading label badge tags(items) divider card(title; children) button(label; on_click, primary, tone, disabled) link toggle|checkbox(label; bind) choice(bind; options, multiple) slider(bind; min,max,step) number(bind) date(bind) progress(value; label,max) gauge(value,min,max,unit) stat(label; value,unit,prefix,delta,good,trend) stats(items) kv(items:[{label,value,tone}]) list(items) table(columns, rows; sort, page, select, on_select) tabs(bind; tabs:[{label,view}]) chart(chart: bar|column|line|area|spark|pie|scatter; items | labels+series:[{name,values}]; stacked,min,max,unit,height) sparkline(values) heatmap(values) timeline(items:[{time,title,text,tone}]) tree(items) log(lines) spinner kbd empty alert(text; tone) steps(items; current) flow(nodes:[{id,label,tone,on_click}], edges:[{from,to,label,tone}]; bind = current node id).

EXAMPLES
Dashboard: {"id":"ci","title":"CI","place":"panel","state":{"runs":[]},"computed":{"bad":"count(runs, r => r.status != 'ok')"},"sources":{"poll":{"run":"gh run list --json name,status","every":30,"into":"runs","as":"json"}},"view":[{"text":"{= len(runs)} runs, {= bad} failing","tone":"{= bad > 0 ? 'error' : 'success'}"},{"each":"runs","as":"r","do":{"row":[{"text":"{= r.name}","grow":1,"truncate":true},{"badge":"{= r.status}"}]}}]}
Form: {"id":"rel","place":"popup","wait":true,"state":{"tag":"","bump":"patch"},"view":[{"input":"tag","placeholder":"v1.2.0","required":true},{"choice":"bump","options":["patch","minor","major"]},{"button":"Release","primary":true,"on_click":[{"validate":true},{"send":"release {= tag} ({= bump})"}]}]}
Component: {"id":"b","components":{"step":{"props":{"title":"","tone":"accent"},"main":"title","view":{"col":[{"text":"{= title}","tone":"{= tone}","bold":true},{"slot":true}],"border":true,"padding":1}}},"view":[{"step":"Build","tone":"success","children":[{"text":"42 passed"}]}]}]==]

local submitted, waiting = {}, {}

local ok, loaded = pcall(bone.state.load, "canvas")
local store = ok and type(loaded) == "table" and loaded or {}
store.canvases = type(store.canvases) == "table" and store.canvases or {}
store.apps = type(store.apps) == "table" and store.apps or {}
store.global = type(store.global) == "table" and store.global or {}

local function save()
  pcall(bone.state.save, "canvas", store)
end

local function count(t)
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end

local function trim()
  local keys = {}
  for k, e in pairs(store.canvases) do keys[#keys + 1] = { k, tonumber(e.at) or 0 } end
  if #keys <= MAX_SAVED then return end
  table.sort(keys, function(a, b) return a[2] > b[2] end)
  for i = MAX_SAVED + 1, #keys do store.canvases[keys[i][1]] = nil end
end

local function entry(key)
  local e = store.canvases[key]
  if type(e) ~= "table" then
    e = { state = {}, ids = {}, ops = {} }
    store.canvases[key] = e
    trim()
  end
  e.state = type(e.state) == "table" and e.state or {}
  e.ids = type(e.ids) == "table" and e.ids or {}
  e.ops = type(e.ops) == "table" and e.ops or {}
  e.at = os.time()
  return e
end

local function push(list, item, cap)
  list[#list + 1] = item
  while #list > cap do table.remove(list, 1) end
end

local function remember_call(key, call_id, args)
  local e = entry(key)
  e.base, e.ids, e.ops, e.state = call_id, { call_id }, {}, {}
  for k, v in pairs(type(args.state) == "table" and args.state or {}) do e.state[k] = P.copy(v) end
  save()
end

local function remember_patch(key, call_id, args)
  local e = entry(key)
  local op = { state = args.state, append = args.append, keep = args.keep, title = args.title }
  P.apply(e.state, op)
  push(e.ids, call_id, MAX_IDS)
  push(e.ops, { id = call_id, op = op }, MAX_OPS)
  save()
end

local function changed_keys(args)
  local names = {}
  for k in pairs(type(args.state) == "table" and args.state or {}) do names[#names + 1] = tostring(k) end
  for k in pairs(type(args.append) == "table" and args.append or {}) do names[#names + 1] = tostring(k) .. " (appended)" end
  table.sort(names)
  return #names > 0 and table.concat(names, ", ") or "the title"
end

local function open_app(args)
  local saved = type(args.app) == "string" and store.apps[args.app]
  if type(saved) ~= "table" or type(saved.spec) ~= "table" then
    return nil, ("no saved app named %q (see /canvas apps)"):format(tostring(args.app))
  end
  return C.open(saved.spec, args)
end

local function read(args, key)
  local e = store.canvases[key]
  if type(e) ~= "table" then
    return nil, ("no canvas named %q in this chat yet; show one first"):format(args.id)
  end
  return bone.json.encode({ canvas = args.id, state = e.state or {}, updated = os.date("%Y-%m-%d %H:%M:%S", e.at or os.time()) })
end

local function emit(args, key)
  if type(store.canvases[key]) ~= "table" then
    return nil, ("no canvas named %q in this chat yet; show one first"):format(args.id)
  end
  return ("Sent event %q to canvas %q."):format(args.emit, args.id)
end

local function where(place)
  if place == "panel" then return "in the sidebar" end
  if place == "popup" then return "in a popup" end
  return "in the chat"
end

bone.tool.register({
  name = "canvas",
  description = DESCRIPTION,
  parameters = {
    type = "object",
    properties = {
      id = { type = "string", description = "Stable name; reuse it to update this canvas." },
      title = { type = "string" },
      place = { type = "string", enum = { "chat", "panel", "popup" } },
      view = { description = "A node, or a list of nodes (a column). See the description." },
      state = { type = "object", description = "Starting values for controls and bindings; without view, values to change in place." },
      computed = { type = "object", description = "Derived values: name to expression." },
      sources = { type = "object", description = "Live data: name to a source (run, stream or a timer)." },
      watch = { type = "object", description = "Expression to actions, run when it changes." },
      on = { type = "object", description = "Event name to actions; load runs when shown." },
      components = { type = "object", description = "Reusable views: name to {props, main, view}." },
      append = { type = "object", description = "Without view: values to add to the end of state lists." },
      keep = { type = "number", description = "With append: the longest a list may grow (default 200)." },
      read = { type = "boolean", description = "Return the canvas's current state." },
      emit = { type = "string", description = "Run the canvas's on[event] with data." },
      data = { type = "object", description = "With emit: the event data." },
      app = { type = "string", description = "Show a saved app by name, with state merged in." },
      wait = { type = "boolean", description = "Wait for the user to submit and return the state." },
      timeout = { type = "number", description = "Seconds to wait with wait = true (default 1800)." },
    },
    required = { "id" },
  },
  display = { title = "title", summary = "showed a canvas", running = "showing a canvas" },
  run = function(args, ctx)
    if args.app ~= nil then
      local spec, err = open_app(args)
      if not spec then return nil, err end
      args = spec
    end
    local err = C.check(args)
    if err then return nil, err end
    local key = (ctx.session_id or "") .. "|" .. args.id
    if args.read then return read(args, key) end
    if args.emit ~= nil then return emit(args, key) end
    if P.is_patch(args) then
      if type(store.canvases[key]) ~= "table" then
        return nil, ("no canvas named %q in this chat yet; show one first"):format(args.id)
      end
      remember_patch(key, ctx.call_id, args)
      return ("Updated canvas %q in place: %s."):format(args.id, changed_keys(args))
    end
    remember_call(key, ctx.call_id, args)
    local shown = ("Showed canvas %q %s."):format(args.id, where(args.place))
    if not args.wait then
      return shown .. " Controls that send reach you as a user message starting [canvas " .. args.id .. "]."
    end
    local call = ctx.call_id
    waiting[call] = key
    local limit = math.max(10, math.min(tonumber(args.timeout) or 1800, 86400))
    local deadline = os.time() + limit
    while not submitted[call] do
      if os.time() > deadline then
        waiting[call], submitted[call] = nil, nil
        return shown .. " The user did not submit it within " .. limit .. " seconds."
      end
      if bone.sleep(250) == nil then
        waiting[call], submitted[call] = nil, nil
        return nil, "cancelled before the user submitted the canvas"
      end
    end
    local got = submitted[call]
    waiting[call], submitted[call] = nil, nil
    return bone.json.encode({ canvas = args.id, action = got.action, message = got.message, state = got.state })
  end,
})

bone.rpc.register("canvas.submit", function(args)
  if type(args) ~= "table" or type(args.call_id) ~= "string" then error("call_id is required") end
  local state = type(args.state) == "table" and args.state or {}
  local key = waiting[args.call_id] or (type(args.key) == "string" and args.key or nil)
  if key and type(store.canvases[key]) == "table" then
    local e = store.canvases[key]
    e.state = P.copy(state)
    e.at = os.time()
    save()
  end
  if waiting[args.call_id] then
    submitted[args.call_id] = { action = args.action, message = args.message, state = state }
  end
  return { ok = true }
end)

bone.rpc.register("canvas.sync", function(args)
  if type(args) ~= "table" or type(args.key) ~= "string" or type(args.state) ~= "table" then
    error("key and state are required")
  end
  local e = entry(args.key)
  e.state = P.copy(args.state)
  local after
  if args.call == e.base then after = 0 end
  for i, o in ipairs(e.ops) do
    if o.id == args.call then after = i end
  end
  if after then
    for i = after + 1, #e.ops do P.apply(e.state, e.ops[i].op) end
  end
  save()
  return { ok = true }
end)

bone.rpc.register("canvas.load", function(args)
  local prefix = type(args) == "table" and type(args.session) == "string" and (args.session .. "|") or nil
  local out = {}
  for key, e in pairs(store.canvases) do
    if type(e) == "table" and (not prefix or key:sub(1, #prefix) == prefix) then
      out[key] = { state = e.state, calls = e.ids }
    end
  end
  return { canvases = out }
end)

bone.rpc.register("canvas.global", function(args)
  if type(args) ~= "table" then error("op is required") end
  if args.op == "get" then return store.global end
  if args.op ~= "set" or type(args.path) ~= "string" or args.path == "" then error("set needs a path") end
  local path = (args.path:gsub("^global%.", ""))
  local next_global = P.copy(store.global)
  P.set(next_global, path, P.copy(args.value))
  if #bone.json.encode(next_global) > MAX_GLOBAL then error("the global store is full (over 64 KB)") end
  store.global = next_global
  save()
  return { ok = true }
end)

bone.rpc.register("canvas.apps", function(args)
  if type(args) ~= "table" then error("op is required") end
  if args.op == "list" then
    local out = {}
    for name, a in pairs(store.apps) do
      local spec = type(a) == "table" and type(a.spec) == "table" and a.spec or {}
      out[#out + 1] = { name = name, title = spec.title or name, at = type(a) == "table" and a.at or 0 }
    end
    table.sort(out, function(x, y) return x.name < y.name end)
    return { apps = out }
  end
  local name = args.name
  if type(name) ~= "string" or not name:match("^[%w_.%-]+$") or #name > 64 then
    error("name must be 1-64 letters, digits, _ . or -")
  end
  if args.op == "get" then
    local a = store.apps[name]
    if type(a) ~= "table" then error("no saved app named " .. name) end
    return { name = name, spec = a.spec }
  end
  if args.op == "delete" then
    store.apps[name] = nil
    save()
    return { ok = true }
  end
  if args.op == "save" then
    if type(args.spec) ~= "table" or type(args.spec.view) ~= "table" then error("spec needs a view") end
    local err = C.spec(args.spec)
    if err then error(err) end
    if store.apps[name] == nil and count(store.apps) >= MAX_APPS then
      error("too many saved apps (at most " .. MAX_APPS .. "); delete one first")
    end
    store.apps[name] = { spec = P.copy(args.spec), at = os.time() }
    save()
    return { ok = true }
  end
  error("op must be list, get, save or delete")
end)
