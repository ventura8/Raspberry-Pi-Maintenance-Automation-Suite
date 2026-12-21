# AI Instructions: Raspberry Pi Maintenance & Automation Suite

Technical guidance for AI agents and developers working on this project.

> **AI Agents**: Start with [AGENTS.md](AGENTS.md). Use playbooks under [.agents/skills/](.agents/skills/). Also see [.agent/instructions.md](.agent/instructions.md), [.github/copilot-instructions.md](.github/copilot-instructions.md), and [.github/prompts/README.md](.github/prompts/README.md).
>
> **Mandatory:** whenever you change code, tests, or CI, update the relevant markdown (`README.md`, `Instructions.md`, `docs/*`, `AGENTS.md`, skills/prompts) in the **same change set**.

## Agent layout

| Path                                           | Role                              |
| ---------------------------------------------- | --------------------------------- |
| [AGENTS.md](AGENTS.md)                         | Always-on project law             |
| [.agents/skills/](.agents/skills/)             | Domain + quality + process skills |
| [.github/agents/](.github/agents/)             | Copilot/agent personas            |
| [.github/skills/](.github/skills/)             | Copilot workflow skills           |
| [.github/prompts/](.github/prompts/)           | Chat prompt templates             |
| [.github/instructions/](.github/instructions/) | Path-scoped coding rules          |

## Coverage Requirement

> **Mandatory**: Maintain a minimum of **90% code coverage**.

CI enforces:

- Overall merged coverage ≥ 90%
- Per-file coverage ≥ 90% for each covered script file
- Overall complexity ≤ 15
- Per-file complexity ≤ 15
- Badge updates via `./scripts/build-and-test.sh --coverage-only` or `COVERAGE=1 ./tests/run_suite.sh`
- Always commit `assets/coverage.svg` after coverage-affecting changes

## CI Pipeline

Preferred local gate matching GitHub Actions:

```bash
./scripts/build-and-test.sh --full
```

Actions jobs call the same entrypoint per stage (`--lints-only`, `--coverage-only`, `--distro <image>`). Executable prep is shared via `scripts/ensure_exec.sh`. Test images bake host `CI_UID`/`CI_GID` into user `pi`, and matrix runs use `--user $(id -u):$(id -g)` so bind-mounted checkout writes work on GitHub Actions (runner UID often ≠ 1000).

Static analysis runs on SonarQube Cloud (project `ventura8_Raspberry-Pi-Maintenance-Automation-Suite`, configured by [`sonar-project.properties`](sonar-project.properties)). Coverage reaches Sonar only through CI-based analysis: the coverage gate's `tests/transform_coverage.py` writes `coverage/sonar-coverage.xml` (Sonar's generic coverage format, since Sonar has no native Bash coverage importer) next to `coverage/cobertura.xml`, and the `sonarqube` job in `ci.yml` (which `needs: coverage-gate`) downloads the `coverage-gate` artifact and scans with `sonar.coverageReportPaths=coverage/sonar-coverage.xml`. That job is guarded by `if: env.SONAR_TOKEN != ''`, so it requires the `SONAR_TOKEN` repository secret **and** Automatic Analysis turned off in the SonarQube Cloud project (Administration → Analysis Method). Sonar rejects CI analysis while AutoScan is on, and AutoScan never imports coverage.

Docker images pin every apt/dnf package version and fetch hadolint/actionlint via `ADD --checksum`; hadolint enforces this on all tracked Dockerfiles. Stale pins surface as lane build failures — refresh them per AGENTS.md "Docker Image Pinning".

Stages: Docker lint → coverage on `debian:trixie` → parallel distro matrix (`debian:trixie`, `ubuntu:26.04`, `fedora:46`, `rocky:10`, `archlinux:latest`; Pi 3/4 class support, Pi 5 varies by distro) with compat then e2e in each lane. Compat runs a real text install, `--update`, and uninstall; e2e runs `tests/e2e/*.bats` plus another install/`--update`/uninstall pass under `REAL_DEPS=1`.

## Automatic Dependency Installation

