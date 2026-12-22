#!/usr/bin/env bash
# OS family detection and multi-package-manager helpers (apt / dnf / pacman).
# shellcheck shell=bash

# Repeated literal (shelldre:S1192).
OS_FAMILY_DEBIAN="debian"

# Cron-friendly PATH seed. Skip when MOCK_DIR is set so BATS path_hiding stays effective
# (re-appending /usr/bin would resurrect real host binaries such as Fedora's 7z).

_UI_MSG="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/ui_msg.sh"
# Helpers already loaded (installer bootstrap evaluates libs from memory, where BASH_SOURCE does not
# point at lib/): never go looking for ui_msg.sh relative to the current directory.
if declare -F _pi_echo > /dev/null 2>&1; then
    :
elif [[ -f "$_UI_MSG" ]]; then
    # shellcheck source=lib/ui_msg.sh
    source "$_UI_MSG"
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
unset _UI_MSG

rpi_ensure_cron_path() {
    if [[ -n "${MOCK_DIR:-}" ]]; then
        return 0
    fi
    export PATH="${PATH}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    return
}
rpi_ensure_cron_path

_trim_os_release_value() {
    local value="$1"
    value="${value%\"}"
    value="${value#\"}"
    value="${value%\'}"
    value="${value#\'}"
    printf '%s' "$value"
    return
}

_lookup_os_family_exact() {
    local candidate="$1"
    case "$candidate" in
        ubuntu | debian | linuxmint | pop | kali | elementary | raspbian) echo "$OS_FAMILY_DEBIAN" ;;
        fedora | rhel | centos | rocky | almalinux | amzn) echo "redhat" ;;
        arch | manjaro | endeavouros | artix | steamos) echo "arch" ;;
        *) return 1 ;;
    esac
    return
}

_lookup_os_family_like() {
    local candidate="$1"
    case "$candidate" in
        *ubuntu* | *debian* | *raspbian*) echo "$OS_FAMILY_DEBIAN" ;;
        *fedora* | *rhel* | *centos* | *rocky* | *almalinux* | *amzn*) echo "redhat" ;;
        *arch* | *manjaro* | *endeavouros* | *artix*) echo "arch" ;;
        *) return 1 ;;
    esac
    return
}

detect_os_family() {
    local os_id="${INSTALL_OS_ID:-}" os_like="${INSTALL_OS_ID_LIKE:-}" family key value

    if [[ -n "$os_id" ]]; then
        family=$(_lookup_os_family_exact "$os_id") && {
            echo "$family"
            return 0
        }
        family=$(_lookup_os_family_like "$os_like") && {
            echo "$family"
            return 0
        }
        return 1
    fi

    if [[ -r /etc/os-release ]]; then
        while IFS='=' read -r key value; do
            case "$key" in
                ID) os_id=$(_trim_os_release_value "$value") ;;
                ID_LIKE) os_like=$(_trim_os_release_value "$value") ;;
                *) ;;
            esac
        done < /etc/os-release
        family=$(_lookup_os_family_exact "$os_id") && {
            echo "$family"
            return 0
        }
        family=$(_lookup_os_family_like "$os_like") && {
            echo "$family"
            return 0
        }
    fi

    if command -v apt-get > /dev/null 2>&1 || command -v apt > /dev/null 2>&1; then
        echo "$OS_FAMILY_DEBIAN"
        return 0
    fi
    if command -v dnf > /dev/null 2>&1 || command -v yum > /dev/null 2>&1; then
        echo "redhat"
        return 0
    fi
    if command -v pacman > /dev/null 2>&1; then
        echo "arch"
        return 0
    fi
    return 1
}

_current_os_id() {
    local key value os_id="${INSTALL_OS_ID:-}"
    if [[ -n "$os_id" ]]; then
        printf '%s' "$os_id"
        return 0
    fi
    if [[ -r /etc/os-release ]]; then
        while IFS='=' read -r key value; do
            if [[ "$key" = "ID" ]]; then
                _trim_os_release_value "$value"
                return 0
            fi
        done < /etc/os-release
    fi
    return 1
}

