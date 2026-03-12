#!/bin/sh
# =============================================================================
# Automated Backup Scheduler
# =============================================================================
# Usage: /scripts/cron-backup.sh [start|stop|status|run-now]
#
# Runs periodic S3 backups and PITR maintenance inside the container.
# Uses a background loop (no cron daemon needed in Alpine).
#
# Environment:
#   BACKUP_ENABLED       - Enable scheduled backups (default: false)
#   BACKUP_SCHEDULE_HOURS - Hours between S3 backups (default: 24)
#   BACKUP_DATABASES     - Space-separated list of databases to backup
#                          (default: all non-template databases)
#   PITR_BACKUP_SCHEDULE_HOURS - Hours between PITR differential backups (default: 24)
#   PITR_FULL_SCHEDULE_DAYS    - Days between PITR full backups (default: 7)
# =============================================================================
set -eu
. /scripts/_lib.sh

CMD="${1:-status}"
PIDFILE="/tmp/cron-backup.pid"
LOGFILE="/tmp/cron-backup.log"

BACKUP_ENABLED="${BACKUP_ENABLED:-false}"
BACKUP_SCHEDULE_HOURS="${BACKUP_SCHEDULE_HOURS:-24}"
BACKUP_DATABASES="${BACKUP_DATABASES:-}"
PITR_BACKUP_SCHEDULE_HOURS="${PITR_BACKUP_SCHEDULE_HOURS:-24}"
PITR_FULL_SCHEDULE_DAYS="${PITR_FULL_SCHEDULE_DAYS:-7}"

psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1" 2>/dev/null; }

get_databases() {
    if [ -n "$BACKUP_DATABASES" ]; then
        echo "$BACKUP_DATABASES"
    else
        psql_exec "SELECT datname FROM pg_database WHERE datistemplate = false AND datallowconn = true ORDER BY datname;"
    fi
}

log_msg() {
    TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
    printf '[%s] %s\n' "$TIMESTAMP" "$1" >> "$LOGFILE"
    printf '[%s] %s\n' "$TIMESTAMP" "$1"
}

run_s3_backups() {
    if [ -z "${S3_ACCESS_KEY:-}" ] || [ -z "${S3_SECRET_KEY:-}" ] || [ -z "${S3_BUCKET:-}" ] || [ -z "${S3_ENDPOINT:-}" ]; then
        log_msg "SKIP: S3 not configured (missing S3_* env vars)"
        return 0
    fi

    DATABASES=$(get_databases)
    for db in $DATABASES; do
        log_msg "S3 backup: $db"
        if /scripts/s3.sh backup "$db" >> "$LOGFILE" 2>&1; then
            log_msg "S3 backup OK: $db"
        else
            log_msg "S3 backup FAILED: $db (exit $?)"
        fi
    done
}

run_pitr_diff() {
    if [ "${PITR_ENABLED:-false}" != "true" ]; then
        return 0
    fi
    log_msg "PITR differential backup"
    if /scripts/pitr.sh backup-diff >> "$LOGFILE" 2>&1; then
        log_msg "PITR diff backup OK"
    else
        log_msg "PITR diff backup FAILED (exit $?)"
    fi
}

run_pitr_full() {
    if [ "${PITR_ENABLED:-false}" != "true" ]; then
        return 0
    fi
    log_msg "PITR full backup"
    if /scripts/pitr.sh backup >> "$LOGFILE" 2>&1; then
        log_msg "PITR full backup OK"
    else
        log_msg "PITR full backup FAILED (exit $?)"
    fi
}

# Background scheduler loop
scheduler_loop() {
    log_msg "Backup scheduler started"
    log_msg "  S3 interval: every ${BACKUP_SCHEDULE_HOURS}h"
    log_msg "  PITR diff interval: every ${PITR_BACKUP_SCHEDULE_HOURS}h"
    log_msg "  PITR full interval: every ${PITR_FULL_SCHEDULE_DAYS}d"

    S3_INTERVAL_SECS=$((BACKUP_SCHEDULE_HOURS * 3600))
    PITR_DIFF_INTERVAL_SECS=$((PITR_BACKUP_SCHEDULE_HOURS * 3600))
    PITR_FULL_INTERVAL_SECS=$((PITR_FULL_SCHEDULE_DAYS * 86400))

    NOW=$(date +%s)
    # Grace period: run first backup 5 min after start (not immediately)
    LAST_S3=$((NOW - S3_INTERVAL_SECS + 300))
    LAST_PITR_DIFF=$((NOW - PITR_DIFF_INTERVAL_SECS + 300))
    LAST_PITR_FULL=$((NOW - PITR_FULL_INTERVAL_SECS + 300))

    while true; do
        NOW=$(date +%s)

        # S3 backups
        if [ $((NOW - LAST_S3)) -ge $S3_INTERVAL_SECS ]; then
            run_s3_backups
            LAST_S3=$(date +%s)
        fi

        # PITR differential
        if [ $((NOW - LAST_PITR_DIFF)) -ge $PITR_DIFF_INTERVAL_SECS ]; then
            run_pitr_diff
            LAST_PITR_DIFF=$(date +%s)
        fi

        # PITR full
        if [ $((NOW - LAST_PITR_FULL)) -ge $PITR_FULL_INTERVAL_SECS ]; then
            run_pitr_full
            LAST_PITR_FULL=$(date +%s)
        fi

        # Sleep 5 minutes between checks
        sleep 300
    done
}

