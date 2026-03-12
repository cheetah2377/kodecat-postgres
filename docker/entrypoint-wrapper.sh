#!/bin/sh
# =============================================================================
# Entrypoint wrapper: runs pre-start tasks then delegates to PostgreSQL
# =============================================================================
set -eu

# Generate self-signed SSL certificates if needed
if ! /scripts/_ssl_setup.sh; then
    echo "WARNING: SSL setup failed (non-fatal, continuing startup)"
fi

# Generate pgBackRest config if PITR enabled
if [ "${PITR_ENABLED:-false}" = "true" ]; then
    if ! /scripts/_pitr_config.sh; then
        echo "WARNING: pgBackRest config generation failed"
    fi
fi

# Start backup scheduler in background if enabled
if [ "${BACKUP_ENABLED:-false}" = "true" ]; then
    if ! /scripts/cron-backup.sh start; then
        echo "WARNING: Backup scheduler failed to start"
    fi
fi

# Delegate to the official PostgreSQL entrypoint
exec docker-entrypoint.sh "$@"
