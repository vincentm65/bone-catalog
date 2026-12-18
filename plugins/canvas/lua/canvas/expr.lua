local M = {
  now = function()
    if bone and bone.now then return bone.now() end
    return os.time() * 1000
  end,
}

local MAX_STEPS = 1000000
local MAX_LIST = 100000
local MAX_STR = 1000000
local MAX_SRC = 20000
local MAX_DEPTH = 64
local CACHE_MAX = 2000
local unpack = unpack or table.unpack
local BS = string.char(92)
local QUOTES = string.char(39, 34)
local EMPTY = { get = function() return nil end }
local BUILTIN, BUILD = {}, {}
local compile_node

local function fail(msg)
  error(msg, 0)
end

local function clean(v)
  if v == nil then return nil end
  local t = type(v)
  if t ~= 'number' and t ~= 'string' and t ~= 'boolean' and bone and bone.json and v == bone.json.null then return nil end
  return v
end

local function encode(v)
  local ok, s = pcall(function() return bone.json.encode(v) end)
  if ok then return s end
  return ''
end

local function num_text(v)
  if v == math.floor(v) and math.abs(v) < 1e15 then return ('%d'):format(v) end
  return ('%.14g'):format(v)
end

local function text(v)
  v = clean(v)
  local t = type(v)
  if t == 'number' then return num_text(v) end
  if t == 'string' then return v end
  if t == 'boolean' then return tostring(v) end
  if t == 'table' then return encode(v) end
  return ''
end

local function truthy(v)
  v = clean(v)
  return v ~= nil and v ~= false and v ~= 0 and v ~= '' and v == v
end

local function member(v, k)
  v = clean(v)
  if type(v) ~= 'table' or k == nil or type(k) == 'table' then return nil end
  return clean(v[k])
end

local function apply(f, x, i)
  if type(f) == 'function' then return f(x, i) end
  if type(f) == 'string' then return member(x, f) end
end

local function describe(t)
  if t.t == 'eof' then return 'end of expression' end
  return 'token ' .. tostring(t.v) .. ' at ' .. tostring(t.at)
end

local OPS = { '===', '!==', '=>', '==', '!=', '<=', '>=', '&&', '||', '??' }
local ALIAS = { ['==='] = '==', ['!=='] = '!=' }
local ONE = '+-*/%<>!?:.,()[]{}'
local ESC = { n = string.char(10), t = string.char(9), r = string.char(13), [BS] = BS }

local function read_number(src, i)
  local s = src:match('^%d+%.%d+', i) or src:match('^%d+', i)
  local e = i + #s
  local ex = src:match('^[eE][%+%-]?%d+', e)
  if ex then
    s = s .. ex
    e = e + #ex
  end
  return { t = 'num', v = tonumber(s) }, e
end

