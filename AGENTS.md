# Agent Guide: Raspberry Pi Maintenance Automation Suite

This repository is **shell-first** and quality-gated by Dockerized lint + BATS tests. Agents must optimize for safe Bash changes, deterministic tests, and CI parity.

## Project Overview

Bash scripts that automate Raspberry Pi (and compatible Debian/Ubuntu/Fedora/Rocky/Arch) maintenance: OS updates, firmware, pip (Pi-only), Pi-Apps, Docker cleanup, Samsung NVMe firmware, and self-update — with email reporting via ssmtp/msmtp.

- **Installer**: [`install.sh`](install.sh) — whiptail UI by default; classic text UI as automatic fallback; `install.sh --update` is non-interactive and cron-safe.
- **Shared libs**: [`lib/os_pkg.sh`](lib/os_pkg.sh) (apt/dnf/pacman), [`lib/mail_send.sh`](lib/mail_send.sh), [`lib/ui_msg.sh`](lib/ui_msg.sh) (English-only UI message helpers).
- **Preferred local CI parity**: `./scripts/build-and-test.sh --full`.

## Agent Config Layout

| Path                                                                 | Role                                     |
| -------------------------------------------------------------------- | ---------------------------------------- |
| [`AGENTS.md`](AGENTS.md)                                             | Always-on project law (this file)        |
| [`.agents/skills/`](.agents/skills/)                                 | On-demand task playbooks (`SKILL.md`)    |
| [`.github/agents/`](.github/agents/)                                 | Copilot/agent personas                   |
| [`.github/skills/`](.github/skills/)                                 | Copilot skills (mirrors workflow skills) |
| [`.github/prompts/`](.github/prompts/)                               | Chat prompt templates                    |
| [`.github/instructions/`](.github/instructions/)                     | Path-scoped coding rules (`applyTo`)     |
| [`.github/copilot-instructions.md`](.github/copilot-instructions.md) | Repo-wide Copilot context                |
| [`.agent/instructions.md`](.agent/instructions.md)                   | Mandatory fix-lints-and-tests workflow   |
| [`Instructions.md`](Instructions.md)                                 | Human/AI technical handbook              |

When behavior or policy changes, update **this file** and any affected skills/prompts/instructions in the **same change set**.

## Always Update Markdown Docs

**Mandatory:** every code, test, CI, or policy change that alters behavior, commands, paths, UI, supported distros, or contributor workflow **must** update the relevant markdown in the **same change set**. Do not leave docs for a follow-up.

Update as applicable:

1. [`README.md`](README.md) — user-facing install/UI/features
1. [`Instructions.md`](Instructions.md) — AI/developer handbook
1. [`docs/*.md`](docs/) — overview, script logic, standards, releases
1. [`AGENTS.md`](AGENTS.md) — always-on agent rules (this file)
1. [`.agents/skills/**`](.agents/skills/) — skill playbooks that mention the changed behavior
1. [`.github/**` agent/skills/prompts/instructions](.github/) and [`.agent/instructions.md`](.agent/instructions.md)
1. [`docs/releases/vX.Y.Z.md`](docs/releases/) when preparing a versioned release (`prepare-release`)

Shipping code without matching markdown updates is incomplete work.

## UI Messages (English-only)

- User-facing installer, uninstall, and maintenance email/UI strings use [`lib/ui_msg.sh`](lib/ui_msg.sh) helpers (`_pi_gettext` / `_pi_gettextf` / `_pi_echo` / `_pi_echof`). These are English passthrough wrappers (sequential `%s` substitution); there are **no** gettext catalogs, `po/`, or locale installs.
- Do not reintroduce GNU gettext, `msgfmt` PO lints, or translation workflows unless explicitly requested.

## Core Rules

