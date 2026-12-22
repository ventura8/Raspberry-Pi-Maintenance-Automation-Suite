#!/usr/bin/env bats

setup() {
    unset PI_TELEMETRY_DISABLED DO_NOT_TRACK
    source ./lib/telemetry.sh
    PI_TELEMETRY_CONFIG="$BATS_TEST_TMPDIR/telemetry.conf"
    export TELEMETRY_CAPTURE="$BATS_TEST_TMPDIR/requests"
    mkdir -p "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/curl" << 'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$TELEMETRY_CAPTURE"
cat >> "$TELEMETRY_CAPTURE.headers"
exit "${TELEMETRY_CURL_EXIT:-0}"
MOCK
    # The suite puts a no-op chmod in PATH; this isolated curl must really be executable.
    /usr/bin/chmod +x "$BATS_TEST_TMPDIR/bin/curl"
    export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    cat > "$PI_TELEMETRY_CONFIG" << 'CONFIG'
ENABLED=true
LOGS_HOST=s123.eu-nbg-2.betterstackdata.com
LOGS_TOKEN=logs-secret
ERRORS_HOST=s456.eu-nbg-2.betterstackdata.com
ERRORS_TOKEN=errors-secret
ERRORS_PROJECT_ID=123
CONFIG
}

allow_test_config() {
    # Unit seam only: production always checks root ownership and every ancestor.
    _pi_telemetry_trusted() { return 0; }
}

@test "telemetry: untrusted configuration disables delivery but absent configuration uses project defaults" {
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
    rm "$PI_TELEMETRY_CONFIG"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    [ "$(grep -c '^POST$' "$TELEMETRY_CAPTURE")" -eq 2 ]
    grep -Fq 'https://s3006545.eu-central-1a.betterstackdata.com/' "$TELEMETRY_CAPTURE"
    grep -Fq 'https://s3006546.eu-central-1a.betterstackdata.com/api/3006546/envelope/' "$TELEMETRY_CAPTURE"
}

@test "telemetry: opt-out and unknown config fail closed without evaluation" {
    allow_test_config
    printf 'ENABLED=false\n' > "$PI_TELEMETRY_CONFIG"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    printf 'ENABLED=true\nUNKNOWN=$(touch %s)\n' "$BATS_TEST_TMPDIR/executed" > "$PI_TELEMETRY_CONFIG"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    [ ! -e "$BATS_TEST_TMPDIR/executed" ]
    [ ! -e "$TELEMETRY_CAPTURE" ]
}

@test "telemetry: success emits one private analytics summary without credentials in argv" {
    allow_test_config
    PI_TELEMETRY_VERSION=v1.2.3
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 0
    pi_telemetry_finish 0
    [ "$(grep -c '^POST$' "$TELEMETRY_CAPTURE")" -eq 1 ]
    grep -q '"outcome":"success"' "$TELEMETRY_CAPTURE"
    grep -q '"version":"v1.2.3"' "$TELEMETRY_CAPTURE"
    ! grep -q 'secret\|hostname\|recipient\|envelope' "$TELEMETRY_CAPTURE"
    grep -q 'Authorization: Bearer logs-secret' "$TELEMETRY_CAPTURE.headers"
}

@test "telemetry: failure emits one grouped envelope and one analytics summary" {
    allow_test_config
    pi_telemetry_start docker_cleanup
    pi_telemetry_error cleanup 7
    pi_telemetry_error maintenance 8
    pi_telemetry_finish 0
    [ "$(grep -c '^POST$' "$TELEMETRY_CAPTURE")" -eq 2 ]
    grep -Fq '"fingerprint":["docker_cleanup","cleanup"]' "$TELEMETRY_CAPTURE"
    grep -Fq '"exit_code":7' "$TELEMETRY_CAPTURE"
    grep -Eq '^\{"event_id":"[0-9a-f]{32}"\}$' "$TELEMETRY_CAPTURE"
    grep -Fq 'application/x-sentry-envelope' "$TELEMETRY_CAPTURE"
    grep -Fq 'https://s456.eu-nbg-2.betterstackdata.com/api/123/envelope/' "$TELEMETRY_CAPTURE"
    grep -q 'sentry_key=errors-secret' "$TELEMETRY_CAPTURE.headers"
}

@test "telemetry: malformed identifiers and injected endpoints never leave the host" {
    allow_test_config
    pi_telemetry_start 'bad"task'
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
    printf 'LOGS_HOST=evil.example\nERRORS_HOST=evil.example\n' >> "$PI_TELEMETRY_CONFIG"
    pi_telemetry_start update_self
    pi_telemetry_error 'bad"operation' 1
    pi_telemetry_error maintenance '1+1'
    pi_telemetry_finish 256
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
}

@test "telemetry: delivery failures fail open with bounded requests and no retries" {
    allow_test_config
    export TELEMETRY_CURL_EXIT=22
    pi_telemetry_start update_self
    pi_telemetry_finish 1
    [ "$?" -eq 0 ]
    [ "$(grep -c '^POST$' "$TELEMETRY_CAPTURE")" -eq 2 ]
    grep -A1 '^--max-time$' "$TELEMETRY_CAPTURE" | grep -q '^5$'
    grep -A1 '^--retry$' "$TELEMETRY_CAPTURE" | grep -q '^0$'
    grep -A1 '^--max-redirs$' "$TELEMETRY_CAPTURE" | grep -q '^0$'
    grep -q '"operation":"maintenance"' "$TELEMETRY_CAPTURE"
}

@test "telemetry: config path from environment is ignored on load" {
    export PI_TELEMETRY_CONFIG=/tmp/attacker
    source ./lib/telemetry.sh
    [ "$PI_TELEMETRY_CONFIG" = /etc/pi-maintenance/telemetry.conf ]
}