local function read_string(src, i)
  local q, out, j = src:sub(i, i), {}, i + 1
  while j <= #src do
    local c = src:sub(j, j)
    if c == q then return { t = 'str', v = table.concat(out) }, j + 1 end
    if c == BS then
      local e = src:sub(j + 1, j + 1)
      out[#out + 1] = ESC[e] or e
      j = j + 2
    else
      out[#out + 1] = c
      j = j + 1
    end
  end
  fail('unterminated string at ' .. i)
end

local function read_op(src, i)
  for _, op in ipairs(OPS) do
    if src:sub(i, i + #op - 1) == op then return op, i + #op end
  end
  local c = src:sub(i, i)
  if ONE:find(c, 1, true) then return c, i + 1 end
  fail('unexpected character ' .. c .. ' at ' .. i)
end

local function tokenize(src)
  local toks, i = {}, 1
  while true do
    i = src:find('%S', i) or #src + 1
    if i > #src then
      toks[#toks + 1] = { t = 'eof' }
      return toks
    end
    local c = src:sub(i, i)
    local tok, start = nil, i
    if c:match('%d') then
      tok, i = read_number(src, i)
    elseif QUOTES:find(c, 1, true) then
      tok, i = read_string(src, i)
    elseif c:match('[%a_]') then
      local w = src:match('^[%a_][%w_]*', i)
      tok, i = { t = 'id', v = w }, i + #w
    else
      local op
      op, i = read_op(src, i)
      tok = { t = 'op', v = ALIAS[op] or op }
    end
    tok.at = start
    toks[#toks + 1] = tok
  end
end

local INFIX = { ['??'] = 2, ['||'] = 3, ['&&'] = 4, ['=='] = 5, ['!='] = 5, ['<'] = 6, ['<='] = 6, ['>'] = 6, ['>='] = 6, ['in'] = 6, ['+'] = 7, ['-'] = 7, ['*'] = 8, ['/'] = 8, ['%'] = 8 }
local TERNARY, UNARY, POSTFIX = 1, 9, 10

local function take(p)
  local t = p.toks[p.i]
  if t.t ~= 'eof' then p.i = p.i + 1 end
  return t
end

local function peek(p)
  return p.toks[p.i]
end

local function is_op(t, v)
  return t.t == 'op' and t.v == v
end

local function expect(p, v)
  local t = take(p)
  if not is_op(t, v) then fail('expected ' .. v .. ' but found ' .. describe(t)) end
end

local function infix_name(t)
  if t.t == 'op' then return t.v end
  if t.t == 'id' and t.v == 'in' then return 'in' end
end

local function parse_items(p, close, item)
  local out = {}
  while not is_op(peek(p), close) do
    out[#out + 1] = item(p)
    if not is_op(peek(p), close) then expect(p, ',') end
  end
  take(p)
  return out
end

local parse_expr

local function parse_value(p)
  return parse_expr(p, 0)
end

local function paren_params(p)
  local toks, i, names = p.toks, p.i, {}
  if is_op(toks[i], ')') then
    i = i + 1
  else
    while true do
      if toks[i].t ~= 'id' then return nil end
      names[#names + 1] = toks[i].v
      i = i + 1
      if is_op(toks[i], ')') then
        i = i + 1
        break
      end
      if not is_op(toks[i], ',') then return nil end
      i = i + 1
    end
  end
  if is_op(toks[i], '=>') then return names, i + 1 end
end

local function parse_word(p, w)
  if w == 'true' or w == 'false' then return { k = 'lit', v = w == 'true' } end
  if w == 'null' then return { k = 'lit' } end
  if is_op(peek(p), '=>') then
    take(p)
    return { k = 'lambda', params = { w }, body = parse_expr(p, 0) }
  end
  return { k = 'name', name = w }
end

local function parse_paren(p)
  local params, after = paren_params(p)
  if params then
    p.i = after
    return { k = 'lambda', params = params, body = parse_expr(p, 0) }
  end
  local e = parse_expr(p, 0)
  expect(p, ')')
  return e
end

local function parse_entry(p)
  local k = take(p)
  if k.t ~= 'id' and k.t ~= 'str' then fail('bad object key') end
  expect(p, ':')
  return { key = tostring(k.v), value = parse_expr(p, 0) }
end

local function parse_prefix(p)
  local t = take(p)
  if t.t == 'num' or t.t == 'str' then return { k = 'lit', v = t.v } end
  if t.t == 'id' then return parse_word(p, t.v) end
  if is_op(t, '-') or is_op(t, '!') then return { k = 'unary', op = t.v, a = parse_expr(p, UNARY) } end
  if is_op(t, '(') then return parse_paren(p) end
  if is_op(t, '[') then return { k = 'list', items = parse_items(p, ']', parse_value) } end
  if is_op(t, '{') then return { k = 'obj', entries = parse_items(p, '}', parse_entry) } end
  fail('unexpected ' .. describe(t))
end

parse_expr = function(p, min)
  p.depth = p.depth + 1
  if p.depth > MAX_DEPTH then fail('expression is nested too deeply') end
  local left = parse_prefix(p)
  while true do
    local op = infix_name(peek(p))
    if op == '?' and min < TERNARY then
      take(p)
      local yes = parse_expr(p, 0)
      expect(p, ':')
      left = { k = 'cond', c = left, a = yes, b = parse_expr(p, 0) }
    elseif op == '.' and min < POSTFIX then
      take(p)
      local name = take(p)
      if name.t ~= 'id' then fail('expected a name after .') end
      left = { k = 'member', o = left, name = name.v }
    elseif op == '[' and min < POSTFIX then
      take(p)
      local idx = parse_expr(p, 0)
      expect(p, ']')
      left = { k = 'index', o = left, i = idx }
    elseif op == '(' and min < POSTFIX and left.k == 'name' then
      take(p)
      left = { k = 'call', name = left.name, args = parse_items(p, ')', parse_value) }
    elseif INFIX[op] and INFIX[op] > min then
      take(p)
      left = { k = 'bin', op = op, a = left, b = parse_expr(p, INFIX[op]) }
    else
      p.depth = p.depth - 1
      return left
    end
  end
end

local function parse(src)
  local p = { toks = tokenize(src), i = 1, depth = 0 }
  local node = parse_expr(p, 0)
  if peek(p).t ~= 'eof' then fail('unexpected ' .. describe(peek(p))) end
  return node
end

local function lookup(f, name)
  while f.params do
    for i, p in ipairs(f.params) do
      if p == name then return clean(f.args[i]) end
    end
    f = f.up
  end
  return clean(f.scope.get(name))
end

local function counted(fn)
  return function(f)
    local st = f.st
    st.n = st.n + 1
    if st.n > MAX_STEPS then fail('expression is too long to evaluate') end
    return fn(f)
  end
end

local function compile_all(nodes)
  local out = {}
  for i, n in ipairs(nodes) do out[i] = compile_node(n) end
  return out
end

compile_node = function(n)
  return counted(BUILD[n.k](n))
end

BUILD.lit = function(n)
  local v = n.v
  return function() return v end
end

BUILD.name = function(n)
  local name = n.name
  return function(f) return lookup(f, name) end
end

BUILD.list = function(n)
  local fs = compile_all(n.items)
  return function(f)
    local out = {}
    for _, fn in ipairs(fs) do
      local v = fn(f)
      if v ~= nil then out[#out + 1] = v end
    end
    return out
  end
end

BUILD.obj = function(n)
  local keys, fs = {}, {}
  for i, e in ipairs(n.entries) do
    keys[i] = e.key
    fs[i] = compile_node(e.value)
  end
  return function(f)
    local out = {}
    for i, fn in ipairs(fs) do out[keys[i]] = fn(f) end
    return out
  end
end

BUILD.member = function(n)
  local o, name = compile_node(n.o), n.name
  return function(f) return member(o(f), name) end
end

BUILD.index = function(n)
  local o, i = compile_node(n.o), compile_node(n.i)
  return function(f) return member(o(f), i(f)) end
end

local function cond_node(c, a, b)
  return function(f)
    if truthy(c(f)) then return a(f) end
    return b(f)
  end
end

BUILD.cond = function(n)
  return cond_node(compile_node(n.c), compile_node(n.a), compile_node(n.b))
end

local function weight(v)
  local t = type(v)
  if t == 'table' then return #v end
  if t == 'string' then return #v / 64 end
  return 0
end

local function charge(f, n)
  local st = f.st
  st.n = st.n + n
  if st.n > MAX_STEPS then fail('expression is too long to evaluate') end
end

BUILD.call = function(n)
  local name, args = n.name, n.args
  if not BUILTIN[name] then fail('unknown function ' .. name) end
  if name == 'if' and #args == 3 then
    return cond_node(compile_node(args[1]), compile_node(args[2]), compile_node(args[3]))
  end
  local fs, fn = compile_all(args), BUILTIN[name]
  return function(f)
    local vals, cost = {}, 0
    for i, a in ipairs(fs) do
      local v = a(f)
      vals[i] = v
      cost = cost + weight(v)
    end
    local r = clean(fn(unpack(vals, 1, #fs)))
    charge(f, cost + weight(r))
    return r
  end
end

BUILD.unary = function(n)
  local a = compile_node(n.a)
  if n.op == '!' then
    return function(f) return not truthy(a(f)) end
  end
  return function(f)
    local v = a(f)
    if type(v) == 'number' then return -v end
  end
end

BUILD.lambda = function(n)
  local body, params = compile_node(n.body), n.params
  return function(f)
    return function(...)
      return clean(body({ params = params, args = { ... }, up = f, st = f.st }))
    end
  end
end

local function ordered(a, b)
  return (type(a) == 'number' and type(b) == 'number') or (type(a) == 'string' and type(b) == 'string')
end

local function num2(a, b)
  return type(a) == 'number' and type(b) == 'number'
end

local function concat_str(a, b)
  local s = a .. b
  if #s > MAX_STR then fail('string is too long') end
  return s
end

local function member_in(x, list)
  if type(list) == 'string' then return type(x) == 'string' and list:find(x, 1, true) ~= nil end
  if type(list) ~= 'table' or x == nil then return false end
  if type(x) == 'string' and clean(list[x]) ~= nil then return true end
  for _, v in ipairs(list) do
    if v == x then return true end
  end
  return false
end

local BINARY = {
  ['+'] = function(a, b)
    if type(a) == 'string' or type(b) == 'string' then return concat_str(text(a), text(b)) end
    if num2(a, b) then return a + b end
  end,
  ['-'] = function(a, b) if num2(a, b) then return a - b end end,
  ['*'] = function(a, b) if num2(a, b) then return a * b end end,
  ['/'] = function(a, b) if num2(a, b) and b ~= 0 then return a / b end end,
  ['%'] = function(a, b) if num2(a, b) and b ~= 0 then return math.fmod(a, b) end end,
  ['=='] = function(a, b) return a == b end,
  ['!='] = function(a, b) return a ~= b end,
  ['<'] = function(a, b) return ordered(a, b) and a < b end,
  ['<='] = function(a, b) return ordered(a, b) and a <= b end,
  ['>'] = function(a, b) return ordered(a, b) and a > b end,
  ['>='] = function(a, b) return ordered(a, b) and a >= b end,
  ['in'] = member_in,
}

BUILD.bin = function(n)
  local a, b, op = compile_node(n.a), compile_node(n.b), n.op
  if op == '&&' then
    return function(f)
      local v = a(f)
      if not truthy(v) then return v end
      return b(f)
    end
  end
  if op == '||' then
    return function(f)
      local v = a(f)
      if truthy(v) then return v end
      return b(f)
    end
  end
  if op == '??' then
    return function(f)
      local v = a(f)
      if v ~= nil then return v end
      return b(f)
    end
  end
  local apply_op = BINARY[op]
  return function(f) return apply_op(a(f), b(f)) end
end

local function chars(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local j = i + 1
    while j <= n and s:byte(j) >= 128 and s:byte(j) < 192 do
      j = j + 1
    end
    out[#out + 1] = s:sub(i, j - 1)
    i = j
  end
  return out
end

local function copy_all(t)
  local out = {}
  for k, x in pairs(t) do out[k] = x end
  return out
end

local function checked(list)
  if #list > MAX_LIST then fail('list is too large') end
  return list
end

local function digits(n, hi)
  if type(n) ~= 'number' or n ~= n then return 0 end
  return math.max(0, math.min(hi, math.floor(n)))
end

local function unary(fn)
  return function(x)
    if type(x) == 'number' then return fn(x) end
  end
end

local function values_of(list, key)
  local out = {}
  for i, v in ipairs(list) do
    local x = clean(v)
    if key ~= nil then x = clean(apply(key, x, i)) end
    if x ~= nil then out[#out + 1] = x end
  end
  return out
end

local function numbers_of(list, key)
  local out = {}
  for _, x in ipairs(values_of(list, key)) do
    if type(x) == 'number' then out[#out + 1] = x end
  end
  return out
end

local function extreme(better, a, ...)
  local vals
  if type(a) == 'table' then vals = numbers_of(a, (...)) else vals = numbers_of({ a, ... }) end
  local best
  for _, x in ipairs(vals) do
    if best == nil or better(x, best) then best = x end
  end
  return best
end

local function compact(v)
  local a, s = math.abs(v), nil
  if v ~= v or a == math.huge then return num_text(v) end
  if a >= 1e9 then s = ('%.1fB'):format(v / 1e9)
  elseif a >= 1e6 then s = ('%.1fM'):format(v / 1e6)
  elseif a >= 1e4 then s = ('%.1fk'):format(v / 1e3)
  elseif v == math.floor(v) then s = ('%d'):format(v)
  else s = ('%.2f'):format(v):gsub('0+$', ''):gsub('%.$', '') end
  return (s:gsub('%.0([kMB])$', '%1'))
end

local function bounds(n, from, to)
  local a = type(from) == 'number' and from == from and math.floor(from) or 1
  local b = type(to) == 'number' and to == to and math.floor(to) or n
  if a < 0 then a = n + a + 1 end
  if b < 0 then b = n + b + 1 end
  return math.min(math.max(a, 1), n + 1), math.max(math.min(b, n), 0)
end

local function sorted_keys(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = k end
  table.sort(ks, function(a, b)
    local na, nb = type(a) == 'number', type(b) == 'number'
    if na ~= nb then return na end
    return a < b
  end)
  return ks
end

local function before(a, b, desc)
  if a.k == nil or b.k == nil then
    if a.k == nil and b.k == nil then return a.i < b.i end
    return b.k == nil
  end
  if type(a.k) ~= type(b.k) then return type(a.k) == 'number' end
  if a.k == b.k then return a.i < b.i end
  if desc then return a.k > b.k end
  return a.k < b.k
end

local function sorted(list, key, desc)
  if type(list) ~= 'table' then return nil end
  local rows = {}
  for i, v in ipairs(list) do
    local k = clean(v)
    if key ~= nil then k = clean(apply(key, k, i)) end
    if (type(k) ~= 'number' and type(k) ~= 'string') or k ~= k then k = nil end
    rows[#rows + 1] = { v = v, k = k, i = i }
  end
  table.sort(rows, function(a, b) return before(a, b, desc) end)
  local out = {}
  for _, r in ipairs(rows) do
    local x = clean(r.v)
    if x ~= nil then out[#out + 1] = x end
  end
  return out
end

local function find_index(list, f)
  if type(list) ~= 'table' then return nil end
  for i, v in ipairs(list) do
    local x = clean(v)
    if x ~= nil and truthy(apply(f, x, i)) then return i, x end
  end
end

local MONTHS = { 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' }
local DAYS = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }
local FULL_MONTHS = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December' }
local FULL_DAYS = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }

local function two(n) return ('%02d'):format(n) end
local function hour12(t) return (t.hour + 11) % 12 + 1 end

local DATE_FIELDS = {
  YYYY = function(t) return ('%04d'):format(t.year) end,
  YY = function(t) return two(t.year % 100) end,
  MMMM = function(t) return FULL_MONTHS[t.month] end,
  MMM = function(t) return MONTHS[t.month] end,
  MM = function(t) return two(t.month) end,
  M = function(t) return tostring(t.month) end,
  dddd = function(t) return FULL_DAYS[t.wday] end,
  ddd = function(t) return DAYS[t.wday] end,
  DD = function(t) return two(t.day) end,
  D = function(t) return tostring(t.day) end,
  HH = function(t) return two(t.hour) end,
  H = function(t) return tostring(t.hour) end,
  hh = function(t) return two(hour12(t)) end,
  h = function(t) return tostring(hour12(t)) end,
  mm = function(t) return two(t.min) end,
  m = function(t) return tostring(t.min) end,
  ss = function(t) return two(t.sec) end,
  s = function(t) return tostring(t.sec) end,
  A = function(t) return t.hour < 12 and 'AM' or 'PM' end,
}

local DATE_ORDER = { 'YYYY', 'MMMM', 'dddd', 'MMM', 'ddd', 'YY', 'MM', 'DD', 'HH', 'hh', 'mm', 'ss', 'M', 'D', 'H', 'h', 'm', 's', 'A' }

local function format_date(f, t)
  local out, i = {}, 1
  while i <= #f do
    local c = f:sub(i, i)
    local close = c == '[' and f:find(']', i, true)
    if close then
      out[#out + 1] = f:sub(i + 1, close - 1)
      i = close + 1
    else
      local hit
      for _, tok in ipairs(DATE_ORDER) do
        if f:sub(i, i + #tok - 1) == tok then
          hit = tok
          break
        end
      end
      out[#out + 1] = hit and DATE_FIELDS[hit](t) or c
      i = i + (hit and #hit or 1)
    end
  end
  return table.concat(out)
end

local function case_cp(cp, up)
  if up then
    if (cp >= 0xE0 and cp <= 0xFE and cp ~= 0xF7) or (cp >= 0x3B1 and cp <= 0x3C9 and cp ~= 0x3C2) or (cp >= 0x430 and cp <= 0x44F) then return cp - 32 end
    if cp >= 0x450 and cp <= 0x45F then return cp - 80 end
    if ((cp >= 0x100 and cp <= 0x137 and cp ~= 0x130 and cp ~= 0x131) or (cp >= 0x14A and cp <= 0x177)) and cp % 2 == 1 then return cp - 1 end
    if ((cp >= 0x139 and cp <= 0x148) or (cp >= 0x179 and cp <= 0x17E)) and cp % 2 == 0 then return cp - 1 end
    return cp
  end
  if (cp >= 0xC0 and cp <= 0xDE and cp ~= 0xD7) or (cp >= 0x391 and cp <= 0x3A9 and cp ~= 0x3A2) or (cp >= 0x410 and cp <= 0x42F) then return cp + 32 end
  if cp >= 0x400 and cp <= 0x40F then return cp + 80 end
  if ((cp >= 0x100 and cp <= 0x137 and cp ~= 0x130 and cp ~= 0x131) or (cp >= 0x14A and cp <= 0x177)) and cp % 2 == 0 then return cp + 1 end
  if ((cp >= 0x139 and cp <= 0x148) or (cp >= 0x179 and cp <= 0x17E)) and cp % 2 == 1 then return cp + 1 end
  return cp
end

local function recase(s, up)
  s = up and s:upper() or s:lower()
  return (s:gsub('[\194-\223][\128-\191]', function(c)
    local cp = (c:byte(1) - 0xC0) * 64 + (c:byte(2) - 0x80)
    local m = case_cp(cp, up)
    if m == cp then return c end
    return string.char(0xC0 + math.floor(m / 64), 0x80 + m % 64)
  end))
end

BUILTIN.len = function(v)
  v = clean(v)
  if type(v) == 'string' then return #chars(v) end
  if type(v) == 'table' then
    local n = 0
    for _ in pairs(v) do n = n + 1 end
    return n
  end
end

BUILTIN.count = function(list, f)
  if type(list) ~= 'table' then return nil end
  local n = 0
  for i, v in ipairs(list) do
    local x = clean(v)
    if x ~= nil and (f == nil or truthy(apply(f, x, i))) then n = n + 1 end
  end
  return n
end

BUILTIN.sum = function(list, key)
  if type(list) ~= 'table' then return nil end
  local s = 0
  for _, x in ipairs(numbers_of(list, key)) do s = s + x end
  return s
end

BUILTIN.avg = function(list, key)
  if type(list) ~= 'table' then return nil end
  local vals = numbers_of(list, key)
  if #vals == 0 then return nil end
  return BUILTIN.sum(vals) / #vals
end

local function lt(x, y) return x < y end
local function gt(x, y) return x > y end

BUILTIN.min = function(...) return extreme(lt, ...) end
BUILTIN.max = function(...) return extreme(gt, ...) end

BUILTIN.round = function(x, n)
  if type(x) ~= 'number' then return nil end
  local m = 10 ^ digits(n, 10)
  return math.floor(x * m + 0.5) / m
end

BUILTIN.floor = unary(math.floor)
BUILTIN.ceil = unary(math.ceil)
BUILTIN.abs = unary(math.abs)
BUILTIN.sqrt = function(x) if type(x) == 'number' and x >= 0 then return math.sqrt(x) end end
BUILTIN.sin = function(deg) if type(deg) == 'number' then return math.sin(math.rad(deg)) end end
BUILTIN.cos = function(deg) if type(deg) == 'number' then return math.cos(math.rad(deg)) end end
BUILTIN.atan2 = function(y, x) if num2(y, x) then return math.deg(math.atan2(y, x)) end end
BUILTIN.pow = function(a, b)
  if not num2(a, b) then return nil end
  local v = a ^ b
  if v ~= v or v == math.huge or v == -math.huge then return nil end
  return v
end
BUILTIN.random = function(a, b)
  if num2(a, b) then return a + math.random() * (b - a) end
  return math.random()
end

BUILTIN.clamp = function(x, lo, hi)
  if not (num2(x, lo) and type(hi) == 'number') then return nil end
  return math.max(lo, math.min(hi, x))
end

BUILTIN.pct = function(a, b)
  if num2(a, b) and b ~= 0 then return a / b * 100 end
end

BUILTIN.num = function(v)
  if type(v) == 'number' then return v end
  if type(v) ~= 'string' or v:find('[xXnN]') then return nil end
  local n = tonumber(v)
  if n ~= nil and n == n and math.abs(n) ~= math.huge then return n end
end

BUILTIN.str = text

BUILTIN.json = function(v)
  if clean(v) == nil then return 'null' end
  return encode(v)
end

BUILTIN.parse = function(s)
  if type(s) ~= 'string' then return nil end
  local ok, v = pcall(function() return bone.json.decode(s) end)
  if ok then return clean(v) end
end

BUILTIN.fmt = function(v)
  if type(v) == 'number' then return compact(v) end
  return text(v)
end

BUILTIN.fixed = function(x, n)
  if type(x) == 'number' then return ('%.' .. digits(n, 10) .. 'f'):format(x) end
end

BUILTIN.bytes = function(n)
  if type(n) ~= 'number' or n ~= n or math.abs(n) == math.huge then return nil end
  local units, v, i = { 'B', 'KB', 'MB', 'GB', 'TB' }, n, 1
  while math.abs(v) >= 1024 and i < #units do
    v = v / 1024
    i = i + 1
  end
  if i == 1 then return ('%d B'):format(math.floor(v)) end
  return ('%.1f %s'):format(v, units[i])
end

BUILTIN.upper = function(s)
  if type(s) == 'string' then return recase(s, true) end
end

BUILTIN.lower = function(s)
  if type(s) == 'string' then return recase(s, false) end
end

BUILTIN.trim = function(s)
  if type(s) ~= 'string' then return nil end
  local a = s:find('%S')
  if not a then return '' end
  local b = #s
  while s:find('^%s', b) do b = b - 1 end
  return s:sub(a, b)
end

BUILTIN.contains = function(v, x)
  if type(v) == 'string' then return x ~= nil and v:find(text(x), 1, true) ~= nil end
  if type(v) == 'table' then return member_in(x, v) end
end

BUILTIN.starts = function(s, p)
  if type(s) == 'string' and type(p) == 'string' then return s:sub(1, #p) == p end
end

BUILTIN.ends = function(s, p)
  if type(s) == 'string' and type(p) == 'string' then return #p == 0 or s:sub(-#p) == p end
end

BUILTIN.replace = function(s, a, b)
  if type(s) ~= 'string' or type(a) ~= 'string' or a == '' then return nil end
  local rep, out, size, i = text(b), {}, 0, 1
  while true do
    local from, to = s:find(a, i, true)
    if not from then break end
    size = size + (from - i) + #rep
    if size > MAX_STR then fail('string is too long') end
    out[#out + 1] = s:sub(i, from - 1)
    out[#out + 1] = rep
    i = to + 1
  end
  out[#out + 1] = s:sub(i)
  return table.concat(out)
end

BUILTIN.split = function(s, sep)
  if type(s) ~= 'string' or type(sep) ~= 'string' then return nil end
  if sep == '' then return checked(chars(s)) end
  local out, i = {}, 1
  while true do
    local from, to = s:find(sep, i, true)
    if not from then break end
    out[#out + 1] = s:sub(i, from - 1)
    if #out > MAX_LIST then fail('list is too large') end
    i = to + 1
  end
  out[#out + 1] = s:sub(i)
  return checked(out)
end

BUILTIN.join = function(list, sep)
  if type(list) ~= 'table' then return nil end
  local parts = {}
  for _, v in ipairs(list) do
    if clean(v) ~= nil then parts[#parts + 1] = text(v) end
  end
  local r = table.concat(parts, type(sep) == 'string' and sep or '')
  if #r > MAX_STR then fail('string is too long') end
  return r
end

BUILTIN.pad = function(s, n)
  if type(s) == 'number' then s = text(s) end
  if type(s) ~= 'string' or type(n) ~= 'number' or n ~= n then return nil end
  if math.abs(n) > MAX_STR then fail('string is too long') end
  local gap = math.floor(math.abs(n)) - #chars(s)
  if gap <= 0 then return s end
  if n < 0 then return string.rep(' ', gap) .. s end
  return s .. string.rep(' ', gap)
end

BUILTIN.match = function(s, p)
  if type(s) ~= 'string' or type(p) ~= 'string' or #p > 100 or #s > 100000 then return nil end
  local ok, r = pcall(string.match, s, p)
  if ok then return r end
end

BUILTIN.slice = function(v, from, to)
  if type(v) == 'string' then
    local cs = chars(v)
    local a, b = bounds(#cs, from, to)
    return table.concat(cs, '', a, b)
  end
  if type(v) == 'table' then
    local a, b = bounds(#v, from, to)
    local out = {}
    for i = a, b do out[#out + 1] = v[i] end
    return out
  end
end

BUILTIN.first = function(list)
  if type(list) == 'table' then return list[1] end
end

BUILTIN.last = function(list)
  if type(list) == 'table' then return list[#list] end
end

BUILTIN.keys = function(t)
  if type(t) == 'table' then return sorted_keys(t) end
end

BUILTIN.values = function(t)
  if type(t) ~= 'table' then return nil end
  local out = {}
  for _, k in ipairs(sorted_keys(t)) do
    local x = clean(t[k])
    if x ~= nil then out[#out + 1] = x end
  end
  return out
end

BUILTIN.entries = function(t)
  if type(t) ~= 'table' then return nil end
  local out = {}
  for _, k in ipairs(sorted_keys(t)) do
    local x = clean(t[k])
    if x ~= nil then out[#out + 1] = { key = k, value = x } end
  end
  return out
end

BUILTIN.map = function(list, f)
  if type(list) ~= 'table' then return nil end
  local out = {}
  for i, v in ipairs(list) do
    local x = clean(apply(f, clean(v), i))
    if x ~= nil then out[#out + 1] = x end
  end
  return out
end

BUILTIN.pluck = function(list, key)
  return BUILTIN.map(list, key)
end

BUILTIN.filter = function(list, f)
  if type(list) ~= 'table' then return nil end
  local out = {}
  for i, v in ipairs(list) do
    local x = clean(v)
    if x ~= nil and truthy(apply(f, x, i)) then out[#out + 1] = x end
  end
  return out
end

BUILTIN.find = function(list, f)
  local _, x = find_index(list, f)
  return x
end

BUILTIN.findi = function(list, f)
  return (find_index(list, f))
end

BUILTIN.some = function(list, f)
  return find_index(list, f) ~= nil
end

BUILTIN.every = function(list, f)
  if type(list) ~= 'table' then return nil end
  for i, v in ipairs(list) do
    local x = clean(v)
    if x ~= nil and not truthy(apply(f, x, i)) then return false end
  end
  return true
end

BUILTIN.sort = function(list, key)
  return sorted(list, key, false)
end

BUILTIN.sortdesc = function(list, key)
  return sorted(list, key, true)
end

BUILTIN.reverse = function(list)
  if type(list) ~= 'table' then return nil end
  local out = {}
  for i = #list, 1, -1 do out[#out + 1] = list[i] end
  return out
end

BUILTIN.unique = function(list)
  if type(list) ~= 'table' then return nil end
  local seen, out = {}, {}
  for _, v in ipairs(list) do
    local x = clean(v)
    if x ~= nil and x == x and not seen[x] then
      seen[x] = true
      out[#out + 1] = x
    end
  end
  return out
end

BUILTIN.group = function(list, key)
  if type(list) ~= 'table' then return nil end
  local out = {}
  for i, v in ipairs(list) do
    local x = clean(v)
    local k
    if x ~= nil then k = clean(apply(key, x, i)) end
    if k ~= nil then
      local name = text(k)
      out[name] = out[name] or {}
      out[name][#out[name] + 1] = x
    end
  end
  return out
end

BUILTIN.range = function(a, b, step)
  if b == nil then a, b = 0, a end
  if step == nil then step = 1 end
  if not (type(a) == 'number' and type(b) == 'number' and type(step) == 'number') then return nil end
  if a ~= a or b ~= b or step ~= step or step == 0 then return nil end
  local n = math.ceil((b - a) / step)
  if n ~= n or n > MAX_LIST then fail('list is too large') end
  local out = {}
  for k = 0, n - 1 do out[k + 1] = a + k * step end
  return out
end

BUILTIN.concat = function(a, b)
  if type(a) == 'string' and type(b) == 'string' then return concat_str(a, b) end
  if type(a) ~= 'table' or type(b) ~= 'table' then return nil end
  local out = {}
  for _, v in ipairs(a) do out[#out + 1] = v end
  for _, v in ipairs(b) do out[#out + 1] = v end
  return checked(out)
end

BUILTIN.push = function(list, x)
  if type(list) ~= 'table' then return nil end
  local out = copy_all(list)
  out[#out + 1] = clean(x)
  return checked(out)
end

BUILTIN.remove = function(list, i)
  if type(list) ~= 'table' then return nil end
  local out = copy_all(list)
  if type(i) == 'number' and i == math.floor(i) and out[i] ~= nil then table.remove(out, i) end
  return out
end

BUILTIN.set = function(obj, key, v)
  if type(obj) ~= 'table' or (type(key) ~= 'string' and type(key) ~= 'number') or key ~= key then return nil end
  if type(key) == 'number' and (key < 1 or key ~= math.floor(key) or key > #obj + 1) then return nil end
  local out = copy_all(obj)
  out[key] = clean(v)
  return out
end

BUILTIN.merge = function(a, b)
  if type(a) ~= 'table' or type(b) ~= 'table' then return nil end
  local out = copy_all(a)
  for k, x in pairs(b) do out[k] = x end
  return out
end

BUILTIN.dur = function(ms)
  if type(ms) ~= 'number' or ms ~= ms or math.abs(ms) == math.huge then return nil end
  local sign, a = ms < 0 and '-' or '', math.abs(ms)
  if a < 1000 then return sign .. num_text(math.floor(a)) .. 'ms' end
  local units = { { 86400000, 'd' }, { 3600000, 'h' }, { 60000, 'm' }, { 1000, 's' } }
  for i, u in ipairs(units) do
    if a >= u[1] then
      local first = math.floor(a / u[1])
      local out = sign .. num_text(first) .. u[2]
      local nxt = units[i + 1]
      if nxt then
        local second = math.floor((a - first * u[1]) / nxt[1])
        if second > 0 then out = out .. ' ' .. num_text(second) .. nxt[2] end
      end
      return out
    end
  end
end

BUILTIN.ago = function(ms)
  if type(ms) ~= 'number' or ms ~= ms or math.abs(ms) == math.huge then return nil end
  local s = math.max(0, math.floor((M.now() - ms) / 1000))
  if s < 60 then return num_text(s) .. 's ago' end
  if s < 3600 then return num_text(math.floor(s / 60)) .. 'm ago' end
  if s < 86400 then return num_text(math.floor(s / 3600)) .. 'h ago' end
  return num_text(math.floor(s / 86400)) .. 'd ago'
end

BUILTIN.date = function(ms, pattern)
  if type(ms) ~= 'number' then return nil end
  local ok, t = pcall(os.date, '*t', math.floor(ms / 1000))
  if not ok or not t then return nil end
  local f = type(pattern) == 'string' and pattern or 'YYYY-MM-DD HH:mm'
  if #f > 200 then return nil end
  return format_date(f, t)
end

BUILTIN.ticks = function(lo, hi, n)
  if not num2(lo, hi) or lo ~= lo or hi ~= hi or math.abs(lo) == math.huge or math.abs(hi) == math.huge then return nil end
  if lo == hi then return { lo } end
  if lo > hi then lo, hi = hi, lo end
  local count = type(n) == 'number' and n == n and math.max(1, math.min(1000, n)) or 4
  local raw = (hi - lo) / count
  if raw == math.huge or raw <= 0 then return nil end
  local mag = 10 ^ math.floor(math.log10(raw))
  local norm = raw / mag
  local step = mag * (norm <= 1 and 1 or norm <= 2 and 2 or norm <= 5 and 5 or 10)
  local out = {}
  for k = math.ceil(lo / step - 1e-9), math.floor(hi / step + 1e-9) do
    out[#out + 1] = tonumber(('%.10g'):format(k * step)) + 0
  end
  return out
end

BUILTIN.lerp = function(a, b, t)
  if num2(a, b) and type(t) == 'number' then return a + (b - a) * t end
end

BUILTIN.scale = function(v, lo, hi, a, b)
  if not (type(v) == 'number' and num2(lo, hi) and num2(a, b)) then return nil end
  if hi == lo then return a end
  return a + (v - lo) / (hi - lo) * (b - a)
end

BUILTIN['if'] = function(c, a, b)
  if truthy(c) then return a end
  return b
end

BUILTIN.type = function(v)
  v = clean(v)
  if v == nil then return 'null' end
  local t = type(v)
  if t == 'table' then
    if next(v) == nil or v[1] ~= nil then return 'list' end
    return 'object'
  end
  if t == 'function' then return 'lambda' end
  return t
end

local function path_ok(p)
  return p:match('^[%a_][%w_%-%.]*$') ~= nil and not p:find('%.%.') and not p:find('%.$')
end

local function brace_end(str, i)
  local depth, q, j = 0, nil, i + 2
  while j <= #str do
    local c = str:sub(j, j)
    if q then
      if c == BS then j = j + 1 elseif c == q then q = nil end
    elseif QUOTES:find(c, 1, true) then
      q = c
    elseif c == '{' or c == '(' or c == '[' then
      depth = depth + 1
    elseif c == '}' and depth == 0 then
      return j
    elseif (c == '}' or c == ')' or c == ']') and depth > 0 then
      depth = depth - 1
    end
    j = j + 1
  end
end

local function brace_part(str, i)
  if str:sub(i + 1, i + 1) == '=' then
    local j = brace_end(str, i)
    if j then return str:sub(i + 2, j - 1), j end
    return nil
  end
  local path = str:match('^{([^{}]*)}', i)
  if path and path_ok(path) then return path, i + #path + 1, true end
end

local function path_value(scope, path)
  local first, rest = path:match('^([^%.]+)%.?(.*)$')
  local v = clean((scope or EMPTY).get(first))
  for seg in rest:gmatch('[^%.]+') do
    v = member(v, seg:match('^%d+$') and tonumber(seg) or seg)
  end
  return v
end

local function part_text(v, err, opts)
  if err then return '' end
  local s = text(v)
  if opts and opts.quote then return opts.quote(s) end
  return s
end

local function part(scope, body, is_path, opts)
  if is_path then return part_text(path_value(scope, body), nil, opts) end
  local v, err = M.eval(body, scope)
  return part_text(v, err, opts), err
end

local function interpolate(str, scope, opts)
  local out, err, i = {}, nil, 1
  while true do
    local s = str:find('[' .. BS .. '{]', i)
    if not s then
      out[#out + 1] = str:sub(i)
      return table.concat(out), err
    end
    out[#out + 1] = str:sub(i, s - 1)
    i = s + 1
    if str:sub(s, s) == BS then
      if str:sub(i, i) == '{' then
        out[#out + 1] = '{'
        i = i + 1
      else
        out[#out + 1] = BS
      end
    else
      local body, j, is_path = brace_part(str, s)
      if body then
        local piece, e = part(scope, body, is_path, opts)
        out[#out + 1] = piece
        err = err or e
        i = j + 1
      else
        out[#out + 1] = '{'
      end
    end
  end
end

local cache, cached = {}, 0

local function run(fn, scope)
  local frame = { scope = scope or EMPTY, st = { n = 0 } }
  local ok, v = pcall(fn, frame)
  if not ok then return nil, tostring(v) end
  if type(v) == 'function' then return nil, 'a lambda is not a value' end
  return v
end

local function build(src)
  local ok, node = pcall(parse, src)
  if not ok then return nil, node end
  local ok2, fn = pcall(compile_node, node)
  if not ok2 then return nil, fn end
  return function(scope) return run(fn, scope) end
end

function M.compile(src)
  if type(src) ~= 'string' then return nil, 'expression must be text' end
  if #src > MAX_SRC then return nil, 'expression is too long' end
  local hit = cache[src]
  if not hit then
    if cached >= CACHE_MAX then
      cache, cached = {}, 0
    end
    local fn, err = build(src)
    hit = { fn, err }
    cache[src] = hit
    cached = cached + 1
  end
  return hit[1], hit[2]
end

function M.eval(src, scope)
  local fn, err = M.compile(src)
  if not fn then return nil, err end
  return fn(scope)
end

function M.check(src)
  local _, err = M.compile(src)
  return err
end

function M.template(str, scope, opts)
  if type(str) ~= 'string' then return str end
  if str:sub(1, 2) == '{=' and brace_end(str, 1) == #str then
    return M.eval(str:sub(3, -2), scope)
  end
  local ok, v, err = pcall(interpolate, str, scope, opts)
  if not ok then return nil, tostring(v) end
  return v, err
end

function M.has_template(str)
  if type(str) ~= 'string' then return false end
  return str:find(BS .. '{', 1, true) ~= nil or str:find('{=', 1, true) ~= nil or str:find('{[%a_][%w_%-%.]*}') ~= nil
end

M.truthy = truthy

function M.scope(tbl, parent)
  return {
    get = function(name)
      if tbl and tbl[name] ~= nil then return tbl[name] end
      if parent then return parent.get(name) end
    end,
  }
end

return M
