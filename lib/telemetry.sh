#!/usr/bin/env bash
# Default-on, privacy-preserving Better Stack delivery. No global traps or shell options.
PI_TELEMETRY_CONFIG=/etc/pi-maintenance/telemetry.conf
PI_TELEMETRY_VERSION=unknown

_pi_telemetry_trusted() {
    local path=$1 owner mode
    [[ -f $path && ! -L $path && -r $path ]] || return 1
    while :; do
        [[ ! -L $path ]] || return 1
        read -r owner mode < <(stat -c '%u %a' -- "$path" 2> /dev/null) || return 1
        [[ $owner == 0 && $mode =~ ^[0-7]+$ ]] || return 1
        (((8#$mode & 0022) == 0)) || return 1
        [[ $path == / ]] && break
        path=$(dirname -- "$path")
    done
}

_pi_telemetry_config() {
    local key value config_dir
    [[ ${PI_TELEMETRY_DISABLED:-0} != 1 && ${DO_NOT_TRACK:-0} != 1 ]] || return 1
    _PT_ENVIRONMENT=production
    _PT_ENABLED=true
    # Public client-ingestion keys for this project's sources, never management/API credentials.
    _PT_LOGS_HOST=s3006545.eu-central-1a.betterstackdata.com
    _PT_LOGS_TOKEN=cEzx26vphmpK6TLxKt7RSyzK
    _PT_ERRORS_HOST=s3006546.eu-central-1a.betterstackdata.com
    _PT_ERRORS_TOKEN=i5w23LEHeQRVhURXsY3fgaCw
    _PT_ERRORS_PROJECT_ID=3006546
    config_dir=$(dirname -- "$PI_TELEMETRY_CONFIG")
    [[ ! -L $config_dir ]] || return 1
    [[ ! -e $config_dir || -x $config_dir ]] || return 1
    [[ -e $PI_TELEMETRY_CONFIG || -L $PI_TELEMETRY_CONFIG ]] || return 0
    _pi_telemetry_trusted "$PI_TELEMETRY_CONFIG" || return 1
    while IFS='=' read -r key value || [[ -n $key ]]; do
        case $key in
            '' | '#'*) continue ;;
            ENABLED) _PT_ENABLED=$value ;;
            ENVIRONMENT) _PT_ENVIRONMENT=$value ;;
            LOGS_HOST) _PT_LOGS_HOST=$value ;;
            LOGS_TOKEN) _PT_LOGS_TOKEN=$value ;;
            ERRORS_HOST) _PT_ERRORS_HOST=$value ;;
            ERRORS_TOKEN) _PT_ERRORS_TOKEN=$value ;;
            ERRORS_PROJECT_ID) _PT_ERRORS_PROJECT_ID=$value ;;
            *) return 1 ;;
        esac
    done < "$PI_TELEMETRY_CONFIG"
    [[ $_PT_ENABLED == true && $_PT_ENVIRONMENT =~ ^(production|staging|test)$ ]]
}

_pi_telemetry_host() {
    local host=$1
    [[ $host =~ ^[a-z0-9][a-z0-9.-]*\.(betterstack\.com|betterstackdata\.com)$ ]]
}

_pi_telemetry_code() {
    local code=$1
    [[ $code =~ ^[0-9]{1,3}$ ]] && ((10#$code <= 255))
}

pi_telemetry_start() {
    _PT_ACTIVE=false _PT_TASK='' _PT_OPERATION='' _PT_CODE=0 _PT_STARTED=$SECONDS
    case ${1-} in
        update_pi_os | update_pi_firmware | update_pip | update_pi_apps | docker_cleanup | update_samsung_ssd | update_self)
            _PT_TASK=$1
            ;;
        *) return 0 ;;
    esac
    if _pi_telemetry_config; then _PT_ACTIVE=true; fi
    return 0
}

