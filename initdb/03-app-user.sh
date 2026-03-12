#!/bin/sh
# =============================================================================
# Application User Setup
# =============================================================================
# Creates dedicated 'app' user for application access.
# Reads APP_DB_PASSWORD from environment (fallback: changeme_app).
# =============================================================================
set -eu

. /scripts/_lib.sh

APP_USER="${APP_DB_USER:-app}"
validate_name "$APP_USER"
APP_PASS="${APP_DB_PASSWORD:-}"
if [ -z "$APP_PASS" ]; then
    echo "WARNING: APP_DB_PASSWORD not set. Using insecure default. Change it immediately!"
    APP_PASS="changeme_app"
fi
SAFE_PASS=$(sql_escape "$APP_PASS")
SAFE_USER=$(sql_ident "$APP_USER")
SAFE_DB=$(sql_ident "${POSTGRES_DB:-postgres}")

psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<SQL
-- Create app role if not exists
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${SAFE_USER}') THEN
        CREATE ROLE "${SAFE_USER}" WITH LOGIN PASSWORD '${SAFE_PASS}';
        RAISE NOTICE 'Created ${SAFE_USER} user';
    ELSE
        ALTER ROLE "${SAFE_USER}" WITH PASSWORD '${SAFE_PASS}';
        RAISE NOTICE 'User ${SAFE_USER} already exists, password updated';
    END IF;
END \$\$;

-- Grant connect to default database
GRANT CONNECT ON DATABASE "${SAFE_DB}" TO "${SAFE_USER}";

DO \$\$
BEGIN
    RAISE NOTICE '';
    RAISE NOTICE '=== Application User Setup Complete ===';
    RAISE NOTICE 'User: ${SAFE_USER} (LOGIN)';
END \$\$;
SQL
