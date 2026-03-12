#!/bin/sh
# =============================================================================
# Service Database Provisioning (Idempotent)
# =============================================================================
# Runs from the postgres-init container on every deploy.
# Connects to PostgreSQL via TCP and ensures all service databases,
# users, extensions, and permissions are correctly configured.
#
# Environment:
#   PGHOST              - PostgreSQL hostname (default: postgres)
#   PGPORT              - PostgreSQL port (default: 5432)
#   POSTGRES_USER       - Superuser name (default: postgres)
#   PGPASSWORD          - Superuser password (required)
#   SERVICE_DATABASES   - Comma-separated list of db:user:password entries
#   PGBOUNCER_PASSWORD  - PgBouncer auth user password (optional)
#
# Usage:
#   docker exec postgres-init /scripts/provision.sh
#   # Or as init container command in docker-compose
# =============================================================================
set -eu

. /scripts/_lib.sh

# ---------------------------------------------------------------------------
# Connection settings
# ---------------------------------------------------------------------------
DB_USER="${POSTGRES_USER:-postgres}"
DB_HOST="${PGHOST:-postgres}"
DB_PORT="${PGPORT:-5432}"

# psql wrapper: execute SQL, return output
pg_exec() {
    _db="${1}"
    _sql="${2}"
    psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$_db" -t -A -c "$_sql"
}

# psql wrapper: execute SQL block (heredoc-safe)
pg_sql() {
    _db="${1}"
    shift
    psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$_db" -v ON_ERROR_STOP=1 "$@"
}

# ---------------------------------------------------------------------------
# Standard extensions to install in every service database
# ---------------------------------------------------------------------------
EXTENSIONS="pg_stat_statements pg_buffercache pgaudit pgroonga pg_trgm unaccent fuzzystrmatch btree_gin btree_gist uuid-ossp pgcrypto citext"

# ---------------------------------------------------------------------------
# Wait for PostgreSQL to be ready
# ---------------------------------------------------------------------------
printf '%s\n' ""
printf '%s\n' "══════════════════════════════════════════════════════════════"
printf '%s\n' "  PostgreSQL Service Provisioning"
printf '%s\n' "══════════════════════════════════════════════════════════════"
printf '%s\n' ""
printf '%s\n' "Connecting to $DB_HOST:$DB_PORT as $DB_USER..."

RETRIES=30
while ! pg_exec postgres "SELECT 1" >/dev/null 2>&1; do
    RETRIES=$((RETRIES - 1))
    if [ "$RETRIES" -le 0 ]; then
        printf '%s\n' "ERROR: PostgreSQL not available after 30 attempts"
        exit 1
    fi
    printf '%s\n' "  Waiting for PostgreSQL... ($RETRIES attempts left)"
    sleep 2
done
printf '%s\n' "PostgreSQL is ready."

# ---------------------------------------------------------------------------
# Parse SERVICE_DATABASES
# ---------------------------------------------------------------------------
SERVICE_DATABASES="${SERVICE_DATABASES:-}"

if [ -z "$SERVICE_DATABASES" ]; then
    printf '%s\n' ""
    printf '%s\n' "SERVICE_DATABASES not set, nothing to provision."
    printf '%s\n' "Done."
    exit 0
fi

PROVISIONED=0
FAILED=0

OLD_IFS="$IFS"
IFS=","
for entry in $SERVICE_DATABASES; do
    IFS="$OLD_IFS"

    # Parse db:user:password
    db_name=$(printf '%s' "$entry" | cut -d: -f1)
    db_user=$(printf '%s' "$entry" | cut -d: -f2)
    db_pass=$(printf '%s' "$entry" | cut -d: -f3-)

    if [ -z "$db_name" ] || [ -z "$db_user" ] || [ -z "$db_pass" ]; then
        printf '%s\n' "WARNING: Skipping malformed entry (expected db:user:password)"
        FAILED=$((FAILED + 1))
        IFS=","
        continue
    fi

    validate_name "$db_name"
    validate_name "$db_user"
    SAFE_PASS=$(sql_escape "$db_pass")
    SAFE_USER=$(sql_ident "$db_user")
    SAFE_DB=$(sql_ident "$db_name")

    printf '%s\n' ""
    printf '%s\n' ">> Provisioning: $db_name (user: $db_user)"

    # --- 1. Create or update role ---
    pg_sql postgres <<SQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${SAFE_USER}') THEN
        CREATE ROLE "${SAFE_USER}" WITH LOGIN PASSWORD '${SAFE_PASS}';
        RAISE NOTICE '   Created role: ${SAFE_USER}';
    ELSE
        ALTER ROLE "${SAFE_USER}" WITH PASSWORD '${SAFE_PASS}';
        RAISE NOTICE '   Role exists, password updated';
    END IF;
