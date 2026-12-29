#!/usr/bin/env python3
import base64
import glob
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import struct
import sys
import tempfile
import threading
import time
import zlib

FAKE = r'''#!/usr/bin/env python3
import json, os, subprocess, sys, time, uuid
args = sys.argv[1:]
def arg(name):
    return args[args.index(name) + 1] if name in args else None
def out(message):
    sys.stdout.write(json.dumps(message) + '\n')
    sys.stdout.flush()
def read():
    line = sys.stdin.readline()
    return json.loads(line) if line else None
resumed = arg('--resume')
session = resumed or 'claude-' + uuid.uuid4().hex[:8]
asks = '--dangerously-skip-permissions' not in args
out({'type': 'system', 'subtype': 'init', 'session_id': session})
while True:
    message = read()
    if message is None:
        break
    if message.get('request_id') == 'models':
        out({'type': 'control_response', 'response': {'response': {'models': [{'value': 'fake-listed'}]}}})
    if message.get('type') != 'user':
        continue
    out(dict(message, isReplay=True))
    prompt = next(b['text'] for b in message['message']['content'] if b['type'] == 'text')
    with open(os.environ['NATIVE_TEST_LOG'], 'a') as log:
        log.write(json.dumps({'session': session, 'resume': resumed, 'prompt': prompt, 'tools': arg('--tools')}) + '\n')
    if 'SLOW' in prompt:
        subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(600)', os.environ['NATIVE_TEST_MARK']],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        out({'type': 'assistant', 'message': {'content': [{'type': 'tool_use', 'id': 'toolu_slow', 'name': 'Bash',
             'input': {'command': 'sleep 60'}}]}})
        time.sleep(60)
    if 'FAIL' in prompt:
        out({'type': 'result', 'subtype': 'success', 'is_error': True, 'result': 'Credit balance is too low', 'usage': {}})
        continue
    seen = ''
    if prompt == 'hello':
        server = json.load(open(arg('--mcp-config')))['mcpServers']['bone']
        mcp = subprocess.Popen([server['command']] + server['args'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        def ask(n, method, params):
            mcp.stdin.write(json.dumps({'jsonrpc': '2.0', 'id': n, 'method': method, 'params': params}) + '\n')
            mcp.stdin.flush()
            return json.loads(mcp.stdout.readline())['result']
        names = sorted(t['name'] for t in ask(1, 'tools/list', {})['tools'])
        ask(2, 'tools/call', {'name': 'noargs', 'arguments': {}})
        image = ask(3, 'tools/call', {'name': 'read_file', 'arguments': {'path': os.path.abspath('dot.png')}})
        seen = 'tools=%s image=%s' % (','.join(names), ','.join(c['type'] for c in image['content']))
        mcp.stdin.close()
        mcp.wait()
    results = []
    for n, command in enumerate(['echo allowed', 'echo forbidden'] if 'APPROVE' in prompt and arg('--tools') != '' else []):
        tool_id = 'toolu_%d_%s' % (n, uuid.uuid4().hex[:6])
        out({'type': 'assistant', 'message': {'content': [{'type': 'tool_use', 'id': tool_id, 'name': 'Bash',
             'input': {'command': command}}]}})
        allowed, text = True, command[5:] + '\n'
        if asks:
            out({'type': 'control_request', 'request_id': 'req_' + tool_id, 'request': {'subtype': 'can_use_tool',
                 'tool_name': 'Bash', 'input': {'command': command}, 'tool_use_id': tool_id}})
            reply = read()
            while reply.get('type') != 'control_response':
                reply = read()
            answer = reply['response']['response']
            allowed = answer['behavior'] == 'allow'
            text = text if allowed else answer['message']
        out({'type': 'user', 'message': {'content': [{'type': 'tool_result', 'tool_use_id': tool_id, 'content': text,
             'is_error': not allowed}]}})
        results.append('%s=%s' % (command[5:], 'ran' if allowed else 'refused'))
    text = 'session=%s resumed=%s %s %s' % (session, resumed or 'none', ' '.join(results), seen)
    out({'type': 'stream_event', 'event': {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': text}}})
    out({'type': 'result', 'subtype': 'success', 'is_error': False, 'session_id': session,
         'usage': {'input_tokens': 7, 'output_tokens': 3}})
'''

