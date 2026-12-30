local M = {}
local ui, width, cut = bone.ui, bone.text.width, bone.text.truncate
local box, win = ui.box, ui.win
local catalogs = setmetatable({}, { __mode = "v" })
local framed = setmetatable({}, { __mode = "k" })

local function pad(text, w)
  text = cut(text, math.max(0, w))
  return text .. (" "):rep(math.max(0, w - width(text)))
end

function M.hints(text, w)
  local parts, used = {}, 0
  for part in (text .. " · "):gmatch("(.-) · ") do
    parts[#parts + 1] = part
    used = used + width(part) + 3
  end
  for _, key in ipairs({ "^/", "^type ", "^a ", "^n clear", "^ctrl", "^x ", "^del ", "^r ", "^↑↓", "^1%-2 ", "^u ", "^space ", "^-/%+ ", "^d ", "^a ", "^e ", "^tab " }) do
    if used <= w + 3 then break end
    for i, part in ipairs(parts) do
      if part:find(key) then
        used = used - width(part) - 3
        table.remove(parts, i)
        break
      end
    end
  end
  if used > w + 3 then return { { cut(table.concat(parts, "   "), math.max(1, w)), "Dim" } } end
  local spans = {}
  for i, part in ipairs(parts) do
    local key, rest = part:match("^(%S+)( .+)$")
    if i > 1 then spans[#spans + 1] = { "   " } end
    spans[#spans + 1] = { key or part, "Primary" }
    if rest then spans[#spans + 1] = { rest, "Dim" } end
  end
  return spans
end

local function lift(bg)
  return (bg:gsub("%x%x", function(v)
    local n = tonumber(v, 16)
    return ("%02x"):format(n < 128 and n + 12 or n - 12)
  end))
end

local function paint(out, raised, popup)
  local input, panel = (bone.hl.get("InputBackground") or {}).bg, (bone.hl.get("Panel") or {}).bg
  local lifted = popup and not panel and input and input:match("^#%x%x%x%x%x%x$")
  local bg = lifted and lift(input) or raised and (panel or input) or (bone.hl.get("Normal") or {}).bg
  local prefix = popup and "StudioPopup" or raised and "StudioMenu" or "Studio"
  local seen = {}
  for _, row in ipairs(out) do
    for _, s in ipairs(type(row) == "table" and row or {}) do
      if type(s) == "table" then
        local name = s.hl or s[2] or "Normal"
        if name == "SettingsTabCurrent" then name = "Selection" end
        if not seen[name] then
          local hl = bone.hl.get(lifted and name == "Dim" and "Muted" or name) or {}
          seen[name] = name
          if bg and (not hl.bg or hl.bg == "reset" or name == "Normal" or raised and hl.bg == input) and not hl.reverse and not name:match("^Studio") then
            local group = prefix .. name
            local current = bone.hl.get(group) or {}
            if current.bg ~= bg or current.fg ~= hl.fg or current.bold ~= hl.bold then
              hl.bg = bg
              bone.hl.set(group, hl)
            end
            seen[name] = group
          end
        end
        if s.fill then s.hl = seen[name] else s[2] = seen[name] end
      end
    end
  end
end

local function frame(lines, opts)
  opts = opts or {}
  if opts.chars then
    local out = box(lines, opts)
    framed[out] = true
    return out
  end
  local last = lines[#lines]
  local span = type(last) == "table" and #last == 1 and last[1]
  local text = type(span) == "table" and span[1]
  if opts.width and text and text:find(" · esc ", 1, true) and span[2] == "Dim" then
    lines = { unpack(lines) }
    lines[#lines] = M.hints(text, opts.width - 2 - 2 * (opts.pad or 1))
  end
  local title = opts.title == "bone / help" and "Help" or opts.title or "Dev Studio"
  if opts.title == "bone / help" then
    for _, span in ipairs(lines[1]) do
      if span[2] == "Accent" then span[2] = "Selection" end
      if span[1] == "│" then span[1] = " " end
    end
  end
  if title == "Health" then
    for _, line in ipairs(lines) do
      local mark = type(line) == "table" and line[1]
      if type(mark) == "table" and mark[2] == "DiffAdd" then mark[2] = "Success" end
    end
  end
  local style = { title = title, width = opts.width, pad = opts.pad,
    chars = { " ", " ", " ", " ", " ", " " },
    border_hl = opts.border_hl or "PopupBorder", title_hl = opts.title_hl or "Primary" }
  local out = box(lines, style)
  local w = width(out[#out][1][1])
  out[#out] = nil
  table.insert(out, 2, { { "  " .. ("─"):rep(math.max(0, w - 4)) .. "  ", "PopupBorder" } })
  paint(out, not opts.flat, not opts.flat)
  framed[out] = opts.width or true
  return out
end

function M.room(ctx)
  for _, region in ipairs(ui.geometry().leaves) do
    if region.name == "prompt" then
      local available = 2 * (region.y - 1) - ctx.height
      if available >= 12 then return math.min(available, ctx.height) end
    end
  end
  return ctx.height
end

local side = { page = "chats" }

local function config_gap(used, w)
  return math.max(1, math.min(3, w - used - 6))
end

function M.side_colors()
  local function get(name) return bone.hl.get(name) or {} end
  local bg = ui.sessions_background or get("InputBackground").bg or "#141414"
  local primary, selection = get("Primary").fg or get("Accent").fg, get("Selection")
  for name, style in pairs({
    StudioSide = { fg = get("Normal").fg, bg = bg },
    StudioSideDim = { fg = get("Dim").fg, bg = bg },
    StudioSideRule = { fg = get("PopupBorder").fg, bg = bg },
    StudioSideAccent = { fg = primary, bg = bg, bold = true },
    StudioSideTab = { fg = get("Normal").fg, bg = bg, bold = true },
    StudioSideLine = { fg = primary, bg = bg },
    StudioSideCount = { fg = get("WarningMsg").fg, bg = bg },
    StudioSideCard = { fg = get("Accent").fg, bg = selection.bg, reverse = not selection.bg and selection.reverse or nil, bold = true },
  }) do
    local current = get(name)
    if current.fg ~= style.fg or current.bg ~= style.bg or (current.reverse or nil) ~= style.reverse then bone.hl.set(name, style) end
  end
end

function M.side_width(total)
  local panel = ui.panel.get("sessions")
  local info = panel and panel:info()
  if info and info.visible and info.width > 0 then return info.width end
  if side.float and side.width and ui.is_open(side.float) then return math.min(total, side.width) end
  local chosen = tonumber(bone.state.load("sessions-width").width) or tonumber(ui.sessions_width)
  return math.min(total, chosen or math.max(28, math.min(48, math.floor(total * 0.4))))
end

function M.tabs(w)
  local n = #require("bone.chats").jobs()
  local count = n > 0 and " " .. n or ""
  if width(count) + 27 > w then count = "" end
  local used = 19 + width(count)
  local at = used + config_gap(used, w)
  side.config_at = at
  return { { "  ", "StudioSide" }, { "Chats", "StudioSideDim" }, { "   ", "StudioSide" }, { "Processes", "StudioSideDim" },
      { count, "StudioSideCount" }, { (" "):rep(at - used), "StudioSide" }, { "Config", "StudioSideTab" },
      { (" "):rep(math.max(0, w - at - 6)), "StudioSide" } },
    { { (" "):rep(at), "StudioSide" }, { ("─"):rep(6), "StudioSideLine" }, { (" "):rep(math.max(0, w - at - 6)), "StudioSide" } }
end

function M.tab_at(col)
  return col > side.config_at and "config" or col >= 10 and "running" or "chats"
end

local function add_tab(rows, w)
  side.row = nil
  M.side_colors()
  for _, line in ipairs(rows) do
    local span = type(line) == "table" and line[1]
    if type(span) == "table" and span.fill == "─" then span.hl = "StudioSideRule" end
  end
  for i = 1, math.min(2, #rows) do
    local line = rows[i]
    if type(line) == "table" and line[4] and line[4][1] == "Processes" then
      side.page = line[4][2] == "SessionTab" and "running" or "chats"
      local under = rows[i + 1] and rows[i + 1][1]
      if under and under[1] and under[1] ~= "" then w = width(under[1]) end
      side.width = w
      if width(line[5][1]) + 27 > w then line[5] = { "", "SessionCount" } end
      local used = 19 + width(line[5][1])
      local gap = config_gap(used, w)
      side.row, side.at = i, used + gap
      table.insert(line, 6, { (" "):rep(gap), "SessionBackground" })
      table.insert(line, 7, { "Config", "SessionDim" })
    end
  end
  if side.page == "running" then
    for i = 1, math.min(6, #rows) do
      local span = type(rows[i]) == "table" and rows[i][1]
      if type(span) == "table" and span[1] then span[1] = span[1]:gsub("tab chats ", "tab config") end
    end
  end
  return rows
end

local function with_tab(keys)
  local out = {}
  for k, v in pairs(keys) do out[k] = v end
  side.switch = function()
    keys.tab()
    side.page = side.page == "running" and "chats" or "running"
  end
  out.tab = function()
    if side.page == "running" then require("bone.config").open() else side.switch() end
  end
  out["shift+tab"] = function()
    if side.page == "chats" then require("bone.config").open() else side.switch() end
  end
  return out
end

function M.show_side(page)
  local panel = ui.panel.get("sessions")
  if panel and panel:info().visible then
    panel:focus()
  elseif side.float and ui.is_open(side.float) then
    ui.update(side.float, { focus = true })
  else
    ui.sessions()
    side.page = "chats"
  end
  if page ~= side.page then side.switch() end
end

function M.side_click(ev)
  if ev.action ~= "down" or ev.button ~= "left" or not side.row then return end
  local line, col
  if ev.panel == "sessions" and not ev.popup then
    line, col = ev.panel_line, ev.x - ui.panel.get("sessions"):info().col
  elseif ev.popup and ev.popup == side.float then
    line, col = ev.popup_row, ev.popup_col - 1
  end
  if (line == side.row or line == side.row + 1) and col >= side.at and col < side.at + 6 then
    require("bone.config").open()
    return true
  end
end

local open_panel = ui.panel.open
ui.panel.open = function(spec)
  if spec.id == "sessions" then
    local render, focused = spec.render, false
    spec.render = function(ctx)
      if (ctx.focused or false) ~= focused then
        focused = ctx.focused or false
        bone.defer(0, function()
          local panel = ui.panel.get("sessions")
          if panel then panel:update({}) end
        end)
      end
      return add_tab(render(ctx), ctx.width)
    end
    spec.keys = with_tab(spec.keys)
  end
  return open_panel(spec)
end

local function window(spec)
  if not spec.focus or spec.view then return win(spec) end
  if not spec.lines or framed[spec.lines] then return win(spec) end
  local render = spec.lines
  local full = spec.row == 0 and spec.col == 0 and spec.width and spec.height and type(render) == "function"
  if not full and (spec.row or spec.col or spec.height or spec.width) then
    local sidebar = spec.anchor == "screen" and spec.row == 0 and spec.col == 0 and not spec.height and spec.keys and spec.keys["ctrl+o"]
    if sidebar then spec.keys = with_tab(spec.keys) end
    spec.lines = function(ctx)
      local rows = type(render) == "function" and render(ctx) or render
      if sidebar then add_tab(rows, ctx.width) end
      if type(rows) == "table" and not framed[rows] then paint(rows, not sidebar) end
      return rows
    end
    local id = win(spec)
    if sidebar then side.float = id end
    return id
  end
  local function draw(ctx)
    if full then
      if spec.node or spec.width < ctx.width or spec.height < ctx.height or ctx.width < 34 or ctx.height < 14 then
        local lines = render(ctx)
        if lines then paint(lines, true) end
        return lines
      end
      local w, h = ctx.width, ctx.height
      local body = render({ width = w - 4, height = h - 2 })
      return frame(body, { width = w })
    end
    local lines = render
    if type(render) == "function" then lines = render(ctx) end
    if not lines or framed[lines] or #lines + 2 > ctx.height then return lines end
    local w = 0
    for _, line in ipairs(lines) do
      local n = 0
      for _, s in ipairs(type(line) == "string" and { { line } } or line) do
        if type(s) ~= "table" or not s[1] then return lines end
        n = n + width(s[1])
      end
      w = math.max(w, n)
    end
    if w + 4 > ctx.width then return lines end
    return frame(lines, { width = math.min(ctx.width, math.max(w + 4, 52)), title = spec.title })
  end
  spec.lines = function(ctx)
    local height = (full or spec.screen or spec.anchor) and ctx.height or M.room(ctx)
    local margin = not full and height >= 16 and not spec.screen
    if margin then height = height - 2 end
    local lines = draw({ width = margin and math.min(104, ctx.width) or ctx.width, height = height })
    if margin and lines and type(framed[lines]) == "number" and #lines + 2 <= ctx.height then
      local blank = { { (" "):rep(framed[lines]), "Normal" } }
      paint({ blank }, true, true)
      table.insert(lines, 1, blank)
      lines[#lines + 1] = blank
      if spec.catalog then spec.catalog.tab_row = 4 end
    elseif spec.catalog then spec.catalog.tab_row = 3 end
    return lines
  end
  local id = win(spec)
  if spec.catalog then catalogs[id] = spec.catalog end
  return id
end

local function row(on, title, note, right, column, w)
  local lead = on and "› " or "  "
  right = right or ""
  if width(right) > w * 0.45 then right = "" end
  local left = w - 3 - width(right) - (right == "" and 0 or 1)
  local label = pad(title, math.min(left, column))
  local detail = left - width(label)
  local rest = detail > 2 and "  " .. pad(note or "", detail - 2) or (" "):rep(math.max(0, detail))
  local hl = on and "Selection"
  return { { lead .. label, hl or "Normal" }, { rest, hl or "Dim" },
    { right == "" and " " or " " .. right .. " ", hl or "Accent" } }
end

local function list(body, entries, sel, cap, draw)
  local lines, at, prev = {}, 1
  for i, m in ipairs(entries) do
    if m.section and m.section ~= prev then
      if i > 1 and cap >= 8 then lines[#lines + 1] = {} end
      lines[#lines + 1] = { { m.section:upper(), "Dim" } }
    elseif prev and not m.section and cap >= 6 then
      lines[#lines + 1] = {}
    end
    prev = m.section
    lines[#lines + 1] = i
    if i == sel then at = #lines end
  end
  local first = math.max(1, math.min(at - math.floor(cap / 2), #lines - cap + 1))
  if type(lines[first]) == "table" and #lines[first] == 0 then first = first + 1 end
  local last = math.min(#lines, first + cap - 1)
  while last > at and type(lines[last]) == "table" do last = last - 1 end
  for i = first, last do
    local n = lines[i]
    body[#body + 1] = type(n) == "number" and draw(entries[n], n == sel) or n
  end
end

local function levels(strip, w)
  local spans = { { strip.label .. "  ", "Normal" } }
  local used = width(strip.label) + 2
  for i, name in ipairs(strip.names) do
    spans[#spans + 1] = { " " .. name .. " ", i == strip.current and "Selection" or "Dim" }
    used = used + width(name) + 2
  end
  if used > w then
    local short = strip.label .. "  ‹ " .. strip.names[strip.current] .. " ›"
    return { { cut(short, math.max(1, w)), "Normal" } }
  end
  if used + 2 + width(strip.note) <= w then spans[#spans + 1] = { "  " .. strip.note, "Dim" } end
  return spans
end

local function picker(page)
  local st, opts = page.st, page.opts
  return { lines = function(ctx)
    local w = math.max(4, math.min(opts.width or 100, ctx.width - (ctx.width > 60 and ctx.height >= 18 and 4 or 0)))
    local inner = w - 4
    local h = math.min(opts.height or 22, ctx.height - (ctx.height >= 16 and 2 or 0))
    if st.ask then
      return frame(bone.text.wrap({ { st.ask.text .. " · enter " .. st.ask.enter .. " · esc back", "WarningMsg" } }, inner), { title = opts.prompt, width = w })
    end
    local entries = page.matches()
    st.sel = math.max(1, math.min(st.sel, #entries))
    local footer = opts.footer == nil and "↑↓ move · enter open · esc close" or opts.footer
    local body, col = {}, 0
    for _, m in ipairs(entries) do
      col = math.max(col, width(m.row and m.row.title or m.text))
    end
    if opts.row and inner >= 44 then col = math.min(col, math.floor(inner * 0.42)) end
    if h >= 5 then
      local pos = #entries > 0 and (st.sel .. "/" .. #entries) or ""
      local query = st.query ~= "" and st.query or opts.placeholder or "Type to filter"
      body[1] = { { "/  ", "Primary" }, { pad(query, inner - 4 - width(pos)), st.query ~= "" and "Normal" or "Dim" }, { " " .. pos, "Dim" } }
    end
    if h >= 8 then body[#body + 1] = { { ("─"):rep(inner), "PopupBorder" } } end
    local strip = h >= 8 and opts.strip and opts.strip(entries[st.sel])
    local cap = math.max(1, h - #body - 2 - (footer and h >= 6 and (h >= 12 and 2 or 1) or 0) - (strip and (h >= 12 and 2 or 1) or 0))
    st.rows = cap
    if st.loading or #entries == 0 then
      body[#body + 1] = { { st.loading and "Loading…" or #st.items == 0 and (opts.empty or "Nothing to pick") or "No matches", "Dim" } }
    end
    list(body, entries, st.sel, cap, function(m, on)
      local r = m.row or { title = m.text }
      return row(on, r.title, r.note, r.right or r.key or r.check and "✓" or r.go and "›", col, inner)
    end)
    if strip then
      if h >= 12 then body[#body + 1] = {} end
      body[#body + 1] = levels(strip, inner)
    end
    if footer and h >= 6 then
      if #body < h - 3 then body[#body + 1] = {} end
      body[#body + 1] = M.hints(footer, inner)
    end
    return frame(body, { title = opts.prompt or opts.title or "Choose", width = w })
  end }
end

bone.on("mouse", function(ev)
  local page = catalogs[ev.popup]
  if not page or page.st.ask or ev.action ~= "down" or ev.button ~= "left" or ev.popup_row ~= page.tab_row then return end
  if ev.popup_col >= 3 and ev.popup_col <= 17 then
    if (ev.popup_col <= 11) ~= (page.st.page == "plugin") then page.on_key("tab") end
    return true
  end
end)

local function catalog(page)
  local st, cat = page.st, require("bone.catalog")
  return { catalog = page, lines = function(ctx)
    local w, h = math.min(100, ctx.width), math.min(28, ctx.height)
    local inner = math.max(1, w - 4)
    local items = page.rows()
    st.sel = math.max(1, math.min(st.sel, #items))
    local selected = #page.selected_rows(items)
    local count = selected > 0 and (selected .. " selected") or math.min(st.sel, #items) .. "/" .. #items
    local body = { { { " Plugins ", st.page == "plugin" and "Selection" or "Dim" },
      { " TUIs ", st.page == "tui" and "Selection" or "Dim" }, { (" "):rep(math.max(1, inner - 15 - width(count))) .. count, "Dim" } } }
    local hint = page.hint()
    local note = page.note()
    local question = st.ask and bone.text.wrap({ { note, "WarningMsg" } }, inner)
    if st.err then note, hint = tostring(st.err), "r retry · tab page · esc close" end
    if h >= 11 then body[#body + 1] = { { cut(cat.source(), inner), "Dim" } } end
    if h >= 14 then body[#body + 1] = {} end
    local entries, counts, col = {}, {}, 0
    for i, e in ipairs(items) do
      counts[e.state] = (counts[e.state] or 0) + 1
      local label = cat.label(e)
      entries[i] = { label = label, item = e }
      col = math.max(col, width(label))
    end
    for _, m in ipairs(entries) do
      local state = m.item.state
      m.section = cat.HEAD[state] .. "  " .. counts[state]
    end
    local current = items[st.sel]
    if not current and note == "" then note = st.loading and "Loading…" or "No packages" end
    if current and note == "" then note = current.blocked or current.description or "" end
    list(body, entries, st.sel, math.max(1, h - #body - 4 - (question and #question or 1)), function(m, on)
      local e = m.item
      local label = (st.selected[e.name] and "[✓] " or "[ ] ") .. m.label
      local version = (inner >= 48 and pad(e.version or "", 9) or "") .. (inner >= 64 and pad(cat.supports(e), 7) or "")
      return row(on, label, inner < 48 and e.version or version .. (e.blocked or e.description or ""), nil, col + 4, inner)
    end)
    if h >= 10 then body[#body + 1] = {} end
    if question then
      for _, line in ipairs(question) do body[#body + 1] = line end
    elseif h >= 8 or st.err then body[#body + 1] = { { cut(note, inner), st.err and "ErrorMsg" or "Dim" } } end
    body[#body + 1] = M.hints(hint, inner)
    return frame(body, { title = "Catalog", width = w })
  end }
end

local tray = ui.regions.tray
if tray then
  local render = tray.render
  tray.render = function(ctx)
    local lines = render(ctx)
    if not lines then return end
    for i, line in ipairs(lines) do
      if type(line[1]) ~= "table" then break end
      local selected = line[1][1] == " › "
      for _, s in ipairs(line) do
        if s.fill then
          s.hl = selected and "Selection" or "Panel"
        elseif selected then
          s[2] = "Selection"
        elseif i == 1 then
          s[2] = s[2] == "StatusLine" and "Primary" or "PanelDim"
        end
      end
    end
    return lines
  end
end

local sessions = ui.sessions
ui.sessions = function(...)
  local result = sessions(...)
  for _, group in ipairs({ "SessionTabLine", "SessionHeader", "SessionAccent" }) do
    local hl = bone.hl.get(group)
    if hl then
      hl.fg, hl.link = (bone.hl.get("Primary") or {}).fg, nil
      bone.hl.set(group, hl)
    end
  end
  return result
end

local function suggest(ctx)
  local out, col = {}, 0
  for _, it in ipairs(ctx.items) do col = math.max(col, width(it.name) + 1) end
  for i, it in ipairs(ctx.items) do
    local name = ctx.argument and it.name or "/" .. it.name
    out[i] = row(ctx.selected == i, name, it.desc, nil, col, ctx.width)
  end
  paint(out, true)
  local dim = bone.hl.get("StudioMenuDim")
  if dim and (bone.hl.get("MenuAlias") or {}).bg ~= dim.bg then bone.hl.set("MenuAlias", { fg = dim.fg, bg = dim.bg }) end
  return out
end

ui.box, ui.win = frame, window
ui.windows.select, ui.windows.catalog = picker, catalog
ui.suggestions = suggest
return M
