#!/bin/sh
# =============================================================================
# Generate pgBackRest config at the default path
# =============================================================================
# Writes /etc/pgbackrest/pgbackrest.conf so that pgbackrest commands
# (including archive_command and restore_command) find the config
# without needing --config.
#
# Called by:
#   - entrypoint-wrapper.sh  (at container startup)
#   - pitr.sh                (before every pgbackrest command)
# =============================================================================
set -eu

if [ "${PITR_ENABLED:-false}" != "true" ]; then
    exit 0
fi

STANZA="main"
PG_DATA="${PGDATA:-/var/lib/postgresql/data/pgdata}"
PGBR_CONF="/etc/pgbackrest/pgbackrest.conf"

CIPHER_TYPE="${PITR_CIPHER_TYPE:-aes-256-cbc}"
CIPHER_PASS="${PITR_CIPHER_PASS:-}"

# Validate required S3 variables
for var in S3_BUCKET S3_ENDPOINT S3_ACCESS_KEY S3_SECRET_KEY; do
    eval val="\${${var}:-}"
    if [ -z "$val" ]; then
        echo "ERROR: $var is required when PITR is enabled but is empty or not set."
        exit 1
    fi
done

mkdir -p /etc/pgbackrest
chown postgres:postgres /etc/pgbackrest 2>/dev/null || true

cat > "$PGBR_CONF" <<EOF
[${STANZA}]
pg1-path=${PG_DATA}

[global]
repo1-type=s3
repo1-s3-bucket=${S3_BUCKET}
repo1-s3-endpoint=${S3_ENDPOINT}
repo1-s3-region=${S3_REGION}
repo1-s3-key=${S3_ACCESS_KEY}
repo1-s3-key-secret=${S3_SECRET_KEY}
repo1-s3-uri-style=path
repo1-path=/pitr
repo1-retention-full=${PITR_RETENTION_FULL:-2}
repo1-retention-diff=${PITR_RETENTION_DIFF:-14}
repo1-cipher-type=${CIPHER_TYPE}
process-max=${PITR_PROCESS_MAX:-2}
compress-type=zst
compress-level=3
log-level-console=info
log-level-file=info
EOF

# Add cipher passphrase if encryption is enabled
if [ "$CIPHER_TYPE" != "none" ]; then
    if [ -z "$CIPHER_PASS" ]; then
        echo "ERROR: PITR_CIPHER_PASS is required when encryption is enabled (PITR_CIPHER_TYPE=$CIPHER_TYPE)."
        echo "Set PITR_CIPHER_PASS in your environment, or set PITR_CIPHER_TYPE=none to disable encryption."
        exit 1
    fi
    echo "repo1-cipher-pass=${CIPHER_PASS}" >> "$PGBR_CONF"
fi

# Secure the config file (contains S3 keys and cipher passphrase)
chmod 600 "$PGBR_CONF"
chown postgres:postgres "$PGBR_CONF" 2>/dev/null || true
