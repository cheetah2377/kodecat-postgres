# kodemeio-postgres

## Project Overview

Production-ready PostgreSQL + PostGIS Docker setup for Kodemeio platform. PostgreSQL version is configurable via `PG_VERSION` env var (default: 16, supports 16+). Deployed via Dokploy with PgBouncer connection pooling and Prometheus metrics exporter.

## Architecture

- **PostgreSQL** (version configurable via `PG_VERSION`) with PostGIS (Alpine-based)
- **PgBouncer** for transaction-level connection pooling (AUTH_DBNAME=postgres for admin console)
- **postgres-exporter** for Prometheus metrics
- Custom Docker image embeds all scripts (survives Dokploy redeployments)
- SCRAM-SHA-256 authentication
- SSL/TLS with auto-generated RSA-4096 self-signed certs (with SANs)

## Security Hardening

- All scripts use `set -eu` (exit on error + unbound variable detection)
- All positional parameters use `${N:-}` defaults to prevent `set -eu` crashes
- SQL injection prevention: `sql_escape()` for values, `sql_ident()` for identifiers, `validate_name()` for all CLI args (defined in `_lib.sh`)
- `log_statement=ddl` (not `mod`) to avoid logging password hashes
- pgAudit extension for session-level audit logging (DDL + role changes)
- `pgaudit.log_parameter=off` to prevent sensitive parameter leakage
- Table-level audit triggers via `audit.logged_actions` (JSONB old/new values)
- CSV log output for structured log collection (`/var/log/postgresql/`)
- Audit schema protected: REVOKE ALL FROM PUBLIC on audit tables
- Replication restricted to RFC1918 private networks (not `all`)
- App user has LOGIN only (no CREATEDB privilege)
- PGPASSWORD not exposed as container environment variable
- PITR backups encrypted at rest (AES-256-CBC via pgBackRest)
- S3 credentials passed via rclone environment variables (not visible in `ps`)
- pg_restore exit codes properly checked (fatal vs warning)
- Init scripts warn loudly if passwords use insecure defaults
- PgBouncer auth functions use `pg_authid` with `SECURITY DEFINER SET search_path = pg_catalog, pg_temp`

## Key Directories

- `docker/` - Dockerfile and entrypoint wrapper for custom PostgreSQL image
- `initdb/` - Init scripts run on first database creation (00-04, ordered)
- `scripts/` - 24 management CLI scripts embedded at `/scripts/` in container

## Environment Variables

- `PG_VERSION` - PostgreSQL major version (default: `16`)
- `POSTGIS_VERSION` - PostGIS version (default: `3.5`)
- `PGAUDIT_VERSION` - pgAudit release tag (default: `16.1`)
- `APP_DB_USER` / `APP_DB_PASSWORD` - Application database user (default: `app`)
- `POSTGRES_USER` / `POSTGRES_PASSWORD` - Superuser credentials
- `REPLICATION_PASSWORD` - Streaming replication user password
- `PGBOUNCER_PASSWORD` - PgBouncer auth user password
- `S3_*` variables for backup/PITR to S3
- `PITR_ENABLED` - Enable WAL archiving via pgBackRest (default: false)
- `PITR_CIPHER_TYPE` - Encryption type (default: aes-256-cbc)
- `PITR_CIPHER_PASS` - Encryption passphrase (required when PITR enabled)
- `BACKUP_ENABLED` - Enable automated backup scheduler (default: false)

## Docker Compose Files

- `docker-compose.yml` - Local development
- `docker-compose.build.yml` - Build locally (identical to prod but with `build:`)
- `docker-compose.prod.yml` - Standard production deployment (3 services)
- `docker-compose.replica.yml` - Read replica on separate server

## Environment Files

- `.env.example` - Template with all variables documented
- `.env.prod` - Production (16GB+ RAM server) - **NOT committed to git**
- `.env.staging` - Staging template (4 CPU / 8GB RAM, placeholder credentials)
- `.env.prod.replica` - Production replica template (ports 5433/6433/9188)
- `.env.staging.replica` - Staging replica template (ports 5433/6433/9188)

## Scripts Convention

All scripts in `scripts/` follow the pattern:
```
/scripts/<name>.sh [command] [args]
```

Scripts source `_lib.sh` for shared helpers (`sql_escape`, `sql_ident`, `is_int`, `validate_name`).

All positional parameters use `${N:-}` or `${N:-default}` patterns to be safe under `set -eu`.

See [SCRIPTS.md](SCRIPTS.md) for a quick reference of all scripts and commands.

## Entrypoint

`docker/entrypoint-wrapper.sh` runs before PostgreSQL starts:
1. Generates self-signed SSL certs (if none exist)
2. Generates pgBackRest config (if PITR enabled)
3. Starts backup scheduler (if BACKUP_ENABLED=true)
4. Delegates to official PostgreSQL entrypoint

Uses `set -eu` and shows warnings on failure (does not block PostgreSQL startup).

## Audit Logging

