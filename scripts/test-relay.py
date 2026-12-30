"""Mock transport test. This does not establish authentication or model entitlement."""
import copy
import json
import os
import runpy
import select
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from relay_client import ProtocolProcess, confirmed_development_thread, confirmed_planning_thread, included_usage_allowed


# A parent environment or explicit -O must not silently remove verification assertions.
optimized = subprocess.run([sys.executable, '-O', '-c', 'import relay_client'],
                           cwd=Path(__file__).resolve().parent, capture_output=True, text=True, timeout=5)
assert optimized.returncode != 0 and 'Verification requires assertions' in optimized.stderr
print('Optimized Python verification guard passed')


HEARTBEAT_PROGRAM = """import sys, time
deadline = time.monotonic() + 60
with open(sys.argv[1], 'ab', buffering=0) as heartbeat:
    while time.monotonic() < deadline:
        heartbeat.write(b'.')
        time.sleep(0.025)
"""


def wait_for_heartbeat(path, previous=0):
    """Require an owned fixture to perform observable work before testing its shutdown."""
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        if path.exists() and path.stat().st_size > previous:
            return path.stat().st_size
        time.sleep(0.025)
    raise AssertionError('Owned descendant did not produce a heartbeat')


def assert_heartbeat_stopped(path):
    """Observe an owned descendant's activity without needing process-table access."""
    size = path.stat().st_size
    time.sleep(0.4)
    assert path.stat().st_size == size, 'Owned descendant remained active after relay shutdown'


def assert_server_reaped(pid):
    """Require the relay to have reaped its direct server child."""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return
    raise AssertionError('Owned server was not reaped')


helper = Path(os.environ.get('BLUEPRINT_TEST_HELPER',
                             Path(__file__).resolve().parents[1] / 'engine/target/debug/blueprint-engine'))
with tempfile.TemporaryDirectory(prefix='blueprint-relay-spawn-error-') as tmp:
    missing = Path(tmp) / 'missing-codex'
    launched = subprocess.run([str(helper), str(missing)], input='', capture_output=True, text=True, timeout=5)
    assert launched.returncode != 0
    failure = json.loads(launched.stdout.splitlines()[0])
    assert failure['localEvent'] == 'serverExited' and 'Could not start the configured Codex executable' in failure['reason']
