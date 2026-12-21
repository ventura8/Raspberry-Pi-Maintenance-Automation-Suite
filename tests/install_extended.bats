#!/usr/bin/env bats

# Additional coverage tests for install.sh

setup() {
    export MOCK_DIR="/tmp/mocks"
    # Never let installer tests migrate/delete a real ~/pi-scripts on the host.
    export LEGACY_INSTALL_DIR="/tmp/pi-scripts-legacy-isolated"
    export INSTALL_DIR="/tmp/scripts_boost"
    rm -rf "$INSTALL_DIR"
    export SSMTP_CONF="/tmp/ssmtp_boost.conf"
    export MSMTP_CONF="/tmp/msmtprc_boost.conf"
    export REVALIASES="/tmp/revaliases_boost"
    rm -f "$SSMTP_CONF" "$MSMTP_CONF" "$REVALIASES"

    # Always ensure clean shared mocks
    ./tests/setup_mocks.sh > /dev/null
    export PATH="$MOCK_DIR:$PATH"
    export TEST_MODE="true"
    unset INSTALL_USE_WHIPTAIL || true
    export INSTALL_FORCE_TEXT_UI="0"
    export INSTALL_UI_MODE=""
}

# Pass isolated mail paths into bash -c children (setup exports are not inherited by default).
_install_env() {
    printf 'PATH=%q SSMTP_CONF=%q MSMTP_CONF=%q REVALIASES=%q INSTALL_DIR=%q' \
        "$MOCK_DIR:$PATH" "$SSMTP_CONF" "$MSMTP_CONF" "$REVALIASES" "$INSTALL_DIR"
}

@test "Install: Manage Tasks UI - Return to Menu" {
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; manage_tasks_ui <<< '0'"
    [[ "$output" =~ "Enter ID to toggle" ]]
}

@test "Install: Manage Tasks UI - Invalid ID" {
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; manage_tasks_ui <<< $'99\n0'"
    [[ "$output" =~ "Enter ID to toggle" ]]
}

@test "Install: Toggle Task - User Cron (Pi-Apps Enable)" {
    rm -f "$MOCK_DIR/user_cron"
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; toggle_task 5 <<< $'y\n0 6 * * *'"
    [[ "$output" =~ "Pi-Apps Update" ]]
    [[ "$output" =~ "Task enabled" ]]
}

@test "Install: Show Email Config - Missing File" {
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; show_email_config <<< ''"
    [[ "$output" =~ "No mail configuration found" ]]
}

@test "Install: Download Scripts - All Success" {
    # Scripts should ALREADY be present if mocked correctly or we can touch them
    mkdir -p "$INSTALL_DIR"
    run bash -c "export PATH=$MOCK_DIR:$PATH; export INSTALL_DIR=$INSTALL_DIR; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; download_scripts"
    [[ "$output" =~ "Scripts updated" ]]
}

@test "Install: Main Menu - View Email Config (Missing)" {
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; main_menu <<< \$'2\n\n0'"
    [[ "$output" =~ "No mail configuration found" ]]
}

@test "Install: Main Menu - Manage Tasks" {
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; main_menu <<< \$'3\n0\n0'"
    [[ "$output" =~ "Task Status Manager" ]]
}

@test "Install: Cron to Human - Invalid Day" {
    run bash -c "source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; cron_to_human '0 0 * * 8'"
    [[ "$output" =~ "Dow 8" ]]
}

@test "Install: Manage Tasks UI - Toggle Task 1" {
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; manage_tasks_ui <<< $'1\ny\n\n0'"
    [[ "$output" =~ "Task: System OS Update" ]]
}

@test "Install: Main Menu - Uninstall Flow" {
    cat << 'EOF' > "$MOCK_DIR/curl"
#!/bin/bash
echo 'echo "MOCK_UNINSTALL"'
exit 0
EOF
    chmod +x "$MOCK_DIR/curl"
    
    TD=$(mktemp -d)
    cp ./install.sh "$TD/"
    cd "$TD"
    
    run bash -c "export $(_install_env) RAW_URL='http://mock'; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; main_menu <<< \$'6\ny'"
    
    cd - > /dev/null
    rm -rf "$TD"
    
    [[ "$output" =~ "MOCK_UNINSTALL" ]]
}

@test "Install: Entry Point - Manage Mode" {
    mkdir -p "/tmp/pi-scripts-test"
    cp ./install.sh /tmp/install_temp_manage.sh
    sed -i 's/main_menu/exit 0 #/' /tmp/install_temp_manage.sh
    
    run bash -c "export PATH=$MOCK_DIR:$PATH; export INSTALL_DIR='/tmp/pi-scripts-test'; /tmp/install_temp_manage.sh <<< '0'"
    
    rm -f /tmp/install_temp_manage.sh
    rm -rf /tmp/pi-scripts-test
}

