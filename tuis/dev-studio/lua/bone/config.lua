local M = {}

local width, truncate = bone.text.width, bone.text.truncate
local WIDE, NAV = 84, 27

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

local LABELS = { timeoutlen = "Key sequence timeout", colorscheme = "Colour scheme" }

local function capital(s)
  s = tostring(s)
  return s:sub(1, 1):upper() .. s:sub(2)
end

local function label_of(r)
  if r.kind == "provider" then return require("bone.models").title(r.name) end
  if r.kind == "tool" or r.kind == "hook" or r.kind == "item" then return r.label end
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
  return { { m.value .. "  ", "Normal" }, { ("%3d%%  "):format(math.floor(m.part * 100 + 0.5)), "Dim" },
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
    return row.current and { { "✓ In use", "Primary" } } or {}
  elseif row.kind == "page" then
    return { { "›", "Dim" } }
  elseif row.kind == "tool" then
    return switch(row.on)
  elseif row.kind == "plugin" then
    local out = switch(row.on)
    if not st.host then out[#out + 1] = { row.page and "  ›" or "   ", "Dim" } end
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
  elseif row.type == "secret" and st.prov and st.prov.new and v ~= "" then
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

local MOVE, SEARCH, TAB, CLOSE = { "↑↓", "move" }, { "/", "search" }, { "tab", "section" }, { "esc", "close" }
local HINTS = {
  providers = { MOVE, SEARCH, { "enter", "use" }, { "e", "edit" }, { "a", "add" }, { "d", "delete" }, TAB, CLOSE },
  plugins = { MOVE, SEARCH, { "enter", "settings" }, { "space", "on/off" }, TAB, CLOSE },
  tools = { MOVE, SEARCH, { "space", "on/off" }, TAB, CLOSE },
  hooks = { MOVE, SEARCH, TAB, CLOSE },
  general = { MOVE, SEARCH, { "enter", "change" }, { "r", "reset" }, TAB, CLOSE },
}

local function hints(st, tab, row)
  if st.ask and st.ask.enter then
    return st.ask.one_line and {} or { { "enter", st.ask.enter }, { "esc", "cancel" } }
  elseif st.ask then
    return { { "y", "yes" }, { "n/esc", "no" } }
  elseif st.search then
    return { MOVE, { "enter", "choose" }, { "esc", "clear" } }
  elseif st.edit then
    if row and row.multiline then return { { "enter", "new line" }, { "ctrl+s", "save" }, { "esc", "cancel" } } end
    return { { "enter", "save" }, { "esc", "cancel" } }
  end
  if st.host then
    local view, out, deep = st.page_view or {}, { MOVE }, row and row.pane == "detail"
    if view.doc then return { { "↑↓", "scroll" }, { "esc", "back" } } end
    if view.search then out[#out + 1] = SEARCH end
    for _, hint in ipairs(view.hints or {}) do out[#out + 1] = hint end
    if row and (row.press or row.detail or row.set or row.path or row.kind == "plugin") then
      out[#out + 1] = { "enter", (row.detail or row.set or row.path) and "edit" or "open" }
    end
    if row and (type(row.value) == "boolean" or row.kind == "plugin") then out[#out + 1] = { "space", "on/off" } end
    if row and row.clear and (row.value or "") ~= "" then out[#out + 1] = { "x", "default" } end
    if view.action and view.action.hint then out[#out + 1] = { view.action.key, view.action.hint } end
    for _, r in ipairs(st.list or {}) do
      if r.key and r.hint then out[#out + 1] = { r.key, r.hint } end
    end
    if row and (row.type == "integer" or row.type == "number") then out[#out + 1] = { "-/+", "step" } end
    out[#out + 1] = TAB
    out[#out + 1] = deep and { "esc", "back" } or CLOSE
    return out
  end
  local out = { unpack(HINTS[tab.name] or {}) }
  if tab.page or st.prov then
    out = { MOVE, SEARCH, { "enter", "change" }, { "r", st.prov and "reset to core.lua" or "reset" }, { "esc", "back" } }
  end
  if row and row.kind ~= "pfield" and (row.type == "integer" or row.type == "number") then
    table.insert(out, math.min(4, #out), { "-/+", "step" })
  end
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
    if not want or shown.go(want, arg) then return shown.id end
    shown.close()
  end
  local id, paste_event, mouse_event
  local hits, level = {}, 1
  local page, st, rows, go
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
    st.edit, st.note, st.prov, st.ask = nil, nil, nil, nil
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
  if option then
    for i, r in ipairs(rows()) do
      if r.name == option then st.sel = i end
    end
  end

  local function search_line(placeholder)
    if st.search or st.query ~= "" then
      return { { "/ ", "Primary" }, { st.query, "Normal" }, { st.search and "▏" or "", "Primary" } }
    end
    return { { "/ " .. (placeholder or "Search"), "Dim" } }
  end

  local function draw_nav(room)
    local function build(spaced)
      local out, at = { st.host and st.page_view.search and {} or search_line() }, 1
      for _, group in ipairs(settings_page.nav()) do
        if spaced then out[#out + 1] = {} end
        if group[1] ~= "" then out[#out + 1] = { { group[1], "Primary" } } end
        for i = 2, #group do
          local it = group[i]
          if not it.tab or tab_index(it.tab) then
            local on, badge = it.id == st.view, it.badge and it.badge()
            local line = ends({ { on and "› " or "  ", "Primary" }, { it.label, on and "MdBold" or "Dim" } },
              badge and { { tostring(badge) .. " ", "Primary" } } or {}, NAV)
            line.nav = it.id
            out[#out + 1] = line
            if on then at = #out end
          end
        end
      end
      return out, at
    end
    local out, at = build(true)
    if #out > room then out, at = build(false) end
    if #out <= room then return out end
    local cut = { out[1] }
    local first = math.max(2, math.min(at - math.floor(room / 2), #out - room + 2))
    for i = first, first + room - 2 do cut[#cut + 1] = out[i] end
    return cut
  end

  local function draw_tabs(w)
    local all, at = items(), 1
    for i, it in ipairs(all) do if it.id == st.view then at = i end end
    local first, last, used = at, at, width(all[at].label)
    while true do
      local after, before = all[last + 1], all[first - 1]
      if after and used + 3 + width(after.label) <= w then
        last, used = last + 1, used + 3 + width(after.label)
      elseif before and used + 3 + width(before.label) <= w then
        first, used = first - 1, used + 3 + width(before.label)
      else
        break
      end
    end
    local line = {}
    for i = first, last do line[#line + 1] = { all[i].label .. (i < last and "   " or ""), i == at and "Primary" or "Dim" } end
    return { line }
  end

  local function draw_item(r, i, w, column)
    local on = i == st.sel and st.lit
    local lead = { (on or r.current and st.list[st.sel].pane == "detail") and "› " or "  ", "Primary" }
    local label = { r.label, r.danger and "ErrorMsg" or "Normal" }
    local aside = r.icon or r.term or r.keys
    if (aside or r.field or on and st.edit) and not r.meter then label[1] = label[1] .. (" "):rep(math.max(2, column - width(r.label))) end
    local left, right = { lead, label }, {}
    if on and st.edit then
      local text, room = st.edit:gsub("\n", "↵"), math.max(1, w - width(label[1]) - 4)
      while width(text) > room do text = text:gsub("^[%z\1-\127\194-\244][\128-\191]*", "") end
      left[#left + 1] = { text, "Normal" }
      left[#left + 1] = { "▏", "Primary" }
    elseif r.field then
      local value = tostring(r.value or ""):gsub("%s*\n%s*", " ")
      left[#left + 1] = { value ~= "" and value or (r.empty or "None"):sub(1, 1):lower() .. (r.empty or "None"):sub(2), value ~= "" and "Normal" or "Dim" }
    else
      if aside and not r.meter then left[#left + 1] = { r.desc, r.bad and "ErrorMsg" or on and "Normal" or "Dim" } end
      if r.meter then table.insert(left, 2, { "■ ", charts.hl(r.meter.color) }) end
      right = r.icon and r.detail and r.value == nil and not r.button and not r.right and {} or value_of(r, st, w - width(label[1]) - 5)
      if #right > 0 then table.insert(right, 1, { "  ", "Normal" })
      elseif not aside and r.desc ~= "" then
        right[1] = { truncate(r.desc, math.max(1, w - width(label[1]) - 5)), r.bad and "ErrorMsg" or "Dim" }
      end
      right[#right + 1] = { " ", "Normal" }
    end
    local line = ends(left, right, w)
    if on then
      for _, s in ipairs(line) do s[2] = selected_hl(s[2]) end
    end
    return { line }, not r.field and r.desc ~= "" and (not aside or width(label[1]) + width(r.desc) + spans_width(right) + 2 > w)
  end

  local function ordered(list)
    local out, detail, current, deep = {}, {}, nil, (list[st.sel] or {}).pane == "detail"
    for i, r in ipairs(list) do
      if r.pane == "detail" then
        if not r.quiet or deep then detail[#detail + 1] = i end
      else
        out[#out + 1] = i
        if r.current then current = #out end
      end
    end
    if #detail == 0 then return out end
    local at = (current or #out) + 1
    while out[at] and list[out[at]].kind ~= "header" do at = at + 1 end
    local title, first = st.detail.title .. (st.detail.subtitle and st.detail.note and " · " .. st.detail.note or ""), list[detail[1]]
    if first.kind == "header" and not first.empty and not first.text and first.label ~= "" then
      title = title .. " · " .. first.label
      table.remove(detail, 1)
    end
    table.insert(out, at, title)
    for n, i in ipairs(detail) do table.insert(out, at + n, i) end
    return out
  end

  local function draw_row(r, i, w)
    local on = i == st.sel
    local label = label_of(r)
    local room = w - width(label) - 5
    local right
    if on and st.edit then
      local text = r.type == "secret" and ("•"):rep(#st.edit) or st.edit
      while width(text) > math.max(1, room - 1) do text = text:gsub("^[%z\1-\127\194-\244][\128-\191]*", "") end
      right = { { text, "Normal" }, { "▏", "Primary" } }
    else
      right = value_of(r, st, room)
    end
    local note, note_hl = note_of(r)
    local left = { { (on or st.host and r.current) and "› " or "  ", "Primary" }, { label, "Normal" } }
    right[#right + 1] = { " ", "Normal" }
    local out, short = {}, false
    if level == 1 then
      short = note ~= ""
      out[1] = ends(left, right, w)
    else
      out[1] = ends(left, right, w)
      if note ~= "" then out[2] = fit({ { "  " .. truncate(note, w - 4), note_hl } }, w) end
    end
    if on then
      for _, line in ipairs(out) do
        for _, s in ipairs(line) do s[2] = selected_hl(s[2]) end
      end
    end
    return out, short
  end

  local function heading_of(r)
    if r.kind == "option" and st.tab == 1 then return GROUPS[math.floor(r.group / 100)][1] end
  end

  local function draw_list(list, w, room)
    local order, columns = {}, { main = 0, detail = 0 }
    if st.host then
      order = ordered(list)
      for _, r in ipairs(list) do
        if r.icon or r.field or r.term or r.keys then
          columns[r.pane] = math.max(columns[r.pane], math.min(width(r.label) + (r.field and 3 or 4), math.floor(w * 0.4)))
        end
      end
    else
      for i in ipairs(list) do order[i] = i end
    end
    local function build()
      local lines, first, last, cut = {}, nil, nil, false
      local before
      for _, i in ipairs(order) do
        local r = type(i) == "string" and { kind = "header", label = i } or list[i]
        local heading = r.kind == "header" and not r.chart and not r.empty and not r.text and r.label or heading_of(r)
        if heading and heading ~= before then
          if #lines > 0 and #lines[#lines] > 0 then lines[#lines + 1] = {} end
          lines[#lines + 1] = { { heading, "Primary" } }
        end
        before = heading or before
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
          if r.kind == "item" then drawn, short = draw_item(r, i, w, columns[r.pane]) else drawn, short = draw_row(r, i, w) end
          if i == st.sel then first, last, cut = #lines + 1, #lines + #drawn, short and (not st.host or st.lit) end
          for _, line in ipairs(drawn) do
            line.item, line.row = i, i
            lines[#lines + 1] = line
          end
          if level == 3 and i < #list then lines[#lines + 1] = {} end
        end
      end
      return lines, first or 1, last or 1, cut
    end
    local lines, first, last, cut
    if st.host then
      level = 1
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
    local w = math.max(ctx.width, 12)
    local h = math.max(ctx.height or 24, 7) - 2
    local inner = w - 4
    local wide = w >= WIDE and h >= 12
    local page_w = wide and inner - NAV - 3 or inner
    local list = rows()
    st.sel = math.max(1, math.min(st.sel, math.max(#list, 1)))
    st.list = list
    local tab, here, view = st.tabs[st.tab], current_item(), st.host and st.page_view or {}

    local out = {}
    local head = {}
    local sub = view.doc and view.doc.title or st.installed and tab.page and tab.title or st.prov and (st.prov.new and "New provider" or require("bone.models").title(st.prov.name))
    if sub then
      head[1] = { here.label .. " › ", "Dim" }
    end
    head[#head + 1] = { sub or view.title or here.label, "MdBold" }
    local about = not sub and (view.subtitle or here.desc) or sub and tab.page and type(tab.page.desc) == "string" and tab.page.desc or ""
    local choice = {}
    for i, name in ipairs(view.tabs and view.tabs.items or {}) do
      choice[#choice + 1] = { " " .. name .. " ", i == view.tabs.on and "Selection" or "Dim" }
    end
    if not wide and h >= 12 then
      out = draw_tabs(inner)
      for i, line in ipairs(out) do out[i] = fit(line, inner) end
    end
    local head_at = #out + 1
    out[head_at] = {}
    if about ~= "" and h >= 14 then
      if view.chip and width(about) + 2 + width(view.chip) > page_w then out[#out + 1] = fit({ { view.chip, "Normal" } }, page_w)
      else out[#out + 1] = ends({ { about, "Dim" } }, view.chip and { { view.chip, "Normal" } } or {}, page_w) end
    end
    if h >= 12 or st.search or st.query ~= "" then
      out[#out + 1] = fit((view.search or not wide and (st.search or st.query ~= "")) and search_line(view.search) or {}, page_w)
      if view.search and h >= 20 then out[#out + 1] = fit({}, page_w) end
    end

    local room = math.max(1, h - #out - (h >= 12 and 3 or 2))
    local body, count, cut
    if view.doc then
      body, count = draw_doc(view.doc, page_w, room)
    elseif tab.name == "providers" and not st.providers then
      body = { { { "  Loading…", "Dim" } } }
    elseif #list == 0 then
      body = { { { st.query ~= "" and "  No matches" or tab.name == "plugins" and "  No plugins in ~/.bone/plugins" or "  Nothing to set here", "Dim" } } }
    else
      body, count, cut = draw_list(list, page_w, room)
    end
    out[head_at] = ends(head, #choice > 0 and choice or { { count or "", "Dim" } }, page_w)
    hits = {}
    for i = 1, room do
      local line = body[i] or {}
      out[#out + 1] = fit(line, page_w)
      hits[#out + 1] = { row = line.row }
    end
    if h >= 12 then out[#out + 1] = fit({}, page_w) end
    out[#out + 1] = fit(status(list[st.sel], cut, page_w), page_w)
    out[#out + 1] = fit(hint_spans(hints(st, tab, list[st.sel]), page_w), page_w)
    if wide then
      local nav = draw_nav(#out)
      for i, line in ipairs(out) do
        local side = nav[i] or {}
        local joined = fit(side, NAV)
        joined[#joined + 1] = { " │ ", "PopupBorder" }
        for _, s in ipairs(line) do joined[#joined + 1] = s end
        out[i] = joined
        hits[i + 1] = hits[i + 1] or {}
        hits[i + 1].nav = side.nav
      end
    end
    hits.side = wide and NAV + 4 or 0
    hits.value = w - 14
    return bone.ui.box(out, { title = "Settings", width = w })
  end

  local function on_key(k)
    if st.edit or st.ask or st.search or st.prov then return page.on_key(k) end
    if st.host and st.host.on_key and st.host.on_key(k) then return true end
    local by = (k == "tab" or k == "right") and 1 or (k == "shift+tab" or k == "backtab" or k == "left") and -1
    if by then
      local all, at = items(), 1
      for i, it in ipairs(all) do if it.id == st.view then at = i end end
      go(all[(at - 1 + by) % #all + 1].id)
      return true
    elseif (k == "esc" or k == "q") and st.query == "" and not st.host and not (st.installed and st.tab > st.fixed) then
      close()
      return true
    end
    return page.on_key(k)
  end

  id = bone.ui.popup({ lines = render, on_key = on_key, anchor = "screen", screen = true })
  shown = { id = id, close = close, go = function(to, with)
    for _, it in ipairs(items()) do
      if it.id == to then
        go(to, with)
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
    local hit = hits[ev.popup_row - 1]
    if not hit then return end
    if ev.popup_col <= hits.side then
      if not hit.nav then return end
      go(hit.nav)
    else
      if not hit.row then return end
      local again = st.sel == hit.row
      st.sel, st.note = hit.row, nil
      local row = rows()[hit.row]
      local switched = row.kind == "tool" or row.kind == "plugin" and ev.popup_col >= hits.value
      if row.select and not again then row.select()
      elseif row.kind ~= "provider" and row.kind ~= "paction" or again then page.activate(row, switched) end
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
