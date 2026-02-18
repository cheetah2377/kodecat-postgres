#!/bin/sh
# =============================================================================
# Manual Init Script - Run init files manually
# =============================================================================
# Usage: docker exec postgres /scripts/init.sh
#
# This script runs all .sql and .sh files in /docker-entrypoint-initdb.d/ in order.
# Useful when database already exists and init was skipped.
# =============================================================================

set -e
. /scripts/_lib.sh

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Database connection
DB_USER="${POSTGRES_USER:-postgres}"
DB_NAME="${POSTGRES_DB:-postgres}"
INITDB_DIR="/docker-entrypoint-initdb.d"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  PostgreSQL Manual Init${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

# Check if initdb directory exists and has files
if [ ! -d "$INITDB_DIR" ]; then
    echo -e "${RED}Error: $INITDB_DIR directory not found${NC}"
    exit 1
fi

INIT_FILES=$(find "$INITDB_DIR" -maxdepth 1 \( -name "*.sql" -o -name "*.sh" \) -type f 2>/dev/null | sort)

if [ -z "$INIT_FILES" ]; then
    echo -e "${YELLOW}No init files found in $INITDB_DIR${NC}"
    exit 0
fi

echo -e "${GREEN}Found init files:${NC}"
for f in $INIT_FILES; do
    echo "  - $(basename "$f")"
done
echo ""

# Run files in sorted order (handles mixed .sql and .sh)
for f in $INIT_FILES; do
    filename=$(basename "$f")
    echo -e "${BLUE}Running: $filename${NC}"
    case "$f" in
        *.sql)
            if psql -U "$DB_USER" -d "$DB_NAME" -f "$f" 2>&1; then
                echo -e "${GREEN}✓ $filename completed${NC}"
            else
                echo -e "${RED}✗ $filename failed${NC}"
                exit 1
            fi
            ;;
        *.sh)
            if sh "$f" 2>&1; then
                echo -e "${GREEN}✓ $filename completed${NC}"
            else
                echo -e "${RED}✗ $filename failed${NC}"
                exit 1
            fi
            ;;
    esac
    echo ""
done

# Set passwords from environment variables (if provided)
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  Setting Passwords from Environment${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

PASSWORD_COUNT=0

# App user password
if [ -n "$APP_DB_PASSWORD" ]; then
    SAFE_PASS=$(sql_escape "$APP_DB_PASSWORD")
    APP_USER="${APP_DB_USER:-app}"
    if psql -U "$DB_USER" -d "$DB_NAME" -c "ALTER ROLE \"$APP_USER\" WITH PASSWORD '$SAFE_PASS';" 2>/dev/null; then
        echo -e "${GREEN}✓ $APP_USER password set${NC}"
        PASSWORD_COUNT=$((PASSWORD_COUNT + 1))
    else
        echo -e "${YELLOW}⚠ $APP_USER user not found (create it first)${NC}"
    fi
else
    echo -e "${YELLOW}⚠ APP_DB_PASSWORD not set${NC}"
fi

# Replicator user password
if [ -n "$REPLICATION_PASSWORD" ]; then
    SAFE_PASS=$(sql_escape "$REPLICATION_PASSWORD")
    if psql -U "$DB_USER" -d "$DB_NAME" -c "ALTER ROLE replicator WITH PASSWORD '$SAFE_PASS';" 2>/dev/null; then
        echo -e "${GREEN}✓ replicator password set${NC}"
        PASSWORD_COUNT=$((PASSWORD_COUNT + 1))
    else
        echo -e "${YELLOW}⚠ replicator user not found (create it first)${NC}"
    fi
else
    echo -e "${YELLOW}⚠ REPLICATION_PASSWORD not set${NC}"
fi

# PgBouncer auth user password
if [ -n "$PGBOUNCER_PASSWORD" ]; then
    SAFE_PASS=$(sql_escape "$PGBOUNCER_PASSWORD")
    if psql -U "$DB_USER" -d "$DB_NAME" -c "ALTER ROLE pgbouncer WITH PASSWORD '$SAFE_PASS';" 2>/dev/null; then
        echo -e "${GREEN}✓ pgbouncer password set${NC}"
        PASSWORD_COUNT=$((PASSWORD_COUNT + 1))
    else
        echo -e "${YELLOW}⚠ pgbouncer user not found (create it first)${NC}"
    fi
else
    echo -e "${YELLOW}⚠ PGBOUNCER_PASSWORD not set${NC}"
fi

echo ""

# Install PgBouncer auth function in all databases
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}  Installing PgBouncer Auth in All DBs${NC}"
echo -e "${BLUE}========================================${NC}"
echo ""

if [ -x "/scripts/pgbouncer-auth.sh" ]; then
    /scripts/pgbouncer-auth.sh install
else
    echo -e "${YELLOW}⚠ pgbouncer-auth.sh not found, skipping${NC}"
fi

echo ""
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}  Init completed!${NC}"
echo -e "${GREEN}  Passwords set: $PASSWORD_COUNT${NC}"
echo -e "${GREEN}========================================${NC}"
echo ""
echo -e "${BLUE}Users configured:${NC}"
APP_USER="${APP_DB_USER:-app}"
psql -U "$DB_USER" -d "$DB_NAME" -t -c "SELECT rolname, CASE WHEN rolcanlogin THEN 'LOGIN' ELSE 'NOLOGIN' END, CASE WHEN rolsuper THEN 'SUPERUSER' ELSE '' END, CASE WHEN rolreplication THEN 'REPLICATION' ELSE '' END, CASE WHEN rolcreatedb THEN 'CREATEDB' ELSE '' END FROM pg_roles WHERE rolname IN ('postgres', '$APP_USER', 'replicator', 'pgbouncer') ORDER BY rolname;" 2>/dev/null || true
