bone.builtin("ui/api.lua")

function bone.ui.select(items, opts)
  opts = opts or {}
  local format = opts.format or tostring
  local st = { query = "", sel = 1, items = items or {}, loading = opts.loading }
  local handle = {}

  local function matches()
    local q = st.query:lower()
    local out = {}
    for i, it in ipairs(st.items) do
      local text = format(it)
      if q == "" or text:lower():find(q, 1, true) then
        out[#out + 1] = { item = it, index = i, text = text, row = opts.row and opts.row(it),
          section = opts.section and opts.section(it) }
      end
    end
    local label, section
    if opts.create and st.query ~= "" then label, section = opts.create(st.query) end
    if label then
      local at = #out + 1
      for i, m in ipairs(out) do
        if section and m.section == section then at = i + 1 end
      end
      table.insert(out, at, { create = st.query, text = label, section = section })
    end
    return out
  end

  local id
  local function finish(choice)
    bone.ui.close(id)
    if choice and choice.create then
      if opts.on_create then opts.on_create(choice.create) end
    elseif opts.on_choice then
      if choice then
        opts.on_choice(choice.item, choice.index)
      else
        opts.on_choice(nil)
      end
    end
  end

  local function choose(match)
    local text, enter
    if opts.question then text, enter = opts.question(match) end
    st.ask = text and { text = text, enter = enter, match = match } or nil
    if st.ask then bone.ui.update(id, {}) else finish(match) end
  end

  local function on_key(k)
    if st.ask then
      if k == "enter" then finish(st.ask.match)
      elseif k == "esc" or k == "ctrl+c" then st.ask = nil end
      return true
    end
    local list = matches()
    if k == "up" or k == "ctrl+p" or k == "wheelup" then
      st.sel = math.max(1, st.sel - 1)
    elseif k == "down" or k == "ctrl+n" or k == "wheeldown" then
      st.sel = math.min(math.max(#list, 1), st.sel + 1)
    elseif k == "home" or k == "end" then
      st.sel = k == "home" and 1 or math.max(#list, 1)
    elseif k == "pageup" or k == "pagedown" then
      local step = st.rows or 8
      st.sel = math.max(1, math.min(#list, st.sel + (k == "pageup" and -step or step)))
    elseif k == "enter" then
      if list[st.sel] then choose(list[st.sel]) end
    elseif k == "esc" or k == "ctrl+c" then
      finish(nil)
    elseif (k == "left" or k == "right") and opts.strip then
      local strip = opts.strip(list[math.min(st.sel, #list)])
      local to = strip and strip.current + (k == "left" and -1 or 1)
      if to and strip.names[to] then
        strip.pick(to)
        bone.ui.update(id, {})
      end
    elseif k == "delete" and opts.on_delete then
      local m = list[math.min(st.sel, #list)]
      if m and not m.create then opts.on_delete(m.item, m.index) end
    elseif bone.text.edit(st.query, k) then
      st.query, st.sel = bone.text.edit(st.query, k), 1
    else
      return false
    end
    return true
  end

  local page = { st = st, opts = opts, matches = matches, finish = finish, choose = choose }
  local spec = bone.ui.windows.select(page)
  spec.on_key = spec.on_key or on_key
  id = bone.ui.popup(spec)
  page.id = id

  function handle:set_items(new)
    st.items, st.loading = new or {}, false
    bone.ui.update(id, {})
  end
  function handle:close()
    bone.ui.close(id)
  end
  return handle
end

bone.ui.pages = {}

function bone.ui.page(spec)
  assert(type(spec) == "table" and type(spec.name) == "string" and type(spec.view) == "function",
    "bone.ui.page{ name, title, view }")
  local pages, handle = bone.ui.pages, {}
  spec.title = spec.title or spec.name
  pages[spec.name] = spec
  bone.plugin.on_shutdown(function()
    if pages[spec.name] == spec then pages[spec.name] = nil end
  end)
  function handle:open(arg)
    spec.arg = arg
    bone.cmd("config " .. spec.name)
  end
  function handle:update()
    if spec.redraw then spec.redraw() end
  end
  function handle:close()
    require("bone.config").close()
  end
  function handle:active()
    return spec.redraw ~= nil
  end
  return handle
end

