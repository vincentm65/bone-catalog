local function native_view(item, ctx)
  local args = type(item.arguments) == "table" and item.arguments or {}
  local step = args.summary or args.tool
  if ctx.summary and type(step) == "string" and step ~= "" then
    return { summary = step, many = "took %d steps" }
  end
end

bone.ui.tool_views.native = native_view
bone.plugin.on_shutdown(function()
  if bone.ui.tool_views.native == native_view then bone.ui.tool_views.native = nil end
end)
