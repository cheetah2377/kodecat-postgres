#!/bin/sh
# PostgreSQL Maintenance Operations
# Usage: /scripts/maintenance.sh [vacuum|analyze|reindex|checkpoint|status] [database] [table]
set -eu
. /scripts/_lib.sh

CMD="${1:-status}"
DB="${2:-$POSTGRES_DB}"
TABLE="${3:-}"

psql_cmd() { psql -U "$POSTGRES_USER" -d "$DB" -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d "$DB" -t -A -c "$1"; }

case "$CMD" in
status)
echo "
══════════════════════════════════════════════════════════════
         Maintenance Status (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    n_live_tup AS live_rows,
    n_dead_tup AS dead_rows,
    last_vacuum::timestamp(0) AS last_vacuum,
    last_autovacuum::timestamp(0) AS last_autovacuum,
    last_analyze::timestamp(0) AS last_analyze,
    vacuum_count + autovacuum_count AS vacuums,
    analyze_count + autoanalyze_count AS analyzes
FROM pg_stat_user_tables
ORDER BY n_dead_tup DESC
LIMIT 20;"

echo ""
echo ">> Autovacuum Settings"
psql_cmd "SELECT name, setting, unit FROM pg_settings WHERE name LIKE 'autovacuum%' ORDER BY name;"
;;

vacuum)
validate_name "$DB"
if [ -n "$TABLE" ]; then
    validate_name "$TABLE"
    SAFE_TBL=$(sql_ident "$TABLE")
    echo "Running VACUUM on $DB.$TABLE..."
    psql_cmd "VACUUM VERBOSE \"$SAFE_TBL\";"
else
    echo "Running VACUUM on database $DB..."
    psql_cmd "VACUUM VERBOSE;"
fi
echo "VACUUM completed."
;;

vacuum-full)
validate_name "$DB"
if [ -n "$TABLE" ]; then
    validate_name "$TABLE"
    SAFE_TBL=$(sql_ident "$TABLE")
    echo "Running VACUUM FULL on $DB.$TABLE (this may take a while and locks the table)..."
    psql_cmd "VACUUM FULL VERBOSE \"$SAFE_TBL\";"
else
    echo "Running VACUUM FULL on database $DB (this may take a while)..."
    psql_cmd "VACUUM FULL VERBOSE;"
fi
echo "VACUUM FULL completed."
;;

analyze)
validate_name "$DB"
if [ -n "$TABLE" ]; then
    validate_name "$TABLE"
    SAFE_TBL=$(sql_ident "$TABLE")
    echo "Running ANALYZE on $DB.$TABLE..."
    psql_cmd "ANALYZE VERBOSE \"$SAFE_TBL\";"
else
    echo "Running ANALYZE on database $DB..."
    psql_cmd "ANALYZE VERBOSE;"
fi
echo "ANALYZE completed."
;;

vacuum-analyze)
validate_name "$DB"
if [ -n "$TABLE" ]; then
    validate_name "$TABLE"
    SAFE_TBL=$(sql_ident "$TABLE")
    echo "Running VACUUM ANALYZE on $DB.$TABLE..."
    psql_cmd "VACUUM ANALYZE VERBOSE \"$SAFE_TBL\";"
else
    echo "Running VACUUM ANALYZE on database $DB..."
    psql_cmd "VACUUM ANALYZE VERBOSE;"
fi
echo "VACUUM ANALYZE completed."
;;

reindex)
validate_name "$DB"
if [ -n "$TABLE" ]; then
    validate_name "$TABLE"
    SAFE_TBL=$(sql_ident "$TABLE")
    echo "Reindexing table $DB.$TABLE..."
    psql_cmd "REINDEX TABLE \"$SAFE_TBL\";"
else
    SAFE_DB=$(sql_ident "$DB")
    echo "Reindexing database $DB..."
    psql_cmd "REINDEX DATABASE \"$SAFE_DB\";"