1. Keep changes minimal and scoped to the requested behavior.
1. **Always update markdown docs** (see above) in the same change set as code/test/CI edits.
1. Do **not** add lint suppressions, disables, or ignore directives for linters/formatters.
1. Preserve line-length policy: **140** for shell, YAML, and Dockerfiles. Markdown has no max-line constraint.
1. Prefer portable Bash that works in Linux CI and Docker-based local runs.
1. Avoid destructive operations unless explicitly requested.
1. Do not reduce complexity metrics by deleting useful comments; refactor logic instead.
1. Prefer Docker validation (`./scripts/build-and-test.sh --full`) over host-only checks when Docker is available.
1. Keep fixing until gates are green — never paper over failures.

## Required Local Validation

Preferred (Docker, matches CI):

```bash
./scripts/build-and-test.sh --full
```

Stages: lint-in-docker → coverage gate (`debian:trixie`) → parallel distro matrix (compat then e2e per lane). Compat exercises real text install + `--update` + uninstall; e2e runs `tests/e2e/*.bats` and another install/`--update`/uninstall pass with `REAL_DEPS=1`. Matrix fresh install uses `INSTALL_MATRIX_FRESH=1` via `scripts/matrix_install_flow.sh` (requires `MATRIX_ALLOW_RM_INSTALL_DIR=1` and `INSTALL_DIR` under `/tmp/pi-scripts*`).

GitHub Actions [`.github/workflows/ci.yml`](.github/workflows/ci.yml) must call the **same** entrypoint flags as local: `--lints-only`, `--coverage-only`, and `--distro <image>` (not raw `lint-in-docker.sh` / `run_docker_matrix.sh` one-offs). Host + container executable prep uses [`scripts/ensure_exec.sh`](scripts/ensure_exec.sh) so bind-mounted checkouts work when container `USER pi` does not own the tree (GitHub Actions UID mismatch). Test images are built with `CI_UID`/`CI_GID` matching the host and containers run `--user $(id -u):$(id -g)` so writes into the bind-mounted repo (coverage badge, temp copies, kcov) succeed on Actions and locally. The lint image also runs as non-root (image `USER 10001`; `lint-in-docker.sh` runs `--user $(id -u):$(id -g)` with `HOME=/tmp`).

Lint collects shell files via `git ls-files` — new `*.sh` must be tracked before local Docker lint matches GitHub Actions. Ignore `/coverage/` and `/coverage_*/` only at repo root (never `scripts/coverage/` kcov drivers); keep `.gitignore` and `.dockerignore` aligned on that rule.

Fallback / quick host checks:

```bash
./tests/format.sh
STRICT_MODE=true ./tests/lint.sh
./tests/run_suite.sh
```

Windows host: prefer `./scripts/build-and-test.sh --full` from WSL/Git Bash with Docker, or `powershell -ExecutionPolicy Bypass -File .\tools\windows\run_tests_local.ps1 -NoCoverage`.

Live logs: tee long runs under `reports/distro-logs/` when iterating on matrix/pipeline failures.

## Quality Gates

1. Overall merged coverage **≥ 90%**
1. Per-file coverage **≥ 90%** for each covered script file
1. Overall complexity **≤ 15**
1. Per-file complexity **≤ 15**
1. Docker lint stack clean (shellcheck, shfmt, bash -n, yamllint, actionlint, hadolint, mdformat)
1. Distro matrix lanes pass (compat + e2e)
1. SonarQube Cloud quality gate passes on the PR (CI-based analysis via the `sonarqube` job: needs the `SONAR_TOKEN` secret and Automatic Analysis off; imports `coverage/sonar-coverage.xml` from the coverage gate)
1. Commit updated `assets/coverage.svg` after coverage-affecting changes

## Installer & UI Invariants

