local M = bone.builtin("bone.help")

function M.topic(topic)
  if not M.find(topic) then
    return bone.notify("no help for " .. topic .. " (try /help lua or /help usage)", "error")
  end
  return require("bone.config").open("help", nil, nil, topic)
end

function M.open()
  return require("bone.config").open("help")
end

return M
