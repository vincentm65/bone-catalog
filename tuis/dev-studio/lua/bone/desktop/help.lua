local M = bone.builtin("bone.desktop.help")
local help = require("bone.help")

M.topic, M.open = help.topic, help.open

return M
