local M = bone.builtin("bone.elements")
local win_spec = M.win_spec
local terminal = bone.side ~= "gui"

local function copy(el)
  local out = {}
  for k, v in pairs(el) do out[k] = v end
  return out
end

local lines = M.lines
function M.lines(tree, width, st, focused, spinner)
  local rows, focus = lines(tree, width, st, focused, spinner)
  if st.key and st.key:match("^win:") then
    for _, row in ipairs(rows) do
      for _, span in ipairs(row) do
        if span[1] and (span[2] == "Dim" or span[2] == "Selection") then
          span[1] = span[1]:gsub(": $", "  ")
        end
      end
    end
  end
  return rows, focus
end

local function layout(el, columns)
  if type(el) ~= "table" then return el end
  local out = copy(el)
  local buttons, label = {}, 0
  for i = 1, table.maxn(el) do
    local child = el[i]
    if type(child) == "table" then
      out[i] = layout(child, columns)
      if el.kind == "row" and child.kind == "button" then
        buttons[(child.label or ""):lower():match("^%S+") or ""] = out[i]
      elseif terminal and el.kind == "column" and child.kind == "field" then
        label = math.max(label, bone.text.width(child.label or ""))
      end
    end
  end
  if label > 0 and label < columns / 3 then
    for _, field in ipairs(M.children(out)) do
      if field.kind == "field" and field.label then
        field.label = field.label .. (" "):rep(label - bone.text.width(field.label))
      end
    end
  end
  if next(buttons) then
    for i = 1, table.maxn(el) do
      local hints = out[i]
      if hints and hints.kind == "hints" then
        local keep = {}
        for part in (hints.text .. " · "):gmatch("(.-) · ") do
          local key, verb = part:match("^(%S) (%S+)$")
          local button = buttons[verb]
          if button then button.label = button.label .. "  " .. key else keep[#keep + 1] = part end
        end
        hints.text = table.concat(keep, " · ")
        if not terminal then hints.text = hints.text:gsub(" · esc close$", "") end
        if terminal then out[i] = { kind = "column", hints } end
      end
    end
  end
  if not terminal and el.kind == "split" and columns < 56 then out.kind = "column" end
  if terminal and M.controlled(el) then
    out.items = {}
    for i, item in ipairs(el.items or {}) do
      out.items[i] = copy(item)
      out.items[i].text = (i == el.selected and "› " or "  ") .. (item.text or "")
    end
  end
  return out
end

function M.win_spec(spec, st)
  if spec.focus == false or spec.row or spec.col then return win_spec(spec, st) end
  local view = spec.view
  spec.height = nil
  if terminal then spec.width = (spec.width or 64) > 72 and 100 or 72 end
  spec.view = function(ctx) return layout(view(ctx), ctx.columns) end
  local state = win_spec(spec, st)
  if terminal then
    local render = spec.lines
    spec.lines = function(ctx)
      local height = spec.anchor and ctx.height or require("bone.studio").room(ctx)
      local padding = height >= 16 and 1 or 0
      local rows = render({ width = ctx.width, height = height - 2 * padding })
      if padding > 0 then
        local blank = { { (" "):rep(math.min(ctx.width, spec.width)), "StudioNormal" } }
        table.insert(rows, 1, blank)
        rows[#rows + 1] = blank
      end
      local hits = {}
      for line, targets in pairs(state.hits) do hits[line + 1 + padding] = targets end
      state.hits = hits
      return rows
    end
  elseif state.title then
    local render = spec.node
    spec.node = function(ctx)
      local node = render(ctx)
      node.max_width = require("bone.nodes.style").dialog.width
      node[1] = require("bone.nodes.widgets").dialog_head(state.title, {
        close = function() spec.on_key("esc") end,
      })
      return node
    end
  end
  return state
end

return M