AGENT_SCRIPT = r'''#!/usr/bin/env python3
import json, os, sys, uuid
codex = 'app-server' in sys.argv
session = resume = None
def out(message):
    sys.stdout.write(json.dumps(dict(message, jsonrpc='2.0')) + '\n')
    sys.stdout.flush()
def answer(prompt):
    with open(os.environ['NATIVE_TEST_LOG'], 'a') as log:
        log.write(json.dumps({'session': session, 'resume': resume, 'prompt': prompt}) + '\n')
    return 'session=%s resumed=%s' % (session, resume or 'none')
for line in sys.stdin:
    message = json.loads(line)
    method, params = message.get('method'), message.get('params') or {}
    if 'id' not in message:
        continue
    result = {}
    if method in ('thread/start', 'session/new'):
        session = 'agent-' + uuid.uuid4().hex[:8]
        result = {'thread': {'id': session}, 'sessionId': session}
    elif method in ('thread/resume', 'session/load'):
        session = resume = params.get('threadId') or params.get('sessionId')
        result = {'thread': {'id': session}}
    elif method == 'initialize' and not codex:
        result = {'protocolVersion': 1, 'agentCapabilities': {'loadSession': True}}
    elif method == 'turn/start':
        text = answer(params['input'][0]['text'])
        out({'id': message['id'], 'result': {'turn': {'id': 'turn-1'}}})
        out({'method': 'item/agentMessage/delta', 'params': {'threadId': session, 'itemId': 'm1', 'delta': text}})
        out({'method': 'turn/completed', 'params': {'threadId': session, 'turn': {'id': 'turn-1', 'status': 'completed'}}})
        continue
    elif method == 'session/prompt':
        text = answer(params['prompt'][0]['text'])
        out({'method': 'session/update', 'params': {'sessionId': session, 'update': {
            'sessionUpdate': 'agent_message_chunk', 'content': {'type': 'text', 'text': text}}}})
        result = {'stopReason': 'end_turn'}
    out({'id': message['id'], 'result': result})
'''

NASTY = ["a b", "it's", 'say "hi"', "$(echo pwned) `echo pwned` $env:PATH", "\u2018\u2019\u201a\u201b'; echo pwned; '",
         "C:\\dir with space\\", "a&b|c>d %PATH% !x!"]

CORE = r'''
bone.config.system_prompt = 'You are a test assistant.'
bone.config.provider = 'claude_native'
bone.config.providers.claude_native = { type = 'claude_native', model = 'fake', command = CLAUDE }
bone.config.providers.codex_native = { type = 'codex_native', model = 'fake', command = CODEX }
bone.config.providers.claude_found = { type = 'claude_native', model = 'fake' }
bone.config.providers.codex_found = { type = 'codex_native', model = 'fake' }
bone.config.providers.fake_acp = { type = 'acp', model = 'default', command = ACP }
bone.tool.register { name = 'noargs', description = 'Takes no arguments', parameters = { type = 'object', properties = {} },
  run = function() return 'ok' end }
bone.hook('tool_call', function(ev)
  if ev.name == 'native' and ev.arguments.approval and tostring(ev.arguments.summary):find('forbidden') then
    return { deny = 'The user refused ' .. ev.arguments.summary }
  end
end)
local windows = bone.api_info().os == 'windows'
local source = assert(io.open(bone.config_dir .. '/plugins/native-agents/core.lua', 'rb')):read('*a'):gsub('\r', '')
local quote = assert(load('local WINDOWS = ...' .. source:match('\nlocal function quote.-\nend\n') .. 'return quote'))(windows)
bone.health('quoting', function()
  local out = {}
  for _, s in ipairs(NASTY) do
    local r = bone.system(windows and '[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(' .. quote(s) .. '))'
      or 'printf %s ' .. quote(s) .. " | base64 | tr -d '\\n'")
    out[#out + 1] = (r.stdout or ''):gsub('%s', '')
  end
  return 'ok', table.concat(out, ' ')
end)
'''


