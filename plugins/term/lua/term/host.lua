local M = {}
local Host = {}
Host.__index = Host

local HELPER = [==[
import fcntl, json, os, pty, pwd, select, signal, struct, sys, termios

rows, cols, command = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3] if len(sys.argv) > 3 else None
shell = os.environ.get("SHELL") or pwd.getpwuid(os.getuid()).pw_shell or "/bin/sh"

def resize(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))

pid, tty = pty.fork()
if pid == 0:
    for number in signal.valid_signals() - {signal.SIGKILL, signal.SIGSTOP}:
        signal.signal(number, signal.SIG_DFL)
    resize(0, rows, cols)
    os.environ["TERM"] = "xterm-256color"
    if command is None:
        os.execvp(shell, ["-" + os.path.basename(shell)])
    os.execvp(shell, [shell, "-l", "-c", command])

def finish(status):
    sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 128 + os.WTERMSIG(status))

def send(data):
    while data:
        data = data[os.write(1, data):]

def place():
    try:
        group = os.tcgetpgrp(tty)
        name = None
        if group > 0 and group != pid:
            with open("/proc/%d/comm" % group) as f:
                name = f.read().strip()
        return {"program": name, "cwd": os.readlink("/proc/%d/cwd" % pid)}
    except OSError:
        return None

os.set_blocking(tty, False)
input, output, told, busy = b"", b"", None, True
while True:
    ready, writable, _ = select.select([0, tty], [tty] if output else [], [], 0.2 if busy else None)
    if not ready and not writable:
        done, status = os.waitpid(pid, os.WNOHANG)
        if done:
            finish(status)
        now, busy = place(), False
        if now and now != told:
            told = now
            os.write(2, json.dumps(now).encode() + b"\n")
        continue
    busy = True
    if tty in ready:
        try:
            data = os.read(tty, 65536)
        except BlockingIOError:
            data = None
        except OSError:
            data = b""
        if data == b"":
            finish(os.waitpid(pid, 0)[1])
        if data:
            send(data)
    if 0 in ready:
        data = os.read(0, 65536)
        if not data:
            sys.exit(0)
        input += data
        while b"\n" in input:
            head, rest = input.split(b"\n", 1)
            words = head.split()
            if words[0] == b"r":
                resize(tty, int(words[1]), int(words[2]))
                input = rest
            else:
                size = int(words[1])
                if len(rest) < size:
                    break
                output += rest[:size]
                input = rest[size:]
    if output and tty in writable or output and 0 in ready:
        try:
            output = output[os.write(tty, output):]
        except BlockingIOError:
            pass
]==]

local PROBE_AFTER = 200

local function computer()
  local ok, remote = pcall(require, "phone.remote")
  return ok and type(remote) == "table" and remote.machine and remote.machine() or nil
end

local function file(path)
  local f = path and path ~= "" and io.open(path, "rb")
  if f then f:close() end
  return f and true or false
end

local function read(path)
  local f = io.open(path, "r")
  local text = f and f:read("*a")
  if f then f:close() end
  return text
end

local function default_shell()
  local env = os.getenv("SHELL")
  if package.config:sub(1, 1) ~= "\\" then
    return { env and env ~= "" and env or file("/bin/sh") and "/bin/sh" or "/system/bin/sh" }
  end
  if file(env) then return { env } end
  for dir in (os.getenv("PATH") or ""):gmatch("[^;]+") do
    if file(dir .. "\\pwsh.exe") then return { dir .. "\\pwsh.exe", "-NoLogo" } end
  end
  local windows = (os.getenv("SystemRoot") or "C:\\Windows") .. "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
  if file(windows) then return { windows, "-NoLogo" } end
  return { os.getenv("ComSpec") or "cmd.exe" }
end