Scripts use `lib/os_pkg.sh` to install dependencies via `apt`, `dnf`, or `pacman`. `msmtp` (which verifies the SMTP server's TLS certificate) is the preferred mailer on every OS family, including Debian-family systems; `ssmtp` is only installed/used as a fallback when `msmtp` is unavailable or has no usable default account.

The interactive installer (`install.sh`) installs UI/runtime dependencies up front: `curl`, mail-transport, and `whiptail`. For `curl|bash` with no adjacent or installed `lib/`, it fetches `os_pkg.sh` / `mail_send.sh` / `ui_msg.sh` from `$RAW_URL/lib/` before `check_dependencies`. The suite version from root `VERSION` is shown from the start (text header and whiptail welcome/menu). Whiptail fresh install offers **Continue/Cancel** and **Download/Cancel** (plus Esc on email/checklist) so the user can abort without completing setup. If whiptail cannot be installed or cannot run, the installer automatically uses the classic text UI. `install.sh --update` remains non-interactive and cron-safe.

Maintenance scripts ship `RECIPIENT_EMAIL="your_email@gmail.com"`. `download_scripts` rewrites that assignment to the configured ssmtp/msmtp user (same `RECIPIENT_EMAIL="..."` substitution as `save_email_configuration`), so fresh install and `--update` never leave a hardcoded third-party inbox. Only values passing `validate_email_address` are injected (otherwise the placeholder is kept), the value is sed-escaped, and `install.sh` always uses the fixed `/etc/msmtprc`, `/etc/ssmtp/ssmtp.conf` and `/etc/ssmtp/revaliases` (no environment override, not even with `TEST_MODE=true`); tests re-point them after sourcing via `tests/helpers/install_test_paths.sh`.

## Samsung SSD Firmware Updates

The `update_samsung_ssd.sh` script dynamically scrapes Samsung's official firmware page to find the latest firmware for detected NVMe SSDs. Supported models include 9100/990/980/970/960/950 series.

**Key Implementation Notes:**

- Primary method: `fwupdmgr` (LVFS)
- Fallback: Scrapes `https://semiconductor.samsung.com/consumer-storage/support/tools/`
- Extracts `fumagician` from ISO's `initrd` to apply updates
- No hardcoded firmware versions - always fetches latest
- Skill playbook: [.agents/skills/samsung-firmware-tester/SKILL.md](.agents/skills/samsung-firmware-tester/SKILL.md)

## Self-Update Mechanism

The suite includes a self-healing capability (`scripts/update_self.sh`) that ensures installations stay current.

- **Version SSOT**: repo-root [`VERSION`](VERSION) file (`vMAJOR.MINOR.PATCH`). GitHub release tags must match it.
- **Automated GitHub Release**: pushing tag `vX.Y.Z` runs [`.github/workflows/release.yml`](.github/workflows/release.yml), which publishes [`docs/releases/vX.Y.Z.md`](docs/releases/) as the release body (H1 = title). Tag commit must be an ancestor of the default branch.
- **Installed copy**: `install.sh` writes `$INSTALL_DIR/.version` from local `VERSION` (or `$RAW_URL/VERSION`).
- **Install location**: `$INSTALL_DIR` defaults to the root-owned `/usr/local/lib/pi-maintenance` (`root:root`, `0755`/`0644`). Root cron runs these scripts, so a user-writable tree (the pre-v1.1.5 `~/pi-scripts`) would let a user-level compromise escalate to root. For the same reason downloads are piped straight into `sudo install /dev/stdin` rather than staged in a user-owned `/tmp` file first. Legacy trees are migrated automatically (re-download, crontab repoint, and removal of the old directory only when it contains nothing but suite files — anything else is left in place). `update_self.sh` derives `INSTALL_DIR` from its own location, not `$HOME`. `install.sh` ignores an exported `INSTALL_DIR` (always the default) and accepts a `RAW_URL` override only when it is `https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/<main|vX.Y.Z>` (what `update_self.sh` exports; it also refuses non-`vX.Y.Z` API tags). Every installer `curl` uses `--proto '=https' --proto-redir '=https'` (`CURL_HTTPS`). There is no `TEST_MODE` exception; tests re-point `INSTALL_DIR` / `RAW_URL` via `tests/helpers/install_test_paths.sh`. Helpers sourced before the first `sudo` always pass the root-owned ancestor check (`_install_src_trusted`; piped `uninstall.sh` uses `_uninstall_src_trusted` and otherwise falls back to inline stubs).
- **Update Logic**:
  1. `update_self.sh` checks the GitHub API (`releases/latest`).
  1. Compares the remote tag with the local `.version` file.
  1. On mismatch: stages tagged `install.sh` and `VERSION` in a temp directory (not `lib/`), exports `RAW_URL` for that tag, then runs `bash install.sh --update` (no stdin pipe). `--update` sources a trusted `$INSTALL_DIR/lib` (or fetches via `$RAW_URL`) when the installer has no trusted sibling `lib/`, replaces scripts atomically (`mktemp` + `mv`), and rewrites crontab lines to `>/dev/null 2>&1`.
- **Notifications**: success / up-to-date / failure emails.
- **Testing**: `tests/component_tests_self_update.bats`
- **Skill**: [.agents/skills/self-update-tester/SKILL.md](.agents/skills/self-update-tester/SKILL.md)

## Documentation Index

- [Project Overview & Directory Structure](docs/project_overview.md)
- [Script Logic & Functionality](docs/script_logic.md)
- [Development & Standards](docs/development_standards.md)
- [Release Notes (GitHub description)](docs/releases/v1.1.13.md) — prepare via `.agents/skills/prepare-release`; published automatically by `.github/workflows/release.yml` when the matching tag is pushed
- [Prompt Templates for Chat Workflows](.github/prompts/README.md)

## Optional observability and dashboard

`lib/telemetry.sh` supplies default-on Better Stack task reporting with bundled public client-ingestion keys. Never commit management/API credentials. Preserve root-owned `/etc/pi-maintenance/telemetry.conf` overrides and `ENABLED=false` opt-outs across updates; `DO_NOT_TRACK=1` and `PI_TELEMETRY_DISABLED=1` disable individual runs. The shared test mocks disable delivery; telemetry tests use an isolated curl mock. See [observability](docs/observability.md) and [local dashboard](webui/README.md). Run `tests/component_tests_telemetry.bats` within the normal suite and the optional web UI tests in its isolated environment, including the per-file 90% coverage and Lizard complexity ≤15 gates documented in `webui/README.md`. All maintenance failures must preserve the first failing exit status after report delivery and cleanup. Every fresh-install UI and matrix path must stop before task scheduling if downloads fail. Release notes: [v1.2.0](docs/releases/v1.2.0.md).
