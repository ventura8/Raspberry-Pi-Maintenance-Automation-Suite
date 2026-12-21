#!/bin/bash
# Description: Interactive installer for the Raspberry Pi Maintenance Suite.
# Fetches scripts, configures email, and allows selective scheduling and timing of tasks.
# Functions as a one-line installer for fresh setups, and a management UI for existing setups.
# Default UI is whiptail; current text UI is used automatically when whiptail cannot run.

# --- Configuration ---
GITHUB_USER="ventura8"
REPO_NAME="Raspberry-Pi-Maintenance-Automation-Suite"
BRANCH="main"
UI_MODE_WHIPTAIL="whiptail"

# Repeated literals (shelldre:S1192).
TR_UPPER='[:upper:]'
TR_LOWER='[:lower:]'
TR_SPACE='[:space:]'
STATE_ENABLED="ENABLED"
MSG_EMAIL_CONFIG="Email Configuration"
MSG_PRESS_ENTER="Press Enter to return..."
MSG_RUN_ENABLED_TASKS="Run Enabled Tasks Now"
MSG_TASKS_CANCELLED="Cancelled: Enabled tasks were not run."
# Every fetch is HTTPS-only, redirects included: a downgrade to http:// would let a network attacker
# feed code that is evaluated here and installed into the root-cron tree.
CURL_HTTPS=(--proto '=https' --proto-redir '=https')
_RAW_URL_PREFIX="https://raw.githubusercontent.com/$GITHUB_USER/$REPO_NAME/"
DEFAULT_RAW_URL="${_RAW_URL_PREFIX}${BRANCH}"

