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

return M
