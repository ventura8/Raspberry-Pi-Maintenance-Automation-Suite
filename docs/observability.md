# Better Stack observability

Maintenance telemetry is optional and disabled by default. It complements local output and email reports: completed runs send structured analytics to Better Stack Logs; failures additionally send a Sentry-compatible event to Better Stack Errors. Delivery failures never change the maintenance result.

## Configure a machine

Create a Better Stack HTTP Logs source and an Errors application. Copy the source token and ingest host from the Logs source, and the token, host, and numeric application ID from the Errors application's Sentry DSN (`https://TOKEN@HOST/ID`). Logs and Errors use separate credentials; a Logs token cannot replace the Errors token.

Create `/etc/pi-maintenance/telemetry.conf` using a root editor, with literal values in this format:

```ini
ENABLED=true
ENVIRONMENT=production
LOGS_HOST=s123.eu-nbg-2.betterstackdata.com
LOGS_TOKEN=REPLACE_WITH_LOGS_SOURCE_TOKEN
ERRORS_HOST=s456.eu-nbg-2.betterstackdata.com
ERRORS_TOKEN=REPLACE_WITH_ERRORS_APPLICATION_TOKEN
ERRORS_PROJECT_ID=123
```

The hosts above are examples. Use the actual ingest hosts for your resources. Only HTTPS destinations under `betterstackdata.com` and `betterstack.com` are accepted. Do not include a scheme, port, path, quotes, spaces, or shell expressions in values. Unknown configuration keys disable telemetry. `ENVIRONMENT` defaults to `production`; only `production`, `staging`, and `test` are accepted. Use `test` for synthetic integration checks and exclude it from production alerts. Either destination can be omitted to enable only the other signal.

The file must be a readable regular file owned by root, with no symlink or group/other writable ancestor. Use a root-owned `/etc/pi-maintenance` directory with mode `0755`, and mode `0600` for the file. A root-owned file with mode `0640` and a dedicated trusted group allows the user-run Pi-Apps task to read it; add only the intended maintenance account to that group. Unreadable configuration silently disables telemetry for that account. The installer does not create credentials or opt users in.

Set `ENABLED=false` or remove the configuration to opt out. Environment variables cannot replace the configuration path. Configuration is parsed as data and is never sourced or evaluated. Do not run credential-bearing maintenance commands with Bash tracing (`bash -x` or `set -x`).

## Data and delivery

Analytics contain only the fixed service name, allowlisted task name, `maintenance_finished` event, success/error outcome, numeric exit code, elapsed seconds, a validated suite version, and the allowlisted environment. Errors contain a fixed message, the task and allowlisted operation, numeric failure code, suite release, and environment. Each error envelope has a fresh random event identifier from the Linux kernel; it does not identify a machine or user. The fingerprint is task plus operation, keeping repeated failures grouped across releases.

No command output, raw logs, stack traces, hostnames, usernames, email addresses, package lists, device serial numbers, or persistent machine/user identifiers are collected. Analytics describe maintenance runs, not individual people. Errors are emitted separately from success analytics; a handled maintenance failure still marks the run as an error.

Each run sends at most one Logs request and one Errors request. Each request has a two-second connect timeout and five-second total timeout, with no retries, redirects, proxy use, curl configuration loading, or disk queue. Offline or quota-limited machines drop events and continue. Authentication headers are supplied through curl's standard-input configuration, never command-line arguments. Network errors are suppressed to avoid leaking headers or disrupting email reporting.

## Integration and verification

`lib/telemetry.sh` provides `pi_task_begin TASK SCRIPT_DIRECTORY`, `pi_task_failed OPERATION EXIT_CODE`, and `pi_telemetry_finish EXIT_CODE`. The first helper initializes `RPI_TASK_RC`, loads the validated installed/repository version, and starts timing. The second preserves the first nonzero maintenance status even with telemetry disabled. A failed configured email delivery also makes the task return nonzero, including an otherwise up-to-date self-update run; it does not change the installed version or overwrite an earlier maintenance failure. Entry points own their exit handling; sourcing the library installs no traps. Direct instrumentation can use `pi_telemetry_start` and `pi_telemetry_error`.

