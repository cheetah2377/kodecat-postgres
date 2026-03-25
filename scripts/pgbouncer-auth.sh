#!/bin/sh
# =============================================================================
# PgBouncer Auth Setup - Install auth function in all databases
# =============================================================================
# Usage: /scripts/pgbouncer-auth.sh [install|check|list]
#
# This script installs the pgbouncer.get_auth() function in all databases
# so that PgBouncer's auth_query can authenticate users against any database.
# =============================================================================

set -eu

DB_USER="${POSTGRES_USER:-postgres}"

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
    printf '%s\n' "========================================"
    printf '%s\n' "  PgBouncer Auth - Install to All DBs"
    printf '%s\n' "========================================"
    echo ""

    # SQL for installing pgbouncer auth in a database
    install_auth_in_db() {
        target_db="$1"
        psql -U "$DB_USER" -d "$target_db" <<'AUTHSQL' > /dev/null 2>&1
CREATE SCHEMA IF NOT EXISTS pgbouncer;
CREATE OR REPLACE FUNCTION pgbouncer.get_auth(p_usename TEXT)
RETURNS TABLE(usename NAME, passwd TEXT) AS
$$
BEGIN
    RETURN QUERY
    SELECT u.rolname, u.rolpassword::TEXT
    FROM pg_catalog.pg_authid u
    WHERE u.rolname = p_usename;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp;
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
    printf '%s\n' "Installing in template1 (for new databases)..."
    if install_auth_in_db template1; then
        printf '%s\n' "  [OK] template1"
    else
        printf '%s\n' "  [WARN] template1 (may already exist)"
    fi

    # Install in postgres database
    printf '%s\n' "Installing in postgres database..."
    if install_auth_in_db postgres; then
        printf '%s\n' "  [OK] postgres"
    else
        printf '%s\n' "  [WARN] postgres (may already exist)"
    fi

    # Install in all user databases
    echo ""
    printf '%s\n' "Installing in user databases..."
    DATABASES=$(get_databases)
    if [ -z "$DATABASES" ]; then
        printf '%s\n' "  No user databases found"
    else
        for db in $DATABASES; do
            if install_auth_in_db "$db"; then
                printf '%s\n' "  [OK] $db"
            else
                printf '%s\n' "  [WARN] $db (may already exist)"
            fi
        done
    fi

    echo ""
    printf '%s\n' "========================================"
    printf '%s\n' "  PgBouncer auth installed!"
    printf '%s\n' "========================================"
    ;;

check)
    printf '%s\n' "========================================"
    printf '%s\n' "  PgBouncer Auth - Check Installation"
    printf '%s\n' "========================================"
    echo ""

    printf "%-20s %s\n" "DATABASE" "STATUS"
    printf "%-20s %s\n" "--------" "------"

    # Check template1
    if has_pgbouncer_schema template1; then
        printf "%-20s %s\n" "template1" "[OK] installed"
    else
        printf "%-20s %s\n" "template1" "[MISSING]"
    fi

    # Check postgres
    if has_pgbouncer_schema postgres; then
        printf "%-20s %s\n" "postgres" "[OK] installed"
    else
        printf "%-20s %s\n" "postgres" "[MISSING]"
    fi

    # Check user databases
    DATABASES=$(get_databases)
    for db in $DATABASES; do
        if has_pgbouncer_schema "$db"; then
            printf "%-20s %s\n" "$db" "[OK] installed"
        else
            printf "%-20s %s\n" "$db" "[MISSING]"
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
