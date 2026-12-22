# Optional local dashboard

This opt-in dashboard provides system model, OS, uptime, disk space, optional Docker disk usage, each task’s last dashboard-triggered result and timestamp, and bounded task output with an error-line filter. It runs one maintenance job at a time without blocking HTTP requests. It does not configure credentials, cron, or maintenance settings. The existing installer does not install this optional UI.

## Setup

Requires Linux and Python 3.11 or newer. Install or update the suite to v1.2.0 or newer first using its documented installer so maintenance scripts live in the protected `/usr/local/lib/pi-maintenance` tree and preserve failures in their exit status. Verify `cat /usr/local/lib/pi-maintenance/.version` before relying on dashboard results; launching the UI does not update installed scripts. From your repository checkout, as your normal user:

```bash
python3 -m venv .venv-webui
.venv-webui/bin/pip install -r webui/requirements.txt
.venv-webui/bin/python -m webui.app
```

Open <http://127.0.0.1:8765>. Use that exact address. The origin allowlist uses the complete literal loopback URL; HTTP is confined to the local host, and remote access uses the SSH tunnel below. The launcher binds loopback and disables proxy headers; the application rejects non-loopback clients and other Host/Origin values. POST requests also require a same-origin custom header. Do not expose it through a proxy, bind another interface, or run multiple workers. It has no remote authentication and trusts local users. Any local account can invoke its fixed tasks using the dashboard account’s sudo permissions; browser protections do not authenticate local callers. Enable it only on a host where all local users are trusted with those maintenance operations.

The OS, firmware, pip and Docker buttons execute their fixed installed scripts with `/usr/bin/sudo -n`. If your account lacks suitable noninteractive sudo authorization, the job fails and its output explains the error. This UI never modifies sudoers. Review any administrator-managed authorization carefully: maintenance scripts update software, prune Docker data and may reboot. Pi-Apps executes directly as the normal user. Pi pip and Pi-Apps are disabled on non-Pi systems in both the UI and backend; non-Pi firmware updates remain available. Docker usage is queried without sudo with a 0.5-second timeout; inaccessible Docker is shown as unavailable. The server refuses to run as root. No submitted value becomes a command or shell expression, and writable or symlinked installed script paths are refused.

Only output from runs started by this server is shown; existing cron history is not imported. Each task’s last result and log tail persist under `~/.local/state/pi-maintenance-webui/` (directory mode 0700, files 0600). Each task has one JSON file containing its result and bounded output tail, atomically replaced together at task start and completion. Live output is kept in memory, up to 1,000 chunks of 4,096 characters per task; persisted tails are capped at 256 KiB per task. The UI shows the last 100 lines by default, with a selector for 250 or 1,000 lines. Task indicators include text plus green success/red failure colors. The dashboard refreshes every 30 seconds and ignores superseded responses after changing log selections. Output and state files use UTF-8. A failed initial history write prevents task execution and reports a failed start; a failed replacement preserves both the previous result and its output on disk. The error filter matches `error`, `fail`, or `fatal`; exit status remains the authoritative success indicator. Restarting during a job marks its result unknown on reload: this does not establish whether maintenance continued or was interrupted. In particular, a systemd service restart can terminate child processes. Avoid restarting during a job or starting another server copy. The lock does not coordinate with cron or command-line runs. Logs may contain system details and, through the local HTTP endpoint, are accessible to other local users.

## Local API and SSH access

`GET /api/status` returns system data and per-task history. `POST /api/run/{script_name}` accepts only `os-update`, `firmware-update`, `pip-update`, `docker-cleanup`, or `pi-apps-update`. Successful requests return HTTP 202 immediately; a second concurrent job returns HTTP 409. `GET /api/logs/{script_name}?lines=100&errors_only=true` returns the selected task’s filtered log tail; `lines` must be between 1 and 1,000. POST requires `Origin: http://127.0.0.1:8765` and `X-Pi-Maintenance: 1`.

For remote access, keep the server bound to the Pi’s loopback interface and forward its port over SSH:

```bash
ssh -N -L 127.0.0.1:8765:127.0.0.1:8765 pi@your-pi
```

Then browse <http://127.0.0.1:8765> on your computer. SSH supplies remote authentication; no dashboard credentials are stored. Do not forward to a different browser port because the strict Host/Origin checks intentionally use port 8765.

## Optional user service

Copy `webui/pi-maintenance-web.service` to `~/.config/systemd/user/`, then edit its two checkout paths to match your checkout. The template assumes `~/Raspberry-Pi-Maintenance-Automation-Suite`.

```bash
systemctl --user daemon-reload
systemctl --user enable --now pi-maintenance-web.service
```

Stop and disable with `systemctl --user disable --now pi-maintenance-web.service`. The unit deliberately runs in your user session; never install it as a root service. To start the user service at boot before login, an administrator can enable lingering for your account with `sudo loginctl enable-linger "$USER"`. Configure service environment through `systemctl --user edit pi-maintenance-web.service`, for example `Environment=PYTHONUNBUFFERED=1`; do not store credentials there. Runtime host, port and script paths are intentionally fixed.

To remove the UI, stop and disable the service, remove `~/.config/systemd/user/pi-maintenance-web.service`, and run `systemctl --user daemon-reload`. Remove `.venv-webui` from this checkout when no longer needed. You may delete the private `~/.local/state/pi-maintenance-webui` directory to erase dashboard task history. None of these steps change maintenance cron jobs.

## Validation and dependency updates

```bash
python3 -m unittest webui.test_core -v
.venv-webui/bin/pip install -r webui/requirements-dev.txt
.venv-webui/bin/coverage run --rcfile=webui/.coveragerc -m unittest webui.test_core webui.test_http -v
.venv-webui/bin/coverage report --rcfile=webui/.coveragerc --include=webui/app.py
.venv-webui/bin/coverage report --rcfile=webui/.coveragerc --include=webui/core.py
.venv-webui/bin/coverage xml --rcfile=webui/.coveragerc
.venv-webui/bin/lizard -C 15 webui/app.py webui/core.py
```

The frontend is an ES module with a native status output element. API task errors are declared in the route metadata. Tests use standard-library unittest and mocked processes; they never invoke real maintenance. HTTP tests require the optional runtime and exercise actual ASGI routing, accepted jobs, conflicts, and browser request protections. The optional runtime packages are pinned to FastAPI 0.168.3 and Uvicorn 0.58.0, verified against their [FastAPI PyPI release](https://pypi.org/project/fastapi/0.168.3/) and [Uvicorn PyPI release](https://pypi.org/project/uvicorn/0.58.0/) on 2026-12-21. Transitive packages are resolved by pip; these direct pins are not a full reproducible lockfile. Recheck upstream compatibility and run the safety tests when updating them.

Coverage measures only `webui.app` and `webui.core`, with a 90% minimum for each file. The configuration writes portable repository-relative filenames to `reports/webui-coverage.xml` for Sonar and stores measurement data in `reports/.webui-coverage`. Test modules are excluded from product coverage. The development dependency pins [Coverage.py 7.18.0](https://pypi.org/project/coverage/7.18.0/), verified on 2026-12-21. The development dependencies also pin Lizard 1.26.2. The optional-dashboard CI job enforces a maximum cyclomatic complexity of 15 using the same Lizard command shown above. Dependabot checks `/webui` Python dependencies weekly alongside the existing action and Docker updates.
