#!/usr/bin/env bats

# Isolated mocks: these tests never touch the shared /tmp/mocks tree.
setup() {
    export MOCK_DIR="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$MOCK_DIR"
    export PATH="$MOCK_DIR:$PATH"
    # Block any unexpected xargs/external sudo execution as well as function mocks.
    printf '#!/bin/bash\necho UNEXPECTED_EXTERNAL_SUDO\nexit 87\n' > "$MOCK_DIR/sudo"
    /usr/bin/chmod +x "$MOCK_DIR/sudo"
}

@test "failure status: failed EEPROM output cannot trigger a reboot in either library layout" {
    local staged="$BATS_TEST_TMPDIR/installed"
    mkdir -p "$staged/lib"
    cp ./scripts/update_pi_firmware.sh "$staged/"
    cp ./lib/*.sh "$staged/lib/"
    local script
    for script in ./scripts/update_pi_firmware.sh "$staged/update_pi_firmware.sh"; do
        run bash -c '
            source "$1"
            check_and_install_dependencies() { :; }
            rpi-eeprom-update() { :; }
            sudo() {
                if [[ "$1" == rpi-eeprom-update ]]; then
                    echo "UPDATE SUCCESSFUL message preceded failure; reboot unavailable"
                    return 17
                fi
                echo UNEXPECTED_REBOOT
                return 0
            }
            send_mail() { :; }
            main
        ' _ "$script"
        [ "$status" -eq 17 ]
        [[ "$output" != *UNEXPECTED_REBOOT* ]]
        [[ "$output" != *UNEXPECTED_EXTERNAL_SUDO* ]]
        [[ "$output" == *"No firmware update was applied or no reboot is required"* ]]
    done
}

@test "failure status: partial failed pip listing never starts an upgrade" {
    run bash -c '
        source ./scripts/update_pip.sh
        sudo() {
            if [[ "$*" == *"pip3 list"* ]]; then
                printf "Package Version Latest\n------- ------- ------\nexample 1 2\n"
                return 19
            fi
            echo UNEXPECTED_UPGRADE
            return 0
        }
        send_mail() { :; }
        main
    '
    [ "$status" -eq 19 ]
    [[ "$output" == *"Unable to list outdated packages. Upgrade skipped"* ]]
    [[ "$output" != *"All pip3 packages are up-to-date"* ]]
    [[ "$output" != *UNEXPECTED_UPGRADE* ]]
    [[ "$output" != *UNEXPECTED_EXTERNAL_SUDO* ]]
}

@test "failure status: successful EEPROM update retains shutdown failure" {
    run bash -c '
        source ./scripts/update_pi_firmware.sh
        check_and_install_dependencies() { :; }
        rpi-eeprom-update() { :; }
        sudo() {
            if [[ "$1" == rpi-eeprom-update ]]; then echo "UPDATE SUCCESSFUL; reboot required"; return 0; fi
            echo "shutdown refused"
            return 23
        }
        send_mail() { :; }
        main
    '
    [ "$status" -eq 23 ]
    [[ "$output" == *"shutdown refused"* ]]
}

@test "failure status: OS update retains shutdown failure" {
    touch "$BATS_TEST_TMPDIR/reboot-required"
    run env REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required" bash -c '
        source ./scripts/update_pi_os.sh
        pkg_update_system() { :; }
        pkg_reboot_reasons() { echo "test kernel update"; }
        report_disk_space() { :; }
        sudo() { echo "shutdown refused"; return 24; }
        send_mail() { :; }
        main
    '
    [ "$status" -eq 24 ]
    [[ "$output" == *"shutdown refused"* ]]
}

@test "failure status: Docker keeps first prune failure after later mail failure" {
    run bash -c '
        source ./scripts/docker_cleanup.sh
        report_disk_space() { :; }
        sudo() {
            if [[ "$*" == *"system prune"* ]]; then echo "prune failed"; return 25; fi
            return 0
        }
        send_mail() { return 1; }
        main
    '
    [ "$status" -eq 25 ]
    [[ "$output" == *"prune failed"* ]]
    [[ "$output" == *"failed to deliver email"* ]]
}

@test "failure status: legacy Docker pipeline preserves failure and accepts empty success" {
    local prune_rc
    for prune_rc in 0 26; do
        run env PRUNE_RC="$prune_rc" bash -c '
            source ./scripts/docker_cleanup.sh
            report_disk_space() { :; }
            sudo() {
                case "$*" in
                    *"buildx version"*) return 1 ;;
                    *"builder prune"*) echo "DEPRECATED"; return "$PRUNE_RC" ;;
                    *) return 0 ;;
                esac
            }
            send_mail() { :; }
            main
        '
        [ "$status" -eq "$prune_rc" ]
    done
}

@test "failure status: missing log temp file aborts before maintenance" {
    local script
    for script in update_pi_os update_pi_firmware update_pip update_pi_apps docker_cleanup update_samsung_ssd; do
        run bash -c '
            source "./scripts/$1.sh"
            mktemp() { return 1; }
            sudo() { echo UNEXPECTED_MAINTENANCE; return 0; }
            pkg_update_system() { echo UNEXPECTED_MAINTENANCE; }
            send_mail() { echo UNEXPECTED_MAIL; }
            main
        ' _ "$script"
        [ "$status" -eq 1 ]
        [[ "$output" != *UNEXPECTED_MAINTENANCE* ]]
        [[ "$output" != *UNEXPECTED_MAIL* ]]
    done
}

@test "failure status: pip rejects a missing mail helper after completing the package check" {
    run bash -c '
        source ./scripts/update_pip.sh
        sudo() { printf "Package Version Latest\n------- ------- ------\n"; }
        unset -f send_mail
        result=0
        main || result=$?
        rm -f "$LOG_FILE"
        exit "$result"
    '
    [ "$status" -eq 1 ]
    [[ "$output" == *"All pip3 packages are up-to-date"* ]]
    [[ "$output" == *"ERROR: mail helper (lib/mail_send.sh) is not available"* ]]
}

@test "failure status: pip email failure remains nonzero after temporary-log cleanup" {
    run bash -c '
        source ./scripts/update_pip.sh
        sudo() { printf "Package Version Latest\n------- ------- ------\n"; }
        send_mail() { return 9; }
        result=0
        main || result=$?
        [[ ! -e "$LOG_FILE" ]] || exit 99
        exit "$result"
    '
    [ "$status" -eq 1 ]
    [[ "$output" == *"All pip3 packages are up-to-date"* ]]
    [[ "$output" == *"WARNING: failed to deliver email notification"* ]]
}

@test "failure status: pip filtered output preserves installer failure and permits empty success" {
    cat > "$MOCK_DIR/sudo" <<'MOCK'
#!/bin/bash
case "$*" in
    *"pip3 list"*) printf 'Package Version Latest\n------- ------- ------\nexample 1 2\n' ;;
    *"pip3 install"*)
        echo 'DEPRECATION: filtered warning'
        printf '%s\n' "$*" > "$UPGRADE_CALL"
        exit "$UPGRADE_RC"
        ;;
    *) exit 88 ;;
esac
MOCK
    /usr/bin/chmod +x "$MOCK_DIR/sudo"
    local upgrade_rc
    for upgrade_rc in 0 27; do
        run env UPGRADE_RC="$upgrade_rc" UPGRADE_CALL="$BATS_TEST_TMPDIR/upgrade-call" bash -c '
            source ./scripts/update_pip.sh
            send_mail() { :; }
            main
        '
        if [ "$upgrade_rc" -eq 0 ]; then [ "$status" -eq 0 ]; else [ "$status" -eq 123 ]; fi
        echo "$output"
        [[ "$output" == *"Upgrading: example"* ]]
        [[ "$output" != *DEPRECATION* ]]
        [[ "$(cat "$BATS_TEST_TMPDIR/upgrade-call")" == "-H pip3 install --upgrade --break-system-packages example" ]]
    done
}
