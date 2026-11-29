#!/usr/bin/env bash
# ==========================================================================
# Test Suite for AdGuard Home & Unbound Installer
# ==========================================================================
# Automated testing framework for validation and health checks
# Usage: ./tests/test_suite.sh [--test <test_name>] [--verbose]
# ==========================================================================

# Note: No set -e because we need tests to continue even if some fail

# Colors
readonly GREEN='\033[0;32m'
readonly RED='\033[0;31m'
readonly YELLOW='\033[1;33m'
readonly NC='\033[0m' # No Color

# Source shared library for actual function implementations
SCRIPT_DIR_TEST="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "${SCRIPT_DIR_TEST}/../lib/common.sh" ]]; then
    # shellcheck source=lib/common.sh
    source "${SCRIPT_DIR_TEST}/../lib/common.sh"
fi

# Counters
TESTS_PASSED=0
TESTS_FAILED=0
TESTS_TOTAL=0

# Test mode
VERBOSE=${VERBOSE:-0}
SPECIFIC_TEST=""

# ==========================================================================
# TEST FRAMEWORK
# ==========================================================================

pass() {
    echo -e "${GREEN}[PASS]${NC} $1"
    ((TESTS_PASSED++))
    ((TESTS_TOTAL++))
}

fail() {
    echo -e "${RED}[FAIL]${NC} $1"
    ((TESTS_FAILED++))
    ((TESTS_TOTAL++))
}

skip() {
    echo -e "${YELLOW}[SKIP]${NC} $1"
}

assert_equals() {
    local expected="$1"
    local actual="$2"
    local message="${3:-Assertion failed}"

    if [[ "$expected" == "$actual" ]]; then
        pass "$message"
    else
        fail "$message (expected: '$expected', got: '$actual')"
    fi
}

assert_true() {
    local condition="$1"
    local message="${2:-Assertion failed}"

    if [[ "$condition" == "true" || "$condition" == "0" ]]; then
        pass "$message"
    else
        fail "$message (condition was false)"
    fi
}

assert_command_exists() {
    local command="$1"
    local message="${2:-Command $command should exist}"

    if command -v "$command" &>/dev/null; then
        pass "$message"
    else
        fail "$message"
    fi
}

# ==========================================================================
# UNIT TESTS - VALIDATION FUNCTIONS
# ==========================================================================

test_validate_ipv4() {
    echo ""
    echo "=== Testing IPv4 Validation ==="

    # Uses validate_ipv4 from lib/common.sh

    # Valid IPs
    if validate_ipv4 "192.168.1.1" 2>/dev/null; then
        pass "Valid IP: 192.168.1.1"
    else
        fail "Valid IP: 192.168.1.1"
    fi

    if validate_ipv4 "10.0.0.1" 2>/dev/null; then
        pass "Valid IP: 10.0.0.1"
    else
        fail "Valid IP: 10.0.0.1"
    fi

    # Invalid IPs
    if ! validate_ipv4 "256.1.1.1" 2>/dev/null; then
        pass "Invalid IP: 256.1.1.1 (octet > 255)"
    else
        fail "Invalid IP: 256.1.1.1 should be rejected"
    fi

    if ! validate_ipv4 "192.168.1" 2>/dev/null; then
        pass "Invalid IP: 192.168.1 (incomplete)"
    else
        fail "Invalid IP: 192.168.1 should be rejected"
    fi

    if ! validate_ipv4 "abc.def.ghi.jkl" 2>/dev/null; then
        pass "Invalid IP: abc.def.ghi.jkl (non-numeric)"
    else
        fail "Invalid IP: abc.def.ghi.jkl should be rejected"
    fi
}

test_validate_port() {
    echo ""
    echo "=== Testing Port Validation ==="

    # Uses validate_port from lib/common.sh

    # Valid ports
    if validate_port "80"; then
        pass "Valid port: 80"
    else
        fail "Valid port: 80"
    fi

    if validate_port "53"; then
        pass "Valid port: 53"
    else
        fail "Valid port: 53"
    fi

    if validate_port "65535"; then
        pass "Valid port: 65535 (max)"
    else
        fail "Valid port: 65535"
    fi

    # Invalid ports
    if ! validate_port "0"; then
        pass "Invalid port: 0 (too low)"
    else
        fail "Invalid port: 0 should be rejected"
    fi

    if ! validate_port "65536"; then
        pass "Invalid port: 65536 (too high)"
    else
        fail "Invalid port: 65536 should be rejected"
    fi

    if ! validate_port "abc"; then
        pass "Invalid port: abc (non-numeric)"
    else
        fail "Invalid port: abc should be rejected"
    fi
}

# ==========================================================================
# INTEGRATION TESTS - SYSTEM CHECKS
# ==========================================================================

test_system_requirements() {
    echo ""
    echo "=== Testing System Requirements ==="

    # Check if running on Linux
    if [[ "$(uname -s)" == "Linux" ]]; then
        pass "Running on Linux"
    else
        skip "Not running on Linux (tests may be limited)"
    fi

    # Check required commands
    for cmd in bash awk sed grep; do
        assert_command_exists "$cmd" "Command exists: $cmd"
    done

    # Check if /proc/meminfo exists
    if [[ "$(uname -s)" != "Linux" ]]; then
        skip "System info /proc/meminfo is Linux-only"
    elif [[ -f /proc/meminfo ]]; then
        pass "System info available: /proc/meminfo"
    else
        fail "System info missing: /proc/meminfo"
    fi
}

test_disk_space_check() {
    echo ""
    echo "=== Testing Disk Space Check ==="

    # Should have at least 10MB free on /tmp
    if check_disk_space "/tmp" 10; then
        pass "Sufficient disk space on /tmp (>10MB)"
    else
        fail "Insufficient disk space on /tmp"
    fi

    # Test non-existent path fallback
    if check_disk_space "/tmp/nonexistent/sub/path" 10; then
        pass "Check disk space on non-existent path falls back correctly"
    else
        fail "Check disk space fallback failed"
    fi
}

# ==========================================================================
# UNIT TESTS - DNS FUNCTIONS
# ==========================================================================

test_power_of_two() {
    echo ""
    echo "=== Testing Power of Two Calculation ==="

    assert_equals "1" "$(get_power_of_two 1)" "Power of 2 for 1"
    assert_equals "2" "$(get_power_of_two 2)" "Power of 2 for 2"
    assert_equals "2" "$(get_power_of_two 3)" "Power of 2 for 3"
    assert_equals "4" "$(get_power_of_two 4)" "Power of 2 for 4"
    assert_equals "4" "$(get_power_of_two 6)" "Power of 2 for 6"
    assert_equals "8" "$(get_power_of_two 8)" "Power of 2 for 8"
    assert_equals "8" "$(get_power_of_two 15)" "Power of 2 for 15"
}

# ==========================================================================
# FILE OPERATION TESTS
# ==========================================================================

test_atomic_write() {
    echo ""
    echo "=== Testing Atomic File Write ==="

    # Uses atomic_write from lib/common.sh

    local test_file="/tmp/test_atomic_$$"
    local test_content="Hello, World!"

    if atomic_write "$test_file" "$test_content"; then
        if [[ -f "$test_file" ]] && [[ "$(cat "$test_file")" == "$test_content" ]]; then
            pass "Atomic write successful"
        else
            fail "Atomic write: file content mismatch"
        fi
    else
        fail "Atomic write failed"
    fi

    rm -f "$test_file"
}

test_performance_defaults() {
    echo ""
    echo "=== Testing Performance Defaults ==="

    local script
    script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/install_unbound_interactive.sh"

    if grep -q 'cache-min-ttl:' "$script" && grep -q 'serve-expired-client-timeout:' "$script"; then
        pass "Unbound low-latency cache tuning present"
    else
        fail "Unbound low-latency cache tuning missing"
    fi

    if grep -q -- '--benchmark' "$script"; then
        pass "Benchmark CLI option present"
    else
        fail "Benchmark CLI option missing"
    fi

    if grep -q -- 'update_adguard_daemon' "$script" && grep -q -- '--update-adguard' "$script"; then
        pass "AdGuard Home self-update integration present"
    else
        fail "AdGuard Home self-update integration missing"
    fi

    local setup_script
    setup_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/setup.sh"
    if ! grep -qE 'exec (sudo )?bash \./install_unbound_interactive\.sh' "$setup_script"; then
        pass "setup.sh preserves EXIT trap (no exec before bash)"
    else
        fail "setup.sh uses exec before bash, bypassing cleanup trap"
    fi
}

test_power_of_two_edge() {
    echo ""
    echo "=== Testing Power of Two Edge Cases ==="

    assert_equals "1" "$(get_power_of_two 0)" "Power of 2 for 0"
    assert_equals "1" "$(get_power_of_two 1)" "Power of 2 for 1 (redundant)"
    assert_equals "1024" "$(get_power_of_two 2000)" "Power of 2 for 2000"
}

test_count_cpuset_cpus() {
    echo ""
    echo "=== Testing CPUSET CPU Counting ==="

    local result

    result=$(count_cpuset_cpus "0-3"); assert_equals "4" "$result" "Range 0-3"
    result=$(count_cpuset_cpus "0");    assert_equals "1" "$result" "Single CPU 0"
    result=$(count_cpuset_cpus "0,2,4"); assert_equals "3" "$result" "Multiple singles"
    result=$(count_cpuset_cpus "0-1,4-7"); assert_equals "6" "$result" "Mixed ranges"
    if result=$(count_cpuset_cpus ""); then
        fail "Empty cpuset should fail"
    else
        pass "Empty cpuset should fail"
    fi
}

