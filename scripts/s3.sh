#!/bin/sh
# S3 Backup/Restore Utility
# Bypasses Dokploy UI to avoid concurrent restore bug (#3388)
# Usage: /scripts/s3.sh [status|list|restore|restore-latest|backup|help]
set -eu
. /scripts/_lib.sh

CMD="${1:-help}"

# ---------------------------------------------------------------------------
# S3 configuration (from environment variables)
# Use rclone environment variables to avoid credentials in process list
# ---------------------------------------------------------------------------
S3_ACCESS_KEY="${S3_ACCESS_KEY:-}"
S3_SECRET_KEY="${S3_SECRET_KEY:-}"
S3_BUCKET="${S3_BUCKET:-}"
S3_ENDPOINT="${S3_ENDPOINT:-}"
S3_REGION="${S3_REGION:-}"

REMOTE=":s3,provider=Other,access_key_id=${S3_ACCESS_KEY},secret_access_key=${S3_SECRET_KEY},endpoint=https://${S3_ENDPOINT},region=${S3_REGION},no_check_bucket=true:${S3_BUCKET}"

check_s3_config() {
    if [ -z "$S3_ACCESS_KEY" ] || [ -z "$S3_SECRET_KEY" ] || [ -z "$S3_BUCKET" ] || [ -z "$S3_ENDPOINT" ]; then
        echo "ERROR: S3 environment variables not configured."
        echo "Required: S3_ACCESS_KEY, S3_SECRET_KEY, S3_BUCKET, S3_ENDPOINT"
        exit 1
    fi
}

# Validate that a name is safe for use as a database/role identifier
# Only allows alphanumeric, underscore, hyphen, and dot
validate_name() {
    case "$1" in
        *[!a-zA-Z0-9_./-]*) echo "ERROR: Invalid name '$1'. Only alphanumeric, underscore, hyphen, and dot allowed."; exit 1 ;;
        "") echo "ERROR: Name cannot be empty."; exit 1 ;;
    esac
}

# Reassign all objects in public schema to the given owner
reassign_ownership() {
    TARGET_OWNER="$1"
    TARGET_DB="$2"
    validate_name "$TARGET_OWNER"
    validate_name "$TARGET_DB"
    SAFE_OWNER=$(sql_ident "$TARGET_OWNER")
    psql -U "$POSTGRES_USER" -d "$TARGET_DB" <<SQL
DO \$\$
DECLARE r RECORD;
BEGIN
    FOR r IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' LOOP
        EXECUTE 'ALTER TABLE public.' || quote_ident(r.tablename) || ' OWNER TO ' || quote_ident('${SAFE_OWNER}');
    END LOOP;
    FOR r IN SELECT sequence_name FROM information_schema.sequences WHERE sequence_schema = 'public' LOOP
        EXECUTE 'ALTER SEQUENCE public.' || quote_ident(r.sequence_name) || ' OWNER TO ' || quote_ident('${SAFE_OWNER}');
    END LOOP;
    FOR r IN SELECT viewname FROM pg_views WHERE schemaname = 'public' LOOP
        EXECUTE 'ALTER VIEW public.' || quote_ident(r.viewname) || ' OWNER TO ' || quote_ident('${SAFE_OWNER}');
    END LOOP;
END\$\$;
SQL
    psql -U "$POSTGRES_USER" -d "$TARGET_DB" -c "ALTER SCHEMA public OWNER TO \"${SAFE_OWNER}\";"
}

# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------
case "$CMD" in