# RAW_URL decides which bytes are eval'ed and installed for root cron, so an ambient override is
# only honoured when it points at this repository on $BRANCH or a vX.Y.Z release tag (what
# update_self.sh exports). Not even TEST_MODE relaxes this (it is env-controlled too): tests that
# need a mock URL re-point RAW_URL after sourcing, via tests/helpers/install_test_paths.sh.
_raw_url_allowed() {
    local url="$1" ref
    [[ "$url" == "$_RAW_URL_PREFIX"* ]] || return 1
    ref="${url#"$_RAW_URL_PREFIX"}"
    [[ "$ref" == "$BRANCH" ]] || [[ "$ref" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
    return
}

if [[ -n "${RAW_URL:-}" ]] && ! _raw_url_allowed "$RAW_URL"; then
    printf 'Warning: ignoring untrusted RAW_URL override; using %s\n' "$DEFAULT_RAW_URL" >&2
    RAW_URL="$DEFAULT_RAW_URL"
else
    RAW_URL="${RAW_URL:-$DEFAULT_RAW_URL}"
fi

# Root cron executes these scripts, so they must live under a root-owned tree: a user-writable
# location (the pre-v1.1.5 default $HOME/pi-scripts) lets the login user swap in code that root runs.
# The location is fixed and the environment is ignored: an implant exporting INSTALL_DIR=~/x must
# not pick a user-writable tree for root cron, nor make _install_src_trusted wave through helpers
# sourced before the first sudo. (update_self.sh <= v1.1.4 exported INSTALL_DIR=$HOME/pi-scripts;
# that and any other custom tree still referenced by crontab is migrated as a legacy install.)
# Tests re-point INSTALL_DIR after sourcing, via tests/helpers/install_test_paths.sh.
DEFAULT_INSTALL_DIR="/usr/local/lib/pi-maintenance"
LEGACY_INSTALL_DIR="${LEGACY_INSTALL_DIR:-$HOME/pi-scripts}"
INSTALL_DIR="$DEFAULT_INSTALL_DIR"
# The mail config paths feed the RECIPIENT_EMAIL rewrite of root-cron scripts and the `sudo tee`
# that stores the app password, so they are fixed: an implant exporting MSMTP_CONF=~/evil (or
# TEST_MODE=true) must not choose what download_scripts reads or where the password is written.
# Tests re-point them after sourcing this file (tests/helpers/install_test_paths.sh).
SSMTP_CONF="/etc/ssmtp/ssmtp.conf"
REVALIASES="/etc/ssmtp/revaliases"
MSMTP_CONF="/etc/msmtprc"

_INSTALL_ROOT=""
_INSTALL_SCRIPT="${BASH_SOURCE[0]:-}"
if [[ -n "$_INSTALL_SCRIPT" && "$_INSTALL_SCRIPT" != /dev/* && "$_INSTALL_SCRIPT" != /proc/* && -f "$_INSTALL_SCRIPT" ]]; then
    _INSTALL_ROOT="$(cd "$(dirname "$_INSTALL_SCRIPT")" && pwd)"
fi

# --- Install tree (root-owned) helpers ---
# The default INSTALL_DIR sits under a root-owned tree, so writes go through sudo (unless already
# root) and installed files are forced to root:root. A user-writable INSTALL_DIR (only reachable
# when a test harness re-points it) is written directly and its ownership left alone.
# Defined early: parse-time lib sourcing calls _install_src_trusted before any sudo.
_install_dir_needs_root() {
    local dir="${INSTALL_DIR:-}"
    [[ -n "$dir" ]] || return 0
    while [[ ! -e "$dir" ]] && [[ "$dir" != "/" ]]; do
        dir=$(dirname "$dir")
    done
    [[ ! -w "$dir" ]]
    return
}

# A local source may feed a privileged install(1) or be sourced as a suite helper only when the
# installing user cannot change it: the file and every ancestor directory are root-owned and not
# group/other-writable (a sticky ancestor such as /tmp is fine above the parent: only its owner,
# root, may rename the entry). A user checkout or user-owned mktemp tree fails this and
# download_scripts streams that file from RAW_URL instead. The check is skipped only for a
# writable INSTALL_DIR, which crosses no boundary; INSTALL_DIR is pinned to the root-owned default
# (env ignored), so the parse-time helper sourcing before the first sudo is always checked.
# Prints the path to source/copy from: the validated canonical path, so a user-replaceable symlink
# on the original pathname cannot be retargeted between this check and the privileged operation.
_install_src_trusted() {
    local file path perms
    if [[ "$(id -u)" -ne 0 ]] && ! _install_dir_needs_root; then
        printf '%s' "$1"
        return 0
    fi
    file=$(realpath -e -- "$1" 2> /dev/null) || return 1
    # The file and its parent must be strictly root-only writable.
    for path in "$file" "$(dirname "$file")"; do
        perms=$(stat -c '%u %A' "$path" 2> /dev/null) || return 1
        [[ "$perms" =~ ^0\ .....-..-. ]] || return 1
    done
    # Higher ancestors: root-owned, and either not group/other-writable or sticky.
    path=$(dirname "$file")
    while [[ "$path" != "/" ]]; do
        path=$(dirname "$path")
        perms=$(stat -c '%u %A' "$path" 2> /dev/null) || return 1
        [[ "$perms" =~ ^0\ (.....-..-.|.........[tT])$ ]] || return 1
    done
    printf '%s' "$file"
    return 0
}

# Prefer trusted libs next to this installer (repo or staged tree); else the installed copy.
_install_lib_root() {
    if [[ -n "$_INSTALL_ROOT" ]] && [[ -f "$_INSTALL_ROOT/lib/os_pkg.sh" ]] &&
        _install_src_trusted "$_INSTALL_ROOT/lib/os_pkg.sh" > /dev/null 2>&1; then
        printf '%s' "$_INSTALL_ROOT/lib"
        return 0
    fi
    if [[ -n "${INSTALL_DIR:-}" ]] && [[ -f "$INSTALL_DIR/lib/os_pkg.sh" ]] &&
        _install_src_trusted "$INSTALL_DIR/lib/os_pkg.sh" > /dev/null 2>&1; then
        printf '%s' "$INSTALL_DIR/lib"
        return 0
    fi
    return 1
}

_source_lib_dir() {
    local lib_root="$1"
    local lib_file trusted_file
    [[ -n "$lib_root" ]] && [[ -f "$lib_root/os_pkg.sh" ]] || return 1
    for lib_file in ui_msg.sh os_pkg.sh mail_send.sh; do
        if [[ -f "$lib_root/$lib_file" ]]; then
            trusted_file=$(_install_src_trusted "$lib_root/$lib_file") || return 1
            # shellcheck source=/dev/null
            source "$trusted_file"
        elif [[ "$lib_file" != "ui_msg.sh" ]]; then
            return 1
        fi
    done
    return 0
}

# curl|bash has no sibling lib/; fetch package/mail/UI helpers from RAW_URL and evaluate them
# straight from memory. Never stage them in a user-writable temp dir and source that: same-UID
# malware could swap the file before `source` and hijack pkg_install (the first sudo prompt).
# Keeping the bytes off disk gives the helpers the same trust as the piped installer itself.
# ui_msg.sh is required: without it the libs would resolve ui_msg.sh against BASH_SOURCE, which
# is empty under eval, i.e. the current directory.
_fetch_bootstrap_libs() {
    local lib_file content
    command -v curl > /dev/null 2>&1 || return 1
    for lib_file in ui_msg.sh os_pkg.sh mail_send.sh; do
        if ! content=$(curl "${CURL_HTTPS[@]}" -fsSL "$RAW_URL/lib/$lib_file"); then
            return 1
        fi
        eval "$content" || return 1
    done
    return 0
}

_source_install_libs() {
    local lib_root
    if lib_root=$(_install_lib_root); then
        if _source_lib_dir "$lib_root"; then
            return 0
        fi
    fi
    _fetch_bootstrap_libs
    return
}

_ensure_install_helpers() {
    if declare -F pkg_install > /dev/null 2>&1 && declare -F has_mail_sender > /dev/null 2>&1; then
        return 0
    fi
    _pi_echo "Error: package helpers not loaded. Cannot continue."
    return 1
}

_source_install_libs || true
if ! declare -F _pi_gettext > /dev/null 2>&1; then
    _ui_msg_src=""
    if [[ -n "$_INSTALL_ROOT" ]] && [[ -f "$_INSTALL_ROOT/lib/ui_msg.sh" ]]; then
        _ui_msg_src=$(_install_src_trusted "$_INSTALL_ROOT/lib/ui_msg.sh") || _ui_msg_src=""
    fi
    if [[ -n "$_ui_msg_src" ]]; then
        # shellcheck source=lib/ui_msg.sh
        source "$_ui_msg_src"
    else
        _pi_gettext() {
            printf '%s' "$1"
            return
        }
        _pi_gettextf() {
            local format="$1" argument prefix suffix
            shift
            for argument in "$@"; do
                case "$format" in
                    *%s*)
                        prefix=${format%%\%s*}
                        suffix=${format#*%s}
                        format="${prefix}${argument}${suffix}"
                        ;;
                    *) ;;
                esac
            done
            printf '%s' "$format"
            return
        }
        _pi_echo() {
            printf '%s\n' "$1"
            return
        }
        _pi_echof() {
            local format
            format=$(_pi_gettextf "$@")
            printf '%s\n' "$format"
            return
        }
    fi
    unset _ui_msg_src
fi

if ! declare -F pkg_install > /dev/null 2>&1 || ! declare -F has_mail_sender > /dev/null 2>&1; then
    _source_install_libs || true
fi

# UI mode: whiptail preferred; text fallback when unavailable.
# In TEST_MODE, text is default unless INSTALL_USE_WHIPTAIL=1 (keeps stdin-driven tests stable).
INSTALL_USE_WHIPTAIL="${INSTALL_USE_WHIPTAIL:-}"
INSTALL_FORCE_TEXT_UI="${INSTALL_FORCE_TEXT_UI:-0}"
INSTALL_UI_IN_FD="${INSTALL_UI_IN_FD:-}"
INSTALL_UI_OUT_FD="${INSTALL_UI_OUT_FD:-}"
INSTALL_UI_MODE="${INSTALL_UI_MODE:-}"

# --- Script Definitions ---
declare -A SCRIPTS
# 1-based index
SCRIPTS[1]="update_pi_os.sh"
SCRIPTS[2]="update_pi_firmware.sh"
SCRIPTS[3]="update_pip.sh"
SCRIPTS[4]="docker_cleanup.sh"
SCRIPTS[5]="update_pi_apps.sh"
SCRIPTS[6]="update_samsung_ssd.sh"
SCRIPTS[7]="update_self.sh"

declare -A NAMES
NAMES[1]="System OS Update"
NAMES[2]="Firmware Update"
NAMES[3]="Python Pip Update"
NAMES[4]="Docker Cleanup"
NAMES[5]="Pi-Apps Update"
NAMES[6]="Samsung SSD Firmware Update"
NAMES[7]="Self-Update Service"

# Display name for task id.
_pi_task_name() {
    local task_id="$1"
    case "$task_id" in
        1) _pi_gettext "System OS Update" ;;
        2) _pi_gettext "Firmware Update" ;;
        3) _pi_gettext "Python Pip Update" ;;
        4) _pi_gettext "Docker Cleanup" ;;
        5) _pi_gettext "Pi-Apps Update" ;;
        6) _pi_gettext "Samsung SSD Firmware Update" ;;
        7) _pi_gettext "Self-Update Service" ;;
        *) _pi_gettext "${NAMES[$task_id]:-Unknown task}" ;;
    esac
    return
}

# --- Hardware/OS Detection ---
IS_PI=false
if [[ "$TEST_MODE" == "true" ]] && [[ -n "$MOCK_IS_PI" ]]; then
    IS_PI="$MOCK_IS_PI"
elif grep -q "Raspberry Pi" /proc/device-tree/model 2> /dev/null; then
    IS_PI=true
# KCOV_EXCL_START
elif grep -q "Raspberry Pi" /proc/cpuinfo 2> /dev/null; then
    IS_PI=true
# KCOV_EXCL_STOP
fi

# Default Schedules
declare -A DEFAULTS
DEFAULTS[1]="0 3 * * 0"
DEFAULTS[2]="0 2 * * 0"
DEFAULTS[3]="0 4 * * 0"
DEFAULTS[4]="20 4 * * 0"
DEFAULTS[5]="0 5 * * 0"
DEFAULTS[6]="30 4 * * 0"
DEFAULTS[7]="0 1 * * 0" # Weekly

# --- Helper Functions ---

read_input() {
    local prompt="$1"
    local var_name="$2"
    local is_secret="$3"

    local user_val=""
    local status=0
    # If piped (curl | bash) AND not in test mode, use /dev/tty for prompt AND input
    # KCOV_EXCL_START
    if [[ ! -t 0 ]] && [[ -c /dev/tty ]] && [[ "${TEST_MODE}" != "true" ]]; then
        printf "%s" "$prompt" > /dev/tty
        if [[ "$is_secret" == "true" ]]; then
            read -r -s user_val < /dev/tty
        else
            read -r user_val < /dev/tty
        fi
        status=$?
        if [[ "$is_secret" == "true" ]]; then
            echo "" > /dev/tty
        fi
    else
        # KCOV_EXCL_STOP
        # Standard interactive or automated/test mode
        printf "%s" "$prompt" >&2
        if [[ "$is_secret" == "true" ]]; then
            read -r -s user_val
        else
            read -r user_val
        fi
        status=$?
        if [[ "$is_secret" == "true" ]]; then
            echo "" >&2
        fi
    fi

    # Clean up the input: strip carriage returns and leading/trailing whitespace without piping secrets to xargs
    user_val="${user_val//$'\r'/}"
    if [[ "$is_secret" == "true" ]]; then
        user_val="${user_val#"${user_val%%[![:space:]]*}"}"
        user_val="${user_val%"${user_val##*[![:space:]]}"}"
    else
        user_val=$(echo "$user_val" | xargs)
    fi
    printf -v "$var_name" "%s" "$user_val"
    return $status
}

print_header() {
    local ver
    ver=$(read_suite_version)
    clear
    _pi_echo "==========================================================="
    _pi_echo "      Raspberry Pi Maintenance Suite Manager"
    echo "                      $ver"
    _pi_echo "==========================================================="
    echo ""
    return
}

is_installed() {
    local cmd="$1"
    command -v "$cmd" &> /dev/null
    return
}

skip_pi_only_task() {
    local script="$1"
    [[ "$IS_PI" == "false" ]] && [[ "$script" == "update_pip.sh" ]]
    return
}

task_uses_user_cron() {
    local script_name="$1"
    [[ "$script_name" == "update_pi_apps.sh" ]]
    return
}

check_dependencies() {
    if ! _ensure_install_helpers; then
        return 1
    fi
    _pi_echo "Checking dependencies..."

    if ! is_installed curl; then
        _pi_echo "Installing curl..."
        if ! pkg_install curl; then
            _pi_echo "Warning: Failed to install curl."
        fi
    fi

    if ! has_mail_sender; then
        _pi_echo "Mail sender not found. Installing mail-transport packages..."
        if pkg_install mail-transport; then
            _pi_echo "Mail transport installed successfully."
        else
            _pi_echo "Warning: Failed to install mail transport. Email notifications will be disabled."
        fi
    elif ! command -v msmtp > /dev/null 2>&1; then
        # Legacy ssmtp-only install: install msmtp (+ mailutils/s-nail) without msmtp-mta so
        # the MTA conflict cannot remove ssmtp before credentials are migrated.
        pkg_install mail-transport > /dev/null 2>&1 || true
    fi
    if declare -F migrate_mail_config_to_msmtp > /dev/null 2>&1; then
        migrate_mail_config_to_msmtp || true
    fi

    # Whiptail powers the default interactive UI; failure is non-fatal (text fallback).
    if ! is_installed whiptail; then
        _pi_echo "whiptail not found. Installing whiptail..."
        if pkg_install whiptail; then
            _pi_echo "whiptail installed successfully."
        else
            _pi_echo "Warning: Failed to install whiptail. Falling back to text UI."
        fi
    fi
    return
}

# --- Whiptail / UI selection helpers ---

_close_wizard_ui_fds() {
    # KCOV_EXCL_START
    if [[ -n "${INSTALL_UI_IN_FD:-}" ]] && [[ "${INSTALL_UI_IN_FD}" != "0" ]]; then
        exec {INSTALL_UI_IN_FD}<&- || true
        INSTALL_UI_IN_FD=
    fi
    if [[ -n "${INSTALL_UI_OUT_FD:-}" ]] && [[ "${INSTALL_UI_OUT_FD}" != "1" ]]; then
        exec {INSTALL_UI_OUT_FD}>&- || true
        INSTALL_UI_OUT_FD=
    fi
    # KCOV_EXCL_STOP
    return
}

_has_open_wizard_ui_fds() {
    [[ -n "${INSTALL_UI_IN_FD:-}" ]] && [[ -n "${INSTALL_UI_OUT_FD:-}" ]]
    return
}

_can_open_wizard_ui_tty() {
    [[ "${INSTALL_FAKE_NO_TTY:-0}" = "1" ]] && return 1
    { [[ -t 0 ]] || [[ -c /dev/tty ]]; } || return 1
    [[ -r /dev/tty ]] && [[ -w /dev/tty ]]
    return
}

_open_wizard_ui_fd() {
    [[ "${INSTALL_FAKE_NO_TTY:-0}" = "1" ]] && return 1
    _has_open_wizard_ui_fds && return 0

    # Test mock path: no real TTY required when whiptail is explicitly enabled.
    if [[ "${TEST_MODE}" = "true" ]] && [[ "${INSTALL_USE_WHIPTAIL}" = "1" ]]; then
        INSTALL_UI_IN_FD=0
        INSTALL_UI_OUT_FD=1
        return 0
    fi

    # KCOV_EXCL_START
    _can_open_wizard_ui_tty || return 1
    exec {INSTALL_UI_IN_FD}< /dev/tty || return 1
    if ! exec {INSTALL_UI_OUT_FD}> /dev/tty; then
        exec {INSTALL_UI_IN_FD}<&- || true
        INSTALL_UI_IN_FD=
        return 1
    fi
    return 0
    # KCOV_EXCL_STOP
}

_is_whiptail_cancel() {
    local rc="$1"
    [[ "$rc" -eq 1 ]] || [[ "$rc" -eq 255 ]]
    return
}

can_use_whiptail() {
    [[ "${INSTALL_FORCE_TEXT_UI}" = "1" ]] && return 1
    [[ "${INSTALL_USE_WHIPTAIL}" = "0" ]] && return 1

    # Stdin-driven automated tests default to text UI unless explicitly enabled.
    if [[ "${TEST_MODE}" = "true" ]] && [[ "${INSTALL_USE_WHIPTAIL}" != "1" ]]; then
        return 1
    fi

    is_installed whiptail || return 1
    _open_wizard_ui_fd || return 1
    return 0
}

select_ui_mode() {
    if can_use_whiptail; then
        INSTALL_UI_MODE="$UI_MODE_WHIPTAIL"
    else
        INSTALL_UI_MODE="text"
        _close_wizard_ui_fds
    fi
    return
}

_wt_fallback_to_text() {
    _pi_echo "Whiptail UI unavailable; switching to text interface." >&2
    INSTALL_UI_MODE="text"
    INSTALL_FORCE_TEXT_UI=1
    _close_wizard_ui_fds
    return
}

_run_whiptail() {
    local out_file="${1:-}"
    shift || true

    if [[ -n "$out_file" ]]; then
        # KCOV_EXCL_START
        if _has_open_wizard_ui_fds && [[ "${INSTALL_UI_IN_FD}" != "0" ]]; then
            whiptail "$@" --output-fd 3 \
                <&"$INSTALL_UI_IN_FD" >&"$INSTALL_UI_OUT_FD" 2>&"$INSTALL_UI_OUT_FD" 3> "$out_file"
        else
            # KCOV_EXCL_STOP
            whiptail "$@" --output-fd 3 3> "$out_file"
        fi
        return $?
    fi

    # KCOV_EXCL_START
    if _has_open_wizard_ui_fds && [[ "${INSTALL_UI_IN_FD}" != "0" ]]; then
        whiptail "$@" <&"$INSTALL_UI_IN_FD" >&"$INSTALL_UI_OUT_FD" 2>&"$INSTALL_UI_OUT_FD"
    else
        # KCOV_EXCL_STOP
        whiptail "$@"
    fi
    return
}

_wt_capture() {
    # Runs a value-returning dialog; prints result on stdout via FD 3 without creating temp files.
    # KCOV_EXCL_START
    if _has_open_wizard_ui_fds && [[ "${INSTALL_UI_IN_FD}" != "0" ]]; then
        whiptail "$@" --output-fd 3 \
            3>&1 <&"$INSTALL_UI_IN_FD" >&"$INSTALL_UI_OUT_FD" 2>&"$INSTALL_UI_OUT_FD"
    else
        # KCOV_EXCL_STOP
        whiptail "$@" --output-fd 3 3>&1
    fi
    return $?
}

wt_msgbox() {
    local title="$1" message="$2" height="${3:-10}" width="${4:-70}"
    _run_whiptail "" --title "$title" --msgbox "$message" "$height" "$width"
    return
}

wt_yesno() {
    local title="$1" message="$2" height="${3:-10}" width="${4:-70}"
    local yes_btn="${5:-}" no_btn="${6:-}"
    if [[ -n "$yes_btn" ]] && [[ -n "$no_btn" ]]; then
        _run_whiptail "" --title "$title" \
            --yes-button "$yes_btn" --no-button "$no_btn" \
            --yesno "$message" "$height" "$width"
    else
        _run_whiptail "" --title "$title" --yesno "$message" "$height" "$width"
    fi
    return
}

wt_inputbox() {
    local title="$1" message="$2" height="${3:-10}" width="${4:-70}" default="${5:-}"
    _wt_capture --title "$title" --inputbox "$message" "$height" "$width" "$default"
    return
}

wt_passwordbox() {
    local title="$1" message="$2" height="${3:-10}" width="${4:-70}"
    _wt_capture --title "$title" --passwordbox "$message" "$height" "$width"
    return
}

wt_menu() {
    local title="$1" message="$2" height="$3" width="$4" menu_height="$5"
    shift 5
    _wt_capture --title "$title" --menu "$message" "$height" "$width" "$menu_height" "$@"
    return
}

cron_to_human() {
    local cron_str=$1

    if [[ -z "$cron_str" || "$cron_str" == "-" ]]; then
        _pi_echo "-"
        return
    fi

    local m
    m=$(echo "$cron_str" | awk '{print $1}')
    local h
    h=$(echo "$cron_str" | awk '{print $2}')
    local dom
    dom=$(echo "$cron_str" | awk '{print $3}')
    local mon
    mon=$(echo "$cron_str" | awk '{print $4}')
    local dow
    dow=$(echo "$cron_str" | awk '{print $5}')

    # Pad time
    if [[ ${#m} -eq 1 ]]; then m="0$m"; fi
    if [[ ${#h} -eq 1 ]]; then h="0$h"; fi

    if [[ "$dom" == "*" && "$mon" == "*" && "$dow" == "*" ]]; then
        _pi_echof "Daily @ %s:%s" "$h" "$m"
    elif [[ "$dom" == "*" && "$mon" == "*" && "$dow" != "*" ]]; then
        case $dow in
            0 | 7) day=$(_pi_gettext "Sun") ;;
            1) day=$(_pi_gettext "Mon") ;;
            2) day=$(_pi_gettext "Tue") ;;
            3) day=$(_pi_gettext "Wed") ;;
            4) day=$(_pi_gettext "Thu") ;;
            5) day=$(_pi_gettext "Fri") ;;
            6) day=$(_pi_gettext "Sat") ;;
            *) day=$(_pi_gettextf "Dow %s" "$dow") ;;
        esac
        _pi_echof "Weekly %s @ %s:%s" "$day" "$h" "$m"
    elif [[ "$dom" != "*" && "$mon" == "*" && "$dow" == "*" ]]; then
        _pi_echof "Monthly %s @ %s:%s" "$dom" "$h" "$m"
    else
        _pi_echo "Custom Schedule"
    fi
    return
}

validate_email_address() {
    local user_email="$1"
    [[ "$user_email" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]
    return
}

# Escape $1 for use as a sed s/// replacement with "/" as delimiter (\, / and & are special).
_sed_replacement_escape() {
    local value="$1"
    printf '%s' "$value" | sed -e 's/[\\/&]/\\&/g'
    return
}

# Print a RECIPIENT_EMAIL rewrite sed expression for $1, refusing anything that is not a plain
# email address: the value lands inside a double-quoted assignment in scripts root cron executes.
_recipient_email_sed_expr() {
    local email="$1"
    validate_email_address "$email" || return 1
    printf 's/RECIPIENT_EMAIL=".*"/RECIPIENT_EMAIL="%s"/' "$(_sed_replacement_escape "$email")"
    return
}

save_email_configuration() {
    local user_email="$1"
    local app_pass="$2"

    if ! validate_email_address "$user_email"; then
        _pi_echo "Error: Invalid email format. Configuration not saved."
        return 1
    fi
    _pi_echo "Saving configuration..."
    if command -v write_mail_config > /dev/null 2>&1; then
        write_mail_config "$user_email" "$app_pass"
    else
        # KCOV_EXCL_START
        # lib/mail_send.sh (and its _mail_tls_ca_bundle helper) is not available here; resolve
        # the readable CA bundle the same way it does (Debian/Arch vs. RHEL/Fedora/Rocky).
        # NOTE: TLS_CA_File below is best-effort only, not a verified fix — Debian/Ubuntu's
        # packaged ssmtp (2.65) does not recognize this directive (or any "AllowSelfSigned"-style
        # toggle) at all and performs no certificate validation on that build regardless of this
        # file's contents. This bootstrap fallback exists only for the rare case lib/mail_send.sh
        # itself couldn't be fetched; msmtp is the only mailer treated as capable of verified TLS.
        local ca_bundle="/etc/ssl/certs/ca-certificates.crt"
        if [[ ! -r "$ca_bundle" ]] && [[ -r /etc/pki/tls/certs/ca-bundle.crt ]]; then
            ca_bundle="/etc/pki/tls/certs/ca-bundle.crt"
        fi
        # Pre-create with restrictive mode before writing secrets (TOCTOU).
        sudo mkdir -p "$(dirname "$SSMTP_CONF")"
        sudo touch "$SSMTP_CONF"
        sudo chmod 600 "$SSMTP_CONF"
        cat << EOF | sudo tee "$SSMTP_CONF" > /dev/null
root=$user_email
mailhub=smtp.gmail.com:587
AuthUser=$user_email
AuthPass=$app_pass
UseSTARTTLS=YES
UseTLS=YES
TLS_CA_File=$ca_bundle
FromLineOverride=YES
hostname=$(hostname)
EOF
        sudo chown root:mail "$SSMTP_CONF" 2> /dev/null || sudo chown root:root "$SSMTP_CONF"
        sudo chmod 640 "$SSMTP_CONF"
        sudo touch "$REVALIASES"
        sudo chmod 600 "$REVALIASES"
        cat << EOF | sudo tee "$REVALIASES" > /dev/null
root:$user_email:smtp.gmail.com:587
$USER:$user_email:smtp.gmail.com:587
EOF
        sudo chmod 640 "$REVALIASES"
        # KCOV_EXCL_STOP
    fi
    sudo usermod -a -G mail "$USER" 2> /dev/null || true

    # Update scripts with new email
    if [[ -d "$INSTALL_DIR" ]]; then
        local sed_expr
        sed_expr=$(_recipient_email_sed_expr "$user_email") || return 1
        for file in "$INSTALL_DIR"/*.sh; do
            [[ -f "$file" ]] || continue
            _install_run sed -i "$sed_expr" "$file"
        done
    fi

    # Configure cron MAILTO so that cron failures are sent to this email
    {
        echo "MAILTO=\"$user_email\""
        sudo crontab -l 2> /dev/null | grep -v "^MAILTO="
    } | sudo crontab -
    {
        echo "MAILTO=\"$user_email\""
        crontab -l 2> /dev/null | grep -v "^MAILTO="
    } | crontab -

    _pi_echo "Email configured successfully."
    return
}

get_current_email_user() {
    local user host
    if _msmtp_user_host user host && [[ -n "$host" ]]; then
        printf '%s\n' "$user"
        return 0
    fi
    if [[ -f "$SSMTP_CONF" ]]; then
        sudo grep "^AuthUser=" "$SSMTP_CONF" | cut -d= -f2
    fi
    return
}

# Resolve msmtp default-account user+host into the caller's namerefs; fail if either is missing.
_msmtp_user_host() {
    local -n _msmtp_uh_user="$1" _msmtp_uh_host="$2"
    local msmtp_content
    declare -F _msmtp_resolve_default_field > /dev/null 2>&1 || return 1
    [[ -f "$MSMTP_CONF" ]] || return 1
    if [[ -r "$MSMTP_CONF" ]]; then
        msmtp_content=$(cat "$MSMTP_CONF" 2> /dev/null) || return 1
    else
        command -v sudo > /dev/null 2>&1 || return 1
        msmtp_content=$(sudo -n cat "$MSMTP_CONF" 2> /dev/null) || return 1
    fi
    _msmtp_uh_user=$(printf '%s' "$msmtp_content" | _msmtp_resolve_default_field user)
    _msmtp_uh_host=$(printf '%s' "$msmtp_content" | _msmtp_resolve_default_field host)
    [[ -n "$_msmtp_uh_user" ]] && [[ -n "$_msmtp_uh_host" ]]
    return
}

apply_task_schedule() {
    local script_name="$1"
    local sched="$2"

    if task_uses_user_cron "$script_name"; then
        (
            crontab -l 2> /dev/null | grep -v "$script_name"
            echo "$sched $INSTALL_DIR/$script_name >/dev/null 2>&1"
        ) | crontab -
    else
        (
            sudo crontab -l 2> /dev/null | grep -v "$script_name"
            echo "$sched $INSTALL_DIR/$script_name >/dev/null 2>&1"
        ) | sudo crontab -
    fi
    return
}

# Rewrite existing suite crontab lines so cron MAILTO does not dump stdout/stderr.
quiet_suite_cron_jobs() {
    local i script_name line sched first
    for i in {1..7}; do
        script_name="${SCRIPTS[$i]}"
        if task_uses_user_cron "$script_name"; then
            line=$(crontab -l 2> /dev/null | grep -F "$script_name" | head -n 1) || true
        else
            line=$(sudo crontab -l 2> /dev/null | grep -F "$script_name" | head -n 1) || true
        fi
        [[ -n "$line" ]] || continue
        first=$(echo "$line" | awk '{print $1}')
        if [[ "$first" == @* ]]; then
            sched="$first"
        else
            sched=$(echo "$line" | awk '{print $1, $2, $3, $4, $5}')
        fi
        [[ -n "$sched" ]] || continue
        apply_task_schedule "$script_name" "$sched"
    done
    return
}

remove_task_schedule() {
    local script_name="$1"

    if task_uses_user_cron "$script_name"; then
        crontab -l 2> /dev/null | grep -v "$script_name" | crontab -
    else
        sudo crontab -l 2> /dev/null | grep -v "$script_name" | sudo crontab -
    fi
    return
}

# --- Email (text + whiptail) ---

configure_email_text() {
    print_header
    _pi_echo "--- Email Configuration ---"

    local current_user=""
    current_user=$(get_current_email_user)
    if [[ -n "$current_user" ]]; then
        echo "Current Configured Email: $current_user"
        read_input "Do you want to reconfigure email? [y/N]: " confirm
        confirm=$(echo "$confirm" | tr "$TR_UPPER" "$TR_LOWER")
        [[ ! "$confirm" == "y" ]] && return
    fi

    echo ""
    local user_email=""
    read_input "Enter Gmail address: " user_email
    if ! validate_email_address "$user_email"; then
        _pi_echo "Invalid email. returning to menu."
        read_input "Press Enter..." _
        return
    fi

    _pi_echo "Enter App Password (16-char, input hidden):"
    local app_pass=""
    read_input "" app_pass "true"
    # Remove all spaces and CRs without spawning subprocesses (Google displays them as 'aaaa bbbb cccc dddd')
    app_pass="${app_pass//$'\r'/}"
    app_pass="${app_pass//[[:space:]]/}"
    echo "" # Newline after secret input

    if [[ -z "$app_pass" ]]; then
        _pi_echo "Password empty. Returning."
        return
    fi

    save_email_configuration "$user_email" "$app_pass"
    sleep 1
    return
}

configure_email_whiptail() {
    local current_user="" confirm_rc=0 user_email="" app_pass=""

    current_user=$(get_current_email_user)
    if [[ -n "$current_user" ]]; then
        wt_yesno "$(_pi_gettext "$MSG_EMAIL_CONFIG")" \
            "Current email: ${current_user:-unknown}\n\nReconfigure email settings?" 10 70
        confirm_rc=$?
        if [[ "$confirm_rc" -eq 255 ]]; then
            return 1
        fi
        if [[ "$confirm_rc" -eq 1 ]]; then
            return 0
        fi
        if [[ "$confirm_rc" -ne 0 ]]; then
            return 2
        fi
    fi

    user_email=$(wt_inputbox "$(_pi_gettext "$MSG_EMAIL_CONFIG")" "$(_pi_gettext "Enter Gmail address:")" 10 70) || {
        local rc=$?
        _is_whiptail_cancel "$rc" && return 1
        return 2
    }
    user_email=$(echo "$user_email" | tr -d '\r' | xargs)
    if ! validate_email_address "$user_email"; then
        wt_msgbox "$(_pi_gettext "$MSG_EMAIL_CONFIG")" "$(_pi_gettext "Invalid email address.")" 8 50 || true
        return 0
    fi

    app_pass=$(wt_passwordbox "$(_pi_gettext "$MSG_EMAIL_CONFIG")" "$(_pi_gettext "Enter App Password (16-char):")" 10 70) || {
        local rc=$?
        _is_whiptail_cancel "$rc" && return 1
        return 2
    }
    app_pass="${app_pass//$'\r'/}"
    app_pass="${app_pass//[[:space:]]/}"
    if [[ -z "$app_pass" ]]; then
        wt_msgbox "$(_pi_gettext "$MSG_EMAIL_CONFIG")" "$(_pi_gettext "Password empty. Returning.")" 8 50 || true
        return 0
    fi

    save_email_configuration "$user_email" "$app_pass"
    wt_msgbox "$(_pi_gettext "$MSG_EMAIL_CONFIG")" "$(_pi_gettext "Email configured successfully.")" 8 50 || true
    return 0
}

configure_email_interactive() {
    if [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]] || { [[ -z "${INSTALL_UI_MODE}" ]] && can_use_whiptail; }; then
        INSTALL_UI_MODE="$UI_MODE_WHIPTAIL"
        configure_email_whiptail
        local rc=$?
        if [[ "$rc" -eq 0 ]] || [[ "$rc" -eq 1 ]]; then
            return "$rc"
        fi
        _wt_fallback_to_text
    fi
    configure_email_text
    return
}

# Print User/Server lines from whichever mailer config is active (msmtp preferred, ssmtp fallback).
_email_config_summary() {
    local user hub
    if _msmtp_user_host user hub; then
        printf 'User:     %s\nServer:   %s\n' "$user" "$hub"
        return 0
    fi
    if [[ -f "$SSMTP_CONF" ]]; then
        user=$(sudo grep "^AuthUser=" "$SSMTP_CONF" | cut -d= -f2)
        hub=$(sudo grep "^mailhub=" "$SSMTP_CONF" | cut -d= -f2)
        [[ -n "$user" ]] && [[ -n "$hub" ]] && {
            printf 'User:     %s\nServer:   %s\n' "$user" "$hub"
            return 0
        }
    fi
    return 1
}

show_email_config_text() {
    print_header
    _pi_echo "--- Current Email Settings ---"
    local summary
    if summary=$(_email_config_summary) && [[ -n "$summary" ]]; then
        printf '%s\n' "$summary"
        _pi_echo "Password: [HIDDEN/MASKED]"
    else
        _pi_echo "No mail configuration found."
    fi
    echo ""
    read_input "$MSG_PRESS_ENTER" _
    return
}

show_email_config_whiptail() {
    local message summary
    if summary=$(_email_config_summary) && [[ -n "$summary" ]]; then
        # $() strips the trailing newline _email_config_summary prints after the summary, so
        # add the \n back explicitly before appending the password line.
        message="${summary//$'\n'/\\n}\\nPassword: [HIDDEN/MASKED]"
    else
        message="No mail configuration found."
    fi
    wt_msgbox "$(_pi_gettext "Current Email Settings")" "$message" 12 60
    local rc=$?
    _is_whiptail_cancel "$rc" && return 1
    [[ "$rc" -eq 0 ]] && return 0
    return 2
}

show_email_config() {
    if [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]] || { [[ -z "${INSTALL_UI_MODE}" ]] && can_use_whiptail; }; then
        INSTALL_UI_MODE="$UI_MODE_WHIPTAIL"
        show_email_config_whiptail
        local rc=$?
        if [[ "$rc" -eq 0 ]] || [[ "$rc" -eq 1 ]]; then
            return "$rc"
        fi
        _wt_fallback_to_text
    fi
    show_email_config_text
    return
}

# --- Install tree (root-owned) helpers ---
_install_run() {
    if _install_dir_needs_root; then
        sudo "$@"
    else
        "$@"
    fi
    return
}

# Owner flags for install(1), filled into the caller's array: pin root:root whenever we write
# with root privileges.
_install_owner_flags() {
    local -n _iof_out="$1"
    _iof_out=()
    if [[ "$(id -u)" -eq 0 ]] || _install_dir_needs_root; then
        _iof_out=(-o root -g root)
    fi
    return
}

_install_mkdir() {
    local flags
    _install_owner_flags flags
    _install_run install -d "${flags[@]}" -m 0755 "$@"
    return
}

# Staging path next to $dest: inside the (root-owned) tree, so only the tree owner can touch it.
_install_staged_path() {
    printf '%s.rpi-new.%s' "$1" "$$"
    return
}

# Rename a staged file over $dest (same dir, so a running cron script keeps its old inode), or
# drop it when staging failed ($3 = staging rc).
_install_publish() {
    local staged="$1"
    local dest="$2"
    local stage_rc="$3"
    if [[ "$stage_rc" -eq 0 ]] && _install_run mv -f "$staged" "$dest"; then
        return 0
    fi
    _install_run rm -f "$staged"
    return 1
}

# Install $src as $dest (tree owner, $mode). $src must be trusted input: the local checkout or
# /dev/stdin. Never hand a user-writable temp (e.g. a mktemp under /tmp) to a privileged
# install/cp: same-UID malware can swap its bytes between write and copy, and root cron then
# executes them. The privileged install(1) must be the first process to write the bytes to disk.
_install_atomic_mv() {
    local src="$1"
    local dest="$2"
    local mode="${3:-0755}"
    local staged flags rc=0
    staged=$(_install_staged_path "$dest")
    _install_owner_flags flags
    _install_run install "${flags[@]}" -m "$mode" "$src" "$staged" || rc=$?
    _install_publish "$staged" "$dest" "$rc"
    return
}

# Optional $4 = RECIPIENT_EMAIL to inject before the file goes live. curl streams through sed
# straight into the privileged install(1), so the bytes never sit in a user-writable file; the
# staged copy only goes live when the whole pipeline (including curl) succeeded.
_install_atomic_curl() {
    local url="$1"
    local dest="$2"
    local mode="${3:-0755}"
    local email="${4:-}"
    local staged flags sed_expr rc=0
    local filter=(cat)
    if [[ -n "$email" ]]; then
        sed_expr=$(_recipient_email_sed_expr "$email") || return 1
        filter=(sed "$sed_expr")
    fi
    staged=$(_install_staged_path "$dest")
    _install_owner_flags flags
    (
        set -o pipefail
        curl "${CURL_HTTPS[@]}" -fsSL "$url" | "${filter[@]}" | _install_run install "${flags[@]}" -m "$mode" /dev/stdin "$staged"
    ) || rc=$?
    _install_publish "$staged" "$dest" "$rc"
    return
}

download_scripts() {
    _pi_echo "Downloading/Updating scripts..."
    _pi_echo "Better Stack errors and aggregate analytics are enabled by default."
    _pi_echo "To opt out, set ENABLED=false in /etc/pi-maintenance/telemetry.conf (root-owned, readable by task users)."
    local failed=0
    if ! _install_mkdir "$INSTALL_DIR" "$INSTALL_DIR/lib"; then
        _pi_echof "Error: cannot create %s (root privileges required)." "$INSTALL_DIR"
        return 1
    fi

    # Get email for injection
    local email_to_inject="your_email@gmail.com"
    local msmtp_user="" msmtp_host=""
    if _msmtp_user_host msmtp_user msmtp_host && [[ -n "$msmtp_host" ]]; then
        email_to_inject="$msmtp_user"
    elif [[ -f "$SSMTP_CONF" ]]; then
        local ssmtp_user
        ssmtp_user=$(sudo grep "^AuthUser=" "$SSMTP_CONF" 2> /dev/null | cut -d= -f2)
        [[ -n "$ssmtp_user" ]] && email_to_inject="$ssmtp_user"
    fi
    # The mail config is not trusted input: anything but a plain address keeps the placeholder.
    if ! validate_email_address "$email_to_inject"; then
        _pi_echo "Warning: configured mail user is not a valid email address; keeping placeholder recipient."
        email_to_inject="your_email@gmail.com"
    fi

    # Shared libraries used by maintenance scripts (apt/dnf/pacman + mail + UI helpers)
    local lib_file lib_src
    for lib_file in os_pkg.sh mail_send.sh ui_msg.sh telemetry.sh; do
        lib_src=""
        if [[ -n "$_INSTALL_ROOT" ]] && [[ -f "$_INSTALL_ROOT/lib/$lib_file" ]]; then
            lib_src=$(_install_src_trusted "$_INSTALL_ROOT/lib/$lib_file") || lib_src=""
        fi
        if [[ -n "$lib_src" ]]; then
            if ! _install_atomic_mv "$lib_src" "$INSTALL_DIR/lib/$lib_file" 0644; then
                _pi_echof "Error downloading lib/%s" "$lib_file"
                failed=1
                continue
            fi
        else
            if ! _install_atomic_curl "$RAW_URL/lib/$lib_file" "$INSTALL_DIR/lib/$lib_file" 0644; then
                _pi_echof "Error downloading lib/%s" "$lib_file"
                failed=1
                continue
            fi
        fi
    done

    # Never publish scripts requiring a helper that failed to install.
    [[ "$failed" -eq 0 ]] || return 1

    for i in {1..7}; do
        local script="${SCRIPTS[$i]}"

        # Skip Pi-only script on non-Pi hardware
        if skip_pi_only_task "$script"; then
            continue
        fi

        if ! _install_atomic_curl "$RAW_URL/scripts/$script" "$INSTALL_DIR/$script" 0755 "$email_to_inject"; then
            _pi_echof "Error downloading %s" "$script"
            failed=1
            continue
        fi
    done
    if [[ "$failed" -ne 0 ]]; then
        _pi_echo "Scripts updated with errors (see above)."
    else
        _pi_echo "Scripts updated."
    fi
    if [[ "$failed" -eq 0 ]]; then
        write_installed_version || failed=1
    fi
    sleep 1
    return "$failed"
}

# --- Legacy (user-writable) install migration ---
# Print every directory a suite crontab line still points at (root + current user crontab),
# plus $LEGACY_INSTALL_DIR when present, excluding $INSTALL_DIR itself.
_legacy_install_dirs() {
    local i script_name
    {
        [[ -d "$LEGACY_INSTALL_DIR" ]] && printf '%s\n' "$LEGACY_INSTALL_DIR"
        for i in {1..7}; do
            script_name="${SCRIPTS[$i]}"
            {
                sudo -n crontab -l 2> /dev/null
                crontab -l 2> /dev/null
            } | grep -F "/$script_name" | sed "s|^.* \(/[^ ]*\)/$script_name.*|\1|"
        done
    } | grep -vxF -- "$INSTALL_DIR" | sort -u
    return
}

# True when $1 is a name the installer itself creates (script, .version, staging leftover).
_is_suite_entry_name() {
    local name="$1" i
    case "$name" in
        .version | .rpi-install.* | *.rpi-new.*) return 0 ;;
        *) ;;
    esac
    for i in {1..7}; do
        [[ "$name" == "${SCRIPTS[$i]}" ]] && return 0
    done
    return 1
}

# True when $1 is a lib/ directory holding only the shared helper libraries.
_is_suite_lib_dir() {
    local dir="$1" entry
    [[ -d "$dir" ]] || return 1
    for entry in "$dir"/* "$dir"/.[!.]*; do
        [[ -e "$entry" ]] || continue
        case "${entry##*/}" in
            os_pkg.sh | mail_send.sh | ui_msg.sh | telemetry.sh | .rpi-install.* | *.rpi-new.*) ;;
            *) return 1 ;;
        esac
    done
    return 0
}

