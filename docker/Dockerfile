# PostgreSQL + PostGIS with embedded management scripts
# Version is configurable via PG_VERSION build arg (default: 16)
# This image embeds scripts directly to survive Dokploy redeployments
ARG PG_VERSION=16
ARG POSTGIS_VERSION=3.5
FROM postgis/postgis:${PG_VERSION}-${POSTGIS_VERSION}-alpine

# Re-declare ARGs after FROM (Docker resets them after each FROM stage).
# PGAUDIT_VERSION major must match PG_VERSION (e.g., PG 17 -> 17.x).
ARG PG_VERSION=16
ARG PGAUDIT_VERSION=16.1

# Copy initialization scripts (run on first start)
COPY initdb/ /docker-entrypoint-initdb.d/

# Install rclone for S3 backup/restore, pgbackrest for PITR, openssl for SSL certs
# Build pgAudit from source (no Alpine package for custom PG build)
RUN apk add --no-cache rclone pgbackrest openssl && \
    apk add --no-cache --virtual .build-deps \
        git make gcc musl-dev \
        clang llvm llvm-dev postgresql${PG_VERSION}-dev krb5-dev && \
    # PostGIS base image has /usr/lib/llvm19/lib but no bin/.
    # Alpine 3.22 ships LLVM 20. Symlink so pgxs finds llvm-lto.
    if [ -d /usr/lib/llvm20/bin ] && [ ! -d /usr/lib/llvm19/bin ]; then \
        ln -s /usr/lib/llvm20/bin /usr/lib/llvm19/bin; \
    fi && \
    if [ ! -f /usr/bin/clang-19 ] && [ -f /usr/bin/clang ]; then \
        ln -s /usr/bin/clang /usr/bin/clang-19; \
    fi && \
    # --- pgAudit ---
    git clone --branch ${PGAUDIT_VERSION} --depth 1 https://github.com/pgaudit/pgaudit.git /tmp/pgaudit && \
    cd /tmp/pgaudit && \
    make install USE_PGXS=1 PG_CONFIG=/usr/local/bin/pg_config && \
    # --- Cleanup ---
    apk del .build-deps && \
    rm -rf /tmp/pgaudit

# Create log directory outside PGDATA (owned by postgres user)
RUN mkdir -p /var/log/postgresql && chown postgres:postgres /var/log/postgresql

# Hunspell dictionaries for full-text search (required by Zulip)
COPY docker/tsearch_data/ /usr/local/share/postgresql/tsearch_data/

# Copy management scripts
COPY scripts/ /scripts/

# Make scripts executable
RUN chmod +x /scripts/*.sh /docker-entrypoint-initdb.d/*.sh 2>/dev/null || true

# Custom entrypoint wrapper: generate SSL certs before PostgreSQL starts
COPY docker/entrypoint-wrapper.sh /usr/local/bin/entrypoint-wrapper.sh
RUN chmod +x /usr/local/bin/entrypoint-wrapper.sh
ENTRYPOINT ["entrypoint-wrapper.sh"]
CMD ["postgres"]
