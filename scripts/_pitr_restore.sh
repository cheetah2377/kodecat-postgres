#!/bin/sh
# =============================================================================
# PostgreSQL restore_command wrapper for PITR recovery via pgBackRest
# =============================================================================
# Used during PITR recovery: restore_command = '/scripts/_pitr_restore.sh %f %p'
# =============================================================================
exec pgbackrest --stanza=main archive-get "$1" "$2"
