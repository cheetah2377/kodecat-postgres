#!/bin/sh
# PostgreSQL Audit Management
# Usage: /scripts/audit.sh [command] [args]
set -eu
. /scripts/_lib.sh

CMD="${1:-status}"
DB="${2:-$POSTGRES_DB}"

psql_cmd() { psql -U "$POSTGRES_USER" -d "$1" -c "$2"; }
psql_exec() { psql -U "$POSTGRES_USER" -d "$1" -t -A -c "$2"; }

# ---------------------------------------------------------------------------
# Initialize audit schema and trigger function in a database
# ---------------------------------------------------------------------------
init_audit_schema() {
    _db="$1"
    _app_user="${APP_DB_USER:-}"
    validate_name "$_db"
    PGOPTIONS="-c app.audit_user=$_app_user" psql -U "$POSTGRES_USER" -d "$_db" <<'EOSQL'
-- Audit schema
CREATE SCHEMA IF NOT EXISTS audit;

-- Audit log table
CREATE TABLE IF NOT EXISTS audit.logged_actions (
    id              bigserial       PRIMARY KEY,
    schema_name     text            NOT NULL,
    table_name      text            NOT NULL,
    action          text            NOT NULL CHECK (action IN ('INSERT','UPDATE','DELETE','TRUNCATE')),
    old_data        jsonb,
    new_data        jsonb,
    changed_fields  jsonb,
    session_user_name text          NOT NULL DEFAULT session_user,
    app_user        text,
    client_addr     inet,
    client_port     integer,
    action_stamp    timestamptz     NOT NULL DEFAULT current_timestamp,
    transaction_id  bigint          NOT NULL DEFAULT txid_current(),
    application_name text,
    statement_tag   text
);

-- Indexes for common queries
CREATE INDEX IF NOT EXISTS logged_actions_action_stamp_idx
    ON audit.logged_actions (action_stamp);
CREATE INDEX IF NOT EXISTS logged_actions_table_idx
    ON audit.logged_actions (schema_name, table_name);
CREATE INDEX IF NOT EXISTS logged_actions_user_idx
    ON audit.logged_actions (session_user_name);

-- Grant read access to app user (if exists)
DO $do$
DECLARE
    _app text := current_setting('app.audit_user', true);
BEGIN
    IF _app IS NOT NULL AND _app <> '' AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = _app) THEN
        EXECUTE format('GRANT USAGE ON SCHEMA audit TO %I', _app);
        EXECUTE format('GRANT SELECT ON audit.logged_actions TO %I', _app);
        RAISE NOTICE 'Granted audit read access to user: %', _app;
    ELSE
        RAISE NOTICE 'App user not found or not set - skipping audit grant. Grant manually if needed.';
    END IF;
END $do$;

-- Trigger function (SECURITY DEFINER with hardened search_path)
CREATE OR REPLACE FUNCTION audit.log_changes() RETURNS trigger AS $fn$
DECLARE
    _old jsonb;
    _new jsonb;
    _changed jsonb;
    _key text;
BEGIN
    IF TG_OP = 'INSERT' THEN
        _new := to_jsonb(NEW);
        INSERT INTO audit.logged_actions
            (schema_name, table_name, action, new_data,
             client_addr, client_port, application_name, statement_tag)
        VALUES
            (TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP, _new,
             inet_client_addr(), inet_client_port(),
             current_setting('application_name', true), TG_OP);
        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN
        _old := to_jsonb(OLD);
        _new := to_jsonb(NEW);
        -- Compute changed fields only
        _changed := '{}'::jsonb;
        FOR _key IN SELECT jsonb_object_keys(_new)
        LOOP
            IF (_old -> _key) IS DISTINCT FROM (_new -> _key) THEN
                _changed := _changed || jsonb_build_object(_key, _new -> _key);
            END IF;
        END LOOP;
        -- Skip if nothing actually changed
        IF _changed = '{}'::jsonb THEN
            RETURN NEW;
        END IF;
        INSERT INTO audit.logged_actions
            (schema_name, table_name, action, old_data, new_data, changed_fields,
             client_addr, client_port, application_name, statement_tag)
        VALUES
            (TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP, _old, _new, _changed,
             inet_client_addr(), inet_client_port(),
             current_setting('application_name', true), TG_OP);
        RETURN NEW;

    ELSIF TG_OP = 'DELETE' THEN
        _old := to_jsonb(OLD);
        INSERT INTO audit.logged_actions
            (schema_name, table_name, action, old_data,
             client_addr, client_port, application_name, statement_tag)
        VALUES
            (TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP, _old,
             inet_client_addr(), inet_client_port(),
             current_setting('application_name', true), TG_OP);
        RETURN OLD;

    ELSIF TG_OP = 'TRUNCATE' THEN
        INSERT INTO audit.logged_actions
            (schema_name, table_name, action, application_name, statement_tag)
        VALUES
            (TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP,
             current_setting('application_name', true), TG_OP);
        RETURN NULL;
    END IF;
    RETURN NULL;
