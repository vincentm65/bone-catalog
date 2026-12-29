local M = {}

local style = require("bone.nodes.style")
local widgets = require("bone.nodes.widgets")
local SIZE, CAPTION, SMALL = style.size.body, style.size.caption, style.size.small
local VALUE = 300
local VIEWS = {
  { id = "appearance", title = "Appearance",
    { "Theme", "theme", "accent" }, { "Text", "zoom", "font_size" }, { "Window", "opacity", "titlebar" } },
  { id = "fonts", title = "Fonts and corners",
    { "Fonts", "font_sans", "font_sans_bold", "font_sans_italic", "font" }, { "Corners", "widget_radius", "window_radius" } },
  { id = "chat", title = "Chat",
    { "Messages", "show_reasoning", "tool_detail", "tool_preview_lines", "diff_preview_lines", "fold_turns" },
    { "Message box", "queue_mode", "prompt_max_height" } },
  { id = "advanced", title = "Advanced",
    { "Input", "wheel_speed", "scroll_line", "timeoutlen" }, { "Other" } },
}
local PLACE, OTHER = {}, 4200
for v, page in ipairs(VIEWS) do
  for g, group in ipairs(page) do
    for i = 2, #group do PLACE[group[i]] = v * 1000 + g * 100 + i end
  end
end

local NUM_SPECS = {
  zoom               = { min = 0.5, max = 3,    step = 0.1 },
  font_size          = { min = 8,   max = 40,   step = 1 },
  opacity            = { min = 0,   max = 1,    step = 0.05 },
  wheel_speed        = { min = 0.1, max = 10,   step = 0.1 },
  scroll_line        = { min = 1,   max = 200,  step = 2 },
  widget_radius      = { min = 0,   max = 24,   step = 1 },
  window_radius      = { min = 0,   max = 24,   step = 1 },
  tool_preview_lines = { min = 0,   max = 100,  step = 1 },
  diff_preview_lines = { min = 0,   max = 200,  step = 1 },
  prompt_max_height  = { min = 1,   max = 40,   step = 1 },
  timeoutlen         = { min = 0,   max = 5000, step = 50 },
}

local LABELS = {
  timeoutlen = "Key sequence timeout",
  accent = "Accent colour",
  font_size = "Text size",
  font = "Code font",
  font_sans = "Text font",
  font_sans_bold = "Bold text font",
  font_sans_italic = "Italic text font",
  widget_radius = "Buttons and fields",
  window_radius = "Windows",
  titlebar = "Title bar in bone's colours",
}

local DESCS = {
  zoom = "Scales everything in the window",
  font_size = "",
  accent = "",
  opacity = "Takes effect after a restart",
  titlebar = "Takes effect after a restart",
}

local function label_of(r)
  if r.kind == "option" and LABELS[r.name] then
    return LABELS[r.name]
  end
  return r.kind == "option" and (r.label:sub(1, 1):upper() .. r.label:sub(2)) or r.label
end

local function font_row(r)
  return r.kind == "option" and (r.name == "font" or r.name:match("^font_sans") ~= nil)
end

local function desc_of(r)
  if r.kind == "option" then
    if DESCS[r.name] then return DESCS[r.name] end
    if r.name == "autoreload" then return "reload when Lua files change" end
    if r.name == "wheel_speed" then return "scroll distance per notch" end
  elseif r.path == "compact.keep" then
    return "the latest user turns always sent in full"
  end
  local d = r.desc or ""
  if d == "" then return "" end
  if font_row(r) then d = d:gsub(" %(empty: [^)]*%)", "") end
  local kl = require("bone.keylabel")
  d = d:gsub("ctrl%+r", kl.for_action("reasoning"))
  d = d:gsub("ctrl%+t", kl.for_action("tool_detail"))
  d = d:gsub("alt%+m", kl.for_action("next_model"))
  return d
end

local function empty_text(r)
  if r.key == "type" then return "OpenAI-compatible" end
  local d = r.desc or ""
  if d:find("empty: the current one", 1, true) then return "same as current" end
  if font_row(r) then return r.name == "font" and "built in" or "system" end
  if d:find("empty: built in", 1, true) then return "built in" end
  if r.kind == "option" then return "Default" end
  return "none"
end

local function num_spec(r)
  local s = NUM_SPECS[r.path] or NUM_SPECS[r.name]
  if s then
    return {
      min = s.min ~= nil and s.min or r.min,
      max = s.max ~= nil and s.max or r.max,
      step = s.step,
    }
  end
  local min = r.min
  if min == nil and r.kind == "field" then min = 0 end
  local step
  if r.type == "integer" then
    if r.name == "limit" or r.name:find("token", 1, true) or r.name:find("limit", 1, true) then
      step = 1000
    else
      step = 1
    end
  else
    step = (r.value % 1 ~= 0) and 0.1 or 1
  end
  return { min = min, max = r.max, step = step }