Run `bats tests/component_tests_telemetry.bats` for deterministic mocked delivery, privacy, configuration, opt-out, grouping, timeout, and failure-status checks. The failure-status regressions also exercise pip with missing or failing mail delivery and filtered installer output, ensuring that cleanup and warning filtering cannot turn a failed run into success. Then run the repository's full Docker gates. After configuring a real machine, run a normal maintenance task and verify `maintenance_finished` in Live tail; verify a naturally occurring failure in Errors before relying on alerts. Unit tests do not establish live ingest interoperability.

Useful analytics include run counts by task/outcome/version, failure rate, and duration distributions. With no persistent machine identifier, these are aggregate run statistics rather than unique-host counts. Configure alerts against actual errors and expected schedules for your deployment; avoid counting ordinary successful runs as error events.

Protocol references: [Better Stack HTTP Logs](https://betterstack.com/docs/logs/ingesting-data/http/logs/), [Better Stack Sentry integration](https://betterstack.com/docs/errors/collecting-errors/sentry-sdk/), and [Sentry envelope item requirements](https://develop.sentry.dev/sdk/foundations/envelopes/envelope-items/).

## Project dashboard and verified ingestion

The project's [Raspberry Pi maintenance dashboard](https://telemetry.betterstack.com/team/t657889/dashboards/1259615) contains completed-run, failure-rate, and duration overview tiles; outcome and task-duration trends; and task/release result tables. Its environment selector defaults to `production`; select `test` to inspect integration checks. The [Logs source extraction rules](https://telemetry.betterstack.com/team/t657889/sources/3006545/metrics) store task, outcome, environment, and version labels, plus duration count/average/maximum metrics. These rules apply to new events and do not backfill older logs. Counts use log-event counts so extracted duration rows cannot double-count runs.

Live verification on 21 December 2026 confirmed both Logs delivery and a grouped Errors event in application `3006546`, team `657889`. After configuring extraction, four synthetic `test` runs across `update_pi_os` and `docker_cleanup` produced the expected four runs, two failures, 50% failure rate, 3.5-second average, and 5-second maximum. All seven dashboard queries were executed successfully against those extracted events before charts were created. Production had no runs in the verification window, so the production view is expected to remain empty until an opted-in installation sends events. These synthetic checks verify protocol interoperability, not real package updates or firmware flashing.

For release verification, check both destinations independently, validate version/environment attribution, and resolve synthetic Errors patterns after inspection. Keep alert conditions restricted to `production`; a useful starting condition is more than zero failed runs within five minutes, routed through the deployment owner's established escalation policy. No additional notification recipients or monitors are created by this integration.

## Lessons reused from related projects

The implementation incorporates the separation of Errors and Logs credentials, numeric timings, handled-stage deduplication, sensitive-data exclusion, bounded delivery, and independent destination verification from [Whisper Pro ASR pull request 85](https://github.com/ventura8/Whisper-Pro-ASR/pull/85). It adapts the privacy-first field selection and fixed-message error handling used in `RoRadio/Core/Analytics.cs` in [RoRadio](https://github.com/ventura8/RoRadio). Neither raw ASR input nor other application input, paths, locals, breadcrumbs, URLs, or command output is uploaded here.

For this Bash suite, a small allowlisted event schema replaces general-purpose automatic context capture. The application-specific ingest tokens remain separate from Better Stack management/API credentials. The per-run request bound limits amplification but is not a billing guarantee: fleet size and maintenance frequency still determine volume. Configure account spending controls separately. There is no durable queue and no release-symbol upload requirement because these events deliberately contain no native or managed stack traces.

Installer regression checks isolate an unavailable `VERSION` fetch from successful helper/script downloads, and assert that telemetry is still installed. The installer coverage driver exercises `_install_atomic_mv` failure handling using a missing source. These checks use the test harness to re-point the pinned installation directory and never depend on an environment override being honored by production code.

Telemetry tests make their isolated curl mock executable with the real `chmod`, because the suite-wide mock PATH intentionally replaces `chmod` with a no-op. Validate this isolation through `COVERAGE=1 ./tests/run_suite.sh --test-file tests/component_tests_telemetry.bats` inside the Debian test container, in addition to direct BATS execution.