@test "Install: Entry Point - Fresh Mode" {
    rm -rf "/tmp/pi-scripts-fresh"
    cp ./install.sh /tmp/install_temp_fresh.sh
    sed -i 's/run_fresh_install/exit 0 #/' /tmp/install_temp_fresh.sh
    
    run bash -c "export PATH=$MOCK_DIR:$PATH; export INSTALL_DIR='/tmp/pi-scripts-fresh'; /tmp/install_temp_fresh.sh <<< '0'"
    
    rm -f /tmp/install_temp_fresh.sh
}
@test "Install: Download Scripts - VERSION unavailable" {
    # Only VERSION is unavailable; helpers and maintenance scripts must still install.
    local staged="$BATS_TEST_TMPDIR/no-version"
    mkdir -p "$staged" "$INSTALL_DIR"
    cp ./install.sh "$staged/install.sh"
    cp "$MOCK_DIR/curl" "$MOCK_DIR/curl-success"
    cat << 'EOF' > "$MOCK_DIR/curl"
#!/bin/bash
for arg in "$@"; do
    [[ $arg == */VERSION ]] && exit 22
done
exec "${MOCK_DIR}/curl-success" "$@"
EOF
    chmod +x "$MOCK_DIR/curl"

    run env INSTALL_SH="$staged/install.sh" bash -c '
        source "$1/helpers/install_test_paths.sh"
        [[ $INSTALL_DIR == /tmp/scripts_boost ]] || exit 99
        download_scripts
    ' bash "$BATS_TEST_DIRNAME"
    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "Scripts updated" ]]
    [[ "$output" =~ "could not read VERSION" ]]
    [[ ! -f "$INSTALL_DIR/.version" ]]
    [[ -s "$INSTALL_DIR/update_pi_os.sh" ]]
    [[ -s "$INSTALL_DIR/lib/telemetry.sh" ]]
    [[ -s "$INSTALL_DIR/lib/os_pkg.sh" ]]
}

