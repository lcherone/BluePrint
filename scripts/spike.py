"""Exercise the installed App Server using its managed ChatGPT session."""
import os
import shutil
import subprocess
import tempfile

from relay_client import ProtocolProcess, confirmed_planning_thread, require_managed_usage

codex = shutil.which('codex')
if not codex:
    raise RuntimeError('Codex executable was not found')
env = {key: value for key, value in os.environ.items()
       if key not in ('OPENAI_API_KEY', 'ACCESS_TOKEN', 'CODEX_API_KEY', 'OPENAI_BASE_URL')}
command = [codex, 'app-server', '--listen', 'stdio://', '-c', 'model_provider="openai"',
           '-c', 'forced_login_method="chatgpt"']
with ProtocolProcess(command, env=env, stderr=subprocess.DEVNULL) as client:
    client.request('initialize', {
        'clientInfo': {'name': 'blueprint', 'version': '0.1.0'},
        'capabilities': {'experimentalApi': True},
    })
    client.send({'method': 'initialized'})
    account = require_managed_usage(client)
    print('Account type:', account['type'], flush=True)
    models = client.request('model/list', {})
    print('Models:', [(entry.get('id'), entry.get('isDefault'), entry.get('defaultReasoningEffort'))
                      for entry in models['data']], flush=True)
    with tempfile.TemporaryDirectory(prefix='blueprint-spike-') as folder:
        result = client.request('thread/start', {
            'cwd': folder, 'sandbox': 'read-only', 'approvalPolicy': 'never', 'ephemeral': True,
            'modelProvider': 'openai', 'runtimeWorkspaceRoots': [], 'environments': [],
            'isolatedDynamicTools': True, 'allowProviderModelFallback': False,
            'baseInstructions': 'You are a creative product partner. Discuss ideas naturally.',
            'developerInstructions': 'No project writes.',
        })
        thread = confirmed_planning_thread(result, folder)
        print('Planner thread:', thread, 'sandbox', result.get('sandbox'), flush=True)
        require_managed_usage(client)
        started = client.request('turn/start', {
            'threadId': thread, 'environments': [],
            'input': [{'type': 'text', 'text': 'I have an idea for a tiny desktop app for collecting inspiring color palettes. Give two creative directions in two sentences.'}],
        })
        turn_id = started['turn']['id']
        deadline = client.deadline(300)
        while True:
            event = client.next_event(deadline)
            method = event.get('method')
            params = event.get('params', {})
            if 'id' in event and method:
                client.send({'id': event['id'], 'error': {'code': -32601, 'message': 'Unsupported test callback'}}, deadline)
            elif method == 'item/agentMessage/delta' and params.get('threadId') == thread and params.get('turnId') == turn_id:
                print(params['delta'], end='', flush=True)
            elif method == 'turn/completed' and params.get('threadId') == thread and params['turn']['id'] == turn_id:
                status = params['turn']['status']
                print('\nTerminal status:', status, flush=True)
                assert status == 'completed'
                break
