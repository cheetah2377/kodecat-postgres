#!/bin/sh
# =============================================================================
# PgBouncer Authentication Setup
# =============================================================================
# Creates auth function for PgBouncer to authenticate any PostgreSQL user.
# Reads PGBOUNCER_PASSWORD from environment (fallback: changeme_pgbouncer).
# =============================================================================
set -eu

. /scripts/_lib.sh

PGB_PASS="${PGBOUNCER_PASSWORD:-}"
if [ -z "$PGB_PASS" ]; then
    echo "WARNING: PGBOUNCER_PASSWORD not set. Using insecure default. Change it immediately!"
    PGB_PASS="changeme_pgbouncer"
fi
SAFE_PASS=$(sql_escape "$PGB_PASS")

psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<SQL
-- Create pgbouncer schema for auth functions
CREATE SCHEMA IF NOT EXISTS pgbouncer;

-- Function to lookup user credentials for PgBouncer auth_query
-- Returns username and password hash from pg_authid (superuser-only catalog)
CREATE OR REPLACE FUNCTION pgbouncer.get_auth(p_usename TEXT)
RETURNS TABLE(usename NAME, passwd TEXT) AS
\$func\$
BEGIN
    RETURN QUERY
    SELECT u.rolname, u.rolpassword::TEXT
    FROM pg_catalog.pg_authid u
    WHERE u.rolname = p_usename;
END;
\$func\$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp;

-- Revoke execute from public for security
REVOKE ALL ON FUNCTION pgbouncer.get_auth(TEXT) FROM PUBLIC;

-- Create a dedicated pgbouncer user for auth queries
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'pgbouncer') THEN
        CREATE ROLE pgbouncer WITH LOGIN PASSWORD '${SAFE_PASS}' NOSUPERUSER NOCREATEDB NOCREATEROLE;
        RAISE NOTICE 'Created pgbouncer auth user';
    ELSE
        ALTER ROLE pgbouncer WITH PASSWORD '${SAFE_PASS}';
        RAISE NOTICE 'pgbouncer auth user already exists, password updated';
    END IF;
END \$\$;

-- Grant execute on auth function to pgbouncer user
GRANT USAGE ON SCHEMA pgbouncer TO pgbouncer;
GRANT EXECUTE ON FUNCTION pgbouncer.get_auth(TEXT) TO pgbouncer;

DO \$\$
BEGIN
    RAISE NOTICE '';
    RAISE NOTICE '=== PgBouncer Auth Setup Complete ===';
    RAISE NOTICE 'Auth function: pgbouncer.get_auth(username)';
    RAISE NOTICE 'Auth user: pgbouncer';
END \$\$;
SQL
