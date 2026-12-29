bone.on("mouse", function(ev)
  local studio = package.loaded["bone.studio"]
  return studio and studio.side_click(ev)
end)
bone.builtin("tui/defaults.lua")
require("bone.studio")
