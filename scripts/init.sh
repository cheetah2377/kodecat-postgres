#!/bin/sh
# =============================================================================
# Manual Init Script - Run init files manually
# =============================================================================
# Usage: docker exec postgres /scripts/init.sh
#
# This script runs all .sql and .sh files in /docker-entrypoint-initdb.d/ in order.
# Useful when database already exists and init was skipped.
# =============================================================================

set -eu
. /scripts/_lib.sh

# Database connection
DB_USER="${POSTGRES_USER:-postgres}"
DB_NAME="${POSTGRES_DB:-postgres}"
INITDB_DIR="/docker-entrypoint-initdb.d"

printf '%s\n' "========================================"
printf '%s\n' "  PostgreSQL Manual Init"
printf '%s\n' "========================================"
echo ""

# Check if initdb directory exists and has files
if [ ! -d "$INITDB_DIR" ]; then
    printf '%s\n' "Error: $INITDB_DIR directory not found"
    exit 1
fi

INIT_FILES=$(find "$INITDB_DIR" -maxdepth 1 \( -name "*.sql" -o -name "*.sh" \) -type f 2>/dev/null | sort)

if [ -z "$INIT_FILES" ]; then
    printf '%s\n' "No init files found in $INITDB_DIR"
    exit 0
fi

printf '%s\n' "Found init files:"
for f in $INIT_FILES; do
    echo "  - $(basename "$f")"
done
echo ""

# Run files in sorted order (handles mixed .sql and .sh)
for f in $INIT_FILES; do
    filename=$(basename "$f")
    printf '%s\n' "Running: $filename"
    case "$f" in
        *.sql)
            if psql -v ON_ERROR_STOP=1 -U "$DB_USER" -d "$DB_NAME" -f "$f" 2>&1; then
                printf '%s\n' "  [OK] $filename completed"
            else
                printf '%s\n' "  [FAIL] $filename failed"
                exit 1
            fi
            ;;
        *.sh)
            if sh "$f" 2>&1; then
                printf '%s\n' "  [OK] $filename completed"
            else
                printf '%s\n' "  [FAIL] $filename failed"
                exit 1
            fi
            ;;
    esac
    echo ""
done

# Set passwords from environment variables (if provided)
printf '%s\n' "========================================"
printf '%s\n' "  Setting Passwords from Environment"
printf '%s\n' "========================================"
echo ""

PASSWORD_COUNT=0

# App user password
if [ -n "${APP_DB_PASSWORD:-}" ]; then
    SAFE_PASS=$(sql_escape "$APP_DB_PASSWORD")
    APP_USER="${APP_DB_USER:-app}"
    SAFE_USER=$(sql_ident "$APP_USER")
    if psql -U "$DB_USER" -d "$DB_NAME" -c "ALTER ROLE \"$SAFE_USER\" WITH PASSWORD '$SAFE_PASS';" 2>/dev/null; then
        printf '%s\n' "  [OK] $APP_USER password set"
        PASSWORD_COUNT=$((PASSWORD_COUNT + 1))
    else
        printf '%s\n' "  [WARN] $APP_USER user not found (create it first)"
    fi
else
    printf '%s\n' "  [SKIP] APP_DB_PASSWORD not set"
fi

# Replicator user password
if [ -n "${REPLICATION_PASSWORD:-}" ]; then
    SAFE_PASS=$(sql_escape "$REPLICATION_PASSWORD")
    if psql -U "$DB_USER" -d "$DB_NAME" -c "ALTER ROLE replicator WITH PASSWORD '$SAFE_PASS';" 2>/dev/null; then
        printf '%s\n' "  [OK] replicator password set"
        PASSWORD_COUNT=$((PASSWORD_COUNT + 1))
    else
        printf '%s\n' "  [WARN] replicator user not found (create it first)"
    fi
else
    printf '%s\n' "  [SKIP] REPLICATION_PASSWORD not set"
fi

# PgBouncer auth user password
if [ -n "${PGBOUNCER_PASSWORD:-}" ]; then
    SAFE_PASS=$(sql_escape "$PGBOUNCER_PASSWORD")
    if psql -U "$DB_USER" -d "$DB_NAME" -c "ALTER ROLE pgbouncer WITH PASSWORD '$SAFE_PASS';" 2>/dev/null; then
        printf '%s\n' "  [OK] pgbouncer password set"
        PASSWORD_COUNT=$((PASSWORD_COUNT + 1))
    else
        printf '%s\n' "  [WARN] pgbouncer user not found (create it first)"
    fi
else
    printf '%s\n' "  [SKIP] PGBOUNCER_PASSWORD not set"
fi

echo ""

# Install PgBouncer auth function in all databases
printf '%s\n' "========================================"
printf '%s\n' "  Installing PgBouncer Auth in All DBs"
printf '%s\n' "========================================"
echo ""

if [ -x "/scripts/pgbouncer-auth.sh" ]; then
    /scripts/pgbouncer-auth.sh install
else
    printf '%s\n' "  [WARN] pgbouncer-auth.sh not found, skipping"
fi

echo ""
printf '%s\n' "========================================"
printf '%s\n' "  Init completed!"
printf '%s\n' "  Passwords set: $PASSWORD_COUNT"
printf '%s\n' "========================================"
echo ""
printf '%s\n' "Users configured:"
APP_USER="${APP_DB_USER:-app}"
SAFE_USER_ESC=$(sql_escape "$APP_USER")
psql -U "$DB_USER" -d "$DB_NAME" -t -c "SELECT rolname, CASE WHEN rolcanlogin THEN 'LOGIN' ELSE 'NOLOGIN' END, CASE WHEN rolsuper THEN 'SUPERUSER' ELSE '' END, CASE WHEN rolreplication THEN 'REPLICATION' ELSE '' END, CASE WHEN rolcreatedb THEN 'CREATEDB' ELSE '' END FROM pg_roles WHERE rolname IN ('postgres', '$SAFE_USER_ESC', 'replicator', 'pgbouncer') ORDER BY rolname;" 2>/dev/null || true
