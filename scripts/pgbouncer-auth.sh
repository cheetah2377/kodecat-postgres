#!/bin/sh
# =============================================================================
# PgBouncer Auth Setup - Install auth function in all databases
# =============================================================================
# Usage: /scripts/pgbouncer-auth.sh [install|check|list]
#
# This script installs the pgbouncer.get_auth() function in all databases
# so that PgBouncer's auth_query can authenticate users against any database.
# =============================================================================

set -e

DB_USER="${POSTGRES_USER:-postgres}"
INITDB_SQL="/docker-entrypoint-initdb.d/04-pgbouncer-auth.sh"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

CMD="${1:-install}"

psql_exec() { psql -U "$DB_USER" -d "$1" -t -A -c "$2" 2>/dev/null; }
psql_cmd() { psql -U "$DB_USER" -d "$1" -c "$2" 2>/dev/null; }

# Get list of all user databases (excluding templates unless installing there)
get_databases() {
    psql_exec postgres "SELECT datname FROM pg_database WHERE datistemplate = false AND datname != 'postgres' ORDER BY datname;"
}

# Check if pgbouncer schema exists in a database
has_pgbouncer_schema() {
    result=$(psql_exec "$1" "SELECT 1 FROM information_schema.schemata WHERE schema_name = 'pgbouncer';")
    [ "$result" = "1" ]
}

case "$CMD" in
install)
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}  PgBouncer Auth - Install to All DBs${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo ""

    # Inline SQL for installing pgbouncer auth in a database
    install_auth_in_db() {
        local target_db="$1"
        psql -U "$DB_USER" -d "$target_db" <<'AUTHSQL' > /dev/null 2>&1
CREATE SCHEMA IF NOT EXISTS pgbouncer;
CREATE OR REPLACE FUNCTION pgbouncer.get_auth(p_usename TEXT)
RETURNS TABLE(usename NAME, passwd TEXT) AS
$$
BEGIN
    RETURN QUERY
    SELECT u.usename, u.passwd::TEXT
    FROM pg_catalog.pg_shadow u
    WHERE u.usename = p_usename;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
REVOKE ALL ON FUNCTION pgbouncer.get_auth(TEXT) FROM PUBLIC;
DO $do$
BEGIN
    IF EXISTS (SELECT FROM pg_roles WHERE rolname = 'pgbouncer') THEN
        GRANT USAGE ON SCHEMA pgbouncer TO pgbouncer;
        GRANT EXECUTE ON FUNCTION pgbouncer.get_auth(TEXT) TO pgbouncer;
    END IF;
END $do$;
AUTHSQL
    }

    # Install in template1 (for future databases)
    echo -e "${BLUE}Installing in template1 (for new databases)...${NC}"
    if install_auth_in_db template1; then
        echo -e "${GREEN}✓ template1${NC}"
    else
        echo -e "${YELLOW}⚠ template1 (may already exist)${NC}"
    fi

    # Install in postgres database
    echo -e "${BLUE}Installing in postgres database...${NC}"
    if install_auth_in_db postgres; then
        echo -e "${GREEN}✓ postgres${NC}"
    else
        echo -e "${YELLOW}⚠ postgres (may already exist)${NC}"
    fi

    # Install in all user databases
    echo ""
    echo -e "${BLUE}Installing in user databases...${NC}"
    DATABASES=$(get_databases)
    if [ -z "$DATABASES" ]; then
        echo -e "${YELLOW}No user databases found${NC}"
    else
        for db in $DATABASES; do
            if install_auth_in_db "$db"; then
                echo -e "${GREEN}✓ $db${NC}"
            else
                echo -e "${YELLOW}⚠ $db (may already exist)${NC}"
            fi
        done
    fi

    echo ""
    echo -e "${GREEN}========================================${NC}"
    echo -e "${GREEN}  PgBouncer auth installed!${NC}"
    echo -e "${GREEN}========================================${NC}"
    ;;

check)
    echo -e "${BLUE}========================================${NC}"
    echo -e "${BLUE}  PgBouncer Auth - Check Installation${NC}"
    echo -e "${BLUE}========================================${NC}"
    echo ""

    printf "%-20s %s\n" "DATABASE" "STATUS"
    printf "%-20s %s\n" "--------" "------"

    # Check template1
    if has_pgbouncer_schema template1; then
        printf "%-20s ${GREEN}%s${NC}\n" "template1" "✓ installed"
    else
        printf "%-20s ${RED}%s${NC}\n" "template1" "✗ missing"
    fi

    # Check postgres
    if has_pgbouncer_schema postgres; then
        printf "%-20s ${GREEN}%s${NC}\n" "postgres" "✓ installed"
    else
        printf "%-20s ${RED}%s${NC}\n" "postgres" "✗ missing"
    fi

    # Check user databases
    DATABASES=$(get_databases)
    for db in $DATABASES; do
        if has_pgbouncer_schema "$db"; then
            printf "%-20s ${GREEN}%s${NC}\n" "$db" "✓ installed"
        else
            printf "%-20s ${RED}%s${NC}\n" "$db" "✗ missing"
        fi
    done
    ;;

list)
    echo "Databases with pgbouncer schema:"
    for db in template1 postgres $(get_databases); do
        if has_pgbouncer_schema "$db"; then
            echo "  $db"
        fi
    done
    ;;

*)
    echo "Usage: $0 [command]"
    echo ""
    echo "Commands:"
    echo "  install  - Install pgbouncer auth in all databases (default)"
    echo "  check    - Check which databases have pgbouncer auth"
    echo "  list     - List databases with pgbouncer schema"
    echo ""
    echo "Description:"
    echo "  PgBouncer uses auth_query to authenticate users. The auth function"
    echo "  must exist in each database that users connect to. This script"
    echo "  automatically installs the function in all databases."
    echo ""
    echo "  Installing in template1 ensures new databases automatically have it."
    exit 0
    ;;
esac