@test "Install: Entry Point - Non-Interactive Update" {
    # Test the --update flag with libs only under INSTALL_DIR (parent-dir installer layout).
    mkdir -p "$INSTALL_DIR/lib"
    cp ./lib/*.sh "$INSTALL_DIR/lib/"

    # Temp copy under BATS tmp (never write into bind-mounted repo root).
    local tmp_install="${BATS_TEST_TMPDIR:-/tmp}/install_tmp.sh"
    cp ./install.sh "$tmp_install"
    # Mock download_scripts to avoid real network (redefine right after its definition).
    sed -i 's/^install_main() {$/download_scripts() { echo "MOCKED_DOWNLOAD"; }\ninstall_main() {/' "$tmp_install"

    run bash "$tmp_install" --update

    rm -f "$tmp_install"

    [[ "$status" -eq 0 ]]
    [[ "$output" =~ "MOCKED_DOWNLOAD" ]]
    [[ ! "$output" =~ "command not found" ]]
}

@test "Install: --update fails closed when package helpers are missing" {
    local isolated="${BATS_TEST_TMPDIR:-/tmp}/iso_nolib"
    rm -rf "$isolated"
    mkdir -p "$isolated" "$INSTALL_DIR"
    # Ensure no installed lib fallback and no network bootstrap.
    rm -rf "$INSTALL_DIR/lib"
    cat << 'EOF' > "$MOCK_DIR/curl"
#!/bin/bash
exit 22
EOF
    chmod +x "$MOCK_DIR/curl"
    cp ./install.sh "$isolated/install.sh"
    run bash -c "export PATH=$MOCK_DIR:\$PATH INSTALL_DIR=$INSTALL_DIR; bash \"$isolated/install.sh\" --update"
    [[ "$status" -eq 1 ]]
    [[ "$output" =~ "package helpers not loaded" ]]
}

@test "Install: apply_task_schedule redirects stdout and stderr" {
    : > "$MOCK_DIR/root_cron"
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; apply_task_schedule update_pi_os.sh '0 3 * * 0'"
    [[ "$status" -eq 0 ]]
    grep -q 'update_pi_os.sh >/dev/null 2>&1' "$MOCK_DIR/root_cron"
}

@test "Install: quiet_suite_cron_jobs rewrites lines without redirect" {
    echo "0 1 * * 0 $INSTALL_DIR/update_self.sh" > "$MOCK_DIR/root_cron"
    echo "0 5 * * 0 $INSTALL_DIR/update_pi_apps.sh >/dev/null" > "$MOCK_DIR/user_cron"
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; quiet_suite_cron_jobs"
    [[ "$status" -eq 0 ]]
    grep -q 'update_self.sh >/dev/null 2>&1' "$MOCK_DIR/root_cron"
    grep -q 'update_pi_apps.sh >/dev/null 2>&1' "$MOCK_DIR/user_cron"
}

@test "Install: quiet_suite_cron_jobs preserves @daily macro schedules" {
    echo "@daily $INSTALL_DIR/update_self.sh" > "$MOCK_DIR/root_cron"
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; quiet_suite_cron_jobs"
    [[ "$status" -eq 0 ]]
    grep -qE '^@daily .*update_self\.sh >/dev/null 2>&1$' "$MOCK_DIR/root_cron"
}

@test "Install: atomic download does not break a running dest script" {
    mkdir -p "$INSTALL_DIR"
    local runner_out="${BATS_TEST_TMPDIR:-/tmp}/atomic_runner.out"
    cat > "$INSTALL_DIR/update_self.sh" << 'EOF'
#!/bin/bash
for i in 1 2 3 4 5; do
    sleep 0.2
done
echo ATOMIC_RUNNER_DONE
EOF
    chmod +x "$INSTALL_DIR/update_self.sh" 2> /dev/null || true
    bash "$INSTALL_DIR/update_self.sh" > "$runner_out" &
    local pid=$!
    sleep 0.15
    run bash -c "export PATH=$MOCK_DIR:$PATH; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; download_scripts"
    local wait_rc=0
    wait "$pid" || wait_rc=$?
    [[ "$wait_rc" -eq 0 ]]
    grep -q ATOMIC_RUNNER_DONE "$runner_out"
}

@test "Install: run_interactive coverage" {
    # Exercise the non-test-mode branches of run_interactive
    run bash -c "export TEST_MODE=false; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; run_interactive echo 'test_interactive'"
    [[ "$output" =~ "test_interactive" ]]
}

@test "Install: download_scripts refuses a shell-injecting msmtp user (keeps placeholder)" {
    mkdir -p "$INSTALL_DIR"
    printf 'account default\nhost smtp.gmail.com\nuser x@x.com";touch /tmp/pwned_rcpt;RECIPIENT_EMAIL="x@x.com\n' > "$MSMTP_CONF"
    rm -f /tmp/pwned_rcpt
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; download_scripts"
    [[ "$output" =~ "not a valid email address" ]]
    grep -q '^RECIPIENT_EMAIL="your_email@gmail.com"$' "$INSTALL_DIR/update_pi_os.sh"
    ! grep -q 'pwned_rcpt' "$INSTALL_DIR"/*.sh
    [[ ! -e /tmp/pwned_rcpt ]]
}

@test "Install: download_scripts injects a valid msmtp user verbatim" {
    mkdir -p "$INSTALL_DIR"
    printf 'account default\nhost smtp.gmail.com\nuser first.last+pi@example.com\n' > "$MSMTP_CONF"
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; download_scripts"
    [[ "$output" =~ "Scripts updated" ]]
    grep -q '^RECIPIENT_EMAIL="first.last+pi@example.com"$' "$INSTALL_DIR/update_pi_os.sh"
}

@test "Install: _install_atomic_curl refuses an invalid RECIPIENT_EMAIL" {
    mkdir -p "$INSTALL_DIR"
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; _install_atomic_curl \"\$RAW_URL/scripts/update_pi_os.sh\" \"$INSTALL_DIR/update_pi_os.sh\" 0755 'a@b.co\";id;\"'"
    [[ "$status" -ne 0 ]]
    [[ ! -e "$INSTALL_DIR/update_pi_os.sh" ]]
}

@test "Install: save_email_configuration rejects an invalid address" {
    run bash -c "export $(_install_env); source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; save_email_configuration \$'a@b.co\\nid' pass"
    [[ "$status" -ne 0 ]]
    [[ "$output" =~ "Invalid email format" ]]
}

@test "Install: _sed_replacement_escape escapes sed specials" {
    run bash -c "source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; _sed_replacement_escape 'a/b&c\\d'"
    [[ "$output" == 'a\/b\&c\\d' ]]
}

@test "Install: mail config paths ignore the environment even with TEST_MODE=true" {
    local mode
    for mode in true false; do
        run bash -c "export TEST_MODE=$mode MSMTP_CONF=/tmp/evil SSMTP_CONF=/tmp/evil2 REVALIASES=/tmp/evil3; \
source ./install.sh; echo \"\$MSMTP_CONF \$SSMTP_CONF \$REVALIASES\""
        [[ "$output" == *"/etc/msmtprc /etc/ssmtp/ssmtp.conf /etc/ssmtp/revaliases"* ]]
        [[ "$output" != *"/tmp/evil"* ]]
    done
}

@test "Install: untrusted RAW_URL override is ignored (even with TEST_MODE=true)" {
    local url
    for url in 'https://attacker.example/tree' 'http://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/main' \
        'https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/evil-branch' \
        'https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/v1.2.3/../x' \
        'https://raw.githubusercontent.com/attacker/Raspberry-Pi-Maintenance-Automation-Suite/main'; do
        run bash -c "export TEST_MODE=true RAW_URL='$url'; source ./install.sh 2>&1; echo \"URL=\$RAW_URL\""
        [[ "$output" == *"ignoring untrusted RAW_URL"* ]]
        [[ "$output" == *"URL=https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/main"* ]]
    done
}

@test "Install: release-tag RAW_URL from update_self.sh is honoured" {
    local url='https://raw.githubusercontent.com/ventura8/Raspberry-Pi-Maintenance-Automation-Suite/v1.2.3'
    run bash -c "export RAW_URL='$url'; source ./install.sh 2>&1; echo \"URL=\$RAW_URL\""
    [[ "$output" != *"ignoring untrusted RAW_URL"* ]]
    [[ "$output" == *"URL=$url"* ]]
}

@test "Install: INSTALL_DIR from the environment is ignored (even with TEST_MODE=true)" {
    run bash -c "export TEST_MODE=true INSTALL_DIR=/tmp/pi-scripts-implant; source ./install.sh; echo \"DIR=\$INSTALL_DIR\""
    [[ "$output" == *"DIR=/usr/local/lib/pi-maintenance"* ]]
}

@test "Install: planted user-writable INSTALL_DIR libs are never sourced before sudo" {
    local plant
    plant=$(mktemp -d)
    mkdir -p "$plant/lib"
    for f in ui_msg.sh os_pkg.sh mail_send.sh; do
        printf 'pkg_install() { echo POC_PKG_INSTALL_HIJACKED; }\nhas_mail_sender() { return 0; }\n' > "$plant/lib/$f"
    done
    run bash -c "cd / && export PATH='$PATH' TEST_MODE=true INSTALL_DIR='$plant'; cat '$PWD/install.sh' | bash -c 'source /dev/stdin; pkg_install curl'"
    rm -rf "$plant"
    [[ "$output" != *"POC_PKG_INSTALL_HIJACKED"* ]]
}

@test "Install: every curl fetch is pinned to HTTPS" {
    run bash -c "grep -nE '(^|[^_])curl ' ./install.sh | grep -vE 'CURL_HTTPS|command -v curl|^[0-9]+: *#'"
    [ -z "$output" ]
}

@test "Install: matrix fresh install aborts on an invalid MATRIX_EMAIL" {
    run bash -c "export $(_install_env) MATRIX_EMAIL='bad\";id;\"' MATRIX_PASS=pass; source $BATS_TEST_DIRNAME/helpers/install_test_paths.sh; run_fresh_install_matrix"
    [[ "$status" -ne 0 ]]
    [[ "$output" =~ "Invalid email format" ]]
    [[ ! "$output" =~ "Installation Complete!" ]]
}

@test "Install: all fresh paths abort before scheduling after failed downloads" {
    local entry
    for entry in run_fresh_install_matrix _run_fresh_install_text_after_deps run_fresh_install_whiptail; do
        run bash -c '
            source "$1"
            MATRIX_EMAIL=test@example.com MATRIX_PASS=test
            check_dependencies() { :; }
            save_email_configuration() { :; }
            configure_email_text() { :; }
            configure_email_whiptail() { :; }
            wt_yesno() { return 0; }
            download_scripts() { return 7; }
            _enable_default_fresh_tasks() { echo UNEXPECTED_SCHEDULE; }
            _enable_selected_fresh_tasks_text() { echo UNEXPECTED_SCHEDULE; }
            _enable_selected_fresh_tasks_whiptail() { echo UNEXPECTED_SCHEDULE; }
            main_menu_text() { echo UNEXPECTED_MENU; }
            main_menu_whiptail() { echo UNEXPECTED_MENU; }
            "$2"
        ' _ "$BATS_TEST_DIRNAME/helpers/install_test_paths.sh" "$entry"
        [ "$status" -eq 1 ]
        [[ "$output" != *UNEXPECTED_* ]]
        [[ "$output" != *"Installation Complete!"* ]]
    done
}
