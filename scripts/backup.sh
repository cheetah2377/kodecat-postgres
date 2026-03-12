#!/bin/sh
# PostgreSQL Backup Operations
# Usage: /scripts/backup.sh [dump|dumpall|restore|list-backups]
set -eu
. /scripts/_lib.sh

CMD="${1:-help}"
DB="${2:-}"
FILE="${3:-}"

case "$CMD" in
dump)
if [ -z "$DB" ]; then
    echo "Usage: $0 dump <database> [output_file]"
    echo ""
    echo "Examples:"
    echo "  $0 dump mydb                    # Output to stdout"
    echo "  $0 dump mydb /backup/mydb.sql   # Output to file"
    exit 1
fi
validate_name "$DB"
if [ -n "$FILE" ]; then
    echo "Dumping database '$DB' to $FILE..."
    pg_dump -U "$POSTGRES_USER" -d "$DB" -Fc > "$FILE"
    SIZE=$(ls -lh "$FILE" | awk '{print $5}')
    echo "Backup complete: $FILE ($SIZE)"
else
    pg_dump -U "$POSTGRES_USER" -d "$DB" -Fc
fi
;;

dump-sql)
if [ -z "$DB" ]; then
    echo "Usage: $0 dump-sql <database>"
    exit 1
fi
validate_name "$DB"
pg_dump -U "$POSTGRES_USER" -d "$DB"
;;

dumpall)
if [ -n "$DB" ]; then
    echo "Dumping all databases to $DB..."
    pg_dumpall -U "$POSTGRES_USER" > "$DB"
    SIZE=$(ls -lh "$DB" | awk '{print $5}')
    echo "Backup complete: $DB ($SIZE)"
else
    pg_dumpall -U "$POSTGRES_USER"
fi
;;

dump-schema)
if [ -z "$DB" ]; then
    echo "Usage: $0 dump-schema <database>"
    exit 1
fi
validate_name "$DB"
echo "-- Schema dump for database: $DB"
pg_dump -U "$POSTGRES_USER" -d "$DB" --schema-only
;;

dump-data)
if [ -z "$DB" ]; then
    echo "Usage: $0 dump-data <database>"
    exit 1
fi
validate_name "$DB"
pg_dump -U "$POSTGRES_USER" -d "$DB" --data-only
;;

dump-table)
if [ -z "$DB" ] || [ -z "$FILE" ]; then
    echo "Usage: $0 dump-table <database> <table>"
    exit 1
fi
validate_name "$DB"
validate_name "$FILE"
pg_dump -U "$POSTGRES_USER" -d "$DB" -t "$FILE"
;;

restore)
if [ -z "$DB" ] || [ -z "$FILE" ]; then
    echo "Usage: $0 restore <database> <backup_file>"
    exit 1
fi
validate_name "$DB"
if [ ! -f "$FILE" ]; then
    echo "ERROR: Backup file not found: $FILE"
    exit 1
fi
echo "Restoring '$FILE' to database '$DB'..."

# Check if it's a custom format dump
if file "$FILE" | grep -q "PostgreSQL custom database dump"; then
    pg_restore -U "$POSTGRES_USER" -d "$DB" -v "$FILE"
else
    psql -U "$POSTGRES_USER" -d "$DB" -f "$FILE"
fi
echo "Restore complete."
;;

restore-create)
if [ -z "$DB" ] || [ -z "$FILE" ]; then
    echo "Usage: $0 restore-create <database> <backup_file>"
    exit 1
fi
validate_name "$DB"
if [ ! -f "$FILE" ]; then
    echo "ERROR: Backup file not found: $FILE"
    exit 1
fi
echo "Creating database '$DB' and restoring from '$FILE'..."
psql -U "$POSTGRES_USER" -d postgres -c "CREATE DATABASE \"$DB\";"
pg_restore -U "$POSTGRES_USER" -d "$DB" -v "$FILE"
echo "Restore complete."
;;

verify)
if [ -z "$DB" ]; then
    echo "Usage: $0 verify <backup_file>"
    exit 1
fi
if [ ! -f "$DB" ]; then
    echo "ERROR: File not found: $DB"
    exit 1
fi
echo "Verifying backup file: $DB"
echo ""
if file "$DB" | grep -q "PostgreSQL custom database dump"; then
    echo "Format: PostgreSQL custom dump"
    pg_restore -l "$DB" | head -20
    echo "..."
    TABLES=$(pg_restore -l "$DB" | grep -c "TABLE DATA" || echo "0")
    echo ""
    echo "Tables with data: $TABLES"
else
    echo "Format: Plain SQL"
    head -20 "$DB"
    echo "..."
fi
SIZE=$(ls -lh "$DB" | awk '{print $5}')
echo ""
echo "File size: $SIZE"
;;

*)
echo "PostgreSQL Backup Operations"
echo ""
echo "Usage: $0 [command] [args]"
echo ""
echo "Backup Commands:"
echo "  dump <db> [file]       - Dump database (custom format)"
echo "  dump-sql <db>          - Dump database (plain SQL)"
echo "  dumpall [file]         - Dump all databases"
echo "  dump-schema <db>       - Dump schema only"
echo "  dump-data <db>         - Dump data only"
echo "  dump-table <db> <tbl>  - Dump single table"
echo ""
echo "Restore Commands:"
echo "  restore <db> <file>    - Restore to existing database"
echo "  restore-create <db> <file> - Create database and restore"
echo "  verify <file>          - Verify backup file"
echo ""
echo "Examples:"
echo "  $0 dump mydb > /backup/mydb.dump"
echo "  $0 dump mydb /backup/mydb.dump"
echo "  $0 restore mydb /backup/mydb.dump"
;;
esac
