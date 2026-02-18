# PostgreSQL 17 + PostGIS with embedded management scripts
# This image embeds scripts directly to survive Dokploy redeployments
FROM postgis/postgis:17-3.5-alpine

# Copy initialization scripts (run on first start)
COPY initdb/ /docker-entrypoint-initdb.d/

# Install rclone for S3 backup/restore and pgbackrest for PITR
RUN apk add --no-cache rclone pgbackrest

# Copy management scripts
COPY scripts/ /scripts/

# Make scripts executable
RUN chmod +x /scripts/*.sh /docker-entrypoint-initdb.d/*.sh 2>/dev/null || true
