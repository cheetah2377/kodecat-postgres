#!/bin/sh
# PostgreSQL Replication Status
# Usage: /scripts/replication.sh [status|lag|slots|wal|clients]
set -eu
. /scripts/_lib.sh

CMD="${1:-status}"

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1"; }

case "$CMD" in
status)
echo "
══════════════════════════════════════════════════════════════
              Replication Overview
══════════════════════════════════════════════════════════════"

IS_RECOVERY=$(psql_exec "SELECT pg_is_in_recovery();")
if [ "$IS_RECOVERY" = "t" ]; then
    echo "Role: STANDBY (replica)"
    echo ""
    psql_cmd "SELECT
        CASE WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn()
            THEN 0
            ELSE EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp())::int
        END AS lag_seconds,
        pg_last_wal_receive_lsn() AS receive_lsn,
        pg_last_wal_replay_lsn() AS replay_lsn,
        pg_last_xact_replay_timestamp() AS last_replay;"
else
    echo "Role: PRIMARY"
fi

echo ""
echo ">> WAL Settings"
psql_cmd "SELECT name, setting FROM pg_settings WHERE name IN ('wal_level', 'max_wal_senders', 'max_replication_slots', 'wal_keep_size');"

echo ""
echo ">> Replication Slots"
psql_cmd "SELECT
    slot_name,
    slot_type,
    active,
    pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained_wal
FROM pg_replication_slots;"

echo ""
echo ">> Connected Replicas"
psql_cmd "SELECT
    client_addr,
    state,
    sent_lsn,
    write_lsn,
    flush_lsn,
    replay_lsn,
    pg_size_pretty(pg_wal_lsn_diff(sent_lsn, replay_lsn)) AS lag
FROM pg_stat_replication;"
;;

lag)
echo "
══════════════════════════════════════════════════════════════
              Replication Lag Details
══════════════════════════════════════════════════════════════"
IS_RECOVERY=$(psql_exec "SELECT pg_is_in_recovery();")
if [ "$IS_RECOVERY" = "t" ]; then
    psql_cmd "SELECT
        pg_last_wal_receive_lsn() AS receive_lsn,
        pg_last_wal_replay_lsn() AS replay_lsn,
        pg_size_pretty(pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn())) AS replay_lag,
        pg_last_xact_replay_timestamp() AS last_replay,
        EXTRACT(EPOCH FROM now() - pg_last_xact_replay_timestamp())::int AS lag_seconds;"
else
    psql_cmd "SELECT
        client_addr AS replica,
        application_name AS app_name,
        state,
        pg_size_pretty(pg_wal_lsn_diff(sent_lsn, write_lsn)) AS write_lag,
        pg_size_pretty(pg_wal_lsn_diff(sent_lsn, flush_lsn)) AS flush_lag,
        pg_size_pretty(pg_wal_lsn_diff(sent_lsn, replay_lsn)) AS replay_lag,
        EXTRACT(EPOCH FROM (now() - reply_time))::int AS reply_age_secs
    FROM pg_stat_replication;"
fi
;;

slots)
echo "
══════════════════════════════════════════════════════════════
              Replication Slots
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    slot_name,
    slot_type,
    database,
    active,
    active_pid,
    xmin,
    catalog_xmin,
    restart_lsn,
    confirmed_flush_lsn,
    pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn)) AS retained_wal
FROM pg_replication_slots
ORDER BY slot_name;"

echo ""
echo ">> Create/Drop Slot Commands:"
echo "  CREATE: SELECT pg_create_physical_replication_slot('slot_name');"
echo "  DROP:   SELECT pg_drop_replication_slot('slot_name');"
;;

wal)
echo "
══════════════════════════════════════════════════════════════
              WAL Statistics
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pg_current_wal_lsn() AS current_lsn,
    pg_walfile_name(pg_current_wal_lsn()) AS current_wal_file,
    pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), '0/0')) AS total_wal_generated;"

echo ""
echo ">> WAL Settings"
psql_cmd "SELECT name, setting, unit FROM pg_settings WHERE name LIKE '%wal%' ORDER BY name;"
;;

clients)
echo "
══════════════════════════════════════════════════════════════
              Replication Clients
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    pid,
    usename AS user,
    application_name AS app_name,
    client_addr,
    client_port,
    backend_start::timestamp(0) AS connected_at,
    state,
    sync_state,
    sync_priority
FROM pg_stat_replication
ORDER BY backend_start;"
;;

create-slot)
SLOT_NAME="${2:-}"
if [ -z "$SLOT_NAME" ]; then
    echo "Usage: $0 create-slot <slot_name>"
    exit 1
fi
SAFE_SLOT=$(sql_escape "$SLOT_NAME")
echo "Creating physical replication slot '$SLOT_NAME'..."
psql_exec "SELECT pg_create_physical_replication_slot('$SAFE_SLOT');"
echo "Slot created."
;;

drop-slot)
SLOT_NAME="${2:-}"
if [ -z "$SLOT_NAME" ]; then
    echo "Usage: $0 drop-slot <slot_name>"
    exit 1
fi
SAFE_SLOT=$(sql_escape "$SLOT_NAME")
echo "Dropping replication slot '$SLOT_NAME'..."
psql_exec "SELECT pg_drop_replication_slot('$SAFE_SLOT');"
echo "Slot dropped."
;;

*)
echo "Usage: $0 [command]"
echo ""
echo "Commands:"
echo "  status       - Replication overview (default)"
echo "  lag          - Show replication lag details"
echo "  slots        - Show replication slots"
echo "  wal          - Show WAL statistics"
echo "  clients      - Show connected replicas"
echo "  create-slot  - Create physical replication slot"
echo "  drop-slot    - Drop replication slot"
;;
esac