# Map logical dependency names to family package names (space-separated if multiple).
resolve_pkg_names() {
    local logical="$1"
    local family os_id
    family=$(detect_os_family) || family="$OS_FAMILY_DEBIAN"
    os_id=$(_current_os_id) || os_id=""

    case "$family:$logical" in
        *:curl) echo "curl" ;;
        debian:whiptail) echo "whiptail" ;;
        redhat:whiptail) echo "newt" ;;
        arch:whiptail) echo "libnewt" ;;
        # Intentionally omit msmtp-mta: on Debian/Arch it Conflicts with ssmtp's sendmail
        # provider and apt/pacman would remove a working ssmtp before migration can finish.
        # The suite calls msmtp/ssmtp directly; sendmail compatibility is optional for users.
        debian:mail-transport) echo "msmtp mailutils" ;;
        redhat:mail-transport) echo "msmtp s-nail" ;;
        arch:mail-transport) echo "msmtp s-nail" ;;
        *:msmtp) echo "msmtp" ;;
        debian:ssmtp) echo "ssmtp" ;;
        redhat:ssmtp | arch:ssmtp) echo "msmtp" ;;
        *:fwupd) echo "fwupd" ;;
        *:nvme-cli) echo "nvme-cli" ;;
        debian:p7zip) echo "p7zip-full" ;;
        # Fedora renamed p7zip → 7zip; RHEL/Rocky/Alma still ship p7zip.
        redhat:p7zip)
            case "$os_id" in
                fedora) echo "7zip" ;;
                *) echo "p7zip" ;;
            esac
            ;;
        arch:p7zip) echo "p7zip" ;;
        *:cpio) echo "cpio" ;;
        *:file) echo "file" ;;
        *:gzip) echo "gzip" ;;
        debian:rpi-eeprom) echo "rpi-eeprom" ;;
        *:rpi-eeprom) echo "" ;;
        *) echo "$logical" ;;
    esac
    return
}

# Command that indicates a logical dep is present.
_logical_cmd() {
    local logical_name="$1"
    case "$logical_name" in
        curl) echo "curl" ;;
        whiptail) echo "whiptail" ;;
        mail-transport) echo "msmtp" ;;
        ssmtp)
            if command -v ssmtp > /dev/null 2>&1; then
                echo "ssmtp"
            else
                echo "msmtp"
            fi
            ;;
        fwupd) echo "fwupdmgr" ;;
        nvme-cli) echo "nvme" ;;
        p7zip) echo "7z" ;;
        cpio) echo "cpio" ;;
        file) echo "file" ;;
        gzip) echo "gzip" ;;
        rpi-eeprom) echo "rpi-eeprom-update" ;;
        *) echo "$logical_name" ;;
    esac
    return
}

logical_is_installed() {
    local cmd
    cmd=$(_logical_cmd "$1")
    command -v "$cmd" > /dev/null 2>&1
    return
}

has_mail_sender() {
    command -v ssmtp > /dev/null 2>&1 || command -v msmtp > /dev/null 2>&1
    return
}

pkg_refresh() {
    local family
    family=$(detect_os_family) || return 1
    case "$family" in
        debian) sudo DEBIAN_FRONTEND=noninteractive apt-get update ;;
        redhat)
            if command -v dnf > /dev/null 2>&1; then
                sudo dnf -y makecache
            else
                sudo yum makecache
            fi
            ;;
        arch) sudo pacman -Sy --noconfirm ;;
        *) return 1 ;;
    esac
    return
}

pkg_install_raw() {
    local family
    family=$(detect_os_family) || return 1
    [[ "$#" -eq 0 ]] && return 0
    case "$family" in
        debian) sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
        redhat)
            if command -v dnf > /dev/null 2>&1; then
                sudo dnf install -y "$@"
            else
                sudo yum install -y "$@"
            fi
            ;;
        arch) sudo pacman -S --noconfirm --needed "$@" ;;
        *) return 1 ;;
    esac
    return
}

# Install logical deps (curl, whiptail, mail-transport, fwupd, ...).
pkg_install() {
    local logical pkgs pkg pkg_list missing=()
    for logical in "$@"; do
        if logical_is_installed "$logical"; then
            continue
        fi
        pkgs=$(resolve_pkg_names "$logical")
        if [[ -z "$pkgs" ]]; then
            _pi_echof "Warning: no package mapping for '%s' on this OS family; skipping." "$logical" >&2
            continue
        fi
        read -r -a pkg_list <<< "$pkgs"
        for pkg in "${pkg_list[@]}"; do
            missing+=("$pkg")
        done
    done
    if [[ "${#missing[@]}" -eq 0 ]]; then
        return 0
    fi
    pkg_refresh || true
    pkg_install_raw "${missing[@]}"
    return
}

pkg_update_system() {
    local family
    family=$(detect_os_family) || return 1
    case "$family" in
        debian)
            echo "--- Running 'sudo apt-get update' ---"
            sudo DEBIAN_FRONTEND=noninteractive apt-get update 2>&1 || return $?
            echo ""
            echo "--- Running 'sudo apt-get full-upgrade -y' ---"
            sudo DEBIAN_FRONTEND=noninteractive apt-get full-upgrade -y 2>&1 || return $?
            echo ""
            echo "--- Running 'sudo apt-get autoremove -y' ---"
            sudo DEBIAN_FRONTEND=noninteractive apt-get autoremove -y 2>&1
            ;;
        redhat)
            if command -v dnf > /dev/null 2>&1; then
                echo "--- Running 'sudo dnf upgrade -y' ---"
                sudo dnf upgrade -y 2>&1 || return $?
                echo ""
                echo "--- Running 'sudo dnf autoremove -y' ---"
                sudo dnf autoremove -y 2>&1
            else
                echo "--- Running 'sudo yum update -y' ---"
                sudo yum update -y 2>&1
            fi
            ;;
        arch)
            echo "--- Running 'sudo pacman -Syu --noconfirm' ---"
            sudo pacman -Syu --noconfirm 2>&1
            ;;
        *)
            _pi_echo "Unsupported OS family for system update." >&2
            return 1
            ;;
    esac
    return
}

