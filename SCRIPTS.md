# Scripts Quick Reference

All scripts are available inside the PostgreSQL container at `/scripts/`.

```bash
CONTAINER=$(docker ps --format '{{.Names}}' | grep postgres | head -1)
docker exec $CONTAINER /scripts/<script>.sh <command> [args]
```

## Script Overview

| Script | Purpose | Common Commands |
|--------|---------|-----------------|
| `health.sh` | Health check | `health.sh`, `health.sh --json` |
| `dashboard.sh` | Quick overview | `dashboard.sh`, `dashboard.sh --watch` |
| `db.sh` | Database management | `db.sh list`, `db.sh create mydb` |
| `users.sh` | User management | `users.sh list`, `users.sh create myuser` |
| `backup.sh` | Local backup/restore | `backup.sh dump mydb /tmp/mydb.dump` |
| `s3.sh` | S3 backup/restore | `s3.sh backup mydb`, `s3.sh restore-latest mydb` |
| `pitr.sh` | Point-in-time recovery | `pitr.sh status`, `pitr.sh backup` |
| `cron-backup.sh` | Automated scheduling | `cron-backup.sh start`, `cron-backup.sh status` |
| `tables.sh` | Table statistics | `tables.sh sizes`, `tables.sh bloat mydb` |
| `indexes.sh` | Index statistics | `indexes.sh usage`, `indexes.sh unused mydb` |
| `connections.sh` | Connection monitor | `connections.sh summary`, `connections.sh by-db` |
| `queries.sh` | Query monitor | `queries.sh active --watch`, `queries.sh kill PID` |
| `slow-queries.sh` | Slow query analysis | `slow-queries.sh active`, `slow-queries.sh history` |
| `locks.sh` | Lock monitor | `locks.sh summary`, `locks.sh blocked` |
| `maintenance.sh` | Vacuum/analyze/reindex | `maintenance.sh vacuum mydb`, `maintenance.sh analyze-all` |
| `extensions.sh` | Extension management | `extensions.sh list`, `extensions.sh install-all mydb` |
| `pgbouncer.sh` | PgBouncer monitoring | `pgbouncer.sh status`, `pgbouncer.sh pools` |
| `replication.sh` | Replication status | `replication.sh status`, `replication.sh lag` |
| `audit.sh` | Audit log management | `audit.sh status`, `audit.sh enable mydb public.users` |
| `cdc.sh` | CDC/Debezium setup | `cdc.sh status`, `cdc.sh setup mydb` |

## Post-Deployment Checklist

Run these after first deployment or after recreating the container:

```bash
# 1. Verify PostgreSQL is healthy
docker exec $CONTAINER /scripts/health.sh

# 2. Check dashboard
docker exec $CONTAINER /scripts/dashboard.sh

# 3. Verify extensions are installed
docker exec $CONTAINER /scripts/extensions.sh check

# 4. Install extensions in a new database
docker exec $CONTAINER /scripts/extensions.sh install-all mydb

# 5. Verify app user exists
docker exec $CONTAINER /scripts/users.sh list

# 6. Start automated backups (if configured)
docker exec $CONTAINER /scripts/cron-backup.sh start

# 7. Initialize PITR (if PITR_ENABLED=true)
docker exec $CONTAINER /scripts/pitr.sh init
docker exec $CONTAINER /scripts/pitr.sh backup
```

## Daily Operations

```bash
# Quick health check
docker exec $CONTAINER /scripts/health.sh

# Live dashboard
docker exec $CONTAINER /scripts/dashboard.sh --watch

# Check connections
docker exec $CONTAINER /scripts/connections.sh summary

# Monitor active queries
docker exec $CONTAINER /scripts/queries.sh active --watch

# Check for slow queries (>30s)
docker exec $CONTAINER /scripts/slow-queries.sh active

# Check locks
docker exec $CONTAINER /scripts/locks.sh summary
```

## Weekly Maintenance

```bash
# Check table bloat
docker exec $CONTAINER /scripts/tables.sh bloat mydb

# Check unused indexes
docker exec $CONTAINER /scripts/indexes.sh unused mydb

# Run VACUUM ANALYZE on all databases
docker exec $CONTAINER /scripts/maintenance.sh vacuum-analyze-all

# Check autovacuum status
docker exec $CONTAINER /scripts/maintenance.sh autovacuum-status

# Verify backup schedule is running
docker exec $CONTAINER /scripts/cron-backup.sh status

# Check PITR status (if enabled)
docker exec $CONTAINER /scripts/pitr.sh status
```

## Database Management

```bash
# List all databases
docker exec $CONTAINER /scripts/db.sh list

# Create database (owner defaults to POSTGRES_USER)
docker exec $CONTAINER /scripts/db.sh create mydb
docker exec $CONTAINER /scripts/db.sh create mydb app

# Database statistics
docker exec $CONTAINER /scripts/db.sh stats mydb

# Database sizes
docker exec $CONTAINER /scripts/db.sh size

# Connections to a specific database
docker exec $CONTAINER /scripts/db.sh connections mydb

# Drop database (interactive confirmation)
docker exec -it $CONTAINER /scripts/db.sh drop mydb
```

## User Management

```bash
# List users
docker exec $CONTAINER /scripts/users.sh list

# Create user (auto-generates password if omitted)
docker exec $CONTAINER /scripts/users.sh create myuser
docker exec $CONTAINER /scripts/users.sh create myuser mypassword

# Create superuser
docker exec $CONTAINER /scripts/users.sh create-super admin

# Grant ALL on database
docker exec $CONTAINER /scripts/users.sh grant myuser mydb

# Show user privileges
docker exec $CONTAINER /scripts/users.sh grants myuser

# Reset password
docker exec $CONTAINER /scripts/users.sh password myuser

# Show user activity
docker exec $CONTAINER /scripts/users.sh activity myuser
```

