#!/bin/sh
# =============================================================================
# SSL Certificate Setup
# =============================================================================
# Generates self-signed SSL certificates if none exist.
# Called by the entrypoint wrapper before PostgreSQL starts.
#
# To use your own certificates, mount them at:
#   $PGDATA/server.crt
#   $PGDATA/server.key
# =============================================================================
set -eu

PG_DATA="${PGDATA:-/var/lib/postgresql/data/pgdata}"
CERT_FILE="${PG_DATA}/server.crt"
KEY_FILE="${PG_DATA}/server.key"

# Skip if SSL is explicitly disabled
if [ "${POSTGRES_SSL:-on}" = "off" ]; then
    exit 0
fi

# Skip if certs already exist
if [ -f "$CERT_FILE" ] && [ -f "$KEY_FILE" ]; then
    # Ensure correct permissions
    chmod 600 "$KEY_FILE"
    exit 0
fi

# Only generate if data directory exists (PostgreSQL has been initialized)
if [ ! -d "$PG_DATA" ]; then
    exit 0
fi

echo "Generating self-signed SSL certificate..."

openssl req -new -x509 -days 3650 -nodes \
    -newkey rsa:4096 \
    -subj "/CN=postgres/O=kodemeio" \
    -addext "subjectAltName=DNS:postgres,DNS:localhost,IP:127.0.0.1" \
    -keyout "$KEY_FILE" \
    -out "$CERT_FILE" \
    > /dev/null 2>&1

chmod 600 "$KEY_FILE"
chown postgres:postgres "$CERT_FILE" "$KEY_FILE" 2>/dev/null || true

echo "SSL certificate generated (valid for 10 years)."
echo "  Certificate: $CERT_FILE"
echo "  Private key: $KEY_FILE"