status)
    echo "=== S3 Restore/Backup Status ==="
    echo ""

    # busybox ps has no 'aux', fallback gracefully
    PS_OUT=$(ps -eo pid,args 2>/dev/null || ps 2>/dev/null || true)
    RESTORE_PIDS=$(echo "$PS_OUT" | grep 'pg_restore' || true)
    RCLONE_PIDS=$(echo "$PS_OUT" | grep 'rclone' | grep -v 'grep' || true)
    DUMP_PIDS=$(echo "$PS_OUT" | grep 'pg_dump' || true)

    if [ -n "$RESTORE_PIDS" ]; then
        MAIN_PID=$(echo "$RESTORE_PIDS" | head -1 | awk '{print $1}')
        DB_NAME=$(echo "$RESTORE_PIDS" | head -1 | sed -n 's/.*-d \([^ ]*\).*/\1/p')
        WORKER_COUNT=$(echo "$RESTORE_PIDS" | wc -l)
        # Get elapsed time from /proc
        ELAPSED_STR="unknown"
        if [ -d "/proc/$MAIN_PID" ]; then
            START_TIME=$(stat -c %Y "/proc/$MAIN_PID" 2>/dev/null || echo "")
            if [ -n "$START_TIME" ]; then
                NOW=$(date +%s)
                ELAPSED=$((NOW - START_TIME))
                MINS=$((ELAPSED / 60))
                SECS=$((ELAPSED % 60))
                ELAPSED_STR="${MINS}m ${SECS}s"
            fi
        fi

        echo "RESTORE IN PROGRESS"
        echo "  Database : $DB_NAME"
        echo "  Elapsed  : $ELAPSED_STR"
        echo "  Workers  : $WORKER_COUNT (1 main + parallel jobs)"

        # Check temp file progress
        if [ -n "$DB_NAME" ] && [ -f "/tmp/restore_${DB_NAME}.dump" ]; then
            TMPSIZE=$(ls -lh "/tmp/restore_${DB_NAME}.dump" | awk '{print $5}')
            echo "  Dump file: /tmp/restore_${DB_NAME}.dump ($TMPSIZE)"
        fi

        # Show current DB size
        if [ -n "$DB_NAME" ]; then
            DB_SIZE=$(psql -U "$POSTGRES_USER" -d "$DB_NAME" -tAc "SELECT pg_size_pretty(pg_database_size(current_database()));" 2>/dev/null || true)
            TABLE_COUNT=$(psql -U "$POSTGRES_USER" -d "$DB_NAME" -tAc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public';" 2>/dev/null || true)
            if [ -n "$DB_SIZE" ]; then
                echo "  DB size  : $DB_SIZE"
                echo "  Tables   : $TABLE_COUNT"
            fi
        fi
    elif [ -n "$RCLONE_PIDS" ]; then
        echo "DOWNLOADING FROM S3..."
        # Check for temp files being written
        for f in /tmp/restore_*.dump; do
            if [ -f "$f" ]; then
                TMPSIZE=$(ls -lh "$f" | awk '{print $5}')
                echo "  File: $f ($TMPSIZE)"
            fi
        done
    elif [ -n "$DUMP_PIDS" ]; then
        DB_NAME=$(echo "$DUMP_PIDS" | head -1 | sed -n 's/.*-d \([^ ]*\).*/\1/p')
        echo "BACKUP IN PROGRESS"
        echo "  Database: $DB_NAME"
    else
        echo "No active restore or backup processes."
    fi
    echo ""
    ;;

list)
    check_s3_config
    FILTER="${2:-}"

    if [ -n "$FILTER" ]; then
        validate_name "$FILTER"
        echo "Listing backups for: $FILTER"
        echo ""
        rclone lsl "$REMOTE/$FILTER/" 2>/dev/null | sort -k2,3 || echo "(no backups found)"
    else
        echo "Listing all backups in: $S3_BUCKET"
        echo ""
        rclone lsl "$REMOTE/" 2>/dev/null | sort -k2,3 || echo "(no backups found)"
    fi
    ;;

