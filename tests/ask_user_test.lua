local function same(a, b)
  if type(a) ~= type(b) then
    return false
  end
  if type(a) ~= "table" then
    return a == b
  end
  for k, v in pairs(a) do
    if not same(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

local function assert_same(a, b, note)
  if not same(a, b) then
    local function show(v)
      if type(v) ~= "table" then
        return tostring(v)
      end
      local parts = {}
      for k, x in pairs(v) do
        parts[#parts + 1] = tostring(k) .. "=" .. show(x)
      end
      table.sort(parts)
      return "{" .. table.concat(parts, ",") .. "}"
    end
    error((note or "mismatch") .. ": " .. show(a) .. " vs " .. show(b), 2)
  end
end

do
  local registered, asked, reply
  bone = {
    tool = { register = function(spec) registered = spec end },
    json = { decode = function() return {} end },
    ask = function(spec)
      asked = spec
      return reply
    end,
  }
  dofile("plugins/ask_user/core.lua")
  assert(registered.name == "ask_user")
  local ok, err = registered.run({})
  assert(ok == nil and err:find("at least one", 1, true))
  ok, err = registered.run({ questions = { "nope" } })
  assert(ok == nil and err:find("question text", 1, true))

  reply = { answers = { { value = "B", label = "Bee", index = 2 }, { value = true, label = "Yes", index = 1 }, { skipped = true } } }
  local result, _, extra = registered.run({
    questions = {
      { question = "Pick", options = { "A", { label = "Bee", value = "B", recommended = true } } },
      { question = "Go?", type = "confirm", default = true },
      { question = "Notes", optional = true, min = "x" },
    },
  })
  assert(asked.kind == "ask_form" and #asked.questions == 3)
  assert_same(asked.questions[1].type, "single_select")
  assert_same(asked.questions[3], { text = "Notes", type = "text_input", options = {}, optional = true })
  assert(result.cancelled == false)
  assert_same(result.answers[1], { question = "Pick", type = "single_select", value = "B", label = "Bee", index = 2 })
  assert_same(result.answers[2], { question = "Go?", type = "confirm", value = true, label = "Yes", index = 1 })
  assert_same(result.answers[3], { question = "Notes", type = "text_input", skipped = true })
  assert(extra.display == "Pick → Bee\nGo? → Yes\nNotes → (skipped)", extra.display)

  reply = "cancelled"
  result, _, extra = registered.run({ questions = { { question = "Stop" } } })
  assert(result.cancelled == true and #result.answers == 0 and extra.display == "cancelled")
  reply = nil
  result = registered.run({ questions = { { question = "Stop" } } })
  assert(result.cancelled == true)
end

local now = 10000
local prompt = "draft"
local session = { session_id = "s" }
local handlers = {}
local shutdowns = {}
local requests = {}
local focused
local gui_focus
local keys = {}
local popups = {}
local next_popup = 0

local function fire(event, data)
  for _, fn in ipairs(handlers[event] or {}) do
    fn(data or {})
  end
end

local function shutdown()
  for i = #shutdowns, 1, -1 do
    shutdowns[i]()
  end
  shutdowns = {}
  for k in pairs(handlers) do
    handlers[k] = nil
  end
end

local function text_of(node)
  local parts = {}
  local function walk(n)
    if type(n) ~= "table" then
      return
    end
    if type(n[1]) == "string" then
      parts[#parts + 1] = n[1]
    end
    if type(n.text) == "string" then
      parts[#parts + 1] = n.text
    end
    for _, c in ipairs(n.spans or {}) do
      walk(c)
    end
    for _, c in ipairs(n) do
      walk(c)
    end
  end
  walk(node)
  return table.concat(parts, "\n")
end

local function find_node(node, id)
  if type(node) ~= "table" then
    return nil
  end
  if node.id == id then
    return node
  end
  for _, child in ipairs(node) do
    local found = find_node(child, id)
    if found then
      return found
    end
  end
end

local function last_respond()
  for i = #requests, 1, -1 do
    if requests[i].method == "ask/respond" then
      return requests[i].params
    end
  end
end

bone = {
  now = function() return now end,
  has_capability = function() return false end,
  notify = function() end,
  on = function(event, fn)
    handlers[event] = handlers[event] or {}
    handlers[event][#handlers[event] + 1] = fn
  end,
  request = function(method, params, cb)
    requests[#requests + 1] = { method = method, params = params, cb = cb }
  end,
  plugin = { on_shutdown = function(fn) shutdowns[#shutdowns + 1] = fn end },
  chat = { session = function() return session end },
  hl = { get = function() return { fg = "#fff", bg = "#111" } end, set = function() end },
  markdown = {
    parse = function(text)
      return { { kind = "code", lines = { (text:gsub("```%w*\n?", ""):gsub("\n$", "")) } } }
    end,
  },
  text = {
    wrap = function(spans) return { spans } end,
    truncate = function(s) return s end,
    width = function(s) return #tostring(s) end,
  },
  prompt = {
    get = function() return prompt end,
    set = function(s) prompt = s end,
    info = function() return { text = prompt, lines = { prompt }, cursor = { row = 0, col = #prompt } } end,
  },
  keymap = {
    context = function(name, spec) keys[name] = { spec = spec, map = {} } end,
    set = function(key, fn, opts) keys[opts.context].map[key] = fn end,
    focus = function(name) focused = name end,
    clear = function() focused = nil end,
  },
  ui = {
    prompt = { background = "Prompt", padding = { 0, 1 }, prefix = "> ", border = "rounded" },
    regions = {},
    layout = { { rows = { "chat", "prompt" } }, "statusline" },
    popup = function(spec)
      next_popup = next_popup + 1
      popups[next_popup] = spec
      spec.open = true
      return next_popup
    end,
    close = function(id) if popups[id] then popups[id].open = false end end,
    is_open = function(id) return popups[id] ~= nil and popups[id].open == true end,
  },
  gui = {
    invalidate = function() end,
    focused = function() return gui_focus end,
    focus = function(id) gui_focus = id end,
  },
}
local layout = bone.ui.layout

local next_id = 0
local function ask(questions, sid)
  next_id = next_id + 1
  fire("ask/requested", { ask_id = next_id, session_id = sid or "s", question = { kind = "ask_form", questions = questions } })
  return next_id
end

local PREVIEW = "```lua\nlocal x = 1\n```"
local function sample()
  return {
    { text = "Color", type = "single_select", options = { "red", { label = "green", recommended = true, preview = PREVIEW }, "blue" } },
    { text = "Proceed?", type = "confirm", default = false },
    { text = "How many", type = "number", min = 1, max = 5 },
    { text = "When", type = "date", optional = true },
  }
end

dofile("plugins/ask_user/ui.lua")
local form = package.loaded["ask_user.ui"]

do
  local cases = {
    { q = { type = "single_select", options = { "a", "b" } }, text = "", answer = { value = "a", label = "a", index = 1 } },
    { q = { type = "single_select", options = { "a", "b" }, default = "b" }, text = "", answer = { value = "b", label = "b", index = 2 } },
    { q = { type = "single_select", options = { "a", "b" } }, text = " mine ", answer = { value = "a", label = "a", index = 1 } },
    { q = { type = "single_select", options = { "a", "b" } }, sel = 3, text = " mine ", answer = { value = "mine", custom = true } },
    { q = { type = "single_select", options = { "a", "b" } }, sel = 3, text = "", error = "Type your answer" },
    { q = { type = "multi_select", options = { "a", "b" } }, sel = 3, text = "", error = "An answer is needed" },
    { q = { type = "multi_select", options = { "a", "b", "c" }, default = { "a", "c" } }, text = "", answer = { values = { "a", "c" }, labels = { "a", "c" } } },
    { q = { type = "multi_select", options = { "a" }, optional = true }, text = "", answer = { skipped = true } },
    { q = { type = "multi_select", options = { "a", "b" } }, text = "", answer = { values = { "a" }, labels = { "a" } } },
    { q = { type = "confirm", default = false }, text = "", answer = { value = false, label = "No", index = 2 } },
    { q = { type = "confirm" }, text = "", answer = { value = true, label = "Yes", index = 1 } },
    { q = { type = "text_input" }, text = "  ", error = "An answer is needed" },
    { q = { type = "text_input", optional = true }, text = "", answer = { skipped = true } },
    { q = { type = "text_input", default = "hi" }, text = nil, answer = { value = "hi" } },
    { q = { type = "number", min = 1, max = 5 }, text = "9", error = "At most 5" },
    { q = { type = "number", min = 1, max = 5 }, text = "0", error = "At least 1" },
    { q = { type = "number" }, text = "abc", error = "Type a number" },
    { q = { type = "number", min = 1, max = 5 }, text = "nan", error = "Type a number" },
    { q = { type = "number" }, text = "inf", error = "Type a number" },
    { q = { type = "number" }, text = "-inf", error = "Type a number" },
    { q = { type = "number", default = 2.5 }, text = nil, answer = { value = 2.5 } },
    { q = { type = "date" }, text = "2026-02-30", error = "Type a date as YYYY-MM-DD" },
    { q = { type = "date" }, text = "2026-12-31", answer = { value = "2026-12-31" } },
  }
  for i, c in ipairs(cases) do
    local it = form.item(c.q)
    if c.text ~= nil then
      it.text = c.text
    end
    it.sel = c.sel or it.sel
    local a, err = form.answer(it)
    if c.error then
      assert(a == nil and err == c.error, "case " .. i .. ": " .. tostring(err))
    else
      assert_same(a, c.answer, "case " .. i)
    end
  end
  local it = form.item({ type = "single_select", options = { "a", { label = "b", recommended = true } } })
  assert(it.sel == 2, "the form starts on the recommended option")
  it = form.item({ type = "single_select", options = { { label = "a", recommended = true }, "b" }, default = "b" })
  assert(it.sel == 2, "a default wins over the recommendation")
end

dofile("plugins/ask_user/tui.lua")
local region = bone.ui.regions.ask_user
assert(region and region.size == "auto")

local function key(name)
  local fn = keys.ask_user.map[name]
  assert(fn, "missing key " .. name)
  return fn()
end

local function screen()
  return text_of(region.render({ width = 80 }))
end

local drawn_px
local PLAN = { { text = "Plan", type = "single_select", options = {
  { label = "a", visual = { chart = "bar" }, preview = "fallback a" },
  { label = "b", visual = { bad = true }, preview = "fallback b" },
} } }
local CANVAS = function()
  return {
    lines = function(view, width)
      assert(not view.bad, "bad view")
      return { { { "chart " .. view.chart .. " " .. width, "Normal" } } }
    end,
    node = function(view, px)
      drawn_px = px
      if view.bad then
        return nil, "bad view"
      end
      return { text = "chart " .. view.chart }
    end,
  }
end
assert(form.canvas() == nil, "no canvas plugin, no visuals")
package.preload.canvas = CANVAS
local id = ask(PLAN)
assert(form.has_previews(form.cur), "a visual counts as a preview")
local s = screen()
assert(s:find("chart bar 72", 1, true) and not s:find("fallback a", 1, true), "the terminal draws the visual's lines")
form.move(1)
assert(screen():find("fallback b", 1, true), "a visual that fails falls back to Markdown")
package.preload.canvas, package.loaded.canvas = nil, nil
form.move(-1)
assert(screen():find("fallback a", 1, true), "without canvas the Markdown preview shows")
now = now + 1000
key("enter")
assert(last_respond().ask_id == id, "the visual form sends")
for i = #requests, 1, -1 do
  requests[i] = nil
end

id = ask(sample())
assert(focused == "ask_user" and prompt == "")
assert(bone.ui.layout ~= layout, "the region takes the prompt's place")
s = screen()
assert(s:find("Question 1 of 4", 1, true) and s:find("green", 1, true) and s:find("recommended", 1, true))
assert(s:find("local x = 1", 1, true), "the selected option's preview shows")
assert(not s:find("Proceed?", 1, true), "only the current question shows")
assert(form.cur.items[1].sel == 2 and form.cur.items[2].sel == 2)

key("enter")
assert(form.cur.at == 1, "enter right after the form appears does nothing")
now = now + 1000
key("up")
assert(not screen():find("local x = 1", 1, true), "red has no preview")
key("down")
key("enter")
assert(form.cur.at == 2)
s = screen()
assert(s:find("Question 2 of 4", 1, true) and s:find("Proceed?", 1, true) and not s:find("Color", 1, true))
assert(key("y") ~= false)
assert(form.cur.at == 3)
assert(key("y") == false, "y types into a number question")

prompt = "9"
key("enter")
assert(form.cur.at == 3 and form.cur.items[3].error == "At most 5")
assert(screen():find("At most 5", 1, true))
prompt = "4"
key("tab")
assert(form.cur.at == 4 and prompt == "")
key("shift+tab")
assert(form.cur.at == 3 and prompt == "4", "each question keeps its own text")
key("enter")
prompt = "2026-02-30"
key("enter")
assert(form.cur.at == 4 and form.cur.items[4].error)
prompt = ""
key("enter")
assert(form.reviewing(form.cur) and last_respond() == nil, "the last question leads to the review")
s = screen()
assert(s:find("Review your answers", 1, true) and s:find("Proceed?", 1, true) and s:find("skipped", 1, true))
key("2")
assert(form.cur.at == 2, "a digit on the review opens that question")
key("n")
assert(form.reviewing(form.cur), "after a change the form goes back to the review")
key("enter")
local sent = last_respond()
assert(sent and sent.ask_id == id)
assert_same(sent.answer, {
  answers = {
    { value = "green", label = "green", index = 2 },
    { value = false, label = "No", index = 2 },
    { value = 4 },
    { skipped = true },
  },
})
assert(form.cur == nil and prompt == "draft" and focused == nil and bone.ui.layout == layout)

id = ask({ { text = "A", type = "text_input" }, { text = "B", type = "confirm" } })
now = now + 1000
key("tab")
key("enter")
assert(form.reviewing(form.cur) and screen():find("An answer is needed", 1, true), "the review marks a missing answer")
assert(form.cur.rsel == 1, "the review starts on the first missing answer")
key("down")
key("down")
key("enter")
assert(form.cur.at == 1 and form.cur.items[1].error == "An answer is needed", "send goes back to the first empty answer")
prompt = ""
fire("prompt/changed", { text = "" })
key("tab")
key("tab")
key("up")
assert(form.cur.rsel == 1)
key("enter")
assert(form.cur.at == 1, "enter on a review row opens that question")
key("esc")
assert(last_respond().ask_id == id and last_respond().answer == "cancelled")

id = ask({ { text = "Pick", options = { "a", "b", "c" } } })
now = now + 1000
s = screen()
assert(s:find("4. \nType your own answer", 1, true), "own answer is a permanent last option")
prompt = "z"
fire("prompt/changed", { text = "z" })
assert(form.cur.items[1].sel == 4, "typing moves to the own answer row")
assert(key("3") == false, "digits type into the own answer")
key("up")
assert(form.cur.items[1].sel == 3)
local rows = form.cur.hits
local hit
for r, h in pairs(rows) do
  if h.fn and not hit then
    hit = r
  end
end
fire("mouse", { action = "down", button = "left", region = "ask_user", row = hit, col = 3 })
assert_same(last_respond().answer, { answers = { { value = "a", label = "a", index = 1 } } }, "a click picks an option")
prompt = "draft"

id = ask({ { text = "Pick", options = { "a", "b", "c" } } })
now = now + 1000
key("3")
assert_same(last_respond().answer, { answers = { { value = "c", label = "c", index = 3 } } })

id = ask({ { text = "Elsewhere" } }, "other")
assert(form.cur == nil, "a question from another chat waits")
session = { session_id = "other" }
fire("chat/shown")
assert(form.cur and form.cur.ev.ask_id == id)
prompt = "half"
session = { session_id = "s" }
fire("chat/shown")
assert(form.cur == nil)
session = { session_id = "other" }
fire("chat/shown")
assert(form.cur and prompt == "half", "a parked form comes back with its text")
fire("ask/resolved", { ask_id = id })
assert(form.cur == nil)

shutdown()
assert(bone.ui.regions.ask_user == nil)

local function press(node, click, role)
  node.on_click, node.cursor, node.role = click, "pointer", role or "button"
  return node
end
package.loaded["bone.nodes.style"] = {
  size = {}, radius = {}, space = { xs = 2, sm = 4, md = 8, lg = 12, xl = 16 },
  alpha = function(group) return group end,
}
package.loaded["bone.nodes.widgets"] = {
  press = press,
  hints = function(text) return { text = text, hl = "Dim" } end,
  pill = function(text) return { text = text } end,
  divider = function() return { height = 1, bg = "#3a3a3a" } end,
  button = function(label, click, primary, _, o)
    local node = press({ text = label, hl = primary and "Accent" or "Normal" }, click)
    for k, v in pairs(o or {}) do node[k] = v end
    return node
  end,
  checkbox = function(on) return { text = on and "☑" or "☐", role = "checkbox", selected = on } end,
  entry = function(on, children, click)
    local node = { direction = "column", selected = on }
    for _, c in ipairs(children) do node[#node + 1] = c end
    return click and press(node, click, "option") or node
  end,
}
local builtin_calls = 0
local builtin = function()
  builtin_calls = builtin_calls + 1
  return { text = "builtin" }
end
bone.ui.ask = builtin
bone.has_capability = function(name) return name == "gui.nodes" end
local slots = {}
bone.gui.slots = {
  add = function(name, entry) slots[name] = entry end,
  remove = function(name, id) if slots[name] and slots[name].id == id then slots[name] = nil end end,
}
bone.gui.window_info = function() return { width = 1200, height = 900 } end
local todo_panel = { hidden = false }
function todo_panel:hide() self.hidden = true end
function todo_panel:show() self.hidden = false end
function todo_panel:is_open() return true end
local pane = setmetatable({ hidden = false }, { __index = todo_panel })
package.loaded["bone.nodes.window"] = { embedded = { pane = {} } }
bone.ui.panel = {
  list = function()
    return { { id = "todo", dock = "bottom", hidden = todo_panel.hidden }, { id = "files", dock = "right" },
      { id = "pane", dock = "bottom", hidden = pane.hidden } }
  end,
  get = function(id) return ({ todo = todo_panel, pane = pane })[id] end,
}
prompt = "draft"
session = { session_id = "s" }

dofile("plugins/ask_user/ui.lua")
form = package.loaded["ask_user.ui"]
dofile("plugins/ask_user/gui.lua")
assert(bone.ui.ask ~= builtin)
assert(bone.ui.ask({ kind = "confirm", text = "Allow?" }, {}).text == "builtin", "other questions keep the built-in card")
assert(next(bone.ui.ask({ kind = "ask_form", questions = {} }, {})) == nil, "the built-in card draws nothing for a form")

local function popup()
  local entry = slots["composer.above"]
  return { open = entry ~= nil, node = function(ctx) return entry.node(ctx) end }
end
local function tree()
  return popup().node({ width = 800 })
end

id = ask(sample())
assert(popup().open and prompt == "draft", "the desktop form leaves the composer alone")
assert(todo_panel.hidden, "bottom panels step aside while the form is open")
assert(not pane.hidden, "a panel placed in a window of its own stays")
local card = tree()
local root = card[1]
assert(root.id == "ask_user:dialog" and root.max_width == nil and root.max_height == 540, "the form is a card over the composer, at its width")
assert(next_popup == 0, "no popup on the desktop")
assert(popup().node({ width = 800, chat = "other" }) == nil, "other chats' composers show no form")
assert(text_of(root):find("local x = 1", 1, true))
assert(card.border_color == "PromptBorder" and card.shadow == nil, "the docked card has a quiet border and no shadow")
assert(find_node(root, "ask_user:step:4"), "a step for each question")
assert(not text_of(root):find("Proceed?", 1, true), "only the current question shows")
assert(find_node(root, "ask_user:back") == nil)
now = now + 1000
find_node(tree(), "ask_user:opt:3").on_click()
assert(form.cur.at == 2 and form.cur.items[1].sel == 3)
assert(root.on_key("n") == true and form.cur.at == 3)
assert(root.on_key("7") == true and form.cur.items[3].text == "7")
root.on_key("enter")
assert(form.cur.items[3].error == "At most 5")
root.on_key("backspace")
find_node(tree(), "ask_user:input").text_input.on_change("2")
find_node(tree(), "ask_user:step:1").on_click()
assert(form.cur.at == 1 and form.cur.items[3].text == "2")
root.on_key("tab")
root.on_key("tab")
root.on_key("tab")
assert(form.cur.at == 4 and find_node(tree(), "ask_user:submit").text == "Review")
find_node(tree(), "ask_user:submit").on_click()
assert(form.reviewing(form.cur) and text_of(tree()):find("Review your answers", 1, true))
find_node(tree(), "ask_user:review:3").on_click()
assert(form.cur.at == 3)
find_node(tree(), "ask_user:submit").on_click()
assert(form.reviewing(form.cur) and find_node(tree(), "ask_user:submit").text == "Send")
find_node(tree(), "ask_user:submit").on_click()
assert_same(last_respond().answer, {
  answers = {
    { value = "blue", label = "blue", index = 3 },
    { value = false, label = "No", index = 2 },
    { value = 2 },
    { skipped = true },
  },
})
assert(not popup().open)
assert(not todo_panel.hidden, "bottom panels come back when the form closes")

package.preload.canvas = CANVAS
id = ask(PLAN)
assert(text_of(tree()):find("chart bar", 1, true) and not text_of(tree()):find("fallback a", 1, true), "a visual replaces the Markdown preview")
assert(drawn_px == 353 and text_of(tree()):find("move", 1, true), "beside the options a visual takes half the width")
local phone = popup().node({ width = 340, height = 640 })
assert(drawn_px == 282, "on a phone the visual takes the whole width")
assert(not text_of(phone):find("move", 1, true), "a phone shows no key hints")
assert(find_node(phone, "ask_user:submit") and find_node(phone, "ask_user:opt:1"), "the buttons and options stay on a phone")
form.move(1)
assert(text_of(tree()):find("fallback b", 1, true), "a visual that fails falls back to Markdown")
find_node(tree(), "ask_user:submit").on_click()
assert(not popup().open)

id = ask({ { text = "Bye" } })
local top = slots["composer.field"].node({ width = 800 })
assert(top.id == "ask_user:dialog" and top.border == nil and top.bg == nil, "in place of the input field the form has no card of its own")
local function fills_with(n, name)
  if type(n) ~= "table" then
    return false
  end
  if n.bg == name then
    return true
  end
  for _, c in ipairs(n) do
    if fills_with(c, name) then
      return true
    end
  end
  return false
end
assert(not fills_with(top, "PromptBorder"), "PromptBorder has no background color to fill with")
assert(popup().node({ width = 800 }) == nil, "a composer that holds the form shows no card above it")
assert(slots["composer.field"].node({ width = 800, chat = "other" }) == nil, "other chats' composers show no form")
shutdown()
assert(slots["composer.field"] == nil and not todo_panel.hidden)
assert(not popup().open and bone.ui.ask == builtin, "unloading puts the built-in card back")

print("ask_user tests passed")