END \$\$;
SQL

    # --- 2. Create database if not exists ---
    DB_EXISTS=$(pg_exec postgres "SELECT 1 FROM pg_database WHERE datname = '${SAFE_DB}';" || true)

    if [ "$DB_EXISTS" != "1" ]; then
        pg_exec postgres "CREATE DATABASE \"${SAFE_DB}\" OWNER \"${SAFE_USER}\";"
        printf '%s\n' "   Created database: $db_name"
    else
        pg_exec postgres "ALTER DATABASE \"${SAFE_DB}\" OWNER TO \"${SAFE_USER}\";"
        printf '%s\n' "   Database exists, ownership ensured"
    fi

    # --- 3. Grant privileges ---
    pg_exec postgres "GRANT ALL PRIVILEGES ON DATABASE \"${SAFE_DB}\" TO \"${SAFE_USER}\";"

    # Grant schema public access (required since PG15)
    pg_exec "$db_name" "GRANT ALL ON SCHEMA public TO \"${SAFE_USER}\";" 2>/dev/null || true

    # --- 3b. Create owner schema (some apps like Zulip need schema matching db name) ---
    pg_exec "$db_name" "CREATE SCHEMA IF NOT EXISTS \"${SAFE_DB}\" AUTHORIZATION \"${SAFE_USER}\";" 2>/dev/null || true

    # --- 4. Install standard extensions ---
    printf '%s\n' "   Installing extensions..."
    ext_ok=0
    ext_skip=0
    for ext in $EXTENSIONS; do
        if pg_exec "$db_name" "CREATE EXTENSION IF NOT EXISTS \"$ext\";" >/dev/null 2>&1; then
            ext_ok=$((ext_ok + 1))
        else
            ext_skip=$((ext_skip + 1))
        fi
    done
    printf '%s\n' "   Extensions: $ext_ok installed, $ext_skip skipped"

    # --- 5. Install PgBouncer auth function ---
    if [ -n "${PGBOUNCER_PASSWORD:-}" ]; then
        # Check if pgbouncer role exists before installing auth function
        PGB_EXISTS=$(pg_exec postgres "SELECT 1 FROM pg_roles WHERE rolname = 'pgbouncer';" || true)
        if [ "$PGB_EXISTS" = "1" ]; then
            pg_sql "$db_name" <<'AUTHSQL' 2>/dev/null && printf '%s\n' "   PgBouncer auth function installed" || printf '%s\n' "   [WARN] PgBouncer auth function failed"
CREATE SCHEMA IF NOT EXISTS pgbouncer;

CREATE OR REPLACE FUNCTION pgbouncer.get_auth(p_usename TEXT)
RETURNS TABLE(usename name, passwd text) AS
$$
BEGIN
    RETURN QUERY
    SELECT pg_shadow.usename, pg_shadow.passwd::text
    FROM pg_shadow
    WHERE pg_shadow.usename = p_usename;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

REVOKE ALL ON FUNCTION pgbouncer.get_auth(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pgbouncer.get_auth(TEXT) TO pgbouncer;
AUTHSQL
        fi
    fi

    PROVISIONED=$((PROVISIONED + 1))
    printf '%s\n' "   Done"

    IFS=","
done
IFS="$OLD_IFS"

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
printf '%s\n' ""
printf '%s\n' "══════════════════════════════════════════════════════════════"
printf '%s\n' "  Provisioning complete"
printf '%s\n' "    Databases configured: $PROVISIONED"
if [ "$FAILED" -gt 0 ]; then
    printf '%s\n' "    Entries skipped:      $FAILED"
fi
printf '%s\n' "══════════════════════════════════════════════════════════════"

if [ "$FAILED" -gt 0 ]; then
    exit 1
fi
exit 0
