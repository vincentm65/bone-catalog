local A = require("canvas.actions")
local X = require("canvas.expand")

local M = {}

function M.handler(name, fn)
  if type(name) ~= "string" or type(fn) ~= "function" then return end
  A.handlers[name] = fn
end

function M.component(name, def)
  if type(name) ~= "string" or type(def) ~= "table" then return end
  X.components[name] = def
end

local function runtime(spec)
  if type(spec) ~= "table" then return nil, "a view is required" end
  if spec.view == nil then spec = { view = spec } end
  local err = require("canvas.spec").spec(spec)
  if err then return nil, err end
  return require("canvas.runtime").new(spec)
end

function M.lines(spec, width)
  local rt, err = runtime(spec)
  if not rt then return nil, err end
  return require("canvas.tui").render(rt, X.tree(rt, { width = width }), width, {})
end

function M.node(spec, width_px)
  local rt, err = runtime(spec)
  if not rt then return nil, err end
  local cells = math.max(1, math.floor(width_px / (tonumber(require("canvas.style").CELL_W) or 8)))
  return require("canvas.gui").render(rt, X.tree(rt, { width = cells }), width_px, {})
end

return M
