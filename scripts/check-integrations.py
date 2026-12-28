"""Official App Server verification: isolated login and current account; optional disposable callbacks."""
import argparse
import os
from pathlib import Path
import shutil
import tempfile
from urllib.parse import urlparse

from relay_client import ProtocolProcess, confirmed_development_thread, require_managed_usage


class Client(ProtocolProcess):
    """Own an initialized helper process for official App Server checks."""

    def __init__(self, env):
        helper = Path(os.environ.get('BLUEPRINT_TEST_HELPER',
                                     Path(__file__).resolve().parents[1] / 'dist/Blueprint.app/Contents/Resources/blueprint-engine'))
        codex = shutil.which('codex')
        if not codex:
            raise RuntimeError('Codex executable was not found')
        super().__init__([str(helper), codex], env=env)
        try:
            self.request('initialize', {
                'clientInfo': {'name': 'blueprint-integration-check', 'version': '1'},
                'capabilities': {'experimentalApi': True},
            })
            self.send({'method': 'initialized'})
        except Exception as error:
            self.__exit__(type(error), error, error.__traceback__)
            raise


def check_login():
    """Exercise a real fresh sign-in attempt without logging into or out of the user's profile."""
    with tempfile.TemporaryDirectory(prefix='blueprint-login-') as home:
        with Client(dict(os.environ, CODEX_HOME=home)) as client:
            assert not client.request('account/read', {'refreshToken': False}).get('account')
            login = client.request('account/login/start', {'type': 'chatgpt'})
            url = urlparse(login['authUrl'])
            host = url.hostname or ''
            assert url.scheme == 'https' and (host == 'openai.com' or host.endswith('.openai.com'))
            assert url.username is None and url.password is None
            client.request('account/login/cancel', {'loginId': login['loginId']})
            print('Fresh isolated profile: official sign-in URL issued and cancelled.')


def check_account(client):
    """Request normal managed refresh and verify included usage access."""
    require_managed_usage(client)
    print('Managed sign-in refresh and included allowance verified.')


def check_history(client, root):
    """Confirm the supported saved history interface without loading an external thread."""
    listing = client.request('thread/list', {'cwd': str(root.resolve()), 'currentAccountOnly': True, 'limit': 40})
    for thread in listing['data']:
        latest = client.request('thread/turns/list', {'threadId': thread['id'], 'limit': 1,
                                                     'sortDirection': 'desc', 'itemsView': 'full', 'deferImages': True})['data']
        if latest:
            assert 'items' in latest[0] and 'status' in latest[0]
            print('Project session:', thread.get('historyMode'), 'history available; saved status:', latest[0]['status'])


def verify_callback_turn(client, thread, turn, expected_method):
    """Require the requested callback and successful completion from its own turn."""
    observed = False
    deadline = client.deadline(300)
    while True:
        event = client.next_event(deadline)
        method = event.get('method')
        params = event.get('params', {})
        belongs = params.get('threadId') == thread and params.get('turnId') == turn
        if belongs and method == expected_method and 'id' in event:
            if method == 'item/tool/requestUserInput':
                answers = {}
                for q in params.get('questions', []):
                    options = q.get('options') or []
                    answers[q['id']] = {'answers': [options[0]['label'] if options else 'Blue']}
                if not answers:
                    raise RuntimeError('User-input callback did not contain any questions')
                response = {'answers': answers}
            else:
                response = {'permissions': {}, 'scope': 'turn'}
            client.send({'id': event['id'], 'result': response}, deadline)
            observed = True
        elif 'id' in event and method:
            client.send({'id': event['id'], 'error': {'code': -32601, 'message': 'Unsupported in test'}}, deadline)
        elif method == 'turn/completed' and params.get('threadId') == thread and params['turn']['id'] == turn:
            status = params['turn']['status']
            print('Disposable callback turn:', status)
            if status != 'completed':
                raise RuntimeError(f'Disposable callback turn ended with status {status}')
            if not observed:
                raise RuntimeError(f'Callback verification incomplete: {expected_method} was not observed')
            return


def callbacks(client):
    """Exercise requested inputs and denied permissions in a disposable workspace when exposed by the model."""
    observed = set()
    models = client.request('model/list', {})['data']
    choice = next((entry for entry in models if entry.get('isDefault')), models[0] if models else None)
    if choice is None:
        raise RuntimeError('The App Server did not advertise a model')
    model = choice['id']
    efforts = [entry['reasoningEffort'] for entry in choice.get('supportedReasoningEfforts', [])]
    effort = 'low' if 'low' in efforts else choice.get('defaultReasoningEffort', 'medium')
    with tempfile.TemporaryDirectory(prefix='blueprint-callbacks-') as folder:
        policy = {'granular': {'request_permissions': True, 'rules': True, 'sandbox_approval': True, 'mcp_elicitations': False, 'skill_approval': False}}
        result = client.request('thread/start', {'cwd': folder, 'sandbox': 'workspace-write',
            'approvalPolicy': policy, 'approvalsReviewer': 'user', 'modelProvider': 'openai',
            'runtimeWorkspaceRoots': [str(Path(folder).resolve())], 'model': model, 'allowProviderModelFallback': False,
            'config': {'features.request_permissions_tool': True, 'features.default_mode_request_user_input': True}})
        thread = confirmed_development_thread(result, folder, approval_policy=policy)
        for text, mode, expected in [
            ('For a harmless client integration test, call request_user_input to ask me to choose between dummy options Blue and Green. Do not write files. Finish once you receive my choice.', 'plan', 'item/tool/requestUserInput'),
            ('For a harmless approval integration test, call request_permissions to request network permission only. Do not use the network or write files; the client will deny permission. Then finish.', 'default', 'item/permissions/requestApproval'),
        ]:
            require_managed_usage(client)
            started = client.request('turn/start', {'threadId': thread, 'input': [{'type': 'text', 'text': text}],
                'collaborationMode': {'mode': mode, 'settings': {'model': model, 'reasoning_effort': effort}}})
            turn = started['turn']['id']
            verify_callback_turn(client, thread, turn, expected)
            observed.add(expected)
    print('Live callbacks observed:', ', '.join(sorted(observed)) or 'none')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--project', type=Path, help='Inspect saved session metadata for this project only')
    parser.add_argument('--callbacks', action='store_true', help='Use included plan inference in a temporary workspace to test callbacks')
    args = parser.parse_args()
    check_login()
    with Client(os.environ.copy()) as client:
        check_account(client)
        if args.project:
            check_history(client, args.project)
        if args.callbacks:
            callbacks(client)