1. Interactive UI defaults to **whiptail** (checklist / menu / inputbox / passwordbox / yesno / msgbox).
1. Classic **text UI** is the automatic fallback when whiptail is missing, fails to install, or cannot run.
1. User Cancel (whiptail rc 1/255) aborts or returns to menu — it does **not** force text fallback.
1. Fresh whiptail install offers explicit **Continue/Cancel** (welcome) and **Download/Cancel** before mutating `$INSTALL_DIR`, plus Esc/Cancel on email and task checklist steps.
1. `check_dependencies` installs `curl`, mail-transport (`msmtp`/`mailutils` or family equivalent; `ssmtp` only as legacy fallback), and `whiptail`/`newt`/`libnewt`.
1. Piped one-liner (`curl|bash`) must still prompt via `/dev/tty` when a TTY exists.
1. Fresh `curl|bash` with no adjacent/installed `lib/` bootstraps `os_pkg.sh` / `mail_send.sh` / `ui_msg.sh` from `$RAW_URL/lib/` before `check_dependencies` so `pkg_install` / `has_mail_sender` are defined. The helpers are `eval`ed from curl output in memory (`_fetch_bootstrap_libs`; a failed fetch aborts the bootstrap, and `install_main` refuses every install path when `_ensure_install_helpers` fails) — never written to a user-writable temp dir and `source`d (same-UID malware could swap them and hijack the first `sudo`). Empty or `/dev`/`/proc` `BASH_SOURCE` (piped / process-substitution installs) leaves `_INSTALL_ROOT` empty so `$PWD/lib` is never treated as a sibling tree. On-disk libs are sourced only after `_install_src_trusted` (root-owned, not group/other-writable, when the install target needs root); user-owned staged `mktemp` trees fall through to `$INSTALL_DIR/lib` or the in-memory fetch. The libs skip their `BASH_SOURCE`-relative `ui_msg.sh` lookup when `_pi_echo` is already defined, so a planted `./ui_msg.sh` in the cwd is never sourced. Manager Uninstall runs a trusted `$_INSTALL_ROOT/uninstall.sh` or `curl …/uninstall.sh | bash` — never `./uninstall.sh` from cwd.
1. All fresh-install entry points (text, whiptail and matrix) must return failure before task scheduling or success UI when `download_scripts` fails.
1. `install.sh --update` must stay **non-interactive** (deps + download + quiet cron redirects) for cron via `update_self.sh`.
1. Detection of “already installed” is `$INSTALL_DIR` directory presence (default `/usr/local/lib/pi-maintenance`) **or** a legacy tree (`$LEGACY_INSTALL_DIR`, default `$HOME/pi-scripts`, or any directory a suite crontab line still points at).
1. **Root-owned install tree (security invariant)**: root cron executes `$INSTALL_DIR/*.sh`, so the default tree must be root-owned and not writable by the login user (`root:root`, `0755` scripts, `0644` libs). All writes into the tree go through `_install_run` / `_install_atomic_mv` (sudo when the tree is unwritable, `install -o root -g root` when privileged). Never reintroduce a `$HOME`-based default, `chmod +x` / `sed -i` on installed files without `_install_run`, or a crontab entry pointing at a user-writable path. A local `lib/` (git checkout, staged `update_self.sh` tree) feeds the privileged `install` only when `_install_src_trusted` confirms the file, its directory, and every ancestor are root-owned and not group/other-writable (sticky ancestors above the parent allowed), and the validated canonical path is what gets copied (a user-owned symlink cannot be retargeted after the check); otherwise `download_scripts` streams that lib from `$RAW_URL`. Downloads stream `curl | sed | sudo install /dev/stdin` (`_install_atomic_curl`): never stage bytes in a user-writable temp (e.g. `mktemp` under `/tmp`) and hand that path to a privileged `install`/`cp` — same-UID malware could swap the file between write and copy and get root cron to run it. `install.sh` ignores an exported `INSTALL_DIR` entirely (always the default; `$HOME/pi-scripts` from legacy `update_self.sh` and other custom trees referenced by crontab are migrated as legacy installs), with no `TEST_MODE` exception — tests re-point `INSTALL_DIR` / `RAW_URL` after sourcing via `tests/helpers/install_test_paths.sh`, which also re-resolves the helper libs. Because the parse-time helper sourcing therefore always targets the root-owned default, `_install_src_trusted` (whose writable-tree short-circuit only applies to a harness-re-pointed tree) always runs the root-owned ancestor check before the first `sudo`.
1. **RAW_URL pinning**: `RAW_URL` from the environment is honoured only when `_raw_url_allowed` matches `https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/` + `main` or `vX.Y.Z`; otherwise the default is used (with a warning) before any `eval` or privileged install. Every installer `curl` passes `"${CURL_HTTPS[@]}"` (`--proto '=https' --proto-redir '=https'`); `update_self.sh` refuses non-`vX.Y.Z` release tags. Never add a `TEST_MODE` escape hatch (it is env-controlled); tests use `tests/helpers/install_test_paths.sh`.
1. Legacy installs are migrated in place: `--update` and the interactive entry re-download into `$INSTALL_DIR`, repoint root + user crontab paths, and remove legacy directories only when they contain nothing but suite files (`_legacy_dir_is_suite_only`, including `lib/` contents) — a crontab line pointing into a home directory must never trigger deletion. Retire only after `download_scripts` returned success and `_repoint_crontab_dir` verified no crontab still references the legacy path; a failed download aborts `--update` / migration with a non-zero exit and no crontab changes. Tests **must** isolate `LEGACY_INSTALL_DIR` (never a real `~/pi-scripts`).
1. Interactive UI shows the suite version from root `VERSION` (via `read_suite_version`) in the header / whiptail welcome and main menu from the start of the session.
1. Preserve public function names used by BATS when refactoring UI (`configure_email_interactive`, `main_menu`, `run_fresh_install`, `manage_tasks_ui`, `read_input`, `run_interactive`, …).
1. Shipped maintenance scripts must set `RECIPIENT_EMAIL="your_email@gmail.com"` (never a real address). `download_scripts` rewrites that assignment to the configured ssmtp/msmtp user (same pattern as `save_email_configuration`) so `--update` cannot restore a hardcoded inbox. The mail config is untrusted input to root-cron scripts: only addresses passing `validate_email_address` are injected (otherwise the placeholder stays), the value is escaped via `_recipient_email_sed_expr` before reaching `sed`, `save_email_configuration` rejects invalid addresses, and `install.sh` hardcodes `MSMTP_CONF` / `SSMTP_CONF` / `REVALIASES` to `/etc/msmtprc` / `/etc/ssmtp/ssmtp.conf` / `/etc/ssmtp/revaliases` — never honour an environment override (`TEST_MODE` is env-controlled too, so it cannot gate one). Tests needing mock mail paths go through `tests/helpers/install_test_paths.sh` (sources `install.sh`, then re-points the exported paths; executed directly it runs `install_main "$@"`), which matrix (`scripts/matrix_install_flow.sh`, `run_e2e.sh`, `run_distro_compat_smoke.sh`) and the kcov entry/driver mirror.