## Backup & Restore (Local)

```bash
# Dump database (custom format)
docker exec $CONTAINER /scripts/backup.sh dump mydb /tmp/mydb.dump

# Dump as plain SQL
docker exec $CONTAINER /scripts/backup.sh dump-sql mydb > mydb.sql

# Dump schema only
docker exec $CONTAINER /scripts/backup.sh dump-schema mydb > schema.sql

# Dump single table
docker exec $CONTAINER /scripts/backup.sh dump-table mydb public.users > users.sql

# Restore to existing database
docker exec $CONTAINER /scripts/backup.sh restore mydb /tmp/mydb.dump

# Create database and restore
docker exec $CONTAINER /scripts/backup.sh restore-create mydb /tmp/mydb.dump

# Verify backup file
docker exec $CONTAINER /scripts/backup.sh verify /tmp/mydb.dump
```

## S3 Backup & Restore

```bash
# Backup database to S3
docker exec $CONTAINER /scripts/s3.sh backup mydb

# List all backups
docker exec $CONTAINER /scripts/s3.sh list

# List backups for specific database
docker exec $CONTAINER /scripts/s3.sh list mydb

# Restore latest backup (interactive)
docker exec -it $CONTAINER /scripts/s3.sh restore-latest mydb

# Restore latest (automated, no prompt)
docker exec $CONTAINER /scripts/s3.sh restore-latest -y mydb

# Restore specific backup with custom owner
docker exec -it $CONTAINER /scripts/s3.sh restore -o myuser mydb mydb/2026-01-15T12:00:00.000Z.sql.gz

# Check restore/backup status
docker exec $CONTAINER /scripts/s3.sh status
```

## PITR (Point-in-Time Recovery)

Requires `PITR_ENABLED=true` and S3 credentials configured.

```bash
# Initialize pgBackRest stanza (once)
docker exec $CONTAINER /scripts/pitr.sh init

# Full backup
docker exec $CONTAINER /scripts/pitr.sh backup

# Differential backup
docker exec $CONTAINER /scripts/pitr.sh backup-diff

# Check status
docker exec $CONTAINER /scripts/pitr.sh status

# Verify backup integrity
docker exec $CONTAINER /scripts/pitr.sh check

# List backups
docker exec $CONTAINER /scripts/pitr.sh list
```

## Audit Logging

```bash
# Check audit status
docker exec $CONTAINER /scripts/audit.sh status mydb

# Show pgAudit configuration
docker exec $CONTAINER /scripts/audit.sh pgaudit-config

# Initialize audit schema (required before enabling triggers)
docker exec $CONTAINER /scripts/audit.sh init mydb

# Enable row-level audit on a table
docker exec $CONTAINER /scripts/audit.sh enable mydb public.users
docker exec $CONTAINER /scripts/audit.sh enable mydb public.orders

# List audited tables
docker exec $CONTAINER /scripts/audit.sh tables mydb

# View recent audit log
docker exec $CONTAINER /scripts/audit.sh log mydb 20

# View audit log for specific table
docker exec $CONTAINER /scripts/audit.sh log-table mydb public.users

# Audit statistics
docker exec $CONTAINER /scripts/audit.sh stats mydb

# Disable audit on a table
docker exec $CONTAINER /scripts/audit.sh disable mydb public.users

# Purge old audit entries (default: 90 days)
docker exec $CONTAINER /scripts/audit.sh purge mydb 180
```

## Replication & CDC

```bash
# Replication status
docker exec $CONTAINER /scripts/replication.sh status

# Check replication lag
docker exec $CONTAINER /scripts/replication.sh lag

# Replication slots
docker exec $CONTAINER /scripts/replication.sh slots

# CDC status
docker exec $CONTAINER /scripts/cdc.sh status mydb

# Setup CDC publication
docker exec $CONTAINER /scripts/cdc.sh setup mydb

# Set REPLICA IDENTITY FULL (all tables)
docker exec $CONTAINER /scripts/cdc.sh replica-identity mydb

# List replication slots
docker exec $CONTAINER /scripts/cdc.sh slots

# Clean up inactive slots
docker exec $CONTAINER /scripts/cdc.sh clean-slots
```

## PgBouncer

```bash
# Status overview
docker exec $CONTAINER /scripts/pgbouncer.sh status

# Pool statistics
docker exec $CONTAINER /scripts/pgbouncer.sh pools

# Connected clients
docker exec $CONTAINER /scripts/pgbouncer.sh clients

# Server connections
docker exec $CONTAINER /scripts/pgbouncer.sh servers
```

## Troubleshooting

```bash
# Full health check
docker exec $CONTAINER /scripts/health.sh --json

# Check blocked queries
docker exec $CONTAINER /scripts/locks.sh blocked

# Kill a stuck query by PID
docker exec $CONTAINER /scripts/queries.sh kill 12345

# Terminate all connections to a database
docker exec $CONTAINER /scripts/connections.sh terminate mydb

# Check for missing indexes
docker exec $CONTAINER /scripts/indexes.sh missing mydb

# Check duplicate indexes
docker exec $CONTAINER /scripts/indexes.sh duplicates mydb

# Check pg_stat_statements (top queries by time)
docker exec $CONTAINER /scripts/slow-queries.sh statements

# Force checkpoint
docker exec $CONTAINER /scripts/maintenance.sh checkpoint

# Reindex a table without locking
docker exec $CONTAINER /scripts/maintenance.sh reindex-concurrent mydb mytable
```