END;
$fn$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, audit;

-- Protect audit schema from non-superusers
REVOKE ALL ON SCHEMA audit FROM PUBLIC;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON audit.logged_actions FROM PUBLIC;
EOSQL
    echo "Audit schema initialized in database '$_db'."
}

case "$CMD" in

status)
echo "
══════════════════════════════════════════════════════════════
              Audit Status (Database: $DB)
══════════════════════════════════════════════════════════════"
validate_name "$DB"

# Check pgAudit extension
PGAUDIT=$(psql_exec "$DB" "SELECT EXISTS(SELECT 1 FROM pg_extension WHERE extname='pgaudit');" 2>/dev/null || echo "f")
if [ "$PGAUDIT" = "t" ]; then
    PGAUDIT_VER=$(psql_exec "$DB" "SELECT extversion FROM pg_extension WHERE extname='pgaudit';")
    echo "  pgAudit extension:  INSTALLED (v$PGAUDIT_VER)"
else
    echo "  pgAudit extension:  NOT INSTALLED"
fi

# Check pgaudit.log setting
PGAUDIT_LOG=$(psql_exec "$DB" "SHOW pgaudit.log;" 2>/dev/null || echo "n/a")
echo "  pgaudit.log:        $PGAUDIT_LOG"

# Check audit schema
SCHEMA=$(psql_exec "$DB" "SELECT EXISTS(SELECT 1 FROM information_schema.schemata WHERE schema_name='audit');" 2>/dev/null || echo "f")
if [ "$SCHEMA" = "t" ]; then
    echo "  audit schema:       INITIALIZED"
    ROW_COUNT=$(psql_exec "$DB" "SELECT count(*) FROM audit.logged_actions;" 2>/dev/null || echo "0")
    echo "  audit log entries:  $ROW_COUNT"
else
    echo "  audit schema:       NOT INITIALIZED (run: audit.sh init $DB)"
fi

# Show audited tables
if [ "$SCHEMA" = "t" ]; then
    TABLES=$(psql_exec "$DB" "
        SELECT string_agg(event_object_schema || '.' || event_object_table, ', ')
        FROM information_schema.triggers
        WHERE trigger_name IN ('audit_trigger', 'audit_trigger_truncate')
        AND trigger_schema NOT IN ('pg_catalog','information_schema');" 2>/dev/null || echo "")
    if [ -n "$TABLES" ]; then
        echo "  audited tables:     $TABLES"
    else
        echo "  audited tables:     (none)"
    fi
fi
echo ""
;;

init)
validate_name "$DB"
echo "Initializing audit schema in database '$DB'..."
init_audit_schema "$DB"
;;

init-all)
echo "
══════════════════════════════════════════════════════════════
    Initializing Audit Schema in ALL Databases
══════════════════════════════════════════════════════════════"
DATABASES=$(psql_exec postgres "SELECT datname FROM pg_database WHERE datname NOT LIKE 'template%' AND datallowconn = true;")
for db in $DATABASES; do
    echo ""
    echo ">> Database: $db"
    init_audit_schema "$db"
done
echo ""
echo "Done."
;;

enable)
TABLE="${3:-}"
if [ -z "$TABLE" ]; then
    echo "Usage: $0 enable <database> <schema.table>"
    echo "Example: $0 enable mydb public.users"
    exit 1
fi
validate_name "$DB"

# Parse schema.table (only one dot allowed)
SCHEMA_NAME="${TABLE%%.*}"
TABLE_NAME="${TABLE#*.}"
if [ "$SCHEMA_NAME" = "$TABLE_NAME" ]; then
    SCHEMA_NAME="public"
