local M = {}

local catalog = require("bone.catalog")
local plugin_icon = require("bone.plugin_icon")
local keylabel = require("bone.keylabel")
local KINDS = { "plugin", "tui" }
local ORDER = { "update", "available", "installed", "local", "unavailable" }
local WORKS = { both = "Terminal and desktop", core = "Terminal and desktop", tui = "Terminal", gui = "Desktop" }
local TRUST = "Its Lua runs with your permissions"
local STATUS = { update = "Update available", installed = "Installed", ["local"] = "Installed" }
local VERB = { update = "Update", available = "Install", installed = "Reinstall" }
local BULK = "*"
local model, redraw, picked, loaded_at

local function changed()
  if redraw then redraw() end
end

function M.watch(on_change)
  redraw = on_change
end

function M.load(age, on_change)
  redraw = on_change or redraw
  if model and (model.st.loading or model.st.busy or os.time() - loaded_at < age) then return end
  loaded_at = os.time()
  if model then model.on_key("r") else model = catalog.page({ changed = changed, close = function() end }) end
end

local function listed(kind)
  local was = model.st.page
  model.st.page = kind
  local out = model.rows()
  model.st.page = was
  return out
end

local function updates()
  local n = 0
  for _, kind in ipairs(model and KINDS or {}) do
    for _, e in ipairs(listed(kind)) do n = n + (e.state == "update" and 1 or 0) end
  end
  return n
end

local function show(kind)
  model.st.page, picked = kind, nil
  if not model.st.busy then model.st.selected = {} end
end

local function aim(name)
  for i, row in ipairs(model.rows()) do
    if row.name == name then
      model.st.sel = i
      return true
    end
  end
end

local function run(e, key)
  model.st.selected = {}
  if aim(e.name) then
    model.on_key(key)
    model.on_key("y")
  end
end