- **pgAudit** provides session-level audit via PostgreSQL log (DDL, role changes)
- **audit.logged_actions** provides row-level change tracking (INSERT/UPDATE/DELETE)
- CSV logs at `/var/log/postgresql/` for structured log shipping (Promtail/Filebeat)
- Use `/scripts/audit.sh` for all audit management

## Common Operations

```bash
CONTAINER=$(docker ps --format '{{.Names}}' | grep postgres | head -1)

# Health check
docker exec $CONTAINER /scripts/health.sh

# Dashboard
docker exec $CONTAINER /scripts/dashboard.sh --watch

# Database management
docker exec $CONTAINER /scripts/db.sh list
docker exec $CONTAINER /scripts/db.sh create mydb

# User management
docker exec $CONTAINER /scripts/users.sh list
docker exec $CONTAINER /scripts/users.sh create myuser

# Backup/Restore
docker exec $CONTAINER /scripts/backup.sh dump mydb /tmp/mydb.dump
docker exec $CONTAINER /scripts/s3.sh backup mydb

# Manual init (if initdb was skipped due to existing volume)
docker exec $CONTAINER /scripts/init.sh
```

## Important Notes

- Default app user is `app` (not `odoo`) - configured via `APP_DB_USER` env var
- `APP_DB_USER` must be forwarded to the container in docker-compose environment block
- App user has LOGIN only - grant CREATEDB manually if needed
- PgBouncer connects on port 6432, PostgreSQL on 5432
- PgBouncer requires `AUTH_DBNAME: postgres` for admin console access
- All scripts use `/bin/sh` (POSIX shell) with `set -eu` for Alpine compatibility
- No `echo -e` or `local` keyword (POSIX compliance)
- Named volume `postgres-data` persists database data
- Network: `dokploy-network` (external)
- Replica compose uses `sh` (not `bash`) since Alpine has no bash
- Init scripts only run on first database creation; use `/scripts/init.sh` for existing volumes

## CLI Tool: kctl-pg

Remote PostgreSQL management CLI via SSH tunnel + psycopg3. Located at `cli/`.

```bash
cd cli && uv run kctl-pg <command>
```

Config stored at `~/.config/kodemeio/config.yaml` under `profiles.<name>.postgres` (SERVICE_KEY = "postgres").

### Command Groups

| Group | Commands |
|---|---|
| `config` | init, add, use, remove, show, set, profiles, current, test |
| `db` | list, create, drop, size, info, rename, copy, owner |
| `users` | list, create, drop, password, get, grant, revoke, alter, grant-db, grant-schema, grant-table, default-privileges |
| `health` | *(callback)* connectivity, version, uptime, connections, replication |
| `dashboard` | *(callback)* databases, sizes, connections, long-running queries |
| `query` | *(callback)* ad-hoc SQL execution (any database) |
| `activity` | list connections, kill backends, locks |
| `backup` | dump (pg_dump via SSH), restore (pg_restore via SSH), list |
| `extensions` | list, install, uninstall |
| `maintenance` | vacuum, analyze, reindex, autovacuum, freeze, cluster, checkpoint, frozen-xid |
| `performance` | overview, slow-queries, cache, explain, settings, temp-files, progress |
| `pg-config` | show, get, set, reset, reload, diff |
| `replication` | status, lag, slots, create-slot, drop-slot, publications, subscriptions, promote, senders, receiver |
| `security` | ssl, hba-rules, privileges, rls, rls-policies, superuser-audit, password-check |
| `stats` | tables, indexes, bgwriter, replication, wal, io, database |
| `tables` | list, describe, size, partitions, constraints, triggers, dependencies, toast, sequences |
| `indexes` | list, bloat, duplicate, invalid, missing, create-concurrently, reindex-concurrently |
| `schemas` | list, create, drop, size |
| `pgbouncer` | status, pools, clients, servers, databases, stats, reload, pause, resume |
| `lint` | schema, indexes, permissions, all (--strict for CI exit codes) |
| `automation` | plan, alerts, report, baseline |
| `dr` | verify-backup, test-failover, capacity-forecast, rpo-rto |
| `pipeline` | gate (CI quality gate: lint+alerts+DR), report (combined report: pretty/json/markdown) |

### Connection Flow

```
kctl-pg → SSH tunnel (sshtunnel) → db.kodeme.io:22 → 127.0.0.1:5432 → Docker → PostgreSQL container
```

### Dependencies

- `psycopg[binary]>=3.2.0` — PostgreSQL driver
- `sshtunnel>=0.4.0` + `paramiko>=3.4,<4` — SSH tunnel
- `typer>=0.15.0` + `rich>=13.9.0` — CLI framework
- `pydantic>=2.10.0` + `pyyaml>=6.0.2` — Config

## Development & CI

- **Makefile targets**: `make up`, `make test`, `make validate`, `make lint`
- `tests/` — Validation and lint tests (uses `sh -n` for POSIX compliance)
- `cli/tests/` — Python pytest tests for kctl-pg CLI (run with `cd cli && uv run --extra dev pytest tests/ -v`)
- `.github/workflows/validate.yml` — CI pipeline (runs on push/PR)
- CI validates: compose files, shell syntax, Dockerfiles (hadolint), secret detection, env completeness
