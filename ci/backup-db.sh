#!/usr/bin/env bash
# pg_dump (custom format) of DB_NAME into ./backups/, run on the Jenkins
# droplet against PostgreSQL on uat-pgsql-01 (DB_HOST).
# shellcheck source=ci/lib.sh
source "$(dirname "$0")/lib.sh"
require_env KUBECONFIG K8S_NAMESPACE DB_HOST DB_NAME DB_SECRET BUILD_NUMBER

[[ "${DB_NAME}" =~ ^[A-Za-z0-9_-]+$ ]] || die "Unexpected database name: ${DB_NAME}"
load_db_credentials
pg_isready -q || die "PostgreSQL at ${PGHOST}:${PGPORT} is not reachable."
log "PostgreSQL ${PGHOST}:${PGPORT} is reachable."

mkdir -p backups
backup="backups/odoo-${BUILD_NUMBER}-${BACKUP_TIMESTAMP:-$(date '+%Y%m%d-%H%M%S')}-db.dump"

# Skip the backup on a first INSTALL into a database that does not exist yet.
if ! database_exists "${DB_NAME}"; then
    log "Database ${DB_NAME} does not exist yet; skipping backup."
    exit 0
fi

log "Starting PostgreSQL backup of ${DB_NAME}..."
pg_dump -d "${DB_NAME}" -Fc -f "${backup}" || { rm -f "${backup}"; die "PostgreSQL backup failed."; }
[[ -s "${backup}" ]] || { rm -f "${backup}"; die "Backup file is empty."; }
pg_restore --list "${backup}" >/dev/null || die "Backup file is not readable by pg_restore."

log "Backup location: ${backup}"
log "Backup size: $(stat -c %s "${backup}") bytes"
