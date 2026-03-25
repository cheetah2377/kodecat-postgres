# kodemeio-postgres

PostgreSQL + PostGIS database service for Kodemeio platform, optimized for production workloads with connection pooling, monitoring, and comprehensive management tools. PostgreSQL version is configurable via `PG_VERSION` environment variable (default: 16, supports 16+).

## Architecture

```
                    ┌─────────────────────────────────────────┐
                    │            Docker Network               │
                    │           (dokploy-network)             │
                    └─────────────────────────────────────────┘
                                      │
        ┌─────────────────────────────┼─────────────────────────────┐
        │                             │                             │
        ▼                             ▼                             ▼
┌───────────────┐           ┌─────────────────┐           ┌─────────────────┐
│   PostgreSQL  │           │    PgBouncer    │           │ postgres-exporter│
│    :5432      │◄──────────│     :6432       │           │     :9187       │
│               │           │  (connection    │           │   (metrics)     │
│  Primary DB   │           │    pooling)     │           │                 │
└───────────────┘           └─────────────────┘           └─────────────────┘
        │
        ▼
┌───────────────┐
│ postgres-data │
│   (volume)    │
└───────────────┘
```

## Deployment Options

| Compose File | Use Case |
|--------------|----------|
| `docker-compose.prod.yml` | Standard PostgreSQL (recommended) |
| `docker-compose.replica.yml` | Read replica on separate server |

## Environment Files

| File | Use Case |
|------|----------|
| `.env.example` | Template with all variables documented |
| `.env.prod` | Production (16GB+ RAM server) |
| `.env.staging` | Staging (4 CPU / 8GB RAM, reduced pools) |
| `.env.prod.replica` | Production read replica |
| `.env.staging.replica` | Staging read replica |

## Quick Start

```bash
# 1. Copy environment file and configure
cp .env.example .env.prod

# 2. Deploy with Docker Compose
docker compose -f docker-compose.prod.yml --env-file .env.prod up -d

# 3. Verify health
CONTAINER=$(docker ps --format '{{.Names}}' | grep postgres | head -1)
docker exec $CONTAINER /scripts/health.sh
```

## Dokploy Setup

### Custom Docker Image

This project uses a custom Dockerfile that embeds all scripts and init files directly into the image. This ensures scripts survive Dokploy redeployments without needing file mounts.

### Volume Backups

Database uses named volume `postgres-data` which supports **Dokploy Volume Backups** to S3. Configure in Dokploy UI under **Backups**.

## Services

| Service | Port | Purpose |
|---------|------|---------|
| PostgreSQL | 5432 | Direct database access (admin, migrations, replication) |
| PgBouncer | 6432 | Connection pooling for applications |
| postgres-exporter | 9187 | Prometheus metrics for monitoring |

## Environment Variables

### Required

| Variable | Description |
|----------|-------------|
| `POSTGRES_PASSWORD` | PostgreSQL superuser password |

### Application User

| Variable | Default | Description |
|----------|---------|-------------|
| `APP_DB_USER` | app | Application database user |
| `APP_DB_PASSWORD` | (required) | Application user password |

### Performance Tuning

| Variable | Default | Description |
|----------|---------|-------------|
| `POSTGRES_MAX_CONNECTIONS` | 400 | Maximum concurrent connections |
| `POSTGRES_SHARED_BUFFERS` | 4GB | Shared memory for caching |
| `POSTGRES_CACHE_SIZE` | 12GB | Effective cache size hint |
| `POSTGRES_WORK_MEM` | 32MB | Memory per sort/hash operation |
| `POSTGRES_MAINTENANCE_WORK_MEM` | 1GB | Memory for maintenance tasks |

### Resource Limits

| Variable | Default | Description |
|----------|---------|-------------|
| `CPU_LIMIT` | 4 | CPU cores for PostgreSQL |
| `MEMORY_LIMIT` | 16G | Memory limit for PostgreSQL |

### Replication

| Variable | Default | Description |
|----------|---------|-------------|
| `REPLICATION_PASSWORD` | (required) | Replication user password |
| `MAX_WAL_SENDERS` | 20 | Max replication connections |
| `MAX_REPLICATION_SLOTS` | 20 | Max replication slots (CDC/replicas) |

### PgBouncer

| Variable | Default | Description |
|----------|---------|-------------|
| `PGBOUNCER_PASSWORD` | (required) | PgBouncer auth user password |
| `PGBOUNCER_POOL_SIZE` | 50 | Connections per database/user pair |
| `PGBOUNCER_MAX_CLIENT_CONN` | 500 | Maximum client connections |

### S3 Backup

