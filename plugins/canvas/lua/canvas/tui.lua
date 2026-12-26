local bit = require("bit")
local style = require("canvas.style")

local T = {}

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local sin, cos, pi = math.sin, math.cos, math.pi

local BORDERS = {
  round = { "╭", "─", "╮", "│", "╰", "─", "╯" },
  single = { "┌", "─", "┐", "│", "└", "─", "┘" },
  heavy = { "┏", "━", "┓", "┃", "┗", "━", "┛" },
  double = { "╔", "═", "╗", "║", "╚", "═", "╝" },
  dashed = { "┌", "╌", "┐", "╎", "└", "╌", "┘" },
}
local LOWER = { "▁", "▂", "▃", "▄", "▅", "▆", "▇" }
local LEFTS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }
local PART = {}
for _, ch in ipairs(LOWER) do PART[ch] = "lower" end
for _, ch in ipairs(LEFTS) do PART[ch] = "left" end
local DOTV = { { 1, 2, 4, 64 }, { 8, 16, 32, 128 } }
local KNOWN = { text = true, spans = true, error = true, markdown = true, code = true, image = true }
local CONT = { col = true, row = true, stack = true }
local INHERIT = { "tone", "bg", "bold", "italic", "underline", "strike" }
local EMPTY = { 0, 0, 0, 0 }
local NOKIDS = {}
local MAX_SHAPES, MAX_POINTS, MAX_STEPS, MAX_RUN = 500, 1000, 720, 2000
local FIELD_W, FIELD_ROWS = 28, 3

local S = {
  gen = 0, focusables = {}, targets = {}, scrollers = {}, keyed = {}, scrolls = {}, again = false,
}
local rc = {}

local measure, flex, layout, paint

local function W(s)
  if not s:find("[\128-\255]") then return #s end
  return bone.text.width(s)
end

local function chars(s)
  return tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*")
end

local function nchars(s)
  local k = 0
  for _ in chars(s) do k = k + 1 end
  return k
end

local function clamp(v, lo, hi)
  if hi and v > hi then v = hi end
  if lo and v < lo then v = lo end
  return v
end

local function num0(v)
  if type(v) == "number" then return v end
  return 0
end

local function size(v, base)
  if type(v) == "number" then return v end
  if base and type(v) == "string" then
    local p = tonumber(v:match("^%s*([%d%.]+)%s*%%%s*$") or "")
    if p then return floor(base * p / 100) end
  end
  return nil
end

local function nbox(v)
  local b = style.box(v)
  return { max(0, b[1]), max(0, b[2]), max(0, b[3]), max(0, b[4]) }
end

local function spans_width(spans)
  local w = 0
  for _, s in ipairs(spans) do w = w + W(s.text) end
  return w
end

