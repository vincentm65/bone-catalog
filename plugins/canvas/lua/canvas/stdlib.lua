local X = require('canvas.expand')
local E = require('canvas.expr')

local M = {}

local floor, ceil, min, max, abs = math.floor, math.ceil, math.min, math.max, math.abs

local SERIES = {'series1', 'series2', 'series3', 'series4', 'series5', 'series6'}
local WEEKDAYS = {'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'}
local MONTHS = {'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'}
local ICON = {error = '✖', warning = '⚠', success = '✔'}
local FRAMES = {'⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏'}
local FRAME_LIST = "'" .. table.concat(FRAMES, "','") .. "'"
local BG = {accent = '#2f6f9f', success = '#2d6a3e', warning = '#8a6a1e', error = '#8a2f2f', dim = '#3d4351', normal = '#3d4351'}
local MAX = 500
local HEAT_LO, HEAT_HI = {42, 47, 58}, {63, 185, 80}
local FORWARD = {'margin', 'grow', 'shrink', 'width', 'height', 'min_width', 'max_width', 'min_height', 'max_height', 'opacity', 'animate', 'id'}
local TEXTY = {'tone', 'bg', 'bold', 'italic', 'underline', 'strike', 'size', 'text_align', 'truncate', 'border', 'border_color', 'padding', 'hover', 'cursor'}

local function esc(s)
  return (tostring(s == nil and '' or s):gsub('{', '\\{'))
end

local function lit(v)
  if type(v) == 'string' then return esc(v) end
  if type(v) ~= 'table' then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = lit(x) end
  return out
end

local function len(s)
  return select(2, tostring(s):gsub('[^\128-\191]', ''))
end

local function cut(s, n)
  s = tostring(s)
  if len(s) <= n then return s end
  local out, k = {}, 0
  for ch in s:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
    k = k + 1
    if k > n then break end
    out[k] = ch
  end
  return table.concat(out)
end

local function clamp(x, lo, hi)
  if x < lo then return lo end
  if x > hi then return hi end
  return x
end

local function finite(v)
  return type(v) == 'number' and v == v and v ~= math.huge and v ~= -math.huge
end

local function r2(v)
  if not finite(v) then return 0 end
  return floor(v * 100 + 0.5) / 100
end

local function tbl(v)
  return type(v) == 'table' and v or {}
end

