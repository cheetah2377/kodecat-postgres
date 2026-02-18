#!/bin/sh
# =============================================================================
# PITR (Point-in-Time Recovery) Management via pgBackRest
# =============================================================================
# Usage: /scripts/pitr.sh [command]
#
# Commands:
#   status       Show PITR status, last backup, WAL archiving state
#   init         Create pgBackRest stanza (required once before first backup)
#   check        Verify pgBackRest config, S3 connectivity, archive integrity
#   backup       Full backup to S3
#   backup-diff  Differential backup (changes since last full)
#   backup-incr  Incremental backup (changes since last any backup)
#   list         List all backups with sizes and timestamps
#   info         Detailed info about backups (pgbackrest info)
#   verify       Verify backup integrity on S3
#   restore      Guided PITR restore (with timestamp target)
#   wal-status   Show WAL archiving status and lag
#   help         Show this help
# =============================================================================
set -eu
. /scripts/_lib.sh

CMD="${1:-help}"
shift 2>/dev/null || true

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
PGBR_CONF="/tmp/pgbackrest.conf"
STANZA="main"
PG_DATA="${PGDATA:-/var/lib/postgresql/data/pgdata}"

# ---------------------------------------------------------------------------
# Generate pgBackRest config from environment variables
# ---------------------------------------------------------------------------
generate_config() {
    CIPHER_TYPE="${PITR_CIPHER_TYPE:-aes-256-cbc}"
    CIPHER_PASS="${PITR_CIPHER_PASS:-}"

    cat > "$PGBR_CONF" <<EOF
[${STANZA}]
pg1-path=${PG_DATA}

[global]
repo1-type=s3
repo1-s3-bucket=${S3_BUCKET}
repo1-s3-endpoint=${S3_ENDPOINT}
repo1-s3-region=${S3_REGION}
repo1-s3-key=${S3_ACCESS_KEY}
repo1-s3-key-secret=${S3_SECRET_KEY}
repo1-s3-uri-style=path
repo1-path=/pitr
repo1-retention-full=${PITR_RETENTION_FULL:-2}
repo1-retention-diff=${PITR_RETENTION_DIFF:-14}
repo1-cipher-type=${CIPHER_TYPE}
process-max=${PITR_PROCESS_MAX:-2}
compress-type=zst
compress-level=3
log-level-console=info
log-level-file=info
EOF

    # Add cipher passphrase if encryption is enabled
    if [ "$CIPHER_TYPE" != "none" ]; then
        if [ -z "$CIPHER_PASS" ]; then
            echo "ERROR: PITR_CIPHER_PASS is required when encryption is enabled (PITR_CIPHER_TYPE=$CIPHER_TYPE)."
            echo "Set PITR_CIPHER_PASS in your environment, or set PITR_CIPHER_TYPE=none to disable encryption."
            exit 1
        fi
        echo "repo1-cipher-pass=${CIPHER_PASS}" >> "$PGBR_CONF"
    fi

    # Secure the config file (contains credentials)
    chmod 600 "$PGBR_CONF"
}

# ---------------------------------------------------------------------------
# Validation helpers
# ---------------------------------------------------------------------------
check_pitr_enabled() {
    if [ "${PITR_ENABLED}" != "true" ]; then
        echo "ERROR: PITR is not enabled."
        echo "Set PITR_ENABLED=true in your environment to enable PITR."
        exit 1
    fi
}

check_s3_config() {
    if [ -z "$S3_ACCESS_KEY" ] || [ -z "$S3_SECRET_KEY" ] || [ -z "$S3_BUCKET" ] || [ -z "$S3_ENDPOINT" ]; then
        echo "ERROR: S3 environment variables not configured."
        echo "Required: S3_ACCESS_KEY, S3_SECRET_KEY, S3_BUCKET, S3_ENDPOINT"
        exit 1
    fi
}

pgbr() {
    generate_config
    pgbackrest --config="$PGBR_CONF" --stanza="$STANZA" "$@"
}

psql_val() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1" 2>/dev/null || echo ""; }

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------
case "$CMD" in

status)
    echo ""
    echo "══════════════════════════════════════════════"
    echo "        PITR Status (pgBackRest)"
    echo "══════════════════════════════════════════════"
    echo ""

    # PITR enabled?
    if [ "${PITR_ENABLED}" = "true" ]; then
        echo "  PITR Enabled:     YES"
    else
        echo "  PITR Enabled:     NO (set PITR_ENABLED=true to enable)"
        echo ""
        echo "  When disabled, archive_command is a no-op."
        echo "  WAL files are generated but not shipped to S3."
        echo ""
        exit 0
    fi

    # S3 config
    echo "  S3 Bucket:        ${S3_BUCKET:-not set}"
    echo "  S3 Endpoint:      ${S3_ENDPOINT:-not set}"
    echo "  S3 Region:        ${S3_REGION:-not set}"
    echo "  Retention (full): ${PITR_RETENTION_FULL:-2}"
    echo "  Retention (diff):  ${PITR_RETENTION_DIFF:-14}"
    echo "  Parallelism:      ${PITR_PROCESS_MAX:-2}"
    echo "  Encryption:       ${PITR_CIPHER_TYPE:-aes-256-cbc}"
    echo ""

    # Archive mode from PostgreSQL
    ARCHIVE_MODE=$(psql_val "SHOW archive_mode;")
    ARCHIVE_CMD=$(psql_val "SHOW archive_command;")
    echo "  archive_mode:     ${ARCHIVE_MODE:-unknown}"
    echo "  archive_command:  ${ARCHIVE_CMD:-unknown}"
    echo ""

    # pgBackRest info (may fail if stanza not created yet)
    echo "--- Last Backup ---"
    check_s3_config
    if pgbr info 2>/dev/null; then
        true
    else
        echo "  No stanza found. Run: pitr.sh init"
    fi
    echo ""
    ;;

