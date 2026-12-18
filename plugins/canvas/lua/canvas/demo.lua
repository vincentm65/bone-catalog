local D = {}

local function series(n, f)
  local out = {}
  for i = 1, n do out[i] = f(i) end
  return out
end

local function round(x, n)
  local m = 10 ^ (n or 0)
  return math.floor(x * m + 0.5) / m
end

local function wave(i, a, b, c)
  return round(a + b * math.sin(i / c), 1)
end

local function grid(rows, cols)
  local out = {}
  for r = 1, rows do
    out[r] = series(cols, function(c) return (r * 3 + c * 5) % 7 end)
  end
  return out
end

D.gallery = {
  id = 'gallery',
  title = 'Gallery',
  state = {
    flag = true,
    check = false,
    pick = 'beta',
    picks = {'alpha', 'gamma'},
    vol = 40,
    qty = 3,
    day = '2026-12-16',
    name = 'Ada',
    tab = 'Charts',
    sel = '',
    cpu = series(20, function(i) return wave(i, 50, 30, 2.5) end),
    mem = series(20, function(i) return wave(i, 40, 15, 3.1) end),
    log = {'boot ok', 'listening on :8080', 'GET /health 200', 'GET /api/items 200', 'POST /api/items 201', 'warn: slow query 812ms'},
  },
  view = {
    {heading = 'Canvas gallery'},
    {text = 'Explore charts, data, controls and layouts.', tone = 'dim'},
    {
      tabs = {
        {label = 'Charts', blocks = {
          {gap = 2, min_item_width = 26, row = {
            {chart = 'bar', title = 'Bar', labels = {'Mon', 'Tue', 'Wed', 'Thu', 'Fri'}, series = {{name = 'Sales', values = {12, 19, 7, 15, 22}}}, height = 9},
            {chart = 'column', title = 'Column stacked', stacked = true, labels = {'Q1', 'Q2', 'Q3', 'Q4'}, series = {{name = 'A', values = {4, 6, 3, 8}}, {name = 'B', values = {3, 2, 5, 4}}}, height = 9},
          }},
          {gap = 2, min_item_width = 26, row = {
            {chart = 'line', title = 'Line', series = {{name = 'CPU', values = '{= cpu}'}, {name = 'Mem', values = '{= mem}'}}, height = 9},
            {chart = 'area', title = 'Area with negatives', labels = {'a', 'b', 'c', 'd', 'e'}, series = {{name = 'Delta', values = {3, -2, 4, -5, 2}}}, height = 9},
          }},
          {gap = 2, min_item_width = 26, row = {
            {chart = 'pie', title = 'Pie', items = {{label = 'Rust', value = 45}, {label = 'Lua', value = 30}, {label = 'Shell', value = 15}, {label = 'Other', value = 10}}, height = 9},
            {chart = 'scatter', title = 'Scatter', series = {{name = 'Pts', values = {{1, 2}, {2, 4}, {3, 3}, {4, 7}, {5, 6}, {6, 9}}}}, height = 9},
          }},
          {row = {{text = 'spark '}, {sparkline = '{= cpu}', width = 20}, {text = '  gauge '}, {gauge = 72, label = 'Disk', width = 14, height = 4}}},
        }},
        {label = 'Data', blocks = {
          {stats = {
            {label = 'Revenue', value = 12840, prefix = '$', delta = 12.5, good = 'up', trend = {3, 4, 4, 6, 5, 8, 9}},
            {label = 'Errors', value = 23, delta = -8, good = 'down', trend = {9, 8, 8, 6, 5, 5, 3}},
            {label = 'Latency', value = 182, unit = ' ms', delta = 4, good = 'down', trend = {5, 5, 6, 6, 7, 7, 8}},
          }},
          {table = {
            {'api', 'ok', 182, 'Rust'}, {'web', 'ok', 96, 'Lua'}, {'worker', 'down', 0, 'Rust'}, {'cron', 'ok', 12, 'Shell'}, {'cache', 'warn', 340, 'C'},
          }, columns = {'service', 'status', {label = 'ms', align = 'right'}, 'lang'}, page = 4, select = true},
          {use = 'row', gap = 4, children = {
            {kv = {{label = 'Host', value = 'bone-dev'}, {label = 'Region', value = 'eu-west'}, {label = 'Uptime', value = '14d 3h'}}, grow = 1},
            {heatmap = grid(4, 7)},
          }},
          {timeline = {
            {time = '09:00', title = 'Deploy started', text = 'rolling update', tone = 'accent'},
            {time = '09:04', title = 'Health check failed', text = 'worker unreachable', tone = 'error'},
            {time = '09:10', title = 'Rollback complete', tone = 'success'},
          }},
        }},
        {label = 'Inputs', blocks = {
          {row = {{input = 'name', placeholder = 'Your name', width = 24}, {text = 'Hello, {name}!', tone = 'accent'}}, gap = 2},
          {use = 'toggle', bind = 'flag', label = 'Notifications'},
          {use = 'checkbox', bind = 'check', label = 'I agree'},
          {use = 'choice', bind = 'pick', options = {'alpha', 'beta', 'gamma'}},
          {use = 'choice', bind = 'picks', options = {'alpha', 'beta', 'gamma'}, multiple = true},
          {row = {{text = 'Volume'}, {use = 'slider', bind = 'vol', min = 0, max = 100, step = 5}}, gap = 1},
          {row = {{text = 'Qty'}, {use = 'number', bind = 'qty', min = 0, max = 10}}, gap = 1},
          {use = 'date', bind = 'day'},
          {row = {{button = 'Default'}, {button = 'Primary', primary = true}, {button = 'Danger', tone = 'error'}, {button = 'Disabled', disabled = true}}, gap = 1},
        }},
        {label = 'Display', blocks = {
          {row = {{badge = 'new'}, {badge = 'ok', tone = 'success'}, {badge = 'warn', tone = 'warning'}, {badge = 'fail', tone = 'error'}, {kbd = 'Ctrl+S'}, {link = 'docs', href = 'https://example.com'}}, gap = 1},
          {tags = {'lua', 'tui', {text = 'gui', tone = 'accent'}, {text = 'beta', tone = 'warning'}}},
          {alert = 'Disk is almost full', tone = 'warning'},
          {alert = 'Deploy succeeded', tone = 'success'},
          {alert = 'Build failed', tone = 'error'},
          {progress = 62, label = 'Upload'},
          {progress = 100, label = 'Done', tone = 'success'},
          {steps = {'Plan', 'Build', 'Ship'}, current = 2},
          {row = {{spinner = 'Working'}, {empty = 'Nothing here yet'}}, gap = 4},
          {card = 'Card', children = {{text = 'Bordered column with a title.'}, {list = {'one', 'two', 'three'}}}},
          {list = {'first', 'second', 'third'}, ordered = true},
          {code = 'local x = 1\nprint(x)', lang = 'lua'},
          {markdown = '**bold** and `code` and a [link](https://example.com)'},
        }},
        {label = 'Trees', blocks = {
          {tree = {
            {label = 'src', items = {{label = 'main.rs'}, {label = 'lib', items = {{label = 'a.rs'}, {label = 'b.rs'}}}}},
            {label = 'README.md'},
          }},
          {log = '{= log}', height = 6},
          {flow = true, nodes = {{id = 'a', label = 'Start'}, {id = 'b', label = 'Check'}, {id = 'c', label = 'Build'}, {id = 'd', label = 'Fail', tone = 'error'}, {id = 'e', label = 'Ship', tone = 'success'}},
            edges = {{from = 'a', to = 'b'}, {from = 'b', to = 'c', label = 'ok'}, {from = 'b', to = 'd', label = 'bad'}, {from = 'c', to = 'e'}}},
        }},
      },
      key = 'tab',
    },
  },
}

