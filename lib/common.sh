#!/usr/bin/env bash
# ==========================================================================
# Common Library Functions for AdGuard Home & Unbound Installer
# ==========================================================================
# Shared utilities for error handling, validation, and network operations
# Source this file: source "$(dirname "$0")/lib/common.sh"
# ==========================================================================

# Prevent double-sourcing
[[ -n "${_COMMON_LIB_LOADED:-}" ]] && return 0
readonly _COMMON_LIB_LOADED=1

# ==========================================================================
# GLOBAL CONSTANTS & UI/LOGGING
# ==========================================================================

readonly LOG_FILE="/var/log/adguard-unbound-installer.log"

# Colors
readonly YW="\033[33m"
readonly BL="\033[34m"
readonly RD="\033[01;31m"
readonly GN="\033[1;32m"
readonly CL="\033[m"
readonly BFR="\\r\\033[K"
readonly HOLD="-"
readonly CM="${GN}✓${CL}"
readonly CROSS="${RD}✗${CL}"
readonly WARN="${YW}⚠${CL}"

# Global UI State
_OP_START=0
# shellcheck disable=SC2034  # used by msg_info/msg_step across sourced files
STEP_CURRENT=0
# shellcheck disable=SC2034
STEP_TOTAL=0

wait_for_file() {
    local file="$1" timeout="${2:-30}" elapsed=0
    while [[ ! -f "$file" ]] && (( elapsed < timeout )); do
        sleep 1; ((++elapsed))
    done
    [[ -f "$file" ]]
}

log() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE" 2>/dev/null || true
}

msg_info() {
    local msg="$1"
    _OP_START=$(date +%s%3N)
    local step_prefix=""
    (( STEP_TOTAL > 0 )) && step_prefix="${YW}[${STEP_CURRENT}/${STEP_TOTAL}]${CL} "
    echo -ne " ${HOLD} ${step_prefix}${YW}${msg}...${CL}"
    log "INFO: $msg"
}

msg_ok() {
    local msg="$1" elapsed_str=""
    if (( _OP_START > 0 )); then
        local _now; _now=$(date +%s%3N)
        local _ms=$(( _now - _OP_START ))
        _OP_START=0
        (( _ms >= 500 )) && elapsed_str=" ${YW}(${_ms}ms)${CL}"
    fi
    echo -e "${BFR} ${CM} ${GN}${msg}${CL}${elapsed_str}"
    log "OK: $msg"
}

msg_error() {
    local msg="$1"
    echo -e "${BFR} ${CROSS} ${RD}${msg}${CL}" >&2
    log "ERROR: $msg"
}

msg_warn() {
    local msg="$1"
    echo -e "${BFR} ${WARN} ${YW}${msg}${CL}"
    log "WARN: $msg"
}

msg_step() {
    (( ++STEP_CURRENT ))
    echo -e "\n ${BL}━━ Étape ${STEP_CURRENT}/${STEP_TOTAL}: ${GN}$1${CL}"
    log "STEP ${STEP_CURRENT}/${STEP_TOTAL}: $1"
}

# ==========================================================================
# NETWORK UTILITIES WITH RETRY LOGIC
# ==========================================================================

# Download file with retry logic and checksum validation
# Usage: download_with_retry <url> <output_file> [max_retries] [checksum]
download_with_retry() {
    local url="$1"
    local output="$2"
    local max_retries="${3:-3}"
    local expected_checksum="${4:-}"
    local retry_count=0
    local download_success=false

    while (( retry_count < max_retries )); do
        if curl -fsSL --connect-timeout 15 --max-time 300 -o "$output" "$url"; then
            # Verify checksum if provided
            if [[ -n "$expected_checksum" ]]; then
                local actual_checksum
                actual_checksum=$(sha256sum "$output" | awk '{print $1}')
                if [[ "$actual_checksum" == "$expected_checksum" ]]; then
                    download_success=true
                    break
                else
                    msg_warn "Checksum mismatch (tentative $((retry_count + 1))/$max_retries)"
                    rm -f "$output"
                fi
            else
                download_success=true
                break
            fi
        fi

        ((++retry_count))
        if (( retry_count < max_retries )); then
            msg_warn "Échec téléchargement, nouvelle tentative dans 3s... ($retry_count/$max_retries)"
            sleep 3
        fi
    done

    if [[ "$download_success" != "true" ]]; then
        msg_error "Échec téléchargement après $max_retries tentatives: $url"
        return 1
    fi

    return 0
}

