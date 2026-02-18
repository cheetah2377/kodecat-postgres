#!/bin/sh
# PostgreSQL Index Statistics
# Usage: /scripts/indexes.sh [usage|unused|bloat|duplicates|missing] [database]
set -eu
. /scripts/_lib.sh

CMD="${1:-usage}"
DB="${2:-$POSTGRES_DB}"

psql_cmd() { psql -U "$POSTGRES_USER" -d "$DB" -c "$1"; }

case "$CMD" in
usage)
echo "
══════════════════════════════════════════════════════════════
         Index Usage (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    indexrelname AS index_name,
    pg_size_pretty(pg_relation_size(indexrelid)) AS size,
    idx_scan AS scans,
    idx_tup_read AS tuples_read,
    idx_tup_fetch AS tuples_fetched,
    ROUND(100.0 * idx_tup_fetch / NULLIF(idx_tup_read, 0), 2) AS fetch_pct
FROM pg_stat_user_indexes
ORDER BY idx_scan DESC
LIMIT 25;"
;;

unused)
echo "
══════════════════════════════════════════════════════════════
         Unused Indexes (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    indexrelname AS index_name,
    pg_size_pretty(pg_relation_size(indexrelid)) AS size,
    idx_scan AS scans
FROM pg_stat_user_indexes
WHERE idx_scan = 0
    AND indexrelname NOT LIKE '%_pkey'
    AND indexrelname NOT LIKE '%_unique%'
ORDER BY pg_relation_size(indexrelid) DESC
LIMIT 20;"

echo ""
echo "Note: Be careful before dropping - some indexes may be used by foreign keys."
;;

bloat)
echo "
══════════════════════════════════════════════════════════════
         Index Bloat Estimate (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    indexrelname AS index_name,
    pg_size_pretty(pg_relation_size(indexrelid)) AS current_size,
    CASE WHEN idx_scan > 0
        THEN pg_size_pretty((pg_relation_size(indexrelid) / idx_scan)::bigint)
        ELSE 'N/A'
    END AS bytes_per_scan
FROM pg_stat_user_indexes
WHERE pg_relation_size(indexrelid) > 1024*1024
ORDER BY pg_relation_size(indexrelid) DESC
LIMIT 20;"

echo ""
echo "Tip: REINDEX rebuilds indexes to reclaim space"
;;

duplicates)
echo "
══════════════════════════════════════════════════════════════
         Potentially Duplicate Indexes (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pg_size_pretty(sum(pg_relation_size(idx))::bigint) AS size,
    (array_agg(idx))[1] AS idx1,
    (array_agg(idx))[2] AS idx2,
    (array_agg(idx))[3] AS idx3
FROM (
    SELECT
        indexrelid::regclass AS idx,
        (indrelid::text || E'\n' || indclass::text || E'\n' || indkey::text || E'\n' ||
         coalesce(indexprs::text,'') || E'\n' || coalesce(indpred::text,'')) AS key
    FROM pg_index
) sub
GROUP BY key
HAVING count(*) > 1
ORDER BY sum(pg_relation_size(idx)) DESC
LIMIT 10;"
;;

missing)
echo "
══════════════════════════════════════════════════════════════
    Tables with High Seq Scans (May Need Indexes) - $DB
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    schemaname || '.' || relname AS table_name,
    seq_scan AS seq_scans,
    seq_tup_read AS seq_rows,
    COALESCE(idx_scan, 0) AS idx_scans,
    CASE WHEN seq_scan > 0
        THEN ROUND(seq_tup_read::numeric / seq_scan, 0)
        ELSE 0
    END AS avg_rows_per_seq_scan,
    n_live_tup AS rows
FROM pg_stat_user_tables
WHERE seq_scan > 100
    AND seq_tup_read > 10000
    AND n_live_tup > 1000
ORDER BY seq_tup_read DESC
LIMIT 15;"
;;

*)
echo "Usage: $0 [command] [database]"
echo ""
echo "Commands:"
echo "  usage      - Index usage statistics (default)"
echo "  unused     - Indexes with zero scans"
echo "  bloat      - Index bloat estimate"
echo "  duplicates - Find potentially duplicate indexes"
echo "  missing    - Tables that may need indexes"
;;
esac
