local M = {}

M.canvases = {}
M.listeners = {}

M.TONES = {
  normal = "Normal", dim = "Dim", accent = "Accent", success = "Success",
  warning = "WarningMsg", error = "ErrorMsg",
}
M.SERIES = { "CanvasSeries1", "CanvasSeries2", "CanvasSeries3", "CanvasSeries4", "CanvasSeries5", "CanvasSeries6" }

for i, link in ipairs({ "Accent", "Success", "WarningMsg", "ErrorMsg", "ToolPath", "MdLink" }) do
  bone.hl.set(M.SERIES[i], { link = link, default = true })
end
bone.hl.set("CanvasTitle", { link = "Accent", bold = true, default = true })
bone.hl.set("CanvasHeading", { link = "Normal", bold = true, default = true })
bone.hl.set("CanvasStrong", { link = "Normal", bold = true, default = true })
bone.hl.set("CanvasHeader", { link = "Dim", bold = true, default = true })
bone.hl.set("CanvasValue", { link = "Normal", bold = true, default = true })

function M.tone(t, fallback)
  return M.TONES[t] or fallback or "Normal"
end

function M.series_group(i, tone)
  return M.TONES[tone] or M.SERIES[(i - 1) % #M.SERIES + 1]
end

function M.clamp(v, lo, hi)
  v = tonumber(v) or lo
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function M.truthy(v)
  return v ~= nil and v ~= false and v ~= "" and v ~= 0 and v ~= bone.json.null
end

local function parts(path)
  local out = {}
  for p in tostring(path):gmatch("[^%.]+") do out[#out + 1] = tonumber(p) or p end
  return out
end

function M.get(state, path)
  if path == nil then return nil end
  local v = state
  for _, p in ipairs(parts(path)) do
    if type(v) ~= "table" then return nil end
    v = v[p]
  end
  if v == bone.json.null then return nil end
  return v
end

function M.set(state, path, value)
  local ps = parts(path)
  if #ps == 0 then return end
  local t = state
  for i = 1, #ps - 1 do
    if type(t[ps[i]]) ~= "table" then t[ps[i]] = {} end
    t = t[ps[i]]
  end
  t[ps[#ps]] = value
end

function M.num(v, unit)
  if type(v) ~= "number" then
    if v == nil or v == bone.json.null then return "" end
    return tostring(v) .. (unit or "")
  end
  local a, s = math.abs(v), nil
  if a >= 1e9 then
    s = ("%.1fB"):format(v / 1e9)
  elseif a >= 1e6 then
    s = ("%.1fM"):format(v / 1e6)
  elseif a >= 1e4 then
    s = ("%.1fk"):format(v / 1e3)
  elseif v == math.floor(v) then
    s = ("%d"):format(v)
  else
    s = ("%.2f"):format(v):gsub("0+$", ""):gsub("%.$", "")
  end
  s = s:gsub("%.0([kMB])$", "%1")
  return s .. (unit or "")
end

function M.text(s, state)
  if type(s) == "number" then return M.num(s) end
  if s == nil or s == bone.json.null then return "" end
  if type(s) ~= "string" then return tostring(s) end
  return (s:gsub("{([%w_][%w_%.]*)}", function(p)
    local v = M.get(state, p)
    if v == nil then return nil end
    if type(v) == "number" then return M.num(v) end
    if type(v) == "table" then return bone.json.encode(v) end
    return tostring(v)
  end))
end

function M.data(b, field, state)
  if b.bind ~= nil then
    local v = M.get(state, b.bind)
    if v ~= nil then return v end
  end
  return b[field]
end

function M.visible(b, state)
  local w = b.when
  if w == nil then return true end
  if type(w) == "string" then
    if w:sub(1, 1) == "!" then return not M.truthy(M.get(state, w:sub(2))) end
    return M.truthy(M.get(state, w))
  end
  if type(w) == "table" then
    for k, v in pairs(w) do
      if M.get(state, k) ~= v then return false end
    end
  end
  return true
end

function M.list(v)
  return type(v) == "table" and v or {}
end

function M.chart(b, state)
  local d = b.bind ~= nil and M.get(state, b.bind) or nil
  local labels, series, items = b.labels, b.series, b.items
  if type(d) == "table" then
    if d.series or d.labels or d.values or d.items then
      labels = d.labels or labels
      items = d.items or items
      series = d.series or (d.values and { { name = b.name, values = d.values } }) or series
    elseif type(d[1]) == "number" then
      series = { { name = b.name, values = d } }
    elseif type(d[1]) == "table" and d[1].values then
      series = d
    elseif type(d[1]) == "table" then
      items = d
    end
  end
  if not series and b.values then series = { { name = b.name, values = b.values } } end
  if type(items) == "table" and #items > 0 and not series then
    local ls, vs = {}, {}
    for i, it in ipairs(items) do
      ls[i] = M.text(type(it) == "table" and it.label or "", state)
      vs[i] = type(it) == "table" and it.value or it
    end
    labels, series = ls, { { name = b.name, values = vs } }
  end
  local out = {}
  for i, s in ipairs(M.list(series)) do
    if type(s) == "table" then
      local vals = {}
      for j, v in ipairs(M.list(s.values)) do vals[j] = tonumber(v) or 0 end
      out[#out + 1] = { name = s.name and M.text(s.name, state) or nil, values = vals, group = M.series_group(#out + 1, s.tone) }
    end
  end
  local ls = {}
  for i, l in ipairs(M.list(labels)) do ls[i] = M.text(l, state) end
  return ls, out
end

function M.range(series, b)
  local lo, hi
  for _, s in ipairs(series) do
    for _, v in ipairs(s.values) do
      lo = (lo == nil or v < lo) and v or lo
      hi = (hi == nil or v > hi) and v or hi
    end
  end
  lo, hi = lo or 0, hi or 0
  if tonumber(b.min) then lo = tonumber(b.min) elseif lo > 0 and (b.chart ~= "line" and b.chart ~= "spark") then lo = 0 end
  if tonumber(b.max) then hi = tonumber(b.max) end
  if hi <= lo then hi = lo + 1 end
  return lo, hi
end

function M.options(b, state)
  local out = {}
  for i, o in ipairs(M.list(M.data(b, "options", state))) do
    if type(o) == "table" then
      out[i] = { label = M.text(o.label or o.value, state), value = o.value == nil and o.label or o.value }
    else
      out[i] = { label = M.text(o, state), value = o }
    end
  end
  return out
end

function M.chosen(b, state, value)
  local v = M.get(state, b.key)
  if b.multiple then
    for _, x in ipairs(M.list(v)) do
      if x == value then return true end
    end
    return false
  end
  return v == value
end

function M.choose(c, b, value)
  if b.multiple then
    local cur, out, had = M.list(M.get(c.state, b.key)), {}, false
    for _, x in ipairs(cur) do
      if x == value then had = true else out[#out + 1] = x end
    end
    if not had then out[#out + 1] = value end
    M.set(c.state, b.key, out)
  else
    M.set(c.state, b.key, value)
  end
  if b.action then M.press(c, b.action, M.text(b.label or b.key, c.state)) else M.changed(c) end
end

function M.slide(c, b, value)
  local lo, hi = tonumber(b.min) or 0, tonumber(b.max) or 100
  local step = tonumber(b.step) or ((hi - lo) / 20)
  if step <= 0 then step = 1 end
  value = M.clamp(value, lo, hi)
  value = lo + math.floor((value - lo) / step + 0.5) * step
  value = math.min(hi, value)
  if value == math.floor(value) then value = math.floor(value) end
  M.set(c.state, b.key, value)
  M.changed(c)
end

function M.session_id()
  local s = bone.chat.session()
  return s and s.session_id or ""
end

local function order(item)
  local n = type(item.key) == "string" and tonumber(item.key:match("%d+"))
  return n or item.index or 0
end

function M.observe(item, session)
  local a = item.arguments
  if type(a) ~= "table" or type(a.id) ~= "string" or type(a.blocks) ~= "table" then return nil end
  session = session or M.session_id()
  local key = session .. "|" .. a.id
  local c = M.canvases[key]
  if not c then
    c = { key = key, session = session, id = a.id, state = {}, ui = {} }
    M.canvases[key] = c
  end
  local n = order(item)
  if c.call_id ~= item.id and (c.order == nil or n >= c.order) then
    c.call_id, c.order = item.id, n
    c.title = type(a.title) == "string" and a.title or a.id
    c.place = a.place or "chat"
    c.blocks, c.refresh, c.wait = a.blocks, a.refresh, a.wait == true
    for k, v in pairs(type(a.state) == "table" and a.state or {}) do c.state[k] = v end
    c.version = (c.version or 0) + 1
    c.submitted = nil
  end
  if c.call_id == item.id then
    c.index, c.done, c.is_error = item.index, item.done, item.is_error
  end
  return c, c.call_id == item.id
end

function M.local_canvas(spec)
  local key = "local|" .. spec.id
  local c = M.canvases[key] or { key = key, session = "", id = spec.id, state = {}, ui = {}, ephemeral = true }
  c.title, c.place, c.blocks, c.refresh = spec.title or spec.id, spec.place or "popup", spec.blocks, spec.refresh
  for k, v in pairs(spec.state or {}) do c.state[k] = v end
  c.done = true
  M.canvases[key] = c
  return c
end

function M.waiting(c)
  return c.wait and not c.done and not c.submitted and not c.ephemeral
end

function M.interactive(blocks)
  local found = false
  local function walk(list)
    for _, b in ipairs(M.list(list)) do
      if type(b) == "table" then
        local t = b.type
        if t == "button" or t == "input" or t == "toggle" or t == "choice" or t == "slider" or t == "tabs" then
          found = true
        end
        walk(b.blocks)
        for _, tab in ipairs(M.list(b.tabs)) do walk(type(tab) == "table" and tab.blocks) end
      end
    end
  end
  walk(blocks)
  return found
end

function M.on_change(fn)
  M.listeners[#M.listeners + 1] = fn
end

function M.changed(c)
  c.version = (c.version or 0) + 1
  for _, fn in ipairs(M.listeners) do pcall(fn, c) end
end

local function send(c, action, label)
  local text = type(action.send) == "string" and M.text(action.send, c.state) or ('pressed "' .. label .. '"')
  if c.ephemeral then
    bone.notify("canvas " .. c.id .. ": " .. text)
    return
  end
  if M.waiting(c) then
    c.submitted = true
    bone.rpc.call("canvas.submit", { call_id = c.call_id, action = label, message = text, state = c.state },
      function(_, err)
        if err then
          c.submitted = nil
          bone.notify("canvas: could not submit (" .. tostring(err) .. ")", "error")
        end
        M.changed(c)
      end)
    return
  end
  local body = ("[canvas %s] %s"):format(c.id, text)
  if action.state ~= false and next(c.state) ~= nil then
    body = body .. "\nstate: " .. bone.json.encode(c.state)
  end
  bone.request("queue/add", { session_id = c.session, text = body }, function(_, err)
    if err then bone.notify("canvas: could not send (" .. tostring(err) .. ")", "error") end
  end)
end

function M.press(c, action, label)
  label = label or ""
  if type(action) ~= "table" then action = { send = type(action) == "string" and action or true } end
  for k, v in pairs(type(action.set) == "table" and action.set or {}) do M.set(c.state, k, v) end
  if type(action.toggle) == "string" then
    M.set(c.state, action.toggle, not M.truthy(M.get(c.state, action.toggle)))
  end
  for k, v in pairs(type(action.add) == "table" and action.add or {}) do
    M.set(c.state, k, (tonumber(M.get(c.state, k)) or 0) + (tonumber(v) or 0))
  end
  if action.send ~= nil and action.send ~= false then send(c, action, label) end
  M.changed(c)
  if action.close and M.close then M.close(c) end
end

function M.stop_live(c)
  c.live = nil
end

function M.start_live(c, cwd)
  local r = c.refresh
  if type(r) ~= "table" or type(r.command) ~= "string" then return false end
  local every = M.clamp(r.every or 5, 1, 3600) * 1000
  local stop_at = bone.now() + M.clamp(r["for"] or 600, 5, 4 * 3600) * 1000
  local timeout = M.clamp(r.timeout or 15000, 500, 120000)
  local token = {}
  c.live, c.live_error = token, nil
  local function tick()
    if c.live ~= token then return end
    if bone.now() > stop_at then
      c.live = nil
      M.changed(c)
      return
    end
    bone.system(r.command, { cwd = cwd, timeout = timeout }, function(res, err)
      if c.live ~= token then return end
      if err or not res then
        c.live_error = tostring(err or "the command did not run")
      elseif res.timed_out then
        c.live_error = "the command timed out"
      elseif res.code ~= 0 then
        c.live_error = "exit " .. tostring(res.code) .. ": " .. tostring(res.stderr or ""):gsub("%s+$", ""):sub(1, 120)
      elseif #(res.stdout or "") > 1024 * 1024 then
        c.live_error = "the command printed more than 1 MB"
      else
        local ok, data = pcall(bone.json.decode, res.stdout or "")
        if ok and type(data) == "table" then
          for k, v in pairs(data) do c.state[k] = v end
          c.live_error, c.updated = nil, bone.now()
        else
          c.live_error = "the command must print one JSON object"
        end
      end
      M.changed(c)
      bone.defer(every, tick)
    end)
  end
  tick()
  return true
end

function M.stop_all()
  for _, c in pairs(M.canvases) do c.live = nil end
end

return M
