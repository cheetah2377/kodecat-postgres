#!/bin/sh
# PostgreSQL User Management
# Usage: /scripts/users.sh [list|create|drop|password|grants|grant|revoke]
set -eu
. /scripts/_lib.sh

CMD="${1:-list}"
USER="${2:-}"
ARG3="${3:-}"
ARG4="${4:-}"

psql_cmd() { psql -U "$POSTGRES_USER" -d postgres -c "$1"; }
psql_exec() { psql -U "$POSTGRES_USER" -d postgres -t -A -c "$1"; }

# Generate random password
gen_password() {
    tr -dc 'a-zA-Z0-9' < /dev/urandom | fold -w 24 | head -n 1
}

case "$CMD" in
list)
echo "
══════════════════════════════════════════════════════════════
                    Database Users
══════════════════════════════════════════════════════════════"
psql_cmd "SELECT
    r.rolname AS username,
    r.rolsuper AS superuser,
    r.rolinherit AS inherit,
    r.rolcreaterole AS createrole,
    r.rolcreatedb AS createdb,
    r.rolcanlogin AS can_login,
    r.rolreplication AS replication,
    r.rolconnlimit AS conn_limit,
    COALESCE(array_agg(m.rolname) FILTER (WHERE m.rolname IS NOT NULL), '{}') AS member_of
FROM pg_roles r
LEFT JOIN pg_auth_members am ON r.oid = am.member
LEFT JOIN pg_roles m ON am.roleid = m.oid
WHERE r.rolname NOT LIKE 'pg_%'
GROUP BY r.rolname, r.rolsuper, r.rolinherit, r.rolcreaterole, r.rolcreatedb, r.rolcanlogin, r.rolreplication, r.rolconnlimit
ORDER BY r.rolname;"
;;

create)
if [ -z "$USER" ]; then
    echo "Usage: $0 create <username> [password]"
    exit 1
fi
validate_name "$USER"
PASSWORD="${ARG3:-$(gen_password)}"
SAFE_PASS=$(sql_escape "$PASSWORD")
echo "Creating user '$USER'..."
psql_exec "CREATE ROLE \"$USER\" WITH LOGIN PASSWORD '$SAFE_PASS';"
echo ""
echo "User created successfully!"
echo "═══════════════════════════════════════"
echo "Username: $USER"
echo "Password: $PASSWORD"
echo "═══════════════════════════════════════"
;;

create-super)
if [ -z "$USER" ]; then
    echo "Usage: $0 create-super <username> [password]"
    exit 1
fi
validate_name "$USER"
PASSWORD="${ARG3:-$(gen_password)}"
SAFE_PASS=$(sql_escape "$PASSWORD")
echo "Creating superuser '$USER'..."
psql_exec "CREATE ROLE \"$USER\" WITH LOGIN PASSWORD '$SAFE_PASS' SUPERUSER CREATEDB CREATEROLE;"
echo ""
echo "Superuser created successfully!"
echo "═══════════════════════════════════════"
echo "Username: $USER"
echo "Password: $PASSWORD"
echo "═══════════════════════════════════════"
;;

drop)
if [ -z "$USER" ]; then
    echo "Usage: $0 drop <username>"
    exit 1
fi
validate_name "$USER"
if [ "$USER" = "postgres" ] || [ "$USER" = "$POSTGRES_USER" ]; then
    echo "ERROR: Cannot drop system user."
    exit 1
fi
echo "WARNING: This will permanently delete user '$USER'!"
echo "Type 'yes' to confirm:"
read -r CONFIRM
if [ "$CONFIRM" = "yes" ]; then
    psql_exec "DROP ROLE \"$USER\";"
    echo "User '$USER' dropped."
else
    echo "Cancelled."
fi
;;

password)
if [ -z "$USER" ]; then
    echo "Usage: $0 password <username> [new_password]"
    exit 1
