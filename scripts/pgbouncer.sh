#!/bin/sh
# PgBouncer Monitoring
# Usage: /scripts/pgbouncer.sh [status|pools|clients|servers|stats|databases|config]
#
# Note: This script connects to the PgBouncer admin console.
# Requires: PGBOUNCER_HOST (default: pgbouncer), PGBOUNCER_PORT (default: 6432)
set -eu
. /scripts/_lib.sh

CMD="${1:-status}"
PGBOUNCER_HOST="${PGBOUNCER_HOST:-pgbouncer}"
PGBOUNCER_PORT="${PGBOUNCER_PORT:-6432}"

# Connect to PgBouncer admin database
pgb_cmd() {
    PGPASSWORD="$POSTGRES_PASSWORD" psql -h "$PGBOUNCER_HOST" -p "$PGBOUNCER_PORT" -U "$POSTGRES_USER" -d pgbouncer -c "$1" 2>/dev/null
}

pgb_exec() {
    PGPASSWORD="$POSTGRES_PASSWORD" psql -h "$PGBOUNCER_HOST" -p "$PGBOUNCER_PORT" -U "$POSTGRES_USER" -d pgbouncer -t -A -c "$1" 2>/dev/null
}

case "$CMD" in
status)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Status Overview
══════════════════════════════════════════════════════════════"
echo "Host: $PGBOUNCER_HOST:$PGBOUNCER_PORT"
echo ""

echo ">> Pool Status"
pgb_cmd "SHOW POOLS;"

echo ">> Overall Statistics"
pgb_cmd "SHOW STATS_TOTALS;"
;;

pools)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Pools
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW POOLS;"
echo ""
echo "Columns explained:"
echo "  cl_active  - Client connections currently linked to server connections"
echo "  cl_waiting - Client connections waiting for a server connection"
echo "  sv_active  - Server connections currently linked to client connections"
echo "  sv_idle    - Server connections idle and ready to accept client connections"
echo "  sv_used    - Server connections idle but have been used once"
echo "  sv_tested  - Server connections currently testing"
echo "  sv_login   - Server connections currently logging in"
echo "  maxwait    - Oldest waiting client age in seconds"
;;

clients)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Clients
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW CLIENTS;"
;;

servers)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Server Connections
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW SERVERS;"
;;

stats)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Statistics
══════════════════════════════════════════════════════════════"
echo ">> Per-Database Stats"
pgb_cmd "SHOW STATS;"

echo ">> Average Statistics"
pgb_cmd "SHOW STATS_AVERAGES;"
;;

databases)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Databases
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW DATABASES;"
;;

config)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Configuration
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW CONFIG;"
;;

lists)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Lists (Memory Objects)
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW LISTS;"
;;

mem)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer Memory Usage
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW MEM;"
;;

dns)
echo "
══════════════════════════════════════════════════════════════
              PgBouncer DNS Cache
══════════════════════════════════════════════════════════════"
pgb_cmd "SHOW DNS_HOSTS;"
pgb_cmd "SHOW DNS_ZONES;"
;;

reload)
echo "Reloading PgBouncer configuration..."
pgb_cmd "RELOAD;"
echo "Configuration reloaded."
;;

pause)
DB="${2:-}"
if [ -n "$DB" ]; then
    echo "Pausing database '$DB'..."
    pgb_cmd "PAUSE $DB;"
else
    echo "Pausing all databases..."
    pgb_cmd "PAUSE;"
fi
echo "Paused."
;;

resume)
DB="${2:-}"
if [ -n "$DB" ]; then
    echo "Resuming database '$DB'..."
    pgb_cmd "RESUME $DB;"
else
    echo "Resuming all databases..."
    pgb_cmd "RESUME;"
fi
echo "Resumed."
;;

kill)
DB="${2:-}"
if [ -z "$DB" ]; then
    echo "Usage: $0 kill <database>"
    exit 1
fi
echo "Killing all connections for database '$DB'..."
pgb_cmd "KILL $DB;"
echo "Connections killed."
;;

*)
echo "PgBouncer Monitoring & Management"
echo ""
echo "Usage: $0 [command]"
echo ""
echo "Monitoring Commands:"
echo "  status     - Overview of pools and stats (default)"
echo "  pools      - Show connection pools"
echo "  clients    - Show client connections"
echo "  servers    - Show server (backend) connections"
echo "  stats      - Show detailed statistics"
echo "  databases  - Show database configurations"
echo "  config     - Show current configuration"
echo "  lists      - Show internal memory objects"
echo "  mem        - Show memory usage"
echo "  dns        - Show DNS cache"
echo ""
echo "Management Commands:"
echo "  reload        - Reload configuration"
echo "  pause [db]    - Pause database (or all)"
echo "  resume [db]   - Resume database (or all)"
echo "  kill <db>     - Kill all connections for database"
echo ""
echo "Environment:"
echo "  PGBOUNCER_HOST (current: $PGBOUNCER_HOST)"
echo "  PGBOUNCER_PORT (current: $PGBOUNCER_PORT)"
;;
esac
