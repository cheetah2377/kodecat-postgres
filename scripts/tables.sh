#!/bin/sh
# PostgreSQL Table Statistics
# Usage: /scripts/tables.sh [sizes|bloat|activity|unused|toast] [database]
set -eu
. /scripts/_lib.sh

CMD="${1:-sizes}"
DB="${2:-$POSTGRES_DB}"

psql_cmd() { psql -U "$POSTGRES_USER" -d "$DB" -c "$1"; }

case "$CMD" in
sizes)
echo "
══════════════════════════════════════════════════════════════
         Table Sizes (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    pg_size_pretty(pg_total_relation_size(relid)) AS total,
    pg_size_pretty(pg_relation_size(relid)) AS table,
    pg_size_pretty(pg_indexes_size(relid)) AS indexes,
    pg_size_pretty(pg_total_relation_size(relid) - pg_relation_size(relid) - pg_indexes_size(relid)) AS toast,
    n_live_tup AS rows
FROM pg_stat_user_tables
ORDER BY pg_total_relation_size(relid) DESC
LIMIT 20;"
;;

bloat)
echo "
══════════════════════════════════════════════════════════════
         Table Bloat Estimate (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    n_live_tup AS live_rows,
    n_dead_tup AS dead_rows,
    CASE WHEN n_live_tup > 0
        THEN ROUND(100.0 * n_dead_tup / (n_live_tup + n_dead_tup), 2)
        ELSE 0
    END AS dead_pct,
    pg_size_pretty(pg_relation_size(relid)) AS size,
    last_vacuum::timestamp(0) AS last_vacuum,
    last_autovacuum::timestamp(0) AS last_autovacuum,
    vacuum_count + autovacuum_count AS vacuum_count
FROM pg_stat_user_tables
WHERE n_dead_tup > 0
ORDER BY n_dead_tup DESC
LIMIT 20;"
;;

activity)
echo "
══════════════════════════════════════════════════════════════
         Table Activity (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    seq_scan AS seq_scans,
    seq_tup_read AS seq_rows,
    idx_scan AS idx_scans,
    idx_tup_fetch AS idx_rows,
    n_tup_ins AS inserts,
    n_tup_upd AS updates,
    n_tup_del AS deletes,
    n_tup_hot_upd AS hot_updates
FROM pg_stat_user_tables
ORDER BY seq_scan + COALESCE(idx_scan, 0) DESC
LIMIT 20;"
;;

unused)
echo "
══════════════════════════════════════════════════════════════
         Unused Tables (No scans) - Database: $DB
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    pg_size_pretty(pg_total_relation_size(relid)) AS size,
    n_live_tup AS rows,
    last_vacuum::date AS last_vacuum,
    last_analyze::date AS last_analyze
FROM pg_stat_user_tables
WHERE seq_scan = 0 AND COALESCE(idx_scan, 0) = 0
ORDER BY pg_total_relation_size(relid) DESC
LIMIT 20;"
;;

toast)
echo "
══════════════════════════════════════════════════════════════
         TOAST Table Sizes (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    c.relname AS table_name,
    pg_size_pretty(pg_relation_size(c.oid)) AS table_size,
    pg_size_pretty(pg_relation_size(t.oid)) AS toast_size,
    ROUND(100.0 * pg_relation_size(t.oid) / NULLIF(pg_total_relation_size(c.oid), 0), 2) AS toast_pct
FROM pg_class c
JOIN pg_class t ON t.oid = c.reltoastrelid
WHERE c.relkind = 'r' AND c.relnamespace = 'public'::regnamespace
ORDER BY pg_relation_size(t.oid) DESC
LIMIT 15;"
;;

*)
echo "Usage: $0 [command] [database]"
echo ""
echo "Commands:"
echo "  sizes     - Table sizes (default)"
echo "  bloat     - Table bloat estimate"
echo "  activity  - Table read/write activity"
echo "  unused    - Tables with no scans"
echo "  toast     - TOAST table sizes"
echo ""
echo "Default database: $POSTGRES_DB"
;;
esac