restore)
    check_s3_config
    # Parse flags from any position
    SKIP_CONFIRM=""
    OWNER="app"
    DB=""
    S3_PATH=""
    shift # remove "restore"
    while [ $# -gt 0 ]; do
        case "$1" in
            -y|--yes) SKIP_CONFIRM=1 ;;
            -o|--owner) shift; OWNER="$1" ;;
            *) if [ -z "$DB" ]; then DB="$1"; else S3_PATH="$1"; fi ;;
        esac
        shift
    done

    if [ -z "$DB" ] || [ -z "$S3_PATH" ]; then
        echo "Usage: $0 restore [-y] [-o owner] <database> <s3_path>"
        echo ""
        echo "Options:"
        echo "  -y, --yes          Skip confirmation (for scheduled/automated runs)"
        echo "  -o, --owner NAME   Set database owner (default: app)"
        echo ""
        echo "Example:"
        echo "  $0 restore mydb mydb/2026-02-10T13:52:31.936Z.sql.gz"
        echo "  $0 restore -y -o myuser mydb mydb/2026-02-10T13:52:31.936Z.sql.gz"
        echo ""
        echo "Tip: Use '$0 list <database>' to find available backups."
        exit 1
    fi

    validate_name "$DB"
    validate_name "$OWNER"
    SAFE_DB=$(sql_ident "$DB")
    SAFE_OWNER=$(sql_ident "$OWNER")

    echo "=== S3 Restore ==="
    echo "Database : $DB"
    echo "Owner    : $OWNER"
    echo "S3 Path  : $S3_BUCKET/$S3_PATH"
    echo ""
    if [ -n "$SKIP_CONFIRM" ]; then
        echo "WARNING: Dropping and recreating database '$DB' (--yes, skipping confirmation)"
    else
        echo "WARNING: This will DROP and recreate database '$DB'!"
        echo "Press Enter to continue or Ctrl+C to abort..."
        read -r _
    fi

    # Check available disk space (need at least 1GB for temp file)
    AVAIL_KB=$(df -k /tmp 2>/dev/null | tail -1 | awk '{print $4}')
    if [ -n "$AVAIL_KB" ] && [ "$AVAIL_KB" -lt 1048576 ] 2>/dev/null; then
        echo "WARNING: Less than 1GB available in /tmp (${AVAIL_KB}KB). Large restores may fail."
    fi

    echo ""
    echo "[1/6] Dropping database '$DB'..."
    psql -U "$POSTGRES_USER" -d postgres -c "DROP DATABASE IF EXISTS \"${SAFE_DB}\" WITH (FORCE);"

    echo "[2/6] Creating database '$DB' (owner: $OWNER)..."
    psql -U "$POSTGRES_USER" -d postgres -c "CREATE DATABASE \"${SAFE_DB}\" OWNER \"${SAFE_OWNER}\";"

    TMPFILE="/tmp/restore_${DB}.dump"
    trap 'rm -f "$TMPFILE"' EXIT

    echo "[3/6] Downloading from S3..."
    rclone cat "$REMOTE/$S3_PATH" | gunzip > "$TMPFILE"
    DUMP_SIZE=$(ls -lh "$TMPFILE" | awk '{print $5}')
    echo "       Downloaded: $DUMP_SIZE (uncompressed custom-format dump)"

    echo "[4/6] Restoring with pg_restore (parallel jobs=4, role=$OWNER)..."
    pg_restore -U "$POSTGRES_USER" --role="$OWNER" -d "$DB" --no-owner --no-privileges --jobs=4 "$TMPFILE" 2>&1
    RESTORE_EXIT=$?
    if [ $RESTORE_EXIT -gt 1 ]; then
        echo "FATAL: pg_restore failed with exit code $RESTORE_EXIT"
        echo "Database '$DB' may be in an inconsistent state."
        exit 1
    elif [ $RESTORE_EXIT -eq 1 ]; then
        echo "       pg_restore completed with warnings (non-fatal)."
    fi

    echo "[5/6] Reassigning ownership to '$OWNER'..."
    reassign_ownership "$OWNER" "$DB"

    echo "[6/6] Cleaning up temp file..."
    rm -f "$TMPFILE"

    echo ""
    echo "Restore complete. Verifying..."
    TABLE_COUNT=$(psql -U "$POSTGRES_USER" -d "$DB" -tAc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public';")
    ROW_ESTIMATE=$(psql -U "$POSTGRES_USER" -d "$DB" -tAc "SELECT sum(n_live_tup) FROM pg_stat_user_tables;" 2>/dev/null || echo "unknown")
    OWNER_CHECK=$(psql -U "$POSTGRES_USER" -d postgres -tAc "SELECT pg_catalog.pg_get_userbyid(datdba) FROM pg_database WHERE datname = '$(sql_escape "$DB")';")
    echo "Tables in '$DB': $TABLE_COUNT"
    echo "Estimated rows:  $ROW_ESTIMATE"
    echo "DB owner: $OWNER_CHECK"
    echo "Done."
    ;;

restore-latest)
    check_s3_config
    # Parse flags from any position
    SKIP_CONFIRM=""
    OWNER="app"
    DB=""
    shift # remove "restore-latest"
    while [ $# -gt 0 ]; do
        case "$1" in
            -y|--yes) SKIP_CONFIRM=1 ;;
            -o|--owner) shift; OWNER="$1" ;;
            *) if [ -z "$DB" ]; then DB="$1"; fi ;;
        esac
        shift
    done

    if [ -z "$DB" ]; then
        echo "Usage: $0 restore-latest [-y] [-o owner] <database>"
        echo ""
        echo "Options:"
        echo "  -y, --yes          Skip confirmation (for scheduled/automated runs)"
        echo "  -o, --owner NAME   Set database owner (default: app)"
        echo ""
        echo "Example:"
        echo "  $0 restore-latest mydb              # Interactive (owner: app)"
        echo "  $0 restore-latest -y mydb           # Automated (no prompt)"
        echo "  $0 restore-latest -o myuser mydb    # Custom owner"
        exit 1
    fi

    validate_name "$DB"
    validate_name "$OWNER"

    echo "Finding latest backup for '$DB'..."
    LATEST=$(rclone lsl "$REMOTE/$DB/" 2>/dev/null | sort -k2,3 | tail -1 | awk '{print $NF}')

    if [ -z "$LATEST" ]; then
        echo "ERROR: No backups found for database '$DB'."
        exit 1
    fi

    S3_PATH="$DB/$LATEST"
    echo "Latest backup: $S3_PATH"
    echo ""

    # Re-invoke restore with the resolved path and flags
    RESTORE_FLAGS=""
    [ -n "$SKIP_CONFIRM" ] && RESTORE_FLAGS="$RESTORE_FLAGS -y"
    # shellcheck disable=SC2086
    exec "$0" restore $RESTORE_FLAGS -o "$OWNER" "$DB" "$S3_PATH"
    ;;

