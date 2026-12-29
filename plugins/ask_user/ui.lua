local M = {}
package.loaded["ask_user.ui"] = M

M.KIND = "ask_form"
M.GUARD_MS = 250

local queue = {}
local parked = {}
local resolved = {}
local pending_draft = {}
local view

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function number_text(n)
  return string.format("%g", n)
end

function M.options(q)
  if q.type == "confirm" then
    return { { label = "Yes", value = true }, { label = "No", value = false } }
  end
  local out = {}
  for _, o in ipairs(type(q.options) == "table" and q.options or {}) do
    if type(o) == "table" then
      local label = tostring(o.label or o.value or "")
      out[#out + 1] = {
        label = label,
        value = o.value ~= nil and tostring(o.value) or label,
        desc = type(o.description) == "string" and o.description ~= "" and o.description or nil,
        preview = type(o.preview) == "string" and o.preview ~= "" and o.preview or nil,
        visual = type(o.visual) == "table" and o.visual or nil,
        recommended = o.recommended == true,
      }
    else
      out[#out + 1] = { label = tostring(o), value = tostring(o) }
    end
  end
  return out
end

local function matches(o, d)
  return o.value == d or o.label == tostring(d) or o.value == tostring(d)
end

function M.item(q)
  local it = { q = q, opts = M.options(q), checked = {}, text = "" }
  local d = q.default
  local defaults = type(d) == "table" and d or { d }
  local start
  for i, o in ipairs(it.opts) do
    for _, v in ipairs(defaults) do
      if matches(o, v) then
        start = start or i
        if q.type == "multi_select" then
          it.checked[i] = true
        end
      end
    end
  end
  if not start then
    for i, o in ipairs(it.opts) do
      if o.recommended then
        start = i
        break
      end
    end
  end
  it.sel = start or 1
  if #it.opts == 0 and d ~= nil and type(d) ~= "table" then
    it.text = type(d) == "number" and number_text(d) or tostring(d)
  end
  return it
end

local function valid_date(s)
  local y, m, d = s:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
  if not y then
    return false
  end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  local back = os.date("*t", os.time({ year = y, month = m, day = d, hour = 12 }))
  return back.year == y and back.month == m and back.day == d
end

function M.answer(it)
  local q, opts = it.q, it.opts
  local text = trim(it.text)
  if q.type == "confirm" then
    local o = opts[it.sel]
    return { value = o.value, label = o.label, index = it.sel }
  end
  if #opts > 0 then
    if q.type == "multi_select" then
      local values, labels = {}, {}
      for i, o in ipairs(opts) do
        if it.checked[i] then
          values[#values + 1], labels[#labels + 1] = o.value, o.label
        end
      end
      if text ~= "" then
        values[#values + 1], labels[#labels + 1] = text, text
        return { values = values, labels = labels, custom = true }
      end
      if #values == 0 then
        if q.optional then
          return { skipped = true }
        end
        if it.sel > #opts then
          return nil, "An answer is needed"
        end
        local o = opts[it.sel]
        values, labels = { o.value }, { o.label }
      end
      return { values = values, labels = labels }
    end
    if it.sel > #opts then
      if text ~= "" then
        return { value = text, custom = true }
      end
      if q.optional then
        return { skipped = true }
      end
      return nil, "Type your answer"
    end
    local o = opts[it.sel]
    return { value = o.value, label = o.label, index = it.sel }
  end
  if text == "" then
    if q.optional then
      return { skipped = true }
    end
    return nil, "An answer is needed"
  end
  if q.type == "number" then
    local n = tonumber(text)
    if not n or n ~= n or math.abs(n) == math.huge then
      return nil, "Type a number"
    end
    if q.min and n < q.min then
      return nil, "At least " .. number_text(q.min)
    end
    if q.max and n > q.max then
      return nil, "At most " .. number_text(q.max)
    end
    return { value = n }
  end
  if q.type == "date" and not valid_date(text) then
    return nil, "Type a date as YYYY-MM-DD"
  end
  return { value = text }
end

function M.summary(it)
  local a, err = M.answer(it)
  if not a then
    return nil, err
  end
  if a.skipped then
    return "skipped"
  end
  local s = a.labels or a.label or a.values
  if s == nil then
    s = a.value
  end
  if type(s) == "table" then
    s = table.concat(s, ", ")
  end
  return type(s) == "number" and number_text(s) or tostring(s)
end

function M.takes_text(it)
  return it ~= nil and it.q.type ~= "confirm"
end

function M.own(it)
  if it and #it.opts > 0 and it.q.type ~= "confirm" then
    return #it.opts + 1
  end
end

function M.rows(it)
  return #it.opts + (M.own(it) and 1 or 0)
end

function M.placeholder(it)
  local q = it.q
  if q.placeholder then
    return q.placeholder
  end
  if #it.opts > 0 then
    return "Type your own answer…"
  end
  if q.type == "number" then
    if q.min and q.max then
      return string.format("A number from %s to %s", number_text(q.min), number_text(q.max))
    end
    return "A number"
  end
  if q.type == "date" then
    return "YYYY-MM-DD"
  end
  return "Type your answer"
end

function M.preview(it)
  local o = it.opts[it.sel]
  return o and o.preview
end

function M.visual(it)
  local o = it.opts[it.sel]
  return o and o.visual
end

function M.canvas()
  local ok, canvas = pcall(require, "canvas")
  return ok and type(canvas) == "table" and canvas.lines and canvas.node and canvas or nil
end

function M.has_previews(cur)
  for _, it in ipairs(cur.items) do
    for _, o in ipairs(it.opts) do
      if o.preview or o.visual then
        return true
      end
    end
  end
  return false
end

function M.reviewing(cur)
  return cur ~= nil and cur.at > #cur.items
end

function M.next_label(cur)
  if M.reviewing(cur) or #cur.items == 1 then
    return "send"
  end
  return (cur.reviewed or cur.at == #cur.items) and "review" or "next"
end

function M.hints(cur)
  if M.reviewing(cur) then
    local n = math.min(#cur.items, 9)
    return {
      { "↑↓", "move" },
      { "enter", cur.rsel <= #cur.items and "change" or "send" },
      { "1-" .. n, "change" },
      { "shift+tab", "back" },
      { "esc", "cancel" },
    }
  end
  local it = cur.items[cur.at]
  local q, n = it.q, #it.opts
  local h = {}
  if n > 0 then
    h[#h + 1] = { "↑↓", "move" }
  end
  if q.type == "multi_select" and n > 0 then
    h[#h + 1] = { "space", "toggle" }
  end
  if q.type == "confirm" then
    h[#h + 1] = { "y/n", "answer" }
  elseif n > 1 then
    h[#h + 1] = { "1-" .. math.min(n, 9), q.type == "multi_select" and "toggle" or "pick" }
  end
  if cur.at > 1 then
    h[#h + 1] = { "shift+tab", "back" }
  end
  h[#h + 1] = { "enter", M.next_label(cur) }
  h[#h + 1] = { "esc", "cancel" }
  return h
end

function M.current()
  return M.cur and M.cur.items[M.cur.at]
end

function M.on_screen(ev)
  local s = bone.chat.session()
  return ev.session_id == nil or (s and s.session_id) == ev.session_id
end

function M.text()
  local it = M.current()
  if not it then
    return ""
  end
  if view and view.text then
    return view.text() or ""
  end
  return it.text or ""
end

local function sync()
  local it = M.current()
  if it and view and view.text then
    it.text = view.text() or ""
  end
end

function M.active()
  return M.cur ~= nil and bone.now() - M.cur.opened >= M.GUARD_MS
end

function M.refresh()
  if view and view.refresh then
    view.refresh()
  end
end

local function remove(ask_id)
  for i = #queue, 1, -1 do
    if queue[i].ask_id == ask_id then
      table.remove(queue, i)
    end
  end
  parked[ask_id] = nil
end

local open_next

local function close()
  local cur = M.cur
  if not cur then
    return
  end
  remove(cur.ev.ask_id)
  M.cur = nil
  if view and view.hide then
    view.hide(cur, "close")
  end
  open_next(true)
end

function M.park()
  local cur = M.cur
  if not cur then
    return
  end
  sync()
  local snap = { items = cur.items, at = cur.at, reviewed = cur.reviewed, rsel = cur.rsel, session_id = cur.ev.session_id }
  if view and view.snapshot then
    for k, v in pairs(view.snapshot(cur) or {}) do
      snap[k] = v
    end
  end
  parked[cur.ev.ask_id] = snap
  M.cur = nil
  if view and view.hide then
    view.hide(cur, "park")
  end
end

function M.respond(answer)
  local cur = M.cur
  if not cur then
    return
  end
  bone.request("ask/respond", { ask_id = cur.ev.ask_id, answer = answer }, function(_, err)
    if err then
      bone.notify("ask_user: " .. (type(err) == "table" and err.message or tostring(err)), "error")
    end
  end)
  close()
end

function M.focus(i)
  local cur = M.cur
  if not cur or i < 1 or i > #cur.items + (#cur.items > 1 and 1 or 0) or i == cur.at then
    return false
  end
  sync()
  cur.at = i
  if M.reviewing(cur) then
    cur.reviewed = true
    cur.rsel = #cur.items + 1
    for j, it in ipairs(cur.items) do
      if not M.answer(it) then
        cur.rsel = j
        break
      end
    end
  end
  if view and view.set_text then
    view.set_text(cur.items[i] and cur.items[i].text or "")
  end
  M.refresh()
  return true
end

local function check(it)
  local a, err = M.answer(it)
  it.error = err
  return a
end

function M.submit()
  local cur = M.cur
  if not cur then
    return
  end
  sync()
  local answers = {}
  for i, it in ipairs(cur.items) do
    local a = check(it)
    if not a then
      M.focus(i)
      M.refresh()
      return
    end
    answers[i] = a
  end
  M.respond({ answers = answers })
end

function M.next()
  local cur = M.cur
  if not cur then
    return
  end
  if M.reviewing(cur) then
    if cur.rsel <= #cur.items then
      return M.focus(cur.rsel)
    end
    return M.submit()
  end
  sync()
  if not check(cur.items[cur.at]) then
    M.refresh()
    return
  end
  if #cur.items == 1 then
    M.submit()
  else
    M.focus(cur.reviewed and #cur.items + 1 or cur.at + 1)
  end
end

function M.open_next(ready)
  if M.cur or not view then
    return
  end
  local ev
  for _, e in ipairs(queue) do
    if M.on_screen(e) then
      ev = e
      break
    end
  end
  if not ev then
    return
  end
  local snap = parked[ev.ask_id]
  parked[ev.ask_id] = nil
  local items = snap and snap.items
  if not items then
    items = {}
    for i, q in ipairs(ev.question.questions) do
      items[i] = M.item(q)
    end
  end
  M.cur = {
    ev = ev,
    items = items,
    at = snap and snap.at or 1,
    reviewed = snap and snap.reviewed,
    rsel = snap and snap.rsel,
    opened = (ready or snap) and (bone.now() - M.GUARD_MS) or bone.now(),
  }
  if view.show then
    view.show(M.cur, snap)
  end
end
open_next = M.open_next

function M.typing(it)
  return M.takes_text(it) and (#it.opts == 0 or it.sel == M.own(it) or trim(M.text()) ~= "")
end

function M.move(delta)
  local cur = M.cur
  if M.reviewing(cur) then
    cur.rsel = math.max(1, math.min(#cur.items + 1, cur.rsel + delta))
    M.refresh()
    return true
  end
  local it = M.current()
  if not it or #it.opts == 0 then
    return false
  end
  it.sel = math.max(1, math.min(M.rows(it), it.sel + delta))
  M.refresh()
  return true
end

local function toggle(it, i)
  it.checked[i] = not it.checked[i] or nil
  it.sel = i
  it.error = nil
end

function M.toggle_space()
  local it = M.current()
  if not it or it.q.type ~= "multi_select" or #it.opts == 0 or M.typing(it) then
    return false
  end
  toggle(it, it.sel)
  M.refresh()
  return true
end

function M.choose(i)
  local it = M.current()
  if not it or i < 1 or i > M.rows(it) then
    return
  end
  if i == M.own(it) then
    it.sel = i
    if view and view.edit then
      view.edit()
    end
    M.refresh()
    return
  end
  if it.q.type == "multi_select" then
    toggle(it, i)
    M.refresh()
    return
  end
  it.sel = i
  M.next()
end

function M.next_key()
  if M.active() then
    M.next()
  end
end

function M.cancel()
  if M.cur then
    M.respond("cancelled")
  end
end

function M.cancel_key()
  if M.active() then
    M.cancel()
  end
end

function M.pick_key(n)
  local cur = M.cur
  if M.reviewing(cur) then
    if n > #cur.items then
      return false
    end
    if M.active() then
      M.focus(n)
    end
    return true
  end
  local it = M.current()
  if not it or n > M.rows(it) or M.typing(it) then
    return false
  end
  if M.active() then
    M.choose(n)
  end
  return true
end

function M.confirm_key(yes)
  local it = M.current()
  if not it or it.q.type ~= "confirm" then
    return false
  end
  if M.active() then
    M.choose(yes and 1 or 2)
  end
  return true
end

function M.insert(s)
  local it = M.current()
  if not M.takes_text(it) or s == nil or s == "" then
    return
  end
  it.text = (it.text or "") .. s
  it.error = nil
  it.sel = M.own(it) or it.sel
  M.refresh()
end

function M.backspace()
  local it = M.current()
  if not it then
    return
  end
  local s = it.text or ""
  local i = #s
  while i > 1 and s:byte(i) >= 128 and s:byte(i) < 192 do
    i = i - 1
  end
  it.text = s:sub(1, math.max(0, i - 1))
  M.refresh()
end

function M.add(ev)
  local q = ev.question
  if type(q) ~= "table" or q.kind ~= M.KIND or type(q.questions) ~= "table" or #q.questions == 0 then
    return
  end
  if resolved[ev.ask_id] or (M.cur and M.cur.ev.ask_id == ev.ask_id) then
    return
  end
  for _, e in ipairs(queue) do
    if e.ask_id == ev.ask_id then
      return
    end
  end
  queue[#queue + 1] = ev
  M.open_next()
end

function M.attach(frontend)
  view = frontend
  M.open_next()
end

function M.shutdown()
  local cur = M.cur
  M.cur = nil
  if cur and view and view.hide then
    view.hide(cur, "shutdown")
  end
  if view and view.shutdown then
    view.shutdown()
  end
  view = nil
end

bone.on("ask/requested", M.add)

bone.on("ask/resolved", function(ev)
  resolved[ev.ask_id] = true
  if M.cur and M.cur.ev.ask_id == ev.ask_id then
    return close()
  end
  local snap = parked[ev.ask_id]
  remove(ev.ask_id)
  local sid = ev.session_id or (snap and snap.session_id)
  if snap and snap.draft ~= nil and sid ~= nil then
    pending_draft[sid] = snap.draft
  end
end)

bone.on("chat/shown", function()
  if M.cur and not M.on_screen(M.cur.ev) then
    M.park()
  end
  local s = bone.chat.session()
  local sid = s and s.session_id
  if sid and pending_draft[sid] ~= nil then
    local draft = pending_draft[sid]
    pending_draft[sid] = nil
    if view and view.restore_draft then
      view.restore_draft(draft)
    end
  end
  M.open_next()
end)

bone.plugin.on_shutdown(M.shutdown)

bone.request("ask/list", {}, function(asks)
  for _, ev in ipairs(type(asks) == "table" and asks or {}) do
    M.add(ev)
  end
end)