fi
# Reject multi-dot names like schema.table.extra
case "$TABLE_NAME" in
    *.*) echo "ERROR: Invalid table reference '$TABLE'. Use schema.table format."; exit 1 ;;
esac
validate_name "$SCHEMA_NAME"
validate_name "$TABLE_NAME"

# Ensure audit schema exists
SCHEMA=$(psql_exec "$DB" "SELECT EXISTS(SELECT 1 FROM information_schema.schemata WHERE schema_name='audit');" 2>/dev/null || echo "f")
if [ "$SCHEMA" != "t" ]; then
    echo "Audit schema not found. Initializing..."
    init_audit_schema "$DB"
fi

SAFE_SCHEMA=$(sql_ident "$SCHEMA_NAME")
SAFE_TABLE=$(sql_ident "$TABLE_NAME")

echo "Enabling audit trigger on $SCHEMA_NAME.$TABLE_NAME in database '$DB'..."
psql_cmd "$DB" "
BEGIN;
DROP TRIGGER IF EXISTS audit_trigger ON \"$SAFE_SCHEMA\".\"$SAFE_TABLE\";
CREATE TRIGGER audit_trigger
    AFTER INSERT OR UPDATE OR DELETE ON \"$SAFE_SCHEMA\".\"$SAFE_TABLE\"
    FOR EACH ROW EXECUTE FUNCTION audit.log_changes();
DROP TRIGGER IF EXISTS audit_trigger_truncate ON \"$SAFE_SCHEMA\".\"$SAFE_TABLE\";
CREATE TRIGGER audit_trigger_truncate
    AFTER TRUNCATE ON \"$SAFE_SCHEMA\".\"$SAFE_TABLE\"
    FOR EACH STATEMENT EXECUTE FUNCTION audit.log_changes();
COMMIT;"
echo "Audit trigger enabled on $SCHEMA_NAME.$TABLE_NAME."
;;

disable)
TABLE="${3:-}"
if [ -z "$TABLE" ]; then
    echo "Usage: $0 disable <database> <schema.table>"
    exit 1
fi
validate_name "$DB"

SCHEMA_NAME="${TABLE%%.*}"
TABLE_NAME="${TABLE#*.}"
if [ "$SCHEMA_NAME" = "$TABLE_NAME" ]; then
    SCHEMA_NAME="public"
fi
case "$TABLE_NAME" in
    *.*) echo "ERROR: Invalid table reference '$TABLE'. Use schema.table format."; exit 1 ;;
esac
validate_name "$SCHEMA_NAME"
validate_name "$TABLE_NAME"

SAFE_SCHEMA=$(sql_ident "$SCHEMA_NAME")
SAFE_TABLE=$(sql_ident "$TABLE_NAME")

echo "Disabling audit trigger on $SCHEMA_NAME.$TABLE_NAME..."
psql_cmd "$DB" "
BEGIN;
DROP TRIGGER IF EXISTS audit_trigger ON \"$SAFE_SCHEMA\".\"$SAFE_TABLE\";
DROP TRIGGER IF EXISTS audit_trigger_truncate ON \"$SAFE_SCHEMA\".\"$SAFE_TABLE\";
COMMIT;"
echo "Audit trigger disabled."
;;

tables)
validate_name "$DB"
echo "
══════════════════════════════════════════════════════════════
         Audited Tables (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "
SELECT
    event_object_schema AS schema,
    event_object_table AS table_name,
    string_agg(DISTINCT event_manipulation, ', ' ORDER BY event_manipulation) AS events
FROM information_schema.triggers
WHERE trigger_name IN ('audit_trigger', 'audit_trigger_truncate')
GROUP BY event_object_schema, event_object_table
ORDER BY event_object_schema, event_object_table;"
;;

log)
validate_name "$DB"
LIMIT="${3:-50}"
is_int "$LIMIT" || { echo "ERROR: Limit must be a positive integer."; exit 1; }
echo "
══════════════════════════════════════════════════════════════
      Recent Audit Log (Database: $DB, Last $LIMIT)
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "
SELECT
    id,
    action_stamp::timestamp(0) AS time,
    session_user_name AS \"user\",
    schema_name || '.' || table_name AS \"table\",
    action,
    CASE
        WHEN action = 'UPDATE' THEN left(changed_fields::text, 80)
        WHEN action = 'DELETE' THEN left(old_data::text, 80)
        WHEN action = 'INSERT' THEN left(new_data::text, 80)
        ELSE ''
    END AS data_summary