D.dashboard = {
  id = 'dashboard',
  title = 'Dashboard',
  state = {
    seed = 42,
    cpu = series(24, function(i) return wave(i, 50, 25, 2) end),
    mem = series(24, function(i) return wave(i, 60, 10, 4) end),
    req = series(12, function(i) return round(80 + 40 * math.sin(i / 1.7), 0) end),
    ticks = 0,
  },
  computed = {
    cur = 'last(cpu)',
    total = 'sum(req)',
  },
  sources = {
    tick = {
      every = 800,
      ['do'] = {
        {set = {seed = '{= (seed * 75 + 74) % 65537}'}},
        {set = {cpu = '{= concat(slice(cpu, 2, 99), [clamp(last(cpu) + (seed % 21 - 10) * 1.6, 5, 95)])}'}},
        {set = {seed = '{= (seed * 75 + 74) % 65537}'}},
        {set = {mem = '{= concat(slice(mem, 2, 99), [clamp(last(mem) + (seed % 11 - 5) * 0.8, 20, 90)])}'}},
        {set = {seed = '{= (seed * 75 + 74) % 65537}'}},
        {set = {req = '{= concat(slice(req, 2, 99), [60 + seed % 90])}'}},
        {add = {ticks = 1}},
      },
    },
  },
  view = {
    {row = {{heading = 'Live dashboard'}, {space = true}, {spinner = 'tick {ticks}'}}},
    {stats = {
      {label = 'CPU', value = '{= round(cur, 1)}', unit = '%', trend = '{= cpu}', delta = '{= round(last(cpu) - cpu[len(cpu) - 1], 1)}', good = 'down'},
      {label = 'Memory', value = '{= round(last(mem), 1)}', unit = '%', trend = '{= mem}', good = 'down'},
      {label = 'Requests', value = '{= total}', trend = '{= req}', good = 'up'},
    }},
    {row = {
      {chart = 'line', title = 'CPU and memory', series = {{name = 'CPU', values = '{= cpu}'}, {name = 'Mem', values = '{= mem}'}}, height = 10, min = 0, max = 100, unit = '%', width = '{= canvas.width < 42 ? canvas.width : canvas.width - 18}'},
      {['if'] = 'canvas.width >= 42', gauge = '{= round(cur)}', label = 'CPU now', width = 16, height = 6, tone = "{= cur > 80 ? 'error' : cur > 60 ? 'warning' : 'success'}"},
    }, gap = 2},
    {chart = 'column', title = 'Requests per tick', series = {{name = 'req', values = '{= req}'}}, height = 8},
    {progress = '{= cur}', label = 'CPU', tone = "{= cur > 80 ? 'error' : 'accent'}"},
  },
}

