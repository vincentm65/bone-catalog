local M = {}

local catalog = require("bone.catalog")
local plugin_icon = require("bone.plugin_icon")
local keylabel = require("bone.keylabel")
local KINDS = { "plugin", "tui" }
local ORDER = { "update", "available", "installed", "local", "unavailable" }
local WORKS = { both = "Terminal and desktop", core = "Terminal and desktop", tui = "Terminal", gui = "Desktop" }
local TRUST = "Its Lua runs with your permissions"
local STATUS = { update = "Update available", installed = "Installed", ["local"] = "Installed" }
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

local function run(e, key)
  local st = model.st
  st.selected = {}
  for i, row in ipairs(model.rows()) do
    if row.name == e.name then
      st.sel = i
      model.on_key(key)
      model.on_key("y")
      return
    end
  end
end

local function update_all()
  local st = model.st
  st.selected = {}
  for _, e in ipairs(model.rows()) do st.selected[e.name] = e.state == "update" or nil end
  model.on_key("enter")
  model.on_key("y")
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

local function matches(e, query)
  local text = (catalog.label(e) .. " " .. e.name .. " " .. (e.description or "")):lower()
  for word in query:lower():gmatch("%S+") do
    if not text:find(word, 1, true) then return false end
  end
  return true
end

local function short(e, row)
  if keylabel.is_gui() then return row end
  row.desc, row.icon, row.button, row.state, row.detail = "", nil, nil, nil, true
  row.right = e.state == "installed" and "Installed" or version(e)
  row.select = function() picked = e.name end
  return row
end

local function listed_pick(by)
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
  local st, n = model.st, updates()
  local note = model.note()
  local out = {
    overview = query == "", loading = not st.entries, search = "Search the catalog",
    subtitle = st.busy and note:sub(1, 1):upper() .. note:sub(2) or not st.entries and "Plugins and libraries to add"
      or n == 0 and "Everything is up to date" or ("%d update%s"):format(n, n == 1 and "" or "s"),
    note = note ~= "" and { text = note, bad = st.note and st.note[2] and true or nil } or nil,
    tabs = { items = { "Plugins", catalog.desktop() and "GUIs" or "TUIs" }, on = st.page == "tui" and 2 or 1,
      pick = function(i) st.page, picked = KINDS[i], nil end },
    hints = { { "1-2", "kind" }, { "r", "refresh" } },
  }
  if not st.entries then
    out.sections = { { empty = st.err or "Loading…", always = true, rows = st.err and { { id = "retry", title = "Try again", go = true,
      press = function() model.on_key("r") end } } or nil } }
    return out
  end
  local by, waiting = {}, 0
  for _, e in ipairs(model.rows()) do
    waiting = waiting + (e.state == "update" and 1 or 0)
    if matches(e, query) then
      by[e.state] = by[e.state] or {}
      table.insert(by[e.state], short(e, { id = "entry:" .. e.name, title = catalog.label(e), desc = e.blocked or e.description or "",
        icon = plugin_icon(e.name), right = version(e), button = button(e), state = e.state == "installed" and "Installed" or nil,
        press = function() return pick(e.name) end }))
    end
  end
  if not keylabel.is_gui() then picked = listed_pick(by) end
  for _, e in ipairs(model.rows()) do
    if e.name == picked then out.detail = side(e) end
  end
  for _, rows in pairs(by) do
    for _, row in ipairs(rows) do row.current = row.id == "entry:" .. tostring(picked) end
  end
  out.sections = {}
  for _, state in ipairs(ORDER) do
    if by[state] then out.sections[#out.sections + 1] = { title = catalog.HEAD[state], rows = by[state] } end
  end
  if #out.sections == 0 then
    out.sections[1] = { empty = query ~= "" and "No matches" or st.page == "tui" and "Nothing here for this app yet" or "The catalog is empty" }
  end
  if waiting > 0 and not st.busy then
    out.action = { label = "Update all", key = "u", hint = "update all", press = update_all,
      ask = ("Update %d package%s? %s."):format(waiting, waiting == 1 and "" or "s", waiting == 1 and TRUST or "Their Lua runs with your permissions") }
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
    model.st.page, picked = "plugin", nil
    if not model.st.busy then model.st.note = nil end
  end,
  on_key = function(k)
    if k == "1" or k == "2" then model.st.page, picked = KINDS[tonumber(k)], nil
    elseif k == "r" then model.on_key("r")
    else return false end
    return true
  end,
})

return M