FROM audit.logged_actions
ORDER BY id DESC
LIMIT $LIMIT;"
;;

log-table)
TABLE="${3:-}"
if [ -z "$TABLE" ]; then
    echo "Usage: $0 log-table <database> <schema.table> [limit]"
    exit 1
fi
validate_name "$DB"
LIMIT="${4:-50}"
is_int "$LIMIT" || { echo "ERROR: Limit must be a positive integer."; exit 1; }

SCHEMA_NAME="${TABLE%%.*}"
TABLE_NAME="${TABLE#*.}"
if [ "$SCHEMA_NAME" = "$TABLE_NAME" ]; then
    SCHEMA_NAME="public"
fi
validate_name "$SCHEMA_NAME"
validate_name "$TABLE_NAME"

SAFE_SCHEMA=$(sql_escape "$SCHEMA_NAME")
SAFE_TABLE=$(sql_escape "$TABLE_NAME")

echo "
══════════════════════════════════════════════════════════════
  Audit Log for $SCHEMA_NAME.$TABLE_NAME (Last $LIMIT)
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "
SELECT
    id,
    action_stamp::timestamp(0) AS time,
    session_user_name AS \"user\",
    action,
    CASE
        WHEN action = 'UPDATE' THEN changed_fields::text
        WHEN action = 'DELETE' THEN old_data::text
        WHEN action = 'INSERT' THEN new_data::text
        ELSE ''
    END AS data
FROM audit.logged_actions
WHERE schema_name = '$SAFE_SCHEMA' AND table_name = '$SAFE_TABLE'
ORDER BY id DESC
LIMIT $LIMIT;"
;;

stats)
validate_name "$DB"
echo "
══════════════════════════════════════════════════════════════
            Audit Statistics (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "
SELECT
    schema_name || '.' || table_name AS \"table\",
    action,
    count(*) AS total,
    min(action_stamp)::timestamp(0) AS oldest,
    max(action_stamp)::timestamp(0) AS newest
FROM audit.logged_actions
GROUP BY schema_name, table_name, action
ORDER BY total DESC;"
;;

purge)
DAYS="${3:-90}"
validate_name "$DB"
is_int "$DAYS" || { echo "ERROR: Days must be a positive integer."; exit 1; }
echo "Purging audit log entries older than $DAYS days from database '$DB'..."
psql_exec "$DB" "DELETE FROM audit.logged_actions WHERE action_stamp < now() - interval '$DAYS days';"
echo "Purge complete."
;;

pgaudit-config)
echo "
══════════════════════════════════════════════════════════════
              pgAudit Configuration
══════════════════════════════════════════════════════════════"
psql_cmd "$POSTGRES_DB" "
SELECT name, setting, short_desc
FROM pg_settings
WHERE name LIKE 'pgaudit.%'
ORDER BY name;"
;;

*)
echo "PostgreSQL Audit Management"
echo ""
echo "Usage: $0 [command] [args]"
echo ""
echo "Session Audit (pgAudit):"
echo "  status [db]                    - Show audit status (default)"
echo "  pgaudit-config                 - Show pgAudit settings"
echo ""
echo "Table-Level Audit Triggers:"
echo "  init <db>                      - Initialize audit schema in database"
echo "  init-all                       - Initialize audit schema in ALL databases"
echo "  enable <db> <schema.table>     - Enable audit trigger on table"
echo "  disable <db> <schema.table>    - Disable audit trigger on table"
echo "  tables <db>                    - List audited tables"
echo ""
echo "Audit Log Queries:"
echo "  log <db> [limit]               - Show recent audit log"
echo "  log-table <db> <table> [limit] - Show audit log for specific table"
echo "  stats <db>                     - Audit statistics by table/action"
echo "  purge <db> [days]              - Purge entries older than N days (default: 90)"
echo ""
echo "Examples:"
echo "  $0 init mydb"
echo "  $0 enable mydb public.users"
echo "  $0 enable mydb public.orders"
echo "  $0 log mydb 20"
echo "  $0 log-table mydb public.users"
echo "  $0 purge mydb 180"
;;
esac
