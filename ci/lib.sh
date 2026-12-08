#!/usr/bin/env bash
# Shared helpers for the CI scripts. Source it; do not run it.

set -Eeuo pipefail

log()  { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
die()  { printf '[%s] ERROR: %s\n' "$(date '+%H:%M:%S')" "$*" >&2; exit 1; }

# Fail if any of the named environment variables is empty or unset.
require_env() {
    local name
    for name in "$@"; do
        [[ -n "${!name:-}" ]] || die "Required environment variable ${name} is not set."
    done
}

# Normalise MODULES ("a, b ,c") into "a,b,c".
normalised_modules() {
    tr -d '[:space:]' <<<"${MODULES:-}" | sed -e 's/,,*/,/g' -e 's/^,//' -e 's/,$//'
}

image_tag() {
    require_env DOCKER_IMAGE BUILD_NUMBER
    printf '%s:%s' "${DOCKER_IMAGE}" "${BUILD_NUMBER}"
}

# Odoo's database credentials, read from the Kubernetes Secret, exported for
# libpq tools (pg_dump, psql, pg_restore) running on the Jenkins droplet.
# PostgreSQL is on its own droplet (DB_HOST), reached over the private network.
load_db_credentials() {
    require_env KUBECONFIG K8S_NAMESPACE DB_SECRET DB_HOST
    PGUSER="$(kubectl get secret "${DB_SECRET}" -n "${K8S_NAMESPACE}" -o 'jsonpath={.data.POSTGRES_USER}' | base64 -d)"
    PGPASSWORD="$(kubectl get secret "${DB_SECRET}" -n "${K8S_NAMESPACE}" -o 'jsonpath={.data.POSTGRES_PASSWORD}' | base64 -d)"
    [[ -n "${PGUSER}" && -n "${PGPASSWORD}" ]] || die "POSTGRES_USER/POSTGRES_PASSWORD missing from Secret ${DB_SECRET}."
    PGHOST="${DB_HOST}"
    PGPORT="${DB_PORT:-5432}"
    PGCONNECT_TIMEOUT=10
    export PGUSER PGPASSWORD PGHOST PGPORT PGCONNECT_TIMEOUT
}

# True if the database exists.
database_exists() {   # database_exists <name>
    [[ "$(psql -d postgres -Atc "SELECT 1 FROM pg_database WHERE datname = '$1'")" == "1" ]]
}