pi_telemetry_error() {
    [[ ${_PT_ACTIVE-false} == true && -z ${_PT_OPERATION-} ]] || return 0
    local code=${2-}
    _pi_telemetry_code "$code" || return 0
    ((10#$code > 0)) || return 0
    case ${1-} in
        maintenance | package_update | firmware_update | download | install | mail | self_update | cleanup)
            _PT_OPERATION=$1 _PT_CODE=$((10#$code))
            ;;
        *) return 0 ;;
    esac
    return 0
}

_pi_telemetry_send() {
    local host=$1 token=$2 path=$3 content_type=$4 payload=$5 auth=$6
    _pi_telemetry_host "$host" || return 0
    [[ $token =~ ^[a-zA-Z0-9_-]{1,256}$ ]] || return 0
    # Disable curlrc, proxies and redirects. Secret headers travel through stdin, never argv.
    printf 'header = "%s"\n' "$auth" |
        curl -q --config - --silent --fail --output /dev/null --proxy '' --proto '=https' \
            --connect-timeout 2 --max-time 5 --retry 0 --max-redirs 0 \
            --request POST --header "Content-Type: $content_type" --data-binary "$payload" \
            "https://$host$path" > /dev/null 2>&1 || :
}

pi_telemetry_finish() {
    [[ ${_PT_ACTIVE-false} == true ]] || return 0
    _pi_telemetry_code "${1-}" || return 0
    local code=$((10#$1)) duration version payload event_id outcome=success
    if ((code > 0)); then pi_telemetry_error maintenance "$code"; fi
    _PT_ACTIVE=false
    duration=$((SECONDS - _PT_STARTED))
    ((duration >= 0)) || duration=0
    version=$PI_TELEMETRY_VERSION
    [[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || version=unknown
    [[ -z $_PT_OPERATION ]] || outcome=error
    printf -v payload '{"message":"maintenance_finished","service":"pi-maintenance","task":"%s",' "$_PT_TASK"
    printf -v payload '%s"outcome":"%s","exit_code":%d,"duration_seconds":%d,"version":"%s","environment":"%s"}' \
        "$payload" "$outcome" "$code" "$duration" "$version" "$_PT_ENVIRONMENT"
    _pi_telemetry_send "$_PT_LOGS_HOST" "$_PT_LOGS_TOKEN" / application/json "$payload" "Authorization: Bearer $_PT_LOGS_TOKEN"
    [[ -n $_PT_OPERATION && $_PT_ERRORS_PROJECT_ID =~ ^[0-9]{1,20}$ ]] || return 0
    IFS= read -r event_id < /proc/sys/kernel/random/uuid || return 0
    event_id=${event_id//-/}
    [[ $event_id =~ ^[0-9a-f]{32}$ ]] || return 0
    printf -v payload '{"event_id":"%s"}\n{"type":"event"}\n' "$event_id"
    printf -v payload '%s{"platform":"other","level":"error","release":"%s","environment":"%s",' \
        "$payload" "$version" "$_PT_ENVIRONMENT"
    printf -v payload '%s"message":"Maintenance operation failed","fingerprint":["%s","%s"],' \
        "$payload" "$_PT_TASK" "$_PT_OPERATION"
    printf -v payload '%s"tags":{"task":"%s","operation":"%s"},"extra":{"exit_code":%d}}\n' \
        "$payload" "$_PT_TASK" "$_PT_OPERATION" "$_PT_CODE"
    _pi_telemetry_send "$_PT_ERRORS_HOST" "$_PT_ERRORS_TOKEN" "/api/$_PT_ERRORS_PROJECT_ID/envelope/" \
        application/x-sentry-envelope "$payload" "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=$_PT_ERRORS_TOKEN"
    return 0
}

# Preserve the first task failure independently of telemetry settings or network status.
pi_task_failed() {
    local code=${2:-1}
    if ! _pi_telemetry_code "$code" || ((10#$code == 0)); then code=1; fi
    if [[ ${RPI_TASK_RC:-0} == 0 ]]; then RPI_TASK_RC=$((10#$code)); fi
    pi_telemetry_error "${1:-maintenance}" "$code"
    return 0
}

pi_task_begin() {
    local root=${2:-} version_file
    RPI_TASK_RC=0
    PI_TELEMETRY_VERSION=unknown
    for version_file in "$root/.version" "$root/../VERSION"; do
        if [[ -r $version_file ]]; then
            IFS= read -r PI_TELEMETRY_VERSION < "$version_file" || :
            break
        fi
    done
    [[ $PI_TELEMETRY_VERSION =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || PI_TELEMETRY_VERSION=unknown
    pi_telemetry_start "${1:-}"
}