local function cut(spans, width)
  if width <= 0 then return {} end
  if spans_width(spans) <= width then return spans end
  local out, used = {}, 0
  for _, s in ipairs(spans) do
    local buf = {}
    for ch in chars(s.text) do
      local cw = W(ch)
      if used + cw > width - 1 then
        if #buf > 0 then out[#out + 1] = { text = table.concat(buf), group = s.group } end
        out[#out + 1] = { text = "…", group = s.group }
        return out
      end
      buf[#buf + 1] = ch
      used = used + cw
    end
    if #buf > 0 then out[#out + 1] = { text = table.concat(buf), group = s.group } end
  end
  return out
end

local function tail(s, width)
  local list, used, kept = {}, 0, {}
  for ch in chars(s) do list[#list + 1] = ch end
  for i = #list, 1, -1 do
    local cw = W(list[i])
    if used + cw > width then break end
    used = used + cw
    kept[#kept + 1] = list[i]
  end
  local r = {}
  for i = #kept, 1, -1 do r[#r + 1] = kept[i] end
  return table.concat(r)
end

local function wrap(spans, width)
  width = max(width, 1)
  local lines, line, lw = {}, {}, 0
  local pend, pw, pg = nil, 0, nil
  local function push(text, group)
    local last = line[#line]
    if last and last.group == group then
      last.text = last.text .. text
    else
      line[#line + 1] = { text = text, group = group }
    end
  end
  local function newline()
    line.w = lw
    lines[#lines + 1] = line
    line, lw = {}, 0
  end
  for _, s in ipairs(spans) do
    local group = s.group
    local k = 0
    local text = tostring(s.text):gsub("\t", "    ")
    for seg in (text .. "\n"):gmatch("([^\n]*)\n") do
      if k > 0 then
        newline()
        pend, pw = nil, 0
      end
      k = k + 1
      local pos = 1
      while pos <= #seg do
        local a, b = seg:find("^%s+", pos)
        if a then
          pend, pw, pg = (pend or "") .. seg:sub(a, b), pw + (b - a + 1), group
          pos = b + 1
        else
          local c, d = seg:find("^%S+", pos)
          local word = seg:sub(c, d)
          pos = d + 1
          local ww = W(word)
          local sp = pw
          if lw > 0 and lw + sp + ww > width then
            newline()
            sp = 0
          elseif lw == 0 and sp + ww > width then
            sp = 0
          end
          if sp > 0 then
            push(pend, pg)
            lw = lw + sp
          end
          pend, pw = nil, 0
          if ww > width then
            for ch in chars(word) do
              local cw = W(ch)
              if lw > 0 and lw + cw > width then newline() end
              push(ch, group)
              lw = lw + cw
            end
          else
            push(word, group)
            lw = lw + ww
          end
        end
      end
    end
  end
  if pend and lw == 0 and #lines == 0 then
    push(pend, pg)
    lw = min(pw, width)
  end
  line.w = lw
  lines[#lines + 1] = line
  return lines
end

local function resolve(name, field)
  local key = name .. "|" .. field
  local v = rc[key]
  if v ~= nil then return v or nil end
  local cur = name
  for _ = 1, 8 do
    local ok, g = pcall(bone.hl.get, cur)
    if not ok or type(g) ~= "table" then break end
    if g[field] ~= nil then
      v = g[field]
      break
    end
    if not g.link or g.link == cur then break end
    cur = g.link
  end
  rc[key] = v == nil and false or v
  return v
end

local function color_of(c, field)
  c = style.group(c)
  if not c then return nil end
  if c:sub(1, 1) == "#" then return c end
  return resolve(c, field) or (field == "bg" and resolve(c, "fg")) or nil
end

local function san(v)
  return (tostring(v or ""):gsub("[^%w]", "_"))
end

local function hex6(c)
  c = c and c:lower()
  return c and #c == 4 and c:gsub("%x", "%0%0") or c
end

local function ensure(name, spec)
  local k = "set|" .. name
  if rc[k] then return end
  rc[k] = true
  local ok, g = pcall(bone.hl.get, name)
  local same = ok and type(g) == "table" and g.fg == hex6(spec.fg) and g.bg == hex6(spec.bg)
  for _, f in ipairs({ "bold", "italic", "underline", "strikethrough" }) do
    same = same and (g[f] or false) == (spec[f] or false)
  end
  if not same then pcall(bone.hl.set, name, spec) end
end

function T.combined(fg, bg, flags)
  flags = flags or ""
  local hexfg = type(fg) == "string" and fg:sub(1, 1) == "#"
  local bgc = bg and color_of(bg, "bg")
  if not bgc and flags == "" and not hexfg then return fg or "Normal" end
  local fgc = fg and color_of(fg, "fg")
  local name = "Canvas_" .. san(fgc) .. "_" .. san(bgc) .. "_" .. flags
  ensure(name, {
    fg = fgc, bg = bgc,
    bold = flags:find("b") ~= nil, italic = flags:find("i") ~= nil,
    underline = flags:find("u") ~= nil, strikethrough = flags:find("s") ~= nil,
  })
  return name
end

local function bg_group(bg)
  if bg == nil then return nil end
  local c = color_of(bg, "bg")
  if not c then
    if type(bg) == "string" and bg:sub(1, 1) ~= "#" then return bg end
    return "Normal"
  end
  local name = "CanvasBg_" .. san(c)
  ensure(name, { bg = c })
  return name
end

local function tone_group(t)
  local g = style.group(t)
  if type(g) == "string" and g:sub(1, 1) == "#" then return T.combined(g, nil, "") end
  return g
end

local function with_bg(n, grp)
  if not n.bg then return grp end
  return T.combined(grp, n.bg, "")
end

local function span_group(n, s)
  local tone = s.tone or n.tone
  local fg = tone_group(tone)
  if not fg then
    if s.code then
      fg = "MdCode"
    elseif s.link then
      fg = "MdLink"
    elseif n.size == "small" then
      fg = "Dim"
    end
  end
  local flags = ""
  if s.bold or n.bold or n.size == "title" then flags = flags .. "b" end
  if s.italic or n.italic then flags = flags .. "i" end
  if s.underline or n.underline or s.link then flags = flags .. "u" end
  if s.strike or n.strike then flags = flags .. "s" end
  return T.combined(fg, n.bg, flags)
end

local function norm(n)
  if n._spans then return n._spans end
  local src = n.spans
  if n.kind == "image" then
    local label = (type(n.alt) == "string" and n.alt ~= "") and n.alt or tostring(n.src or "")
    src = { { text = "▣ " .. label, tone = n.tone or "dim" } }
  elseif n.kind == "error" then
    src = { { text = "✗ " .. tostring(n.text or ""), tone = "error" } }
  elseif not KNOWN[n.kind] then
    src = { { text = "canvas: unknown node " .. tostring(n.kind), tone = "error" } }
  elseif src == nil and n.text ~= nil then
    src = { { text = n.text } }
  end
  local out = {}
  for _, s in ipairs(src or {}) do
    if type(s) == "string" then
      out[#out + 1] = { text = s, group = span_group(n, {}) }
    elseif s.text == nil and s[1] ~= nil then
      out[#out + 1] = { text = tostring(s[1]), group = s[2] or "Normal" }
    else
      out[#out + 1] = { text = tostring(s.text or ""), group = span_group(n, s) }
    end
  end
  n._spans = out
  return out
end

local function md_lines(n, inner)
  local md = bone.ui and bone.ui.markdown
  if not md then return wrap(norm(n), inner) end
  local ok, lines = pcall(md, tostring(n.text or ""), inner, "")
  if not ok or type(lines) ~= "table" then return wrap(norm(n), inner) end
  local out = {}
  for i, l in ipairs(lines) do
    local line = { w = 0 }
    for _, s in ipairs(l) do
      local text = tostring(s[1] or "")
      line[#line + 1] = { text = text, group = s[2] or "Normal" }
      line.w = line.w + W(text)
    end
    out[i] = line
  end
  return out
end

local function code_lines(n, inner)
  local out = {}
  for seg in (tostring(n.text or "") .. "\n"):gmatch("([^\n]*)\n") do
    local s = seg:gsub("\t", "    ")
    local line = cut({ { text = s, group = "MdCodeBlock" } }, inner)
    line.w = spans_width(line)
    out[#out + 1] = line
  end
  return out
end

local function lines_of(n, inner)
  local k = n.kind
  if k == "markdown" then return md_lines(n, inner) end
  if k == "code" then return code_lines(n, inner) end
  if n.truncate or k == "image" then
    local flat = {}
    for i, s in ipairs(norm(n)) do flat[i] = { text = (tostring(s.text):gsub("[\r\n\t]", " ")), group = s.group } end
    local line = cut(flat, inner)
    line.w = spans_width(line)
    return { line }
  end
  return wrap(norm(n), inner)
end

local function lines_at(n, iw)
  local k = max(iw, 1)
  if n._lg ~= S.gen then n._lg, n._ln = S.gen, {} end
  local l = n._ln[k]
  if not l then
    l = lines_of(n, k)
    n._ln[k] = l
  end
  return l
end

local function grid(w, h)
  local g = { w = w, h = h, chs = {}, grp = {} }
  for r = 1, h do
    local row, gr = {}, {}
    for x = 1, w do
      row[x] = " "
      gr[x] = "Normal"
    end
    g.chs[r], g.grp[r] = row, gr
  end
  return g
end

local function put(g, x, y, ch, grp, c)
  if y < c[2] or y >= c[4] or x < c[1] or x >= c[3] then return end
  local row, gr = g.chs[y + 1], g.grp[y + 1]
  grp = grp or "Normal"
  local wide = #ch > 1 and W(ch) == 2
  if row[x + 1] == "" and x > 0 then row[x] = " " end
  if wide then
    if x + 1 >= c[3] then
      ch = " "
    else
      row[x + 2] = ""
      gr[x + 2] = grp
    end
  elseif row[x + 2] == "" then
    row[x + 2] = " "
  end
  row[x + 1] = ch
  gr[x + 1] = grp
end

local function fill(g, x, y, w, h, c, grp)
  for yy = max(y, c[2]), min(y + h, c[4]) - 1 do
    for xx = max(x, c[1]), min(x + w, c[3]) - 1 do
      put(g, xx, yy, " ", grp, c)
    end
  end
end

local function paint_lines(g, lines, x, y, w, h, c, align, grp)
  for i, line in ipairs(lines) do
    if i > h then break end
    local yy = y + i - 1
    if yy >= c[2] and yy < c[4] then
      local off = 0
      if align == "center" then
        off = floor((w - (line.w or 0)) / 2)
      elseif align == "right" then
        off = w - (line.w or 0)
      end
      local cx = x + max(off, 0)
      for _, s in ipairs(line) do
        local gg = grp or s.group
        for ch in chars(s.text) do
          put(g, cx, yy, ch, gg, c)
          cx = cx + (#ch == 1 and 1 or W(ch))
        end
      end
    end
  end
end

local function row_spans(g, r)
  local spans, run, rg = {}, {}, nil
  local chs, grp = g.chs[r], g.grp[r]
  for x = 1, g.w do
    local gr = grp[x]
    if gr ~= rg then
      if rg ~= nil and #run > 0 then spans[#spans + 1] = { table.concat(run), rg } end
      run, rg = {}, gr
    end
    run[#run + 1] = chs[x]
  end
  if #run > 0 then spans[#spans + 1] = { table.concat(run), rg } end
  if #spans == 0 then spans[1] = { "", "Normal" } end
  return spans
end

local function border_of(n)
  local b = n.border
  if b == nil and n.kind == "input" then return "round" end
  if b == true then return "round" end
  if type(b) == "string" and BORDERS[b] then return b end
  return nil
end

local function isfocusable(n)
  if n.focusable then return true end
  if n.kind == "draw" then
    for _, s in ipairs(n.shapes or NOKIDS) do
      if s.on_click then return true end
    end
  end
  return false
end

local function frame_of(n)
  local p = n.padding or EMPTY
  local b = border_of(n) and 1 or 0
  local fy = p[1] + p[3] + 2 * b
  if n.kind == "input" and n.problem then fy = fy + 1 end
  return p[2] + p[4] + 2 * b, fy, b
end

local function tipped(n)
  local t = S.ui and S.ui.tooltip
  return t ~= nil and n.kind == "draw" and t.key == n.key
end

local function inherit(n, p)
  local o = n._o
  if not o then
    o = {}
    for _, k in ipairs(INHERIT) do
      if n[k] == nil then o[k] = false else o[k] = n[k] end
    end
    n._o = o
    if n.padding ~= nil then n.padding = nbox(n.padding) end
    if n.margin ~= nil then n.margin = nbox(n.margin) end
    if n.kind == "input" and n.padding == nil then n.padding = { 0, 1, 0, 1 } end
  end
  for _, k in ipairs(INHERIT) do
    local v = o[k]
    if v == false then v = p and p[k] or nil end
    n[k] = v
  end
  n._ownbg, n._spans, n._selgrp = o.bg ~= false, nil, nil
  if n.key ~= nil and n.key == S.focus and n.kind ~= "input" and not border_of(n) and isfocusable(n) then
    if color_of("Selection", "bg") ~= nil then
      n.bg, n._ownbg = "Selection", true
    else
      n._selgrp = true
    end
  end
  for _, c in ipairs(type(n.children) == "table" and n.children or NOKIDS) do inherit(c, n) end
end

local function minw(n)
  if n._mg == S.gen then return n._mn end
  local fx = frame_of(n)
  local k, v = n.kind, 0
  if type(n.min_width) == "number" then
    v = n.min_width
  elseif type(n.width) == "number" then
    v = n.width
  elseif CONT[k] then
    local row = k == "row"
    for i, c in ipairs(n.children or NOKIDS) do
      local m = c.margin or EMPTY
      local cv = minw(c) + m[2] + m[4]
      if row and not n.wrap then
        v = v + cv + (i > 1 and num0(n.gap) or 0)
      else
        v = max(v, cv)
      end
    end
    v = v + fx
  elseif k == "space" then
    v = type(n.space) == "number" and n.space or 0
  elseif k == "input" then
    v = 8 + fx
  elseif k == "draw" then
    v = 1
  elseif k == "markdown" or k == "code" then
    v = 8 + fx
  elseif n.truncate then
    v = 1 + fx
  else
    for _, s in ipairs(norm(n)) do
      for word in tostring(s.text):gmatch("%S+") do v = max(v, W(word)) end
    end
    v = v + fx
  end
  n._mg, n._mn = S.gen, v
  return v
end

local function content(n, iw)
  local k = n.kind
  if CONT[k] then
    local cw, ch = flex(n, iw)
    return cw, ch
  end
  if k == "space" then return 0, 0 end
  if k == "draw" then return min(iw, 60), 8 end
  if k == "input" then return min(iw, FIELD_W), n.multiline and FIELD_ROWS or 1 end
  local lines = lines_at(n, iw)
  if k == "code" or k == "markdown" then return iw, #lines end
  local cw = 0
  for _, l in ipairs(lines) do cw = max(cw, l.w or 0) end
  return cw, #lines
end

local function measure_node(n, maxw, forced)
  local fx, fy = frame_of(n)
  local W0 = forced and maxw or size(n.width, maxw)
  local lo, hi = size(n.min_width, maxw), size(n.max_width, maxw)
  local iw = max(0, clamp(W0 or maxw, lo, hi) - fx)
  local cw, ch = content(n, iw)
  local w = clamp(W0 or cw + fx, lo, hi)
  local h = clamp(size(n.height) or ch + fy, size(n.min_height), size(n.max_height))
  if tipped(n) then h = h + 1 end
  return w, h
end

function measure(n, maxw, forced)
  if n._g ~= S.gen then n._g, n._m = S.gen, {} end
  local nat = n._m[maxw]
  if forced and nat and nat[1] == maxw then return nat[1], nat[2] end
  local key = forced and -1 - maxw or maxw
  local hit = n._m[key]
  if hit then return hit[1], hit[2] end
  local ok, w, h = pcall(measure_node, n, maxw, forced)
  local rec
  if ok then
    rec = { w, h }
  else
    n._bad = tostring(w)
    rec = { maxw, 1 }
  end
  n._m[key] = rec
  return rec[1], rec[2]
end

local function resolve_main(its, M, gap, can_grow)
  local used = gap * max(0, #its - 1)
  for _, it in ipairs(its) do
    it.sz, it.frozen = it.mb, false
    used = used + it.mb + it.ms + it.me
  end
  if M then
    local free = M - used
    if free > 0 and can_grow then
      local pool, open = free, {}
      for _, it in ipairs(its) do
        if it.grow > 0 then
          pool = pool + it.mb
          open[#open + 1] = it
        end
      end
      for _ = 1, #open do
        local tg = 0
        for _, it in ipairs(open) do tg = tg + it.grow end
        local rest, viol = {}, false
        for _, it in ipairs(open) do
          if pool * it.grow / tg < it.mb then
            viol = true
            pool = pool - it.mb
          else
            rest[#rest + 1] = it
          end
        end
        open = rest
        if not viol or #open == 0 then break end
      end
      local tg = 0
      for _, it in ipairs(open) do tg = tg + it.grow end
      for _, it in ipairs(open) do it.sz = pool * it.grow / tg end
    elseif free < 0 then
      local over = -free
      for _ = 1, #its + 1 do
        local tot = 0
        for _, it in ipairs(its) do
          if not it.frozen then tot = tot + it.shrink * it.mb end
        end
        if tot <= 0 or over <= 0.001 then break end
        local drop, viol = 0, false
        for _, it in ipairs(its) do
          if not it.frozen and it.shrink > 0 and it.mb - over * it.shrink * it.mb / tot < it.floor then
            viol = true
            it.sz, it.frozen = it.floor, true
            drop = drop + (it.mb - it.floor)
          end
        end
        if not viol then
          for _, it in ipairs(its) do
            if not it.frozen and it.shrink > 0 then it.sz = it.mb - over * it.shrink * it.mb / tot end
          end
          break
        end
        over = over - drop
      end
    end
  end
  local acc, total = 0, gap * max(0, #its - 1)
  for _, it in ipairs(its) do
    local a = acc
    acc = acc + it.sz
    it.isz = floor(acc + 0.5) - floor(a + 0.5)
    total = total + it.isz + it.ms + it.me
  end
  return total
end

local function stack_flex(n, iw, ih, place)
  local kids = n.children or NOKIDS
  local sizes, cw, ch = {}, 0, 0
  for i, c in ipairs(kids) do
    local m = c.margin or EMPTY
    local w, h = measure(c, max(0, iw - m[2] - m[4]))
    sizes[i] = { w, h }
    cw = max(cw, w + m[2] + m[4])
    ch = max(ch, h + m[1] + m[3])
  end
  cw = min(cw, iw)
  if not place then return cw, ch end
  local Wd, Hd = iw, ih or ch
  local a = n.align or "start"
  local out = {}
  for i, c in ipairs(kids) do
    local m = c.margin or EMPTY
    local w, h = sizes[i][1], sizes[i][2]
    if a == "stretch" then
      if c.width == nil then w = max(0, Wd - m[2] - m[4]) end
      if c.height == nil then h = max(0, Hd - m[1] - m[3]) end
    end
    local x, y = m[4], m[1]
    if a == "center" then
      x = m[4] + max(0, floor((Wd - w - m[2] - m[4]) / 2))
      y = m[1] + max(0, floor((Hd - h - m[1] - m[3]) / 2))
    elseif a == "end" then
      x, y = max(0, Wd - w - m[2]), max(0, Hd - h - m[3])
    end
    out[#out + 1] = { c = c, x = x, y = y, w = w, h = h }
  end
  return cw, ch, out
end

function flex(n, iw, ih, place)
  if n.kind == "stack" then return stack_flex(n, iw, ih, place) end
  local row = n.kind == "row"
  local gap = num0(n.gap)
  local align, justify = n.align, n.justify
  local items = {}
  for _, c in ipairs(n.children or NOKIDS) do
    local m = c.margin or EMPTY
    local it = { c = c, grow = num0(c.grow), shrink = 0, floor = 0 }
    if row then
      it.ms, it.me, it.cs, it.ce = m[4], m[2], m[1], m[3]
    else
      it.ms, it.me, it.cs, it.ce = m[1], m[3], m[4], m[2]
    end
    local avail = max(0, iw - m[2] - m[4])
    if c.kind == "space" then
      it.fixedc, it.cb = true, 0
      it.mb = type(c.space) == "number" and c.space or 0
      if c.space == true and c.grow == nil then it.grow = 1 end
    elseif row then
      local w, h = measure(c, avail)
      it.mb, it.cb = w, h
      local sh = c.shrink
      it.shrink = type(sh) == "number" and sh or (c.width == nil and 1 or 0)
      it.floor = c.width == nil and min(w, minw(c)) or 0
      it.fixedc = c.height ~= nil
      if ih and type(c.height) == "string" then
        local fh = size(c.height, ih)
        if fh then it.cb = fh end
      end
    else
      local fill = c.width == nil and (align == "stretch" or (align == nil and CONT[c.kind])
        or (c.text_align ~= nil and c.text_align ~= "left"))
      local w, h = measure(c, avail, fill)
      it.mb, it.cb = h, w
      it.shrink = num0(c.shrink)
      it.fixedc = c.width ~= nil
      if ih and type(c.height) == "string" then
        local fh = size(c.height, ih)
        if fh then it.mb = fh end
      end
    end
    items[#items + 1] = it
  end
  local lines, cur = {}, nil
  local wrapping = row and n.wrap
  for _, it in ipairs(items) do
    local outer = it.mb + it.ms + it.me
    if not cur or (wrapping and #cur.items > 0 and cur.main + gap + outer > iw) then
      cur = { items = {}, main = 0 }
      lines[#lines + 1] = cur
    end
    if #cur.items > 0 then cur.main = cur.main + gap end
    cur.main = cur.main + outer
    cur.items[#cur.items + 1] = it
  end
  local M = row and iw or ih
  local cw, ch = 0, 0
  for li, ln in ipairs(lines) do
    local its = ln.items
    ln.used = resolve_main(its, M, gap, place and M ~= nil)
    local cross = 0
    for _, it in ipairs(its) do
      if row and it.c.kind ~= "space" and it.isz ~= it.mb then
        it.cb = select(2, measure(it.c, it.isz, true))
      end
      cross = max(cross, it.cb + it.cs + it.ce)
    end
    ln.cross = cross
    if row then
      cw = max(cw, ln.used)
      ch = ch + cross + (li > 1 and gap or 0)
    else
      cw = max(cw, cross)
      ch = ch + ln.used
    end
  end
  cw = min(cw, iw)
  if not place then return cw, ch end
  local placed, off = {}, 0
  for _, ln in ipairs(lines) do
    local its = ln.items
    local free = M and (M - ln.used) or 0
    local p, between = 0, 0
    if free > 0 then
      if justify == "center" then
        p = free / 2
      elseif justify == "end" then
        p = free
      elseif justify == "between" and #its > 1 then
        between = free / (#its - 1)
      end
    end
    local L
    if row then
      L = (#lines == 1 and ih) or ln.cross
    else
      L = iw
    end
    local acc = p
    for _, it in ipairs(its) do
      local cross = it.cb + it.cs + it.ce
      local cb = it.cb
      if row and align == "stretch" and not it.fixedc then cb = max(0, L - it.cs - it.ce) end
      local o = 0
      if align == "center" then
        o = floor((L - cross) / 2)
      elseif align == "end" then
        o = L - cross
      end
      o = max(0, o)
      local along = floor(acc + it.ms + 0.5)
      local across = off + it.cs + o
      if row then
        placed[#placed + 1] = { c = it.c, x = along, y = across, w = it.isz, h = cb }
      else
        placed[#placed + 1] = { c = it.c, x = across, y = along, w = cb, h = it.isz }
      end
      acc = acc + it.ms + it.isz + it.me + gap + between
    end
    if row then off = off + ln.cross + gap end
  end
  return cw, ch, placed
end

function layout(n, x, y, w, h)
  n._x, n._y, n._w, n._h = x, y, w, h
  n._sc = nil
  if not CONT[n.kind] then return end
  local fx, fy, b = frame_of(n)
  local p = n.padding or EMPTY
  local iw, ih = max(0, w - fx), max(0, h - fy)
  local ox, oy = x + p[4] + b, y + p[1] + b
  if n.scroll and n.kind == "col" then
    local _, nat = flex(n, iw)
    if nat > ih then
      iw = max(0, iw - 1)
      _, nat = flex(n, iw)
      local sc = S.ui.scroll
      local off = clamp(sc[n.key] or 0, 0, max(0, nat - ih))
      sc[n.key] = off
      n._sc = { nat = nat, view = ih, off = off, x = ox + iw, top = oy, bar = oy }
      S.scrollers[#S.scrollers + 1] = { node = n, key = n.key, view = ih, nat = nat }
      oy = oy - off
      ih = nat
    end
  end
  local _, _, placed = flex(n, iw, ih, true)
  for _, pl in ipairs(placed) do
    if pl.c.kind ~= "space" then
      local ok, err = pcall(layout, pl.c, ox + pl.x, oy + pl.y, pl.w, pl.h)
      if not ok then pl.c._bad = tostring(err) end
    end
  end
end

local function utf8char(cp)
  return string.char(0xE0 + floor(cp / 4096), 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
end

local function canvas(cw, ch)
  local G = { cw = cw, ch = ch, X = cw * 2, Y = ch * 4, bits = {}, grp = {}, prio = {}, over = {}, box = {} }
  for y = 0, ch - 1 do
    G.bits[y], G.grp[y], G.prio[y], G.over[y], G.box[y] = {}, {}, {}, {}, {}
  end
  return G
end

local UP, RIGHT, DOWN, LEFT = 1, 2, 4, 8
local BOX = {
  [1] = "╵", [2] = "╶", [3] = "└", [4] = "╷", [5] = "│", [6] = "┌", [7] = "├", [8] = "╴",
  [9] = "┘", [10] = "─", [11] = "┴", [12] = "┐", [13] = "┤", [14] = "┬", [15] = "┼",
}
local ROUND = { [3] = "╰", [6] = "╭", [9] = "╯", [12] = "╮" }

local function arm(G, cx, cy, m, stub, grp)
  if cx < 0 or cy < 0 or cx >= G.cw or cy >= G.ch then return end
  local b = G.box[cy][cx] or { m = 0, stub = 0 }
  b.m, b.stub, b.grp = bit.bor(b.m, m), bit.bor(b.stub, stub), grp
  G.box[cy][cx] = b
  return b
end

local function seg(G, x1, y1, x2, y2, grp, open1, open2)
  local horiz = y1 == y2
  local p1, p2 = horiz and x1 or y1, horiz and x2 or y2
  local lo, hi = open1, open2
  if p1 > p2 then p1, p2, lo, hi = p2, p1, open2, open1 end
  local back, fwd = horiz and LEFT or UP, horiz and RIGHT or DOWN
  for v = p1, p2 do
    local m = bit.bor(v > p1 and back or 0, v < p2 and fwd or 0)
    local stub = bit.bor(v == p1 and lo and back or 0, v == p2 and hi and fwd or 0)
    if horiz then arm(G, v, y1, m, stub, grp) else arm(G, x1, v, m, stub, grp) end
  end
end

local function straight(raw)
  if #raw < 2 then return false end
  for i = 2, #raw do
    if raw[i - 1][1] ~= raw[i][1] and raw[i - 1][2] ~= raw[i][2] then return false end
  end
  return true
end

local function box_poly(G, raw, closed, grp)
  local n = #raw
  local last = closed and n + 1 or n
  for i = 2, last do
    local a, b = raw[i - 1], raw[(i - 1) % n + 1]
    local ax, ay, bx, by = floor(a[1]), floor(a[2]), floor(b[1]), floor(b[2])
    if ax ~= bx or ay ~= by then
      seg(G, ax, ay, bx, by, grp, not closed and i == 2, not closed and i == n)
    end
  end
end

local function box_char(b)
  local m = b.m
  for _, s in ipairs({ UP, RIGHT, DOWN, LEFT }) do
    local perp = (s == UP or s == DOWN) and bit.bor(LEFT, RIGHT) or bit.bor(UP, DOWN)
    if bit.band(b.stub, s) ~= 0 and bit.band(b.m, perp) == 0 then m = bit.bor(m, s) end
  end
  return b.round and ROUND[m] or BOX[m]
end

local function dot(G, px, py, grp, pr)
  px, py = floor(px + 0.5), floor(py + 0.5)
  if px < 0 or py < 0 or px >= G.X or py >= G.Y then return end
  local cx, cy = floor(px / 2), floor(py / 4)
  local row = G.bits[cy]
  if G.prio[cy][cx] == 0 and pr ~= 0 then row[cx] = nil end
  row[cx] = bit.bor(row[cx] or 0, DOTV[px % 2 + 1][py % 4 + 1])
  pr = pr or 1
  if (G.prio[cy][cx] or 0) <= pr then
    G.prio[cy][cx] = pr
    G.grp[cy][cx] = grp
  end
end

local function plot_line(G, x1, y1, x2, y2, grp, pr)
  local ddx, ddy = x2 - x1, y2 - y1
  local steps = min(ceil(max(abs(ddx), abs(ddy), 1)), MAX_RUN)
  for k = 0, steps do
    local t = k / steps
    dot(G, x1 + ddx * t, y1 + ddy * t, grp, pr)
  end
end

local function stroke(G, pts, closed, grp, pr)
  local n = #pts
  for i = 2, n do plot_line(G, pts[i - 1][1], pts[i - 1][2], pts[i][1], pts[i][2], grp, pr) end
  if closed and n > 2 then plot_line(G, pts[n][1], pts[n][2], pts[1][1], pts[1][2], grp, pr) end
end

local function fill_poly(G, pts, grp)
  local n = #pts
  if n < 3 then return end
  local lo, hi = math.huge, -math.huge
  for _, p in ipairs(pts) do
    lo = min(lo, p[2])
    hi = max(hi, p[2])
  end
  for py = max(0, floor(lo)), min(G.Y - 1, ceil(hi)) do
    local yc = py + 0.5
    local xs = {}
    for i = 1, n do
      local a, b = pts[i], pts[i % n + 1]
      if (a[2] <= yc) ~= (b[2] <= yc) then
        xs[#xs + 1] = a[1] + (yc - a[2]) * (b[1] - a[1]) / (b[2] - a[2])
      end
    end
    table.sort(xs)
    for k = 1, #xs - 1, 2 do
      for px = max(0, ceil(xs[k] - 0.5)), min(G.X - 1, floor(xs[k + 1] - 0.5)) do
        dot(G, px, py, grp, 2)
      end
    end
  end
end

local function ellipse(cx, cy, rx, ry, a0, a1)
  local steps = min(MAX_STEPS, max(8, ceil(abs(a1 - a0) / 360 * (rx + ry) * 3)))
  local pts = {}
  for i = 0, steps do
    local a = (a0 + (a1 - a0) * i / steps) * pi / 180
    pts[#pts + 1] = { cx + sin(a) * rx, cy - cos(a) * ry }
  end
  return pts
end

local function block_for(va, vb, ha, hb)
  local vc, hc = vb - va, hb - ha
  if vc >= 0.94 and hc >= 0.94 then return "█" end
  if hc >= 0.94 then
    local n8 = floor(vc * 8 + 0.5)
    if vb >= 0.94 then
      if n8 >= 8 then return "█" end
      return LOWER[n8]
    elseif va <= 0.06 then
      if vc >= 0.5 then return "▀" end
      if n8 >= 1 then return "▔" end
    elseif vc >= 0.5 then
      return "█"
    end
    return nil
  end
  if vc >= 0.94 then
    local n8 = floor(hc * 8 + 0.5)
    if ha <= 0.06 then
      if n8 >= 8 then return "█" end
      return LEFTS[n8]
    elseif hb >= 0.94 then
      if hc >= 0.5 then return "▐" end
      if n8 >= 1 then return "▕" end
    elseif hc >= 0.5 then
      return "█"
    end
    return nil
  end
  if hc >= 0.5 and vc >= 0.5 then return "█" end
  return nil
end

local function fill_rect(G, x, y, w, h, grp)
  for cy = max(0, floor(y)), min(G.ch - 1, ceil(y + h) - 1) do
    local va, vb = max(y, cy) - cy, min(y + h, cy + 1) - cy
    for cx = max(0, floor(x)), min(G.cw - 1, ceil(x + w) - 1) do
      local ha, hb = max(x, cx) - cx, min(x + w, cx + 1) - cx
      if vb > va and hb > ha then
        local ch = block_for(va, vb, ha, hb)
        local prev = G.over[cy][cx]
        if prev and (hb == 1 and ha > 0 and PART[prev[1]] == "left" or va == 0 and vb < 1 and PART[prev[1]] == "lower") then
          prev[2] = T.combined(prev[2], grp, "")
        elseif ch then
          G.over[cy][cx] = { ch, grp }
        end
      end
    end
  end
end

local function sx(v) return v * 2 end
local function sy(v) return v * 4 end

local SHAPE = {}

function SHAPE.rect(G, s)
  local x, y, w, h = num0(s.x), num0(s.y), num0(s.w), num0(s.h)
  local f, st = tone_group(s.fill), tone_group(s.stroke)
  if not f and not st then st = "Accent" end
  if f then fill_rect(G, x, y, w, h, f) end
  local cx0, cy0, cx1, cy1 = floor(x), floor(y), ceil(x + w) - 1, ceil(y + h) - 1
  if st and not G.plot and cx1 > cx0 and cy1 > cy0 then
    seg(G, cx0, cy0, cx1, cy0, st)
    seg(G, cx0, cy1, cx1, cy1, st)
    seg(G, cx0, cy0, cx0, cy1, st)
    seg(G, cx1, cy0, cx1, cy1, st)
    if s.radius and num0(s.radius) > 0 then
      for _, p in ipairs({ { cx0, cy0 }, { cx1, cy0 }, { cx0, cy1 }, { cx1, cy1 } }) do
        local b = G.box[p[2]] and G.box[p[2]][p[1]]
        if b then b.round = true end
      end
    end
  elseif st then
    local x2, y2 = max(sx(x), sx(x + w) - 1), max(sy(y), sy(y + h) - 1)
    stroke(G, { { sx(x), sy(y) }, { x2, sy(y) }, { x2, y2 }, { sx(x), y2 } }, true, st, 3)
  end
  return x, y, x + w, y + h
end

function SHAPE.line(G, s)
  local x1, y1, x2, y2 = num0(s.x1), num0(s.y1), num0(s.x2), num0(s.y2)
  if G.plot and s.color == "dim" and y1 == y2 then
    for x = x1, x2, 3 do dot(G, sx(x), sy(y1), "Dim", 0) end
  elseif not G.plot and (y1 == y2 or x1 == x2) and (floor(x1) ~= floor(x2) or floor(y1) ~= floor(y2)) then
    seg(G, floor(x1), floor(y1), floor(x2), floor(y2), tone_group(s.color) or "Accent", true, true)
  else
    plot_line(G, sx(x1), sy(y1), sx(x2), sy(y2), tone_group(s.color) or "Accent")
  end
  return min(x1, x2), min(y1, y2), max(x1, x2) + 1, max(y1, y2) + 1
end

function SHAPE.circle(G, s)
  local x, y, r = num0(s.x), num0(s.y), num0(s.r)
  local pts = ellipse(sx(x), sy(y), sx(r), sx(r), 0, 360)
  local f, st = tone_group(s.fill), tone_group(s.stroke)
  if not f and not st then st = "Accent" end
  if f then fill_poly(G, pts, f) end
  if st then stroke(G, pts, true, st, f and 3 or 1) end
  return x - r, y - r / 2, x + r, y + r / 2
end

function SHAPE.poly(G, s)
  local pts, raw = {}, {}
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for i, p in ipairs(s.points or NOKIDS) do
    if i > MAX_POINTS then break end
    local px, py = num0(p[1]), num0(p[2])
    pts[i], raw[i] = { sx(px), sy(py) }, { px, py }
    x0, y0, x1, y1 = min(x0, px), min(y0, py), max(x1, px), max(y1, py)
  end
  if #pts == 0 then return nil end
  local f, col = tone_group(s.fill), tone_group(s.color)
  if f then fill_poly(G, pts, f) end
  if not f and not G.plot and straight(raw) then
    box_poly(G, raw, s.closed == true, col or "Accent")
  elseif col or not f then
    stroke(G, pts, s.closed == true, col or "Accent", f and 3 or 1)
  end
  return x0, y0, x1 + 1, y1 + 1
end

function SHAPE.text(G, s)
  local grp = tone_group(s.color) or "Normal"
  local t = tostring(s.text or "")
  local w = W(t)
  local x = num0(s.x)
  if s.align == "center" then x = x - floor(w / 2) elseif s.align == "right" then x = x - w end
  local y = floor(num0(s.y))
  local cx = floor(x)
  for ch in chars(t) do
    if y >= 0 and y < G.ch and cx >= 0 and cx < G.cw then G.over[y][cx] = { ch, grp } end
    cx = cx + W(ch)
  end
  return floor(x), y, floor(x) + w, y + 1
end

function SHAPE.arc(G, s)
  local x, y, r = num0(s.x), num0(s.y), num0(s.r)
  local a1 = type(s.to) == "number" and s.to or 360
  stroke(G, ellipse(sx(x), sy(y), sx(r), sx(r), num0(s.from), a1), false, tone_group(s.color) or "Accent")
  return x - r, y - r / 2, x + r, y + r / 2
end

local function draw_shape(G, s)
  local f = SHAPE[s.shape]
  if not f then return nil end
  return f(G, s)
end

local function border(g, x, y, w, h, c, style_name, grp, title, tgrp)
  if w < 2 or h < 2 then return end
  local B = BORDERS[style_name]
  for xx = x + 1, x + w - 2 do
    put(g, xx, y, B[2], grp, c)
    put(g, xx, y + h - 1, B[6], grp, c)
  end
  for yy = y + 1, y + h - 2 do
    put(g, x, yy, B[4], grp, c)
    put(g, x + w - 1, yy, B[4], grp, c)
  end
  put(g, x, y, B[1], grp, c)
  put(g, x + w - 1, y, B[3], grp, c)
  put(g, x, y + h - 1, B[5], grp, c)
  put(g, x + w - 1, y + h - 1, B[7], grp, c)
  if title and title ~= "" and w >= 5 then
    local label = " " .. tostring(title):gsub("[\r\n]", " ") .. " "
    if W(label) > w - 4 then
      local spans = cut({ { text = label, group = tgrp } }, w - 5)
      label = ""
      for _, s in ipairs(spans) do label = label .. s.text end
      label = label .. " "
    end
    local cx = x + 2
    for ch in chars(label) do
      local cw = W(ch)
      if cx + cw > x + w - 2 then break end
      put(g, cx, y, ch, tgrp, c)
      cx = cx + cw
    end
  end
end

local function input_lines(n, iw, ih, editing)
  local value = n.value or ""
  local dimg, acc, plain = with_bg(n, "Dim"), with_bg(n, "Accent"), with_bg(n, "Normal")
  local shown = value
  if n.password then shown = string.rep("•", nchars(value)) end
  local spans = {}
  if shown == "" then
    if editing then spans[#spans + 1] = { text = "▏", group = acc } end
    if n.placeholder ~= nil and n.placeholder ~= "" then
      spans[#spans + 1] = { text = tostring(n.placeholder), group = dimg }
    end
  else
    spans[#spans + 1] = { text = shown, group = plain }
    if editing then spans[#spans + 1] = { text = "▏", group = acc } end
  end
  if n.multiline then
    local lines = wrap(spans, iw)
    local out = {}
    for i = max(1, #lines - ih + 1), #lines do out[#out + 1] = lines[i] end
    return out
  end
  local flat = {}
  for i, s in ipairs(spans) do flat[i] = { text = (tostring(s.text):gsub("[\r\n]", " ")), group = s.group } end
  if spans_width(flat) > iw then
    if editing and flat[1].group == plain then
      flat = { { text = "…" .. tail(flat[1].text, max(0, iw - 2)), group = plain }, { text = "▏", group = acc } }
    else
      flat = cut(flat, iw)
    end
  end
  local line = { w = spans_width(flat) }
  for i, s in ipairs(flat) do line[i] = s end
  return { line }
end

local function box_targets(n, kind, cl, x, y, w, h, shape)
  local c1, c2 = max(x, cl[1]), min(x + w, cl[3]) - 1
  for r = max(y, cl[2]), min(y + h, cl[4]) - 1 do
    S.targets[#S.targets + 1] = { line = r + 1, col1 = c1 + 1, col2 = c2 + 1, node = n, kind = kind, shape = shape }
  end
end

local function paint_draw(n, g, c, ix, iy, iw, ih)
  local tip = tipped(n)
  local ch = max(0, ih - (tip and 1 or 0))
  local G = canvas(max(iw, 0), ch)
  G.plot = n.native and n.native.is == "plot" and n.native.stretch
  for i, s in ipairs(n.shapes or NOKIDS) do
    if i > MAX_SHAPES then break end
    local ok, x0, y0, x1, y1 = pcall(draw_shape, G, s)
    if ok and x0 and (s.on_click or s.tooltip) then
      local fx0, fy0 = floor(x0), floor(y0)
      box_targets(n, "shape", c, ix + fx0, iy + fy0, max(1, ceil(x1) - fx0), max(1, ceil(y1) - fy0), s)
    end
  end
  local mixed = {}
  local function mix(grp)
    if not n.bg then return grp end
    local m = mixed[grp]
    if not m then
      m = T.combined(grp, n.bg, "")
      mixed[grp] = m
    end
    return m
  end
  for cy = 0, ch - 1 do
    for cx = 0, iw - 1 do
      local o, b = G.over[cy][cx], G.box[cy][cx]
      local bc = b and box_char(b)
      if o then
        put(g, ix + cx, iy + cy, o[1], mix(o[2]), c)
      elseif bc then
        put(g, ix + cx, iy + cy, bc, mix(b.grp), c)
      elseif G.bits[cy][cx] then
        put(g, ix + cx, iy + cy, utf8char(0x2800 + G.bits[cy][cx]), mix(G.grp[cy][cx]), c)
      end
    end
  end
  if tip then
    paint_lines(g, { { { text = tostring(S.ui.tooltip.text), group = with_bg(n, "Dim") } } }, ix, iy + ch, iw, 1, c, nil, nil)
  end
end

local function paint_error(n, g, cl)
  local msg = (tostring(n._bad):gsub("\n", " "))
  paint_lines(g, { { { text = "canvas: " .. msg, group = "ErrorMsg" } } }, n._x or 0, n._y or 0, n._w or 0, 1, cl, nil, nil)
end

local function reveal(n)
  local ui = S.ui
  if ui.revealed == n.key then return end
  ui.revealed = n.key
  for i = #S.scrolls, 1, -1 do
    local host = S.scrolls[i]
    local sc = host._sc
    local top, bot = sc.top, sc.top + sc.view
    local new
    if n._y < top then
      new = sc.off - (top - n._y)
    elseif n._y + n._h > bot then
      if n._h >= sc.view then
        new = sc.off + (n._y - top)
      else
        new = sc.off + (n._y + n._h - bot)
      end
    end
    if new then
      ui.scroll[host.key] = max(0, new)
      S.again = true
    end
  end
end

local function focus_style(bs)
  if bs == "double" or bs == "heavy" then return bs end
  return "heavy"
end

local function paint_scrollbar(n, g, c)
  local sc = n._sc
  local nat, view = sc.nat, sc.view
  local thumb = max(1, floor(view * view / nat + 0.5))
  local pos = floor(sc.off / max(1, nat - view) * (view - thumb) + 0.5)
  local track, knob = with_bg(n, "WinSeparator"), with_bg(n, "Accent")
  for i = 0, view - 1 do
    local on = i >= pos and i < pos + thumb
    put(g, sc.x, sc.bar + i, on and "┃" or "│", on and knob or track, c)
  end
  for r = max(sc.bar, c[2]), min(sc.bar + view, c[4]) - 1 do
    S.targets[#S.targets + 1] = { line = r + 1, col1 = sc.x + 1, col2 = sc.x + 1, node = n, kind = "scroll" }
  end
end

local function paint_node(n, g, cl)
  local x, y, w, h = n._x, n._y, n._w, n._h
  if not w or w <= 0 or h <= 0 then return end
  local c = { max(x, cl[1]), max(y, cl[2]), min(x + w, cl[3]), min(y + h, cl[4]) }
  local vis = c[3] > c[1] and c[4] > c[2]
  if not vis and #S.scrolls == 0 then return end
  local foc = isfocusable(n)
  local focused = foc and n.key ~= nil and n.key == S.focus
  if foc then
    local rec = { key = n.key, node = n, line = y + 1, sc = S.scrolls[#S.scrolls] }
    if #S.keyed > 0 then
      rec.up = {}
      for i, k in ipairs(S.keyed) do rec.up[i] = k end
    end
    S.focusables[#S.focusables + 1] = rec
    if focused then reveal(n) end
  end
  local isinput = n.kind == "input"
  local editing = isinput and S.ui.editing == n.key
  local bs = border_of(n)
  local p = n.padding or EMPTY
  local b = bs and 1 or 0
  local bh = h - ((isinput and n.problem) and 1 or 0)
  if vis then
    if foc or n.on_click then box_targets(n, isinput and "input" or "node", c, x, y, w, h) end
    if n.bg and n._ownbg then fill(g, x, y, w, h, c, bg_group(n.bg)) end
    if focused and not bs and not isinput and x > cl[1] then put(g, x - 1, y, "▸", "Accent", cl) end
    if bs then
      local base = "WinSeparator"
      if n.border_color then base = tone_group(n.border_color) or base end
      if n.problem then base = "ErrorMsg" end
      if focused or editing then base = "Accent" end
      local grp = T.combined(base, n.bg, "")
      local tgrp = T.combined(base, n.bg, "b")
      border(g, x, y, w, bh, c, (focused or editing) and focus_style(bs) or bs, grp, n.title, tgrp)
    end
    if isinput and n.problem then
      local line = cut({ { text = "! " .. tostring(n.problem), group = with_bg(n, "ErrorMsg") } }, w)
      line.w = spans_width(line)
      paint_lines(g, { line }, x, y + bh, w, 1, c, nil, nil)
    end
  end
  local ix, iy = x + p[4] + b, y + p[1] + b
  local iw, ih = w - p[2] - p[4] - 2 * b, bh - p[1] - p[3] - 2 * b
  if CONT[n.kind] then
    local sc = n._sc
    local cc = c
    if n.scroll then
      cc = { max(c[1], ix), max(c[2], iy), min(c[3], ix + iw), min(c[4], iy + ih) }
    end
    if sc then S.scrolls[#S.scrolls + 1] = n end
    if n.on_key then S.keyed[#S.keyed + 1] = n end
    for _, child in ipairs(n.children or NOKIDS) do paint(child, g, cc) end
    if n.on_key then S.keyed[#S.keyed] = nil end
    if sc then
      S.scrolls[#S.scrolls] = nil
      if vis then paint_scrollbar(n, g, c) end
    end
  elseif not vis then
    return
  elseif n.kind == "draw" then
    paint_draw(n, g, c, ix, iy, iw, ih)
  elseif isinput then
    paint_lines(g, input_lines(n, iw, ih, editing), ix, iy, iw, ih, c, nil, nil)
  elseif n.kind == "code" then
    fill(g, x, y, w, h, c, "MdCodeBlock")
    paint_lines(g, lines_at(n, iw), ix, iy, iw, ih, c, nil, nil)
  elseif n.kind ~= "space" then
    paint_lines(g, lines_at(n, iw), ix, iy, iw, ih, c, n.text_align, n._selgrp and "Selection" or nil)
  end
end

function paint(n, g, cl)
  if n._bad then return paint_error(n, g, cl) end
  local ok, err = pcall(paint_node, n, g, cl)
  if not ok then
    n._bad = tostring(err)
    paint_error(n, g, cl)
  end
end

local function sync_focus(ui)
  local F = S.focusables
  ui.focusables, ui.targets, ui.scrollers = F, S.targets, S.scrollers
  if ui.want then
    for _, f in ipairs(F) do
      if f.node.id == ui.want then
        ui.focus_key = f.key
        if f.node.kind == "input" then ui.editing = f.key end
        ui.want = nil
        S.again = true
        break
      end
    end
  end
  local at
  for i, f in ipairs(F) do
    if f.key == ui.focus_key then
      at = i
      break
    end
  end
  if not at and #F > 0 then at = min(max(ui.cursor or 1, 1), #F) end
  ui.cursor = at
  ui.focus_key = at and F[at].key or nil
  if ui.editing then
    local found = false
    for _, f in ipairs(F) do
      if f.key == ui.editing then
        found = true
        break
      end
    end
    if not found then ui.editing = nil end
  end
end

local function render_pass(root, width, ui)
  S.gen = S.gen + 1
  rc = {}
  S.focus = ui.focused ~= false and ui.focus_key or nil
  S.again = false
  S.focusables, S.targets, S.scrollers, S.keyed, S.scrolls = {}, {}, {}, {}, {}
  inherit(root, nil)
  local _, H = measure(root, width)
  layout(root, 0, 0, width, H)
  local g = grid(width, H)
  paint(root, g, { 0, 0, width, H })
  sync_focus(ui)
  return g, H
end

local function render_tree(root, width, ui)
  local g, H
  for _ = 1, 3 do
    local used = ui.focus_key
    g, H = render_pass(root, width, ui)
    if not S.again and ui.focus_key == used then break end
  end
  local lines = {}
  for r = 1, H do lines[r] = row_spans(g, r) end
  return lines
end

function T.render(rt, root, width, ui)
  S.ui = ui
  ui.scroll = ui.scroll or {}
  if rt and rt.focus_request then ui.want, rt.focus_request = rt.focus_request, nil end
  root.width = width
  local ok, out = pcall(render_tree, root, width, ui)
  if ok then return out end
  return { { { "canvas: " .. tostring(out), "ErrorMsg" } } }
end

local function entry(ui)
  return ui.focusables and ui.cursor and ui.focusables[ui.cursor]
end

local function focus_to(ui, i)
  ui.cursor = i
  ui.focus_key = ui.focusables[i].key
end

local function index_of(ui, key)
  for i, f in ipairs(ui.focusables or NOKIDS) do
    if f.key == key then return i end
  end
  return nil
end

local function call(ui, fn, arg)
  if type(fn) ~= "function" then return end
  local ok, err = pcall(fn, arg)
  if not ok then ui.error = tostring(err) end
end

local function key_event(n, key)
  local w, h = n._w or 0, n._h or 0
  return { key = key, x = floor(w / 2), y = floor(h / 2), w = w, h = h, fx = 0.5, fy = 0.5 }
end

local function mouse_event(n, line, col)
  local w, h = n._w or 0, n._h or 0
  local x, y = col - 1 - (n._x or 0), line - 1 - (n._y or 0)
  return { x = x, y = y, w = w, h = h, fx = w > 0 and (x + 0.5) / w or 0.5, fy = h > 0 and (y + 0.5) / h or 0.5 }
end

local function activate(ui, n, ev)
  if n.on_click then
    call(ui, n.on_click, ev)
    return true
  end
  if n.kind == "input" then
    ui.editing = n.key
    return true
  end
  if n.kind == "draw" then
    for _, s in ipairs(n.shapes or NOKIDS) do
      if s.on_click then
        call(ui, s.on_click, ev)
        return true
      end
    end
  end
  return false
end

local function scroll_by(ui, dir)
  local list = ui.scrollers or NOKIDS
  local f = entry(ui)
  local host = f and f.sc
  local rec
  for _, s in ipairs(list) do
    if host and s.node == host then rec = s end
  end
  rec = rec or list[1]
  if not rec then return false end
  local off = ui.scroll[rec.key] or 0
  ui.scroll[rec.key] = clamp(off + dir * max(1, rec.view - 1), 0, max(0, rec.nat - rec.view))
  return true
end

local function move_focus(ui, step)
  local count = #(ui.focusables or NOKIDS)
  if count == 0 then return false end
  focus_to(ui, ((ui.cursor or 1) - 1 + step) % count + 1)
  return true
end

local function edit(ui, key)
  local f = ui.focusables and ui.focusables[index_of(ui, ui.editing) or 0]
  local n = f and f.node
  if not n then
    ui.editing = nil
    return false
  end
  if key == "esc" then
    ui.editing = nil
    return true
  end
  if key == "tab" or key == "shift+tab" then
    ui.editing = nil
    return move_focus(ui, key == "tab" and 1 or -1)
  end
  local value = n.value or ""
  local nv
  if n.multiline then
    if key == "ctrl+s" or key == "ctrl+enter" then
      ui.editing = nil
      if n.on_submit then call(ui, n.on_submit, value) end
      return true
    end
    if key == "enter" then nv = value .. "\n" end
  elseif key == "enter" then
    ui.editing = nil
    if n.on_submit then call(ui, n.on_submit, value) end
    return true
  end
  nv = nv or bone.text.edit(value, key)
  if nv ~= nil then
    n.value = nv
    call(ui, n.on_change, nv)
  end
  return true
end

function T.key(rt, ui, key)
  if ui.editing then return edit(ui, key) end
  local f = entry(ui)
  local n = f and f.node
  if n and n.on_key and n.on_key[key] then
    call(ui, n.on_key[key], key_event(n, key))
    return true
  end
  if f and f.up then
    for i = #f.up, 1, -1 do
      local a = f.up[i]
      if a.on_key[key] then
        call(ui, a.on_key[key], key_event(a, key))
        return true
      end
    end
  end
  if key == "tab" or key == "down" or key == "j" then return move_focus(ui, 1) end
  if key == "shift+tab" or key == "up" or key == "k" then return move_focus(ui, -1) end
  if key == "pagedown" or key == "page_down" then return scroll_by(ui, 1) end
  if key == "pageup" or key == "page_up" then return scroll_by(ui, -1) end
  if n and (key == "enter" or key == "space" or key == " ") then
    return activate(ui, n, key_event(n, key))
  end
  return false
end

function T.hit(rt, ui, line, col)
  ui.tooltip = nil
  local ts = ui.targets or NOKIDS
  for i = #ts, 1, -1 do
    local t = ts[i]
    if t.line == line and col >= t.col1 and col <= t.col2 then
      local n = t.node
      if t.kind == "scroll" then
        for _, s in ipairs(ui.scrollers or NOKIDS) do
          if s.node == n then
            local frac = clamp((line - 1 - n._sc.bar) / max(1, s.view - 1), 0, 1)
            ui.scroll[s.key] = floor(frac * max(0, s.nat - s.view) + 0.5)
          end
        end
        return true
      end
      if ui.editing and ui.editing ~= n.key then ui.editing = nil end
      local ev = mouse_event(n, line, col)
      local at = index_of(ui, n.key)
      if at then
        focus_to(ui, at)
        ui.revealed = n.key
      end
      if t.kind == "shape" then
        if t.shape.on_click then call(ui, t.shape.on_click, ev) end
        if t.shape.tooltip then ui.tooltip = { key = n.key, text = t.shape.tooltip } end
      elseif n.kind == "input" then
        ui.editing = n.key
      else
        call(ui, n.on_click, ev)
      end
      return true
    end
  end
  ui.editing = nil
  return false
end

function T.editing(ui)
  return ui.editing
end

return T
