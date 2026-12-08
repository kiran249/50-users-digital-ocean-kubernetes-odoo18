#!/usr/bin/env bash
# shellcheck disable=SC2016  # $VARS in single quotes expand inside the pod, by design.
# Read-only access to the Odoo database on the replica.
#
# Creates (or updates) the role "reader" on the primary, which the replica
# copies, and grants it SELECT on every table of DB_NAME, now and in future.
# Grants live inside the database, so a RESTORE (which re-creates it) loses
# them: the pipeline runs this after every build. Safe to re-run.
#
# Then reports whether the replica is streaming and can see the grants.
# Skips quietly when the Secret postgres-reader-secret does not exist
# (replica not deployed with scripts/deploy-k8s.sh).
# shellcheck source=ci/lib.sh
source "$(dirname "$0")/lib.sh"
require_env KUBECONFIG K8S_NAMESPACE DB_NAME

ns="${K8S_NAMESPACE}"
secret="${READER_SECRET:-postgres-reader-secret}"

if ! kubectl get secret "${secret}" -n "${ns}" >/dev/null 2>&1; then
    log "Secret ${secret} not found; skipping the read-only replica user."
    exit 0
fi
password="$(kubectl get secret "${secret}" -n "${ns}" -o 'jsonpath={.data.READER_PASSWORD}' | base64 -d)"
# It is sent inside the SQL on stdin (not on a command line), so keep it to
# characters that need no quoting.
[[ "${password}" =~ ^[A-Za-z0-9._~-]{12,}$ ]] \
    || die "READER_PASSWORD in ${secret} must be at least 12 characters of A-Z a-z 0-9 . _ ~ -"

running_pod() {
    local pod
    pod="$(kubectl get pods -n "${ns}" -l "app=$1" \
        --field-selector=status.phase=Running -o 'jsonpath={.items[*].metadata.name}')"
    printf '%s' "${pod%% *}"
}

primary="$(running_pod postgres)"
[[ -n "${primary}" ]] || die "No running PostgreSQL primary pod found."

# The superuser created with the primary (the replica has the same roles).
db_user="$(kubectl get secret "${DB_SECRET:-odoo-db-secret}" -n "${ns}" \
    -o 'jsonpath={.data.POSTGRES_USER}' | base64 -d)"
[[ -n "${db_user}" ]] || die "POSTGRES_USER missing from Secret ${DB_SECRET:-odoo-db-secret}."

# psql in the pod over its local socket (trusted in pg_hba); SQL on stdin.
psql_in() {
    local pod="$1"; shift
    kubectl exec -i "${pod}" -n "${ns}" -- psql -U "${db_user}" -X -v ON_ERROR_STOP=1 "$@"
}

log "Role reader (login, read-only by default)"
psql_in "${primary}" -q -d postgres <<SQL
\\set pw '${password}'
SELECT 'CREATE ROLE reader LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'reader')\\gexec
ALTER ROLE reader WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION PASSWORD :'pw';
ALTER ROLE reader SET default_transaction_read_only = on;
SQL

exists="$(psql_in "${primary}" -d postgres -tA -v db="${DB_NAME}" <<'SQL'
SELECT count(*) FROM pg_database WHERE datname = :'db';
SQL
)"
if [[ "${exists}" != "1" ]]; then
    log "Database ${DB_NAME} does not exist yet; grants will be added by a later build."
    exit 0
fi

log "SELECT on all tables of ${DB_NAME}, including tables Odoo creates later"
psql_in "${primary}" -q -d postgres -v db="${DB_NAME}" <<'SQL'
SELECT format('GRANT CONNECT ON DATABASE %I TO reader', :'db')\gexec
\connect :"db"
GRANT USAGE ON SCHEMA public TO reader;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO reader;
GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO reader;
-- Tables created later by the role that owns Odoo's tables (else the
-- database owner).
SELECT format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public GRANT SELECT ON TABLES TO reader',
              COALESCE((SELECT relowner::regrole::text FROM pg_class
                         WHERE oid = to_regclass('public.res_users')),
                       (SELECT datdba::regrole::text FROM pg_database
                         WHERE datname = current_database())))\gexec
SQL
log "Grants applied on the primary."

# Replication health. Warnings only: the deployment itself succeeded.
log "Replication status (primary)"
psql_in "${primary}" -d postgres <<'SQL' || true
SELECT application_name, client_addr, state, sync_state,
       pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) AS replay_behind
  FROM pg_stat_replication;
SQL

replica="$(running_pod postgres-replica)"
if [[ -z "${replica}" ]]; then
    log "WARNING: no running replica pod (app=postgres-replica)."
    exit 0
fi
check=""
for _ in $(seq 1 15); do
    check="$(psql_in "${replica}" -d "${DB_NAME}" -tA <<'SQL' 2>/dev/null || true
SELECT pg_is_in_recovery()::text || ' ' ||
       COALESCE(has_table_privilege('reader', 'res_users', 'SELECT')::text, 'false') || ' ' ||
       COALESCE(round(extract(epoch FROM now() - pg_last_xact_replay_timestamp()))::text, '?');
SQL
)"
    # Done when the grants have arrived; no point waiting if it is not a standby.
    [[ "${check}" == "true true "* || "${check}" == "false "* ]] && break
    sleep 2
done
read -r in_recovery can_read lag <<<"${check:-? ? ?}"
if [[ "${in_recovery}" != "true" ]]; then
    log "WARNING: the replica pod is not in standby (recovery) mode, or not reachable."
elif [[ "${can_read}" != "true" ]]; then
    log "WARNING: the replica has not received the grants yet; is it streaming? See the status above."
else
    log "Replica OK: streaming, reader can read ${DB_NAME} (last replayed change ${lag}s ago)."
fi
