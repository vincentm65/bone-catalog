local M = {}

local width, truncate = bone.text.width, bone.text.truncate
local MAX_WIDTH, MAX_HEIGHT, WIDE, NAV = 116, 34, 84, 24

local GROUPS = {
  { "Look", "colorscheme" },
  { "Messages", "show_reasoning", "tool_detail", "tool_preview_lines", "diff_preview_lines" },
  { "Message box", "queue_mode", "prompt_max_height" },
  { "Input", "mouse", "timeoutlen" },
  { "Other" },
}
local PLACE = {}
for g, group in ipairs(GROUPS) do
  for i = 2, #group do PLACE[group[i]] = g * 100 + i end
end

local LABELS = { timeoutlen = "Key sequence timeout", colorscheme = "Colour scheme" }

local SECTIONS = {
  general = { "General", "How bone looks and behaves in the terminal." },
  providers = { "Models and providers", "The services bone can use, and the models each one offers." },
  plugins = { "Plugins", "What you have installed. /catalog finds more." },
  tools = { "Tools", "What the agent is allowed to use." },
  hooks = { "Hooks", "Lua that runs at set points in a chat." },
}

local COMPACTION = "How long chats are shortened to free up memory."

local function capital(s)
  s = tostring(s)
  return s:sub(1, 1):upper() .. s:sub(2)
end

local function label_of(r)
  if r.kind == "provider" then return require("bone.models").title(r.name) end
  if r.kind == "tool" or r.kind == "hook" then return r.label end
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

local function selected_groups()
  if not (bone.hl.get("Primary") or {}).fg then bone.hl.set("Primary", bone.hl.get("Accent") or {}) end
  local selection = bone.hl.get("Selection") or {}
  for _, group in ipairs({ "Normal", "Dim", "Primary", "ErrorMsg" }) do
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
  end
end

