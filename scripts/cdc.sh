#!/bin/sh
# PostgreSQL CDC (Change Data Capture) Setup for Debezium
# Usage: /scripts/cdc.sh [status|setup|tables|replica-identity]
#
# Prepares PostgreSQL for Debezium CDC sync
set -eu
. /scripts/_lib.sh

CMD="${1:-status}"
DB="${2:-$POSTGRES_DB}"
ARG3="${3:-}"

psql_cmd() { psql -U "$POSTGRES_USER" -d "$1" -c "$2"; }
psql_exec() { psql -U "$POSTGRES_USER" -d "$1" -t -A -c "$2" 2>/dev/null; }

case "$CMD" in
status)
echo "
══════════════════════════════════════════════════════════════
              CDC Status (Database: $DB)
══════════════════════════════════════════════════════════════"

echo ">> WAL Configuration"
psql_cmd postgres "SELECT name, setting FROM pg_settings WHERE name IN ('wal_level', 'max_wal_senders', 'max_replication_slots');"

echo ">> Replication Slots"
psql_cmd postgres "SELECT slot_name, slot_type, database, active, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS lag FROM pg_replication_slots;"

echo ">> Publications"
psql_cmd "$DB" "SELECT pubname, puballtables, pubinsert, pubupdate, pubdelete FROM pg_publication;" 2>/dev/null || echo "No publications found"

echo ">> Tables without REPLICA IDENTITY FULL"
psql_cmd "$DB" "SELECT schemaname || '.' || relname AS table_name, relreplident AS replica_identity FROM pg_stat_user_tables t JOIN pg_class c ON t.relid = c.oid WHERE relreplident != 'f' LIMIT 10;" 2>/dev/null || true
;;

setup)
PUB_NAME="${ARG3:-dbz_publication}"
validate_name "$DB"
validate_name "$PUB_NAME"
SAFE_PUB=$(sql_escape "$PUB_NAME")
SAFE_PUB_IDENT=$(sql_ident "$PUB_NAME")
echo "Setting up CDC for database '$DB' with publication '$PUB_NAME'..."

# Create publication if not exists
HAS_PUB=$(psql_exec "$DB" "SELECT EXISTS(SELECT 1 FROM pg_publication WHERE pubname='$SAFE_PUB');")
if [ "$HAS_PUB" = "t" ]; then
    echo "Publication '$PUB_NAME' already exists."
else
    psql_exec "$DB" "CREATE PUBLICATION \"$SAFE_PUB_IDENT\" FOR ALL TABLES;"
    echo "Created publication '$PUB_NAME' for all tables."
fi

echo ""
echo "CDC setup complete for database '$DB'."
echo ""
echo "Next steps:"
echo "  1. Set REPLICA IDENTITY FULL for tables with DELETE operations:"
echo "     $0 replica-identity $DB <table_name>"
echo "  2. Configure Debezium connector to use:"
echo "     - database: $DB"
echo "     - publication: $PUB_NAME"
;;

replica-identity)
validate_name "$DB"
TABLE="$ARG3"
if [ -z "$TABLE" ]; then
    echo "Setting REPLICA IDENTITY FULL for ALL user tables in '$DB'..."
    TABLES=$(psql_exec "$DB" "SELECT schemaname || '.' || relname FROM pg_stat_user_tables;")
    for tbl in $TABLES; do
        schema_part="${tbl%%.*}"
        table_part="${tbl#*.}"
        SAFE_SCHEMA=$(sql_ident "$schema_part")
        SAFE_TABLE=$(sql_ident "$table_part")
        printf '%s' "  $tbl... "
        psql_exec "$DB" "ALTER TABLE \"$SAFE_SCHEMA\".\"$SAFE_TABLE\" REPLICA IDENTITY FULL;" 2>/dev/null && echo "OK" || echo "SKIP"
    done
    echo "Done."
else
    validate_name "$TABLE"
    SAFE_TBL_IDENT=$(sql_ident "$TABLE")
    echo "Setting REPLICA IDENTITY FULL for table '$TABLE' in '$DB'..."
    psql_exec "$DB" "ALTER TABLE \"$SAFE_TBL_IDENT\" REPLICA IDENTITY FULL;"
    echo "Done."
fi
;;

tables)
validate_name "$DB"
PUB_NAME="${ARG3:-dbz_publication}"
validate_name "$PUB_NAME"
SAFE_PUB=$(sql_escape "$PUB_NAME")
echo "
══════════════════════════════════════════════════════════════
     Tables in Publication: $PUB_NAME (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "SELECT schemaname, tablename FROM pg_publication_tables WHERE pubname = '$SAFE_PUB' ORDER BY schemaname, tablename;"
;;

add-table)
TABLE="$ARG3"
PUB_NAME="${4:-dbz_publication}"
if [ -z "$TABLE" ]; then
    echo "Usage: $0 add-table <database> <table> [publication]"
    exit 1
fi
validate_name "$DB"
validate_name "$TABLE"
validate_name "$PUB_NAME"
SAFE_PUB_IDENT=$(sql_ident "$PUB_NAME")
SAFE_TBL_IDENT=$(sql_ident "$TABLE")
echo "Adding table '$TABLE' to publication '$PUB_NAME'..."
psql_exec "$DB" "ALTER PUBLICATION \"$SAFE_PUB_IDENT\" ADD TABLE \"$SAFE_TBL_IDENT\";"
echo "Done."
;;

slots)
echo "
══════════════════════════════════════════════════════════════
              Replication Slots
══════════════════════════════════════════════════════════════"
psql_cmd postgres "SELECT
    slot_name,
    slot_type,
    database,
    active,
    active_pid,
    restart_lsn,
    confirmed_flush_lsn,
    pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS wal_retained
FROM pg_replication_slots
ORDER BY slot_name;"
;;

drop-slot)
SLOT="$DB"
if [ -z "$SLOT" ]; then
    echo "Usage: $0 drop-slot <slot_name>"
    exit 1
fi
validate_name "$SLOT"
SAFE_SLOT=$(sql_escape "$SLOT")
echo "Dropping replication slot '$SLOT'..."
psql_exec postgres "SELECT pg_drop_replication_slot('$SAFE_SLOT');"
echo "Done."
;;

clean-slots)
echo "Cleaning inactive replication slots..."
INACTIVE=$(psql_exec postgres "SELECT slot_name FROM pg_replication_slots WHERE active = false;")
if [ -z "$INACTIVE" ]; then
    echo "No inactive slots found."
else
    for slot in $INACTIVE; do
        SAFE_SLOT=$(sql_escape "$slot")
        printf '%s' "  Dropping $slot... "
        psql_exec postgres "SELECT pg_drop_replication_slot('$SAFE_SLOT');" && echo "OK" || echo "FAILED"
    done
fi
;;

*)
echo "PostgreSQL CDC Setup for Debezium"
echo ""
echo "Usage: $0 [command] [database] [args]"
echo ""
echo "Commands:"
echo "  status [db]                    - Show CDC status"
echo "  setup <db> [pub_name]          - Create publication for CDC"
echo "  replica-identity <db> [table]  - Set REPLICA IDENTITY FULL (required for DELETEs)"
echo "  tables <db> [pub_name]         - List tables in publication"
echo "  add-table <db> <table> [pub]   - Add table to publication"
echo "  slots                          - List replication slots"
echo "  drop-slot <name>               - Drop replication slot"
echo "  clean-slots                    - Drop all inactive slots"
echo ""
echo "Typical setup for Debezium:"
echo "  $0 setup mydb"
echo "  $0 replica-identity mydb"
;;
esac