# A legacy directory is deleted only when it holds nothing but suite files. A crontab line such as
# the README's manual "/home/pi/update_pi_os.sh" resolves to a home directory — never remove that.
_legacy_dir_is_suite_only() {
    local dir="$1" entry
    [[ -f "$dir/.version" ]] || return 1
    for entry in "$dir"/* "$dir"/.[!.]*; do
        [[ -e "$entry" ]] || continue
        if [[ "${entry##*/}" = "lib" ]]; then
            _is_suite_lib_dir "$entry" || return 1
        else
            _is_suite_entry_name "${entry##*/}" || return 1
        fi
    done
    return 0
}

# Rewrite one crontab in place: "$@" is the crontab command (e.g. sudo crontab, crontab -u pi).
_cron_replace_dir() {
    local legacy="$1" current
    shift
    current=$("$@" -l 2> /dev/null) || current=""
    [[ "$current" == *"$legacy/"* ]] || return 0
    printf '%s\n' "${current//"$legacy/"/"$INSTALL_DIR/"}" | "$@" -
    return
}

# True when the root crontab or the (given) user crontab still references $1.
_crontabs_reference_dir() {
    local legacy="$1"
    shift
    {
        sudo crontab -l 2> /dev/null
        "$@" -l 2> /dev/null
    } | grep -qF "$legacy/"
    return
}

