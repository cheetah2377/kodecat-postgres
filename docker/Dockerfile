# PostgreSQL + PostGIS with embedded management scripts
# Version is configurable via PG_VERSION build arg (default: 16)
# This image embeds scripts directly to survive Dokploy redeployments
ARG PG_VERSION=16
ARG POSTGIS_VERSION=3.5
FROM postgis/postgis:${PG_VERSION}-${POSTGIS_VERSION}-alpine

# Re-declare ARGs after FROM (Docker resets them after each FROM stage).
# POSTGIS_VERSION is not re-declared because it is only used in the FROM line above.
# PGAUDIT_VERSION major must match PG_VERSION (e.g., PG 17 -> 17.x).
ARG PG_VERSION=16
ARG PGAUDIT_VERSION=16.1

# Copy initialization scripts (run on first start)
COPY initdb/ /docker-entrypoint-initdb.d/

# Install rclone for S3 backup/restore, pgbackrest for PITR, openssl for SSL certs
# Build pgAudit + PGroonga from source (no Alpine packages for custom PG)
RUN apk add --no-cache rclone pgbackrest openssl && \
    apk add --no-cache --virtual .build-deps \
        git make gcc g++ musl-dev cmake ninja \
        clang llvm llvm-dev postgresql${PG_VERSION}-dev krb5-dev \
        zlib-dev lz4-dev && \
    apk add --no-cache lz4-libs && \
    # PostGIS base image was built with LLVM 19 and hardcodes /usr/lib/llvm19/
    # Alpine 3.22 ships LLVM 20. Symlink so pgxs finds the right tools.
    LLVM_CURRENT=$(ls -d /usr/lib/llvm* 2>/dev/null | head -1) && \
    if [ -n "$LLVM_CURRENT" ] && [ ! -d /usr/lib/llvm19 ]; then \
        ln -s "$LLVM_CURRENT" /usr/lib/llvm19; \
    fi && \
    if [ ! -f /usr/bin/clang-19 ] && [ -f /usr/bin/clang ]; then \
        ln -s /usr/bin/clang /usr/bin/clang-19; \
    fi && \
    # --- pgAudit ---
    git clone --branch ${PGAUDIT_VERSION} --depth 1 https://github.com/pgaudit/pgaudit.git /tmp/pgaudit && \
    cd /tmp/pgaudit && \
    make install USE_PGXS=1 PG_CONFIG=/usr/local/bin/pg_config && \
    # --- Groonga (search engine library for PGroonga) ---
    git clone --branch v16.0.1 --depth 1 https://github.com/groonga/groonga.git /tmp/groonga && \
    cd /tmp/groonga && \
    git submodule update --init --recursive && \
    cmake -S . -B build \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_BUILD_TYPE=Release \
        -DGRN_WITH_MRUBY=OFF \
        -DGRN_WITH_APACHE_ARROW=OFF \
        -DGRN_WITH_MECAB=OFF \
        -G Ninja && \
    cmake --build build && \
    cmake --install build && \
    # --- PGroonga (PostgreSQL full-text search via Groonga) ---
    git clone --branch 4.0.5 --depth 1 --recurse-submodules https://github.com/pgroonga/pgroonga.git /tmp/pgroonga && \
    cd /tmp/pgroonga && \
    make PG_CONFIG=/usr/local/bin/pg_config && \
    make install PG_CONFIG=/usr/local/bin/pg_config && \
    # --- Cleanup build deps ---
    apk del .build-deps && \
    rm -rf /tmp/pgaudit /tmp/groonga /tmp/pgroonga

# Create log directory outside PGDATA (owned by postgres user)
RUN mkdir -p /var/log/postgresql && chown postgres:postgres /var/log/postgresql

# Hunspell dictionaries for full-text search (required by Zulip)
# en_us.dict/affix = English US hunspell dictionary (LibreOffice/SCOWL)
# zulip_english.stop = Zulip custom stop words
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
