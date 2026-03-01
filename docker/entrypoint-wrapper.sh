#!/bin/sh
# =============================================================================
# Entrypoint wrapper: runs pre-start tasks then delegates to PostgreSQL
# =============================================================================
set -e

# Generate self-signed SSL certificates if needed
/scripts/_ssl_setup.sh 2>/dev/null || true

# Generate pgBackRest config if PITR enabled
if [ "${PITR_ENABLED:-false}" = "true" ]; then
    /scripts/_pitr_config.sh 2>/dev/null || true
fi

# Start backup scheduler in background if enabled
if [ "${BACKUP_ENABLED:-false}" = "true" ]; then
    /scripts/cron-backup.sh start 2>/dev/null || true
fi

# Delegate to the official PostgreSQL entrypoint
exec docker-entrypoint.sh "$@"
