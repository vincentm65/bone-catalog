local M = {}

M.last_tab = bone.plugin and bone.plugin.carried and bone.plugin.carried("bone.settings_tab") or nil
if bone.plugin and bone.plugin.carry then
  bone.plugin.carry("bone.settings_tab", function() return M.last_tab end)
end

local RANGES = {
  tool_preview_lines = { 0, 100, 1 },
  diff_preview_lines = { 0, 200, 1 },
  prompt_max_height = { 1, 40, 1 },
  timeoutlen = { 0, 5000, 50 },
}
local NO_MAX = 1000000000

function M.format_int(n)
  local s = tostring(math.floor(n + 0.5))
  if math.abs(n) < 1000 then return s end
  local sign, digits = s:match("^(-?)(%d+)$")
  if not digits then return s end
  return sign .. digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
end

local function range_of(row)
  local min = row.min or ((tonumber(row.default) or 0) < 0 and -NO_MAX) or 0
  return min, row.max or NO_MAX
end

local function number_error(row, value)
  local min, max = range_of(row)
  local whole = value and (row.type ~= "integer" or value % 1 == 0)
  if not whole or value < min or value > max then
    local what = whole and "" or (row.type == "integer" and "a whole number " or "a number ")
    return ("%s must be %sbetween %s and %s"):format(row.label, what, min, max)
  end
end

local function step_of(row)
  if row.step then return row.step end
  local d = math.abs(tonumber(row.default) or 0)
  if row.type ~= "integer" and d % 1 ~= 0 then return 0.1 end
  local step = 1
  while d >= step * 100 do step = step * 10 end
  return step
end

