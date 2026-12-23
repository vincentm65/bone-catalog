local form = package.loaded["ask_user.ui"]
if not form then
  error("ask_user: ui.lua must be loaded before gui.lua")
end
if not (bone.has_capability and bone.has_capability("gui.nodes")) then
  return
end

local W = require("bone.nodes.widgets")
local S = require("bone.nodes.style")
local window = require("bone.nodes.window")

local ROOT = "ask_user:dialog"
local INPUT = "ask_user:input"
local MAX_OPTIONS = 8
local NARROW = 560
local PREVIEW_PAD = 24

local SLOT = "composer.above"
local TOP = "composer.field"
local DOCK_PAD = 16

local popup_id
local docked = false
local joined = false
local hidden_panels = {}
local previous_ask = bone.ui.ask
local our_ask

local function refresh()
  if bone.gui and bone.gui.invalidate then
    bone.gui.invalidate()
  end
end

local function field_focused()
  return bone.gui and bone.gui.focused and bone.gui.focused() == INPUT
end

local NAMED = {
  enter = true, esc = true, space = true, tab = true, backspace = true, delete = true,
  up = true, down = true, left = true, right = true, home = true, ["end"] = true,
  pageup = true, pagedown = true, insert = true,
}

local function on_key(k)
  local cur = form.cur
  if not cur or type(k) ~= "string" then
    return false
  end
  if k == "tab" or k == "shift+tab" then
    form.focus(cur.at + (k == "tab" and 1 or -1))
    return true
  end
  if k == "up" or k == "down" then
    return form.move(k == "up" and -1 or 1) or not field_focused()
  end
  if k == "enter" then
    form.next_key()
    return true
  end
  if k == "esc" then
    form.cancel_key()
    return true
  end
  if field_focused() then
    return false
  end
  if k == "space" then
    if not form.toggle_space() then
      form.insert(" ")
    end
    return true
  end
  if k == "backspace" then
    form.backspace()
    return true
  end
  if (k == "y" or k == "n") and form.confirm_key(k == "y") then
    return true
  end
  local n = k:match("^[1-9]$")
  if n and form.pick_key(tonumber(n)) then
    return true
  end
  if k:find("+", 1, true) or NAMED[k] then
    return false
  end
  form.insert(k)
  return true
end

local function preview_box()
  return {
    direction = "column", gap = S.space.sm, bg = "InputBackground", radius = S.radius.lg,
    padding = { 10, 12 }, overflow = "scroll", id = "ask_user:preview", max_height = 360,
  }
end

local function visual_node(it, px)
  local view, canvas = form.visual(it), form.canvas()
  if not (view and canvas) then
    return nil
  end
  local ok, node = pcall(canvas.node, view, math.max(px - PREVIEW_PAD, 120))
  if not (ok and type(node) == "table") then
    return nil
  end
  local col = preview_box()
  col[1] = node
  return col
end

