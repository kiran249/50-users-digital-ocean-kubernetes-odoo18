-- Roles and databases for the UAT stack (docs/06-database.md, step 6.3). Run as postgres:
--   sudo -u postgres psql -v ON_ERROR_STOP=1 \
--     -v odoo_pw='...' -v metabase_pw='...' -v keycloak_pw='...' \
--     -v wso2_pw='...' -v monitoring_pw='...' -v backup_pw='...' \
--     -f create-roles.sql
-- Safe to run again (e.g. to change a password).

-- Odoo: owns its database (created by Odoo itself on the first install).
-- pg_signal_backend lets a RESTORE end other sessions on the Odoo database.
SELECT 'CREATE ROLE odoo LOGIN CREATEDB' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'odoo')\gexec
ALTER ROLE odoo WITH LOGIN CREATEDB PASSWORD :'odoo_pw';
GRANT pg_signal_backend TO odoo;

-- Metabase: its own database, plus read-only access to every table (reports on Odoo).
SELECT 'CREATE ROLE metabase LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'metabase')\gexec
ALTER ROLE metabase WITH LOGIN PASSWORD :'metabase_pw';
GRANT pg_read_all_data TO metabase;
SELECT 'CREATE DATABASE metabase OWNER metabase' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'metabase')\gexec

-- Keycloak
SELECT 'CREATE ROLE keycloak LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'keycloak')\gexec
ALTER ROLE keycloak WITH LOGIN PASSWORD :'keycloak_pw';
SELECT 'CREATE DATABASE keycloak OWNER keycloak' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'keycloak')\gexec

-- WSO2 API Manager: two databases (schemas are loaded by its pod on first start).
SELECT 'CREATE ROLE wso2am LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'wso2am')\gexec
ALTER ROLE wso2am WITH LOGIN PASSWORD :'wso2_pw';
SELECT 'CREATE DATABASE wso2am_db OWNER wso2am' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'wso2am_db')\gexec
SELECT 'CREATE DATABASE wso2shared_db OWNER wso2am' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'wso2shared_db')\gexec

-- postgres-exporter: statistics only, no data.
SELECT 'CREATE ROLE monitoring LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'monitoring')\gexec
ALTER ROLE monitoring WITH LOGIN PASSWORD :'monitoring_pw' CONNECTION LIMIT 5;
GRANT pg_monitor TO monitoring;

-- Nightly dumps from uat-backup-01: reads everything, changes nothing.
SELECT 'CREATE ROLE backup LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'backup')\gexec
ALTER ROLE backup WITH LOGIN PASSWORD :'backup_pw' CONNECTION LIMIT 5;
GRANT pg_read_all_data TO backup;

-- Query statistics (shared_preload_libraries = pg_stat_statements).
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
