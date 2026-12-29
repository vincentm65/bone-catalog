bone.builtin("colors/black.lua")
bone.hl.set("Primary", { fg = require("bone.keylabel").is_gui() and "#4c8dff" or bone.hl.get("Accent").fg })
