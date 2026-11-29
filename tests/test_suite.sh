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

    cat > "${test_dir}/unbound.conf" <<'EOF'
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
    cp "${test_dir}/unbound.conf" "${test_dir}/before.conf"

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
        update_script() { echo "script" >> "${test_dir}/operations"; }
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
            [[ "$DRY_RUN" == "true" ]] || echo "regenerated" > "${test_dir}/unbound.conf"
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
        cp "${test_dir}/unbound.conf" "${test_dir}/after-update.conf"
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
        if retune_stack true; then
            echo "completed" > "${test_dir}/dry-run-result"
        else
            echo "rejected" > "${test_dir}/dry-run-result"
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
        assert_equals "regenerated" "$(< "${test_dir}/unbound.conf")" \
            "Explicit retune still regenerates the Unbound configuration"
        assert_equals "rejected" "$(< "${test_dir}/invalid-result")" \
            "Global update rejects invalid Unbound configuration"
        assert_equals "rejected" "$(< "${test_dir}/restart-result")" \
            "Global update reports Unbound restart failure"
        assert_equals "rejected" "$(< "${test_dir}/tuning-result")" \
            "Global update reports tuning failure"
        assert_equals "completed" "$(< "${test_dir}/dry-run-result")" \
            "Preserving configuration in dry-run does not validate or restart"
    else
        fail "Global update test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/unbound.conf" "${test_dir}/before.conf" \
        "${test_dir}/after-update.conf" "${test_dir}/operations" \
        "${test_dir}/after-update.operations" "${test_dir}/prewarm-threads" \
        "${test_dir}/after-update.threads" "${test_dir}/invalid-result" \
        "${test_dir}/restart-result" "${test_dir}/tuning-result" \
        "${test_dir}/dry-run-result" "${test_dir}/output"
    rmdir "$test_dir"
    (( TESTS_FAILED == failures_before ))
}

test_update_existing_installation() {
    echo ""
    echo "=== Testing Update of an Existing Installation ==="

    local failures_before="$TESTS_FAILED"
    local test_dir repo_dir
    repo_dir="${SCRIPT_DIR_TEST}/.."
    if ! test_dir=$(mktemp -d /tmp/agh-script-update-test.XXXXXX); then
        fail "Unable to create test directory"
        return 1
    fi

    mkdir -p "${test_dir}/installed/lib" "${test_dir}/download/lib"
    sed 's/^readonly SCRIPT_VERSION="[^"]*"/readonly SCRIPT_VERSION="4.0.0"/' \
        "${repo_dir}/install_unbound_interactive.sh" > "${test_dir}/installed/install_unbound_interactive.sh"
    echo "# Old installation fixture" >> "${test_dir}/installed/install_unbound_interactive.sh"
    cp "${repo_dir}/lib/common.sh" "${test_dir}/installed/lib/common.sh"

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
            pass "Version 4.0.0 installations receive the updated script"
        else
            fail "Version 4.0.0 installations skipped the updated script"
        fi
    else
        fail "Existing installation update test could not complete"
        cat "${test_dir}/output"
    fi

    rm -f "${test_dir}/installed/install_unbound_interactive.sh" \
        "${test_dir}/installed/setup.sh" "${test_dir}/installed/lib/common.sh" \
        "${test_dir}/download/install_unbound_interactive.sh" \
        "${test_dir}/download/setup.sh" "${test_dir}/download/lib/common.sh" \
        "${test_dir}/output"
    rmdir "${test_dir}/installed/lib" "${test_dir}/installed" \
        "${test_dir}/download/lib" "${test_dir}/download" "$test_dir"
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
    test_update_existing_installation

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
    - update_existing_installation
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
        update_existing_installation) test_update_existing_installation ;;
        *)
            echo "Unknown test: $SPECIFIC_TEST"
            show_usage
            exit 1
            ;;
    esac
else
    run_all_tests
fi
