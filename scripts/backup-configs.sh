#!/bin/sh
# backup-configs.sh — nightly encrypted backup of stack configs (T3, part 1).
#
# Tars ~/docker/*/config (minus logs), rclone.conf and stack-alerts.env,
# encrypts with openssl AES-256 (passphrase from ~/.config/stack-alerts.env,
# never committed), and uploads to gdrive:backups/media-stack/ with 14 days
# of retention. Sends an ntfy alert on failure.
#
# Runs via the systemd USER units backup-configs.service/.timer (nightly).

set -eu

ENV_FILE="${HOME}/.config/stack-alerts.env"
set -a
# shellcheck disable=SC1090
. "${ENV_FILE}"
set +a

STAMP="$(date +%Y%m%d-%H%M%S)"
WORK="$(mktemp -d)"
TARBALL="${WORK}/media-stack-configs-${STAMP}.tar.gz"
OUTFILE="${TARBALL}.enc"
LOG="${HOME}/.local/state/backup-configs.log"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') backup-configs: $*" | tee -a "${LOG}" >&2
}

cleanup() { rm -rf "${WORK}"; }
trap cleanup EXIT

fail() {
    log "FAILED: $*"
    if [ -n "${NTFY_URL:-}" ]; then
        curl -sf -H "Title: media-stack backup FAILED" -d "$*" "${NTFY_URL}" >/dev/null || true
    fi
    exit 1
}

log "starting config backup"

# Live apps write to their sqlite DBs while tar runs -> exit code 1 with
# "file changed as we read it". The *arr apps also snapshot their DBs into
# config/Backups/ (picked up here), so tolerate the warning but verify the
# archive is a valid gzip afterwards.
tar czf "${TARBALL}" \
    --exclude='*/config/logs' \
    --warning=no-file-changed \
    -C "$HOME" \
    docker/deluge/config docker/prowlarr/config docker/sonarr/config \
    docker/radarr/config docker/seerr/config docker/lidarr/config docker/aurral/config \
    docker/health \
    .config/rclone/rclone.conf .config/stack-alerts.env \
    2>>"${LOG}" || [ -s "${TARBALL}" ] || fail "tar produced nothing"

gzip -t "${TARBALL}" || fail "tarball is not a valid gzip"

[ -n "${BACKUP_PASSPHRASE:-}" ] || fail "BACKUP_PASSPHRASE not set in ${ENV_FILE}"
openssl enc -aes-256-cbc -pbkdf2 -iter 600000 \
    -pass env:BACKUP_PASSPHRASE \
    -in "${TARBALL}" -out "${OUTFILE}" || fail "openssl encryption failed"

# upload + verify
rclone copy "${OUTFILE}" gdrive:backups/media-stack/ --log-file "${LOG}" \
    || fail "rclone copy failed"
SIZE="$(rclone ls gdrive:backups/media-stack/media-stack-configs-${STAMP}.tar.gz.enc 2>/dev/null | awk '{print $1}')"
[ -n "${SIZE}" ] || fail "uploaded backup not found remotely"

# retention: remove backups older than 14 days
rclone delete gdrive:backups/media-stack/ --min-age 14d >>"${LOG}" 2>&1 || true

rm -f "${TARBALL}" "${OUTFILE}"
log "OK: media-stack-configs-${STAMP}.tar.gz.enc (${SIZE} bytes) uploaded, 14-day retention applied"
