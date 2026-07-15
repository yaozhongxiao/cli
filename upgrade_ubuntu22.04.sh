#!/usr/bin/env bash

# Upgrade Ubuntu 20.04 LTS (focal) to Ubuntu 22.04 LTS (jammy).
# Default: read-only preflight. --upgrade: interactive, explicitly confirmed upgrade.
# This script does not install/remove GPU drivers, change APT sources, or reboot.
set -euo pipefail

readonly OS_RELEASE_FILE=/etc/os-release
readonly RELEASE_UPGRADES_FILE=/etc/update-manager/release-upgrades

usage() {
    cat <<'USAGE'
Usage: upgrade_ubuntu22.04.sh [--check | --upgrade | --help]

  --check    Read-only preflight (default). Does not modify the system.
  --upgrade  On Ubuntu 20.04 LTS only: confirm interactively, update existing
             packages, and start Ubuntu's official do-release-upgrade.
  --help     Show this help.

Before --upgrade: verify a recent, restorable backup, console/out-of-band
access, enough free disk space, and compatibility of NVIDIA/CUDA and other
third-party packages. An SSH session may be interrupted during the upgrade.
Do not run this unattended. No automatic reboot is performed by this script.
USAGE
}

fail() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

info() {
    printf '%s\n' "$*"
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "Required command not found: $1"
}

check_os() {
    [[ -r "$OS_RELEASE_FILE" ]] || fail "Cannot read $OS_RELEASE_FILE"
    # Ubuntu maintains this file; only use the operating system's own version data.
    # shellcheck source=/etc/os-release
    . "$OS_RELEASE_FILE"
    if [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 22.04 && "${VERSION_CODENAME:-}" == jammy ]]; then
        info "Already Ubuntu 22.04 LTS (${PRETTY_NAME:-jammy}); no upgrade needed."
        exit 0
    fi
    [[ "${ID:-}" == ubuntu && "${VERSION_ID:-}" == 20.04 && "${VERSION_CODENAME:-}" == focal ]] ||
        info "Expected Ubuntu 20.04 LTS (focal); found ${PRETTY_NAME:-unknown}. No upgrade was started."
    info "OS: ${PRETTY_NAME:-Ubuntu 20.04 LTS}"
}

preflight() {
    check_os
    require_command dpkg
    require_command apt-mark
    require_command apt-get
    require_command do-release-upgrade
    require_command df

    local audit holds prompt
    audit="$(dpkg --audit)" || fail 'dpkg --audit failed; resolve package-manager errors first.'
    [[ -z "$audit" ]] || fail "Incomplete package installation; resolve before upgrading:
$audit"

    holds="$(apt-mark showhold)" || fail 'Could not inspect held packages.'
    [[ -z "$holds" ]] || fail "Held packages detected; review and resolve before upgrading:
$holds"

    [[ -r "$RELEASE_UPGRADES_FILE" ]] || fail "Cannot read $RELEASE_UPGRADES_FILE"
    prompt="$(grep -E '^[[:space:]]*Prompt[[:space:]]*=' "$RELEASE_UPGRADES_FILE" | grep -v '^[[:space:]]*#' | cut -d= -f2 | tr -d '[:space:]' || true)"
    [[ "$prompt" == lts ]] || fail "Set Prompt=lts in $RELEASE_UPGRADES_FILE using your system's normal administration process (current: ${prompt:-unset})."

    info 'Package database: OK (no incomplete installations or held packages).'
    info 'Free disk space (review available space for / and /boot):'
    df -h / /boot
    if [[ -n "${SSH_CONNECTION:-}" || -n "${SSH_TTY:-}" ]]; then
        info 'WARNING: You are connected over SSH. Arrange console/out-of-band access first.'
    fi
    info 'WARNING: Review backups, disk capacity, third-party APT sources and NVIDIA/CUDA compatibility yourself.'
    info 'Read-only preflight complete. This is not a guarantee the release upgrade will succeed.'
}

upgrade() {
    preflight
    [[ "$EUID" -eq 0 ]] || fail 'Run --upgrade as root (e.g. sudo); --check does not need root.'
    [[ -t 0 && -t 1 ]] || fail '--upgrade requires an interactive terminal; unattended upgrading is refused.'

    info ''
    info 'The next step can restart services, interrupt SSH, and change installed packages.'
    info 'Confirm you have a restorable backup and working console/out-of-band access.'
    local answer
    read -r -p 'Type UPGRADE 20.04 TO 22.04 to continue: ' answer
    [[ "$answer" == 'UPGRADE 20.04 TO 22.04' ]] || fail 'Confirmation not received; nothing was changed.'

    info 'Updating Ubuntu 20.04 package indexes and installed packages (interactive)...'
    apt-get update
    apt-get full-upgrade

    # Applying current-release updates may require a reboot before a release upgrade.
    if [[ -e /run/reboot-required || -e /var/run/reboot-required ]]; then
        info 'A reboot is required to finish 20.04 updates. Reboot manually, verify access, then rerun --upgrade.'
        exit 0
    fi

    # The official upgrader handles release-specific APT sources and prompts.
    # It may ask the operator to reboot, but this script never reboots itself.
    info 'Starting the official interactive Ubuntu LTS release upgrader...'
    do-release-upgrade
    info 'Upgrade tool exited. Check /etc/os-release and service/GPU health; reboot manually if requested.'
}

main() {
    local mode=check
    if (( $# > 1 )); then
        usage >&2
        fail 'Pass at most one option.'
    fi
    if (( $# == 1 )); then
        case "$1" in
            --check) mode=check ;;
            --upgrade) mode=upgrade ;;
            -h|--help) usage; return 0 ;;
            *) usage >&2; fail "Unknown option: $1" ;;
        esac
    fi

    case "$mode" in
        check) preflight ;;
        upgrade) upgrade ;;
    esac
}

main "$@"