## Pi vs Non-Pi Behavior

1. `IS_PI` detection uses device-tree / cpuinfo (overridable in tests via `TEST_MODE` + `MOCK_IS_PI`).
1. Non-Pi hosts **skip** Pi-only tasks (notably `update_pip.sh`) but **must still allow** firmware updates (`update_pi_firmware.sh` uses `fwupd` on non-Pi).
1. Pi-Apps scheduling remains user crontab; other tasks use root crontab.

## Package Manager Portability (`lib/os_pkg.sh`)

1. Families: `debian` (apt), `redhat` (dnf/yum), `arch` (pacman).
1. Logical deps map to OS packages (`whiptail` → `whiptail` / `newt` / `libnewt`; mail → `msmtp` + `mailutils`/`s-nail`, without `msmtp-mta` so Debian/Arch cannot yank an existing `ssmtp` MTA mid-migration).
1. Scripts that need packages must go through `pkg_install` / `logical_is_installed` — do not hardcode apt-only install paths in maintenance scripts.
1. `rpi_ensure_cron_path` (sourced with this lib) seeds a cron-friendly PATH unless `MOCK_DIR` is set, so BATS `path_hiding_cmds` is not undone by re-appending `/usr/bin`.
1. Report helpers shared by maintenance scripts live here too: `report_disk_space` (free space before/after in OS update and Docker cleanup emails), `pkg_reboot_reasons` (flag time/message, packages + installed versions from `reboot-required.pkgs`, running/newest kernel + uptime, `needs-restarting -r`) and `reboot_reason_from_output` (firmware tool lines). Every scheduled reboot must print a `Reason:` under `REBOOT STATUS`.
1. Keep `tests/component_tests_os_pkg.bats` aligned with mapping changes.