local function take(v, from, to)
  local out = {}
  for i = from, min(to, #v) do out[#out + 1] = v[i] end
  return out
end

local function as_list(v)
  if type(v) ~= 'table' then return {} end
  if v[1] ~= nil or next(v) == nil then return v end
  return {v}
end

local function kids(list)
  if type(list) ~= 'table' or #list == 0 then return {{space = 0}} end
  return list
end

local function num(v)
  if type(v) ~= 'number' then return v == nil and '' or tostring(v) end
  if not finite(v) then return '—' end
  local a = abs(v)
  local s
  if a >= 1e9 then s = ('%.1fB'):format(v / 1e9)
  elseif a >= 1e6 then s = ('%.1fM'):format(v / 1e6)
  elseif a >= 1e4 then s = ('%.1fk'):format(v / 1e3)
  elseif v == floor(v) then s = ('%d'):format(v)
  else s = ('%.2f'):format(v):gsub('0+$', ''):gsub('%.$', '') end
  return (s:gsub('%.0([kMB])$', '%1'))
end

local function fmtv(v, unit)
  return num(v) .. (unit or '')
end

local function plain(v)
  if v == nil then return '' end
  if type(v) == 'number' then
    if not finite(v) then return '—' end
    if v == floor(v) and abs(v) < 1e15 then return ('%d'):format(v) end
    return ('%.4g'):format(v)
  end
  if type(v) == 'table' then return '' end
  return tostring(v)
end

local function ser(v)
  if type(v) ~= 'table' then return type(v) .. ':' .. tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = {}
  for i, k in ipairs(keys) do out[i] = tostring(k) .. '=' .. ser(v[k]) end
  return '{' .. table.concat(out, ',') .. '}'
end

local function acts(...)
  local out = {}
  for i = 1, select('#', ...) do
    local a = select(i, ...)
    if type(a) == 'table' then
      if a[1] ~= nil then
        for _, s in ipairs(a) do out[#out + 1] = s end
      elseif next(a) ~= nil then
        out[#out + 1] = a
      end
    end
  end
  if #out == 0 then return nil end
  return out
end

local function ymd(s)
  if type(s) ~= 'string' then return nil end
  local y, m, d = s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)')
  if not y then return nil end
  return tonumber(y), tonumber(m), tonumber(d)
end

local function bind_of(p)
  return p.bind or p.key
end

local function items_of(p, ctx, field)
  local v = p.bind ~= nil and ctx.rt:get(p.bind) or nil
  if v == nil then v = p[field] end
  return take(tbl(v), 1, MAX)
end

local function uid(ctx)
  return (tostring(ctx.key):gsub('[^%w]', '_'))
end

local function ui(ctx, name)
  return '_ui.' .. uid(ctx) .. '.' .. name
end

local function avail(p, ctx)
  return floor(tonumber(p.width) or tonumber(p.share) or ctx.width or 80)
end

local function pick(p, list, out)
  out = out or {}
  for _, f in ipairs(list) do
    if p[f] ~= nil then out[f] = p[f] end
  end
  return out
end

local function value_text(it, ctx)
  local v = it.value
  if it.bind ~= nil then v = ctx.rt:get(it.bind) end
  return esc(it.prefix) .. (type(v) == 'number' and num(v) or esc(v)) .. esc(it.unit)
end

local function delta(d, good)
  if d == nil or d == '' then return nil end
  local n = tonumber(d) or tonumber(tostring(d):match('^[%+%-]?[%d%.]+'))
  local s = esc(type(d) == 'number' and num(abs(d)) or (tostring(d):gsub('^[%+%-]', '')))
  if not n or n == 0 then return s, 'dim' end
  local up = n > 0
  local fine = (good == 'down') ~= up
  return (up and '▲ ' or '▼ ') .. s, fine and 'success' or 'error'
end

local function tone_of(ctx, t)
  if type(t) == 'string' and t:find('{', 1, true) then
    local ok, v = pcall(E.template, t, ctx.scope)
    if ok and type(v) == 'string' then return v end
    return nil
  end
  return t
end

local function badge_bg(tone)
  if type(tone) == 'string' and tone:sub(1, 1) == '#' then return tone end
  return BG[tone] or BG.dim
end

local function R(x, y, w, h, fill, extra)
  local s = {rect = true, x = r2(x), y = r2(y), w = r2(w), h = r2(h), fill = fill}
  if extra then
    for k, v in pairs(extra) do s[k] = v end
  end
  return s
end

local function L(x1, y1, x2, y2, color, width)
  return {line = true, x1 = r2(x1), y1 = r2(y1), x2 = r2(x2), y2 = r2(y2), color = color, width = width}
end

local function Tx(s, x, y, color, align)
  return {text = esc(s), x = r2(x), y = floor(y), color = color, align = align}
end

local function Poly(pts, color, fill, closed)
  return {poly = pts, color = color, fill = fill, closed = closed}
end

local function arc_pts(cx, cy, rx, ry, a0, a1, steps)
  local pts = {}
  for k = 0, steps do
    local a = math.rad(a0 + (a1 - a0) * k / steps)
    pts[#pts + 1] = {r2(cx + math.sin(a) * rx), r2(cy - math.cos(a) * ry)}
  end
  return pts
end

local function ring(cx, cy, rx, ry, hole, a0, a1)
  local steps = max(2, ceil(abs(a1 - a0) / 6))
  local pts = arc_pts(cx, cy, rx, ry, a0, a1, steps)
  for _, q in ipairs(arc_pts(cx, cy, rx * hole, ry * hole, a1, a0, steps)) do pts[#pts + 1] = q end
  return pts
end

local function nice(lo, hi, want)
  if hi < lo then lo, hi = hi, lo end
  if hi == lo then hi = lo + (lo == 0 and 1 or abs(lo) * 0.5) end
  local raw = (hi - lo) / max(1, want)
  local mag = 10 ^ floor(math.log(raw) / math.log(10))
  local norm = raw / mag
  local step = mag * (norm <= 1 and 1 or norm <= 2 and 2 or norm <= 5 and 5 or 10)
  local a, b = floor(lo / step + 1e-9) * step, ceil(hi / step - 1e-9) * step
  local ticks, v = {}, a
  while v <= b + step * 1e-6 and #ticks < 60 do
    ticks[#ticks + 1] = tonumber(('%.10g'):format(v))
    v = v + step
  end
  return tonumber(('%.10g'):format(a)), tonumber(('%.10g'):format(b)), ticks
end

local function decimals(step)
  local s = ('%.6f'):format(step):gsub('0+$', '')
  local frac = s:match('%.(%d*)$') or ''
  return #frac
end

local function when_ok(p, ctx)
  local w = p.when
  if w == nil then return true end
  if type(w) == 'string' then
    local neg = w:sub(1, 1) == '!'
    local v = ctx.rt:get(neg and w:sub(2) or w)
    local t = v ~= nil and v ~= false and v ~= 0 and v ~= ''
    if neg then return not t end
    return t
  end
  if type(w) == 'table' then
    for k, want in pairs(w) do
      if tostring(ctx.rt:get(k)) ~= tostring(want) then return false end
    end
  end
  return true
end

local function reg(name, def)
  local render = def.render
  local own = def.own or {}
  def.render = function(p, ctx)
    if not when_ok(p, ctx) then return {space = 0} end
    local node = render(p, ctx)
    if type(node) == 'table' then
      for _, f in ipairs(FORWARD) do
        if p[f] ~= nil and node[f] == nil and not own[f] then node[f] = p[f] end
      end
      if p.tooltip ~= nil and node.tooltip == nil then node.tooltip = esc(p.tooltip) end
    end
    return node
  end
  X.components[name] = def
  M[name] = def
end

local function legend(items, tone_fn)
  local sp, keys = {}, {}
  for i, it in ipairs(items) do
    local name = tostring(it.name or it.label or '')
    sp[#sp + 1] = {text = '● ', tone = tone_fn(it, i)}
    sp[#sp + 1] = {text = esc(name) .. '   ', tone = 'dim'}
    keys[i] = {name = name, color = tone_fn(it, i)}
  end
  if #sp == 0 then return nil end
  return {spans = sp, native = {is = 'legend', items = keys}}
end

reg('text', {main = 'text', props = {text = ''}, render = function(p)
  local n = pick(p, TEXTY)
  n.text = esc(p.text)
  return n
end})

reg('heading', {main = 'text', props = {text = ''}, render = function(p)
  local n = pick(p, TEXTY)
  n.text, n.bold, n.size = esc(p.text), true, n.size or 'lead'
  return n
end})

reg('markdown', {main = 'text', props = {text = ''}, render = function(p)
  return {markdown = esc(p.text ~= '' and p.text or p.markdown)}
end})

reg('code', {main = 'text', props = {text = ''}, render = function(p)
  return {code = esc(p.text ~= '' and p.text or p.code), lang = p.lang}
end})

reg('image', {main = 'path', props = {path = '', alt = ''}, render = function(p)
  return {image = esc(p.path ~= '' and p.path or p.src), alt = esc(p.alt)}
end})

reg('divider', {props = {}, render = function(p, ctx)
  return {text = string.rep('─', clamp(avail(p, ctx), 1, 200)), tone = 'dim', truncate = true, wrap = false,
    native = {is = 'divider'}}
end})

reg('badge', {main = 'text', props = {text = '', tone = 'accent'}, render = function(p)
  return {text = ' ' .. esc(p.text) .. ' ', tone = '#e6e6e6', bg = badge_bg(p.tone), bold = true,
    native = {is = 'badge', tone = p.tone}}
end})

reg('kbd', {main = 'keys', props = {keys = ''}, render = function(p)
  return {text = ' ' .. esc(p.keys) .. ' ', tone = '#e6e6e6', bg = BG.dim, native = {is = 'kbd'}}
end})

reg('tags', {main = 'items', props = {items = {}}, render = function(p, ctx)
  local out = {}
  for _, it in ipairs(items_of(p, ctx, 'items')) do
    local text, tone = it, nil
    if type(it) == 'table' then text, tone = it.text or it.label, it.tone end
    out[#out + 1] = {text = ' ' .. esc(text) .. ' ', tone = '#e6e6e6', bg = badge_bg(tone), native = {is = 'badge', tone = tone}}
  end
  return {row = kids(out), gap = 1, wrap = true, native = {is = 'tags'}}
end})

reg('card', {main = 'title', props = {title = ''}, render = function(p, ctx)
  return {col = kids(ctx.children), border = 'round', border_color = p.tone,
    title = p.title ~= '' and esc(p.title) or nil, padding = {0, 1}, gap = 1, native = {is = 'card'}}
end})

reg('row', {props = {gap = 1}, render = function(p, ctx)
  local gap = tonumber(p.gap) or 1
  local list = kids(ctx.children)
  return {row = list, min_item_width = p.min_item_width, gap = gap, wrap = p.wrap, align = p.align, justify = p.justify}
end})

reg('column', {props = {gap = 0}, render = function(p, ctx)
  return {col = kids(ctx.children), gap = tonumber(p.gap) or 0, align = p.align}
end})

reg('link', {main = 'label', props = {label = ''}, render = function(p)
  local on = p.on_click or p.action
  if on == nil and p.href then on = {{open = esc(p.href)}} end
  return {spans = {{text = esc(p.label), tone = 'accent', underline = true}}, cursor = 'pointer', on_click = on}
end})

local function has_send(list)
  for _, s in ipairs(acts(list) or {}) do
    if type(s) == 'table' and s.send ~= nil then return true end
  end
  return false
end

reg('button', {main = 'label', own = {on_click = true}, props = {label = 'OK', primary = false, disabled = false, tone = 'normal'}, render = function(p)
  local tone = p.disabled and 'dim' or (p.primary and 'accent' or p.tone)
  local on = p.on_click
  if on == nil and p.action ~= nil then
    on = p.action
    if has_send(on) then on = acts({validate = true}, on) end
  end
  return {text = esc(p.label), tone = tone, bold = p.primary or nil, border = 'round', border_color = tone,
    padding = {0, 1}, cursor = 'pointer', hover = {border_color = 'accent'},
    on_click = (not p.disabled) and on or nil,
    native = {is = 'button', primary = p.primary == true, disabled = p.disabled == true, tone = p.tone}}
end})

reg('alert', {main = 'text', props = {text = '', tone = 'warning'}, render = function(p)
  local t = p.tone
  return {spans = {{text = (ICON[t] or 'ⓘ') .. ' ', tone = t, bold = true}, {text = esc(p.text), tone = t}},
    border = 'round', border_color = t, padding = {0, 1}, native = {is = 'alert', tone = t}}
end})

reg('empty', {main = 'text', props = {text = 'Nothing here yet'}, render = function(p)
  return {col = {{text = '∅', tone = 'dim', text_align = 'center'}, {text = esc(p.text), tone = 'dim', text_align = 'center'}},
    align = 'center', padding = 1}
end})

reg('spinner', {main = 'label', props = {label = ''}, render = function(p)
  return {spans = {{text = '{= [' .. FRAME_LIST .. '][floor(now / 100) % 10 + 1]}', tone = 'accent'}, {text = ' ' .. esc(p.label)}},
    native = {is = 'spinner', label = tostring(p.label or '')}}
end})

reg('list', {main = 'items', props = {items = {}, ordered = false}, render = function(p, ctx)
  local out = {}
  for i, it in ipairs(items_of(p, ctx, 'items')) do
    local text, tone = it, nil
    if type(it) == 'table' then text, tone = it.text or it.label, it.tone end
    out[#out + 1] = {row = {{text = p.ordered and (i .. '.') or '•', tone = 'dim', width = p.ordered and 4 or 2},
      {text = esc(text), tone = tone, grow = 1}}}
  end
  return {col = kids(out)}
end})

reg('kv', {main = 'items', props = {items = {}}, render = function(p, ctx)
  local rows, lw = {}, 0
  for _, it in ipairs(items_of(p, ctx, 'items')) do
    if type(it) == 'table' then
      local label = it.label or it.key or ''
      rows[#rows + 1] = {label = esc(label), value = value_text(it, ctx), tone = it.tone}
      lw = max(lw, len(label))
    end
  end
  local out = {}
  for _, r in ipairs(rows) do
    out[#out + 1] = {row = {{text = r.label, tone = 'dim', width = lw + 2}, {text = r.value, tone = r.tone, grow = 1}}}
  end
  return {col = kids(out), native = {is = 'kv'}}
end})

reg('sparkline', {main = 'values', props = {values = {}, tone = 'accent', width = 12, height = 1}, own = {width = true, height = true},
  render = function(p, ctx)
    local w, h = floor(tonumber(p.width) or 12), floor(tonumber(p.height) or 1)
    local vals, lo, hi = {}, math.huge, -math.huge
    for _, x in ipairs(items_of(p, ctx, 'values')) do
      x = tonumber(x)
      if x then
        vals[#vals + 1] = x
        lo, hi = min(lo, x), max(hi, x)
      end
    end
    if #vals < 2 then return {space = w} end
    if hi <= lo then hi = lo + 1 end
    local pts = {}
    for i, x in ipairs(vals) do
      pts[i] = {r2(0.5 + (i - 1) / (#vals - 1) * (w - 1)), r2(0.12 + (1 - (x - lo) / (hi - lo)) * (h - 0.24))}
    end
    return {draw = {Poly(pts, p.tone)}, width = w, height = h, native = {is = 'plot', kind = 'spark'}}
  end})

reg('stat', {main = 'label', props = {label = '', value = '', good = 'up'}, render = function(p, ctx)
  local d, dg = delta(p.delta, p.good)
  local tr = tbl(p.trend)
  local out = {
    {text = esc(p.label), tone = 'dim', size = 'small', truncate = true},
    {text = value_text(p, ctx), tone = p.tone or 'accent', bold = true, size = 'title', truncate = true,
      native = {is = 'value', tone = p.tone}},
  }
  local foot, trend = {}, {}
  if d then foot[#foot + 1] = {text = d, tone = dg, size = 'small'} end
  if #tr > 1 then
    local room = avail(p, ctx) - 4
    local w = room - (d and len(d) + 1 or 0)
    foot[#foot + 1] = {use = 'sparkline', values = tr, tone = p.tone or 'accent', width = clamp(w < 5 and room or w, 1, 24)}
    for _, x in ipairs(tr) do trend[#trend + 1] = tonumber(x) end
  end
  if #foot > 0 then out[#out + 1] = {row = foot, gap = 1, wrap = true, align = 'center'} end
  return {col = out, border = 'round', border_color = 'dim', padding = {0, 1}, min_width = min(14, avail(p, ctx)), grow = 1,
    native = {is = 'tile', foot = #foot > 0 or nil, delta = d, delta_tone = dg, trend = #trend > 1 and trend or nil,
      tone = p.tone or 'accent'}}
end})

reg('stats', {main = 'items', props = {items = {}, good = 'up'}, render = function(p, ctx)
  local out = {}
  for _, it in ipairs(items_of(p, ctx, 'items')) do
    if type(it) == 'table' then
      local t = {use = 'stat'}
      for k, v in pairs(it) do t[k] = v end
      t.good = t.good or p.good
      out[#out + 1] = t
    end
  end
  return {row = kids(out), min_item_width = p.min_item_width or 14, gap = 1, native = {is = 'tiles'}}
end})

reg('timeline', {main = 'items', props = {items = {}}, render = function(p, ctx)
  local items, tw = {}, 0
  for _, it in ipairs(items_of(p, ctx, 'items')) do
    if type(it) == 'table' then
      items[#items + 1] = it
      tw = max(tw, len(it.time or ''))
    end
  end
  local out = {}
  for _, it in ipairs(items) do
    local body = {{spans = {{text = '● ', tone = it.tone or 'accent'},
      {text = esc(it.title or it.label or ''), tone = it.tone or 'normal', bold = true}}}}
    if it.text then body[#body + 1] = {text = esc(it.text), tone = 'dim'} end
    out[#out + 1] = {row = {{text = esc(it.time or ''), tone = 'dim', width = tw + 2, size = 'small'},
      {col = body, grow = 1}}, gap = 1}
  end
  return {col = kids(out), gap = 1}
end})

reg('steps', {main = 'steps', props = {steps = {}, current = 1}, render = function(p, ctx)
  local v = p.current
  if bind_of(p) then v = ctx.rt:get(bind_of(p)) end
  local cur = tonumber(v) or 1
  local list = tbl(p.steps)
  local out = {}
  for i, s in ipairs(list) do
    local done = i <= cur
    out[#out + 1] = {text = (done and '● ' or '○ ') .. esc(s), tone = i == cur and 'accent' or (done and 'normal' or 'dim'),
      bold = i == cur or nil}
    if i < #list then out[#out + 1] = {text = ' ── ', tone = 'dim'} end
  end
  return {row = kids(out), wrap = true}
end})

reg('progress', {main = 'value', props = {value = 0, label = '', tone = 'accent'}, own = {width = true}, render = function(p, ctx)
  local v = p.value
  if p.bind ~= nil then v = ctx.rt:get(p.bind) end
  v = tonumber(v) or 0
  local top = tonumber(p.max) or (v > 1 and 100 or 1)
  local frac = clamp(v / (top ~= 0 and top or 1), 0, 1)
  local label = tostring(p.label or '')
  local bw = clamp(avail(p, ctx) - len(label) - 10, 8, 40)
  local out = {}
  if label ~= '' then out[#out + 1] = {text = esc(label), tone = 'dim', size = 'small'} end
  local shapes = {L(0, 0.5, bw, 0.5, 'dim')}
  if frac > 0 then shapes[2] = R(0, 0, frac * bw, 1, p.tone) end
  out[#out + 1] = {draw = shapes, width = bw, height = 1, native = {is = 'bar', frac = frac, tone = p.tone}}
  out[#out + 1] = {text = ('%3d%%'):format(floor(frac * 100 + 0.5)), tone = 'dim', size = 'small'}
  return {row = out, gap = 1, align = 'center'}
end})

reg('gauge', {main = 'value', props = {value = 0, label = '', tone = 'accent'}, own = {width = true, height = true}, render = function(p, ctx)
  local v = p.value
  if p.bind ~= nil then v = ctx.rt:get(p.bind) end
  v = tonumber(v) or 0
  local lo, hi = tonumber(p.min) or 0, tonumber(p.max) or 100
  if hi == lo then hi = lo + 1 end
  local frac = clamp((v - lo) / (hi - lo), 0, 1)
  local ry = 3
  local rx = ry * 2.25
  local cx, cy = rx + 1, ry + 0.5
  local shapes = {Poly(ring(cx, cy, rx, ry, 0.68, -90, 90), 'dim', 'dim', true)}
  if frac > 0 then shapes[2] = Poly(ring(cx, cy, rx, ry, 0.68, -90, -90 + 180 * frac), p.tone, p.tone, true) end
  shapes[#shapes + 1] = Tx(tostring(p.prefix or '') .. num(v) .. tostring(p.unit or ''), cx, ry - 1, 'normal', 'center')
  local w = ceil(2 * rx) + 2
  local out = {{draw = shapes, width = w, height = ry + 1, native = {is = 'gauge', frac = frac, tone = p.tone,
    text = tostring(p.prefix or '') .. num(v) .. tostring(p.unit or ''), lo = num(lo), hi = num(hi)}}}
  if p.label ~= nil and p.label ~= '' then out[2] = {text = esc(p.label), tone = 'dim', text_align = 'center', width = w} end
  return {col = out, align = 'center'}
end})

local function bar_geometry(p, ctx)
  return clamp(avail(p, ctx), 10, 200)
end

local function chart_height(p)
  return clamp(floor(tonumber(p.height) or 8), 3, 30)
end

local function numbers(list)
  local out = {}
  for i, v in ipairs(tbl(list)) do out[i] = tonumber(v) or 0 end
  return out
end

local function point_list(list)
  local pts = {}
  for _, q in ipairs(take(tbl(list), 1, MAX)) do
    if type(q) == 'table' then
      local x, y = tonumber(q[1] or q.x), tonumber(q[2] or q.y)
      if x and y then pts[#pts + 1] = {x, y} end
    end
  end
  return pts
end

local function chart_data(p, ctx, kind)
  local src = {labels = p.labels, series = p.series, items = p.items, values = p.values}
  local raw = p.bind ~= nil and ctx.rt:get(p.bind) or nil
  if type(raw) == 'table' then
    local first = raw[1]
    if type(first) == 'number' or (type(first) == 'table' and first.value == nil and kind == 'scatter') then
      src.values = raw
    elseif type(first) == 'table' and first.value ~= nil then
      src.items = raw
    elseif first == nil then
      for _, f in ipairs({'labels', 'series', 'items', 'values'}) do
        if raw[f] ~= nil then src[f] = raw[f] end
      end
    end
  end
  local labels, series = {}, {}
  if src.items ~= nil then
    local vals, tones = {}, {}
    for i, it in ipairs(take(tbl(src.items), 1, MAX)) do
      it = type(it) == 'table' and it or {label = tostring(it), value = it}
      labels[i], vals[i], tones[i] = tostring(it.label or it.name or i), tonumber(it.value) or 0, it.tone
    end
    series[1] = {name = '', values = vals, tones = tones}
  elseif src.series ~= nil then
    for i, s in ipairs(take(tbl(src.series), 1, 12)) do
      s = type(s) == 'table' and s or {values = {s}}
      local entry = {name = tostring(s.name or ('series ' .. i)), tone = s.tone or s.color}
      if kind == 'scatter' then
        entry.pts, entry.values = point_list(s.values), {}
      else
        entry.values = numbers(take(tbl(s.values), 1, MAX))
      end
      series[i] = entry
    end
    for i, l in ipairs(tbl(src.labels)) do labels[i] = tostring(l) end
  elseif src.values ~= nil then
    if kind == 'scatter' then
      series[1] = {name = '', values = {}, pts = point_list(src.values)}
    else
      series[1] = {name = '', values = numbers(take(tbl(src.values), 1, MAX))}
      for i, l in ipairs(tbl(src.labels)) do labels[i] = tostring(l) end
    end
  end
  if #series == 0 then series[1] = {name = '', values = {}, pts = {}} end
  local n = 0
  for _, s in ipairs(series) do n = max(n, #s.values) end
  n = max(n, #labels)
  for i = #labels + 1, n do labels[i] = tostring(i) end
  return {labels = labels, series = series}
end

local function series_color(s, i)
  return s.tone or SERIES[(i - 1) % 6 + 1]
end

local function select_step(ctx, text)
  return {set = {[ui(ctx, 'sel')] = esc(text)}}
end

local function readout(ctx)
  local v = ctx.rt:get(ui(ctx, 'sel'))
  if v == nil or v == '' then return nil end
  return {text = esc(v), tone = 'accent', size = 'small'}
end

local function x_labels(shapes, labels, n, x0, gw, row)
  local mx = 1
  for _, l in ipairs(labels) do mx = max(mx, len(l)) end
  local every = max(1, ceil((mx + 1) / gw))
  local room = max(1, floor(gw * every) - 1)
  for i = 1, n do
    if (i - 1) % every == 0 then
      shapes[#shapes + 1] = Tx(cut(labels[i], room), x0 + (i - 0.5) * gw, row, 'dim', 'center')
    end
  end
end

local function cartesian(kind, p, ctx, d)
  local W, ph = bar_geometry(p, ctx), chart_height(p)
  local series, labels, unit = d.series, d.labels, p.unit
  local n = #labels
  local stacked = p.stacked == true and (kind == 'column' or kind == 'area')
  local lo, hi = math.huge, -math.huge
  local xlo, xhi = math.huge, -math.huge
  if kind == 'scatter' then
    for _, s in ipairs(series) do
      for _, q in ipairs(s.pts or {}) do
        xlo, xhi = min(xlo, q[1]), max(xhi, q[1])
        lo, hi = min(lo, q[2]), max(hi, q[2])
      end
    end
  else
    for i = 1, n do
      local pos, neg = 0, 0
      for _, s in ipairs(series) do
        local v = s.values[i] or 0
        if stacked then
          if v >= 0 then pos = pos + v else neg = neg + v end
        else
          lo, hi = min(lo, v), max(hi, v)
        end
      end
      if stacked then lo, hi = min(lo, neg), max(hi, pos) end
    end
  end
  if lo > hi then lo, hi = 0, 1 end
  if kind == 'column' or kind == 'area' then lo, hi = min(lo, 0), max(hi, 0) end
  local tmin, tmax = tonumber(p.min), tonumber(p.max)
  if tmin then lo = tmin end
  if tmax then hi = tmax end
  local ylo, yhi, ticks = nice(lo, hi, max(2, floor(ph / 2)))
  if tmin then ylo = tmin end
  if tmax then yhi = tmax end
  local span = yhi - ylo
  if span <= 0 then span = 1 end
  local function Yr(v) return ph - clamp((v - ylo) / span, 0, 1) * ph end
  local function Yd(v) return 0.25 + (1 - clamp((v - ylo) / span, 0, 1)) * (ph - 0.5) end
  local ylabels, lw = {}, 1
  local shown = {}
  for _, t in ipairs(ticks) do
    if t >= ylo - span * 1e-6 and t <= yhi + span * 1e-6 then
      shown[#shown + 1] = t
      ylabels[#shown] = num(t)
      lw = max(lw, len(ylabels[#shown]))
    end
  end
  local x0 = lw + 1
  local pw = max(4, W - x0)
  local gw = pw / max(n, 1)
  local shapes = {}
  for i, t in ipairs(shown) do
    local y = Yd(t)
    if t > ylo + span * 1e-6 then shapes[#shapes + 1] = L(x0, y, W, y, 'dim') end
    shapes[#shapes + 1] = Tx(ylabels[i], lw, clamp(floor(y), 0, ph - 1), 'dim', 'right')
  end
  shapes[#shapes + 1] = L(lw + 0.5, 0, lw + 0.5, ph - 0.25, 'dim')
  shapes[#shapes + 1] = L(lw + 0.5, Yd(ylo), W, Yd(ylo), 'dim')
  if ylo < 0 and yhi > 0 then shapes[#shapes + 1] = L(x0, Yd(0), W, Yd(0), 'normal') end
  local function tip(i, s, v)
    local name = s.name ~= '' and (s.name .. ': ') or ''
    return tostring(labels[i] or '') .. ' · ' .. name .. fmtv(v, unit)
  end
  local function hit(text)
    return {tooltip = esc(text), on_click = {select_step(ctx, text)}}
  end
  local hits, tips = {}, {}
  for i = 1, n do
    local parts = {}
    for _, s in ipairs(series) do
      if s.values[i] ~= nil then parts[#parts + 1] = (s.name ~= '' and (s.name .. ': ') or '') .. fmtv(s.values[i], unit) end
    end
    tips[i] = tostring(labels[i] or '') .. '   ' .. table.concat(parts, ' · ')
  end
  local function mark(i)
    hits[i] = hits[i] or #shapes
  end
  if kind == 'column' then
    local k = stacked and 1 or max(1, #series)
    local bw = max(0.6, gw * 0.74 / k)
    local off = (gw - bw * k) / 2
    local base = clamp(0, ylo, yhi)
    for i = 1, n do
      local pos, neg = 0, 0
      for si, s in ipairs(series) do
        local v = s.values[i] or 0
        local a, b = base, v
        if stacked then
          if v >= 0 then a, b, pos = pos, pos + v, pos + v else a, b, neg = neg, neg + v, neg + v end
        end
        if v ~= 0 then
          local y1, y2 = Yr(max(a, b)), Yr(min(a, b))
          local c = series_color(s, si)
          if s.tones and s.tones[i] then c = s.tones[i] end
          local x = x0 + (i - 1) * gw + off + (stacked and 0 or (si - 1) * bw)
          shapes[#shapes + 1] = R(x, y1, bw, max(0.2, y2 - y1), c, hit(tip(i, s, v)))
          mark(i)
        end
      end
    end
    x_labels(shapes, labels, n, x0, gw, ph)
  elseif kind == 'line' then
    for si, s in ipairs(series) do
      local c = series_color(s, si)
      local pts = {}
      for i = 1, n do
        if s.values[i] ~= nil then pts[#pts + 1] = {r2(x0 + (i - 0.5) * gw), r2(Yd(s.values[i]))} end
      end
      if #pts >= 2 then shapes[#shapes + 1] = Poly(pts, c, nil, false) end
      if n <= 60 then
        for i = 1, n do
          local v = s.values[i]
          if v ~= nil then
            local h = hit(tip(i, s, v))
            h.circle, h.x, h.y, h.r, h.fill = true, r2(x0 + (i - 0.5) * gw), r2(Yd(v)), 0.35, c
            shapes[#shapes + 1] = h
            mark(i)
          end
        end
      end
    end
    x_labels(shapes, labels, n, x0, gw, ph)
  elseif kind == 'area' then
    local pos, neg = {}, {}
    for si, s in ipairs(series) do
      local c = series_color(s, si)
      local lower, top, pts = {}, {}, {}
      for i = 1, n do
        local v = s.values[i] or 0
        local totals = v >= 0 and pos or neg
        lower[i] = totals[i] or 0
        top[i] = lower[i] + v
        if stacked then totals[i] = top[i] end
        pts[#pts + 1] = {r2(x0 + (i - 0.5) * gw), r2(Yd(top[i]))}
      end
      if n >= 2 then
        for i = n, 1, -1 do
          pts[#pts + 1] = {r2(x0 + (i - 0.5) * gw), r2(Yd(lower[i]))}
        end
        shapes[#shapes + 1] = Poly(pts, c, c, true)
      end
      if n <= 60 then
        for i = 1, n do
          local h = hit(tip(i, s, s.values[i] or 0))
          h.circle, h.x, h.y, h.r, h.fill = true, r2(x0 + (i - 0.5) * gw), r2(Yd(top[i])), 0.3, c
          shapes[#shapes + 1] = h
          mark(i)
        end
      end
    end
    x_labels(shapes, labels, n, x0, gw, ph)
  else
    if xlo > xhi then xlo, xhi = 0, 1 end
    local nxlo, nxhi, xt = nice(xlo, xhi, max(2, floor(pw / 10)))
    local xs = max(nxhi - nxlo, 1e-9)
    for _, t in ipairs(xt) do
      shapes[#shapes + 1] = Tx(num(t), x0 + (t - nxlo) / xs * (pw - 1) + 0.5, ph, 'dim', 'center')
    end
    for si, s in ipairs(series) do
      local c = series_color(s, si)
      for _, q in ipairs(s.pts or {}) do
        local text = (s.name ~= '' and (s.name .. ': ') or '') .. num(q[1]) .. ', ' .. fmtv(q[2], unit)
        local h = hit(text)
        h.circle, h.x, h.y, h.r, h.fill = true, r2(x0 + (q[1] - nxlo) / xs * (pw - 1) + 0.5), r2(Yd(q[2])), 0.35, c
        shapes[#shapes + 1] = h
      end
    end
  end
  local chart
  if kind ~= 'scatter' then
    local hs = {}
    for si, s in ipairs(series) do hs[si] = {values = s.values, color = series_color(s, si), tones = s.tones} end
    chart = {labels = labels, series = hs, lo = ylo, hi = yhi, ticks = shown, ylabels = ylabels, stacked = stacked,
      height = ph, tips = tips, hits = hits}
  end
  return {{draw = shapes, width = W, height = ph + 1, native = {is = 'plot', kind = kind, stretch = true, chart = chart}}}, series
end

local function hbars(p, ctx, d)
  local W = bar_geometry(p, ctx)
  local series, labels, unit = d.series, d.labels, p.unit
  local stacked = p.stacked == true and #series > 1
  local rows = {}
  for i, l in ipairs(labels) do
    if stacked then
      local segs, pos, neg = {}, 0, 0
      for si, s in ipairs(series) do
        local v = s.values[i] or 0
        local a
        if v >= 0 then a, pos = pos, pos + v else a, neg = neg, neg + v end
        segs[#segs + 1] = {a = a, b = a + v, v = v, c = series_color(s, si), s = s}
      end
      rows[#rows + 1] = {label = l, segs = segs, total = pos + neg, i = i}
    else
      for si, s in ipairs(series) do
        local v = s.values[i] or 0
        local c = series_color(s, si)
        if s.tones and s.tones[i] then c = s.tones[i] elseif #series == 1 then c = SERIES[(i - 1) % 6 + 1] end
        rows[#rows + 1] = {label = si == 1 and l or '', segs = {{a = 0, b = v, v = v, c = c, s = s}}, total = v, i = i,
          gap = si == #series and #series > 1}
      end
    end
  end
  local lo, hi = 0, 0
  for _, r in ipairs(rows) do
    for _, g in ipairs(r.segs) do lo, hi = min(lo, g.a, g.b), max(hi, g.a, g.b) end
  end
  if tonumber(p.min) then lo = tonumber(p.min) end
  if tonumber(p.max) then hi = tonumber(p.max) end
  local span = hi - lo
  if span <= 0 then span = 1 end
  local lw, vw = 1, 1
  for _, r in ipairs(rows) do
    lw = max(lw, len(r.label))
    vw = max(vw, len(fmtv(r.total, unit)))
  end
  lw = clamp(lw, 1, max(1, min(18, W - vw - 7)))
  local bx0 = lw + 1
  local bw = max(1, W - bx0 - vw - 2)
  local zx = bx0 + (0 - lo) / span * bw
  local shapes, y = {}, 0
  for _, r in ipairs(rows) do
    if r.label ~= '' then shapes[#shapes + 1] = Tx(cut(r.label, lw), 0, y, 'dim') end
    for _, g in ipairs(r.segs) do
      local xa, xb = bx0 + (g.a - lo) / span * bw, bx0 + (g.b - lo) / span * bw
      if g.v ~= 0 then
        local name = g.s.name ~= '' and (g.s.name .. ': ') or ''
        local text = tostring(labels[r.i] or '') .. ' · ' .. name .. fmtv(g.v, unit)
        shapes[#shapes + 1] = R(min(xa, xb), y, max(abs(xb - xa), 0.6), 1, g.c, {tooltip = esc(text), on_click = {select_step(ctx, text)}})
      end
    end
    shapes[#shapes + 1] = Tx(fmtv(r.total, unit), W, y, 'normal', 'right')
    y = y + 1 + (r.gap and 1 or 0)
  end
  if lo < 0 then shapes[#shapes + 1] = L(zx, 0, zx, max(y, 1), 'dim') end
  return {{draw = shapes, width = W, height = max(y, 1), native = {is = 'plot', kind = 'bar', stretch = true}}}, series
end

local function pie(p, ctx, d)
  local W = bar_geometry(p, ctx)
  local s = d.series[1]
  local items, total = {}, 0
  for i, l in ipairs(d.labels) do
    local v = max(0, s.values[i] or 0)
    items[#items + 1] = {label = l, v = v, c = (s.tones and s.tones[i]) or SERIES[(i - 1) % 6 + 1]}
    total = total + v
  end
  if total <= 0 then return {{text = 'no data', tone = 'dim'}}, nil end
  local ry = min(clamp(floor(chart_height(p) / 2), 3, 7), floor((W - 1) / 4.5))
  local rx = ry * 2.25
  local cx, cy = rx + 0.5, ry + 0.5
  local shapes, a = {}, 0
  local function tip(it)
    return it.label .. ' · ' .. fmtv(it.v, p.unit) .. ' (' .. floor(it.v / total * 100 + 0.5) .. '%)'
  end
  for _, it in ipairs(items) do
    local sweep = min(it.v / total * 360, 359.99)
    if sweep > 0.01 then
      local sh = Poly(ring(cx, cy, rx, ry, 0.55, a, a + sweep), it.c, it.c, true)
      sh.tooltip, sh.on_click = esc(tip(it)), {select_step(ctx, tip(it))}
      shapes[#shapes + 1] = sh
      a = a + sweep
    end
  end
  shapes[#shapes + 1] = Tx(fmtv(total, p.unit), cx, ry, 'normal', 'center')
  local pw = ceil(2 * rx) + 1
  local vw, lw = 1, 1
  for _, it in ipairs(items) do
    vw = max(vw, len(fmtv(it.v, p.unit)))
    lw = max(lw, len(it.label))
  end
  lw = clamp(lw, 1, max(1, min(18, W - vw - 8)))
  local legend_rows = {}
  for _, it in ipairs(items) do
    legend_rows[#legend_rows + 1] = {row = {
      {text = '●', tone = it.c},
      {text = esc(cut(it.label, lw)), width = lw},
      {text = esc(fmtv(it.v, p.unit)), tone = 'dim', width = vw, text_align = 'right'},
      {text = ('%3d%%'):format(floor(it.v / total * 100 + 0.5)), tone = 'dim', width = 4, text_align = 'right'},
    }, gap = 1, on_click = {select_step(ctx, tip(it))}}
  end
  local draw = {draw = shapes, width = pw, height = 2 * ry + 1, native = {is = 'plot', kind = 'pie'}}
  local keys = {}
  for i, it in ipairs(items) do
    keys[i] = {label = it.label, v = it.v, value = fmtv(it.v, p.unit), pct = ('%.1f%%'):format(it.v / total * 100),
      color = it.c, tip = tip(it)}
  end
  local wide = W >= pw + lw + vw + 14
  local hint = {is = 'donut', wide = wide, total = fmtv(total, p.unit), items = keys}
  if wide then
    return {{row = {draw, {col = legend_rows}}, gap = 3, align = 'center', native = hint}}, nil
  end
  return {{col = {draw, {col = legend_rows}}, native = hint}}, nil
end

local function sparks(p, ctx, d)
  local out = {}
  local lw = 0
  for _, s in ipairs(d.series) do lw = max(lw, len(s.name)) end
  local sw = clamp(bar_geometry(p, ctx) - lw - 12, 8, 60)
  for si, s in ipairs(d.series) do
    local c = series_color(s, si)
    local last = s.values[#s.values]
    out[#out + 1] = {row = {
      {text = esc(s.name), tone = 'dim', width = lw + 1},
      {use = 'sparkline', values = s.values, tone = c, width = sw, height = 2},
      {text = last ~= nil and esc(fmtv(last, p.unit)) or '', tone = c, bold = true},
    }, gap = 1, align = 'center'}
  end
  return out, nil
end

reg('chart', {main = 'chart', props = {chart = 'bar'}, own = {width = true, height = true}, render = function(p, ctx)
  local kind = tostring(p.chart or 'bar'):lower()
  local d = chart_data(p, ctx, kind)
  local body, series
  if kind == 'pie' or kind == 'donut' then body = pie(p, ctx, d)
  elseif kind == 'spark' or kind == 'sparkline' then body = sparks(p, ctx, d)
  elseif kind == 'bar' then body, series = hbars(p, ctx, d)
  elseif kind == 'column' or kind == 'line' or kind == 'area' or kind == 'scatter' then body, series = cartesian(kind, p, ctx, d)
  else return {error = 'unknown chart type ' .. esc(kind)} end
  local out = {}
  if p.title ~= nil and p.title ~= '' then out[#out + 1] = {text = esc(p.title), tone = 'dim', bold = true} end
  local named = series and (#series > 1 or series[1].name ~= '' or p.legend == true)
  if named and p.legend ~= false then
    out[#out + 1] = legend(series, function(s, i) return series_color(s, i) end)
  end
  for _, n in ipairs(body) do out[#out + 1] = n end
  out[#out + 1] = readout(ctx)
  return {col = out, align = 'start'}
end})

local function heat_color(t)
  local c = {}
  for i = 1, 3 do c[i] = floor(HEAT_LO[i] + (HEAT_HI[i] - HEAT_LO[i]) * clamp(t, 0, 1) + 0.5) end
  return ('#%02x%02x%02x'):format(c[1], c[2], c[3])
end

local function heat_legend()
  local sp = {{text = 'less ', tone = 'dim'}}
  for i = 0, 4 do sp[#sp + 1] = {text = '■ ', tone = heat_color(i / 4)} end
  sp[#sp + 1] = {text = 'more', tone = 'dim'}
  return {spans = sp}
end

local function day_time(s)
  local y, m, d = ymd(s)
  if not y then return nil end
  return os.time({year = y, month = m, day = d, hour = 12})
end

local function top_value(p, vals, flat)
  local hi = tonumber(p.max)
  if hi then return hi end
  hi = 0
  for _, v in pairs(vals) do
    if flat then
      if type(v) == 'number' then hi = max(hi, v) end
    else
      for _, x in ipairs(tbl(v)) do
        if type(x) == 'number' then hi = max(hi, x) end
      end
    end
  end
  return hi > 0 and hi or 1
end

local function calendar(p, vals, ctx)
  local last
  for k in pairs(vals) do
    local t = day_time(k)
    if t and (not last or t > last) then last = t end
  end
  last = last or os.time()
  local fit = floor((avail(p, ctx) - 4) / 2)
  local weeks = clamp(floor(tonumber(p.weeks) or 26), 1, min(53, max(4, fit)))
  local wday = os.date('*t', last).wday
  local week0 = last - ((wday + 5) % 7) * 86400 - (weeks - 1) * 7 * 86400
  local hi = top_value(p, vals, true)
  local lw = 3
  local shapes = {}
  local prev_month, prev_x = nil, -10
  for w = 0, weeks - 1 do
    local mt = os.date('*t', week0 + w * 7 * 86400)
    if mt.month ~= prev_month then
      local x = lw + w * 2
      if x - prev_x >= 4 then
        shapes[#shapes + 1] = Tx(MONTHS[mt.month]:sub(1, 3), x, 0, 'dim')
        prev_x = x
      end
      prev_month = mt.month
    end
    for dow = 0, 6 do
      local t = week0 + (w * 7 + dow) * 86400
      if t <= last + 43200 then
        local key = os.date('%Y-%m-%d', t)
        local v = tonumber(vals[key]) or 0
        local text = key .. ': ' .. num(v)
        shapes[#shapes + 1] = R(lw + w * 2, 1 + dow, 1, 1, heat_color(v / hi), {tooltip = esc(text), on_click = {select_step(ctx, text)}})
      end
    end
  end
  for dow = 0, 6, 2 do shapes[#shapes + 1] = Tx(WEEKDAYS[dow + 1], 0, 1 + dow, 'dim') end
  return {draw = shapes, width = lw + weeks * 2, height = 8, native = {is = 'plot', kind = 'heat'}}
end

local function grid_map(p, ctx)
  local rows, cols, data = tbl(p.rows), tbl(p.columns), tbl(p.values)
  local hi = top_value(p, data, false)
  local nr, nc = max(#rows, #data), #cols
  for _, r in ipairs(data) do nc = max(nc, #tbl(r)) end
  local lw, cw = 0, 3
  for _, r in ipairs(rows) do lw = max(lw, len(r)) end
  for _, c in ipairs(cols) do cw = max(cw, len(c) + 1) end
  lw = lw > 0 and lw + 1 or 0
  local shapes = {}
  for j = 1, nc do
    if cols[j] then shapes[#shapes + 1] = Tx(cols[j], lw + (j - 1) * cw + (cw - 1) / 2, 0, 'dim', 'center') end
  end
  for i = 1, nr do
    if rows[i] then shapes[#shapes + 1] = Tx(rows[i], 0, i, 'dim') end
    for j = 1, nc do
      local v = tonumber(tbl(data[i])[j]) or 0
      local text = tostring(rows[i] or i) .. ' / ' .. tostring(cols[j] or j) .. ': ' .. num(v)
      shapes[#shapes + 1] = R(lw + (j - 1) * cw, i, cw - 1, 1, heat_color(v / hi), {tooltip = esc(text), on_click = {select_step(ctx, text)}})
    end
  end
  return {draw = shapes, width = lw + nc * cw, height = nr + 1, native = {is = 'plot', kind = 'heat'}}
end

reg('heatmap', {main = 'values', props = {values = {}}, own = {width = true, height = true}, render = function(p, ctx)
  local vals = p.values
  if p.bind ~= nil then vals = ctx.rt:get(p.bind) end
  vals = tbl(vals)
  local q = {}
  for k, v in pairs(p) do q[k] = v end
  q.values = vals
  local body
  if vals[1] ~= nil or (p.rows ~= nil and p.columns ~= nil) then body = grid_map(q, ctx) else body = calendar(q, vals, ctx) end
  local out = {}
  if p.title ~= nil and p.title ~= '' then out[#out + 1] = {text = esc(p.title), tone = 'dim', bold = true} end
  out[#out + 1] = body
  out[#out + 1] = heat_legend()
  out[#out + 1] = readout(ctx)
  return {col = out}
end})

local function options_of(list)
  local out = {}
  for i, o in ipairs(take(tbl(list), 1, 100)) do
    if type(o) == 'table' then
      local label = o.label ~= nil and o.label or o.value
      out[i] = {label = tostring(label), value = o.value ~= nil and o.value or label}
    else
      out[i] = {label = tostring(o), value = o}
    end
  end
  return out
end

local function same(a, b)
  return tostring(a) == tostring(b)
end

local function label_node(p)
  if p.label == nil or p.label == '' then return nil end
  return {text = esc(p.label), tone = 'dim', size = 'small'}
end

local function truthy(v)
  return v ~= nil and v ~= false and v ~= 0 and v ~= ''
end

reg('toggle', {main = 'label', props = {label = ''}, render = function(p, ctx)
  local bind = bind_of(p)
  local on = truthy(bind and ctx.rt:get(bind))
  local flip = acts(bind and {set = {[bind] = not on}}, p.on_change)
  return {spans = {{text = on and '━━●' or '●━━', tone = on and 'success' or 'dim', bold = true},
    {text = ' ' .. esc(p.label)}}, cursor = 'pointer', on_click = flip, on_key = {space = flip},
    native = {is = 'toggle', on = on, label = tostring(p.label or '')}}
end})

reg('checkbox', {main = 'label', props = {label = ''}, render = function(p, ctx)
  local bind = bind_of(p)
  local on = truthy(bind and ctx.rt:get(bind))
  return {spans = {{text = on and '☑ ' or '☐ ', tone = on and 'accent' or 'dim', bold = on},
    {text = esc(p.label)}}, cursor = 'pointer', on_click = acts(bind and {set = {[bind] = not on}}, p.on_change),
    native = {is = 'check', on = on, label = tostring(p.label or '')}}
end})

reg('choice', {main = 'bind', props = {options = {}, multiple = false}, render = function(p, ctx)
  local bind = bind_of(p)
  local opts = options_of(p.options)
  local cur = bind and ctx.rt:get(bind)
  local function set(v) return acts(bind and {set = {[bind] = lit(v)}}, p.on_change) end
  local function has(v)
    for _, c in ipairs(tbl(cur)) do
      if same(c, v) then return true end
    end
    return false
  end
  local out, idx, labels, ons = {}, 0, {}, {}
  for i, o in ipairs(opts) do
    local on, pickv
    if p.multiple then
      on = has(o.value)
      pickv = {}
      for _, q in ipairs(opts) do
        if (q == o) ~= has(q.value) then pickv[#pickv + 1] = q.value end
      end
    else
      on = cur ~= nil and same(cur, o.value)
      if on then idx = i end
      pickv = o.value
    end
    labels[i], ons[i] = o.label, on
    out[#out + 1] = {spans = {{text = p.multiple and (on and '☑ ' or '☐ ') or (on and '◉ ' or '○ '), tone = on and 'accent' or 'dim'},
      {text = esc(o.label), tone = on and 'accent' or nil, bold = on or nil}}, on_click = set(pickv), cursor = 'pointer'}
  end
  local keys
  if not p.multiple and #opts > 0 then
    keys = {left = set(opts[max(1, idx - 1)].value), right = set(opts[min(#opts, max(1, idx + 1))].value)}
  end
  local nodes = {}
  if label_node(p) then nodes[#nodes + 1] = label_node(p) end
  nodes[#nodes + 1] = {row = kids(out), gap = 2, wrap = true, on_key = keys,
    native = {is = 'choice', labels = labels, on = ons, multiple = p.multiple == true}}
  return {col = nodes}
end})

reg('slider', {main = 'bind', props = {min = 0, max = 100, step = 1, width = 24}, own = {width = true}, render = function(p, ctx)
  local bind = bind_of(p)
  local lo, hi, step = tonumber(p.min) or 0, tonumber(p.max) or 100, tonumber(p.step) or 1
  if hi <= lo then hi = lo + 1 end
  if step <= 0 then step = 1 end
  local cur = clamp(tonumber(bind and ctx.rt:get(bind)) or lo, lo, hi)
  local w = clamp(floor(tonumber(p.width) or 24), 8, 80)
  local frac = (cur - lo) / (hi - lo)
  local function setv(v) return acts(bind and {set = {[bind] = v}}, p.on_change) end
  local function nudge(dir) return setv(tonumber(('%.10g'):format(clamp(cur + dir * step, lo, hi)))) end
  local expr = ('{= round(clamp(%.10g + round(event.fx * %.10g / %.10g) * %.10g, %.10g, %.10g), %d)}'):format(lo, hi - lo, step, step, lo, hi, decimals(step))
  local shapes = {L(0, 0.5, w, 0.5, 'dim', 2)}
  if frac > 0 then shapes[#shapes + 1] = L(0, 0.5, frac * w, 0.5, 'accent', 2) end
  shapes[#shapes + 1] = R(clamp(frac * (w - 1), 0, w - 1), 0, 1, 1, 'accent')
  local out = {}
  if p.label ~= nil and p.label ~= '' then out[#out + 1] = {text = esc(p.label), tone = 'dim', width = max(8, len(p.label) + 1)} end
  out[#out + 1] = {draw = shapes, width = w, height = 1, on_click = setv(expr), on_drag = setv(expr), cursor = 'pointer',
    on_key = {left = nudge(-1), right = nudge(1)}, native = {is = 'slider', frac = frac}}
  out[#out + 1] = {text = num(cur) .. esc(p.unit), tone = 'accent', bold = true}
  return {row = out, gap = 1, align = 'center'}
end})

reg('number', {main = 'bind', props = {min = -1e15, max = 1e15, step = 1}, render = function(p, ctx)
  local bind = bind_of(p)
  local lo, hi, step = tonumber(p.min) or -1e15, tonumber(p.max) or 1e15, tonumber(p.step) or 1
  local cur = tonumber(bind and ctx.rt:get(bind)) or clamp(0, lo, hi)
  local function setv(dir)
    local v = tonumber(('%.10g'):format(clamp(cur + dir * step, lo, hi)))
    return acts(bind and {set = {[bind] = v}}, p.on_change)
  end
  local shown = num(cur) .. tostring(p.unit or '')
  local out = {}
  if p.label ~= nil and p.label ~= '' then out[#out + 1] = {text = esc(p.label), tone = 'dim', width = max(8, len(p.label) + 1)} end
  out[#out + 1] = {row = {
    {text = ' − ', bg = BG.dim, tone = '#e6e6e6', on_click = cur > lo and setv(-1) or nil, cursor = 'pointer', native = {is = 'step'}},
    {text = esc(shown), width = max(6, len(shown) + 1), text_align = 'center', bold = true,
      on_key = {left = setv(-1), right = setv(1)}, focusable = true, native = {is = 'stepval'}},
    {text = ' + ', bg = BG.dim, tone = '#e6e6e6', on_click = cur < hi and setv(1) or nil, cursor = 'pointer', native = {is = 'step'}},
  }, gap = 1, align = 'center', native = {is = 'stepper'}}
  return {row = out, gap = 1, align = 'center'}
end})

reg('input', {props = {}, render = function(p, ctx)
  local bind = bind_of(p)
  local out = {}
  if p.label ~= nil and p.label ~= '' then
    out[#out + 1] = {text = esc(p.label) .. (p.required and ' *' or ''), tone = 'dim', size = 'small'}
  end
  out[#out + 1] = {input = bind or ui(ctx, 'text'), placeholder = esc(p.placeholder), multiline = p.multiline, password = p.password,
    format = p.format, required = p.required, min_length = p.min_length, max_length = p.max_length, message = p.message,
    on_change = p.on_change, on_submit = p.on_submit, border = 'round', padding = {0, 1},
    width = tonumber(p.width) or min(avail(p, ctx), 44), native = {is = 'field'}}
  return {col = out}
end})

reg('date', {main = 'bind', props = {}, render = function(p, ctx)
  local bind = bind_of(p)
  local val = bind and ctx.rt:get(bind)
  local vy, vm = ymd(val)
  local y, m = tostring(ctx.rt:get(ui(ctx, 'month')) or ''):match('^(%d+)%-(%d+)$')
  y, m = tonumber(y), tonumber(m)
  if not y then
    if vy then
      y, m = vy, vm
    else
      local t = os.date('*t')
      y, m = t.year, t.month
    end
  end
  local first = os.date('*t', os.time({year = y, month = m, day = 1, hour = 12}))
  local offset = (first.wday + 5) % 7
  local dn = os.date('*t', os.time({year = y, month = m + 1, day = 0, hour = 12})).day
  local today = os.date('%Y-%m-%d')
  local function go(dm)
    local t = os.date('*t', os.time({year = y, month = m + dm, day = 1, hour = 12}))
    return {set = {[ui(ctx, 'month')] = ('%04d-%02d'):format(t.year, t.month)}}
  end
  local head = {row = {
    {text = ' ‹ ', width = 4, text_align = 'center', bg = BG.dim, tone = '#e6e6e6', on_click = go(-1), cursor = 'pointer'},
    {text = esc(MONTHS[m] .. ' ' .. y), width = 20, text_align = 'center', bold = true},
    {text = ' › ', width = 4, text_align = 'center', bg = BG.dim, tone = '#e6e6e6', on_click = go(1), cursor = 'pointer'},
  }, on_key = {left = go(-1), right = go(1)}, native = {is = 'calhead', title = MONTHS[m] .. ' ' .. y}}
  local wd = {}
  for i, w in ipairs(WEEKDAYS) do wd[i] = {text = w, width = 4, text_align = 'center', tone = 'dim'} end
  local nodes = {}
  if label_node(p) then nodes[#nodes + 1] = label_node(p) end
  nodes[#nodes + 1] = head
  nodes[#nodes + 1] = {row = wd, native = {is = 'calweek'}}
  local day = 1 - offset
  while day <= dn do
    local cells = {}
    for _ = 1, 7 do
      if day >= 1 and day <= dn then
        local key = ('%04d-%02d-%02d'):format(y, m, day)
        local ok = (p.min == nil or key >= p.min) and (p.max == nil or key <= p.max)
        local sel = val == key
        cells[#cells + 1] = {text = tostring(day), width = 4, text_align = 'center',
          tone = sel and '#ffffff' or (ok and (key == today and 'accent' or nil) or 'dim'), bg = sel and BG.accent or nil,
          bold = (sel or key == today) or nil, underline = key == today or nil,
          on_click = ok and acts(bind and {set = {[bind] = key}}, p.on_change) or nil, cursor = ok and 'pointer' or nil,
          hover = ok and {bg = BG.dim} or nil,
          native = {is = 'day', text = tostring(day), sel = sel, today = key == today, ok = ok}}
      else
        cells[#cells + 1] = {text = '', width = 4, native = {is = 'day'}}
      end
      day = day + 1
    end
    nodes[#nodes + 1] = {row = cells}
  end
  nodes[#nodes + 1] = {text = val and ('Selected ' .. esc(val)) or 'Pick a date', tone = 'dim', size = 'small', native = {is = 'hide'}}
  local shown = vy and (MONTHS[vm]:sub(1, 3) .. ' ' .. select(3, ymd(val)) .. ', ' .. vy) or 'Pick a date'
  return {col = nodes, native = {is = 'date', value = shown, set = vy ~= nil, labelled = label_node(p) ~= nil}}
end})

local function cmp_values(a, b)
  local an, bn = type(a) == 'number', type(b) == 'number'
  if an ~= bn then return an and -1 or 1 end
  if an then
    return a < b and -1 or (a > b and 1 or 0)
  end
  a, b = tostring(a == nil and '' or a):lower(), tostring(b == nil and '' or b):lower()
  return a < b and -1 or (a > b and 1 or 0)
end

local function cell_value(c)
  if type(c) == 'table' then
    if c.value ~= nil then return c.value end
    return c.text
  end
  return c
end

local function cell_of(row, col, i)
  if type(row) ~= 'table' then return row end
  if type(col.key) == 'string' and row[col.key] ~= nil then return row[col.key] end
  return row[i]
end

local function cell_shown(raw)
  if type(raw) == 'table' then return raw.text ~= nil and raw.text or raw.value end
  return raw
end

reg('table', {main = 'rows', props = {rows = {}, columns = {}}, render = function(p, ctx)
  local rows = items_of(p, ctx, 'rows')
  local cols = {}
  for i, c in ipairs(tbl(p.columns)) do
    if type(c) == 'table' then
      cols[i] = {label = tostring(c.label or c.title or c.key or c.name or ''), key = c.key or c.name or c.label, align = c.align}
    else
      cols[i] = {label = tostring(c), key = c}
    end
  end
  if #cols == 0 and type(rows[1]) == 'table' then
    if rows[1][1] ~= nil then
      for i = 1, #rows[1] do cols[i] = {label = 'Col ' .. i} end
    else
      local keys = {}
      for k in pairs(rows[1]) do keys[#keys + 1] = tostring(k) end
      table.sort(keys)
      for i, k in ipairs(keys) do cols[i] = {label = k, key = k} end
    end
  end
  local sortable = p.sort ~= false
  local sc = tonumber(ctx.rt:get(ui(ctx, 'sort')))
  local dir = ctx.rt:get(ui(ctx, 'dir'))
  local order = {}
  for i = 1, #rows do order[i] = i end
  if sortable and sc and cols[sc] then
    table.sort(order, function(a, b)
      local c = cmp_values(cell_value(cell_of(rows[a], cols[sc], sc)), cell_value(cell_of(rows[b], cols[sc], sc)))
      if c == 0 then return a < b end
      if dir == 'desc' then return c > 0 end
      return c < 0
    end)
  end
  local per = p.page == false and 0 or (tonumber(p.page) or 10)
  local pages = per > 0 and max(1, ceil(#rows / per)) or 1
  local pg = clamp(floor(tonumber(ctx.rt:get(ui(ctx, 'page'))) or 1), 1, pages)
  local from, to = 1, #rows
  if per > 0 then from, to = (pg - 1) * per + 1, min(#rows, pg * per) end
  local widths, numeric = {}, {}
  for i, c in ipairs(cols) do
    local w = len(c.label) + (sortable and 2 or 0)
    local all = #rows > 0
    for r = 1, min(#rows, 200) do
      local raw = cell_of(rows[r], c, i)
      w = max(w, len(plain(cell_shown(raw))))
      local v = cell_value(raw)
      if v ~= nil and type(v) ~= 'number' then all = false end
    end
    widths[i], numeric[i] = clamp(w, 3, 32), all
    if c.align then numeric[i] = c.align == 'right' end
  end
  local total = 2 * max(0, #cols - 1)
  for _, w in ipairs(widths) do total = total + w end
  local room = avail(p, ctx)
  for _ = 1, 200 do
    if total <= room then break end
    local wi
    for i, w in ipairs(widths) do
      if w > 6 and (not wi or w > widths[wi]) then wi = i end
    end
    if not wi then break end
    widths[wi], total = widths[wi] - 1, total - 1
  end
  local header = {}
  for i, c in ipairs(cols) do
    local arrow = ''
    if sortable and sc == i then arrow = dir == 'desc' and ' ▼' or ' ▲' end
    local newdir = (sc == i and dir ~= 'desc') and 'desc' or 'asc'
    header[#header + 1] = {text = esc(c.label) .. arrow, bold = true, tone = (sortable and sc == i) and 'accent' or 'dim',
      width = widths[i], text_align = numeric[i] and 'right' or nil, truncate = true,
      on_click = sortable and {{set = {[ui(ctx, 'sort')] = i, [ui(ctx, 'dir')] = newdir, [ui(ctx, 'page')] = 1}}} or nil,
      cursor = sortable and 'pointer' or nil}
  end
  local selpath = type(p.select) == 'string' and p.select or ui(ctx, 'selected')
  local selectable = type(p.select) == 'string' or p.on_select ~= nil
  local picked = selectable and ser(ctx.rt:get(selpath)) or nil
  local nodes = {{row = kids(header), gap = 2, native = {is = 'thead'}},
    {text = string.rep('─', clamp(total, 1, 200)), tone = 'dim', truncate = true, wrap = false, native = {is = 'hide'}}}
  for k = from, to do
    local row = rows[order[k]]
    local cells = {}
    for i, c in ipairs(cols) do
      local raw = cell_of(row, c, i)
      cells[#cells + 1] = {text = esc(plain(cell_shown(raw))), tone = type(raw) == 'table' and raw.tone or nil, width = widths[i],
        text_align = numeric[i] and 'right' or nil, truncate = true}
    end
    local node = {row = kids(cells), gap = 2, native = {is = 'trow', odd = (k - from) % 2 == 1}}
    if selectable then
      node.on_click = acts({set = {[selpath] = lit(row)}}, p.on_select, p.action)
      node.hover = {bg = 'Selection'}
      node.cursor = 'pointer'
      if picked == ser(row) then
        node.bg = 'Selection'
        node.native.sel = true
      end
    end
    nodes[#nodes + 1] = node
  end
  if #rows == 0 then nodes[#nodes + 1] = {text = 'No rows', tone = 'dim'} end
  if pages > 1 then
    local function go(n) return {set = {[ui(ctx, 'page')] = clamp(n, 1, pages)}} end
    nodes[#nodes + 1] = {row = {
      {text = ' ‹ ', bg = BG.dim, tone = '#e6e6e6', on_click = pg > 1 and go(pg - 1) or nil, cursor = 'pointer'},
      {text = pg .. ' / ' .. pages, tone = 'dim'},
      {text = ' › ', bg = BG.dim, tone = '#e6e6e6', on_click = pg < pages and go(pg + 1) or nil, cursor = 'pointer'},
      {text = #rows .. ' rows', tone = 'dim', size = 'small'},
    }, gap = 2, align = 'center', on_key = {left = go(pg - 1), right = go(pg + 1)}, native = {is = 'pager'}}
  end
  return {col = nodes, native = {is = 'table'}}
end})

reg('tabs', {main = 'tabs', props = {tabs = {}}, render = function(p, ctx)
  local tabs = take(tbl(p.tabs), 1, 40)
  local path = bind_of(p) or ui(ctx, 'tab')
  local cur = ctx.rt:get(path)
  local idx = 1
  if type(cur) == 'number' then
    idx = floor(cur)
  elseif cur ~= nil then
    for i, t in ipairs(tabs) do
      if tostring(t.id or t.label) == tostring(cur) or t.label == cur then idx = i end
    end
  end
  idx = clamp(idx, 1, max(1, #tabs))
  local function go(i)
    local t = tabs[i] or {}
    local v = i
    if type(cur) == 'string' then v = t.id or t.label end
    return acts({set = {[path] = lit(v)}}, p.on_change)
  end
  local head, names = {}, {}
  for i, t in ipairs(tabs) do
    names[i] = tostring(t.label or t.title or i)
    local on = i == idx
    head[#head + 1] = {text = ' ' .. esc(t.label or t.title or i) .. ' ', bold = on or nil, tone = on and 'accent' or 'dim',
      underline = on or nil, on_click = go(i), cursor = 'pointer'}
  end
  local body = {}
  if tabs[idx] then body = as_list(tabs[idx].view or tabs[idx].blocks or tabs[idx].children) end
  local w = avail(p, ctx)
  return {col = {
    {row = kids(head), gap = 1, wrap = true, on_key = {left = go(max(1, idx - 1)), right = go(min(#tabs, idx + 1))},
      native = {is = 'tabs', labels = names, current = idx}},
    {text = string.rep('─', clamp(w, 1, 200)), tone = 'dim', truncate = true, wrap = false, native = {is = 'hide'}},
    {col = kids(body), gap = 1},
  }}
end})

reg('tree', {main = 'items', props = {items = {}}, render = function(p, ctx)
  local rows = {}
  local function walk(items, depth, path)
    for i, it in ipairs(take(tbl(items), 1, MAX)) do
      if #rows >= MAX or depth > 12 then return end
      local label, children, tone, click = it, nil, nil, nil
      if type(it) == 'table' then
        label, children, tone, click = it.label or it.text or it.name or '', it.children or it.items, it.tone, it.on_click
      end
      local id = path .. '_' .. i
      local branch = type(children) == 'table' and #children > 0
      local key = ui(ctx, 'o' .. id)
      local open = ctx.rt:get(key)
      if open == nil then open = type(it) == 'table' and type(it.open) == 'boolean' and it.open or depth == 0 end
      local marker = branch and (open and '▾ ' or '▸ ') or '• '
      rows[#rows + 1] = {spans = {{text = string.rep('  ', depth) .. marker, tone = 'dim'}, {text = esc(label), tone = tone}},
        on_click = branch and acts({set = {[key] = not open}}, click) or click, cursor = (branch or click) and 'pointer' or nil}
      if branch and open then walk(children, depth + 1, id) end
    end
  end
  walk(items_of(p, ctx, 'items'), 0, 'n')
  return {col = kids(rows)}
end})

reg('log', {main = 'lines', props = {lines = {}, follow = true, height = 10}, render = function(p, ctx)
  local lines = items_of(p, ctx, 'lines')
  local h = clamp(floor(tonumber(p.height) or 10), 1, 100)
  local view = lines
  local follow = p.follow ~= false
  if follow and #lines > h then view = take(lines, #lines - h + 1, #lines) end
  local out = {}
  for _, l in ipairs(view) do
    local text, tone = l, nil
    if type(l) == 'table' then text, tone = l.text or l.line or '', l.tone end
    out[#out + 1] = {text = esc(text), tone = tone or 'dim', truncate = true}
  end
  return {col = kids(out), border = 'single', border_color = 'dim', padding = {0, 1}, title = p.title and esc(p.title) or nil,
    max_height = h + 2, scroll = (not follow) and #lines > h or nil, native = {is = 'log'}}
end})

local function flow_graph(p, ctx)
  local nodes, byid = {}, {}
  for i, n in ipairs(take(tbl(p.nodes), 1, 60)) do
    n = type(n) == 'table' and n or {id = n}
    local id = tostring(n.id ~= nil and n.id or i)
    local node = {id = id, label = tostring(n.label ~= nil and n.label or id), tone = tone_of(ctx, n.tone), action = n.action or n.on_click, i = i}
    nodes[#nodes + 1] = node
    byid[id] = node
  end
  local edges = {}
  for _, e in ipairs(take(tbl(p.edges), 1, 200)) do
    if type(e) == 'table' then
      local a, b = byid[tostring(e.from)], byid[tostring(e.to)]
      if a and b then edges[#edges + 1] = {a = a, b = b, label = e.label, tone = e.tone} end
    end
  end
  return nodes, edges
end

reg('flow', {props = {nodes = {}, edges = {}}, own = {width = true, height = true}, render = function(p, ctx)
  local nodes, edges = flow_graph(p, ctx)
  if #nodes == 0 then return {text = 'empty flow', tone = 'dim'} end
  local bind = bind_of(p)
  local cur = bind and ctx.rt:get(bind)
  local incoming, out_of = {}, {}
  for _, n in ipairs(nodes) do out_of[n.id] = {} end
  for _, e in ipairs(edges) do
    incoming[e.b.id] = true
    table.insert(out_of[e.a.id], e)
  end
  local state = {}
  local function dfs(n)
    state[n.id] = 1
    for _, e in ipairs(out_of[n.id]) do
      if state[e.b.id] == 1 then
        e.back = true
      elseif state[e.b.id] == nil then
        dfs(e.b)
      end
    end
    state[n.id] = 2
  end
  for _, n in ipairs(nodes) do
    if not incoming[n.id] and state[n.id] == nil then dfs(n) end
  end
  for _, n in ipairs(nodes) do
    if state[n.id] == nil then dfs(n) end
  end
  for _, n in ipairs(nodes) do n.rank = 0 end
  for _ = 1, #nodes do
    local changed = false
    for _, e in ipairs(edges) do
      if not e.back and e.b.rank < e.a.rank + 1 then
        e.b.rank, changed = e.a.rank + 1, true
      end
    end
    if not changed then break end
  end
  local ranks, maxrank = {}, 0
  for _, n in ipairs(nodes) do
    ranks[n.rank] = ranks[n.rank] or {}
    table.insert(ranks[n.rank], n)
    maxrank = max(maxrank, n.rank)
    n.current = cur ~= nil and tostring(cur) == n.id
    n.text = (n.current and '▶ ' or '') .. n.label
    n.w = max(9, len(n.text) + 4)
  end
  local function row_width(list)
    local rw = -3
    for _, n in ipairs(list) do rw = rw + n.w + 3 end
    return rw
  end
  local cw = 0
  for r = 0, maxrank do cw = max(cw, row_width(ranks[r] or {})) end
  for r = 0, maxrank do
    local list = ranks[r] or {}
    local x = floor((cw - row_width(list)) / 2)
    for _, n in ipairs(list) do
      n.x, n.y = x, r * 6
      x = x + n.w + 3
    end
  end
  local lanes, outs, ins = 0, {}, {}
  for _, e in ipairs(edges) do
    e.lane = e.back or (e.b.rank - e.a.rank) ~= 1
    if e.lane then
      lanes = lanes + 1
      e.lx = cw + 3 + (lanes - 1) * 2
    else
      outs[e.a.id] = (outs[e.a.id] or 0) + 1
      ins[e.b.id] = (ins[e.b.id] or 0) + 1
      e.oi, e.ii = outs[e.a.id], ins[e.b.id]
    end
  end
  local shapes, reach = {}, 0
  for _, e in ipairs(edges) do
    local c = e.tone or 'dim'
    if e.label then
      reach = max(reach, (e.lane and e.lx + 2 or e.b.x + e.b.w * (e.ii or 1) / ((ins[e.b.id] or 0) + 1) + 2) + len(e.label))
    end
    if e.lane then
      local y1, y2 = e.a.y + 1.5, e.b.y + 1.5
      shapes[#shapes + 1] = Poly({{e.a.x + e.a.w, y1}, {e.lx + 0.5, y1}, {e.lx + 0.5, y2}, {e.b.x + e.b.w + 1, y2}}, c, nil, false)
      shapes[#shapes + 1] = Tx('◀', e.b.x + e.b.w, e.b.y + 1, c)
      if e.label then shapes[#shapes + 1] = Tx(e.label, e.lx + 2, floor((y1 + y2) / 2), c) end
    else
      local fx = e.a.x + e.a.w * e.oi / (outs[e.a.id] + 1)
      local tx = e.b.x + e.b.w * e.ii / (ins[e.b.id] + 1)
      local y0 = e.a.y + 3
      shapes[#shapes + 1] = Poly({{fx, y0}, {fx, y0 + 1.5}, {tx, y0 + 1.5}, {tx, y0 + 2.9}}, c, nil, false)
      shapes[#shapes + 1] = Tx('▼', tx, y0 + 2, c)
      if e.label then shapes[#shapes + 1] = Tx(e.label, tx + 2, y0 + 2, c) end
    end
  end
  for _, n in ipairs(nodes) do
    local c = n.current and 'accent' or (n.tone or 'dim')
    shapes[#shapes + 1] = R(n.x, n.y, n.w, 3, nil, {stroke = c, radius = 0.5, on_click = n.action, tooltip = n.action and esc(n.label) or nil})
    shapes[#shapes + 1] = Tx(n.text, n.x + n.w / 2, n.y + 1, n.current and 'accent' or (n.tone and n.tone ~= 'dim' and n.tone or 'normal'), 'center')
  end
  return {draw = shapes, width = max(cw + (lanes > 0 and (3 + lanes * 2) or 0) + 1, ceil(reach) + 1), height = maxrank * 6 + 3,
    native = {is = 'plot', kind = 'flow'}}
end})

return M
