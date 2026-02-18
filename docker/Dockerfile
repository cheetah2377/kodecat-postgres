# PostgreSQL 17 + PostGIS with embedded management scripts
# This image embeds scripts directly to survive Dokploy redeployments
FROM postgis/postgis:17-3.5-alpine@sha256:57e27aa2ce05a3b5800253bbfd8777e4ab5c938b8a7727b950c11b546289cff9

# Copy initialization scripts (run on first start)
COPY initdb/ /docker-entrypoint-initdb.d/

# Install rclone for S3 backup/restore, pgbackrest for PITR, openssl for SSL certs
RUN apk add --no-cache rclone pgbackrest openssl

# Copy management scripts
COPY scripts/ /scripts/

# Make scripts executable
RUN chmod +x /scripts/*.sh /docker-entrypoint-initdb.d/*.sh 2>/dev/null || true

# Custom entrypoint wrapper: generate SSL certs before PostgreSQL starts
COPY docker/entrypoint-wrapper.sh /usr/local/bin/entrypoint-wrapper.sh
RUN chmod +x /usr/local/bin/entrypoint-wrapper.sh
ENTRYPOINT ["entrypoint-wrapper.sh"]
CMD ["postgres"]
