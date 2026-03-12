#!/bin/sh
# PostgreSQL Health Check
# Usage: /scripts/health.sh [--json]
set -eu
. /scripts/_lib.sh

JSON_OUTPUT=false
[ "${1:-}" = "--json" ] && JSON_OUTPUT=true

psql_val() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1" 2>/dev/null || echo "0"; }

# Metrics
UPTIME=$(psql_val "SELECT EXTRACT(EPOCH FROM (now() - pg_postmaster_start_time()))::int;")
CONNECTIONS=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state IS NOT NULL;")
MAX_CONN=$(psql_val "SHOW max_connections;")
CONN_PCT=$((CONNECTIONS * 100 / MAX_CONN))
ACTIVE=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query NOT LIKE '%pg_stat%';")
IDLE_TX=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='idle in transaction';")
WAITING=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type IS NOT NULL AND state='active';")
CACHE_HIT=$(psql_val "SELECT COALESCE(ROUND(100.0*sum(blks_hit)/NULLIF(sum(blks_hit+blks_read),0),2),0) FROM pg_stat_database;")
DB_SIZE=$(psql_val "SELECT pg_size_pretty(sum(pg_database_size(datname))) FROM pg_database WHERE datname NOT LIKE 'template%';")
DEAD=$(psql_val "SELECT COALESCE(sum(n_dead_tup),0)::bigint FROM pg_stat_user_tables;")
LONG_Q=$(psql_val "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query_start < now()-interval '5 min';")

# Score
SCORE=100
[ "$CONN_PCT" -gt 90 ] && SCORE=$((SCORE-30))
[ "$CONN_PCT" -gt 70 ] && [ "$CONN_PCT" -le 90 ] && SCORE=$((SCORE-10))
CACHE_INT=${CACHE_HIT%.*}
[ "$CACHE_INT" -lt 80 ] && SCORE=$((SCORE-20))
[ "$CACHE_INT" -ge 80 ] && [ "$CACHE_INT" -lt 90 ] && SCORE=$((SCORE-10))
[ "$IDLE_TX" -gt 10 ] && SCORE=$((SCORE-15))
[ "$IDLE_TX" -gt 5 ] && [ "$IDLE_TX" -le 10 ] && SCORE=$((SCORE-5))
[ "$LONG_Q" -gt 0 ] && SCORE=$((SCORE-10))
[ "$DEAD" -gt 100000 ] && SCORE=$((SCORE-10))

[ "$SCORE" -ge 80 ] && STATUS="healthy" || { [ "$SCORE" -ge 60 ] && STATUS="warning" || STATUS="critical"; }

if [ "$JSON_OUTPUT" = true ]; then
cat <<EOF
{"status":"$STATUS","score":$SCORE,"uptime":$UPTIME,"connections":{"current":$CONNECTIONS,"max":$MAX_CONN,"percent":$CONN_PCT},"queries":{"active":$ACTIVE,"idle_tx":$IDLE_TX,"waiting":$WAITING,"long":$LONG_Q},"cache_hit":$CACHE_HIT,"db_size":"$DB_SIZE","dead_tuples":$DEAD}
EOF
else
echo "
══════════════════════════════════════════════
        PostgreSQL Health Check
══════════════════════════════════════════════
Status: $STATUS (Score: $SCORE/100)

Connections: $CONNECTIONS / $MAX_CONN ($CONN_PCT%)
  Active: $ACTIVE | Idle-TX: $IDLE_TX | Waiting: $WAITING

Performance:
  Cache Hit: $CACHE_HIT% | Long Queries: $LONG_Q
  Dead Tuples: $DEAD

Storage: $DB_SIZE
Uptime: $((UPTIME/86400))d $((UPTIME%86400/3600))h $((UPTIME%3600/60))m
"
fi
