local form = package.loaded["ask_user.ui"]
if not form then
  error("ask_user: ui.lua must be loaded before tui.lua")
end

local REGION = "ask_user"
local CONTEXT = "ask_user"
local MAX_OPTIONS = 8
local MAX_INPUT = 4
local MAX_PREVIEW = 12
local MAX_VISUAL = 20
local SIDE_BY_SIDE = 100
local DEFAULT_LAYOUT = { "top", "chat", "divider", "above_prompt", "prompt", "statusline" }

local function copy(t)
  if type(t) ~= "table" then
    return t
  end
  local out = {}
  for k, v in pairs(t) do
    out[k] = copy(v)
  end
  return out
end

local function utf8_chars(s)
  local out = {}
  for ch in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    out[#out + 1] = ch
  end
  return out
end

local BORDERS = {
  rounded = "╭╮╰╯─│",
  single = "┌┐└┘─│",
  double = "╔╗╚╝═║",
  thick = "┏┓┗┛━┃",
  ascii = "++++-|",
}

local function resolved(group)
  local h, n = bone.hl.get(group), 0
  while h and h.link and n < 5 do
    h, n = bone.hl.get(h.link), n + 1
  end
  return h or {}
end

local function line_text(v)
  if type(v) == "function" then
    local ok, r = pcall(v, { width = 80, text = "", lines = { "" }, empty = true, focused = true })
    v = ok and r or nil
  end
  if type(v) == "string" then
    return v
  end
  local s = ""
  for _, sp in ipairs(type(v) == "table" and v or {}) do
    s = s .. (type(sp) == "table" and tostring(sp[1] or "") or tostring(sp))
  end
  return s
end

local function prompt_style(p)
  p = type(p) == "table" and p or {}
  local s = { bg = p.background, pad_rows = 0, pad_cols = 0 }
  local pad = p.padding
  if type(pad) == "number" then
    s.pad_cols = pad
  elseif type(pad) == "table" then
    s.pad_rows, s.pad_cols = pad[1] or 0, pad[2] or 0
  end
  s.prefix = p.prefix ~= nil and line_text(p.prefix) or "> "
  local b = p.border
  if b then
    local style = type(b) == "table" and b.style or (type(b) == "string" and b) or "rounded"
    local c = utf8_chars(type(b) == "table" and b.chars or BORDERS[style] or BORDERS.rounded)
    local sides = type(b) == "table" and b.sides or "tblr"
    s.border = {
      tl = c[1], tr = c[2], bl = c[3], br = c[4], h = c[5], v = c[6],
      hl = type(b) == "table" and b.hl or "PromptBorder",
      top = sides:find("t") ~= nil,
      bottom = sides:find("b") ~= nil,
      left = sides:find("l") ~= nil,
      right = sides:find("r") ~= nil,
    }
  end
  return s
end

local GROUPS = {
  "Normal", "Dim", "Accent", "MdBold", "Placeholder", "UserPrompt", "ErrorMsg",
  "MdCode", "MdCodeBlock", "MdHeading", "MdItalic", "MdLink",
}

local form_bg
local adopted = {}

local function setup_groups(bg_group)
  local bg = bg_group and resolved(bg_group).bg
  form_bg, adopted = bg, {}
  for _, g in ipairs(GROUPS) do
    local spec = copy(resolved(g))
    spec.link = nil
    spec.bg = bg or spec.bg
    spec.default = true
    bone.hl.set("AskForm" .. g, spec)
  end
  local cursor = copy(resolved("AskFormNormal"))
  cursor.reverse, cursor.default = true, true
  bone.hl.set("AskFormCursor", cursor)
end

local function hl(g)
  return "AskForm" .. g
end

local function adopt(g)
  local name = "AskFormCanvas" .. g
  if not adopted[g] then
    local spec = copy(resolved(g))
    spec.link, spec.default = nil, true
    if spec.bg == nil or spec.bg == resolved("Normal").bg then
      spec.bg = form_bg or spec.bg
    end
    bone.hl.set(name, spec)
    adopted[g] = true
  end
  return name
end

local function swapped(layout, from, to)
  local taken
  local function swap(list)
    for i, e in ipairs(list) do
      if (type(e) == "table" and e[1] or e) == from then
        taken, list[i] = e, to
        return true
      end
      if type(e) == "table" and ((e.rows and swap(e.rows)) or (e.cols and swap(e.cols))) then
        return true
      end
    end
  end
  local out = copy(layout)
  if type(out) ~= "table" or not swap(out) then
    return nil
  end
  return out, taken
end

local function input_rows(width)
  local info = bone.prompt.info()
  local lines = info.lines or { info.text or "" }
  local crow, ccol = info.cursor and info.cursor.row or 0, info.cursor and info.cursor.col or 0
  local first = math.max(0, crow - MAX_INPUT + 1)
  local out = {}
  for r = first, math.min(#lines - 1, first + MAX_INPUT - 1) do
    local chars = utf8_chars(lines[r + 1] or "")
    local from = 1
    if r == crow and ccol + 1 > width then
      from = ccol - width + 2
    end
    local before, at, after = {}, nil, {}
    for i = from, math.min(#chars, from + width - 1) do
      if r == crow and i == ccol + 1 then
        at = chars[i]
      elseif r == crow and i > ccol + 1 then
        after[#after + 1] = chars[i]
      else
        before[#before + 1] = chars[i]
      end
    end
    local spans = { { table.concat(before), hl("Normal") } }
    if r == crow then
      spans[#spans + 1] = { at or " ", hl("Cursor") }
      spans[#spans + 1] = { table.concat(after), hl("Normal") }
    end
    out[#out + 1] = spans
  end
  return out
end

local function span_group(block, sp)
  if block.kind == "heading" then
    return "MdHeading"
  end
  return sp.code and "MdCode" or sp.bold and "MdBold" or sp.italic and "MdItalic" or sp.link and "MdLink" or "Normal"
end

local function preview_rows(text, width)
  local blocks = bone.markdown and bone.markdown.parse(text) or { { kind = "paragraph", spans = { { text = text } } } }
  local out = {}
  for _, b in ipairs(blocks) do
    if b.kind == "code" then
      for _, line in ipairs(b.lines or {}) do
        out[#out + 1] = { { bone.text.truncate(tostring(line), width), hl("MdCodeBlock") } }
      end
    elseif b.kind == "blank" then
      out[#out + 1] = {}
    elseif b.kind == "rule" then
      out[#out + 1] = { { string.rep("─", width), hl("Dim") } }
    else
      local spans = {}
      if b.kind == "item" then
        spans[1] = { string.rep(" ", b.indent or 0) .. (b.marker or "-") .. " ", hl("Accent") }
      elseif b.kind == "quote" then
        spans[1] = { "▎ ", hl("Dim") }
      end
      for _, sp in ipairs(b.spans or {}) do
        spans[#spans + 1] = { sp.text or "", hl(span_group(b, sp)) }
      end
      for _, l in ipairs(bone.text.wrap(spans, width)) do
        out[#out + 1] = l
      end
    end
  end
  return out
end

local function preview_lines(it, width)
  local view, canvas = form.visual(it), form.canvas()
  if view and canvas then
    local ok, lines = pcall(canvas.lines, view, width)
    if ok and type(lines) == "table" then
      for _, l in ipairs(lines) do
        for _, sp in ipairs(l) do
          sp[2] = adopt(sp[2] or "Normal")
        end
      end
      return lines, MAX_VISUAL
    end
  end
  local text = form.preview(it)
  return text and preview_rows(text, width) or nil, MAX_PREVIEW
end

local function render(ctx)
  local cur = form.cur
  if not cur then
    return nil
  end
  local s = cur.style
  local b = s.border
  local inner = ctx.width - (b and b.left and 1 or 0) - (b and b.right and 1 or 0) - 2 * s.pad_cols
  local out = {}
  local hits = {}

  local function push(l, click)
    local line, col, spots = {}, 1, {}
    for _, sp in ipairs(l) do
      if sp.click then
        spots[#spots + 1] = { from = col, to = col + bone.text.width(sp[1]) - 1, fn = sp.click }
        sp = { sp[1], sp[2] }
      end
      if sp[1] then
        col = col + bone.text.width(sp[1])
      end
      line[#line + 1] = sp
    end
    out[#out + 1] = line
    if click or #spots > 0 then
      hits[#out] = { fn = click, spots = spots }
    end
  end

  local function row(spans, click)
    local l = {}
    if b and b.left then
      l[#l + 1] = { b.v, b.hl }
    end
    l[#l + 1] = { string.rep(" ", s.pad_cols), hl("Normal") }
    for _, sp in ipairs(spans or {}) do
      l[#l + 1] = sp
    end
    l[#l + 1] = { fill = " ", hl = hl("Normal") }
    if b and b.right then
      l[#l + 1] = { b.v, b.hl }
    end
    push(l, click)
  end

  local function edge(left, right, title)
    local l = {}
    if b.left then
      l[#l + 1] = { left .. b.h, b.hl }
    end
    if title then
      l[#l + 1] = { " ? ", hl("Accent") }
      for _, sp in ipairs(title) do
        l[#l + 1] = sp
      end
      l[#l + 1] = { " ", b.hl }
    end
    l[#l + 1] = { fill = b.h, hl = b.hl }
    if b.right then
      l[#l + 1] = { right, b.hl }
    end
    push(l)
  end

  local many = #cur.items > 1
  local reviewing = form.reviewing(cur)
  local title
  if not many then
    title = { { "Question", hl("Dim") } }
  else
    title = { { reviewing and "Review your answers" or string.format("Question %d of %d", cur.at, #cur.items), hl("Dim") }, { "  ", hl("Dim") } }
    for i = 1, #cur.items do
      if i > 1 then
        title[#title + 1] = { " ", hl("Dim") }
      end
      title[#title + 1] = {
        i <= cur.at and "●" or "○",
        i <= cur.at and hl("Accent") or hl("Dim"),
        click = function()
          form.focus(i)
        end,
      }
    end
  end
  if b and b.top then
    edge(b.tl, b.tr, title)
  end
  for _ = 1, s.pad_rows do
    row()
  end
  if not (b and b.top) then
    table.insert(title, 1, { "? ", hl("Accent") })
    row(title)
  end

  local function review()
    local width = 0
    for _, it in ipairs(cur.items) do
      width = math.max(width, bone.text.width(it.q.text))
    end
    width = math.min(width, math.floor(inner * 0.45))
    for i, it in ipairs(cur.items) do
      local on = cur.rsel == i
      local q = bone.text.truncate(it.q.text, width)
      local said, err = form.summary(it)
      local rest = math.max(inner - width - 10, 4)
      row({
        { on and "› " or "  ", hl("Accent") },
        said and { "✓ ", hl("Accent") } or { "✗ ", hl("ErrorMsg") },
        { string.format("%d  ", i), hl("Dim") },
        { q .. string.rep(" ", width - bone.text.width(q)), on and hl("Normal") or hl("Dim") },
        { "  ", hl("Normal") },
        said and { bone.text.truncate(said, rest), hl("MdBold") } or { bone.text.truncate(tostring(err), rest), hl("ErrorMsg") },
      }, function()
        form.focus(i)
      end)
    end
    row()
    local on = cur.rsel == #cur.items + 1
    row({ { on and "› " or "  ", hl("Accent") }, { "Send answers", on and hl("Accent") or hl("Normal") } }, function()
      form.submit()
    end)
  end

  local function option_lines(it, width)
    local lines = {}
    local function add(spans, click)
      lines[#lines + 1] = { spans = spans, click = click }
    end
    local opts, multi, own = it.opts, it.q.type == "multi_select", form.own(it)
    local n = form.rows(it)
    local first = math.max(1, math.min(it.sel - math.floor(MAX_OPTIONS / 2), n - MAX_OPTIONS + 1))
    local last = math.min(n, first + MAX_OPTIONS - 1)
    if first > 1 then
      add({ { string.format("  ↑ %d more", first - 1), hl("Dim") } }, function()
        form.move(first - 1 - it.sel)
      end)
    end
    for i = first, last do
      local on = i == it.sel
      local spans = {
        { on and "› " or "  ", hl("Accent") },
        { (i <= 9 and tostring(i) or " ") .. ". ", hl("Dim") },
      }
      local text = i == own and bone.prompt.get() or ""
      if multi then
        local tick = it.checked[i] or (i == own and text ~= "")
        spans[#spans + 1] = { tick and "[✓] " or "[ ] ", tick and hl("Accent") or hl("Dim") }
      end
      local used = 5 + (multi and 4 or 0)
      local function choose()
        form.choose(i)
      end
      if i == own and text == "" then
        if on then
          spans[#spans + 1] = { " ", hl("Cursor") }
        end
        spans[#spans + 1] = { bone.text.truncate(form.placeholder(it), math.max(width - used - 1, 4)), on and hl("Placeholder") or hl("Dim") }
        add(spans, choose)
      elseif i == own and on then
        for r, l in ipairs(input_rows(math.max(width - used - 1, 4))) do
          local lead = r == 1 and spans or { { string.rep(" ", used), hl("Normal") } }
          for _, sp in ipairs(l) do
            lead[#lead + 1] = sp
          end
          add(lead, choose)
        end
      elseif i == own then
        spans[#spans + 1] = { bone.text.truncate((text:gsub("%s+", " ")), math.max(width - used, 4)), hl("Normal") }
        add(spans, choose)
      else
        local o = opts[i]
        local tag = o.recommended and "  recommended" or ""
        local label = bone.text.truncate(o.label, math.max(width - used - bone.text.width(tag), 4))
        spans[#spans + 1] = { label, on and hl("Accent") or hl("Normal") }
        if tag ~= "" then
          spans[#spans + 1] = { tag, hl("Dim") }
        end
        add(spans, choose)
        if o.desc then
          add({ { string.rep(" ", used), hl("Normal") }, { bone.text.truncate(o.desc, math.max(width - used, 4)), hl("Dim") } }, choose)
        end
      end
    end
    if last < n then
      add({ { string.format("  ↓ %d more", n - last), hl("Dim") } }, function()
        form.move(last + 1 - it.sel)
      end)
    end
    return lines
  end

  local function preview(it)
    local rows, cap = preview_lines(it, math.max(inner - 4, 10))
    if not rows then
      return
    end
    row()
    for i = 1, math.min(#rows, cap) do
      local spans = { { "  │ ", hl("Dim") } }
      for _, sp in ipairs(rows[i]) do
        spans[#spans + 1] = sp
      end
      row(spans)
    end
    if #rows > cap then
      row({ { string.format("  │ … %d more lines", #rows - cap), hl("Dim") } })
    end
  end

  local function input(it)
    row()
    local prefix = { s.prefix, hl("UserPrompt") }
    local pw = bone.text.width(s.prefix)
    if bone.prompt.get() == "" then
      row({ prefix, { " ", hl("Cursor") }, { form.placeholder(it), hl("Placeholder") } })
      return
    end
    for i, spans in ipairs(input_rows(math.max(inner - pw - 1, 4))) do
      table.insert(spans, 1, i == 1 and prefix or { string.rep(" ", pw), hl("Normal") })
      row(spans)
    end
  end

  local function spans_width(spans)
    local w = 0
    for _, sp in ipairs(spans) do
      if sp[1] then
        w = w + bone.text.width(sp[1])
      end
    end
    return w
  end

  local function side_by_side(it)
    local lw = math.floor(inner * 0.4)
    local left = option_lines(it, lw)
    local right, cap = preview_lines(it, inner - lw - 4)
    right = right or {}
    for i = 1, math.max(#left, math.min(#right, cap)) do
      local l = left[i]
      local spans = {}
      for _, sp in ipairs(l and l.spans or {}) do
        spans[#spans + 1] = sp
      end
      spans[#spans + 1] = { string.rep(" ", math.max(lw - spans_width(spans), 0)) .. "  ", hl("Normal") }
      spans[#spans + 1] = { "│ ", hl("Dim") }
      if i == cap and #right > cap then
        spans[#spans + 1] = { string.format("… %d more lines", #right - cap + 1), hl("Dim") }
      else
        for _, sp in ipairs(right[i] or {}) do
          spans[#spans + 1] = sp
        end
      end
      row(spans, l and l.click)
    end
  end

  local function choices(it)
    if inner >= SIDE_BY_SIDE and form.has_previews({ items = { it } }) then
      return side_by_side(it)
    end
    for _, l in ipairs(option_lines(it, inner)) do
      row(l.spans, l.click)
    end
    preview(it)
  end

  local function open(it)
    for _, l in ipairs(bone.text.wrap({ { it.q.text, hl("MdBold") } }, math.max(inner, 10))) do
      row(l)
    end
    if #it.opts > 0 then
      row()
      choices(it)
    elseif form.takes_text(it) then
      input(it)
    end
    if it.error then
      row({ { "✗ " .. it.error, hl("ErrorMsg") } })
    end
  end

  row()
  if reviewing then
    review()
  else
    open(cur.items[cur.at])
  end

  row()
  local spans = {}
  for i, h in ipairs(form.hints(cur)) do
    spans[#spans + 1] = { (i > 1 and "   " or "") .. h[1], hl("Accent") }
    spans[#spans + 1] = { " " .. h[2], hl("Dim") }
  end
  row(spans)
  for _ = 1, s.pad_rows do
    row()
  end
  if b and b.bottom then
    edge(b.bl, b.br)
  end
  cur.hits = hits
  return out
end

local function restore_layout(saved)
  if not saved.our_layout then
    return
  end
  if bone.ui.layout == saved.our_layout then
    bone.ui.layout = saved.layout
    return
  end
  local back = swapped(bone.ui.layout or {}, REGION, copy(saved.prompt or "prompt"))
  if back then
    bone.ui.layout = back
  end
end

local function show(cur, snap)
  local style = prompt_style(bone.ui.prompt)
  setup_groups(style.bg)
  local saved = { layout = bone.ui.layout, draft = snap and snap.draft or bone.prompt.get() }
  saved.our_layout, saved.prompt = swapped(bone.ui.layout or DEFAULT_LAYOUT, "prompt", REGION)
  cur.style = style
  cur.saved = saved
  if saved.our_layout then
    bone.ui.layout = saved.our_layout
  end
  bone.prompt.set(cur.items[cur.at].text or "")
  bone.keymap.focus(CONTEXT)
end

local function hide(cur, why)
  if not cur.saved then
    return
  end
  restore_layout(cur.saved)
  if why ~= "park" then
    bone.prompt.set(cur.saved.draft or "")
  end
  if why ~= "shutdown" then
    bone.keymap.clear()
  end
end

bone.keymap.context(CONTEXT, { fallback = { "main" }, priority = 20 })

local function map(key, fn)
  bone.keymap.set(key, function()
    if not form.cur then
      return false
    end
    return fn()
  end, { context = CONTEXT })
end

map("up", function()
  if not form.move(-1) then
    return false
  end
end)
map("down", function()
  if not form.move(1) then
    return false
  end
end)
map("tab", function()
  form.focus(form.cur.at + 1)
end)
map("shift+tab", function()
  form.focus(form.cur.at - 1)
end)
map("enter", function()
  form.next_key()
end)
map("esc", function()
  form.cancel_key()
end)
map("space", function()
  if not form.toggle_space() then
    return false
  end
end)
map("y", function()
  if not form.confirm_key(true) then
    return false
  end
end)
map("n", function()
  if not form.confirm_key(false) then
    return false
  end
end)
for n = 1, 9 do
  map(tostring(n), function()
    if not form.pick_key(n) then
      return false
    end
  end)
end

bone.on("prompt/changed", function(ev)
  local it = form.current()
  local own = form.own(it)
  if own and it.sel ~= own and (ev.text or "") ~= "" and ev.text ~= (it.text or "") then
    it.sel = own
  end
end)

bone.on("mouse", function(ev)
  local cur = form.cur
  if not cur or ev.region ~= REGION or ev.action ~= "down" or ev.button ~= "left" then
    return
  end
  local h = cur.hits and cur.hits[ev.row]
  if not h then
    return
  end
  for _, spot in ipairs(h.spots) do
    if ev.col >= spot.from and ev.col <= spot.to then
      spot.fn()
      return true
    end
  end
  if h.fn then
    h.fn()
    return true
  end
end)

bone.ui.regions[REGION] = { size = "auto", max = 40, render = render }

form.attach({
  show = show,
  hide = hide,
  shutdown = function()
    bone.ui.regions[REGION] = nil
  end,
  text = function()
    return bone.prompt.get()
  end,
  set_text = function(text)
    bone.prompt.set(text)
  end,
  snapshot = function(cur)
    return { draft = cur.saved and cur.saved.draft }
  end,
  restore_draft = function(text)
    bone.prompt.set(text or "")
  end,
})
