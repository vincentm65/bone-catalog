local M = bone.builtin("bone.desktop.tools")
local style = require("bone.nodes.style")
local td = require("bone.tool_display")
local view = M.view

local function count(item)
  local args = item.arguments or {}
  if item.name == "edit_file" and type(args.edits) == "table" then return td.plural(#args.edits, "edit") end
  local text = item.name == "read_file" and item.output or item.name == "write_file" and args.content
  if type(text) == "string" then
    if text == "(empty file)" then return "0 lines" end
    local first, last = text:match("%[showing lines (%d+)%-(%d+) of %d+;")
    local _, n = text:gsub("\n", "")
    return td.plural(first and last - first + 1 or n + (text:match("[^\n]$") and 1 or 0), "line")
  end
end

function M.view(item, ctx)
  local result = view(item, ctx)
  local card = result and result.node and result.node[1]
  local head = card and card[1]
  if not head or head.direction ~= "row" or style.plain then return result end
  card.bg, card.border_color = card.bg or "ToolCard", "WinSeparator"
  head.padding = { 9, 12 }
  local label = head[2]
  local spans = label and label.spans
  local first = spans and spans[1]
  if not first or not item.done or item.is_error or first.hl ~= "ToolArgs" then return result end
  local verb = M.labels[item.name]
  if not verb or item.name == "shell" or type(item.arguments) ~= "table" or not item.arguments.path then return result end
  local path = M.target(item, 48)
  if first.text ~= verb .. " " .. path then return result end
  spans[1] = { text = verb, hl = "ToolName", bold = true }
  table.insert(spans, 2, { text = "  " .. path, hl = "ToolPath" })
  label.size = style.size.body + 1
  local next_item = item.index and bone.chat.item(item.index + 1)
  if next_item and (next_item.kind == "reasoning" or next_item.kind == "tool") then return result end
  local meta = count(item)
  if meta then
    table.insert(head, 3, { grow = 1 })
    table.insert(head, 4, { text = meta, size = style.size.body, hl = "Dim", shrink = 0, wrap = false })
  end
  return result
end

return M
