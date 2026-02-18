#!/bin/sh
# =============================================================================
# Application User Setup
# =============================================================================
# Creates dedicated 'app' user for application access.
# Reads APP_DB_PASSWORD from environment (fallback: changeme_app).
# =============================================================================
set -e

. /scripts/_lib.sh

APP_USER="${APP_DB_USER:-app}"
APP_PASS="${APP_DB_PASSWORD:-changeme_app}"
SAFE_PASS=$(sql_escape "$APP_PASS")

psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<SQL
-- Create app role if not exists
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${APP_USER}') THEN
        CREATE ROLE ${APP_USER} WITH LOGIN PASSWORD '${SAFE_PASS}' CREATEDB;
        RAISE NOTICE 'Created ${APP_USER} user with CREATEDB privilege';
    ELSE
        ALTER ROLE ${APP_USER} WITH PASSWORD '${SAFE_PASS}';
        RAISE NOTICE 'User ${APP_USER} already exists, password updated';
    END IF;
END \$\$;

-- Grant connect to default database
GRANT CONNECT ON DATABASE postgres TO ${APP_USER};

DO \$\$
BEGIN
    RAISE NOTICE '';
    RAISE NOTICE '=== Application User Setup Complete ===';
    RAISE NOTICE 'User: ${APP_USER} (LOGIN, CREATEDB)';
END \$\$;
SQL
