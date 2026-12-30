-- usage: a full-screen dashboard of what your sessions used and did, from
-- the session index (`store/query`): token cards compared with the period
-- before, a usage chart, models, tools, a weekday × hour punchcard, a
-- daily activity calendar with streaks, and the busiest sessions.
-- Shared by the terminal and the desktop app. The terminal still hit-tests
-- popup cells; the desktop app clicks the same period, model, chart bucket,
-- calendar day, session and filter chip.
--
--   /usage (or /stats)          the last 7 days
--   /usage today|week|month|year|all
--   /usage 2026-09-01..2026-09-30
--
-- Keys: 1-5 or ←→ period · Tab/Enter filter · c clear · t dates · r refresh.

local PERIODS = { "today", "week", "month", "year", "all" }
local TITLES = { today = "Today", week = "Week", month = "Month", year = "Year", all = "All" }
local DAY = 86400

-- Calendar helpers. Noon avoids DST edges when stepping by days.

local function midnight(t, days_back)
  local d = os.date("*t", t)
  return os.time({ year = d.year, month = d.month, day = d.day - (days_back or 0), hour = 0 })
end

local function noon_plus(t, days)
  local d = os.date("*t", t)
  return os.time({ year = d.year, month = d.month, day = d.day + days, hour = 12 })
end

local function ymd(t)
  return os.date("%Y-%m-%d", t)
end

local function parse_date(s)
  local y, m, d = tostring(s or ""):match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
  if not y then
    return nil
  end
  return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0 })
end

-- Monday of the week holding t (local time), at noon.
local function monday(t)
  local wday = os.date("*t", t).wday -- 1 = Sunday
  return noon_plus(t, -((wday + 5) % 7))
end

-- What a period covers: [from, to), the same length before it, and how the
-- chart groups it.
local function span(period, custom)
  local now = os.time()
  local r
  if custom then
    local days = math.floor((custom.to - custom.from) / DAY + 0.5)
    r = { from = custom.from, to = custom.to, bucket = days < 1 and "hour" or (days <= 62 and "day" or (days <= 400 and "week" or "month")) }
    r.label = ymd(custom.from) .. " → " .. ymd(custom.to - 1)
    if days < 1 then r.label = os.date("%Y-%m-%d %H:%M", r.from) .. " → " .. os.date("%H:%M", r.to) end
  elseif period == "today" then
    r = { from = midnight(now), to = now + 1, bucket = "hour", label = os.date("%a %b %d") }
    r.prev_from, r.prev_to = r.from - DAY, now - DAY
  elseif period == "week" then
    r = { from = midnight(now, 6), to = now + 1, bucket = "day" }
  elseif period == "month" then
    r = { from = midnight(now, 29), to = now + 1, bucket = "day" }
  elseif period == "year" then
    r = { from = midnight(now, 364), to = now + 1, bucket = "week" }
  else
    r = { from = 0, to = now + 1, bucket = "month", label = "everything recorded" }
  end
  if not r.label then
    local fmt = os.date("%Y", r.from) == os.date("%Y", now) and "%b %d" or "%b %d %Y"
    r.label = os.date(fmt, r.from) .. " → " .. os.date(fmt, now)
  end
  if not r.prev_from and r.from > 0 then
    r.prev_from, r.prev_to = r.from - (r.to - r.from), r.from
  end
  return r
end

local BUCKET_SQL = {
  hour = "strftime('%H', at, 'unixepoch', 'localtime')",
  day = "date(at, 'unixepoch', 'localtime')",
  week = "date(at, 'unixepoch', 'localtime', 'weekday 0', '-6 days')",
  month = "strftime('%Y-%m', at, 'unixepoch', 'localtime')",
}