# Fetch JSON from API with retry
# Usage: fetch_json_api <url> [max_retries]
fetch_json_api() {
    local url="$1"
    local max_retries="${2:-3}"
    local retry_count=0
    local result=""

    while (( retry_count < max_retries )); do
        if result=$(curl -fsSL --connect-timeout 15 --max-time 30 "$url" 2>/dev/null); then
            echo "$result"
            return 0
        fi

        ((++retry_count))
        if (( retry_count < max_retries )); then
            sleep 2
        fi
    done

    msg_error "Échec récupération API après $max_retries tentatives: $url"
    return 1
}

# ==========================================================================
# VALIDATION FUNCTIONS
# ==========================================================================

# Validate IP address (IPv4)
# Usage: validate_ipv4 <ip>
validate_ipv4() {
    local ip="$1"
    local ip_regex='^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$'
    [[ "$ip" =~ $ip_regex ]] || return 1
    return 0
}

# Return the largest power of two <= n (minimum 1)
# Usage: get_power_of_two <n>
get_power_of_two() {
    local n="$1" p=1
    while (( p * 2 <= n )); do
        (( p *= 2 ))
    done
    echo "$p"
}

# Count CPUs from cpuset format (e.g. 0-3,6,8-9)
# Usage: count_cpuset_cpus <cpuset>
count_cpuset_cpus() {
    local cpuset="$1" total=0 part start end
    cpuset=${cpuset//[$'\t\n\r ']/}
    [[ -n "$cpuset" ]] || return 1

    IFS=',' read -ra parts <<< "$cpuset"
    for part in "${parts[@]}"; do
        if [[ "$part" =~ ^([0-9]+)-([0-9]+)$ ]]; then
            start=${BASH_REMATCH[1]}
            end=${BASH_REMATCH[2]}
            (( end >= start )) && (( total += end - start + 1 ))
        elif [[ "$part" =~ ^[0-9]+$ ]]; then
            (( ++total ))
        fi
    done

    (( total > 0 )) || return 1
    echo "$total"
}

# Validate port number
# Usage: validate_port <port>
validate_port() {
    local port="$1"

    if [[ ! "$port" =~ ^[0-9]+$ ]]; then
        return 1
    fi

    if (( port < 1 || port > 65535 )); then
        return 1
    fi

    return 0
}

# Check if port is available
# Usage: is_port_available <port>
is_port_available() {
    local port="$1"

    if ! validate_port "$port"; then
        msg_error "Port invalide: $port"
        return 1
    fi

    if ss -tulnp | grep -q ":${port}\s"; then
        return 1
    fi

    return 0
}

# Get primary local IP address portably (Alpine, Debian, etc.)
# Usage: get_local_ip
get_local_ip() {
    local ip
    # 1. Try ip route get (iproute2)
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')
    if [[ -n "$ip" ]]; then
        echo "$ip"
        return 0
    fi
    # 2. Try hostname -I (Debian/Ubuntu) or hostname -i (Alpine)
    ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    [[ -z "$ip" ]] && ip=$(hostname -i 2>/dev/null | awk '{print $1}')
    if [[ -n "$ip" && "$ip" != "127.0.0.1" ]]; then
        echo "$ip"
        return 0
    fi
    # 3. Fallback to ip addr
    ip=$(ip -4 addr show scope global 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1 | head -n1)
    echo "${ip:-127.0.0.1}"
}

# ==========================================================================
# SYSTEM CHECKS
# ==========================================================================

# Check if running in a container
# Usage: is_container
is_container() {
    [[ -f /.dockerenv ]] || grep -q 'lxc\|docker' /proc/1/cgroup 2>/dev/null
}

# Check available disk space
# Usage: check_disk_space <path> <min_mb>
check_disk_space() {
    local path="$1"
    local min_mb="$2"
    local check_path="$path"

    # Find nearest existing directory if path does not exist yet
    while [[ ! -d "$check_path" && "$check_path" != "/" && "$check_path" != "." ]]; do
        check_path="$(dirname "$check_path")"
    done
    [[ -d "$check_path" ]] || check_path="/"

    local available_kb available_mb
    available_kb=$(df -k -P "$check_path" 2>/dev/null | awk 'NR==2 {print $4}' | tr -dc '0-9')

    if [[ -z "$available_kb" ]]; then
        return 0
    fi

    available_mb=$(( available_kb / 1024 ))

    if (( available_mb < min_mb )); then
        msg_error "Espace disque insuffisant sur $path: ${available_mb}MB disponible, ${min_mb}MB requis"
        return 1
    fi

    return 0
}

# ==========================================================================
# BACKUP & ROLLBACK
# ==========================================================================

# Create timestamped backup of a file or directory
# Usage: create_backup <path>
create_backup() {
    local path="$1"
    local timestamp
    timestamp=$(date +%Y%m%d_%H%M%S)
    local backup_path="${path}.backup_${timestamp}"

    if [[ ! -e "$path" ]]; then
        msg_warn "Chemin inexistant, pas de backup: $path"
        return 0
    fi

    if cp -r "$path" "$backup_path" 2>/dev/null; then
        msg_ok "Backup créé: $backup_path"
        echo "$backup_path"
        return 0
    else
        msg_error "Échec création backup: $path"
        return 1
    fi
}

# Restore from backup
# Usage: restore_backup <backup_path> <original_path>
restore_backup() {
    local backup_path="$1"
    local original_path="$2"

    if [[ ! -e "$backup_path" ]]; then
        msg_error "Backup introuvable: $backup_path"
        return 1
    fi

    # Remove current version if exists
    rm -rf "$original_path"

    if mv "$backup_path" "$original_path"; then
        msg_ok "Restauration réussie: $original_path"
        return 0
    else
        msg_error "Échec restauration: $backup_path -> $original_path"
        return 1
    fi
}

# ==========================================================================
# SERVICE MANAGEMENT
# ==========================================================================

# Safely restart a service with health check
# Usage: restart_service_safely <service_name> [timeout]
restart_service_safely() {
    local service="$1"
    local timeout="${2:-30}"
    local elapsed=0

    msg_info "Redémarrage de $service..."

    if [[ "$service" == "AdGuardHome" && ! -f "/etc/init.d/AdGuardHome" && -x "/opt/AdGuardHome/AdGuardHome" ]]; then
        /opt/AdGuardHome/AdGuardHome -s install &>/dev/null || true
        rc-update add AdGuardHome default &>/dev/null || true
    fi

    # In OpenRC, restart fails if service is stopped. Try restart, fallback to start.
    if ! rc-service "$service" restart &>/dev/null; then
        if ! rc-service "$service" start &>/dev/null; then
            if [[ "$service" == "AdGuardHome" && -x "/opt/AdGuardHome/AdGuardHome" ]]; then
                /opt/AdGuardHome/AdGuardHome -s restart &>/dev/null || /opt/AdGuardHome/AdGuardHome -s start &>/dev/null || true
            fi
        fi
    fi

    # Poll loop with rc-service status and process check
    local started=false
    while (( elapsed < timeout )); do
        if rc-service "$service" status &>/dev/null; then
            started=true
            break
        fi
        if [[ "$service" == "AdGuardHome" ]] && pgrep -x AdGuardHome &>/dev/null; then
            started=true
            break
        fi
        sleep 1
        ((++elapsed))
    done

    if [[ "$started" != "true" ]]; then
        msg_error "Timeout: $service n'est pas devenu actif après ${timeout}s"
        rc-service "$service" status 2>/dev/null || true
        return 1
    fi

    # Sonde DNS réelle si dig est disponible (vérifie que le socket répond)
    if command -v dig &>/dev/null; then
        local probe_port=""
        if [[ "$service" == "unbound" ]]; then
            probe_port="${UNBOUND_PORT:-5335}"
        elif [[ "$service" == "AdGuardHome" ]]; then
            probe_port="53"
        fi
        if [[ -n "$probe_port" ]]; then
            local probe_ok=false probe_try=0
            while (( probe_try < 3 )); do
                if dig +time=2 +tries=1 +norecurse @127.0.0.1 -p "$probe_port" . NS >/dev/null 2>&1; then
                    probe_ok=true
                    break
                fi
                sleep 1
                ((++probe_try))
            done
            if [[ "$probe_ok" == "true" ]]; then
                msg_ok "Service $service actif et prêt (port ${probe_port})"
            else
                msg_warn "Service $service démarré mais sonde DNS sans réponse sur 127.0.0.1:${probe_port}"
            fi
            return 0
        fi
    fi

    msg_ok "Service $service actif"
    return 0
}

# ==========================================================================
# FILE OPERATIONS
# ==========================================================================

# Atomic file write (write to temp, then move)
# Usage: atomic_write <file_path> <content>
atomic_write() {
    local file_path="$1"
    local content="$2"
    local temp_file="${file_path}.tmp.$$"

    printf '%s' "$content" > "$temp_file" || { msg_error "Échec écriture fichier temporaire: $temp_file"; rm -f "$temp_file"; return 1; }
    mv "$temp_file" "$file_path" || { msg_error "Échec déplacement atomique: $temp_file -> $file_path"; rm -f "$temp_file"; return 1; }
}

# Safe sed replacement (atomic with backup)
# Usage: safe_sed <file> <pattern> <replacement>
safe_sed() {
    local file="$1"
    local pattern="$2"
    local replacement="$3"

    if [[ ! -f "$file" ]]; then
        msg_error "Fichier inexistant: $file"
        return 1
    fi

    local temp_file
    temp_file=$(mktemp "${file}.tmp.XXXXXX") || return 1
    if sed "s|${pattern}|${replacement}|g" "$file" > "$temp_file"; then
        mv "$temp_file" "$file"
        msg_ok "Modification appliquée: $file"
        return 0
    else
        rm -f "$temp_file"
        msg_error "Échec modification sed: $file"
        return 1
    fi
}

# ==========================================================================
# LOGGING HELPERS
# ==========================================================================

# Log with different levels
log_debug() {
    [[ "${DEBUG:-}" == "1" ]] && log "DEBUG: $*"
}

log_trace() {
    [[ "${TRACE:-}" == "1" ]] && log "TRACE: $*"
}

# ==========================================================================
# COMPATIBILITY CHECKS
# ==========================================================================

# Check if command exists and is executable
# Usage: require_command <command> [package_name]
require_command() {
    local cmd="$1"
    local pkg="${2:-$1}"

    if ! command -v "$cmd" &>/dev/null; then
        msg_error "Commande requise non trouvée: $cmd"
        msg_info "Installation recommandée: apk add $pkg"
        return 1
    fi

    return 0
}

# Check minimum version
# Usage: check_min_version <current> <minimum>
check_min_version() {
    local current="$1"
    local minimum="$2"

    if [[ "$(printf '%s\n' "$minimum" "$current" | sort -V | head -n1)" != "$minimum" ]]; then
        msg_error "Version insuffisante: $current < $minimum"
        return 1
    fi

    return 0
}

# ==========================================================================
# END OF COMMON LIBRARY
# ==========================================================================
