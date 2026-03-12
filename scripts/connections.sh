#!/bin/sh
# PostgreSQL Connection Monitor
# Usage: /scripts/connections.sh [summary|by-db|by-user|by-state|by-client|terminate DB]
set -eu
. /scripts/_lib.sh

CMD="${1:-summary}"
ARG="${2:-}"

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1"; }

case "$CMD" in
summary)
MAX=$(psql_exec "SHOW max_connections;")
USED=$(psql_exec "SELECT count(*) FROM pg_stat_activity;")
RESERVED=$(psql_exec "SHOW superuser_reserved_connections;")
AVAILABLE=$((MAX - RESERVED))
PCT=$((USED * 100 / AVAILABLE))

echo "
══════════════════════════════════════════════
         Connection Summary
══════════════════════════════════════════════
Max Connections:      $MAX
Reserved (superuser): $RESERVED
Available:            $AVAILABLE
Currently Used:       $USED ($PCT%)
"
psql_cmd "SELECT
    state,
    count(*) as count,
    string_agg(DISTINCT usename, ', ') as users
FROM pg_stat_activity
WHERE pid != pg_backend_pid()
GROUP BY state
ORDER BY count DESC;"
;;

by-db|db)
echo "
══════════════════════════════════════════════
         Connections by Database
══════════════════════════════════════════════"
psql_cmd "SELECT
    datname AS database,
    count(*) AS connections,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_tx
FROM pg_stat_activity
WHERE pid != pg_backend_pid()
GROUP BY datname
ORDER BY connections DESC;"
;;

by-user|user)
echo "
══════════════════════════════════════════════
          Connections by User
══════════════════════════════════════════════"
psql_cmd "SELECT
    usename AS user,
    count(*) AS connections,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    string_agg(DISTINCT datname, ', ') AS databases
FROM pg_stat_activity
WHERE pid != pg_backend_pid() AND usename IS NOT NULL
GROUP BY usename
ORDER BY connections DESC;"
;;

by-state|state)
echo "
══════════════════════════════════════════════
          Connections by State
══════════════════════════════════════════════"
psql_cmd "SELECT
    COALESCE(state, 'unknown') AS state,
    count(*) AS count,
    COALESCE(wait_event_type, '-') AS wait_type,
    string_agg(DISTINCT usename, ', ') AS users
FROM pg_stat_activity
WHERE pid != pg_backend_pid()
GROUP BY state, wait_event_type
ORDER BY count DESC;"
;;

by-client|client)
echo "
══════════════════════════════════════════════
          Connections by Client
══════════════════════════════════════════════"
psql_cmd "SELECT
    COALESCE(client_addr::text, 'local') AS client,
    count(*) AS connections,
    string_agg(DISTINCT usename, ', ') AS users,
    string_agg(DISTINCT datname, ', ') AS databases
FROM pg_stat_activity
WHERE pid != pg_backend_pid()
GROUP BY client_addr
ORDER BY connections DESC;"
;;

oldest)
echo "
══════════════════════════════════════════════
         Oldest Connections
══════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    datname AS db,
    COALESCE(client_addr::text, 'local') AS client,
    state,
    EXTRACT(EPOCH FROM (now()-backend_start))::int AS age_secs,
    backend_start::timestamp(0) AS connected_at
FROM pg_stat_activity
WHERE pid != pg_backend_pid()
ORDER BY backend_start
LIMIT 15;"
;;

terminate)
if [ -z "$ARG" ]; then
    echo "Usage: $0 terminate <database>"
    exit 1
fi
SAFE_ARG=$(sql_escape "$ARG")
echo "Terminating all connections to database '$ARG'..."
COUNT=$(psql_exec "SELECT count(*) FROM pg_stat_activity WHERE datname='$SAFE_ARG' AND pid != pg_backend_pid();")
psql_exec "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname='$SAFE_ARG' AND pid != pg_backend_pid();" >/dev/null
echo "Terminated $COUNT connections."
;;

*)
echo "Usage: $0 [command] [arg]"
echo ""
echo "Commands:"
echo "  summary        - Connection summary (default)"
echo "  by-db          - Connections grouped by database"
echo "  by-user        - Connections grouped by user"
echo "  by-state       - Connections grouped by state"
echo "  by-client      - Connections grouped by client IP"
echo "  oldest         - Show oldest connections"
echo "  terminate <db> - Terminate all connections to a database"
;;
esac