WINDOWS = os.name == 'nt'
ROOT = Path(__file__).resolve().parents[1]
BINARY = os.environ.get('BONE_BIN', str(ROOT.parent / 'bone3/target/debug/bone'))
NPM_SHIM = r'''@ECHO off
GOTO start
:find_dp0
SET dp0=%~dp0
EXIT /b
:start
SETLOCAL
CALL :find_dp0

IF EXIST "%dp0%\node.exe" (
  SET "_prog=%dp0%\node.exe"
) ELSE (
  SET "_prog=node"
  SET PATHEXT=%PATHEXT:;.JS;=;%
)

endLocal & goto #_undefined_# 2>NUL || title %COMSPEC% & "%_prog%"  "%dp0%\node_modules\NAME\cli.js" %*
'''
NODE_CLI = '''const { spawn } = require('child_process')
const child = spawn(PYTHON, ['-X', 'utf8', require('path').join(__dirname, 'cli.py'), ...process.argv.slice(2)], { stdio: 'inherit' })
child.on('exit', code => process.exit(code ?? 1))
'''


def install(folder, name, script):
    folder.mkdir(exist_ok=True)
    if not WINDOWS:
        path = folder / name
        path.write_text(script, encoding='utf-8')
        path.chmod(0o755)
        return path
    package = folder / 'node_modules' / name
    package.mkdir(parents=True)
    (package / 'cli.py').write_text(script, encoding='utf-8')
    (package / 'cli.js').write_text(NODE_CLI.replace('PYTHON', json.dumps(sys.executable)), encoding='utf-8')
    path = folder / (name + '.cmd')
    path.write_text(NPM_SHIM.replace('NAME', name), encoding='utf-8', newline='\r\n')
    return path


def lua(value):
    if isinstance(value, list):
        return '{ ' + ', '.join(lua(v) for v in value) + ' }'
    return json.dumps(str(value), ensure_ascii=False)


def eventually(check, what, seconds=30):
    end = time.monotonic() + seconds
    while not check():
        assert time.monotonic() < end, what
        time.sleep(0.1)


def text(path):
    try:
        return Path(path).read_text(encoding='utf-8', errors='replace')
    except OSError:
        return ''


