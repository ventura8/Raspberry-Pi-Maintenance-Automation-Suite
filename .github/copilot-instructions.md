# Copilot Instructions

## Project context

Bash maintenance automation for Raspberry Pi and compatible Linux systems (Debian/Ubuntu/Fedora/Rocky/Arch), with BATS tests and Dockerized CI (`./scripts/build-and-test.sh --full`).

Authoritative rules: [`AGENTS.md`](../AGENTS.md). Task playbooks: [`.agents/skills/`](../.agents/skills/).

## Engineering expectations

1. Prefer simple, explicit Bash over clever one-liners.
1. Keep behavior deterministic under `tests/setup_mocks.sh`.
1. Maintain Pi and non-Pi paths (skip Pi-only tasks on non-Pi; keep firmware updates).
1. Keep email/reporting and reboot signaling stable unless explicitly changing them.
1. Use `lib/os_pkg.sh` for portable package installs; `lib/mail_send.sh` for mail where applicable.
1. Use `lib/ui_msg.sh` for user-facing strings (`_pi_gettext` / `_pi_gettextf`); English-only — no catalogs.

## Quality gates

1. No lint/formatter suppressions or broad ignores.
1. Line length ≤ 140 for shell, YAML, Dockerfiles (Markdown unrestricted).
1. Coverage ≥ 90% overall and per-file; complexity ≤ 15 overall and per-file.
1. Meet complexity via refactor, never by deleting useful comments.
1. Prefer Docker gates over host-only validation when Docker is available.

## Installer / CI specifics

1. Whiptail default UI; text UI automatic fallback when whiptail cannot run.
1. `install.sh --update` is non-interactive and must remain cron-safe for `update_self.sh` (stage tagged installer + `VERSION` in `mktemp` without `lib/`, source trusted `$INSTALL_DIR/lib` or fetch via `$RAW_URL`, atomic script replace, crontab `>/dev/null 2>&1`).
1. Maintenance scripts ship `RECIPIENT_EMAIL="your_email@gmail.com"`; `download_scripts` rewrites that assignment to the configured mail user. Only values passing `validate_email_address` are injected (otherwise the placeholder is kept), the value is sed-escaped, and `install.sh` always uses the fixed `/etc/msmtprc`, `/etc/ssmtp/ssmtp.conf` and `/etc/ssmtp/revaliases` (no environment override, not even with `TEST_MODE=true`); tests re-point them after sourcing via `tests/helpers/install_test_paths.sh`.
1. Suite version SSOT is root `VERSION`; GitHub tags and `$INSTALL_DIR/.version` must match it.
1. `INSTALL_DIR` defaults to the root-owned `/usr/local/lib/pi-maintenance`; root cron runs those scripts, so writes must go through `_install_run` / `_install_atomic_mv` (root:root, 0755/0644) and no `$HOME`-based default may return; downloads stream into the privileged `install` (`_install_atomic_curl`), never via a user-owned `/tmp` staging file. Legacy `~/pi-scripts` trees are migrated (re-download, crontab repoint; the old directory is removed only when it holds nothing but suite files); tests isolate `LEGACY_INSTALL_DIR`. An exported `INSTALL_DIR` is always ignored and `RAW_URL` must be this repo's `main` / `vX.Y.Z` raw URL (tests re-point both via `tests/helpers/install_test_paths.sh`, never via `TEST_MODE`); installer `curl` calls use `CURL_HTTPS` (https-only, redirects included).
1. Distro matrix: `debian:trixie`, `ubuntu:26.04`, `fedora:46`, `rocky:10`, `archlinux:latest`.

## Documentation discipline

**Always** update markdown in the **same change set** as code, tests, or CI edits that change behavior, commands, paths, UI, distros, or contributor workflow. Incomplete without docs.

When behavior or standards change, update:

1. `README.md`
1. `Instructions.md`
1. `docs/*` as needed
1. `AGENTS.md` and affected `.agents/skills/**` / `.github/**` agent configs
1. `.agent/instructions.md` when the mandatory agent workflow changes
1. `docs/releases/vX.Y.Z.md` when preparing a versioned release (published by `.github/workflows/release.yml` on tag push after the release commit is merged into the default branch)

## Optional monitoring and local dashboard

See `docs/observability.md` for default-on Better Stack reporting and persistent/per-run opt-outs and `webui/README.md` for loopback-only controls. Preserve trusted credential configuration, allowlisted telemetry fields, bounded requests, and nonzero maintenance failures. Dashboard task execution must remain fixed-path, user-run, and protected against cross-origin requests. Run both Bash Docker gates and the optional dashboard tests before release, including per-file Python coverage ≥90% and Lizard complexity ≤15.
