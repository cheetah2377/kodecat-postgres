#!/bin/sh
# PostgreSQL Slow Query Analysis
# Usage: /scripts/slow-queries.sh [active|history|statements|reset]
set -eu
. /scripts/_lib.sh

CMD="${1:-active}"
THRESHOLD="${2:-30}"
is_int "$THRESHOLD" || { echo "ERROR: Threshold must be an integer."; exit 1; }

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1"; }

case "$CMD" in
active)
echo "
══════════════════════════════════════════════════════════════
        Currently Running Slow Queries (>${THRESHOLD}s)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    datname AS database,
    EXTRACT(EPOCH FROM (now() - query_start))::int AS seconds,
    state,
    wait_event_type AS wait_type,
    wait_event,
    LEFT(query, 100) AS query
FROM pg_stat_activity
WHERE state = 'active'
    AND query_start < now() - interval '$THRESHOLD seconds'
    AND pid != pg_backend_pid()
ORDER BY query_start
LIMIT 20;"
;;

history)
HAS_STATS=$(psql_exec "SELECT EXISTS(SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements');" 2>/dev/null || echo "f")
if [ "$HAS_STATS" = "t" ]; then
    echo "
══════════════════════════════════════════════════════════════
     Slowest Queries (from pg_stat_statements)
══════════════════════════════════════════════════════════════"
    psql_cmd "SELECT
        ROUND(total_exec_time::numeric, 2) AS total_ms,
        calls,
        ROUND((total_exec_time/calls)::numeric, 2) AS avg_ms,
        ROUND(mean_exec_time::numeric, 2) AS mean_ms,
        rows,
        LEFT(query, 80) AS query
    FROM pg_stat_statements
    ORDER BY mean_exec_time DESC
    LIMIT 20;"
else
    echo "pg_stat_statements extension not installed."
    echo "Install with: CREATE EXTENSION pg_stat_statements;"
    echo ""
    echo "Showing currently running queries instead..."
    $0 active
fi
;;

statements)
HAS_STATS=$(psql_exec "SELECT EXISTS(SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements');" 2>/dev/null || echo "f")
if [ "$HAS_STATS" != "t" ]; then
    echo "pg_stat_statements extension not installed."
    echo ""
    echo "To install:"
    echo "1. Add to postgresql.conf: shared_preload_libraries = 'pg_stat_statements'"
    echo "2. Restart PostgreSQL"
    echo "3. Run: CREATE EXTENSION pg_stat_statements;"
    exit 1
fi

echo "
══════════════════════════════════════════════════════════════
          pg_stat_statements Summary
══════════════════════════════════════════════════════════════"

echo ">> Top by Total Time"
psql_cmd "SELECT
    ROUND(total_exec_time::numeric/1000, 2) AS total_secs,
    calls,
    ROUND((total_exec_time/calls)::numeric, 2) AS avg_ms,
    rows,
    LEFT(query, 60) AS query
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 10;"

echo ">> Top by Calls"
psql_cmd "SELECT
    calls,
    ROUND(total_exec_time::numeric/1000, 2) AS total_secs,
    ROUND((total_exec_time/calls)::numeric, 2) AS avg_ms,
    LEFT(query, 60) AS query
FROM pg_stat_statements
ORDER BY calls DESC
LIMIT 10;"

echo ">> Top by Rows"
psql_cmd "SELECT
    rows,
    calls,
    ROUND((rows::numeric/calls), 0) AS avg_rows,
    LEFT(query, 60) AS query
FROM pg_stat_statements
WHERE calls > 0
ORDER BY rows DESC
LIMIT 10;"
;;

by-db)
HAS_STATS=$(psql_exec "SELECT EXISTS(SELECT 1 FROM pg_extension WHERE extname = 'pg_stat_statements');" 2>/dev/null || echo "f")
if [ "$HAS_STATS" != "t" ]; then
    echo "pg_stat_statements extension not installed."
    exit 1
fi
echo "
══════════════════════════════════════════════════════════════
          Query Statistics by Database
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    d.datname AS database,
    count(*) AS unique_queries,
    sum(s.calls) AS total_calls,
    ROUND(sum(s.total_exec_time)::numeric/1000, 2) AS total_secs,
    ROUND(avg(s.mean_exec_time)::numeric, 2) AS avg_ms
FROM pg_stat_statements s
JOIN pg_database d ON s.dbid = d.oid
GROUP BY d.datname
ORDER BY sum(s.total_exec_time) DESC;"
;;

reset)
echo "Resetting pg_stat_statements..."
psql_exec "SELECT pg_stat_statements_reset();" 2>/dev/null || echo "Extension not installed"
echo "Statistics reset."
;;

waiting)
echo "
══════════════════════════════════════════════════════════════
              Queries Waiting on Locks
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    datname AS database,
    wait_event_type,
    wait_event,
    EXTRACT(EPOCH FROM (now() - query_start))::int AS wait_secs,
    LEFT(query, 80) AS query
FROM pg_stat_activity
WHERE wait_event_type IS NOT NULL
    AND state = 'active'
    AND pid != pg_backend_pid()
ORDER BY query_start
LIMIT 20;"
;;

*)
echo "Usage: $0 [command] [threshold_seconds]"
echo ""
echo "Commands:"
echo "  active [secs]  - Show currently running slow queries (default: >30s)"
echo "  history        - Show slowest queries from pg_stat_statements"
echo "  statements     - Detailed pg_stat_statements analysis"
echo "  by-db          - Query statistics grouped by database"
echo "  waiting        - Show queries waiting on locks"
echo "  reset          - Reset pg_stat_statements statistics"
;;
esac
