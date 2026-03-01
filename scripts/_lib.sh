#!/bin/sh
# =============================================================================
# Shared helper library for PostgreSQL management scripts
# =============================================================================
# Source this file at the top of each script:
#   . /scripts/_lib.sh
# =============================================================================

# Escape value for SQL string literal (doubles single quotes)
# Usage: psql -c "SELECT '$(sql_escape "$VALUE")';"
sql_escape() { printf '%s' "$1" | sed "s/'/''/g"; }

# Escape value for SQL identifier (doubles double quotes)
# Usage: psql -c "CREATE DATABASE \"$(sql_ident "$VALUE")\";"
sql_ident() { printf '%s' "$1" | sed 's/"/""/g'; }

# Validate that a value is a positive integer (for PIDs, thresholds)
# Usage: is_int "$PID" || { echo "Invalid PID"; exit 1; }
is_int() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# Validate that a name is safe for use as a database/role identifier
# Only allows alphanumeric, underscore, hyphen, and dot
# Usage: validate_name "$DB_NAME"
validate_name() {
    case "$1" in
        "") echo "ERROR: Name cannot be empty."; exit 1 ;;
        *[!a-zA-Z0-9_.-]*) echo "ERROR: Invalid name '$1'. Only alphanumeric, underscore, hyphen, and dot allowed."; exit 1 ;;
    esac
}
