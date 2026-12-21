"""Safety checks without launching maintenance or requiring a running web server."""
import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch, MagicMock

from webui.core import Runner, valid_request, trusted_script, docker_usage, StateStore, status, read_text, is_pi


class SafetyTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)

    def runner(self):
        return Runner(self.directory.name)

    def test_browser_boundary(self):
        good = ('127.0.0.1:8765', 'http://127.0.0.1:8765', '127.0.0.1', 'POST', '1')
        self.assertTrue(valid_request(*good))
        for index, value in [(0, 'evil.example:8765'), (1, 'https://evil.example'),
                             (2, '10.0.0.2'), (4, None), (1, None)]:
            args = list(good)
            args[index] = value
            self.assertFalse(valid_request(*args))
        self.assertTrue(valid_request(good[0], None, good[2], 'GET', None))

    def test_rejects_untrusted_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'task.sh'
            path.write_text('exit 0')
            path.chmod(0o777)
            with self.assertRaises(PermissionError):
                trusted_script(path)
            link = Path(directory) / 'link'
            link.symlink_to(path)
            with self.assertRaises(PermissionError):
                trusted_script(link)

    def test_allowlist_root_refusal_and_single_job(self):
        runner = self.runner()
        with self.assertRaises(ValueError):
            runner.start('../../bin/sh')
        with patch('webui.core.os.geteuid', return_value=0):
            with self.assertRaises(PermissionError):
                runner.start('pi-apps-update')
        with patch('webui.core.os.geteuid', return_value=1000), patch('webui.core.trusted_script'), patch('webui.core.is_pi', return_value=True), \
                patch('webui.core.threading.Thread') as thread:
            runner.start('os-update')
            self.assertEqual(thread.call_args.kwargs['args'][0],
                             ['/usr/bin/sudo', '-n', '--', '/usr/local/lib/pi-maintenance/update_pi_os.sh'])
            with self.assertRaises(RuntimeError):
                runner.start('docker-cleanup')
        runner = self.runner()
        with patch('webui.core.os.geteuid', return_value=1000), patch('webui.core.trusted_script'), patch('webui.core.is_pi', return_value=True), \
                patch('webui.core.threading.Thread') as thread:
            runner.start('pi-apps-update')
            self.assertEqual(thread.call_args.kwargs['args'][0],
                             ['/usr/local/lib/pi-maintenance/update_pi_apps.sh'])

    def test_bounded_logs_result_and_clean_environment(self):
        runner = self.runner()
        runner.active = True
        runner.last = {'task': 'os-update'}
        runner.history['os-update'] = runner.last
        from collections import deque
        runner.output['os-update'] = deque(maxlen=1000)
        runner.loaded = True
        process = MagicMock()
        process.stdout = io.StringIO(('ordinary output\n' * 1100) + 'ERROR: failed\n')
        process.wait.return_value = 1
        process.__enter__.return_value = process
        with patch('webui.core.subprocess.Popen', return_value=process) as popen:
            runner._run(['/fake/task'], 'os-update')
            self.assertNotIn('BASH_ENV', popen.call_args.kwargs['env'])
            self.assertFalse(popen.call_args.kwargs.get('shell', False))
        self.assertFalse(runner.active)
        self.assertEqual(runner.last['result'], 'failed')
        self.assertEqual(len(runner.output['os-update']), 1000)
        self.assertEqual(len(runner.snapshot()['lines']), 100)
        self.assertEqual(runner.snapshot(True)['lines'], ['ERROR: failed'])

    def test_spawn_failure_releases_job(self):
        runner = self.runner()
        runner.active = True
        runner.last = {'task': 'os-update'}
        runner.history['os-update'] = runner.last
        from collections import deque
        runner.output['os-update'] = deque(maxlen=1000)
        runner.loaded = True
        with patch('webui.core.subprocess.Popen', side_effect=OSError('unavailable')):
            runner._run(['/fake/task'], 'os-update')
        self.assertFalse(runner.active)
        self.assertEqual(runner.last['result'], 'failed')
        self.assertIn('Error:', runner.snapshot()['lines'][0])

    def test_persistence_permissions_and_log_bounds(self):
        runner = self.runner()
        runner.history['os-update'] = {'task': 'os-update', 'result': 'success', 'started': '2026-12-21'}
        runner.output['os-update'] = ['x' * 4096] * 1000
        runner._persist('os-update')
        fresh = self.runner().snapshot(task='os-update')
        self.assertEqual(fresh['tasks']['os-update']['result'], 'success')
        log = Path(self.directory.name) / 'os-update.log'
        self.assertLessEqual(log.stat().st_size, 262144)
        self.assertEqual(log.stat().st_mode & 0o777, 0o600)
        log.unlink()
        log.symlink_to('/etc/passwd')
        store = StateStore(self.directory.name)
        with self.assertRaises(OSError):
            store.read('os-update.log')

    def test_success_and_non_pi_guard(self):
        runner = self.runner()
        for task in ('pip-update', 'pi-apps-update'):
            with self.subTest(task=task), patch('webui.core.os.geteuid', return_value=1000), \
                    patch('webui.core.is_pi', return_value=False):
                with self.assertRaises(PermissionError):
                    runner.start(task)
        with patch('webui.core.os.geteuid', return_value=1000), patch('webui.core.trusted_script'), \
                patch('webui.core.threading.Thread'):
            runner.start('firmware-update')
        process = MagicMock()
        process.stdout = io.StringIO('Completed successfully\n')
        process.wait.return_value = 0
        process.__enter__.return_value = process
        with patch('webui.core.subprocess.Popen', return_value=process):
            runner._run(['/fake/task'], 'firmware-update')
        self.assertEqual(self.runner().snapshot()['tasks']['firmware-update']['result'], 'success')

    def test_optional_docker_is_bounded_and_unprivileged(self):
        import subprocess
        with patch('webui.core.subprocess.run') as run:
            run.return_value.stdout = 'Docker usage'
            run.return_value.returncode = 0
            self.assertEqual(docker_usage(), 'Docker usage')
            self.assertEqual(run.call_args.args[0], ['/usr/bin/docker', 'system', 'df'])
            self.assertLessEqual(run.call_args.kwargs['timeout'], 1)
            run.side_effect = subprocess.TimeoutExpired('docker', 0.5)
            self.assertIsNone(docker_usage())

    def test_device_detection_and_status_fallbacks(self):
        missing = Path(self.directory.name) / 'missing'
        self.assertEqual(read_text(missing, 'fallback'), 'fallback')
        model = Path(self.directory.name) / 'model'
        model.write_text('Raspberry Pi 5\x00\n')
        self.assertEqual(read_text(model), 'Raspberry Pi 5')
        with patch('webui.core.read_text', side_effect=['Generic board', 'Hardware: BCM2711']):
            self.assertTrue(is_pi())
        with patch('webui.core.read_text', return_value='Generic board'):
            self.assertFalse(is_pi())
        with patch('webui.core.read_text', side_effect=['Raspberry Pi 5', '120.25 90.0']), \
                patch('webui.core.platform.freedesktop_os_release', return_value={'PRETTY_NAME': 'Test Linux'}), \
                patch('webui.core.is_pi', return_value=True), patch('webui.core.docker_usage', return_value=None):
            result = status()
        self.assertEqual(result['os'], 'Test Linux')
        self.assertEqual(result['uptime_seconds'], '120.25')
        self.assertGreater(result['disk']['total'], 0)

    def test_unsafe_state_modes_and_failed_atomic_write(self):
        store = StateStore(self.directory.name)
        Path(self.directory.name).chmod(0o755)
        with self.assertRaises(PermissionError):
            store.prepare()
        Path(self.directory.name).chmod(0o700)
        store.write('os-update.log', 'private')
        (Path(self.directory.name) / 'os-update.log').chmod(0o644)
        with self.assertRaises(PermissionError):
            store.read('os-update.log')
        before = set(Path(self.directory.name).iterdir())
        with patch('webui.core.os.replace', side_effect=OSError('disk unavailable')):
            with self.assertRaises(OSError):
                store.write('os-update.json', '{}')
        self.assertEqual(set(Path(self.directory.name).iterdir()), before)

    def test_restart_unknown_and_corrupt_history(self):
        store = StateStore(self.directory.name)
        store.write('os-update.json', '{"task":"os-update","result":"running","started":"2026-12-21"}')
        store.write('docker-cleanup.json', '{broken JSON')
        snapshot = self.runner().snapshot()
        self.assertIn('unknown after server restart', snapshot['tasks']['os-update']['result'])
        self.assertEqual(snapshot['tasks']['docker-cleanup']['result'], 'never run')

    def test_worker_start_failure_persists_failure_and_unlocks(self):
        runner = self.runner()
        with patch('webui.core.os.geteuid', return_value=1000), patch('webui.core.trusted_script'), \
                patch('webui.core.threading.Thread') as thread:
            thread.return_value.start.side_effect = RuntimeError('threads exhausted')
            with self.assertRaises(RuntimeError):
                runner.start('os-update')
        self.assertFalse(runner.active)
        self.assertEqual(self.runner().snapshot()['tasks']['os-update']['result'], 'Unable to start worker')

    def test_final_persistence_failure_is_reported_in_memory(self):
        runner = self.runner()
        with patch('webui.core.os.geteuid', return_value=1000), patch('webui.core.trusted_script'), \
                patch('webui.core.threading.Thread'):
            runner.start('os-update')
        with patch('webui.core.subprocess.Popen', side_effect=OSError('unavailable')), \
                patch.object(runner, '_persist', side_effect=OSError('disk full')):
            runner._run(['/fake/task'], 'os-update')
        self.assertFalse(runner.active)
        self.assertIn('Error: unable to persist task history', runner.snapshot()['lines'])

    def test_initial_persistence_failures_never_launch_or_leave_running_records(self):
        for suffix in ('.log', '.json'):
            with self.subTest(suffix=suffix), tempfile.TemporaryDirectory() as directory:
                runner = Runner(directory)
                write = runner.store.write

                def failing_write(name, text):
                    if name.endswith(suffix):
                        raise OSError('disk full')
                    write(name, text)

                with patch('webui.core.os.geteuid', return_value=1000), patch('webui.core.trusted_script'), \
                        patch('webui.core.threading.Thread') as thread, \
                        patch.object(runner.store, 'write', side_effect=failing_write):
                    with self.assertRaises(OSError):
                        runner.start('os-update')
                    thread.assert_not_called()
                self.assertFalse(runner.active)
                self.assertIn('no task launched', runner.snapshot()['tasks']['os-update']['result'])
                self.assertEqual(Runner(directory).snapshot()['tasks']['os-update']['result'], 'never run')

    def test_utf8_output_survives_ascii_parent_locale(self):
        import subprocess
        import sys
        program = """
from webui.core import StateStore, read_text
import sys
store = StateStore(sys.argv[1])
text = chr(0x0219) + chr(0x1f680)
store.write('utf8.log', text)
assert store.read('utf8.log') == text
assert read_text(store.directory / 'utf8.log') == text
"""
        subprocess.run([sys.executable, '-X', 'utf8=0', '-c', program, self.directory.name],
                       env={'LC_ALL': 'C', 'PYTHONCOERCECLOCALE': '0'}, check=True)


if __name__ == '__main__':
    unittest.main()