## Self-Update Invariants (`scripts/update_self.sh`)

1. **Repo version SSOT** is the root [`VERSION`](VERSION) file (`vMAJOR.MINOR.PATCH`).
1. GitHub release tags **must match** `VERSION` exactly (e.g. `v1.1.0`).
1. Pushing a `v*` tag on a commit that is an ancestor of the default branch runs [`.github/workflows/release.yml`](.github/workflows/release.yml): it requires `docs/releases/vX.Y.Z.md`, uses that file as the GitHub Release body, and sets the release title from the file’s H1. Do not rely on auto-generated release notes.
1. Installed copy is `$INSTALL_DIR/.version`, written by `install.sh` from `VERSION` (local tree or `$RAW_URL/VERSION`).
1. Fetch latest tag via Releases API; on mismatch stage tagged `install.sh` and `VERSION` in a `mktemp` directory (do **not** stage `lib/` — the staging dir is user-owned when run unprivileged), export `RAW_URL` for that tag, then run `bash "$stage_dir/install.sh" --update` — **never** pipe installer stdin for this path.
1. `--update` must source `$INSTALL_DIR/lib` (or fetch via `$RAW_URL`) when the installer has no trusted sibling `lib/`, fail closed if `pkg_install` / `has_mail_sender` are undefined, and replace scripts atomically (staged `install` + `mv` next to the destination).
1. `INSTALL_DIR` in `update_self.sh` defaults to the script's own directory (`BASH_SOURCE`), never `$HOME`.
1. Suite crontab lines use `>/dev/null 2>&1`; `--update` rewrites existing lines so cron MAILTO does not duplicate suite emails.
1. Email success / up-to-date / failure reports via mail helpers.
1. Covered by `tests/component_tests_self_update.bats`.

## Samsung Firmware Invariants (`scripts/update_samsung_ssd.sh`)

1. Prefer `fwupdmgr` (LVFS stable channel) first.
1. Fallback: scrape Samsung support page → download ISO → extract `fumagician` → apply.
1. Do **not** enable `lvfs-testing` / beta channels.
1. Download the firmware ISO via `mktemp` + mode `600` — never a predictable `/tmp` path (TOCTOU).
1. In tests and `REAL_DEPS=1` e2e: mock only hardware/destructive commands; never run real flash against CI hosts.

## Uninstall / Temp-File Safety (`uninstall.sh`)

1. Rewrite root/user crontabs using `mktemp` + mode `600` bak/new files — never hardcoded `/tmp/root_cron.*` or `/tmp/user_cron.*` paths (TOCTOU / crontab injection).
1. Install-directory detection parses the script's directory from the crontab **bak** files (captured before entries are stripped), via `_cron_script_dir` (matches any of the seven suite scripts) — never re-read `crontab -l` afterwards or take the line's last field.
1. `rm -rf` of a detected/default/legacy directory is guarded by `_dir_is_suite_only` (requires the `.version` marker and also inspects `lib/`): refuse when it contains anything the installer did not create (a manual `/home/pi/update_pi_os.sh` crontab line must never delete a home directory). The root-owned default is removed via `sudo`.
1. Empty or `/dev`/`/proc` `BASH_SOURCE` (piped uninstall) leaves `_RPI_UNINSTALL_ROOT` empty so `$PWD/lib/ui_msg.sh` is never sourced before `sudo crontab` / `sudo rm`. Any `ui_msg.sh` (sibling or `$INSTALL_DIR/lib`) is sourced only after `_uninstall_src_trusted` (root-owned file + ancestors); otherwise the inline stubs are used. There is no bypass (not even `TEST_MODE`), so `PI_UNINSTALL_ROOT_OVERRIDE` / an exported `INSTALL_DIR` can only ever select a root-owned helper.