local function option_rows(scope, group, hide)
  local rows = {}
  local names = bone.o.names()
  table.sort(names)
  for _, name in ipairs(names) do
    local ok, info = pcall(bone.o.info, name)
    if ok and info and not (hide and hide(name)) then
      rows[#rows + 1] = {
        kind = "option",
        name = name,
        label = name:gsub("_", " "),
        type = info.type,
        choices = info.choices,
        value = info.value,
        default = info.default,
        desc = info.desc or "",
        path = scope .. "." .. name,
        group = group and group(name) or nil,
      }
      local range = scope == "tui" and RANGES[name]
      if range then
        local r = rows[#rows]
        r.type, r.min, r.max, r.step = "integer", range[1], range[2], range[3]
        r.desc = ("%s (%d–%d)"):format(r.desc, r.min, r.max)
      end
    end
  end
  if group then
    table.sort(rows, function(a, b)
      if a.group ~= b.group then return a.group < b.group end
      return a.name < b.name
    end)
  end
  return rows
end

local function field_rows(page)
  local rows = {}
  for _, f in ipairs(page.fields or {}) do
    if type(f.header) == "string" then
      rows[#rows + 1] = { kind = "header", label = f.header, desc = f.desc or "" }
    elseif type(f.key) == "string" then
      local path = page.name .. "." .. f.key
      local saved = bone.settings.get(path)
      local ftype = f.type or (f.choices and "string") or type(f.default)
      rows[#rows + 1] = {
        kind = "field",
        name = f.key,
        label = f.label or f.key:gsub("_", " "),
        type = ftype == "boolean" and "boolean" or ftype,
        choices = f.choices,
        value = saved == nil and f.default or saved,
        default = f.default,
        min = f.min,
        max = f.max,
        step = f.step,
        desc = f.desc or "",
        path = path,
        saved = saved ~= nil,
      }
    end
  end
  return rows
end

local versions = {}

local function manifest_pages(titles, descs)
  local pages = {}
  local dir = bone.config_dir and (bone.config_dir .. "/plugins")
  for _, e in ipairs(dir and bone.fs.list(dir) or {}) do
    if e.type == "dir" and e.name:sub(1, 1) ~= "." then
      local f = io.open(dir .. "/" .. e.name .. "/manifest.json")
      if f then
        local text = f:read("*a")
        f:close()
        local ok, m = pcall(bone.json.decode, text)
        if ok and type(m) == "table" then
          titles[e.name] = require("bone.catalog").label({ name = e.name, title = m.title })
          local d = type(m.description) == "string" and m.description or (type(m.desc) == "string" and m.desc or nil)
          if d and d ~= "" then descs[e.name] = d end
          versions[e.name] = type(m.version) == "string" and m.version or nil
          if type(m.settings) == "table" and #m.settings > 0 then
            pages[#pages + 1] = { name = e.name, title = titles[e.name], fields = m.settings }
          end
        end
      end
    end
  end
  return pages
end

local catalog_page = require("bone.catalog_page")
require("bone.help_page")

local NAV = {
  { "Preferences",
    { id = "appearance", label = "Appearance", icon = "palette", desc = "How bone looks on this computer." },
    { id = "chat", label = "Chat", icon = "chat", desc = "How messages, reasoning and tool calls are shown." } },
  { "Agent", at = 3,
    { id = "providers", tab = "providers", label = "Models and providers", icon = "model", desc = "The services bone can use, and the models each one offers." },
    { id = "tools", tab = "tools", label = "Tools", icon = "wrench", desc = "What the agent is allowed to use." },
    { id = "compact", tab = "compact", label = "Compaction", icon = "compress", desc = "How long chats are shortened to free up memory." },
    { id = "hooks", tab = "hooks", label = "Hooks", icon = "hook", desc = "Lua that runs at set points in a chat." } },
  { "Plugins",
    { id = "plugins", tab = "plugins", label = "Installed", icon = "layers", desc = "The plugins on this computer." } },
  { "Activity" },
  { "",
    { id = "advanced", label = "Advanced", icon = "sliders", desc = "Input, timing and everything else." } },
}

function M.nav()
  local out = {}
  for _, base in ipairs(NAV) do
    local group, pages = { unpack(base) }, {}
    for name, spec in pairs(bone.ui.pages) do
      if spec.group == base[1] then
        pages[#pages + 1] = { id = name, tab = name, label = spec.title, icon = spec.icon or "plug", desc = spec.desc,
          badge = spec.badge, order = spec.order or 100 }
      end
    end
    table.sort(pages, function(a, b)
      if a.order ~= b.order then return a.order < b.order end
      return a.label < b.label
    end)
    for i, item in ipairs(pages) do table.insert(group, base.at and base.at + i - 1 or #group + 1, item) end
    if #group > 1 then out[#out + 1] = group end
  end
  return out
end

local function tabs(titles, descs)
  local out = {
    { name = "general", title = "General" },
    { name = "providers", title = "Providers" },
    { name = "plugins", title = "Plugins" },
    { name = "tools", title = "Tools" },
    { name = "hooks", title = "Hooks" },
  }
  local fixed = #out
  local seen = {}
  local declared = {}
  for _, p in ipairs(bone._settings_pages or {}) do
    declared[#declared + 1] = p
  end
  for _, p in ipairs(manifest_pages(titles, descs)) do
    declared[#declared + 1] = p
  end
  table.sort(declared, function(a, b)
    return tostring(a.title):lower() < tostring(b.title):lower()
  end)
  for _, p in ipairs(declared) do
    if not seen[p.name] then
      seen[p.name] = true
      out[#out + 1] = { name = p.name, title = p.title, page = p, section = p.name == "compact" and 1 or 3 }
    end
  end
  for name, spec in pairs(bone.ui.pages) do
    if not seen[name] then
      out[#out + 1] = { name = name, title = spec.title, page = { name = name, title = spec.title, fields = {} }, section = spec.own and 1 or 3 }
    end
  end
  return out, fixed
end

function M.new(want, opts)
  local gui = opts.scope == "gui"
  local function said(tui_text, gui_text)
    if gui then return gui_text end
    return tui_text
  end
  local function saved_text(label, value)
    if type(value) == "boolean" then
      value = value and "on" or "off"
    elseif type(value) == "table" then
      value = table.concat(value, ", ")
    elseif value == nil or value == "" then
      value = "none"
    end
    label = tostring(label)
    return "Saved · " .. label:sub(1, 1):upper() .. label:sub(2) .. " = " .. tostring(value)
  end
  local titles, descs = {}, {}
  local tab_list, fixed = tabs(titles, descs)
  local st = {
    tabs = tab_list,
    fixed = fixed,
    tab = 1,
    sel = 1,
    edit = nil,
    query = "",
    search = false,
    note = nil,
    providers = nil,
    prov = nil,
    keys = {},
    ask = nil,
    core_plugins = nil,
    tools = nil,
    hooks = nil,
  }
  local open_at = want
  if not gui and (not want or want == "") then open_at = M.last_tab end
  if open_at and open_at ~= "" then
    for i, t in ipairs(st.tabs) do
      if t.name == open_at or t.title:lower() == open_at:lower() then
        st.tab = i
      end
    end
  end
  local function redraw()
    opts.changed()
  end

  local save, reset, toggle_tool, toggle_plugin, save_provider_field
  local function load_providers(after)
    bone.model.list(function(list, err)
      st.providers = list or {}; if gui and want == "providers" and not st.prov then for i, p in ipairs(st.providers) do if p.current then st.sel = i; break end end end
      if err then
        st.note = { "cannot list providers: " .. tostring(err), "ErrorMsg" }
      end
      if after then after() end
      redraw()
    end)
    bone.request("secrets/list", {}, function(names)
      st.keys = {}
      for _, n in ipairs(names or {}) do
        st.keys[n] = true
      end
      redraw()
    end)
  end

  local function provider_info(name)
    for _, p in ipairs(st.providers or {}) do
      if p.name == name then
        return p
      end
    end
  end

  local EFFORTS = { "default", "low", "medium", "high", "xhigh", "max", "none" }
  local APIS = { "auto", "completions", "responses", "anthropic" }

  local function blank_provider()
    return { name = "", base_url = "", model = "", type = "", key = "", api_key_env = "" }
  end

  local function provider_rows(pv)
    local out
    if pv.new then
      local d = pv.draft
      out = {
        { kind = "pfield", key = "name", label = "Name", type = "string", value = d.name, desc = "letters, digits, _ and -" },
        { kind = "pfield", key = "base_url", label = "URL", type = "string", value = d.base_url, desc = "the OpenAI-compatible endpoint, ending in /v1" },
        { kind = "pfield", key = "model", label = "Model", type = "string", value = d.model, desc = "the model name the server knows" },
        { kind = "pfield", key = "type", label = "Type", type = "string", value = d.type, desc = "a Lua provider type (from a plugin); empty: OpenAI-compatible" },
        { kind = "pfield", key = "key", label = "API key", type = "secret", value = d.key, desc = "saved in ~/.bone/secrets.json, readable only by you" },
        { kind = "pfield", key = "api_key_env", label = "Key variable", type = "string", value = d.api_key_env, desc = "or an environment variable that holds the key" },
        { kind = "paction", action = "save", label = "Save" },
      }
      for _, r in ipairs(out) do r.pv = pv end
      return out
    end
    local p = provider_info(pv.name) or {}
    local base = "providers." .. pv.name
    local function changed(key)
      return not p.added and bone.settings.get(base .. "." .. key) ~= nil
    end
    local env = bone.settings.get(base .. ".api_key_env") or ""
    local key_text = st.keys[pv.name] and "saved" or (env ~= "" and ("from $" .. env)) or (p.has_key and "set in core.lua") or "none"
    out = {
      { kind = "pfield", key = "model", label = "Model", type = "string", value = p.model, changed = changed("model") },
      { kind = "pfield", key = "models", label = "Models", type = "string", value = table.concat(p.models or {}, ", "),
        changed = changed("models"), desc = "the models /model and " .. require("bone.keylabel").for_action("next_model") .. " switch between, by commas; empty: core.lua's" },
      { kind = "pfield", key = "base_url", label = "URL", type = "string", value = p.base_url, changed = changed("base_url") },
      { kind = "pfield", key = "type", label = "Type", type = "string", value = p.type or "", changed = changed("type"),
        desc = "a Lua provider type (from a plugin); empty: OpenAI-compatible" },
      { kind = "pfield", key = "reasoning_effort", label = "Reasoning effort", type = "choice", choices = EFFORTS,
        value = p.reasoning_effort or "default", changed = changed("reasoning_effort"),
        desc = "default sends nothing (the provider chooses)" },
      { kind = "pfield", key = "supports_images", label = "Accept images", type = "boolean", value = p.supports_images ~= false,
        changed = changed("supports_images"), desc = "allow screenshots for a vision-enabled model; disable for text-only models" },
      { kind = "pfield", key = "stream_usage", label = "Stream usage", type = "boolean", value = p.stream_usage ~= false,
        changed = changed("stream_usage"), desc = "ask for token usage while streaming (some servers refuse it)" },
      { kind = "pfield", key = "key", label = "API key", type = "secret", value = key_text,
        desc = "enter types a new key (saved in ~/.bone/secrets.json, readable only by you); empty removes the saved one" },
      { kind = "pfield", key = "api_key_env", label = "Key variable", type = "string", value = env,
        desc = "an environment variable that holds the key" },
      { kind = "pfield", key = "replay_reasoning", label = "Replay reasoning", type = "choice", choices = { "auto", "on", "off" },
        value = p.replay_reasoning == nil and "auto" or (p.replay_reasoning and "on" or "off"), changed = changed("replay_reasoning"),
        desc = "send reasoning back with past messages; auto does once the server streams some" },
      { kind = "pfield", key = "api", label = "API", type = "choice", choices = APIS,
        value = p.api_auto and "auto" or p.api or "completions", changed = changed("api"),
        desc = (p.api_auto and ("auto picks " .. (p.api or "completions") .. " for this URL; ") or "")
          .. "set it for a gateway that forwards /responses or /messages" },
      { kind = "pfield", key = "compact_limit", label = "Compaction limit", type = "integer", value = p.compact_limit,
        changed = changed("compact_limit"), desc = "tokens before proactive compaction; unset: global compact.limit; 0: disabled (overflow retry unchanged)" },
    }
    if not p.current then
      out[#out + 1] = { kind = "paction", action = "use", label = "Use this provider" }
    end
    if p.added then
      out[#out + 1] = { kind = "paction", action = "delete", label = "Delete this provider" }
    elseif bone.settings.get(base) ~= nil then
      out[#out + 1] = { kind = "paction", action = "undo", label = "Undo changes (back to core.lua)" }
    end
    for _, r in ipairs(out) do r.pv = pv end
    return out
  end

  local function load_plugins()
    bone.request("plugin/list", {}, function(list)
      st.core_plugins = list or {}
      redraw()
    end)
  end

  local function load_tools()
    bone.request("lua/call", { name = "tool/list" }, function(list)
      st.tools = type(list) == "table" and list or {}
      redraw()
    end)
  end

  local function load_hooks()
    bone.request("lua/call", { name = "hook/list" }, function(list)
      st.hooks = type(list) == "table" and list or {}
      redraw()
    end)
  end

  local function hook_rows()
    local rows, point = {}, nil
    for _, h in ipairs(st.hooks or {}) do
      if h.point ~= point then
        point = h.point
        rows[#rows + 1] = { kind = "header", label = point, desc = "" }
      end
      rows[#rows + 1] = { kind = "hook", name = h.point, label = h.where or "?", priority = h.priority or 0, desc = "" }
    end
    return rows
  end

  local function saved_list(path)
    local saved = bone.settings.get(path)
    return type(saved) == "table" and saved or {}
  end

  local function tool_rows()
    local rows, off = {}, {}
    for _, n in ipairs(saved_list("tools.disabled")) do
      off[n] = true
    end
    for _, t in ipairs(st.tools or {}) do
      rows[#rows + 1] = { kind = "tool", name = t.name, label = t.name, desc = t.description or "", on = not off[t.name] }
    end
    table.sort(rows, function(a, b)
      return a.name < b.name
    end)
    return rows
  end

  local function plugin_rows()
    local rows, by = {}, {}
    local off = {}
    for _, n in ipairs(saved_list("plugins.disabled")) do
      off[n] = true
    end
    local function add(name)
      if not by[name] then
        by[name] = { kind = "plugin", name = name, label = titles[name] or name, desc = descs[name] or "", tui = false, core = false }
        rows[#rows + 1] = by[name]
      end
      return by[name]
    end
    for _, p in ipairs(bone.plugin.list()) do
      local r = add(p.name)
      r.tui, r.tui_loaded, r.error = true, p.loaded, p.error
    end
    for _, p in ipairs(st.core_plugins or {}) do
      if p.core then
        local r = add(p.name)
        r.core, r.core_loaded = true, p.loaded
      end
    end
    for i, t in ipairs(st.tabs) do
      if t.section == 3 then
        local r = add(t.name)
        r.label, r.page = t.title, i
        if r.desc == "" and type(t.page.desc) == "string" then r.desc = t.page.desc end
        r.kind = (r.tui or r.core) and "plugin" or "page"
      end
    end
    for _, r in ipairs(rows) do
      r.on = not off[r.name]
    end
    table.sort(rows, function(a, b)
      return a.name < b.name
    end)
    return rows
  end

  local function seek(list, from, dir, pane)
    local function skip(r) return r.kind == "header" or pane and r.pane ~= pane end
    local i = math.max(1, math.min(from, math.max(#list, 1)))
    while list[i] and skip(list[i]) do i = i + dir end
    if not list[i] then
      i = math.max(1, math.min(from, math.max(#list, 1)))
      while list[i] and skip(list[i]) do i = i - dir end
    end
    return list[i] and i or 1
  end

  local function leave()
    local spec = st.host
    st.host, st.page_view, st.detail, st.plugin_open, st.sel_id, st.moved, st.screen, st.chosen = nil, nil, nil, nil, nil, nil, nil, nil
    if spec then
      spec.redraw = nil
      if spec.leave then spec.leave() end
    end
  end

  local function retab()
    local names = {}
    for name in pairs(bone.ui.pages) do names[#names + 1] = name end
    table.sort(names)
    for _, e in ipairs(bone.fs.list(bone.config_dir .. "/plugins") or {}) do names[#names + 1] = e.name end
    local sign = table.concat(names, "/")
    if sign == st.sign then return end
    local again = st.sign ~= nil
    st.sign = sign
    if not again then return end
    local here = st.tabs[st.tab]
    st.tabs, st.tab = tabs(titles, descs), nil
    for i, t in ipairs(st.tabs) do if t.name == here.name then st.tab = i end end
    if not st.tab then
      st.tabs[#st.tabs + 1] = here
      st.tab = #st.tabs
    end
    load_plugins()
  end

  local function sync()
    retab()
    local spec = not st.installed and bone.ui.pages[st.tabs[st.tab].name] or nil
    if spec == st.host then return end
    leave()
    st.host = spec
    if spec then
      spec.redraw = redraw
      local arg = spec.arg or st.arg
      spec.arg, st.arg, st.direct = nil, nil, (arg or "") ~= ""
      if spec.screen and not gui then
        st.screen = spec.screen(arg)
      else
        st.focus = spec.enter and spec.enter(arg) or nil
      end
    end
  end

  local function plugin_detail(t, fields, used)
    local settings = {}
    for _, r in ipairs(fields) do
      if r.kind == "field" and not used[r.name] then settings[#settings + 1] = r.name end
    end
    return { title = t.title, subtitle = "Plugin", sections = {
      { title = #settings > 0 and "Settings" or nil, options = settings },
      { title = "Manage", quiet = true, rows = {
        { id = "plugin-updates", title = "Check for updates", go = true, press = function() opts.go("catalog") end },
        { id = "plugin-remove", title = "Remove plugin", danger = true,
          ask = "Remove " .. t.title .. "? It is moved to ~/.bone/plugins-backup.",
          press = function()
            require("bone.catalog").remove(t.name, function(ok, err)
              if ok then return opts.reopen("plugins") end
              st.note = { tostring(err), "ErrorMsg" }
              redraw()
            end)
          end },
      } },
    } }
  end

  local function haystack(r)
    local parts = {}
    for _, k in ipairs({ "label", "name", "desc", "model", "url", "path" }) do
      if type(r[k]) == "string" then parts[#parts + 1] = r[k] end
    end
    if r.value ~= nil and type(r.value) ~= "table" and r.type ~= "secret" then parts[#parts + 1] = tostring(r.value) end
    return table.concat(parts, " "):lower()
  end

  local function matches(r)
    local text = haystack(r)
    for word in st.query:lower():gmatch("%S+") do
      if not text:find(word, 1, true) then return false end
    end
    return true
  end

  local function own_row(t)
    for _, p in ipairs(plugin_rows()) do
      if p.name == t.name then
        p.id = "plugin"
        if not gui then p.select = function() st.plugin_open = true end end
        return p
      end
    end
    return {}
  end

  local function add_sections(out, sections, pane, t, fields)
    local by, quiet = {}, nil
    for _, r in ipairs(fields) do
      if r.kind == "field" then by[r.name] = r end
    end
    local function put(row)
      row.pane, row.quiet = pane, quiet
      out[#out + 1] = row
    end
    local used = {}
    for _, s in ipairs(sections or {}) do
      quiet = s.quiet
      if s.title then put({ kind = "header", label = s.title, desc = "" }) end
      if s.text then put({ kind = "header", label = s.text, desc = "", text = true }) end
      if s.chart then put({ kind = "header", label = "", desc = "", chart = s.chart }) end
      if s.empty and (s.always or #(s.rows or {}) == 0) then put({ kind = "header", label = s.empty, desc = "", empty = true }) end
      for _, option in ipairs(s.options or {}) do
        local name = type(option) == "table" and option[1] or option
        if by[name] then
          if type(option) == "table" then
            by[name].label, by[name].desc = option.title or by[name].label, option.desc or ""
          end
          used[name] = true
          by[name].id = by[name].path
          put(by[name])
        end
      end
      for _, row in ipairs(s.raw or {}) do
        row.id = row.id or row.kind .. ":" .. (row.key or row.action)
        put(row)
      end
      for _, item in ipairs(s.rows or {}) do
        local row = {}
        if item.plugin then
          row = own_row(t)
        else
          for k, v in pairs(item) do row[k] = v end
          row.kind, row.type = "item", item.type or type(item.value)
          row.id = item.id or item.title
        end
        row.label, row.desc = item.model and require("bone.models").pretty(item.model) or item.title or row.label, item.desc or row.desc or ""
        put(row)
      end
    end
    return used
  end

  local function split(list, detail_of, first)
    local t, out, chosen = st.tabs[st.tab], {}, nil
    for _, r in ipairs(list) do
      if st.query == "" or r.kind ~= "header" and r.kind ~= "new" and matches(r) then
        out[#out + 1] = r
        if r.kind ~= "header" and r.id == st.chosen then chosen = r end
      end
    end
    if not chosen and st.query == "" then chosen = first end
    for _, r in ipairs(out) do
      if not chosen and r.kind ~= "header" then chosen = r end
    end
    for _, r in ipairs(out) do
      r.pane = "main"
      if r.kind ~= "header" then
        r.current = r == chosen
        r.select = function() st.chosen = r.id end
      end
    end
    st.page_view, st.detail, st.lit, st.panes = {}, nil, true, true
    if chosen then
      local fields
      st.detail, fields = detail_of(chosen)
      add_sections(out, st.detail.sections, "detail", t, fields or {})
    end
    return out
  end

  local function installed_detail(r)
    local t = r.page and st.tabs[r.page] or { name = r.name, title = r.label, page = { name = r.name, fields = {} } }
    local fields, options = field_rows(t.page), {}
    for _, f in ipairs(fields) do options[#options + 1] = f.name end
    local about = { "Plugin" }
    if versions[r.name] then about[2] = versions[r.name] end
    about[#about + 1] = r.on and "on" or "off"
    about[#about + 1] = r.core and r.tui and "terminal and core" or r.core and "core" or "terminal"
    local detail = plugin_detail(t, fields, {})
    detail.title, detail.subtitle = r.label, table.concat(about, " · ")
    detail.sections[1] = { title = #options > 0 and "Options" or nil, options = options }
    table.insert(detail.sections, 1, { text = r.desc ~= "" and r.desc or nil, rows = {
      r.kind == "plugin" and { id = "plugin-on", title = "Enabled", value = r.on, set = function() toggle_plugin(r) end } or nil,
    } })
    if r.error then table.insert(detail.sections, 2, { title = "Problem", text = tostring(r.error) }) end
    return detail, fields
  end

  local function setting_detail(r)
    local sections, list = {}, r.type == "boolean" and { true, false } or r.choices or {}
    if #list > 0 then
      local rows = {}
      for i, c in ipairs(list) do
        local label = c == true and "On" or c == false and "Off" or tostring(c)
        rows[i] = { id = "choice:" .. label, title = label:sub(1, 1):upper() .. label:sub(2), figure = c == r.value and "✓" or nil,
          press = function() save(r, c) end }
      end
      sections[1] = { title = "Choices", rows = rows }
    else
      local own = {}
      for k, v in pairs(r) do own[k] = v end
      own.id, own.title, own.desc, own.group, own.current = r.id .. ":value", "Value", "", nil, nil
      sections[1] = { raw = { own } }
    end
    if r.default ~= nil and r.value ~= r.default then
      sections[2] = { rows = { { id = "reset", title = "Reset to default", press = function() reset(r) end } } }
    end
    return { row = r, sections = sections }
  end

  local function provider_detail(r)
    local pv = { name = r.name }
    if r.kind == "new" then
      st.draft = st.draft or blank_provider()
      pv = { new = true, draft = st.draft }
    end
    return { row = r, title = r.kind == "new" and "New provider" or nil, sections = { { raw = provider_rows(pv) } } }
  end

  local function tool_detail(r)
    return { row = r, sections = { { rows = { { id = "tool-on", title = "Enabled", value = r.on, set = function() toggle_tool(r) end } } } } }
  end

  local function hook_detail(r)
    return { title = r.name, subtitle = "Hook", sections = {
      { title = "Set in", text = r.label },
      { title = "Priority", text = tostring(r.priority) },
    } }
  end

  local function host_rows(t)
    if st.screen then
      st.page_view, st.detail, st.lit = {}, nil, true
      return {}
    end
    local view = st.host.view(st.query) or {}
    local out, fields = {}, field_rows(t.page)
    local used = add_sections(out, view.sections, "main", t, fields)
    if st.plugin_open then
      for _, r in ipairs(out) do r.current = r.kind == "plugin" end
    end
    st.page_view = view
    st.detail = st.plugin_open and plugin_detail(t, fields, used) or view.detail
    if st.detail then
      if st.detail.model then st.detail.title = require("bone.models").pretty(st.detail.model) end
      add_sections(out, st.detail.sections, "detail", t, fields)
    end
    st.lit = not gui or st.moved or st.detail ~= nil or not view.overview
    return out
  end

  local function place(list)
    if not (st.host or st.panes) then return list end
    local here = list[st.sel]
    local want_id = st.focus or st.sel_id
    if st.focus or not st.sel_id or st.sel == st.sel_at and (here or {}).id ~= st.sel_id then
      local at, current
      for i, r in ipairs(list) do
        if want_id and r.id == want_id then at = at or i end
        if r.current then current = current or i end
      end
      st.sel = at or current or st.sel
      if st.focus and at and list[at].set and type(list[at].value) ~= "boolean" and not list[at].choices then st.edit = tostring(list[at].value or "") end
      st.focus = nil
    end
    st.sel = math.max(1, math.min(st.sel, math.max(#list, 1)))
    st.sel = seek(list, st.sel, 1, (list[st.sel] or {}).pane)
    st.sel_at, st.sel_id = st.sel, not st.page_view.loading and (list[st.sel] or {}).id or nil
    return list
  end

  local function normalized(list)
    if (list[st.sel] or {}).kind == "header" then
      st.sel = seek(list, st.sel, 1)
    end
    return list
  end

  local function all_rows()
    local t = st.tabs[st.tab]
    if t.name == "general" then
      local out = option_rows(opts.scope, opts.group, opts.hide)
      for _, r in ipairs(opts.extra and opts.extra() or {}) do out[#out + 1] = r end
      for i, page in ipairs(opts.extra and {} or st.tabs) do
        if page.section == 1 then
          out[#out + 1] = { kind = "page", label = page.title, page = i }
        end
      end
      if gui then return out end
      for _, r in ipairs(out) do r.id = r.path end
      return split(out, setting_detail)
    elseif t.name == "providers" then
      if st.prov then
        return provider_rows(st.prov)
      end
      local out, first = {}, nil
      if not gui and not st.providers then return out end
      for _, p in ipairs(st.providers or {}) do
        out[#out + 1] = {
          kind = "provider", name = p.name, label = require("bone.models").title(p.name), model = p.model, url = p.base_url,
          current = p.current, in_use = p.current, added = p.added, id = "provider:" .. p.name,
          desc = p.added and "added in /config (or /setup)" or "from core.lua or a plugin",
        }
        if p.current then first = out[#out] end
      end
      out[#out + 1] = { kind = "new", label = said("+ New provider", "New provider") }
      if gui then return out end
      out[#out].id, out[#out].desc = "new", "Any service with an OpenAI-compatible API, or a type from a plugin."
      return split(out, provider_detail, first)
    elseif t.name == "plugins" then
      if gui then return plugin_rows() end
      local out = plugin_rows()
      for _, r in ipairs(out) do r.id = "plugin:" .. r.name end
      return split(out, installed_detail)
    elseif t.name == "tools" then
      if gui then return tool_rows() end
      local out = tool_rows()
      for _, r in ipairs(out) do r.id = "tool:" .. r.name end
      return split(out, tool_detail)
    elseif t.name == "hooks" then
      if gui then return hook_rows() end
      local out = hook_rows()
      for i, r in ipairs(out) do r.id = "hook:" .. i end
      return split(out, hook_detail)
    elseif st.host then
      return host_rows(t)
    end
    local out = field_rows(t.page)
    if gui then return out end
    for _, r in ipairs(out) do r.id = r.path end
    return split(out, setting_detail)
  end

  local function rows()
    sync()
    local at = st.tabs[st.tab]
    M.last_tab = st.view or st.tabs[at.section or st.tab].name
    local where = st.tab .. ":" .. (st.prov and (st.prov.name or "+") or "")
    if st.search_where ~= where then
      st.query, st.search, st.search_where = "", false, where
    end
    st.panes = false
    local list = all_rows()
    if st.query == "" or st.panes or st.host and (st.page_view.search or st.page_view.doc) then return normalized(place(list)) end
    local out = {}
    for _, r in ipairs(list) do
      if r.pane == "detail" or r.kind ~= "new" and matches(r) then out[#out + 1] = r end
    end
    return normalized(out)
  end

  local function saved_note(err, ok_text, meta)
    if err then
      st.note = { tostring(err), "ErrorMsg" }
    else
      local note = { ok_text, "Dim" }
      if meta then
        for k, v in pairs(meta) do note[k] = v end
      end
      st.note = note
    end
    redraw()
  end

  function save(row, value)
    if row.kind == "item" then
      local err, focus = row.set(value)
      if err then
        st.note = { err, "ErrorMsg" }
        if type(value) == "string" and not row.choices then st.edit = value end
      elseif focus then
        st.focus = focus
        rows()
      end
      return redraw()
    end
    if row.kind == "option" then
      local ok, e = pcall(function()
        bone.o[row.name] = value
      end)
      if not ok then
        st.note = { tostring(e):gsub("^.-: ", ""), "ErrorMsg" }
        return
      end
    end
    bone.settings.set(row.path, value, function(_, err)
      saved_note(err, said(saved_text(row.label, value), "saved " .. row.path), { action = "saved", row = row })
    end)
  end

  function reset(row)
    if row.kind == "option" and row.default ~= nil then
      pcall(function()
        bone.o[row.name] = row.default
      end)
    end
    bone.settings.reset(row.path, function(_, err)
      saved_note(err, said(saved_text(row.label, row.default) .. " (default)", "reset " .. row.path),
        { action = "reset", row = row })
    end)
  end

  function toggle_tool(row)
    local list = {}
    for _, n in ipairs(saved_list("tools.disabled")) do
      if n ~= row.name then
        list[#list + 1] = n
      end
    end
    if row.on then
      list[#list + 1] = row.name
    end
    table.sort(list)
    local action = row.on and "off" or "on"
    local function after(_, err)
      if err then
        return saved_note(err)
      end
      bone.request("core/reload", {}, function(_, e)
        load_tools()
        saved_note(e, row.name .. " " .. action, { action = action, row = row })
      end)
    end
    if #list > 0 then
      bone.settings.set("tools.disabled", list, after)
    else
      bone.settings.reset("tools.disabled", after)
    end
  end

  function toggle_plugin(row)
    local list = {}
    for _, n in ipairs(saved_list("plugins.disabled")) do
      if n ~= row.name then
        list[#list + 1] = n
      end
    end
    local turning_on = not row.on
    if not turning_on then
      list[#list + 1] = row.name
    end
    table.sort(list)
    local function after(_, err)
      if err then
        return saved_note(err)
      end
      local tui_err, loaded = nil, false
      for _, p in ipairs(row.tui and bone.plugin.list() or {}) do
        loaded = loaded or (p.name == row.name and p.loaded)
      end
      if row.tui and turning_on ~= loaded then
        local ok, e = pcall(turning_on and bone.plugin.load or bone.plugin.unload, row.name)
        tui_err = not ok and e or nil
        for _, p in ipairs(bone.plugin.list()) do
          if turning_on and p.name == row.name then tui_err = tui_err or p.error end
        end
      end
      local meta = { action = turning_on and "on" or "off", row = row }
      local done_text = said(row.label, row.name) .. (turning_on and " on" or " off")
      if row.core then
        bone.request(turning_on and "plugin/load" or "plugin/unload", { name = row.name }, function(_, e)
          load_plugins()
          saved_note(e or tui_err, done_text, meta)
        end)
      else
        saved_note(tui_err, done_text, meta)
      end
    end
    if #list > 0 then
      bone.settings.set("plugins.disabled", list, after)
    else
      bone.settings.reset("plugins.disabled", after)
    end
  end

  function save_provider_field(row, value)
    if row.key == "compact_limit" and value ~= "" then
      local s = tostring(value)
      value = s:match("^%-?%d+$") and tonumber(s) or nil
      local bad = number_error(row, value)
      if bad then return saved_note(bad) end
    end
    local pv = row.pv
    if pv.new then
      pv.draft[row.key] = value
      return redraw()
    end
    local name = pv.name
    if row.key == "key" then
      local key = value ~= "" and value or nil
      return bone.request("secrets/set", { provider = name, key = key }, function(_, err)
        load_providers()
        saved_note(err, said(saved_text("API key", value ~= "" and "saved" or "none"),
          value ~= "" and ("saved the key for " .. name) or ("removed the saved key for " .. name)))
      end)
    end
    local path = "providers." .. name .. "." .. row.key
    local shown
    local function after(_, err)
      load_providers()
      saved_note(err, said(saved_text(row.label, shown), "saved " .. row.label:lower()), { action = "saved", row = row })
    end
    if row.key == "models" then
      local list = {}
      for m in tostring(value):gmatch("[^,%s]+") do list[#list + 1] = m end
      value = #list > 0 and list or ""
    end
    if row.choices and (value == "on" or value == "off") then
      value = value == "on"
    end
    shown = (value == "" and "default") or value
    if value == "" or row.choices and (value == "default" or value == "auto") then
      bone.settings.reset(path, after)
    else
      bone.settings.set(path, value, after)
    end
  end

  local function next_choice(row)
    local i = 1
    for k, c in ipairs(row.choices) do
      if c == row.value then i = k end
    end
    return row.choices[i % #row.choices + 1]
  end

  local function use_provider(name, stay, anyway)
    local p = provider_info(name)
    if not gui and not anyway and p and not p.current and require("bone.models").missing_key(p) then
      st.ask = { text = name .. " has no API key", enter = "switch anyway", action = function()
        use_provider(name, stay, true)
      end }
      return
    end
    bone.settings.set("provider", name, function(_, err)
      load_providers()
      saved_note(err, said(saved_text("Provider", name), "using " .. name))
      if not err and not stay and want == "providers" then
        opts.close()
      end
    end)
  end

  local function press(row)
    local function run()
      st.focus = row.press()
      if not st.closed then rows() end
    end
    if row.ask then st.ask = { text = row.ask, action = run } else run() end
  end

  local function into_detail()
    for i, r in ipairs(rows()) do
      if r.pane == "detail" and r.kind ~= "header" then
        st.sel = i
        return
      end
    end
  end

  local function back()
    local list = rows()
    for i, r in ipairs(list) do
      if r.pane == "main" and r.current then st.sel = i end
    end
    if (list[st.sel] or {}).pane ~= "main" then st.sel = seek(list, 1, 1, "main") end
    if not gui then return end
    if not st.plugin_open and st.page_view.overview and st.detail and st.detail.close then st.detail.close() end
    st.plugin_open = nil
  end

  local function activate(row, space)
    if not row then
      return
    end
    if row.kind == "item" then
      local flag = type(row.value) == "boolean"
      if space and not flag then return end
      if space or flag and not row.detail and not row.press then return save(row, not row.value) end
      if row.detail then return into_detail() end
      if row.press then return press(row) end
      if row.choices then return save(row, next_choice(row)) end
      if row.set then st.edit = tostring(row.value or "") end
      return
    elseif (st.host or st.panes) and row.kind == "plugin" and not space then
      st.plugin_open = st.host and true
      return into_detail()
    end
    if not gui and (row.kind == "new" or row.kind == "tool" and not space) then return into_detail() end
    if row.kind == "provider" or row.kind == "new" then
      if space then
        return
      end
      if row.kind == "provider" then
        return use_provider(row.name)
      end
      st.prov, st.sel = { new = true, draft = blank_provider() }, 1
    elseif row.kind == "paction" then
      if space then
        return
      end
      local name = row.pv.name
      if row.action == "save" then
        local d = row.pv.draft
        if not d.name:match("^[%w_%-]+$") then
          return saved_note("the name is letters, digits, _ and -")
        elseif provider_info(d.name) then
          return saved_note("there is already a provider " .. d.name)
        elseif d.model == "" or (d.base_url == "" and d.type == "") then
          return saved_note("a provider needs a model and a URL (or a type)")
        end
        local spec = { model = d.model }
        for _, k in ipairs({ "base_url", "type", "api_key_env" }) do
          if d[k] ~= "" then
            spec[k] = d[k]
          end
        end
        bone.settings.set("providers." .. d.name, spec, function(_, err)
          if err then
            return saved_note(err)
          end
          local function done()
            st.draft = nil
            if gui then
              st.prov, st.sel = { name = d.name }, 1
              load_providers()
            else
              load_providers(function() st.chosen, st.sel_id = "provider:" .. d.name, nil end)
            end
            saved_note(nil, "added " .. d.name)
          end
          if d.key ~= "" then
            bone.request("secrets/set", { provider = d.name, key = d.key }, function(_, kerr)
              if kerr then
                return saved_note("added, but the key was not saved: " .. tostring(kerr))
              end
              done()
            end)
          else
            done()
          end
        end)
      elseif row.action == "use" then
        use_provider(name, true)
      elseif row.action == "undo" then
        st.ask = { text = "undo your changes to " .. name .. "? (back to core.lua)", action = function()
          bone.settings.reset("providers." .. name, function(_, err)
            load_providers()
            saved_note(err, name .. " is as core.lua has it")
          end)
        end }
      elseif row.action == "delete" then
        st.ask = { text = "delete " .. name .. " and its saved key?", action = function()
          bone.settings.reset("providers." .. name, function(_, err)
            if err then
              return saved_note(err)
            end
            bone.request("secrets/set", { provider = name, key = nil }, function()
              st.prov, st.sel, st.chosen, st.sel_id = nil, 1, nil, nil
              load_providers()
              saved_note(nil, "deleted " .. name)
            end)
          end)
        end }
      end
    elseif row.kind == "pfield" then
      if row.type == "boolean" then
        return save_provider_field(row, not row.value)
      elseif row.type == "choice" then
        return save_provider_field(row, next_choice(row))
      elseif not space then
        st.edit = (row.type == "secret" and "") or (row.value == nil and "" or tostring(row.value))
      end
    elseif row.kind == "tool" or row.kind == "hook" then
      if space and row.kind == "tool" then
        toggle_tool(row)
      end
    elseif row.kind == "plugin" or row.kind == "page" then
      if space and row.kind == "plugin" then
        toggle_plugin(row)
      elseif not space and row.page then
        st.tab, st.sel = row.page, 1
      end
    elseif row.type == "boolean" then
      save(row, not row.value)
    elseif row.choices and #row.choices > 0 then
      save(row, next_choice(row))
    elseif not space and row.path then
      st.edit = row.value == nil and "" or tostring(row.value)
    end
  end

  local function is_numeric(row)
    return row and (row.type == "integer" or row.type == "number")
  end

  local function allow_edit_key(row, cur, k)
    if not is_numeric(row) then return true end
    if k == "backspace" or k == "delete" or k == "left" or k == "right" or k == "home" or k == "end" or k == "ctrl+u" then return true end
    if k == "-" then return true end
    if row.type == "integer" then return k:match("^%d$") ~= nil end
    if k:match("^%d$") then return true end
    if k == "." then return not cur:find(".", 1, true) end
    return false
  end

  local function finish_edit(row)
    local text = st.edit
    st.edit = nil
    local value = text
    if row.kind == "pfield" then
      return save_provider_field(row, text)
    elseif row.kind == "item" then
      return save(row, text)
    end
    if row.type == "integer" or row.type == "number" then
      value = text:match("^%-?%d*%.?%d*$") and tonumber(text) or nil
      local bad = number_error(row, value)
      if bad then
        st.note = { bad, "ErrorMsg" }
        return
      end
      local range = opts.range and opts.range(row)
      if range then
        if range.min ~= nil and value < range.min then value = range.min end
        if range.max ~= nil and value > range.max then value = range.max end
      end
    end
    save(row, value)
  end

  local function switch_tab(by)
    st.tab = (st.tab - 1 + by) % st.fixed + 1
    st.sel, st.note, st.edit = 1, nil, nil
    if st.tabs[st.tab].name == "hooks" then load_hooks() end
  end

  local MOVES = { up = -1, k = -1, wheelup = -1, down = 1, j = 1, wheeldown = 1, pageup = -10, pagedown = 10 }

  local function host_key(k, list, row)
    local keys = st.screen or st.host
    local got = keys and keys.on_key and not st.search and keys.on_key(k, row)
    if got then
      if type(got) == "table" then press(got) end
      return true
    end
    local doc = st.page_view.doc
    if doc then
      if MOVES[k] then st.scroll = math.max(0, (st.scroll or 0) + MOVES[k] * (k:match("^wheel") and 3 or 1))
      elseif k == "home" or k == "end" then st.scroll = k == "home" and 0 or math.huge
      elseif k == "esc" or k == "q" then
        st.scroll, st.focus = nil, doc.close()
        rows()
      end
      return true
    end
    local pane = row and row.pane or "main"
    if MOVES[k] or k == "home" or k == "end" then
      local by, was = MOVES[k], st.sel
      if not st.lit then
        st.moved = by ~= -1 and k ~= "home"
        return true
      end
      if by then st.sel = seek(list, st.sel + by, by < 0 and -1 or 1, pane)
      else st.sel = seek(list, k == "home" and 1 or #list, k == "home" and 1 or -1, pane) end
      local now = list[st.sel]
      st.moved = st.sel ~= was or k == "end" or (by or -1) > 0
      if now and now.pane == "main" then st.plugin_open = nil end
      if now and now.select then now.select() end
      return true
    end
    if st.search then return false end
    local action = st.page_view and st.page_view.action
    if action and action.key == k then
      press(action)
      return true
    end
    for i, r in ipairs(list) do
      if r.key == k then
        st.sel, st.moved = i, true
        activate(r, false)
        return true
      end
    end
    if (k == "x" or k == "delete") and row and row.clear then
      row.clear()
      return true
    elseif k == "esc" or k == "q" then
      local up = pane == "detail" and not st.plugin_open and st.detail and st.detail.up
      if up then
        st.focus = up()
        rows()
      elseif pane == "detail" or st.plugin_open then back() else opts.close() end
      return true
    end
    return false
  end

  local function to_top()
    st.sel = 1
    if st.panes then st.chosen, st.sel_id = nil, nil end
  end

  local function on_key(k)
    local list = rows()
    local row = list[st.sel]
    if st.edit then
      if k == "ctrl+s" or k == "enter" and not row.multiline then
        finish_edit(row)
      elseif row.multiline and (k == "enter" or k == "shift+enter") then
        st.edit = st.edit .. "\n"
      elseif k == "esc" then
        st.edit, st.note = nil, nil
        if row.cancel then row.cancel() end
      elseif allow_edit_key(row, st.edit, k) then
        st.edit = bone.text.edit(st.edit, k) or st.edit
      end
      return true
    end
    if st.ask then
      if k == (st.ask.enter and "enter" or "y") then
        local action = st.ask.action
        st.ask = nil
        action()
      elseif (k == "n" and not st.ask.enter) or k == "esc" then
        st.ask = nil
      end
      return true
    end
    st.note = nil
    local deep = st.host and st.page_view.doc or row and row.pane == "detail"
    if st.search then
      if k == "esc" then
        st.query, st.search = "", false
        to_top()
        return true
      elseif k == "enter" then
        st.search = false
        activate(row, false)
        return true
      elseif k ~= "up" and k ~= "down" and k ~= "pageup" and k ~= "pagedown" and k ~= "wheelup" and k ~= "wheeldown"
        and k ~= "home" and k ~= "end" then
        local q = bone.text.edit(st.query, k)
        if q then
          st.query = q
          to_top()
        end
        return true
      end
    elseif k == "/" and not (st.host and st.page_view.doc) then
      st.search = true
      to_top()
      return true
    elseif k == "esc" and st.query ~= "" and not deep then
      st.query = ""
      to_top()
      return true
    end
    if (st.host or st.panes) and host_key(k, list, row) then return true end
    if st.tab > st.fixed and (k == "esc" or k == "q") then
      local page = st.tab
      st.tab = st.tabs[page].section
      for i, r in ipairs(rows()) do
        if r.page == page then
          st.sel = i
        end
      end
    elseif st.prov and (k == "esc" or k == "q") then
      st.prov, st.sel = nil, 1
    elseif k == "esc" or k == "ctrl+c" or k == "q" then
      opts.close()
    elseif k == "up" or k == "wheelup" or k == "k" then
      st.sel = seek(list, st.sel - 1, -1)
    elseif k == "down" or k == "wheeldown" or k == "j" then
      st.sel = seek(list, st.sel + 1, 1)
    elseif k == "pageup" then
      st.sel = seek(list, st.sel - 10, -1)
    elseif k == "pagedown" then
      st.sel = seek(list, st.sel + 10, 1)
    elseif k == "home" then
      st.sel = seek(list, 1, 1)
    elseif k == "end" then
      st.sel = seek(list, #list, -1)
    elseif not gui and (k == "-" or k == "+" or k == "=") and is_numeric(row) and row.kind ~= "pfield" then
      local min, max = range_of(row)
      local value = (tonumber(row.value) or 0) + (k == "-" and -1 or 1) * step_of(row)
      save(row, math.max(min, math.min(max, value)))
    elseif gui and (k == "tab" or k == "right") and not st.prov and st.tab <= st.fixed then
      switch_tab(1)
    elseif gui and (k == "shift+tab" or k == "backtab" or k == "left") and not st.prov and st.tab <= st.fixed then
      switch_tab(-1)
    elseif k == "enter" then
      activate(row, false)
    elseif k == "space" then
      activate(row, true)
    elseif k == "r" and row and row.kind == "pfield" and not row.pv.new then
      save_provider_field(row, "")
    elseif k == "r" and row and row.path then
      reset(row)
    elseif k == "e" and row and row.kind == "provider" then
      if gui then st.prov, st.sel = { name = row.name }, 1 else into_detail() end
    elseif k == "a" and st.tabs[st.tab].name == "providers" and not st.prov then
      st.chosen = "new"
      activate({ kind = "new" })
    elseif k == "d" and row and row.kind == "provider" then
      if not row.added then
        st.note = { row.name .. " is defined in core.lua or by a plugin; e edits it; remove it in core.lua or unload its plugin with /plugins", "ErrorMsg" }
      else
        local name = row.name
        st.ask = { text = "delete " .. name .. " and its saved key?", action = function()
          bone.settings.reset("providers." .. name, function(_, err)
            if err then
              return saved_note(err)
            end
            bone.request("secrets/set", { provider = name }, function()
              load_providers()
              saved_note(nil, "deleted " .. name)
            end)
          end)
        end }
      end
    else
      return true
    end
    return true
  end

  load_providers()
  load_plugins()
  load_tools()
  load_hooks()
  if bone.settings.get("update.check") ~= false then catalog_page.load(600, redraw) else catalog_page.watch(redraw) end
  return {
    st = st,
    rows = rows,
    plugins = plugin_rows,
    on_key = on_key,
    activate = activate,
    press = press,
    back = back,
    into_detail = into_detail,
    leave = leave,
    edit_provider = function(name)
      st.prov, st.sel = { name = name }, 1
    end,
    set = function(row, value)
      if row.kind == "pfield" then
        save_provider_field(row, value)
      else
        save(row, value)
      end
    end,
    switch_tab = switch_tab,
    paste = function(text)
      if st.edit then
        local row = rows()[st.sel]
        local clean = row and row.multiline and (text or ""):gsub("\r\n?", "\n") or (text or ""):gsub("[\r\n]", "")
        if is_numeric(row) then
          local minus = st.edit == "" and clean:match("^%s*%-") and "-" or ""
          if row.type == "integer" then
            clean = clean:gsub("%D", "")
          else
            local has_dot = st.edit:find(".", 1, true) ~= nil
            local out = {}
            for ch in clean:gmatch(".") do
              if ch:match("%d") then
                out[#out + 1] = ch
              elseif ch == "." and not has_dot then
                out[#out + 1] = ch
                has_dot = true
              end
            end
            clean = table.concat(out)
          end
          clean = minus .. clean
        end
        st.edit = st.edit .. clean
        redraw()
        return true
      elseif st.search then
        st.query = st.query .. (text or ""):gsub("[\r\n]", " ")
        to_top()
        redraw()
        return true
      end
      return false
    end,
  }
end

return M