fi
echo "REINDEX completed."
;;

reindex-concurrent)
if [ -z "$TABLE" ]; then
    echo "Usage: $0 reindex-concurrent <database> <table>"
    exit 1
fi
validate_name "$DB"
validate_name "$TABLE"
SAFE_TBL=$(sql_ident "$TABLE")
echo "Reindexing table $DB.$TABLE concurrently..."
psql_cmd "REINDEX TABLE CONCURRENTLY \"$SAFE_TBL\";"
echo "REINDEX CONCURRENTLY completed."
;;

checkpoint)
echo "Forcing checkpoint..."
psql -U "$POSTGRES_USER" -d postgres -c "CHECKPOINT;"
echo "Checkpoint completed."
;;

analyze-all)
echo "
══════════════════════════════════════════════════════════════
         Running ANALYZE on ALL Databases
══════════════════════════════════════════════════════════════"
DATABASES=$(psql -U "$POSTGRES_USER" -d postgres -t -A -c "SELECT datname FROM pg_database WHERE datname NOT LIKE 'template%' AND datallowconn = true;")
for db in $DATABASES; do
    echo ""
    echo ">> Analyzing database: $db"
    psql -U "$POSTGRES_USER" -d "$db" -c "ANALYZE VERBOSE;" 2>&1 | tail -5
done
echo ""
echo "ANALYZE completed on all databases."
;;

vacuum-analyze-all)
echo "
══════════════════════════════════════════════════════════════
      Running VACUUM ANALYZE on ALL Databases
══════════════════════════════════════════════════════════════"
DATABASES=$(psql -U "$POSTGRES_USER" -d postgres -t -A -c "SELECT datname FROM pg_database WHERE datname NOT LIKE 'template%' AND datallowconn = true;")
for db in $DATABASES; do
    echo ""
    echo ">> Vacuum analyzing database: $db"
    psql -U "$POSTGRES_USER" -d "$db" -c "VACUUM ANALYZE VERBOSE;" 2>&1 | tail -5
done
echo ""
echo "VACUUM ANALYZE completed on all databases."
;;

autovacuum-status)
echo "
══════════════════════════════════════════════════════════════
         Autovacuum Workers Status
══════════════════════════════════════════════════════════════"
psql -U "$POSTGRES_USER" -d postgres -c "SELECT
    pid,
    datname AS database,
    query,
    EXTRACT(EPOCH FROM (now() - query_start))::int AS running_secs
FROM pg_stat_activity
WHERE query LIKE 'autovacuum:%';"

echo ""
echo ">> Tables Needing Vacuum"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    n_dead_tup AS dead_tuples,
    n_live_tup AS live_tuples,
    ROUND(100.0 * n_dead_tup / NULLIF(n_live_tup + n_dead_tup, 0), 2) AS dead_pct
FROM pg_stat_user_tables
WHERE n_dead_tup > 1000
ORDER BY n_dead_tup DESC
LIMIT 10;"
;;

*)
echo "Usage: $0 [command] [database] [table]"
echo ""
echo "Commands:"
echo "  status               - Show maintenance status (default)"
echo "  vacuum [db] [tbl]    - Run VACUUM"
echo "  vacuum-full          - Run VACUUM FULL (reclaims space, locks table)"
echo "  analyze [db] [tbl]   - Update statistics"
echo "  vacuum-analyze       - Run VACUUM and ANALYZE together"
echo "  analyze-all          - Run ANALYZE on ALL databases"
echo "  vacuum-analyze-all   - Run VACUUM ANALYZE on ALL databases"
echo "  reindex [db] [tbl]   - Rebuild indexes"
echo "  reindex-concurrent   - Rebuild index without locking"
echo "  checkpoint           - Force a checkpoint"
echo "  autovacuum-status    - Show autovacuum workers and pending tables"
echo ""
echo "Post-migration:"
echo "  $0 analyze-all       - Update statistics after data migration"
;;
esac
