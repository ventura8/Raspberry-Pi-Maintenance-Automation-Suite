# Script Logic & Functionality

Each script: executes commands → captures logs → sends email → handles reboots.

______________________________________________________________________

## Scripts

### `update_pi_os.sh`

- `apt-get update` + `full-upgrade` + `autoremove`
- Uses `DEBIAN_FRONTEND=noninteractive`
- Reports free disk space (`df -h /`) before and after the upgrade (`report_disk_space` in `lib/os_pkg.sh`)
- Checks `/var/run/reboot-required`; when present, the email explains why (`pkg_reboot_reasons`): flag timestamp and message, each package listed in `/var/run/reboot-required.pkgs` with its installed version, running kernel + uptime and any newer installed kernel in `/lib/modules`, and `needs-restarting -r` output when available (RHEL family)
- Ships `RECIPIENT_EMAIL="your_email@gmail.com"`; the installer rewrites that assignment to the user's configured address on download/`--update`

### `update_pi_firmware.sh`

- **(Raspberry Pi and Linux)**: Supports both Pi 4/5 EEPROM and standard Linux firmware.
- Checks for `rpi-eeprom-update -a` first (Pi specific).
- Falls back to `fwupdmgr` (Standard Linux) if Pi tool missing.
- Refreshes metadata, checks updates, installs, and parses output for reboot requirements.
- When a reboot is scheduled, the email's `REBOOT STATUS` section lists the reason: the matching tool output lines (`reboot_reason_from_output`) or a generic explanation when none match. `update_samsung_ssd.sh` does the same for fwupd and names the old → new firmware version and device for the fumagician fallback.
- `fwupdmgr` update detection keys on the release block (`New version:` / `Release ID:`) rather than
  the absence of a "no updates" phrase — modern fwupd always prints a
  `Devices with no available firmware updates:` section for current devices even when another
  device (e.g. UEFI dbx) has a pending release.
- `fwupdmgr get-upgrades` / `get-updates` exit code `2` (`FWUPD_EXIT_CODE_NOTHING_TO_DO`) means every
  device is current and is treated as a successful query ("No updates available."), not as a query
  failure; only other non-zero exits fall back to `get-updates` / report "failed to query".
- Installs with `fwupdmgr update -y --no-reboot-check` (the real flag on fwupd 1.x and 2.x; `--no-reboot`
  does not exist and fwupd 2.x rejects it). A non-zero exit from `fwupdmgr update` is reported as an
  explicit `ERROR` in the email and never schedules a reboot. Same rule applies to the LVFS path in
  `update_samsung_ssd.sh`.

### `update_pip.sh`

- **(Raspberry Pi Only)**: Disabled on other systems to protect system packages.
- `pip3 list --outdated` + upgrade each
- Bypasses PEP 668 with `--break-system-packages`
- Skips upgrading `pip` itself

### `update_pi_apps.sh`

- `updater cli-yes` (non-interactive)
- Must run as local user (not root)

### `docker_cleanup.sh`

- `docker system prune -f --volumes`
- Auto-detects `buildx` vs legacy `builder prune`
- Reports free disk space (`df -h /`) before and after pruning

### `update_samsung_ssd.sh`

- Device discovery, LVFS update lookup/application, ISO fallback, and initrd path selection use separate helpers so failure reporting and reboot decisions remain independently reviewable. The existing stable-channel-first behavior, output, and mock-only test boundaries are preserved.

- Primary path: `fwupdmgr` via LVFS (stable channel only)

- Fallback: scrapes Samsung's official firmware page, downloads ISO, extracts and runs `fumagician`

- Uses `nvme-cli` to identify connected NVMe SSDs

### `update_self.sh`

