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

  local function render(ctx)
    local w = math.max(math.min(opts.width or 100, ctx.width - 4), 10)
    local h = math.max(math.min(opts.height or 20, ctx.height - 2), 5)
    local inner = w - 4
    local list = matches()
    st.sel = math.max(1, math.min(st.sel, #list))
    local body = {
      { { opts.prompt and (opts.prompt .. "  ") or "", "Accent" }, { st.query, "Normal" }, { "▏", "Accent" },
        { st.query == "" and opts.placeholder and bone.text.truncate(opts.placeholder, math.max(1, inner - bone.text.width(opts.prompt or "") - 3)) or "", "Dim" } },
      opts.row and { { string.rep("─", inner), "PopupBorder" } } or {},
    }
    local footer = opts.footer == nil and "type to filter · ↑↓ move · enter open · esc close" or opts.footer
    local rows = h - 2 - #body - (footer and 1 or 0)
    if st.loading then
      body[#body + 1] = { { "loading…", "Dim" } }
    elseif #list == 0 then
      body[#body + 1] = { { #st.items == 0 and (opts.empty or "nothing to pick") or "no matches", "Dim" } }
    end
    local function line(m, on)
      local r = m.row or { title = m.text }
      local lead = (m.row or m.create and opts.row) and "  " or ""
      local right = r.right or r.key or r.check and "✓" or r.go and "›" or ""
      local left = inner - bone.text.width(lead) - (right ~= "" and bone.text.width(right) + 1 or 0)
      local title = bone.text.truncate(r.title, math.max(1, left))
      left = left - bone.text.width(title)
      local note = r.note and r.note ~= "" and left > 6 and "  " .. bone.text.truncate(r.note, left - 2) or ""
      local gap = string.rep(" ", math.max(0, left - bone.text.width(note) + (right ~= "" and 1 or 0)))
      return { { lead .. title, on and "Selection" or "Normal" }, { note .. gap, on and "Selection" or "Dim" },
        { right, on and "Selection" or r.check and "Accent" or "Dim" } }
    end
    local lines, at, heads = {}, 1, 0
    for i, m in ipairs(list) do
      if m.section and m.section ~= (list[i - 1] or {}).section then heads = heads + 1 end
    end
    local airy = opts.row and #list + 2 * heads <= rows
    for i, m in ipairs(list) do
      if m.section ~= (list[i - 1] or {}).section then
        if airy and i > 1 then lines[#lines + 1] = {} end
        if m.section then lines[#lines + 1] = { { m.section, "Dim" } } end
      end
      lines[#lines + 1] = line(m, i == st.sel)
      if i == st.sel then at = #lines end
    end
    local first = math.max(1, at - rows + 1)
    for i = first, math.min(#lines, first + rows - 1) do
      body[#body + 1] = lines[i]
    end
    while #body < h - 2 - (footer and 1 or 0) do
      body[#body + 1] = {}
    end
    if footer then
      body[#body + 1] = { { footer, "Dim" } }
    end
    return bone.ui.box(body, { width = w })
  end

  local function on_key(k)
    local list = matches()
    if k == "up" or k == "ctrl+p" or k == "wheelup" then
      st.sel = math.max(1, st.sel - 1)
    elseif k == "down" or k == "ctrl+n" or k == "wheeldown" then
      st.sel = math.min(math.max(#list, 1), st.sel + 1)
    elseif k == "enter" then
      if list[st.sel] then
        finish(list[st.sel])
      end
    elseif k == "esc" or k == "ctrl+c" then
      finish(nil)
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

  local page = { st = st, opts = opts, matches = matches, finish = finish }
  local view = bone.ui.windows.select
  local spec = view and view(page) or { lines = render }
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

