local M = {}

local width = bone.text.width
local PAGE, SPLIT_PAGE, PEEK, COLUMN = 44, 56, 30, 112
local SPLIT_PEEK = { plugins = 41, catalog = 41 }
local SIDE = { Normal = "StudioSide", Dim = "StudioSideDim", Primary = "StudioSideAccent" }
local STEPS = { up = -1, k = -1, wheelup = -1, down = 1, j = 1, wheeldown = 1, pageup = -10, pagedown = 10, home = -math.huge, ["end"] = math.huge }

local settings_page = require("bone.settings_page")
local charts = require("bone.charts")
local shown

local GROUPS = {
  { "Look", "colorscheme", view = "appearance" },
  { "Messages", "show_reasoning", "tool_detail", "tool_preview_lines", "diff_preview_lines", view = "chat" },
  { "Message box", "queue_mode", "prompt_max_height", view = "chat" },
  { "Input", "mouse", "timeoutlen", view = "advanced" },
  { "Other", view = "advanced" },
}
local PLACE = {}
for g, group in ipairs(GROUPS) do
  for i = 2, #group do PLACE[group[i]] = g * 100 + i end
end

local LABELS = { timeoutlen = "Key sequence timeout", colorscheme = "Color scheme" }

local function truncate(text, w)
  return bone.text.truncate(text, math.max(0, w))
end

local function capital(s)
  s = tostring(s)
  return s:sub(1, 1):upper() .. s:sub(2)
end

local function label_of(r)
  if r.title then return r.title end
  if r.kind == "provider" then return require("bone.models").title(r.name) end
  if r.kind == "hook" then return r.label:match("[^/]+/init%.lua[^/]*$") or r.label:match("[^/]+$") or r.label end
  if r.kind == "tool" or r.kind == "item" then return r.label end
  return r.kind == "option" and LABELS[r.name] or capital(r.label)
end

local function place(name)
  return PLACE[name] or #GROUPS * 100
end

local function spans_width(spans)
  local n = 0
  for _, s in ipairs(spans) do n = n + width(s[1]) end
  return n
end

