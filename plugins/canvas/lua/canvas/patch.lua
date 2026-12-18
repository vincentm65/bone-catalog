local P = {}

local function null()
  return bone and bone.json and bone.json.null
end

function P.parts(path)
  local out = {}
  for p in tostring(path):gmatch("[^%.]+") do out[#out + 1] = tonumber(p) or p end
  return out
end

function P.get(state, path)
  if path == nil then return nil end
  local v = state
  for _, p in ipairs(P.parts(path)) do
    if type(v) ~= "table" then return nil end
    v = v[p]
  end
  if v ~= nil and v == null() then return nil end
  return v
end

function P.set(state, path, value)
  local ps = P.parts(path)
  if #ps == 0 then return end
  local t = state
  for i = 1, #ps - 1 do
    if type(t[ps[i]]) ~= "table" then t[ps[i]] = {} end
    t = t[ps[i]]
  end
  t[ps[#ps]] = value
end

function P.copy(v, depth)
  if type(v) ~= "table" or v == null() then return v end
  depth = depth or 0
  if depth > 32 then return nil end
  local out = {}
  for k, x in pairs(v) do out[k] = P.copy(x, depth + 1) end
  return out
end

local function is_list(v)
  return type(v) == "table" and v ~= null() and (v[1] ~= nil or next(v) == nil)
end

function P.apply(state, op)
  if type(op) ~= "table" then return end
  for k, v in pairs(type(op.state) == "table" and op.state or {}) do P.set(state, k, P.copy(v)) end
  local keep = math.max(1, math.min(math.floor(tonumber(op.keep) or 200), 5000))
  for k, v in pairs(type(op.append) == "table" and op.append or {}) do
    local cur = P.get(state, k)
    local list = {}
    if is_list(cur) then
      for i, x in ipairs(cur) do list[i] = x end
    elseif cur ~= nil then
      list[1] = cur
    end
    if is_list(v) then
      for _, x in ipairs(v) do list[#list + 1] = P.copy(x) end
    else
      list[#list + 1] = P.copy(v)
    end
    local drop = #list - keep
    if drop > 0 then
      local trimmed = {}
      for i = drop + 1, #list do trimmed[#trimmed + 1] = list[i] end
      list = trimmed
    end
    P.set(state, k, list)
  end
end

function P.is_patch(args)
  return type(args) == "table" and args.view == nil and args.blocks == nil and not args.read and args.emit == nil and args.app == nil
    and (args.state ~= nil or args.append ~= nil or args.title ~= nil)
end

return P