# Repoint root crontab and the legacy owner's user crontab (Pi-Apps job) from $legacy to
# $INSTALL_DIR. Fails when a write failed or either crontab still references the legacy path.
_repoint_crontab_dir() {
    local legacy="$1" owner
    local -a user_cron=(crontab)
    owner=$(stat -c %U "$legacy" 2> /dev/null || true)
    if [[ "$(id -u)" -eq 0 ]] && [[ -n "$owner" ]] && [[ "$owner" != "root" ]]; then
        # KCOV_EXCL_START
        user_cron=(crontab -u "$owner")
        # KCOV_EXCL_STOP
    fi
    _cron_replace_dir "$legacy" sudo crontab || return 1
    _cron_replace_dir "$legacy" "${user_cron[@]}" || return 1
    ! _crontabs_reference_dir "$legacy" "${user_cron[@]}"
    return
}

# Retire legacy directories (newline-separated in $1): repoint crontabs, then delete the copies
# root cron no longer runs. Only directories that look like a suite install are removed.
_retire_legacy_install_dirs() {
    local legacy_dirs="$1" legacy
    while IFS= read -r legacy; do
        if [[ -z "$legacy" ]] || [[ "$legacy" = "$INSTALL_DIR" ]]; then
            continue
        fi
        if ! _repoint_crontab_dir "$legacy"; then
            _pi_echof "Warning: crontab entries still reference %s; leaving it in place." "$legacy"
            continue
        fi
        if ! _legacy_dir_is_suite_only "$legacy"; then
            _pi_echof "Left %s in place (not a suite-only directory); cron now runs %s." "$legacy" "$INSTALL_DIR"
            continue
        fi
        # Deleting needs write access on the parent, not just on the tree itself.
        if [[ -w "$legacy" ]] && [[ -w "$(dirname "$legacy")" ]]; then
            rm -rf "$legacy"
        else
            sudo rm -rf "$legacy"
        fi
        if [[ -d "$legacy" ]]; then
            _pi_echof "Warning: could not remove legacy install directory %s; cron now runs %s." "$legacy" "$INSTALL_DIR"
        else
            _pi_echof "Removed legacy install directory %s (scripts now live in %s)." "$legacy" "$INSTALL_DIR"
        fi
    done <<< "$legacy_dirs"
    return
}

