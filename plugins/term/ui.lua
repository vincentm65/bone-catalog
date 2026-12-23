local mux = require("term.mux")

local token = mux.setup()
bone.plugin.on_shutdown(function() mux.shutdown(token) end)

bone.cmd.create("term", function(c)
  local command = (c.args or ""):match("^%s*(.-)%s*$")
  if command == "close" then return mux.close_all() end
  return mux.open(command ~= "" and command or nil)
end, {
  desc = "open a terminal; /term <command> runs one, /term close closes them all (ctrl+])",
  aliases = { "terminal" },
})

for _, key in ipairs({ "ctrl+]", "ctrl+5", "alt+`" }) do
  bone.keymap.set(key, function() return mux.toggle() end, {
    desc = "open or focus the terminal; press again to return to the prompt",
  })
end