## Distro Matrix Governance

Supported CI lanes (Pi-capable OS families; Pi 3/4 class; Pi 5 support varies upstream):

1. `debian:trixie` (canonical coverage gate + Raspberry Pi OS family)
1. `ubuntu:26.04`
1. `fedora:46`
1. `rocky:10`
1. `archlinux:latest` (builds from a dated `archlinux:base-*` snapshot upgraded by `pacman -Syu`)

Dockerfiles live under `docker/images/tests/`. Matrix orchestration: `scripts/run_docker_matrix.sh`. Adding/removing a lane requires coordinated updates to matrix script, CI workflow, Dockerfiles, and docs.

## Docker Image Pinning (hadolint-enforced)

hadolint runs on every tracked `*Dockerfile*` (`tests/lint.sh` collects them with the `git ls-files "*Dockerfile*"` pathspec) with `failure-threshold: warning`, so these pins are gate-enforced, not advisory. Never satisfy hadolint with ignore directives; update the pins.

1. **apt** (`DL3008`): pin the upstream version and wildcard the Debian/Ubuntu revision, quoted: `'curl=8.14.1*'`. Security updates bump only the revision, so pins survive them; apt still rejects a pin whose upstream version is gone (`E: Version '…' was not found`).
1. **dnf** (`DL3041`): hadolint rejects wildcards, so pin the real package name and exact upstream version and let the release float: `curl-8.22.0~rc2`, `procps-ng-4.0.7` (not the `procps` provide). Fedora/Rocky move upstream versions faster than Debian, so expect these to need refreshing when a lane fails with `No match for argument`.
1. **Arch** (`DL3007`): `FROM` a dated `archlinux:base-YYYYMMDD.*` snapshot. The image runs `pacman -Syu`, so the `archlinux:latest` lane still tests current rolling Arch; the tag only fixes the starting point.
1. **USER** (`DL3066`): numeric `USER ${CI_UID}` — the uid `create_ci_user` assigns to `pi`, so `HOME` still resolves to `/home/pi`.
1. **Lint tools**: hadolint and actionlint are fetched with `ADD --checksum=sha256:…` using the publishers' own release checksums. The in-image hadolint version is what gates CI, so validate Dockerfile changes with `./scripts/build-and-test.sh --lints-only`, not a newer host hadolint.

Refresh pins by installing the package list unpinned in the base image and reading back what resolved, then rebuild the lane:

```bash
docker run --rm debian:trixie-slim bash -c 'apt-get update -qq && apt-get install -y -qq --no-install-recommends curl git >/dev/null && dpkg-query -W curl git'
docker run --rm fedora:46 bash -c 'dnf install -y -q curl procps >/dev/null && rpm -q --whatprovides curl procps --qf "%{NAME}-%{VERSION}\n"'
```

## Testing Conventions

1. BATS under `tests/`; shared mocks in `tests/setup_mocks.sh`.
1. Installer tests: `tests/install_*.bats` (including `install_whiptail.bats`).
1. Component tests per script area; e2e under `tests/e2e/` with `REAL_DEPS=1` for real packages.
1. Coverage via kcov + `tests/transform_coverage.py` (thresholds above); it also writes `coverage/sonar-coverage.xml` (Sonar generic coverage) for the CI `sonarqube` job.
1. Prefer deterministic mocks; isolate `INSTALL_DIR`, `LEGACY_INSTALL_DIR`, `SSMTP_CONF`, `REVALIASES`, `MSMTP_CONF`, `MOCK_DIR`. `install.sh` ignores the mail-path exports, so installer tests load it through `tests/helpers/install_test_paths.sh` (see Installer & UI Invariants).
1. Root-owned tree tests (`tests/install_root_owned.bats`, `tests/uninstall.bats`) use real passwordless `sudo` (test images grant it to `pi`) and `skip` when `sudo -n true` fails.
1. Whiptail mock is controllable via `/tmp/mocks/whiptail_*` state files — exercise both whiptail success and text-fallback paths.

