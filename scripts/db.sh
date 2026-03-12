#!/bin/sh
# PostgreSQL Database Management
# Usage: /scripts/db.sh [list|size|create|drop|stats] [name] [--watch]
set -eu
. /scripts/_lib.sh

# Check for --watch flag
WATCH=false
WATCH_INTERVAL=2
for arg in "$@"; do
    case "$arg" in
        --watch) WATCH=true ;;
        --watch=*) WATCH=true; WATCH_INTERVAL="${arg#*=}"; is_int "$WATCH_INTERVAL" || { echo "ERROR: --watch interval must be a number"; exit 1; } ;;
    esac
done

# Remove --watch from arguments
CMD="${1:-list}"
case "$CMD" in --watch*) CMD="list" ;; esac
NAME="${2:-}"
case "$NAME" in --watch*) NAME="" ;; esac

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1"; }

# Main function (uses global CMD/NAME vars, not positional args)
# shellcheck disable=SC2120
run_command() {
case "$CMD" in
list)
echo "
══════════════════════════════════════════════════════════════
                   All Databases
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    d.datname AS name,
    pg_size_pretty(pg_database_size(d.datname)) AS size,
    pg_catalog.pg_get_userbyid(d.datdba) AS owner,
    pg_encoding_to_char(d.encoding) AS encoding,
    d.datcollate AS collation,
    s.numbackends AS connections
FROM pg_database d
LEFT JOIN pg_stat_database s ON d.datname = s.datname
WHERE d.datname NOT LIKE 'template%'
ORDER BY pg_database_size(d.datname) DESC;"
;;

size)
echo "
══════════════════════════════════════════════════════════════
              Database Sizes (Detailed)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    datname AS database,
    pg_size_pretty(pg_database_size(datname)) AS total_size,
    pg_database_size(datname) AS bytes
FROM pg_database
WHERE datname NOT LIKE 'template%'
ORDER BY pg_database_size(datname) DESC;"

TOTAL=$(psql_exec "SELECT pg_size_pretty(sum(pg_database_size(datname))) FROM pg_database WHERE datname NOT LIKE 'template%';")
echo ""
echo "Total: $TOTAL"
;;

stats)
if [ -z "$NAME" ]; then
    NAME="$POSTGRES_DB"
fi
validate_name "$NAME"
SAFE_NAME=$(sql_escape "$NAME")
echo "
══════════════════════════════════════════════════════════════
          Database Statistics: $NAME
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    datname AS database,
    pg_size_pretty(pg_database_size(datname)) AS size,
    numbackends AS connections,
    xact_commit AS commits,
    xact_rollback AS rollbacks,
    blks_read AS blocks_read,
    blks_hit AS blocks_hit,
    ROUND(100.0 * blks_hit / NULLIF(blks_hit + blks_read, 0), 2) AS cache_hit_pct,
    tup_returned AS rows_returned,
    tup_fetched AS rows_fetched,
    tup_inserted AS inserts,
    tup_updated AS updates,
    tup_deleted AS deletes,
    conflicts,
    deadlocks,
    temp_files,
    pg_size_pretty(temp_bytes) AS temp_size,
    stats_reset::timestamp(0) AS stats_reset
FROM pg_stat_database
WHERE datname = '$SAFE_NAME';"
;;

create)
if [ -z "$NAME" ]; then
    echo "Usage: $0 create <database_name> [owner]"
    exit 1
fi
validate_name "$NAME"
OWNER="${3:-$POSTGRES_USER}"
validate_name "$OWNER"
echo "Creating database '$NAME' with owner '$OWNER'..."
psql_exec "CREATE DATABASE \"$NAME\" OWNER \"$OWNER\";"
echo "Database '$NAME' created."
;;

drop)
if [ -z "$NAME" ]; then
    echo "Usage: $0 drop <database_name>"
    exit 1
fi
validate_name "$NAME"
if [ "$NAME" = "postgres" ] || [ "$NAME" = "$POSTGRES_DB" ]; then
    echo "ERROR: Cannot drop system or main database."
    exit 1
fi
echo "WARNING: This will permanently delete database '$NAME'!"
echo "Type 'yes' to confirm:"
read -r CONFIRM
if [ "$CONFIRM" = "yes" ]; then
    SAFE_NAME=$(sql_escape "$NAME")
    # Terminate connections first
    psql_exec "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='$SAFE_NAME' AND pid != pg_backend_pid();" >/dev/null 2>&1 || true
    psql_exec "DROP DATABASE \"$NAME\" WITH (FORCE);"
    echo "Database '$NAME' dropped."
else
    echo "Cancelled."
fi
;;

connections)
if [ -z "$NAME" ]; then
    NAME="$POSTGRES_DB"
fi
validate_name "$NAME"
SAFE_NAME=$(sql_escape "$NAME")
echo "
══════════════════════════════════════════════════════════════
        Connections to Database: $NAME
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    client_addr AS client,
    state,
    EXTRACT(EPOCH FROM (now()-backend_start))::int AS conn_age,
    EXTRACT(EPOCH FROM (now()-query_start))::int AS query_age,
    LEFT(query, 50) AS query
FROM pg_stat_activity
WHERE datname = '$SAFE_NAME'
ORDER BY backend_start;"
;;

*)
echo "Usage: $0 [command] [name] [--watch]"
echo ""
echo "Commands:"
echo "  list              - List all databases (default)"
echo "  size              - Show database sizes"
echo "  stats [db]        - Detailed statistics for database"
echo "  connections [db]  - Show connections to database"
echo "  create <name>     - Create new database"
echo "  drop <name>       - Drop database (with confirmation)"
echo ""
echo "Options:"
echo "  --watch           - Refresh every 2 seconds"
echo "  --watch=N         - Refresh every N seconds"
echo ""
echo "Examples:"
echo "  $0 size --watch        # Monitor database sizes"
echo "  $0 size --watch=5      # Monitor every 5 seconds"
exit 0
;;
esac
}

# Execute with or without watch
if [ "$WATCH" = "true" ]; then
    # Don't allow watch for create/drop
    case "$CMD" in
        create|drop)
            echo "ERROR: --watch not supported for $CMD"
            exit 1
            ;;
    esac

    trap 'echo ""; echo "Stopped."; exit 0' INT
    while true; do
        clear
        echo "$(date '+%Y-%m-%d %H:%M:%S') | Refresh: ${WATCH_INTERVAL}s | Press Ctrl+C to stop"
        echo ""
        run_command
        sleep "$WATCH_INTERVAL"
    done
else
    run_command
fi
