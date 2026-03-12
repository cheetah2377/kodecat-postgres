#!/bin/sh
# PostgreSQL Query Monitor
# Usage: /scripts/queries.sh [active|slow|blocked|kill PID] [--watch]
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

CMD="${1:-active}"
case "$CMD" in --watch*) CMD="active" ;; esac
ARG="${2:-}"
case "$ARG" in --watch*) ARG="" ;; esac

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1"; }

run_command() {
case "$CMD" in
active)
echo "
═══════════════════════════════════════════════════════════════
                    Active Queries
═══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    datname AS db,
    state,
    EXTRACT(EPOCH FROM (now()-query_start))::int AS secs,
    wait_event_type AS wait,
    LEFT(query, 60) AS query
FROM pg_stat_activity
WHERE state = 'active' AND pid != pg_backend_pid()
ORDER BY query_start;"
;;

slow)
THRESHOLD="${ARG:-60}"
is_int "$THRESHOLD" || { echo "ERROR: Threshold must be an integer."; exit 1; }
echo "
═══════════════════════════════════════════════════════════════
              Slow Queries (>${THRESHOLD}s)
═══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    datname AS db,
    EXTRACT(EPOCH FROM (now()-query_start))::int AS seconds,
    wait_event_type AS wait,
    LEFT(query, 80) AS query
FROM pg_stat_activity
WHERE state = 'active'
  AND query_start < now() - interval '$THRESHOLD seconds'
  AND pid != pg_backend_pid()
ORDER BY query_start;"
;;

blocked)
echo "
═══════════════════════════════════════════════════════════════
                   Blocked Queries
═══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    blocked.pid AS blocked_pid,
    blocked.usename AS blocked_user,
    blocking.pid AS blocking_pid,
    blocking.usename AS blocking_user,
    EXTRACT(EPOCH FROM (now()-blocked.query_start))::int AS wait_secs,
    LEFT(blocked.query, 50) AS blocked_query
FROM pg_stat_activity blocked
JOIN pg_stat_activity blocking ON blocking.pid = ANY(pg_blocking_pids(blocked.pid))
WHERE cardinality(pg_blocking_pids(blocked.pid)) > 0;"
;;

running)
echo "
═══════════════════════════════════════════════════════════════
                  All Running Queries
═══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    datname AS db,
    state,
    EXTRACT(EPOCH FROM (now()-query_start))::int AS secs,
    wait_event_type AS wait,
    LEFT(query, 60) AS query
FROM pg_stat_activity
WHERE pid != pg_backend_pid() AND query NOT LIKE '%pg_stat%'
ORDER BY state, query_start;"
;;

kill)
if [ -z "$ARG" ]; then
    echo "Usage: $0 kill <PID>"
    exit 1
fi
is_int "$ARG" || { echo "ERROR: PID must be an integer."; exit 1; }
echo "Terminating query with PID $ARG..."
RESULT=$(psql_exec "SELECT pg_terminate_backend($ARG);")
[ "$RESULT" = "t" ] && echo "Query terminated." || echo "Failed to terminate (PID may not exist)."
;;

cancel)
if [ -z "$ARG" ]; then
    echo "Usage: $0 cancel <PID>"
    exit 1
fi
is_int "$ARG" || { echo "ERROR: PID must be an integer."; exit 1; }
echo "Cancelling query with PID $ARG..."
RESULT=$(psql_exec "SELECT pg_cancel_backend($ARG);")
[ "$RESULT" = "t" ] && echo "Query cancelled." || echo "Failed to cancel."
;;

*)
echo "Usage: $0 [command] [arg] [--watch]"
echo ""
echo "Commands:"
echo "  active       - Show active queries (default)"
echo "  slow [secs]  - Show queries running longer than N seconds (default: 60)"
echo "  blocked      - Show blocked queries and blockers"
echo "  running      - Show all running queries"
echo "  cancel <PID> - Cancel a query (graceful)"
echo "  kill <PID>   - Terminate a connection (force)"
echo ""
echo "Options:"
echo "  --watch      - Refresh every 2 seconds"
echo "  --watch=N    - Refresh every N seconds"
echo ""
echo "Examples:"
echo "  $0 active --watch     # Monitor active queries"
echo "  $0 slow 30 --watch    # Monitor queries > 30s"
exit 0
;;
esac
}

# Execute with or without watch
if [ "$WATCH" = "true" ]; then
    case "$CMD" in
        kill|cancel)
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
