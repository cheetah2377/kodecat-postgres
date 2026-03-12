#!/bin/sh
# =============================================================================
# Service Database Provisioning
# =============================================================================
# Auto-creates databases and users for platform services (Authentik, Mattermost,
# Odoo, N8N, Grafana, etc.) from the SERVICE_DATABASES environment variable.
#
# Format: SERVICE_DATABASES="db1:user1:password1,db2:user2:password2"
#
# Example:
#   SERVICE_DATABASES="authentik:authentik:secret1,mattermost:mattermost:secret2"
#
# For each entry:
#   - Creates the role (LOGIN) if it doesn't exist, or updates the password
#   - Creates the database with the role as owner if it doesn't exist
#   - Grants ALL PRIVILEGES on the database to the role
# =============================================================================
set -eu

. /scripts/_lib.sh

SERVICE_DATABASES="${SERVICE_DATABASES:-}"

if [ -z "$SERVICE_DATABASES" ]; then
    echo "SERVICE_DATABASES not set, skipping service database provisioning."
    exit 0
fi

echo ""
echo "══════════════════════════════════════════════════════════════"
echo "          Service Database Provisioning"
echo "══════════════════════════════════════════════════════════════"
echo ""

# Save and restore IFS
OLD_IFS="$IFS"
IFS=","
for entry in $SERVICE_DATABASES; do
    IFS="$OLD_IFS"

    # Parse db:user:password
    db_name=$(echo "$entry" | cut -d: -f1)
    db_user=$(echo "$entry" | cut -d: -f2)
    db_pass=$(echo "$entry" | cut -d: -f3-)

    if [ -z "$db_name" ] || [ -z "$db_user" ] || [ -z "$db_pass" ]; then
        echo "WARNING: Skipping malformed entry '$entry' (expected db:user:password)"
        IFS=","
        continue
    fi

    validate_name "$db_name"
    validate_name "$db_user"
    SAFE_PASS=$(sql_escape "$db_pass")
    SAFE_USER=$(sql_ident "$db_user")
    SAFE_DB=$(sql_ident "$db_name")

    echo ">> Provisioning: database='$db_name' user='$db_user'"

    # Create or update role
    psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres <<SQL
DO \$\$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${SAFE_USER}') THEN
        CREATE ROLE "${SAFE_USER}" WITH LOGIN PASSWORD '${SAFE_PASS}';
        RAISE NOTICE '   Created role: ${SAFE_USER}';
    ELSE
        ALTER ROLE "${SAFE_USER}" WITH PASSWORD '${SAFE_PASS}';
        RAISE NOTICE '   Role ${SAFE_USER} exists, password updated';
    END IF;
END \$\$;
SQL

    # Create database if not exists
    DB_EXISTS=$(psql -U "$POSTGRES_USER" -d postgres -t -A -c \
        "SELECT 1 FROM pg_database WHERE datname = '${SAFE_DB}';" || true)

    if [ "$DB_EXISTS" != "1" ]; then
        psql -U "$POSTGRES_USER" -d postgres -c \
            "CREATE DATABASE \"${SAFE_DB}\" OWNER \"${SAFE_USER}\";"
        echo "   Created database: $db_name (owner: $db_user)"
    else
        # Ensure ownership is correct
        psql -U "$POSTGRES_USER" -d postgres -c \
            "ALTER DATABASE \"${SAFE_DB}\" OWNER TO \"${SAFE_USER}\";"
        echo "   Database $db_name already exists, ownership ensured"
    fi

    # Grant full privileges
    psql -U "$POSTGRES_USER" -d postgres -c \
        "GRANT ALL PRIVILEGES ON DATABASE \"${SAFE_DB}\" TO \"${SAFE_USER}\";"

    # Grant schema public access (required since PG15)
    psql -U "$POSTGRES_USER" -d "$db_name" -c \
        "GRANT ALL ON SCHEMA public TO \"${SAFE_USER}\";" 2>/dev/null || true

    # Create owner schema (some apps like Zulip need schema matching db name)
    psql -U "$POSTGRES_USER" -d "$db_name" -c \
        "CREATE SCHEMA IF NOT EXISTS \"${SAFE_DB}\" AUTHORIZATION \"${SAFE_USER}\";" 2>/dev/null || true

    echo "   Granted ALL PRIVILEGES on $db_name to $db_user"
    echo ""

    IFS=","
done
IFS="$OLD_IFS"

echo "Service database provisioning complete."