init)
    echo "=== Creating pgBackRest stanza ==="
    check_pitr_enabled
    check_s3_config
    pgbr stanza-create
    echo ""
    echo "Stanza created successfully."
    echo "Next step: /scripts/pitr.sh backup"
    ;;

check)
    echo "=== Verifying pgBackRest configuration ==="
    check_pitr_enabled
    check_s3_config
    pgbr check
    echo ""
    echo "All checks passed."
    ;;

backup)
    echo "=== Full Backup ==="
    check_pitr_enabled
    check_s3_config
    pgbr backup --type=full "$@"
    echo ""
    echo "Full backup completed."
    ;;

backup-diff)
    echo "=== Differential Backup ==="
    check_pitr_enabled
    check_s3_config
    pgbr backup --type=diff "$@"
    echo ""
    echo "Differential backup completed."
    ;;

backup-incr)
    echo "=== Incremental Backup ==="
    check_pitr_enabled
    check_s3_config
    pgbr backup --type=incr "$@"
    echo ""
    echo "Incremental backup completed."
    ;;

list)
    check_pitr_enabled
    check_s3_config
    pgbr info
    ;;

info)
    check_pitr_enabled
    check_s3_config
    pgbr info "$@"
    ;;

verify)
    echo "=== Verifying Backup Integrity ==="
    check_pitr_enabled
    check_s3_config
    pgbr verify "$@"
    echo ""
    echo "Verification completed."
    ;;

restore)
    echo "══════════════════════════════════════════════"
    echo "        PITR Restore (pgBackRest)"
    echo "══════════════════════════════════════════════"
    echo ""
    echo "WARNING: This will STOP PostgreSQL and REPLACE the data directory!"
    echo ""
    check_pitr_enabled
    check_s3_config

    # Parse arguments
    TARGET_TIME=""
    CONFIRM=""
    while [ $# -gt 0 ]; do
        case "$1" in
            -t|--target) TARGET_TIME="$2"; shift 2 ;;
            -y|--yes)    CONFIRM="yes"; shift ;;
            *)           echo "Unknown option: $1"; exit 1 ;;
        esac
    done

    # Show available backups
    echo "Available backups:"
    echo ""
    pgbr info
    echo ""

    if [ -z "$TARGET_TIME" ]; then
        echo "Usage: pitr.sh restore -t 'YYYY-MM-DD HH:MM:SS' [-y]"
        echo ""
        echo "Examples:"
        echo "  pitr.sh restore -t '2026-02-12 14:30:00'"
        echo "  pitr.sh restore -t '2026-02-12 14:30:00' -y  # skip confirmation"
        echo ""
        echo "To restore to the latest available point:"
        echo "  pitr.sh restore -t latest"
        exit 1
    fi

    # Validate timestamp format before stopping PostgreSQL
    if [ "$TARGET_TIME" != "latest" ]; then
        case "$TARGET_TIME" in
            [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\ [0-9][0-9]:[0-9][0-9]:[0-9][0-9])
                ;;
            *)
                echo "ERROR: Invalid timestamp format '$TARGET_TIME'."
                echo "Expected: 'YYYY-MM-DD HH:MM:SS' or 'latest'"
                exit 1
                ;;
        esac
    fi

    if [ "$CONFIRM" != "yes" ]; then
        printf "Restore to '%s'? This will DESTROY current data! (yes/no): " "$TARGET_TIME"
        read -r ANSWER
        if [ "$ANSWER" != "yes" ]; then
            echo "Aborted."
            exit 1
        fi
    fi

    echo ""
    echo "Stopping PostgreSQL..."
    pg_ctl stop -D "$PG_DATA" -m fast || true

    RECOVERY_LOG="${PG_DATA}/log/pitr_recovery.log"
    mkdir -p "${PG_DATA}/log"

    echo "Restoring from backup..."
    if [ "$TARGET_TIME" = "latest" ]; then
        pgbr restore --delta --link-all "$@"
    else
        pgbr restore --delta --link-all --type=time --target="$TARGET_TIME" "$@"
    fi

    # Set up restore_command for WAL replay
    cat > "${PG_DATA}/recovery.signal" <<EOF
