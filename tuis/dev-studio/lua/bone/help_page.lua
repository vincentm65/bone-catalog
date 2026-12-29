local help = require("bone.help")
local keylabel = require("bone.keylabel")
local TABS = { "Commands", "Keys", "Docs", "About" }
local tab, doc, focus, cache, updater = 1, nil, nil, {}, nil
local page

local function read(text, title)
  doc = { text = text, title = title, close = function()
    doc = nil
    return focus
  end }
end

local function choose(it, id)
  return function()
    focus = id
    if help.choose(it, read) then page:close() end
  end
end

local function caps(it)
  local out = {}
  for alt in ((it.keys or it.label) .. " / "):gmatch("(.-) / ") do
    if alt ~= "" then out[#out + 1] = keylabel.format(alt) end
  end
  return out
end

local function list(query)
  local key = tab .. ":" .. query
  if cache.key == key then return cache.sections end
  local sections, by = {}, {}
  for i, it in ipairs(help.list(tab, query)) do
    local group = tab == 1 and "Commands" or tab == 2 and (it.meta:match("^(.-) · ") or it.meta) or it.section and "Sections" or "Guides"
    if not by[group] then
      by[group] = { title = group, rows = {} }
      sections[#sections + 1] = by[group]
    end
    local id = tab .. ":" .. i
    local row = { id = id, title = it.label, desc = ((it.desc or ""):gsub("^%l", string.upper)) }
    if tab == 1 then row.term, row.press = true, choose(it, id)
    elseif tab == 2 then row.keys, row.context, row.title = caps(it), it.context, it.label
    else
      row.state, row.go, row.press = it.meta, true, choose(it, id)
      if keylabel.is_gui() then row.desc = nil end
    end
    table.insert(by[group].rows, row)
  end
  if #sections == 0 then sections[1] = { empty = "No matches" } end
  cache = { key = key, sections = sections }
  return sections
end

local function check()
  updater = require("bone.update").page({}, {
    changed = function() page:update() end,
    close = function() updater = nil end,
  })
end

local function press(i)
  return function()
    updater.st.sel = i
    updater.on_key("enter")
  end
end

local function update_section()
  if not updater then
    return { { title = "Updates", rows = { { id = "check", title = "Check for updates", desc = "Looks for a newer bone and newer plugins",
      go = true, press = check } } } }
  end
  local st = updater.st
  local title, sub = require("bone.update").title(st)
  local rows = { { id = "status", title = title:sub(1, 1):upper() .. title:sub(2), desc = sub, bad = st.failed and true or nil } }
  local out = { { title = "Updates", rows = rows } }
  if st.failed then out[#out + 1] = { text = st.failed } end
  if st.note then out[#out + 1] = { text = st.note[1] } end
  if st.step == "applying" or st.step == "done" then
    for i, e in ipairs(st.log) do
      rows[#rows + 1] = { id = "log:" .. i, title = e.text,
        state = e.state == "active" and "Working…" or e.state == "error" and "Failed" or "Done" }
    end
  end
  local actions = {}
  for i, r in ipairs(updater.rows()) do
    if r.plugin then
      actions[i] = { id = "plugin:" .. r.plugin.name, title = r.label, value = st.picked[r.plugin.name] or false, set = press(i) }
    else
      actions[i] = { id = "update:" .. r.action, title = r.label, go = true, press = press(i) }
    end
  end
  if #actions > 0 then out[#out + 1] = { rows = actions } end
  local changes = st.step == "ready" and st.core and st.found.changes or {}
  if #changes > 0 then
    local new = {}
    for i = 1, math.min(#changes, 12) do new[i] = { id = "change:" .. i, title = changes[i] } end
    out[#out + 1] = { title = #changes > 12 and ("What changed, 12 of %d"):format(#changes) or "What changed", rows = new }
  end
  return out
end

local function about()
  local out = { { title = "bone", rows = {
    { id = "version", title = "Version", right = bone.version },
    bone.build.commit and { id = "build", title = "Build", right = bone.build.commit } or nil,
  } } }
  for _, section in ipairs(update_section()) do out[#out + 1] = section end
  return out
end

local function switch(i)
  tab, doc = i, nil
end

page = bone.ui.page({
  name = "help", title = "Help", group = "", icon = "question", desc = "Commands, keys and docs", own = true,
  view = function(query)
    if doc then return { doc = doc } end
    return {
      tabs = { items = TABS, on = tab, pick = switch }, search = tab < 4 and "Search help" or nil,
      hints = { { "1-4", "tab" } }, sections = tab < 4 and list(query) or about(),
    }
  end,
  enter = function(topic)
    tab, doc, cache = 1, nil, {}
    if topic then
      tab = 3
      read(help.find(topic))
    end
    if updater then updater.st.closed = nil end
  end,
  leave = function()
    if not updater then return end
    if updater.st.step == "applying" then updater.st.closed = true else updater = nil end
  end,
  on_key = function(k)
    if not k:match("^[1-4]$") then return false end
    switch(tonumber(k))
    return true
  end,
})
