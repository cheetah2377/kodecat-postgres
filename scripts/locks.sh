#!/bin/sh
# PostgreSQL Lock Monitor
# Usage: /scripts/locks.sh [summary|blocked|holders|table TABLE]
set -eu
. /scripts/_lib.sh

CMD="${1:-summary}"
ARG="${2:-}"

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }

case "$CMD" in
summary)
echo "
══════════════════════════════════════════════
            Lock Summary
══════════════════════════════════════════════"
psql_cmd "SELECT
    locktype AS type,
    mode,
    count(*) AS count,
    count(*) FILTER (WHERE granted) AS granted,
    count(*) FILTER (WHERE NOT granted) AS waiting
FROM pg_locks
GROUP BY locktype, mode
ORDER BY count DESC;"
;;

blocked)
echo "
══════════════════════════════════════════════
          Blocked Processes
══════════════════════════════════════════════"
psql_cmd "SELECT
    blocked_locks.pid AS blocked_pid,
    blocked_activity.usename AS blocked_user,
    blocking_locks.pid AS blocking_pid,
    blocking_activity.usename AS blocking_user,
    blocked_activity.datname AS database,
    blocked_locks.locktype AS lock_type,
    COALESCE(blocked_locks.relation::regclass::text, blocked_locks.transactionid::text) AS locked_item,
    EXTRACT(EPOCH FROM (now() - blocked_activity.query_start))::int AS wait_seconds,
    LEFT(blocked_activity.query, 40) AS blocked_query,
    LEFT(blocking_activity.query, 40) AS blocking_query
FROM pg_locks blocked_locks
JOIN pg_stat_activity blocked_activity ON blocked_activity.pid = blocked_locks.pid
JOIN pg_locks blocking_locks ON blocking_locks.locktype = blocked_locks.locktype
    AND blocking_locks.database IS NOT DISTINCT FROM blocked_locks.database
    AND blocking_locks.relation IS NOT DISTINCT FROM blocked_locks.relation
    AND blocking_locks.page IS NOT DISTINCT FROM blocked_locks.page
    AND blocking_locks.tuple IS NOT DISTINCT FROM blocked_locks.tuple
    AND blocking_locks.virtualxid IS NOT DISTINCT FROM blocked_locks.virtualxid
    AND blocking_locks.transactionid IS NOT DISTINCT FROM blocked_locks.transactionid
    AND blocking_locks.classid IS NOT DISTINCT FROM blocked_locks.classid
    AND blocking_locks.objid IS NOT DISTINCT FROM blocked_locks.objid
    AND blocking_locks.objsubid IS NOT DISTINCT FROM blocked_locks.objsubid
    AND blocking_locks.pid != blocked_locks.pid
JOIN pg_stat_activity blocking_activity ON blocking_activity.pid = blocking_locks.pid
WHERE NOT blocked_locks.granted
ORDER BY wait_seconds DESC;"
;;

holders)
echo "
══════════════════════════════════════════════
           Lock Holders
══════════════════════════════════════════════"
psql_cmd "SELECT
    l.pid,
    a.usename AS user,
    a.datname AS database,
    l.locktype AS type,
    l.mode,
    COALESCE(l.relation::regclass::text, l.transactionid::text, l.virtualxid::text) AS target,
    l.granted,
    EXTRACT(EPOCH FROM (now() - a.query_start))::int AS query_secs,
    LEFT(a.query, 50) AS query
FROM pg_locks l
JOIN pg_stat_activity a ON a.pid = l.pid
WHERE l.pid != pg_backend_pid()
ORDER BY l.granted DESC, a.query_start;"
;;

table)
if [ -z "$ARG" ]; then
    echo "Usage: $0 table <table_name>"
    exit 1
fi
echo "
══════════════════════════════════════════════
        Locks on Table: $ARG
══════════════════════════════════════════════"
SAFE_ARG=$(sql_escape "$ARG")
psql_cmd "SELECT
    l.pid,
    a.usename AS user,
    l.mode,
    l.granted,
    EXTRACT(EPOCH FROM (now() - a.query_start))::int AS secs,
    LEFT(a.query, 60) AS query
FROM pg_locks l
JOIN pg_stat_activity a ON a.pid = l.pid
WHERE l.relation = '$SAFE_ARG'::regclass
ORDER BY l.granted DESC, a.query_start;"
;;

deadlocks)
echo "
══════════════════════════════════════════════
         Deadlock Statistics
══════════════════════════════════════════════"
psql_cmd "SELECT
    datname AS database,
    deadlocks,
    conflicts
FROM pg_stat_database
WHERE deadlocks > 0 OR conflicts > 0
ORDER BY deadlocks DESC;"
;;

*)
echo "Usage: $0 [command] [arg]"
echo ""
echo "Commands:"
echo "  summary       - Lock type summary (default)"
echo "  blocked       - Show blocked processes with blockers"
echo "  holders       - Show all lock holders"
echo "  table <name>  - Show locks on specific table"
echo "  deadlocks     - Show deadlock statistics"
;;
esac