| Variable | Description |
|----------|-------------|
| `S3_ACCESS_KEY` | S3 access key |
| `S3_SECRET_KEY` | S3 secret key |
| `S3_BUCKET` | S3 bucket name |
| `S3_ENDPOINT` | S3 endpoint (e.g. nbg1.your-objectstorage.com) |
| `S3_REGION` | S3 region (e.g. nbg1) |

### PITR (Point-in-Time Recovery)

| Variable | Default | Description |
|----------|---------|-------------|
| `PITR_ENABLED` | false | Enable WAL archiving to S3 |
| `PITR_RETENTION_FULL` | 2 | Number of full backups to retain |
| `PITR_RETENTION_DIFF` | 14 | Number of differential backups to retain |
| `PITR_PROCESS_MAX` | 2 | Parallel backup/restore threads |
| `PITR_CIPHER_TYPE` | aes-256-cbc | Encryption type (or `none` to disable) |
| `PITR_CIPHER_PASS` | (required) | Encryption passphrase for backups |

### Ports (optional)

| Variable | Default | Description |
|----------|---------|-------------|
| `POSTGRES_PORT` | 5432 | PostgreSQL external port |
| `PGBOUNCER_PORT` | 6432 | PgBouncer external port |
| `POSTGRES_EXPORTER_PORT` | 9187 | Metrics exporter port |

## Server Requirements

| Resource | Minimum | Recommended |
|----------|---------|-------------|
| CPU | 4 cores | 8 cores |
| RAM | 16GB | 32GB |
| Storage | NVMe SSD | NVMe SSD |
| Disk Space | 200GB | 300GB+ |

## Features

### Performance Tuning
- Optimized for large transactional workloads
- Checkpoint tuning to reduce I/O spikes
- WAL buffers sized for write-heavy workloads

### Connection Pooling (PgBouncer)
- Transaction-level pooling
- Reserve pool for traffic spikes
- Reduces PostgreSQL connection overhead

### Logging
- DDL statements logged (CREATE/ALTER/DROP)
- Slow queries logged (>1 second)
- Connection/disconnection tracking
- Lock wait logging

### Replication Ready
- `wal_level=logical` enables both logical and streaming replication
- 20 replication slots available
- Configure replicas when needed

### Monitoring
- Prometheus metrics via postgres-exporter
- Pre-configured for Grafana dashboards

### Timezone
- Configured for Asia/Jakarta

## Connection Examples

### Direct PostgreSQL (admin/migrations)

```bash
psql -h <server-ip> -p 5432 -U postgres -d postgres
```

### Via PgBouncer (applications)

```bash
psql -h <server-ip> -p 6432 -U app -d mydb
```

## Security

- **Authentication**: SCRAM-SHA-256 everywhere
- **Replication**: Restricted to RFC1918 private networks (10.0/8, 172.16/12, 192.168/16)
- **Firewall**: Restrict ports 5432, 6432, 9187 to trusted IPs only
- **Passwords**: Strong generated passwords, configured via Dokploy environment
- **Network**: Services communicate via internal dokploy-network
- **Logging**: `log_statement=ddl` to avoid logging password hashes
- **Least privilege**: App user has LOGIN only (no CREATEDB)
- **Backup encryption**: PITR backups encrypted at rest (AES-256-CBC)
- **Credential handling**: S3 credentials not exposed in process list
- **SSL/TLS**: Enabled by default with auto-generated self-signed certificates
- **Input validation**: All CLI arguments validated via `validate_name()` before SQL use
- **Shell hardening**: All scripts use `set -eu`, SQL injection prevention via `sql_escape`/`sql_ident`
- **Container security**: `no-new-privileges:true` on all services
- **Image pinning**: Dockerfile base image pinned by SHA256 digest

## Backups

### Dokploy GUI (Recommended)

Use Dokploy's built-in backup GUI for automated S3 backups with scheduling.

### Manual Backups

```bash
# Backup single database (custom format, compressed)
docker exec $CONTAINER /scripts/backup.sh dump mydb /tmp/mydb.dump

# Backup all databases
docker exec $CONTAINER /scripts/backup.sh dumpall /tmp/all.sql

# Restore
docker exec $CONTAINER /scripts/backup.sh restore mydb /tmp/mydb.dump
```

### S3 Backup/Restore

```bash
# Backup to S3
docker exec $CONTAINER /scripts/s3.sh backup mydb

# List S3 backups
docker exec $CONTAINER /scripts/s3.sh list mydb

# Restore latest from S3
docker exec $CONTAINER /scripts/s3.sh restore-latest mydb

# Restore specific backup
docker exec $CONTAINER /scripts/s3.sh restore mydb mydb/2026-02-10T13:52:31.sql.gz
```

### Automated Backup Scheduling

