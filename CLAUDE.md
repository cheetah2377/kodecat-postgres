# kodemeio-postgres

## Project Overview

Production-ready PostgreSQL 17 + PostGIS Docker setup for Kodemeio platform. Deployed via Dokploy with PgBouncer connection pooling and Prometheus metrics exporter.

## Architecture

- **PostgreSQL 17** with PostGIS 3.5 (Alpine-based)
- **PgBouncer** for transaction-level connection pooling
- **postgres-exporter** for Prometheus metrics
- Custom Docker image embeds all scripts (survives Dokploy redeployments)
- SCRAM-SHA-256 authentication

## Key Directories

- `docker/` - Dockerfile for custom PostgreSQL image
- `initdb/` - Init scripts run on first database creation (00-04, ordered)
- `scripts/` - 24 management CLI scripts mounted at `/scripts/` in container

## Environment Variables

- `APP_DB_USER` / `APP_DB_PASSWORD` - Application database user (default: `app`)
- `POSTGRES_USER` / `POSTGRES_PASSWORD` - Superuser credentials
- `REPLICATION_PASSWORD` - Streaming replication user password
- `PGBOUNCER_PASSWORD` - PgBouncer auth user password
- `S3_*` variables for backup/PITR to S3
- `PITR_ENABLED` - Enable WAL archiving via pgBackRest (default: false)

## Docker Compose Files

- `docker-compose.prod.yml` - Standard production deployment (3 services)
- `docker-compose.replica.yml` - Read replica on separate server

## Scripts Convention

All scripts in `scripts/` follow the pattern:
```
/scripts/<name>.sh [command] [args]
```

Scripts source `_lib.sh` for shared helpers (`sql_escape`, `sql_ident`, `is_int`).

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
```

## Important Notes

- Default app user is `app` (not `odoo`) - configured via `APP_DB_USER` env var
- PgBouncer connects on port 6432, PostgreSQL on 5432
- All scripts use `/bin/sh` (POSIX shell) for Alpine compatibility
- Named volume `postgres-data` persists database data
- Network: `dokploy-network` (external)
