# PostgreSQL 16 + PostGIS with embedded management scripts
# This image embeds scripts directly to survive Dokploy redeployments
FROM postgis/postgis:16-3.5-alpine@sha256:9934abcf79d3d3296bf58572bab44b154743d3d29108d7815e609af35296db63

# Copy initialization scripts (run on first start)
COPY initdb/ /docker-entrypoint-initdb.d/

# Install rclone for S3 backup/restore, pgbackrest for PITR, openssl for SSL certs
# Build pgAudit + PGroonga from source (no Alpine packages for custom PG)
RUN apk add --no-cache rclone pgbackrest openssl && \
    apk add --no-cache --virtual .build-deps \
        git make gcc g++ musl-dev cmake ninja \
        clang19 llvm19-dev postgresql16-dev krb5-dev \
        zlib-dev lz4-dev && \
    apk add --no-cache lz4-libs && \
    # --- pgAudit ---
    git clone --branch 16.1 --depth 1 https://github.com/pgaudit/pgaudit.git /tmp/pgaudit && \
    cd /tmp/pgaudit && \
    make install USE_PGXS=1 PG_CONFIG=/usr/local/bin/pg_config && \
    # --- Groonga (search engine library for PGroonga) ---
    git clone --branch v14.0.9 --depth 1 https://github.com/groonga/groonga.git /tmp/groonga && \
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
    git clone --branch 3.2.3 --depth 1 --recurse-submodules https://github.com/pgroonga/pgroonga.git /tmp/pgroonga && \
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