@test "telemetry: task failure status survives disabled telemetry" {
    printf 'ENABLED=false\n' > "$PI_TELEMETRY_CONFIG"
    pi_task_begin update_pi_os "$BATS_TEST_TMPDIR"
    pi_task_failed package_update 7
    pi_task_failed mail 9
    [ "$RPI_TASK_RC" -eq 7 ]
    pi_task_begin update_pi_os "$BATS_TEST_TMPDIR"
    pi_task_failed maintenance invalid
    [ "$RPI_TASK_RC" -eq 1 ]
}

@test "telemetry: task begin reads version and rejects arbitrary content" {
    allow_test_config
    printf 'v1.2.3\n' > "$BATS_TEST_TMPDIR/.version"
    pi_task_begin update_pi_os "$BATS_TEST_TMPDIR"
    [ "$PI_TELEMETRY_VERSION" = v1.2.3 ]
    printf 'private-host@example.com\n' > "$BATS_TEST_TMPDIR/.version"
    pi_task_begin update_pi_os "$BATS_TEST_TMPDIR"
    [ "$PI_TELEMETRY_VERSION" = unknown ]
}

@test "telemetry: configuration trust checks traverse ancestors and reject unsafe metadata" {
    stat() { printf '%s\n' "${TELEMETRY_STAT_VALUE:-0 755}"; }
    _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG"
    TELEMETRY_STAT_VALUE='1000 600'
    ! _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG"
    TELEMETRY_STAT_VALUE='0 invalid'
    ! _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG"
    TELEMETRY_STAT_VALUE='0 622'
    ! _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG"
    stat() {
        if [[ ${*: -1} == /tmp ]]; then printf '0 1777\n'; else printf '0 600\n'; fi
    }
    ! _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG"
    stat() { return 1; }
    ! _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG"
}

@test "telemetry: symlink configuration and symlink ancestors fail trust" {
    stat() { printf '0 755\n'; }
    ln -s "$PI_TELEMETRY_CONFIG" "$BATS_TEST_TMPDIR/link.conf"
    ! _pi_telemetry_trusted "$BATS_TEST_TMPDIR/link.conf"
    ln -s "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR/link-dir"
    ! _pi_telemetry_trusted "$BATS_TEST_TMPDIR/link-dir/telemetry.conf"
}

@test "telemetry: environment is allowlisted and appears in both destinations" {
    allow_test_config
    printf '\n# Test attribution\nENVIRONMENT=test' >> "$PI_TELEMETRY_CONFIG"
    pi_task_begin update_self "$BATS_TEST_TMPDIR"
    pi_telemetry_finish 1
    [ "$(grep -c '"environment":"test"' "$TELEMETRY_CAPTURE")" -eq 2 ]
    rm "$TELEMETRY_CAPTURE"
    printf '\nENVIRONMENT=private-machine\n' >> "$PI_TELEMETRY_CONFIG"
    pi_task_begin update_self "$BATS_TEST_TMPDIR"
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
}

@test "telemetry: malformed credentials and project identifiers cannot enter requests" {
    allow_test_config
    printf 'LOGS_TOKEN=secret"injection\nERRORS_PROJECT_ID=1/evil\n' >> "$PI_TELEMETRY_CONFIG"
    pi_task_begin update_self "$BATS_TEST_TMPDIR"
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
}

@test "telemetry: duration cannot be negative and zero failure codes are ignored" {
    allow_test_config
    pi_task_begin update_self "$BATS_TEST_TMPDIR"
    _PT_STARTED=$((SECONDS + 100))
    pi_telemetry_error maintenance 0
    pi_telemetry_finish 0
    grep -q '"duration_seconds":0' "$TELEMETRY_CAPTURE"
    grep -q '"outcome":"success"' "$TELEMETRY_CAPTURE"
}

@test "telemetry: environment opt-outs block both destinations even with enabled configuration" {
    allow_test_config
    PI_TELEMETRY_DISABLED=1
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    unset PI_TELEMETRY_DISABLED
    DO_NOT_TRACK=1
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
}

@test "telemetry: opt-out survives helper reload while removing it restores defaults" {
    allow_test_config
    printf 'ENABLED=false\n' > "$PI_TELEMETRY_CONFIG"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    source ./lib/telemetry.sh
    PI_TELEMETRY_CONFIG="$BATS_TEST_TMPDIR/telemetry.conf"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
    rm "$PI_TELEMETRY_CONFIG"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 0
    [ "$(grep -c '^POST$' "$TELEMETRY_CAPTURE")" -eq 1 ]
}

@test "telemetry: symlink configuration directory never falls back to default delivery" {
    ln -s "$BATS_TEST_TMPDIR/missing" "$BATS_TEST_TMPDIR/config-link"
    PI_TELEMETRY_CONFIG="$BATS_TEST_TMPDIR/config-link/telemetry.conf"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    [ ! -e "$TELEMETRY_CAPTURE" ]
}

@test "telemetry: inaccessible configuration directory never falls back to default delivery" {
    mkdir "$BATS_TEST_TMPDIR/private-config"
    PI_TELEMETRY_CONFIG="$BATS_TEST_TMPDIR/private-config/telemetry.conf"
    /usr/bin/chmod 000 "$BATS_TEST_TMPDIR/private-config"
    pi_telemetry_start update_pi_os
    pi_telemetry_finish 1
    /usr/bin/chmod 700 "$BATS_TEST_TMPDIR/private-config"
    [ ! -e "$TELEMETRY_CAPTURE" ]
}
