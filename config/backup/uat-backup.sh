#!/usr/bin/env bash
# Nightly backups on uat-backup-01 (docs/13-backups.md). Installed as
# /usr/local/sbin/uat-backup and run by cron:
#
#   uat-backup postgres    pg_dump of every database + roles (no passwords)
#   uat-backup filestore   Odoo filestore (attachments), from an Odoo pod
#   uat-backup pull        rsync snapshots of PULL_SOURCES (etcd snapshots,
#                          Jenkins home, Rancher data, Harbor config)
#   uat-backup prune       delete backups older than the retention
#   uat-backup offsite     copy everything to OFFSITE_REMOTE (if set)
#   uat-backup all         all of the above, in that order
#
# Each part writes uat_backup_last_success_timestamp_seconds{part="..."} for
# node-exporter, so Prometheus alerts when a part has not succeeded for 26 h.
set -Eeuo pipefail

# shellcheck disable=SC1090
source "${UAT_BACKUP_ENV:-/etc/uat-backup.env}"
: "${BACKUP_ROOT:?}" "${RETENTION_DAYS:?}" "${RETENTION_WEEKS:?}"
export PGHOST PGPORT PGUSER KUBECONFIG

today="$(date +%F)"
metrics_dir=/var/lib/prometheus/node-exporter

log() { printf '%s %s\n' "$(date '+%F %T')" "$*"; }
die() { log "ERROR: $*"; exit 1; }

mark_success() {   # mark_success <part>
    mkdir -p "${metrics_dir}"
    local tmp="${metrics_dir}/.uat_backup_$1.prom.$$"
    {
        echo "# HELP uat_backup_last_success_timestamp_seconds Last successful run of a backup part."
        echo "# TYPE uat_backup_last_success_timestamp_seconds gauge"
        echo "uat_backup_last_success_timestamp_seconds{part=\"$1\"} $(date +%s)"
    } > "${tmp}"
    mv "${tmp}" "${metrics_dir}/uat_backup_$1.prom"
}

# On Sundays, keep a hard-linked weekly copy (no extra space).
weekly_copy() {   # weekly_copy <daily dir> <weekly dir>
    if [[ "$(date +%u)" == "7" ]]; then
        mkdir -p "$2"
        rm -rf "${2:?}/${today}"
        cp -al "$1/${today}" "$2/${today}"
    fi
}

backup_postgres() {
    local dir="${BACKUP_ROOT}/postgres/daily/${today}"
    mkdir -p "${dir}"
    log "PostgreSQL: roles"
    pg_dumpall --globals-only --no-role-passwords -l postgres > "${dir}/globals.sql"
    local db
    while read -r db; do
        [[ -n "${db}" ]] || continue
        log "PostgreSQL: ${db}"
        pg_dump -Fc -d "${db}" -f "${dir}/${db}.dump.partial"
        pg_restore --list "${dir}/${db}.dump.partial" >/dev/null || die "dump of ${db} is unreadable"
        mv "${dir}/${db}.dump.partial" "${dir}/${db}.dump"
    done < <(psql -d postgres -Atc "SELECT datname FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres' ORDER BY 1")
    ls -lh "${dir}"
    weekly_copy "${BACKUP_ROOT}/postgres/daily" "${BACKUP_ROOT}/postgres/weekly"
    mark_success postgres
}

backup_filestore() {
    local dir="${BACKUP_ROOT}/filestore/daily/${today}" pod
    mkdir -p "${dir}"
    pod="$(kubectl get pods -n "${K8S_NAMESPACE}" -l app=odoo \
        --field-selector=status.phase=Running -o 'jsonpath={.items[0].metadata.name}')"
    [[ -n "${pod}" ]] || die "no running Odoo pod"
    log "Filestore: from ${pod}"
    kubectl exec -n "${K8S_NAMESPACE}" "${pod}" -c odoo -- \
        tar -czf - -C /var/lib/odoo filestore > "${dir}/filestore.tar.gz.partial"
    tar -tzf "${dir}/filestore.tar.gz.partial" >/dev/null || die "filestore archive is corrupt"
    mv "${dir}/filestore.tar.gz.partial" "${dir}/filestore.tar.gz"
    ls -lh "${dir}"
    weekly_copy "${BACKUP_ROOT}/filestore/daily" "${BACKUP_ROOT}/filestore/weekly"
    mark_success filestore
}

