local terminal = require("bone.ui.terminal")

terminal.setup()
bone.plugin.on_shutdown(terminal.shutdown)
