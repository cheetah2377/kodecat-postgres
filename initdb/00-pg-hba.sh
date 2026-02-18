#!/bin/sh
# =============================================================================
# Configure pg_hba.conf for remote replication access
# =============================================================================
# This script runs during PostgreSQL initialization to allow remote replicas
# and CDC connectors (like Debezium) to connect for replication.
# =============================================================================

set -eu

PG_HBA="$PGDATA/pg_hba.conf"

echo "Configuring pg_hba.conf for remote replication..."

# Check if replication entry already exists for remote hosts
if ! grep -q "host.*replication.*replicator.*scram-sha-256" "$PG_HBA" 2>/dev/null; then
    # Add replication access restricted to Docker/private networks
    echo "" >> "$PG_HBA"
    echo "# Remote replication access (streaming replication & CDC)" >> "$PG_HBA"
    echo "# Restricted to RFC1918 private networks (Docker, VPN, internal)" >> "$PG_HBA"
    echo "host    replication     replicator      10.0.0.0/8              scram-sha-256" >> "$PG_HBA"
    echo "host    replication     replicator      172.16.0.0/12           scram-sha-256" >> "$PG_HBA"
    echo "host    replication     replicator      192.168.0.0/16          scram-sha-256" >> "$PG_HBA"
    echo "Added remote replication access to pg_hba.conf (private networks only)"
else
    echo "Remote replication access already configured"
fi