test_performance_profile_boundaries() {
    echo ""
    echo "=== Testing Performance Profile Boundaries ==="

    local script
    script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/install_unbound_interactive.sh"

    local rams=(512 1024 2048 4096)
    local prev_rrset=0 prev_jostle=0 prev_client_timeout=0
    local ram result rrset msg qpt outgoing jostle client_timeout reply_ttl

    local all_results
    all_results=$(bash -c '
        source "$1"
        shift
        for ram in "$@"; do
            INTERACTIVE=false; CPU_CORES=4; RAM_MB="$ram"; _RESOURCES_CACHED=true
            calculate_optimized_settings
            echo "${ram}:${RRSET_CACHE_SIZE}:${MSG_CACHE_SIZE}:${QUERIES_PER_THREAD}:${OUTGOING_RANGE}:${JOSTLE_TIMEOUT}:${SERVE_EXPIRED_CLIENT_TIMEOUT}:${SERVE_EXPIRED_REPLY_TTL}"
        done
    ' _ "$script" "${rams[@]}" 2>/dev/null)

    while IFS= read -r line; do
        [[ -z "$line" ]] && continue

        ram=${line%%:*}; line=${line#*:}
        rrset=${line%%:*}; line=${line#*:}
        msg=${line%%:*}; line=${line#*:}
        qpt=${line%%:*}; line=${line#*:}
        outgoing=${line%%:*}; line=${line#*:}
        jostle=${line%%:*}; line=${line#*:}
        client_timeout=${line%%:*}
        reply_ttl=${line##*:}

        rrset=${rrset%m}
        msg=${msg%m}

        local diff=$(( rrset - msg * 2 ))
        (( diff < 0 )) && diff=$(( -diff ))
        if (( diff <= 1 )); then
            pass "${ram}MB: ratio cache rrset/msg optimal (~2:1)"
        else
            fail "${ram}MB: ratio cache invalide rrset=${rrset} msg=${msg}"
        fi

        if (( rrset >= prev_rrset )); then
            pass "${ram}MB: cache rrset non décroissant (${rrset}m)"
        else
            fail "${ram}MB: cache rrset décroissant (${rrset}m < ${prev_rrset}m)"
        fi

        if (( qpt >= 512 && qpt <= 4096 )); then
            pass "${ram}MB: num-queries-per-thread borné (${qpt})"
        else
            fail "${ram}MB: num-queries-per-thread hors bornes (${qpt})"
        fi

        if (( outgoing >= 512 && outgoing <= 16384 )); then
            pass "${ram}MB: outgoing-range borné (${outgoing})"
        else
            fail "${ram}MB: outgoing-range hors bornes (${outgoing})"
        fi

        if (( jostle >= 80 && jostle <= 500 )); then
            pass "${ram}MB: jostle-timeout borné (${jostle})"
        else
            fail "${ram}MB: jostle-timeout hors bornes (${jostle})"
        fi

        if (( client_timeout == 0 || (client_timeout >= 200 && client_timeout <= 2500) )); then
            pass "${ram}MB: serve-expired-client-timeout borné (${client_timeout})"
        else
            fail "${ram}MB: serve-expired-client-timeout hors bornes (${client_timeout})"
        fi

        # Mode agressif: reply_ttl peut être 10 (expérimental), valeur basse
        if (( reply_ttl >= 10 && reply_ttl <= 120 )); then
            pass "${ram}MB: serve-expired-reply-ttl valide (${reply_ttl})"
        else
            fail "${ram}MB: serve-expired-reply-ttl invalide (${reply_ttl})"
        fi

        if (( jostle >= prev_jostle )); then
            pass "${ram}MB: jostle-timeout non décroissant (${jostle})"
        else
            fail "${ram}MB: jostle-timeout décroissant (${jostle} < ${prev_jostle})"
        fi

        if (( client_timeout >= prev_client_timeout )); then
            pass "${ram}MB: serve-expired-client-timeout non décroissant (${client_timeout})"
        else
            fail "${ram}MB: serve-expired-client-timeout décroissant (${client_timeout} < ${prev_client_timeout})"
        fi

        prev_rrset=$rrset
        prev_jostle=$jostle
        prev_client_timeout=$client_timeout
    done <<< "$all_results"
}

test_validate_ipv4_edge() {
    echo ""
    echo "=== Testing IPv4 Validation Edge Cases ==="

    # Uses validate_ipv4 from lib/common.sh

    if validate_ipv4 "0.0.0.0" 2>/dev/null; then
        pass "Valid IP: 0.0.0.0 (min)"
    else
        fail "Valid IP: 0.0.0.0 should be accepted"
    fi

    if validate_ipv4 "255.255.255.255" 2>/dev/null; then
        pass "Valid IP: 255.255.255.255 (max)"
    else
        fail "Valid IP: 255.255.255.255 should be accepted"
    fi

    if ! validate_ipv4 "" 2>/dev/null; then
        pass "Invalid IP: empty string"
    else
        fail "Invalid IP: empty string should be rejected"
    fi

    if validate_ipv4 "192.168.1.01" 2>/dev/null; then
        pass "IP with leading zeros: 192.168.1.01 (decimally valid)"
    else
        fail "IP with leading zeros: 192.168.1.01 should be accepted"
    fi
}

test_global_update_preserves_unbound_config() {
    echo ""
    echo "=== Testing Global Update Configuration Preservation ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script expected_operations
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-update-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/conf.d"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/main.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/conf.d/installer.conf\"|" \
        "$script" > "${test_dir}/install.sh"
    script="${test_dir}/install.sh"

    cat > "${test_dir}/conf.d/installer.conf" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
    do-ip6: no
    serve-expired-ttl: 172800
    # Custom configuration must be retained.
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF
    cp "${test_dir}/conf.d/installer.conf" "${test_dir}/before.conf"
    printf 'include: "%s/conf.d/*.conf"\n' "$test_dir" > "${test_dir}/main.conf"

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        whiptail_safe() { printf "1\n"; }
        whiptail() { :; }
        rc-service() { :; }
        header_info() { :; }
        msg_info() { :; }
        msg_step() { :; }
        msg_ok() { :; }
        msg_error() { :; }
        update_script() {
            [[ "${test_script_fails:-false}" == "false" ]] || return 1
            echo "script" >> "${test_dir}/operations"
        }
        apk() { echo "apk $*" >> "${test_dir}/operations"; }
        update_unbound_daemon() { echo "unbound" >> "${test_dir}/operations"; }
        update_adguard_daemon() { echo "adguard" >> "${test_dir}/operations"; }
        get_system_resources() { CPU_CORES=4; RAM_MB=2048; }
        apply_sysctl_tuning() {
            [[ "${test_sysctl_fails:-false}" == "false" ]] || return 1
            echo "sysctl" >> "${test_dir}/operations"
        }
        install_unbound() {
            calculate_optimized_settings
            [[ "$DRY_RUN" == "true" ]] || echo "regenerated" > "$UNBOUND_CONF_NEW"
        }
        unbound-checkconf() { [[ "${test_invalid:-false}" == "false" ]]; }
        restart_service_safely() { [[ "${test_restart_fails:-false}" == "false" ]]; }
        setup_unbound_tmpfs() { echo "tmpfs" >> "${test_dir}/operations"; }
        setup_unbound_openrc_tuning() { echo "openrc" >> "${test_dir}/operations"; }
        prewarm_unbound_cache() {
            echo "${NUM_THREADS:-missing}" > "${test_dir}/prewarm-threads"
            echo "prewarm" >> "${test_dir}/operations"
        }

        menu_install_update active active
        cp "$UNBOUND_CONF_NEW" "${test_dir}/after-update.conf"
        cp "${test_dir}/operations" "${test_dir}/after-update.operations"
        cp "${test_dir}/prewarm-threads" "${test_dir}/after-update.threads"
        retune_stack

        set +e
        test_invalid=true
        ( set -e; menu_install_update active active )
        invalid_status=$?
        if [[ "$invalid_status" -eq 0 ]]; then
            echo "accepted" > "${test_dir}/invalid-result"
        else
            echo "rejected" > "${test_dir}/invalid-result"
        fi

        test_invalid=false
        test_restart_fails=true
        ( set -e; menu_install_update active active )
        restart_status=$?
        if [[ "$restart_status" -eq 0 ]]; then
            echo "accepted" > "${test_dir}/restart-result"
        else
            echo "rejected" > "${test_dir}/restart-result"
        fi

        test_restart_fails=false
        test_sysctl_fails=true
        ( set -e; menu_install_update active active )
        tuning_status=$?
        if [[ "$tuning_status" -eq 0 ]]; then
            echo "accepted" > "${test_dir}/tuning-result"
        else
            echo "rejected" > "${test_dir}/tuning-result"
        fi
        set -e

        test_sysctl_fails=false
        DRY_RUN=true
        test_invalid=true
        test_restart_fails=true
        if retune_stack; then
            echo "completed" > "${test_dir}/dry-run-result"
        else
            echo "rejected" > "${test_dir}/dry-run-result"
        fi

        DRY_RUN=false
        test_invalid=false
        test_restart_fails=false
        test_sysctl_fails=true
        if menu_install_update active active; then
            echo accepted > "${test_dir}/conditional-tuning-result"
        else
            echo rejected > "${test_dir}/conditional-tuning-result"
        fi
        test_sysctl_fails=false
        test_script_fails=true
        if menu_install_update active active; then
            echo accepted > "${test_dir}/conditional-script-result"
        else
            echo rejected > "${test_dir}/conditional-script-result"
        fi
    ' _ "$script" "$test_dir" > "${test_dir}/output" 2>&1; then
        if cmp -s "${test_dir}/before.conf" "${test_dir}/after-update.conf"; then
            pass "Global update preserves the entire custom Unbound configuration"
        else
            fail "Global update overwrote the custom Unbound configuration"
        fi

        expected_operations=$(printf '%s\n' \
            "script" "apk update -q" "apk upgrade --no-cache" "unbound" "adguard" \
            "sysctl" "tmpfs" "openrc" "prewarm")
        assert_equals "$expected_operations" "$(< "${test_dir}/after-update.operations")" \
            "Global update retains software updates and other tuning"
        if [[ "$(< "${test_dir}/after-update.threads")" =~ ^[1-9][0-9]*$ ]]; then
            pass "Global update initializes the thread count used for cache prewarming"
        else
            fail "Global update did not initialize the cache prewarming thread count"
        fi
        if cmp -s "${test_dir}/before.conf" "${test_dir}/conf.d/installer.conf"; then
            pass "Explicit retune preserves the custom Unbound configuration"
        else
            fail "Explicit retune overwrote the custom Unbound configuration"
        fi
        assert_equals "rejected" "$(< "${test_dir}/invalid-result")" \
            "Global update rejects invalid Unbound configuration"
        assert_equals "rejected" "$(< "${test_dir}/restart-result")" \
            "Global update reports Unbound restart failure"
        assert_equals "rejected" "$(< "${test_dir}/tuning-result")" \
            "Global update reports tuning failure"
        assert_equals "completed" "$(< "${test_dir}/dry-run-result")" \
            "Preserving configuration in dry-run does not validate or restart"
        if [[ "$(< "${test_dir}/conditional-tuning-result")" == "rejected" &&
            "$(< "${test_dir}/conditional-script-result")" == "rejected" ]]; then
            pass "Global update propagates failures even when called conditionally"
        else
            fail "Global update reported success after a failed step"
        fi
    else
        fail "Global update test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/conf.d/installer.conf" "${test_dir}/lib/common.sh" \
        "${test_dir}/install.sh" "${test_dir}/main.conf" "${test_dir}/before.conf" \
        "${test_dir}/after-update.conf" "${test_dir}/operations" \
        "${test_dir}/after-update.operations" "${test_dir}/prewarm-threads" \
        "${test_dir}/after-update.threads" "${test_dir}/invalid-result" \
        "${test_dir}/restart-result" "${test_dir}/tuning-result" \
        "${test_dir}/dry-run-result" "${test_dir}/conditional-tuning-result" \
        "${test_dir}/conditional-script-result" "${test_dir}/output"
    rmdir "${test_dir}/lib" "${test_dir}/conf.d" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_quad9_is_not_selectable() {
    echo ""
    echo "=== Testing Upstream Selection ==="

    local failures_before="$TESTS_FAILED"
    local script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if bash -c '
        source "$1"
        trap - EXIT ERR
        if validate_upstream quad9 >/dev/null 2>&1; then
            exit 1
        fi
        validate_upstream cloudflare >/dev/null 2>&1 &&
            validate_upstream google >/dev/null 2>&1 &&
            validate_upstream adguard >/dev/null 2>&1
    ' _ "$script"; then
        pass "Quad9 cannot be selected; supported providers remain available"
    else
        fail "Quad9 was accepted or a supported provider was rejected"
    fi
    (( TESTS_FAILED == failures_before ))
}

test_quad9_migration_preserves_config() {
    echo ""
    echo "=== Testing Safe Quad9 Migration ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script backup found_backup=false
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-quad9-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/conf.d"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/unbound.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/conf.d/installer.conf\"|" \
        "$script" > "${test_dir}/install.sh"
    printf 'include: "%s/conf.d/*.conf"\n' "$test_dir" > "${test_dir}/unbound.conf"

    cat > "${test_dir}/mixed.before" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
    # Keep comments and all other custom settings.
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 9.9.9.9@853#dns.quad9.net
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF
    cat > "${test_dir}/mixed.expected" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
    # Keep comments and all other custom settings.
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF
    cat > "${test_dir}/only.before" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 9.9.9.9@853#dns.quad9.net
EOF
    cat > "${test_dir}/only.expected" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        validation_mode=normal
        restart_mode=normal
        rc-service() { :; }
        header_info() { :; }
        msg_info() { :; }
        msg_step() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        get_system_resources() { CPU_CORES=4; RAM_MB=2048; }
        apply_sysctl_tuning() { :; }
        setup_unbound_tmpfs() { :; }
        setup_unbound_openrc_tuning() { :; }
        prewarm_unbound_cache() { :; }
        unbound-checkconf() {
            if [[ "$validation_mode" == "reject_cloudflare" ]] &&
                grep -qF "1.1.1.1@853" "$UNBOUND_CONF_NEW"; then
                return 1
            fi
            return 0
        }
        restart_service_safely() {
            if [[ "$restart_mode" == "reject_cloudflare" ]]; then
                if grep -qF "1.1.1.1@853" "$UNBOUND_CONF_NEW"; then
                    return 1
                fi
                echo restored > "${test_dir}/restart-restored"
            fi
            return 0
        }

        cp "${test_dir}/mixed.before" "$UNBOUND_CONF_NEW"
        retune_stack
        cp "$UNBOUND_CONF_NEW" "${test_dir}/mixed.after"

        cp "${test_dir}/only.before" "$UNBOUND_CONF_NEW"
        retune_stack
        cp "$UNBOUND_CONF_NEW" "${test_dir}/only.after"

        cp "${test_dir}/only.before" "$UNBOUND_CONF_NEW"
        validation_mode=reject_cloudflare
        if retune_stack; then
            echo accepted > "${test_dir}/validation.result"
        else
            echo rejected > "${test_dir}/validation.result"
        fi
        cp "$UNBOUND_CONF_NEW" "${test_dir}/validation.after"

        cp "${test_dir}/only.before" "$UNBOUND_CONF_NEW"
        validation_mode=normal
        restart_mode=reject_cloudflare
        if retune_stack; then
            echo accepted > "${test_dir}/restart.result"
        else
            echo rejected > "${test_dir}/restart.result"
        fi
        cp "$UNBOUND_CONF_NEW" "${test_dir}/restart.after"

        cp "${test_dir}/only.before" "$UNBOUND_CONF_NEW"
        DRY_RUN=true
        retune_stack
        cp "$UNBOUND_CONF_NEW" "${test_dir}/dry-run.after"
    ' _ "${test_dir}/install.sh" "$test_dir" > "${test_dir}/output" 2>&1; then
        if cmp -s "${test_dir}/mixed.expected" "${test_dir}/mixed.after"; then
            pass "Quad9 is removed without altering other custom settings"
        else
            fail "Quad9 removal changed or failed to preserve the mixed configuration"
        fi
        if cmp -s "${test_dir}/only.expected" "${test_dir}/only.after"; then
            pass "Cloudflare is added when Quad9 was the only forwarder"
        else
            fail "Quad9-only configuration was not safely migrated to Cloudflare"
        fi
        if [[ "$(< "${test_dir}/validation.result")" == "rejected" ]] &&
            cmp -s "${test_dir}/only.before" "${test_dir}/validation.after"; then
            pass "Invalid migrated configuration is rejected and restored"
        else
            fail "Invalid migrated configuration was not rejected and restored"
        fi
        if [[ "$(< "${test_dir}/restart.result")" == "rejected" ]] &&
            [[ -f "${test_dir}/restart-restored" ]] &&
            cmp -s "${test_dir}/only.before" "${test_dir}/restart.after"; then
            pass "Failed restart restores the original configuration and service"
        else
            fail "Failed restart did not restore the original configuration and service"
        fi
        if cmp -s "${test_dir}/only.before" "${test_dir}/dry-run.after"; then
            pass "Dry-run leaves Quad9 configuration untouched"
        else
            fail "Dry-run changed the Quad9 configuration"
        fi
        for backup in "${test_dir}/conf.d/"*.backup.*; do
            [[ -f "$backup" ]] || continue
            if cmp -s "${test_dir}/mixed.before" "$backup"; then
                found_backup=true
            fi
        done
        assert_equals "true" "$found_backup" "Original configuration is backed up before migration"
    else
        fail "Quad9 migration test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/conf.d/"*.backup.* "${test_dir}/conf.d/installer.conf" \
        "${test_dir}/lib/common.sh" "${test_dir}/install.sh" "${test_dir}/unbound.conf" \
        "${test_dir}/mixed.before" "${test_dir}/mixed.expected" "${test_dir}/mixed.after" \
        "${test_dir}/only.before" "${test_dir}/only.expected" "${test_dir}/only.after" \
        "${test_dir}/validation.result" "${test_dir}/validation.after" \
        "${test_dir}/restart.result" "${test_dir}/restart.after" \
        "${test_dir}/restart-restored" "${test_dir}/dry-run.after" "${test_dir}/output"
    rmdir "${test_dir}/lib" "${test_dir}/conf.d" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_quad9_includes_and_backups() {
    echo ""
    echo "=== Testing Included Configurations and Backups ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-includes-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/conf.d"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/unbound.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/conf.d/root.conf\"|" \
        "$script" > "${test_dir}/install.sh"
    cat > "${test_dir}/root.before" <<'EOF'
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 9.9.9.11@853#dns11.quad9.net
    forward-addr: 2620:fe::fe@853#dns.quad9.net
    forward-host: dns.quad9.net@853
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
EOF
    cat > "${test_dir}/root.expected" <<'EOF'
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
EOF
    cat > "${test_dir}/private.before" <<'EOF'
forward-zone:
    name: "example.com."
    forward-host: dns.quad9.net
    forward-addr: 192.0.2.53
EOF
    cat > "${test_dir}/private.expected" <<'EOF'
forward-zone:
    name: "example.com."
    forward-addr: 192.0.2.53
EOF
    cat > "${test_dir}/global-root.before" <<'EOF'
forward-zone:
    name: "."
    forward-addr: 9.9.9.9@853#dns.quad9.net
EOF
    cat > "${test_dir}/global-root.expected" <<'EOF'
forward-zone:
    name: "."
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF
    cat > "${test_dir}/alias-root.before" <<'EOF'
forward-zone:
    name: "."
    forward-ssl-upstream: yes
    forward-addr: 9.9.9.9@853#dns.quad9.net
EOF
    cat > "${test_dir}/alias-root.expected" <<'EOF'
forward-zone:
    name: "."
    forward-ssl-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
EOF
    cat > "${test_dir}/global-google.expected" <<'EOF'
forward-zone:
    name: "."
    forward-addr: 8.8.8.8@853#dns.google
    forward-addr: 8.8.4.4@853#dns.google
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
EOF
    printf 'server:\n    username: ""\n    chroot: ""\n    directory: "%s"\n    cache-min-ttl: 300\n' \
        "$test_dir" > "${test_dir}/main.before"
    printf 'include: "%s/conf.d/root.conf"\ninclude: "%s/conf.d/private.conf"\n' \
        "$test_dir" "$test_dir" >> "${test_dir}/main.before"
    printf 'server:\n    verbosity: 1\n' > "${test_dir}/external.conf"

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        msg_info() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        unbound-checkconf() { :; }
        restart_service_safely() { echo restarted >> "${test_dir}/restarts"; }
        reset_fixture() {
            cp "${test_dir}/main.before" "$UNBOUND_CONF"
            cp "${test_dir}/root.before" "${test_dir}/conf.d/root.conf"
            cp "${test_dir}/private.before" "${test_dir}/conf.d/private.conf"
            cp "${test_dir}/root.before" "${test_dir}/conf.d/inactive.conf"
        }

        reset_fixture
        printf "include: \"%s/external.conf\"\n" "$test_dir" >> "$UNBOUND_CONF"
        cp "$UNBOUND_CONF" "${test_dir}/external-main.before"
        if preserve_unbound_configuration; then
            echo accepted > "${test_dir}/external.result"
        else
            echo rejected > "${test_dir}/external.result"
        fi
        cp "$UNBOUND_CONF" "${test_dir}/external-main.after"
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/external-root.after"
        [[ ! -e "${test_dir}/restarts" ]] && echo unchanged > "${test_dir}/external-restarts"

        reset_fixture
        if type -P unbound-checkconf >/dev/null; then
            if command unbound-checkconf "$UNBOUND_CONF" > "${test_dir}/real-before.output" 2>&1; then
                echo valid > "${test_dir}/real-before.result"
            else
                echo invalid > "${test_dir}/real-before.result"
            fi
        fi
        preserve_unbound_configuration
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/root.after"
        cp "${test_dir}/conf.d/private.conf" "${test_dir}/private.after"
        cp "${test_dir}/conf.d/inactive.conf" "${test_dir}/inactive.after"
        if type -P unbound-checkconf >/dev/null; then
            if command unbound-checkconf "$UNBOUND_CONF" > "${test_dir}/real-checkconf.output" 2>&1; then
                echo valid > "${test_dir}/real-checkconf.result"
            else
                echo invalid > "${test_dir}/real-checkconf.result"
            fi
        fi

        reset_fixture
        rm -f "${test_dir}/restarts"
        mktemp() {
            if [[ "$1" == *root.conf.backup.* ]]; then return 1; fi
            command mktemp "$@"
        }
        if preserve_unbound_configuration; then
            echo accepted > "${test_dir}/backup.result"
        else
            echo rejected > "${test_dir}/backup.result"
        fi
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/backup-root.after"
        cp "${test_dir}/conf.d/private.conf" "${test_dir}/backup-private.after"
        [[ ! -e "${test_dir}/restarts" ]] && echo unchanged > "${test_dir}/backup-restarts"

        unset -f mktemp
        printf "server:\n    tls-upstream: yes\ninclude: \"%s/conf.d/root.conf\"\n" \
            "$test_dir" > "$UNBOUND_CONF"
        cp "${test_dir}/global-root.before" "${test_dir}/conf.d/root.conf"
        preserve_unbound_configuration
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/global-root.after"

        cp "${test_dir}/global-root.before" "${test_dir}/conf.d/root.conf"
        if preserve_unbound_configuration google; then
            echo accepted > "${test_dir}/global-google.result"
        else
            echo rejected > "${test_dir}/global-google.result"
        fi
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/global-google.after"

        printf "include: \"%s/conf.d/root.conf\"\n" "$test_dir" > "$UNBOUND_CONF"
        cp "${test_dir}/alias-root.before" "${test_dir}/conf.d/root.conf"
        preserve_unbound_configuration
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/alias-root.after"

        printf "server:\n    tls-upstream: yes\n    ssl-upstream: no\ninclude: \"%s/conf.d/root.conf\"\n" \
            "$test_dir" > "$UNBOUND_CONF"
        cp "${test_dir}/global-root.before" "${test_dir}/conf.d/root.conf"
        rm -f "${test_dir}/restarts"
        if preserve_unbound_configuration; then
            echo accepted > "${test_dir}/ambiguous-tls.result"
        else
            echo rejected > "${test_dir}/ambiguous-tls.result"
        fi
        cp "${test_dir}/conf.d/root.conf" "${test_dir}/ambiguous-tls.after"
        [[ ! -e "${test_dir}/restarts" ]] && echo unchanged > "${test_dir}/ambiguous-tls-restarts"
        :
    ' _ "${test_dir}/install.sh" "$test_dir" > "${test_dir}/output" 2>&1; then
        if [[ "$(< "${test_dir}/external.result")" == "rejected" ]] &&
            cmp -s "${test_dir}/external-main.before" "${test_dir}/external-main.after" &&
            cmp -s "${test_dir}/root.before" "${test_dir}/external-root.after" &&
            [[ -f "${test_dir}/external-restarts" ]]; then
            pass "Unsupported external includes are rejected without modifying or restarting Unbound"
        else
            fail "External includes were not rejected safely"
        fi
        if cmp -s "${test_dir}/root.expected" "${test_dir}/root.after" &&
            cmp -s "${test_dir}/private.expected" "${test_dir}/private.after" &&
            cmp -s "${test_dir}/root.before" "${test_dir}/inactive.after"; then
            pass "Included files migrate Quad9 variants while inactive configurations remain unchanged"
        else
            fail "Included or inactive configuration files were modified incorrectly"
        fi
        if [[ -f "${test_dir}/real-checkconf.result" ]]; then
            if [[ "$(< "${test_dir}/real-before.result")" == "valid" &&
                "$(< "${test_dir}/real-checkconf.result")" == "valid" ]]; then
                pass "Original and migrated configurations pass the real unbound-checkconf"
            else
                fail "Original or migrated configuration fails the real unbound-checkconf"
                cat "${test_dir}/real-before.output"
                cat "${test_dir}/real-checkconf.output"
            fi
        else
            echo "[SKIP] Real unbound-checkconf is not installed"
        fi
        if [[ "$(< "${test_dir}/backup.result")" == "rejected" ]] &&
            cmp -s "${test_dir}/root.before" "${test_dir}/backup-root.after" &&
            cmp -s "${test_dir}/private.before" "${test_dir}/backup-private.after" &&
            [[ -f "${test_dir}/backup-restarts" ]]; then
            pass "Backup failure leaves all included files and the service unchanged"
        else
            fail "Backup failure did not preserve all included files"
        fi
        if cmp -s "${test_dir}/global-root.expected" "${test_dir}/global-root.after" &&
            cmp -s "${test_dir}/alias-root.expected" "${test_dir}/alias-root.after"; then
            pass "Global and alias TLS settings retain authenticated Cloudflare forwarders"
        else
            fail "Quad9 migration did not respect global or alias TLS settings"
        fi
        if [[ "$(< "${test_dir}/global-google.result")" == "accepted" ]] &&
            cmp -s "${test_dir}/global-google.expected" "${test_dir}/global-google.after"; then
            pass "Explicit provider changes work with global TLS"
        else
            fail "Explicit provider change rejected or misconfigured global TLS"
        fi
        if [[ "$(< "${test_dir}/ambiguous-tls.result")" == "rejected" ]] &&
            cmp -s "${test_dir}/global-root.before" "${test_dir}/ambiguous-tls.after" &&
            [[ -f "${test_dir}/ambiguous-tls-restarts" ]]; then
            pass "Conflicting global TLS settings are left unchanged"
        else
            fail "Conflicting global TLS settings were modified"
        fi
    else
        fail "Included configuration safety test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/conf.d/"*.conf "${test_dir}/conf.d/"*.backup.* \
        "${test_dir}/lib/common.sh" "${test_dir}/install.sh" "${test_dir}/unbound.conf" \
        "${test_dir}/main.before" "${test_dir}/root.before" "${test_dir}/root.expected" \
        "${test_dir}/private.before" "${test_dir}/private.expected" "${test_dir}/external.conf" \
        "${test_dir}/global-root.before" "${test_dir}/global-root.expected" "${test_dir}/global-root.after" \
        "${test_dir}/alias-root.before" "${test_dir}/alias-root.expected" "${test_dir}/alias-root.after" \
        "${test_dir}/global-google.expected" "${test_dir}/global-google.result" "${test_dir}/global-google.after" \
        "${test_dir}/ambiguous-tls.result" "${test_dir}/ambiguous-tls.after" "${test_dir}/ambiguous-tls-restarts" \
        "${test_dir}/external-main.before" "${test_dir}/external-main.after" \
        "${test_dir}/external-root.after" "${test_dir}/external.result" \
        "${test_dir}/external-restarts" "${test_dir}/root.after" "${test_dir}/private.after" \
        "${test_dir}/inactive.after" "${test_dir}/real-checkconf.result" \
        "${test_dir}/real-checkconf.output" "${test_dir}/real-before.result" \
        "${test_dir}/real-before.output" "${test_dir}/backup.result" \
        "${test_dir}/backup-root.after" "${test_dir}/backup-private.after" \
        "${test_dir}/backup-restarts" "${test_dir}/restarts" "${test_dir}/output"
    rmdir "${test_dir}/lib" "${test_dir}/conf.d" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_existing_stack_preserves_customizations() {
    echo ""
    echo "=== Testing Existing Stack Customizations ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-existing-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/conf.d"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/unbound.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/conf.d/installer.conf\"|" \
        -e "s|^readonly AGH_BINARY=.*|readonly AGH_BINARY=\"${test_dir}/adguard\"|" \
        -e "s|^readonly AGH_YAML=.*|readonly AGH_YAML=\"${test_dir}/adguard.yaml\"|" \
        "$script" > "${test_dir}/install.sh"
    printf 'include: "%s/conf.d/*.conf"\n' "$test_dir" > "${test_dir}/unbound.conf"
    printf '#!/bin/sh\nexit 0\n' > "${test_dir}/adguard"
    chmod +x "${test_dir}/adguard"
    cat > "${test_dir}/unbound.before" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
    # Keep this customized cache policy.
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
    forward-addr: 1.0.0.1@853#cloudflare-dns.com
forward-zone:
    name: "example.com."
    forward-addr: 192.0.2.53
EOF
    cat > "${test_dir}/unbound.google" <<'EOF'
server:
    cache-min-ttl: 300
    qname-minimisation: yes
    # Keep this customized cache policy.
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-addr: 8.8.8.8@853#dns.google
    forward-addr: 8.8.4.4@853#dns.google
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
forward-zone:
    name: "example.com."
    forward-addr: 192.0.2.53
EOF
    cat > "${test_dir}/adguard.before" <<'EOF'
dns:
  upstream_dns:
    - 127.0.0.1:5335
  fallback_dns:
    - tls://1.1.1.1
  bootstrap_dns:
    - 94.140.14.14
  enable_dnssec: true
  cache_enabled: true
EOF

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        whiptail_safe() {
            local previous="" item
            for item in "$@"; do
                if [[ "$item" == *Google* ]]; then
                    printf "%s\n" "$previous"
                    return 0
                fi
                previous="$item"
            done
            return 1
        }
        whiptail() { :; }
        header_info() { :; }
        msg_info() { :; }
        msg_step() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        check_root() { :; }
        check_os() { :; }
        check_proxmox_target() { :; }
        check_dependencies() { :; }
        get_system_resources() { CPU_CORES=4; RAM_MB=2048; }
        apk() { :; }
        unbound() { echo "Version 1.20.0"; }
        has_ipv6_connectivity() { return 1; }
        run_cmd() { :; }
        mkdir() { :; }
        chown() { :; }
        chmod() { :; }
        unbound-control-setup() { :; }
        repair_unbound_trust_anchor() { :; }
        refresh_root_hints_if_needed() { :; }
        unbound-checkconf() { :; }
        rc-service() { :; }
        rc-update() { :; }
        restart_service_safely() { :; }
        python3() {
            if [[ $# -eq 1 && "$1" == "-" ]]; then
                echo attempted >> "${test_dir}/adguard-rewrite.called"
                return 0
            fi
            command python3 "$@"
        }
        apply_sysctl_tuning() { :; }
        setup_unbound_tmpfs() { :; }
        setup_unbound_openrc_tuning() { :; }
        prewarm_unbound_cache() { :; }
        _prefetch_adguard() { :; }
        update_adguard_daemon() { :; }
        auto_benchmark_upstream() {
            echo benchmark > "${test_dir}/benchmark.called"
            SELECTED_UPSTREAM=google
        }
        reset_fixture() {
            cp "${test_dir}/unbound.before" "$UNBOUND_CONF_NEW"
            cp "${test_dir}/adguard.before" "$AGH_YAML"
            SELECTED_UPSTREAM=cloudflare
            UPSTREAM_EXPLICIT=false
        }

        reset_fixture
        menu_change_upstream
        cp "$UNBOUND_CONF_NEW" "${test_dir}/menu.after"
        cp "$AGH_YAML" "${test_dir}/menu-adguard.after"

        reset_fixture
        main --repair
        cp "$UNBOUND_CONF_NEW" "${test_dir}/repair.after"
        cp "$AGH_YAML" "${test_dir}/repair-adguard.after"

        reset_fixture
        main --unbound-only
        cp "$UNBOUND_CONF_NEW" "${test_dir}/unbound-only.after"
        cp "$AGH_YAML" "${test_dir}/unbound-only-adguard.after"

        reset_fixture
        main --upstream google --repair
        cp "$UNBOUND_CONF_NEW" "${test_dir}/explicit.after"
        cp "$AGH_YAML" "${test_dir}/explicit-adguard.after"

        reset_fixture
        main --install
        cp "$UNBOUND_CONF_NEW" "${test_dir}/install.after"
        cp "$AGH_YAML" "${test_dir}/install-adguard.after"

        python3() { return 1; }
        create_backup() { :; }
        restart_service_safely() { echo restarted > "${test_dir}/failed-config-restart"; }
        if configure_adguard_upstream; then
            echo accepted > "${test_dir}/failed-config.result"
        else
            echo rejected > "${test_dir}/failed-config.result"
        fi
    ' _ "${test_dir}/install.sh" "$test_dir" > "${test_dir}/output" 2>&1; then
        if cmp -s "${test_dir}/unbound.google" "${test_dir}/menu.after" &&
            cmp -s "${test_dir}/adguard.before" "${test_dir}/menu-adguard.after"; then
            pass "Changing DNS only replaces the selected Unbound forwarders"
        else
            fail "Changing DNS overwrote unrelated Unbound or AdGuard settings"
        fi
        if cmp -s "${test_dir}/unbound.before" "${test_dir}/repair.after" &&
            cmp -s "${test_dir}/adguard.before" "${test_dir}/repair-adguard.after"; then
            pass "Repair preserves existing Unbound and AdGuard settings"
        else
            fail "Repair overwrote existing Unbound or AdGuard settings"
        fi
        if cmp -s "${test_dir}/unbound.before" "${test_dir}/unbound-only.after" &&
            cmp -s "${test_dir}/adguard.before" "${test_dir}/unbound-only-adguard.after"; then
            pass "Unbound-only preserves existing stack settings"
        else
            fail "Unbound-only overwrote existing stack settings"
        fi
        if cmp -s "${test_dir}/unbound.google" "${test_dir}/explicit.after" &&
            cmp -s "${test_dir}/adguard.before" "${test_dir}/explicit-adguard.after"; then
            pass "Explicit CLI upstream changes only the selected forwarders"
        else
            fail "Explicit CLI upstream overwrote unrelated settings"
        fi
        if cmp -s "${test_dir}/unbound.before" "${test_dir}/install.after" &&
            cmp -s "${test_dir}/adguard.before" "${test_dir}/install-adguard.after" &&
            [[ ! -e "${test_dir}/benchmark.called" ]]; then
            pass "Installing over an existing stack preserves settings without selecting a new DNS"
        else
            fail "Installing over an existing stack changed settings or selected a new DNS"
        fi
        if [[ ! -e "${test_dir}/adguard-rewrite.called" ]]; then
            pass "Existing AdGuard configuration is never rewritten by these operations"
        else
            fail "An operation attempted to rewrite the existing AdGuard configuration"
        fi
        if [[ "$(< "${test_dir}/failed-config.result")" == "rejected" &&
            ! -e "${test_dir}/failed-config-restart" ]]; then
            pass "AdGuard configuration failure is reported without restarting"
        else
            fail "AdGuard configuration failure was reported as success"
        fi
    else
        fail "Existing stack customization test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/conf.d/"*.backup.* "${test_dir}/adguard.yaml.backup_"* \
        "${test_dir}/lib/common.sh" "${test_dir}/install.sh" "${test_dir}/unbound.conf" \
        "${test_dir}/conf.d/installer.conf" "${test_dir}/adguard" "${test_dir}/adguard.yaml" \
        "${test_dir}/unbound.before" "${test_dir}/unbound.google" "${test_dir}/adguard.before" \
        "${test_dir}/menu.after" "${test_dir}/menu-adguard.after" \
        "${test_dir}/repair.after" "${test_dir}/repair-adguard.after" \
        "${test_dir}/unbound-only.after" "${test_dir}/unbound-only-adguard.after" \
        "${test_dir}/explicit.after" "${test_dir}/explicit-adguard.after" \
        "${test_dir}/install.after" "${test_dir}/install-adguard.after" \
        "${test_dir}/failed-config.result" "${test_dir}/failed-config-restart" \
        "${test_dir}/benchmark.called" "${test_dir}/adguard-rewrite.called" "${test_dir}/output"
    rmdir "${test_dir}/lib" "${test_dir}/conf.d" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_new_unbound_config_excludes_quad9() {
    echo ""
    echo "=== Testing New Unbound Configurations ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script expected_forwarders actual_forwarders
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-new-config-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/conf.d"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/unbound.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/conf.d/installer.conf\"|" \
        "$script" > "${test_dir}/install.sh"

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        msg_info() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        get_system_resources() { CPU_CORES=4; RAM_MB=2048; }
        apk() { :; }
        unbound() { echo "Version 1.20.0"; }
        has_ipv6_connectivity() { return 1; }
        run_cmd() { :; }
        mkdir() { :; }
        chown() { :; }
        chmod() { :; }
        unbound-control-setup() { :; }
        repair_unbound_trust_anchor() { :; }
        refresh_root_hints_if_needed() { :; }
        unbound-checkconf() { :; }
        rc-update() { :; }
        restart_service_safely() { :; }
        setup_unbound_tmpfs() { :; }
        setup_unbound_openrc_tuning() { :; }
        prewarm_unbound_cache() { :; }

        for SELECTED_UPSTREAM in cloudflare google adguard; do
            rm -f "$UNBOUND_CONF" "$UNBOUND_CONF_NEW"
            install_unbound
            cp "$UNBOUND_CONF_NEW" "${test_dir}/${SELECTED_UPSTREAM}.conf"
        done
        rm -f "$UNBOUND_CONF" "$UNBOUND_CONF_NEW"
        apk() { return 1; }
        run_cmd() { return 1; }
        if install_unbound; then
            echo accepted > "${test_dir}/package-failure.result"
        else
            echo rejected > "${test_dir}/package-failure.result"
        fi
        [[ ! -e "$UNBOUND_CONF" && ! -e "$UNBOUND_CONF_NEW" ]] && echo unchanged > "${test_dir}/package-failure-files"
        :
    ' _ "${test_dir}/install.sh" "$test_dir" > "${test_dir}/output" 2>&1; then
        if ! grep -qiE 'quad9|9\.9\.9\.9|149\.112\.112\.112|2620:fe:' \
            "${test_dir}/cloudflare.conf" "${test_dir}/google.conf" "${test_dir}/adguard.conf"; then
            pass "New configurations contain no Quad9 forwarders"
        else
            fail "A new configuration still contains a Quad9 forwarder"
        fi
        expected_forwarders=$(printf '%s\n' \
            "1.1.1.1@853#cloudflare-dns.com" "1.0.0.1@853#cloudflare-dns.com")
        actual_forwarders=$(awk '$1 == "forward-addr:" { print $2 }' "${test_dir}/cloudflare.conf")
        assert_equals "$expected_forwarders" "$actual_forwarders" \
            "Cloudflare configuration uses both Cloudflare servers without a third provider"
        if [[ "$(< "${test_dir}/package-failure.result")" == "rejected" &&
            -f "${test_dir}/package-failure-files" ]]; then
            pass "A failed Unbound package installation stops before writing configuration"
        else
            fail "A failed Unbound package installation continued as if successful"
        fi
    else
        fail "New configuration test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/lib/common.sh" "${test_dir}/install.sh" \
        "${test_dir}/unbound.conf" "${test_dir}/conf.d/installer.conf" \
        "${test_dir}/cloudflare.conf" "${test_dir}/google.conf" "${test_dir}/adguard.conf" \
        "${test_dir}/package-failure.result" "${test_dir}/package-failure-files" \
        "${test_dir}/output"
    rmdir "${test_dir}/lib" "${test_dir}/conf.d" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_auto_upstream_supported_only() {
    echo ""
    echo "=== Testing Automatic Upstream Selection ==="

    if (( BASH_VERSINFO[0] < 4 )); then
        skip "Automatic upstream selection requires Bash 4 or newer"
        return 0
    fi

    local failures_before="$TESTS_FAILED"
    local test_dir script expected
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-benchmark-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi
    mkdir -p "${test_dir}/bench"

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        msg_info() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        log() { :; }
        date() { echo 1000000000; }
        dig() { [[ "$1" == "@${reachable_ip}" ]]; }
        mktemp() {
            [[ "${temp_failure:-false}" == "false" ]] || return 1
            printf "%s\n" "${test_dir}/bench"
        }
        rm() {
            [[ "$1" == "-rf" && "$2" == "${test_dir}/bench" ]] || return 1
            command rm -f "${test_dir}/bench/"*.times
        }

        for reachable_ip in 9.9.9.9 194.242.2.2 76.76.2.0 193.110.81.254 8.8.8.8; do
            SELECTED_UPSTREAM=cloudflare
            if auto_benchmark_upstream; then status=ok; else status=failed; fi
            printf "%s %s %s\n" "$reachable_ip" "$SELECTED_UPSTREAM" "$status"
        done
        reachable_ip=none
        whiptail_safe() { printf "4\n"; }
        whiptail() { :; }
        install_unbound() { echo changed > "${test_dir}/changed"; }
        if menu_change_upstream; then
            echo accepted > "${test_dir}/menu-result"
        else
            echo rejected > "${test_dir}/menu-result"
        fi
        temp_failure=true
        if auto_benchmark_upstream; then
            echo accepted > "${test_dir}/temp-result"
        else
            echo rejected > "${test_dir}/temp-result"
        fi
    ' _ "$script" "$test_dir" > "${test_dir}/result" 2> "${test_dir}/output"; then
        expected=$(printf '%s\n' \
            "9.9.9.9 cloudflare failed" \
            "194.242.2.2 cloudflare failed" \
            "76.76.2.0 cloudflare failed" \
            "193.110.81.254 cloudflare failed" \
            "8.8.8.8 google ok")
        assert_equals "$expected" "$(< "${test_dir}/result")" \
            "Automatic selection excludes Quad9 and unsupported providers"
        if [[ "$(< "${test_dir}/menu-result")" == "rejected" && ! -e "${test_dir}/changed" ]]; then
            pass "A failed automatic benchmark leaves the existing upstream unchanged"
        else
            fail "A failed automatic benchmark changed the existing upstream"
        fi
        assert_equals "rejected" "$(< "${test_dir}/temp-result")" \
            "Automatic selection stops when its temporary directory cannot be created"
    else
        fail "Automatic upstream selection test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/result" "${test_dir}/output" "${test_dir}/changed" \
        "${test_dir}/menu-result" "${test_dir}/temp-result"
    rmdir "${test_dir}/bench" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_existing_system_tuning_preserved() {
    echo ""
    echo "=== Testing Existing System Tuning ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script backup found_backup=false
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-tuning-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/sysctl.d" "${test_dir}/openrc" \
        "${test_dir}/limits" "${test_dir}/periodic" "${test_dir}/varlib"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/unbound.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/unbound-new.conf\"|" \
        -e "s|/etc/sysctl.d/99-dns-optimization.conf|${test_dir}/sysctl.d/99-dns-optimization.conf|g" \
        -e "s|/etc/conf.d|${test_dir}/openrc|g" \
        -e "s|/etc/security/limits.d|${test_dir}/limits|g" \
        -e "s|/etc/periodic/hourly|${test_dir}/periodic|g" \
        -e "s|/var/lib/unbound|${test_dir}/varlib|g" \
        -e "s|/etc/fstab|${test_dir}/fstab|g" \
        "$script" > "${test_dir}/install.sh"

    printf 'net.core.rmem_max = 1234567\n' > "${test_dir}/sysctl.before"
    printf 'rc_nice="-7"\n' > "${test_dir}/openrc.before"
    printf 'unbound soft nofile 1234\n' > "${test_dir}/limits.before"
    printf '#!/bin/sh\n# Custom cache job\n' > "${test_dir}/cron.before"
    printf 'tmpfs %s/varlib tmpfs defaults 0 0\n' "$test_dir" > "${test_dir}/fstab.before"
    cp "${test_dir}/sysctl.before" "${test_dir}/sysctl.d/99-dns-optimization.conf"
    cp "${test_dir}/openrc.before" "${test_dir}/openrc/unbound"
    cp "${test_dir}/limits.before" "${test_dir}/limits/99-unbound.conf"
    cp "${test_dir}/cron.before" "${test_dir}/periodic/unbound-cache-persist"
    chmod 644 "${test_dir}/periodic/unbound-cache-persist"
    cp "${test_dir}/fstab.before" "${test_dir}/fstab"

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        msg_info() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        get_system_resources() { CPU_CORES=4; RAM_MB=2048; }
        sysctl() { :; }
        modprobe() { return 1; }
        lsmod() { return 1; }
        tee() { return 1; }
        mountpoint() { :; }
        mount() { :; }

        apply_sysctl_tuning
        setup_unbound_openrc_tuning
        setup_unbound_tmpfs
        cp "${test_dir}/sysctl.d/99-dns-optimization.conf" "${test_dir}/sysctl.after"
        cp "${test_dir}/openrc/unbound" "${test_dir}/openrc.after"
        cp "${test_dir}/limits/99-unbound.conf" "${test_dir}/limits.after"
        cp "${test_dir}/periodic/unbound-cache-persist" "${test_dir}/cron.after"
        cp "${test_dir}/fstab" "${test_dir}/fstab.after"
        [[ ! -x "${test_dir}/periodic/unbound-cache-persist" ]] && echo preserved > "${test_dir}/cron-mode"

        printf "# Existing custom mounts\n" > "${test_dir}/fstab"
        cp "${test_dir}/fstab" "${test_dir}/fstab-unmodified"
        setup_unbound_tmpfs
        cp "${test_dir}/fstab" "${test_dir}/fstab-added"

        printf "# Existing custom mount without final newline" > "${test_dir}/fstab"
        setup_unbound_tmpfs
        cp "${test_dir}/fstab" "${test_dir}/fstab-no-newline.after"

        cp "${test_dir}/fstab-unmodified" "${test_dir}/fstab"
        mountpoint() { return 1; }
        mount() { echo mounted > "${test_dir}/mount.called"; }
        mktemp() {
            [[ "$1" == *"fstab.backup."* ]] && return 1
            command mktemp "$@"
        }
        if setup_unbound_tmpfs; then
            echo accepted > "${test_dir}/backup-failure.result"
        else
            echo rejected > "${test_dir}/backup-failure.result"
        fi
        cp "${test_dir}/fstab" "${test_dir}/backup-failure.after"
        [[ ! -e "${test_dir}/mount.called" ]] && echo preserved > "${test_dir}/backup-mount.result"

        rm -f "${test_dir}/mount.called"
        unset -f mktemp
        printf "custom state\n" > "${test_dir}/varlib/custom.key"
        setup_unbound_tmpfs
        cp "${test_dir}/fstab" "${test_dir}/nonempty-fstab.after"
        [[ ! -e "${test_dir}/mount.called" ]] && echo preserved > "${test_dir}/nonempty.result"

        printf "server:\n" > "$UNBOUND_CONF"
        header_info() { :; }
        msg_step() { :; }
        rc-service() { :; }
        apk() { :; }
        calculate_optimized_settings() { :; }
        preserve_unbound_configuration() { :; }
        prewarm_unbound_cache() { :; }
        apply_sysctl_tuning() { [[ "$tuning_failure" != sysctl ]]; }
        setup_unbound_tmpfs() { [[ "$tuning_failure" != tmpfs ]]; }
        setup_unbound_openrc_tuning() { [[ "$tuning_failure" != openrc ]]; }
        for tuning_failure in sysctl tmpfs openrc; do
            if retune_stack; then
                echo accepted >> "${test_dir}/retune-failures"
            else
                echo rejected >> "${test_dir}/retune-failures"
            fi
        done
        for tuning_failure in tmpfs openrc; do
            if install_unbound; then
                echo accepted >> "${test_dir}/install-failures"
            else
                echo rejected >> "${test_dir}/install-failures"
            fi
        done
    ' _ "${test_dir}/install.sh" "$test_dir" > "${test_dir}/output" 2>&1; then
        if cmp -s "${test_dir}/sysctl.before" "${test_dir}/sysctl.after"; then
            pass "Existing sysctl tuning is preserved"
        else
            fail "Existing sysctl tuning was overwritten"
        fi
        if cmp -s "${test_dir}/openrc.before" "${test_dir}/openrc.after" &&
            cmp -s "${test_dir}/limits.before" "${test_dir}/limits.after"; then
            pass "Existing OpenRC and resource limits are preserved"
        else
            fail "Existing OpenRC or resource limits were overwritten"
        fi
        if cmp -s "${test_dir}/cron.before" "${test_dir}/cron.after" &&
            [[ -f "${test_dir}/cron-mode" ]] &&
            cmp -s "${test_dir}/fstab.before" "${test_dir}/fstab.after"; then
            pass "Existing cache job, permissions and mount settings are preserved"
        else
            fail "Existing cache job, permissions or mount settings were overwritten"
        fi
        for backup in "${test_dir}/fstab.backup."*; do
            [[ -f "$backup" ]] || continue
            if cmp -s "${test_dir}/fstab-unmodified" "$backup"; then
                found_backup=true
            fi
        done
        if [[ "$found_backup" == "true" ]] &&
            grep -qF "${test_dir}/varlib" "${test_dir}/fstab-added"; then
            pass "Adding a mount preserves a backup of the existing fstab"
        else
            fail "Adding a mount did not back up the existing fstab"
        fi
        if grep -qxF "# Existing custom mount without final newline" "${test_dir}/fstab-no-newline.after" &&
            grep -qF "${test_dir}/varlib" "${test_dir}/fstab-no-newline.after"; then
            pass "Adding a mount preserves an fstab without a final newline"
        else
            fail "Adding a mount corrupted an fstab without a final newline"
        fi
        if [[ "$(< "${test_dir}/backup-failure.result")" == "rejected" ]] &&
            cmp -s "${test_dir}/fstab-unmodified" "${test_dir}/backup-failure.after" &&
            [[ -f "${test_dir}/backup-mount.result" ]]; then
            pass "Failed fstab backup prevents modification and mounting"
        else
            fail "Fstab or the mount changed despite a failed backup"
        fi
        if [[ -f "${test_dir}/nonempty.result" ]] &&
            cmp -s "${test_dir}/fstab-unmodified" "${test_dir}/nonempty-fstab.after" &&
            [[ "$(< "${test_dir}/varlib/custom.key")" == "custom state" ]]; then
            pass "Existing Unbound data is not hidden by a new tmpfs mount"
        else
            fail "A new tmpfs mount hid existing Unbound data"
        fi
        if [[ "$(< "${test_dir}/retune-failures")" == $'rejected\nrejected\nrejected' ]] &&
            [[ "$(< "${test_dir}/install-failures")" == $'rejected\nrejected' ]]; then
            pass "Retune and installation propagate tuning failures"
        else
            fail "Retune or installation hid a tuning failure"
        fi
    else
        fail "System tuning preservation test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/fstab.backup."* "${test_dir}/lib/common.sh" "${test_dir}/install.sh" \
        "${test_dir}/sysctl.d/99-dns-optimization.conf" "${test_dir}/openrc/unbound" \
        "${test_dir}/openrc/AdGuardHome" \
        "${test_dir}/limits/99-unbound.conf" "${test_dir}/periodic/unbound-cache-persist" \
        "${test_dir}/sysctl.before" "${test_dir}/sysctl.after" \
        "${test_dir}/openrc.before" "${test_dir}/openrc.after" \
        "${test_dir}/limits.before" "${test_dir}/limits.after" \
        "${test_dir}/cron.before" "${test_dir}/cron.after" "${test_dir}/cron-mode" \
        "${test_dir}/fstab" "${test_dir}/fstab.before" "${test_dir}/fstab.after" \
        "${test_dir}/fstab-unmodified" "${test_dir}/fstab-added" "${test_dir}/fstab-no-newline.after" \
        "${test_dir}/backup-failure.result" "${test_dir}/backup-failure.after" "${test_dir}/backup-mount.result" \
        "${test_dir}/nonempty.result" "${test_dir}/nonempty-fstab.after" \
        "${test_dir}/mount.called" "${test_dir}/varlib/custom.key" "${test_dir}/unbound.conf" \
        "${test_dir}/retune-failures" "${test_dir}/install-failures" "${test_dir}/output"
    rmdir "${test_dir}/lib" "${test_dir}/sysctl.d" "${test_dir}/openrc" \
        "${test_dir}/limits" "${test_dir}/periodic" "${test_dir}/varlib" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_update_existing_installation() {
    echo ""
    echo "=== Testing Update of an Existing Installation ==="

    local failures_before="$TESTS_FAILED"
    local test_dir repo_dir old_version
    repo_dir="${SCRIPT_DIR_TEST}/.."
    if ! test_dir=$(mktemp -d /tmp/agh-script-update-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/installed/lib" "${test_dir}/download/lib"
    cp "${repo_dir}/lib/common.sh" "${test_dir}/installed/lib/common.sh"

    for old_version in 4.0.0 4.0.1; do
        sed "s/^readonly SCRIPT_VERSION=\"[^\"]*\"/readonly SCRIPT_VERSION=\"${old_version}\"/" \
            "${repo_dir}/install_unbound_interactive.sh" > "${test_dir}/installed/install_unbound_interactive.sh"
        echo "# Old installation fixture" >> "${test_dir}/installed/install_unbound_interactive.sh"
        if bash -c '
        test_dir="$1"
        repo_dir="$2"
        source "${test_dir}/installed/install_unbound_interactive.sh"
        trap - EXIT ERR
        msg_info() { :; }
        msg_ok() { :; }
        download_with_retry() { :; }
        mktemp() { printf "%s\n" "${test_dir}/download"; }
        rm() { :; }
        tar() {
            [[ "$1" == "-tzf" ]] && return 0
            [[ "$1" == "-xzf" ]] || return 1
            cp "${repo_dir}/install_unbound_interactive.sh" "${test_dir}/download/install_unbound_interactive.sh"
            cp "${repo_dir}/setup.sh" "${test_dir}/download/setup.sh"
            cp "${repo_dir}/lib/common.sh" "${test_dir}/download/lib/common.sh"
        }
        update_script
        ' _ "$test_dir" "$repo_dir" > "${test_dir}/output" 2>&1; then
            if cmp -s "${repo_dir}/install_unbound_interactive.sh" \
                "${test_dir}/installed/install_unbound_interactive.sh"; then
                pass "Version ${old_version} installations receive the updated script"
            else
                fail "Version ${old_version} installations skipped the updated script"
            fi
        else
            fail "Version ${old_version} update test could not complete"
            cat "${test_dir}/output"
        fi
    done

    rm -f "${test_dir}/installed/install_unbound_interactive.sh" \
        "${test_dir}/installed/setup.sh" "${test_dir}/installed/lib/common.sh" \
        "${test_dir}/download/install_unbound_interactive.sh" \
        "${test_dir}/download/setup.sh" "${test_dir}/download/lib/common.sh" \
        "${test_dir}/output"
    rmdir "${test_dir}/installed/lib" "${test_dir}/installed" \
        "${test_dir}/download/lib" "${test_dir}/download" "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_efficiency_and_resilience_defaults() {
    echo ""
    echo "=== Testing Efficiency & Resilience Defaults ==="

    local failures_before="$TESTS_FAILED"
    local test_dir script
    script="${SCRIPT_DIR_TEST}/../install_unbound_interactive.sh"
    if ! test_dir=$(mktemp -d /tmp/agh-resilience-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/lib" "${test_dir}/conf.d" "${test_dir}/sysctl.d" \
        "${test_dir}/openrc" "${test_dir}/limits" "${test_dir}/periodic" "${test_dir}/varlib"
    cp "${SCRIPT_DIR_TEST}/../lib/common.sh" "${test_dir}/lib/common.sh"
    sed \
        -e "s|^readonly UNBOUND_CONF=.*|readonly UNBOUND_CONF=\"${test_dir}/unbound.conf\"|" \
        -e "s|^readonly UNBOUND_CONF_NEW=.*|readonly UNBOUND_CONF_NEW=\"${test_dir}/conf.d/installer.conf\"|" \
        -e "s|^readonly AGH_YAML=.*|readonly AGH_YAML=\"${test_dir}/AdGuardHome.yaml\"|" \
        -e "s|/etc/sysctl.d/99-dns-optimization.conf|${test_dir}/sysctl.d/99-dns-optimization.conf|g" \
        -e "s|/etc/conf.d|${test_dir}/openrc|g" \
        -e "s|/etc/security/limits.d|${test_dir}/limits|g" \
        -e "s|/etc/periodic/hourly|${test_dir}/periodic|g" \
        -e "s|/var/lib/unbound|${test_dir}/varlib|g" \
        -e "s|/etc/fstab|${test_dir}/fstab|g" \
        "$script" > "${test_dir}/install.sh"

    printf 'dns:\n  port: 53\n' > "${test_dir}/AdGuardHome.yaml"
    printf '# fstab\n' > "${test_dir}/fstab"

    if bash -c '
        source "$1"
        trap - EXIT ERR
        test_dir="$2"
        msg_info() { :; }
        msg_ok() { :; }
        msg_warn() { :; }
        msg_error() { :; }
        get_system_resources() { CPU_CORES=2; RAM_MB=2048; }
        apk() { :; }
        unbound() { echo "Version 1.21.0"; }
        has_ipv6_connectivity() { return 1; }
        run_cmd() { :; }
        mkdir() { :; }
        chown() { :; }
        chmod() { :; }
        sysctl() { :; }
        modprobe() { return 1; }
        lsmod() { return 1; }
        tee() { return 1; }
        mountpoint() { return 0; }
        mount() { :; }
        unbound-control-setup() { :; }
        repair_unbound_trust_anchor() { :; }
        refresh_root_hints_if_needed() { :; }
        unbound-checkconf() { :; }
        rc-update() { :; }
        restart_service_safely() { :; }
        create_backup() { :; }
        prewarm_unbound_cache() { :; }

        INTERACTIVE=false
        SELECTED_UPSTREAM="cloudflare"
        apply_sysctl_tuning
        install_unbound
        if command -v python3 &>/dev/null && python3 -c "import yaml" 2>/dev/null; then
            configure_adguard_upstream
        fi
    ' _ "${test_dir}/install.sh" "$test_dir" > "${test_dir}/output" 2>&1; then
        local conf="${test_dir}/conf.d/installer.conf"
        local sysctl_file="${test_dir}/sysctl.d/99-dns-optimization.conf"
        local openrc_ub="${test_dir}/openrc/unbound"
        local openrc_agh="${test_dir}/openrc/AdGuardHome"
        local cron_file="${test_dir}/periodic/unbound-cache-persist"
        local agh_file="${test_dir}/AdGuardHome.yaml"

        if grep -qE '^[[:space:]]*cache-min-ttl:[[:space:]]*60$' "$conf"; then
            pass "Unbound cache-min-ttl defaults to 60s (fast CDN/DDNS failover)"
        else
            fail "Unbound cache-min-ttl is not set to 60s"
        fi

        if grep -qE '^[[:space:]]*harden-below-nxdomain:[[:space:]]*yes$' "$conf" &&
            grep -qE '^[[:space:]]*access-control:[[:space:]]*127\.0\.0\.0/8 allow$' "$conf"; then
            pass "Unbound hardening and explicit loopback access-control present"
        else
            fail "Unbound hardening or loopback access-control missing"
        fi

        if ! grep -qE '^[[:space:]]*forward-tcp-upstream:' "$conf" &&
            ! grep -qE '^[[:space:]]*interface:[[:space:]]*::1$' "$conf"; then
            pass "Redundant forward-tcp-upstream and unused ::1 interface omitted"
        else
            fail "Redundant forward-tcp-upstream or unused ::1 interface still present"
        fi

        if grep -qE '^net\.ipv4\.tcp_sack = 1$' "$sysctl_file" &&
            grep -qE '^net\.core\.default_qdisc = ' "$sysctl_file"; then
            pass "Sysctl enables tcp_sack=1 and active default_qdisc"
        else
            fail "Sysctl missing tcp_sack=1 or active default_qdisc"
        fi

        if grep -q 'supervisor="supervise-daemon"' "$openrc_ub" &&
            ! grep -q 'rc_nice="5"' "$openrc_ub" &&
            grep -q 'supervisor="supervise-daemon"' "$openrc_agh"; then
            pass "OpenRC supervision enabled for Unbound & AdGuardHome without rc_nice=5"
        else
            fail "OpenRC supervision or CPU priority tuning incorrect"
        fi

        if grep -q '/var/cache/unbound/cache.dump' "$cron_file"; then
            pass "Unbound cache persistence writes outside tmpfs (/var/cache/unbound)"
        else
            fail "Unbound cache persistence still writes inside tmpfs"
        fi

        if command -v python3 &>/dev/null && python3 -c "import yaml" 2>/dev/null; then
            if AGH_FILE="$agh_file" python3 - <<'PY'
import os, sys, yaml
with open(os.environ["AGH_FILE"], "r", encoding="utf-8") as f:
    cfg = yaml.safe_load(f)
dns = cfg.get("dns", {})
assert dns.get("fallback_dns") == ["tls://1.1.1.1", "tls://1.0.0.1"], dns.get("fallback_dns")
assert dns.get("bootstrap_dns") == ["1.1.1.1", "1.0.0.1"], dns.get("bootstrap_dns")
assert dns.get("ratelimit") == 300, dns.get("ratelimit")
assert dns.get("disable_ipv6") is True, dns.get("disable_ipv6")
assert cfg.get("querylog", {}).get("interval") == "168h"
assert cfg.get("statistics", {}).get("interval") == "168h"
PY
            then
                pass "AdGuard Home configured with fallback_dns, dual bootstrap, ratelimit and bounded retention"
            else
                fail "AdGuard Home resilience settings do not match expectations"
            fi
        else
            pass "AdGuard Home YAML verification skipped (PyYAML unavailable locally)"
        fi
    else
        fail "Efficiency & resilience test could not complete"
        cat "${test_dir}/output"
    fi

    rm -rf "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

# ==========================================================================
# MAIN TEST RUNNER
# ==========================================================================

run_all_tests() {
    echo "╔════════════════════════════════════════════════════════╗"
    echo "║   AdGuard Home & Unbound Installer - Test Suite       ║"
    echo "╚════════════════════════════════════════════════════════╝"

    test_validate_ipv4
    test_validate_port
    test_system_requirements
    test_disk_space_check
    test_power_of_two
    test_atomic_write
    test_performance_defaults
    test_power_of_two_edge
    test_count_cpuset_cpus
    test_performance_profile_boundaries
    test_validate_ipv4_edge
    test_global_update_preserves_unbound_config
    test_quad9_is_not_selectable
    test_quad9_migration_preserves_config
    test_quad9_includes_and_backups
    test_existing_stack_preserves_customizations
    test_new_unbound_config_excludes_quad9
    test_auto_upstream_supported_only
    test_existing_system_tuning_preserved
    test_update_existing_installation
    test_efficiency_and_resilience_defaults

    echo ""
    echo "╔════════════════════════════════════════════════════════╗"
    echo "║   Test Summary                                         ║"
    echo "╚════════════════════════════════════════════════════════╝"
    echo ""
    echo "Total Tests:  $TESTS_TOTAL"
    echo -e "${GREEN}Passed:       $TESTS_PASSED${NC}"
    echo -e "${RED}Failed:       $TESTS_FAILED${NC}"
    echo ""

    if (( TESTS_FAILED == 0 )); then
        echo -e "${GREEN}✓ All tests passed!${NC}"
        return 0
    else
        echo -e "${RED}✗ Some tests failed${NC}"
        return 1
    fi
}

# ==========================================================================
# CLI ARGUMENT PARSING
# ==========================================================================

show_usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Options:
    --test <name>   Run specific test (e.g., --test validate_ipv4)
    --verbose       Show detailed output
    --help          Show this help message

Tests Available:
    - validate_ipv4
    - validate_port
    - system_requirements
    - disk_space_check
    - power_of_two
    - power_of_two_edge
    - count_cpuset_cpus
    - performance_profile_boundaries
    - validate_ipv4_edge
    - atomic_write
    - performance_defaults
    - global_update_preserves_unbound_config
    - quad9_is_not_selectable
    - quad9_migration_preserves_config
    - quad9_includes_and_backups
    - existing_stack_preserves_customizations
    - new_unbound_config_excludes_quad9
    - auto_upstream_supported_only
    - existing_system_tuning_preserved
    - update_existing_installation
    - efficiency_and_resilience_defaults
    - all (default)

Examples:
    $0                           # Run all tests
    $0 --test validate_ipv4      # Run specific test
    $0 --verbose                 # Verbose mode

EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --test)
            SPECIFIC_TEST="$2"
            shift 2
            ;;
        --verbose)
            VERBOSE=1
            shift
            ;;
        --help)
            show_usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            show_usage
            exit 1
            ;;
    esac
done

# Run tests
if [[ -n "$SPECIFIC_TEST" ]]; then
    case "$SPECIFIC_TEST" in
        validate_ipv4) test_validate_ipv4 ;;
        validate_port) test_validate_port ;;
        system_requirements) test_system_requirements ;;
        disk_space_check) test_disk_space_check ;;
        power_of_two) test_power_of_two ;;
        power_of_two_edge) test_power_of_two_edge ;;
        count_cpuset_cpus) test_count_cpuset_cpus ;;
        performance_profile_boundaries) test_performance_profile_boundaries ;;
        validate_ipv4_edge) test_validate_ipv4_edge ;;
        atomic_write) test_atomic_write ;;
        performance_defaults) test_performance_defaults ;;
        global_update_preserves_unbound_config) test_global_update_preserves_unbound_config ;;
        quad9_is_not_selectable) test_quad9_is_not_selectable ;;
        quad9_migration_preserves_config) test_quad9_migration_preserves_config ;;
        quad9_includes_and_backups) test_quad9_includes_and_backups ;;
        existing_stack_preserves_customizations) test_existing_stack_preserves_customizations ;;
        new_unbound_config_excludes_quad9) test_new_unbound_config_excludes_quad9 ;;
        auto_upstream_supported_only) test_auto_upstream_supported_only ;;
        existing_system_tuning_preserved) test_existing_system_tuning_preserved ;;
        update_existing_installation) test_update_existing_installation ;;
        efficiency_and_resilience_defaults) test_efficiency_and_resilience_defaults ;;
        *)
            echo "Unknown test: $SPECIFIC_TEST"
            show_usage
            exit 1
            ;;
    esac
else
    run_all_tests
fi