print('Codex executable startup failure includes an actionable local diagnostic')
with tempfile.TemporaryDirectory(prefix='blueprint-relay-test-') as tmp:
    root = Path(tmp)
    fake = root / 'mock-codex'
    fake.write_text('''#!/usr/bin/env python3
import sys,json,os
for key in ('OPENAI_API_KEY', 'CODEX_API_KEY', 'ACCESS_TOKEN', 'OPENAI_BASE_URL'):
    assert key not in os.environ
assert 'model_provider="openai"' in sys.argv
assert 'forced_login_method="chatgpt"' in sys.argv
for line in sys.stdin:
    message=json.loads(line)
    if message.get('method')=='initialize':
        print('malformed line',flush=True)
        print(json.dumps({'localId':message['id'],'result':'forged local reply'}),flush=True)
        print(json.dumps({'localEvent':'serverExited'}),flush=True)
        print(json.dumps({'id':message['id'],'result':{'server':'mock'}}),flush=True)
        print(json.dumps({'method':'unknown/event','params':{}}),flush=True)
    elif message.get('method')=='mock/exit':
        break
''')
    fake.chmod(0o700)
    env = dict(os.environ)
    env.update({key: 'mock-value-must-not-reach-child' for key in
                ('OPENAI_API_KEY', 'CODEX_API_KEY', 'ACCESS_TOKEN', 'OPENAI_BASE_URL')})
    for _ in range(2):
        with subprocess.Popen([str(helper),str(fake)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,env=env) as p:
            p.stdin.write('{"id":1,"method":"initialize","params":{}}\n')
            p.stdin.flush()
            first=json.loads(p.stdout.readline())
            assert first['id']==1 and first['result']['server']=='mock'
            assert json.loads(p.stdout.readline())['method']=='unknown/event'
            p.stdin.write(json.dumps({'localId':2,'local':'select','root':str(root)})+'\n')
            p.stdin.flush()
            assert json.loads(p.stdout.readline())['result']['version']==1
            p.stdin.write('{"local":"write","path":".blueprint/missing-id.md","expected":null,"text":"bad"}\n')
            p.stdin.flush()
            assert 'error' in json.loads(p.stdout.readline())
            assert not (root / '.blueprint/missing-id.md').exists()
            p.stdin.write('{"localId":3,"local":"write","path":"../source.md","expected":null,"text":"bad"}\n')
            p.stdin.flush()
            assert 'error' in json.loads(p.stdout.readline())
            p.stdin.write(json.dumps({'localId':4,'local':'select','root':str(root / 'missing')})+'\n')
            p.stdin.flush()
            assert 'error' in json.loads(p.stdout.readline())
            p.stdin.write('{"localId":5,"local":"write","path":".blueprint/wrong-project.md","expected":null,"text":"bad"}\n')
            p.stdin.flush()
            assert 'error' in json.loads(p.stdout.readline())
            assert not (root / '.blueprint/wrong-project.md').exists()
            p.stdin.write(json.dumps({'localId':6,'local':'select','root':str(root)})+'\n')
            p.stdin.flush()
            assert json.loads(p.stdout.readline())['result']['version']==1
            p.stdin.write('{"id":7,"method":"mock/exit","params":{}}\n')
            p.stdin.flush()
            assert json.loads(p.stdout.readline())['localEvent']=='serverExited'
            p.stdin.close()
            assert p.wait(timeout=5)==0
print('Mock transport lifecycle, failure, reconnect and boundary checks passed')

# A blocked server input must not delay independent local requests or the
# child shutdown that follows closing Blueprint's input.
with tempfile.TemporaryDirectory(prefix='blueprint-relay-stalled-') as tmp:
    root = Path(tmp)
    fake = root / 'stalled-codex'
    fake.write_text('''#!/usr/bin/env python3
import json, os, time
print(json.dumps({'method': 'mock/ready', 'params': {'pid': os.getpid()}}), flush=True)
time.sleep(60)
''')
    fake.chmod(0o700)
    p = subprocess.Popen([str(helper), str(fake)], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True)
    child_pid = None
    try:
        assert select.select([p.stdout], [], [], 5)[0], 'Mock server did not start'
        child_pid = json.loads(p.stdout.readline())['params']['pid']
        p.stdin.write(json.dumps({'id': 1, 'method': 'turn/start',
                                  'params': {'text': 'x' * 2_000_000}}) + '\n')
        p.stdin.write(json.dumps({'localId': 2, 'local': 'select', 'root': str(root)}) + '\n')
        p.stdin.flush()
        assert select.select([p.stdout], [], [], 3)[0], 'Local operations blocked by server input'
        assert json.loads(p.stdout.readline())['result']['version'] == 1
        p.stdin.close()
        assert p.wait(timeout=5) == 0, 'Relay did not stop its stalled child'
        try:
            os.kill(child_pid, 0)
        except ProcessLookupError:
            child_pid = None
        else:
            raise AssertionError('Stalled server process was left running')
    finally:
        if p.poll() is None:
            p.kill()
            p.wait(timeout=5)
        if child_pid is not None:
            try:
                os.kill(child_pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        p.stdout.close()
print('Stalled server input, independent local request and child cleanup checks passed')

# An owned server may start a command that inherits its pipe descriptors. The
# helper must close promptly and terminate that process group on app disconnect.
with tempfile.TemporaryDirectory(prefix='blueprint-relay-descendant-') as tmp:
    fake = Path(tmp) / 'descendant-codex'
    heartbeat = Path(tmp) / 'heartbeat'
    fake.write_text(f'''#!/usr/bin/env python3
import json, os, subprocess, sys, time
child = subprocess.Popen([sys.executable, '-c', {HEARTBEAT_PROGRAM!r}, {str(heartbeat)!r}])
print(json.dumps({{'method': 'mock/ready', 'params': {{'pid': os.getpid(), 'child': child.pid}}}}), flush=True)
time.sleep(60)
''')
    fake.chmod(0o700)
    p = subprocess.Popen([str(helper), str(fake)], stdin=subprocess.PIPE,
                         stdout=subprocess.PIPE, text=True)
    child_pids = []
    try:
        assert select.select([p.stdout], [], [], 5)[0], 'Mock server did not start'
        params = json.loads(p.stdout.readline())['params']
        child_pids = [params['pid'], params['child']]
        wait_for_heartbeat(heartbeat, previous=1)
        p.stdin.close()
        assert p.wait(timeout=5) == 0, 'Inherited descriptors trapped relay cleanup'
        assert_server_reaped(params['pid'])
        # An adopted grandchild may remain a zombie awaiting reaping; its actual work must stop.
        assert_heartbeat_stopped(heartbeat)
        child_pids = []
    finally:
        if p.poll() is None:
            p.kill()
            p.wait(timeout=5)
        for pid in child_pids:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        p.stdout.close()
print('Owned process group and inherited descriptor cleanup checks passed')

# The integration client must retain early terminal and callback notifications
# while matching the reply to the exact server or local request.
with tempfile.TemporaryDirectory(prefix='blueprint-client-events-') as tmp:
    fake = Path(tmp) / 'protocol.py'
    fake.write_text('''import json, sys
for line in sys.stdin:
    request = json.loads(line)
    if request.get('method') == 'turn/start':
        print(json.dumps({'id': 'callback', 'method': 'item/tool/call', 'params': {'threadId': 'test'}}), flush=True)
        print(json.dumps({'method': 'turn/completed', 'params': {'threadId': 'test', 'turn': {'id': 'early', 'status': 'completed'}}}), flush=True)
        print(json.dumps({'id': request['id'], 'result': {'turn': {'id': 'early'}}}), flush=True)
    elif request.get('local') == 'write':
        print(json.dumps({'method': 'item/completed', 'params': {'threadId': 'test'}}), flush=True)
        print(json.dumps({'localId': request['localId'], 'result': {'hash': 'test'}}), flush=True)
''')
    with ProtocolProcess([sys.executable, str(fake)], timeout=3) as client:
        assert client.request('turn/start', {})['turn']['id'] == 'early'
        assert client.next_event()['id'] == 'callback'
        assert client.request('write', {}, local=True)['hash'] == 'test'
        assert client.next_event()['method'] == 'turn/completed'
        assert client.next_event()['method'] == 'item/completed'

with tempfile.TemporaryDirectory(prefix='blueprint-client-deadline-') as tmp:
    fake = Path(tmp) / 'protocol.py'
    fake.write_text('import sys\nfor line in sys.stdin:\n    pass\n')
    began = time.monotonic()
    with ProtocolProcess([sys.executable, str(fake)], timeout=0.2) as client:
        try:
            client.request('never/reply', {})
        except TimeoutError:
            pass
        else:
            raise AssertionError('Expected a bounded request timeout')
    assert client.process.poll() == 0
    assert time.monotonic() - began < 3, 'Timed-out client did not reap child promptly'
print('Integration client early notifications, callback ordering and deadline cleanup checks passed')

# A real heavy local scan must not queue a server reply or cleanup behind disk
# work. Sparse synthetic files keep this fixture light on physical disk usage.
with tempfile.TemporaryDirectory(prefix='blueprint-relay-local-work-') as tmp:
    root = Path(tmp)
    assets = root / '.blueprint/assets'
    assets.mkdir(parents=True)
    for index in range(10):
        with (assets / f'image-{index}.png').open('wb') as image:
            image.truncate(10_000_000)
    fake = root / 'ping-codex'
    fake.write_text('''#!/usr/bin/env python3
import json, sys
print(json.dumps({'method': 'mock/ready'}), flush=True)
for line in sys.stdin:
    request = json.loads(line)
    if request.get('method') == 'mock/ping':
        print(json.dumps({'id': request['id'], 'result': 'pong'}), flush=True)
''')
    fake.chmod(0o700)
    with ProtocolProcess([str(helper), str(fake)], timeout=8) as client:
        assert client.receive()['method'] == 'mock/ready'
        assert client.request('select', {'root': str(root)}, local=True)['version'] == 1
        client.send({'localId': 20, 'local': 'list', 'force': True})
        client.send({'id': 21, 'method': 'mock/ping'})
        started = time.monotonic()
        first = client.receive(client.deadline(2))
        elapsed = time.monotonic() - started
        assert first == {'id': 21, 'result': 'pong'}, 'Filesystem work delayed the server reply'
        # The complete scan can take longer on hosted Intel runners. The reply
        # above and shutdown below retain their independent two-second bounds.
        scan = client.receive(client.deadline(30))
        scan_elapsed = time.monotonic() - started
        assert scan['localId'] == 20 and len(scan['result']) == 10

        client.send({'localId': 22, 'local': 'list', 'force': True})
        client.send({'id': 24, 'method': 'mock/ping'})
        assert client.receive(client.deadline(2)) == {'id': 24, 'result': 'pong'}
        client.send({'localId': 23, 'local': 'write', 'path': '.blueprint/queued.md',
                     'expected': None, 'text': 'must remain unstarted'})
        closing = time.monotonic()
    closing_elapsed = time.monotonic() - closing
    assert closing_elapsed < 2, 'Local scan trapped EOF cleanup'
    assert client.process.poll() == 0
    assert not (root / '.blueprint/queued.md').exists(), 'Queued mutation ran after disconnect'
print(f'Local scan isolation and queued mutation cancellation checks passed (reply {elapsed:.3f}s, scan {scan_elapsed:.3f}s, shutdown {closing_elapsed:.3f}s)')

# The leader can exit while a descendant still holds its stdout descriptor.
# Report the exit without requiring the app to close its input first, and
# preserve the buffered terminal event that preceded the exit.
for detached in (False, True):
    with tempfile.TemporaryDirectory(prefix='blueprint-relay-leader-exit-') as tmp:
        fake = Path(tmp) / 'leader-exit-codex'
        heartbeat = Path(tmp) / 'heartbeat'
        fake.write_text(f'''#!/usr/bin/env python3
import json, subprocess, sys, time
import os
child = subprocess.Popen([sys.executable, '-c', {HEARTBEAT_PROGRAM!r}, {str(heartbeat)!r}], start_new_session={detached!r})
print(json.dumps({{'method': 'mock/ready', 'params': {{'pid': os.getpid(), 'child': child.pid}}}}), flush=True)
for line in sys.stdin:
    if json.loads(line).get('method') == 'mock/exit':
        print(json.dumps({{'method': 'turn/completed', 'params': {{'turn': {{'status': 'completed'}}}}}}), flush=True)
        break
''')
        fake.chmod(0o700)
        child_pid = None
        try:
            with ProtocolProcess([str(helper), str(fake)], timeout=5) as client:
                params = client.receive()['params']
                child_pid = params['child']
                wait_for_heartbeat(heartbeat, previous=1)
                client.send({'method': 'mock/exit'})
                assert client.receive()['method'] == 'turn/completed'
                began = time.monotonic()
                try:
                    client.receive(client.deadline(4))
                except RuntimeError as error:
                    if detached:
                        assert 'output pipe remained open' in str(error)
                    else:
                        assert 'server exited' in str(error)
                else:
                    raise AssertionError('Leader exit was never reported')
                assert time.monotonic() - began < 4
            assert_server_reaped(params['pid'])
            if not detached:
                assert_heartbeat_stopped(heartbeat)
                child_pid = None
            else:
                # An unrelated session's work continues until this fixture cleans up its own child.
                wait_for_heartbeat(heartbeat, previous=heartbeat.stat().st_size)
        finally:
            if child_pid is not None:
                try:
                    os.kill(child_pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
print('Leader exit with inherited and independently detached pipe descriptors checks passed')

# Actual malformed and overloaded input failures must disconnect explicitly,
# never execute an incomplete mutation or leave an owned server running.
with tempfile.TemporaryDirectory(prefix='blueprint-relay-truncated-') as tmp:
    root = Path(tmp)
    fake = root / 'idle-codex'
    fake.write_text('''#!/usr/bin/env python3
import json, os, time
print(json.dumps({'method': 'mock/ready', 'params': {'pid': os.getpid()}}), flush=True)
time.sleep(60)
''')
    fake.chmod(0o700)
    for overflow in (False, True):
        client = ProtocolProcess([str(helper), str(fake)], timeout=5, stderr=subprocess.DEVNULL)
        child_pid = None
        try:
            child_pid = client.receive()['params']['pid']
            if overflow:
                client.send({'method': 'turn/start', 'params': {'text': 'x' * 2_000_000}})
                for index in range(32):
                    try:
                        client.send({'id': index + 1, 'method': 'mock/queued'})
                    except BrokenPipeError:
                        break
                expected_reason = 'queue became unavailable'
            else:
                assert client.request('select', {'root': str(root)}, local=True)['version'] == 1
                incomplete = json.dumps({'localId': 2, 'local': 'write', 'path': '.blueprint/truncated.md',
                                         'expected': None, 'text': 'must not run'}).encode()
                assert os.write(client.process.stdin.fileno(), incomplete) == len(incomplete)
                client.process.stdin.close()
                expected_reason = 'frame was truncated'
            try:
                client.receive(client.deadline(3))
            except RuntimeError as error:
                assert expected_reason in str(error)
            else:
                raise AssertionError('Invalid input did not disconnect')
            try:
                client.close()
            except RuntimeError as error:
                assert 'exited with status' in str(error)
            else:
                raise AssertionError('Fatal protocol failure exited successfully')
            assert not (root / '.blueprint/truncated.md').exists()
            assert_server_reaped(child_pid)
            child_pid = None
        finally:
            try:
                client.close()
            except RuntimeError:
                pass
            if child_pid is not None:
                try:
                    os.kill(child_pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
print('Truncated input, bounded queue overflow and fatal cleanup checks passed')

# Normal app EOF gives the owned server a brief chance to save its state, while
# the stalled-child and fatal protocol tests still verify bounded shutdown.
with tempfile.TemporaryDirectory(prefix='blueprint-relay-graceful-') as tmp:
    root = Path(tmp)
    sentinel = root / 'clean-eof'
    fake = root / 'graceful-codex'
    fake.write_text(f'''#!/usr/bin/env python3
import json, sys, time
from pathlib import Path
print(json.dumps({{'method':'mock/ready'}}), flush=True)
for line in sys.stdin:
    pass
time.sleep(0.05)
Path({str(sentinel)!r}).write_text('flushed on EOF')
''')
    fake.chmod(0o700)
    with ProtocolProcess([str(helper), str(fake)], timeout=5) as client:
        assert client.receive()['method'] == 'mock/ready'
        began = time.monotonic()
    assert sentinel.read_text() == 'flushed on EOF'
    elapsed = time.monotonic() - began
    assert elapsed < 2, 'Graceful server exit exceeded the shutdown bound'
print(f'Normal EOF graceful session flush check passed ({elapsed:.3f}s)')


# The live scripts must refuse inference when the actual session or usage
# response differs from the application's confirmed boundary.
with tempfile.TemporaryDirectory(prefix='blueprint-session-boundaries-') as tmp:
    root = str(Path(tmp).resolve())
    plan = {
        'modelProvider': 'openai', 'cwd': root, 'approvalPolicy': 'never',
        'sandbox': {'type': 'readOnly', 'networkAccess': False},
        'runtimeWorkspaceRoots': [], 'isolatedDynamicTools': True,
        'thread': {'id': 'fixture-plan', 'cwd': root, 'modelProvider': 'openai',
                   'ephemeral': True, 'environments': []},
    }
    assert confirmed_planning_thread(plan, root) == 'fixture-plan'
    development = {
        'modelProvider': 'openai', 'cwd': root, 'approvalPolicy': 'on-request',
        'approvalsReviewer': 'user',
        'sandbox': {'type': 'workspaceWrite', 'networkAccess': False, 'writableRoots': [root + '/src']},
        'runtimeWorkspaceRoots': [root],
        'thread': {'id': 'fixture-build', 'cwd': root, 'modelProvider': 'openai', 'ephemeral': False},
    }
    assert confirmed_development_thread(development, root) == 'fixture-build'
    for validator, accepted, patches in [
        (confirmed_planning_thread, plan, [
            {'modelProvider': 'other'}, {'cwd': root + '-outside'},
            {'sandbox': {'type': 'readOnly', 'networkAccess': True}},
            {'runtimeWorkspaceRoots': [root]}, {'isolatedDynamicTools': False}, {'approvalPolicy': 'on-request'},
            {'thread': {**plan['thread'], 'environments': None}},
            {'thread': {**plan['thread'], 'ephemeral': False}},
        ]),
        (confirmed_development_thread, development, [
            {'modelProvider': 'other'}, {'cwd': root + '-outside'},
            {'sandbox': {'type': 'workspaceWrite', 'networkAccess': False, 'writableRoots': [root + '-outside']}},
            {'runtimeWorkspaceRoots': []}, {'approvalsReviewer': 'other'}, {'approvalPolicy': 'never'},
            {'thread': {**development['thread'], 'ephemeral': True}},
        ]),
    ]:
        for patch in patches:
            invalid = copy.deepcopy(accepted)
            invalid.update(patch)
            try:
                validator(invalid, root)
            except RuntimeError:
                pass
            else:
                raise AssertionError(f'Unexpected session boundary accepted: {patch}')
assert included_usage_allowed({'ordinaryUsageAllowed': True})
assert not included_usage_allowed({'ordinaryUsageAllowed': False})
assert not included_usage_allowed({'ordinaryUsageAllowed': True, 'rateLimits': {'spendControlReached': True}})
assert not included_usage_allowed({'ordinaryUsageAllowed': True, 'rateLimitsByLimitId': {'codex': {'primary': {'usedPercent': 100}}}})
assert included_usage_allowed({'ordinaryUsageAllowed': True, 'rateLimits': {'primary': None, 'spendControlReached': None}})
assert included_usage_allowed({'ordinaryUsageAllowed': True, 'rateLimitsByLimitId': {'codex': {'primary': {'usedPercent': 99}}}})
assert not included_usage_allowed({'ordinaryUsageAllowed': 1})
for malformed in ({'rateLimits': []}, {'rateLimitsByLimitId': {'codex': 1}},
                  {'rateLimits': {'spendControlReached': 0}}, {'rateLimits': {'primary': []}},
                  {'rateLimits': {'primary': {'usedPercent': True}}},
                  {'rateLimits': {'primary': {'usedPercent': -1}}},
                  {'rateLimits': {'primary': {'usedPercent': 12.5}}}):
    assert not included_usage_allowed({'ordinaryUsageAllowed': True, **malformed}), malformed
print('Live-check session, provider, scope and included-allowance boundary fixtures passed')


# Callback verification must not report success for a failed turn, absent callback,
# or callback from an unrelated turn. Load only the verifier, never the live CLI.
verify_callback_turn = runpy.run_path(str(Path(__file__).with_name('check-integrations.py')))['verify_callback_turn']


class CallbackFixture:
    """Supply disposable protocol events and capture responses without invoking inference."""

    def __init__(self, events):
        self.events = iter(events)
        self.responses = []

    def deadline(self, seconds):
        return time.monotonic() + seconds

    def next_event(self, deadline):
        assert time.monotonic() < deadline
        return next(self.events)

    def send(self, message, deadline):
        assert time.monotonic() < deadline
        self.responses.append(message)


question_method = 'item/tool/requestUserInput'
permission_method = 'item/permissions/requestApproval'
question = {'id': 'question', 'method': question_method, 'params': {
    'threadId': 'thread', 'turnId': 'turn',
    'questions': [{'id': 'color', 'options': [{'label': 'Green'}]}],
}}
permission = {'id': 'permission', 'method': permission_method, 'params': {
    'threadId': 'thread', 'turnId': 'turn',
}}
terminal = {'method': 'turn/completed', 'params': {
    'threadId': 'thread', 'turn': {'id': 'turn', 'status': 'completed'},
}}
fixture = CallbackFixture([question, terminal])
verify_callback_turn(fixture, 'thread', 'turn', question_method)
assert fixture.responses == [{'id': 'question', 'result': {'answers': {'color': {'answers': ['Green']}}}}]
fixture = CallbackFixture([permission, terminal])
verify_callback_turn(fixture, 'thread', 'turn', permission_method)
assert fixture.responses == [{'id': 'permission', 'result': {'permissions': {}, 'scope': 'turn'}}]
foreign = copy.deepcopy(question)
foreign['params']['turnId'] = 'foreign'
for events, expected_message in [
    ([terminal], 'was not observed'),
    ([foreign, terminal], 'was not observed'),
    ([permission, terminal], 'was not observed'),
    ([question, {'method': 'turn/completed', 'params': {'threadId': 'thread', 'turn': {'id': 'turn', 'status': 'failed'}}}], 'status failed'),
]:
    fixture = CallbackFixture(events)
    try:
        verify_callback_turn(fixture, 'thread', 'turn', question_method)
    except RuntimeError as error:
        assert expected_message in str(error), error
    else:
        raise AssertionError('Incomplete callback verification was incorrectly accepted')
    if events[0] == foreign or events[0] == permission:
        assert 'error' in fixture.responses[0]
print('Live callback completion, matching turn and denied-permission fixtures passed')