fi
validate_name "$USER"
PASSWORD="${ARG3:-$(gen_password)}"
SAFE_PASS=$(sql_escape "$PASSWORD")
psql_exec "ALTER ROLE \"$USER\" WITH PASSWORD '$SAFE_PASS';"
echo ""
echo "Password updated!"
echo "═══════════════════════════════════════"
echo "Username: $USER"
echo "Password: $PASSWORD"
echo "═══════════════════════════════════════"
;;

grants)
if [ -z "$USER" ]; then
    echo "Usage: $0 grants <username>"
    exit 1
fi
validate_name "$USER"
echo "
══════════════════════════════════════════════════════════════
           Grants for User: $USER
══════════════════════════════════════════════════════════════"
SAFE_USER=$(sql_escape "$USER")
echo ">> Database Privileges"
psql_cmd "SELECT
    datname AS database,
    has_database_privilege('$SAFE_USER', datname, 'CONNECT') AS connect,
    has_database_privilege('$SAFE_USER', datname, 'CREATE') AS create,
    has_database_privilege('$SAFE_USER', datname, 'TEMP') AS temp
FROM pg_database
WHERE datname NOT LIKE 'template%';"

echo ">> Role Memberships"
psql_cmd "SELECT
    r.rolname AS role,
    m.admin_option AS with_admin
FROM pg_auth_members am
JOIN pg_roles r ON am.roleid = r.oid
JOIN pg_roles m ON am.member = m.oid
WHERE m.rolname = '$SAFE_USER';"
;;

grant)
if [ -z "$USER" ] || [ -z "$ARG3" ]; then
    echo "Usage: $0 grant <username> <database> [privilege]"
    echo "Privileges: ALL, CONNECT, CREATE, TEMP (default: ALL)"
    exit 1
fi
validate_name "$USER"
validate_name "$ARG3"
PRIV="${ARG4:-ALL}"
case "$PRIV" in ALL|CONNECT|CREATE|TEMP) ;; *) echo "ERROR: Invalid privilege '$PRIV'. Must be ALL, CONNECT, CREATE, or TEMP."; exit 1 ;; esac
echo "Granting $PRIV on database '$ARG3' to user '$USER'..."
psql_exec "GRANT $PRIV ON DATABASE \"$ARG3\" TO \"$USER\";"
echo "Granted."
;;

revoke)
if [ -z "$USER" ] || [ -z "$ARG3" ]; then
    echo "Usage: $0 revoke <username> <database> [privilege]"
    exit 1
fi
validate_name "$USER"
validate_name "$ARG3"
PRIV="${ARG4:-ALL}"
case "$PRIV" in ALL|CONNECT|CREATE|TEMP) ;; *) echo "ERROR: Invalid privilege '$PRIV'. Must be ALL, CONNECT, CREATE, or TEMP."; exit 1 ;; esac
echo "Revoking $PRIV on database '$ARG3' from user '$USER'..."
psql_exec "REVOKE $PRIV ON DATABASE \"$ARG3\" FROM \"$USER\";"
echo "Revoked."
;;

activity)
if [ -z "$USER" ]; then
    echo "Usage: $0 activity <username>"
    exit 1
fi
validate_name "$USER"
echo "
══════════════════════════════════════════════════════════════
           Activity for User: $USER
══════════════════════════════════════════════════════════════"
SAFE_USER=$(sql_escape "$USER")
psql_cmd "SELECT
    pid,
    datname AS database,
    state,
    EXTRACT(EPOCH FROM (now()-backend_start))::int AS conn_secs,
    LEFT(query, 60) AS query
FROM pg_stat_activity
WHERE usename = '$SAFE_USER'
ORDER BY backend_start;"
;;

*)
echo "Usage: $0 [command] [args]"
echo ""
echo "Commands:"
echo "  list                    - List all users (default)"
echo "  create <user> [pass]    - Create user with login"
echo "  create-super <user>     - Create superuser"
echo "  drop <user>             - Drop user (with confirmation)"
echo "  password <user> [pass]  - Reset password"
echo "  grants <user>           - Show user's privileges"
echo "  grant <user> <db>       - Grant ALL on database"
echo "  revoke <user> <db>      - Revoke ALL from database"
echo "  activity <user>         - Show user's connections"
;;
esac
