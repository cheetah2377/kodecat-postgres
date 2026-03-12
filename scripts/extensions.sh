#!/bin/sh
# PostgreSQL Extension Management
# Usage: /scripts/extensions.sh [list|install|install-all] [database]
set -eu
. /scripts/_lib.sh

CMD="${1:-list}"
DB="${2:-$POSTGRES_DB}"

psql_cmd() { psql -U "$POSTGRES_USER" -d "$1" -c "$2"; }
psql_exec() { psql -U "$POSTGRES_USER" -d "$1" -t -A -c "$2"; }

# Standard extensions to install
EXTENSIONS="postgis postgis_topology pg_stat_statements pg_buffercache pgaudit pgroonga pg_trgm unaccent fuzzystrmatch btree_gin btree_gist uuid-ossp pgcrypto citext"

case "$CMD" in
list)
echo "
══════════════════════════════════════════════════════════════
         Installed Extensions (Database: $DB)
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "SELECT
    extname AS extension,
    extversion AS version,
    n.nspname AS schema
FROM pg_extension e
JOIN pg_namespace n ON e.extnamespace = n.oid
ORDER BY extname;"
;;

available)
echo "
══════════════════════════════════════════════════════════════
              Available Extensions
══════════════════════════════════════════════════════════════"
psql_cmd "$DB" "SELECT
    name,
    default_version AS version,
    comment
FROM pg_available_extensions
WHERE installed_version IS NULL
ORDER BY name
LIMIT 30;"
;;

install)
EXT="${2:-}"
TARGET_DB="${3:-$POSTGRES_DB}"
if [ -z "$EXT" ]; then
    echo "Usage: $0 install <extension> [database]"
    exit 1
fi
validate_name "$EXT"
validate_name "$TARGET_DB"
echo "Installing extension '$EXT' in database '$TARGET_DB'..."
psql_exec "$TARGET_DB" "CREATE EXTENSION IF NOT EXISTS \"$EXT\";"
echo "Extension '$EXT' installed."
;;

install-all)
TARGET_DB="${2:-$POSTGRES_DB}"
validate_name "$TARGET_DB"
echo "
══════════════════════════════════════════════════════════════
    Installing Standard Extensions in: $TARGET_DB
══════════════════════════════════════════════════════════════"
for ext in $EXTENSIONS; do
    printf '%s' "  Installing $ext... "
    psql_exec "$TARGET_DB" "CREATE EXTENSION IF NOT EXISTS \"$ext\";" 2>/dev/null && echo "OK" || echo "SKIP"
done
echo ""
echo "Done. Run '$0 list $TARGET_DB' to verify."
;;

install-all-databases)
echo "
══════════════════════════════════════════════════════════════
    Installing Extensions in ALL Databases
══════════════════════════════════════════════════════════════"
DATABASES=$(psql_exec postgres "SELECT datname FROM pg_database WHERE datname NOT LIKE 'template%' AND datallowconn = true;")
for db in $DATABASES; do
    echo ""
    echo ">> Database: $db"
    for ext in $EXTENSIONS; do
        printf '%s' "   $ext... "
        psql_exec "$db" "CREATE EXTENSION IF NOT EXISTS \"$ext\";" 2>/dev/null && echo "OK" || echo "SKIP"
    done
done
echo ""
echo "Done."
;;

check)
echo "
══════════════════════════════════════════════════════════════
      Extension Status (Database: $DB)
══════════════════════════════════════════════════════════════"
echo ""
echo "Standard extensions:"
for ext in $EXTENSIONS; do
    SAFE_EXT=$(sql_escape "$ext")
    INSTALLED=$(psql_exec "$DB" "SELECT EXISTS(SELECT 1 FROM pg_extension WHERE extname='$SAFE_EXT');" 2>/dev/null || echo "f")
    if [ "$INSTALLED" = "t" ]; then
        VERSION=$(psql_exec "$DB" "SELECT extversion FROM pg_extension WHERE extname='$SAFE_EXT';")
        echo "  [x] $ext (v$VERSION)"
    else
        echo "  [ ] $ext"
    fi
done
;;

*)
echo "PostgreSQL Extension Management"
echo ""
echo "Usage: $0 [command] [args]"
echo ""
echo "Commands:"
echo "  list [db]              - List installed extensions (default)"
echo "  available              - List available extensions"
echo "  check [db]             - Check standard extensions status"
echo "  install <ext> [db]     - Install single extension"
echo "  install-all [db]       - Install all standard extensions"
echo "  install-all-databases  - Install extensions in ALL databases"
echo ""
echo "Standard extensions:"
echo "  $EXTENSIONS"
;;
esac