Set `BACKUP_ENABLED=true` to enable automated backups. The scheduler runs inside the container and handles both S3 snapshots and PITR maintenance.

```bash
# Start the scheduler (or set BACKUP_ENABLED=true in env for auto-start)
docker exec $CONTAINER /scripts/cron-backup.sh start

# Check scheduler status
docker exec $CONTAINER /scripts/cron-backup.sh status

# Run all backups immediately
docker exec $CONTAINER /scripts/cron-backup.sh run-now

# View backup log
docker exec $CONTAINER /scripts/cron-backup.sh log
```

| Variable | Default | Description |
|----------|---------|-------------|
| `BACKUP_ENABLED` | false | Enable automated backups |
| `BACKUP_SCHEDULE_HOURS` | 24 | Hours between S3 backups |
| `BACKUP_DATABASES` | (all) | Space-separated list of databases |
| `PITR_BACKUP_SCHEDULE_HOURS` | 24 | Hours between PITR differential backups |
| `PITR_FULL_SCHEDULE_DAYS` | 7 | Days between PITR full backups |

## PITR (Point-in-Time Recovery)

Physical backups via pgBackRest with continuous WAL archiving to S3. Enables recovery to any point in time.

**Disabled by default** - set `PITR_ENABLED=true` to enable. When disabled, `archive_command` is a no-op with zero overhead.

### Quick Start

```bash
# 1. Enable PITR in your environment (set PITR_ENABLED=true)

# 2. Create pgBackRest stanza (once)
docker exec $CONTAINER /scripts/pitr.sh init

# 3. Run first full backup
docker exec $CONTAINER /scripts/pitr.sh backup

# 4. Verify setup
docker exec $CONTAINER /scripts/pitr.sh check

# 5. Monitor WAL archiving
docker exec $CONTAINER /scripts/pitr.sh wal-status
```

### Restore to Point in Time

```bash
# List available backups
docker exec $CONTAINER /scripts/pitr.sh list

# Restore to specific time
docker exec $CONTAINER /scripts/pitr.sh restore -t '2026-02-12 14:30:00'

# Restore to latest available point
docker exec $CONTAINER /scripts/pitr.sh restore -t latest
```

## Read Replica

Deploy a streaming replica on a **separate server** using `docker-compose.replica.yml`.

### Prerequisites (on Primary)

```bash
# Replication user is auto-created by initdb/02-replication-setup.sh
# Create replication slot
docker exec $CONTAINER /scripts/replication.sh create-slot replica_1
```

### Deploy Replica

Copy the matching replica env file and configure:

```bash
# Production replica
cp .env.prod.replica .env
# Edit PRIMARY_HOST and credentials to match primary

# Staging replica
cp .env.staging.replica .env
# Edit PRIMARY_HOST and credentials to match staging primary

# Deploy
docker compose -f docker-compose.replica.yml --env-file .env up -d
```

### Monitor Replication

```bash
# On primary - check connected replicas
docker exec $CONTAINER /scripts/replication.sh status

# On replica - check lag
docker exec $REPLICA /scripts/replication.sh lag
```

## CDC Integration (Debezium)

PostgreSQL is pre-configured for Debezium CDC with:
- `wal_level=logical`
- `max_replication_slots=20`
- `max_wal_senders=20`

### Setup CDC for a Database

```bash
# Create publication for Debezium
docker exec $CONTAINER /scripts/cdc.sh setup mydb

# Set REPLICA IDENTITY FULL (required for DELETE operations)
docker exec $CONTAINER /scripts/cdc.sh replica-identity mydb

# Check CDC status
docker exec $CONTAINER /scripts/cdc.sh status mydb
```

## Container Management Scripts

Scripts are embedded at `/scripts` inside the PostgreSQL container. Run via `docker exec`:

```bash
CONTAINER=$(docker ps --format '{{.Names}}' | grep postgres | head -1)
docker exec $CONTAINER /scripts/dashboard.sh
```

> See [SCRIPTS.md](SCRIPTS.md) for a detailed quick reference with all commands and examples.

### Available Scripts