# Interactive path: an install found only under a legacy directory is re-downloaded into the
# root-owned $INSTALL_DIR and its crontab entries repointed before the menu opens.
migrate_legacy_install() {
    local legacy
    legacy=$(_legacy_install_dirs)
    [[ -n "$legacy" ]] || return 0
    _pi_echof "Migrating scripts to root-owned %s ..." "$INSTALL_DIR"
    if ! download_scripts; then
        _pi_echof "Migration aborted: %s was not fully populated; crontabs and legacy files left untouched." "$INSTALL_DIR"
        return 1
    fi
    quiet_suite_cron_jobs
    _retire_legacy_install_dirs "$legacy"
    return
}

# Suite version SSOT: root VERSION (next to install.sh), else installed .version, else RAW_URL/VERSION.
read_suite_version() {
    local version=""

    if [[ -n "${SUITE_VERSION:-}" ]]; then
        printf '%s' "$SUITE_VERSION"
        return 0
    fi

    if [[ -n "$_INSTALL_ROOT" ]] && [[ -f "$_INSTALL_ROOT/VERSION" ]]; then
        version=$(tr -d "$TR_SPACE" < "$_INSTALL_ROOT/VERSION")
    elif [[ -f "${INSTALL_DIR:-}/.version" ]]; then
        version=$(tr -d "$TR_SPACE" < "$INSTALL_DIR/.version")
    else
        version=$(curl "${CURL_HTTPS[@]}" -fsSL --max-time 10 "$RAW_URL/VERSION" 2> /dev/null | tr -d "$TR_SPACE" || true)
    fi

    SUITE_VERSION="${version:-unknown}"
    printf '%s' "$SUITE_VERSION"
    return
}