- Compares local `.version` (copy of repo [`VERSION`](../VERSION) written at install time) against latest GitHub release tag via the Releases API
- On update available: stages tagged `install.sh` and `VERSION` in a `mktemp` directory (fails closed if staging dir or tag/`VERSION` mismatch; does not stage `lib/` into the user-owned temp tree), exports `RAW_URL` for that tag, then runs `bash "$stage_dir/install.sh" --update` (non-interactive; safe in cron — no `/dev/tty` access)
- `--update` sources package/mail helpers from a trusted `$INSTALL_DIR/lib` (or fetches via `$RAW_URL`) when the installer has no trusted sibling `lib/` — user-owned staged trees are never sourced before sudo
- `download_scripts` streams each download (`curl | sed` email rewrite) straight into a privileged `install /dev/stdin` (`root:root` when privileged) next to its destination — bytes never sit in a user-writable temp file that same-UID malware could swap before `sudo install` reads it — and the staged file only goes live when the whole pipeline (including `curl`) succeeded. It then `mv`s it into place so a running `update_self.sh` keeps its inode and the replace stays same-filesystem
- `INSTALL_DIR` defaults to the directory `update_self.sh` runs from (`BASH_SOURCE`), never `$HOME` — under root cron `$HOME/pi-scripts` resolved to `/root/pi-scripts` and updated a copy cron never executed
- `--update` rewrites existing suite crontab lines to `>/dev/null 2>&1` (preserving `@daily`-style macros) so cron MAILTO does not dump logs
- On success: writes the new release tag to `.version`; sends success email
- On any failure: sends failure email via `send_mail` (`msmtp` preferred; `ssmtp` as legacy fallback)
- **Cron safety**: installer is invoked directly with no stdin pipe — piping caused `No such device or address` on `/dev/tty` in cron environments

### `install.sh`