local function fit(spans, w)
  local out, used = {}, 0
  for _, s in ipairs(spans) do
    if used >= w then break end
    local text = width(s[1]) > w - used and truncate(s[1], w - used) or s[1]
    out[#out + 1] = { text, s[2] or "Normal" }
    used = used + width(text)
  end
  if used < w then out[#out + 1] = { (" "):rep(w - used), "Normal" } end
  return out
end

local function ends(left, right, w)
  local room = math.max(0, w - spans_width(right))
  local out = fit(left, room)
  for _, s in ipairs(fit(right, w - room)) do out[#out + 1] = s end
  return out
end

local function near(left, right, w, at)
  local to = math.max(at or 0, spans_width(left)) + spans_width(right)
  return fit(ends(left, right, math.min(w, to)), w)
end

local function selected_hl(group)
  local selection = bone.hl.get("Selection") or {}
  local style = bone.hl.get(group) or {}
  style.bg = selection.bg
  if not selection.bg then style.reverse = selection.reverse end
  local name = "ConfigSelected" .. group
  local current = bone.hl.get(name) or {}
  for _, key in ipairs({ "fg", "bg", "bold", "italic", "underline", "reverse", "dim" }) do
    if current[key] ~= style[key] then
      bone.hl.set(name, style)
      break
    end
  end
  return name
end

local function meter_spans(m)
  local cells = 12
  local full = math.max(m.part > 0 and 1 or 0, math.floor(math.min(1, m.part) * cells + 0.5))
  local share = m.part > 0 and m.part < 0.005 and "<1" or math.floor(m.part * 100 + 0.5)
  return { { m.value .. "  ", "Normal" }, { ("%3s%%  "):format(share), "Dim" },
    { ("━"):rep(full), charts.hl(m.color) }, { ("━"):rep(cells - full), "PopupBorder" } }
end

local function side_text(row)
  local out = {}
  local function add(text, hl)
    if text then out[#out + 1] = { (#out > 0 and "  " or "") .. text, hl } end
  end
  add(row.right or row.figure, row.figure and "Normal" or "Dim")
  add(row.state, "Dim")
  add(row.button and row.button.label .. " ›", "Primary")
  add(row.go and "›", "Dim")
  return out
end

local function switch(on)
  if on then return { { "On ", "Normal" }, { "●", "Primary" } } end
  return { { "Off ○", "Dim" } }
end

local function choices(list, value, room)
  local out = {}
  for i, c in ipairs(list) do
    if i > 1 then out[#out + 1] = { "   ", "Dim" } end
    out[#out + 1] = c == value and { "● " .. capital(c), "Primary" } or { capital(c), "Dim" }
  end
  if spans_width(out) <= room then return out end
  return { { "‹ ", "Dim" }, { capital(value), "Normal" }, { " ›", "Dim" } }
end

local function value_of(row, st, room)
  local v = row.value
  if row.kind == "provider" then
    return row.in_use and { { "✓ In use", "Primary" } } or {}
  elseif row.kind == "page" then
    return { { "›", "Dim" } }
  elseif row.kind == "tool" then
    return switch(row.on)
  elseif row.kind == "plugin" then
    local out = switch(row.on)
    if not (st.host or st.panes) then out[#out + 1] = { row.page and "  ›" or "   ", "Dim" } end
    return out
  elseif row.kind == "item" then
    if row.meter then return meter_spans(row.meter) end
    if row.right or row.figure or row.state then return side_text(row) end
    if type(v) == "boolean" then return switch(v) end
    if row.button then return { { row.button.label .. " ›", "Primary" } } end
    if row.choices then return choices(row.choices, v, room) end
    if row.go then return { { "›", "Dim" } } end
    if v == nil then return {} end
    return { { v ~= "" and truncate(tostring(v), math.max(1, room)) or row.empty or "None", v ~= "" and "Normal" or "Dim" } }
  elseif row.kind == "hook" then
    return row.priority ~= 0 and { { "priority " .. row.priority, "Dim" } } or {}
  elseif row.kind == "paction" or row.kind == "new" or row.kind == "header" then
    return {}
  end
  local out
  if row.type == "boolean" then
    out = switch(v)
  elseif row.choices and #row.choices > 0 then
    out = choices(row.choices, v, room)
  elseif row.type == "secret" and row.pv and row.pv.new and v ~= "" then
    out = { { ("•"):rep(math.min(#v, 24)), "Normal" } }
  elseif row.type == "secret" and v ~= nil and v ~= "" then
    out = { { capital(v), v == "none" and "Dim" or "Normal" } }
  elseif row.key == "type" and (v == nil or v == "") then
    out = { { "OpenAI-compatible", "Dim" } }
  elseif v == nil or v == "" then
    out = { { "None", "Dim" } }
  elseif row.kind ~= "pfield" and type(v) == "number" then
    out = { { "− ", "Dim" }, { v % 1 == 0 and settings_page.format_int(v) or tostring(v), "Normal" }, { " +", "Dim" } }
  else
    out = { { truncate(tostring(v), math.max(1, room)), "Normal" } }
  end
  if row.changed then table.insert(out, 1, { "changed  ", "Dim" }) end
  return out
end

local function note_of(row)
  if row.error then return row.error, "ErrorMsg" end
  if row.kind == "item" then return row.desc or "", row.bad and "ErrorMsg" or "Dim" end
  if row.kind == "provider" then
    local url = (row.url or ""):gsub("^https?://", ""):gsub("/+$", "")
    return table.concat({ require("bone.models").pretty(row.model or ""), url ~= "" and url or nil, row.added and "added" or nil }, " · "), "Dim"
  elseif row.kind == "plugin" and (row.desc or "") == "" then
    return row.core and row.tui and "Terminal and core" or row.core and "Core" or "Terminal", "Dim"
  elseif row.kind == "option" then
    local saved = bone.settings.get(row.path)
    if saved ~= nil and saved ~= row.value then
      if row.min and type(saved) == "number" and (saved < row.min or saved > row.max) then
        return "saved " .. saved .. " is out of range", "Dim"
      end
      return "set in tui.lua (saved: " .. tostring(saved) .. ")", "Dim"
    end
  end
  local desc = row.desc or ""
  return desc:lower() == row.name and "" or capital(desc), "Dim"
end

local function hint_spans(list, w)
  local parts = {}
  for _, hint in ipairs(list) do parts[#parts + 1] = hint[1] .. " " .. hint[2] end
  return require("bone.studio").hints(table.concat(parts, " · "), w)
end

local MOVE, SEARCH, CLOSE = { "↑↓", "move" }, { "/", "search" }, { "esc", "close" }
local HINTS = {
  providers = { MOVE, SEARCH, { "enter", "use" }, { "e", "edit" }, { "a", "add" }, { "d", "delete" } },
  plugins = { MOVE, SEARCH, { "enter", "settings" }, { "space", "on/off" } },
  tools = { MOVE, SEARCH, { "space", "on/off" } },
  hooks = { MOVE, SEARCH },
  general = { MOVE, SEARCH, { "enter", "change" }, { "r", "reset" } },
}

local function page_hints(st, tab, row)
  if st.screen then
    return { { "↑↓", "scroll" }, unpack(st.screen.hints()) }
  elseif st.host then
    local view, out = st.page_view or {}, { MOVE }
    if view.doc then return { { "↑↓", "scroll" } } end
    if view.search then out[#out + 1] = SEARCH end
    for _, hint in ipairs(view.hints or {}) do out[#out + 1] = hint end
    if row and (row.press or row.detail or row.set or row.path or row.kind == "plugin") then
      out[#out + 1] = { "enter", row.verb or (row.set or row.path) and "edit" or "open" }
    end
    if row and (type(row.value) == "boolean" or row.kind == "plugin") then out[#out + 1] = { "space", "on/off" } end
    if row and row.clear and (row.value or "") ~= "" then out[#out + 1] = { "x", "default" } end
    if view.action and view.action.hint then out[#out + 1] = { view.action.key, view.action.hint } end
    for _, r in ipairs(st.list or {}) do
      if r.key and r.hint then out[#out + 1] = { r.key, r.hint } end
    end
    if row and (row.type == "integer" or row.type == "number") then out[#out + 1] = { "-/+", "step" } end
    return out
  end
  local out = { unpack(HINTS[tab.page and "general" or tab.name] or {}) }
  if row and row.pane == "detail" then
    out = { MOVE, type(row.value) == "boolean" and { "space", "on/off" } or { "enter", (row.press or row.kind == "paction") and "choose" or "change" } }
    if row.path or row.pv and not row.pv.new and row.kind == "pfield" then out[#out + 1] = { "r", "reset" } end
  elseif row and row.kind == "new" then
    out = { MOVE, SEARCH, { "enter", "fill in" } }
  end
  if row and row.kind ~= "pfield" and (row.type == "integer" or row.type == "number") then
    table.insert(out, math.min(4, #out), { "-/+", "step" })
  end
  return out
end

local function hints(st, tab, row, nested, direct)
  if st.ask and st.ask.enter then
    return st.ask.one_line and {} or { { "enter", st.ask.enter }, { "esc", "cancel" } }
  elseif st.ask then
    return { { "y", "yes" }, { "n/esc", "no" } }
  elseif st.screen and st.screen.editing and st.screen.editing() then
    return {}
  elseif st.search then
    return { MOVE, { "enter", "choose" }, { "esc", "clear" } }
  elseif st.edit then
    if row and row.multiline then return { { "enter", "new line" }, { "ctrl+s", "save" }, { "esc", "cancel" } } end
    return { { "enter", "save" }, { "esc", "cancel" } }
  elseif st.side then
    return { MOVE, { "→/enter", "open" }, SEARCH, CLOSE }
  end
  local out = page_hints(st, tab, row)
  table.insert(out, 1, { "←", nested and "back" or "menu" })
  local inside = false
  for _, r in ipairs(st.detail and (st.host or st.panes) and st.list or {}) do inside = inside or r.pane == "detail" and r.kind ~= "header" end
  if inside and row and row.pane ~= "detail" then table.insert(out, 2, { "→", "details" }) end
  out[#out + 1] = st.query ~= "" and not nested and { "esc", "clear" } or (nested or not direct) and { "esc", "back" } or CLOSE
  return out
end

function M.index()
  local out = {}
  for _, group in ipairs(settings_page.nav()) do
    for i = 2, #group do
      out[#out + 1] = { title = group[i].label, note = group[1] ~= "" and group[1] or group[i].desc, to = group[i].id }
    end
  end
  local names = bone.o.names()
  table.sort(names, function(a, b)
    if place(a) ~= place(b) then return place(a) < place(b) end
    return a < b
  end)
  for _, name in ipairs(names) do
    local ok, info = pcall(bone.o.info, name)
    if ok and info then
      local value = info.value
      out[#out + 1] = { title = LABELS[name] or capital((name:gsub("_", " "))), note = GROUPS[math.floor(place(name) / 100)][1],
        to = GROUPS[math.floor(place(name) / 100)].view, option = name,
        right = type(value) == "boolean" and (value and "On" or "Off") or value ~= "" and value ~= nil and capital(value) or nil }
    end
  end
  return out
end

function M.open(want, keep, option, arg)
  if shown and bone.ui.is_open(shown.id) then
    if not want or shown.go(want, arg, option) then return shown.id end
    shown.close()
  end
  local id, paste_event, mouse_event
  local hits, level = {}, 1
  local page, st, rows, go, nested
  local direct = (want or "") ~= ""
  local wanted = want ~= "" and want or settings_page.last_tab or "appearance"
  local function close()
    for _, event in ipairs({ paste_event, mouse_event }) do bone.off(event) end
    paste_event, mouse_event = nil, nil
    page.leave()
    st.closed = true
    bone.ui.close(id)
    shown = nil
    if keep then keep() end
  end
  page = settings_page.new(want, {
    scope = "tui",
    group = place,
    hide = function(name) return GROUPS[math.floor(place(name) / 100)].view ~= st.view end,
    extra = function() return {} end,
    changed = function()
      if id then bone.ui.update(id, {}) end
    end,
    go = function(to) go(to) end,
    reopen = function(to)
      local after = keep
      keep = nil
      close()
      M.open(to, after)
    end,
    close = close,
  })
  st, rows = page.st, page.rows

  local function tab_index(name)
    for i, t in ipairs(st.tabs) do if t.name == name then return i end end
  end

  local function items()
    local out = {}
    for _, group in ipairs(settings_page.nav()) do
      for i = 2, #group do
        if not group[i].tab or tab_index(group[i].tab) then out[#out + 1] = group[i] end
      end
    end
    return out
  end

  local function current_item()
    for _, it in ipairs(items()) do if it.id == st.view then return it end end
    return { label = st.tabs[st.tab].title, desc = "" }
  end

  function go(to, with)
    page.leave()
    st.view, st.arg, st.installed = to, with, to == "plugins"
    st.edit, st.note, st.ask = nil, nil, nil
    st.query, st.search, st.sel = "", false, 1
    local tab = current_item().tab
    st.tab = tab and tab_index(tab) or 1
    rows()
  end

  for _, it in ipairs(items()) do
    if it.id == wanted or it.label:lower() == wanted:lower() or st.tab > 1 and it.tab == st.tabs[st.tab].name then st.view = it.id end
  end
  if not st.view then st.view = st.tab > st.fixed and "plugins" or "appearance" end
  if st.tab == 1 and current_item().tab then st.tab = tab_index(current_item().tab) end
  st.installed, st.arg = st.view == "plugins", arg
  local function choose(name)
    for i, r in ipairs(name and rows() or {}) do
      if r.name == name and r.pane == "main" then
        st.sel = i
        r.select()
      end
    end
  end
  choose(option)

  st.side = not direct

  function nested(list)
    return st.host and st.page_view.doc ~= nil or (list[st.sel] or {}).pane == "detail"
      or not st.host and st.installed and st.tab > st.fixed
  end

  local function search_line(placeholder)
    if st.search or st.query ~= "" then
      return { { "/ ", "Primary" }, { st.query, "Normal" }, { st.search and "▏" or "", "Primary" } }
    end
    return { { "/ " .. (placeholder or "Search"), "Dim" } }
  end

  local function draw_nav(w, room)
    local studio = require("bone.studio")
    local inner = math.max(0, w - 4)
    local function side(left, right, card)
      local line = { { "  ", "StudioSide" } }
      for _, s in ipairs(ends(left, right or {}, inner)) do line[#line + 1] = { s[1], card or SIDE[s[2]] or s[2] } end
      line[#line + 1] = { "  ", "StudioSide" }
      return line
    end
    studio.side_colors()
    local head = {}
    if room >= 12 then
      local tabs, underline = studio.tabs(w)
      tabs.tabs, underline.tabs = true, true
      head = { side({}), tabs, underline, side({}) }
    end
    local typing = not (st.host and st.page_view.search) and (st.search or st.query ~= "")
    head[#head + 1] = side(typing and { { "⌕ ", "Primary" }, { st.query, "Normal" }, { st.search and "▏" or "", "Primary" } } or { { "⌕ search", "Dim" } })
    room = math.max(1, room - #head)
    local function build(spaced)
      local out, at = {}, 1
      for _, group in ipairs(settings_page.nav()) do
        if spaced then out[#out + 1] = { { ("─"):rep(w), "StudioSideRule" } } end
        if group[1] ~= "" then out[#out + 1] = side({ { group[1]:upper(), "Dim" } }) end
        for i = 2, #group do
          local it = group[i]
          if not it.tab or tab_index(it.tab) then
            local on, badge = it.id == st.view, it.badge and it.badge()
            local line = side({ { "  " .. it.label, on and "Primary" or "Normal" } }, badge and { { tostring(badge), "Dim" } }, on and st.side and "StudioSideCard")
            line.nav = it.id
            out[#out + 1] = line
            if on then at = #out end
          end
        end
      end
      return out, at
    end
    local list, at = build(true)
    if #list + 2 <= room then
      head[#head + 1] = side({ { st.side and "↵ open · / search" or "", "Dim" } })
      head[#head + 1] = side({ { st.side and "esc close" or "", "Dim" } })
      room = room - 2
    elseif #list > room then
      list, at = build(false)
    end
    local first = math.max(1, math.min(at - math.floor(room / 2), #list - room + 1))
    for i = first, first + room - 1 do head[#head + 1] = list[i] or side({}) end
    return head
  end

  local function lead_of(r, i)
    if i == st.sel and not st.side and (st.lit or not st.host) then return { "› ", "Primary" }, true end
    local current = not st.side and r.current and r.pane ~= "detail" and (st.list[st.sel] or {}).pane == "detail"
    return { current and "› " or "  ", "Dim" }, false
  end

  local function beside(left, right, w, at)
    local gap = #right > 0 and not right[1][1]:find("^ ") and 1 or 0
    if spans_width(left) + gap + spans_width(right) <= w then return { at and near(left, right, w, math.max(at, spans_width(left) + gap)) or ends(left, right, w) } end
    if #right < 2 or spans_width(right) <= (level == 1 and 12 or 4) then
      table.insert(right, 1, { " ", "Normal" })
      return { ends(left, right, w) }
    end
    table.insert(right, 1, { "  ", "Normal" })
    return { fit(left, w), fit(right, w) }
  end

  local function draw_item(r, i, w, column, wrap, at)
    local lead, on = lead_of(r, i)
    local label = { r.label, r.danger and "ErrorMsg" or r.solid and "Primary" or "Normal" }
    local aside = r.icon or r.term or r.keys
    if (aside or r.field or on and st.edit) and not r.meter then label[1] = label[1] .. (" "):rep(math.max(2, (r.field and at or column) - width(r.label))) end
    local left, right = { lead, label }, {}
    if r.tick ~= nil then table.insert(left, 2, r.tick and { "■ ", "Primary" } or { "□ ", "Dim" }) end
    if on and st.edit then
      local text, room = st.edit:gsub("\n", "↵"), math.max(1, w - width(label[1]) - 4)
      while width(text) > room do text = text:gsub("^[%z\1-\127\194-\244][\128-\191]*", "") end
      left[#left + 1] = { text, "Normal" }
      left[#left + 1] = { "▏", "Primary" }
    elseif r.field then
      local value = tostring(r.value or ""):gsub("%s*\n%s*", " ")
      left[#left + 1] = { value ~= "" and value or (r.empty or "None"):sub(1, 1):lower() .. (r.empty or "None"):sub(2), value ~= "" and "Normal" or "Dim" }
    else
      if aside and not r.meter and (wrap ~= false or width(label[1]) + width(r.desc) + spans_width(value_of(r, st, w)) + 3 <= w) then left[#left + 1] = { r.desc, r.bad and "ErrorMsg" or on and "Normal" or "Dim" } end
      if r.meter then table.insert(left, 2, { "■ ", charts.hl(r.meter.color) }) end
      right = r.icon and r.detail and r.value == nil and not r.button and not r.right and {} or value_of(r, st, w - math.max(at or 0, width(label[1])) - 5)
      wrap = wrap and not aside and #right == 0 and width(label[1]) + width(r.desc) + 5 > w
      if #right > 0 then table.insert(right, 1, { "  ", "Normal" })
      elseif not aside and not wrap and r.desc ~= "" then
        right[1] = { truncate(r.desc, math.max(1, w - math.max(at or 0, width(label[1]) + 2) - 3)), r.bad and "ErrorMsg" or "Dim" }
        if at then table.insert(right, 1, { "  ", "Normal" }) end
      end
      right[#right + 1] = { " ", "Normal" }
    end
    local out = beside(left, right, w, not aside and not r.meter and (r.figure == "✓" and 0 or at) or nil)
    if on then
      for _, line in ipairs(out) do
        for _, s in ipairs(line) do s[2] = selected_hl(s[2]) end
      end
    end
    if wrap == true and r.desc ~= "" then
      for _, more in ipairs(bone.text.wrap({ { r.desc, r.bad and "ErrorMsg" or "Dim" } }, math.max(1, w - 4))) do
        table.insert(more, 1, { "  ", "Dim" })
        out[#out + 1] = more
      end
    end
    return out, not r.field and r.desc ~= "" and (not aside or width(label[1]) + width(r.desc) + spans_width(right) + 2 > w)
  end

  local function draw_row(r, i, w, at)
    local lead, on = lead_of(r, i)
    local label = label_of(r)
    local room = w - math.max(at or 0, width(label)) - 5
    local right
    if on and st.edit then
      local text = r.type == "secret" and ("•"):rep(#st.edit) or st.edit
      while width(text) > math.max(1, room - 1) do text = text:gsub("^[%z\1-\127\194-\244][\128-\191]*", "") end
      right = { { text, "Normal" }, { "▏", "Primary" } }
    else
      right = value_of(r, st, room)
    end
    local note, note_hl = note_of(r)
    local left = { lead, { label, "Normal" } }
    right[#right + 1] = { " ", "Normal" }
    local out, short = beside(left, right, w, at and at + 2), false
    if r.plain then
      short = false
    elseif level == 1 or r.kind == "pfield" then
      short = note ~= ""
    else
      for _, more in ipairs(note ~= "" and bone.text.wrap({ { note, note_hl } }, math.max(1, w - 4)) or {}) do
        table.insert(more, 1, { "  ", "Dim" })
        out[#out + 1] = fit(more, w)
      end
    end
    if on then
      for _, line in ipairs(out) do
        for _, s in ipairs(line) do s[2] = selected_hl(s[2]) end
      end
    end
    return out, short
  end

  local function heading_of(r)
    if r.kind == "option" and r.group then return GROUPS[math.floor(r.group / 100)][1] end
  end

  local function in_chin(r)
    return r.kind ~= "header" and not (r.error or r.bad or r.icon or r.term or r.keys or r.meter or r.field)
  end

  local function draw_list(order, list, w, room, detail, chin)
    local columns, at = 0, nil
    for _, i in ipairs(order) do
      local r = list[i]
      if detail ~= false and r and r.kind ~= "header" and not (r.icon or r.term or r.keys or r.meter) then
        at = math.max(at or 0, math.min(width(label_of(r)) + 3, math.max(math.floor(w * 0.6), chin and w - 16 or 0)))
      end
      if st.host and r and (r.icon or r.field or r.term or r.keys) then
        columns = math.max(columns, math.min(width(r.label) + (r.field and 3 or 4), math.floor(w * 0.4)))
      end
    end
    if detail == nil then hits.at = at end
    if chin then hits.detail_at = at end
    local function build()
      local lines, first, last, mark, cut = {}, nil, nil, nil, false
      local before, gap
      for _, i in ipairs(order) do
        local r = type(i) == "table" and i or list[i]
        local heading = r.kind == "header" and not r.chart and not r.empty and not r.text and r.label or heading_of(r)
        if heading and heading ~= before then
          if #lines > 0 and #lines[#lines] > 0 then lines[#lines + 1] = {} end
          lines[#lines + 1] = { { truncate(r.named and heading or heading:upper(), w), r.named and "MdBold" or "Dim" } }
        end
        before = heading or before
        if gap and not heading and not r.text then lines[#lines + 1] = {} end
        gap = r.named or r.text
        if r.chart then
          for _, line in ipairs(charts.lines(r.chart, w)) do lines[#lines + 1] = line end
        elseif r.text then
          for _, line in ipairs(bone.text.wrap({ { r.label, "Dim" } }, math.max(1, w - 4))) do
            table.insert(line, 1, { "  ", "Dim" })
            lines[#lines + 1] = line
          end
        elseif r.empty and r.kind == "header" then
          lines[#lines + 1] = { { "  " .. truncate(r.label, w - 2), "Dim" } }
        elseif r.kind ~= "header" then
          local drawn, short
          if chin and in_chin(r) then r = setmetatable({ desc = "", plain = true }, { __index = r }) end
          if r.kind == "item" then drawn, short = draw_item(r, i, w, columns, detail, at) else drawn, short = draw_row(r, i, w, at) end
          if i == st.sel then first, last, cut = #lines + 1, #lines + #drawn, short and (detail == nil or r.kind == "pfield") and (not st.host or st.lit) end
          if r.current then mark = #lines + 1 end
          for _, line in ipairs(drawn) do
            line.row = i
            lines[#lines + 1] = line
          end
          if level == 3 and i < #list then lines[#lines + 1] = {} end
        end
      end
      return lines, first or mark or 1, last or mark or 1, cut
    end
    local lines, first, last, cut
    if detail ~= nil or st.host then
      level = detail and 2 or 1
      lines, first, last, cut = build()
    elseif st.query == "" then
      level = 4
      repeat
        level = level - 1
        lines, first, last, cut = build()
      until #lines <= room or level == 1
    else
      lines, first, last, cut = build()
    end
    local top = math.max(0, last - room)
    if first <= 3 then top = math.max(0, math.min(top, first - 1)) end
    if st.host and not st.lit then top = 0 end
    local out, from, to = {}, nil, nil
    for n = top + 1, math.min(#lines, top + room) do
      out[#out + 1] = lines[n]
      if lines[n].row then
        from = from or lines[n].row
        to = lines[n].row
      end
    end
    return out, #lines > room and from and ("%d–%d of %d"):format(from, to, #list) or "", cut
  end

  local function draw_split(list, w, room)
    local lw = math.max(22, math.min(34, math.floor(w * 0.38)))
    local rw = math.max(1, w - lw - 3)
    local source = st.detail.row
    local main, detail = {}, { { kind = "header", named = true, label = st.detail.title or source and label_of(source) or "" } }
    local chin = st.view ~= "catalog"
    local about = source and note_of(source) or table.concat({ st.detail.subtitle, st.detail.note }, " · ")
    local text, titled = {}, false
    if chin and source and source.kind ~= "provider" and not source.error and about ~= "" then text[1], about = about, "" end
    if about ~= "" then detail[2] = { kind = "header", label = about, text = true } end
    for i, r in ipairs(list) do
      titled = titled or r.pane == "detail" and r.kind == "header" and not r.text
      if chin and r.text and r.pane == "detail" and not titled then
        text[#text + 1] = r.label
      else
        local column = r.pane == "detail" and detail or main
        column[#column + 1] = i
      end
    end
    if st.side and rw < 16 and #main > 0 then return (draw_list(main, list, w, room, false)) end
    local foot = {}
    if chin then
      local function wrapped(words) return words ~= "" and bone.text.wrap({ { words, "Normal" } }, math.max(1, math.min(w - 4, 100))) or {} end
      local row, tall = list[st.sel] or {}, 0
      local inside = row.pane == "detail"
      local note = inside and in_chin(row) and note_of(row) or ""
      local first = true
      for i, r in ipairs(list) do first = first and (i >= st.sel or r.pane ~= "detail" or r.kind == "header") end
      foot = wrapped(note == "" and first and table.concat(text, " ") or note)
      for _, r in ipairs(inside and list or {}) do
        if r.pane == "detail" and in_chin(r) then tall = math.max(tall, #wrapped((note_of(r)))) end
      end
      tall = math.min(math.max(tall, #foot), math.max(1, math.floor(room * 0.4)))
      if #foot > tall then table.insert(foot[tall], { " …", "Dim" }) end
      for n = #foot, tall + 1, -1 do foot[n] = nil end
      for n = 1, tall do
        foot[n] = foot[n] or {}
        table.insert(foot[n], 1, { "  ", "Normal" })
      end
      if tall > 0 then table.insert(foot, 1, { { ("─"):rep(w), "PopupBorder" } }) end
      room = room - #foot
    end
    local left = #main > 0 and draw_list(main, list, lw, room, false) or { { { st.query ~= "" and "  No matches" or "  Nothing here", "Dim" } } }
    local right, _, cut = draw_list(detail, list, rw, room, true, chin)
    local out = {}
    for n = 1, room do
      local line = fit(left[n] or {}, lw)
      line[#line + 1] = { " │ ", "PopupBorder" }
      for _, span in ipairs(fit(right[n] or {}, rw)) do line[#line + 1] = span end
      line.row, line.detail = left[n] and left[n].row, right[n] and right[n].row
      out[n] = line
    end
    for _, line in ipairs(foot) do out[#out + 1] = line end
    return out, lw, cut and not chin
  end

  local read
  local function draw_doc(doc, w, room)
    if not read or read.text ~= doc.text or read.width ~= w then
      read = { text = doc.text, width = w, lines = bone.ui.markdown(doc.text, w - 1, "") }
    end
    local lines, out = read.lines, {}
    st.scroll = math.max(0, math.min(st.scroll or 0, #lines - room))
    for i = st.scroll + 1, math.min(#lines, st.scroll + room) do
      out[#out + 1] = type(lines[i]) == "string" and { { lines[i], "Normal" } } or lines[i]
    end
    return out, #lines > room and ("%d–%d of %d"):format(st.scroll + 1, st.scroll + #out, #lines) or ""
  end

  local function status(row, cut, w)
    if st.ask and st.ask.enter then
      local full = st.ask.text .. " · enter " .. st.ask.enter .. " · esc cancel"
      st.ask.one_line = width(full) <= w
      return { { st.ask.one_line and full or st.ask.text, "WarningMsg" } }
    elseif st.ask then
      return { { st.ask.text, "WarningMsg" } }
    elseif st.note then
      local bad = st.note[2] == "ErrorMsg"
      return { { (bad and "error: " or "") .. tostring(st.note[1]), bad and "ErrorMsg" or "Normal" } }
    elseif st.host and st.page_view and st.page_view.note then
      local note = st.page_view.note
      return { { note.text, note.bad and "ErrorMsg" or "Dim" } }
    end
    return row and cut and { { (note_of(row)), "Dim" } } or {}
  end

  local function render(ctx)
    if not (bone.hl.get("Primary") or {}).fg then bone.hl.set("Primary", bone.hl.get("Accent") or {}) end
    local full = math.max(ctx.width, 12)
    local h = math.max(ctx.height or 24, 7) - 2
    local nav_w = require("bone.studio").side_width(full)
    local beside_w = full - nav_w - 5
    local list = rows()
    st.sel = math.max(1, math.min(st.sel, math.max(#list, 1)))
    st.list = list
    local tab, here, view = st.tabs[st.tab], current_item(), st.host and st.page_view or {}
    local split = st.detail ~= nil and (st.host or st.panes) and not view.doc
    local wide = beside_w >= (split and SPLIT_PAGE or PAGE) or st.side and beside_w >= (SPLIT_PEEK[st.view] or PEEK)
    if st.screen and not st.side then wide = beside_w >= 112 end
    local left = wide and nav_w + 1 or 0
    local w = st.screen and full - left or math.min(COLUMN, full - left)
    local page_w = w - 4

    if st.side and not wide then
      local nav = draw_nav(full, h + 1)
      hits = { side = full, nav = nav, value = full }
      nav[#nav + 1] = fit(hint_spans(hints(st, tab, nil, false, direct), full), full)
      return nav
    end

    local out, list_w = {}, nil
    hits = {}
    if st.screen then
      for _, line in ipairs(st.screen.lines({ width = page_w + 1, height = h - 2 })) do
        local first = line[1]
        if first and first.fill then
          line = { { first.fill:rep(page_w), first.hl } }
        elseif first and first[1]:find("^─") then
          line = { { ("─"):rep(page_w), first[2] } }
        elseif first and first[1]:sub(1, 1) == " " then
          line = { { first[1]:sub(2), first[2] }, unpack(line, 2) }
        end
        out[#out + 1] = fit(line, page_w)
      end
      out[#out + 1] = fit(status(nil, false, page_w), page_w)
      out[#out + 1] = fit(hint_spans(hints(st, tab, nil, false, direct), page_w), page_w)
    else
      local head = {}
      local sub = view.doc and view.doc.title or st.installed and tab.page and tab.title
      if sub then
        head[1] = { here.label .. " › ", "Dim" }
      end
      head[#head + 1] = { sub or view.title or here.label, "MdBold" }
      local about = not sub and (view.subtitle or here.desc) or sub and tab.page and type(tab.page.desc) == "string" and tab.page.desc or ""
      local choice = {}
      for i, name in ipairs(view.tabs and view.tabs.items or {}) do
        choice[#choice + 1] = { " " .. name .. " ", i == view.tabs.on and "Selection" or "Dim" }
      end
      local head_at = #out + 1
      out[head_at] = {}
      if about ~= "" and h >= 14 then
        if view.chip and width(about) + 2 + width(view.chip) > page_w then out[#out + 1] = fit({ { view.chip, "Normal" } }, page_w)
        else out[#out + 1] = near({ { about .. "   ", "Dim" } }, view.chip and { { view.chip, "Normal" } } or {}, page_w) end
      end
      if h >= 12 or st.search or st.query ~= "" then
        out[#out + 1] = fit((view.search or not wide and (st.search or st.query ~= "")) and search_line(view.search) or {}, page_w)
        if view.search and h >= 20 then out[#out + 1] = fit({}, page_w) end
      end

      local room = math.max(1, h - #out - (h >= 12 and 3 or 2))
      local body, count, cut
      if split then
        body, list_w, cut = draw_split(list, page_w, room)
      elseif view.doc then
        body, count = draw_doc(view.doc, page_w, room)
      elseif tab.name == "providers" and not st.providers then
        body = { { { "  Loading…", "Dim" } } }
      elseif #list == 0 then
        body = { { { st.query ~= "" and "  No matches" or tab.name == "plugins" and "  No plugins in ~/.bone/plugins" or "  Nothing to set here", "Dim" } } }
      else
        local order = {}
        for i in ipairs(list) do order[i] = i end
        body, count, cut = draw_list(order, list, page_w, room)
      end
      head[#head + 1] = { "   ", "Dim" }
      out[head_at] = near(head, #choice > 0 and choice or { { count or "", "Dim" } }, page_w)
      for i = 1, room do
        local line = body[i] or {}
        out[#out + 1] = fit(line, page_w)
        hits[#out + 1] = { row = line.row, detail = line.detail }
      end
      if h >= 12 then out[#out + 1] = fit({}, page_w) end
      out[#out + 1] = fit(status(list[st.sel], cut, page_w), page_w)
      out[#out + 1] = fit(hint_spans(hints(st, tab, list[st.sel], nested(list), direct), page_w), page_w)
    end
    hits.side, hits.left, hits.right = left, left, left + w
    hits.split = list_w and left + list_w + 3
    hits.value = hits.split and hits.split - 8 or hits.at and left + hits.at + 3 or left + w - 14
    local lines = bone.ui.box(out, { title = "Settings", width = w, flat = true })
    if wide then
      hits.nav = draw_nav(nav_w, #lines)
      for i, line in ipairs(lines) do
        local joined = {}
        for _, s in ipairs(hits.nav[i] or {}) do joined[#joined + 1] = s end
        joined[#joined + 1] = { "│", st.side and "WinSeparatorFocus" or "WinSeparator" }
        for _, s in ipairs(line) do joined[#joined + 1] = s end
        joined[#joined + 1] = { (" "):rep(full - left - w), "Normal" }
        for k = 1, math.max(#line, #joined) do line[k] = joined[k] end
      end
    end
    return lines
  end

  local function to_side()
    st.side, direct = true, false
  end

  local function step_in()
    local row = rows()[st.sel]
    if not (st.detail and (st.host or st.panes)) or (row or {}).pane == "detail" then return false end
    local was = st.sel
    page.into_detail()
    return st.sel ~= was
  end

  local function step_back()
    if nested(rows()) then page.on_key("esc") else to_side() end
  end

  local function search()
    if st.host and not st.page_view.search then return require("bone.settings_search").open() end
    st.side = false
    page.on_key("/")
  end

  local function side_key(k)
    local all, at = items(), 1
    for i, it in ipairs(all) do if it.id == st.view then at = i end end
    if STEPS[k] then
      local to = math.max(1, math.min(#all, at + STEPS[k]))
      if to ~= at then go(all[to].id) end
    elseif k == "right" or k == "enter" or k == "tab" then
      st.side = false
    elseif k == "/" then
      search()
    elseif k == "esc" or k == "q" or k == "ctrl+c" then
      close()
    end
    return true
  end

  local function on_key(k)
    if st.edit or st.ask or st.search then return page.on_key(k) end
    if st.side then return side_key(k) end
    if st.screen and (st.screen.editing and st.screen.editing() or k ~= "left" and k ~= "right" and k ~= "esc" and k ~= "q" and k ~= "/") then
      return page.on_key(k)
    end
    if k == "left" or k == "shift+tab" or k == "backtab" then
      step_back()
    elseif k == "right" then
      step_in()
    elseif st.host and st.host.on_key and st.host.on_key(k) then
      return true
    elseif k == "tab" then
      if not step_in() then to_side() end
    elseif k == "/" then
      search()
    elseif (k == "esc" or k == "q") and st.query == "" and not nested(rows()) then
      if k == "esc" and not direct then to_side() else close() end
    else
      return page.on_key(k)
    end
    return true
  end

  id = bone.ui.popup({ lines = render, on_key = on_key, anchor = "screen", screen = true })
  shown = { id = id, close = close, go = function(to, with, name)
    for _, it in ipairs(items()) do
      if it.id == to then
        go(to, with)
        choose(name)
        st.side, direct = false, true
        bone.ui.update(id, {})
        return true
      end
    end
  end }
  paste_event = bone.on("paste", function(ev)
    if ev.context == "popup" then
      page.paste(ev.text)
    end
  end)
  mouse_event = bone.on("mouse", function(ev)
    if ev.popup ~= id or ev.action ~= "down" or ev.button ~= "left" or st.edit or st.ask then return end
    if ev.popup_col <= hits.side then
      local line = hits.nav[ev.popup_row] or {}
      if line.tabs then
        local tab = require("bone.studio").tab_at(ev.popup_col)
        if tab == "config" then return true end
        close()
        require("bone.studio").show_side(tab)
        return true
      end
      if not line.nav then return end
      go(line.nav)
      to_side()
      bone.ui.update(id, {})
      return true
    end
    local hit = hits[ev.popup_row - 1] or st.screen and {}
    if not hit or ev.popup_col <= hits.left or ev.popup_col > hits.right then return end
    if st.screen then
      st.side = false
      if st.screen.click then st.screen.click(ev.popup_row - 2, ev.popup_col - 1 - hits.left) end
    else
      local at = hits.split and ev.popup_col > hits.split and "detail" or "row"
      if not hit[at] then return end
      local again = st.sel == hit[at] and not st.side
      st.side, st.sel, st.note = false, hit[at], nil
      local row = rows()[hit[at]]
      local on_value = at == "row" and ev.popup_col >= hits.value and row.kind ~= "provider" and row.kind ~= "new"
      if row.select then row.select() end
      if at == "detail" and hits.detail_at and ev.popup_col < hits.split + hits.detail_at + 3 and in_chin(row) and not row.press and (row.type or "nil") ~= "nil" then
        bone.ui.update(id, {})
        return true
      end
      if row.tick ~= nil and at == "row" and ev.popup_col <= hits.left + 6 then
        page.on_key("space")
      elseif again or on_value or not row.select and row.kind ~= "paction" then
        page.activate(row, on_value and (row.kind == "tool" or row.kind == "plugin"))
      end
    end
    bone.ui.update(id, {})
    return true
  end)
  return id
end

function M.close()
  if shown then shown.close() end
end

return M