-- Every bucket of a span in order, as { key, label }.
local function buckets(r, first_key)
  local out = {}
  if r.bucket == "hour" then
    for h = 0, 23 do
      out[#out + 1] = { key = string.format("%02d", h), label = string.format("%02d", h) }
    end
  elseif r.bucket == "day" or r.bucket == "week" then
    local step = r.bucket == "day" and 1 or 7
    local t = r.bucket == "day" and noon_plus(r.from, 0) or monday(r.from)
    while midnight(t) < r.to do
      local d = os.date("*t", t)
      out[#out + 1] = { key = ymd(t), label = d.month .. "/" .. d.day }
      t = noon_plus(t, step)
    end
  else
    local from = r.from
    if from == 0 then
      local y, m = tostring(first_key or ""):match("^(%d+)%-(%d+)")
      from = y and os.time({ year = tonumber(y), month = tonumber(m), day = 1, hour = 12 }) or os.time()
    end
    local d = os.date("*t", from)
    local y, m = d.year, d.month
    while os.time({ year = y, month = m, day = 1, hour = 0 }) < r.to do
      local t = os.time({ year = y, month = m, day = 1, hour = 12 })
      out[#out + 1] = { key = string.format("%04d-%02d", y, m), label = os.date(m == 1 and "%b'%y" or "%b", t) }
      m = m + 1
      if m > 12 then
        y, m = y + 1, 1
      end
    end
  end
  return out
end

local function queries(r, session_id, filters)
  local b = BUCKET_SQL[r.bucket]
  local qs = {
    conversation = session_id and [[
      SELECT count(*), sum(input_tokens), sum(output_tokens), sum(cached_tokens),
             (SELECT count(*) FROM messages WHERE session_id = ?1 AND role = 'user'),
             count(DISTINCT date(at, 'unixepoch', 'localtime')),
             (SELECT count(*) FROM tool_calls WHERE session_id = ?1),
             (SELECT sum(coalesce(is_error, 0)) FROM tool_calls WHERE session_id = ?1)
      FROM usage WHERE session_id = ?1 OR session_id IN (SELECT id FROM sessions WHERE root = ?1)]] or nil,
    totals = [[
      SELECT count(*), sum(input_tokens), sum(output_tokens), sum(cached_tokens),
             count(DISTINCT nullif(session_id, '')),
             count(DISTINCT date(at, 'unixepoch', 'localtime'))
      FROM usage WHERE at >= ?1 AND at < ?2]],
    prev = r.prev_from and [[
      SELECT count(*), sum(input_tokens), sum(output_tokens), sum(cached_tokens),
             count(DISTINCT nullif(session_id, ''))
      FROM usage WHERE at >= ?1 AND at < ?2]] or nil,
    series = "SELECT " .. b .. [[ AS k, sum(input_tokens + output_tokens), count(*)
      FROM usage WHERE at >= ?1 AND at < ?2 GROUP BY k ORDER BY k]],
    models = [[
      SELECT coalesce(nullif(provider, ''), '?'), model, count(*), sum(input_tokens),
             sum(output_tokens), sum(cached_tokens)
      FROM usage WHERE at >= ?1 AND at < ?2
      GROUP BY provider, model ORDER BY sum(input_tokens + output_tokens) DESC LIMIT 8]],
    punch = [[
      SELECT strftime('%w', at, 'unixepoch', 'localtime'), strftime('%H', at, 'unixepoch', 'localtime'),
             sum(input_tokens + output_tokens)
      FROM usage WHERE at >= ?1 AND at < ?2 GROUP BY 1, 2]],
    daily = [[
      SELECT date(at, 'unixepoch', 'localtime') AS d, sum(input_tokens + output_tokens)
      FROM usage WHERE at >= ?1 AND at < ?2 GROUP BY d]],
    sessions = [[
      SELECT coalesce(s.renamed, s.title, '(untitled)'), s.cwd, u.tokens, u.calls, s.id
      FROM (
        SELECT coalesce(a.root, a.id) AS chat, sum(input_tokens + output_tokens) AS tokens, count(*) AS calls
        FROM usage JOIN sessions a ON a.id = usage.session_id WHERE at >= ?1 AND at < ?2 GROUP BY chat
      ) u JOIN sessions s ON s.id = u.chat
      ORDER BY u.tokens DESC LIMIT 6]],
    tools = [[
      SELECT name, count(*), sum(coalesce(is_error, 0)), avg(output_chars)
      FROM tool_calls WHERE at >= ?1 AND at < ?2 GROUP BY name ORDER BY count(*) DESC]],
  }
  local f = filters or {}
  local scope = (f.session and " AND (session_id = ?3 OR session_id IN (SELECT id FROM sessions WHERE root = ?3))" or "")
  local model = f.model and " AND coalesce(nullif(provider, ''), '?') = ?4 AND model = ?5" or ""
  for name, sql in pairs(qs) do
    if name ~= "conversation" then
      qs[name] = sql:gsub("at >= %?1 AND at < %?2", "%0" .. scope .. (name == "tools" and "" or model))
    end
  end
  return qs
end

-- Text helpers ---------------------------------------------------------------

local function num(v)
  v = tonumber(v) or 0
  for _, u in ipairs({ { 1e9, "B" }, { 1e6, "M" }, { 1e3, "k" } }) do
    if v >= u[1] then
      local x = v / u[1]
      local s = x >= 100 and string.format("%.0f", x) or string.format("%.1f", x)
      return s:gsub("%.0$", "") .. u[2]
    end
  end
  return tostring(math.floor(v + 0.5))
end

local function width(s)
  return bone.text.width(s)
end

local function pad(s, w)
  s = tostring(s)
  return s .. string.rep(" ", math.max(w - width(s), 0))
end

local function lpad(s, w)
  s = tostring(s)
  return string.rep(" ", math.max(w - width(s), 0)) .. s
end

local function cut(s, w)
  s = tostring(s or ""):gsub("%s+", " ")
  if w <= 0 then
    return ""
  end
  return width(s) > w and bone.text.truncate(s, w) or s
end

local function line_width(l)
  local w = 0
  for _, sp in ipairs(l) do
    w = w + width(type(sp) == "table" and sp[1] or sp)
  end
  return w
end

-- A line builder: add(text, hl) appends, merging runs of the same group.
local function builder()
  local l = {}
  return l, function(text, hl)
    if text == "" then
      return
    end
    hl = hl or "Normal"
    local last = l[#l]
    if last and last[2] == hl then
      last[1] = last[1] .. text
    else
      l[#l + 1] = { text, hl }
    end
  end
end

local function pct(a, b)
  a, b = tonumber(a) or 0, tonumber(b) or 0
  return b > 0 and a * 100 / b or nil
end

-- Colors ---------------------------------------------------------------------

local function hex(c)
  if type(c) ~= "string" then
    return nil
  end
  local r, g, b = c:match("^#(%x%x)(%x%x)(%x%x)$")
  return r and { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) }
end

local function fg_of(group)
  local seen = 0
  local h = bone.hl.get(group)
  while h and h.link and seen < 5 do
    h, seen = bone.hl.get(h.link), seen + 1
  end
  return h and h.fg
end

-- The dashboard's groups sit under the colorscheme: one that sets them
-- itself (or the user's config) wins.
local function define(name, spec)
  spec.default = true
  bone.hl.set(name, spec)
end

-- Heat levels 0-4: from the border color up to the accent when both are
-- #rrggbb, otherwise existing groups.
local function setup_colors()
  local lo, hi = hex(fg_of("WinSeparator")), hex(fg_of("Accent"))
  if lo and hi then
    for i, f in ipairs({ 0, 0.35, 0.6, 0.8, 1 }) do
      local c = {}
      for j = 1, 3 do
        c[j] = math.floor(lo[j] + (hi[j] - lo[j]) * f + 0.5)
      end
      define("UsageHeat" .. (i - 1), { fg = string.format("#%02x%02x%02x", c[1], c[2], c[3]) })
    end
  else
    for i, g in ipairs({ "WinSeparator", "Dim", "ToolArgs", "Normal", "Accent" }) do
      define("UsageHeat" .. (i - 1), { link = g })
    end
  end
  define("UsageBar", { link = "Accent" })
  define("UsageValue", { link = "MdBold" })
end

local function heat_level(v, max)
  v = tonumber(v) or 0
  if v <= 0 or max <= 0 then
    return 0
  end
  return math.max(1, math.min(4, math.ceil(math.sqrt(v / max) * 4)))
end

local function heat(v, max)
  return "UsageHeat" .. heat_level(v, max)
end

-- Sections: each returns a list of lines no wider than w. -------------------

local function title(text, w, right)
  local l, add = builder()
  add(" " .. text .. " ", "MdHeading")
  local tail = right and (" " .. right .. " ") or ""
  if width(text) + 2 + width(tail) > w then
    tail = ""
  end
  add(string.rep("─", math.max(w - width(text) - 2 - width(tail), 0)), "WinSeparator")
  add(tail, "Dim")
  return l
end

-- The change from the period before; nil when there is none to compare.
local function delta(now, before, has_prev)
  if not has_prev then
    return nil
  end
  now, before = tonumber(now) or 0, tonumber(before) or 0
  if before == 0 then
    return nil
  end
  local d = (now - before) * 100 / before
  if math.abs(d) < 0.5 then
    return "±0%"
  end
  return (d > 0 and "▲" or "▼") .. string.format("%.0f%%", math.abs(d))
end

local function metrics(d, r)
  local t, p = d.totals, d.prev
  local tokens = (tonumber(t[2]) or 0) + (tonumber(t[3]) or 0)
  local calls = tonumber(t[1]) or 0
  local tool_calls, tool_fail = 0, 0
  for _, row in ipairs(d.tools) do
    tool_calls = tool_calls + (tonumber(row[2]) or 0)
    tool_fail = tool_fail + (tonumber(row[3]) or 0)
  end
  local ptok = p and ((tonumber(p[2]) or 0) + (tonumber(p[3]) or 0))
  local cache = pct(t[4], t[2])
  return {
    { "Tokens", num(tokens), delta(tokens, ptok, p),
      r.bucket == "hour" and "in + out" or (num(tokens / math.max(tonumber(t[6]) or 1, 1)) .. "/day") },
    { "Input", num(t[2]), p and delta(t[2], p[2], true), string.format("%.0f%% of total", pct(t[2], tokens) or 0) },
    { "Output", num(t[3]), p and delta(t[3], p[3], true), num((tonumber(t[3]) or 0) / math.max(calls, 1)) .. "/request" },
    { "Cached", num(t[4]), p and delta(t[4], p[4], true), cache and string.format("%.0f%% of input", cache) or "no input" },
    { "Requests", num(calls), p and delta(calls, p[1], true), num(tokens / math.max(calls, 1)) .. " avg" },
    { d.current and "User turns" or "Sessions", num(t[5]), p and delta(t[5], p[5], true),
      num(calls / math.max(tonumber(t[5]) or 1, 1)) .. (d.current and " req/turn" or " req avg") },
    { "Tool calls", num(tool_calls), nil,
      d.model_filter and "model unfiltered" or (tool_calls > 0 and string.format("%.1f%% failed", tool_fail * 100 / tool_calls) or "none") },
  }
end

local function cards(d, r, w)
  local list = metrics(d, r)
  local current = d.conversation and metrics(d.conversation, { bucket = "day" })
  local gutter = current and 8 or 0
  w = w - gutter
  local per = math.max(1, math.min(#list, math.floor(w / 16)))
  if #list - per == 1 then per = math.ceil(#list / 2) end
  local out = {}
  for start = 1, #list, per do
    local lines = current and { {}, {}, {}, {}, {}, {}, {} } or { {}, {}, {}, {} }
    local function put(li, text, hl)
      local l = lines[li]
      local last = l[#l]
      if last and last[2] == hl then
        last[1] = last[1] .. text
      elseif text ~= "" then
        l[#l + 1] = { text, hl }
      end
    end
    local base = math.floor(w / per)
    for i = start, math.min(start + per - 1, #list) do
      local c = list[i]
      local cw = (i - start + 1 == per) and (w - base * (per - 1)) or base
      local inner = cw - 2
      local label = cut(current and i == 6 and "Turns/Sessions" or c[1], inner - 3)
      put(1, "╭ ", "WinSeparator")
      put(1, label, "Dim")
      put(1, " " .. string.rep("─", math.max(inner - width(label) - 2, 0)) .. "╮", "WinSeparator")
      for scope, metric in ipairs(current and { current[i], c } or { c }) do
        local row = scope == 2 and 5 or 2
        local value = cut(metric[2], inner - 2)
        local dl = metric[3] and cut(" " .. metric[3], math.max(inner - 2 - width(value), 0)) or ""
        put(row, "│ ", "WinSeparator")
        put(row, value, "UsageValue")
        put(row, dl, metric[3] and metric[3]:find("▲") and "Notice" or "Dim")
        put(row, string.rep(" ", math.max(inner - 1 - width(value) - width(dl), 0)) .. "│", "WinSeparator")
        local sub = cut(metric[4] or "", inner - 2)
        put(row + 1, "│ ", "WinSeparator")
        put(row + 1, sub, "Dim")
        put(row + 1, string.rep(" ", math.max(inner - 1 - width(sub), 0)) .. "│", "WinSeparator")
      end
      if current then put(4, "├" .. string.rep("─", math.max(inner, 0)) .. "┤", "WinSeparator") end
      put(#lines, "╰" .. string.rep("─", math.max(inner, 0)) .. "╯", "WinSeparator")
    end
    for row, l in ipairs(lines) do
      if current then table.insert(l, 1, { pad(row == 2 and "Current" or (row == 5 and "All" or ""), gutter), "Dim" }) end
      out[#out + 1] = l
    end
  end
  return out
end

local BLOCKS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

-- Columns per bucket, scaled in eighths of a row, with a value axis on the
-- left and labels under it. The current bucket is drawn in the accent.
-- Hit ranges stay with their rendered line through stacking and two columns.
local function hit(line, x, last, action, label)
  line.hits = line.hits or {}
  line.hits[#line.hits + 1] = { x = x, last = last, action = action, label = label }
end

local function bucket_range(r, key)
  local from, to
  if r.bucket == "hour" then
    local d = os.date("*t", r.from)
    from = os.time({ year = d.year, month = d.month, day = d.day, hour = tonumber(key) })
    to = from + 3600
  elseif r.bucket == "month" then
    from = parse_date(key .. "-01")
    local d = os.date("*t", from)
    to = os.time({ year = d.year, month = d.month + 1, day = 1, hour = 0 })
  else
    from = parse_date(key)
    to = midnight(noon_plus(from, r.bucket == "week" and 7 or 1))
  end
  return { from = from, to = to }
end
local function chart(d, r, w, h)
  local list = buckets(r, d.series_first)
  local axis_w = 7
  local room = w - axis_w
  -- Keep the latest buckets when there are more than columns.
  if #list > room then
    local keep = {}
    for i = #list - room + 1, #list do
      keep[#keep + 1] = list[i]
    end
    list = keep
  end
  local n = math.max(#list, 1)
  local cw = math.max(1, math.min(10, math.floor(room / n)))
  local bw = cw >= 3 and cw - 1 or cw
  local max, total, peak, active = 0, 0, nil, 0
  for _, b in ipairs(list) do
    local s = d.series[b.key]
    b.v = s and (tonumber(s[1]) or 0) or 0
    total = total + b.v
    if b.v > 0 then
      active = active + 1
    end
    if b.v > max then
      max, peak = b.v, b
    end
  end
  local right = peak and string.format("peak %s on %s · avg %s", num(max), peak.label, num(total / math.max(active, 1)))
  local out = { title("Tokens per " .. r.bucket, w, right) }
  if max == 0 then
    out[#out + 1] = { { "  no model calls in this period", "Dim" } }
    return out
  end
  local now_key = r.bucket == "hour" and os.date("%H") or (r.bucket == "day" and ymd(os.time())) or nil
  for row = h, 1, -1 do
    local l, add = builder()
    local tick = (row == h and num(max)) or (row == math.ceil(h / 2) and num(max * (row - 0.5) / h)) or ""
    add(lpad(tick, axis_w - 2) .. " ", "Dim")
    add(tick ~= "" and "┤" or "│", "WinSeparator")
    for i, b in ipairs(list) do
      hit(l, axis_w + (i - 1) * cw + 1, axis_w + i * cw, { range = bucket_range(r, b.key) }, b.key)
      local eighths = b.v > 0 and math.max(1, math.floor(b.v / max * h * 8 + 0.5)) or 0
      local fill = math.max(0, math.min(8, eighths - (row - 1) * 8))
      add(string.rep(fill == 0 and " " or BLOCKS[fill], bw), b.key == now_key and "Accent" or heat(b.v, max))
      add(string.rep(" ", cw - bw), "Normal")
    end
    out[#out + 1] = l
  end
  -- Labels under the columns, skipping ones that would touch the previous.
  local axis = {}
  for i = 1, axis_w + n * cw do
    axis[i] = " "
  end
  local free = 0
  for i, b in ipairs(list) do
    local at = axis_w + (i - 1) * cw + 1
    if at > free and at + #b.label - 1 <= #axis then
      for j = 1, #b.label do
        axis[at + j - 1] = b.label:sub(j, j)
      end
      free = at + #b.label
    end
  end
  out[#out + 1] = { { string.rep(" ", axis_w - 1) .. "└" .. string.rep("─", n * cw), "WinSeparator" } }
  out[#out + 1] = { { table.concat(axis), "Dim" } }
  return out
end

local PARTS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }

local function bar(frac, w)
  local cells = math.max(0, math.min(1, frac)) * w
  local full = math.floor(cells)
  local rest = math.floor((cells - full) * 8 + 0.5)
  local s = string.rep("█", full)
  if rest > 0 and full < w then
    s = s .. PARTS[rest]
  elseif full == 0 and frac > 0 then
    s = PARTS[1]
  end
  return s
end

local function models(d, w)
  local out = { title("Models", w) }
  if #d.models == 0 then
    out[#out + 1] = { { "  none", "Dim" } }
    return out
  end
  local total = 0
  for _, m in ipairs(d.models) do
    total = total + (tonumber(m[4]) or 0) + (tonumber(m[5]) or 0)
  end
  local share_w = w >= 70 and 10 or 0
  local name_w = math.max(w - 2 - 29 - share_w, 8)
  local head, add = builder()
  add("  " .. pad(cut("provider / model", name_w - 1), name_w) .. lpad("req", 6) .. lpad("in", 8) .. lpad("out", 8) .. lpad("cache", 7), "Dim")
  if share_w > 0 then
    add(pad("  share", share_w), "Dim")
  end
  out[#out + 1] = head
  for _, m in ipairs(d.models) do
    local tok = (tonumber(m[4]) or 0) + (tonumber(m[5]) or 0)
    local cache = pct(m[6], m[4])
    local l, a = builder()
    a("  ")
    a(pad(cut(m[1] .. " / " .. m[2], name_w - 1), name_w), "Normal")
    a(lpad(num(m[3]), 6), "Dim")
    a(lpad(num(m[4]), 8), "Normal")
    a(lpad(num(m[5]), 8), "Normal")
    a(lpad(cache and string.format("%.0f%%", cache) or "-", 7), "Dim")
    if share_w > 0 then
      a("  ", "Normal")
      a(bar(total > 0 and tok / total or 0, share_w - 2), "UsageBar")
    end
    out[#out + 1] = l
    hit(l, 1, w, { model = { m[1], m[2] } }, m[1] .. " / " .. m[2])
  end
  return out
end

local function tools(d, w, limit)
  local calls, fails = 0, 0
  for _, t in ipairs(d.tools) do
    calls, fails = calls + (tonumber(t[2]) or 0), fails + (tonumber(t[3]) or 0)
  end
  local out = { title("Tools", w, calls > 0 and string.format("%s calls · %s failed", num(calls), num(fails)) or nil) }
  if d.model_filter then out[#out + 1] = { { "  unfiltered by model (not attributable)", "Dim" } } end
  if #d.tools == 0 then
    out[#out + 1] = { { "  no tool calls in this period", "Dim" } }
    return out
  end
  local top = tonumber(d.tools[1][2]) or 1
  local nums = 7 + 8 + 9
  local bar_w = w >= 50 and math.min(16, w - 2 - nums - 16) or 0
  local name_w = math.max(w - 2 - nums - bar_w, 8)
  local head, add = builder()
  add("  " .. pad("tool", name_w + bar_w) .. lpad("calls", 7) .. lpad("failed", 8) .. lpad("avg out", 9), "Dim")
  out[#out + 1] = head
  for i, t in ipairs(d.tools) do
    if i > limit then
      out[#out + 1] = { { string.format("  … %d more", #d.tools - limit), "Dim" } }
      break
    end
    local c, f = tonumber(t[2]) or 0, tonumber(t[3]) or 0
    local rate = c > 0 and f * 100 / c or 0
    local l, a = builder()
    a("  ")
    a(pad(cut(t[1], name_w - 1), name_w), "Normal")
    if bar_w > 0 then
      local b = bar(c / top, bar_w - 1)
      a(b, "UsageBar")
      a(string.rep(" ", bar_w - width(b)), "Normal")
    end
    a(lpad(num(c), 7), "Normal")
    a(lpad(f > 0 and string.format("%.1f%%", rate) or "-", 8), rate >= 10 and "ErrorMsg" or (f > 0 and "Notice" or "Dim"))
    a(lpad(t[4] and (num(t[4]) .. "ch") or "-", 9), "Dim")
    out[#out + 1] = l
  end
  return out
end

local WEEKDAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

-- Weekday × hour: when in the week the tokens were spent.
local function punchcard(d, w)
  local cell = w >= 4 + 48 and 2 or 1
  local grid, max = {}, 0
  for _, row in ipairs(d.punch) do
    local mon0 = ((tonumber(row[1]) or 0) + 6) % 7 -- 0 = Monday
    local key = mon0 * 24 + (tonumber(row[2]) or 0)
    grid[key] = tonumber(row[3]) or 0
    max = math.max(max, grid[key])
  end
  -- The busiest hour of the day, summed over the week.
  local by_hour, best = {}, nil
  for hr = 0, 23 do
    local s = 0
    for wd = 0, 6 do
      s = s + (grid[wd * 24 + hr] or 0)
    end
    by_hour[hr] = s
    if s > 0 and (not best or s > by_hour[best]) then
      best = hr
    end
  end
  local out = { title("Hours", w, best and string.format("busiest %02d:00-%02d:00", best, (best + 1) % 24)) }
  if max == 0 then
    out[#out + 1] = { { "  no activity", "Dim" } }
    return out
  end
  local axis = { "    " }
  for hr = 0, 23, 6 do
    axis[#axis + 1] = pad(tostring(hr), 6 * cell)
  end
  out[#out + 1] = { { table.concat(axis), "Dim" } }
  for wd = 0, 6 do
    local l, add = builder()
    add(WEEKDAYS[wd + 1] .. " ", "Dim")
    for hr = 0, 23 do
      add(cell == 2 and "■ " or "■", heat(grid[wd * 24 + hr], max))
    end
    out[#out + 1] = l
  end
  return out
end

-- Active-day streaks over everything recorded: (current, longest, days).
local function streaks(daily)
  local cur, t = 0, noon_plus(os.time(), 0)
  if not daily[ymd(t)] then
    t = noon_plus(t, -1)
  end
  while daily[ymd(t)] do
    cur, t = cur + 1, noon_plus(t, -1)
  end
  local days = {}
  for k in pairs(daily) do
    days[#days + 1] = k
  end
  table.sort(days)
  local best, run, prev = 0, 0, nil
  for _, k in ipairs(days) do
    run = (prev and ymd(noon_plus(parse_date(prev), 1)) == k) and run + 1 or 1
    best, prev = math.max(best, run), k
  end
  return cur, best, #days
end

-- GitHub-style calendar of the last weeks that fit, ending this week.
local function calendar(d, w)
  local weeks = math.max(4, math.min(53, math.floor((w - 4) / 2)))
  local start = noon_plus(monday(os.time()), -7 * (weeks - 1))
  local today = ymd(os.time())
  local keys, max = {}, 0
  for i = 0, weeks * 7 - 1 do
    keys[i] = ymd(noon_plus(start, i))
    max = math.max(max, d.daily[keys[i]] or 0)
  end
  local cur, best, active = streaks(d.daily)
  local out = { title("Activity · all time", w, string.format("streak %dd · best %dd · %d day%s", cur, best, active, active == 1 and "" or "s")) }
  -- Month names over the week a month starts in.
  local axis = {}
  for i = 1, 4 + weeks * 2 do
    axis[i] = " "
  end
  local free = 0
  for wk = 0, weeks - 1 do
    local t = noon_plus(start, wk * 7)
    local at = 5 + wk * 2
    local name = os.date("%b", t)
    if (os.date("*t", t).day <= 7 or wk == 0) and at > free and at + #name - 1 <= #axis then
      for j = 1, #name do
        axis[at + j - 1] = name:sub(j, j)
      end
      free = at + #name
    end
  end
  out[#out + 1] = { { table.concat(axis), "Dim" } }
  for wd = 0, 6 do
    local l, add = builder()
    add((wd % 2 == 0) and (WEEKDAYS[wd + 1] .. " ") or "    ", "Dim")
    for wk = 0, weeks - 1 do
      local k = keys[wk * 7 + wd]
      if k > today then
        add("  ", "Normal")
      else
        add("■ ", heat(d.daily[k], max))
        hit(l, 5 + wk * 2, 5 + wk * 2, { range = { from = parse_date(k), to = midnight(parse_date(k), -1) } }, k)
      end
    end
    out[#out + 1] = l
  end
  local legend, add = builder()
  add(string.rep(" ", math.max(math.min(w, 4 + weeks * 2) - 16, 0)) .. "less ", "Dim")
  for i = 0, 4 do
    add("■", "UsageHeat" .. i)
  end
  add(" more", "Dim")
  out[#out + 1] = legend
  return out
end

local function sessions(d, w)
  local out = { title("Busiest sessions", w) }
  if #d.sessions == 0 then
    out[#out + 1] = { { "  none", "Dim" } }
    return out
  end
  local dir_w = w >= 48 and math.min(16, w - 40) or 0
  for _, s in ipairs(d.sessions) do
    local l, add = builder()
    add(lpad(num(s[3]), 8), "UsageValue")
    add(lpad(num(s[4]) .. "r", 6) .. "  ", "Dim")
    local name_w = w - 16 - dir_w
    add(pad(cut(s[1], name_w - 1), name_w), "Normal")
    if dir_w > 0 then
      add(lpad(cut(tostring(s[2] or ""):match("[^/]+$") or "", dir_w), dir_w), "ToolPath")
    end
    out[#out + 1] = l
    if s[5] then hit(l, 1, w, { session = { s[5], s[1] } }, s[1]) end
  end
  return out
end

-- Two columns of lines side by side.
local function beside(left, lw, right, gap)
  local out = {}
  for i = 1, math.max(#left, #right) do
    local l = {}
    for _, sp in ipairs(left[i] or {}) do
      l[#l + 1] = sp
    end
    l[#l + 1] = { string.rep(" ", lw - line_width(left[i] or {}) + gap), "Normal" }
    for _, sp in ipairs(right[i] or {}) do
      l[#l + 1] = sp
    end
    for _, side in ipairs({ { left[i], 0 }, { right[i], lw + gap } }) do
      for _, v in ipairs(side[1] and side[1].hits or {}) do
        hit(l, v.x + side[2], v.last + side[2], v.action, v.label)
      end
    end
    out[#out + 1] = l
  end
  return out
end

local function append(out, lines, blank)
  if blank and #out > 0 then
    out[#out + 1] = {}
  end
  for _, l in ipairs(lines) do
    out[#out + 1] = l
  end
end

-- The page ---------------------------------------------------------------------

local function body(d, r, w, h)
  local out = {}
  local inner = w - 2
  if d.conversation then
    append(out, { { { cut("Current: this chat, all time (unfiltered)", w - 1), "Dim" } }, { { cut(d.filtered and "All: filtered chats, selected period" or "All: all chats, selected period", w - 1), "Dim" } } })
  end
  append(out, cards(d, r, inner))
  local two = inner >= 110
  append(out, chart(d, r, inner, math.max(6, math.min(two and 16 or 10, h - (two and 46 or 30)))), true)
  if two then
    local lw = math.floor((inner - 3) / 2)
    local rw = inner - 3 - lw
    local left, right = {}, {}
    append(left, models(d, lw))
    append(left, tools(d, lw, 14), true)
    append(right, punchcard(d, rw))
    append(right, calendar(d, rw), true)
    append(right, sessions(d, rw), true)
    append(out, beside(left, lw, right, 3), true)
  else
    append(out, models(d, inner), true)
    append(out, tools(d, inner, 10), true)
    append(out, punchcard(d, inner), true)
    append(out, calendar(d, inner), true)
    append(out, sessions(d, inner), true)
  end
  for _, l in ipairs(out) do
    table.insert(l, 1, { " ", "Normal" })
    for _, v in ipairs(l.hits or {}) do v.x, v.last = v.x + 1, v.last + 1 end
  end
  return out
end

local function parse_range(s)
  local a, b = tostring(s or ""):match("^%s*(%d+%-%d+%-%d+)%s*%.*%s*(%d*%-?%d*%-?%d*)%s*$")
  local from = parse_date(a)
  local to = (b and b ~= "") and parse_date(b) or from
  if from and to and to >= from then
    return { from = from, to = midnight(to, -1) }
  end
end

local function fetch(st, redraw, refresh)
  st.focus = nil
  st.gen = st.gen + 1
  local gen = st.gen
  local r = span(st.period, st.custom)
  st.loading, st.err = true, nil
  local results, pending, failed = {}, 0, nil
  local session_id = (bone.chat.session() or {}).session_id
  local qs = queries(r, session_id, st.filters)
  -- Activity ignores the period, but follows model/session filters.
  local f = st.filters
  local day = ymd(os.time()) .. ":" .. (f.session and f.session[1] or "") .. ":" .. (f.model and table.concat(f.model, "\0") or "")
  if not refresh and st.daily_day == day then
    results.daily, qs.daily = st.daily_rows, nil
  end
  for _ in pairs(qs) do
    pending = pending + 1
  end
  for name, sql in pairs(qs) do
    local params = { r.from, r.to }
    if name == "prev" then
      params = { r.prev_from, r.prev_to }
    elseif name == "daily" then
      params = { 0, os.time() + DAY }
    elseif name == "conversation" then
      params = { session_id }
    end
    if name ~= "conversation" then
      -- Numbered placeholders leave gaps when only one filter is active.
      if f.session or (f.model and name ~= "tools") then params[3] = f.session and f.session[1] or "" end
      if f.model and name ~= "tools" then params[4], params[5] = f.model[1], f.model[2] end
    end
    bone.request("store/query", { sql = sql, params = params }, function(res, err)
      if gen ~= st.gen then
        return
      end
      pending = pending - 1
      if err then
        failed = failed or (type(err) == "table" and err.message or tostring(err))
      else
        results[name] = res.rows or {}
      end
      if pending > 0 then
        return
      end
      st.loading = false
      if failed then
        st.err = failed
        return redraw()
      end
      local data = {
        conversation = results.conversation and {
          totals = results.conversation[1] or {}, current = true,
          tools = { { "", (results.conversation[1] or {})[7], (results.conversation[1] or {})[8] } },
        },
        totals = results.totals[1] or {},
        prev = results.prev and results.prev[1],
        series = {},
        models = results.models,
        punch = results.punch,
        daily = {},
        sessions = results.sessions,
        tools = results.tools,
        filtered = f.session or f.model,
        model_filter = f.model,
      }
      for _, row in ipairs(results.series) do
        data.series[tostring(row[1])] = { row[2], row[3] }
        data.series_first = data.series_first or tostring(row[1])
      end
      for _, row in ipairs(results.daily) do
        if (tonumber(row[2]) or 0) > 0 then
          data.daily[tostring(row[1])] = tonumber(row[2])
        end
      end
      st.daily_rows, st.daily_day = results.daily, day
      st.data, st.span, st.updated = data, r, os.time()
      redraw()
    end)
  end
end

local SHORT = { d = "today", w = "week", m = "month", y = "year", a = "all" }

local function dashboard(period, custom, redraw, close)
  setup_colors()
  local st = { period = period, custom = custom, scroll = 0, gen = 0, filters = {} }

  -- The desktop app scrolls the page itself (the wheel, the scrollbar), in
  -- pixels: the keys move it from where it is. The terminal counts rows.
  local BODY, ROW = "usage:body", 20
  local function desktop()
    return bone.has_capability and bone.has_capability("gui.nodes") and bone.gui and bone.gui.scroll and true or false
  end
  -- `rows` down (up when negative), "page"/"-page", or to the "top"/"end".
  local function scroll(rows)
    if not desktop() then
      if rows == "top" then st.scroll = 0
      elseif rows == "end" then st.scroll = st.max_scroll or 0
      else st.scroll = math.max(0, st.scroll + (rows == "page" and 10 or (rows == "-page" and -10 or rows))) end
      return
    end
    if rows == "top" or rows == "end" then return pcall(bone.gui.scroll, BODY, rows) end
    local info = bone.gui.scroll_info and bone.gui.scroll_info(BODY) or {}
    local by = type(rows) == "number" and rows * ROW or (info.viewport or 400) * 0.9 * (rows == "page" and 1 or -1)
    pcall(bone.gui.scroll, BODY, math.max(0, math.min((info.offset or 0) + by, info.max or math.huge)))
  end
  local function to_top()
    st.scroll = 0
    if desktop() then pcall(bone.gui.scroll, BODY, "top") end
  end

  local function load(refresh) fetch(st, redraw, refresh) end

  local function header(w)
    local r = st.span or span(st.period, st.custom)
    local l1, add = builder()
    add(" Usage ", "Accent")
    add(" " .. r.label, "Normal")
    local note = st.loading and "loading…" or (st.updated and ("updated " .. os.date("%H:%M", st.updated)) or "")
    add(string.rep(" ", math.max(w - line_width(l1) - width(note) - 1, 1)) .. note, "Dim")
    local out, l, tab = { l1 }, nil, nil
    local function control(key, text, on, action, label)
      if not l or line_width(l) + 5 + width(text) > w then
        l, tab = builder()
        tab(" ")
        out[#out + 1] = l
      end
      local x = line_width(l) + 1
      tab(" " .. key .. " ", on and "Accent" or "Dim")
      tab(text, on and "Selection" or "Normal")
      tab("  ")
      hit(l, x, line_width(l), action, label)
    end
    for i, p in ipairs(PERIODS) do control(i, TITLES[p], not st.custom and st.period == p, { period = p }, TITLES[p]) end
    control("t", st.custom and r.label or "Dates", st.custom, { dates = true }, "Dates")
    for _, kind in ipairs({ "range", "model", "session", "clear" }) do
      local f = st.filters[kind]
      if kind == "range" then f = st.custom end
      if f or (kind == "clear" and (st.custom or next(st.filters))) then
        local label = kind == "range" and r.label or (kind == "model" and (f[1] .. "/" .. f[2]) or (kind == "session" and f[2] or "Clear all"))
        local l = { { " [" .. cut(label, w - 6) .. (kind == "clear" and "]" or " ×]"), "Accent" } }
        hit(l, 2, math.min(line_width(l), w), { remove = kind }, label)
        out[#out + 1] = l
      end
    end
    out[#out + 1] = { { string.rep("─", w), "WinSeparator" } }
    return out
  end

  local function footer(w)
    local l, add = builder()
    if st.input then
      add(" dates ", "Accent")
      add(st.input, "Normal")
      add("▏", "Accent")
      add("   YYYY-MM-DD..YYYY-MM-DD · enter apply · esc cancel", "Dim")
    elseif st.note then
      add(" " .. st.note, "ErrorMsg")
    else
      local hints = { { "Tab/Enter", "filter" }, { "c", "clear" }, { "1-5 ←→", "period" }, { "t", "dates" }, { "j/k", "scroll" }, { "r", "refresh" }, { "q", "close" } }
      if st.focus then add(" " .. cut(st.focus.label, math.floor(w / 3)), "Selection") end
      for i, h in ipairs(hints) do
        if line_width(l) + 3 + width(h[1] .. " " .. h[2]) > w then
          break
        end
        add(i == 1 and " " or "   ")
        add(h[1], "Accent")
        add(" " .. h[2], "Dim")
      end
      if (st.max_scroll or 0) > 0 then
        local more = string.format("%d/%d ", st.scroll, st.max_scroll)
        add(string.rep(" ", math.max(w - line_width(l) - width(more), 1)) .. more, "Dim")
      end
    end
    return { { { string.rep("─", w), "WinSeparator" } }, l }
  end

  local function render(ctx)
    local w, h = math.max(ctx.width, 40), math.max(ctx.height, 12)
    local out = header(ctx.width)
    local foot = close or st.input or st.note
    local view_h = h - #out - (foot and 2 or 0)
    local lines
    if st.err then
      lines = { { { "  error: " .. st.err, "ErrorMsg" } } }
    elseif not st.data then
      lines = { { { "  loading…", "Dim" } } }
    else
      local size = w .. ":" .. h .. os.date("%Y-%m-%d %H")
      if st.body_data ~= st.data or st.body_size ~= size then
        st.body, st.body_data, st.body_size = body(st.data, st.span, w, h), st.data, size
      end
      lines = st.body
    end
    st.max_scroll = math.max(#lines - view_h, 0)
    st.scroll = math.max(0, math.min(st.scroll, st.max_scroll))
    st.targets, st.visible = {}, {}
    local seen = {}
    local function collect(line, row, body_row)
      for _, v in ipairs(line.hits or {}) do
        if v.x <= ctx.width then
          local a = v.action
          local key = a.period or (a.dates and "dates") or (a.remove and "remove:" .. a.remove)
            or (a.model and "model:" .. table.concat(a.model, "\0")) or (a.session and "session:" .. a.session[1])
            or ("range:" .. a.range.from .. ":" .. a.range.to)
          local target = { x = v.x, last = math.min(v.last, ctx.width), action = v.action, label = v.label, key = key, body_row = body_row }
          if not seen[key] then st.targets[#st.targets + 1], seen[key] = target, true end
          if row then
            st.visible[row] = st.visible[row] or {}
            st.visible[row][#st.visible[row] + 1] = target
          end
        end
      end
    end
    for row, line in ipairs(out) do collect(line, row) end
    for row, line in ipairs(lines) do
      local visible = row > st.scroll and row <= st.scroll + view_h
      collect(line, visible and (#out + row - st.scroll) or nil, row)
    end
    st.view_h = view_h
    if st.focus then
      local focus
      for _, v in ipairs(st.targets) do if v.key == st.focus.key then focus = v; break end end
      st.focus = focus
    end
    for i = st.scroll + 1, st.scroll + view_h do
      out[#out + 1] = lines[i] or {}
    end
    for _, l in ipairs(foot and footer(w) or {}) do
      out[#out + 1] = l
    end
    -- Highlight overlapping spans without changing the cached page.
    for row, targets in pairs(st.visible) do
      for _, v in ipairs(targets) do
        if st.focus and v.key == st.focus.key then
          local l, col = {}, 1
          for _, sp in ipairs(out[row]) do
            local n = width(sp[1])
            l[#l + 1] = { sp[1], col <= v.last and col + n > v.x and "Selection" or sp[2] }
            col = col + n
          end
          out[row] = l
        end
      end
    end
    return out
  end

  local function set_period(p)
    if p and (p ~= st.period or st.custom) then
      st.period, st.custom = p, nil
      to_top()
      load()
    end
  end

  local function activate(a)
    if st.loading or st.input then return end
    st.focus = nil
    if a.period then return set_period(a.period) end
    if a.dates then
      local r = st.span or span(st.period, st.custom)
      st.input = (r.from > 0 and ymd(r.from) or "") .. ".." .. ymd(r.to - 1)
      return redraw()
    end
    if a.range then st.custom = a.range
    elseif a.remove then
      if a.remove == "range" then st.custom = nil
      elseif a.remove == "clear" then st.custom, st.filters = nil, {}
      else st.filters[a.remove] = nil end
    elseif a.model then st.filters.model = a.model
    elseif a.session then st.filters.session = a.session end
    to_top()
    load()
  end
  local function on_key(k)
    st.note = nil
    if st.input then
      if k == "enter" then
        local c = parse_range(st.input)
        if c then
          st.custom, st.input = c, nil
          to_top()
          load()
        else
          st.note = "dates: YYYY-MM-DD..YYYY-MM-DD, start on or before end"
          st.input = nil
        end
      elseif k == "esc" then
        st.input = nil
      elseif k == "backspace" then
        st.input = st.input:sub(1, -2)
      elseif k == "ctrl+u" then
        st.input = ""
      elseif k:match("^[%d%.%-]$") and #st.input < 24 then
        st.input = st.input .. k
      end
      return true
    end
    local idx = 1
    for i, p in ipairs(PERIODS) do
      if p == st.period then
        idx = i
      end
    end
    if k == "esc" or k == "q" or k == "ctrl+c" then
      if not close then return false end
      close()
    elseif k == "tab" or k == "shift+tab" then
      local targets, idx = st.targets or {}, 0
      for i, v in ipairs(targets) do if st.focus and v.key == st.focus.key then idx = i end end
      if #targets > 0 then
        if idx == 0 and k == "shift+tab" then idx = 1 end
        st.focus = targets[((idx + (k == "tab" and 1 or -1) - 1) % #targets) + 1]
        local row = st.focus.body_row
        if row then st.scroll = math.max(0, math.min(st.scroll, row - 1)); st.scroll = math.max(st.scroll, row - st.view_h) end
      end
    elseif k == "enter" and st.focus then
      activate(st.focus.action)
    elseif k == "c" then
      activate({ remove = "clear" })
    elseif k:match("^[1-5]$") then
      set_period(PERIODS[tonumber(k)])
    elseif SHORT[k] then
      set_period(SHORT[k])
    elseif k == "left" or k == "h" then
      set_period(PERIODS[st.custom and idx or math.max(1, idx - 1)])
    elseif k == "right" or k == "l" then
      set_period(PERIODS[st.custom and idx or math.min(#PERIODS, idx + 1)])
    elseif k == "t" then
      local r = st.span or span(st.period, st.custom)
      st.input = (r.from > 0 and ymd(r.from) or "") .. ".." .. ymd(r.to - 1)
    elseif k == "r" then
      load(true)
    elseif k == "down" or k == "j" or k == "wheeldown" then
      scroll(k == "wheeldown" and 3 or 1)
    elseif k == "up" or k == "k" or k == "wheelup" then
      scroll(k == "wheelup" and -3 or -1)
    elseif k == "pagedown" or k == "space" then
      scroll("page")
    elseif k == "pageup" then
      scroll("-page")
    elseif k == "home" or k == "g" then
      scroll("top")
    elseif k == "end" or k == "G" then
      scroll("end")
    end
    return true
  end

  local function click(row, col)
    for _, v in ipairs((st.visible or {})[row] or {}) do
      if col >= v.x and col <= v.last then activate(v.action); break end
    end
  end

  return { st = st, render = render, on_key = on_key, click = click, load = load, activate = activate,
    scroll = scroll, desktop = desktop }
end

local function open(period, custom)
  local id
  local board = dashboard(period, custom, function()
    if id then bone.ui.update(id, {}) end
  end, function() bone.ui.close(id) end)
  local st, load, activate, scroll, desktop = board.st, board.load, board.activate, board.scroll, board.desktop

  load()
  id = bone.ui.popup({
    lines = board.render,
    on_key = board.on_key,
    anchor = "screen",
    row = 0,
    col = 0,
    width = 10000,
    height = 10000,
    node = function(ctx)
      local ok, view = pcall(require, "usage.nodes")
      if not ok or type(view) ~= "table" or type(view.build) ~= "function" then
        return { text = ok and "Usage" or tostring(view), hl = ok and "Normal" or "ErrorMsg", selectable = true }
      end
      return view.build(ctx, {
        st = st, activate = activate, load = load,
        periods = PERIODS, titles = TITLES, weekdays = WEEKDAYS,
        buckets = buckets, bucket_range = bucket_range, num = num, metrics = metrics, pct = pct,
        streaks = streaks, ymd = ymd, parse_date = parse_date, midnight = midnight,
        noon_plus = noon_plus, monday = monday, span = span,
      })
    end,
  })
  local mouse, closed
  mouse = bone.on("mouse", function(ev)
    if ev.popup ~= id or not ev.popup_focused then return end
    -- The desktop app's page is made of nodes, which take the pointer
    -- themselves: a move, press or wheel answered here never reaches them.
    if desktop() then return end
    if ev.action == "wheel" then
      scroll(ev.button == "up" and -3 or 3)
      bone.ui.update(id, {})
      return true
    end
    if ev.button == "left" and ev.action == "down" then
      board.click(ev.popup_row, ev.popup_col)
    end
    return true
  end)
  closed = bone.on("panel/closed", function(ev)
    if ev.id == id then
      st.gen = st.gen + 1
      bone.off(mouse)
      bone.off(closed)
    end
  end)
  return id
end

local MODEL_COLORS = { "Primary", "Purple", "Success", "Notice", "ErrorMsg", "ToolPath" }
local FEW = 5
local page, ps

local function whole(n)
  n = math.floor((tonumber(n) or 0) + 0.5)
  if n >= 1e6 then return num(n) end
  return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function count(n, word)
  return whole(n) .. " " .. word .. (tonumber(n) == 1 and "" or "s")
end

local function range_label(r)
  if r.from == 0 then return "Everything recorded" end
  local last = r.to - 1
  local fmt = os.date("%Y", r.from) == os.date("%Y") and "%b %d" or "%b %d %Y"
  local function day(t) return (os.date(fmt, t):gsub(" 0", " ")) end
  if r.to - r.from <= 3600 then return day(r.from) .. os.date(", %H:%M", r.from) .. " to " .. os.date("%H:%M", r.to) end
  return ymd(r.from) == ymd(last) and day(r.from) or day(r.from) .. " to " .. day(last)
end

local function reload(refresh)
  fetch(ps, function() page:update() end, refresh)
end

local function show_period(period)
  ps.period, ps.custom, ps.picked = period, nil, nil
  reload()
end

local function show_range(range)
  ps.custom, ps.picked = range, nil
  reload()
end

local function filter(kind, value)
  ps.filters[kind], ps.picked = value, nil
  reload()
end

local function clear()
  ps.filters = {}
  show_range(nil)
end

local function pick(what)
  ps.picked = what
  return what and "fact:1" or nil
end

local function fact_rows(list)
  for i, fact in ipairs(list) do list[i] = { id = "fact:" .. i, title = fact[1], right = fact[2] } end
  return list
end

local function summary(d, r)
  local t = d.totals
  local spent, calls, days = (tonumber(t[2]) or 0) + (tonumber(t[3]) or 0), tonumber(t[1]) or 0, math.max(tonumber(t[6]) or 1, 1)
  local tool_calls, failed = 0, 0
  for _, row in ipairs(d.tools) do
    tool_calls, failed = tool_calls + (tonumber(row[2]) or 0), failed + (tonumber(row[3]) or 0)
  end
  local hourly = r.bucket == "hour"
  return { cards = {
    { label = "Tokens", value = num(spent), note = hourly and "in and out" or num(spent / days) .. " a day" },
    { label = "Cached", value = ("%.0f%%"):format(pct(t[4], t[2]) or 0), note = "of input" },
    { label = "Requests", value = whole(calls), note = hourly and num(spent / math.max(calls, 1)) .. " tokens each" or whole(calls / days) .. " a day" },
    { label = "Tool calls", value = whole(tool_calls), note = tool_calls > 0 and ("%.1f%% failed"):format(failed * 100 / tool_calls) or "none" },
  } }, spent, tool_calls
end

local function day_bars(d, r)
  local out, now, peak, total, active = {}, os.time(), nil, 0, 0
  local today = ({ hour = os.date("%H"), day = ymd(now), week = ymd(monday(now)), month = os.date("%Y-%m") })[r.bucket]
  for _, b in ipairs(buckets(r, d.series_first)) do
    local value = tonumber((d.series[b.key] or {})[1]) or 0
    local label = not ps.custom and ps.period == "week" and os.date("%a", parse_date(b.key)) or b.label
    if value > 0 then
      total, active = total + value, active + 1
      if not peak or value > peak.value then peak = { value = value, label = b.label } end
    end
    out[#out + 1] = { label = label, value = value, current = b.key == today and (r.bucket ~= "hour" or not ps.custom),
      tip = b.label .. " · " .. num(value) .. " tokens", press = function() show_range(bucket_range(r, b.key)) end }
  end
  if not peak then return nil, "No requests in this period" end
  return { bars = out }, ("Peak %s on %s · average %s per active %s"):format(num(peak.value), peak.label, num(total / active), r.bucket)
end

local function hour_grid(d)
  local grid, max, by_hour = {}, 0, {}
  for _, row in ipairs(d.punch) do
    local day, hour, value = ((tonumber(row[1]) or 0) + 6) % 7, tonumber(row[2]) or 0, tonumber(row[3]) or 0
    grid[day * 24 + hour], max, by_hour[hour] = value, math.max(max, value), (by_hour[hour] or 0) + value
  end
  if max == 0 then return nil, "No activity" end
  local best = 0
  local rows = {}
  for hour = 0, 23 do if (by_hour[hour] or 0) > (by_hour[best] or 0) then best = hour end end
  for day = 0, 6 do
    local cells = {}
    for hour = 0, 23 do cells[hour + 1] = heat_level(grid[day * 24 + hour], max) end
    rows[day + 1] = { label = WEEKDAYS[day + 1], cells = cells }
  end
  return { grid = { rows = rows, axis = { [1] = "0", [7] = "6", [13] = "12", [19] = "18" } } },
    ("Busiest from %02d:00 to %02d:00"):format(best, (best + 1) % 24)
end

local function day_grid(d)
  local weeks, now = 53, os.time()
  local start, today, max, axis, rows = noon_plus(monday(now), -7 * (weeks - 1)), ymd(now), 0, {}, {}
  for _, value in pairs(d.daily) do max = math.max(max, value) end
  for week = 0, weeks - 1 do
    local t = noon_plus(start, week * 7)
    if os.date("*t", t).day <= 7 then axis[week + 1] = os.date("%b", t) end
  end
  for day = 0, 6 do
    local cells = {}
    for week = 0, weeks - 1 do
      local key = ymd(noon_plus(start, week * 7 + day))
      cells[week + 1] = key <= today and heat_level(d.daily[key], max) or nil
    end
    rows[day + 1] = { label = day % 2 == 0 and WEEKDAYS[day + 1] or "", cells = cells }
  end
  local streak, best, active = streaks(d.daily)
  return { grid = { rows = rows, axis = axis, press = function(day, week)
    local from = midnight(noon_plus(start, (week - 1) * 7 + day - 1))
    show_range({ from = from, to = midnight(from, -1) })
  end } }, ("%d day streak · best %d · %s"):format(streak, best, count(active, "active day"))
end

local function side(d)
  local kind, name = tostring(ps.picked):match("^(%w+):(.*)$")
  if kind == "tool" then
    for _, t in ipairs(d.tools) do
      if t[1] == name then
        local calls, failed = tonumber(t[2]) or 0, tonumber(t[3]) or 0
        return { icon = "wrench", title = name, subtitle = "Tool", close = pick, sections = { { rows = fact_rows({ { "Calls", whole(calls) },
          { "Failed", failed > 0 and ("%s (%.1f%%)"):format(whole(failed), failed * 100 / calls) or "None" },
          { "Average output", t[4] and num(t[4]) .. " characters" or "Unknown" } }) } } }
      end
    end
  end
  for _, m in ipairs(d.models) do
    if kind == "model" and m[1] .. "/" .. m[2] == name then
      local on = ps.filters.model ~= nil
      return { icon = "model", model = m[2], title = m[2], subtitle = m[1], close = pick, sections = {
        { rows = fact_rows({ { "Requests", whole(m[3]) }, { "Input", num(m[4]) }, { "Output", num(m[5]) },
          { "Cached", ("%.0f%% of input"):format(pct(m[6], m[4]) or 0) } }) },
        { title = "Filter", rows = { { id = "only", title = on and "Show every model" or "Show only this model", go = true,
          press = function() filter("model", not on and { m[1], m[2] } or nil) end } } } } }
    end
  end
end

local function page_view()
  local d, r, f = ps.data, ps.span or span(ps.period, ps.custom), ps.filters
  local on = 0
  for i, p in ipairs(PERIODS) do if not ps.custom and ps.period == p then on = i end end
  local titles = {}
  for i, p in ipairs(PERIODS) do titles[i] = TITLES[p] end
  local filtered = ps.custom or next(f)
  local view = {
    overview = true, loading = not d, note = ps.err and { text = ps.err, bad = true } or nil,
    subtitle = range_label(r) .. (f.session and ", one chat" or ", all chats"),
    tabs = { items = titles, on = on, pick = function(i) show_period(PERIODS[i]) end },
    hints = { { "←→/1-5", "period" }, { "r", "refresh" }, filtered and { "c", "clear" } or nil },
  }
  if not d then
    view.sections = { { empty = ps.err or "Loading…" } }
    return view
  end
  local out, cards, spent, tool_calls = {}, summary(d, r)
  local function put(section) out[#out + 1] = section end
  put({ title = "Period", rows = { { id = "dates", title = "Dates", desc = "First and last day to show", key = "t", hint = "dates",
    value = (r.from > 0 and ymd(r.from) or "") .. ".." .. ymd(r.to - 1), set = function(value)
      local range = parse_range(value)
      if not range then return "dates: YYYY-MM-DD..YYYY-MM-DD, start on or before end" end
      show_range(range)
    end } } })
  local only = {}
  local function chosen(id, title, desc, press)
    only[#only + 1] = { id = "only:" .. id, title = title, desc = desc, button = { label = "Clear", press = press }, press = press }
  end
  if ps.custom then chosen("range", range_label(r), "Dates", function() show_range(nil) end) end
  if f.model then chosen("model", f.model[2], "Model, " .. f.model[1], function() filter("model", nil) end) end
  if f.session then chosen("session", f.session[2], "Chat", function() filter("session", nil) end) end
  if #only > 0 then put({ title = "Showing only", rows = only }) end
  put({ chart = cards })
  local bars, note = day_bars(d, r)
  put({ title = "Tokens per " .. r.bucket, chart = bars, empty = note, always = true })

  local models = {}
  for i, m in ipairs(d.models) do
    local used, id = (tonumber(m[4]) or 0) + (tonumber(m[5]) or 0), "model:" .. m[1] .. "/" .. m[2]
    models[i] = { id = id, title = m[2], model = m[2], current = ps.picked == id, press = function() return pick(id) end,
      meter = { value = num(used), part = spent > 0 and used / spent or 0, color = MODEL_COLORS[(i - 1) % #MODEL_COLORS + 1] } }
  end
  put({ title = "Models", rows = models, empty = "None" })
  local tools = {}
  for i, t in ipairs(d.tools) do
    if i > FEW and not ps.all then break end
    local id = "tool:" .. t[1]
    tools[i] = { id = id, title = t[1], current = ps.picked == id, press = function() return pick(id) end,
      meter = { value = whole(t[2]), part = tool_calls > 0 and (tonumber(t[2]) or 0) / tool_calls or 0, color = "Muted" } }
  end
  if #d.tools > FEW then
    tools[#tools + 1] = { id = "all-tools", title = ps.all and "Fewer tools" or ("All %d tools"):format(#d.tools), go = true,
      press = function() ps.all = not ps.all end }
  end
  put({ title = "Tools", rows = tools, empty = d.model_filter and "Tool calls are not recorded by model, so these are for every model" or "No tool calls in this period",
    always = d.model_filter and true or nil })

  local chats = {}
  for _, s in ipairs(d.sessions) do
    chats[#chats + 1] = { id = "chat:" .. s[5], title = (tostring(s[1]):gsub("%s+", " ")), figure = num(s[3]),
      desc = (tostring(s[2] or ""):match("[^/]+$") or "") .. " · " .. count(s[4], "request"),
      press = function() filter("session", { s[5], s[1] }) end }
  end
  put({ title = "Busiest chats", rows = chats, empty = "None" })
  local chart, text = hour_grid(d)
  put({ title = "Hours", chart = chart, empty = text, always = true })
  chart, text = day_grid(d)
  put({ title = "All activity", chart = chart, empty = text, always = true })
  local function metric_rows(id, list)
    local rows = {}
    for i, m in ipairs(list) do
      rows[i] = { id = id .. ":" .. m[1], title = m[1], desc = m[4], figure = m[2] .. (m[3] and "  " .. m[3] or "") }
    end
    return rows
  end
  put({ title = r.prev_from and "Compared with the period before" or "Totals", rows = metric_rows("total", metrics(d, r)) })
  if d.conversation then
    put({ title = "This chat, all time", rows = metric_rows("this-chat", metrics(d.conversation, { bucket = "day" })) })
  end
  view.sections, view.detail = out, ps.picked and side(d) or nil
  return view
end

if bone.ui.page then
  page = bone.ui.page({
    name = "usage", title = "Usage", group = "Activity", order = 1, icon = "chart", desc = "Tokens, models and tools",
    view = page_view,
    enter = function(arg)
      ps = { period = arg and arg.period or "week", custom = arg and arg.custom, filters = {}, gen = 0 }
      reload()
    end,
    leave = function() ps.gen = ps.gen + 1 end,
    screen = function(arg)
      local board = dashboard(arg and arg.period or "week", arg and arg.custom, function() page:update() end)
      ps = board.st
      board.load()
      return { lines = board.render, on_key = board.on_key, click = board.click,
        editing = function() return ps.input ~= nil end,
        hints = function()
          local out = { { "tab/enter", "filter" }, { "1-5", "period" }, { "t", "dates" }, { "r", "refresh" } }
          if ps.custom or next(ps.filters) then table.insert(out, 1, { "c", "clear" }) end
          return out
        end }
    end,
    on_key = function(k)
      if k:match("^[1-5]$") then show_period(PERIODS[tonumber(k)])
      elseif SHORT[k] then show_period(SHORT[k])
      elseif k == "left" or k == "right" then
        for i, p in ipairs(PERIODS) do
          if p == ps.period then
            show_period(PERIODS[ps.custom and i or math.max(1, math.min(#PERIODS, i + (k == "left" and -1 or 1)))])
            break
          end
        end
      elseif k == "c" then clear()
      elseif k == "r" then reload(true)
      else return false end
      return true
    end,
  })
end

local function show(period, custom)
  if page then return page:open({ period = period, custom = custom }) end
  return open(period, custom)
end

local function run(c)
  local arg = (c.args or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if arg == "" then
    return show("week")
  end
  for _, p in ipairs(PERIODS) do
    if arg == p then
      return show(p)
    end
  end
  local custom = parse_range(arg)
  if custom then
    return show("week", custom)
  end
  bone.notify("usage: use today, week, month, year, all or YYYY-MM-DD..YYYY-MM-DD", "error")
end

local opts = {
  desc = "usage dashboard: tokens, models, tools, activity; today|week|month|year|all|DATE..DATE",
  complete = function()
    return {
      { value = "today", desc = "since midnight, by hour" },
      { value = "week", desc = "the last 7 days" },
      { value = "month", desc = "the last 30 days" },
      { value = "year", desc = "the last 365 days, by week" },
      { value = "all", desc = "everything recorded, by month" },
    }
  end,
}
bone.cmd.create("usage", run, opts)
bone.cmd.create("stats", run, opts)

-- The new-chat screen (bone.ui.new_chat, drawn by libraries that have one):
-- a daily activity chart and a few numbers. The function runs on every
-- frame, so it only reads `glance`; the query runs in the background, again
-- after a turn finishes, on a new day or after a minute.
local glance = { requests = {}, next = 0, dirty = true }

local function load_glance()
  glance.pending = true
  bone.request("store/query", {
    sql = "SELECT date(at, 'unixepoch', 'localtime') AS d, sum(input_tokens + output_tokens), count(*) FROM usage GROUP BY d",
  }, function(res)
    glance.pending, glance.next = false, os.time() + 60
    if not (res and res.rows) then
      return
    end
    local daily, requests = {}, {}
    for _, row in ipairs(res.rows) do
      local k = tostring(row[1])
      daily[k], requests[k] = tonumber(row[2]) or 0, tonumber(row[3]) or 0
    end
    glance.daily, glance.requests, glance.day = daily, requests, ymd(os.time())
    -- Kept quiet: numbers as bright as the new-chat screen's second line
    -- (Dim without one), labels a little under Dim.
    define("UsageGlanceValue", { link = bone.hl.get("NewChatHint").fg and "NewChatHint" or "Dim" })
    local dim, sep = hex(fg_of("Dim")), hex(fg_of("WinSeparator"))
    if dim and sep then
      local c = {}
      for j = 1, 3 do
        c[j] = math.floor(dim[j] * 0.7 + sep[j] * 0.3 + 0.5)
      end
      define("UsageGlanceLabel", { fg = string.format("#%02x%02x%02x", c[1], c[2], c[3]) })
    else
      define("UsageGlanceLabel", { link = "Dim" })
    end
    -- Defaults under the colorscheme, from its current colors: the glance's
    -- squares go from the separator (no use) up to Normal, mostly dark.
    setup_colors()
    local lo, hi = hex(fg_of("WinSeparator")), hex(fg_of("Normal"))
    if lo and hi then
      for i, f in ipairs({ 0, 0.15, 0.3, 0.5, 0.8 }) do
        local c = {}
        for j = 1, 3 do
          c[j] = math.floor(lo[j] + (hi[j] - lo[j]) * f + 0.5)
        end
        define("UsageGlance" .. (i - 1), { fg = string.format("#%02x%02x%02x", c[1], c[2], c[3]) })
      end
    else
      for i = 0, 4 do
        define("UsageGlance" .. i, { link = "UsageHeat" .. i })
      end
    end
  end)
end

local function stat(add, label, value, first)
  if not first then
    add("  ·  ", "UsageGlanceLabel")
  end
  add(value, "UsageGlanceValue")
  add(" " .. label, "UsageGlanceLabel")
end

local function new_chat(ctx)
  local now = os.time()
  if not glance.pending and (glance.dirty or now >= glance.next or glance.day ~= ymd(now)) then
    glance.dirty = false
    load_glance()
  end
  local daily = glance.daily
  if not daily or next(daily) == nil then
    return nil
  end
  -- A plain grid, a week a column (2 cells each, no gap after the last).
  local weeks = math.min(20, math.floor((ctx.width + 1) / 2))
  if weeks < 8 then
    return nil
  end
  local start = noon_plus(monday(now), -7 * (weeks - 1))
  local today = ymd(now)
  local keys, max = {}, 0
  for i = 0, weeks * 7 - 1 do
    keys[i] = ymd(noon_plus(start, i))
    max = math.max(max, daily[keys[i]] or 0)
  end
  local out = {}
  for wd = 0, 6 do
    local l, add = builder()
    for wk = 0, weeks - 1 do
      local k = keys[wk * 7 + wd]
      local gap = wk < weeks - 1 and " " or ""
      local v = k <= today and tonumber(daily[k]) or 0
      local level = (v > 0 and max > 0) and math.max(1, math.min(4, math.ceil(math.sqrt(v / max) * 4))) or 0
      add(k > today and " " or "■", "UsageGlance" .. level)
      add(gap, "UsageGlance0")
    end
    out[#out + 1] = l
  end
  -- The last 7 days and the streak, in one quiet line.
  local week, week_requests = 0, 0
  for i = 0, 6 do
    local k = ymd(noon_plus(now, -i))
    week, week_requests = week + (daily[k] or 0), week_requests + (glance.requests[k] or 0)
  end
  local cur = streaks(daily)
  local l, add = builder()
  stat(add, "tokens this week", num(week), true)
  stat(add, "requests", num(week_requests))
  if cur > 0 then
    stat(add, "day streak", tostring(cur))
  end
  out[#out + 1] = {}
  out[#out + 1] = l
  return out
end

-- Older bones have no new-chat screen to add to.
if bone.ui.new_chat then
  bone.ui.new_chat.usage = new_chat
  bone.on("turn/finished", function()
    glance.dirty = true
  end)
  -- Unloading takes the grid off the new-chat screen (if it is still ours).
  bone.plugin.on_shutdown(function()
    if bone.ui.new_chat and bone.ui.new_chat.usage == new_chat then bone.ui.new_chat.usage = nil end
  end)
end
