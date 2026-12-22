"""Local maintenance runner. No shell interpolation or configurable executable paths."""
from collections import deque
from datetime import datetime, timezone
from pathlib import Path
import os
import json
import tempfile
import platform
import shutil
import stat
import subprocess
import threading

INSTALL = Path('/usr/local/lib/pi-maintenance')
TASKS = {'os-update': 'update_pi_os.sh', 'firmware-update': 'update_pi_firmware.sh',
         'pip-update': 'update_pip.sh', 'docker-cleanup': 'docker_cleanup.sh', 'pi-apps-update': 'update_pi_apps.sh'}
AUTHORITY = '127.0.0.1:8765'
ORIGIN = 'http://127.0.0.1:8765'


def valid_request(host, origin, client, method, header):
    return (host == AUTHORITY and client == '127.0.0.1'
            and origin in (None, ORIGIN)
            and (method in ('GET', 'HEAD') or
                 (origin == ORIGIN and header == '1')))


def trusted_script(path):
    """Reject symlinks and writable ancestors before a privileged execution."""
    for item in (path, *path.parents):
        info = item.lstat()
        if stat.S_ISLNK(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022:
            raise PermissionError('Installed script and ancestors must be root-owned and not writable by others')
    if not path.is_file():
        raise PermissionError('Installed task must be a regular file')


def read_text(path, fallback='Unavailable'):
    try:
        return Path(path).read_text(encoding='utf-8')[:4096].strip('\x00\n')
    except (OSError, UnicodeError):
        return fallback


def is_pi():
    model = read_text('/proc/device-tree/model', '').lower()
    cpu = read_text('/proc/cpuinfo', '').lower()
    return 'raspberry pi' in model or any(marker in cpu for marker in ('raspberry pi', 'bcm2708', 'bcm2709', 'bcm2711'))


def docker_usage():
    try:
        result = subprocess.run(['/usr/bin/docker', 'system', 'df'], stdin=subprocess.DEVNULL,
                                capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=0.5,
                                env={'PATH': '/usr/bin:/bin', 'HOME': str(Path.home())})
        return result.stdout[:4096] if result.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def status():
    usage = shutil.disk_usage('/')
    return {'model': read_text('/proc/device-tree/model', 'Non-Pi / unknown'),
            'os': platform.freedesktop_os_release().get('PRETTY_NAME', platform.system()),
            'uptime_seconds': read_text('/proc/uptime').split()[0],
            'disk': {'total': usage.total, 'free': usage.free, 'used': usage.used},
            'is_pi': is_pi(), 'docker_usage': docker_usage()}


class StateStore:
    """Private bounded per-task records. No settings or credentials are stored."""
    def __init__(self, directory):
        self.directory = Path(directory)

    def prepare(self):
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        info = self.directory.lstat()
        if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise PermissionError('Dashboard state directory must be private and owned by the current user')

    def write(self, name, text):
        self.prepare()
        descriptor, temporary = tempfile.mkstemp(dir=self.directory)
        try:
            with os.fdopen(descriptor, 'w', encoding='utf-8') as stream:
                stream.write(text)
            os.replace(temporary, self.directory / name)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    def read(self, name):
        self.prepare()
        try:
            descriptor = os.open(self.directory / name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        except FileNotFoundError:
            return ''
        with os.fdopen(descriptor, encoding='utf-8') as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise PermissionError('Dashboard state files must be private regular files')
            return stream.read(2097152)


class Runner:
    def __init__(self, state_dir=None):
        self.lock = threading.Lock()
        self.active = False
        self.last = None
        self.history = {}
        self.output = {}
        self.store = StateStore(state_dir or Path.home() / '.local/state/pi-maintenance-webui')
        self.loaded = False

    def _load(self):
        if self.loaded:
            return
        for task in TASKS:
            try:
                record = json.loads(self.store.read(task + '.json') or '{}')
                if record and isinstance(record, dict) and record.get('task') == task:
                    if record.get('result') == 'running':
                        record['result'] = 'unknown after server restart; check system before running again'
                    tail = record.pop('output', '')
                    self.history[task] = record
                    self.output[task] = deque(tail.splitlines()[-1000:], maxlen=1000)
            except ValueError:
                continue
        self.last = max(self.history.values(), key=lambda record: str(record.get('started', '')), default=None)
        self.loaded = True

    def _persist(self, task):
        tail = '\n'.join(self.output[task]).encode('utf-8')[-262144:].decode('utf-8', errors='ignore')
        self.store.write(task + '.json', json.dumps({**self.history[task], 'output': tail}, ensure_ascii=False))

    def snapshot(self, errors=False, task=None, lines=100):
        if task is not None and task not in TASKS:
            raise ValueError('Unknown task')
        with self.lock:
            self._load()
            selected = task or (self.last['task'] if self.last else None)
            output = list(self.output.get(selected, []))
            if errors:
                output = [line for line in output if any(word in line.lower() for word in ('error', 'fail', 'fatal'))]
            return {'active': self.active, 'last': dict(self.last) if self.last else None,
                    'tasks': {key: dict(self.history.get(key, {'result': 'never run', 'started': '—'})) for key in TASKS},
                    'lines': output[-max(1, min(lines, 1000)):]}

    def start(self, task):
        if task not in TASKS:
            raise ValueError('Unknown task')
        if os.geteuid() == 0:
            raise PermissionError('Run the web UI as your normal user')
        if task in ('pip-update', 'pi-apps-update') and not is_pi():
            raise PermissionError('This task is available only on Raspberry Pi')
        path = INSTALL / TASKS[task]
        trusted_script(path)
        with self.lock:
            self._load()
            if self.active:
                raise RuntimeError('A task is already running')
            self.last = {'task': task, 'started': datetime.now(timezone.utc).isoformat(), 'result': 'running'}
            self.history[task] = self.last
            self.output[task] = deque(maxlen=1000)
            try:
                self._persist(task)
            except OSError:
                self.last['result'] = 'Unable to persist task start; no task launched'
                raise
            self.active = True
        command = [str(path)] if task == 'pi-apps-update' else ['/usr/bin/sudo', '-n', '--', str(path)]
        try:
            threading.Thread(target=self._run, args=(command, task), daemon=True).start()
        except Exception:
            with self.lock:
                self.active = False
                self.last['result'] = 'Unable to start worker'
                self._persist(task)
            raise

    def _run(self, command, task):
        environment = {'PATH': '/usr/sbin:/usr/bin:/sbin:/bin', 'HOME': str(Path.home()),
                       'USER': os.environ.get('USER', ''), 'LANG': 'C.UTF-8'}
        result = 'failed'
        try:
            with subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, encoding='utf-8', errors='replace',
                                  env=environment, cwd='/', start_new_session=True) as process:
                while True:
                    line = process.stdout.readline(4096)
                    if not line:
                        break
                    with self.lock:
                        self.output[task].append(line.rstrip())
                result = 'success' if process.wait() == 0 else 'failed'
        except OSError as error:
            with self.lock:
                self.output[task].append('Error: ' + str(error))
        finally:
            with self.lock:
                self.active = False
                self.history[task]['result'] = result
                self.history[task]['finished'] = datetime.now(timezone.utc).isoformat()
                try:
                    self._persist(task)
                except OSError:
                    self.output[task].append('Error: unable to persist task history')