case "$CMD" in
start)
    if [ "$BACKUP_ENABLED" != "true" ]; then
        echo "Backup scheduling is disabled. Set BACKUP_ENABLED=true to enable."
        exit 0
    fi

    if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
        echo "Scheduler already running (PID $(cat "$PIDFILE"))."
        exit 0
    fi

    # Truncate old log
    : > "$LOGFILE"

    # Start in background
    scheduler_loop &
    BGPID=$!
    echo "$BGPID" > "$PIDFILE"
    echo "Backup scheduler started (PID $BGPID)."
    echo "Log: $LOGFILE"
    ;;

stop)
    if [ -f "$PIDFILE" ]; then
        PID=$(cat "$PIDFILE")
        if kill -0 "$PID" 2>/dev/null; then
            kill "$PID"
            rm -f "$PIDFILE"
            echo "Scheduler stopped (PID $PID)."
        else
            rm -f "$PIDFILE"
            echo "Scheduler was not running (stale PID file removed)."
        fi
    else
        echo "Scheduler is not running."
    fi
    ;;

status)
    echo "=== Backup Scheduler Status ==="
    echo ""
    echo "  BACKUP_ENABLED:             ${BACKUP_ENABLED}"
    echo "  S3 backup interval:         ${BACKUP_SCHEDULE_HOURS}h"
    echo "  PITR diff backup interval:  ${PITR_BACKUP_SCHEDULE_HOURS}h"
    echo "  PITR full backup interval:  ${PITR_FULL_SCHEDULE_DAYS}d"
    echo "  Target databases:           ${BACKUP_DATABASES:-all}"
    echo ""

    if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
        echo "  Scheduler: RUNNING (PID $(cat "$PIDFILE"))"
    else
        echo "  Scheduler: STOPPED"
    fi

    if [ -f "$LOGFILE" ]; then
        LINES=$(wc -l < "$LOGFILE")
        echo "  Log file:  $LOGFILE ($LINES lines)"
        echo ""
        echo "  Last 10 log entries:"
        tail -10 "$LOGFILE" | while IFS= read -r line; do
            echo "    $line"
        done
    fi
    echo ""
    ;;

run-now)
    echo "Running backups now..."
    log_msg "Manual backup triggered"
    run_s3_backups
    run_pitr_diff
    echo ""
    echo "Done. Check log: $LOGFILE"
    ;;

log)
    if [ -f "$LOGFILE" ]; then
        cat "$LOGFILE"
    else
        echo "No log file found."
    fi
    ;;

*)
    echo "Automated Backup Scheduler"
    echo ""
    echo "Usage: $0 [command]"
    echo ""
    echo "Commands:"
    echo "  start    - Start background scheduler"
    echo "  stop     - Stop scheduler"
    echo "  status   - Show scheduler status and recent log"
    echo "  run-now  - Run all backups immediately"
    echo "  log      - Show full backup log"
    echo ""
    echo "Environment:"
    echo "  BACKUP_ENABLED              Enable scheduling (default: false)"
    echo "  BACKUP_SCHEDULE_HOURS       Hours between S3 backups (default: 24)"
    echo "  BACKUP_DATABASES            Databases to backup (default: all)"
    echo "  PITR_BACKUP_SCHEDULE_HOURS  Hours between PITR diff backups (default: 24)"
    echo "  PITR_FULL_SCHEDULE_DAYS     Days between PITR full backups (default: 7)"
    echo ""
    echo "Quick Start:"
    echo "  1. Set BACKUP_ENABLED=true in environment"
    echo "  2. docker exec postgres /scripts/cron-backup.sh start"
    echo "  3. docker exec postgres /scripts/cron-backup.sh status"
    ;;
esac
