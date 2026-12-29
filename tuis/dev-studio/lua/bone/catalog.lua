local M = bone.builtin("bone.catalog")

function M.open(keep)
  return require("bone.config").open("catalog", keep)
end

return M