local add_item = {
  {['if'] = "trim(draft) != ''", ['then'] = {
    {push = {items = '{= {text: draft, done: false}}'}},
    {set = {draft = ''}},
  }},
}

D.todo = {
  id = 'todo',
  title = 'Todo',
  state = {
    draft = '',
    mode = 'All',
    items = {
      {text = 'Read the design doc', done = true},
      {text = 'Write the stdlib', done = true},
      {text = 'Ship the demos', done = false},
    },
  },
  computed = {
    open = 'count(items, x => !x.done)',
    finished = 'count(items, x => x.done)',
    indexed = 'map(range(1, len(items) + 1), i => merge(items[i], {idx: i}))',
    shown = "mode == 'All' ? indexed : filter(indexed, x => mode == 'Done' ? x.done : !x.done)",
  },
  view = {
    {heading = 'Todo'},
    {row = {
      {input = 'draft', placeholder = 'What needs doing?', grow = 1, on_submit = add_item},
      {button = 'Add', primary = true, on_click = add_item},
    }, gap = 1},
    {use = 'tabs', bind = 'mode', tabs = {{label = 'All'}, {label = 'Open'}, {label = 'Done'}}},
    {each = 'shown', as = 'it', empty = {empty = 'Nothing to show'}, ['do'] = {
      row = {
        {text = "{= it.done ? '☑' : '☐'}", on_click = {set = {['items.{= it.idx}.done'] = '{= !it.done}'}}},
        {text = '{it.text}', grow = 1, strike = '{= it.done}', tone = "{= it.done ? 'dim' : 'normal'}"},
        {text = '✕', tone = 'error', on_click = {remove = {items = '{= it.idx}'}}},
      },
      gap = 1,
    }},
    {divider = true},
    {row = {{badge = '{open} open', tone = 'accent'}, {badge = '{finished} done', tone = 'success'}, {progress = '{= pct(finished, len(items))}', width = 20}}, gap = 1},
  },
}

