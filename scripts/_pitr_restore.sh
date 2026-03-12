#!/bin/sh
# =============================================================================
# PostgreSQL restore_command wrapper for PITR recovery via pgBackRest
# =============================================================================
# Used during PITR recovery: restore_command = '/scripts/_pitr_restore.sh %f %p'
# During recovery, PITR must be enabled - fail clearly if not configured.
# =============================================================================
if [ "${PITR_ENABLED:-false}" != "true" ]; then
    echo "ERROR: PITR is not enabled but restore_command was invoked." >&2
    echo "Set PITR_ENABLED=true to enable WAL recovery." >&2
    exit 1
fi
exec pgbackrest --stanza=main archive-get "$1" "$2"
