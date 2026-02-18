#!/bin/sh
# =============================================================================
# Configure pg_hba.conf for remote replication access
# =============================================================================
# This script runs during PostgreSQL initialization to allow remote replicas
# and CDC connectors (like Debezium) to connect for replication.
# =============================================================================

set -e

PG_HBA="$PGDATA/pg_hba.conf"

echo "Configuring pg_hba.conf for remote replication..."

# Check if replication entry already exists for remote hosts
if ! grep -q "host.*replication.*all.*scram-sha-256" "$PG_HBA" 2>/dev/null; then
    # Add replication access for remote hosts (before the catch-all rule)
    # This allows replicas and CDC connectors to connect
    echo "" >> "$PG_HBA"
    echo "# Remote replication access (streaming replication & CDC)" >> "$PG_HBA"
    echo "host    replication     replicator      all             scram-sha-256" >> "$PG_HBA"
    echo "Added remote replication access to pg_hba.conf"
else
    echo "Remote replication access already configured"
fi
