"""Exercise real ASGI routing and middleware with in-process requests."""
import asyncio
import json
import unittest
from unittest.mock import patch

from webui.app import app, lifespan


async def request(path='/', method='GET', host='127.0.0.1:8765', origin=None, custom=None):
    path, _, query = path.partition('?')
    headers = [(b'host', host.encode())]
    if origin is not None:
        headers.append((b'origin', origin.encode()))
    if custom is not None:
        headers.append((b'x-pi-maintenance', custom.encode()))
    scope = {'type': 'http', 'asgi': {'version': '3.0', 'spec_version': '2.4'},
             'http_version': '1.1', 'method': method, 'scheme': 'http', 'path': path,
             'raw_path': path.encode(), 'query_string': query.encode(), 'root_path': '',
             'headers': headers, 'client': ('127.0.0.1', 50000), 'server': ('127.0.0.1', 8765)}
    messages = []
    sent = False
    finished = asyncio.Event()

    async def receive():
        nonlocal sent
        if not sent:
            sent = True
            return {'type': 'http.request', 'body': b'', 'more_body': False}
        await finished.wait()
        return {'type': 'http.disconnect'}

    async def send(message):
        messages.append(message)
        if message['type'] == 'http.response.body' and not message.get('more_body', False):
            finished.set()

    await asyncio.wait_for(app(scope, receive, send), 5)
    code = next(message['status'] for message in messages if message['type'] == 'http.response.start')
    body = b''.join(message.get('body', b'') for message in messages)
    return code, body


class HTTPTests(unittest.IsolatedAsyncioTestCase):
    async def test_dashboard_and_host_boundary(self):
        code, body = await request()
        self.assertEqual(code, 200)
        self.assertIn(b'Pi Maintenance', body)
        code, _ = await request(host='attacker.example')
        self.assertEqual(code, 403)

    async def test_post_rejects_cross_origin_and_missing_header(self):
        with patch('webui.app.runner.start') as start:
            for origin, custom in [('https://attacker.example', '1'),
                                   ('http://127.0.0.1:8765', None), (None, '1')]:
                code, _ = await request('/api/run/os-update', 'POST', origin=origin, custom=custom)
                self.assertEqual(code, 403)
            start.assert_not_called()

    async def test_accepted_job_and_conflict(self):
        with patch('webui.app.runner.start') as start:
            code, body = await request('/api/run/os-update', 'POST', origin='http://127.0.0.1:8765', custom='1')
            self.assertEqual(code, 202)
            self.assertEqual(json.loads(body), {'accepted': 'os-update'})
            start.assert_called_once_with('os-update')
            start.side_effect = RuntimeError('A task is already running')
            code, _ = await request('/api/run/os-update', 'POST', origin='http://127.0.0.1:8765', custom='1')
            self.assertEqual(code, 409)

    async def test_unknown_task(self):
        code, _ = await request('/api/run/shell', 'POST', origin='http://127.0.0.1:8765', custom='1')
        self.assertEqual(code, 404)

    async def test_log_task_and_limit_validation(self):
        code, _ = await request('/api/logs/not-a-task')
        self.assertEqual(code, 404)
        with patch('webui.app.runner.snapshot', return_value={'lines': ['hello']}) as snapshot:
            code, body = await request('/api/logs/os-update')
            self.assertEqual(code, 200)
            snapshot.assert_called_once_with(False, 'os-update', 100)
            self.assertEqual(json.loads(body)['lines'], ['hello'])
        for count in ('0', '1001', 'invalid'):
            code, _ = await request('/api/logs/os-update?lines=' + count)
            self.assertEqual(code, 422)
        with patch('webui.app.runner.snapshot', return_value={'lines': []}) as snapshot:
            code, _ = await request('/api/logs/os-update?lines=25&errors_only=true')
            self.assertEqual(code, 200)
            snapshot.assert_called_once_with(True, 'os-update', 25)

    async def test_lifespan_refuses_root(self):
        with patch('webui.app.os.geteuid', return_value=0):
            with self.assertRaises(RuntimeError):
                async with lifespan(app):
                    self.fail('Root server started')
        with patch('webui.app.os.geteuid', return_value=1000):
            async with lifespan(app):
                pass

    async def test_status_and_permission_failure(self):
        with patch('webui.app.status', return_value={'is_pi': True}), \
                patch('webui.app.runner.snapshot', return_value={'tasks': {}}):
            code, body = await request('/api/status')
            self.assertEqual(code, 200)
            self.assertEqual(json.loads(body), {'is_pi': True, 'tasks': {}})
        with patch('webui.app.runner.start', side_effect=PermissionError('Pi-only task')):
            code, body = await request('/api/run/pip-update', 'POST', origin='http://127.0.0.1:8765', custom='1')
            self.assertEqual(code, 403)
            self.assertEqual(json.loads(body)['detail'], 'Pi-only task')


if __name__ == '__main__':
    unittest.main()
