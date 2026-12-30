local M = {}

local last
local gen = 0
local pending

local function index(list, value)
  for i, v in ipairs(list or {}) do
    if v == value then return i end
  end
end

local function current(providers)
  for _, p in ipairs(providers or {}) do
    if p.current then return p end
  end
end

local function default_list(cb)
  bone.request("model/list", {}, function(all, err)
    if err then return bone.notify("cannot list models: " .. tostring(err), "error") end
    cb(all or {})
  end)
end

function M.label(provider, model)
  return (not provider or provider == model) and model or (provider .. " · " .. model)
end

local FAMILIES = { claude = "Claude ", gpt = "GPT-", deepseek = "DeepSeek " }

function M.pretty(model)
  local family, rest = tostring(model or ""):match("^(%a+)%-(.+)$")
  if not FAMILIES[family] or rest:find("%d%d%d%d") or rest:find("[^%w%.%-]") then return model end
  local out = {}
  for word in rest:gmatch("[^%-]+") do
    local before = out[#out]
    if word:match("^%d+$") and before and before:match("^%d+$") then
      out[#out] = before .. "." .. word
    else
      out[#out + 1] = word:sub(1, 1):upper() .. word:sub(2)
    end
  end
  return FAMILIES[family] .. table.concat(out, " ")
end

function M.title(provider)
  for _, p in ipairs(require("bone.setup").PRESETS) do
    if p.name == provider and p.name ~= "local" then
      return (p.title:match("^(.-)%s*%(") or p.title)
    end
  end
  return provider
end

local function is_gui()
  return require("bone.keylabel").is_gui()
end

function M.missing_key(p)
  if not p or p.has_key or (p.type and p.type ~= "") then return false end
  local url = p.base_url or ""
  return not (url:find("://localhost") or url:find("://127%.") or url:find("://%[::1%]") or url:find("://0%.0%.0%.0"))
end

local function list(cb)
  bone.model.list(function(providers, err)
    if err then return bone.notify("cannot list models: " .. tostring(err), "error") end
    table.sort(providers, function(a, b)
      if a.current ~= b.current then return a.current end
      return a.name < b.name
    end)
    gen = gen + 1; last = providers
    cb(providers)
  end)
end

for _, event in ipairs({ "chat/shown", "settings/changed", "session/changed", "core/reloaded" }) do
  bone.on(event, function(ev)
    local p = ev and ev.path
    if not p or p == "" or p == "provider" or tostring(p):match("^providers%.") then
      gen = gen + 1; local g = gen; last = nil
      bone.model.list(function(r) if g == gen then last = r end end)
    end
  end)
end

function M.use(provider, model)
  local mine = { session_id = (bone.chat.session() or {}).session_id, model = model }
  pending = mine
  bone.request("model/use", { session_id = mine.session_id, provider = provider, model = model }, function(all, err)
    if pending == mine then pending = nil end
    last = nil
    local name = M.label((all or {}).provider or provider, model)
    bone.notify(err and ("cannot switch the model: " .. tostring(err))
      or (all or {}).session_only and ("model: " .. name .. " (this agent only)")
      or ((is_gui() and "model: " or "Saved · Model = ") .. name), err and "error" or nil)
  end)
end

function M.cycle(step)
  local sid = (bone.chat.session() or {}).session_id
  list(function(providers)
    local p = (bone.chat.session() or {}).session_id == sid and current(providers)
    if not p then return end
    if #p.models < 2 then return bone.notify(p.name .. " has one model; /model adds another") end
    local going = pending and pending.session_id == sid and pending.model
    local at = index(p.models, going) or index(p.models, p.model)
    M.use(p.name, p.models[(at - 1 + step) % #p.models + 1])
  end)
end

function M.remove(model, provider, done)
  list(function(providers)
    local here = current(providers)
    if not here then return end
    local name = provider or here.name
    if name == here.name and model == here.model then
      return bone.notify(model .. " is in use; switch to another first", "error")
    end
    default_list(function(all)
      local p
      for _, q in ipairs(all) do if q.name == name then p = q end end
      if not p then return end
      if model == p.model then
        return bone.notify(model .. " is " .. p.name .. "'s default model; make another the default first"
          .. " (/model in a main chat, or /config)", "error")
      end
      if not index(p.models, model) then return bone.notify(p.name .. " has no model " .. model, "error") end
      local rest = {}
      for _, m in ipairs(p.models) do
        if m ~= model then rest[#rest + 1] = m end
      end
      bone.settings.set("providers." .. p.name .. ".models", rest, function(_, err)
        last = nil
        bone.notify(err and ("cannot save: " .. tostring(err)) or ("removed " .. model), err and "error" or nil)
        if done and not err then done() end
      end)
    end)
  end)
end

local LEVELS = { { "default", "Default" }, { "low", "Low" }, { "medium", "Medium" }, { "high", "High" },
  { "xhigh", "XHigh" }, { "max", "Max" }, { "none", "Off" } }

function M.pick()
  local here, base, picker, closed
  local by_name, defaults = {}, {}
  local thinking, queue, busy, fills = {}, {}, false, 0
  local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
  local function fill()
    fills = fills + 1
    local mine = fills
    default_list(function(all)
      defaults = {}
      for _, p in ipairs(all) do defaults[p.name] = p end
      list(function(providers)
        if closed or mine ~= fills then return end
        if not busy then thinking = {} end
        here = current(providers)
        base = here and defaults[here.name]
        local items = {}
        for _, p in ipairs(providers) do
          by_name[p.name] = p
          for _, m in ipairs(p.models) do
            local on = p.current and m == p.model
            items[#items + 1] = { provider = p.name, model = m, current = on, section = M.title(p.name),
              text = table.concat({ M.pretty(m), m, p.name, M.title(p.name) }, " ") }
          end
        end
        items[#items + 1] = { edit = true, text = "Manage models edit providers" }
        picker:set_items(items)
      end)
    end)
  end
  local function save()
    local name, level = next(queue)
    busy = name ~= nil
    if not busy then return not closed and fill() end
    queue[name] = nil
    local path = "providers." .. name .. ".reasoning_effort"
    local function saved(_, err)
      if err then bone.notify("cannot save: " .. tostring(err), "error") end
      save()
    end
    if level == "default" then
      bone.settings.reset(path, saved)
    else
      bone.settings.set(path, level, saved)
    end
  end
  local function think(name, level)
    thinking[name], queue[name] = level, level
    if not busy then save() end
  end
  picker = bone.ui.select({}, {
    prompt = "Model",
    placeholder = "Search models",
    place = { width = 400, height = 520, above = "composer-model", shift = -30 },
    loading = true,
    row = function(it)
      if it.edit then return { title = "Manage models", icon = "gear", go = true, pin = true } end
      local logo = is_gui() and require("bone.desktop.logos").path(it.provider, require("bone.nodes.style").dark()) or nil
      return { title = M.pretty(it.model), check = it.current, image = logo, icon = not logo and "model" or nil }
    end,
    format = function(it) return it.text end,
    section = function(it) return it.section end,
    create = function(query)
      query = trim(query)
      if here and base and query ~= "" and not index(base.models, query) then
        return "+ add " .. query, M.title(here.name)
      end
    end,
    strip = function(match)
      local it = match and match.item
      local name = it and it.provider or here and here.name
      local p = name and by_name[name]
      if not p then return end
      local level, at, names = thinking[name] or p.reasoning_effort or "default", nil, {}
      for i, l in ipairs(LEVELS) do
        names[i] = l[2]
        if l[1] == level then at = i end
      end
      if not at then
        at = #names + 1
        names[at] = level
      end
      return { label = "Thinking", note = "for " .. M.title(name), names = names, current = at,
        pick = function(i) think(name, LEVELS[i] and LEVELS[i][1] or level) end }
    end,
    on_create = function(query)
      closed = true
      local name, model = here.name, trim(query)
      local models = { unpack(base.models) }
      if not index(models, model) then models[#models + 1] = model end
      bone.settings.set("providers." .. name .. ".models", models, function(_, err)
        if err then return bone.notify("cannot save: " .. tostring(err), "error") end
        M.use(name, model)
      end)
    end,
    on_choice = function(it)
      closed = true
      if it and it.edit then return require("bone.config").open("providers") end
      if it and not it.current then M.use(it.provider, it.model) end
    end,
    on_delete = function(it)
      if it.provider then M.remove(it.model, it.provider, fill) end
    end,
    footer = "type to filter or name a model to add · ←→ thinking · enter switch · del remove · esc close",
    question = function(match)
      if match.create then
        return trim(match.create) .. " is not in the provider's list", "add anyway"
      end
      local it = match.item
      if it.provider and not it.current and not is_gui() and M.missing_key(by_name[it.provider]) and it.provider ~= (here or {}).name then
        return it.provider .. " has no API key", "switch anyway"
      end
    end,
  })
  fill()
end

function M.complete(token)
  if not last then list(function() end) end
  local p, out = current(last), {}
  for _, m in ipairs(p and p.models or {}) do
    if m:sub(1, #token) == token then
      out[#out + 1] = { value = m, desc = m == p.model and "in use" or nil }
    end
  end
  return out
end

return M