end

local function format_int(n)
  local s = tostring(math.floor(n + 0.5))
  if math.abs(n) < 1000 then return s end
  local sign, digits = s:match("^(-?)(%d+)$")
  if not digits then return s end
  return sign .. digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end

local function format_num(v, r, spec)
  if r.type == "integer" or (spec.step >= 1 and v % 1 == 0) then
    return format_int(v)
  end
  return tostring(tonumber(string.format("%.2f", v)))
end

local function round_num(n, step)
  if step >= 1 then return math.floor(n + 0.5) end
  return tonumber(string.format("%.2f", n))
end

local function clamp_num(n, spec)
  if spec.min ~= nil and n < spec.min then n = spec.min end
  if spec.max ~= nil and n > spec.max then n = spec.max end
  return n
end

local function note_text(note)
  if not note then return nil end
  local r = note.row
  if r and note.action then
    local name = label_of(r)
    if note.action == "saved" then return name .. " saved" end
    if note.action == "reset" then return name .. " reset" end
    if note.action == "on" or note.action == "off" then return name .. " " .. note.action end
  end
  local s = tostring(note[1] or "")
  return s:sub(1, 1):upper() .. s:sub(2)
end

local icons = require("bone.nodes.icons")
local theme = require("bone.desktop.theme")
local PAGE, NAV_WIDTH, PANE, NARROW = 660, 256, 440, 640

local SECTIONS = {
  { "Preferences",
    { id = "appearance", label = "Appearance", icon = "palette", desc = "How bone looks on this computer." },
    { id = "chat", label = "Chat", icon = "chat", desc = "How messages, reasoning and tool calls are shown." } },
  { "Agent",
    { id = "providers", tab = "providers", label = "Models and providers", icon = "model", desc = "The services bone can use, and the models each one offers." },
    { id = "tools", tab = "tools", label = "Tools", icon = "wrench", desc = "What the agent is allowed to use." },
    { id = "compact", tab = "compact", label = "Compaction", icon = "compress", desc = "How long chats are shortened to free up memory." },
    { id = "hooks", tab = "hooks", label = "Hooks", icon = "hook", desc = "Lua that runs at set points in a chat." } },
}
local PLUGINS = { id = "plugins", tab = "plugins", label = "All plugins", title = "Plugins", icon = "layers" }
local ADVANCED = { id = "advanced", label = "Advanced", icon = "sliders", desc = "Input, timing and everything else." }
local FONTS = { id = "fonts", label = "Fonts and corners", icon = "sliders", parent = "appearance",
  desc = "Use your own font files, change how round things are" }

local PLUGIN_ICONS = { { "titl", "edit" }, { "diff", "diff" }, { "mcp", "server" }, { "ssh", "server" }, { "phone", "phone" },
  { "recap", "clock" }, { "cron", "clock" }, { "idle", "clock" }, { "usage", "chart" }, { "fork", "fork" }, { "agent", "model" },
  { "codex", "model" }, { "claude", "model" }, { "grok", "model" }, { "shell", "terminal" }, { "term", "terminal" },
  { "file", "folder" }, { "search", "search" }, { "todo", "check" }, { "canvas", "palette" } }

local function plugin_icon(name)
  for _, it in ipairs(PLUGIN_ICONS) do
    if name:find(it[1], 1, true) and icons.has(it[2]) then return it[2] end
  end
  return "plug"
end

local function shown_choice(c)
  local s = tostring(c)
  return s:sub(1, 1):upper() .. s:sub(2)
end

local function text(value, hl, size)
  return { text = value, hl = hl or "Dim", size = size or CAPTION, max_width = VALUE,
    wrap = false, text_overflow = "ellipsis" }
end

local function boxed(value, hl)
  return style.finish({
    direction = "row", align = "center", height = 30, padding = { 0, 11 }, shrink = 1, max_width = VALUE,
    bg = "InputBackground", border = 1, border_color = "PromptBorder", radius = style.radius.sm,
    { text = value, size = SIZE, hl = hl or "Normal", wrap = false, text_overflow = "ellipsis", shrink = 1 },
  })
end

local function preview(dark, corner, left, right)
  left, right = left and corner or 0, right and corner or 0
  local bg, side, a, b = "#000000", "#0f0f0f", "#777777", "#333333"
  if not dark then bg, side, a, b = "#ffffff", "#f2f2f2", "#999999", "#d5d5d5" end
  local function bar(width, color, extra)
    return widgets.extend({ width = width, height = 5, radius = 3, bg = color }, extra)
  end
  return style.finish({
    grow = 1, width = 0, direction = "row", bg = bg, radius = { left, right, right, left },
    style.finish({ width = "32%", direction = "column", gap = 7, padding = { 10, 8 }, bg = side, radius = { left, 0, 0, left },
      bar("100%", b), bar("70%", b), bar("85%", b) }),
    { grow = 1, width = 0, direction = "column", gap = 7, padding = 12,
      bar("45%", b, { height = 11, align_self = "end" }), bar("90%", a), bar("70%", a), bar("28%", style.primary()) },
  })
