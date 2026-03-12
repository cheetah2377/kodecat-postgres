#!/bin/sh
# =============================================================================
# Replication Setup - Auto-configure replication users and permissions
# =============================================================================
# Creates replicator user for streaming replication.
# Reads REPLICATION_PASSWORD from environment (fallback: changeme_replicator).
# =============================================================================
set -eu

. /scripts/_lib.sh

REPL_PASS="${REPLICATION_PASSWORD:-}"
if [ -z "$REPL_PASS" ]; then
    echo "WARNING: REPLICATION_PASSWORD not set. Using insecure default. Change it immediately!"
    REPL_PASS="changeme_replicator"
fi
SAFE_PASS=$(sql_escape "$REPL_PASS")

# Create replicator role for streaming replication (if not exists)
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<SQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'replicator') THEN
        CREATE ROLE replicator WITH REPLICATION LOGIN PASSWORD '${SAFE_PASS}';
        RAISE NOTICE 'Created replicator user';
    ELSE
        ALTER ROLE replicator WITH PASSWORD '${SAFE_PASS}';
        RAISE NOTICE 'Replicator user already exists, password updated';
    END IF;
END \$\$;

-- Grant necessary permissions for replication monitoring
GRANT pg_read_all_stats TO replicator;

-- Create publication for logical replication (Debezium CDC)
-- This creates an empty publication - tables are added via /scripts/cdc.sh
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_publication WHERE pubname = 'dbz_publication') THEN
        CREATE PUBLICATION dbz_publication;
        RAISE NOTICE 'Created empty publication dbz_publication for CDC';
    ELSE
        RAISE NOTICE 'Publication dbz_publication already exists';
    END IF;
END \$\$;

DO \$\$
BEGIN
    RAISE NOTICE '';
    RAISE NOTICE '=== Replication Setup Complete ===';
    RAISE NOTICE 'Streaming replication: replicator user created';
    RAISE NOTICE 'Logical replication: dbz_publication created (empty)';
END \$\$;
SQL