- **Default UI**: whiptail dialogs (checklist / menu / inputbox / passwordbox / yesno / msgbox) for fresh install and manager menu
- **Cancel**: fresh wizard exposes Continue/Cancel and Download/Cancel buttons; Esc on email/checklist aborts with an "Installation cancelled…" message (does not fall back to text UI)
- **Fallback UI**: classic text prompts when whiptail is missing, fails to install, or cannot run (automatic — no `--legacy` flag)
- **Dependencies**: installs `curl`, `msmtp`/`mailutils` (or family equivalent; `ssmtp` only as legacy fallback), and `whiptail` via `check_dependencies`
- **Root-owned install tree**: `INSTALL_DIR` defaults to `/usr/local/lib/pi-maintenance`. Writes go through `sudo` when the tree is not writable (or directly when already root), and files land as `root:root` — `0755` directories/scripts, `0644` `lib/*.sh` and `.version`. Root cron executes these scripts, so a user-writable location would be a user→root escalation. An exported `INSTALL_DIR` is always ignored (no `TEST_MODE` exception), so an implant cannot point root cron or pre-sudo helper sourcing at a user-writable tree; `INSTALL_DIR="$HOME/pi-scripts"` (exported by `update_self.sh` ≤ v1.1.4) and other crontab-referenced trees are migrated as legacy installs. Tests re-point `INSTALL_DIR` / `RAW_URL` after sourcing via `tests/helpers/install_test_paths.sh`; such a user-writable tree is written directly and only there does `_install_src_trusted` skip the root-owned ancestor check
- **Legacy migration**: `_legacy_install_dirs` lists `$LEGACY_INSTALL_DIR` (default `$HOME/pi-scripts`) plus any directory a suite crontab line still points at; both `--update` and the interactive entry re-download into `$INSTALL_DIR`, rewrite root + user crontab paths (`_repoint_crontab_dir`), then delete legacy directories that contain **only** suite files (`.version`, a `lib/` holding only the three helper libs, the seven scripts, staging leftovers — `_legacy_dir_is_suite_only`). Anything else (e.g. a home directory referenced by a manual crontab line) is left in place with a notice. Retirement happens only after `download_scripts` succeeded (it returns non-zero when the tree cannot be created or any file failed) and after `_repoint_crontab_dir` verified no crontab still references the legacy path; otherwise crontabs and legacy files are left untouched and `--update` exits non-zero "Already installed" = `$INSTALL_DIR` exists **or** a legacy tree is present
- **Version**: `download_scripts` writes `$INSTALL_DIR/.version` from the repo-root `VERSION` file (local tree first, else `$RAW_URL/VERSION`); remote fetches use `curl -fsSL` (fail on HTTP errors)
- **Version display**: interactive UI shows `read_suite_version` in the text header, whiptail welcome, and main menu from the start
- **`--update`**: non-interactive path used by `update_self.sh` (dependency check + script download + quiet existing cron redirects; fail closed if package helpers are not loaded)
- **Email injection**: shipped maintenance scripts use `RECIPIENT_EMAIL="your_email@gmail.com"`; `download_scripts` rewrites `RECIPIENT_EMAIL="..."` to the configured ssmtp/msmtp user (not a literal `your_email@gmail.com` string replace), matching `save_email_configuration`. Only values passing `validate_email_address` are injected (otherwise the placeholder is kept), the value is sed-escaped, and `install.sh` always uses the fixed `/etc/msmtprc`, `/etc/ssmtp/ssmtp.conf` and `/etc/ssmtp/revaliases` (no environment override, not even with `TEST_MODE=true`); tests re-point them after sourcing via `tests/helpers/install_test_paths.sh`.
- **`INSTALL_MATRIX_FRESH=1`**: deterministic CI/matrix fresh install (`MATRIX_EMAIL` / `MATRIX_PASS`) without stdin blank-line protocol or manager menu
- **RAW_URL pinning**: an ambient `RAW_URL` is honoured only for `https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/` + `main` or a `vX.Y.Z` tag (`_raw_url_allowed`); anything else prints a warning and falls back to the default before any `eval` or privileged install. All installer fetches use `CURL_HTTPS` (`--proto '=https' --proto-redir '=https'`); `update_self.sh` refuses API tags that are not `vX.Y.Z`
- Single-file installer for `curl|bash`: empty/`/dev`/`/proc` `BASH_SOURCE` leaves `_INSTALL_ROOT` empty so `$PWD/lib` is never a sibling tree; when no trusted adjacent or installed `lib/` is present, bootstraps `os_pkg.sh` / `mail_send.sh` / `ui_msg.sh` from `$RAW_URL/lib/` and evaluates them in memory (never via a user-writable temp file) before `check_dependencies` so `pkg_install` / `has_mail_sender` exist; on-disk libs are sourced only after `_install_src_trusted`; uses `/dev/tty` when stdin is piped; shared `lib/` is copied into `$INSTALL_DIR/lib` only from a root-owned, non-user-writable local tree (`_install_src_trusted`), otherwise streamed from `$RAW_URL` through `sudo install /dev/stdin`; manager Uninstall runs a trusted sibling `uninstall.sh` or fetches from `$RAW_URL` (never `./uninstall.sh` from cwd)
- Piped `uninstall.sh` likewise leaves `_RPI_UNINSTALL_ROOT` empty on empty/`/dev`/`/proc` `BASH_SOURCE`, so a planted `$PWD/lib/ui_msg.sh` cannot wrap `sudo` before crontab / tree removal

## Task results and telemetry

Maintenance entry points initialize task reporting and finish through an EXIT handler. Explicit operation failures record the first nonzero status, retained after email and cleanup. The default-on telemetry helper honors persistent and per-run opt-outs and emits a summary and at most one grouped error per run; network failures cannot replace the maintenance result. Package refresh/upgrade failures stop that package-manager sequence. See [observability](observability.md).

Reports are also written to stdout for dashboard capture; installed cron redirects remain quiet. Failed EEPROM/flashing operations cannot trigger a reboot just because their diagnostic text mentions one. A failed helper download stops installer publication before dependent scripts are replaced.

Samsung LVFS metadata refresh accepts fwupd status 2 (already fresh) as a healthy no-op while preserving other refresh failures. Maintenance-only coverage merges every component suite, including telemetry and failure-status cases, before producing the report.