backup_pull() {
    local source host path name target previous failed=0
    for source in ${PULL_SOURCES}; do
        host="${source%%:*}"
        path="${source#*:}"
        name="${host%%.*}$(printf '%s' "${path%/}" | tr '/' '_')"
        target="${BACKUP_ROOT}/hosts/${name}"
        mkdir -p "${target}"
        previous="$(find "${target}" -mindepth 1 -maxdepth 1 -type d -name '20*' ! -name "${today}" | sort | tail -n 1)"
        log "Pull: ${host}:${path} -> ${target}/${today}"
        # --link-dest: unchanged files are hard links to the previous day.
        if ! rsync -a --delete --numeric-ids \
                --exclude 'workspace/' --exclude 'caches/' --exclude '*.tmp' \
                ${previous:+--link-dest="${previous}"} \
                -e "ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new" \
                "root@${host}:${path}" "${target}/${today}/"; then
            log "WARNING: pull from ${host}:${path} failed"
            failed=1
        fi
    done
    [[ ${failed} -eq 0 ]] || die "one or more pulls failed"
    mark_success pull
}

backup_prune() {
    log "Prune: daily older than ${RETENTION_DAYS} days, weekly older than ${RETENTION_WEEKS} weeks"
    local d
    for d in postgres/daily filestore/daily; do
        [[ -d "${BACKUP_ROOT}/${d}" ]] && find "${BACKUP_ROOT}/${d}" -mindepth 1 -maxdepth 1 -type d -mtime "+${RETENTION_DAYS}" -exec rm -rf {} +
    done
    for d in postgres/weekly filestore/weekly; do
        [[ -d "${BACKUP_ROOT}/${d}" ]] && find "${BACKUP_ROOT}/${d}" -mindepth 1 -maxdepth 1 -type d -mtime "+$(( RETENTION_WEEKS * 7 ))" -exec rm -rf {} +
    done
    [[ -d "${BACKUP_ROOT}/hosts" ]] && find "${BACKUP_ROOT}/hosts" -mindepth 2 -maxdepth 2 -type d -name '20*' -mtime "+${RETENTION_DAYS}" -exec rm -rf {} +
    df -h "${BACKUP_ROOT}"
    mark_success prune
}

backup_offsite() {
    if [[ -z "${OFFSITE_REMOTE:-}" ]]; then
        log "Off-site copy not configured (OFFSITE_REMOTE is empty)."
        return 0
    fi
    log "Off-site: ${BACKUP_ROOT}/{postgres,filestore} -> ${OFFSITE_REMOTE}"
    rclone sync "${BACKUP_ROOT}/postgres" "${OFFSITE_REMOTE}/postgres"
    rclone sync "${BACKUP_ROOT}/filestore" "${OFFSITE_REMOTE}/filestore"
    mark_success offsite
}

case "${1:-}" in
    postgres)  backup_postgres ;;
    filestore) backup_filestore ;;
    pull)      backup_pull ;;
    prune)     backup_prune ;;
    offsite)   backup_offsite ;;
    all)
        # Each part in its own process, so a failure stops that part (set -e)
        # without skipping the others.
        rc=0
        for part in postgres filestore pull prune offsite; do
            "$0" "${part}" || { log "ERROR: part ${part} failed"; rc=1; }
        done
        exit "${rc}"
        ;;
    *) echo "Usage: $0 postgres|filestore|pull|prune|offsite|all" >&2; exit 2 ;;
esac