local function bulk(list, verb, label)
  local one = #list == 1
  return { label = label, list = list,
    ask = ("%s %d package%s? %s."):format(verb, #list, one and "" or "s", one and TRUST or "Their Lua runs with your permissions"),
    press = function()
      model.st.selected = {}
      for _, e in ipairs(list) do model.st.selected[e.name] = true end
      model.on_key("enter")
      model.on_key("y")
    end }
end

local function ticked()
  local list, verb = {}, nil
  for _, e in ipairs(model.selected_rows(model.rows())) do
    if VERB[e.state] then
      list[#list + 1] = e
      verb = (not verb or verb == VERB[e.state]) and VERB[e.state] or "Install"
    end
  end
  return #list > 0 and not model.st.busy and bulk(list, verb, verb .. " selected") or nil
end

local function installed_version(e)
  if e.have == nil then
    local f = io.open(("%s/%s/%s/manifest.json"):format(bone.config_dir, e.kind == "tui" and "libraries" or "plugins", e.name))
    local ok, m = pcall(bone.json.decode, f and f:read("*a") or "")
    if f then f:close() end
    e.have = ok and type(m) == "table" and m.version or false
  end
  return e.have
end

local function version(e)
  local have = e.state == "update" and installed_version(e)
  return have and have ~= e.version and have .. " → " .. e.version or e.version or ""
end

local function works_in(e)
  if e.kind == "tui" then return catalog.has_gui(e) and WORKS.both or WORKS.tui end
  return WORKS[catalog.supports(e)] or "Unknown"
end

local function pick(name)
  picked = name
  return name and "action" or nil
end

local function button(e)
  local verb = e.state == "update" and "Update" or e.state == "available" and "Install"
  return verb and { label = verb, primary = e.state == "update", ask = ("%s %s? %s."):format(verb, catalog.label(e), TRUST),
    press = function() run(e, "enter") end } or nil
end

local function side(e)
  local act = button(e)
  local manage = {}
  local title, desc = "What it can do", TRUST
  if not keylabel.is_gui() then
    local can = table.concat(e.capabilities or {}, ", ")
    if can == "" then title, desc = TRUST, nil else desc = can .. " · " .. TRUST end
  end
  if e.state == "installed" then
    manage[1] = { id = "reinstall", title = "Reinstall", ask = ("Reinstall %s? %s."):format(catalog.label(e), TRUST),
      press = function() run(e, "enter") end }
  end
  if e.state ~= "available" and e.state ~= "unavailable" then
    manage[#manage + 1] = { id = "remove", title = "Remove", danger = true,
      ask = ("Remove %s? It is moved to a backup folder."):format(catalog.label(e)), press = function() run(e, "x") end }
  end
  return { icon = plugin_icon(e.name), title = catalog.label(e),
    subtitle = (e.kind == "tui" and "Library" or "Plugin") .. (e.version and " · " .. e.version or ""), close = pick, sections = {
      { text = e.description },
      { rows = act and { { id = "action", title = act.label, solid = true, ask = act.ask, press = act.press } } or nil },
      { title = "Details", rows = {
        not keylabel.is_gui() and { id = "status", title = "Status", right = STATUS[e.state] or "Not installed" } or nil,
        { id = act and "works" or "action", title = "Works in", state = works_in(e) },
        { id = "version", title = "Version", right = version(e) },
        e.blocked and { id = "blocked", title = "Not available", desc = e.blocked:sub(1, 1):upper() .. e.blocked:sub(2) }
          or { id = "trust", title = title, desc = desc },
      } },
      #manage > 0 and { title = "Manage", quiet = true, rows = manage } or nil,
    } }
end

local function bulk_side(all)
  local rows = {}
  for i, e in ipairs(all.list) do rows[i] = { id = "package:" .. e.name, title = catalog.label(e), right = version(e) } end
  return { title = all.label, subtitle = ("%d package%s"):format(#rows, #rows == 1 and "" or "s"), sections = {
    { rows = { { id = "action", title = all.label, solid = true, ask = all.ask, press = all.press } } },
    { title = "Packages", rows = rows },
  } }
end

local function matches(e, query)
  local text = (catalog.label(e) .. " " .. e.name .. " " .. (e.description or "")):lower()
  for word in query:lower():gmatch("%S+") do
    if not text:find(word, 1, true) then return false end
  end
  return true
end

local function short(e, row, verb)
  if keylabel.is_gui() then return row end
  if e.state ~= "unavailable" then row.tick = model.st.selected[e.name] == true end
  row.verb = verb
  row.desc, row.icon, row.button, row.state, row.detail = "", nil, nil, nil, true
  row.right = e.state == "installed" and "Installed" or e.version or ""
  row.select = function() picked = e.name end
  return row
end

local function listed_pick(by, all)
  if all and (picked or BULK) == BULK then return BULK end
  local first
  for _, state in ipairs(ORDER) do
    for _, row in ipairs(by[state] or {}) do
      local name = row.id:sub(#"entry:" + 1)
      if name == picked then return name end
      first = first or name
    end
  end
  return first
end

local function view(query)
  local st, n, gui = model.st, updates(), keylabel.is_gui()
  local note = model.note()
  local out = {
    overview = query == "", loading = not st.entries, search = "Search the catalog",
    subtitle = st.busy and note:sub(1, 1):upper() .. note:sub(2) or not st.entries and "Plugins and libraries to add"
      or n == 0 and "Everything is up to date" or ("%d update%s"):format(n, n == 1 and "" or "s"),
    note = note ~= "" and { text = note, bad = st.note and st.note[2] and true or nil } or nil,
    tabs = { items = { "Plugins", catalog.desktop() and "GUIs" or "TUIs" }, on = st.page == "tui" and 2 or 1,
      pick = function(i) show(KINDS[i]) end },
    hints = { { "1-2", "kind" }, { "r", "refresh" } },
  }
  if not st.entries then
    out.sections = { { empty = st.err or "Loading…", always = true, rows = st.err and { { id = "retry", title = "Try again", go = true,
      press = function() model.on_key("r") end } } or nil } }
    return out
  end
  local by, waiting = {}, {}
  local chosen = not gui and ticked() or nil
  local verb = chosen and ("%s %d"):format(chosen.label:match("^%S+"):lower(), #chosen.list)
  for _, e in ipairs(model.rows()) do
    if e.state == "update" then waiting[#waiting + 1] = e end
    if matches(e, query) then
      by[e.state] = by[e.state] or {}
      table.insert(by[e.state], short(e, { id = "entry:" .. e.name, title = catalog.label(e), desc = e.blocked or e.description or "",
        icon = plugin_icon(e.name), right = version(e), button = button(e), state = e.state == "installed" and "Installed" or nil,
        press = function() return pick(e.name) end }, verb))
    end
  end
  local all = #waiting > 0 and not st.busy and bulk(waiting, "Update", "Update all") or nil
  local top = not gui and query == "" and (chosen or all) or nil
  if not gui then picked = listed_pick(by, top) end
  if top and picked == BULK then out.detail = bulk_side(top) end
  for _, e in ipairs(model.rows()) do
    if e.name == picked then out.detail = side(e) end
  end
  for _, rows in pairs(by) do
    for _, row in ipairs(rows) do row.current = row.id == "entry:" .. tostring(picked) end
  end
  out.sections = { top and { rows = { { id = BULK, title = top.label, solid = true, right = tostring(#top.list), current = picked == BULK,
    verb = verb or "update all", ask = top.ask, press = top.press, select = function() picked = BULK end } } } or nil }
  for _, state in ipairs(ORDER) do
    if by[state] then out.sections[#out.sections + 1] = { title = catalog.HEAD[state], rows = by[state] } end
  end
  if not next(by) then
    out.sections[#out.sections + 1] = { empty = query ~= "" and "No matches" or st.page == "tui" and "Nothing here for this app yet" or "The catalog is empty" }
  end
  if all then
    out.action = { label = all.label, key = "u", hint = (gui or not chosen and picked ~= BULK) and "update all" or nil, press = all.press, ask = all.ask }
  end
  if not gui and not st.busy then
    if picked and picked ~= BULK then table.insert(out.hints, 1, { "space", "select" }) end
    if #model.selected_rows(model.rows()) > 0 then
      out.hints[#out.hints + 1] = { "n", "clear" }
      out.hints[#out.hints + 1] = { "x", "remove" }
    end
  end
  return out
end

bone.ui.page({
  name = "catalog", title = "Catalog", group = "Plugins", icon = "bag", desc = "Plugins and libraries to add", own = true,
  view = view,
  badge = function()
    local n = updates()
    return n > 0 and n or nil
  end,
  enter = function()
    M.load(5)
    show("plugin")
    if not model.st.busy then model.st.note = nil end
  end,
  on_key = function(k, row)
    if k == "1" or k == "2" then show(KINDS[tonumber(k)])
    elseif k == "r" then model.on_key("r")
    elseif keylabel.is_gui() or not row or not model.st.entries then return false
    elseif k == "space" then
      if aim(row.pane == "main" and row.id:sub(#"entry:" + 1) or picked) then model.on_key("space") end
    elseif k == "a" or k == "n" then model.on_key(k)
    elseif k == "enter" and row.pane == "main" and row.id ~= BULK then return ticked() or false
    elseif k == "x" and not model.st.busy and #model.selected_rows(model.rows()) > 0 then
      model.on_key("x")
      local ask = model.st.ask
      model.st.ask = nil
      return ask and { ask = ask.text:sub(1, 1):upper() .. ask.text:sub(2), press = function()
        model.st.ask = ask
        model.on_key("y")
      end } or true
    else return false end
    return true
  end,
})

return M