backup)
    check_s3_config
    DB="${2:-}"

    if [ -z "$DB" ]; then
        echo "Usage: $0 backup <database>"
        echo ""
        echo "Example:"
        echo "  $0 backup mydb"
        exit 1
    fi

    validate_name "$DB"

    # Verify database exists
    SAFE_DB_ESC=$(sql_escape "$DB")
    EXISTS=$(psql -U "$POSTGRES_USER" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '$SAFE_DB_ESC';")
    if [ "$EXISTS" != "1" ]; then
        echo "ERROR: Database '$DB' does not exist."
        exit 1
    fi

    TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    S3_PATH="$DB/$TIMESTAMP.sql.gz"

    echo "=== S3 Backup ==="
    echo "Database : $DB"
    echo "S3 Path  : $S3_BUCKET/$S3_PATH"
    echo ""
    echo "Starting backup..."

    pg_dump -U "$POSTGRES_USER" -d "$DB" -Fc | gzip | rclone rcat "$REMOTE/$S3_PATH"

    echo ""
    echo "Backup complete: $S3_BUCKET/$S3_PATH"

    # Show file size
    SIZE=$(rclone lsl "$REMOTE/$S3_PATH" 2>/dev/null | awk '{print $1}')
    if [ -n "$SIZE" ]; then
        if [ "$SIZE" -ge 1073741824 ] 2>/dev/null; then
            HR_SIZE="$(echo "$SIZE" | awk '{printf "%.1f GB", $1/1073741824}')"
        elif [ "$SIZE" -ge 1048576 ] 2>/dev/null; then
            HR_SIZE="$(echo "$SIZE" | awk '{printf "%.1f MB", $1/1048576}')"
        elif [ "$SIZE" -ge 1024 ] 2>/dev/null; then
            HR_SIZE="$(echo "$SIZE" | awk '{printf "%.1f KB", $1/1024}')"
        else
            HR_SIZE="${SIZE} B"
        fi
        echo "Size: $HR_SIZE"
    fi
    echo "Done."
    ;;

*)
    echo "S3 Backup/Restore Utility"
    echo "Bypasses Dokploy UI to avoid concurrent restore bug (#3388)"
    echo ""
    echo "Usage: $0 [command] [args]"
    echo ""
    echo "Commands:"
    echo "  status                       - Check if restore/backup is running"
    echo "  list [database]              - List backups in S3 bucket"
    echo "  restore <database> <s3_path> - Drop+recreate DB, restore from S3"
    echo "  restore-latest <database>    - Restore from the latest backup"
    echo "  backup <database>            - Dump database and upload to S3"
    echo "  help                         - Show this help"
    echo ""
    echo "Options (restore/restore-latest):"
    echo "  -y, --yes                    - Skip confirmation (for cron/automation)"
    echo "  -o, --owner NAME             - Set database owner (default: app)"
    echo ""
    echo "Examples:"
    echo "  $0 list                                              # List all backups"
    echo "  $0 list mydb                                         # List backups for mydb"
    echo "  $0 restore mydb mydb/2026-02-10T13:52:31.sql.gz     # Restore specific backup"
    echo "  $0 restore-latest mydb                               # Restore latest backup"
    echo "  $0 restore-latest -y mydb                            # Automated (no prompt)"
    echo "  $0 backup mydb                                       # Backup to S3"
    echo ""
    echo "Environment variables:"
    echo "  S3_ACCESS_KEY  - S3 access key"
    echo "  S3_SECRET_KEY  - S3 secret key"
    echo "  S3_BUCKET      - S3 bucket name"
    echo "  S3_ENDPOINT    - S3 endpoint (e.g. nbg1.your-objectstorage.com)"
    echo "  S3_REGION      - S3 region (e.g. nbg1)"
    ;;
esac