| Script | Description |
|--------|-------------|
| **dashboard.sh** | Real-time dashboard with key metrics (`--watch` for auto-refresh) |
| **health.sh** | Health check with score (`--json` for JSON output) |
| **queries.sh** | Active, slow, blocked queries; kill/cancel queries |
| **connections.sh** | Connection stats by database, user, state, client |
| **locks.sh** | Lock monitoring, blocked processes, deadlocks |
| **tables.sh** | Table sizes, bloat, activity, unused tables |
| **indexes.sh** | Index usage, unused indexes, bloat, missing indexes |
| **maintenance.sh** | VACUUM, ANALYZE, REINDEX, checkpoint |
| **slow-queries.sh** | Slow query analysis, pg_stat_statements |
| **db.sh** | Database management (list, create, drop, stats) |
| **users.sh** | User management (list, create, password, grants) |
| **backup.sh** | Backup/restore operations (pg_dump, pg_restore) |
| **replication.sh** | Replication status, lag, slots, WAL stats |
| **pgbouncer.sh** | PgBouncer monitoring (pools, clients, servers, stats) |
| **pgbouncer-auth.sh** | Install PgBouncer auth function in all databases |
| **extensions.sh** | Extension management (list, install, check) |
| **cdc.sh** | CDC setup for Debezium (publications, replica identity) |
| **s3.sh** | S3 backup/restore via rclone (backup, restore, restore-latest) |
| **pitr.sh** | PITR via pgBackRest (backup, restore, wal-status) |
| **init.sh** | Manual init script runner (re-run initdb scripts) |
| **cron-backup.sh** | Automated backup scheduler (S3 + PITR) |

### Quick Examples

```bash
# Dashboard (auto-refresh every 5s)
docker exec $CONTAINER /scripts/dashboard.sh --watch

# Health check
docker exec $CONTAINER /scripts/health.sh

# Show slow queries (>60 seconds)
docker exec $CONTAINER /scripts/slow-queries.sh active 60

# Show blocked queries
docker exec $CONTAINER /scripts/queries.sh blocked

# Kill a stuck query
docker exec $CONTAINER /scripts/queries.sh kill 12345

# Table sizes and bloat
docker exec $CONTAINER /scripts/tables.sh bloat

# Vacuum a specific table
docker exec $CONTAINER /scripts/maintenance.sh vacuum mydb mytable

# PgBouncer pool status
docker exec $CONTAINER /scripts/pgbouncer.sh pools

# Create database backup
docker exec $CONTAINER /scripts/backup.sh dump mydb /tmp/mydb.dump

# Database sizes
docker exec $CONTAINER /scripts/db.sh size

# User management
docker exec $CONTAINER /scripts/users.sh list
docker exec $CONTAINER /scripts/users.sh create newuser
```

### Pre-installed Extensions

Extensions are automatically installed on new databases via `initdb/01-extensions.sql`:

| Extension | Purpose |
|-----------|---------|
| `postgis` | Spatial/geo features for maps |
| `postgis_topology` | Topology support for PostGIS |
| `pg_stat_statements` | Query performance monitoring |
| `pg_buffercache` | Buffer cache inspection |
| `pg_trgm` | Trigram text search |
| `unaccent` | Accent-insensitive search |
| `fuzzystrmatch` | Fuzzy string matching |
| `btree_gin` | GIN index for scalars |
| `btree_gist` | GiST index support |
| `uuid-ossp` | UUID generation |
| `pgcrypto` | Cryptographic functions |
| `citext` | Case-insensitive text |

For existing databases, install extensions manually:

```bash
# Install all standard extensions in a specific database
docker exec $CONTAINER /scripts/extensions.sh install-all mydb

# Install in ALL databases
docker exec $CONTAINER /scripts/extensions.sh install-all-databases

# Check extension status
docker exec $CONTAINER /scripts/extensions.sh check mydb
```

## Post-Deployment Tasks

```bash
CONTAINER=$(docker ps --format '{{.Names}}' | grep postgres | head -1)

# 1. Verify health
docker exec $CONTAINER /scripts/health.sh

# 2. Check connections
docker exec $CONTAINER /scripts/connections.sh summary

# 3. Install extensions in existing databases
docker exec $CONTAINER /scripts/extensions.sh install-all-databases

# 4. Run ANALYZE (update statistics)
docker exec $CONTAINER /scripts/maintenance.sh analyze-all

# 5. Monitor
docker exec $CONTAINER /scripts/dashboard.sh --watch
```

## Development

```bash
make up        # Start services
make test      # Run validation tests
make validate  # Run full validation suite
make lint      # Run linters
```

## Troubleshooting

### High Memory Usage
Reduce `work_mem` if seeing memory pressure:
```
POSTGRES_WORK_MEM=16MB
```

### Connection Issues
```bash
docker exec $CONTAINER /scripts/connections.sh summary
docker exec $CONTAINER /scripts/pgbouncer.sh pools
```

### Slow Queries
```bash
docker exec $CONTAINER /scripts/slow-queries.sh active 30
docker exec $CONTAINER /scripts/slow-queries.sh history
```

### Lock Issues
```bash
docker exec $CONTAINER /scripts/locks.sh blocked
docker exec $CONTAINER /scripts/locks.sh holders
```

### Table Bloat
```bash
docker exec $CONTAINER /scripts/tables.sh bloat
docker exec $CONTAINER /scripts/maintenance.sh vacuum mydb
```