## Skills Index (`.agents/skills/`)

| Skill                     | Use when                                                                                                                |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `code-linter`             | Format/lint autofix then strict lint                                                                                    |
| `test-runner`             | BATS + coverage/complexity gates                                                                                        |
| `pipeline-runner`         | Full Docker CI parity until green                                                                                       |
| `installer-tester`        | install.sh UI, fallback, `--update`                                                                                     |
| `distro-matrix-tester`    | Distro Docker lanes / Dockerfiles                                                                                       |
| `samsung-firmware-tester` | Samsung SSD update paths                                                                                                |
| `self-update-tester`      | Cron-safe self-update                                                                                                   |
| `resolve-pr-comments`     | Close every PR review thread via `gh`                                                                                   |
| `review-with-coderabbit`  | User-gated CodeRabbit review/fix loop                                                                                   |
| `prepare-release`         | Version from branch, `docs/releases/vX.Y.Z.md`; amend HEAD title/body only after explicit confirmation (not by default) |
| `release-readiness`       | Go/no-go checklist before tag/merge                                                                                     |

## Files That Usually Need Coordinated Updates

1. Script logic: `scripts/*.sh`, `install.sh`, `uninstall.sh`, `lib/*.sh`
1. Tests: `tests/*.bats`, `tests/e2e/`, `tests/run_suite.sh`, `tests/setup_mocks.sh`, drivers
1. CI/Docker: `.github/workflows/ci.yml`, `.github/workflows/release.yml`, `docker/images/**`, `scripts/build-and-test.sh`, `scripts/run_docker_matrix.sh`, `scripts/lint-in-docker.sh`, `sonar-project.properties`, `.dockerignore`
1. Docs: `README.md`, `Instructions.md`, `docs/*.md`, **and agent files** (`AGENTS.md`, skills, prompts)

## PR Readiness Checklist

1. Docker lint passes.
1. Coverage gate ≥ 90% / complexity ≤ 15; badge updated if needed.
1. Distro matrix lanes pass (compat + e2e), including real install/uninstall in both stages.
1. Installer whiptail + text-fallback tests still pass; `--update` remains cron-safe.
1. **Markdown docs and agent skills/instructions updated in the same change** (never defer).
1. On versioned release branches: `prepare-release` wrote `docs/releases/vX.Y.Z.md`; amend HEAD title/body only after explicit confirmation.
1. After merge to the default branch, pushing tag `vX.Y.Z` (matching `VERSION`) lets `release.yml` publish the GitHub Release from that notes file.

## Observability and optional web UI

- `lib/telemetry.sh` is enabled by default using dedicated public client-ingestion keys, honors persistent `ENABLED=false` and per-run `DO_NOT_TRACK=1` / `PI_TELEMETRY_DISABLED=1` opt-outs, reads overrides only from a root-owned literal configuration, and never uploads raw logs, command arguments, addresses or hostnames. Success summaries go to Logs; only failures go to Errors. Preserve bounded delivery and task exit status.
- Install, migration and uninstall helper allowlists include `telemetry.sh`. Keep `tests/component_tests_telemetry.bats` in the coverage gate.
- `webui/` is optional and must remain loopback-only, run as a normal user, enforce browser request protections and use fixed protected script paths. It must not change cron or handle monitoring/mail credentials. Run its unit and HTTP tests before release; enforce at least 90% coverage per Python product file and Lizard cyclomatic complexity at most 15, using `webui/requirements-dev.txt` and the commands in `webui/README.md`.
- See [observability](docs/observability.md), [dashboard setup](webui/README.md) and [dependency audit](docs/dependency-updates.md).

Telemetry configuration overrides are never overwritten by installation or self-update. Test mocks export `PI_TELEMETRY_DISABLED=1`; telemetry tests unset it only after arranging an isolated curl mock. Never commit Better Stack management/API tokens.
