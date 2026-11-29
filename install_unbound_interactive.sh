#!/usr/bin/env bash
# shellcheck disable=SC2034  # STEP_CURRENT/STEP_TOTAL used by lib/common.sh msg_info/msg_step

# ==========================================================================
# AdGuard Home & Unbound All-in-One Installer/Updater pour Proxmox LXC
# ==========================================================================
# Script inspiré du style "Proxmox VE Helper-Scripts" (tteck/community-scripts)
# Installe, configure et met à jour AdGuard Home + Unbound sur Alpine Linux LXC.
# ==========================================================================
# Auteur: Nicolas
# Version: 4.1.0
# Licence: MIT
# ==========================================================================

# --- Safety & Error Handling ---
set -Eeuo pipefail

# --- Error Handling & Cleanup ---

cleanup() {
    rm -rf /tmp/agh_install /tmp/agh_update 2>/dev/null || true
}

error_handler() {
    local exit_code="$1" line_number="$2" command="$3"
    if command -v msg_error >/dev/null 2>&1; then
        msg_error "Erreur ligne ${line_number}: '${command}' a échoué (code ${exit_code})"
    else
        echo "Erreur ligne ${line_number}: '${command}' a échoué (code ${exit_code})" >&2
    fi
}

trap cleanup EXIT
trap 'error_handler $? $LINENO $BASH_COMMAND' ERR

# --- Load Shared Libraries (fail-fast) ---
# common.sh est OBLIGATOIRE — le script ne peut pas fonctionner sans.
SCRIPT_SELF="${BASH_SOURCE[0]-}"
if [[ -z "$SCRIPT_SELF" ]]; then
    SCRIPT_SELF="${0:-}"
fi

if [[ -z "$SCRIPT_SELF" || "$SCRIPT_SELF" == "bash" || "$SCRIPT_SELF" == "-bash" ]]; then
    echo "FATAL: exécution non supportée via 'bash -c' sur le script brut." >&2
    echo "Utilisez setup.sh pour bootstrapper le dépôt complet :" >&2
    echo "  bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/nickdesi/unbound-adguard-installer/main/setup.sh)\"" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_SELF")" && pwd)"

if [[ ! -f "${SCRIPT_DIR}/lib/common.sh" ]]; then
    echo "FATAL: lib/common.sh introuvable dans ${SCRIPT_DIR}/lib/" >&2
    echo "Assurez-vous de cloner le repo complet et non de télécharger le script seul." >&2
    echo "Bootstrap recommandé :" >&2
    echo "  bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/nickdesi/unbound-adguard-installer/main/setup.sh)\"" >&2
    exit 1
fi
source "${SCRIPT_DIR}/lib/common.sh"

# health_checks.sh est optionnel (dégradation gracieuse)
HEALTH_CHECKS_AVAILABLE=false
if [[ -f "${SCRIPT_DIR}/lib/health_checks.sh" ]]; then
    source "${SCRIPT_DIR}/lib/health_checks.sh"
    HEALTH_CHECKS_AVAILABLE=true
fi

# --- Global Constants ---
readonly SCRIPT_VERSION="4.1.0"
readonly UNBOUND_PORT=5335
readonly AGH_INSTALL_DIR="/opt/AdGuardHome"
readonly AGH_BINARY="${AGH_INSTALL_DIR}/AdGuardHome"
readonly AGH_YAML="${AGH_INSTALL_DIR}/AdGuardHome.yaml"
readonly VALID_UPSTREAMS=("cloudflare" "google" "adguard")
readonly ROOT_HINTS_FILE="/etc/unbound/root.hints"
readonly ROOT_HINTS_MAX_AGE_DAYS=30
readonly UNBOUND_CONF="/etc/unbound/unbound.conf"
readonly UNBOUND_CONF_NEW="/etc/unbound/unbound.conf.d/99-adguard-unbound-installer.conf"
readonly UNBOUND_TRUST_ANCHOR="/etc/unbound/root.key"
readonly DEFAULT_BENCHMARK_QUERIES=300
readonly UPDATE_REPO="nickdesi/unbound-adguard-installer"
readonly UPDATE_REF="main"

# Global State Variables (mutable)
INTERACTIVE=true
SELECTED_UPSTREAM="cloudflare"
UPSTREAM_EXPLICIT=false
DRY_RUN=false
CPU_CORES=1
RAM_MB=512
ALLOW_PROXMOX_HOST=false

# --- Version comparison helper ---
_version_ge() {
    [[ "$1" == "$2" ]] && return 0
    [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]
}

# --- Dry-run wrapper ---
# Usage: run_cmd <cmd> [args...]
run_cmd() {
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] $*"
    else
        "$@"
    fi
}

# Whiptail helper — disables ERR trap inside subshell (Cancel returns 1)
# Usage: var=$(whiptail_safe --title "..." --menu "..." ...) || return 1
whiptail_safe() {
    trap - ERR
    whiptail "$@" 3>&1 1>&2 2>&3
}

header_info() {
    clear
    cat <<"EOF"
    ___       __  ______                     __   __  __
   /   | ____/ / / ____/_  ______ __________/ /  / / / /___  ____ ___  ___
  / /| |/ __  / / / __/ / / / __ `/ ___/ __  /  / /_/ / __ \/ __ `__ \/ _ \
 / ___ / /_/ / / /_/ / /_/ / /_/ / /  / /_/ /  / __  / /_/ / / / / / /  __/
/_/  |_\__,_/  \____/\__,_/\__,_/_/   \__,_/  /_/ /_/\____/_/ /_/ /_/\___/
                                        & Unbound DNS Optimizer
EOF
    echo -e "                                        v${SCRIPT_VERSION}"
    echo -e "${BL}====================================================================${CL}"
    echo -e "${GN}   AdGuard Home + Unbound :: Installation & Tuning${CL}"
    echo -e "${BL}====================================================================${CL}"
    echo ""
}

# --- System Checks ---

sanitize_textbox_output() {
    tr '\r' '\n' \
        | sed -E $'s/\x1B\\[[0-9;?]*[ -/]*[@-~]//g; s/✓/[OK]/g; s/✗/[ERR]/g; s/⚠/[WARN]/g; s/ℹ/[INFO]/g' \
        | sed -E 's/[éèêëÉÈÊË]/e/g; s/[àâäÀÂÄ]/a/g; s/[ùûüÛÜ]/u/g; s/[ôöÔÖ]/o/g; s/[îïÎÏ]/i/g; s/[çÇ]/c/g' \
        | awk '
            function wrap(line, width, pos) {
                gsub(/[[:space:]]+$/, "", line)
                while (length(line) > width) {
                    pos = width
                    while (pos > 1 && substr(line, pos, 1) != " ") pos--
                    if (pos <= 1) pos = width
                    print substr(line, 1, pos)
                    line = substr(line, pos + 1)
                    sub(/^[[:space:]]+/, "", line)
                }
                print line
            }
            { wrap($0, 76) }
        '
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        msg_error "Ce script doit être exécuté en tant que root."
        exit 1
    fi
}

