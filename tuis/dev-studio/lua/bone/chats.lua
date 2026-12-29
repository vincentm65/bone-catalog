local M = bone.builtin("bone.chats")

function M.folder(cwd)
  return (cwd or ""):gsub("/+$", ""):match("([^/]+)$") or "~"
end

function M.copy(id, title)
  bone.chat.messages(id, function(messages, err)
    if err then return bone.notify("cannot copy: " .. tostring(err), "error") end
    local out = { "# " .. (title or "Chat") }
    for _, m in ipairs(messages or {}) do
      local who = ({ user = "You", assistant = "bone" })[m.role]
      local text = m.content
      if type(text) == "table" then
        local parts = {}
        for _, part in ipairs(text) do parts[#parts + 1] = type(part) == "string" and part or part.text end
        text = table.concat(parts, "\n\n")
      end
      if who and type(text) == "string" and text:find("%S") then out[#out + 1] = "**" .. who .. "**\n\n" .. text end
    end
    bone.clipboard.copy(table.concat(out, "\n\n") .. "\n")
    bone.notify("Copied as Markdown")
  end)
end

return M
