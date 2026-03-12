-- =============================================================================
-- PostgreSQL Extensions - Auto-enabled on database creation
-- =============================================================================
-- This script runs automatically when the database is first initialized.
-- Extensions are created in the default database (POSTGRES_DB).
-- =============================================================================

-- PostGIS (spatial/geo features)
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS postgis_topology;

-- Performance Monitoring
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
CREATE EXTENSION IF NOT EXISTS pg_buffercache;

-- Text Search
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE EXTENSION IF NOT EXISTS unaccent;
CREATE EXTENSION IF NOT EXISTS fuzzystrmatch;

-- Indexing Performance
CREATE EXTENSION IF NOT EXISTS btree_gin;
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Audit Logging
CREATE EXTENSION IF NOT EXISTS pgaudit;

-- Full-Text Search (Groonga-based, used by Zulip)
CREATE EXTENSION IF NOT EXISTS pgroonga;

-- Utility
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS citext;

-- Verify extensions are installed
DO $$
BEGIN
    RAISE NOTICE 'PostgreSQL extensions installed successfully:';
    RAISE NOTICE '  - postgis (spatial/geo features)';
    RAISE NOTICE '  - postgis_topology (topology support)';
    RAISE NOTICE '  - pg_stat_statements (query monitoring)';
    RAISE NOTICE '  - pg_buffercache (cache monitoring)';
    RAISE NOTICE '  - pgaudit (audit logging)';
    RAISE NOTICE '  - pg_trgm (trigram text search)';
    RAISE NOTICE '  - unaccent (accent-insensitive search)';
    RAISE NOTICE '  - fuzzystrmatch (fuzzy string matching)';
    RAISE NOTICE '  - btree_gin (GIN index support)';
    RAISE NOTICE '  - btree_gist (GiST index support)';
    RAISE NOTICE '  - uuid-ossp (UUID generation)';
    RAISE NOTICE '  - pgcrypto (cryptographic functions)';
    RAISE NOTICE '  - pgroonga (full-text search via Groonga)';
    RAISE NOTICE '  - citext (case-insensitive text)';
END $$;
