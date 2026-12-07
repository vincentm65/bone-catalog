-- Deep copy of plain data: tables are copied recursively, other values are shared.
-- Tests load it with: package.path = "tests/?.lua;" .. package.path; local copy = require("deepcopy")
local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}; for k, x in pairs(v) do out[k] = copy(x) end; return out
end
return copy