end

local function theme_cards(r, pick)
  local row = { direction = "row", gap = 14, padding = { 4, 10, 20, 10 } }
  for _, choice in ipairs(r.choices) do
    local on = choice == r.value
    row[#row + 1] = widgets.press({
      id = "settings-theme-" .. choice, grow = 1, width = 0, direction = "column", gap = 9,
      style.finish({ height = 104, direction = "row", radius = 9, overflow = "hidden",
        border = on and 2 or 1, border_color = on and style.primary() or "PromptBorder",
        choice ~= "light" and preview(true, on and 7 or 8, true, choice == "dark") or nil,
        choice ~= "dark" and preview(false, on and 7 or 8, choice == "light", true) or nil }),
      { direction = "row", align = "center", gap = 7,
        on and icons.node("check", { size = 14, hl = "Primary" }) or nil,
        { text = shown_choice(choice), size = SIZE + 1, medium = on, hl = on and "Normal" or "Dim" } },
    }, function() pick(choice) end, nil, false)
  end
  return row
end

local function accent_dots(r, pick)
  local row = { direction = "row", align = "center", gap = 3, shrink = 0 }
  for _, name in ipairs(r.choices) do
    local on = name == r.value
    row[#row + 1] = widgets.press({
      id = "settings-accent-" .. name, width = 26, height = 26, radius = 13, direction = "row", justify = "center", align = "center",
      border = 2, border_color = on and "Normal" or "transparent", tooltip = shown_choice(name),
      { width = 18, height = 18, radius = 9, bg = theme.accents[name] },
    }, function() pick(name) end, nil, false)
  end
  return row
end

local function hidden(name)
  return name == "mouse" or (name == "titlebar" and require("bone.keylabel").os() == "linux")
    or ((name == "theme" or name == "accent") and not theme.active())
end

