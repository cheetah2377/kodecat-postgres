#!/bin/sh
# =============================================================================
# PostgreSQL archive_command wrapper for PITR via pgBackRest
# =============================================================================
# Called by PostgreSQL: archive_command = '/scripts/_pitr_archive.sh %p %f'
# No-op when PITR_ENABLED != true (zero overhead, WAL recycled normally)
# =============================================================================
if [ "${PITR_ENABLED:-false}" != "true" ]; then exit 0; fi
exec pgbackrest --stanza=main archive-push "$1"