local ls_rows = "map(filter(out, l => len(l) > 0 && !starts(l, 'total')), l => [match(l, '^(%S+)'), num(match(l, '^%S+%s+%S+%s+%S+%s+%S+%s+(%d+)')), match(l, '^%S+%s+%S+%s+%S+%s+%S+%s+%d+%s+%S+%s+(.+)$')])"

local run_ls = {
  {['if'] = "trim(q) == ''", ['then'] = {set = {out = {}}}, ['else'] = {run = 'ls -la --time-style=+%Y-%m-%d {q}', into = 'out', as = 'lines', busy = 'ls', catch = {set = {out = {}}}}},
}

D.search = {
  id = 'search',
  title = 'Search',
  state = {
    q = '/tmp',
    out = {
      'total 8',
      'drwxr-xr-x  2 user user 4096 2026-12-16 .',
      'drwxr-xr-x 18 user user 4096 2026-12-16 ..',
      '-rw-r--r--  1 user user  120 2026-12-15 notes.txt',
      '-rwxr-xr-x  1 user user 8200 2026-12-14 run me.sh',
    },
  },
  computed = {rows = ls_rows},
  watch = {q = {debounce = 300, ['do'] = run_ls}},
  on = {load = run_ls},
  view = {
    {heading = 'Directory search'},
    {text = 'Type a path; ls -la runs after you stop typing.', tone = 'dim'},
    {input = 'q', placeholder = 'path', width = 40},
    {table = '{= rows}', columns = {'perms', {label = 'size', align = 'right'}, 'name'}, page = 8},
    {text = '{= len(rows)} entries', tone = 'dim'},
    {empty = 'No entries', ['if'] = 'len(rows) == 0'},
  },
}

local sixty = {}
for k = 0, 59 do
  local a = k * math.pi / 30
  sixty[k + 1] = {round(math.sin(a), 4), round(math.cos(a), 4)}
end

local CX, CY, RX, RY = 20.5, 9.5, 19, 9.5