local function callbacks(self, opts)
  local cb = {}
  function cb.on_stdout(data)
    self.heard = true
    opts.on_output(data)
    if not self.remote then self:probe_soon() end
  end
  if self.remote then
    function cb.on_stderr(data)
      self.reports = self.reports .. data
      while true do
        local line, rest = self.reports:match("^(.-)\n(.*)$")
        if not line then return end
        self.reports = rest
        local ok, at = pcall(bone.json.decode, line)
        if ok and type(at) == "table" then
          self:place(type(at.program) == "string" and at.program or nil, at.cwd)
        end
      end
    end
  end
  function cb.on_exit(r)
    self.ended = true
    if self.remote and r.code == 127 and not self.heard then
      r.error = "could not start a terminal on the computer (it needs python3)"
    end
    opts.on_exit(r)
  end
  return cb
end

function M.start(opts)
  return setmetatable({ opts = opts, cwd = opts.cwd, on_place = opts.on_place, remote = computer() ~= nil,
    reports = "", early = "" }, Host)
end

function Host:launch()
  local opts = self.opts
  local job, cmd = callbacks(self, opts), nil
  job.name, job.cwd, job.env = opts.name, opts.cwd, { COLORTERM = "truecolor" }
  if self.remote then
    job.stdin = true
    cmd = { "python3", "-c", HELPER, tostring(self.rows), tostring(self.cols), opts.cmd }
  else
    job.pty = { width = self.cols, height = self.rows }
    cmd = opts.cmd or default_shell()
  end
  local ok, started = pcall(bone.job.start, cmd, job)
  if not ok then
    self.ended = true
    bone.defer(0, function() opts.on_exit({ code = 127, error = tostring(started) }) end)
    return
  end
  self.job = started
  self:write(self.early)
end

function M.adopt(saved, opts)
  local self = setmetatable({ rows = saved.rows, cols = saved.cols, cwd = saved.cwd, program = saved.program,
    on_place = opts.on_place, remote = saved.remote == true, reports = "", heard = true }, Host)
  self.job = bone.job.adopt(saved.job, callbacks(self, opts))
  return self.job and self or nil
end

function Host:save()
  return { job = self.job.id, rows = self.rows, cols = self.cols, cwd = self.cwd, program = self.program,
    remote = self.remote }
end

function Host:write(bytes)
  if self.ended or bytes == "" then return end
  if not self.job then
    self.early = self.early .. bytes
    return
  end
  self.job:write(self.remote and "d " .. #bytes .. "\n" .. bytes or bytes)
end

function Host:reply(bytes, kind)
  if not self.remote and (kind == "cursor" or kind == "attributes") then return end
  self:write(bytes)
end

function Host:resize(rows, cols)
  if self.ended or (rows == self.rows and cols == self.cols) then return end
  self.rows, self.cols = rows, cols
  if not self.job then self:launch()
  elseif self.remote then self.job:write("r " .. rows .. " " .. cols .. "\n")
  else self.job:screen({ width = cols, height = rows }) end
end

function Host:cancel()
  self.ended = true
  if self.job then self.job:cancel() end
end

function Host:place(program, cwd)
  if type(cwd) ~= "string" or cwd == "" then cwd = self.cwd end
  if program == self.program and cwd == self.cwd then return end
  self.program, self.cwd = program, cwd
  self.on_place()
end

function Host:probe_soon()
  if self.probing then return end
  self.probing = true
  bone.defer(PROBE_AFTER, function()
    self.probing = false
    if not self.ended then self:probe() end
  end)
end

function Host:foreground()
  local pid = not self.remote and self.job and (self.job:status() or {}).pid
  local stat = pid and read("/proc/" .. pid .. "/stat")
  local group = stat and tonumber(stat:match("%) %S+ %S+ %S+ %S+ %S+ (%S+)"))
  if not group then return self.program end
  local name = group > 0 and group ~= pid and read("/proc/" .. group .. "/comm") or nil
  return name and name:gsub("%s+$", "") or nil, pid
end

function Host:probe()
  local name, pid = self:foreground()
  if not pid then return end
  bone.system("readlink /proc/" .. pid .. "/cwd", function(r)
    if self.ended then return end
    self:place(name, r and r.code == 0 and r.stdout:gsub("\n$", "") or nil)
  end)
end

return M
