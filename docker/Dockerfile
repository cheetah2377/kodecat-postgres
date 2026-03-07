# PostgreSQL 16 + PostGIS with embedded management scripts
# This image embeds scripts directly to survive Dokploy redeployments
FROM postgis/postgis:16-3.5-alpine@sha256:9934abcf79d3d3296bf58572bab44b154743d3d29108d7815e609af35296db63

# Copy initialization scripts (run on first start)
COPY initdb/ /docker-entrypoint-initdb.d/

# Install rclone for S3 backup/restore, pgbackrest for PITR, openssl for SSL certs
# Build pgAudit from source (no Alpine package available)
RUN apk add --no-cache rclone pgbackrest openssl && \
    apk add --no-cache --virtual .build-deps git make gcc musl-dev clang19 llvm19-dev postgresql16-dev krb5-dev && \
    git clone --branch 16.1 --depth 1 https://github.com/pgaudit/pgaudit.git /tmp/pgaudit && \
    cd /tmp/pgaudit && \
    make install USE_PGXS=1 PG_CONFIG=/usr/local/bin/pg_config && \
    apk del .build-deps && \
    rm -rf /tmp/pgaudit

# Create log directory outside PGDATA (owned by postgres user)
RUN mkdir -p /var/log/postgresql && chown postgres:postgres /var/log/postgresql

# Copy management scripts
COPY scripts/ /scripts/

# Make scripts executable
RUN chmod +x /scripts/*.sh /docker-entrypoint-initdb.d/*.sh 2>/dev/null || true

# Custom entrypoint wrapper: generate SSL certs before PostgreSQL starts
COPY docker/entrypoint-wrapper.sh /usr/local/bin/entrypoint-wrapper.sh
RUN chmod +x /usr/local/bin/entrypoint-wrapper.sh
ENTRYPOINT ["entrypoint-wrapper.sh"]
CMD ["postgres"]