local function switch(on)
  if on then return { { "On  ", "Normal" }, { "━━●", "Primary" } } end
  return { { "Off ", "Dim" }, { "●━━", "Dim" } }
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
    out[#out + 1] = { row.page and "  ›" or "   ", "Dim" }
    return out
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
    out = { { "− ", "Dim" }, { tostring(v), "Normal" }, { " +", "Dim" } }
  else
    out = { { truncate(tostring(v), math.max(1, room)), "Normal" } }
  end
  if row.changed then table.insert(out, 1, { "changed  ", "Dim" }) end
  return out
end

local function note_of(row)
  if row.error then return row.error, "ErrorMsg" end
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
  local desc = row.desc or row.kind == "page" and row.label == "Compaction" and COMPACTION or ""
  return desc:lower() == row.name and "" or capital(desc), "Dim"
end

local DROP = { "/", "↑↓", "tab", "-/+", "d", "a", "r", "e", "space", "enter", "y" }

local function hint_spans(list, w)
  local kept = { unpack(list) }
  local gap = 3
  local function used()
    local n = 0
    for i, h in ipairs(kept) do n = n + width(h[1] .. " " .. h[2]) + (i > 1 and gap or 0) end
    return n
  end
  if used() > w then gap = 2 end
  for _, key in ipairs(DROP) do
    if used() <= w then break end
    for i = #kept - 1, 1, -1 do
      if kept[i][1] == key then table.remove(kept, i) end
    end
  end
  local out = {}
  for i, h in ipairs(kept) do
    out[#out + 1] = { (i > 1 and (" "):rep(gap) or "") .. h[1], "Normal" }
    out[#out + 1] = { " " .. h[2], "Dim" }
  end
  return out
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
    return { { "enter", "save" }, { "esc", "cancel" } }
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
  for _, name in ipairs({ "general", "providers", "plugins", "tools", "hooks" }) do
    out[#out + 1] = { title = SECTIONS[name][1], note = name == "general" and "Preferences" or "Agent", to = name }
  end
  out[#out + 1] = { title = "Compaction", note = "Agent", to = "compact" }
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
        to = "general", option = name,
        right = type(value) == "boolean" and (value and "On" or "Off") or value ~= "" and value ~= nil and capital(value) or nil }
    end
  end
  return out
end

function M.open(want, keep, option)
  local id, paste_event, mouse_event
  local hits, level = {}, 1
  local page = require("bone.settings_page").new(want, {
    scope = "tui",
    group = place,
    changed = function()
      if id then bone.ui.update(id, {}) end
    end,
    close = function()
      for _, event in ipairs({ paste_event, mouse_event }) do bone.off(event) end
      paste_event, mouse_event = nil, nil
      bone.ui.close(id)
      if keep then keep() end
    end,
  })
  local st, rows = page.st, page.rows
  if option then
    for i, r in ipairs(rows()) do
      if r.name == option then st.sel = i end
    end
  end

  local function section()
    return st.tabs[st.tab].section or st.tab
  end

  local function search_line()
    if st.search or st.query ~= "" then
      return { { "/ ", "Primary" }, { st.query, "Normal" }, { st.search and "▏" or "", "Primary" } }
    end
    return { { "/ Search", "Dim" } }
  end

  local function draw_nav()
    local out = { { { "Settings", "MdBold" } }, {}, search_line(), {} }
    for i = 1, st.fixed do
      local tab, on = st.tabs[i], i == section()
      out[#out + 1] = { { on and "› " or "  ", "Primary" }, { SECTIONS[tab.name][1], on and "MdBold" or "Dim" }, tab = i }
      if on and st.tab > st.fixed then
        out[#out + 1] = { { "    " .. st.tabs[st.tab].title, "Primary" } }
      end
    end
    return out
  end

  local function draw_tabs(w)
    local out, line, used = {}, {}, 0
    for i = 1, st.fixed do
      local title = st.tabs[i].title
      if used + width(title) > w then
        out[#out + 1], line, used = line, {}, 0
      end
      line[#line + 1] = { title .. "   ", i == section() and "Primary" or "Dim" }
      used = used + width(title) + 3
    end
    out[#out + 1] = line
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
    local left = { { on and "› " or "  ", "Primary" }, { label, "Normal" } }
    right[#right + 1] = { " ", "Normal" }
    local out, short = {}, false
    if level == 1 then
      local free = w - 2 - width(label) - spans_width(right) - 4
      short = width(note) > free
      if note ~= "" and free > 8 and not (on and st.edit) then left[#left + 1] = { "  " .. truncate(note, free), note_hl } end
      out[1] = ends(left, right, w)
    else
      out[1] = ends(left, right, w)
      if note ~= "" then out[2] = fit({ { "  " .. truncate(note, w - 4), note_hl } }, w) end
    end
    if on then
      for _, line in ipairs(out) do
        for _, s in ipairs(line) do s[2] = "ConfigSelected" .. s[2] end
      end
    end
    return out, short
  end

  local function heading_of(r)
    if r.kind == "option" and st.tab == 1 then return GROUPS[math.floor(r.group / 100)][1] end
    if r.kind == "page" and st.tab == 1 then return GROUPS[#GROUPS][1] end
  end

  local function draw_list(list, w, room)
    local function build()
      local lines, first, last, cut = {}, nil, nil, false
      local before
      for i, r in ipairs(list) do
        local heading = r.kind == "header" and r.label or heading_of(r)
        if heading and heading ~= before then
          if #lines > 0 and #lines[#lines] > 0 then lines[#lines + 1] = {} end
          lines[#lines + 1] = { { "  " .. heading, "Dim" }, item = i }
        end
        before = heading or before
        if r.kind ~= "header" then
          local drawn, short = draw_row(r, i, w)
          if i == st.sel then first, last, cut = #lines + 1, #lines + #drawn, short end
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
    if st.query == "" then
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
    end
    return row and cut and { { (note_of(row)), "Dim" } } or {}
  end

  local function render(ctx)
    selected_groups()
    local w = math.max(math.min(ctx.width, MAX_WIDTH), 12)
    local h = math.max(math.min(ctx.height or 24, MAX_HEIGHT), 9) - 2
    local inner = w - 4
    local wide = w >= WIDE
    local page_w = wide and inner - NAV - 3 or inner
    local list = rows()
    st.sel = math.max(1, math.min(st.sel, math.max(#list, 1)))
    local tab = st.tabs[st.tab]

    local out = {}
    local head = {}
    local text = SECTIONS[tab.name]
    local sub = tab.page and tab.title or st.prov and (st.prov.new and "New provider" or require("bone.models").title(st.prov.name))
    if sub then
      head[1] = { SECTIONS[st.tabs[section()].name][1] .. " › ", "Dim" }
    end
    head[#head + 1] = { sub or text[1], "MdBold" }
    local about = tab.page and (tab.name == "compact" and COMPACTION or type(tab.page.desc) == "string" and tab.page.desc or "") or not st.prov and text[2] or ""
    if not wide then
      out = draw_tabs(inner)
      for i, line in ipairs(out) do out[i] = fit(line, inner) end
    end
    local head_at = #out + 1
    out[head_at] = {}
    if about ~= "" and h >= 14 then out[#out + 1] = fit({ { about, "Dim" } }, page_w) end
    out[#out + 1] = fit(not wide and (st.search or st.query ~= "") and search_line() or {}, page_w)

    local room = math.max(1, h - #out - 3)
    local body, count, cut
    if tab.name == "providers" and not st.providers then
      body = { { { "  Loading…", "Dim" } } }
    elseif #list == 0 then
      body = { { { st.query ~= "" and "  No matches" or tab.name == "plugins" and "  No plugins in ~/.bone/plugins" or "  Nothing to set here", "Dim" } } }
    else
      body, count, cut = draw_list(list, page_w, room)
    end
    out[head_at] = ends(head, { { count or "", "Dim" } }, page_w)
    hits = {}
    for i = 1, room do
      local line = body[i] or {}
      out[#out + 1] = fit(line, page_w)
      hits[#out + 1] = { row = line.row }
    end
    out[#out + 1] = fit({}, page_w)
    out[#out + 1] = fit(status(list[st.sel], cut, page_w), page_w)
    out[#out + 1] = fit(hint_spans(hints(st, tab, list[st.sel]), page_w), page_w)
    if wide then
      local nav = draw_nav()
      for i, line in ipairs(out) do
        local side = nav[i] or {}
        local joined = fit(side, NAV)
        joined[#joined + 1] = { " │ ", "PopupBorder" }
        for _, s in ipairs(line) do joined[#joined + 1] = s end
        out[i] = joined
        hits[i + 1] = hits[i + 1] or {}
        hits[i + 1].tab = side.tab
      end
    end
    hits.side = wide and NAV + 4 or 0
    hits.value = w - 14
    return bone.ui.box(out, { width = w })
  end

  id = bone.ui.popup({ lines = render, on_key = page.on_key, anchor = "chat" })
  paste_event = bone.on("paste", function(ev)
    if ev.context == "popup" then
      page.paste(ev.text)
    end
  end)
  mouse_event = bone.on("mouse", function(ev)
    if ev.popup ~= id or ev.action ~= "down" or ev.button ~= "left" or st.edit or st.ask then return end
    local hit = hits[ev.popup_row]
    if not hit then return end
    if ev.popup_col <= hits.side then
      if not hit.tab then return end
      st.prov = nil
      page.switch_tab(hit.tab - st.tab)
    else
      if not hit.row then return end
      local again = st.sel == hit.row
      st.sel, st.note = hit.row, nil
      local row = rows()[hit.row]
      local switched = row.kind == "tool" or row.kind == "plugin" and ev.popup_col >= hits.value
      if row.kind ~= "provider" and row.kind ~= "paction" or again then page.activate(row, switched) end
    end
    bone.ui.update(id, {})
    return true
  end)
  return id
end

return M
