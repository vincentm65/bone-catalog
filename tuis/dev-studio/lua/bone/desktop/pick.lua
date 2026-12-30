local M = {}

local md = require("bone.desktop.markdown")
local nodes = require("bone.nodes")
local style = require("bone.nodes.style")
local widgets = require("bone.nodes.widgets")
local icons = require("bone.nodes.icons")
local note, hints = widgets.note, widgets.hints

local function mark(r)
  if r.image then
    return { width = 18, height = 18, shrink = 0, direction = "row", justify = "center", align = "center",
      image = { path = r.image, width = 64, height = 64, fit = "contain" } }
  end
  return r.icon and icons.node(r.icon, { size = 16, hl = "Dim", margin = { 0, 1 } }) or nil
end

local function choice(r, on, click, extra)
  local size = style.size.body + 1
  local noted = r.note and r.note ~= ""
  local node = {
    direction = "row", align = "center", gap = 11, height = 34, shrink = 0, padding = { 0, 10 }, radius = style.radius.sm,
    bg = on and "PanelSelected" or nil, mark(r),
    { text = r.title, hl = "Normal", size = size, wrap = false, text_overflow = "ellipsis",
      shrink = noted and 0 or 1, grow = not noted and 1 or nil, width = not noted and 0 or nil, max_width = noted and "60%" or nil },
    noted and { text = r.note, hl = "Dim", size = size, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" } or nil,
  }
  node[#node + 1] = r.right and { text = r.right, hl = "Dim", size = style.size.body, wrap = false, shrink = 0 } or nil
  node[#node + 1] = r.key and widgets.keycap(r.key) or nil
  node[#node + 1] = r.check and icons.node("check", { size = 16, hl = "Primary" }) or nil
  node[#node + 1] = r.go and icons.node("chevron_right", { size = 14, hl = "Dim" }) or nil
  node[#node + 1] = extra
  return widgets.press(node, click, nil, not on)
end

local function rule()
  return { height = 1, shrink = 0, margin = { 0, 4 }, bg = style.alpha("PromptBorder", "", "fg", "#3a3a3a") }
end

function M.select(page)
  local st, opts = page.st, page.opts
  local place = opts.place or {}

  local function close() page.finish(nil) end

  local function question()
    local ask, o = st.ask, { size = style.size.body, padding = { 4, 14 } }
    return { direction = "column", fit = true, grow = 1, gap = 14, padding = 10,
      place = { width = place.width or 620, top = place.top or 130, above = place.above, shift = place.shift, dim = not place.above, close = close },
      { text = ask.text, hl = "Normal", size = style.size.body + 1 },
      { direction = "row", justify = "end", gap = 10,
        widgets.button("Back", function() st.ask = nil bone.ui.update(page.id, {}) end, false, false, o),
        widgets.button(ask.enter:sub(1, 1):upper() .. ask.enter:sub(2), function() page.finish(ask.match) end, true, false, o) } }
  end

  local function node()
    if st.ask then return question() end
    local list = page.matches()
    st.sel = math.max(1, math.min(st.sel, math.max(#list, 1)))
    local tall = not place.above
    local size = tall and style.size.lead or style.size.body + 1
    local typed = st.query ~= ""
    local head = { direction = "row", align = "center", gap = 11, height = tall and 48 or 38, shrink = 0, padding = { 0, 10 },
      icons.node("search", { size = tall and 18 or 16, hl = "Dim" }),
      typed and { text = st.query, hl = "Normal", size = size, wrap = false, shrink = 1, text_overflow = "ellipsis" } or nil }
    head[#head + 1] = { width = 2, height = size + 5, shrink = 0, bg = style.primary(), radius = 1, margin = { 0, typed and -4 or -8, 0, typed and -10 or 0 } }
    head[#head + 1] = { text = typed and "" or opts.placeholder or opts.prompt or "Search", hl = "Dim", size = size, grow = 1, width = 0,
      wrap = false, text_overflow = "ellipsis" }
    head[#head + 1] = tall and widgets.press(widgets.keycap("esc"), close) or nil
    local items, pinned, selected = {}, {}, nil
    if st.loading then
      items[#items + 1] = note("Loading…", { 4, 4 })
    elseif #list == 0 then
      items[#items + 1] = note(#st.items == 0 and (opts.empty or "Nothing to pick") or "No matches", { 4, 4 })
    end
    for i, m in ipairs(list) do
      local r = m.row or { title = m.text:gsub("^[%s+]+", ""), icon = m.create and "plus" or nil }
      if m.section and m.section ~= (list[i - 1] or {}).section then
        items[#items + 1] = { text = m.section, hl = "Dim", size = style.size.small, height = 34, padding = { 11, 10, 5, 10 }, wrap = false }
      end
      local remove = opts.on_delete and not m.create and function() st.armed = nil opts.on_delete(m.item, m.index) end
      local row = choice(r, i == st.sel, function() page.choose(m) end,
        remove and st.armed == m.item and widgets.delete_button(opts.footer, remove) or nil)
      row.on_secondary = remove and function() st.armed = m.item bone.ui.update(page.id, {}) end or nil
      if r.pin then
        pinned[#pinned + 1] = row
      else
        items[#items + 1] = row
        if i == st.sel then selected = #items end
      end
    end
    local footer = not opts.place and (opts.footer == nil and "↑↓ move · enter open · esc close" or opts.footer)
    local top, above = rule(), list[1] and not list[1].section and 5 or 0
    top.margin = { 0, 4, above, 4 }
    local out = { direction = "column", fit = true, grow = 1, head, top,
      widgets.list("select:" .. page.id, items, selected, { estimate = 34, fit = true, scrollbar = { width = 4, inset = 1, show = "hover" } }),
      footer and widgets.footer(hints(footer)) or nil }
    out.place = { width = place.width or 620, height = place.height or 520, top = place.top or 130, above = place.above,
      shift = place.shift, dim = tall, close = close }
    local strip = opts.strip and opts.strip(list[st.sel])
    if strip then
      local line = rule()
      line.margin = { 5, 4, 0, 4 }
      out[#out + 1] = line
      out[#out + 1] = { direction = "column", shrink = 0, height = 64, gap = 6, padding = { 8, 4, 0, 4 },
        { direction = "row", align = "center", gap = 8, padding = { 0, 6 },
          { text = strip.label, hl = "Normal", size = style.size.body, wrap = false, shrink = 0 },
          { text = strip.note, hl = "Dim", size = style.size.small, grow = 1, width = 0, wrap = false, text_overflow = "ellipsis" } },
        widgets.segmented(strip.names, strip.current, function(i)
          strip.pick(i)
          bone.ui.update(page.id, {})
        end) }
    end
    if not footer then
      out.place.rows = { fixed = head.height + 1 + above + (strip and 70 or 0) + (#pinned > 0 and 11 + 34 * #pinned or 0), height = 34 }
    end
    if #pinned > 0 then
      local line = rule()
      line.margin = { 5, 4 }
      out[#out + 1] = line
      nodes.append(out, pinned)
    end
    return out
  end

  return { node = node, width = 10000, height = 10000 }
end

function M.pager(page)
  local opts = page.opts
  local list

  local function node()
    list = "pager:" .. page.id
    local content = page.content()
    local body
    if type(content) == "string" then
      body = { direction = "column", size = md.text_size, padding = { 0, 10 } }
      nodes.append(body, md.nodes(content, nil, { id = list }))
    elseif type(content) == "table" and content.kind then
      body = { direction = "column", padding = { 0, 10 }, require("bone.elements").node(content, {}, {}, false) }
    else
      body = require("bone.nodes").lines_node(content)
      body.padding = { 0, 10 }
    end
    local view = widgets.list(list, { body }, nil, { fit = true, footer = hints("↑↓ scroll · esc close") })
    if not opts.title then return view end
    return { direction = "column", grow = 1, fit = true,
      widgets.dialog_head(opts.title, { close = page.close }), view }
  end

  local function on_key(k)
    local at = bone.gui.scroll_info(list or "") or { offset = 0, viewport = 0 }
    local by = ({ up = -40, k = -40, wheelup = -40, down = 40, j = 40, wheeldown = 40 })[k]
    if k == "esc" or k == "q" or k == "ctrl+c" then
      page.close()
    elseif by then
      bone.gui.scroll(list, math.max(0, at.offset + by))
    elseif k == "pageup" or k == "pagedown" or k == "space" then
      bone.gui.scroll(list, math.max(0, at.offset + (k == "pageup" and -1 or 1) * at.viewport * 0.9))
    elseif k == "home" or k == "g" then
      bone.gui.scroll(list, "top")
    elseif k == "end" or k == "G" then
      bone.gui.scroll(list, "end")
    else
      return false
    end
    return true
  end

  return { node = node, on_key = on_key }
end

return M