# PITR recovery signal - created by pitr.sh restore
EOF

    # Configure restore_command via postgresql.auto.conf
    # pgBackRest sets this automatically, but ensure it's there
    if ! grep -q "restore_command" "${PG_DATA}/postgresql.auto.conf" 2>/dev/null; then
        echo "restore_command = '/scripts/_pitr_restore.sh %f %p'" >> "${PG_DATA}/postgresql.auto.conf"
    fi

    echo ""
    echo "Restore completed. Starting PostgreSQL..."
    pg_ctl start -D "$PG_DATA" -l "$RECOVERY_LOG"

    # Wait for PostgreSQL to accept connections (up to 120s)
    echo "Waiting for PostgreSQL to finish recovery..."
    WAITED=0
    while [ $WAITED -lt 120 ]; do
        if pg_isready -U "$POSTGRES_USER" -q 2>/dev/null; then
            echo "PostgreSQL is ready."
            break
        fi
        sleep 2
        WAITED=$((WAITED + 2))
    done

    if [ $WAITED -ge 120 ]; then
        echo "WARNING: PostgreSQL did not become ready within 120s."
        echo "Check recovery log: $RECOVERY_LOG"
    fi

    echo ""
    echo "Recovery log: $RECOVERY_LOG"
    echo "Monitor with: /scripts/pitr.sh wal-status"
    ;;

wal-status)
    echo ""
    echo "══════════════════════════════════════════════"
    echo "        WAL Archiving Status"
    echo "══════════════════════════════════════════════"
    echo ""

    if [ "${PITR_ENABLED}" != "true" ]; then
        echo "  PITR Enabled: NO (archive_command is a no-op)"
        echo ""
    fi

    # Archive stats from pg_stat_archiver
    ARCHIVED=$(psql_val "SELECT archived_count FROM pg_stat_archiver;")
    FAILED=$(psql_val "SELECT failed_count FROM pg_stat_archiver;")
    LAST_ARCHIVED=$(psql_val "SELECT last_archived_wal FROM pg_stat_archiver;")
    LAST_TIME=$(psql_val "SELECT last_archived_time::text FROM pg_stat_archiver;")
    LAST_FAIL=$(psql_val "SELECT last_failed_wal FROM pg_stat_archiver;")
    LAST_FAIL_TIME=$(psql_val "SELECT last_failed_time::text FROM pg_stat_archiver;")

    echo "  Archived WALs:     ${ARCHIVED:-0}"
    echo "  Failed archives:   ${FAILED:-0}"
    echo "  Last archived:     ${LAST_ARCHIVED:-none}"
    echo "  Last archive time: ${LAST_TIME:-never}"

    if [ -n "$LAST_FAIL" ] && [ "$LAST_FAIL" != "" ]; then
        echo ""
        echo "  Last failure:      ${LAST_FAIL}"
        echo "  Failure time:      ${LAST_FAIL_TIME}"
    fi

    echo ""

    # Current WAL position
    CURRENT_WAL=$(psql_val "SELECT pg_walfile_name(pg_current_wal_lsn());")
    echo "  Current WAL:       ${CURRENT_WAL:-unknown}"

    # Archive lag (files waiting to be archived)
    ARCHIVE_MODE=$(psql_val "SHOW archive_mode;")
    echo "  archive_mode:      ${ARCHIVE_MODE:-unknown}"

    # Count pending WAL files in pg_wal/archive_status
    if [ -d "${PG_DATA}/pg_wal/archive_status" ]; then
        READY_COUNT=$(find "${PG_DATA}/pg_wal/archive_status" -name "*.ready" 2>/dev/null | wc -l)
        echo "  Pending WALs:      ${READY_COUNT}"
    fi

    echo ""
    ;;

help|*)
    cat <<EOF

PITR (Point-in-Time Recovery) via pgBackRest

Usage: /scripts/pitr.sh [command]

Setup:
  status       Show PITR status, last backup, WAL archiving state
  init         Create pgBackRest stanza (required once before first backup)
  check        Verify pgBackRest config, S3 connectivity, archive integrity

Backups:
  backup       Full backup to S3
  backup-diff  Differential backup (changes since last full)
  backup-incr  Incremental backup (changes since last any backup)
  list         List all backups with sizes and timestamps
  info         Detailed info about backups
  verify       Verify backup integrity on S3

Recovery:
  restore      Guided PITR restore (with timestamp target)
                 -t 'YYYY-MM-DD HH:MM:SS'  Target recovery time
                 -t latest                   Restore to latest point
                 -y                          Skip confirmation

Monitoring:
  wal-status   Show WAL archiving status and lag

Environment:
  PITR_CIPHER_TYPE   Encryption type (default: aes-256-cbc, or 'none')
  PITR_CIPHER_PASS   Encryption passphrase (required unless cipher=none)

Quick Start:
  1. Set PITR_ENABLED=true and PITR_CIPHER_PASS=<passphrase> in environment
  2. /scripts/pitr.sh init         # Create stanza (once)
  3. /scripts/pitr.sh backup       # First full backup
  4. /scripts/pitr.sh check        # Verify everything works
  5. /scripts/pitr.sh wal-status   # Confirm WAL archiving

EOF
    ;;

esac