check_os() {
    if [[ -f /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        if [[ "$ID" != "alpine" ]]; then
            msg_error "OS non supporté: $ID (Alpine Linux requis)"
            exit 1
        fi
    else
        msg_error "Impossible de détecter l'OS."
        exit 1
    fi
}

is_proxmox_host() {
    [[ -d /etc/pve ]] || command -v pveversion &>/dev/null
}

is_lxc_container() {
    grep -qaE 'lxc|liblxc' /proc/1/environ /proc/1/cgroup 2>/dev/null \
        || grep -qa 'container=lxc' /proc/1/environ 2>/dev/null \
        || [[ -f /etc/alpine-release && -d /sys/fs/cgroup ]]
}

check_proxmox_target() {
    if is_proxmox_host && [[ "$ALLOW_PROXMOX_HOST" != "true" ]]; then
        msg_error "Hôte Proxmox détecté. Installez ce service dans un conteneur LXC Alpine, pas sur le nœud PVE."
        msg_error "Contournement non recommandé: --allow-proxmox-host"
        exit 1
    fi

    if is_lxc_container; then
        msg_ok "Environnement LXC détecté"
    else
        msg_warn "Aucun conteneur LXC détecté — script optimisé pour Proxmox LXC Alpine Linux."
    fi
}

check_dependencies() {
    local missing_cmds=() missing_pkgs=()
    local dep cmd pkg
    local deps=(
        "curl:curl" "wget:wget" "tar:tar" "jq:jq" "whiptail:newt"
        "openssl:openssl" "ss:iproute2" "awk:gawk" "sed:sed" "grep:grep"
    )

    for dep in "${deps[@]}"; do
        cmd="${dep%%:*}"
        pkg="${dep#*:}"
        command -v "$cmd" &>/dev/null || { missing_cmds+=("$cmd"); missing_pkgs+=("$pkg"); }
    done
    command -v dig &>/dev/null || { missing_cmds+=("dig"); missing_pkgs+=("bind-tools"); }
    if ! command -v python3 &>/dev/null; then
        missing_cmds+=("python3" "py3-yaml")
        missing_pkgs+=("python3" "py3-yaml")
    elif ! python3 -c "import yaml" &>/dev/null 2>&1; then
        missing_cmds+=("py3-yaml")
        missing_pkgs+=("py3-yaml")
    fi

    if [[ ${#missing_pkgs[@]} -gt 0 ]]; then
        msg_info "Installation des dépendances manquantes: ${missing_cmds[*]}"
        if [[ "$DRY_RUN" == "true" ]]; then
            echo "  [DRY-RUN] apk add --no-cache ${missing_pkgs[*]}"
            msg_ok "Dépendances simulées"
            return 0
        fi
        apk update -q &>/dev/null || true
        apk add --no-cache "${missing_pkgs[@]}" &>/dev/null
        msg_ok "Dépendances installées"
    fi
}

refresh_root_hints_if_needed() {
    local max_age_seconds=$((ROOT_HINTS_MAX_AGE_DAYS * 86400))
    local file_age=999999999

    [[ "$DRY_RUN" == "true" ]] && { echo "  [DRY-RUN] Vérification root hints"; return 0; }
    mkdir -p "$(dirname "$ROOT_HINTS_FILE")"

    if [[ -f "$ROOT_HINTS_FILE" ]]; then
        file_age=$(( $(date +%s) - $(stat -c %Y "$ROOT_HINTS_FILE" 2>/dev/null || echo 0) ))
    fi

    if (( file_age > max_age_seconds )); then
        msg_info "Mise à jour root hints (cache ${ROOT_HINTS_MAX_AGE_DAYS}j)"
        if download_with_retry "https://www.internic.net/domain/named.cache" "$ROOT_HINTS_FILE" 3 >/dev/null; then
            msg_ok "Root hints à jour"
        else
            msg_warn "Root hints non mis à jour"
        fi
    fi
}

repair_unbound_trust_anchor() {
    [[ "$DRY_RUN" == "true" ]] && { echo "  [DRY-RUN] Réparation trust anchor DNSSEC"; return 0; }

    msg_warn "Réparation de la trust anchor DNSSEC Unbound"

    local conf_file external_anchor=false
    for conf_file in /etc/unbound/unbound.conf /etc/unbound/unbound.conf.d/*.conf; do
        [[ -f "$conf_file" && "$conf_file" != "$UNBOUND_CONF_NEW" ]] || continue
        if grep -qE '^[[:space:]]*auto-trust-anchor-file:[[:space:]]' "$conf_file"; then
            external_anchor=true
            break
        fi
    done

    if [[ "$external_anchor" == "true" ]] && grep -qE '^[[:space:]]*auto-trust-anchor-file:[[:space:]]' "$UNBOUND_CONF_NEW" 2>/dev/null; then
        cp -a "$UNBOUND_CONF_NEW" "${UNBOUND_CONF_NEW}.backup.$(date +%s)" 2>/dev/null || true
        sed -i -E 's/^([[:space:]]*auto-trust-anchor-file:[[:space:]].*)/# disabled by unbound-adguard-installer: \1/' "$UNBOUND_CONF_NEW" 2>/dev/null || true
        msg_warn "Directive DNSSEC dupliquée désactivée dans la configuration du script"
    fi

    mkdir -p "$(dirname "$UNBOUND_TRUST_ANCHOR")"
    if [[ -f "$UNBOUND_TRUST_ANCHOR" ]]; then
        cp -a "$UNBOUND_TRUST_ANCHOR" "${UNBOUND_TRUST_ANCHOR}.backup.$(date +%s)"
    fi
    rm -f "$UNBOUND_TRUST_ANCHOR"

    if command -v unbound-anchor &>/dev/null; then
        unbound-anchor -a "$UNBOUND_TRUST_ANCHOR" &>/dev/null || true
        if [[ -s "$UNBOUND_TRUST_ANCHOR" ]]; then
            chown unbound:unbound "$UNBOUND_TRUST_ANCHOR" 2>/dev/null || true
            chmod 644 "$UNBOUND_TRUST_ANCHOR" 2>/dev/null || true
            msg_ok "Trust anchor DNSSEC régénérée"
            rc-service unbound restart &>/dev/null || true
            return 0
        fi
    fi

    if [[ -s /usr/share/dns/root.key ]]; then
        cp /usr/share/dns/root.key "$UNBOUND_TRUST_ANCHOR"
        chown unbound:unbound "$UNBOUND_TRUST_ANCHOR" 2>/dev/null || true
        chmod 644 "$UNBOUND_TRUST_ANCHOR" 2>/dev/null || true
        msg_ok "Trust anchor DNSSEC restaurée depuis /usr/share/dns/root.key"
        rc-service unbound restart &>/dev/null || true
        return 0
    fi

    msg_warn "Trust anchor DNSSEC non régénérée automatiquement"
    return 1
}

# --- Upstream Validation ---

validate_upstream() {
    local up="$1"
    local valid
    for valid in "${VALID_UPSTREAMS[@]}"; do
        [[ "$up" == "$valid" ]] && return 0
    done
    msg_error "Upstream invalide: '$up'. Valeurs acceptées: ${VALID_UPSTREAMS[*]}"
    return 1
}

# --- Auto-select fastest upstream by latency ---
# Usage: auto_benchmark_upstream
auto_benchmark_upstream() {
    local fastest="" best_ms=99999 ms name
    local -A UPSTREAM_MAP=(
        [cloudflare]="1.1.1.1"
        [google]="8.8.8.8"
        [adguard]="94.140.14.14"
    )
    local -A UPSTREAM_DISPLAY=(
        [cloudflare]="Cloudflare"
        [google]="Google"
        [adguard]="AdGuard"
    )
    msg_info "Benchmark DNS UDP sur le port 53 (5 mesures par fournisseur DoT)..."
    # Probe tous les upstreams en parallèle (1 job par upstream) pour
    # diviser le temps mural par ~3 au lieu de sonder séquentiellement.
    local tmp_dir
    if ! tmp_dir=$(mktemp -d); then
        msg_error "Impossible de préparer le benchmark DNS."
        return 1
    fi
    for name in "${!UPSTREAM_MAP[@]}"; do
        local ip="${UPSTREAM_MAP[$name]}"
        (
            local times=() ok=0 sample tstart elapsed
            for sample in 1 2 3 4 5; do
                tstart=$(date +%s%N)
                if dig @"$ip" google.com +short +tries=1 +timeout=2 &>/dev/null; then
                    elapsed=$(( ($(date +%s%N) - tstart) / 1000000 ))
                    times+=("$elapsed")
                    ((++ok))
                fi
            done
            if (( ok > 0 )); then
                printf '%s\n' "${times[*]}" > "${tmp_dir}/${name}.times"
            else
                printf 'fail\n' > "${tmp_dir}/${name}.times"
            fi
        ) &
    done
    wait

    for name in "${!UPSTREAM_MAP[@]}"; do
        local ip="${UPSTREAM_MAP[$name]}"
        local res
        if [[ ! -f "${tmp_dir}/${name}.times" ]]; then
            msg_warn "  ${UPSTREAM_DISPLAY[$name]} (${ip}) → résultat indisponible"
            continue
        fi
        res=$(< "${tmp_dir}/${name}.times")
        if [[ "$res" == "fail" || -z "$res" ]]; then
            msg_warn "  ${UPSTREAM_DISPLAY[$name]} (${ip}) → timeout"
            continue
        fi

        local -a times=()
        read -ra times <<< "$res"
        local sorted=()
        mapfile -t sorted < <(printf '%s\n' "${times[@]}" | sort -n)
        local count=${#sorted[@]}
        local sum=0 t avg median p95
        for t in "${sorted[@]}"; do sum=$((sum + t)); done
        avg=$((sum / count))
        median="${sorted[$((count/2))]}"
        p95="${sorted[$(( (count * 95) / 100 ))]}"

        if (( p95 < best_ms )); then
            best_ms=$p95; fastest=$name
        fi
        msg_ok "  ${UPSTREAM_DISPLAY[$name]} (${ip}) → avg ${avg}ms | p50 ${median}ms | p95 ${p95}ms"
    done
    rm -rf "$tmp_dir"

    if [[ -n "$fastest" && "$best_ms" -lt 99999 ]]; then
        SELECTED_UPSTREAM="$fastest"
        msg_ok "Upstream sélectionné: ${UPSTREAM_DISPLAY[$fastest]} (p95 ${best_ms}ms)"
    else
        msg_error "Benchmark échoué : aucun fournisseur sélectionné."
        return 1
    fi
    log "Auto-upstream: ${SELECTED_UPSTREAM} (${best_ms}ms p95)"
}

# --- Network Optimization (Sysctl) ---

apply_sysctl_tuning() {
    msg_info "Application des optimisations réseau (sysctl)"
    local SYSCTL_CONF="/etc/sysctl.d/99-dns-optimization.conf"
    if [[ -e "$SYSCTL_CONF" || -L "$SYSCTL_CONF" ]]; then
        if [[ ! -f "$SYSCTL_CONF" ]]; then
            msg_error "Configuration sysctl inaccessible : $SYSCTL_CONF"
            return 1
        fi
        if [[ "$DRY_RUN" == "true" ]]; then
            msg_ok "[DRY-RUN] Configuration sysctl existante conservée"
        elif sysctl -p "$SYSCTL_CONF" &>/dev/null; then
            msg_ok "Configuration sysctl existante conservée et appliquée"
        else
            msg_warn "Configuration sysctl conservée, application partielle"
        fi
        return 0
    fi
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] Écriture de $SYSCTL_CONF"
        return 0
    fi
    modprobe tcp_bbr 2>/dev/null || true
    local congestion="bbr"
    if ! sysctl -q net.ipv4.tcp_congestion_control &>/dev/null 2>&1 || \
       ! echo "bbr" | tee /proc/sys/net/ipv4/tcp_congestion_control &>/dev/null 2>&1; then
        congestion="cubic"
        msg_warn "BBR indisponible, fallback sur cubic"
    fi

    # Taille des buffers par profil RAM (tenant compte d'AdGuard sur le LXC)
    get_system_resources
    local buf_low buf_high backlog
    if (( RAM_MB >= 8192 )); then
        buf_low=16777216; buf_high=33554432; backlog=250000
    elif (( RAM_MB >= 4096 )); then
        buf_low=16777216; buf_high=33554432; backlog=150000
    elif (( RAM_MB >= 2048 )); then
        buf_low=8388608; buf_high=16777216; backlog=100000
    elif (( RAM_MB >= 1024 )); then
        buf_low=4194304; buf_high=8388608; backlog=75000
    else
        buf_low=2097152; buf_high=4194304; backlog=50000
    fi

    # Active fq qdisc pour BBR si dispo (nécessite sch_fq)
    local qdisc="pfifo_fast"
    if lsmod 2>/dev/null | grep -q sch_fq || modprobe sch_fq 2>/dev/null; then
        qdisc="fq"
    fi

    if ! cat > "$SYSCTL_CONF" <<EOF
# Optimisations DNS avancées (Généré par Installer v${SCRIPT_VERSION})
# Profil RAM: ${RAM_MB}MB — AdGuard Home + Unbound cohabitent

# --- Buffers réseau adaptatifs ---
net.core.rmem_max = ${buf_high}
net.core.wmem_max = ${buf_high}
net.core.rmem_default = ${buf_low}
net.core.wmem_default = ${buf_low}
net.core.netdev_max_backlog = ${backlog}
net.core.netdev_budget = 50000
net.core.netdev_budget_usecs = 5000
net.core.optmem_max = 65536
net.core.somaxconn = 4096

# --- UDP / DNS ---
net.ipv4.udp_mem = 65536 131072 262144
net.ipv4.udp_rmem_min = 8192
net.ipv4.udp_wmem_min = 8192
net.ipv4.ip_local_port_range = 1024 65535

# --- TCP per-socket memory ---
net.ipv4.tcp_rmem = 4096 87380 ${buf_high}
net.ipv4.tcp_wmem = 4096 65536 ${buf_high}

# --- TCP tuning avancé ---
net.ipv4.tcp_congestion_control = ${congestion}
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_mem = 65536 131072 262144
# DoT : lower latency en évitant le buffering côté application
net.ipv4.tcp_notsent_lowat = 131072
# Path MTU discovery pour éviter fragmentation
net.ipv4.tcp_mtu_probing = 1
# SACK activé pour une reprise rapide sur perte des connexions DoT persistantes
net.ipv4.tcp_sack = 1
# Réduit le temps entre retransmissions DNS
net.ipv4.tcp_syn_retries = 3
net.ipv4.tcp_synack_retries = 2

# --- ICMP / Sécurité ---
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.icmp_echo_ignore_all = 0
net.ipv4.conf.all.rp_filter = 1

# --- BBR / FQ cohabitation ---
net.core.default_qdisc = ${qdisc}
EOF
    then
        msg_error "Impossible d'écrire la configuration sysctl : $SYSCTL_CONF"
        return 1
    fi
    if sysctl -p "$SYSCTL_CONF" &>/dev/null; then
        msg_ok "Optimisations sysctl avancées appliquées (profil ${RAM_MB}MB, qdisc: ${qdisc})"
    else
        msg_warn "Optimisations sysctl partiellement appliquées (LXC non-privilégié ?)"
    fi
}

# --- Unbound Logic & Calculation ---

get_cgroup_cpu_limit() {
    local quota period cpuset cpus
    if [[ -r /sys/fs/cgroup/cpu.max ]]; then
        read -r quota period < /sys/fs/cgroup/cpu.max || true
        if [[ "$quota" =~ ^[0-9]+$ && "$period" =~ ^[0-9]+$ && $period -gt 0 ]]; then
            cpus=$(( (quota + period - 1) / period ))
            (( cpus > 0 )) && echo "$cpus" && return 0
        fi
    elif [[ -r /sys/fs/cgroup/cpu/cpu.cfs_quota_us && -r /sys/fs/cgroup/cpu/cpu.cfs_period_us ]]; then
        quota=$(< /sys/fs/cgroup/cpu/cpu.cfs_quota_us)
        period=$(< /sys/fs/cgroup/cpu/cpu.cfs_period_us)
        if [[ "$quota" =~ ^[0-9]+$ && "$period" =~ ^[0-9]+$ && $quota -gt 0 && $period -gt 0 ]]; then
            cpus=$(( (quota + period - 1) / period ))
            (( cpus > 0 )) && echo "$cpus" && return 0
        fi
    fi

    for cpuset in /sys/fs/cgroup/cpuset.cpus.effective /sys/fs/cgroup/cpuset/cpuset.cpus; do
        [[ -r "$cpuset" ]] || continue
        count_cpuset_cpus "$(< "$cpuset")" && return 0
    done

    return 1
}

get_cgroup_ram_limit_mb() {
    local limit
    for limit in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
        [[ -r "$limit" ]] || continue
        limit=$(< "$limit")
        [[ "$limit" =~ ^[0-9]+$ ]] || continue
        (( limit > 0 && limit < 9000000000000000000 )) || continue
        echo $(( limit / 1024 / 1024 ))
        return 0
    done
    return 1
}

# Détection de connectivité IPv6. Si absent, on désactive do-ip6 et on
# préfère IPv4 pour éviter les timeouts de résolution sur les forwarders.
has_ipv6_connectivity() {
    [[ -d /proc/sys/net/ipv6 ]] || return 1
    ip -6 route show 2>/dev/null | grep -q default || return 1
    ip -6 addr show 2>/dev/null | grep -qE 'inet6 [23][0-9a-fA-F]' || return 1
    return 0
}

_RESOURCES_CACHED=false
get_system_resources() {
    [[ "$_RESOURCES_CACHED" == "true" ]] && return 0
    local detected_cpu detected_ram cgroup_cpu cgroup_ram

    detected_cpu=$(nproc 2>/dev/null || nproc --all 2>/dev/null || echo 1)
    [[ "$detected_cpu" =~ ^[0-9]+$ ]] || detected_cpu=1
    if cgroup_cpu=$(get_cgroup_cpu_limit); then
        (( cgroup_cpu > 0 && cgroup_cpu < detected_cpu )) && detected_cpu=$cgroup_cpu
    fi
    CPU_CORES=$detected_cpu

    detected_ram=$(awk '/MemTotal/ {printf "%.0f", $2/1024}' /proc/meminfo)
    [[ "$detected_ram" =~ ^[0-9]+$ ]] || detected_ram=512
    if cgroup_ram=$(get_cgroup_ram_limit_mb); then
        (( cgroup_ram >= 64 && cgroup_ram < detected_ram )) && detected_ram=$cgroup_ram
    fi
    RAM_MB=$detected_ram
    _RESOURCES_CACHED=true
}

calculate_optimized_settings() {
    get_system_resources

    if [[ "$INTERACTIVE" == "true" ]]; then
        if ! whiptail --title " System Resources " --yesno \
            "Detected: ${CPU_CORES} CPU core(s), ${RAM_MB} MB RAM.\n\nUse these hardware values for automatic tuning?" 10 60; then
            local user_cpu user_ram
            if user_cpu=$(whiptail_safe --inputbox "Number of CPU cores:" 8 40 "$CPU_CORES"); then
                if [[ "$user_cpu" =~ ^[0-9]+$ ]] && (( user_cpu > 0 && user_cpu <= 256 )); then
                    CPU_CORES=$user_cpu
                else
                    msg_warn "Invalid CPU value. Keeping detected value ($CPU_CORES)."
                fi
            fi
            if user_ram=$(whiptail_safe --inputbox "RAM in MB:" 8 40 "$RAM_MB"); then
                if [[ "$user_ram" =~ ^[0-9]+$ ]] && (( user_ram >= 64 && user_ram <= 1048576 )); then
                    RAM_MB=$user_ram
                else
                    msg_warn "Invalid RAM value. Keeping detected value ($RAM_MB)."
                fi
            fi
        fi
    fi

    # Unbound partage le LXC avec AdGuard Home : on réserve au moins
    # 1 cœur pour AdGuard + le système, puis on adapte à la RAM.
    NUM_THREADS=$CPU_CORES
    if (( CPU_CORES > 1 )); then
        NUM_THREADS=$(( CPU_CORES - 1 ))
    fi
    if (( RAM_MB <= 1024 && NUM_THREADS > 1 )); then
        NUM_THREADS=1
    elif (( RAM_MB < 2048 && NUM_THREADS > 2 )); then
        NUM_THREADS=2
    elif (( RAM_MB < 4096 && NUM_THREADS > 4 )); then
        NUM_THREADS=4
    elif (( NUM_THREADS > 16 )); then
        NUM_THREADS=16
    fi

    CACHE_SLABS=$(get_power_of_two "$NUM_THREADS")
    (( CACHE_SLABS < 1 )) && CACHE_SLABS=1

    local reserve_mb cache_budget_mb rrset_mb msg_mb key_mb neg_mb
    # Réserver plus de RAM pour AdGuard Home (même LXC). Minimum 256 MB,
    # jusqu'à 2 GB sur les gros conteneurs pour laisser de la marge.
    reserve_mb=$(( RAM_MB / 3 ))
    (( reserve_mb < 256 )) && reserve_mb=256
    (( reserve_mb > 2048 )) && reserve_mb=2048

    cache_budget_mb=$(( RAM_MB - reserve_mb ))
    (( cache_budget_mb < 96 )) && cache_budget_mb=96
    local max_cache=$(( RAM_MB / 2 ))
    (( max_cache > 12288 )) && max_cache=12288
    (( cache_budget_mb > max_cache )) && cache_budget_mb=$max_cache

    rrset_mb=$(( (cache_budget_mb * 2) / 3 ))
    (( rrset_mb < 64 )) && rrset_mb=64
    msg_mb=$(( rrset_mb / 2 ))
    (( msg_mb < 32 )) && msg_mb=32

    key_mb=$(( rrset_mb / 8 ))
    (( key_mb < 8 )) && key_mb=8
    (( key_mb > 256 )) && key_mb=256

    neg_mb=$(( msg_mb / 4 ))
    (( neg_mb < 8 )) && neg_mb=8
    (( neg_mb > 256 )) && neg_mb=256

    RRSET_CACHE_SIZE="${rrset_mb}m"
    MSG_CACHE_SIZE="${msg_mb}m"
    KEY_CACHE_SIZE="${key_mb}m"
    NEG_CACHE_SIZE="${neg_mb}m"

    # Buffers UDP plus généreux mais proportionnés à la RAM partagée.
    if (( RAM_MB < 1536 )); then
        SO_RCVBUF="1m"; SO_SNDBUF="1m"
    elif (( RAM_MB < 4096 )); then
        SO_RCVBUF="4m"; SO_SNDBUF="4m"
    else
        local buf_mb=$(( NUM_THREADS * 4 ))
        if (( buf_mb < 4 )); then buf_mb=4; fi
        if (( buf_mb > 16 )); then buf_mb=16; fi
        SO_RCVBUF="${buf_mb}m"; SO_SNDBUF="${buf_mb}m"
    fi

    INFRA_HOSTS=$(( 10000 + (RAM_MB * 12) + (NUM_THREADS * 1000) ))
    (( INFRA_HOSTS > 200000 )) && INFRA_HOSTS=200000

    # outgoing-range: Unbound recommande "a very large value". On sature
    # jusqu'à 16k FD mais on ne dépasse jamais la moitié des ports locaux.
    local sys_ports_high
    sys_ports_high=$(sysctl -n net.ipv4.ip_local_port_range 2>/dev/null | awk '{print $2}' || echo 65535)
    OUTGOING_RANGE=$(( 512 + (NUM_THREADS * 256) + (RAM_MB / 8) ))
    (( OUTGOING_RANGE < 512 )) && OUTGOING_RANGE=512
    (( OUTGOING_RANGE > sys_ports_high / 2 )) && OUTGOING_RANGE=$(( sys_ports_high / 2 ))
    (( OUTGOING_RANGE > 16384 )) && OUTGOING_RANGE=16384

    QUERIES_PER_THREAD=$(( 512 + (RAM_MB / (NUM_THREADS * 4)) ))
    (( QUERIES_PER_THREAD < 512 )) && QUERIES_PER_THREAD=512
    (( QUERIES_PER_THREAD > 4096 )) && QUERIES_PER_THREAD=4096

    EDNS_BUFFER=1232

    # TTLs: cache équilibré pour combiner hit ratio élevé et bascules CDN/DDNS rapides.
    # prefetch + serve-expired (client-timeout=0) garantissent une latence quasi nulle
    # sans figer d'anciennes IP pendant 1 heure.
    CACHE_MIN_TTL=60
    CACHE_MAX_TTL=86400
    CACHE_MAX_NEGATIVE_TTL=60
    CACHE_MIN_NEGATIVE_TTL=0
    SERVE_EXPIRED_TTL=$(( 86400 * 2 ))
    SERVE_EXPIRED_REPLY_TTL=10
    SERVE_EXPIRED_CLIENT_TIMEOUT=0

    # --- Target fetch policy & infra ---
    # Plus agressif en multi-thread pour préchauffer plus de branches.
    if (( NUM_THREADS <= 1 )); then
        TARGET_FETCH_POLICY='"2 0 0 0 0 0"'
    else
        TARGET_FETCH_POLICY='"3 1 1 0 0 0"'
    fi

    INFRA_HOST_TTL=300
    INFRA_CACHE_MIN_RTT=100

    # Plancher à 200ms (recommandation NLnet Labs) pour ne pas dropper les handshakes DoT
    JOSTLE_TIMEOUT=$(( 200 + (NUM_THREADS * 30) + (RAM_MB / 512) ))
    (( JOSTLE_TIMEOUT < 200 )) && JOSTLE_TIMEOUT=200
    (( JOSTLE_TIMEOUT > 500 )) && JOSTLE_TIMEOUT=500

    if (( RAM_MB >= 4096 )); then
        UNWANTED_REPLY_THRESHOLD=100000
    elif (( RAM_MB >= 1024 )); then
        UNWANTED_REPLY_THRESHOLD=50000
    else
        UNWANTED_REPLY_THRESHOLD=10000
    fi

    if (( NUM_THREADS <= 1 )); then
        INCOMING_NUM_TCP=5; OUTGOING_NUM_TCP=10; RATELIMIT_VAL=200
    elif (( NUM_THREADS <= 3 )); then
        INCOMING_NUM_TCP=10; OUTGOING_NUM_TCP=20; RATELIMIT_VAL=500
    else
        INCOMING_NUM_TCP=20; OUTGOING_NUM_TCP=40; RATELIMIT_VAL=1000
    fi

    AGGRESSIVE_NSEC="yes"
    (( RAM_MB < 1024 )) && AGGRESSIVE_NSEC="no"

    SO_REUSEPORT="yes"
    (( NUM_THREADS == 1 )) && SO_REUSEPORT="no"

    # --- Qname minimisation: désactivée avec forwarders DoT ---
    # Unbound forward tout au resolver upstream qui fait déjà la récursion
    # complète. qname-minimisation ajoute des allers-retours inutiles car
    # le forwarder ne reçoit que le sous-domaine minimum. Désactivé pour
    # maximiser la latence et la compatibilité (certains forwarders DoT
    # répondent FORMERR sur les qnames minimisés).
    QNAME_MINIMISATION="no"

    # --- Réseau avancé ---
    # delay-close: évite les rebonds de paquets UDP retardataires contre
    # un port fermé, ce qui gonfle les compteurs unwanted-reply.
    DELAY_CLOSE=2000
    # sock-queue-timeout: dropper les requêtes UDP > 3s dans le buffer
    # socket. Évite l'accumulation de requêtes obsolètes après un downtime.
    SOCK_QUEUE_TIMEOUT=3
    # tcp-reuse-timeout: garder les connexions TCP DoT ouvertes 30s pour
    # réduire le handshake TLS coûteux sur les forwarders.
    TCP_REUSE_TIMEOUT=30000
    # max-reuse-tcp-queries: 500 requêtes max par connexion TCP réutilisée
    # avant rotation pour éviter les stale connections.
    MAX_REUSE_TCP_QUERIES=500

    # --- DNSSEC ---
    VAL_BOGUS_TTL=60
}

# --- Cache Unbound en tmpfs ---
# Monte /var/lib/unbound en tmpfs pour éviter I/O disque sur le cache dump.
# Persiste le dump sur disque et recharge au démarrage via cron périodique.
setup_unbound_tmpfs() {
    local min_ram=1024
    local tmpfs_size
    get_system_resources
    if (( RAM_MB < min_ram )); then
        msg_info "tmpfs cache désactivé (< ${min_ram}MB RAM)"
        return 0
    fi
    # Taille tmpfs : 10% RAM, entre 16M et 256M
    tmpfs_size=$(( RAM_MB / 10 ))
    (( tmpfs_size < 16 )) && tmpfs_size=16
    (( tmpfs_size > 256 )) && tmpfs_size=256

    msg_info "Configuration tmpfs pour /var/lib/unbound (${tmpfs_size}M)..."
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] mount -t tmpfs -o size=${tmpfs_size}M tmpfs /var/lib/unbound"
        return 0
    fi

    local mounted=false existing_content newline_count fstab_backup="" fstab_candidate=""
    if mountpoint -q /var/lib/unbound 2>/dev/null; then
        mounted=true
    else
        if ! existing_content=$(ls -A /var/lib/unbound); then
            msg_error "Impossible de vérifier les données Unbound existantes"
            return 1
        fi
        if [[ -n "$existing_content" ]]; then
            msg_warn "tmpfs non monté : /var/lib/unbound contient déjà des données"
            return 0
        fi
    fi

    local fstab_entry="tmpfs  /var/lib/unbound  tmpfs  defaults,size=${tmpfs_size}M,noatime,nodiratime,mode=755,uid=unbound,gid=unbound  0  0"
    if ! grep -qs "/var/lib/unbound" /etc/fstab; then
        if [[ -L /etc/fstab ]]; then
            msg_error "Lien symbolique /etc/fstab non modifié automatiquement"
            return 1
        fi
        if [[ -e /etc/fstab && ! -f /etc/fstab ]]; then
            msg_error "Fichier /etc/fstab inaccessible"
            return 1
        fi
        if [[ -f /etc/fstab ]]; then
            if ! fstab_backup=$(mktemp /etc/fstab.backup.XXXXXX); then
                msg_error "Impossible de sauvegarder /etc/fstab"
                return 1
            fi
            if ! cp -p /etc/fstab "$fstab_backup"; then
                rm -f "$fstab_backup"
                msg_error "Échec de la sauvegarde de /etc/fstab"
                return 1
            fi
        fi
        if ! fstab_candidate=$(mktemp /etc/fstab.candidate.XXXXXX); then
            msg_error "Impossible de préparer /etc/fstab"
            return 1
        fi
        if [[ -n "$fstab_backup" ]]; then
            if ! cp -p "$fstab_backup" "$fstab_candidate"; then
                rm -f "$fstab_candidate"
                msg_error "Impossible de préparer /etc/fstab"
                return 1
            fi
        elif ! chmod 644 "$fstab_candidate"; then
            rm -f "$fstab_candidate"
            msg_error "Impossible de préparer /etc/fstab"
            return 1
        fi
        if [[ -s "$fstab_candidate" ]]; then
            if ! newline_count=$(tail -c 1 "$fstab_candidate" | wc -l); then
                rm -f "$fstab_candidate"
                msg_error "Impossible de lire la fin de /etc/fstab"
                return 1
            fi
            if (( newline_count == 0 )) && ! printf '\n' >> "$fstab_candidate"; then
                rm -f "$fstab_candidate"
                msg_error "Impossible de préparer l'entrée tmpfs"
                return 1
            fi
        fi
        if ! printf '%s\n' "$fstab_entry" >> "$fstab_candidate"; then
            rm -f "$fstab_candidate"
            msg_error "Impossible d'écrire l'entrée tmpfs"
            return 1
        fi
    fi

    local dump_file="/var/lib/unbound/cache.dump"
    local dump_backup="/var/lib/unbound/cache.dump.persist"
    if [[ -f "$dump_file" ]] && ! cp -a "$dump_file" "$dump_backup"; then
        msg_warn "Impossible de sauvegarder le cache Unbound"
    fi

    if [[ "$mounted" == "false" ]]; then
        if mount -t tmpfs -o "size=${tmpfs_size}M,noatime,nodiratime,mode=755,uid=unbound,gid=unbound" tmpfs /var/lib/unbound 2>/dev/null; then
            msg_ok "tmpfs monté sur /var/lib/unbound (${tmpfs_size}M)"
        else
            [[ -z "$fstab_candidate" ]] || rm -f "$fstab_candidate"
            msg_warn "Impossible de monter tmpfs (LXC non-privilégié ?) — fallback disque"
            return 0
        fi
    else
        msg_ok "tmpfs déjà actif sur /var/lib/unbound"
    fi

    if [[ -f "$dump_backup" ]] && ! cp -a "$dump_backup" "$dump_file"; then
        msg_warn "Impossible de restaurer le cache Unbound"
    fi

    if [[ -n "$fstab_candidate" ]]; then
        if [[ -n "$fstab_backup" ]] && ! cmp -s /etc/fstab "$fstab_backup"; then
            rm -f "$fstab_candidate"
            msg_error "/etc/fstab a changé pendant la préparation"
            return 1
        fi
        if [[ -z "$fstab_backup" && ( -e /etc/fstab || -L /etc/fstab ) ]]; then
            rm -f "$fstab_candidate"
            msg_error "/etc/fstab a été créé pendant la préparation"
            return 1
        fi
        if ! mv "$fstab_candidate" /etc/fstab; then
            rm -f "$fstab_candidate"
            msg_error "Impossible d'appliquer l'entrée tmpfs"
            return 1
        fi
        msg_ok "Entrée fstab ajoutée pour /var/lib/unbound"
    fi

    # Crée la tâche cron périodique Alpine (/etc/periodic/hourly)
    if ! mkdir -p /etc/periodic/hourly; then
        msg_error "Impossible de préparer la tâche périodique Unbound"
        return 1
    fi
    local cron_script="/etc/periodic/hourly/unbound-cache-persist"
    local cron_content
    cron_content=$(cat <<'CRONEOF'
#!/bin/sh
# Sauvegarde périodique du cache Unbound hors tmpfs (unbound-adguard-installer)
if rc-service unbound status >/dev/null 2>&1 && command -v unbound-control >/dev/null; then
    mkdir -p /var/cache/unbound && \
    /usr/sbin/unbound-control -s 127.0.0.1@8953 dump_cache > /var/lib/unbound/cache.dump 2>/dev/null && \
    cp /var/lib/unbound/cache.dump /var/cache/unbound/cache.dump.tmp 2>/dev/null && \
    mv /var/cache/unbound/cache.dump.tmp /var/cache/unbound/cache.dump 2>/dev/null
fi
CRONEOF
)
    if [[ -e "$cron_script" || -L "$cron_script" ]]; then
        if [[ ! -f "$cron_script" ]]; then
            msg_error "Tâche cache inaccessible : $cron_script"
            return 1
        fi
        msg_ok "Tâche périodique existante conservée"
    else
        atomic_write "$cron_script" "$cron_content" || return 1
        chmod +x "$cron_script" || return 1
        msg_ok "Persistance périodique du cache configurée"
    fi
}

# --- OpenRC & Resource Limits Tuning pour Unbound sur Alpine ---
setup_unbound_openrc_tuning() {
    get_system_resources
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] OpenRC limits: rc_ulimit=\"-n 65536 -u 4096\" + supervise-daemon (Unbound & AdGuardHome)"
        return 0
    fi

    if ! mkdir -p /etc/conf.d; then
        msg_error "Impossible de préparer la configuration OpenRC"
        return 1
    fi
    if [[ -e /etc/conf.d/unbound || -L /etc/conf.d/unbound ]]; then
        [[ -f /etc/conf.d/unbound ]] || { msg_error "Configuration OpenRC inaccessible"; return 1; }
        msg_info "Configuration OpenRC existante conservée"
    else
        if ! cat > /etc/conf.d/unbound <<'EOF'
# /etc/conf.d/unbound - Optimisations AdGuard Home + Unbound Installer
# Limites fichiers ouverts et processus
rc_ulimit="-n 65536 -u 4096"
# Supervision automatique (redémarrage en cas de crash/OOM)
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
EOF
        then
            msg_error "Impossible d'écrire la configuration OpenRC"
            return 1
        fi
    fi

    if [[ -e /etc/conf.d/AdGuardHome || -L /etc/conf.d/AdGuardHome ]]; then
        [[ -f /etc/conf.d/AdGuardHome ]] || { msg_error "Configuration OpenRC AdGuardHome inaccessible"; return 1; }
        msg_info "Configuration OpenRC AdGuardHome existante conservée"
    else
        if ! cat > /etc/conf.d/AdGuardHome <<'EOF'
# /etc/conf.d/AdGuardHome - Supervision automatique (unbound-adguard-installer)
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
EOF
        then
            msg_error "Impossible d'écrire la configuration OpenRC AdGuardHome"
            return 1
        fi
    fi

    if ! mkdir -p /etc/security/limits.d; then
        msg_error "Impossible de préparer les limites Unbound"
        return 1
    fi
    if [[ -e /etc/security/limits.d/99-unbound.conf || -L /etc/security/limits.d/99-unbound.conf ]]; then
        [[ -f /etc/security/limits.d/99-unbound.conf ]] || { msg_error "Limites Unbound inaccessibles"; return 1; }
        msg_info "Limites Unbound existantes conservées"
    else
        if ! cat > /etc/security/limits.d/99-unbound.conf <<'EOF'
unbound soft nofile 65536
unbound hard nofile 65536
unbound soft nproc 4096
unbound hard nproc 4096
EOF
        then
            msg_error "Impossible d'écrire les limites Unbound"
            return 1
        fi
    fi

    msg_ok "Configuration OpenRC et limites conservées ou initialisées"
}

install_unbound() {
    local requested_upstream="${1:-}"
    local existing_config=false
    [[ -f "$UNBOUND_CONF" || -f "$UNBOUND_CONF_NEW" ]] && existing_config=true

    if ! apk info -e unbound &>/dev/null; then
        msg_info "Installation du paquet Unbound"
        if ! run_cmd apk add --no-cache unbound ca-certificates bind-tools &>/dev/null; then
            msg_error "Échec de l'installation du paquet Unbound"
            return 1
        fi
        msg_ok "Unbound installé"
    else
        msg_ok "Paquet Unbound déjà présent"
    fi

    calculate_optimized_settings

    if [[ "$existing_config" == "true" ]]; then
        msg_info "Configuration Unbound existante conservée"
        preserve_unbound_configuration "$requested_upstream" || return 1
        setup_unbound_tmpfs || return 1
        setup_unbound_openrc_tuning || return 1
        prewarm_unbound_cache || return 1
        return 0
    fi

    if [[ -f "/etc/unbound/unbound.conf" ]]; then
        run_cmd mv "/etc/unbound/unbound.conf" "/etc/unbound/unbound.conf.backup.$(date +%s)"
    fi

    local anchor_directive="    auto-trust-anchor-file: \"${UNBOUND_TRUST_ANCHOR}\""
    local conf_file
    for conf_file in /etc/unbound/unbound.conf.d/*.conf; do
        [[ -f "$conf_file" && "$conf_file" != "$UNBOUND_CONF_NEW" ]] || continue
        if grep -qE '^[[:space:]]*auto-trust-anchor-file:[[:space:]]' "$conf_file"; then
            anchor_directive="    # auto-trust-anchor-file fourni par la configuration Unbound existante"
            break
        fi
    done

    local UNBOUND_VER
    UNBOUND_VER="$(unbound -V 2>/dev/null | awk 'NR==1{sub(/.*Version /,"");print}')"

    local _ADVANCED_DIRECTIVES=""
    if [[ -n "$UNBOUND_VER" ]] && _version_ge "$UNBOUND_VER" "1.21.0"; then
        _ADVANCED_DIRECTIVES=$'\n    # --- Directives avancees (Unbound '"${UNBOUND_VER}"') ---\n    tcp-idle-timeout: 300\n    edns-tcp-keepalive-timeout: 12000\n    val-clean-additional: yes\n    forward-no-aaaa: yes'
    elif [[ -n "$UNBOUND_VER" ]] && _version_ge "$UNBOUND_VER" "1.19.0"; then
        _ADVANCED_DIRECTIVES=$'\n    # --- Directives avancees (Unbound '"${UNBOUND_VER}"') ---\n    do-tcp-keepalive: yes\n    tcp-idle-timeout: 300\n    edns-tcp-keepalive-timeout: 12000\n    val-clean-additional: yes\n    forward-no-aaaa: yes'
    elif [[ -n "$UNBOUND_VER" ]]; then
        _ADVANCED_DIRECTIVES=$'\n    # --- Directives avancees (Unbound '"${UNBOUND_VER}"') ---\n    tcp-idle-timeout: 300'
    fi

    local _UPSTREAM_LINES _UPSTREAM_BACKUP
    case "$SELECTED_UPSTREAM" in
        cloudflare)
            _UPSTREAM_LINES=$'    forward-addr: 1.1.1.1@853#cloudflare-dns.com\n    forward-addr: 1.0.0.1@853#cloudflare-dns.com'
            _UPSTREAM_BACKUP=""
            ;;
        google)
            _UPSTREAM_LINES=$'    forward-addr: 8.8.8.8@853#dns.google\n    forward-addr: 8.8.4.4@853#dns.google'
            _UPSTREAM_BACKUP=$'    forward-addr: 1.1.1.1@853#cloudflare-dns.com'
            ;;
        adguard)
            _UPSTREAM_LINES=$'    forward-addr: 94.140.14.14@853#dns.adguard.com\n    forward-addr: 94.140.15.15@853#dns.adguard.com'
            _UPSTREAM_BACKUP=$'    forward-addr: 1.1.1.1@853#cloudflare-dns.com'
            ;;
        *)
            msg_error "Fournisseur DNS non pris en charge : ${SELECTED_UPSTREAM}"
            return 1
            ;;
    esac

    # Désactiver IPv6 sortant si pas de connectivité pour éviter les
    # timeouts coûteux sur les forwarders DoT.
    local do_ip6="yes" prefer_ip4="no"
    local ip6_interface_line=$'\n    interface: ::1'
    local ip6_access_line=$'\n    access-control: ::1/128 allow'
    if ! has_ipv6_connectivity; then
        do_ip6="no"
        prefer_ip4="yes"
        ip6_interface_line=""
        ip6_access_line=""
    fi

    if [[ "$DRY_RUN" != "true" ]]; then
        mkdir -p /etc/unbound/unbound.conf.d /var/lib/unbound /run/unbound
        cat > "${UNBOUND_CONF}.tmp" <<'EOF'
include: "/etc/unbound/unbound.conf.d/*.conf"
EOF
        mv "${UNBOUND_CONF}.tmp" "$UNBOUND_CONF"
        cat > "${UNBOUND_CONF_NEW}.tmp" <<EOF
server:
    verbosity: 0
    interface: 127.0.0.1${ip6_interface_line}
    port: ${UNBOUND_PORT}
    access-control: 127.0.0.0/8 allow${ip6_access_line}
    do-ip4: yes
    do-ip6: ${do_ip6}
    prefer-ip4: ${prefer_ip4}
    do-udp: yes
    do-tcp: yes
    chroot: ""
    username: "unbound"
    directory: "/etc/unbound"
    pidfile: "/run/unbound/unbound.pid"
    logfile: ""
    use-syslog: yes
    root-hints: "${ROOT_HINTS_FILE}"
${anchor_directive}

    # --- Performance Tuning ---
    num-threads: ${NUM_THREADS}
    msg-cache-slabs: ${CACHE_SLABS}
    rrset-cache-slabs: ${CACHE_SLABS}
    infra-cache-slabs: ${CACHE_SLABS}
    key-cache-slabs: ${CACHE_SLABS}
    rrset-cache-size: ${RRSET_CACHE_SIZE}
    msg-cache-size: ${MSG_CACHE_SIZE}
    key-cache-size: ${KEY_CACHE_SIZE}
    neg-cache-size: ${NEG_CACHE_SIZE}

    jostle-timeout: ${JOSTLE_TIMEOUT}
    target-fetch-policy: ${TARGET_FETCH_POLICY}
    infra-host-ttl: ${INFRA_HOST_TTL}

    # --- Réseau ---
    so-reuseport: ${SO_REUSEPORT}
    so-rcvbuf: ${SO_RCVBUF}
    so-sndbuf: ${SO_SNDBUF}
    edns-buffer-size: ${EDNS_BUFFER}
    max-udp-size: ${EDNS_BUFFER}
    outgoing-range: ${OUTGOING_RANGE}
    num-queries-per-thread: ${QUERIES_PER_THREAD}
    infra-cache-numhosts: ${INFRA_HOSTS}
    minimal-responses: yes
    rrset-roundrobin: yes

    # --- Cache & latence ---
    cache-min-ttl: ${CACHE_MIN_TTL}
    cache-max-ttl: ${CACHE_MAX_TTL}
    cache-max-negative-ttl: ${CACHE_MAX_NEGATIVE_TTL}
    cache-min-negative-ttl: ${CACHE_MIN_NEGATIVE_TTL}
    serve-expired: yes
    serve-expired-ttl: ${SERVE_EXPIRED_TTL}
    serve-expired-ttl-reset: yes
    serve-expired-client-timeout: ${SERVE_EXPIRED_CLIENT_TIMEOUT}
    serve-expired-reply-ttl: ${SERVE_EXPIRED_REPLY_TTL}
    prefetch: yes
    prefetch-key: yes
    serve-original-ttl: yes
    ede: yes
    ede-serve-expired: yes
    unwanted-reply-threshold: ${UNWANTED_REPLY_THRESHOLD}

    # --- TCP & Connexions avancées ---
    incoming-num-tcp: ${INCOMING_NUM_TCP}
    outgoing-num-tcp: ${OUTGOING_NUM_TCP}
    ratelimit: ${RATELIMIT_VAL}
    delay-close: ${DELAY_CLOSE}
    sock-queue-timeout: ${SOCK_QUEUE_TIMEOUT}
    tcp-reuse-timeout: ${TCP_REUSE_TIMEOUT}
    max-reuse-tcp-queries: ${MAX_REUSE_TCP_QUERIES}

    # --- Sécurité & Vie privée ---
    aggressive-nsec: ${AGGRESSIVE_NSEC}
    hide-identity: yes
    hide-version: yes
    deny-any: yes
    harden-glue: yes
    harden-dnssec-stripped: yes
    harden-algo-downgrade: yes
    harden-below-nxdomain: yes
    qname-minimisation: ${QNAME_MINIMISATION}
    use-caps-for-id: no
    val-bogus-ttl: ${VAL_BOGUS_TTL}
    private-address: 192.168.0.0/16
    private-address: 10.0.0.0/8
    private-address: 172.16.0.0/12

    tls-cert-bundle: "/etc/ssl/certs/ca-certificates.crt"
${_ADVANCED_DIRECTIVES}

forward-zone:
    name: "."
    forward-tls-upstream: yes
    ${_UPSTREAM_LINES}
    ${_UPSTREAM_BACKUP}

remote-control:
    control-enable: yes
    control-interface: 127.0.0.1
    control-port: 8953
    server-key-file: "/etc/unbound/unbound_server.key"
    server-cert-file: "/etc/unbound/unbound_server.pem"
    control-key-file: "/etc/unbound/unbound_control.key"
    control-cert-file: "/etc/unbound/unbound_control.pem"
EOF
        mv "${UNBOUND_CONF_NEW}.tmp" "$UNBOUND_CONF_NEW"
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        msg_ok "[DRY-RUN] Configuration Unbound simulée"
        return 0
    fi

    refresh_root_hints_if_needed

    if [[ ! -f "/etc/unbound/unbound_server.key" ]]; then
        msg_info "Génération des clés de contrôle Unbound"
        unbound-control-setup &>/dev/null || true
    fi

    [[ -s "$UNBOUND_TRUST_ANCHOR" ]] || repair_unbound_trust_anchor || true
    chown -R unbound:unbound /etc/unbound /var/lib/unbound
    chmod 750 /etc/unbound /etc/unbound/unbound.conf.d /var/lib/unbound
    chmod 640 /etc/unbound/unbound_control.* 2>/dev/null || true
    chmod 644 "$ROOT_HINTS_FILE" 2>/dev/null || true

    local checkconf_output=""
    local checkconf_ok=false
    if checkconf_output=$(unbound-checkconf 2>&1); then
        checkconf_ok=true
    elif grep -qiE 'trust anchor|auto-trust-anchor|root\.key' <<< "$checkconf_output"; then
        repair_unbound_trust_anchor || true
        if checkconf_output=$(unbound-checkconf 2>&1); then
            checkconf_ok=true
        fi
    fi

    if [[ "$checkconf_ok" == "true" ]]; then
        rc-update add unbound default &>/dev/null || true

        # Montage tmpfs pour cache Unbound (si RAM suffisante)
        setup_unbound_tmpfs || return 1
        # Tuning OpenRC & limites ressources
        setup_unbound_openrc_tuning || return 1

        restart_service_safely unbound 30 || { msg_error "Échec redémarrage sécurisé Unbound"; exit 1; }
        msg_ok "Configuration Unbound valide et service redémarré"

        prewarm_unbound_cache || return 1
    else
        msg_error "Configuration Unbound invalide !"
        printf '%s\n' "$checkconf_output"
        exit 1
    fi
}



# --- Cache Pre-warming ---

preserve_unbound_configuration() {
    local provider="${1:-}"
    local conf_dir="${UNBOUND_CONF_NEW%/*}" file snapshot candidate backup i
    local -a files=() snapshots=() candidates=() backups=() changed=() applied=() args=()
    local file_count=0 snapshot_count=0 candidate_count=0 changed_count=0 applied_count=0
    local failed=false restart_failed=false restore_failed=false

    if [[ "$DRY_RUN" == "true" ]]; then
        msg_ok "[DRY-RUN] Configuration Unbound conservée ; retrait de Quad9 simulé"
        return 0
    fi

    if ! unbound-checkconf; then
        msg_error "Configuration Unbound invalide ; aucune modification effectuée."
        return 1
    fi

    if [[ -f "$UNBOUND_CONF" ]]; then
        files+=("$UNBOUND_CONF")
        file_count=$((file_count + 1))
    fi
    for file in "$conf_dir"/*.conf; do
        [[ -f "$file" && "$file" != "$UNBOUND_CONF" ]] || continue
        files+=("$file")
        file_count=$((file_count + 1))
    done

    for file in "${files[@]+"${files[@]}"}"; do
        if ! snapshot=$(mktemp "${file}.original.XXXXXX"); then
            msg_error "Impossible de préparer la sauvegarde de $file"
            failed=true
            break
        fi
        snapshots+=("$snapshot")
        snapshot_count=$((snapshot_count + 1))
        if ! cp -p "$file" "$snapshot"; then
            msg_error "Impossible de lire la configuration $file"
            failed=true
            break
        fi
        if ! candidate=$(mktemp "${file}.candidate.XXXXXX"); then
            msg_error "Impossible de préparer la configuration $file"
            failed=true
            break
        fi
        candidates+=("$candidate")
        candidate_count=$((candidate_count + 1))
        if ! cp -p "$snapshot" "$candidate"; then
            msg_error "Impossible de préparer la configuration $file"
            failed=true
            break
        fi
        args+=("$file" "$snapshot" "$candidate")
        backups+=("")
    done

    if [[ "$failed" == "false" ]] && (( file_count > 0 )); then
        if ! python3 - "$provider" "$UNBOUND_CONF" "$conf_dir" "${args[@]}" <<'PYTHON'
import glob
import ipaddress
import os
import re
import sys

providers = {
    "cloudflare": ["1.1.1.1@853#cloudflare-dns.com", "1.0.0.1@853#cloudflare-dns.com"],
    "google": ["8.8.8.8@853#dns.google", "8.8.4.4@853#dns.google", "1.1.1.1@853#cloudflare-dns.com"],
    "adguard": ["94.140.14.14@853#dns.adguard.com", "94.140.15.15@853#dns.adguard.com", "1.1.1.1@853#cloudflare-dns.com"],
}
quad9_ipv4 = {
    "9.9.9.9", "9.9.9.10", "9.9.9.11", "9.9.9.12",
    "149.112.112.112", "149.112.112.10", "149.112.112.11", "149.112.112.12",
}
quad9_ipv6 = ipaddress.ip_network("2620:fe::/32")
sections = {
    "server", "forward-zone", "stub-zone", "auth-zone", "view", "remote-control",
    "python", "dnstap", "cachedb", "dnscrypt", "ipsecmod", "rpz", "dynlib",
}
directive = re.compile(r"^([ \t]*)([A-Za-z][A-Za-z0-9_-]*):[ \t]*(.*)$")


def parse_line(line):
    match = directive.match(line.rstrip("\r\n"))
    if not match:
        return None
    indent, key, value = match.groups()
    return indent, key.lower(), value.strip()


def argument(value):
    if value.startswith('"'):
        match = re.match(r'^"([^"]*)"(?:[ \t]*(?:#.*)?)?$', value)
        if not match:
            raise ValueError("directive Unbound entre guillemets non prise en charge")
        return match.group(1)
    return value.split(None, 1)[0] if value else ""


def is_quad9(value):
    endpoint, _, tls_name = argument(value).lower().partition("#")
    host = endpoint.rsplit("@", 1)[0].strip("[]").rstrip(".")
    tls_name = tls_name.rstrip(".")
    if any(name == "quad9.net" or name.endswith(".quad9.net") for name in (host, tls_name)):
        return True
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return False
    return str(address) in quad9_ipv4 or (address.version == 6 and address in quad9_ipv6)


def transform(text, provider, path, global_tls, global_tls_ambiguous):
    lines = text.splitlines(keepends=True)
    fields = [parse_line(line) for line in lines]
    blocks = []
    start = None
    for index, field in enumerate(fields):
        if field is None:
            continue
        indent, key, value = field
        if not value or value.startswith("#"):
            if key in sections or (not indent and key not in {"include"}):
                if start is not None:
                    blocks.append((start, index))
                start = index if key == "forward-zone" else None
    if start is not None:
        blocks.append((start, len(lines)))

    covered = set()
    replacements = {}
    root_count = 0
    for start, end in blocks:
        covered.update(range(start, end))
        entries = [(index, fields[index]) for index in range(start + 1, end) if fields[index]]
        names = [argument(field[2]) for _, field in entries if field[1] == "name"]
        is_root = names == ["."]
        if is_root:
            root_count += 1
        forwarders = [(index, field) for index, field in entries if field[1] in {"forward-addr", "forward-host"}]
        quad9 = [(index, field) for index, field in forwarders if is_quad9(field[2])]
        replace_root = bool(provider) and is_root
        if not quad9 and not replace_root:
            continue
        if global_tls_ambiguous:
            raise ValueError(f"{path}: paramètres TLS globaux contradictoires")
        if len(names) != 1 or any(field[1] in {"include", "include-toplevel"} for _, field in entries):
            raise ValueError(f"{path}: zone DNS avec include ou nom ambigu ; modification manuelle nécessaire")

        tls = [argument(field[2]).lower() for _, field in entries
               if field[1] in {"forward-tls-upstream", "forward-ssl-upstream"}]
        tls_enabled = global_tls or (bool(tls) and tls[-1] == "yes")
        if replace_root:
            if not forwarders or not tls_enabled:
                raise ValueError(f"{path}: zone racine DoT non reconnue ; configuration conservée")
            wanted = providers[provider]
            if all(field[1] == "forward-addr" for _, field in forwarders) and [
                argument(field[2]) for _, field in forwarders
            ] == wanted:
                continue
            removed = forwarders
            replacement = wanted
        else:
            removed = quad9
            remaining = len(forwarders) - len(quad9)
            replacement = []
            if not remaining:
                replacement = providers["cloudflare"] if tls_enabled else ["1.1.1.1", "1.0.0.1"]

        first = removed[0][0]
        for index, field in removed:
            indent, _, value = field
            ending = "\r\n" if lines[index].endswith("\r\n") else "\n"
            output = ""
            if index == first:
                output = "".join(f"{indent}forward-addr: {address}{ending}" for address in replacement)
            comment = re.search(r"[ \t]+(#.*)$", value)
            if comment:
                output += f"{indent}{comment.group(1)}{ending}"
            replacements[index] = output

    for index, field in enumerate(fields):
        if field and field[1] in {"forward-addr", "forward-host", "stub-addr", "stub-host"}:
            if is_quad9(field[2]) and (index not in covered or field[1].startswith("stub-")):
                raise ValueError(f"{path}: adresse Quad9 dans une zone non prise en charge")
    return "".join(replacements.get(index, line) for index, line in enumerate(lines)), root_count


try:
    provider = sys.argv[1]
    if provider and provider not in providers:
        raise ValueError("fournisseur DNS non pris en charge")
    main_path = os.path.abspath(sys.argv[2])
    conf_dir = os.path.abspath(sys.argv[3])
    arguments = sys.argv[4:]
    if len(arguments) % 3:
        raise ValueError("liste des configurations incomplète")
    files = {}
    for offset in range(0, len(arguments), 3):
        path, snapshot, candidate = arguments[offset:offset + 3]
        with open(snapshot, encoding="utf-8", errors="surrogateescape", newline="") as source:
            files[os.path.abspath(path)] = (path, candidate, source.read())
    if main_path not in files:
        raise ValueError("configuration Unbound principale introuvable")

    active = set()
    pending = [main_path]
    while pending:
        path = pending.pop()
        if path in active:
            continue
        active.add(path)
        for line in files[path][2].splitlines():
            field = parse_line(line)
            if not field or field[1] not in {"include", "include-toplevel"}:
                continue
            include = argument(field[2])
            if not os.path.isabs(include):
                raise ValueError(f"{path}: include relatif non pris en charge : {include}")
            matches = glob.glob(include)
            if not matches and (os.path.dirname(os.path.normpath(include)) != conf_dir
                                or not glob.has_magic(os.path.basename(include))):
                raise ValueError(f"{path}: include non pris en charge : {include}")
            for included in matches:
                included = os.path.abspath(included)
                if included not in files:
                    raise ValueError(f"{path}: include externe non pris en charge : {included}")
                pending.append(included)

    global_tls_values = set()
    for path in active:
        for line in files[path][2].splitlines():
            field = parse_line(line)
            if field and field[1] in {"tls-upstream", "ssl-upstream"}:
                value = argument(field[2]).lower()
                if value not in {"yes", "no"}:
                    raise ValueError(f"{path}: paramètre TLS global non reconnu")
                global_tls_values.add(value)

    results = []
    roots = 0
    for key, (path, candidate, text) in files.items():
        if key not in active:
            continue
        updated, count = transform(text, provider, path, "yes" in global_tls_values,
                                   len(global_tls_values) > 1)
        roots += count
        results.append((candidate, updated))
    if provider and roots != 1:
        raise ValueError("une seule zone DNS racine est requise pour changer de fournisseur")
    for candidate, updated in results:
        with open(candidate, "w", encoding="utf-8", errors="surrogateescape", newline="") as target:
            target.write(updated)
except (OSError, UnicodeError, ValueError) as error:
    print(f"Configuration Unbound conservée : {error}", file=sys.stderr)
    sys.exit(1)
PYTHON
        then
            msg_error "Impossible de modifier les serveurs DNS en sécurité."
            failed=true
        fi
    elif [[ "$failed" == "false" && -n "$provider" ]]; then
        msg_error "Aucune configuration Unbound à modifier."
        failed=true
    fi

    if [[ "$failed" == "false" ]]; then
        for ((i=0; i<file_count; i++)); do
            cmp -s "${snapshots[i]}" "${candidates[i]}" && continue
            if [[ -L "${files[i]}" ]] || ! cmp -s "${files[i]}" "${snapshots[i]}"; then
                msg_error "Configuration modifiée ou liée symboliquement : ${files[i]}"
                failed=true
                break
            fi
            if ! backup=$(mktemp "${files[i]}.backup.XXXXXX"); then
                msg_error "Impossible de sauvegarder ${files[i]}"
                failed=true
                break
            fi
            if ! cp -p "${snapshots[i]}" "$backup"; then
                msg_error "Échec de la sauvegarde de ${files[i]}"
                rm -f "$backup"
                failed=true
                break
            fi
            backups[i]="$backup"
            changed+=("$i")
            changed_count=$((changed_count + 1))
        done
    fi

    if [[ "$failed" == "false" ]]; then
        for i in "${changed[@]+"${changed[@]}"}"; do
            if ! cmp -s "${files[i]}" "${snapshots[i]}" || ! mv "${candidates[i]}" "${files[i]}"; then
                msg_error "Impossible d'appliquer la configuration ${files[i]}"
                failed=true
                break
            fi
            applied+=("$i")
            applied_count=$((applied_count + 1))
        done
    fi

    if [[ "$failed" == "false" ]] && (( applied_count > 0 )) && ! unbound-checkconf; then
        msg_error "Nouvelle configuration Unbound invalide ; restauration en cours."
        failed=true
    fi
    if [[ "$failed" == "false" ]] && ! restart_service_safely unbound 30; then
        msg_error "Échec du redémarrage d'Unbound."
        failed=true
        restart_failed=true
    fi

    if [[ "$failed" == "true" ]]; then
        for i in "${applied[@]+"${applied[@]}"}"; do
            if ! cp -p "${backups[i]}" "${snapshots[i]}" || ! mv "${snapshots[i]}" "${files[i]}"; then
                msg_error "Échec de restauration : ${files[i]} (sauvegarde : ${backups[i]})"
                restore_failed=true
            fi
        done
        if [[ "$restart_failed" == "true" ]] && (( applied_count > 0 )) && [[ "$restore_failed" == "false" ]]; then
            if ! restart_service_safely unbound 30; then
                msg_error "Échec du redémarrage après restauration de la configuration."
            fi
        fi
    elif (( changed_count > 0 )); then
        for i in "${changed[@]}"; do
            msg_ok "Configuration préservée et sauvegardée : ${backups[i]}"
        done
    fi

    (( snapshot_count == 0 )) || rm -f "${snapshots[@]}"
    (( candidate_count == 0 )) || rm -f "${candidates[@]}"
    [[ "$failed" == "false" ]]
}

prewarm_unbound_cache() {
    [[ "$DRY_RUN" == "true" ]] && { echo "  [DRY-RUN] Cache pre-warming"; return 0; }

    # Recharge le cache persisté hors tmpfs s'il existe
    local persist_dump="/var/cache/unbound/cache.dump"
    if [[ -s "$persist_dump" ]] && command -v unbound-control &>/dev/null; then
        if unbound-control -s 127.0.0.1@8953 load_cache < "$persist_dump" &>/dev/null; then
            msg_ok "Cache Unbound restauré depuis ${persist_dump}"
        fi
    fi

    msg_info "Préchauffage du cache Unbound..."

    local domains=()

    # Try to read top domains from AdGuard Home query log
    local agh_log="/opt/AdGuardHome/data/querylog.json"
    if [[ -f "$agh_log" ]] && command -v jq &>/dev/null; then
        local log_domains
        log_domains=$(jq -r 'select(.Q != null) | .Q' "$agh_log" 2>/dev/null | \
            sed 's/.*@//' | sort | uniq -c | sort -rn | head -40 | awk '{print $2}')
        if [[ -n "$log_domains" ]]; then
            while IFS= read -r d; do
                domains+=("$d")
            done <<< "$log_domains"
        fi
    fi

    # Fallback to static common domains
    if [[ ${#domains[@]} -eq 0 ]]; then
        domains=(
            google.com www.google.com dns.google.com
            cloudflare.com www.cloudflare.com 1.1.1.1
            github.com api.github.com raw.githubusercontent.com
            facebook.com www.facebook.com
            amazon.com www.amazon.com aws.amazon.com
            microsoft.com www.microsoft.com login.microsoftonline.com
            apple.com www.apple.com icloud.com
            netflix.com www.netflix.com
            twitter.com x.com t.co
            youtube.com www.youtube.com
            wikipedia.org en.wikipedia.org
            reddit.com www.reddit.com
            stackoverflow.com cdn.sstatic.net
            npmjs.com registry.npmjs.org
            docker.com hub.docker.com
            alpinelinux.org dl-cdn.alpinelinux.org
            debian.org ubuntu.com
        )
    fi

    local warmed=0 failed=0
    local tmp_dir
    tmp_dir=$(mktemp -d)
    local pids=()
    local i=0 domain

    for domain in "${domains[@]}"; do
        (
            if dig @127.0.0.1 -p "${UNBOUND_PORT}" +short "${domain}" &>/dev/null; then
                echo "ok" > "${tmp_dir}/${i}"
            else
                echo "fail" > "${tmp_dir}/${i}"
            fi
        ) &
        pids+=("$!")
        i=$((i+1))
        # Batch in groups of 10 to avoid overwhelming
        local batch_size=$(( NUM_THREADS * 5 ))
        (( batch_size < 10 )) && batch_size=10
        if (( ${#pids[@]} >= batch_size )); then
            wait "${pids[@]}" 2>/dev/null || true
            pids=()
        fi
    done
    wait "${pids[@]}" 2>/dev/null || true

    for result in "${tmp_dir}"/*; do
        if [[ -f "$result" ]]; then
            local content
            read -r content < "$result"
            if [[ "$content" == "ok" ]]; then
                warmed=$((warmed+1))
            else
                failed=$((failed+1))
            fi
        fi
    done
    rm -rf "$tmp_dir"

    msg_ok "Cache préchauffé: ${warmed}/${#domains[@]} domaines résolus (${failed} échecs)"
}

# Vérifie la configuration existante et initialise les réglages absents.
retune_stack() {
    local requested_upstream="${1:-}"
    INTERACTIVE=false
    if ! rc-service unbound status &>/dev/null \
        && [[ ! -f "$UNBOUND_CONF_NEW" ]] \
        && [[ ! -f "$AGH_YAML" ]]; then
        msg_error "Aucune installation détectée (Unbound/AdGuard). Lancez --install d'abord."
        return 1
    fi
    header_info
    STEP_TOTAL=5; STEP_CURRENT=0
    msg_step "Re-application des optimisations sysctl"
    apply_sysctl_tuning || return 1
    msg_step "Vérification de la configuration Unbound conservée"
    # Le préchauffage utilise NUM_THREADS, normalement calculé par install_unbound.
    calculate_optimized_settings
    preserve_unbound_configuration "$requested_upstream" || return 1
    msg_step "Tmpfs cache Unbound"
    setup_unbound_tmpfs || return 1
    msg_step "Tuning OpenRC & limites système"
    setup_unbound_openrc_tuning || return 1
    msg_step "Préchauffage du cache DNS"
    prewarm_unbound_cache || return 1
    STEP_TOTAL=0; STEP_CURRENT=0
    msg_ok "Configurations existantes conservées et réglages vérifiés."
}



# --- AdGuard Home Logic ---

configure_adguard_upstream() {
    [[ ! -f "$AGH_YAML" ]] && return 0

    msg_info "Configuration d'AdGuard Home pour utiliser Unbound..."

    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] Mise à jour upstream dans $AGH_YAML"
        return 0
    fi

    create_backup "$AGH_YAML" || return 1

    local agh_disable_ipv6="True"
    if has_ipv6_connectivity; then
        agh_disable_ipv6="False"
    fi

    local agh_fallback_1="tls://1.1.1.1" agh_fallback_2="tls://1.0.0.1"
    case "${SELECTED_UPSTREAM:-cloudflare}" in
        google)
            agh_fallback_1="tls://8.8.8.8"; agh_fallback_2="tls://8.8.4.4"
            ;;
        adguard)
            agh_fallback_1="tls://94.140.14.14"; agh_fallback_2="tls://94.140.15.15"
            ;;
    esac

    if command -v python3 &>/dev/null; then
        if ! AGH_YAML_PATH="$AGH_YAML" \
             AGH_UNBOUND_PORT="$UNBOUND_PORT" \
             AGH_DISABLE_IPV6="$agh_disable_ipv6" \
             AGH_FALLBACK_1="$agh_fallback_1" \
             AGH_FALLBACK_2="$agh_fallback_2" \
             python3 - <<'PYTHON'
import os, sys, yaml
try:
    path = os.environ["AGH_YAML_PATH"]
    port = os.environ["AGH_UNBOUND_PORT"]
    disable_ipv6 = os.environ["AGH_DISABLE_IPV6"] == "True"
    fallbacks = [os.environ["AGH_FALLBACK_1"], os.environ["AGH_FALLBACK_2"]]

    with open(path, 'r', encoding='utf-8') as f:
        config = yaml.safe_load(f) or {}

    dns = config.setdefault('dns', {})
    dns['upstream_dns']  = [f'127.0.0.1:{port}']
    dns['fallback_dns']  = fallbacks
    dns['bootstrap_dns'] = ['1.1.1.1', '1.0.0.1']
    dns['enable_dnssec'] = False  # Unbound already validates DNSSEC
    dns['cache_enabled'] = False  # Unbound handles DNS caching
    dns['cache_size']    = 4096   # Keep positive to satisfy AGH validation
    dns['disable_ipv6']  = disable_ipv6
    dns['ratelimit']     = 300    # Protect LXC against runaway clients without hurting normal LAN load

    # Bound querylog and statistics retention by default to protect LXC RAM/disk
    ql = config.setdefault('querylog', {})
    ql.setdefault('interval', '168h')
    ql.setdefault('size_memory', 1000)
    stats = config.setdefault('statistics', {})
    stats.setdefault('interval', '168h')

    with open(path, 'w', encoding='utf-8') as f:
        yaml.dump(config, f, default_flow_style=False, allow_unicode=True)
    print('OK')
except Exception as e:
    print(f'ERREUR: {e}', file=sys.stderr)
    sys.exit(1)
PYTHON
        then
            msg_error "Échec de la configuration AdGuard Home."
            return 1
        fi
    else
        msg_error "Python et PyYAML sont nécessaires pour configurer AdGuard Home."
        return 1
    fi

    restart_service_safely AdGuardHome 30 || return 1
    msg_ok "AdGuard Home reconfiguré pour utiliser Unbound"
}

install_adguard_home() {
    local LATEST_VER="${_AGH_VER:-inconnue}"
    local existing_config=false
    [[ -f "$AGH_YAML" ]] && existing_config=true

    if [[ -x "$AGH_BINARY" ]]; then
        msg_ok "AdGuard Home déjà installé (vérification mise à jour...)"
        update_adguard_daemon || return 1
        msg_ok "Configuration AdGuard Home existante conservée"
        return 0
    fi

    check_disk_space /opt 150 || { msg_error "Espace disque insuffisant (150 MB requis)"; return 1; }

    if [[ ! -f "/tmp/agh_install/AGH.tar.gz" ]]; then
        msg_info "Détection architecture..."
        local AGH_ARCH
        AGH_ARCH=$(get_agh_arch) || { msg_error "Architecture non supportée: $(uname -m)"; exit 1; }
        msg_info "Récupération de la dernière version AdGuard Home..."
        LATEST_VER="${_AGH_VER:-}"
        if [[ -z "$LATEST_VER" ]]; then
            LATEST_VER=$(fetch_json_api "https://api.github.com/repos/AdguardTeam/AdGuardHome/releases/latest" | jq -r '.tag_name')
        fi
        if [[ -z "$LATEST_VER" || "$LATEST_VER" == "null" ]]; then
            msg_error "Impossible de trouver la dernière version AdGuard Home"
            exit 1
        fi
        _AGH_VER="$LATEST_VER"
        local url="https://github.com/AdguardTeam/AdGuardHome/releases/download/${LATEST_VER}/AdGuardHome_linux_${AGH_ARCH}.tar.gz"
        if [[ "$DRY_RUN" == "true" ]]; then
            msg_ok "[DRY-RUN] Téléchargement simulé: $url"
            return 0
        fi
        download_adguard_release_tarball "$LATEST_VER" "$AGH_ARCH" "/tmp/agh_install/AGH.tar.gz" || {
            msg_error "Échec téléchargement AdGuard Home"; return 1
        }
    elif [[ "$DRY_RUN" == "true" ]]; then
        return 0
    fi

    tar -xzf /tmp/agh_install/AGH.tar.gz -C /tmp/agh_install
    mkdir -p "$AGH_INSTALL_DIR"
    chmod 700 "$AGH_INSTALL_DIR"
    mv /tmp/agh_install/AdGuardHome/AdGuardHome "$AGH_BINARY"
    chmod +x "$AGH_BINARY"

    "$AGH_BINARY" -s install &>/dev/null || true
    rc-update add AdGuardHome default &>/dev/null || true
    rc-service AdGuardHome start &>/dev/null || "$AGH_BINARY" -s start &>/dev/null || true

    local local_ip; local_ip=$(get_local_ip)
    if [[ -f "$AGH_YAML" && "$existing_config" == "false" ]]; then
        configure_adguard_upstream || return 1
        msg_ok "AdGuard Home v${LATEST_VER} installé et lié à Unbound"
    elif [[ -f "$AGH_YAML" ]]; then
        msg_ok "AdGuard Home v${LATEST_VER} installé ; configuration existante conservée"
    else
        msg_ok "AdGuard Home v${LATEST_VER} démarré (assistant web : http://${local_ip}:3000)"
    fi
}

reset_adguard_password() {
    if [[ ! -f "$AGH_YAML" ]]; then
        whiptail --title " AdGuard Home " \
            --msgbox "Configuration file not found:\n${AGH_YAML}\n\nPlease install AdGuard Home first." 10 62
        return 1
    fi

    local username password password_confirm password_hash
    username=$(whiptail_safe \
        --title " Reset AdGuard Password " \
        --inputbox "AdGuard username to reset:" 9 58 "admin") || return 1

    if [[ -z "$username" ]]; then
        whiptail --title " Reset Cancelled " --msgbox "Username cannot be empty." 8 54
        return 1
    fi

    password=$(whiptail_safe \
        --title " New Password " \
        --passwordbox "Enter new password:" 9 58) || return 1
    password_confirm=$(whiptail_safe \
        --title " Confirmation " \
        --passwordbox "Confirm new password:" 9 58) || return 1

    if [[ -z "$password" ]]; then
        whiptail --title " Reset Cancelled " --msgbox "Password cannot be empty." 8 54
        return 1
    fi

    if [[ "$password" != "$password_confirm" ]]; then
        whiptail --title " Reset Cancelled " --msgbox "Passwords do not match." 8 54
        return 1
    fi

    msg_info "Resetting AdGuard Home password..."

    if [[ "$DRY_RUN" == "true" ]]; then
        echo "  [DRY-RUN] Reset AdGuard password for user ${username}"
        return 0
    fi

    if ! command -v htpasswd &>/dev/null; then
        msg_info "Installing apache2-utils to generate bcrypt hash..."
        apk add --no-cache apache2-utils &>/dev/null || true
    fi

    command -v htpasswd &>/dev/null || { msg_error "htpasswd not found"; return 1; }

    password_hash=$(printf '%s\n' "$password" | htpasswd -niB -C 10 "$username" | cut -d: -f2-)
    [[ -n "$password_hash" ]] || { msg_error "Failed to generate bcrypt hash"; return 1; }

    create_backup "$AGH_YAML" || true

    AGH_YAML_PATH="$AGH_YAML" AGH_RESET_USER="$username" AGH_RESET_HASH="$password_hash" python3 - <<'PYTHON'
import os
import sys
import yaml

path = os.environ.get("AGH_YAML_PATH", "/opt/AdGuardHome/AdGuardHome.yaml")
username = os.environ["AGH_RESET_USER"]
password_hash = os.environ["AGH_RESET_HASH"]

try:
    with open(path, "r", encoding="utf-8") as f:
        config = yaml.safe_load(f) or {}

    users = config.get("users")
    if not isinstance(users, list):
        users = []
        config["users"] = users

    for user in users:
        if isinstance(user, dict) and user.get("name") == username:
            user["password"] = password_hash
            break
    else:
        users.append({"name": username, "password": password_hash})

    with open(path, "w", encoding="utf-8") as f:
        yaml.dump(config, f, default_flow_style=False, allow_unicode=True)
except Exception as exc:
    print(f"ERROR: {exc}", file=sys.stderr)
    sys.exit(1)
PYTHON

    restart_service_safely AdGuardHome 30 || true
    msg_ok "AdGuard Home password reset for user: ${username}"
}

# --- Uninstall Logic ---

uninstall_all() {
    if ! whiptail --title " Uninstall " --yesno \
        "Are you sure you want to uninstall AdGuard Home and Unbound?\n\nAll configuration files and settings will be permanently removed." 10 62; then
        return 0
    fi

    msg_info "Removing AdGuard Home..."
    rc-service AdGuardHome stop &>/dev/null || true
    rc-update del AdGuardHome default &>/dev/null || true
    if [[ -x "$AGH_BINARY" ]]; then
        "$AGH_BINARY" -s uninstall &>/dev/null || true
    fi
    rm -rf "$AGH_INSTALL_DIR" /etc/init.d/AdGuardHome
    msg_ok "AdGuard Home removed"

    msg_info "Removing Unbound..."
    rc-service unbound stop &>/dev/null || true
    rc-update del unbound default &>/dev/null || true
    apk del unbound &>/dev/null || true
    rm -rf /etc/unbound
    rm -f /etc/conf.d/unbound /etc/security/limits.d/99-unbound.conf
    rm -f /etc/periodic/hourly/unbound-cache-persist
    msg_ok "Unbound removed"

    msg_info "Cleaning system optimizations..."
    rm -f /etc/sysctl.d/99-dns-optimization.conf
    sysctl --system &>/dev/null || true
    msg_ok "System optimizations removed"

    msg_ok "Uninstall completed"
}

# --- Main Menus ---

select_upstream() {
    local cf_tag="OFF" gg_tag="OFF" ag_tag="OFF"
    case "$SELECTED_UPSTREAM" in
        cloudflare) cf_tag="ON" ;;
        google)     gg_tag="ON" ;;
        adguard)    ag_tag="ON" ;;
        *)          cf_tag="ON" ;;
    esac

    local choice
    choice=$(whiptail_safe \
        --title " DNS-over-TLS Upstream (Port 853) " \
        --ok-button "Confirm" \
        --cancel-button "Cancel" \
        --radiolist "Select upstream provider:\n(Space to select, Enter to confirm)" 15 76 3 \
        "1" "  Cloudflare   (1.1.1.1)       Fast & Privacy-First (DoT)" "$cf_tag" \
        "2" "  Google       (8.8.8.8)       Universal & High Availability" "$gg_tag" \
        "3" "  AdGuard      (94.140.14.14)  Upstream Ad/Tracker Blocking" "$ag_tag") || return 1

    case "$choice" in
        1) SELECTED_UPSTREAM="cloudflare" ;;
        2) SELECTED_UPSTREAM="google" ;;
        3) SELECTED_UPSTREAM="adguard" ;;
    esac
    log "Upstream selected: ${SELECTED_UPSTREAM}"
}

update_script() {
    msg_info "Mise à jour du dépôt local (script + lib)..."

    local archive_url="https://codeload.github.com/${UPDATE_REPO}/tar.gz/${UPDATE_REF}"
    local tmp_dir tmp_tar remote_version
    tmp_dir=$(mktemp -d /tmp/agh_update.XXXXXX)
    tmp_tar="${tmp_dir}/repo.tar.gz"

    if ! download_with_retry "$archive_url" "$tmp_tar" 3; then
        msg_error "Échec du téléchargement de la mise à jour"
        rm -rf "$tmp_dir"
        return 1
    fi

    tar -tzf "$tmp_tar" >/dev/null 2>&1 || {
        msg_error "Archive de mise à jour invalide"
        rm -rf "$tmp_dir"
        return 1
    }

    tar -xzf "$tmp_tar" -C "$tmp_dir" --strip-components=1
    remote_version=$(grep -m1 'readonly SCRIPT_VERSION=' "${tmp_dir}/install_unbound_interactive.sh" | cut -d'"' -f2)

    if [[ -n "$remote_version" && "$remote_version" == "$SCRIPT_VERSION" ]]; then
        msg_ok "Déjà à jour (v${SCRIPT_VERSION})"
        rm -rf "$tmp_dir"
        return 0
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        local local_sha remote_sha
        local_sha=$(sha256sum "$tmp_tar" | awk '{print $1}')
        remote_sha=$(fetch_json_api "https://api.github.com/repos/${UPDATE_REPO}/git/ref/heads/${UPDATE_REF}" | jq -r '.object.sha // empty' 2>/dev/null || true)
        echo "  [DRY-RUN] SHA256 archive: ${local_sha}"
        [[ -n "$remote_sha" ]] && echo "  [DRY-RUN] Commit distant: ${remote_sha:0:7}"
        echo "  [DRY-RUN] Copie ${tmp_dir}/install_unbound_interactive.sh -> ${SCRIPT_DIR}/install_unbound_interactive.sh"
        echo "  [DRY-RUN] Copie ${tmp_dir}/setup.sh -> ${SCRIPT_DIR}/setup.sh"
        echo "  [DRY-RUN] Copie ${tmp_dir}/lib/*.sh -> ${SCRIPT_DIR}/lib/"
        rm -rf "$tmp_dir"
        msg_ok "Mise à jour simulée"
        return 0
    fi

    [[ -f "${tmp_dir}/install_unbound_interactive.sh" && -f "${tmp_dir}/setup.sh" && -f "${tmp_dir}/lib/common.sh" ]] || {
        msg_error "Archive incomplète: fichiers requis manquants"
        rm -rf "$tmp_dir"
        return 1
    }

    cp "${tmp_dir}/install_unbound_interactive.sh" "${SCRIPT_DIR}/install_unbound_interactive.sh"
    cp "${tmp_dir}/setup.sh" "${SCRIPT_DIR}/setup.sh"
    cp "${tmp_dir}/lib/common.sh" "${SCRIPT_DIR}/lib/common.sh"
    if [[ -f "${tmp_dir}/lib/health_checks.sh" ]]; then
        cp "${tmp_dir}/lib/health_checks.sh" "${SCRIPT_DIR}/lib/health_checks.sh"
    fi
    chmod +x "${SCRIPT_DIR}/install_unbound_interactive.sh" "${SCRIPT_DIR}/setup.sh"

    rm -rf "$tmp_dir"
    msg_ok "Mis à jour: v${SCRIPT_VERSION} → v${remote_version:-inconnue}. Relancez le script."
}

update_unbound_daemon() {
    [[ "$DRY_RUN" == "true" ]] && { echo "  [DRY-RUN] Mise à jour Unbound simulée"; return 0; }

    local current_ver
    current_ver="$(unbound -V 2>/dev/null | head -1 | sed 's/.*Version //')"

    msg_info "Mise à jour d'Unbound via apk..."

    apk update >> "$LOG_FILE" 2>&1 || { msg_error "Échec d'apk update"; return 1; }

    apk add --upgrade --no-cache unbound ca-certificates bind-tools >> "$LOG_FILE" 2>&1 || {
        msg_error "Échec de la mise à jour Unbound"
        return 1
    }

    local new_ver
    new_ver="$(unbound -V 2>/dev/null | head -1 | sed 's/.*Version //')"
    rc-service unbound restart &>/dev/null || true

    msg_ok "Unbound mis à jour: ${current_ver:-?} → ${new_ver:-actuel}"
}

update_adguard_daemon() {
    [[ "$DRY_RUN" == "true" ]] && { echo "  [DRY-RUN] Mise à jour AdGuard Home simulée"; return 0; }

    if [[ ! -x "$AGH_BINARY" ]]; then
        msg_warn "AdGuard Home non trouvé dans ${AGH_BINARY}, lancement de l'installation..."
        install_adguard_home
        return $?
    fi

    local current_ver new_ver
    current_ver="$("$AGH_BINARY" --version 2>/dev/null | sed -E 's/.*version //')"

    msg_info "Mise à jour d'AdGuard Home..."

    if ! "$AGH_BINARY" --update >> "$LOG_FILE" 2>&1; then
        msg_error "Échec de la mise à jour d'AdGuard Home"
        return 1
    fi

    new_ver="$("$AGH_BINARY" --version 2>/dev/null | sed -E 's/.*version //')"

    if [[ -n "$new_ver" && "$new_ver" != "$current_ver" ]]; then
        restart_service_safely AdGuardHome 30 || {
            msg_error "Échec du redémarrage d'AdGuard Home après mise à jour"
            return 1
        }
        rm -rf "${AGH_INSTALL_DIR}/agh-backup" "${AGH_INSTALL_DIR}"/agh-update-* 2>/dev/null || true
        msg_ok "AdGuard Home mis à jour: ${current_ver:-?} → ${new_ver}"
    else
        msg_ok "AdGuard Home déjà à jour (${current_ver:-actuel})"
    fi
}

_run_full_install() {
    STEP_TOTAL=4; STEP_CURRENT=0
    if [[ ! -f "$UNBOUND_CONF" && ! -f "$UNBOUND_CONF_NEW" ]]; then
        select_upstream || return 0
    fi
    msg_step "Network optimizations (sysctl)"
    apply_sysctl_tuning || return 1
    _prefetch_adguard &
    msg_step "Installing & configuring Unbound"
    if ! install_unbound; then
        wait 2>/dev/null || true
        return 1
    fi
    msg_step "Installing AdGuard Home"
    wait 2>/dev/null || true
    install_adguard_home || return 1
    msg_step "Finalizing installation"
    local local_ip; local_ip=$(get_local_ip)
    local agh_port="3000"
    type get_adguard_web_port &>/dev/null && agh_port=$(get_adguard_web_port)
    STEP_TOTAL=0; STEP_CURRENT=0
    if [[ -f "$AGH_YAML" ]] && grep -q "127.0.0.1:${UNBOUND_PORT}" "$AGH_YAML" 2>/dev/null; then
        whiptail --title " Installation Successful " \
            --msgbox "All services are active and verified.\n\n  AdGuard Home : http://${local_ip}:${agh_port}\n  Unbound      : port ${UNBOUND_PORT}\n\nExisting DNS settings were preserved.\nView logs: ${LOG_FILE}" 14 62
    else
        whiptail --title " Setup Required " \
            --msgbox "AdGuard Home and Unbound are installed and running!\n\n1. Complete the setup wizard at:\n   http://${local_ip}:3000\n\n2. Set the AdGuard Home DNS upstream to\n   127.0.0.1:${UNBOUND_PORT} in DNS settings.\n\nView logs: ${LOG_FILE}" 16 68
    fi
}

menu_install_update() {
    local ub_status="$1" agh_status="$2"
    if [[ "$ub_status" == "active" && "$agh_status" == "active" ]]; then
        local sub_choice
        sub_choice=$(whiptail_safe \
            --title " Deployment Management " \
            --cancel-button "Back" \
            --ok-button "Select" \
            --menu "DNS stack is currently active.\nWhat would you like to do?" 15 68 3 \
            "1" "  Global Update (Script + Unbound + AdGuard + OS + Tuning)" \
            "2" "  Repair (Preserve existing configurations)" \
            "3" "  Install / Refresh (Preserve existing configurations)") || return 0

        case "$sub_choice" in
            1)
                update_script || return 1
                msg_info "Updating Alpine packages..."
                if ! apk update -q || ! apk upgrade --no-cache; then
                    msg_error "Échec de la mise à jour des paquets Alpine"
                    return 1
                fi
                update_unbound_daemon || return 1
                update_adguard_daemon || return 1
                retune_stack || return 1
                whiptail --title " Update Complete " \
                    --msgbox "All components were updated.\n\nCustom settings were preserved; Quad9 forwarders were migrated if present." 11 70
                ;;
            2)
                install_unbound || return 1
                if [[ -f "$AGH_YAML" ]]; then
                    restart_service_safely AdGuardHome 30 || return 1
                fi
                whiptail --title " Repair Complete " \
                    --msgbox "Unbound and AdGuard Home configurations were preserved." 9 62
                ;;
            3)
                _run_full_install
                ;;
        esac
    else
        _run_full_install
    fi
}

menu_change_upstream() {
    local choice
    choice=$(whiptail_safe \
        --title " Upstream DNS Selection (DoT Port 853) " \
        --cancel-button "Back" \
        --ok-button "Apply" \
        --menu "Select the encrypted DoT upstream provider for Unbound:" 16 76 4 \
        "1" "  Cloudflare   (1.1.1.1)       Fast & Encrypted (DoT)" \
        "2" "  Google       (8.8.8.8)       Universal & High Availability" \
        "3" "  AdGuard      (94.140.14.14)  Upstream Ad/Tracker Blocking" \
        "4" "  Auto-Select  (Benchmark)    Test & choose lowest latency") || return 0

    case "$choice" in
        1) SELECTED_UPSTREAM="cloudflare" ;;
        2) SELECTED_UPSTREAM="google" ;;
        3) SELECTED_UPSTREAM="adguard" ;;
        4) auto_benchmark_upstream || return 1 ;;
    esac

    msg_info "Applying upstream: ${SELECTED_UPSTREAM}"
    install_unbound "$SELECTED_UPSTREAM" || return 1
    whiptail --title " Upstream Modified " \
        --msgbox "Upstream applied successfully: ${SELECTED_UPSTREAM}\n\nOther Unbound and AdGuard Home settings were preserved." 10 66
}

menu_diagnostics() {
    local diag_choice
    diag_choice=$(whiptail_safe \
        --title " Diagnostics & Performance " \
        --cancel-button "Back" \
        --ok-button "Open" \
        --menu "Select a diagnostic or benchmarking tool:" 15 72 3 \
        "1" "  Full Health Report (DNS, DNSSEC, Ports, Services)" \
        "2" "  Unbound Cache Statistics (unbound-control)" \
        "3" "  DNS Load Benchmark (dnsperf / 10,000 queries)") || return 0

    case "$diag_choice" in
        1)
            if [[ "$HEALTH_CHECKS_AVAILABLE" == "true" ]]; then
                local hc_raw hc_file
                hc_raw=$(mktemp)
                hc_file=$(mktemp)
                run_full_health_check > "$hc_raw" 2>&1 || true
                if type benchmark_dns_performance &>/dev/null; then
                    benchmark_dns_performance 100 >> "$hc_raw" 2>&1 || true
                fi
                sanitize_textbox_output < "$hc_raw" > "$hc_file"
                whiptail --title " Diagnostics  v${SCRIPT_VERSION} " --scrolltext --textbox "$hc_file" 26 92 || true
                rm -f "$hc_raw" "$hc_file"
            else
                whiptail --title " Missing Module " \
                    --msgbox "lib/health_checks.sh not found.\nPlease make sure the repository is fully cloned." 9 58
            fi
            ;;
        2)
            if command -v unbound-control &>/dev/null; then
                local stats_file; stats_file=$(mktemp)
                if unbound-control stats_noreset > "$stats_file" 2>&1 && [[ -s "$stats_file" ]]; then
                    whiptail --title " Unbound Statistics " --scrolltext --textbox "$stats_file" 26 76
                else
                    whiptail --msgbox "Statistics unavailable.\nIs Unbound running? (rc-service unbound status)" 9 56
                fi
                rm -f "$stats_file"
            else
                whiptail --msgbox "unbound-control not found.\nPlease install Unbound first." 9 52
            fi
            ;;
        3)
            if [[ "$HEALTH_CHECKS_AVAILABLE" == "true" ]] && type benchmark_dnsperf &>/dev/null; then
                local bench_file
                benchmark_dnsperf 10000 > /tmp/bench_raw.txt 2>&1 || true
                sanitize_textbox_output < /tmp/bench_raw.txt > /tmp/bench_clean.txt 2>/dev/null
                whiptail --title " DNS Benchmark (dnsperf) " --scrolltext --textbox /tmp/bench_clean.txt 26 92 2>/dev/null || \
                    cat /tmp/bench_raw.txt
                rm -f /tmp/bench_raw.txt /tmp/bench_clean.txt
            else
                whiptail --title " Missing Module " \
                    --msgbox "lib/health_checks.sh or dnsperf not available.\nPlease make sure the repository is fully cloned." 9 58
            fi
            ;;
    esac
}

menu_maintenance() {
    local maint_choice
    maint_choice=$(whiptail_safe \
        --title " Maintenance & Utilities " \
        --cancel-button "Back" \
        --ok-button "Execute" \
        --menu "Administrative and maintenance operations:" 15 72 3 \
        "1" "  Verify Tuning (Preserve existing settings)" \
        "2" "  Reset AdGuard Home Web Password" \
        "3" "  Uninstall Entire Stack (Full Clean Removal)") || return 0

    case "$maint_choice" in
        1)
            if retune_stack; then
                whiptail --title " Tuning Applied " \
                    --msgbox "Existing configurations were preserved.\nMissing tuning defaults were initialized." 10 60
            fi
            ;;
        2)
            if reset_adguard_password; then
                whiptail --title " Password Reset " \
                    --msgbox "AdGuard Home password updated.\n\nLog in to the web interface with your new credentials." 10 62
            fi
            ;;
        3)
            if whiptail \
                --title " Uninstall " \
                --yesno "Uninstall AdGuard Home and Unbound?\n\nAll configuration files and settings will be permanently removed.\nThis action is irreversible." 12 60; then
                uninstall_all
            fi
            ;;
    esac
}

show_menu() {
    local choice
    while true; do
        header_info

        local ub_status="inactive" agh_status="inactive"
        if rc-service unbound status &>/dev/null || pgrep -x unbound &>/dev/null; then
            ub_status="active"
        fi
        if rc-service AdGuardHome status &>/dev/null || pgrep -x AdGuardHome &>/dev/null; then
            agh_status="active"
        fi

        local ub_dot agh_dot
        [[ "$ub_status"  == "active" ]] && ub_dot="[+]" || ub_dot="[ ]"
        [[ "$agh_status" == "active" ]] && agh_dot="[+]" || agh_dot="[ ]"

        local status_line="${ub_dot} Unbound: ${ub_status}   ${agh_dot} AdGuard: ${agh_status}"
        [[ "$DRY_RUN" == "true" ]] && status_line="[DRY-RUN]  ${status_line}"

        local label_action="Install / Deploy"
        if [[ "$ub_status" == "active" && "$agh_status" == "active" ]]; then
            label_action="Update / Repair"
        fi

        choice=$(whiptail_safe \
            --title " AdGuard Home + Unbound  v${SCRIPT_VERSION} " \
            --cancel-button "Quit" \
            --ok-button "Select" \
            --menu "${status_line}\n\nSelect an action:" 18 76 4 \
            "1" "  ${label_action} (Full Stack)" \
            "2" "  Change Upstream DNS (DoT Provider)" \
            "3" "  Diagnostics & Performance (Health, Stats, Benchmark)" \
            "4" "  Maintenance & Utilities (Tuning, Password, Uninstall)") || exit 0

        case $choice in
            1) menu_install_update "$ub_status" "$agh_status" ;;
            2) menu_change_upstream ;;
            3) menu_diagnostics ;;
            4) menu_maintenance ;;
        esac
    done
}

# --- Usage / Help ---

show_help() {
    echo -e "${BL}Usage:${CL} $0 [OPTIONS]"
    echo ""
    echo -e "${GN}Options:${CL}"
    echo -e "  ${YW}--install${CL}            Full automated installation (AdGuard Home + Unbound)"
    echo -e "  ${YW}--repair${CL}             Verify services while preserving existing configurations"
    echo -e "  ${YW}--retune${CL}             Preserve existing tuning and initialize missing defaults"
    echo -e "  ${YW}--unbound-only${CL}       Install or verify Unbound, preserving its configuration"
    echo -e "  ${YW}--update-unbound${CL}     Upgrade Unbound package via apk (distro version)"
    echo -e "  ${YW}--update-adguard${CL}     Upgrade AdGuard Home binary via built-in updater"
    echo -e "  ${YW}--update${CL}             Update this installer from GitHub"
    echo -e "  ${YW}--uninstall${CL}          Uninstall AdGuard Home and Unbound completely"
    echo -e "  ${YW}--health${CL}             Run full health check suite"
    echo -e "  ${YW}--stats${CL}              Display live Unbound cache statistics"
    echo -e "  ${YW}--benchmark${CL} [n]      Benchmark DNS latency (default: ${DEFAULT_BENCHMARK_QUERIES} queries)"
    echo -e "  ${YW}--benchmark-dnsperf${CL}   High-throughput stress test with dnsperf (10k queries)"
    echo -e "  ${YW}--upstream${CL} <name>    Set upstream provider (${VALID_UPSTREAMS[*]})"
    echo -e "  ${YW}--auto-upstream${CL}       Select DoT provider using DNS/UDP latency on port 53"
    echo -e "  ${YW}--dry-run${CL}            Simulate actions without modifying system"
    echo -e "  ${YW}--allow-proxmox-host${CL} Allow running directly on Proxmox VE host (not recommended)"
    echo -e "  ${YW}--help${CL}               Show this help message"
    echo ""
    echo -e "Without options: launches the interactive TUI menu."
    exit 0
}

_AGH_VER=""
get_agh_arch() {
    case "$(uname -m)" in
        x86_64) echo "amd64" ;;
        aarch64) echo "arm64" ;;
        armv7l) echo "armv7" ;;
        *) return 1 ;;
    esac
}

get_adguard_release_checksum() {
    local version="$1" file_name="$2"
    local release_json checksums_url checksums_file checksum

    release_json=$(fetch_json_api "https://api.github.com/repos/AdguardTeam/AdGuardHome/releases/tags/${version}") || return 1
    checksums_url=$(jq -r '.assets[]? | select(.name | test("checksums?\\.txt$"; "i")) | .browser_download_url' <<< "$release_json" | head -n1)
    [[ -n "$checksums_url" && "$checksums_url" != "null" ]] || return 1

    checksums_file=$(mktemp /tmp/agh_checksums.XXXXXX)
    if ! download_with_retry "$checksums_url" "$checksums_file" 3 >/dev/null; then
        rm -f "$checksums_file"
        return 1
    fi

    checksum=$(grep -F "$file_name" "$checksums_file" | head -n1 | grep -Eo '[a-fA-F0-9]{64}' | head -n1)
    rm -f "$checksums_file"

    [[ "$checksum" =~ ^[a-fA-F0-9]{64}$ ]] || return 1
    echo "$checksum"
}

download_adguard_release_tarball() {
    local version="$1" agh_arch="$2" output_file="$3"
    local file_name checksum url

    file_name="AdGuardHome_linux_${agh_arch}.tar.gz"
    url="https://github.com/AdguardTeam/AdGuardHome/releases/download/${version}/${file_name}"
    checksum=$(get_adguard_release_checksum "$version" "$file_name") || {
        msg_error "Checksum officiel introuvable pour ${file_name} (${version})"
        return 1
    }

    download_with_retry "$url" "$output_file" 3 "$checksum"
}

_prefetch_adguard() {
    [[ -f "$AGH_BINARY" ]] && return 0
    local agh_arch
    agh_arch=$(get_agh_arch) || return 1
    local ver
    ver=$(fetch_json_api "https://api.github.com/repos/AdguardTeam/AdGuardHome/releases/latest" | jq -r '.tag_name')
    [[ -z "$ver" || "$ver" == "null" ]] && return 1
    mkdir -p /tmp/agh_install
    download_adguard_release_tarball "$ver" "$agh_arch" "/tmp/agh_install/AGH.tar.gz" && _AGH_VER="$ver"
}

# --- Entry Point ---

main() {
    [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]] && show_help

    local command="" benchmark_queries="$DEFAULT_BENCHMARK_QUERIES"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)
                DRY_RUN=true
                shift
                ;;
            --allow-proxmox-host)
                ALLOW_PROXMOX_HOST=true
                shift
                ;;
            --upstream)
                [[ -n "${2:-}" ]] || { msg_error "--upstream requiert une valeur"; exit 1; }
                validate_upstream "$2" || exit 1
                SELECTED_UPSTREAM="$2"
                UPSTREAM_EXPLICIT=true
                shift 2
                ;;
            --auto-upstream)
                auto_benchmark_upstream || return 1
                UPSTREAM_EXPLICIT=true
                shift
                ;;
            --benchmark)
                [[ -z "$command" ]] || { msg_error "Plusieurs commandes détectées"; exit 1; }
                command="--benchmark"
                if [[ -n "${2:-}" && ! "${2:-}" =~ ^-- ]]; then
                    benchmark_queries="$2"
                    shift 2
                else
                    shift
                fi
                ;;
            --benchmark-dnsperf)
                [[ -z "$command" ]] || { msg_error "Plusieurs commandes détectées"; exit 1; }
                command="--benchmark-dnsperf"
                shift
                ;;
            --install|--repair|--unbound-only|--health|--stats|--update|--uninstall|--update-unbound|--update-adguard|--retune)
                [[ -z "$command" ]] || { msg_error "Plusieurs commandes détectées"; exit 1; }
                command="$1"
                shift
                ;;
            --help|-h)
                show_help
                ;;
            *)
                msg_error "Option inconnue: $1"
                show_help
                ;;
        esac
    done

    [[ "$DRY_RUN" == "true" ]] && msg_warn "Mode DRY-RUN actif — aucune modification système ne sera effectuée."

    check_root
    check_os
    check_proxmox_target
    check_dependencies

    case "$command" in
        --install)
            INTERACTIVE=false
            header_info
            STEP_TOTAL=4; STEP_CURRENT=0
            msg_step "Benchmark upstream DNS"
            if [[ "$UPSTREAM_EXPLICIT" == "false" && ! -f "$UNBOUND_CONF" && ! -f "$UNBOUND_CONF_NEW" ]]; then
                auto_benchmark_upstream || msg_warn "Nouvelle installation : Cloudflare utilisé par défaut."
            fi
            msg_step "Optimisations sysctl"
            apply_sysctl_tuning || return 1
            _prefetch_adguard &
            msg_step "Installation Unbound"
            if [[ "$UPSTREAM_EXPLICIT" == "true" ]]; then
                if ! install_unbound "$SELECTED_UPSTREAM"; then
                    wait 2>/dev/null || true
                    return 1
                fi
            else
                if ! install_unbound; then
                    wait 2>/dev/null || true
                    return 1
                fi
            fi
            msg_step "Installation AdGuard Home"
            wait 2>/dev/null || true
            install_adguard_home || return 1
            STEP_TOTAL=0
            msg_ok "Installation terminée !"
            ;;
        --repair|--unbound-only)
            INTERACTIVE=false
            header_info
            if [[ "$UPSTREAM_EXPLICIT" == "true" ]]; then
                install_unbound "$SELECTED_UPSTREAM" || return 1
            else
                install_unbound || return 1
            fi
            if [[ "$command" == "--repair" && -f "$AGH_YAML" ]]; then
                restart_service_safely AdGuardHome 30 || return 1
            fi
            msg_ok "Configuration existante conservée et services vérifiés."
            ;;
        --retune)
            if [[ "$UPSTREAM_EXPLICIT" == "true" ]]; then
                retune_stack "$SELECTED_UPSTREAM"
            else
                retune_stack
            fi
            ;;
        --health)
            header_info
            if [[ "$HEALTH_CHECKS_AVAILABLE" == "true" ]]; then
                run_full_health_check || true
            else
                msg_error "Module health_checks non disponible (lib/health_checks.sh manquant)"
                exit 1
            fi
            ;;
        --stats)
            header_info
            command -v unbound-control &>/dev/null || { msg_error "unbound-control non disponible"; exit 1; }
            unbound-control stats_noreset
            ;;
        --benchmark)
            header_info
            if [[ "$HEALTH_CHECKS_AVAILABLE" == "true" ]] && type benchmark_dns_performance &>/dev/null; then
                benchmark_dns_performance "$benchmark_queries"
            else
                msg_error "Benchmark indisponible (lib/health_checks.sh manquant)"
                exit 1
            fi
            ;;
        --benchmark-dnsperf)
            header_info
            if [[ "$HEALTH_CHECKS_AVAILABLE" == "true" ]] && type benchmark_dnsperf &>/dev/null; then
                benchmark_dnsperf 10000
            else
                msg_error "Benchmark dnsperf indisponible (lib/health_checks.sh manquant)"
                exit 1
            fi
            ;;
        --update)
            header_info
            update_script
            ;;
        --update-unbound)
            header_info
            update_unbound_daemon
            ;;
        --update-adguard)
            header_info
            update_adguard_daemon
            ;;
        --uninstall)
            header_info
            uninstall_all
            ;;
        "")
            show_menu
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