function M.index()
  local out = {}
  for _, group in ipairs(SECTIONS) do
    for i = 2, #group do
      out[#out + 1] = { title = group[i].label, note = group[1], icon = group[i].icon, to = group[i].id }
    end
  end
  out[#out + 1] = { title = PLUGINS.title, note = "Installed plugins and the catalog", icon = PLUGINS.icon, to = PLUGINS.id }
  out[#out + 1] = { title = FONTS.label, note = FONTS.desc, icon = FONTS.icon, to = FONTS.id }
  out[#out + 1] = { title = ADVANCED.label, note = ADVANCED.desc, icon = ADVANCED.icon, to = ADVANCED.id }
  for _, page in ipairs(VIEWS) do
    for _, group in ipairs(page) do
      for i = 2, #group do
        local name = group[i]
        local ok, info = pcall(bone.o.info, name)
        if ok and info and not hidden(name) then
          local value = bone.o[name]
          out[#out + 1] = { title = label_of({ kind = "option", name = name, label = (name:gsub("_", " ")) }), note = page.title,
            icon = (name == "theme" or name == "accent" or name == "colorscheme") and "palette" or "sliders", to = page.id, option = name,
            right = info.choices and shown_choice(value) or type(value) == "boolean" and (value and "On" or "Off") or nil }
        end
      end
    end
  end
  return out
end

function M.open(want, keep, option)
  local id, paste_event
  local field, fields = nil, 0
  local view, back, detail, drop, menu = "appearance", nil, nil, nil, false
  local page, st

  local function close()
    if paste_event then bone.off(paste_event) paste_event = nil end
    bone.ui.close(id)
    if keep then keep() end
  end

  local function tab_index(name)
    for i, t in ipairs(st.tabs) do if t.name == name then return i end end
  end

  local function sections()
    local out = {}
    for _, s in ipairs(SECTIONS) do
      local group = { s[1] }
      for i = 2, #s do
        if not s[i].tab or tab_index(s[i].tab) then group[#group + 1] = s[i] end
      end
      out[#out + 1] = group
    end
    local plugins = { "Plugins", PLUGINS }
    for _, t in ipairs(st.tabs) do
      if t.section == 3 then
        plugins[#plugins + 1] = { id = "plugin:" .. t.name, tab = t.name, label = t.title, icon = plugin_icon(t.name),
          desc = type(t.page.desc) == "string" and t.page.desc or nil }
      end
    end
    out[#out + 1] = plugins
    out[#out + 1] = { "", ADVANCED }
    return out
  end

  local function pages()
    local out = {}
    for _, group in ipairs(sections()) do
      for i = 2, #group do out[#out + 1] = group[i] end
    end
    return out
  end

  local function current_page()
    if view == "fonts" then return FONTS end
    for _, it in ipairs(pages()) do if it.id == view then return it end end
  end

  page = require("bone.settings_page").new(want, {
    scope = "gui",
    group = function(name) return PLACE[name] or OTHER end,
    hide = function(name)
      if hidden(name) then return true end
      return view ~= "search" and VIEWS[math.floor((PLACE[name] or OTHER) / 1000)].id ~= view
    end,
    extra = function()
      if view == "appearance" then return { { kind = "go", label = FONTS.label, desc = FONTS.desc, to = "fonts" } } end
      if view ~= "search" then return {} end
      local out = {}
      for _, it in ipairs(pages()) do
        out[#out + 1] = { kind = "go", label = it.title or it.label, desc = it.desc or "", to = it.id, icon = it.icon }
      end
      out[#out + 1] = { kind = "go", label = FONTS.label, desc = FONTS.desc, to = "fonts", icon = FONTS.icon }
      return out
    end,
    range = function(row) return row.kind == "option" and NUM_SPECS[row.name] or nil end,
    changed = function() if id then bone.ui.update(id, {}) end end,
    close = close,
  })
  st = page.st
  local function refresh() bone.ui.update(id, {}) end

  local function go(to)
    view, detail, drop, menu, back = to, nil, nil, false, nil
    st.edit, st.note, st.prov, st.ask = nil, nil, nil, nil
    local here = current_page()
    st.tab, st.sel = here and here.tab and tab_index(here.tab) or 1, 1
    st.query, st.search = "", false
    page.rows()
  end

  for _, it in ipairs(pages()) do
    if it.id == want or (st.tab > 1 and it.tab == st.tabs[st.tab].name) then view = it.id end
  end
  if want == FONTS.id then view = want end
  for i, r in ipairs(option and page.rows() or {}) do
    if r.kind == "option" and r.name == option then st.sel = i end
  end

  local function start_search()
    if view ~= "search" then back = view end
    view, detail, drop, menu, st.tab, st.sel, st.prov, st.edit = "search", nil, nil, false, 1, 1, nil, nil
    page.rows()
    st.search = true
  end

  local function open_plugin(r)
    st.edit, st.note, detail = nil, nil, nil
    if r.page then
      st.tab, st.sel = r.page, 1
    else
      st.tab, detail = tab_index("plugins"), r.name
      for i, p in ipairs(page.rows()) do if p.name == r.name then st.sel = i end end
    end
  end

  local function step(r, dir)
    if r.kind == "option" and r.name == "zoom" then return require("bone.nodes.library").zoom(dir) end
    local spec = num_spec(r)
    local n = math.floor((r.value + dir * spec.step) / spec.step + 0.5) * spec.step
    page.set(r, clamp_num(round_num(n, spec.step), spec))
  end

  local function open_drop(r, i)
    local at = 1
    for k, c in ipairs(r.choices) do if c == r.value then at = k end end
    st.sel, st.search, drop = i, false, { row = r, sel = at, from = "settings-drop:" .. i }
  end

  local function choose_drop(k)
    local r = drop.row
    drop = nil
    if r.choices[k] ~= nil and r.choices[k] ~= r.value then page.set(r, r.choices[k]) end
  end

  local function activate(i)
    local r = page.rows()[i]
    if not r then return end
    st.sel = i
    if r.kind == "go" then go(r.to)
    elseif r.kind == "plugin" then st.search = false open_plugin(r)
    elseif r.type ~= "boolean" and r.choices and #r.choices > 0 then open_drop(r, i)
    else st.search = false page.activate(r, false) end
  end

  local function on_click(i)
    return function()
      if st.edit and st.sel == i then return end
      st.edit = nil
      local r = page.rows()[i]
      if r and r.kind == "provider" then
        st.sel = i
        page.edit_provider(r.name)
      else
        activate(i)
      end
      refresh()
    end
  end

  local function act(i, fn)
    return function()
      if i then st.sel = i end
      st.edit = nil
      fn()
      refresh()
    end
  end

  local function on_key(k)
    if drop then
      local n = #drop.row.choices
      if k == "up" or k == "k" then drop.sel = (drop.sel - 2) % n + 1
      elseif k == "down" or k == "j" then drop.sel = drop.sel % n + 1
      elseif k == "enter" or k == "space" then choose_drop(drop.sel)
      elseif k == "esc" or k == "q" then drop = nil end
      return true
    end
    if not st.edit and not st.ask then
      local list = page.rows()
      local r = list[st.sel]
      local typing = st.search
      if k == "/" and not typing then start_search() return true end
      if k == "enter" and r and r.kind ~= "provider" and r.kind ~= "paction" then activate(st.sel) return true end
      if not typing and (k == "tab" or k == "shift+tab" or k == "backtab") and not st.prov then
        local all, at = pages(), 1
        for i, it in ipairs(all) do if it.id == (view == "fonts" and "appearance" or view) then at = i end end
        go(all[(at - 1 + (k == "tab" and 1 or -1)) % #all + 1].id)
        return true
      end
      if not typing and (k == "left" or k == "right") then
        local dir = k == "left" and -1 or 1
        if r and type(r.value) == "number" and (r.kind == "option" or r.kind == "field") then
          step(r, dir)
        elseif r and r.type == "boolean" and r.value ~= (dir > 0) then
          page.set(r, dir > 0)
        elseif r and r.type ~= "boolean" and r.choices and #r.choices > 0 then
          local at = 1
          for i, c in ipairs(r.choices) do if c == r.value then at = i end end
          page.set(r, r.choices[(at - 1 + dir) % #r.choices + 1])
        end
        return true
      end
      if not typing and st.query == "" and (k == "esc" or k == "q") then
        if view == "fonts" then
          go("appearance")
          st.sel = #page.rows()
          return true
        elseif detail then
          detail = nil
          return true
        elseif st.tab > st.fixed and view ~= "plugins" then
          close()
          return true
        end
      end
    end
    page.on_key(k)
    if view == "search" and not st.search and st.query == "" then go(back or "appearance") end
    return true
  end

  local function edit_node(r)
    local function finish(key)
      page.on_key(key)
      bone.gui.focus(nil)
      refresh()
    end
    return {
      id = field, width = VALUE, bg = "InputBackground", border = 1, border_color = style.primary(),
      radius = style.radius.sm, padding = { 4, 10 }, hl = "Normal", size = SIZE,
      text_input = {
        value = st.edit, password = r.type == "secret", focus = true, select = true,
        on_change = function(typed) st.edit = typed refresh() end,
        on_submit = function() finish("enter") end,
      },
      on_key = function(k)
        if k ~= "esc" then return false end
        finish("esc")
        return true
      end,
    }
  end

  local function control(r, i, on)
    if on and st.edit then return edit_node(r) end
    if r.kind == "provider" then
      return {
        direction = "row", align = "center", gap = style.space.md, shrink = 1,
        text(r.model or ""), r.current and widgets.pill("In use") or nil,
      }
    elseif r.kind == "plugin" or r.kind == "tool" then
      return widgets.switch(r.on, act(i, function() page.activate(r, true) end))
    elseif r.kind == "hook" then
      return r.priority ~= 0 and text("priority " .. r.priority) or nil
    elseif r.kind == "paction" or r.kind == "page" or r.kind == "new" or r.kind == "go" then
      return nil
    elseif r.type == "boolean" then
      return widgets.switch(r.value, act(i, function() page.activate(r, false) end))
    elseif r.kind == "option" and r.name == "accent" then
      return accent_dots(r, function(name) act(i, function() page.set(r, name) end)() end)
    elseif r.choices and #r.choices > 0 then
      return widgets.dropdown(shown_choice(r.value), act(i, function() open_drop(r, i) end), { id = "settings-drop:" .. i })
    elseif r.type == "secret" and st.prov and st.prov.new then
      return boxed(r.value ~= "" and string.rep("•", math.min(#r.value, 24)) or "none", r.value ~= "" and "Normal" or "Dim")
    elseif r.value == nil or r.value == "" then
      return boxed(empty_text(r), r.key == "type" and "Normal" or "Dim")
    elseif (r.kind == "option" or r.kind == "field") and type(r.value) == "number" then
      local v, spec = r.value, num_spec(r)
      local percent = r.kind == "option" and (r.name == "zoom" or r.name == "opacity")
      local label = percent and ("%d%%"):format(math.floor(v * 100 + 0.5)) or format_num(v, r, spec)
      if r.kind == "option" and r.name == "opacity" then
        return { direction = "row", align = "center", gap = 12, shrink = 0,
          widgets.slider("settings-opacity", v, function(part)
            st.sel, st.edit = i, nil
            bone.o.opacity = round_num(math.floor(part / spec.step + 0.5) * spec.step, spec.step)
            refresh()
          end, function() page.set(r, bone.o.opacity) refresh() end),
          { text = label, size = SIZE + 1, hl = "Normal", width = 38, text_align = "right" } }
      end
      local at_min = spec.min ~= nil and v <= spec.min + 1e-9
      local at_max = spec.max ~= nil and v >= spec.max - 1e-9
      return widgets.stepper(label, not at_min and act(i, function() step(r, -1) end) or nil,
        not at_max and act(i, function() step(r, 1) end) or nil)
    end
    local whole = r.type == "integer" and type(r.value) == "number"
    return boxed(whole and format_int(r.value) or tostring(r.value))
  end

  local function row_node(r, i, last)
    local on = i == st.sel
    local desc = desc_of(r)
    if r.kind == "option" and not (on and st.edit) then
      local saved = bone.settings.get(r.path)
      if saved ~= nil and saved ~= r.value then desc = "gui.lua sets " .. tostring(r.value) end
    elseif r.kind == "provider" then
      desc = r.url and r.url:gsub("^%w+://", "") or ""
    elseif r.kind == "pfield" and r.changed then
      desc = desc ~= "" and (desc .. " · changed") or "changed"
    end
    if desc ~= "" then desc = desc:sub(1, 1):upper() .. desc:sub(2) end
    local danger = r.kind == "paction" and (r.action == "delete" or r.action == "undo")
    return widgets.setting({
      id = "settings-row:" .. i, title = label_of(r), desc = r.error or (desc ~= "" and desc or nil),
      desc_hl = r.error and "ErrorMsg" or nil, danger = danger, on = on, last = last,
      icon = r.icon or (r.kind == "plugin" and plugin_icon(r.name)) or nil,
      controls = { control(r, i, on) }, click = on_click(i),
      go = r.kind == "go" or r.kind == "page" or r.kind == "plugin" or r.kind == "provider" or r.kind == "new",
    })
  end

  local function h2(value, above)
    return { text = value, hl = "Dim", medium = true, size = SIZE, padding = { 0, 10 }, margin = { above or 32, 0, 6, 0 } }
  end

  local function h1(title, sub, o)
    o = o or {}
    return { direction = "row", align = "center", gap = 14, padding = { 0, 10 },
      o.left,
      { direction = "column", grow = 1, width = 0, gap = 3,
        { text = title, hl = "Normal", bold = true, size = o.size or 22, letter_spacing = -0.3, wrap = false, text_overflow = "ellipsis" },
        sub and { text = sub, hl = "Dim", size = SIZE + 1 } or nil },
      o.right }
  end

  local function section_of(r)
    if not r then return nil end
    if r.kind == "header" then return r end
    if r.kind == "go" then return view == "search" and "Pages" or "More" end
    if not r.group then return "" end
    local v = VIEWS[math.floor(r.group / 1000)]
    return view == "search" and v.title or v[math.floor(r.group % 1000 / 100)][1]
  end

  local function add_rows(put, list)
    local selected
    for i, r in ipairs(list) do
      local here = section_of(r)
      if r.kind == "header" then
        put(h2(r.label))
      else
        local before = list[i - 1]
        if here ~= "" and here ~= section_of(before) then put(h2(here, i == 1 and view ~= "search" and 32 or nil)) end
        local at
        if r.kind == "option" and r.name == "theme" and view == "appearance" then
          at = put(theme_cards(r, function(choice) act(i, function() page.set(r, choice) end)() end))
        else
          local after = list[i + 1]
          at = put(row_node(r, i, not after or after.kind == "header" or section_of(after) ~= here))
        end
        if i == st.sel then selected = at end
      end
    end
    return selected
  end

  local function scroller(name, width, side, fill)
    local items = {}
    local function put(node)
      items[#items + 1] = { direction = "row", justify = "center", padding = { 0, side },
        { direction = "column", grow = 1, width = 0, max_width = width, node } }
      return #items
    end
    put({ height = 44 })
    local selected = fill(put)
    put({ height = 72 })
    return widgets.list("settings:" .. id .. ":" .. name, items, selected, { estimate = 50 })
  end

  local function remove(r)
    st.ask = { text = "Remove " .. r.label .. "? It is moved to ~/.bone/plugins-backup.", action = function()
      require("bone.catalog").remove(r.name, function(ok, err)
        if not ok then st.note = { tostring(err), "ErrorMsg" } return refresh() end
        local after = keep
        keep = nil
        close()
        M.open("plugins", after)
      end)
    end }
  end

  local function plugin_page(r, close_pane)
    return function(put)
      put(h1(r.label, "Plugin", { size = 18,
        left = style.finish({ width = 42, height = 42, shrink = 0, radius = 9, border = 1, border_color = "PromptBorder", bg = "PanelSelected",
          direction = "row", justify = "center", align = "center", icons.node(plugin_icon(r.name), { size = 20, hl = "Muted" }) }),
        right = close_pane and widgets.icon_button("close", "Close (esc)", close_pane, { box = 28, size = 16 }) or nil }))
      if r.desc ~= "" then
        put({ text = r.desc:sub(1, 1):upper() .. r.desc:sub(2), hl = "Muted", size = SIZE + 1, padding = { 18, 10, 0, 10 } })
      end
      local list = st.tab > st.fixed and page.rows() or {}
      put(h2("Status"))
      put(widgets.setting({ title = "On", desc = r.error, desc_hl = "ErrorMsg", last = true,
        controls = { widgets.switch(r.on, act(nil, function() page.activate(r, true) end)) } }))
      if #list > 0 and list[1].kind ~= "header" then put(h2("Settings")) end
      local selected = add_rows(put, list)
      if r.tui or r.core then
        put(h2("Manage"))
        put(widgets.setting({ title = "Check for updates", go = true, click = function() require("bone.catalog").open() end }))
        put(widgets.setting({ title = "Remove plugin", danger = true, last = true, click = act(nil, function() remove(r) end) }))
      end
      return selected
    end
  end

  local function plugins_page(room)
    local all = page.plugins()
    local name = detail or (st.tab > st.fixed and st.tabs[st.tab].name) or nil
    local open
    for _, r in ipairs(all) do if r.name == name then open = r end end
    local function close_pane() on_key("esc") refresh() end
    local beside = room >= 860
    if open and not beside then return scroller("plugin:" .. name, PAGE, 24, plugin_page(open, close_pane)) end
    local left = scroller("plugins", open and 1000 or 760, 36, function(put)
      put(h1("Plugins", ("%d installed"):format(#all), {
        right = widgets.press(style.finish({ direction = "row", align = "center", gap = 7, height = 30, padding = { 0, 12 }, shrink = 0,
          radius = style.radius.sm, bg = style.primary(), hover = { opacity = 0.85 },
          icons.node("plus", { size = 14, hl = style.on_primary() }),
          { text = "Browse catalog", size = SIZE + 1, medium = true, color = style.on_primary(), wrap = false } }),
          function() require("bone.catalog").open() end, nil, false) }))
      put(h2("Installed"))
      if #all == 0 then return put(widgets.note("No plugins in ~/.bone/plugins", { 2, 2 })) end
      local selected
      for i, r in ipairs(all) do
        local chosen = open and r.name == name or not open and i == st.sel
        local at = put(widgets.setting({
          title = r.label, desc = r.error or (r.desc ~= "" and r.desc:sub(1, 1):upper() .. r.desc:sub(2) or nil),
          desc_hl = r.error and "ErrorMsg" or nil, icon = plugin_icon(r.name), on = chosen, last = i == #all, go = true,
          controls = { widgets.switch(r.on, act(not open and i or nil, function() page.activate(r, true) end)) },
          click = act(nil, function() open_plugin(r) end),
        }))
        if chosen then selected = at end
      end
      return selected
    end)
    if not open then return left end
    return { grow = 1, height = 0, direction = "row",
      { grow = 1, width = 0, direction = "column", left },
      style.finish({ width = PANE, shrink = 0, direction = "column", bg = "Sidebar", border = { 0, 0, 0, 1 }, border_color = widgets.row_line(),
        scroller("plugin:" .. name, PAGE, 22, plugin_page(open, close_pane)) }) }
  end

  local function main_page(room)
    local t = st.tabs[st.tab]
    if view == "plugins" then return plugins_page(room) end
    local here = current_page()
    local list = page.rows()
    st.sel = math.max(1, math.min(st.sel, math.max(#list, 1)))
    if t.section == 3 then
      for _, r in ipairs(page.plugins()) do
        if r.name == t.name then return scroller(view, PAGE, 24, plugin_page(r)) end
      end
    end
    return scroller(view .. (st.prov and ":provider" or ""), PAGE, 24, function(put)
      if st.prov then
        put(h1(st.prov.new and "New provider" or st.prov.name, here.label, {
          left = widgets.icon_button("back", "Back (esc)", function() page.on_key("esc") refresh() end, { box = 28, size = 16 }) }))
        put({ height = 24 })
      elseif view == "search" then
        put(h1("Search", st.query == "" and "Type to find any setting." or ("%d result%s"):format(#list, #list == 1 and "" or "s")))
      else
        put(h1(here.label, here.desc, { left = here.parent and widgets.icon_button("back", "Back (esc)", function()
          on_key("esc") refresh() end, { box = 28, size = 16 }) or nil }))
        if not list[1] or list[1].kind ~= "header" and not list[1].group then put({ height = 24 }) end
      end
      if t.name == "providers" and not st.providers then
        put(widgets.note("Loading…", { 2, 2 }))
      elseif #list == 0 then
        put(widgets.note(st.query ~= "" and "No matches" or "Nothing to set here", { 14, 2 }))
      end
      return add_rows(put, list)
    end)
  end

  local function navigation(width)
    local search = widgets.search_box(st.query, {
      typing = st.search, key = "/", placeholder = "Search settings",
      clear = function() go(back or "appearance") refresh() end,
      click = function() if not st.search then start_search() end refresh() end,
    })
    search.id, search.height, search.margin = "settings-search", 34, nil
    local list = { grow = 1, height = 0, direction = "column", overflow = "scroll", id = "settings-nav",
      scrollbar = { width = 4, inset = 1, show = "hover" } }
    for _, group in ipairs(sections()) do
      list[#list + 1] = { text = group[1], hl = "Dim", size = SMALL, padding = { 20, 10, 6, 10 }, shrink = 0 }
      for i = 2, #group do
        local it = group[i]
        list[#list + 1] = widgets.nav({ id = "settings-nav:" .. it.id, icon = it.icon, label = it.label,
          on = it.id == view or (view == "fonts" and it.id == "appearance"), click = function() go(it.id) refresh() end })
      end
    end
    local user = os.getenv("USER") or os.getenv("USERNAME") or ""
    return style.finish({
      width = width, shrink = 0, direction = "column", padding = { 12, 10, 0, 10 }, bg = "Sidebar",
      border = { 0, 1, 0, 0 }, border_color = widgets.row_line(),
      widgets.nav({ id = "settings-back", icon = "back", label = "Back to chat", click = close }),
      { height = 8, shrink = 0 },
      search, list,
      style.finish({
        direction = "row", align = "center", gap = 11, height = 48, shrink = 0, padding = { 0, 16 }, margin = { 0, -10 },
        border = { 1, 0, 0, 0 }, border_color = widgets.row_line(),
        user ~= "" and style.finish({ width = 26, height = 26, radius = 13, border = 1, border_color = "PromptBorder", bg = "PanelSelected",
          direction = "row", justify = "center", align = "center",
          { text = user:sub(1, 1):upper(), size = SMALL, hl = "Normal" } }) or nil,
        { text = user, size = SIZE + 1, hl = "Muted", grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" },
        icons.node("gear", { size = 17, hl = "Muted" }),
      }),
    })
  end

  local function drop_node(height)
    local r, root = bone.gui.rect(drop.from), bone.gui.rect("settings-page") or { x = 0, y = 0 }
    if not r then return nil end
    local wide, tall = math.max(r.w, 180), #drop.row.choices * 32 + 10
    local card = widgets.surface({ id = "settings-drop", position = "absolute", z = 5, width = wide, padding = 4, radius = 10,
      left = r.x - root.x + r.w - wide, shadow = style.shadow.menu })
    if r.y - root.y + r.h + 4 + tall > height then card.bottom = height - (r.y - root.y) + 4
    else card.top = r.y - root.y + r.h + 4 end
    for k, c in ipairs(drop.row.choices) do
      card[#card + 1] = widgets.press({
        direction = "row", align = "center", gap = 10, height = 32, padding = { 0, 10 }, radius = style.radius.sm,
        bg = k == drop.sel and style.hover() or nil,
        { text = shown_choice(c), size = SIZE + 1, hl = "Normal", grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" },
        c == drop.row.value and icons.node("check", { size = 15, hl = "Primary" }) or nil,
      }, function() choose_drop(k) refresh() end)
    end
    return { position = "absolute", left = 0, top = 0, right = 0, bottom = 0, z = 4, block_input = true,
      on_click = function() drop = nil refresh() end, card }
  end

  local function toast()
    local content
    if st.ask then
      local small = { size = SIZE, padding = { 4, 14 } }
      content = { direction = "row", align = "center", gap = 12,
        { text = st.ask.text, hl = "Normal", size = SIZE, shrink = 1 },
        widgets.button("No", act(nil, function() page.on_key("n") end), false, false, small),
        widgets.button("Yes", act(nil, function() page.on_key("y") end), true, false, small) }
    elseif st.note and st.note[2] == "ErrorMsg" then
      content = { text = note_text(st.note), hl = "ErrorMsg", size = SIZE }
    end
    if not content then return nil end
    return { position = "absolute", left = 24, right = 24, bottom = 24, z = 3, direction = "row", justify = "center",
      widgets.surface({ id = "settings-ask", padding = { 10, 14 }, radius = 10, shadow = style.shadow.menu, content }) }
  end

  local function node(ctx)
    if not st.edit then
      field = nil
    elseif not field then
      fields = fields + 1
      field = "settings-edit:" .. fields
    end
    local width = (ctx.width or 0) + 28
    local narrow = width < NARROW
    local root = { id = "settings-page", grow = 1, direction = narrow and "column" or "row", place = { full = true } }
    if narrow then
      local here = current_page()
      root[1] = style.finish({ direction = "row", align = "center", gap = 8, height = 44, shrink = 0, padding = { 0, 10 }, bg = "Sidebar",
        widgets.icon_button("back", "Back to chat", close, { box = 28, size = 16 }),
        widgets.dropdown(here and here.label or "Search", function() menu = not menu refresh() end, { id = "settings-menu" }) })
      if menu then
        root[2] = navigation(width)
        root[2].grow, root[2].height = 1, 0
        return root
      end
    else
      root[1] = navigation(NAV_WIDTH)
    end
    root[#root + 1] = { grow = 1, width = not narrow and 0 or nil, height = narrow and 0 or nil, direction = "column",
      main_page(narrow and width or width - NAV_WIDTH), toast() }
    root[#root + 1] = drop and drop_node((ctx.height or 0) + 28) or nil
    return root
  end

  id = bone.ui.popup({ node = node, on_key = on_key, width = 10000, height = 10000 })
  paste_event = bone.on("paste", function(ev)
    if ev.context == "popup" then page.paste(ev.text) end
  end)
  return id
end

return M
