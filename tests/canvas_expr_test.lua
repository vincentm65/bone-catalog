package.path = "plugins/canvas/lua/?.lua;" .. package.path

local NULL = setmetatable({}, { __tostring = function() return "null" end })

local function encode(v)
  if v == NULL then return "null" end
  local t = type(v)
  if t == "string" then return '"' .. v:gsub('[\\"]', "\\%0") .. '"' end
  if t == "number" then
    if v == math.floor(v) and math.abs(v) < 1e15 then return ("%d"):format(v) end
    return ("%.14g"):format(v)
  end
  if t == "boolean" then return tostring(v) end
  if t ~= "table" then error("cannot encode " .. t) end
  if #v > 0 or next(v) == nil then
    local parts = {}
    for i, x in ipairs(v) do parts[i] = encode(x) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do parts[#parts + 1] = encode(tostring(k)) .. ":" .. encode(v[k]) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function decode(s)
  local i = 1
  local function ws() i = s:find("%S", i) or #s + 1 end
  local value
  local function str()
    local j = s:find('"', i + 1, true)
    local r = s:sub(i + 1, j - 1)
    i = j + 1
    return r
  end
  function value()
    ws()
    local c = s:sub(i, i)
    if c == "{" then
      local out = {}
      i = i + 1
      ws()
      if s:sub(i, i) == "}" then i = i + 1 return out end
      while true do
        ws()
        local k = str()
        ws()
        assert(s:sub(i, i) == ":", "json: colon")
        i = i + 1
        out[k] = value()
        ws()
        local d = s:sub(i, i)
        i = i + 1
        if d == "}" then return out end
        assert(d == ",", "json: comma")
      end
    elseif c == "[" then
      local out = {}
      i = i + 1
      ws()
      if s:sub(i, i) == "]" then i = i + 1 return out end
      while true do
        out[#out + 1] = value()
        ws()
        local d = s:sub(i, i)
        i = i + 1
        if d == "]" then return out end
        assert(d == ",", "json: comma")
      end
    elseif c == '"' then
      return str()
    end
    local word = s:match("^[%w%.%+%-]+", i)
    assert(word, "json: bad value")
    i = i + #word
    if word == "true" then return true end
    if word == "false" then return false end
    if word == "null" then return NULL end
    return assert(tonumber(word), "json: bad number")
  end
  local v = value()
  ws()
  assert(i > #s, "json: trailing")
  return v
end

bone = { json = { null = NULL, encode = encode, decode = decode } }

local expr = require("canvas.expr")
local default_now = expr.now

local NAN, INF = 0 / 0, 1 / 0
local fails, total = 0, 0

local function show(v, depth)
  depth = depth or 0
  if v == nil then return "nil" end
  if type(v) == "string" then return ("%q"):format(v) end
  if type(v) ~= "table" or depth > 4 then return tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    if type(a) == type(b) then return a < b end
    return type(a) == "number"
  end)
  local parts = {}
  for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. show(v[k], depth + 1) end
  return "{" .. table.concat(parts, ",") .. "}"
end

local function same(a, b)
  if a ~= a and b ~= b then return true end
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local function ok(cond, name, detail)
  total = total + 1
  if not cond then
    fails = fails + 1
    print("FAIL " .. name .. (detail and ("  " .. detail) or ""))
  end
end

local base = {
  a = { 10, 20, 30 },
  o = { x = { y = 5 }, k = NULL },
  rows = { { t = "A", v = 3, k = "x" }, { t = "B", v = 1, k = "y" }, { t = "C", v = 2, k = "x" } },
  s = "héllo",
  n = 5,
  f = 1.5,
  nul = NULL,
  k = 3,
  xs = { 1, 2, 3, 4 },
  nan = NAN,
}

local function sc(vars) return expr.scope(vars or base) end

local function is(src, want, vars)
  local got, err = expr.eval(src, sc(vars))
  ok(err == nil and same(got, want), src, "got " .. show(got) .. " want " .. show(want) .. (err and (" err " .. err) or ""))
end

local function bad(src, pattern, vars)
  local got, err = expr.eval(src, sc(vars))
  ok(got == nil and type(err) == "string" and err:find(pattern, 1, true) ~= nil, src, "got " .. show(got) .. " err " .. tostring(err))
end

local function tpl(str, want, vars, opts)
  local got, err = expr.template(str, sc(vars), opts)
  ok(err == nil and same(got, want), "template " .. str, "got " .. show(got) .. " want " .. show(want) .. (err and (" err " .. tostring(err)) or ""))
end

local precedence = {
  { "1 + 2 * 3", 7 },
  { "(1 + 2) * 3", 9 },
  { "10 - 4 - 3", 3 },
  { "2 * 3 % 4", 2 },
  { "7 % 4", 3 },
  { "-7 % 4", -3 },
  { "1 < 2 == true", true },
  { "1 + 1 == 2", true },
  { "true || false && false", true },
  { "false && true || true", true },
  { "!true || true", true },
  { "null ?? 5", 5 },
  { "0 ?? 5", 0 },
  { "false ?? 5", false },
  { "null ?? null || 3", 3 },
  { "1 ? 2 : 3", 2 },
  { "0 ? 1 : 2", 2 },
  { "true ? 1 : false ? 2 : 3", 1 },
  { "false ? 1 : false ? 2 : 3", 3 },
  { "true ? false ? 1 : 2 : 3", 2 },
  { "null ?? 1 ? 2 : 3", 2 },
  { "-2 + 3", 1 },
  { "- -3", 3 },
  { "-a[1] + 1", -9 },
  { "!0", true },
  { "!!'a'", true },
  { "!a", false },
  { "!null", true },
  { "2 in [1, 2]", true },
  { "'a' in {a: 1}", true },
  { "'b' in {a: 1}", false },
  { "1 + 2 in [3]", true },
  { "1 in [1] == true", true },
  { "'bc' in 'abcd'", true },
  { "1 in null", false },
  { "1 < 2 && 2 < 3", true },
  { "1 < 2 && 3 < 2", false },
  { "'a' && 'b'", "b" },
  { "'' && 'b'", "" },
  { "0 || 'x'", "x" },
  { "null || null", nil },
  { "'a' || 'b'", "a" },
  { "1 + 2 * 3 - 4 / 2", 5 },
  { "2 * (3 + 4) * 5", 70 },
  { "1 == 1 && 2 == 2", true },
  { "1 != 2 || false", true },
  { "1 <= 1", true },
  { "2 >= 3", false },
  { "3 > 2 > 1", false },
}

for _, c in ipairs(precedence) do is(c[1], c[2]) end

local operators = {
  { "'a' + 1", "a1" },
  { "1 + 'a'", "1a" },
  { "'x' + null", "x" },
  { "null + 'x'", "x" },
  { "1 + 2", 3 },
  { "1.5 + 1", 2.5 },
  { "'a' + 1.5", "a1.5" },
  { "'n=' + 10 / 4", "n=2.5" },
  { "'n=' + 4 / 2", "n=2" },
  { "'a' + true", "atrue" },
  { "'a' + [1]", "a[1]" },
  { "null + 1", nil },
  { "true + 1", nil },
  { "5 / 0", nil },
  { "1 / 4", 0.25 },
  { "5 % 0", nil },
  { "'a' - 1", nil },
  { "'a' * 2", nil },
  { "-'a'", nil },
  { "'a' < 'b'", true },
  { "'b' < 'a'", false },
  { "1 < 'a'", false },
  { "null < 1", false },
  { "null == null", true },
  { "1 == '1'", false },
  { "1 === 1", true },
  { "1 !== 2", true },
  { "null == 0", false },
  { "'a' != 'b'", true },
  { "nul == null", true },
  { "nul ?? 7", 7 },
  { "nan == nan", false },
  { "nan ? 1 : 2", 2 },
}

for _, c in ipairs(operators) do is(c[1], c[2]) end

local literals = {
  { "1e3", 1000 },
  { "1.5e-1", 0.15 },
  { "2E2", 200 },
  { "0", 0 },
  { "true", true },
  { "false", false },
  { "null", nil },
  { [[ 'it\'s' ]], "it's" },
  { [[ "say \"hi\"" ]], 'say "hi"' },
  { [[ 'a\tb' ]], "a\tb" },
  { [[ 'a\nb' ]], "a\nb" },
  { [[ 'a\\b' ]], "a\\b" },
  { "'héllo'", "héllo" },
  { "''", "" },
  { "[1, 2, 3]", { 1, 2, 3 } },
  { "[]", {} },
  { "[1, 2,]", { 1, 2 } },
  { "[[1], [2, 3]]", { { 1 }, { 2, 3 } } },
  { "[1 + 1, 'a' + 'b']", { 2, "ab" } },
  { "{a: 1, 'b c': 2}", { a = 1, ["b c"] = 2 } },
  { "{}", {} },
  { "{a: {b: [1]}}", { a = { b = { 1 } } } },
  { "{a: null}", {} },
  { "{a: 1,}", { a = 1 } },
  { "  1   +   2  ", 3 },
  { "\n1\t+\n2", 3 },
}

for _, c in ipairs(literals) do is(c[1], c[2]) end

local access = {
  { "a[1]", 10 },
  { "a[2]", 20 },
  { "a[3]", 30 },
  { "a[0]", nil },
  { "a[4]", nil },
  { "a[-1]", nil },
  { "a[1.5]", nil },
  { "a[1 + 1]", 20 },
  { "a[len(a)]", 30 },
  { "o.x.y", 5 },
  { "o.q.y", nil },
  { "o['x'].y", 5 },
  { "o.k", nil },
  { "o.k.z", nil },
  { "null.x", nil },
  { "nul.x", nil },
  { "nul[1]", nil },
  { "nope.x.y", nil },
  { "nope[1][2]", nil },
  { "n.x", nil },
  { "s.length", nil },
  { "a.b", nil },
  { "rows[1].t", "A" },
  { "rows[2].v + rows[3].v", 3 },
  { "{a: [1, 2]}.a[2]", 2 },
  { "[10, 20][2]", 20 },
  { "[[1, 2], [3]][2][1]", 3 },
  { "unknown", nil },
  { "unknown + 1", nil },
  { "unknown ?? 'd'", "d" },
  { "a[nul]", nil },
  { "a[o]", nil },
  { "o[a]", nil },
}

for _, c in ipairs(access) do is(c[1], c[2]) end

is("x + y", 3, { x = 1, y = 2 })
is("x", false, { x = false })
local inner = expr.scope({ a = 1, c = false }, expr.scope({ b = 2, a = 100, c = true, d = 4 }))
local got = expr.eval("a + b + d", inner)
ok(got == 7, "scope chain", show(got))
ok(inner.get("c") == false, "scope false shadows parent")
ok(inner.get("zzz") == nil, "scope miss")
ok(expr.scope(nil, expr.scope({ q = 1 })).get("q") == 1, "scope nil table")
ok(expr.scope({ q = 1 }).get("w") == nil, "scope no parent")

is("map([1, 2, 3], x => x * 2)", { 2, 4, 6 })
is("map([5, 6], (x, i) => x + i)", { 6, 8 })
is("map(xs, () => 1)", { 1, 1, 1, 1 })
is("filter([1, 2, 3, 4], x => x % 2 == 0)", { 2, 4 })
is("map([1, 2], x => map([10, 20], y => x + y))", { { 11, 21 }, { 12, 22 } })
is("map([1, 2], x => x * k)", { 3, 6 })
is("map([1], k => k)", { 1 })
is("map([1, 2, 3], x => x > 1 ? 'big' : 'small')", { "small", "big", "big" })
is("map([1, 2], x => {v: x})", { { v = 1 }, { v = 2 } })
is("map([1, 2], x => [x, x])", { { 1, 1 }, { 2, 2 } })
is("map(rows, r => r.t + r.v)", { "A3", "B1", "C2" })
is("map(rows, (r, i) => i + ':' + r.t)", { "1:A", "2:B", "3:C" })
is("map(['a'], (x) => x + '!')", { "a!" })
is("map(xs, x => x ?? 0)", { 1, 2, 3, 4 })
is("sum(map(xs, x => x * x))", 30)
is("len(filter(rows, r => r.v > 1))", 2)
bad("x => x", "lambda")
bad("(a, b) => a", "lambda")
bad("first([x => x])", "lambda")

bad("nope(1)", "unknown function")
bad("a.b(1)", "unexpected")
bad("1(2)", "unexpected")
bad("(1)(2)", "unexpected")
ok(expr.check("nope(1)"):find("unknown function", 1, true), "check unknown function")

local syntax = {
  "1 +", "(1", "1)", "[1", "[1 2]", "{a: 1", "{a 1}", "{1: 2}", "'abc", '"abc', "1 2", "a.", "a.1",
  "@", "1 = 2", "a(", ")", "", "   ", "1 ? 2", "1 ? 2 :", "? 1 : 2", "a ?", "&", "|", "1 & 2",
  "x =>", "=> 1", "(a, ) => 1", "(1) => 1", "1 +* 2", "a b", "a[1", "a[]", "map(1,", "#", "$x", "1..2", "!",
  "{a: 1 b: 2}", "[1,,2]", "[,]",
}

for _, src in ipairs(syntax) do
  local fn, err = expr.compile(src)
  ok(fn == nil and type(err) == "string" and err ~= "", "syntax error: " .. src, show(err))
  ok(type(expr.check(src)) == "string", "check flags: " .. src)
  local v, e = expr.eval(src, sc())
  ok(v == nil and e ~= nil, "eval returns error: " .. src)
end

ok(expr.check("1 + 2") == nil, "check ok")
ok(expr.check("map(xs, x => x)") == nil, "check lambda ok")
ok(expr.check(nil) ~= nil, "check nil")
ok(expr.check(5) ~= nil, "check number")
local _, pos = expr.compile("1 + )")
ok(pos and pos:find("at 5", 1, true), "error has position", tostring(pos))
_, pos = expr.compile("1 + @")
ok(pos and pos:find("at 5", 1, true), "char error has position", tostring(pos))
local v1, e1 = expr.eval(nil, sc())
ok(v1 == nil and e1, "eval nil src")
v1, e1 = expr.eval(5, sc())
ok(v1 == nil and e1, "eval number src")

is(string.rep("(", 50) .. "1" .. string.rep(")", 50), 1)
bad(string.rep("(", 200) .. "1" .. string.rep(")", 200), "nested")
bad(string.rep("[", 200) .. string.rep("]", 200), "nested")
bad(string.rep("-", 500) .. "1", "nested")
bad("1" .. string.rep(" + 1", 6000), "too long")
is("1" .. string.rep(" + 1", 200), 201)

is("len(s)", 5)
is("len([1, 2, 3])", 3)
is("len({a: 1, b: 2})", 2)
is("len('')", 0)
is("len(5)", nil)
is("len(null)", nil)
is("len(nul)", nil)
is("len('日本語')", 3)
is("count([1, 2, 3])", 3)
is("count(xs, x => x > 1)", 3)
is("count(5)", nil)
is("sum([1, 2, 3])", 6)
is("sum([])", 0)
is("sum(rows, 'v')", 6)
is("sum(rows, r => r.v * 2)", 12)
is("sum(['a', 1, null, 2])", 3)
is("sum(5)", nil)
is("avg([1, 2, 3, 4])", 2.5)
is("avg([])", nil)
is("avg(rows, 'v')", 2)
is("avg(['a'])", nil)
is("min([3, 1, 2])", 1)
is("max([3, 1, 2])", 3)
is("min(3, 1)", 1)
is("max(1, 2, 3)", 3)
is("min(1, 2, 3, 0)", 0)
is("min([])", nil)
is("max(rows, 'v')", 3)
is("min(rows, r => r.v)", 1)
is("min('a')", nil)
is("max(null)", nil)
is("round(2.5)", 3)
is("round(2.4)", 2)
is("round(-2.5)", -2)
is("round(1.2345, 2)", 1.23)
is("round(1234, -2)", 1234)
is("round(1.5, 'x')", 2)
is("round('x')", nil)
is("floor(1.9)", 1)
is("floor(-1.1)", -2)
is("ceil(1.1)", 2)
is("ceil(-1.9)", -1)
is("abs(-3)", 3)
is("abs(3)", 3)
is("floor('x')", nil)
is("abs(null)", nil)
is("clamp(5, 0, 3)", 3)
is("clamp(-1, 0, 3)", 0)
is("clamp(2, 0, 3)", 2)
is("clamp('a', 0, 3)", nil)
is("clamp(1, 0)", nil)
is("pct(1, 4)", 25)
is("pct(1, 0)", nil)
is("pct('a', 1)", nil)
is("num('12')", 12)
is("num(' 3.5 ')", 3.5)
is("num('1e3')", 1000)
is("num('-4')", -4)
is("num('abc')", nil)
is("num('0x10')", nil)
is("num('nan')", nil)
is("num('inf')", nil)
is("num('')", nil)
is("num(7)", 7)
is("num(true)", nil)
is("num(null)", nil)
is("str(5)", "5")
is("str(1.5)", "1.5")
is("str(3.0)", "3")
is("str(0.1 + 0.2)", "0.3")
is("str(null)", "")
is("str(nul)", "")
is("str(true)", "true")
is("str('a')", "a")
is("str([1, 2])", "[1,2]")
is("str({a: 1})", '{"a":1}')
is("str(1e15)", "1e+15")
is("str(123456789)", "123456789")
is("str(-5)", "-5")
is("json({a: 1})", '{"a":1}')
is("json('x')", '"x"')
is("json(null)", "null")
is("json(5)", "5")
is("json([1, 'a'])", '[1,"a"]')
is("parse('{\"a\":1}')", { a = 1 })
is("parse('[1,2]')", { 1, 2 })
is("parse('bad')", nil)
is("parse(5)", nil)
is("parse('null')", nil)
is("upper('abc é')", "ABC É")
is("lower('ÀB')", "àb")
is("upper('привет')", "ПРИВЕТ")
is("lower('ПРИВЕТ')", "привет")
is("upper('straße')", "STRAßE")
is("lower('ΑΒΓ')", "αβγ")
is("upper('αβγ')", "ΑΒΓ")
is("upper('日本')", "日本")
is("upper('ñandú')", "ÑANDÚ")
is("upper(5)", nil)
is("lower(null)", nil)
is("trim('  a b \n')", "a b")
is("trim('   ')", "")
is("trim('')", "")
is("trim('x')", "x")
is("trim(5)", nil)
is("contains('hello', 'ell')", true)
is("contains('hello', 'z')", false)
is("contains('a.b', '.')", true)
is("contains('a1', 1)", true)
is("contains([1, 2], 2)", true)
is("contains([1, 2], 3)", false)
is("contains({a: 1}, 'a')", true)
is("contains('x', null)", false)
is("contains(5, 1)", nil)
is("starts('hello', 'he')", true)
is("starts('hello', 'lo')", false)
is("starts('hello', '')", true)
is("ends('hello', 'lo')", true)
is("ends('hello', 'he')", false)
is("ends('hello', '')", true)
is("starts(5, 1)", nil)
is("ends(null, 'a')", nil)
is("replace('a-b-c', '-', '+')", "a+b+c")
is("replace('a.b', '.', '!')", "a!b")
is("replace('aaa', 'a', '')", "")
is("replace('abc', '', 'x')", nil)
is("replace('abc', 'b', 5)", "a5c")
is("replace('abc', 'z', 'y')", "abc")
is("replace(5, 'a', 'b')", nil)
is("split('a,b,c', ',')", { "a", "b", "c" })
is("split('abc', '')", { "a", "b", "c" })
is("split('héy', '')", { "h", "é", "y" })
is("split('a,,b', ',')", { "a", "", "b" })
is("split('a--b', '--')", { "a", "b" })
is("split('', ',')", { "" })
is("split('a.b', '.')", { "a", "b" })
is("split(5, ',')", nil)
is("split('a', null)", nil)
is("join([1, 'a', true], '-')", "1-a-true")
is("join([], ',')", "")
is("join(['a', 'b'])", "ab")
is("join([[1], {a: 1}], '|')", '[1]|{"a":1}')
is("join(5, ',')", nil)
is("pad('ab', 5)", "ab   ")
is("pad('ab', -5)", "   ab")
is("pad('héé', 5)", "héé  ")
is("pad('abcdef', 3)", "abcdef")
is("pad(5, 3)", "5  ")
is("pad('a', 'x')", nil)
is("pad(null, 3)", nil)
is("slice([1, 2, 3, 4], 2, 3)", { 2, 3 })
is("slice([1, 2, 3, 4], 2)", { 2, 3, 4 })
is("slice([1, 2, 3, 4], 1, 1)", { 1 })
is("slice([1, 2, 3, 4], -2)", { 3, 4 })
is("slice([1, 2, 3, 4], 1, -2)", { 1, 2, 3 })
is("slice([1, 2, 3], 5, 9)", {})
is("slice([1, 2, 3], 3, 2)", {})
is("slice([1, 2, 3], null, 2)", { 1, 2 })
is("slice([1, 2, 3], 0, 2)", { 1, 2 })
is("slice('héllo', 2, 3)", "él")
is("slice('abc', 2)", "bc")
is("slice('abc', 0, 2)", "ab")
is("slice('abc', 5)", "")
is("slice(5, 1)", nil)
is("slice(null, 1)", nil)
is("first([1, 2])", 1)
is("last([1, 2])", 2)
is("first([])", nil)
is("last([])", nil)
is("first('a')", nil)
is("last(null)", nil)
is("keys({b: 1, a: 2})", { "a", "b" })
is("values({b: 1, a: 2})", { 2, 1 })
is("entries({b: 1, a: 2})", { { key = "a", value = 2 }, { key = "b", value = 1 } })
is("keys([5, 6])", { 1, 2 })
is("keys({})", {})
is("keys(5)", nil)
is("values(null)", nil)
is("entries('a')", nil)
is("map(rows, 't')", { "A", "B", "C" })
is("pluck(rows, 't')", { "A", "B", "C" })
is("pluck(rows, r => r.v)", { 3, 1, 2 })
is("pluck(rows, 'nope')", {})
is("map(5, x => x)", nil)
is("map(null, x => x)", nil)
is("filter(rows, r => r.k == 'x')", { base.rows[1], base.rows[3] })
is("pluck(filter(rows, 'v'), 't')", { "A", "B", "C" })
is("filter(xs, x => x > 10)", {})
is("find([1, 2, 3], x => x > 1)", 2)
is("find([1, 2, 3], x => x > 5)", nil)
is("find(rows, r => r.t == 'B').v", 1)
is("findi([1, 2, 3], x => x > 1)", 2)
is("findi([1, 2, 3], x => x > 5)", nil)
is("some([1, 2], x => x > 1)", true)
is("some([1, 2], x => x > 2)", false)
is("some([], x => true)", false)
is("every([1, 2], x => x > 0)", true)
is("every([1, 2], x => x > 1)", false)
is("every([], x => false)", true)
is("every(5, x => true)", nil)
is("sort([3, 1, 2])", { 1, 2, 3 })
is("sort(['b', 'a', 'c'])", { "a", "b", "c" })
is("pluck(sort(rows, 'v'), 't')", { "B", "C", "A" })
is("pluck(sort(rows, r => -r.v), 't')", { "A", "C", "B" })
is("pluck(sortdesc(rows, 'v'), 't')", { "A", "C", "B" })
is("sortdesc([1, 3, 2])", { 3, 2, 1 })
is("pluck(sort(rows, 'k'), 't')", { "A", "C", "B" })
is("pluck(sortdesc(rows, 'k'), 't')", { "B", "A", "C" })
is("sort([2, 'a', 1])", { 1, 2, "a" })
is("sort([])", {})
is("sort(5)", nil)
is("sort([2, 1], 'nokey')", { 2, 1 })
is("len(sort([3, 1, 2, nan]))", 4)
is("reverse([1, 2, 3])", { 3, 2, 1 })
is("reverse([])", {})
is("reverse(5)", nil)
is("unique([1, 2, 1, 'a', 'a'])", { 1, 2, "a" })
is("unique([])", {})
is("unique(5)", nil)
is("len(group(rows, 'k').x)", 2)
is("pluck(group(rows, 'k').x, 't')", { "A", "C" })
is("keys(group(rows, 'k'))", { "x", "y" })
is("group([1, 2, 3], x => x % 2)", { ["1"] = { 1, 3 }, ["0"] = { 2 } })
is("group([1, 2, 3], x => x > 1)", { ["true"] = { 2, 3 }, ["false"] = { 1 } })
is("group(5, 'a')", nil)
is("range(3)", { 0, 1, 2 })
is("range(2, 5)", { 2, 3, 4 })
is("range(0, 10, 5)", { 0, 5 })
is("range(5, 0, -2)", { 5, 3, 1 })
is("range(0)", {})
is("range(-3)", {})
is("range(5, 2)", {})
is("range(0, 1, 0)", nil)
is("range('a')", nil)
is("range(null)", nil)
is("range(0, 1, 0.25)", { 0, 0.25, 0.5, 0.75 })
is("len(range(0, 0.3, 0.1))", 3)
is("range(1, 4, 1)", { 1, 2, 3 })
is("len(range(100000))", 100000)
bad("range(100001)", "too large")
bad("range(1e9)", "too large")
bad("range(0, 1e9)", "too large")
bad("range(0, 1, 1e-9)", "too large")
bad("range(0, 1e300)", "too large")
is("range(nan)", nil)
is("concat([1], [2, 3])", { 1, 2, 3 })
is("concat('a', 'b')", "ab")
is("concat([1], 'a')", nil)
is("concat(null, [1])", nil)
is("push(xs, 5)", { 1, 2, 3, 4, 5 })
is("push([], 'a')", { "a" })
is("push([1], null)", { 1 })
is("push(5, 1)", nil)
is("remove([1, 2, 3], 2)", { 1, 3 })
is("remove([1], 5)", { 1 })
is("remove([1, 2], 0)", { 1, 2 })
is("remove([1, 2], 1.5)", { 1, 2 })
is("remove([1, 2], 'a')", { 1, 2 })
is("remove(5, 1)", nil)
is("set({a: 1}, 'b', 2)", { a = 1, b = 2 })
is("set({a: 1}, 'a', null)", {})
is("set({a: 1}, 'a', 5)", { a = 5 })
is("set([1, 2], 3, 9)", { 1, 2, 9 })
is("set([1, 2], 1, 9)", { 9, 2 })
is("set([1, 2], 9, 1)", nil)
is("set([1, 2], 0, 1)", nil)
is("set({}, [1], 1)", nil)
is("set({}, true, 1)", nil)
is("set(5, 'a', 1)", nil)
is("merge({a: 1}, {b: 2, a: 3})", { a = 3, b = 2 })
is("merge({}, {})", {})
is("merge(1, 2)", nil)
is("fmt(12345)", "12.3k")
is("fmt(1234567)", "1.2M")
is("fmt(2500000000)", "2.5B")
is("fmt(1e9)", "1B")
is("fmt(0)", "0")
is("fmt(42)", "42")
is("fmt(9999)", "9999")
is("fmt(10000)", "10k")
is("fmt(1.5)", "1.5")
is("fmt(1.239)", "1.24")
is("fmt(0.001)", "0")
is("fmt(-12345)", "-12.3k")
is("fmt(-7)", "-7")
is("fmt('a')", "a")
is("fmt(null)", "")
is("fmt(true)", "true")
is("fixed(3.14159, 2)", "3.14")
is("fixed(2, 0)", "2")
is("fixed(2)", "2")
is("fixed(2, 3)", "2.000")
is("fixed('a', 1)", nil)
is("fixed(1, nan)", "1")
is("bytes(0)", "0 B")
is("bytes(1023)", "1023 B")
is("bytes(1024)", "1.0 KB")
is("bytes(1536)", "1.5 KB")
is("bytes(5 * 1024 * 1024)", "5.0 MB")
is("bytes(3 * 1024 * 1024 * 1024)", "3.0 GB")
is("bytes(2 * 1024 * 1024 * 1024 * 1024 * 1024)", "2048.0 TB")
is("bytes('a')", nil)
is("bytes(nan)", nil)
is("dur(0)", "0ms")
is("dur(500)", "500ms")
is("dur(1000)", "1s")
is("dur(1500)", "1s")
is("dur(61000)", "1m 1s")
is("dur(60000)", "1m")
is("dur(3600000)", "1h")
is("dur(3660000)", "1h 1m")
is("dur(90000000)", "1d 1h")
is("dur(172800000)", "2d")
is("dur(-2000)", "-2s")
is("dur('a')", nil)
is("dur(nan)", nil)
is("dur(null)", nil)

bone.now = function() return 5000 end
ok(default_now() == 5000, "default now uses bone.now")
bone.now = nil
ok(type(default_now()) == "number", "default now falls back to os.time")
expr.now = function() return 1e12 end
is("ago(1e12 - 5000)", "5s ago")
is("ago(1e12 - 59000)", "59s ago")
is("ago(1e12 - 60000)", "1m ago")
is("ago(1e12 - 120000)", "2m ago")
is("ago(1e12 - 7200000)", "2h ago")
is("ago(1e12 - 172800000)", "2d ago")
is("ago(1e12 + 5000)", "0s ago")
is("ago('a')", nil)
is("ago(null)", nil)

local SEC = 1700000000
is("date(1700000000000, 'YYYY-MM-DD HH:mm:ss')", os.date("%Y-%m-%d %H:%M:%S", SEC))
is("date(1700000000000)", os.date("%Y-%m-%d %H:%M", SEC))
is("date(1700000000000, 'ddd MMM D')", os.date("%a %b ", SEC) .. tonumber(os.date("%d", SEC)))
is("date(1700000000000, 'dddd, MMMM')", os.date("%A, %B", SEC))
is("date(1700000000000, 'YY')", os.date("%y", SEC))
is("date(1700000000000, 'hh:mm A')", os.date("%I:%M %p", SEC))
is("date(1700000000000, '[Today] YYYY')", "Today " .. os.date("%Y", SEC))
is("date(1700000000000, 'M/D H:m:s')", ("%d/%d %d:%d:%d"):format(tonumber(os.date("%m", SEC)), tonumber(os.date("%d", SEC)), tonumber(os.date("%H", SEC)), tonumber(os.date("%M", SEC)), tonumber(os.date("%S", SEC))))
is("date(1700000000000, 'x-y')", "x-y")
is("date(1700000000000, '')", "")
is("date(1700000000000, '[x YYYY')", "[x " .. os.date("%Y", SEC))
is("date('a')", nil)
is("date(null)", nil)
is("date(nan)", nil)
is("date(1e300)", nil)
is("date(1700000000000, 5)", os.date("%Y-%m-%d %H:%M", SEC))
is("ticks(0, 100, 4)", { 0, 50, 100 })
is("ticks(0, 10, 5)", { 0, 2, 4, 6, 8, 10 })
is("ticks(0, 1, 4)", { 0, 0.5, 1 })
is("ticks(3, 3)", { 3 })
is("ticks(10, 0, 5)", { 0, 2, 4, 6, 8, 10 })
is("ticks(0.1, 0.5, 4)", { 0.1, 0.2, 0.3, 0.4, 0.5 })
is("ticks(-100, 100, 4)", { -100, -50, 0, 50, 100 })
is("ticks(0, 1000, 5)", { 0, 200, 400, 600, 800, 1000 })
is("len(ticks(0, 1e12, 1000)) < 2100", true)
is("ticks('a', 1)", nil)
is("ticks(0, null)", nil)
is("ticks(0, inf)", nil, { inf = INF })
is("ticks(nan, 1)", nil)
is("len(ticks(0, 100))", 3)
is("lerp(0, 10, 0.5)", 5)
is("lerp(10, 20, 0)", 10)
is("lerp('a', 1, 1)", nil)
is("scale(5, 0, 10, 0, 100)", 50)
is("scale(5, 0, 10, 100, 0)", 50)
is("scale(15, 0, 10, 0, 100)", 150)
is("scale(5, 0, 0, 7, 9)", 7)
is("scale('x', 0, 1, 0, 1)", nil)
is("scale(1, 0, 1)", nil)
is("if(1, 'a', 'b')", "a")
is("if(0, 'a', 'b')", "b")
is("if(null, 1)", nil)
is("if(true, 1)", 1)
is("if(n > 3, 'big', 'small')", "big")
is("if(o.q.r, o.q.r.s, 'fallback')", "fallback")
is("type(1)", "number")
is("type('a')", "string")
is("type(true)", "boolean")
is("type(null)", "null")
is("type(nul)", "null")
is("type(unknown)", "null")
is("type([1])", "list")
is("type([])", "list")
is("type({a: 1})", "object")
is("type(x => x)", "lambda")
is("match('abc123', '%d+')", "123")
is("match('key=val', '(%w+)=')", "key")
is("match('abc', '%d')", nil)
is("match('abc', '[')", nil)
is("match(5, 'x')", nil)
is("match('abc', 5)", nil)
is("match('abc', string)", nil)
is("match('abc', '(%w)(%w)')", "a")
is("match('x', '.-')", "")

local names = {
  "len", "count", "sum", "avg", "min", "max", "round", "floor", "ceil", "abs", "clamp", "pct", "num", "str", "json",
  "parse", "upper", "lower", "trim", "contains", "starts", "ends", "replace", "split", "join", "pad", "slice",
  "first", "last", "keys", "values", "entries", "map", "filter", "find", "findi", "some", "every", "sort",
  "sortdesc", "reverse", "unique", "group", "pluck", "range", "concat", "push", "remove", "set", "merge", "fmt",
  "fixed", "bytes", "dur", "ago", "date", "if", "lerp", "scale", "ticks", "type", "match",
}

for _, name in ipairs(names) do
  ok(expr.check(name .. "(1)") == nil, "function exists: " .. name, tostring(expr.check(name .. "(1)")))
end

local pool = {
  { "p_nil", nil }, { "p_zero", 0 }, { "p_three", 3 }, { "p_neg", -2.5 }, { "p_big", 1e300 }, { "p_nan", NAN },
  { "p_inf", INF }, { "p_str", "abc" }, { "p_empty", "" }, { "p_utf", "é日" }, { "p_true", true },
  { "p_list", { 3, 1, 2 } }, { "p_obj", { a = 1, b = 2 } }, { "p_none", {} }, { "p_rows", { { a = 2 }, { a = 1 } } },
  { "p_fn", function(x) return x end }, { "p_null", NULL },
}

local pool_vars = {}
for _, e in ipairs(pool) do pool_vars[e[1]] = e[2] end
local pool_scope = expr.scope(pool_vars)

local allowed = { "too large", "too long", "lambda" }

local function acceptable(err)
  if err == nil then return true end
  for _, a in ipairs(allowed) do
    if err:find(a, 1, true) then return true end
  end
  return false
end

local evals = 0
local function fuzz(name, arity, subset)
  local function go(depth, args)
    if depth > arity then
      local src = name .. "(" .. table.concat(args, ", ") .. ")"
      local fn, cerr = expr.compile(src)
      ok(fn ~= nil, "fuzz compile " .. src, tostring(cerr))
      if fn then
        local good, v, err = pcall(fn, pool_scope)
        evals = evals + 1
        if not good or not acceptable(err) then ok(false, "fuzz " .. src, tostring(v) .. " " .. tostring(err)) end
      end
      return
    end
    for _, i in ipairs(subset) do
      args[depth] = pool[i][1]
      go(depth + 1, args)
    end
  end
  go(1, {})
end

local all = {}
for i = 1, #pool do all[i] = i end
local small = { 1, 3, 8, 11, 12, 14, 16, 17 }

local t0 = os.clock()
for _, name in ipairs(names) do
  fuzz(name, 1, all)
  fuzz(name, 2, all)
  fuzz(name, 3, small)
  if name == "scale" then fuzz(name, 5, { 1, 3, 12, 16 }) end
end
ok(os.clock() - t0 < 20, "fuzz is fast enough", tostring(os.clock() - t0))
ok(evals > 10000, "fuzz ran", tostring(evals))

local binops = { "+", "-", "*", "/", "%", "==", "!=", "<", "<=", ">", ">=", "&&", "||", "??", "in" }
for _, op in ipairs(binops) do
  for _, a in ipairs(pool) do
    for _, b in ipairs(pool) do
      local src = a[1] .. " " .. op .. " " .. b[1]
      local good, v, err = pcall(expr.eval, src, pool_scope)
      if not good or err ~= nil and not acceptable(err) then ok(false, "op fuzz " .. src, tostring(v) .. " " .. tostring(err)) end
    end
  end
end
for _, a in ipairs(pool) do
  for _, src in ipairs({ "-" .. a[1], "!" .. a[1], a[1] .. ".x", a[1] .. "[1]", a[1] .. "[p_str]", a[1] .. " ? 1 : 2", "[" .. a[1] .. "]", "{k: " .. a[1] .. "}" }) do
    local good, v, err = pcall(expr.eval, src, pool_scope)
    if not good or err ~= nil and not acceptable(err) then ok(false, "unary fuzz " .. src, tostring(v) .. " " .. tostring(err)) end
  end
end

math.randomseed(7)
local frag = { "1", "a", "(", ")", "[", "]", "{", "}", ",", ":", ".", "+", "-", "*", "/", "%", "?", "=>", "==", "&&", "||", "??", "!", "x", '"s"', "'", "<", ">", " ", "in", "null", "len(", "map(", "\\", "=", "é", "1.5", "true" }
for _ = 1, 5000 do
  local parts = {}
  for j = 1, math.random(1, 12) do parts[j] = frag[math.random(#frag)] end
  local src = table.concat(parts)
  local good, v, err = pcall(expr.eval, src, sc())
  if not good then ok(false, "garbage threw: " .. src, tostring(v)) end
  if good and err and (err:find("attempt", 1, true) or err:find(".lua", 1, true)) then ok(false, "internal error for " .. src, err) end
end

local tv = {
  user = { name = "Ann", tags = { "a", "b" } },
  quoted = { name = "O'Neil" },
  n = 5,
  f = 1.5,
  rows = base.rows,
  flag = true,
  nothing = NULL,
  obj = { a = 1 },
  shell = "a b; c",
}

tpl("{= 1 + 2}", 3, tv)
tpl("{= [1, 2]}", { 1, 2 }, tv)
tpl("{= user.name}", "Ann", tv)
tpl("{= n > 3}", true, tv)
tpl("{= n}", 5, tv)
tpl("{= null}", nil, tv)
tpl("{= user.tags}", { "a", "b" }, tv)
tpl("{= {a: 1}.a}", 1, tv)
tpl("{= {a: 1}}", { a = 1 }, tv)
tpl("{= 'a}b'}", "a}b", tv)
tpl('{= "}" + "x"}', "}x", tv)
tpl("{= '{' + 1}", "{1", tv)
tpl("{=1}", 1, tv)
tpl("Hello {= user.name}!", "Hello Ann!", tv)
tpl("a {user.name} b", "a Ann b", tv)
tpl("{user.name}", "Ann", tv)
tpl("{n}", "5", tv)
tpl("{f}", "1.5", tv)
tpl("{flag}", "true", tv)
tpl("{rows.1.title}", "", tv)
tpl("{rows.1.t}", "A", tv)
tpl("{rows.2.t}", "B", tv)
tpl("{rows.3.t}", "C", tv)
tpl("{rows.4.t}", "", tv)
tpl("{user.tags.2}", "b", tv)
tpl("{user.tags.0}", "", tv)
tpl("{nothing}", "", tv)
tpl("{nothing.x}", "", tv)
tpl("{missing}", "", tv)
tpl("{missing.a.b}", "", tv)
tpl("{user}", '{"name":"Ann","tags":["a","b"]}', tv)
tpl("{user.tags}", '["a","b"]', tv)
tpl("x {= n / 2} y", "x 2.5 y", tv)
tpl("x {= 4 / 2} y", "x 2 y", tv)
tpl("x {= 1e3} y", "x 1000 y", tv)
tpl("tags: {= user.tags}", 'tags: ["a","b"]', tv)
tpl("o={= obj}", 'o={"a":1}', tv)
tpl("v={= missing}", "v=", tv)
tpl("v={= null}", "v=", tv)
tpl("v={= true}", "v=true", tv)
tpl("{= 1}{= 2}", "12", tv)
tpl("{= 1} and {= 2}", "1 and 2", tv)
tpl("{= 1} and {n} and {user.name}", "1 and 5 and Ann", tv)
tpl("x {= {a: 1}.a} y", "x 1 y", tv)
tpl("x {= '}'} y", "x } y", tv)
tpl("p {= 'a}b'} q", "p a}b q", tv)
tpl("p {= [1, {a: 2}][2].a} q", "p 2 q", tv)
tpl("{= map([1, 2], x => x * n)} items", "[5,10] items", tv)
tpl("line1\n{= n}\nline3", "line1\n5\nline3", tv)
tpl("\n{= n}", "\n5", tv)
tpl("{= n}\n", "5\n", tv)
tpl("é {= 'ü'} 日本", "é ü 日本", tv)
tpl("plain", "plain", tv)
tpl("", "", tv)

tpl("\\{n}", "{n}", tv)
tpl("a\\{= 1}", "a{= 1}", tv)
tpl("\\{\\{", "{{", tv)
tpl("a\\b", "a\\b", tv)
tpl("a\\", "a\\", tv)
tpl("\\{ {n}", "{ 5", tv)
tpl("{n} \\{n}", "5 {n}", tv)
tpl("\\}", "\\}", tv)

local literal = {
  '{"a": 1}', 'function() { return 1 }', "body { color: red; }", "{ }", "{}", "{a b}", "{unclosed", "a { b", "}}{{",
  '[{"x": 1}, {"y": 2}]', "{= unclosed", "a {= b", "{.a}", "{a.}", "{a..b}", "{-a}", "{1}", "{ n }", "{n }", "{'a'}",
  "if (x) { y(); }", ".a { b: c } .d { e: f }", "{", "{{", "{=", "a{", "{a:b}", "{a,b}",
  '{"k":{"j":[1,2]}}',
}
for _, s in ipairs(literal) do tpl(s, s, tv) end
tpl("{{n}}x", "{5}x", tv)

local v, err = expr.template("a {= 1 +} b", sc(tv))
ok(v == "a  b" and err ~= nil, "template invalid expr inside string", show(v) .. " " .. tostring(err))
v, err = expr.template("{= 1 +}", sc(tv))
ok(v == nil and err ~= nil, "template invalid whole expr", show(v) .. " " .. tostring(err))
v, err = expr.template("{= nope(1)}", sc(tv))
ok(v == nil and err and err:find("unknown function", 1, true), "template unknown function")
v, err = expr.template("x {= nope(1)} y", sc(tv))
ok(v == "x  y" and err and err:find("unknown function", 1, true), "template unknown function in string")
v, err = expr.template("{= range(1e9)}", sc(tv))
ok(v == nil and err and err:find("too large", 1, true), "template bound")
v, err = expr.template("{= x => x}", sc(tv))
ok(v == nil and err, "template lambda is an error")

local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
local qo = { quote = quote }
tpl("echo {= user.name} {n} {missing}", "echo 'Ann' '5' ''", tv, qo)
tpl("echo {quoted.name}", "echo 'O'\\''Neil'", tv, qo)
tpl("echo {= quoted.name}", "echo 'O'\\''Neil'", tv, qo)
tpl("echo {shell}", "echo 'a b; c'", tv, qo)
tpl("echo {= shell + '!'} {= n + 1}", "echo 'a b; c!' '6'", tv, qo)
tpl("echo {= obj}", "echo '{\"a\":1}'", tv, qo)
tpl("echo plain \\{x} {\"j\": 1}", 'echo plain {x} {"j": 1}', tv, qo)
tpl("{= n}", 5, tv, qo)
tpl("x", "x", tv, qo)
tpl("echo {nothing}", "echo ''", tv, qo)
local seen = {}
expr.template("{= 1} {n} {user.name}", sc(tv), { quote = function(s) seen[#seen + 1] = s return s end })
ok(same(seen, { "1", "5", "Ann" }), "quote called once per interpolation", show(seen))
v, err = expr.template("a {n} b", sc(tv), { quote = function() error("boom") end })
ok(v == nil and err ~= nil, "throwing quote returns an error", show(v) .. " " .. tostring(err))

ok(expr.template(5, sc()) == 5, "template number passthrough")
ok(expr.template(nil, sc()) == nil, "template nil passthrough")
ok(expr.template(true, sc()) == true, "template bool passthrough")
local t = {}
ok(expr.template(t, sc()) == t, "template table passthrough")
ok(expr.template("{x} {= 1}", nil) == " 1", "template without scope")
ok(expr.eval("1 + 1") == 2, "eval without scope")
ok(expr.eval("a", {}) == nil, "eval with a scope lacking get")

ok(expr.has_template("{= x}") == true, "has_template =")
ok(expr.has_template("{a.b}") == true, "has_template path")
ok(expr.has_template("a {x} b") == true, "has_template inline")
ok(expr.has_template("\\{") == true, "has_template escape")
ok(expr.has_template("plain") == false, "has_template plain")
ok(expr.has_template('{"a": 1}') == false, "has_template json")
ok(expr.has_template("{ x }") == false, "has_template spaced")
ok(expr.has_template("") == false, "has_template empty")
ok(expr.has_template(5) == false, "has_template number")
ok(expr.has_template(nil) == false, "has_template nil")

ok(expr.truthy(nil) == false, "truthy nil")
ok(expr.truthy(false) == false, "truthy false")
ok(expr.truthy(0) == false, "truthy 0")
ok(expr.truthy("") == false, "truthy empty")
ok(expr.truthy(NAN) == false, "truthy nan")
ok(expr.truthy(NULL) == false, "truthy null")
ok(expr.truthy({}) == true, "truthy empty list")
ok(expr.truthy("a") == true, "truthy string")
ok(expr.truthy("0") == true, "truthy '0'")
ok(expr.truthy(1) == true, "truthy 1")
ok(expr.truthy(-1) == true, "truthy -1")
ok(expr.truthy(true) == true, "truthy true")

local f1 = expr.compile("1 + 1")
ok(type(f1) == "function" and f1 == expr.compile("1 + 1"), "compile is cached by source")
local fx = expr.compile("x * 2")
local r1, r2 = fx(expr.scope({ x = 2 })), fx(expr.scope({ x = 5 }))
ok(r1 == 4 and r2 == 10, "compiled fn reuses across scopes")
local r3, e3 = fx(expr.scope({ x = "a" }))
ok(r3 == nil and e3 == nil, "wrong types give nil, not an error")
local fbad, ebad = expr.compile("1 +")
ok(fbad == nil and ebad ~= nil, "compile reports syntax errors")
local fbad2, ebad2 = expr.compile("1 +")
ok(fbad2 == nil and ebad2 == ebad, "failures are cached too")
ok(select(2, expr.compile(nil)) ~= nil, "compile nil")
ok(expr.compile("x" .. string.rep(" ", 30000)) == nil, "compile rejects huge source")
for i = 1, 5000 do
  local f = expr.compile("x + " .. i)
  if f(expr.scope({ x = 1 })) ~= 1 + i then
    ok(false, "cache churn " .. i)
    break
  end
end
is("x + 1", 2, { x = 1 })

local started = os.clock()
bad("len(map(range(100000), x => len(range(100000))))", "too long")
ok(os.clock() - started < 3, "nested loops are cut off quickly", tostring(os.clock() - started))
is("len(map(range(100000), x => x * 2))", 100000)
bad("sum(map(range(100000), x => sum(range(100))))", "too long")
local bigs = string.rep("a", 600000)
bad("s + s", "too long", { s = bigs })
bad("pad('a', 2000000)", "too long")
bad("join(l, s)", "too long", { l = (function() local l = {} for i = 1, 10 do l[i] = string.rep("b", 200000) end return l end)(), s = "" })
bad("replace(s, 'a', 'bbbb')", "too long", { s = bigs })
bad("len(split(s, ''))", "too large", { s = string.rep("a", 100001) })
bad("len(split(s, ','))", "too large", { s = string.rep(",", 100001) })
bad("len(concat(l, l))", "too large", { l = (function() local l = {} for i = 1, 60000 do l[i] = i end return l end)() })
is("len(push(l, 1))", 99999, { l = (function() local l = {} for i = 1, 99998 do l[i] = i end return l end)() })

local orig = { 1, 2, 3 }
local origobj = { a = 1 }
expr.eval("push(l, 4)", sc({ l = orig }))
expr.eval("remove(l, 1)", sc({ l = orig }))
expr.eval("set(l, 1, 9)", sc({ l = orig }))
expr.eval("sort(l)", sc({ l = orig }))
expr.eval("reverse(l)", sc({ l = orig }))
expr.eval("merge(o, {b: 1})", sc({ o = origobj }))
expr.eval("set(o, 'z', 1)", sc({ o = origobj }))
ok(same(orig, { 1, 2, 3 }) and same(origobj, { a = 1 }), "builtins never mutate their inputs")

is("nul", nil)
is("nul == null", true)
is("str(nul)", "")
is("len(xs)", 4)
is("first(l)", nil, { l = { NULL } })
is("l[1]", nil, { l = { NULL } })
is("l[1] ?? 'd'", "d", { l = { NULL } })
is("sum(l)", 0, { l = { NULL, NULL } })
is("o.k ?? 'd'", "d")
is("json(nul)", "null")
is("nul ? 1 : 2", 2)
is("nul || 'x'", "x")
is("nul && 'x'", nil)
is("!nul", true)
is("nul + 'a'", "a")
is("contains(nul, 1)", nil)

local compiled = expr.compile("a * 2 + b")
local pscope = expr.scope({ a = 3, b = 4 })
local t1 = os.clock()
local acc = 0
for _ = 1, 100000 do acc = acc + compiled(pscope) end
local e1 = os.clock() - t1
ok(acc == 1000000, "perf result", tostring(acc))
ok(e1 < 0.5, "100k compiled evals well under a second", tostring(e1))
t1 = os.clock()
for _ = 1, 100000 do acc = acc + expr.eval("a * 2 + b", pscope) end
ok(os.clock() - t1 < 0.8, "100k cached evals under a second", tostring(os.clock() - t1))
local tplscope = expr.scope({ n = 3, user = { name = "A" } })
t1 = os.clock()
for _ = 1, 50000 do expr.template("hi {user.name} {= n + 1}", tplscope) end
ok(os.clock() - t1 < 0.8, "50k templates under a second", tostring(os.clock() - t1))
local hof = expr.compile("sum(map(filter(xs, x => x > 1), x => x * 2))")
t1 = os.clock()
for _ = 1, 20000 do hof(sc()) end
ok(os.clock() - t1 < 0.8, "20k higher-order evals under a second", tostring(os.clock() - t1))

print(("%d checks, %d failed"):format(total, fails))
if fails > 0 then os.exit(1) end
print("all passed")
