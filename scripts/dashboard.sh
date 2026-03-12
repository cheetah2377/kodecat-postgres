#!/bin/sh
# PostgreSQL Dashboard - Quick Overview
# Usage: /scripts/dashboard.sh [--watch]
set -eu
. /scripts/_lib.sh

WATCH=false
[ "${1:-}" = "--watch" ] || [ "${1:-}" = "-w" ] && WATCH=true

psql_val() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1" 2>/dev/null || echo "0"; }

show_dashboard() {
    clear 2>/dev/null || true

    # Header
    echo "══════════════════════════════════════════════════════════════════════"
    echo "                    PostgreSQL Dashboard"
    echo "══════════════════════════════════════════════════════════════════════"
    echo "  Time: $(date '+%Y-%m-%d %H:%M:%S')    Host: $(hostname)"
    echo "══════════════════════════════════════════════════════════════════════"

    # Server info
    UPTIME=$(psql_val "SELECT EXTRACT(EPOCH FROM (now()-pg_postmaster_start_time()))::int;")
    VERSION=$(psql_val "SELECT version();" | cut -d' ' -f1-2)
    echo ""
    echo "Server: $VERSION | Uptime: $((UPTIME/86400))d $((UPTIME%86400/3600))h $((UPTIME%3600/60))m"

    # Connections
    CONN=$(psql_val "SELECT count(*) FROM pg_stat_activity;")
    MAX_CONN=$(psql_val "SHOW max_connections;")
    ACTIVE=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND pid!=pg_backend_pid();")
    IDLE=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='idle';")
    IDLE_TX=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='idle in transaction';")
    WAITING=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type IS NOT NULL AND state='active';")

    echo ""
    echo "┌─ CONNECTIONS ────────────────────────────────────────────────────┐"
    printf "│  Total: %-4s / %-4s (%2d%%)    Active: %-3s  Idle: %-3s           │\n" \
        "$CONN" "$MAX_CONN" "$((CONN*100/MAX_CONN))" "$ACTIVE" "$IDLE"
    printf "│  Idle-in-TX: %-3s            Waiting: %-3s                       │\n" \
        "$IDLE_TX" "$WAITING"
    echo "└───────────────────────────────────────────────────────────────────┘"

    # Performance
    CACHE_HIT=$(psql_val "SELECT COALESCE(ROUND(100.0*sum(blks_hit)/NULLIF(sum(blks_hit+blks_read),0),1),0) FROM pg_stat_database;")
    TXN_COMMIT=$(psql_val "SELECT sum(xact_commit) FROM pg_stat_database;")
    TXN_ROLLBACK=$(psql_val "SELECT sum(xact_rollback) FROM pg_stat_database;")
    DEADLOCKS=$(psql_val "SELECT sum(deadlocks) FROM pg_stat_database;")
    CONFLICTS=$(psql_val "SELECT sum(conflicts) FROM pg_stat_database;")

    echo ""
    echo "┌─ PERFORMANCE ───────────────────────────────────────────────────┐"
    printf "│  Cache Hit: %5s%%     Commits: %-12s  Rollbacks: %-8s │\n" \
        "$CACHE_HIT" "$TXN_COMMIT" "$TXN_ROLLBACK"
    printf "│  Deadlocks: %-6s     Conflicts: %-10s                   │\n" \
        "$DEADLOCKS" "$CONFLICTS"
    echo "└───────────────────────────────────────────────────────────────────┘"

    # Storage
    TOTAL_SIZE=$(psql_val "SELECT pg_size_pretty(sum(pg_database_size(datname))) FROM pg_database WHERE datname NOT LIKE 'template%';")
    DEAD_TUPLES=$(psql_val "SELECT COALESCE(sum(n_dead_tup),0) FROM pg_stat_user_tables;")

    echo ""
    echo "┌─ STORAGE ────────────────────────────────────────────────────────┐"
    printf "│  Total Size: %-12s   Dead Tuples: %-15s        │\n" \
        "$TOTAL_SIZE" "$DEAD_TUPLES"
    echo "└───────────────────────────────────────────────────────────────────┘"

    # Replication
    IS_RECOVERY=$(psql_val "SELECT pg_is_in_recovery();")
    SLOTS=$(psql_val "SELECT count(*) FROM pg_replication_slots;")
    REPLICAS=$(psql_val "SELECT count(*) FROM pg_stat_replication;")

    echo ""
    echo "┌─ REPLICATION ────────────────────────────────────────────────────┐"
    if [ "$IS_RECOVERY" = "t" ]; then
        LAG=$(psql_val "SELECT EXTRACT(EPOCH FROM now()-pg_last_xact_replay_timestamp())::int;")
        printf "│  Role: STANDBY    Lag: %-6ss                                 │\n" "$LAG"
    else
        printf "│  Role: PRIMARY    Slots: %-3s   Connected Replicas: %-3s        │\n" \
            "$SLOTS" "$REPLICAS"
    fi
    echo "└───────────────────────────────────────────────────────────────────┘"

    # Slow queries
    SLOW=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query_start < now()-interval '30 seconds' AND pid!=pg_backend_pid();")
    LONG=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query_start < now()-interval '5 minutes' AND pid!=pg_backend_pid();")

    echo ""
    echo "┌─ QUERIES ─────────────────────────────────────────────────────────┐"
    printf "│  Slow (>30s): %-4s    Long Running (>5min): %-4s                │\n" \
        "$SLOW" "$LONG"
    echo "└───────────────────────────────────────────────────────────────────┘"

    # Top databases
    echo ""
    echo "┌─ TOP DATABASES ──────────────────────────────────────────────────┐"
    psql -U "$POSTGRES_USER" -d postgres -t -A -F'|' -c "
        SELECT datname, pg_size_pretty(pg_database_size(datname)), numbackends
        FROM pg_stat_database
        WHERE datname NOT LIKE 'template%'
        ORDER BY pg_database_size(datname) DESC
        LIMIT 5;" 2>/dev/null | while IFS='|' read -r db size conns; do
        printf "│  %-20s  Size: %-10s  Connections: %-4s     │\n" "$db" "$size" "$conns"
    done
    echo "└───────────────────────────────────────────────────────────────────┘"

    echo ""
    echo "Press Ctrl+C to exit"
}

if [ "$WATCH" = true ]; then
    while true; do
        show_dashboard
        sleep 5
    done
else
    show_dashboard
fi
