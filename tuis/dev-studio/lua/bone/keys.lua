local M = bone.builtin("bone.keys")

local keylabel = require("bone.keylabel")
local key = keylabel.is_gui() and keylabel.binding("menu") or "ctrl+shift+p"
local function menu() require("bone.palette").open() end

bone.keymap.set(key, menu)
bone.keymap.set(key, menu, { context = "global" })

return M