class Bone:
    def __init__(self, env, cwd=None):
        self.stderr = tempfile.TemporaryFile(mode='w+t')
        self.process = subprocess.Popen([BINARY, '--headless'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=self.stderr, encoding='utf-8', env=env, cwd=cwd)
        self.seq = 0
        self.events = []
        self.rpc('initialize', {'protocol_version': 0, 'client_name': 'native-agents-test'})

    def receive(self):
        line = self.process.stdout.readline()
        if not line:
            self.stderr.seek(0)
            raise RuntimeError('server exited: ' + self.stderr.read())
        obj = json.loads(line)
        if 'method' in obj:
            self.events.append(obj)
        return obj

    def rpc(self, method, params):
        self.seq += 1
        self.process.stdin.write(json.dumps({'jsonrpc': '2.0', 'id': self.seq, 'method': method, 'params': params}) + '\n')
        self.process.stdin.flush()
        while True:
            obj = self.receive()
            if obj.get('id') == self.seq:
                assert 'error' not in obj, obj
                return obj['result']

    def quit(self):
        self.process.stdin.close()
        self.process.wait(timeout=30)


def health(env, cwd=None):
    bone = Bone(env, cwd)
    try:
        return next(c for c in bone.rpc('health/check', {}) if c['name'] == 'Native agents')
    finally:
        bone.quit()


def health_env(base, tmp, shims, python):
    home = tmp / 'empty-home'
    home.mkdir(exist_ok=True)
    if WINDOWS:
        system = os.environ['SystemRoot'] + '\\System32'
        path = [system, system + '\\WindowsPowerShell\\v1.0', os.environ['LOCALAPPDATA'] + '\\Microsoft\\WindowsApps']
        path += [os.path.dirname(sys.executable)] if python else []
    else:
        tools = tmp / ('tools' if python else 'tools-without-python')
        tools.mkdir(exist_ok=True)
        for name in ('bash', 'base64', 'tr') + (('python3',) if python else ()):
            if not (tools / name).exists():
                (tools / name).symlink_to(shutil.which(name))
        path = [str(tools)]
    path += [str(shims)] if shims else []
    env = {k: v for k, v in base.items() if k.upper() not in ('PATH', 'HOME', 'USERPROFILE', 'APPDATA')}
    return dict(env, PATH=os.pathsep.join(path), HOME=str(home), USERPROFILE=str(home), APPDATA=str(home))


if hasattr(signal, 'SIGALRM'):
    signal.signal(signal.SIGALRM, lambda *_: sys.exit('test exceeded its deadline'))
    signal.alarm(180)
else:
    watchdog = threading.Timer(600, os._exit, (3,))
    watchdog.daemon = True
    watchdog.start()

with tempfile.TemporaryDirectory(prefix='bone3-native-test-', ignore_cleanup_errors=True) as raw:
    tmp = Path(raw)
    odd = "it's ’x‘ $(y) `z`" + ('' if WINDOWS else ' "q"')
    config = tmp / ('config ' + ("it's $(y) `z`" if WINDOWS else odd))
    project, log = tmp / ('project ' + odd), tmp / 'agent.log'
    mark = 'sleeper-' + tmp.name
    project.mkdir()

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    (project / 'dot.png').write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0))
                                      + chunk(b'IDAT', zlib.compress(b'\x00\xff\x00\x00')) + chunk(b'IEND', b''))
    shutil.copytree(ROOT / 'plugins/native-agents', config / 'plugins/native-agents',
                    ignore=shutil.ignore_patterns('__pycache__'))
    shims = tmp / 'npm global'
    fake = install(shims, 'claude', FAKE)
    codex = install(shims, 'codex', AGENT_SCRIPT)
    if WINDOWS:
        acp = [sys.executable, '-X', 'utf8', codex.parent / 'node_modules/codex/cli.py', '--acp']
    else:
        acp = [codex, '--acp']
    core = CORE.replace('NASTY', lua(NASTY)).replace('CLAUDE', lua(fake)).replace('CODEX', lua(codex))
    (config / 'core.lua').write_text(core.replace('ACP', lua(acp)), encoding='utf-8')
    env = {k: v for k, v in os.environ.items() if not k.startswith('BONE_')}
    env.update(BONE_CONFIG_DIR=str(config), BONE_DATA_DIR=str(tmp / 'data'), NATIVE_TEST_LOG=str(log),
               NATIVE_TEST_MARK=mark)
    seen = set()

    def calls():
        return [json.loads(line) for line in text(log).splitlines()]

    def runs():
        found = []
        for d in glob.glob(os.path.join(tempfile.gettempdir() if WINDOWS else '/tmp', 'bone-native.*')):
            try:
                cwd = json.loads(text(os.path.join(d, 'spec.json')))['cwd']
            except (ValueError, KeyError):
                continue
            if tmp.name in cwd:
                found.append(d)
        seen.update(found)
        return found

    def processes(match=tmp.name):
        command = ['powershell', '-NoProfile', '-Command',
                   'Get-CimInstance Win32_Process | ForEach-Object { "$($_.ProcessId) $($_.CommandLine)" }'] \
            if WINDOWS else ['ps', '-A', '-ww', '-o', 'pid=,command=']
        table = subprocess.run(command, capture_output=True, text=True, errors='replace', check=True).stdout
        return [line for line in table.splitlines() if match in line]

    def gone():
        return not any(os.path.exists(d) for d in seen) and not processes()

    bone = Bone(env)
    rpc, events = bone.rpc, bone.events

    def finished(sid):
        while not any(e['method'] == 'turn/finished' and e['params'].get('session_id') == sid for e in events):
            bone.receive()
        return next(e for e in events if e['method'] == 'turn/finished')['params']['outcome']

    def turn(sid, text):
        events.clear()
        rpc('turn/start', {'session_id': sid, 'text': text})
        outcome = finished(sid)
        return outcome, rpc('session/messages', {'session_id': sid})['messages']

    try:
        checks = {c['name']: c for c in rpc('health/check', {})}
        assert checks['quoting']['message'].split() == [base64.b64encode(s.encode()).decode() for s in NASTY], checks
        sid = rpc('session/create', {'cwd': str(project)})['session_id']

        started = time.monotonic()
        outcome, messages = turn(sid, 'hello')
        assert outcome['status'] == 'completed', outcome
        assert time.monotonic() - started < (30 if WINDOWS else 8), 'the runner launch must not wait for the runner'
        first = messages[-1]['content']
        assert 'resumed=none' in first, first
        noargs = next(c for m in messages for c in m.get('tool_calls') or [] if c['name'] == 'noargs')
        assert noargs['arguments'] == '{}', noargs
        assert calls()[-1]['tools'] == '', calls()[-1]
        listed = first.split('tools=')[1].split()[0].split(',')
        assert {'shell', 'read_file', 'write_file', 'edit_file', 'noargs'} <= set(listed) and 'native' not in listed, listed
        assert 'image=text,image' in first, first
        session = first.split('session=')[1].split()[0]

        outcome, messages = turn(sid, 'again')
        assert outcome['status'] == 'completed', outcome
        assert 'session=%s resumed=none' % session in messages[-1]['content'], messages[-1]
        assert calls()[-1] == {'session': session, 'resume': None, 'prompt': 'again', 'tools': ''}, calls()[-1]

        assert len(runs()) == 1, runs()
        rpc('core/reload', {})
        eventually(lambda: not runs() and not processes(), 'a core reload must stop idle runs')
        rpc('settings/set', {'path': 'native-agents.tools', 'value': 'native'})
        rpc('settings/set', {'path': 'native-agents.permissions', 'value': 'bone'})
        outcome, messages = turn(sid, 'APPROVE')
        assert outcome['status'] == 'completed', outcome
        assert calls()[-1]['tools'] is None, calls()[-1]
        approvals = [c for m in messages if m['role'] == 'assistant' for c in m.get('tool_calls') or []
                     if c['name'] == 'native' and json.loads(c['arguments']).get('approval')]
        assert len(approvals) == 2, approvals
        results = {m['call_id']: m for m in messages if m['role'] == 'tool'}
        allowed, refused = (results[c['id']] for c in approvals)
        assert allowed['content'].strip() == 'allowed' and not allowed.get('is_error'), allowed
        assert refused.get('is_error') and 'refused' in refused['content'], refused
        assert 'allowed=ran forbidden=refused' in messages[-1]['content'], messages[-1]

        assert rpc('session/compact', {'session_id': sid})['messages'] > 0
        assert calls()[-1]['tools'] == '' and not calls()[-1]['resume'], calls()[-1]

        outcome, _ = turn(sid, 'FAIL')
        assert outcome['status'] == 'failed', outcome
        assert outcome['message'].endswith('native-agents (claude): Claude Code: Credit balance is too low'), outcome
        failed = calls()[-1]
        outcome, _ = turn(sid, 'after')
        assert outcome['status'] == 'completed', outcome
        assert calls()[-1]['prompt'] == 'after' and calls()[-1]['resume'] == failed['session'], (failed, calls()[-1])

        other = rpc('session/create', {'cwd': str(project)})['session_id']
        events.clear()
        rpc('turn/start', {'session_id': other, 'text': 'SLOW'})
        while not any('"native_call"' in text(d + '/events.jsonl') for d in runs()):
            time.sleep(0.05)
        eventually(lambda: processes(mark), 'the agent never started its own child')
        cancelled_runs = [d for d in runs() if '"native_call"' in text(d + '/events.jsonl')]
        rpc('turn/cancel', {'session_id': other})
        assert finished(other)['status'] != 'completed'
        eventually(lambda: not any(os.path.exists(d) for d in cancelled_runs) and not processes(mark),
                   'cancelling must stop the run and every process it started')
        slow = calls()[-1]
        outcome, messages = turn(other, 'next')
        assert outcome['status'] == 'completed', outcome
        assert 'resumed=none' not in messages[-1]['content'], messages[-1]
        slow_call = next(c for m in messages for c in m.get('tool_calls') or [] if c['id'] == 'toolu_slow')
        assert slow_call['name'] == 'native' and 'sleep 60' in slow_call['arguments'], slow_call
        cancelled = next(m for m in messages if m.get('call_id') == 'toolu_slow')
        assert cancelled['content'] == 'Cancelled' and cancelled.get('is_error'), cancelled
        assert calls()[-1]['prompt'] == 'next' and calls()[-1]['resume'] == slow['session'], (slow, calls()[-1])

        for provider in ('codex_native', 'fake_acp'):
            rpc('settings/set', {'path': 'provider', 'value': provider})
            backend = rpc('session/create', {'cwd': str(project)})['session_id']
            outcome, messages = turn(backend, 'hi')
            assert outcome['status'] == 'completed', (provider, outcome)
            first = calls()[-1]
            assert 'resumed=none' in messages[-1]['content'] and first['prompt'].endswith('hi'), (provider, first, messages[-1])
            outcome, messages = turn(backend, 'again')
            assert outcome['status'] == 'completed', (provider, outcome)
            assert calls()[-1] == {'session': first['session'], 'resume': None, 'prompt': 'again'}, (provider, calls()[-1])
            rpc('settings/set', {'path': 'native-agents.idle_minutes', 'value': 0})
            for prompt in ('third', 'fourth'):
                outcome, messages = turn(backend, prompt)
                assert outcome['status'] == 'completed', (provider, outcome)
                assert calls()[-1] == {'session': first['session'], 'resume': first['session'], 'prompt': prompt}, (provider, calls()[-1])
                assert 'resumed=' + first['session'] in messages[-1]['content'], (provider, messages[-1])
            for tools, earlier in (('bone', 'fourth'), ('native', 'use bone')):
                before = calls()[-1]['session']
                rpc('settings/set', {'path': 'native-agents.tools', 'value': tools})
                outcome, messages = turn(backend, 'use ' + tools)
                assert outcome['status'] == 'completed', (provider, outcome)
                switched = calls()[-1]
                assert switched['resume'] is None and switched['session'] != before, (provider, tools, switched)
                assert earlier in switched['prompt'] and switched['prompt'].endswith('use ' + tools), (provider, switched)
            rpc('settings/set', {'path': 'native-agents.idle_minutes', 'value': 10})
    finally:
        bone.quit()
    eventually(gone, 'quitting bone must stop every run and remove its folder: ' + str(processes()))

    rpc_settings = Bone(env)
    rpc_settings.rpc('settings/set', {'path': 'provider', 'value': 'claude_native'})
    rpc_settings.rpc('settings/set', {'path': 'native-agents.tools', 'value': 'bone'})
    sid = rpc_settings.rpc('session/create', {'cwd': str(project)})['session_id']
    rpc_settings.rpc('turn/start', {'session_id': sid, 'text': 'SLOW'})
    eventually(lambda: runs() and processes(mark), 'the agent never started')
    rpc_settings.process.kill()
    rpc_settings.process.wait()
    eventually(gone, 'a killed bone must not leave runs behind: ' + str(processes()))

    missing = health(health_env(env, tmp, None, False))
    assert missing['status'] == 'error' and 'ython' in missing['message'], missing
    missing = health(health_env(env, tmp, None, True))
    assert (missing['status'], missing['message']) == ('warn', 'claude not found, codex not found'), missing
    found = health(health_env(env, tmp, shims, True))
    assert found['status'] == 'ok', found

    for planted in (('claude', 'codex', 'node'), ('node',)) if WINDOWS else ():
        trap = tmp / ('trap ' + planted[0])
        trap.mkdir()
        marker = trap / 'marker'
        for name in planted:
            (trap / (name + '.cmd')).write_text('@echo %~n0>>"%~dp0marker"\n', encoding='utf-8', newline='\r\n')
        data = tmp / ('data ' + trap.name)
        here = dict(env, BONE_DATA_DIR=str(data), TEMP=str(trap), TMP=str(trap))
        here = health_env(here, tmp, shims, True)
        here['PATH'] += os.pathsep + os.path.dirname(shutil.which('node'))
        state = config / 'state/core/native-agents.json'
        state.unlink(missing_ok=True)
        lookup = Bone(here, trap)
        try:
            eventually(lambda: marker.exists() or 'fake-listed' in text(state),
                       'the model lookup never finished', 90)
        finally:
            lookup.quit()
        assert not marker.exists(), 'the model lookup ran a planted program: ' + text(marker)

        chat = Bone(here, trap)
        try:
            for provider in ('claude_found', 'codex_found'):
                chat.rpc('settings/set', {'path': 'provider', 'value': provider})
                sid = chat.rpc('session/create', {'cwd': str(trap)})['session_id']
                chat.events.clear()
                chat.rpc('turn/start', {'session_id': sid, 'text': 'hi'})
                while not any(e['method'] == 'turn/finished' for e in chat.events):
                    chat.receive()
                outcome = next(e for e in chat.events if e['method'] == 'turn/finished')['params']['outcome']
                assert not marker.exists(), provider + ' ran a planted program: ' + text(marker)
                assert outcome['status'] == 'completed', (provider, outcome)
        finally:
            chat.quit()
        eventually(lambda: not processes(), 'a planted-folder chat left processes: ' + str(processes()))
        checked = health(health_env(dict(env, TEMP=str(trap), TMP=str(trap), BONE_DATA_DIR=str(data)), tmp, None, True), trap)
        assert not marker.exists(), 'health ran a planted program: ' + text(marker)
        assert checked['message'] == 'claude not found, codex not found', checked
print('ok')