local function preview_node(text)
  local col = preview_box()
  local blocks = bone.markdown and bone.markdown.parse(text) or { { kind = "paragraph", spans = { { text = text } } } }
  for _, b in ipairs(blocks) do
    if b.kind == "code" then
      local lines = {}
      for i, line in ipairs(b.lines or {}) do
        lines[i] = tostring(line)
      end
      col[#col + 1] = { text = table.concat(lines, "\n"), font = "mono", size = S.size.small, wrap = true, selectable = true }
    elseif b.kind == "rule" then
      col[#col + 1] = W.divider()
    elseif b.kind ~= "blank" then
      local spans = {}
      if b.kind == "item" then
        spans[1] = { text = string.rep("  ", b.indent or 0) .. (b.marker or "•") .. " ", hl = "Dim" }
      end
      for _, sp in ipairs(b.spans or {}) do
        spans[#spans + 1] = {
          text = sp.text or "",
          bold = (sp.bold or b.kind == "heading") or nil,
          italic = sp.italic or nil,
          font = sp.code and "mono" or nil,
          hl = sp.link and "MdLink" or (sp.code and "MdCode") or (b.kind == "quote" and "Dim") or nil,
        }
      end
      col[#col + 1] = { spans = spans, wrap = true, selectable = true, size = b.kind == "heading" and S.size.body or S.size.small }
    end
  end
  return col
end

local function option_row(it, i, o)
  local multi = it.q.type == "multi_select"
  local on = i == it.sel
  local head = { direction = "row", gap = S.space.md, align = "center" }
  if multi then
    head[#head + 1] = W.checkbox(it.checked[i] and true or false)
  end
  head[#head + 1] = {
    spans = {
      { text = i <= 9 and (tostring(i) .. "  ") or "", hl = "Dim" },
      { text = o.label, hl = "Normal", bold = on or nil },
    },
    size = S.size.body, grow = 1, width = 0,
  }
  if o.recommended then
    head[#head + 1] = W.pill("recommended")
  end
  local children = { head }
  if o.desc then
    children[2] = { text = o.desc, hl = "Dim", size = S.size.small, margin = { 2, 0, 0, multi and 26 or 0 } }
  end
  local row = W.entry(on, children, function()
    form.choose(i)
  end)
  row.id, row.focusable = "ask_user:opt:" .. i, false
  row.role = multi and "checkbox" or "option"
  row.selected = multi and (it.checked[i] and true or false) or on
  return row
end

local function more(it, text, sel)
  return W.press({ text = text, hl = "Dim", size = S.size.small, focusable = false, padding = { 2, 12 } }, function()
    it.sel = sel
    form.refresh()
  end)
end

local function field(it)
  return {
    id = INPUT,
    bg = "InputBackground",
    border = 1,
    border_color = "PromptBorder",
    radius = S.radius.lg,
    padding = { 6, 12 },
    focus = {},
    on_key = on_key,
    text_input = {
      placeholder = form.placeholder(it),
      value = it.text or "",
      on_change = function(text)
        local now = form.current()
        if now then
          now.text, now.error = text, nil
          now.sel = text ~= "" and form.own(now) or now.sel
        end
      end,
      on_submit = function(text)
        local now = form.current()
        if now then
          now.text = text
        end
        form.next_key()
      end,
    },
  }
end

local function own_row(it, i)
  local head = { direction = "row", gap = S.space.md, align = "center" }
  if it.q.type == "multi_select" then
    head[#head + 1] = W.checkbox((it.text or "") ~= "")
  end
  head[#head + 1] = { text = i <= 9 and tostring(i) or "", hl = "Dim", size = S.size.body }
  local input = field(it)
  input.grow, input.width = 1, 0
  head[#head + 1] = input
  local row = W.entry(i == it.sel, { head }, function()
    form.choose(i)
  end)
  row.id, row.focusable, row.role = "ask_user:opt:" .. i, false, "option"
  return row
end

local function option_list(it)
  local n, own = form.rows(it), form.own(it)
  local first = math.max(1, math.min(it.sel - math.floor(MAX_OPTIONS / 2), n - MAX_OPTIONS + 1))
  local last = math.min(n, first + MAX_OPTIONS - 1)
  local list = { direction = "column" }
  if first > 1 then
    list[#list + 1] = more(it, string.format("↑ %d more", first - 1), first - 1)
  end
  for i = first, last do
    list[#list + 1] = i == own and own_row(it, i) or option_row(it, i, it.opts[i])
  end
  if last < n then
    list[#list + 1] = more(it, string.format("↓ %d more", n - last), last + 1)
  end
  return list
end

local function header(cur)
  local n = #cur.items
  local title = n == 1 and "Question"
    or (form.reviewing(cur) and "Review your answers" or string.format("Question %d of %d", cur.at, n))
  local row = {
    direction = "row", gap = S.space.lg, align = "center",
    { text = title, hl = "Dim", size = S.size.small, wrap = false },
  }
  if n > 1 then
    local bar = { direction = "row", gap = S.space.xs, grow = 1, width = 0, align = "center" }
    local done = S.alpha("Normal", "ff", "fg", "TextSelection")
    for i = 1, n do
      local step = W.press({ height = 6, grow = 1, width = 0, radius = 3, bg = i <= cur.at and done or "Selection" }, function()
        form.focus(i)
      end)
      step.id, step.focusable, step.label = "ask_user:step:" .. i, false, string.format("Question %d", i)
      bar[#bar + 1] = step
    end
    row[#row + 1] = bar
  end
  return row
end

local function review(cur, width)
  local col = { direction = "column", gap = S.space.xs }
  for i, it in ipairs(cur.items) do
    local said, err = form.summary(it)
    local line = {
      direction = "row", gap = S.space.md, align = "center",
      { text = said and "✓" or "✗", hl = said and "Normal" or "ErrorMsg", size = S.size.body, width = 14 },
      { text = tostring(i), hl = "Dim", size = S.size.small, width = 16 },
      { text = it.q.text, hl = "Dim", size = S.size.body, grow = 1, width = 0, wrap = false },
      { text = said or err, hl = said and "Normal" or "ErrorMsg", bold = said and true or nil, size = S.size.body, wrap = false, max_width = math.min(320, math.floor(width / 2)) },
    }
    local entry = W.entry(cur.rsel == i, { line }, function()
      form.focus(i)
    end)
    entry.id, entry.focusable, entry.label = "ask_user:review:" .. i, false, it.q.text
    col[#col + 1] = entry
  end
  return col
end

local function opened(it, width)
  local col = { direction = "column", gap = S.space.md }
  col[1] = { text = it.q.text, bold = true, size = S.size.lead, wrap = true, selectable = true }
  if #it.opts > 0 then
    local narrow = width < NARROW
    local text = form.preview(it)
    local shown = visual_node(it, narrow and width or math.floor((width - S.space.lg) / 2)) or text and preview_node(text)
    if shown and narrow then
      col[#col + 1] = option_list(it)
      col[#col + 1] = shown
    elseif shown then
      local list = option_list(it)
      list.grow, list.width = 1, 0
      col[#col + 1] = {
        direction = "row", gap = S.space.lg, align = "start",
        list,
        { direction = "column", grow = 1, width = 0, shown },
      }
    else
      col[#col + 1] = option_list(it)
    end
  end
  if #it.opts == 0 and form.takes_text(it) then
    col[#col + 1] = field(it)
  end
  if it.error then
    col[#col + 1] = { text = it.error, hl = "ErrorMsg", size = S.size.small }
  end
  return col
end

local BUTTON_KEYS = { enter = true, esc = true, ["shift+tab"] = true }

local function hint_text(cur)
  local parts = {}
  for _, h in ipairs(form.hints(cur)) do
    if not BUTTON_KEYS[h[1]] then
      parts[#parts + 1] = h[1] .. " " .. h[2]
    end
  end
  return table.concat(parts, " · ")
end

local function node(ctx, dock)
  local cur = form.cur
  if not cur then
    return { text = "" }
  end
  local max_width = not dock and (form.has_previews(cur) and 880 or 600) or nil
  local width = tonumber(ctx and ctx.width) or max_width or 600
  if dock then
    width = width - 2 * DOCK_PAD - 2
  elseif width > max_width then
    width = max_width
  end
  local root = {
    id = ROOT,
    autofocus = true,
    focus = {},
    role = "dialog",
    label = #cur.items > 1 and string.format("%d questions", #cur.items) or cur.items[1].q.text,
    direction = "column",
    gap = S.space.lg,
    grow = 1,
    overflow = "scroll",
    fit = true,
    max_width = max_width,
    on_key = on_key,
    header(cur),
    form.reviewing(cur) and review(cur, width) or opened(cur.items[cur.at], width),
  }
  local footer = { direction = "row", gap = S.space.md, align = "center" }
  if width >= NARROW then
    local keys = W.hints(hint_text(cur), { 0, 0 })
    keys.grow, keys.width = 1, 0
    footer[1] = keys
  else
    footer[1] = { grow = 1, width = 0 }
  end
  if cur.at > 1 then
    footer[#footer + 1] = W.button("Back", function()
      form.focus(cur.at - 1)
    end, false, false, { id = "ask_user:back", focusable = false })
  end
  footer[#footer + 1] = W.button("Cancel", function()
    form.cancel()
  end, false, false, { id = "ask_user:cancel", focusable = false })
  local label = form.next_label(cur)
  local reviewing = form.reviewing(cur)
  footer[#footer + 1] = W.button(label:sub(1, 1):upper() .. label:sub(2), function()
    if reviewing then
      form.submit()
    else
      form.next()
    end
  end, true, reviewing and cur.rsel > #cur.items, { id = "ask_user:submit", focusable = false })
  root[#root + 1] = footer
  return root
end

local function composer_node(ctx)
  if not form.cur or (ctx and ctx.chat) then
    return nil
  end
  local root = node(ctx, true)
  root.grow, root.fit = nil, nil
  local info = bone.gui.window_info and bone.gui.window_info() or {}
  local h = tonumber(info.height)
  root.max_height = h and math.max(math.floor(h * 0.6), 240) or nil
  return root
end

local function top_node(ctx)
  joined = true
  return composer_node(ctx)
end

local function dock_node(ctx)
  local root = not joined and composer_node(ctx) or nil
  return root and {
    direction = "column", bg = "InputBackground", border = 1, border_color = "PromptBorder",
    radius = S.radius.round or 20, padding = { 14, DOCK_PAD, 14, DOCK_PAD }, margin = { 0, 0, S.space.md, 0 },
    root,
  }
end

local function hide_panels()
  local panels = bone.ui.panel
  for _, info in ipairs(panels and panels.list and panels.list() or {}) do
    local docked_below = info.dock == "bottom" and not info.hidden and not window.embedded[info.id]
    local p = docked_below and panels.get(info.id)
    if p then
      p:hide()
      hidden_panels[#hidden_panels + 1] = info.id
    end
  end
end

local function restore_panels()
  for _, id in ipairs(hidden_panels) do
    local p = bone.ui.panel.get(id)
    if p and p:is_open() then
      p:show()
    end
  end
  hidden_panels = {}
end

local function show(cur)
  local slots = bone.gui and bone.gui.slots
  if slots then
    if not docked then
      slots.add(TOP, { id = ROOT, order = 0, node = top_node })
      slots.add(SLOT, { id = ROOT, order = 0, node = dock_node })
      docked = true
      hide_panels()
    end
  elseif not popup_id or not bone.ui.is_open(popup_id) then
    local wide = form.has_previews(cur)
    popup_id = bone.ui.popup({
      width = wide and 104 or 64,
      height = wide and 30 or 22,
      on_key = on_key,
      node = node,
    })
  end
  refresh()
end

local function hide()
  if docked then
    bone.gui.slots.remove(TOP, ROOT)
    bone.gui.slots.remove(SLOT, ROOT)
    docked = false
    restore_panels()
    local f = bone.gui.focused and bone.gui.focused()
    if f == ROOT or f == INPUT then
      bone.gui.focus(nil)
    end
    refresh()
  end
  if popup_id and bone.ui.is_open(popup_id) then
    bone.ui.close(popup_id)
  end
  popup_id = nil
end

our_ask = function(question, ctx)
  if type(question) == "table" and question.kind == form.KIND then
    return {}
  end
  if previous_ask then
    return previous_ask(question, ctx)
  end
end
bone.ui.ask = our_ask

form.attach({
  show = show,
  hide = hide,
  set_text = function()
    if field_focused() and not form.takes_text(form.current()) then
      bone.gui.focus(ROOT)
    end
  end,
  shutdown = function()
    hide()
    if bone.ui.ask == our_ask then
      bone.ui.ask = previous_ask
    end
  end,
  refresh = refresh,
  edit = function()
    bone.gui.focus(INPUT)
  end,
})
