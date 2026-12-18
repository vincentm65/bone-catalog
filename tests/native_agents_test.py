#!/usr/bin/env python3
import glob
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import struct
import tempfile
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
    if message.get('type') != 'user':
        continue
    out(dict(message, isReplay=True))
    prompt = next(b['text'] for b in message['message']['content'] if b['type'] == 'text')
    with open(os.environ['NATIVE_TEST_LOG'], 'a') as log:
        log.write(json.dumps({'session': session, 'resume': resumed, 'prompt': prompt, 'tools': arg('--tools')}) + '\n')
    if 'SLOW' in prompt:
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

CORE = '''
bone.config.system_prompt = 'You are a test assistant.'
bone.config.provider = 'claude_native'
bone.config.providers.claude_native = { type = 'claude_native', model = 'fake', command = FAKE }
bone.config.providers.codex_native = { type = 'codex_native', model = 'fake', command = AGENT }
bone.config.providers.fake_acp = { type = 'acp', model = 'default', command = { AGENT, '--acp' } }
bone.tool.register { name = 'noargs', description = 'Takes no arguments', parameters = { type = 'object', properties = {} },
  run = function() return 'ok' end }
bone.hook('tool_call', function(ev)
  if ev.name == 'native' and ev.arguments.approval and tostring(ev.arguments.summary):find('forbidden') then
    return { deny = 'The user refused ' .. ev.arguments.summary }
  end
end)
'''


def deadline(_signum, _frame):
    raise TimeoutError('test exceeded its deadline')


signal.signal(signal.SIGALRM, deadline)
signal.alarm(120)
root = Path(__file__).resolve().parents[1]
binary = os.environ.get('BONE_BIN', str(root.parent / 'bone3/target/debug/bone'))
with tempfile.TemporaryDirectory(prefix='bone3-native-test-') as raw:
    tmp = Path(raw)
    config, project, log = tmp / 'config', tmp / 'project', tmp / 'agent.log'
    project.mkdir()

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    (project / 'dot.png').write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 1, 1, 8, 2, 0, 0, 0))
                                      + chunk(b'IDAT', zlib.compress(b'\x00\xff\x00\x00')) + chunk(b'IEND', b''))
    shutil.copytree(root / 'plugins/native-agents', config / 'plugins/native-agents',
                    ignore=shutil.ignore_patterns('__pycache__'))
    fake = tmp / 'claude'
    fake.write_text(FAKE)
    fake.chmod(0o755)
    agent = tmp / 'agent'
    agent.write_text(AGENT_SCRIPT)
    agent.chmod(0o755)
    (config / 'core.lua').write_text(CORE.replace('FAKE', json.dumps(str(fake))).replace('AGENT', json.dumps(str(agent))))
    env = {k: v for k, v in os.environ.items() if not k.startswith('BONE_')}
    env.update(BONE_CONFIG_DIR=str(config), BONE_DATA_DIR=str(tmp / 'data'), NATIVE_TEST_LOG=str(log))
    stderr_log = tempfile.TemporaryFile(mode='w+t')
    process = subprocess.Popen([binary, '--headless'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=stderr_log, text=True, env=env)
    seq = 0
    events = []

    def receive():
        line = process.stdout.readline()
        if not line:
            stderr_log.seek(0)
            raise RuntimeError('server exited: ' + stderr_log.read())
        obj = json.loads(line)
        if 'method' in obj:
            events.append(obj)
        return obj

    def rpc(method, params):
        global seq
        seq += 1
        process.stdin.write(json.dumps({'jsonrpc': '2.0', 'id': seq, 'method': method, 'params': params}) + '\n')
        process.stdin.flush()
        while True:
            obj = receive()
            if obj.get('id') == seq:
                assert 'error' not in obj, obj
                return obj['result']

    def finished(sid):
        while not any(e['method'] == 'turn/finished' and e['params'].get('session_id') == sid for e in events):
            receive()
        return next(e for e in events if e['method'] == 'turn/finished')['params']['outcome']

    def turn(sid, text):
        events.clear()
        rpc('turn/start', {'session_id': sid, 'text': text})
        outcome = finished(sid)
        return outcome, rpc('session/messages', {'session_id': sid})['messages']

    def calls():
        return [json.loads(line) for line in log.read_text().splitlines()]

    def text(path):
        try:
            return Path(path).read_text(errors='replace')
        except OSError:
            return ''

    def runs():
        return [d for d in glob.glob('/tmp/bone-native.*') if str(project) in text(d + '/spec.json')]

    try:
        rpc('initialize', {'protocol_version': 0, 'client_name': 'native-agents-test'})
        sid = rpc('session/create', {'cwd': str(project)})['session_id']

        started = time.monotonic()
        outcome, messages = turn(sid, 'hello')
        assert outcome['status'] == 'completed', outcome
        assert time.monotonic() - started < 8, 'the runner launch must not wait for the runner'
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
        stopped = time.monotonic() + 5
        while runs() and time.monotonic() < stopped:
            time.sleep(0.1)
        assert not runs(), 'a core reload must stop idle runs'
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
        rpc('turn/cancel', {'session_id': other})
        assert finished(other)['status'] != 'completed'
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
            rpc('settings/set', {'path': 'native-agents.idle_minutes', 'value': 10})
    finally:
        process.stdin.close()
        process.wait(timeout=20)
    while runs():
        time.sleep(0.1)
print('ok')