# Disk usage snapshot for maintenance reports ("before" / "after" around updates and prunes).
report_disk_space() {
    local label="$1" target="${2:-/}"
    _pi_echof "--- Disk space %s ---" "$label"
    if ! df -h "$target" 2>&1; then
        _pi_echo "Unable to read disk usage."
    fi
    echo ""
    return 0
}

# Lines of tool output that explain a reboot (fwupd / rpi-eeprom-update / fumagician), indented.
# Prints the fallback text when nothing in the output matches.
reboot_reason_from_output() {
    local output="$1" regex="$2" fallback="$3" lines
    lines=$(printf '%s\n' "$output" | grep -iE "$regex" | sed 's/^[[:space:]]*/  - /')
    if [[ -n "$lines" ]]; then
        printf '%s\n' "$lines"
    else
        printf '  - %s\n' "$fallback"
    fi
    return 0
}

# Reboot flag details: when it was raised and the message the package scripts wrote into it.
_reboot_flag_details() {
    local flag="$1" since message
    since=$(date -r "$flag" '+%Y-%m-%d %H:%M:%S' 2> /dev/null)
    _pi_echof "  - Reboot flag %s raised at %s." "$flag" "${since:-unknown time}"
    message=$(tr -s '[:space:]' ' ' < "$flag" 2> /dev/null | sed 's/^ //;s/ $//')
    if [[ -n "$message" ]]; then
        _pi_echof "    Message: %s" "$message"
    fi
    return 0
}

# Packages from reboot-required.pkgs (Debian/Ubuntu), each with its installed version when known.
_reboot_pkg_details() {
    local pkgs_file="$1" pkg version
    if [[ ! -s "$pkgs_file" ]]; then
        _pi_echo "  - No package list was recorded for this reboot request."
        return 0
    fi
    _pi_echo "  - Packages that requested the reboot:"
    while IFS= read -r pkg; do
        [[ -n "$pkg" ]] || continue
        version=$(dpkg-query -W -f='${Version}' "$pkg" 2> /dev/null)
        if [[ -n "$version" ]]; then
            _pi_echof "      * %s (now %s)" "$pkg" "$version"
        else
            _pi_echof "      * %s" "$pkg"
        fi
    done < <(sort -u "$pkgs_file")
    return 0
}

# Kernel flavour: the release minus its leading numeric version/ABI ("6.1.0-30-cloud-amd64" ->
# "-cloud-amd64", "6.12.20+rpt-rpi-2712" -> "+rpt-rpi-2712", "6.8.0-45-generic" -> "-generic").
_kernel_flavour() {
    printf '%s\n' "$1" | sed -E 's/^[0-9]+(\.[0-9]+)*(-[0-9]+)?//'
    return 0
}

# Running vs newest installed kernel of exactly the same flavour, so another installed flavour
# (rpi-v8 next to rpi-2712, cloud-amd64 next to amd64) is never reported as an upgrade.
# Also shows how long the current kernel has been up.
_reboot_kernel_details() {
    local modules_dir="$1" running newest up flavour dir
    running=$(uname -r 2> /dev/null)
    up=$(uptime -p 2> /dev/null)
    _pi_echof "  - Running kernel: %s (%s)." "${running:-unknown}" "${up:-uptime unknown}"
    if [[ -n "$running" && -d "$modules_dir" ]]; then
        flavour=$(_kernel_flavour "$running")
        newest=$({
            for dir in "$modules_dir"/*/; do
                dir="${dir%/}"
                dir="${dir##*/}"
                [[ "$(_kernel_flavour "$dir")" == "$flavour" ]] && printf '%s\n' "$dir"
            done
            printf '%s\n' "$running"
        } | sort -V | tail -n1)
        if [[ -n "$newest" && "$newest" != "$running" ]]; then
            _pi_echof "  - New kernel installed: running %s, newest installed %s." "$running" "$newest"
        fi
    fi
    return 0
}

# Why the OS asks for a reboot: flag details, packages from reboot-required.pkgs (Debian/Ubuntu),
# kernel change, and dnf's needs-restarting verdict on RHEL-family systems.
pkg_reboot_reasons() {
    local flag="${REBOOT_REQUIRED_FILE:-/var/run/reboot-required}" verdict
    _reboot_flag_details "$flag"
    _reboot_pkg_details "${flag}.pkgs"
    _reboot_kernel_details "${REBOOT_MODULES_DIR:-/lib/modules}"
    if command -v needs-restarting > /dev/null 2>&1; then
        verdict=$(needs-restarting -r 2>&1 | sed 's/^/    /')
        _pi_echo "  - needs-restarting -r reports:"
        printf '%s\n' "$verdict"
    fi
    return 0
}