local function ring(scale)
  local pts = {}
  for k = 0, 59 do
    pts[#pts + 1] = {round(CX + RX * scale * sixty[k + 1][1], 2), round(CY - RY * scale * sixty[k + 1][2], 2)}
  end
  return pts
end

local clock_shapes = {{poly = ring(1), color = 'dim', closed = true}}
for k = 0, 11 do
  local d = sixty[k * 5 + 1]
  clock_shapes[#clock_shapes + 1] = {
    line = true,
    x1 = round(CX + RX * 0.88 * d[1], 2), y1 = round(CY - RY * 0.88 * d[2], 2),
    x2 = round(CX + RX * 0.97 * d[1], 2), y2 = round(CY - RY * 0.97 * d[2], 2),
    color = 'accent',
  }
end

local function hand(index, length, color)
  return {
    line = true, x1 = CX, y1 = CY,
    x2 = '{= ' .. CX .. ' + ' .. RX * length .. ' * dir[' .. index .. '][1]}',
    y2 = '{= ' .. CY .. ' - ' .. RY * length .. ' * dir[' .. index .. '][2]}',
    color = color,
  }
end

clock_shapes[#clock_shapes + 1] = hand('(hh % 12) * 5 + floor(mm / 12) + 1', 0.5, 'normal')
clock_shapes[#clock_shapes + 1] = hand('mm + 1', 0.8, 'accent')
clock_shapes[#clock_shapes + 1] = hand('ss + 1', 0.92, 'error')
clock_shapes[#clock_shapes + 1] = {circle = true, x = CX, y = CY, r = 0.6, fill = 'normal'}

D.clock = {
  id = 'clock',
  title = 'Clock',
  state = {t = os.time() * 1000, dir = sixty},
  computed = {
    hh = "num(date(t, 'HH'))",
    mm = "num(date(t, 'mm'))",
    ss = "num(date(t, 'ss'))",
  },
  sources = {tick = {every = 1000, ['do'] = {set = {t = '{= now}'}}}},
  view = {
    {col = {
      {draw = clock_shapes, width = 41, height = 19},
      {text = "{= date(t, 'HH:mm:ss')}", size = 'title', bold = true, text_align = 'center', width = 41},
      {text = "{= date(t, 'YYYY-MM-DD')}", tone = 'dim', text_align = 'center', width = 41},
    }, align = 'center'},
  },
}

D.form = {
  id = 'form',
  title = 'Form',
  state = {name = '', email = '', role = 'Developer', news = true, seats = 2, start = '2026-12-20', level = 60, sent = false},
  view = {
    {heading = 'Sign up'},
    {row = {{text = 'Name', width = 8}, {input = 'name', placeholder = 'Your name', required = true, width = 30}}, gap = 1},
    {row = {{text = 'Email', width = 8}, {input = 'email', placeholder = 'you@example.com', required = true, format = 'email', width = 30}}, gap = 1},
    {row = {{text = 'Role', width = 8}, {use = 'choice', bind = 'role', options = {'Developer', 'Designer', 'Manager'}}}, gap = 1},
    {row = {{text = 'Seats', width = 8}, {use = 'number', bind = 'seats', min = 1, max = 20}}, gap = 1},
    {row = {{text = 'Level', width = 8}, {use = 'slider', bind = 'level', min = 0, max = 100, step = 5}}, gap = 1},
    {row = {{text = 'Start', width = 8}, {use = 'date', bind = 'start'}}, gap = 1},
    {use = 'toggle', bind = 'news', label = 'Send me product news'},
    {row = {
      {button = 'Submit', primary = true, on_click = {
        {validate = true},
        {set = {sent = true}},
        {send = 'Signed up {name} <{email}> as {role}', state = true},
        {flash = 'Submitted', tone = 'success'},
      }},
      {button = 'Reset', on_click = {set = {name = '', email = '', sent = false}}},
    }, gap = 1},
    {alert = 'Thanks {name}, we will write to {email}.', tone = 'success', ['if'] = 'sent'},
  },
}

D.composer = {
  id = 'composer',
  title = 'Composer',
  state = {people = {{name = 'Ada', role = 'engineer'}, {name = 'Bo', role = 'designer'}, {name = 'Cy', role = 'manager'}}, next = 4, compact = false},
  components = {
    Avatar = {
      props = {name = '?', tone = 'accent'},
      main = 'name',
      view = {row = {
        {badge = "{= upper(slice(name, 1, 1))}", tone = '{tone}'},
        {text = '{name}'},
      }, gap = 1},
    },
    Panel = {
      props = {title = 'Panel'},
      main = 'title',
      view = {col = {{text = '{title}', bold = true, tone = 'accent'}, {slot = true}}, border = 'round', padding = {0, 1}},
    },
    Person = {
      props = {name = '', role = '', compact = false},
      view = {row = {
        {Avatar = '{name}'},
        {text = '{role}', tone = 'dim', ['if'] = '!compact'},
      }, gap = 2},
    },
  },
  view = {
    {heading = 'Custom components'},
    {row = {
      {button = 'Add person', primary = true, on_click = {{push = {people = "{= {name: 'P' + next, role: 'new'}}"}}, {add = {next = 1}}}},
      {use = 'toggle', bind = 'compact', label = 'Compact'},
    }, gap = 2},
    {Panel = 'Team ({= len(people)})', children = {
      {each = 'people', as = 'p', empty = {empty = 'Nobody yet'}, ['do'] = {use = 'Person', name = '{p.name}', role = '{p.role}', compact = '{= compact}'}},
    }},
    {Panel = 'Nested', children = {
      {text = 'Panels take a slot and can hold other components.'},
      {Panel = 'Inner', children = {{Avatar = 'Zed', tone = 'success'}}},
    }},
  },
}

local heat = {}
local day = os.time() - 7 * 26 * 86400
for i = 1, 7 * 26 do
  local v = (i * 37 + (i % 7) * 11) % 13
  if i % 7 == 6 or i % 7 == 0 then v = math.floor(v / 4) end
  heat[os.date('%Y-%m-%d', day + i * 86400)] = v
end

local people = {}
for i, n in ipairs({'Ada', 'Bo', 'Cy', 'Di', 'Ed', 'Flo', 'Gus', 'Hal'}) do
  people[i] = {n, (i * 7) % 12 + 1, (i * 53) % 900 + 100, i % 4 == 0 and {text = 'away', tone = 'warning'} or 'here'}
end

D.v1 = {
  id = 'v1',
  title = 'Classic blocks',
  state = {
    tab = 1, name = '', email = '', notify = true, size = 'M', tags = {'fast'}, budget = 40, count = 0,
    seats = 2, ship = '2026-12-31', picked = false, load = 1.4, mem = 63.5, bars = {10, 40, 25, 60, 45, 80},
  },
  view = {
    {type = 'heading', text = 'Classic blocks'},
    {
      type = 'tabs', key = 'tab',
      tabs = {
        {label = 'Overview', blocks = {
          {type = 'stats', items = {
            {label = 'Revenue', value = 48210, prefix = '$', delta = '12%', trend = {31, 33, 32, 38, 41, 40, 45, 48}},
            {label = 'Orders', value = 1284, delta = -3.5, trend = {14, 13, 15, 12, 13, 12, 12.8}},
            {label = 'Refunds', value = 37, delta = -8, good = 'down'},
            {label = 'Uptime', value = '99.98%', tone = 'success'},
          }},
          {type = 'chart', chart = 'column', title = 'Orders per day (stacked)', height = 6, stacked = true,
            labels = {'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'},
            series = {{name = 'this week', values = {120, 180, 150, 210, 260, 190, 174}}, {name = 'last week', values = {110, 150, 160, 170, 220, 200, 150}}}},
          {type = 'chart', chart = 'line', title = 'Latency (ms)', height = 6, unit = 'ms',
            labels = {'00:00', '04:00', '08:00', '12:00', '16:00', '20:00', '24:00'},
            series = {{name = 'p95', values = {180, 160, 210, 340, 290, 230, 190}}}},
          {type = 'chart', chart = 'area', title = 'Traffic', height = 6, stacked = true,
            labels = {'W1', 'W2', 'W3', 'W4', 'W5', 'W6'},
            series = {{name = 'search', values = {40, 44, 52, 50, 61, 66}}, {name = 'direct', values = {20, 22, 21, 27, 25, 30}}}},
          {type = 'chart', chart = 'bar', title = 'Profit by team', unit = 'k', items = {{label = 'Sales', value = 42}, {label = 'Support', value = -12}, {label = 'R&D', value = -30}, {label = 'Ops', value = 18}}},
          {type = 'chart', chart = 'spark', series = {{name = 'cpu', values = {3, 5, 4, 8, 12, 9, 7, 11, 15, 13, 9, 6, 8, 10}}, {name = 'disk', values = {40, 41, 41, 42, 44, 45, 45, 47, 48, 48, 49, 50, 52, 53}}}},
        }},
        {label = 'Live', blocks = {
          {type = 'text', text = 'Bound values: load {load}, memory {mem}.', tone = 'dim'},
          {type = 'stats', items = {{label = 'Load', bind = 'load'}, {label = 'Memory used', bind = 'mem', unit = '%'}}},
          {type = 'progress', label = 'Memory', bind = 'mem', max = 100},
          {type = 'progress', label = 'Load (of 4)', bind = 'load', max = 4, tone = 'warning'},
          {type = 'chart', chart = 'column', title = 'Random', bind = 'bars', height = 5, labels = {'a', 'b', 'c', 'd', 'e', 'f'}, max = 100},
        }},
        {label = 'Breakdown', blocks = {
          {type = 'row', blocks = {
            {type = 'chart', chart = 'pie', title = 'Spend', items = {{label = 'Rent', value = 1450}, {label = 'Food', value = 620}, {label = 'Travel', value = 310}, {label = 'Other', value = 240}}},
            {type = 'chart', chart = 'bar', title = 'Top files', unit = ' loc', items = {{label = 'app.lua', value = 412}, {label = 'nodes.lua', value = 655}, {label = 'lines.lua', value = 844}}},
          }},
          {type = 'table', columns = {'Service', 'Status', 'Latency', 'Errors'}, rows = {
            {'api', {text = 'healthy', tone = 'success'}, 182, 0},
            {'worker', {text = 'degraded', tone = 'warning'}, 940, {value = 12, tone = 'error'}},
            {'billing', {text = 'healthy', tone = 'success'}, 210, 1},
          }},
          {type = 'list', items = {'Worker latency is up since 14:00', {text = '12 failed jobs', tone = 'error'}}},
          {type = 'table', columns = {'Name', 'Team', 'Score', 'Status'}, rows = people, page = 5, select = 'picked'},
          {type = 'text', text = 'Picked: {picked}', when = 'picked', tone = 'accent'},
        }},
        {label = 'More', blocks = {
          {type = 'row', blocks = {
            {type = 'gauge', label = 'Disk', value = 72, unit = '%', tone = 'warning'},
            {type = 'kv', items = {{label = 'Host', value = 'web-01'}, {label = 'Region', value = 'us-west'}, {label = 'Uptime', value = '41 days', tone = 'success'}}},
          }},
          {type = 'tags', items = {'lua', 'plugin', {text = 'stable', tone = 'success'}, {text = 'breaking', tone = 'error'}}},
          {type = 'timeline', items = {
            {time = '09:12', title = 'Deploy started', text = 'v2.4.0 to production'},
            {time = '09:20', title = 'Health check failed', text = 'worker-3 timed out', tone = 'error'},
            {time = '10:02', title = 'Fixed and redeployed', tone = 'success'},
          }},
          {type = 'heatmap', values = heat, weeks = 26},
          {type = 'heatmap', rows = {'Mon', 'Tue', 'Wed'}, columns = {'6h', '12h', '18h', '24h'}, values = {{1, 4, 9, 2}, {0, 6, 12, 3}, {2, 3, 7, 8}}},
          {type = 'markdown', text = '**Markdown** with `code` and a list:\n\n- one\n- two'},
          {type = 'code', text = 'print("hi")', lang = 'lua'},
          {type = 'divider'},
          {type = 'flow', nodes = {{id = 'a', label = 'Start'}, {id = 'b', label = 'Test'}, {id = 'c', label = 'Ship'}}, edges = {{from = 'a', to = 'b'}, {from = 'b', to = 'c'}}},
        }},
        {label = 'Form', blocks = {
          {type = 'input', key = 'name', label = 'Name', placeholder = 'your name', required = true},
          {type = 'input', key = 'email', label = 'Email', placeholder = 'you@example.com', format = 'email'},
          {type = 'text', text = 'Hello, {name}!', when = 'name', tone = 'accent'},
          {type = 'toggle', key = 'notify', label = 'Email me when it ships'},
          {type = 'choice', key = 'size', label = 'Size', options = {'S', 'M', 'L', 'XL'}},
          {type = 'choice', key = 'tags', label = 'Tags', multiple = true, options = {'fast', 'cheap', 'good'}},
          {type = 'slider', key = 'budget', label = 'Budget', min = 0, max = 100, step = 5, unit = 'k'},
          {type = 'number', key = 'seats', label = 'Seats', min = 1, max = 10},
          {type = 'date', key = 'ship', label = 'Ship on'},
          {type = 'row', blocks = {
            {type = 'button', label = '-', action = {add = {count = -1}}},
            {type = 'button', label = '+', action = {add = {count = 1}}},
            {type = 'button', label = 'Reset', action = {set = {count = 0, name = ''}}},
            {type = 'button', label = 'Open docs', tone = 'accent', action = {open = 'https://www.lua.org/manual/5.1/'}},
          }},
          {type = 'text', text = 'Count: {count}'},
          {type = 'button', label = 'Submit', primary = true, action = {send = 'submitted the form'}},
        }},
      },
    },
  },
}

return D
