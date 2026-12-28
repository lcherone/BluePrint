"""Live smoke test using only the bundled helper and managed ChatGPT login."""
import os
import shutil
import tempfile
from pathlib import Path

from relay_client import ProtocolProcess, confirmed_development_thread, confirmed_planning_thread, require_managed_usage

helper = Path(os.environ.get('BLUEPRINT_TEST_HELPER',
                             Path(__file__).resolve().parents[1] / 'dist/Blueprint.app/Contents/Resources/blueprint-engine'))
codex = shutil.which('codex')
if not codex:
    raise RuntimeError('Codex executable was not found')


def turn(client, thread, prompt, artifacts=None):
    """Stream one actual turn, retain early events and mediate scoped callbacks."""
    require_managed_usage(client)
    planning = artifacts is not None
    request = {'threadId': thread, 'input': [{'type': 'text', 'text': prompt}]}
    if planning:
        request['environments'] = []
    result = client.request('turn/start', request)
    turn_id = result['turn']['id']
    deadline = client.deadline(300)
    while True:
        event = client.next_event(deadline)
        method = event.get('method')
        params = event.get('params', {})
        event_turn = params.get('turnId') or (params.get('turn') or {}).get('id')
        belongs = params.get('threadId') == thread and event_turn == turn_id
        if method == 'item/tool/call' and belongs and planning and params.get('tool') == 'save_artifact':
            args = params['arguments']
            saved = client.request('write', {
                'path': args['path'], 'text': args['text'], 'expected': artifacts.get(args['path']),
            }, local=True)
            artifacts[args['path']] = saved['hash']
            client.send({'id': event['id'], 'result': {
                'success': True,
                'contentItems': [{'type': 'inputText', 'text': 'Saved ' + args['path']}],
            }}, deadline)
        elif method in ['item/commandExecution/requestApproval', 'item/fileChange/requestApproval'] and belongs:
            client.send({'id': event['id'], 'result': {'decision': 'decline'}}, deadline)
        elif 'id' in event and method:
            client.send({'id': event['id'], 'error': {'code': -32601, 'message': 'Unsupported test callback'}}, deadline)
        elif method == 'item/agentMessage/delta' and belongs:
            print(params['delta'], end='', flush=True)
        elif method == 'item/completed' and belongs:
            item = params.get('item', {})
            if item.get('type') in ['commandExecution', 'fileChange']:
                print('\nActivity:', item.get('type'), item.get('status'), flush=True)
        elif method == 'turn/completed' and belongs and params['turn']['id'] == turn_id:
            status = params['turn']['status']
            print('\nStatus:', status, flush=True)
            assert status == 'completed'
            return


with ProtocolProcess([str(helper), codex]) as client:
    client.request('initialize', {
        'clientInfo': {'name': 'blueprint-smoke', 'version': '0.1.0'},
        'capabilities': {'experimentalApi': True},
    })
    client.send({'method': 'initialized'})
    require_managed_usage(client)
    with tempfile.TemporaryDirectory(prefix='blueprint-e2e-') as folder:
        root = Path(folder)
        (root / 'existing.txt').write_text('preserve me')
        client.request('select', {'root': folder}, local=True)
        with tempfile.TemporaryDirectory(prefix='blueprint-plan-') as isolated:
            spec = {
                'type': 'function', 'name': 'save_artifact', 'description': 'Save a portable artifact under .blueprint',
                'inputSchema': {
                    'type': 'object', 'properties': {'path': {'type': 'string'}, 'text': {'type': 'string'}},
                    'required': ['path', 'text'], 'additionalProperties': False,
                },
            }
            result = client.request('thread/start', {
                'cwd': isolated, 'sandbox': 'read-only', 'approvalPolicy': 'never', 'environments': [],
                'modelProvider': 'openai', 'runtimeWorkspaceRoots': [], 'ephemeral': True,
                'isolatedDynamicTools': True, 'allowProviderModelFallback': False,
                'baseInstructions': 'You are a creative product partner. Use provided artifact tool.',
                'developerInstructions': 'Only save documents and design artifacts, never source.',
                'dynamicTools': [spec],
            })
            thread = confirmed_planning_thread(result, isolated)
            artifacts = {}
            turn(client, thread,
                 'Plan a tiny static palette gallery. Save .blueprint/product.md with a requirement to create index.html showing three color swatches and preserve existing.txt. Save .blueprint/designs/gallery/preview.html with a useful mockup. Use the tool for both.', artifacts)
            assert (root / '.blueprint/product.md').exists()
            assert (root / '.blueprint/designs/gallery/preview.html').exists()
            assert not (root / 'index.html').exists() and (root / 'existing.txt').read_text() == 'preserve me'
            before = {path.relative_to(root): path.read_bytes() for path in root.rglob('*') if path.is_file()}
            turn(client, thread,
                 'Offer five distinct creative directions for this gallery, in one short line each. Keep all alternatives exploratory and do not modify artifacts.', artifacts)
            after = {path.relative_to(root): path.read_bytes() for path in root.rglob('*') if path.is_file()}
            assert after == before
            assert not (root / 'index.html').exists()
            require_managed_usage(client)
        result = client.request('thread/start', {
            'cwd': folder, 'sandbox': 'workspace-write', 'approvalPolicy': 'on-request',
            'approvalsReviewer': 'user', 'modelProvider': 'openai',
            'runtimeWorkspaceRoots': [str(root.resolve())], 'allowProviderModelFallback': False,
        })
        thread = confirmed_development_thread(result, folder)
        print('Development thread:', thread, flush=True)
        turn(client, thread, 'Read .blueprint/product.md and implement it in the selected directory. Create index.html, preserve existing.txt. Verify the file.')
        assert (root / 'index.html').exists() and (root / 'existing.txt').read_text() == 'preserve me'
        print('LIVE SMOKE PASSED', flush=True)