# Copy suite version into $INSTALL_DIR/.version from VERSION SSOT (local file or RAW_URL).
# Do not reuse an existing .version here — that would block RAW_URL refresh / one-liner installs.
write_installed_version() {
    local version=""
    _pi_echo "Updating version tracking..."
    SUITE_VERSION=""

    if [[ -n "$_INSTALL_ROOT" ]] && [[ -f "$_INSTALL_ROOT/VERSION" ]]; then
        version=$(tr -d "$TR_SPACE" < "$_INSTALL_ROOT/VERSION")
    else
        version=$(curl "${CURL_HTTPS[@]}" -fsSL --max-time 10 "$RAW_URL/VERSION" 2> /dev/null | tr -d "$TR_SPACE" || true)
    fi

    if [[ -n "$version" ]]; then
        if ! printf '%s\n' "$version" | _install_atomic_mv /dev/stdin "$INSTALL_DIR/.version" 0644; then
            _pi_echof "Error: could not write %s" "$INSTALL_DIR/.version"
            return 1
        fi
        SUITE_VERSION="$version"
        _pi_echof "Version set to: %s" "$version"
    else
        _pi_echof "Warning: could not read VERSION (local or %s)." "$RAW_URL/VERSION"
    fi
    return
}

get_task_status() {
    local script_name=$1
    local is_root=$2
    local line=""

    if [[ "$is_root" == "true" ]]; then
        line=$(sudo crontab -l 2> /dev/null | grep "$script_name")
    else
        line=$(crontab -l 2> /dev/null | grep "$script_name")
    fi

    if [[ -z "$line" ]]; then
        _pi_echo "DISABLED|-"
    else
        # Extract schedule part (everything before the absolute command path; the line may
        # still point at a legacy directory until migration rewrites it)
        local sched
        sched=${line%% /*}
        echo "ENABLED|$sched"
    fi
    return
}

toggle_task() {
    local id=$1
    local script_name="${SCRIPTS[$id]}"
    local default_sched="${DEFAULTS[$id]}"
    local is_root="true"

    # Pi-Apps is the only user-crontab script
    if task_uses_user_cron "$script_name"; then
        is_root="false"
    fi

    local status_info
    status_info=$(get_task_status "$script_name" "$is_root")
    local state
    state=$(echo "$status_info" | cut -d'|' -f1)
    local current_sched
    current_sched=$(echo "$status_info" | cut -d'|' -f2)

    echo ""
    _pi_echof "Task: %s" "$(_pi_task_name "$id")"
    echo "Current Status: $state"
    if [[ "$state" == "$STATE_ENABLED" ]]; then
        echo "Current Schedule: $current_sched"
    fi
    echo ""

    if [[ "$state" == "$STATE_ENABLED" ]]; then
        read_input "Do you want to DISABLE this task? [y/N] (Enter 'e' to edit time): " choice
        choice=$(echo "$choice" | tr "$TR_UPPER" "$TR_LOWER")
        if [[ "$choice" == "y" ]]; then
            remove_task_schedule "$script_name"
            _pi_echo "Task disabled."
        elif [[ "$choice" == "e" ]]; then
            read_input "Enter new cron schedule (Default: $default_sched): " new_time
            new_time=${new_time:-$default_sched}
            apply_task_schedule "$script_name" "$new_time"
            _pi_echo "Schedule updated."
        fi
    else
        read_input "Do you want to ENABLE this task? [y/N]: " choice
        choice=$(echo "$choice" | tr "$TR_UPPER" "$TR_LOWER")
        if [[ "$choice" == "y" ]]; then
            read_input "Enter cron schedule (Default: $default_sched): " new_time
            new_time=${new_time:-$default_sched}
            apply_task_schedule "$script_name" "$new_time"
            _pi_echo "Task enabled."
        fi
    fi
    sleep 1
    return
}

toggle_task_whiptail() {
    local id=$1
    local script_name="${SCRIPTS[$id]}"
    local default_sched="${DEFAULTS[$id]}"
    local is_root="true"
    local choice new_time status_info state current_sched action_rc=0

    if task_uses_user_cron "$script_name"; then
        is_root="false"
    fi

    status_info=$(get_task_status "$script_name" "$is_root")
    state=$(echo "$status_info" | cut -d'|' -f1)
    current_sched=$(echo "$status_info" | cut -d'|' -f2)

    if [[ "$state" == "$STATE_ENABLED" ]]; then
        choice=$(wt_menu "$(_pi_gettextf "Task: %s" "$(_pi_task_name "$id")")" \
            "Status: ENABLED\nSchedule: $current_sched" 14 70 3 \
            "disable" "Disable this task" \
            "edit" "Edit cron schedule" \
            "back" "Return without changes") || {
            action_rc=$?
            _is_whiptail_cancel "$action_rc" && return 1
            return 2
        }
        case "$choice" in
            disable)
                remove_task_schedule "$script_name"
                _pi_echo "Task disabled."
                ;;
            edit)
                new_time=$(wt_inputbox "$(_pi_gettext "Edit Schedule")" "$(_pi_gettext "Enter cron schedule:")" 10 70 "$current_sched") || {
                    action_rc=$?
                    _is_whiptail_cancel "$action_rc" && return 1
                    return 2
                }
                new_time=${new_time:-$default_sched}
                apply_task_schedule "$script_name" "$new_time"
                _pi_echo "Schedule updated."
                ;;
            *) ;;
        esac
    else
        wt_yesno "$(_pi_gettextf "Task: %s" "$(_pi_task_name "$id")")" "Enable this task?\nDefault: $default_sched" 10 70 || {
            action_rc=$?
            if [[ "$action_rc" -eq 255 ]]; then
                return 1
            fi
            if [[ "$action_rc" -eq 1 ]]; then
                return 0
            fi
            return 2
        }
        new_time=$(wt_inputbox "$(_pi_gettext "Enable Task")" "$(_pi_gettext "Enter cron schedule:")" 10 70 "$default_sched") || {
            action_rc=$?
            _is_whiptail_cancel "$action_rc" && return 1
            return 2
        }
        new_time=${new_time:-$default_sched}
        apply_task_schedule "$script_name" "$new_time"
        _pi_echo "Task enabled."
    fi
    return 0
}

_confirm_reboot_tasks_text() {
    local confirm_reboot_run=""
    _pi_echo "Warning: One or more enabled tasks may reboot the system and terminate this session."
    read_input "Proceed with running enabled tasks now? [y/N]: " confirm_reboot_run
    confirm_reboot_run=$(echo "$confirm_reboot_run" | tr "$TR_UPPER" "$TR_LOWER")
    [[ "$confirm_reboot_run" = "y" ]]
    return
}

_confirm_reboot_tasks_whiptail() {
    local message rc
    message="Warning: One or more enabled tasks may reboot the system and terminate this session.\n\nProceed?"
    wt_yesno "$(_pi_gettext "$MSG_RUN_ENABLED_TASKS")" "$message" 12 70
    rc=$?
    [[ "$rc" -eq 0 ]] && return 0
    [[ "$rc" -eq 1 ]] || [[ "$rc" -eq 255 ]] && return 1
    return 2
}

_execute_enabled_tasks() {
    local ran_any=false
    local failed_any=false

    for i in {1..7}; do
        local script_name="${SCRIPTS[$i]}"
        local task_name="${NAMES[$i]}"
        local is_root="true"
        local status_info=""
        local state=""

        if skip_pi_only_task "$script_name"; then
            continue
        fi

        if task_uses_user_cron "$script_name"; then
            is_root="false"
        fi

        status_info=$(get_task_status "$script_name" "$is_root")
        state=$(echo "$status_info" | cut -d'|' -f1)

        if [[ "$state" != "$STATE_ENABLED" ]]; then
            continue
        fi

        ran_any=true
        echo ""
        echo "Running: $task_name ($script_name)"

        if [[ ! -f "$INSTALL_DIR/$script_name" ]]; then
            echo "  Skipped: Script not found: $INSTALL_DIR/$script_name"
            failed_any=true
            continue
        fi

        if [[ "$script_name" == "update_pi_apps.sh" ]] && [[ "$(id -u)" -eq 0 ]] && [[ -n "$SUDO_USER" ]]; then
            # KCOV_EXCL_START
            if sudo -u "$SUDO_USER" bash "$INSTALL_DIR/$script_name"; then
                _pi_echo "  Success"
            else
                _pi_echo "  Failed"
                failed_any=true
            fi
            # KCOV_EXCL_STOP
        else
            if bash "$INSTALL_DIR/$script_name"; then
                _pi_echo "  Success"
            else
                _pi_echo "  Failed"
                failed_any=true
            fi
        fi
    done

    echo ""
    if [[ "$ran_any" != "true" ]]; then
        _pi_echo "No enabled tasks found."
    elif [[ "$failed_any" == "true" ]]; then
        _pi_echo "Completed with failures."
    else
        _pi_echo "All enabled tasks completed successfully."
    fi
    return
}

_has_enabled_reboot_task() {
    local reboot_script reboot_status_info reboot_state
    for reboot_script in "update_pi_os.sh" "update_pi_firmware.sh" "update_samsung_ssd.sh"; do
        reboot_status_info=$(get_task_status "$reboot_script" "true")
        reboot_state=$(echo "$reboot_status_info" | cut -d'|' -f1)
        if [[ "$reboot_state" == "$STATE_ENABLED" ]]; then
            return 0
        fi
    done
    return 1
}

run_enabled_tasks_now() {
    local use_wt=false confirm_rc=0

    if [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]] || { [[ -z "${INSTALL_UI_MODE}" ]] && can_use_whiptail; }; then
        use_wt=true
        INSTALL_UI_MODE="$UI_MODE_WHIPTAIL"
    fi

    if [[ "$use_wt" != "true" ]]; then
        print_header
    fi
    _pi_echo "--- Run Enabled Tasks Now ---"

    if _has_enabled_reboot_task; then
        if [[ "$use_wt" = "true" ]]; then
            _confirm_reboot_tasks_whiptail
            confirm_rc=$?
            if [[ "$confirm_rc" -eq 2 ]]; then
                _wt_fallback_to_text
                use_wt=false
                if ! _confirm_reboot_tasks_text; then
                    _pi_echo "$MSG_TASKS_CANCELLED"
                    read_input "$MSG_PRESS_ENTER" _
                    return
                fi
            elif [[ "$confirm_rc" -ne 0 ]]; then
                _pi_echo "$MSG_TASKS_CANCELLED"
                wt_msgbox "$(_pi_gettext "$MSG_RUN_ENABLED_TASKS")" "$(_pi_gettext "$MSG_TASKS_CANCELLED")" 8 60 || true
                return
            fi
        else
            if ! _confirm_reboot_tasks_text; then
                _pi_echo "$MSG_TASKS_CANCELLED"
                read_input "$MSG_PRESS_ENTER" _
                return
            fi
        fi
    fi

    _execute_enabled_tasks

    if [[ "$use_wt" = "true" ]] && [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]]; then
        wt_msgbox "$(_pi_gettext "$MSG_RUN_ENABLED_TASKS")" \
            "$(_pi_gettext "Finished running enabled tasks.\nSee terminal output for details.")" 10 60 || true
    else
        read_input "$MSG_PRESS_ENTER" _
    fi
    return
}

manage_tasks_ui_text() {
    while true; do
        print_header
        _pi_echo "   Task Status Manager"
        _pi_echo "   -------------------"
        # Expanded columns for Readability
        printf "   %-3s %-30s %-10s %-20s %-15s\n" "ID" "Task Name" "Status" "Human Time" "Cron Raw"
        _pi_echo "   ----------------------------------------------------------------------------------"

        for i in {1..7}; do
            local script="${SCRIPTS[$i]}"
            local name="${NAMES[$i]}"

            # Skip Pi-only script on non-Pi hardware
            if skip_pi_only_task "$script"; then
                continue
            fi

            local is_root="true"
            task_uses_user_cron "$script" && is_root="false"

            local info
            info=$(get_task_status "$script" "$is_root")
            local state
            state=$(echo "$info" | cut -d'|' -f1)
            local sched
            sched=$(echo "$info" | cut -d'|' -f2)

            local human_time
            human_time=$(cron_to_human "$sched")

            printf "   %-3s %-30s %-10s %-20s %-15s\n" "$i" "$name" "$state" "$human_time" "$sched"
        done
        echo ""
        _pi_echo "   Enter ID to toggle/edit, or '0' to return to Main Menu."
        local sel=""
        if ! read_input "   Selection: " sel; then
            _pi_echo "EOF detected"
            return
        fi

        if [[ "$sel" == "0" ]]; then return; fi
        if [[ "$sel" =~ ^[1-7]$ ]]; then
            toggle_task "$sel"
        fi
    done
    return
}

_build_task_menu_items() {
    # Prints whiptail menu pairs: TAG DESC (stdout)
    local i script name is_root info state sched human_time
    for i in {1..7}; do
        script="${SCRIPTS[$i]}"
        name="${NAMES[$i]}"
        if skip_pi_only_task "$script"; then
            continue
        fi
        is_root="true"
        task_uses_user_cron "$script" && is_root="false"
        info=$(get_task_status "$script" "$is_root")
        state=$(echo "$info" | cut -d'|' -f1)
        sched=$(echo "$info" | cut -d'|' -f2)
        human_time=$(cron_to_human "$sched")
        printf '%s\n%s\n' "$i" "$name [$state] $human_time"
    done
    return
}

manage_tasks_ui_whiptail() {
    local sel items_args=() tag desc rc=0

    while true; do
        items_args=()
        while IFS= read -r tag && IFS= read -r desc; do
            items_args+=("$tag" "$desc")
        done < <(_build_task_menu_items)
        items_args+=("0" "$(_pi_gettext "Return to Main Menu")")

        sel=$(wt_menu "$(_pi_gettext "Task Status Manager")" \
            "Select a task to toggle/edit.\nSpace is unused; Enter selects. Esc cancels." \
            20 78 10 "${items_args[@]}") || {
            rc=$?
            _is_whiptail_cancel "$rc" && return 1
            return 2
        }

        # Empty selection (e.g. exhausted automated input) returns to caller.
        if [[ -z "$sel" || "$sel" == "0" ]]; then
            return 0
        fi
        if [[ "$sel" =~ ^[1-7]$ ]]; then
            toggle_task_whiptail "$sel" || {
                rc=$?
                [[ "$rc" -eq 1 ]] && continue
                return 2
            }
        fi
    done
    return
}

manage_tasks_ui() {
    if [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]] || { [[ -z "${INSTALL_UI_MODE}" ]] && can_use_whiptail; }; then
        INSTALL_UI_MODE="$UI_MODE_WHIPTAIL"
        manage_tasks_ui_whiptail
        local rc=$?
        if [[ "$rc" -eq 0 ]] || [[ "$rc" -eq 1 ]]; then
            return "$rc"
        fi
        _wt_fallback_to_text
    fi
    manage_tasks_ui_text
    return
}

_enable_selected_fresh_tasks_text() {
    echo ""
    _pi_echo "Setting up default schedules..."
    _pi_echo "Select which tasks to enable. Press Enter to accept default [Y]."

    for i in {1..7}; do
        local script="${SCRIPTS[$i]}"
        local name="${NAMES[$i]}"

        if skip_pi_only_task "$script"; then
            echo "Skipping $name (Raspberry Pi hardware not detected)"
            continue
        fi

        local sched="${DEFAULTS[$i]}"
        local human
        human=$(cron_to_human "$sched")

        read_input "$i. Enable $name ($human)? [Y/n]: " choice
        choice=$(echo "$choice" | tr "$TR_UPPER" "$TR_LOWER")
        choice=${choice:-y}

        if [[ "$choice" == "y" ]]; then
            apply_task_schedule "$script" "$sched"
            echo "Enabled $name"
        else
            echo "Skipped $name"
        fi
        echo "" # Newline separator after status
    done
    return
}

_fresh_task_checklist_items() {
    local i script name human
    for i in {1..7}; do
        script="${SCRIPTS[$i]}"
        name="${NAMES[$i]}"
        if skip_pi_only_task "$script"; then
            continue
        fi
        human=$(cron_to_human "${DEFAULTS[$i]}")
        printf '%s\n%s\n%s\n' "$i" "$name ($human)" "ON"
    done
    return
}

_enable_selected_fresh_tasks_whiptail() {
    local choice_tmp selected id script sched rc=0
    local items_args=() tag desc state
    local message

    message=$'
'"$(_pi_gettext "[4/4] Select maintenance tasks to enable.")"$'
'
    message+=$'
'"$(_pi_gettext "All tasks are ON by default. Space toggles. Enter confirms.")"$'
'
    message+=$'
'"$(_pi_gettext "Esc / Cancel aborts the installer without enabling tasks.")"$'
'
    message+=$'
'"$(_pi_gettext "Selected tasks use their default weekly schedules.")"$'
'

    while IFS= read -r tag && IFS= read -r desc && IFS= read -r state; do
        items_args+=("$tag" "$desc" "$state")
    done < <(_fresh_task_checklist_items)

    choice_tmp=$(mktemp) || return 2
    _run_whiptail "$choice_tmp" --title "$(_pi_gettext "Raspberry Pi Maintenance Suite")" \
        --separate-output --checklist "$message" 22 78 8 "${items_args[@]}" || {
        rc=$?
        rm -f "$choice_tmp"
        _is_whiptail_cancel "$rc" && return 1
        return 2
    }

    while IFS= read -r selected; do
        [[ -z "$selected" ]] && continue
        id="$selected"
        script="${SCRIPTS[$id]}"
        sched="${DEFAULTS[$id]}"
        apply_task_schedule "$script" "$sched"
        _pi_echof "Enabled %s" "$(_pi_task_name "$id")"
    done < "$choice_tmp"
    rm -f "$choice_tmp"
    return 0
}

_abort_fresh_install_whiptail() {
    local reason="${1:-Installation cancelled.}"
    echo "$reason"
    wt_msgbox "$(_pi_gettext "Installation Cancelled")" "$reason" 9 70 || true
    return
}

_enable_default_fresh_tasks() {
    local i script name sched
    for i in {1..7}; do
        script="${SCRIPTS[$i]}"
        name="${NAMES[$i]}"
        if skip_pi_only_task "$script"; then
            echo "Skipping $name (Raspberry Pi hardware not detected)"
            continue
        fi
        sched="${DEFAULTS[$i]}"
        apply_task_schedule "$script" "$sched"
        echo "Enabled $name"
    done
    return
}

# Non-interactive matrix/CI fresh install (no stdin blank-line protocol, no manager menu).
run_fresh_install_matrix() {
    local email="${MATRIX_EMAIL:?MATRIX_EMAIL must be set}"
    local pass="${MATRIX_PASS:?MATRIX_PASS must be set}"

    print_header
    _pi_echof "Welcome to the One-Line Installer (%s)." "$(read_suite_version)"
    _pi_echo "Matrix/non-interactive fresh install."
    echo ""
    check_dependencies
    save_email_configuration "$email" "$pass" || return 1
    download_scripts || return 1
    _enable_default_fresh_tasks
    echo ""
    _pi_echo "Installation Complete!"
    return
}

_run_fresh_install_text_after_deps() {
    print_header
    _pi_echof "Welcome to the One-Line Installer (%s)." "$(read_suite_version)"
    _pi_echo "This wizard will set up your email and default schedules."
    echo ""
    configure_email_text
    download_scripts || return 1
    _enable_selected_fresh_tasks_text
    echo ""
    _pi_echo "Installation Complete!"
    read_input "Press Enter to open the Manager Menu..." _
    main_menu_text
    return
}

run_fresh_install_text() {
    check_dependencies
    _run_fresh_install_text_after_deps
    return
}

run_fresh_install_whiptail() {
    local rc=0
    local welcome_msg download_msg ver
    ver=$(read_suite_version)
    echo "Raspberry Pi Maintenance Suite $ver"

    check_dependencies

    welcome_msg="$(_pi_gettextf "Suite version: %s" "$ver")"
    welcome_msg+=$'

'"$(_pi_gettext "[1/4] Welcome")"
    welcome_msg+=$'

'"$(_pi_gettext "This wizard configures email, downloads scripts, and schedules maintenance tasks.")"
    welcome_msg+=$'

'"$(_pi_gettext "Choose Continue to proceed, or Cancel to abort without installing.")"
    wt_yesno "$(_pi_gettextf "Raspberry Pi Maintenance Suite %s" "$ver")" "$welcome_msg" 16 70 \
        "$(_pi_gettext "Continue")" "$(_pi_gettext "Cancel")" || {
        rc=$?
        if _is_whiptail_cancel "$rc"; then
            _abort_fresh_install_whiptail "Installation cancelled before setup."
            return 1
        fi
        return 2
    }

    _pi_echo "[2/4] Email configuration..."
    configure_email_whiptail || {
        rc=$?
        if [[ "$rc" -eq 1 ]]; then
            _abort_fresh_install_whiptail "Installation cancelled during email setup."
            return 1
        fi
        return 2
    }

    download_msg='[3/4] Download scripts'
    download_msg+=$'\n\nScripts will be installed to:\n'"$INSTALL_DIR"
    download_msg+=$'\n\nChoose Download to continue, or Cancel to abort.'
    wt_yesno "$(_pi_gettext "Download Scripts")" "$download_msg" 14 70 "$(_pi_gettext "Download")" "$(_pi_gettext "Cancel")" || {
        rc=$?
        if _is_whiptail_cancel "$rc"; then
            _abort_fresh_install_whiptail "Installation cancelled before downloading scripts."
            return 1
        fi
        return 2
    }

    _pi_echo "[3/4] Downloading scripts..."
    download_scripts || return 1

    _pi_echo "[4/4] Task selection..."
    _enable_selected_fresh_tasks_whiptail || {
        rc=$?
        if [[ "$rc" -eq 1 ]]; then
            _abort_fresh_install_whiptail \
                "Installation cancelled during task selection. Scripts may already be on disk under $INSTALL_DIR."
            return 1
        fi
        return 2
    }

    wt_msgbox "$(_pi_gettext "Installation Complete")" \
        "Setup finished successfully.\nOpening the Manager menu next." 10 60 || true
    main_menu_whiptail
    return
}

run_fresh_install() {
    select_ui_mode
    if [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]]; then
        run_fresh_install_whiptail
        local rc=$?
        if [[ "$rc" -eq 0 ]] || [[ "$rc" -eq 1 ]]; then
            return "$rc"
        fi
        _wt_fallback_to_text
        # Dependencies already checked in the whiptail path.
        _run_fresh_install_text_after_deps
        return
    fi
    run_fresh_install_text
    return
}

_start_uninstall() {
    local uninstall_src=""
    _pi_echo "Starting uninstallation process..."
    sleep 1
    if [[ -n "$_INSTALL_ROOT" ]] && [[ -f "$_INSTALL_ROOT/uninstall.sh" ]]; then
        uninstall_src=$(_install_src_trusted "$_INSTALL_ROOT/uninstall.sh") || uninstall_src=""
    fi
    if [[ -n "$uninstall_src" ]]; then
        bash "$uninstall_src"
    else
        curl "${CURL_HTTPS[@]}" -fsSL "$RAW_URL/uninstall.sh" | bash
    fi
    # Leave the process after uninstall when executed as a script; return in tests.
    if [[ "${TEST_MODE}" == "true" ]]; then
        return 0
    fi
    # KCOV_EXCL_START
    exit 0
    # KCOV_EXCL_STOP
}

main_menu_text() {
    while true; do
        print_header
        _pi_echo "   1. Configure Email Settings"
        _pi_echo "   2. View Current Email Config"
        _pi_echo "   3. Manage Tasks & Schedules (Enable/Disable)"
        _pi_echo "   4. Force Update Scripts (from GitHub)"
        _pi_echo "   5. Run Enabled Tasks Now"
        _pi_echo "   6. Uninstall Suite"
        _pi_echo "   0. Exit"
        echo ""

        # Prevent infinite loops during automated testing if input stream runs dry
        local opt=""
        if ! read_input "   Choose an option: " opt; then
            _pi_echo "EOF detected"
            return 0
        fi

        case $opt in
            1) configure_email_text ;;
            2) show_email_config_text ;;
            3) manage_tasks_ui_text ;;
            4) download_scripts ;;
            5)
                INSTALL_UI_MODE="text"
                run_enabled_tasks_now
                ;;
            6)
                read_input "Are you sure you want to uninstall? [y/N]: " un
                un=$(echo "$un" | tr "$TR_UPPER" "$TR_LOWER")
                if [[ "$un" == "y" ]]; then
                    _start_uninstall
                fi
                ;;
            0) return 0 ;;
            *)
                _pi_echof "Invalid option: '%s'" "$opt"
                sleep 2
                ;;
        esac
    done
    return
}

main_menu_whiptail() {
    local opt rc=0 ver
    ver=$(read_suite_version)

    while true; do
        opt=$(wt_menu "$(_pi_gettext "Raspberry Pi Maintenance Suite Manager")" \
            "$(_pi_gettextf "Version: %s\n\nChoose an option. Enter selects. Esc cancels/exits." "$ver")" 18 70 8 \
            "1" "$(_pi_gettext "Configure Email Settings")" \
            "2" "$(_pi_gettext "View Current Email Config")" \
            "3" "$(_pi_gettext "Manage Tasks & Schedules")" \
            "4" "$(_pi_gettext "Force Update Scripts (from GitHub)")" \
            "5" "$(_pi_gettext "$MSG_RUN_ENABLED_TASKS")" \
            "6" "$(_pi_gettext "Uninstall Suite")" \
            "0" "$(_pi_gettext "Exit")") || {
            rc=$?
            if _is_whiptail_cancel "$rc"; then
                return 0
            fi
            return 2
        }

        # Empty selection from exhausted input exits cleanly (automation safety).
        if [[ -z "$opt" ]]; then
            return 0
        fi

        case $opt in
            1)
                configure_email_whiptail || {
                    rc=$?
                    [[ "$rc" -eq 1 ]] && continue
                    return 2
                }
                ;;
            2)
                show_email_config_whiptail || {
                    rc=$?
                    [[ "$rc" -eq 1 ]] && continue
                    return 2
                }
                ;;
            3)
                manage_tasks_ui_whiptail || {
                    rc=$?
                    [[ "$rc" -eq 1 ]] && continue
                    return 2
                }
                ;;
            4) download_scripts ;;
            5)
                INSTALL_UI_MODE="$UI_MODE_WHIPTAIL"
                run_enabled_tasks_now
                ;;
            6)
                wt_yesno "$(_pi_gettext "Uninstall")" "$(_pi_gettext "Are you sure you want to uninstall?")" 10 60
                rc=$?
                if [[ "$rc" -eq 0 ]]; then
                    _start_uninstall
                elif [[ "$rc" -eq 1 ]] || [[ "$rc" -eq 255 ]]; then
                    continue
                else
                    return 2
                fi
                ;;
            0) return 0 ;;
            *) ;;
        esac
    done
    return
}

main_menu() {
    select_ui_mode
    if [[ "${INSTALL_UI_MODE}" = "$UI_MODE_WHIPTAIL" ]]; then
        main_menu_whiptail
        local rc=$?
        if [[ "$rc" -eq 0 ]] || [[ "$rc" -eq 1 ]]; then
            return "$rc"
        fi
        _wt_fallback_to_text
    fi
    main_menu_text
    return
}

run_interactive() {
    # Allow bypassing TTY check for testing/automation
    if [[ "${TEST_MODE}" == "true" ]]; then
        "$@"
        return
    fi

    # KCOV_EXCL_START
    if [[ -t 0 ]]; then
        # Standard terminal execution
        "$@"
    elif [[ -c /dev/tty ]] && { true < /dev/tty; } 2> /dev/null; then
        # Piped execution (curl | bash). Input is now explicitly from terminal.
        "$@" < /dev/tty
    else
        # No TTY, non-interactive mode
        "$@"
    fi
    # KCOV_EXCL_STOP
    return
}

# --- Entry Point ---
_require_update_helpers() {
    _ensure_install_helpers
    return
}

install_main() {
    # Handle non-interactive update flag
    if [[ "${1:-}" == "--update" ]]; then
        echo "Updating Raspberry Pi Maintenance Suite ($(read_suite_version))..."
        if ! _require_update_helpers; then
            return 1
        fi
        local legacy
        legacy=$(_legacy_install_dirs)
        check_dependencies
        if ! download_scripts; then
            # Never repoint or retire anything when the new tree is incomplete.
            _pi_echof "Update incomplete: %s was not fully populated; crontabs left untouched." "$INSTALL_DIR"
            return 1
        fi
        quiet_suite_cron_jobs
        _retire_legacy_install_dirs "$legacy"
        return 0
    fi

    # Fail closed when the helper libs did not load (e.g. a bootstrap fetch failed): every
    # install path below needs pkg_install / has_mail_sender.
    if ! _ensure_install_helpers; then
        return 1
    fi

    # Deterministic matrix/CI fresh install (no interactive prompts / menu).
    if [[ "${INSTALL_MATRIX_FRESH:-0}" = "1" ]]; then
        run_fresh_install_matrix
        return $?
    fi

    echo "Raspberry Pi Maintenance Suite $(read_suite_version)"

    # Check if already installed (current tree or a legacy user-writable tree awaiting migration)
    if [[ -d "$INSTALL_DIR" ]] || [[ -n "$(_legacy_install_dirs)" ]]; then
        # Ensure dependencies are present even on existing installs
        check_dependencies
        migrate_legacy_install
        select_ui_mode
        run_interactive main_menu
    else
        run_interactive run_fresh_install
    fi
    return
}

# Check if we are running as a script (not sourced)
if [[ -z "${BASH_SOURCE[0]}" ]] || [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    install_main "$@"
fi
