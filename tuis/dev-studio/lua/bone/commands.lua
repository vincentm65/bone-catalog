local M = bone.builtin("bone.commands")

bone.cmd.create("menu", function()
  require("bone.palette").open()
end, { desc = "search commands, settings and chats" })

return M
